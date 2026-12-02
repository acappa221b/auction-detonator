/**
 * Phase 4: what your characters own (bags, banks, account bank, guild banks, auctions, mail),
 * each part with the date the addon read it, and the disenchant book (BOUGHT / FOUND / UNKNOWN).
 * Values use the newest lowest price seen on the auction house; an item without a price is
 * counted apart, never as 0.
 */
import type {
  DisenchantOrigin,
  DisenchantRow,
  DisenchantView,
  InventoryOwner,
  InventoryRow,
  InventorySource,
  InventoryView,
  PeriodQuery,
} from "../common/api";
import type { Database } from "./db/database";
import { itemFacts } from "./items";

const AH_CUT = 0.05;

/** itemID -> { price of one, when it was seen } (the newest scan of any market). */
export function latestPrices(db: Database): Map<number, { price: number; t: number }> {
  const out = new Map<number, { price: number; t: number }>();
  // SQLite returns the row of the MAX() for the bare columns.
  for (const row of db.prepare("SELECT item_id AS id, price, MAX(t) AS t FROM price_points WHERE in_market_scope(market) GROUP BY item_id").all() as Array<{ id: number; price: number; t: number }>) {
    out.set(row.id, { price: row.price, t: row.t });
  }
  return out;
}

function names(db: Database): Map<number, string> {
  const out = new Map<number, string>();
  for (const row of db.prepare("SELECT item_id AS id, name FROM item_names").all() as Array<{ id: number; name: string }>) out.set(row.id, row.name);
  return out;
}

/** Bonding 1 (binds when picked up) and 4 (quest item) can never be sold. */
const NEVER_SOLD = new Set([1, 4]);

/**
 * One line per item and place of every owner of the server shown, with the auction house price of
 * one at the last scan and the total. Bound and soulbound units are left out (they cannot be sold).
 */
export function inventoryView(db: Database): InventoryView {
  const prices = latestPrices(db);
  const itemNames = names(db);
  const chars = new Map((db.prepare("SELECT key, name, surname, class, last_seen AS lastSeen FROM characters").all() as Array<{
    key: string; name: string; surname: string | null; class: string | null; lastSeen: number | null;
  }>).map((c) => [c.key, c]));
  const partAt = new Map((db.prepare("SELECT owner, source, at FROM inventory_parts WHERE in_scope(owner)").all() as Array<{
    owner: string; source: InventorySource; at: number | null;
  }>).map((p) => [`${p.owner}|${p.source}`, p.at]));
  const items = db.prepare("SELECT owner, source, item_id AS itemId, count, bound FROM inventory_items WHERE in_scope(owner)").all() as Array<{
    owner: string; source: InventorySource; itemId: number; count: number; bound: number;
  }>;
  const mail = db.prepare("SELECT owner, at, gold FROM mail_summaries WHERE in_scope(owner) AND gold > 0").all() as Array<{
    owner: string; at: number | null; gold: number;
  }>;

  const owners = new Map<string, InventoryOwner>();
  const ownerOf = (key: string): void => {
    if (owners.has(key)) return;
    const c = chars.get(key);
    const kind: InventoryOwner["kind"] = key === "account" ? "account" : key.startsWith("guild:") ? "guild" : "character";
    owners.set(key, {
      owner: key,
      kind,
      name: kind === "guild" ? key.slice(6) : kind === "account" ? "" : c ? (c.surname ? `${c.name} ${c.surname}` : c.name) : key,
      class: c?.class ?? null,
      lastSeen: c?.lastSeen ?? null,
    });
  };

  const rows: InventoryRow[] = [];
  let bound = 0;
  let priceAt: number | null = null;
  for (const r of items) {
    const facts = itemFacts(r.itemId);
    const neverSold = facts !== null && NEVER_SOLD.has(facts.bonding);
    const quantity = neverSold ? 0 : Math.max(0, r.count - (r.bound ?? 0));
    bound += r.count - quantity;
    if (quantity === 0) continue;
    ownerOf(r.owner);
    const price = prices.get(r.itemId);
    if (price && (priceAt === null || price.t > priceAt)) priceAt = price.t;
    rows.push({
      owner: r.owner,
      source: r.source,
      itemId: r.itemId,
      name: itemNames.get(r.itemId) ?? facts?.name ?? null,
      quantity,
      unit: price?.price ?? null,
      total: price ? price.price * quantity : null,
      at: partAt.get(`${r.owner}|${r.source}`) ?? null,
    });
  }
  for (const m of mail) {
    ownerOf(m.owner);
    rows.push({ owner: m.owner, source: "mail", itemId: null, name: null, quantity: 1, unit: m.gold, total: m.gold, at: m.at });
  }
  rows.sort((a, b) => (b.total ?? -1) - (a.total ?? -1) || b.quantity - a.quantity);
  const ownerList = [...owners.values()].sort((a, b) =>
    a.kind === b.kind ? a.name.localeCompare(b.name) : a.kind === "character" ? -1 : b.kind === "character" ? 1 : a.kind.localeCompare(b.kind));
  return { owners: ownerList, rows, priceAt, bound };
}

interface DisenchantPayload {
  t?: number;
  char?: string;
  itemID?: number;
  name?: string;
  paid?: number;
  source?: string;
  mats?: Array<{ itemID?: number; name?: string; qty?: number; sold?: number; soldGold?: number }>;
}

export function disenchantView(db: Database, q: PeriodQuery): DisenchantView {
  const prices = latestPrices(db);
  const itemNames = names(db);
  const parts: string[] = ["e.kind = 'disenchant'", "in_scope(e.character_key)"];
  const params: Array<number | string> = [];
  if (q.from !== null) {
    parts.push("e.occurred_at >= ?");
    params.push(q.from);
  }
  if (q.to !== null) {
    parts.push("e.occurred_at < ?");
    params.push(q.to);
  }
  if (q.character) {
    parts.push("e.character_key = ?");
    params.push(q.character);
  }
  const raw = db.prepare(
    `SELECT e.id, e.occurred_at AS at, e.character_key AS characterKey, c.name AS characterName, e.payload
     FROM events e LEFT JOIN characters c ON c.key = e.character_key
     WHERE ${parts.join(" AND ")} ORDER BY e.occurred_at DESC`,
  ).all(...params) as Array<{ id: string; at: number | null; characterKey: string | null; characterName: string | null; payload: string }>;

  const summary = { count: 0, bought: 0, found: 0, unknown: 0, paid: 0, sold: 0, unsold: 0, real: 0, estimate: 0 };
  const rows: DisenchantRow[] = raw.map((r) => {
    const p = JSON.parse(r.payload) as DisenchantPayload;
    const origin: DisenchantOrigin = p.source === "AH" ? "BOUGHT" : p.source === "FOUND" ? "FOUND" : "UNKNOWN";
    // Only a purchase has a cost. FOUND cost nothing, but "nothing" is shown as "-----", not 0.
    const cost = origin === "BOUGHT" && typeof p.paid === "number" && p.paid > 0 ? p.paid : null;
    let unsoldKnown = true;
    const mats = (Array.isArray(p.mats) ? p.mats : []).map((m) => {
      const qty = Math.max(0, Math.floor(m.qty ?? 0));
      const sold = Math.min(qty, Math.max(0, Math.floor(m.sold ?? 0)));
      const itemId = typeof m.itemID === "number" ? m.itemID : null;
      const price = itemId !== null ? prices.get(itemId) : undefined;
      const left = qty - sold;
      const unsoldValue = left === 0 ? 0 : price ? Math.floor(price.price * (1 - AH_CUT) * left) : null;
      if (unsoldValue === null) unsoldKnown = false;
      return { itemId, name: m.name ?? (itemId !== null ? itemNames.get(itemId) ?? null : null), qty, sold, soldGold: Math.max(0, Math.floor(m.soldGold ?? 0)), unsoldValue };
    });
    const sold = mats.reduce((s, m) => s + m.soldGold, 0);
    const unsoldValue = unsoldKnown ? mats.reduce((s, m) => s + (m.unsoldValue ?? 0), 0) : null;
    const real = origin === "UNKNOWN" ? null : sold - (cost ?? 0);
    const estimate = real === null || unsoldValue === null ? null : real + unsoldValue;
    summary.count++;
    if (origin === "BOUGHT") summary.bought++;
    else if (origin === "FOUND") summary.found++;
    else summary.unknown++;
    summary.paid += cost ?? 0;
    summary.sold += sold;
    summary.unsold += unsoldValue ?? 0;
    summary.real += real ?? 0;
    summary.estimate += estimate ?? 0;
    return {
      id: r.id,
      at: r.at,
      characterKey: r.characterKey,
      characterName: r.characterName,
      itemId: typeof p.itemID === "number" ? p.itemID : null,
      itemName: p.name ?? (typeof p.itemID === "number" ? itemNames.get(p.itemID) ?? null : null),
      origin,
      cost,
      mats,
      sold,
      unsoldValue,
      real,
      estimate,
    };
  });
  return { rows, summary };
}
