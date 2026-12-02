/**
 * The hourly patterns of an item's price (docs/PLANO-GRAFICO-HORARIO.md, phase 1, 02/12/2026): at which
 * hour of the day and on which day of the week the item is usually cheaper or dearer, the cheapest and
 * dearest 3-hour windows, whether the pattern repeats week after week (the "gate"), and what the
 * weekly dungeon reset does to the price.
 *
 * The addon has the same engine in Lua (AuctionDetonator/Engine/Hourly.lua): both read the same test
 * cases (packages/shared/test/fixtures/hourly-cases.json), so the two apps always show the same
 * numbers. Change one, change the other.
 *
 * The math, in short:
 * - Only the MARKET price (it already ignores baits) of each hour.
 * - The HOUR of the day: every hour against the median of the 24 hours around it (12 before, 11
 *   after: each hour of the day once), in log: dev = ln(price / median). A price that falls during
 *   the month does not paint the first days red, and there is no seam at midnight. Only hours with at
 *   least 6 readings on each side count (the ends of the data and the edges of a gap would be biased).
 * - The DAY of the week: a 24 h reference moves with a whole cheaper day and hides it, so the
 *   weekdays and the 7 x 24 grid use the median of the WEEK around each hour (84 before, 83 after).
 * - A profile is the median of those devs (never the mean: one odd hour cannot move it).
 * - The 7 x 24 grid has few readings per cell (30 days = about 4), so each cell is pulled toward
 *   the hour's and the day's profile: (n * cell + K * (hour + day)) / (n + K).
 * - A percentage is exp(dev) - 1.
 */

/** One hour of an item: start of the hour (unix seconds, UTC) and the market price (copper). */
export interface HourPrice {
  t: number;
  v: number;
}

/** The weekly reset in UTC: day of the week (0 = Sunday), hour and minute. */
export interface WeeklyReset {
  weekday: number;
  hour: number;
  minute: number;
}

/**
 * The weekly reset of each region, as far as we know. NOT confirmed in WoW: Forever: the addon reads
 * the real one in the game (C_DateAndTime.GetSecondsUntilWeeklyReset, Data/Realm.lua) and that one
 * wins; this table is only the fallback.
 */
export const WEEKLY_RESETS: Record<string, WeeklyReset> = {
  us: { weekday: 2, hour: 15, minute: 0 },
  eu: { weekday: 3, hour: 4, minute: 0 },
  kr: { weekday: 4, hour: 1, minute: 0 },
  tw: { weekday: 4, hour: 1, minute: 0 },
};

export const HOURLY_LIMITS = {
  /** The hour-of-day reference: 12 hours before, 11 after (24 hours, each hour of the day once). */
  halfWindow: 12,
  /** Readings needed in that window for the hour to count, and on each side of it. */
  minWindow: 18,
  minSide: 6,
  /** The day-of-week reference: 84 hours before, 83 after (one week), with its own minimums. */
  halfWeek: 84,
  minWeekWindow: 120,
  minWeekSide: 48,
  /** The pull of a grid cell toward the hour and day profiles. */
  shrink: 2,
  /** Under this many readings a grid cell is "not enough data". */
  minCell: 2,
  /** Length of the cheapest / dearest window, in hours. */
  windowHours: 3,
  /** The gate: the dearest window over the cheapest by at least this (the AH cut and a margin). */
  minSpread: 0.06,
  /** The gate: the share of weeks that must agree. */
  agreeShare: 0.75,
  /** The gate: at least this many weeks. */
  minWeeks: 2,
  /** A reset week counts only with this many hours read (5 days): a few hours of a week say nothing. */
  minWeekHours: 120,
  /** Hours before and after a reset that are compared. */
  resetSpan: 24,
} as const;

const HOUR = 3600;
const DAY = 86400;
const WEEK = 7 * DAY;

/** The middle value (the mean of the two middle ones for an even count). Sorts a copy. */
export function medianOf(values: number[]): number {
  if (values.length === 0) return NaN;
  const s = [...values].sort((a, b) => a - b);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

/** A quantile with linear interpolation (q from 0 to 1). */
export function quantileOf(values: number[], q: number): number {
  if (values.length === 0) return NaN;
  const s = [...values].sort((a, b) => a - b);
  const pos = (s.length - 1) * q;
  const lo = Math.floor(pos);
  const hi = Math.ceil(pos);
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}

/** exp(x) - 1: a log difference as a share (-0.09 = 9% cheaper). */
export function devShare(dev: number): number {
  return Math.exp(dev) - 1;
}

/**
 * Summer time of a region at a moment (seconds to add to its standard offset): the US (second Sunday of
 * March to the first Sunday of November, 2:00 local) and the EU (last Sunday of March to the last Sunday
 * of October, 1:00 UTC). A realm's clock is read once (Data/Realm.lua); this moves it through the year.
 * Other regions, or an offset that is not a US or EU one: 0.
 */
export function dstShift(region: string, t: number, standardOffset: number): number {
  const year = new Date(t * 1000).getUTCFullYear();
  // The nth Sunday of a month (0-based month; nth = -1: the last one), at 00:00 UTC, in seconds.
  const sunday = (month: number, nth: number): number => {
    if (nth > 0) {
      const first = Date.UTC(year, month, 1) / 1000;
      const wd = new Date(first * 1000).getUTCDay();
      return first + (((7 - wd) % 7) + (nth - 1) * 7) * DAY;
    }
    const last = Date.UTC(year, month + 1, 0) / 1000;
    return last - new Date(last * 1000).getUTCDay() * DAY;
  };
  if (region === "us" && standardOffset <= -3 * HOUR && standardOffset >= -11 * HOUR) {
    const start = sunday(2, 2) + 2 * HOUR - standardOffset;
    const end = sunday(10, 1) + 2 * HOUR - (standardOffset + HOUR);
    return t >= start && t < end ? HOUR : 0;
  }
  if (region === "eu" && standardOffset >= -1 * HOUR && standardOffset <= 3 * HOUR) {
    const start = sunday(2, -1) + HOUR;
    const end = sunday(9, -1) + HOUR;
    return t >= start && t < end ? HOUR : 0;
  }
  return 0;
}

/** The offset of the PC's time zone at a moment, in seconds (UTC-3 = -10800). */
export function pcOffset(t: number): number {
  return -new Date(t * 1000).getTimezoneOffset() * 60;
}

/** Local hour of the day (0-23) and day of the week (0 = Sunday) of a moment. */
export function localSlot(t: number, offset: number): { hour: number; weekday: number } {
  const lt = t + offset;
  const day = Math.floor(lt / DAY);
  return { hour: Math.floor((lt - day * DAY) / HOUR), weekday: (((day + 4) % 7) + 7) % 7 };
}

/** The last weekly reset at or before t (UTC seconds). `anchor` is any real reset time (from the game). */
export function resetBefore(t: number, reset: WeeklyReset | null, anchor?: number | null): number {
  let base: number;
  if (anchor && anchor > 0) {
    base = anchor;
  } else {
    const r = reset ?? WEEKLY_RESETS.us;
    // 1970-01-04 was a Sunday: the first reset after it.
    base = 3 * DAY + r.weekday * DAY + r.hour * HOUR + r.minute * 60;
  }
  return base + Math.floor((t - base) / WEEK) * WEEK;
}

export interface Spread {
  n: number;
  /** All in log; devShare() turns one into a percentage. */
  median: number;
  q10: number;
  q25: number;
  q75: number;
  q90: number;
}

function spreadOf(values: number[]): Spread {
  return {
    n: values.length,
    median: medianOf(values),
    q10: quantileOf(values, 0.1),
    q25: quantileOf(values, 0.25),
    q75: quantileOf(values, 0.75),
    q90: quantileOf(values, 0.9),
  };
}

export interface GridCell {
  n: number;
  /** The cell's own median (log), NaN without readings. */
  raw: number;
  /** Pulled toward the hour and day profiles (log): the value to show. */
  value: number;
  /** Fewer than HOURLY_LIMITS.minCell readings. */
  thin: boolean;
}

export interface HourWindow {
  /** First local hour (0-23); the window may cross midnight. */
  start: number;
  hours: number;
  /** Mean of the hour medians (log). */
  dev: number;
  /** Weeks whose mean in this window had the same sign. */
  weeksAgree: number;
  /** Weeks with readings in this window (a week with none neither agrees nor disagrees). */
  weeksTotal: number;
}

export interface ResetEffect {
  /** The reset (UTC seconds). */
  t: number;
  /** After / before - 1 around this reset (24 h on each side, so the daily cycle cancels out). */
  change: number;
  /** The same comparison on days 3 to 6 after the reset: the usual day-to-day drift of that week (day 2
   * is left out: a jump that fades over two days would make the reset look smaller). */
  usual: number;
  /** change - usual. */
  effect: number;
}

export type GateReason = "ok" | "few-weeks" | "small" | "inconsistent";

export interface HourlyPattern {
  /** Hours that counted for the hour of the day (with enough readings in the 24 h around them). */
  readings: number;
  /** Hours that counted for the day of the week (with enough readings in the week around them). */
  weekReadings: number;
  /** Reset weeks with readings. */
  weeks: number;
  hours: Spread[];
  weekdays: Spread[];
  /** grid[weekday][hour], weekday 0 = Sunday. */
  grid: GridCell[][];
  cheapest: HourWindow | null;
  dearest: HourWindow | null;
  /** The dearest window over the cheapest, as a share. */
  spread: number;
  gate: GateReason;
  resets: ResetEffect[];
  /** Resets where the price rose more than usual / resets measured. */
  resetUp: number;
}

export interface HourlyOptions {
  /** Seconds to add to a UTC time for the clock shown: the PC's (pcOffset) or the realm's. */
  offset: (t: number) => number;
  reset: WeeklyReset | null;
  /** A real reset time read in the game; wins over `reset`. */
  resetAnchor?: number | null;
}

function byHourOf(points: HourPrice[]): Map<number, number> {
  const byHour = new Map<number, number>();
  for (const p of points) {
    if (p.v > 0 && Number.isFinite(p.v)) byHour.set(Math.floor(p.t / HOUR), p.v);
  }
  return byHour;
}

/** The median of the readings from k - before to k + after, or NaN when it or a side has too few. */
function aroundMedian(byHour: Map<number, number>, k: number, before: number, after: number, minAll: number, minSide: number): number {
  const around: number[] = [];
  let left = 0;
  let right = 0;
  for (let j = k - before; j <= k + after; j++) {
    const v = byHour.get(j);
    if (v === undefined) continue;
    around.push(v);
    if (j < k) left++;
    else if (j > k) right++;
  }
  return around.length >= minAll && left >= minSide && right >= minSide ? medianOf(around) : NaN;
}

/**
 * Each hour against the 24 hours around it (`dev`, for the hour of the day) and against the week
 * around it (`week`, for the day of the week); NaN where there are not enough readings around. Hours
 * with neither are left out.
 */
export function hourDevs(points: HourPrice[]): Array<{ t: number; dev: number; week: number }> {
  const byHour = byHourOf(points);
  const keys = [...byHour.keys()].sort((a, b) => a - b);
  const out: Array<{ t: number; dev: number; week: number }> = [];
  const L = HOURLY_LIMITS;
  const days = slidingMedians(byHour, keys, L.halfWindow, L.halfWindow - 1, L.minWindow, L.minSide);
  const weeks = slidingMedians(byHour, keys, L.halfWeek, L.halfWeek - 1, L.minWeekWindow, L.minWeekSide);
  keys.forEach((k, i) => {
    const v = byHour.get(k)!;
    const day = days[i];
    const week = weeks[i];
    if (!Number.isFinite(day) && !Number.isFinite(week)) return;
    out.push({ t: k * HOUR, dev: Math.log(v / day), week: Math.log(v / week) });
  });
  return out;
}

/**
 * aroundMedian for every hour at once: the readings from k - before to k + after kept sorted as the
 * window moves (binary search), so nothing is sorted again. The same numbers, many times faster (one
 * item of 720 hours: a few ms in place of ~15): the Opportunities list works out hundreds of items.
 * Engine/Hourly.lua does the same.
 */
function slidingMedians(
  byHour: Map<number, number>, keys: number[], before: number, after: number, minAll: number, minSide: number,
): number[] {
  const out: number[] = new Array<number>(keys.length);
  const win: number[] = [];
  const place = (v: number): number => {
    let a = 0;
    let b = win.length;
    while (a < b) {
      const m = (a + b) >> 1;
      if (win[m] <= v) a = m + 1;
      else b = m;
    }
    return a;
  };
  let lo = 0;
  let hi = -1;
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    while (hi + 1 < keys.length && keys[hi + 1] <= k + after) {
      hi++;
      const v = byHour.get(keys[hi])!;
      win.splice(place(v), 0, v);
    }
    while (keys[lo] < k - before) {
      win.splice(place(byHour.get(keys[lo])!) - 1, 1);
      lo++;
    }
    const count = hi - lo + 1;
    const left = i - lo;
    const right = hi - i;
    if (count >= minAll && left >= minSide && right >= minSide) {
      const m = count >> 1;
      out[i] = count % 2 ? win[m] : (win[m - 1] + win[m]) / 2;
    } else {
      out[i] = NaN;
    }
  }
  return out;
}

function windowAt(hourMedians: number[], start: number, length: number): number {
  let sum = 0;
  let seen = 0;
  for (let i = 0; i < length; i++) {
    const m = hourMedians[(start + i) % 24];
    if (Number.isFinite(m)) {
      sum += m;
      seen++;
    }
  }
  return seen === length ? sum / seen : NaN;
}

function inWindow(hour: number, start: number, length: number): boolean {
  return ((hour - start + 24) % 24) < length;
}

/** The hourly pattern of one item. */
export function hourlyPattern(points: HourPrice[], options: HourlyOptions): HourlyPattern {
  const L = HOURLY_LIMITS;
  const devs = hourDevs(points);
  const hourValues: number[][] = Array.from({ length: 24 }, () => []);
  const dayValues: number[][] = Array.from({ length: 7 }, () => []);
  const cellValues: number[][][] = Array.from({ length: 7 }, () => Array.from({ length: 24 }, () => []));
  const slots: Array<{ t: number; dev: number; hour: number; week: number }> = [];
  const weekHours = new Map<number, number>();
  let readings = 0;
  let weekReadings = 0;
  for (const d of devs) {
    const { hour, weekday } = localSlot(d.t, options.offset(d.t));
    if (Number.isFinite(d.dev)) {
      const week = resetBefore(d.t, options.reset, options.resetAnchor);
      hourValues[hour].push(d.dev);
      slots.push({ t: d.t, dev: d.dev, hour, week });
      weekHours.set(week, (weekHours.get(week) ?? 0) + 1);
      readings++;
    }
    if (Number.isFinite(d.week)) {
      dayValues[weekday].push(d.week);
      cellValues[weekday][hour].push(d.week);
      weekReadings++;
    }
  }
  const weekSet = new Set([...weekHours].filter(([, n]) => n >= L.minWeekHours).map(([w]) => w));
  const hours = hourValues.map(spreadOf);
  const weekdays = dayValues.map(spreadOf);
  const grid = cellValues.map((row, w) => row.map((values, h) => {
    const n = values.length;
    const raw = medianOf(values);
    const expected = (Number.isFinite(hours[h].median) ? hours[h].median : 0) + (Number.isFinite(weekdays[w].median) ? weekdays[w].median : 0);
    const value = n > 0 ? (n * raw + L.shrink * expected) / (n + L.shrink) : expected;
    return { n, raw, value, thin: n < L.minCell };
  }));

  // The cheapest and dearest windows of the hour profile, and how many weeks agree with each.
  const medians = hours.map((s) => s.median);
  let cheap: { start: number; dev: number } | null = null;
  let dear: { start: number; dev: number } | null = null;
  for (let start = 0; start < 24; start++) {
    const dev = windowAt(medians, start, L.windowHours);
    if (!Number.isFinite(dev)) continue;
    if (!cheap || dev < cheap.dev) cheap = { start, dev };
    if (!dear || dev > dear.dev) dear = { start, dev };
  }
  const weeks = [...weekSet].sort((a, b) => a - b);
  const agree = (start: number, sign: number): { agree: number; total: number } => {
    let count = 0;
    let total = 0;
    for (const w of weeks) {
      const inside = slots.filter((s) => s.week === w && inWindow(s.hour, start, L.windowHours)).map((s) => s.dev);
      if (inside.length === 0) continue;
      total++;
      const mean = inside.reduce((a, b) => a + b, 0) / inside.length;
      if (Math.sign(mean) === sign) count++;
    }
    return { agree: count, total };
  };
  const windowOf = (w: { start: number; dev: number } | null, sign: number): HourWindow | null => {
    if (!w) return null;
    const a = agree(w.start, sign);
    return { start: w.start, hours: L.windowHours, dev: w.dev, weeksAgree: a.agree, weeksTotal: a.total };
  };
  const cheapest = windowOf(cheap, -1);
  const dearest = windowOf(dear, 1);
  const spread = cheapest && dearest ? Math.exp(dearest.dev - cheapest.dev) - 1 : 0;
  let gate: GateReason = "ok";
  if (!cheapest || !dearest || cheapest.weeksTotal < L.minWeeks || dearest.weeksTotal < L.minWeeks) gate = "few-weeks";
  else if (spread < L.minSpread) gate = "small";
  else if (cheapest.weeksAgree < Math.ceil(L.agreeShare * cheapest.weeksTotal) || dearest.weeksAgree < Math.ceil(L.agreeShare * dearest.weeksTotal)) gate = "inconsistent";

  const resets = resetEffects(points, options);
  return {
    readings,
    weekReadings,
    weeks: weeks.length,
    hours,
    weekdays,
    grid,
    cheapest,
    dearest,
    spread,
    gate,
    resets,
    resetUp: resets.filter((r) => r.effect > 0).length,
  };
}

/** After / before - 1 around a moment: the median of the `span` hours after over the `span` hours before. */
function changeAround(byHour: Map<number, number>, at: number, span: number): number {
  const k = Math.floor(at / HOUR);
  const before: number[] = [];
  const after: number[] = [];
  for (let j = 1; j <= span; j++) {
    const b = byHour.get(k - j);
    if (b !== undefined) before.push(b);
    const a = byHour.get(k + j - 1);
    if (a !== undefined) after.push(a);
  }
  if (before.length < span / 2 || after.length < span / 2) return NaN;
  return medianOf(after) / medianOf(before) - 1;
}

/** What each reset in the data did to the price, against the usual day-to-day drift of its week. */
export function resetEffects(points: HourPrice[], options: HourlyOptions): ResetEffect[] {
  const byHour = byHourOf(points);
  if (byHour.size === 0) return [];
  const keys = [...byHour.keys()];
  const first = Math.min(...keys) * HOUR;
  const last = Math.max(...keys) * HOUR;
  const span = HOURLY_LIMITS.resetSpan;
  const out: ResetEffect[] = [];
  for (let r = resetBefore(last, options.reset, options.resetAnchor); r - span * HOUR >= first; r -= WEEK) {
    if (r + span * HOUR > last + HOUR) continue;
    const change = changeAround(byHour, r, span);
    if (!Number.isFinite(change)) continue;
    const others: number[] = [];
    for (let d = 3; d <= 6; d++) {
      const c = changeAround(byHour, r + d * DAY, span);
      if (Number.isFinite(c)) others.push(c);
    }
    const usual = others.length > 0 ? medianOf(others) : 0;
    out.push({ t: r, change, usual, effect: change - usual });
  }
  return out.reverse();
}

/** The usual price at a moment: a reference price (the median of the last 7 days) times its cell. */
export function usualAt(pattern: HourlyPattern, t: number, offset: number, reference: number): number {
  const { hour, weekday } = localSlot(t, offset);
  return reference * Math.exp(pattern.grid[weekday][hour].value);
}

/** The usual price at a moment is in a cell with enough readings and enough weeks to say "usual". */
export function hasUsualAt(pattern: HourlyPattern, t: number, offset: number): boolean {
  const { hour, weekday } = localSlot(t, offset);
  return pattern.weeks >= HOURLY_LIMITS.minWeeks && !pattern.grid[weekday][hour].thin;
}

// ---------------------------------------------------------------- the Companion only
// The addon has no units per hour, so these stay in the Companion (docs/PLANO-GRAFICO-HORARIO.md: the
// cards "least competition" and "most buying" and the "units gone" bars).

/** One hour of an item with its units on sale. */
export interface HourUnits {
  t: number;
  v: number;
  q: number;
}

export interface UnitsProfile {
  /** Per local hour: the median units on sale against the median of the 24 hours around (log). */
  supply: Spread[];
  /** Per local hour: the median units that left the auction house from the hour before (bought, expired or cancelled). */
  gone: number[];
  /** Days that gave a "gone" number to each hour. */
  goneDays: number[];
  /** The 3 hours with the fewest units on sale (least competition to post). */
  fewest: { start: number; dev: number } | null;
  /** The 3 hours with the most units gone, and their share of a day's units gone. */
  busiest: { start: number; share: number } | null;
}

/** Units on sale and units gone, by local hour of the day. */
export function unitsProfile(points: HourUnits[], offset: (t: number) => number): UnitsProfile {
  const L = HOURLY_LIMITS;
  const byHour = new Map<number, number>();
  for (const p of points) {
    if (p.q >= 0 && Number.isFinite(p.q) && p.v > 0) byHour.set(Math.floor(p.t / HOUR), p.q);
  }
  const keys = [...byHour.keys()].sort((a, b) => a - b);
  const supplyValues: number[][] = Array.from({ length: 24 }, () => []);
  const goneValues: number[][] = Array.from({ length: 24 }, () => []);
  for (const k of keys) {
    const q = byHour.get(k)!;
    const hour = localSlot(k * HOUR, offset(k * HOUR)).hour;
    const ref = aroundMedian(byHour, k, L.halfWindow, L.halfWindow - 1, L.minWindow, L.minSide);
    if (Number.isFinite(ref) && ref > 0 && q > 0) supplyValues[hour].push(Math.log(q / ref));
    const before = byHour.get(k - 1);
    if (before !== undefined) goneValues[hour].push(Math.max(0, before - q));
  }
  const supply = supplyValues.map(spreadOf);
  const gone = goneValues.map((values) => (values.length > 0 ? medianOf(values) : NaN));
  const goneDays = goneValues.map((values) => values.length);
  let fewest: { start: number; dev: number } | null = null;
  const supplyMedians = supply.map((s) => s.median);
  for (let start = 0; start < 24; start++) {
    const dev = windowAt(supplyMedians, start, L.windowHours);
    if (Number.isFinite(dev) && (!fewest || dev < fewest.dev)) fewest = { start, dev };
  }
  let busiest: { start: number; share: number } | null = null;
  const day = gone.reduce((sum, g) => sum + (Number.isFinite(g) ? g : 0), 0);
  if (day > 0 && gone.every(Number.isFinite)) {
    for (let start = 0; start < 24; start++) {
      let sum = 0;
      for (let i = 0; i < L.windowHours; i++) sum += gone[(start + i) % 24];
      if (!busiest || sum / day > busiest.share) busiest = { start, share: sum / day };
    }
  }
  return { supply, gone, goneDays, fewest, busiest };
}

export interface CalendarDay {
  /** Local midnight of the day (unix seconds, UTC + offset convention: the day's first UTC second). */
  start: number;
  /** The day's median market price. */
  median: number;
  /** The day against the median of all days (log). */
  dev: number;
  /** The market price of each local hour (NaN without a reading). */
  hours: number[];
  /** A weekly reset happened that day. */
  reset: boolean;
}

/** One row per local day of the data: its median, how it compares with the month and its 24 hours. */
export function calendarDays(points: HourPrice[], options: HourlyOptions): CalendarDay[] {
  const byDay = new Map<number, { start: number; hours: number[] }>();
  for (const p of points) {
    if (!(p.v > 0) || !Number.isFinite(p.v)) continue;
    const offset = options.offset(p.t);
    const local = Math.floor((p.t + offset) / DAY);
    let day = byDay.get(local);
    if (!day) byDay.set(local, (day = { start: local * DAY - offset, hours: Array.from({ length: 24 }, () => NaN) }));
    day.hours[localSlot(p.t, offset).hour] = p.v;
  }
  const rows = [...byDay.entries()].sort((a, b) => a[0] - b[0]).map(([, d]) => ({ ...d, median: medianOf(d.hours.filter(Number.isFinite)) }));
  const all = medianOf(rows.map((r) => r.median));
  return rows.map((r) => {
    const end = r.start + DAY;
    const reset = resetBefore(end - 1, options.reset, options.resetAnchor);
    return { start: r.start, median: r.median, dev: Math.log(r.median / all), hours: r.hours, reset: reset >= r.start };
  });
}
