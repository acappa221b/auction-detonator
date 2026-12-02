/**
 * The long grid of an auction house (docs/PLANO-GRAFICO-HORARIO.md, B5, phase 6, 02/12/2026): for every
 * item, how far its price usually is from the usual price of its week at each hour of the week, over the
 * last 13 weeks. The hour files the server keeps last 30 days; this keeps 13 weeks in a few small files.
 *
 * The server (backend/functions/src/grids.ts) folds each finished day of a house into the file of its
 * week, then joins the last 13 weeks into the house's grid. The Companion downloads the grid; the day x
 * hour maps (the Companion's C4, the addon's A4) show it when it has more weeks than the 30 days.
 *
 * A cell is an hour of the week in UTC: weekday (0 = Sunday) * 24 + hour. Each app moves it to its own
 * clock. A value is the hour against the week around it in log (the same as the 7 x 24 map of the
 * shared engine, hourDevs().week), kept in whole percents from -31 to +31: one letter each.
 */
import { HOUSES_VERSION, HOUR_WIDTH, type HouseHours, type HouseRegion } from "./houses";
import { hourDevs, medianOf } from "./hourly";

export const GRID_LIMITS = {
  /** Weeks joined in the grid. */
  weeks: 13,
  cells: 168,
  /** A cell needs this many weeks to be shown (else it is left empty). */
  minWeeks: 3,
  /** The biggest step kept, in whole percents of log. */
  clamp: 31,
} as const;

/** One letter per value -31..31 (index = value + 31), and "." for no value. Safe in a Lua string. */
export const GRID_ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
export const GRID_EMPTY = ".";

const HOUR = 3600;
const DAY = 86_400;
const WEEK = 7 * DAY;

/** One week of a house: the days folded in, and for every item the 168 cells of that week. */
export interface HouseWeek {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  house: number;
  /** The UTC Sunday the week starts on, "2026-11-29". */
  week: string;
  days: string[];
  items: Record<string, string>;
}

/** The last 13 weeks of a house joined: per item, 168 values then 168 week counts (base 36). */
export interface HouseGrid {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  house: number;
  /** When it was made (unix seconds). */
  at: number;
  /** The weeks joined, oldest first. */
  weeks: string[];
  items: Record<string, string>;
}

export const GRID_PATHS = {
  weeksFolder: (region: HouseRegion, house: number) => `houses/${region}/${house}/weeks/`,
  week: (region: HouseRegion, house: number, week: string) => `houses/${region}/${house}/weeks/${week}.json.gz`,
  grid: (region: HouseRegion, house: number) => `houses/${region}/${house}/grid.json.gz`,
};

/** The cell of a moment: UTC weekday * 24 + UTC hour. */
export function gridCell(t: number): number {
  const day = Math.floor(t / DAY);
  const weekday = (((day + 4) % 7) + 7) % 7;
  return weekday * 24 + Math.floor((t - day * DAY) / HOUR);
}

/** The UTC Sunday a day belongs to, "2026-11-29". */
export function gridWeek(day: string): string {
  const t = Date.parse(day + "T00:00:00Z") / 1000;
  const weekday = (((Math.floor(t / DAY) + 4) % 7) + 7) % 7;
  return new Date((t - weekday * DAY) * 1000).toISOString().slice(0, 10);
}

/** A log difference as one letter (whole percents, -31..31). */
export function gridLetter(dev: number): string {
  if (!Number.isFinite(dev)) return GRID_EMPTY;
  const v = Math.max(-GRID_LIMITS.clamp, Math.min(GRID_LIMITS.clamp, Math.round(dev * 100)));
  return GRID_ALPHABET[v + GRID_LIMITS.clamp];
}

/** A letter back as a log difference, NaN for an empty cell. */
export function gridValue(letter: string): number {
  const i = GRID_ALPHABET.indexOf(letter);
  return i < 0 ? NaN : (i - GRID_LIMITS.clamp) / 100;
}

const EMPTY_WEEK = GRID_EMPTY.repeat(GRID_LIMITS.cells);

/** The market price of the plain items of `keys` in each reading of a few hour files: key -> points. */
function marketPoints(files: Array<HouseHours | null>, keys: string[]): Map<string, Array<{ t: number; v: number }>> {
  const out = new Map<string, Array<{ t: number; v: number }>>();
  for (const key of keys) {
    if (key.includes(":")) continue;
    const list: Array<{ t: number; v: number }> = [];
    for (const file of files) {
      const numbers = file?.items[key];
      if (!numbers) continue;
      for (let i = 0; i < file.hours.length; i++) {
        const price = numbers[i * HOUR_WIDTH + 1];
        if (price > 0) list.push({ t: file.hours[i], v: price });
      }
    }
    if (list.length > 0) out.set(key, list.sort((a, b) => a.t - b.t));
  }
  return out;
}

/** The days around a day that its cells need: the week around each of its hours (4 days on each side). */
export const GRID_AROUND_DAYS = 4;

/**
 * The cells of one day of a house, for every plain item of that day: each hour against the week around
 * it (84 hours before, 83 after: the same as the 7 x 24 map of the shared engine, hourDevs().week).
 * `files` are the hour files of the day and of the days around it (GRID_AROUND_DAYS on each side; a
 * missing one is null).
 */
export function dayCells(files: Array<HouseHours | null>, day: string): Map<string, Array<[number, number]>> {
  const start = Date.parse(day + "T00:00:00Z") / 1000;
  const own = files.find((f) => f?.day === day);
  const out = new Map<string, Array<[number, number]>>();
  if (!own) return out;
  for (const [key, points] of marketPoints(files, Object.keys(own.items))) {
    const cells: Array<[number, number]> = [];
    for (const d of hourDevs(points)) {
      if (d.t < start || d.t >= start + DAY || !Number.isFinite(d.week)) continue;
      cells.push([gridCell(d.t), d.week]);
    }
    if (cells.length > 0) out.set(key, cells);
  }
  return out;
}

/** A day folded into the file of its week (a new file when there is none). A day already in it is skipped. */
export function foldDay(week: HouseWeek | null, region: HouseRegion, house: number, day: string, cells: Map<string, Array<[number, number]>>): HouseWeek {
  const id = gridWeek(day);
  const file: HouseWeek = week && week.week === id ? week : { v: HOUSES_VERSION, region, house, week: id, days: [], items: {} };
  if (file.days.includes(day)) return file;
  const items = { ...file.items };
  for (const [key, list] of cells) {
    const row = (items[key] ?? EMPTY_WEEK).split("");
    for (const [cell, dev] of list) row[cell] = gridLetter(dev);
    items[key] = row.join("");
  }
  return { ...file, days: [...file.days, day].sort(), items };
}

/** The last weeks joined: each cell the median of its weeks, with how many weeks it had. */
export function joinWeeks(weeks: HouseWeek[], region: HouseRegion, house: number, at: number): HouseGrid {
  const sorted = [...weeks].sort((a, b) => (a.week < b.week ? -1 : 1)).slice(-GRID_LIMITS.weeks);
  const keys = new Set<string>();
  for (const w of sorted) for (const key of Object.keys(w.items)) keys.add(key);
  const items: Record<string, string> = {};
  const values: number[][] = Array.from({ length: GRID_LIMITS.cells }, () => []);
  for (const key of keys) {
    for (const v of values) v.length = 0;
    for (const w of sorted) {
      const row = w.items[key];
      if (!row) continue;
      for (let c = 0; c < GRID_LIMITS.cells; c++) {
        const value = gridValue(row[c]);
        if (Number.isFinite(value)) values[c].push(value);
      }
    }
    let any = false;
    let cellText = "";
    let countText = "";
    for (let c = 0; c < GRID_LIMITS.cells; c++) {
      const n = values[c].length;
      if (n >= GRID_LIMITS.minWeeks) any = true;
      cellText += n > 0 ? gridLetter(medianOf(values[c])) : GRID_EMPTY;
      countText += Math.min(n, 35).toString(36);
    }
    if (any) items[key] = cellText + countText;
  }
  return { v: HOUSES_VERSION, region, house, at, weeks: sorted.map((w) => w.week), items };
}

/** One item's grid: 168 values (log, NaN when empty or under minWeeks) and the weeks of each cell. */
export function readGridItem(text: string): { values: number[]; counts: number[] } | null {
  if (typeof text !== "string" || text.length !== GRID_LIMITS.cells * 2) return null;
  const values: number[] = [];
  const counts: number[] = [];
  for (let c = 0; c < GRID_LIMITS.cells; c++) {
    const n = parseInt(text[GRID_LIMITS.cells + c], 36);
    counts.push(Number.isFinite(n) ? n : 0);
    values.push(counts[c] >= GRID_LIMITS.minWeeks ? gridValue(text[c]) : NaN);
  }
  return { values, counts };
}

/**
 * What the game gets for one item: the grid's text with every cell under minWeeks emptied (its count 0),
 * so the game shows the same cells and pulls them the same way as the Companion. "" when none is shown.
 */
export function gridForAddon(text: string): string {
  const item = readGridItem(text);
  if (!item) return "";
  const cells = item.values.map(gridLetter).join("");
  if (cells === EMPTY_WEEK) return "";
  return cells + item.values.map((v, c) => (Number.isFinite(v) ? Math.min(item.counts[c], 35) : 0).toString(36)).join("");
}

export function isHouseWeek(value: unknown): value is HouseWeek {
  const w = value as HouseWeek;
  return !!w && typeof w === "object" && w.v === HOUSES_VERSION && typeof w.week === "string" && Array.isArray(w.days)
    && !!w.items && typeof w.items === "object";
}

export function isHouseGrid(value: unknown): value is HouseGrid {
  const g = value as HouseGrid;
  return !!g && typeof g === "object" && g.v === HOUSES_VERSION && typeof g.at === "number" && Array.isArray(g.weeks)
    && !!g.items && typeof g.items === "object";
}

/** The day before a week starts, as the server keeps the files: weeks older than this many go. */
export function oldestGridWeek(day: string): string {
  const t = Date.parse(gridWeek(day) + "T00:00:00Z") / 1000 - (GRID_LIMITS.weeks - 1) * WEEK;
  return new Date(t * 1000).toISOString().slice(0, 10);
}
