/**
 * The prices of the WoW: Forever auction houses on this PC (10/11/2026). The server reads every
 * house from Blizzard's API about once an hour (backend/functions/src/houses.ts, formats in
 * packages/shared/src/houses.ts); this downloads the houses we play in and keeps their history:
 *
 *   <data folder>/houses/<region>/<house>/latest.json.gz        the newest price of every item
 *   <data folder>/houses/<region>/<house>/hours/<day>.json.gz   every reading of a day (30 days)
 *   <data folder>/houses/<region>/<house>/days/<month>.json.gz  one row per item per day (13 months)
 *   <data folder>/houses/<region>/<house>/grid.json.gz          the long grid: 13 weeks by hour of the week
 *
 * Each new table (about 100 KB) is added to the day's file here, as the server does, so the growing
 * day file is not downloaded again every hour. The server's own files fill what this PC missed:
 * today's once per run, an older day or month the first time something asks for it.
 *
 * Which house is which market of ours is not said by Blizzard: a market's house is the one whose
 * prices match the newest scan the player made there (house_markets).
 *
 * The game gets all of it: the data addon carries the newest price of every item and its price in
 * each of the last 720 hours (30 days), so the charts in game always show the last 30 days
 * (houseHistoryForAddon). For that, the 30 days of a market's house are downloaded once, when the
 * house is first followed, and kept up to date from then on.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";
import {
  addHour, DAY_WIDTH, dayBefore, encodeSlots, GRID_PATHS, gridForAddon, HOUR_WIDTH, isHouseGrid, readGridItem, HOUSE_LIMITS, HOUSE_PATHS, houseDay, houseMonth, isHouseDays, isHouseHours, isHouseIndex, isHouseRegion,
  isHouseTable, monthBefore, setDay, splitMarketId, type DataAddonHistory, type DataAddonMarket, type HouseDays, type HouseFaction, type HouseHours,
  type DataAddonGrid, type HouseGrid, type HouseIndex, type HouseRegion, type HouseTable,
} from "@apedo/shared";
import type { Database } from "./db/database";
import type { Logger } from "./logger";

/** The part of the cloud client this needs (the tests use a fake one). */
export interface HouseDownloader {
  download(path: string, maxBytes: number): Promise<Uint8Array | null>;
}

/**
 * The long grid of a house (phase 6): asked again every 6 hours (the server makes it about once a day).
 * The game gets it from 5 weeks on (its own 30 days have about 4), for at most `addonItems` items: the
 * ones with the most gold leaving the house.
 */
export const HOUSE_GRID = { refreshSeconds: 6 * 3600, addonMinWeeks: 5, addonItems: 2000 } as const;

const MAX_GZIP_BYTES = 48 * 1024 * 1024;
const MAX_JSON_BYTES = 256 * 1024 * 1024;

export const HOUSE_MATCH = {
  /** A house is a market's only when this many items of the scan are on sale there... */
  minCommon: 200,
  /** ...this share of them at the very same lowest price... */
  minShare: 0.3,
  /** ...and that share is this many times the next house's. */
  minLead: 1.5,
  /** The scan and the house's list must be at most this far apart. */
  maxGapSeconds: 24 * 3600,
  /** A match this old is checked again with the next new scan. */
  recheckSeconds: 7 * 86_400,
};

/** The region and faction of a community market ("forever:US:normal:Horde"), or null when it has no house. */
export function houseTarget(marketId: string): { region: HouseRegion; faction: HouseFaction } | null {
  const split = splitMarketId(marketId);
  if (!split || split.flavor !== "forever") return null;
  const parts = split.marketKey.split(":");
  if (parts.length !== 3) return null;
  const region = parts[0].toLowerCase();
  const faction = parts[2];
  if (!isHouseRegion(region) || (faction !== "Alliance" && faction !== "Horde" && faction !== "Neutral")) return null;
  return { region, faction };
}

/** The history the game gets: one price per hour for 30 days. */
export const ADDON_HISTORY = { slots: 720, step: 3600 } as const;

/** Prices the player saw in the own scans, by item: [hour (unix time / 3600), price]. */
export type OwnHours = Map<string, Array<[number, number]>>;

/**
 * The market price and the units on sale of every plain item of one house in each of the last 720
 * hours, kept in memory (about 27 MB for a big house): built once per run from the hour files, then
 * each new table is added. A ring: the hour h lives at h % slots.
 */
export class HouseSeries {
  private readonly values = new Map<string, { price: Int32Array; units: Int32Array }>();
  /** The newest hour written (unix time / 3600); 0 while empty. */
  private newest = 0;

  /** One reading: the items on sale, their market price and their units. Readings older than the window are ignored. */
  add(at: number, rows: Iterable<[string, number, number]>): void {
    const { slots, step } = ADDON_HISTORY;
    const hour = Math.floor(at / step);
    if (this.newest > 0 && hour <= this.newest - slots) return;
    if (hour > this.newest) {
      // The hours between the last reading and this one: nothing was read, nothing is shown.
      const from = this.newest === 0 ? hour - slots + 1 : Math.max(this.newest + 1, hour - slots + 1);
      if (this.newest > 0) {
        for (const ring of this.values.values()) {
          for (let h = from; h <= hour; h++) {
            ring.price[h % slots] = 0;
            ring.units[h % slots] = 0;
          }
        }
      }
      this.newest = hour;
    }
    for (const [key, price, units] of rows) {
      if (!(price > 0)) continue;
      let ring = this.values.get(key);
      if (!ring) this.values.set(key, (ring = { price: new Int32Array(slots), units: new Int32Array(slots) }));
      ring.price[hour % slots] = Math.min(price, 2_147_483_647);
      ring.units[hour % slots] = Math.min(Math.max(0, units), 2_147_483_647);
    }
  }

  /** When the first slot starts (unix seconds), or 0 while empty. */
  start(): number {
    return this.newest > 0 ? (this.newest - ADDON_HISTORY.slots + 1) * ADDON_HISTORY.step : 0;
  }

  /**
   * Every item's slots as text, oldest hour first (encodeSlots). An item never on sale is left out.
   * `own`: prices of the player's own scans; they fill the hours the house has no price for (the
   * days before the server started to read it, above all).
   */
  encode(own?: OwnHours): Record<string, string> {
    const { slots } = ADDON_HISTORY;
    const out: Record<string, string> = {};
    const first = this.newest - slots + 1;
    const line = new Int32Array(slots);
    const fill = (key: string): void => {
      for (const [hour, price] of own?.get(key) ?? []) {
        const k = hour - first;
        if (k >= 0 && k < slots && line[k] === 0 && price > 0) line[k] = Math.min(price, 2_147_483_647);
      }
    };
    for (const [key, ring] of this.values) {
      for (let k = 0; k < slots; k++) line[k] = ring.price[(first + k) % slots];
      fill(key);
      const text = encodeSlots(line);
      if (text !== "") out[key] = text;
    }
    // An item the house never had on sale in the window, but the player's scans did.
    for (const key of own?.keys() ?? []) {
      if (this.values.has(key)) continue;
      line.fill(0);
      fill(key);
      const text = encodeSlots(line);
      if (text !== "") out[key] = text;
    }
    return out;
  }

  /**
   * What each item did in the last `hours` hours (the Painel's heatmap): the units that left the
   * auction house from one reading to the next (bought, or taken back: the list does not say which)
   * and their gold at the price of the hour before, the price of the last day, the price of the day
   * `hours` ago, and what is on sale now.
   */
  activity(hours: number): Map<string, { gold: number; units: number; now: number; then: number; onSale: number; unitsNow: number }> {
    const { slots } = ADDON_HISTORY;
    const out = new Map<string, { gold: number; units: number; now: number; then: number; onSale: number; unitsNow: number }>();
    if (this.newest === 0) return out;
    const span = Math.max(2, Math.min(slots - 24, Math.floor(hours)));
    const first = this.newest - span + 1;
    const mean = (ring: { price: Int32Array }, from: number, to: number): number => {
      let sum = 0;
      let seen = 0;
      for (let h = from; h <= to; h++) {
        const price = ring.price[((h % slots) + slots) % slots];
        if (price > 0) {
          sum += price;
          seen++;
        }
      }
      return seen > 0 ? sum / seen : 0;
    };
    for (const [key, ring] of this.values) {
      let gold = 0;
      let units = 0;
      let lastPrice = 0;
      let lastUnits = 0;
      for (let h = first; h <= this.newest; h++) {
        const at = ((h % slots) + slots) % slots;
        const price = ring.price[at];
        const quantity = ring.units[at];
        if (price > 0 && lastPrice > 0 && quantity < lastUnits) {
          units += lastUnits - quantity;
          gold += (lastUnits - quantity) * lastPrice;
        }
        // An hour with nothing read (0) breaks the chain: units gone over a gap are not counted.
        lastPrice = price;
        lastUnits = price > 0 ? quantity : 0;
      }
      const at = this.newest % slots;
      const unitsNow = ring.price[at] > 0 ? ring.units[at] : 0;
      out.set(key, {
        gold, units, now: mean(ring, this.newest - 23, this.newest), then: mean(ring, first - 24, first - 1),
        onSale: unitsNow * ring.price[at], unitsNow,
      });
    }
    return out;
  }

  /** The newest hour read, unix seconds (0 while empty). */
  newestAt(): number {
    return this.newest * ADDON_HISTORY.step;
  }

  /** One item's readings, oldest first: the hour it was read in, its market price and its units. */
  points(key: string): Array<{ t: number; price: number; quantity: number }> {
    const { slots, step } = ADDON_HISTORY;
    const ring = this.values.get(key);
    const out: Array<{ t: number; price: number; quantity: number }> = [];
    if (!ring) return out;
    for (let hour = this.newest - slots + 1; hour <= this.newest; hour++) {
      const price = ring.price[hour % slots];
      if (price > 0) out.push({ t: hour * step, price, quantity: ring.units[hour % slots] });
    }
    return out;
  }
}

/**
 * The plain items of a reading with their market price and units (a random bonus has Blizzard's
 * number: left out). A table row and a reading of an hour file both have the market price second
 * and the units third.
 */
function* plainRows(items: Record<string, number[]>, width: number, index: number): Generator<[string, number, number]> {
  for (const key in items) {
    if (key.includes(":")) continue;
    const price = items[key][index * width + 1];
    if (price > 0) yield [key, price, items[key][index * width + 2]];
  }
}

const ownCache = new WeakMap<Database, Map<string, { newest: number; from: number; hours: OwnHours }>>();

/**
 * The prices of the player's own scans of a market (the addon's market key) since `from` (unix
 * seconds), by item and hour: the last price seen in each hour. Kept until a new scan comes in.
 */
export function ownScanHours(db: Database, marketKey: string, from: number): OwnHours {
  const newest = (db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?").get(marketKey) as { t: number | null }).t ?? 0;
  let cache = ownCache.get(db);
  if (!cache) ownCache.set(db, (cache = new Map()));
  const held = cache.get(marketKey);
  if (held && held.newest === newest && held.from === from) return held.hours;
  const hours: OwnHours = new Map();
  const rows = db.prepare("SELECT item_id AS id, t, price FROM price_points WHERE market = ? AND t >= ? ORDER BY t").all(marketKey, from) as Array<{ id: number; t: number; price: number }>;
  for (const row of rows) {
    const key = String(row.id);
    const hour = Math.floor(row.t / ADDON_HISTORY.step);
    const list = hours.get(key);
    if (!list) hours.set(key, [[hour, row.price]]);
    else if (list[list.length - 1][0] === hour) list[list.length - 1][1] = row.price;
    else list.push([hour, row.price]);
  }
  cache.set(marketKey, { newest, from, hours });
  return hours;
}

/** What a house folder remembers: the past days and months already taken from the server. */
interface Complete {
  hours: string[];
  days: string[];
}

/** The files of the houses in the data folder. */
export class HouseStore {
  private readonly cache = new Map<string, { stamp: number; value: unknown }>();
  private readonly seriesOf = new Map<string, HouseSeries>();

  constructor(private readonly dir: string) {}

  /** A Storage path ("houses/us/114/latest.json.gz") in the data folder. */
  private local(storagePath: string): string {
    return join(this.dir, ...storagePath.split("/").slice(1));
  }

  private read(storagePath: string): unknown {
    const path = this.local(storagePath);
    let stamp: number;
    try {
      stamp = statSync(path).mtimeMs;
    } catch {
      return null;
    }
    const held = this.cache.get(path);
    if (held && held.stamp === stamp) return held.value;
    let value: unknown;
    try {
      value = JSON.parse(gunzipSync(readFileSync(path), { maxOutputLength: MAX_JSON_BYTES }).toString("utf8"));
    } catch {
      value = null; // a broken file is as good as none: the next download replaces it
    }
    if (this.cache.size >= 12) this.cache.delete(this.cache.keys().next().value as string);
    this.cache.set(path, { stamp, value });
    return value;
  }

  private write(storagePath: string, value: unknown): void {
    const path = this.local(storagePath);
    mkdirSync(dirname(path), { recursive: true });
    const temp = `${path}.tmp`;
    writeFileSync(temp, gzipSync(JSON.stringify(value)));
    renameSync(temp, path);
    this.cache.delete(path);
  }

  latest(region: HouseRegion, house: number): HouseTable | null {
    const value = this.read(HOUSE_PATHS.latest(region, house));
    return isHouseTable(value) && value.region === region && value.house === house ? value : null;
  }

  hours(region: HouseRegion, house: number, day: string): HouseHours | null {
    const value = this.read(HOUSE_PATHS.hours(region, house, day));
    return isHouseHours(value) && value.region === region && value.house === house && value.day === day ? value : null;
  }

  days(region: HouseRegion, house: number, month: string): HouseDays | null {
    const value = this.read(HOUSE_PATHS.days(region, house, month));
    return isHouseDays(value) && value.region === region && value.house === house && value.month === month ? value : null;
  }

  grid(region: HouseRegion, house: number): HouseGrid | null {
    const value = this.read(GRID_PATHS.grid(region, house));
    return isHouseGrid(value) && value.region === region && value.house === house ? value : null;
  }

  saveGrid(grid: HouseGrid): void {
    this.write(GRID_PATHS.grid(grid.region, grid.house), grid);
  }

  saveLatest(table: HouseTable): void {
    this.write(HOUSE_PATHS.latest(table.region, table.house), table);
    // The series in memory follows: the day file just got the same reading.
    this.seriesOf.get(`${table.region}/${table.house}`)?.add(table.at, plainRows(table.items as Record<string, number[]>, 4, 0));
  }

  saveHours(file: HouseHours): void {
    this.write(HOUSE_PATHS.hours(file.region, file.house, file.day), file);
  }

  /** A day came from the server (readings this PC did not have): the series is built again when asked. */
  dropSeries(region: HouseRegion, house: number): void {
    this.seriesOf.delete(`${region}/${house}`);
  }

  /**
   * The last 720 hours of a house, from its hour files (read one at a time, not kept). Null before
   * the house has a table.
   */
  series(region: HouseRegion, house: number): HouseSeries | null {
    const key = `${region}/${house}`;
    const held = this.seriesOf.get(key);
    if (held) return held;
    const latest = this.latest(region, house);
    if (!latest) return null;
    const series = new HouseSeries();
    const lastDay = houseDay(latest.at);
    for (let back = HOUSE_LIMITS.hoursKeepDays; back >= 0; back--) {
      const day = dayBefore(lastDay, back);
      let file: unknown;
      try {
        file = JSON.parse(gunzipSync(readFileSync(this.local(HOUSE_PATHS.hours(region, house, day))), { maxOutputLength: MAX_JSON_BYTES }).toString("utf8"));
      } catch {
        continue; // no file of that day
      }
      if (!isHouseHours(file) || file.region !== region || file.house !== house) continue;
      const hours = file;
      hours.hours.forEach((t, index) => series.add(t, plainRows(hours.items, HOUR_WIDTH, index)));
    }
    this.seriesOf.set(key, series);
    return series;
  }

  saveDays(file: HouseDays): void {
    this.write(HOUSE_PATHS.days(file.region, file.house, file.month), file);
  }

  private completePath(region: HouseRegion, house: number): string {
    return join(this.dir, region, String(house), "complete.json");
  }

  complete(region: HouseRegion, house: number): Complete {
    try {
      const parsed = JSON.parse(readFileSync(this.completePath(region, house), "utf8")) as Partial<Complete>;
      const list = (value: unknown) => (Array.isArray(value) ? value.filter((v): v is string => typeof v === "string") : []);
      return { hours: list(parsed.hours), days: list(parsed.days) };
    } catch {
      return { hours: [], days: [] };
    }
  }

  markComplete(region: HouseRegion, house: number, kind: keyof Complete, name: string): void {
    const complete = this.complete(region, house);
    if (complete[kind].includes(name)) return;
    complete[kind] = [...complete[kind], name].sort();
    const path = this.completePath(region, house);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, JSON.stringify(complete), "utf8");
  }

  /** Removes the hour files older than hoursKeepDays and the month files older than daysKeepMonths. */
  prune(region: HouseRegion, house: number, today: string): number {
    let removed = 0;
    const sweep = (folder: string, keepFrom: string, kind: keyof Complete) => {
      let names: string[];
      try {
        names = readdirSync(this.local(folder));
      } catch {
        return;
      }
      for (const file of names) {
        const name = file.replace(/\.json\.gz$/, "");
        if (!/^\d{4}-\d{2}(-\d{2})?$/.test(name) || name >= keepFrom) continue;
        rmSync(join(this.local(folder), file), { force: true });
        removed++;
      }
      const complete = this.complete(region, house);
      const kept = complete[kind].filter((name) => name >= keepFrom);
      if (kept.length !== complete[kind].length) {
        complete[kind] = kept;
        writeFileSync(this.completePath(region, house), JSON.stringify(complete), "utf8");
      }
    };
    sweep(HOUSE_PATHS.hoursFolder(region, house), dayBefore(today, HOUSE_LIMITS.hoursKeepDays), "hours");
    sweep(HOUSE_PATHS.daysFolder(region, house), monthBefore(houseMonth(today), HOUSE_LIMITS.daysKeepMonths), "days");
    return removed;
  }

  has(region: HouseRegion, house: number): boolean {
    return existsSync(this.local(HOUSE_PATHS.latest(region, house)));
  }
}

export interface HouseOfMarket {
  market: string;
  region: HouseRegion;
  house: number;
  /** The share of the scan's prices that were the house's (0 to 1). */
  score: number;
  scanAt: number;
  matchedAt: number;
}

export function houseOfMarket(db: Database, marketId: string): HouseOfMarket | null {
  const row = db.prepare(
    "SELECT market, region, house, score, scan_at AS scanAt, matched_at AS matchedAt FROM house_markets WHERE market = ?",
  ).get(marketId) as { market: string; region: string; house: number; score: number; scanAt: number; matchedAt: number } | undefined;
  return row && isHouseRegion(row.region) ? { ...row, region: row.region } : null;
}

/** The newest scan of a market (the addon's market key): item -> lowest price, and when it was made. */
function newestScan(db: Database, marketKey: string): { at: number; items: Map<number, number> } | null {
  const newest = (db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?").get(marketKey) as { t: number | null }).t;
  if (!newest) return null;
  // One scan takes a few minutes: its points are within 15 minutes of the newest one.
  const rows = db.prepare(
    "SELECT item_id AS id, price, MAX(t) AS t FROM price_points WHERE market = ? AND t >= ? GROUP BY item_id",
  ).all(marketKey, newest - 900) as Array<{ id: number; price: number }>;
  const items = new Map<number, number>();
  for (const row of rows) items.set(row.id, row.price);
  return { at: newest, items };
}

/** How many items of a scan a house has on sale, and how many at the scan's own lowest price. */
export function matchScan(scan: Map<number, number>, table: HouseTable): { common: number; exact: number } {
  let common = 0;
  let exact = 0;
  for (const [id, price] of scan) {
    const row = table.items[String(id)];
    if (!row || !(row[0] > 0)) continue;
    common++;
    if (row[0] === price) exact++;
  }
  return { common, exact };
}

/** The house prices of a market as the data addon carries a market: item -> [price, seen at, units, listings]. */
export function houseMarketForAddon(db: Database, store: HouseStore, marketId: string): DataAddonMarket | null {
  const mapped = houseOfMarket(db, marketId);
  if (!mapped) return null;
  const table = store.latest(mapped.region, mapped.house);
  if (!table) return null;
  const items: DataAddonMarket["items"] = {};
  for (const [key, row] of Object.entries(table.items)) {
    // The plain item only: a random bonus has Blizzard's number here, not the game's (shared/houses.ts).
    if (key.includes(":") || !(row[1] > 0)) continue;
    items[key] = [row[1], table.at, row[2], row[3]];
  }
  return { t: table.at, items, src: "house" };
}

/**
 * The last 720 hours of a market's house as the data addon carries them, or null without a house.
 * Blizzard's API has only the list of now, never the past: the hours before the server started to
 * read the house (and any hour it missed) carry the price the player's own scan saw then.
 */
export function houseHistoryForAddon(db: Database, store: HouseStore, marketId: string): DataAddonHistory | null {
  const mapped = houseOfMarket(db, marketId);
  const split = splitMarketId(marketId);
  if (!mapped || !split) return null;
  const series = store.series(mapped.region, mapped.house);
  if (!series || series.start() === 0) return null;
  const own = ownScanHours(db, split.marketKey, series.start());
  return { t0: series.start(), step: ADDON_HISTORY.step, slots: ADDON_HISTORY.slots, items: series.encode(own) };
}

/**
 * The long grid of a market's house as the data addon carries it, or null (no grid, or fewer weeks than
 * the game's own 30 days). At most HOUSE_GRID.addonItems items, the ones with the most gold leaving.
 */
export function houseGridForAddon(db: Database, store: HouseStore, marketId: string): DataAddonGrid | null {
  const mapped = houseOfMarket(db, marketId);
  if (!mapped) return null;
  const grid = store.grid(mapped.region, mapped.house);
  if (!grid || grid.weeks.length < HOUSE_GRID.addonMinWeeks) return null;
  let keys = Object.keys(grid.items).filter((key) => !key.includes(":"));
  if (keys.length > HOUSE_GRID.addonItems) {
    const activity = store.series(mapped.region, mapped.house)?.activity(168);
    if (activity) keys.sort((a, b) => (activity.get(b)?.gold ?? 0) - (activity.get(a)?.gold ?? 0));
    keys = keys.slice(0, HOUSE_GRID.addonItems);
  }
  const items: Record<string, string> = {};
  for (const key of keys) {
    const text = gridForAddon(grid.items[key]);
    if (text) items[key] = text;
  }
  return Object.keys(items).length > 0 ? { t: grid.at, weeks: grid.weeks.length, items } : null;
}

/** One item of a market's long grid: 168 UTC cells (log, NaN when empty), their weeks, and the grid's weeks. */
export function houseItemGrid(db: Database, store: HouseStore, marketId: string, itemId: number): { values: number[]; counts: number[]; weeks: number } | null {
  const mapped = houseOfMarket(db, marketId);
  if (!mapped) return null;
  const grid = store.grid(mapped.region, mapped.house);
  const text = grid?.items[String(itemId)];
  const item = text ? readGridItem(text) : null;
  return grid && item ? { ...item, weeks: grid.weeks.length } : null;
}

/** The readings of one item at a market's house over the last 720 hours (oldest first), or null without a house. */
export function houseItemPoints(db: Database, store: HouseStore, marketId: string, itemId: number): Array<{ t: number; price: number; quantity: number }> | null {
  const mapped = houseOfMarket(db, marketId);
  if (!mapped) return null;
  return store.series(mapped.region, mapped.house)?.points(String(itemId)) ?? null;
}

/** One reading of one item. */
export interface HousePoint {
  t: number;
  min: number;
  market: number;
  quantity: number;
}

/** One day of one item. */
export interface HouseDayPoint {
  day: string;
  low: number;
  market: number;
  high: number;
  quantity: number;
}

export class HouseFetcher {
  private running = false;
  /** The scan each market was last matched (or not) with: one try per scan. */
  private readonly tried = new Map<string, number>();
  /** Houses whose today file was taken from the server in this run. */
  private readonly seeded = new Set<string>();
  /** Houses whose last 30 days are all here (checked once per run). */
  private readonly whole = new Set<string>();
  /** When the long grid of each house was last asked for. */
  private readonly gridAsked = new Map<string, number>();

  constructor(
    private readonly db: Database,
    private readonly client: HouseDownloader,
    private readonly store: HouseStore,
    private readonly logger: Logger,
    private readonly now: () => number = () => Math.floor(Date.now() / 1000),
  ) {}

  private async fetch(path: string): Promise<unknown> {
    const data = await this.client.download(path, MAX_GZIP_BYTES);
    if (!data) return null;
    return JSON.parse(gunzipSync(data, { maxOutputLength: MAX_JSON_BYTES }).toString("utf8"));
  }

  private async fetchTable(region: HouseRegion, house: number): Promise<HouseTable | null> {
    const value = await this.fetch(HOUSE_PATHS.latest(region, house));
    return isHouseTable(value) && value.region === region && value.house === house ? value : null;
  }

  /**
   * The house of a market from the player's newest scan there: tried once per scan, and again when a
   * match is old. Returns the tables it downloaded, so the caller does not ask for them twice.
   */
  private async match(marketId: string, index: HouseIndex, tables: Map<number, HouseTable>): Promise<void> {
    const target = houseTarget(marketId);
    const split = splitMarketId(marketId);
    if (!target || !split) return;
    const held = houseOfMarket(this.db, marketId);
    const scan = newestScan(this.db, split.marketKey);
    if (!scan || this.tried.get(marketId) === scan.at) return;
    if (held && (scan.at <= held.scanAt || this.now() - held.matchedAt < HOUSE_MATCH.recheckSeconds)) return;
    this.tried.set(marketId, scan.at);
    const scores: Array<{ house: number; common: number; share: number }> = [];
    for (const entry of index.houses) {
      if (entry.faction !== target.faction || entry.items === 0) continue;
      if (Math.abs(entry.at - scan.at) > HOUSE_MATCH.maxGapSeconds) continue;
      let table = tables.get(entry.id) ?? null;
      if (!table) {
        table = await this.fetchTable(target.region, entry.id);
        if (table) tables.set(entry.id, table);
      }
      if (!table) continue;
      const { common, exact } = matchScan(scan.items, table);
      scores.push({ house: entry.id, common, share: common > 0 ? exact / common : 0 });
    }
    scores.sort((a, b) => b.share - a.share);
    const best = scores[0];
    const next = scores[1];
    const sure = best && best.common >= HOUSE_MATCH.minCommon && best.share >= HOUSE_MATCH.minShare && (!next || best.share >= next.share * HOUSE_MATCH.minLead);
    this.logger.info("houses", sure ? "market matched" : "market not matched", {
      market: marketId, house: best?.house ?? null, share: best ? Math.round(best.share * 100) : 0, next: next ? Math.round(next.share * 100) : 0, common: best?.common ?? 0,
    });
    if (!sure) return;
    this.db.prepare(
      `INSERT INTO house_markets (market, region, house, score, scan_at, matched_at) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT (market) DO UPDATE SET region = excluded.region, house = excluded.house, score = excluded.score,
         scan_at = excluded.scan_at, matched_at = excluded.matched_at`,
    ).run(marketId, target.region, best.house, best.share, scan.at, this.now());
  }

  /** The server's file of a day put in place of ours when it has at least as many readings. */
  private async seedDay(region: HouseRegion, house: number, day: string): Promise<void> {
    const value = await this.fetch(HOUSE_PATHS.hours(region, house, day));
    if (!isHouseHours(value) || value.region !== region || value.house !== house || value.day !== day) return;
    const mine = this.store.hours(region, house, day);
    if (!mine || value.hours.length >= mine.hours.length) {
      this.store.saveHours(value);
      this.store.dropSeries(region, house);
    }
  }

  /**
   * The last 30 days of a house we follow, whole: each past day this PC does not have comes from
   * the server, once (a new install, or days the app was closed). Returns true when a day came in.
   * A day that fails (no network) is tried again at the next refresh.
   */
  private async backfill(region: HouseRegion, house: number): Promise<boolean> {
    const key = `${region}/${house}`;
    if (this.whole.has(key)) return false;
    const today = houseDay(this.now());
    const complete = new Set(this.store.complete(region, house).hours);
    let came = false;
    for (let back = HOUSE_LIMITS.hoursKeepDays; back >= 1; back--) {
      const day = dayBefore(today, back);
      if (complete.has(day)) continue;
      const before = this.store.hours(region, house, day)?.hours.length ?? 0;
      await this.seedDay(region, house, day);
      this.store.markComplete(region, house, "hours", day); // also when the server has none: asked once
      if ((this.store.hours(region, house, day)?.hours.length ?? 0) > before) came = true;
    }
    this.whole.add(key);
    return came;
  }

  private async seedMonth(region: HouseRegion, house: number, month: string): Promise<void> {
    const value = await this.fetch(HOUSE_PATHS.days(region, house, month));
    if (!isHouseDays(value) || value.region !== region || value.house !== house || value.month !== month) return;
    const mine = this.store.days(region, house, month);
    if (!mine || value.days.length >= mine.days.length) this.store.saveDays(value);
  }

  /** A new table of a house we follow: kept, and added to the day and the month. */
  /** The long grid of a house, every HOUSE_GRID.refreshSeconds: true when a newer one came. Never throws. */
  private async refreshGrid(region: HouseRegion, house: number): Promise<boolean> {
    const key = `${region}/${house}`;
    const now = this.now();
    if (now - (this.gridAsked.get(key) ?? 0) < HOUSE_GRID.refreshSeconds) return false;
    this.gridAsked.set(key, now);
    try {
      const value = await this.fetch(GRID_PATHS.grid(region, house));
      if (!isHouseGrid(value) || value.region !== region || value.house !== house) return false;
      const mine = this.store.grid(region, house);
      if (mine && mine.at >= value.at) return false;
      this.store.saveGrid(value);
      return true;
    } catch (error) {
      this.logger.warn("houses", "grid not refreshed", { region, house, error: (error as Error).message });
      return false;
    }
  }

  private async take(region: HouseRegion, house: number, table: HouseTable): Promise<void> {
    const day = houseDay(table.at);
    const month = houseMonth(day);
    const key = `${region}/${house}`;
    if (!this.seeded.has(key)) {
      // Once per run: the readings and the days this PC missed while the app was closed.
      await this.seedDay(region, house, day);
      await this.seedMonth(region, house, month);
      this.seeded.add(key);
    }
    const hours = addHour(this.store.hours(region, house, day), table);
    this.store.saveHours(hours);
    this.store.saveDays(setDay(this.store.days(region, house, month), hours));
    this.store.saveLatest(table);
    if (hours.hours.length === 1) this.store.prune(region, house, day);
  }

  /**
   * Looks for new tables of the houses of `markets` (community market ids). Returns the markets whose
   * prices changed. Never throws.
   */
  async refresh(markets: string[]): Promise<string[]> {
    const changed = new Set<string>();
    if (this.running) return [];
    this.running = true;
    try {
      const byRegion = new Map<HouseRegion, string[]>();
      for (const market of markets) {
        const target = houseTarget(market);
        if (target) byRegion.set(target.region, [...(byRegion.get(target.region) ?? []), market]);
      }
      for (const [region, regionMarkets] of byRegion) {
        try {
          const index = await this.fetch(HOUSE_PATHS.index(region));
          if (!isHouseIndex(index) || index.region !== region) continue;
          const tables = new Map<number, HouseTable>();
          for (const market of regionMarkets) await this.match(market, index, tables);
          const followed = new Map<number, string[]>();
          for (const market of regionMarkets) {
            const mapped = houseOfMarket(this.db, market);
            if (mapped && mapped.region === region) followed.set(mapped.house, [...(followed.get(mapped.house) ?? []), market]);
          }
          for (const [house, ofHouse] of followed) {
            const entry = index.houses.find((h) => h.id === house);
            if (!entry || entry.items === 0) continue;
            const mine = this.store.latest(region, house);
            if (!mine || mine.at < entry.at) {
              const table = tables.get(house) ?? (await this.fetchTable(region, house));
              if (table && (!mine || table.at > mine.at)) {
                await this.take(region, house, table);
                for (const market of ofHouse) changed.add(market);
              }
            }
            // The game shows the last 30 days: the days this PC does not have come now, once.
            if (this.store.has(region, house) && (await this.backfill(region, house))) {
              for (const market of ofHouse) changed.add(market);
            }
            if (this.store.has(region, house) && (await this.refreshGrid(region, house))) {
              for (const market of ofHouse) changed.add(market);
            }
          }
        } catch (error) {
          this.logger.warn("houses", "region not refreshed", { region, error: (error as Error).message });
          if ((error as { status?: number | null }).status === null) break; // no network
        }
      }
    } finally {
      this.running = false;
    }
    if (changed.size > 0) this.logger.info("houses", "prices updated", { markets: changed.size });
    return [...changed];
  }

  /**
   * Every reading of one item of a market over the last `days` days (today included), oldest first.
   * A past day this PC does not have whole comes from the server the first time, then stays here.
   */
  async hourly(marketId: string, itemKey: string, days: number): Promise<HousePoint[]> {
    const mapped = houseOfMarket(this.db, marketId);
    if (!mapped) return [];
    const { region, house } = mapped;
    const today = houseDay(this.now());
    const out: HousePoint[] = [];
    const complete = new Set(this.store.complete(region, house).hours);
    for (let back = Math.min(days, HOUSE_LIMITS.hoursKeepDays) - 1; back >= 0; back--) {
      const day = dayBefore(today, back);
      if (day !== today && !complete.has(day)) {
        try {
          await this.seedDay(region, house, day);
          this.store.markComplete(region, house, "hours", day); // also when the server has none: asked once
        } catch (error) {
          this.logger.warn("houses", "day not downloaded", { day, error: (error as Error).message });
        }
      }
      const file = this.store.hours(region, house, day);
      const numbers = file?.items[itemKey];
      if (!file || !numbers) continue;
      file.hours.forEach((t, i) => {
        const min = numbers[i * HOUR_WIDTH];
        if (min > 0) out.push({ t, min, market: numbers[i * HOUR_WIDTH + 1], quantity: numbers[i * HOUR_WIDTH + 2] });
      });
    }
    return out;
  }

  /** One row per day of one item of a market over the last `months` months (this one included), oldest first. */
  async daily(marketId: string, itemKey: string, months: number): Promise<HouseDayPoint[]> {
    const mapped = houseOfMarket(this.db, marketId);
    if (!mapped) return [];
    const { region, house } = mapped;
    const thisMonth = houseMonth(houseDay(this.now()));
    const out: HouseDayPoint[] = [];
    const complete = new Set(this.store.complete(region, house).days);
    for (let back = Math.min(months, HOUSE_LIMITS.daysKeepMonths) - 1; back >= 0; back--) {
      const month = monthBefore(thisMonth, back);
      if (month !== thisMonth && !complete.has(month)) {
        try {
          await this.seedMonth(region, house, month);
          this.store.markComplete(region, house, "days", month);
        } catch (error) {
          this.logger.warn("houses", "month not downloaded", { month, error: (error as Error).message });
        }
      }
      const file = this.store.days(region, house, month);
      const numbers = file?.items[itemKey];
      if (!file || !numbers) continue;
      file.days.forEach((day, i) => {
        const low = numbers[i * DAY_WIDTH];
        if (low > 0) out.push({ day, low, market: numbers[i * DAY_WIDTH + 1], high: numbers[i * DAY_WIDTH + 2], quantity: numbers[i * DAY_WIDTH + 3] });
      });
    }
    return out;
  }
}
