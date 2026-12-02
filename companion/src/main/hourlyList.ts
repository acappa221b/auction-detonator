/**
 * The "Hour by hour" view of the Search screen (docs/PLANO-GRAFICO-HORARIO.md, phase 3, C16): your
 * items (on your lists, in your auctions, in your bags and banks) with the price now against the usual
 * price of this hour, their 24-hour pattern and what the weekly reset does to them.
 *
 * One item's pattern costs about 15 ms (main/hourly.ts, the shared engine), so not every item of the
 * auction house: only yours (at most MAX_ITEMS), one at a time with a pause between them (the app never
 * freezes), and each kept for the hour (KEEP_MS).
 */
import type { Database } from "./db/database";
import type { HourlyListRow, HourlyListView } from "../common/api";
import type { HouseStore } from "./houses";
import { itemHourly } from "./hourly";
import { pickMarket } from "./market";

export const MAX_ITEMS = 150;
const KEEP_MS = 3_600_000;
const HOUR = 3600;
const DAY = 86_400;

const kept = new Map<string, { at: number; row: HourlyListRow }>();

/** Your items: on a list, in an auction or in bags, banks, mail and guild banks (the server picked at the top). */
export function yourItems(db: Database): number[] {
  const rows = db.prepare(
    `SELECT item_id AS id FROM item_list_items
     UNION SELECT item_id FROM owned_auctions WHERE item_id IS NOT NULL AND in_scope(owner)
     UNION SELECT item_id FROM inventory_items WHERE in_scope(owner)
     LIMIT ?`,
  ).all(MAX_ITEMS * 2) as Array<{ id: number }>;
  return [...new Set(rows.map((r) => r.id).filter((id) => Number.isInteger(id) && id > 0))].slice(0, MAX_ITEMS);
}

/** One item's row: the pattern of main/hourly.ts made small. */
export function hourlyRow(
  db: Database, itemId: number, market: string | null, clock: "pc" | "realm", cloudOpen: boolean, houses?: HouseStore,
  now: () => number = Date.now, demoHouse = false,
): HourlyListRow {
  const view = itemHourly(db, itemId, market, clock, cloudOpen, houses, now, demoHouse);
  const p = view.pattern;
  const name = (db.prepare("SELECT name FROM item_names WHERE item_id = ?").get(itemId) as { name: string } | undefined)?.name ?? null;
  const last = view.points[view.points.length - 1];
  const vsUsual = view.now && view.now.usual ? Math.log(view.now.price / view.now.usual) : null;
  const effects = p.resets.map((r) => r.effect).sort((a, b) => a - b);
  const middle = effects.length ? (effects.length % 2 ? effects[effects.length >> 1] : (effects[effects.length / 2 - 1] + effects[effects.length / 2]) / 2) : null;
  return {
    itemId,
    name,
    source: view.source,
    price: last?.v ?? null,
    at: last?.t ?? null,
    vsUsual,
    usualWeekday: last ? (((Math.floor((last.t + last.o) / DAY) + 4) % 7) + 7) % 7 : null,
    usualHour: last ? Math.floor((((last.t + last.o) % DAY) + DAY) % DAY / HOUR) : null,
    hours: p.hours.map((s) => (Number.isFinite(s.median) ? s.median : null)),
    gate: p.gate,
    cheapest: p.gate === "ok" && p.cheapest ? { start: p.cheapest.start, dev: p.cheapest.dev } : null,
    dearest: p.gate === "ok" && p.dearest ? { start: p.dearest.start, dev: p.dearest.dev } : null,
    resetUp: p.resetUp,
    resetTotal: p.resets.length,
    resetEffect: middle,
  };
}

/** Every item of yours, worked out one at a time (a pause between items), each kept for the hour. */
export async function yourItemsHourly(
  db: Database, marketKey: string | null, clock: "pc" | "realm", cloudOpen: boolean, houses?: HouseStore,
  now: () => number = Date.now, demoHouse = (_id: number) => false,
): Promise<HourlyListView> {
  const market = pickMarket(db, marketKey, cloudOpen);
  const ids = yourItems(db);
  const rows: HourlyListRow[] = [];
  const at = now();
  for (const [key, value] of kept) if (at - value.at > KEEP_MS) kept.delete(key);
  for (const itemId of ids) {
    const key = `${market}|${clock}|${cloudOpen ? 1 : 0}|${itemId}`;
    const held = kept.get(key);
    if (held) {
      rows.push(held.row);
      continue;
    }
    const row = hourlyRow(db, itemId, market, clock, cloudOpen, houses, now, demoHouse(itemId));
    kept.set(key, { at, row });
    rows.push(row);
    await new Promise((resolve) => setImmediate(resolve));
  }
  return { market, rows: rows.filter((r) => r.source !== null), total: ids.length, max: MAX_ITEMS };
}

/** Forget the kept rows (new data came in, or a test). */
export function forgetHourlyRows(): void {
  kept.clear();
}
