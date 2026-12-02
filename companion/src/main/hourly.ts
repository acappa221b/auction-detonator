/**
 * The hourly charts of an item page (docs/PLANO-GRAFICO-HORARIO.md, phase 2, 02/12/2026).
 *
 * The data: the market's own auction house, read every hour (with the cloud open: houses.ts keeps the
 * last 720 hours in memory, the market price and the units on sale), else your own scans of the last 30
 * days (one price per hour: the last one you saw). The math is the shared engine
 * (packages/shared/src/hourly.ts), the same as the addon's.
 *
 * The clock: the PC's, or the realm's (setting hourlyClock), as the game told the addon (table
 * realm_clocks, migration 22), moved through summer time. The weeks start at the weekly reset the
 * game told the addon, else at the region's table.
 *
 * The day x hour map (C4) comes from the house's long grid (13 weeks, phase 6: houses.ts, grid.ts)
 * when the grid has more weeks than the 30 days: longGrid().
 */
import {
  HOURLY_LIMITS, WEEKLY_RESETS, calendarDays, dstShift, hasUsualAt, hourlyPattern, medianOf, pcOffset, resetBefore, unitsProfile,
  type HourlyOptions, type HourlyPattern,
} from "@apedo/shared";
import type { Database } from "./db/database";
import type { HourlyView } from "../common/api";
import { houseItemGrid, houseItemPoints, type HouseStore } from "./houses";
import { pickMarket } from "./market";

const HOUR = 3600;
const DAY = 86_400;
const WEEK = 7 * DAY;
/** Fewer hours than this: no hourly charts (a day and a half). */
export const MIN_HOURS = 36;

interface RealmRow {
  region: string;
  offset: number | null;
  reset: number | null;
  seen: number;
}

/** The newest clock and the newest reset of a region's realms (realm_clocks). */
function realmOf(db: Database, region: string): { clock: RealmRow | null; reset: number | null } {
  const clock = db.prepare(
    "SELECT region, offset, reset, seen FROM realm_clocks WHERE region = ? AND offset IS NOT NULL ORDER BY seen DESC LIMIT 1",
  ).get(region) as RealmRow | undefined;
  const reset = db.prepare(
    "SELECT reset FROM realm_clocks WHERE region = ? AND reset IS NOT NULL ORDER BY seen DESC LIMIT 1",
  ).get(region) as { reset: number } | undefined;
  return { clock: clock ?? null, reset: reset?.reset ?? null };
}

/** The realm's clock at moment t: the offset read in the game moved through summer time (Data/Realm.lua does the same). */
export function realmOffsetAt(row: RealmRow, t: number): number {
  const offset = row.offset ?? 0;
  const standard = dstShift(row.region, row.seen, offset - HOUR) > 0 ? offset - HOUR : offset;
  return standard + dstShift(row.region, t, standard);
}

/** One price per hour of your own scans of a market (the last one seen in each hour), last 30 days. */
function scanHours(db: Database, market: string, itemId: number, since: number): Array<{ t: number; v: number; q: number }> {
  const rows = db.prepare(
    "SELECT t, price, quantity FROM price_points WHERE market = ? AND item_id = ? AND t >= ? ORDER BY t",
  ).all(market, itemId, since) as Array<{ t: number; price: number; quantity: number }>;
  const byHour = new Map<number, { t: number; v: number; q: number }>();
  for (const r of rows) {
    if (r.price > 0) byHour.set(Math.floor(r.t / HOUR), { t: Math.floor(r.t / HOUR) * HOUR, v: r.price, q: r.quantity });
  }
  return [...byHour.values()];
}

/**
 * The clock and the weekly reset of a market's region: the PC's clock, or the realm's (as the game told
 * the addon, moved through summer time), and the reset the game told the addon, else the region's table.
 */
export function clockOf(db: Database, market: string | null, clock: "pc" | "realm"): {
  region: string; options: HourlyOptions; offset: (t: number) => number; useRealm: boolean; realmClockKnown: boolean; resetFromGame: boolean;
} {
  const region = (market?.split(":")[0] ?? "us").toLowerCase();
  const realm = realmOf(db, region);
  const useRealm = clock === "realm" && realm.clock !== null;
  const offset = (t: number): number => (useRealm && realm.clock ? realmOffsetAt(realm.clock, t) : pcOffset(t));
  const options: HourlyOptions = { offset, reset: WEEKLY_RESETS[region] ?? WEEKLY_RESETS.us, resetAnchor: realm.reset };
  return { region, options, offset, useRealm, realmClockKnown: realm.clock !== null, resetFromGame: realm.reset !== null };
}

/**
 * `demoHouse` (the UI harness only, never the installed app: index.ts): your scans stand in for the
 * auction house, so the screens with the units (cards, units gone) can be checked without the cloud.
 */
export function itemHourly(
  db: Database, itemId: number, marketKey: string | null, clock: "pc" | "realm", cloudOpen: boolean, houses?: HouseStore,
  now: () => number = Date.now, demoHouse = false,
): HourlyView {
  const market = pickMarket(db, marketKey, cloudOpen);
  const { region, options, offset, useRealm, realmClockKnown, resetFromGame } = clockOf(db, market, clock);
  const since = Math.floor(now() / 1000) - 30 * DAY;

  let source: HourlyView["source"] = null;
  let raw: Array<{ t: number; v: number; q: number }> = [];
  const house = cloudOpen && houses && market ? houseItemPoints(db, houses, `forever:${market}`, itemId) : null;
  if (house && house.length >= MIN_HOURS) {
    source = "house";
    raw = house.filter((p) => p.t >= since).map((p) => ({ t: p.t, v: p.price, q: p.quantity }));
  } else if (market) {
    const own = scanHours(db, market, itemId, since);
    if (own.length >= MIN_HOURS) {
      source = demoHouse ? "house" : "scans";
      raw = own;
    }
  }
  const points = raw.map((p) => ({ ...p, o: offset(p.t) }));
  let pattern = hourlyPattern(points, options);
  let longWeeks: number | null = null;
  const long = source === "house" && houses && market ? houseItemGrid(db, houses, `forever:${market}`, itemId) : null;
  if (long && long.weeks > pattern.weeks) {
    pattern = longGrid(pattern, long, offset(Math.floor(now() / 1000)));
    longWeeks = long.weeks;
  }
  const resets: number[] = [];
  if (points.length > 0) {
    const first = points[0].t;
    for (let r = resetBefore(points[points.length - 1].t, options.reset, options.resetAnchor); r >= first; r -= WEEK) resets.unshift(r);
  }
  let nowView: HourlyView["now"] = null;
  const last = points[points.length - 1];
  if (last) {
    const week = points.filter((p) => p.t > last.t - WEEK).map((p) => p.v);
    const reference = medianOf(week);
    const usual = hasUsualAt(pattern, last.t, last.o) && Number.isFinite(reference)
      ? Math.round(reference * Math.exp(pattern.grid[localWeekday(last.t, last.o)][localHour(last.t, last.o)].value))
      : null;
    nowView = { t: last.t, price: last.v, usual };
  }
  return {
    source,
    market,
    clock: useRealm ? "realm" : "pc",
    realmClockKnown,
    resetFromGame,
    region,
    points,
    pattern,
    units: source === "house" ? unitsProfile(points, offset) : null,
    longWeeks,
    calendar: calendarDays(points, options),
    resets,
    now: nowView,
  };
}

/**
 * The day x hour map from the house's long grid: each UTC cell moved to the clock shown (`offset`, now),
 * pulled toward the hour and day profiles as the engine does (HOURLY_LIMITS.shrink). A cell the long
 * grid has no value for keeps the 30 days' one.
 */
export function longGrid(pattern: HourlyPattern, long: { values: number[]; counts: number[] }, offset: number): HourlyPattern {
  const shift = Math.round(offset / HOUR);
  const grid = pattern.grid.map((row, w) => row.map((cell, h) => {
    const utc = ((((w * 24 + h - shift) % 168) + 168) % 168);
    const raw = long.values[utc];
    if (!Number.isFinite(raw)) return cell;
    const n = long.counts[utc];
    const hour = pattern.hours[h].median;
    const day = pattern.weekdays[w].median;
    const expected = (Number.isFinite(hour) ? hour : 0) + (Number.isFinite(day) ? day : 0);
    return { n, raw, value: (n * raw + HOURLY_LIMITS.shrink * expected) / (n + HOURLY_LIMITS.shrink), thin: false };
  }));
  return { ...pattern, grid };
}

function localHour(t: number, o: number): number {
  const lt = t + o;
  return Math.floor((lt - Math.floor(lt / DAY) * DAY) / HOUR);
}

function localWeekday(t: number, o: number): number {
  return (((Math.floor((t + o) / DAY) + 4) % 7) + 7) % 7;
}
