/**
 * Phase 5: the auction house in the app. Search every item seen, an item's page (price history,
 * sales the addon estimated, your own confirmed sales, your stock and auctions) and the monitor of
 * your auctions. Rules: a listing that vanished is never a confirmed sale (only the auction house
 * mail confirms), and an ended auction without its mail stays "unknown".
 *
 * `community`: with the cloud open the app sees the community prices of the whole auction house;
 * without it (false) only its own scans, also when community snapshots are still in the database
 * from before.
 *
 * `houses` (10/11/2026): a market whose auction house we follow (houses.ts: the server reads it from
 * Blizzard's API every hour) shows that house's prices in place of the community's, and its item
 * pages show every reading of the last 30 days next to your own scans.
 */
import type {
  AuctionRow,
  AuctionState,
  AuctionsView,
  InventorySource,
  ItemDetail,
  MarketInfo,
  MarketQuery,
  MarketRow,
  PriceSource,
} from "../common/api";
import type { Database } from "./db/database";
import { houseItemPoints, houseMarketForAddon, type HouseStore } from "./houses";
import { itemFacts } from "./items";

const DAY = 86_400;

function median(values: number[]): number | null {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : Math.round((sorted[mid - 1] + sorted[mid]) / 2);
}

export function listMarkets(db: Database, community = true): MarketInfo[] {
  const own = db.prepare(
    `SELECT market AS key, COUNT(DISTINCT item_id) AS items, MAX(t) AS lastSeen FROM price_points
     WHERE in_market_scope(market) GROUP BY market ORDER BY lastSeen DESC`,
  ).all() as unknown as MarketInfo[];
  if (!community) return own;
  // Before your first scan: the community markets ("forever:US:pvp:Horde" -> "US:pvp:Horde").
  const known = new Set(own.map((m) => m.key));
  const shared = (db.prepare("SELECT market, items, generated_at AS t FROM community_markets ORDER BY generated_at DESC").all() as Array<{ market: string; items: number; t: number }>)
    .map((m) => ({ key: m.market.replace(/^[a-z]+:/, ""), items: m.items, lastSeen: m.t }))
    .filter((m) => !known.has(m.key) && (own.length === 0 || inMarketScope(db, m.key)));
  return [...own, ...shared];
}

function inMarketScope(db: Database, market: string): boolean {
  return (db.prepare("SELECT in_market_scope(?) AS ok").get(market) as { ok: number }).ok === 1;
}

/** The market to show: the one asked for, else the one scanned last. */
export function pickMarket(db: Database, market: string | null, withCommunity: boolean): string | null {
  const markets = listMarkets(db, withCommunity);
  if (market && markets.some((m) => m.key === market)) return market;
  return markets[0]?.key ?? null;
}

interface CommunityItem {
  price: number;
  at: number;
  quantity: number;
  senders: number;
}

/**
 * The prices of the others for a market ("forever:" + our market key), item -> its row: the market's
 * own auction house when we follow it (the market price, the units on sale, the listings), else the
 * community snapshot.
 */
function community(db: Database, market: string | null, houses?: HouseStore): Map<number, CommunityItem> {
  const out = new Map<number, CommunityItem>();
  if (!market) return out;
  const house = houses ? houseMarketForAddon(db, houses, `forever:${market}`) : null;
  if (house) {
    for (const [id, [price, at, quantity, senders]] of Object.entries(house.items)) out.set(Number(id), { price, at, quantity, senders });
    return out;
  }
  const row = db.prepare("SELECT data FROM community_markets WHERE market = ? OR market = ?").get(`forever:${market}`, market) as { data: string } | undefined;
  if (!row) return out;
  try {
    const items = (JSON.parse(row.data) as { items?: Record<string, [number, number, number, number]> }).items ?? {};
    for (const [id, [price, at, quantity, senders]] of Object.entries(items)) {
      out.set(Number(id), { price, at, quantity, senders });
    }
  } catch {
    // A broken snapshot is ignored: the next download replaces it.
  }
  return out;
}

export function searchMarket(db: Database, q: MarketQuery, now: () => number = Date.now, withCommunity = true, houses?: HouseStore): MarketRow[] {
  const market = pickMarket(db, q.market, withCommunity);
  const today = Math.floor(now() / 1000 / DAY);
  const names = new Map((db.prepare("SELECT item_id AS id, name FROM item_names").all() as Array<{ id: number; name: string }>).map((r) => [r.id, r.name]));
  const nameOf = (id: number): string | null => names.get(id) ?? itemFacts(id)?.name ?? null;
  const owned = new Map((db.prepare("SELECT item_id AS id, SUM(count) AS n FROM inventory_items WHERE in_scope(owner) GROUP BY item_id").all() as Array<{ id: number; n: number }>).map((r) => [r.id, r.n]));
  const latest = new Map<number, { price: number; t: number; quantity: number }>();
  for (const r of db.prepare("SELECT item_id AS id, price, quantity, MAX(t) AS t FROM price_points WHERE market = ? GROUP BY item_id").all(market ?? "") as Array<{ id: number; price: number; quantity: number; t: number }>) {
    latest.set(r.id, { price: r.price, t: r.t, quantity: r.quantity });
  }
  const typical = new Map<number, number[]>();
  for (const r of db.prepare("SELECT item_id AS id, avg FROM price_days WHERE market = ? AND day > ?").all(market ?? "", today - 7) as Array<{ id: number; avg: number }>) {
    typical.set(r.id, [...(typical.get(r.id) ?? []), r.avg]);
  }
  const sold = new Map<number, { units: number; total: number }>();
  for (const r of db.prepare("SELECT item_id AS id, SUM(units) AS units, SUM(total) AS total FROM sold_days WHERE market = ? AND day > ? GROUP BY item_id").all(market ?? "", today - 7) as Array<{ id: number; units: number; total: number }>) {
    sold.set(r.id, { units: r.units, total: r.total });
  }
  const shared = withCommunity ? community(db, market, houses) : new Map<number, CommunityItem>();

  const ids = new Set<number>([...latest.keys(), ...shared.keys()]);
  const search = q.search.trim().toLowerCase();
  const rows: MarketRow[] = [];
  for (const id of ids) {
    const name = nameOf(id);
    if (search && !(name ?? "").toLowerCase().includes(search) && String(id) !== search) continue;
    const mine = latest.get(id);
    const other = shared.get(id);
    // The newer one wins; your own scan when they are as new.
    const useOther = other && (!mine || other.at > mine.t);
    const source: PriceSource | null = mine || other ? (useOther ? "community" : "scan") : null;
    const price = useOther ? other.price : mine?.price ?? null;
    const t7 = median(typical.get(id) ?? []);
    const s = sold.get(id);
    rows.push({
      itemId: id,
      name,
      price,
      priceAt: useOther ? other.at : mine?.t ?? null,
      quantity: useOther ? other.quantity : mine?.quantity ?? null,
      source,
      typical7: t7,
      change7: price !== null && t7 ? (price - t7) / t7 : null,
      soldPerDay: s ? Math.round((s.units / 7) * 10) / 10 : null,
      soldPrice: s && s.units > 0 ? Math.round(s.total / s.units) : null,
      owned: owned.get(id) ?? 0,
    });
  }
  // "Valuable" is what really moves: what sold, else the typical price. A price far above its
  // typical one (a bait or a joke listing: 1,111,111g) goes to the end, never to the top.
  const OUTLIER = 5; // +500%
  const worth = (r: MarketRow): number => {
    if (r.change7 !== null && r.change7 > OUTLIER) return -1;
    if (r.soldPerDay && r.soldPrice) return 1e12 + r.soldPrice * r.soldPerDay;
    // No sales seen: the lower of "now" and "typical" (a bait can make either one huge).
    const known = [r.price, r.typical7].filter((v): v is number => v !== null);
    return known.length ? Math.min(...known) : 0;
  };
  const by: Record<MarketQuery["sort"], (a: MarketRow, b: MarketRow) => number> = {
    value: (a, b) => worth(b) - worth(a),
    name: (a, b) => (a.name ?? "~").localeCompare(b.name ?? "~"),
    change: (a, b) => (a.change7 ?? Infinity) - (b.change7 ?? Infinity),
    sold: (a, b) => (b.soldPerDay ?? -1) - (a.soldPerDay ?? -1),
  };
  rows.sort(by[q.sort] ?? by.value);
  return rows.slice(0, Math.max(1, Math.min(2000, Math.floor(q.limit) || 300)));
}

function ownerNames(db: Database): Map<string, string> {
  const out = new Map<string, string>();
  for (const c of db.prepare("SELECT key, name, surname FROM characters").all() as Array<{ key: string; name: string; surname: string | null }>) {
    out.set(c.key, c.surname ? `${c.name} ${c.surname}` : c.name);
  }
  return out;
}

/**
 * Your own scans of an item and the readings of the market's house, as one history: every point in
 * time order, and one row per day (a day both have: the widest range, and the house's mean, made of
 * more readings).
 */
function withHouse(points: ItemDetail["points"], days: ItemDetail["days"], house: ItemDetail["points"]): { points: ItemDetail["points"]; days: ItemDetail["days"] } {
  if (house.length === 0) return { points, days };
  const byDay = new Map<number, { low: number; high: number; sum: number; n: number; units: number }>();
  for (const point of house) {
    const day = Math.floor(point.t / DAY);
    const row = byDay.get(day);
    if (!row) byDay.set(day, { low: point.price, high: point.price, sum: point.price, n: 1, units: point.quantity });
    else {
      row.low = Math.min(row.low, point.price);
      row.high = Math.max(row.high, point.price);
      row.sum += point.price;
      row.n += 1;
      row.units = Math.max(row.units, point.quantity);
    }
  }
  const merged = new Map(days.map((d) => [d.day, d]));
  for (const [day, row] of byDay) {
    const mine = merged.get(day);
    const avg = Math.round(row.sum / row.n);
    merged.set(day, mine
      ? { day, low: Math.min(mine.low, row.low), high: Math.max(mine.high, row.high), avg, maxQuantity: Math.max(mine.maxQuantity, row.units) }
      : { day, low: row.low, high: row.high, avg, maxQuantity: row.units });
  }
  return {
    points: [...points, ...house].sort((a, b) => a.t - b.t),
    days: [...merged.values()].sort((a, b) => a.day - b.day),
  };
}

export function itemDetail(
  db: Database, itemId: number, marketKey: string | null, now: () => number = Date.now, withCommunity = true, houses?: HouseStore,
): ItemDetail {
  const market = pickMarket(db, marketKey, withCommunity);
  const today = Math.floor(now() / 1000 / DAY);
  const name = (db.prepare("SELECT name FROM item_names WHERE item_id = ?").get(itemId) as { name: string } | undefined)?.name ?? null;
  const ownPoints = db.prepare("SELECT t, price, quantity FROM price_points WHERE market = ? AND item_id = ? ORDER BY t")
    .all(market ?? "", itemId) as ItemDetail["points"];
  const ownDays = db.prepare("SELECT day, low, high, avg, max_quantity AS maxQuantity FROM price_days WHERE market = ? AND item_id = ? ORDER BY day")
    .all(market ?? "", itemId) as ItemDetail["days"];
  // The market's own auction house, read every hour (with the cloud open): its readings join your scans.
  const house = withCommunity && houses && market ? houseItemPoints(db, houses, `forever:${market}`, itemId) : null;
  const { points, days } = withHouse(ownPoints, ownDays, house ?? []);
  const lastOwn = ownPoints[ownPoints.length - 1];
  const sold = (db.prepare("SELECT day, units, total, low, high FROM sold_days WHERE market = ? AND item_id = ? ORDER BY day")
    .all(market ?? "", itemId) as Array<{ day: number; units: number; total: number; low: number; high: number }>)
    .map((s) => ({ day: s.day, units: s.units, avg: Math.round(s.total / s.units), low: s.low, high: s.high }));
  const last = points[points.length - 1];
  const other = withCommunity ? community(db, market, houses).get(itemId) ?? null : null;
  const recentSold = sold.filter((s) => s.day > today - 7);
  const soldUnits7 = recentSold.reduce((n, s) => n + s.units, 0);
  const names = ownerNames(db);
  // Confirmed: the auction house mail (your ledger), matched by id, or by the exact name.
  const mine = (db.prepare(
    `SELECT occurred_at AS t, type, quantity, unit_value AS unit, total_value AS total, character_key AS c, confidence
     FROM transactions WHERE category_id IN ('inc.ah', 'exp.ah') AND source LIKE 'ah_invoice%'
       AND (item_id = ? OR (item_id IS NULL AND item_name = ?)) AND in_scope(character_key) ORDER BY occurred_at DESC LIMIT 200`,
  ).all(itemId, name ?? "\u0000") as Array<{ t: number | null; type: string; quantity: number | null; unit: number | null; total: number | null; c: string | null; confidence: string }>)
    .map((r) => ({ t: r.t, kind: r.type === "income" ? "sold" as const : "bought" as const, quantity: r.quantity, unit: r.unit, total: r.total,
      character: r.c ? names.get(r.c) ?? r.c : null, confidence: r.confidence }));
  const stock = (db.prepare(
    `SELECT i.owner, i.source, i.count, p.at FROM inventory_items i
     LEFT JOIN inventory_parts p ON p.owner = i.owner AND p.source = i.source WHERE i.item_id = ? AND in_scope(i.owner) ORDER BY i.count DESC`,
  ).all(itemId) as Array<{ owner: string; source: InventorySource; count: number; at: number | null }>)
    .map((s) => ({ ...s, ownerName: s.owner === "account" ? "" : s.owner.startsWith("guild:") ? `<${s.owner.slice(6)}>` : names.get(s.owner) ?? s.owner }));
  return {
    itemId,
    name,
    market,
    current: last ? { price: last.price, at: last.t, quantity: last.quantity, source: lastOwn && lastOwn.t >= last.t ? "scan" : "community" } : null,
    community: other,
    typical7: median(days.filter((d) => d.day > today - 7).map((d) => d.avg)),
    typical30: median(days.filter((d) => d.day > today - 30).map((d) => d.avg)),
    soldPrice7: soldUnits7 > 0 ? Math.round(recentSold.reduce((n, s) => n + s.avg * s.units, 0) / soldUnits7) : null,
    soldUnits7,
    points,
    days,
    sold,
    mine,
    stock,
    auctions: auctionsView(db, now).rows.filter((a) => a.itemId === itemId),
  };
}

/** Your auctions, each with what happened to it. */
export function auctionsView(db: Database, now: () => number = Date.now): AuctionsView {
  const nowS = Math.floor(now() / 1000);
  const names = ownerNames(db);
  const auctions = db.prepare(
    `SELECT owner, item_id AS itemId, item_name AS itemName, quantity, unit_price AS unitPrice, ends_at AS endsAt, saved_at AS savedAt
     FROM owned_auctions WHERE in_scope(owner) ORDER BY ends_at`,
  ).all() as Array<Omit<AuctionRow, "ownerName" | "state" | "resolvedAt" | "lowestNow">>;
  // The auction house mail of each character: sold, expired, cancelled (each one used once). Only
  // the mail an auction can match (from the oldest auction's saved time, less the hour of slack).
  let since = Number.POSITIVE_INFINITY;
  for (const a of auctions) since = Math.min(since, (a.savedAt ?? 0) - 3600);
  const mails = auctions.length === 0 ? [] : db.prepare(
    `SELECT id, character_key AS c, occurred_at AS t, json_extract(payload, '$.k') AS k, json_extract(payload, '$.n') AS n,
       json_extract(payload, '$.q') AS q
     FROM events WHERE kind = 'ledger' AND occurred_at >= ? AND json_extract(payload, '$.k') IN ('sold', 'expired', 'cancelled') ORDER BY occurred_at`,
  ).all(since) as Array<{ id: string; c: string | null; t: number | null; k: "sold" | "expired" | "cancelled"; n: string | null; q: number | null }>;
  // Each auction looks only at the mail of its character and item.
  const mailsOf = new Map<string, typeof mails>();
  for (const m of mails) {
    const id = `${m.c}|${m.n}`;
    const list = mailsOf.get(id);
    if (list) list.push(m);
    else mailsOf.set(id, [m]);
  }
  const used = new Set<string>();
  const lowest = db.prepare("SELECT MIN(price) AS p FROM price_points WHERE item_id = ? AND t > ? AND t > ? AND in_market_scope(market)");
  const counts: Record<AuctionState, number> = { active: 0, undercut: 0, sold: 0, expired: 0, cancelled: 0, unknown: 0 };
  let listedValue = 0;
  const rows: AuctionRow[] = auctions.map((a) => {
    const from = (a.savedAt ?? 0) - 3600; // the mail time is an estimate
    const to = (a.endsAt ?? nowS) + 3600;
    const fits = (m: (typeof mails)[number]): boolean =>
      !used.has(m.id) && m.c === a.owner && m.n === a.itemName && m.t !== null && m.t >= from && m.t <= to;
    // The letter of the same quantity first (two stacks of the same item, sold one by one).
    const own = mailsOf.get(`${a.owner}|${a.itemName}`) ?? [];
    const mail = own.find((m) => fits(m) && m.q === a.quantity) ?? own.find(fits);
    let state: AuctionState;
    let resolvedAt: number | null = null;
    let lowestNow: number | null = null;
    if (mail) {
      used.add(mail.id);
      state = mail.k;
      resolvedAt = mail.t;
    } else if (a.endsAt !== null && a.endsAt > nowS) {
      state = "active";
      const cheaper = a.itemId !== null && a.unitPrice !== null
        ? (lowest.get(a.itemId, a.savedAt ?? 0, nowS - 2 * DAY) as { p: number | null }).p : null;
      if (cheaper !== null && a.unitPrice !== null && cheaper < a.unitPrice) {
        state = "undercut";
        lowestNow = cheaper;
      }
      listedValue += (a.unitPrice ?? 0) * a.quantity;
    } else {
      state = "unknown"; // it ended: sold or expired, the mail will tell
    }
    counts[state]++;
    return { ...a, ownerName: names.get(a.owner) ?? a.owner, state, resolvedAt, lowestNow };
  });
  return { rows, counts, listedValue };
}
