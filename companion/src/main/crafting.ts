/**
 * The Professions screen: the gold your characters made by crafting and selling what they craft.
 * Sales are your own (the auction house mail and trades: confirmed). The cost of a sale is what you
 * PAID for its materials (packages/shared/src/craftcost.ts): a material you bought costs what you
 * paid, a material you farmed costs nothing, so farmed items are all profit (12/11/2026: before,
 * every material was priced at today's market, and copper bars from your own ore showed a loss).
 * Which bought unit went into which sale is an estimate (the addon does not log each craft).
 * "What to craft now" still uses today's prices: it looks ahead.
 */
import type { CraftedItemRow, CraftOpportunity, PeriodQuery, ProfessionCard, ProfessionsView } from "../common/api";
import { paidCosts, type CraftSale, type MaterialPurchase } from "@apedo/shared";
import type { Database } from "./db/database";
import { latestPrices } from "./stock";

const DAY = 86_400;
const AH_CUT = 0.05;

interface Recipe {
  characterKey: string;
  recipeId: number;
  name: string | null;
  profession: string | null;
  outputId: number | null;
  yield: number;
  reagents: Array<[number, number]>;
}

export function professionsView(db: Database, q: PeriodQuery, now: () => number = Date.now): ProfessionsView {
  const nowS = Math.floor(now() / 1000);
  const names = new Map((db.prepare("SELECT item_id AS id, name FROM item_names").all() as Array<{ id: number; name: string }>).map((r) => [r.id, r.name]));
  const chars = new Map((db.prepare("SELECT key, name, surname, class FROM characters").all() as Array<{ key: string; name: string; surname: string | null; class: string | null }>)
    .map((c) => [c.key, c]));
  const charName = (key: string): string => {
    const c = chars.get(key);
    return c ? (c.surname ? `${c.name} ${c.surname}` : c.name) : key;
  };
  const recipes = (db.prepare("SELECT character_key AS characterKey, recipe_id AS recipeId, name, profession, output_id AS outputId, yield, reagents FROM recipes WHERE in_scope(character_key)").all() as Array<Omit<Recipe, "reagents"> & { reagents: string }>)
    .map((r) => ({ ...r, reagents: JSON.parse(r.reagents) as Array<[number, number]> }));

  // Today's price of one material: the cheaper of the auction house and a vendor.
  const ah = latestPrices(db);
  const vendor = new Map((db.prepare("SELECT item_id AS id, price FROM vendor_prices").all() as Array<{ id: number; price: number }>).map((r) => [r.id, r.price]));
  const unit = (id: number): number | null => {
    const a = ah.get(id)?.price ?? null;
    const v = vendor.get(id) ?? null;
    return a !== null && v !== null ? Math.min(a, v) : a ?? v;
  };
  const costOf = (r: Recipe): { cost: number | null; missing: string[] } => {
    let total = 0;
    const missing: string[] = [];
    for (const [id, qty] of r.reagents) {
      const p = unit(id);
      if (p === null) missing.push(names.get(id) ?? `#${id}`);
      else total += p * qty;
    }
    return { cost: missing.length || r.reagents.length === 0 ? null : Math.round(total / Math.max(1, r.yield)), missing };
  };

  // Everything your characters can make: output -> its recipes.
  const byOutput = new Map<number, Recipe[]>();
  const nameToOutput = new Map<string, number>();
  for (const r of recipes) {
    if (r.outputId === null) continue;
    byOutput.set(r.outputId, [...(byOutput.get(r.outputId) ?? []), r]);
    const n = names.get(r.outputId) ?? r.name;
    if (n) nameToOutput.set(n, r.outputId);
  }
  const bestCost = (output: number): number | null => {
    const costs = (byOutput.get(output) ?? []).map((r) => costOf(r).cost).filter((c): c is number => c !== null);
    return costs.length ? Math.min(...costs) : null;
  };
  const reagentIds = new Set(recipes.flatMap((r) => r.reagents.map(([id]) => id)));

  // Your sales of crafted items, all of them up to the end of the period: the materials you bought
  // go to the sales in the order they happened, so an older sale takes the older purchases.
  const where: string[] = ["type = 'income'", "category_id IN ('inc.ah', 'inc.players')", "in_scope(character_key)"];
  const params: Array<number | string> = [];
  if (q.to !== null) { where.push("occurred_at < ?"); params.push(q.to); }
  const allSales = (db.prepare(`SELECT occurred_at AS t, character_key AS character, item_id AS itemId, item_name AS itemName, quantity, total_value AS total
    FROM transactions WHERE ${where.join(" AND ")}`).all(...params) as Array<{ t: number | null; character: string | null; itemId: number | null; itemName: string | null; quantity: number | null; total: number | null }>)
    .map((s) => ({ ...s, output: s.itemId !== null && byOutput.has(s.itemId) ? s.itemId : s.itemName ? nameToOutput.get(s.itemName) ?? null : null }))
    .filter((s) => s.output !== null && s.total !== null);

  // Everything you paid gold for (auction house, vendors, players), by any character in sight.
  const nameToId = new Map([...names].map(([id, n]) => [n, id]));
  const purchases: MaterialPurchase[] = [];
  for (const b of db.prepare(`SELECT occurred_at AS t, item_id AS id, item_name AS n, quantity, total_value AS total FROM transactions
    WHERE type = 'expense' AND category_id IN ('exp.ah', 'exp.npc.items', 'exp.players') AND total_value IS NOT NULL AND in_scope(character_key)
    ${q.to !== null ? "AND occurred_at < ?" : ""}`).all(...(q.to !== null ? [q.to] : [])) as Array<{ t: number | null; id: number | null; n: string | null; quantity: number | null; total: number }>) {
    const id = b.id ?? (b.n ? nameToId.get(b.n) ?? null : null);
    if (id !== null) purchases.push({ t: b.t ?? 0, itemId: id, quantity: Math.max(1, b.quantity ?? 1), total: b.total });
  }
  const paid = paidCosts({
    recipes: recipes.filter((r) => r.outputId !== null).map((r) => ({ outputId: r.outputId as number, yield: r.yield, reagents: r.reagents })),
    purchases,
    sales: allSales.map((s): CraftSale => ({ t: s.t ?? 0, itemId: s.output as number, quantity: Math.max(1, s.quantity ?? 1) })),
    worthOf: unit,
  });

  const items = new Map<number, CraftedItemRow>();
  const paidOf = new Map<number, { paid: number; farmed: number; weight: number }>();
  const perDay = new Map<number, { income: number; expense: number }>();
  for (const [index, s] of allSales.entries()) {
    // Only the sales of the period (and of the character asked for) show.
    if ((q.from !== null && (s.t ?? 0) < q.from) || (q.character && s.character !== q.character)) continue;
    const output = s.output as number;
    const rs = byOutput.get(output) ?? [];
    let row = items.get(output);
    if (!row) {
      row = {
        itemId: output, name: names.get(output) ?? rs[0]?.name ?? `#${output}`,
        professions: [...new Set(rs.map((r) => r.profession).filter((p): p is string => !!p))],
        crafters: [...new Set(rs.map((r) => charName(r.characterKey)))],
        unitsSold: 0, revenue: 0, avgPrice: 0, costEach: 0, profit: null, margin: null, lastSale: null,
        priceNow: ah.get(output)?.price ?? null, marketCostEach: bestCost(output), farmedShare: 0,
      };
      items.set(output, row);
    }
    const qty = Math.max(1, s.quantity ?? 1);
    row.unitsSold += qty;
    row.revenue += s.total as number;
    const sum = paidOf.get(output) ?? { paid: 0, farmed: 0, weight: 0 };
    sum.paid += paid[index].paid;
    sum.farmed += paid[index].farmedShare * qty;
    sum.weight += qty;
    paidOf.set(output, sum);
    if (s.t !== null && (row.lastSale === null || s.t > row.lastSale)) row.lastSale = s.t;
    if (s.t !== null) {
      const day = Math.floor(s.t / DAY) * DAY;
      const d = perDay.get(day) ?? { income: 0, expense: 0 };
      d.income += s.total as number;
      d.expense += paid[index].paid;
      perDay.set(day, d);
    }
  }
  let cost = 0;
  const costUnknown = 0; // the cost is what you paid: it is always known
  for (const row of items.values()) {
    row.avgPrice = Math.round(row.revenue / Math.max(1, row.unitsSold));
    const sum = paidOf.get(row.itemId as number) ?? { paid: 0, farmed: 0, weight: 0 };
    cost += sum.paid;
    row.costEach = Math.round(sum.paid / Math.max(1, row.unitsSold));
    row.farmedShare = sum.weight > 0 ? sum.farmed / sum.weight : 0;
    row.profit = row.revenue - sum.paid;
    row.margin = sum.paid > 0 ? row.profit / sum.paid : null;
  }
  const revenue = [...items.values()].reduce((s, r) => s + r.revenue, 0);
  const knownRevenue = revenue;

  const byProf = new Map<string, { revenue: number; profit: number; units: number }>();
  for (const row of items.values()) {
    const p = row.professions[0] ?? "?";
    const b = byProf.get(p) ?? { revenue: 0, profit: 0, units: 0 };
    b.revenue += row.revenue;
    b.profit += row.profit ?? 0;
    b.units += row.unitsSold;
    byProf.set(p, b);
  }

  // Materials you really bought (auction house and vendors) in the period.
  const bought = db.prepare(`SELECT item_id AS id, item_name AS n, total_value AS total FROM transactions
    WHERE type = 'expense' AND category_id IN ('exp.ah', 'exp.npc.items', 'exp.players') AND total_value IS NOT NULL AND in_scope(character_key)
    ${q.from !== null ? "AND occurred_at >= ?" : ""} ${q.to !== null ? "AND occurred_at < ?" : ""} ${q.character ? "AND character_key = ?" : ""}`)
    .all(...[q.from, q.to, q.character].filter((v) => v !== null)) as Array<{ id: number | null; n: string | null; total: number }>;
  const materialsBought = bought.filter((b) => {
    const id = b.id ?? (b.n ? nameToId.get(b.n) ?? null : null);
    return id !== null && reagentIds.has(id);
  }).reduce((s, b) => s + b.total, 0);

  // What to craft now: every known recipe that makes something, best profit first.
  const today = Math.floor(nowS / DAY);
  const sold7 = new Map((db.prepare("SELECT item_id AS id, SUM(units) AS u, SUM(total) AS t FROM sold_days WHERE day > ? AND in_market_scope(market) GROUP BY item_id").all(today - 7) as Array<{ id: number; u: number; t: number }>)
    .map((r) => [r.id, r]));
  const seen = new Map<number, CraftOpportunity>();
  for (const r of recipes) {
    if (r.outputId === null) continue;
    const known = seen.get(r.recipeId);
    if (known) {
      if (!known.crafters.includes(charName(r.characterKey))) known.crafters.push(charName(r.characterKey));
      continue;
    }
    const { cost: c, missing } = costOf(r);
    const s = sold7.get(r.outputId);
    const soldPrice = s && s.u > 0 ? s.t / s.u : null;
    const listed = ah.get(r.outputId)?.price ?? null;
    const sell = soldPrice ?? listed;
    const sellEach = sell === null ? null : Math.floor(sell * (1 - AH_CUT));
    const profit = c !== null && sellEach !== null ? sellEach - c : null;
    seen.set(r.recipeId, {
      recipeId: r.recipeId, name: r.name ?? `#${r.recipeId}`, profession: r.profession, itemId: r.outputId,
      itemName: names.get(r.outputId) ?? r.name ?? `#${r.outputId}`, crafters: [charName(r.characterKey)], costEach: c,
      sellEach, sellSource: soldPrice !== null ? "sold" : listed !== null ? "listed" : null, profit,
      margin: profit !== null && c ? profit / c : null, soldPerDay: s ? Math.round((s.u / 7) * 10) / 10 : null, missing,
    });
  }
  const opportunities = [...seen.values()].sort((a, b) => (b.profit ?? -Infinity) - (a.profit ?? -Infinity) || a.itemName.localeCompare(b.itemName));

  // The characters and what they know.
  const cards = new Map<string, ProfessionCard>();
  const card = (key: string): ProfessionCard => {
    let c = cards.get(key);
    if (!c) {
      c = { characterKey: key, characterName: charName(key), class: chars.get(key)?.class ?? null, professions: [], cooldowns: [] };
      cards.set(key, c);
    }
    return c;
  };
  const recipeCount = new Map<string, number>();
  for (const r of recipes) recipeCount.set(`${r.characterKey}|${r.profession}`, (recipeCount.get(`${r.characterKey}|${r.profession}`) ?? 0) + 1);
  for (const p of db.prepare("SELECT character_key AS c, name, rank, max FROM professions WHERE in_scope(character_key) ORDER BY rank DESC").all() as Array<{ c: string; name: string; rank: number; max: number }>) {
    card(p.c).professions.push({ name: p.name, rank: p.rank, max: p.max, recipes: recipeCount.get(`${p.c}|${p.name}`) ?? 0 });
  }
  for (const cd of db.prepare("SELECT character_key AS c, name, profession, ready_at AS readyAt FROM cooldowns WHERE in_scope(character_key) ORDER BY ready_at").all() as Array<{ c: string; name: string | null; profession: string | null; readyAt: number }>) {
    card(cd.c).cooldowns.push({ name: cd.name ?? "?", profession: cd.profession, readyAt: cd.readyAt });
  }

  const have = new Map((db.prepare("SELECT item_id AS id, SUM(count) AS n FROM inventory_items WHERE in_scope(owner) GROUP BY item_id").all() as Array<{ id: number; n: number }>).map((r) => [r.id, r.n]));
  const queue = (db.prepare("SELECT recipe_id AS recipeId, name, profession, output_id AS outputId, yield, target, reagents FROM craft_queue ORDER BY name").all() as Array<{
    recipeId: number; name: string | null; profession: string | null; outputId: number | null; yield: number; target: number; reagents: string;
  }>).map((q2) => {
    const h = q2.outputId !== null ? have.get(q2.outputId) ?? 0 : 0;
    return {
      recipeId: q2.recipeId, name: q2.name ?? `#${q2.recipeId}`, profession: q2.profession, target: q2.target, have: h,
      missing: Math.max(0, q2.target - h),
      costEach: costOf({ characterKey: "", recipeId: q2.recipeId, name: q2.name, profession: q2.profession, outputId: q2.outputId, yield: q2.yield, reagents: JSON.parse(q2.reagents) }).cost,
    };
  });

  // The chart covers the whole period, quiet days too.
  const first = q.from ?? (perDay.size ? Math.min(...perDay.keys()) : nowS - 30 * DAY);
  const points: Array<{ start: number; income: number; expense: number }> = [];
  for (let d = Math.floor(first / DAY) * DAY; d <= nowS && points.length < 400; d += DAY) {
    const v = perDay.get(d);
    points.push({ start: d, income: v?.income ?? 0, expense: v?.expense ?? 0 });
  }

  const itemList = [...items.values()].sort((a, b) => b.revenue - a.revenue);
  return {
    totals: {
      revenue, units: itemList.reduce((s, r) => s + r.unitsSold, 0), cost, costUnknown, profit: knownRevenue - cost,
      margin: cost > 0 ? (knownRevenue - cost) / cost : null, materialsBought, items: itemList.length,
      recipes: new Set(recipes.map((r) => r.recipeId)).size,
    },
    byProfession: [...byProf.entries()].map(([profession, v]) => ({ profession, ...v })).sort((a, b) => b.revenue - a.revenue),
    series: { unit: "day", points },
    items: itemList,
    opportunities: opportunities.slice(0, 60),
    characters: [...cards.values()].sort((a, b) => b.professions.length - a.professions.length || a.characterName.localeCompare(b.characterName)),
    queue,
  };
}
