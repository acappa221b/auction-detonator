/**
 * The auction house heatmap of the Painel (17/11/2026, owner's request): what is traded the most at
 * the auction house of a market, by item class and subclass (Trade Goods > Herb), with the change of
 * the price. Each box is as big as the gold that went through it; its color is how its prices moved.
 *
 * Where the numbers come from, best first:
 *   "house": the market's own auction house, read every hour (houses.ts, with the cloud open): the
 *            units that left it from one hour to the next, at the price of the hour before, over the
 *            last `days` days. Bought or taken back: the list does not say which, so it is "traded,
 *            or so it seems". The change: the price of the last day against the day `days` ago.
 *   "scans": the player's own scans: the sales the addon estimated (sold_days) over the same days,
 *            else the gold on sale in the newest scan; the change from the typical prices of the days.
 */
import type { HeatClass, HeatItem, HeatSub, MarketHeatmap } from "../common/api";
import type { Database } from "./db/database";
import { houseOfMarket, type HouseStore } from "./houses";
import { itemFacts } from "./items";
import { listMarkets, pickMarket } from "./market";

const DAY = 86_400;
/** Items shown per subclass, busiest first. */
export const HEAT_ITEMS = 25;
/** One item's price change counts at most this much (a price that went from 1c to 50g says nothing). */
const CHANGE_CAP = 5;

interface Row {
  id: number;
  value: number;
  units: number;
  price: number;
  change: number | null;
}

function changeOf(now: number, then: number): number | null {
  if (!(now > 0) || !(then > 0)) return null;
  return Math.max(-1, Math.min(CHANGE_CAP, now / then - 1));
}

/** The change of a group: each item's change, weighed by its gold. */
function weighed(rows: Array<{ value: number; change: number | null }>): number | null {
  let sum = 0;
  let weight = 0;
  for (const row of rows) {
    if (row.change === null || !(row.value > 0)) continue;
    sum += row.change * row.value;
    weight += row.value;
  }
  return weight > 0 ? sum / weight : null;
}

function fromHouse(db: Database, store: HouseStore, market: string, days: number): { rows: Row[]; at: number; metric: MarketHeatmap["metric"] } | null {
  const mapped = houseOfMarket(db, `forever:${market}`);
  if (!mapped) return null;
  const series = store.series(mapped.region, mapped.house);
  if (!series || series.newestAt() === 0) return null;
  const activity = series.activity(days * 24);
  const rows: Row[] = [];
  let traded = 0;
  for (const [key, a] of activity) {
    const id = Number(key);
    if (!Number.isInteger(id) || id <= 0) continue;
    traded += a.gold;
    rows.push({ id, value: a.gold, units: a.units, price: Math.round(a.now), change: changeOf(a.now, a.then) });
  }
  if (traded > 0) return { rows: rows.filter((r) => r.value > 0), at: series.newestAt(), metric: "traded" };
  // One reading only (a house just found): what is on sale now.
  const onSale: Row[] = [];
  for (const [key, a] of activity) {
    const id = Number(key);
    if (Number.isInteger(id) && id > 0 && a.onSale > 0) onSale.push({ id, value: a.onSale, units: a.unitsNow, price: Math.round(a.now), change: null });
  }
  return { rows: onSale, at: series.newestAt(), metric: "onSale" };
}

function fromScans(db: Database, market: string, days: number, now: number): { rows: Row[]; at: number | null; metric: MarketHeatmap["metric"] } {
  const today = Math.floor(now / DAY);
  const typical = (from: number, to: number): Map<number, number> => new Map(
    (db.prepare("SELECT item_id AS id, AVG(avg) AS a FROM price_days WHERE market = ? AND day > ? AND day <= ? GROUP BY item_id")
      .all(market, from, to) as Array<{ id: number; a: number }>).map((r) => [r.id, r.a]),
  );
  const recent = typical(today - 1, today);
  const before = typical(today - days - 1, today - days);
  const sold = db.prepare(
    "SELECT item_id AS id, SUM(units) AS units, SUM(total) AS total FROM sold_days WHERE market = ? AND day > ? GROUP BY item_id",
  ).all(market, today - days) as Array<{ id: number; units: number; total: number }>;
  const at = (db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?").get(market) as { t: number | null }).t;
  if (sold.some((s) => s.total > 0)) {
    return {
      rows: sold.filter((s) => s.total > 0).map((s) => ({
        id: s.id, value: s.total, units: s.units, price: Math.round(recent.get(s.id) ?? s.total / Math.max(1, s.units)),
        change: changeOf(recent.get(s.id) ?? 0, before.get(s.id) ?? 0),
      })),
      at, metric: "traded",
    };
  }
  if (!at) return { rows: [], at: null, metric: "onSale" };
  // The newest scan (its points are within 15 minutes of the newest one): the gold on sale.
  const scan = db.prepare(
    "SELECT item_id AS id, price, quantity, MAX(t) AS t FROM price_points WHERE market = ? AND t >= ? GROUP BY item_id",
  ).all(market, at - 900) as Array<{ id: number; price: number; quantity: number }>;
  return {
    rows: scan.filter((r) => r.price > 0 && r.quantity > 0).map((r) => ({
      id: r.id, value: r.price * r.quantity, units: r.quantity, price: r.price,
      change: changeOf(recent.get(r.id) ?? 0, before.get(r.id) ?? 0),
    })),
    at, metric: "onSale",
  };
}

export function marketHeatmap(
  db: Database, marketKey: string | null, withCommunity: boolean, houses?: HouseStore, days = 7, now: () => number = Date.now,
): MarketHeatmap {
  const markets = listMarkets(db, withCommunity).map((m) => m.key);
  const market = pickMarket(db, marketKey, withCommunity);
  const empty: MarketHeatmap = { market, markets, source: "none", metric: "traded", days, at: null, total: 0, classes: [] };
  if (!market) return empty;
  const house = withCommunity && houses ? fromHouse(db, houses, market, days) : null;
  const picked = house && house.rows.length > 0 ? { ...house, source: "house" as const } : { ...fromScans(db, market, days, Math.floor(now() / 1000)), source: "scans" as const };
  if (picked.rows.length === 0) return { ...empty, at: picked.at ?? null };

  const names = new Map((db.prepare("SELECT item_id AS id, name FROM item_names").all() as Array<{ id: number; name: string }>).map((r) => [r.id, r.name]));
  const subs = new Map<string, { classId: number; subclassId: number; rows: Row[] }>();
  for (const row of picked.rows) {
    const facts = itemFacts(row.id);
    const classId = facts?.classId ?? -1;
    const subclassId = facts ? facts.subclassId : -1;
    const key = `${classId}:${subclassId}`;
    let sub = subs.get(key);
    if (!sub) subs.set(key, (sub = { classId, subclassId, rows: [] }));
    sub.rows.push(row);
  }
  const classes = new Map<number, HeatClass>();
  for (const sub of subs.values()) {
    sub.rows.sort((a, b) => b.value - a.value);
    const value = sub.rows.reduce((s, r) => s + r.value, 0);
    const items: HeatItem[] = sub.rows.slice(0, HEAT_ITEMS).map((r) => ({
      id: r.id, name: names.get(r.id) ?? itemFacts(r.id)?.name ?? `#${r.id}`, value: r.value, units: r.units, price: r.price, change: r.change,
    }));
    const heat: HeatSub = { classId: sub.classId, subclassId: sub.subclassId, value, change: weighed(sub.rows), count: sub.rows.length, items };
    let group = classes.get(sub.classId);
    if (!group) classes.set(sub.classId, (group = { classId: sub.classId, value: 0, change: null, subs: [] }));
    group.subs.push(heat);
    group.value += value;
  }
  const list = [...classes.values()];
  for (const group of list) {
    group.subs.sort((a, b) => b.value - a.value);
    group.change = weighed(group.subs);
  }
  list.sort((a, b) => b.value - a.value);
  return {
    market, markets, source: picked.source, metric: picked.metric, days, at: picked.at ?? null,
    total: list.reduce((s, c) => s + c.value, 0), classes: list,
  };
}
