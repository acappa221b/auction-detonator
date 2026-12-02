import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import {
  HOURLY_LIMITS, WEEKLY_RESETS, calendarDays, devShare, dstShift, hasUsualAt, unitsProfile, type HourUnits, hourDevs, hourlyPattern, localSlot, medianOf, quantileOf, resetBefore, usualAt,
  type HourPrice, type HourlyPattern,
} from "../src/hourly";

const HOUR = 3600;
const CASES_FILE = join(dirname(fileURLToPath(import.meta.url)), "fixtures", "hourly-cases.json");

/** A small integer random, the same every run. */
function lcg(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

/**
 * 30 days of an item (from Tue 03/11/2026 00:00 UTC). Cheaper at 07-10 UTC (04-07 in UTC-3), dearer at
 * 22-01 UTC, a jump after the US reset (Tue 15:00 UTC), a slow fall over the month, noise, some hours
 * missing and one bait-like hour.
 */
function makeCase(seed: number, opts: { days: number; daily: number; reset: number; noise: number; gaps: boolean; saturday?: number }): HourPrice[] {
  const rand = lcg(seed);
  const start = Date.parse("2026-11-03T00:00:00Z") / 1000;
  const out: HourPrice[] = [];
  for (let i = 0; i < opts.days * 24; i++) {
    const t = start + i * HOUR;
    const h = (i % 24);
    if (opts.gaps && (i % 97 === 5 || (i >= 300 && i < 306))) continue;
    const cheap = h >= 7 && h < 10 ? -opts.daily : 0;
    const dear = h >= 22 || h < 1 ? opts.daily * 0.8 : 0;
    const sinceReset = (i - 15 + 7 * 24 * 10) % (7 * 24);
    const afterReset = sinceReset < 24 ? opts.reset : 0;
    const trend = -0.1 * (i / (opts.days * 24));
    const saturday = new Date(t * 1000).getUTCDay() === 6 ? (opts.saturday ?? 0) : 0;
    let v = 10000 * Math.exp(cheap + dear + afterReset + trend + saturday + (rand() - 0.5) * opts.noise);
    if (opts.gaps && i === 200) v *= 0.2; // one very cheap hour
    out.push({ t, v: Math.round(v) });
  }
  return out;
}

interface CaseInput {
  name: string;
  offset: number;
  reset: keyof typeof WEEKLY_RESETS;
  anchor: number | null;
  points: Array<[number, number]>;
}

function inputs(): CaseInput[] {
  const pack = (p: HourPrice[]) => p.map((x) => [x.t, x.v] as [number, number]);
  return [
    { name: "strong pattern, 30 days", offset: -3 * HOUR, reset: "us", anchor: null, points: pack(makeCase(1, { days: 30, daily: 0.12, reset: 0.1, noise: 0.06, gaps: true, saturday: 0.1 })) },
    { name: "flat and noisy", offset: 0, reset: "eu", anchor: null, points: pack(makeCase(2, { days: 30, daily: 0, reset: 0, noise: 0.1, gaps: false })) },
    { name: "only 5 days", offset: 2 * HOUR, reset: "us", anchor: null, points: pack(makeCase(3, { days: 5, daily: 0.15, reset: 0, noise: 0.04, gaps: false })) },
    { name: "real reset read in the game", offset: -3 * HOUR, reset: "us", anchor: Date.parse("2026-11-04T16:00:00Z") / 1000, points: pack(makeCase(4, { days: 21, daily: 0.08, reset: 0.06, noise: 0.05, gaps: true })) },
  ];
}

/** What both engines must give for a case (numbers as they come; the Lua test compares with a tolerance). */
function summary(p: HourlyPattern) {
  const num = (x: number) => (Number.isFinite(x) ? x : null);
  return {
    readings: p.readings,
    weekReadings: p.weekReadings,
    weeks: p.weeks,
    hours: p.hours.map((s) => [s.n, num(s.median), num(s.q10), num(s.q25), num(s.q75), num(s.q90)]),
    weekdays: p.weekdays.map((s) => [s.n, num(s.median)]),
    grid: p.grid.map((row) => row.map((c) => [c.n, num(c.value), c.thin ? 1 : 0])),
    cheapest: p.cheapest && [p.cheapest.start, p.cheapest.dev, p.cheapest.weeksAgree, p.cheapest.weeksTotal],
    dearest: p.dearest && [p.dearest.start, p.dearest.dev, p.dearest.weeksAgree, p.dearest.weeksTotal],
    spread: p.spread,
    gate: p.gate,
    resets: p.resets.map((r) => [r.t, r.change, r.usual, r.effect]),
    resetUp: p.resetUp,
  };
}

function run(c: CaseInput): HourlyPattern {
  return hourlyPattern(c.points.map(([t, v]) => ({ t, v })), { offset: () => c.offset, reset: WEEKLY_RESETS[c.reset], resetAnchor: c.anchor });
}

describe("hourly helpers", () => {
  it("median and quantiles", () => {
    expect(medianOf([3, 1, 2])).toBe(2);
    expect(medianOf([4, 1, 3, 2])).toBe(2.5);
    expect(medianOf([])).toBeNaN();
    expect(quantileOf([1, 2, 3, 4, 5], 0.25)).toBe(2);
    expect(quantileOf([1, 2], 0.5)).toBe(1.5);
    expect(devShare(Math.log(0.91))).toBeCloseTo(-0.09, 10);
  });

  it("local hour and day of the week, with the clock's offset", () => {
    const t = Date.parse("2026-12-01T02:30:00Z") / 1000; // a Tuesday, 02:30 UTC
    expect(localSlot(t, 0)).toEqual({ hour: 2, weekday: 2 });
    expect(localSlot(t, -3 * HOUR)).toEqual({ hour: 23, weekday: 1 }); // Monday 23h in UTC-3
  });

  it("the last weekly reset, from the table or from the game", () => {
    const t = Date.parse("2026-12-02T10:00:00Z") / 1000; // Wednesday
    expect(resetBefore(t, WEEKLY_RESETS.us)).toBe(Date.parse("2026-12-01T15:00:00Z") / 1000);
    expect(resetBefore(t, WEEKLY_RESETS.eu)).toBe(Date.parse("2026-12-02T04:00:00Z") / 1000);
    const anchor = Date.parse("2026-11-04T16:00:00Z") / 1000;
    expect(resetBefore(t, WEEKLY_RESETS.us, anchor)).toBe(Date.parse("2026-11-25T16:00:00Z") / 1000);
    expect(resetBefore(anchor, null, anchor)).toBe(anchor);
  });

  it("an hour counts only with enough hours around it", () => {
    const t0 = 1_800_000_000 - (1_800_000_000 % HOUR);
    const few = Array.from({ length: 6 }, (_, i) => ({ t: t0 + i * HOUR, v: 100 }));
    expect(hourDevs(few)).toEqual([]);
    const day = Array.from({ length: 48 }, (_, i) => ({ t: t0 + i * HOUR, v: i === 30 ? 200 : 100 }));
    const devs = hourDevs(day);
    expect(devs.find((d) => d.t === t0 + 30 * HOUR)!.dev).toBeCloseTo(Math.log(2), 10);
    expect(hourDevs([{ t: t0, v: 0 }, { t: t0, v: Number.NaN }])).toEqual([]);
  });

  it("the 24 hours around an hour hold each hour of the day once", () => {
    // Price = 100 + hour of the day, every day: every hour has the same reference.
    const t0 = Date.parse("2026-11-02T00:00:00Z") / 1000;
    const pts = Array.from({ length: 24 * 6 }, (_, i) => ({ t: t0 + i * HOUR, v: 100 + (i % 24) }));
    // The hours with all 24 hours around them (the first 12 and the last 11 have part of a window).
    const devs = hourDevs(pts).filter((d) => d.t >= t0 + 12 * HOUR && d.t <= t0 + (24 * 6 - 12) * HOUR);
    expect(devs.length).toBe(24 * 6 - 23);
    const refs = new Set(devs.map((d) => Math.round((100 + ((d.t - t0) / HOUR) % 24) / Math.exp(d.dev) * 1e6)));
    expect(refs.size).toBe(1);
  });

  it("an hour at the end of the data or next to a big gap does not count for the hour of the day", () => {
    const t0 = Date.parse("2026-11-02T00:00:00Z") / 1000;
    const pts = Array.from({ length: 13 }, (_, i) => ({ t: t0 + i * HOUR, v: 100 + i }));
    expect(hourDevs(pts).filter((d) => Number.isFinite(d.dev))).toEqual([]);
  });

  it("the sliding window gives the same numbers as the median of each window", () => {
    // Gaps, equal prices and a big jump: the sorted window must drop exactly what leaves it.
    const rand = lcg(7);
    const t0 = Date.parse("2026-11-02T00:00:00Z") / 1000;
    const pts: HourPrice[] = [];
    for (let i = 0; i < 720; i++) {
      if (rand() < 0.15) continue;
      pts.push({ t: t0 + i * HOUR, v: i > 400 && i < 430 ? 9000 : 100 + Math.floor(rand() * 8) });
    }
    const byHour = new Map(pts.map((p) => [Math.floor(p.t / HOUR), p.v]));
    const L = HOURLY_LIMITS;
    const naive = (k: number, before: number, after: number, minAll: number, minSide: number): number => {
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
    };
    const devs = hourDevs(pts);
    expect(devs.length).toBeGreaterThan(500);
    for (const d of devs) {
      const k = d.t / HOUR;
      const v = byHour.get(k)!;
      const day = naive(k, L.halfWindow, L.halfWindow - 1, L.minWindow, L.minSide);
      const week = naive(k, L.halfWeek, L.halfWeek - 1, L.minWeekWindow, L.minWeekSide);
      expect(d.dev).toBe(Math.log(v / day));
      expect(d.week).toBe(Math.log(v / week));
    }
  });

  it("summer time of a US and an EU realm", () => {
    const pst = -8 * HOUR;
    expect(dstShift("us", Date.parse("2026-07-01T12:00:00Z") / 1000, pst)).toBe(HOUR);
    expect(dstShift("us", Date.parse("2026-12-01T12:00:00Z") / 1000, pst)).toBe(0);
    expect(dstShift("us", Date.parse("2026-03-08T09:59:00Z") / 1000, pst)).toBe(0); // 01:59 PST
    expect(dstShift("us", Date.parse("2026-03-08T10:00:00Z") / 1000, pst)).toBe(HOUR); // 02:00 PST
    expect(dstShift("us", Date.parse("2026-11-01T08:59:00Z") / 1000, pst)).toBe(HOUR); // 01:59 PDT
    expect(dstShift("us", Date.parse("2026-11-01T09:00:00Z") / 1000, pst)).toBe(0); // 02:00 PDT
    expect(dstShift("eu", Date.parse("2026-03-29T00:59:00Z") / 1000, HOUR)).toBe(0);
    expect(dstShift("eu", Date.parse("2026-03-29T01:00:00Z") / 1000, HOUR)).toBe(HOUR);
    expect(dstShift("eu", Date.parse("2026-10-25T01:00:00Z") / 1000, HOUR)).toBe(0);
    expect(dstShift("us", Date.parse("2026-07-01T12:00:00Z") / 1000, 10 * HOUR)).toBe(0); // an Oceanic realm
    expect(dstShift("kr", Date.parse("2026-07-01T12:00:00Z") / 1000, 9 * HOUR)).toBe(0);
  });
});

describe("hourly pattern", () => {
  const cases = inputs();
  const [strong, flat, short] = cases.map(run);

  it("finds the cheap and dear hours of a strong pattern, in the player's clock", () => {
    expect(strong.cheapest!.start).toBe(4); // 07 UTC = 04h in UTC-3
    expect(devShare(strong.cheapest!.dev)).toBeLessThan(-0.06);
    expect(strong.dearest!.start).toBeGreaterThanOrEqual(18);
    expect(strong.dearest!.start).toBeLessThanOrEqual(20);
    expect(strong.gate).toBe("ok");
    expect(strong.weeks).toBeGreaterThanOrEqual(4);
    expect(strong.cheapest!.weeksAgree).toBe(strong.cheapest!.weeksTotal);
  });

  it("the reset jump is seen week by week", () => {
    expect(strong.resets.length).toBeGreaterThanOrEqual(3);
    expect(strong.resetUp).toBe(strong.resets.length);
    for (const r of strong.resets) expect(r.effect).toBeGreaterThan(0.03);
  });

  it("a flat item has no reliable pattern", () => {
    expect(["small", "inconsistent"]).toContain(flat.gate);
  });

  it("5 days are too few weeks", () => {
    expect(short.gate).toBe("few-weeks");
  });

  it("6 days across a reset are not two weeks", () => {
    const six = hourlyPattern(makeCase(5, { days: 6, daily: 0.15, reset: 0, noise: 0.03, gaps: false }), { offset: () => 0, reset: WEEKLY_RESETS.us });
    expect(six.gate).toBe("few-weeks");
  });

  it("a whole day dearer than the others shows in the day of the week", () => {
    // In UTC-3 the Saturday of UTC starts at 21h of Friday: the middle of Saturday is enough.
    expect(devShare(strong.weekdays[6].median)).toBeGreaterThan(0.05);
    for (const d of [1, 2, 3, 4]) expect(Math.abs(devShare(strong.weekdays[d].median))).toBeLessThan(0.05);
    expect(strong.weekReadings).toBeGreaterThan(400);
  });

  it("a thin cell is pulled toward the hour and day profiles", () => {
    for (const row of strong.grid) {
      for (const cell of row) {
        expect(Number.isFinite(cell.value)).toBe(true);
        if (cell.n > 0) expect(Math.abs(cell.value)).toBeLessThanOrEqual(Math.abs(cell.raw) + 0.2);
      }
    }
  });

  it("the usual price of an hour", () => {
    const t = Date.parse("2026-11-26T07:30:00Z") / 1000; // Thu 04:30 in UTC-3: a cheap hour
    expect(usualAt(strong, t, -3 * HOUR, 10000)).toBeLessThan(9500);
    expect(hasUsualAt(strong, t, -3 * HOUR)).toBe(true);
    expect(hasUsualAt(short, t, 2 * HOUR)).toBe(false);
  });

  it("keeps the gate's numbers in the limits", () => {
    expect(HOURLY_LIMITS.minSpread).toBe(0.06);
    expect(HOURLY_LIMITS.windowHours).toBe(3);
  });

  // The cases the Lua engine reads (tools/fake-client.lua): same inputs, same numbers.
  it("matches the shared cases file (WRITE_HOURLY_CASES=1 writes it again)", () => {
    const fresh = { note: "Written by packages/shared/test/hourly.test.ts. Read by the addon's tests too.", cases: cases.map((c) => ({ ...c, expect: summary(run(c)) })) };
    if (process.env.WRITE_HOURLY_CASES) writeFileSync(CASES_FILE, JSON.stringify(fresh) + "\n");
    const saved = JSON.parse(readFileSync(CASES_FILE, "utf8"));
    expect(saved).toEqual(JSON.parse(JSON.stringify(fresh)));
  });
});

describe("units on sale and units gone (the Companion only)", () => {
  // 21 days: few units on sale 18-21 UTC, many bought 19-23 UTC (units fall hour after hour then), a refill at 06 UTC.
  const start = Date.parse("2026-11-03T00:00:00Z") / 1000;
  const rand = lcg(9);
  const pts: HourUnits[] = [];
  for (let i = 0; i < 21 * 24; i++) {
    const h = i % 24;
    const q = h < 6 ? 500 : h < 18 ? 480 - (h - 6) * 5 : h < 24 ? 300 - (h - 18) * 40 + Math.round(rand() * 10) : 500;
    pts.push({ t: start + i * HOUR, v: 1000, q });
  }
  const units = unitsProfile(pts, () => 0);

  it("the fewest units on sale are in the evening", () => {
    expect(units.fewest!.start).toBeGreaterThanOrEqual(20);
    expect(units.fewest!.dev).toBeLessThan(0);
  });

  it("the most units gone are in the evening, as a share of the day", () => {
    expect(units.busiest!.start).toBeGreaterThanOrEqual(18);
    expect(units.busiest!.start).toBeLessThanOrEqual(21);
    expect(units.busiest!.share).toBeGreaterThan(0.3);
    expect(units.goneDays[20]).toBeGreaterThan(15);
  });

  it("a calendar row for every day, with the reset day marked", () => {
    const rows = calendarDays(makeCase(1, { days: 30, daily: 0.12, reset: 0.1, noise: 0.06, gaps: true }), { offset: () => 0, reset: WEEKLY_RESETS.us });
    expect(rows.length).toBe(30);
    expect(rows.filter((r) => r.reset).length).toBe(5); // the Tuesdays from 03/11 to 01/12
    expect(new Date(rows.find((r) => r.reset)!.start * 1000).getUTCDay()).toBe(2);
    expect(rows[0].hours.length).toBe(24);
    expect(rows.every((r) => Number.isFinite(r.dev))).toBe(true);
  });
});
