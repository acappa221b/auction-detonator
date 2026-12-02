import { describe, expect, it } from "vitest";
import {
  dayCells, foldDay, gridCell, gridForAddon, gridLetter, gridValue, gridWeek, isHouseGrid, isHouseWeek, joinWeeks, oldestGridWeek,
  readGridItem, GRID_AROUND_DAYS, GRID_LIMITS, type HouseWeek,
} from "../src/grid";
import type { HouseHours } from "../src/houses";

const DAY = 86_400;

/** A day of a house: item 1001 at 90 from 03:00 to 05:00 UTC and 100 the rest of the day; a pet (with ":") too. */
function hours(day: string, cheap = [3, 4, 5]): HouseHours {
  const start = Date.parse(day + "T00:00:00Z") / 1000;
  const file: HouseHours = { v: 1, region: "us", house: 114, day, hours: [], items: { "1001": [], "82800:1:25": [] } };
  for (let h = 0; h < 24; h++) {
    file.hours.push(start + h * 3600 + 120);
    file.items["1001"].push(80, cheap.includes(h) ? 90 : 100, 5);
    file.items["82800:1:25"].push(500, 500, 1);
  }
  return file;
}

function dayOf(day: string, shift: number): string {
  return new Date(Date.parse(day + "T00:00:00Z") + shift * DAY * 1000).toISOString().slice(0, 10);
}

/** A day's file and the 4 days on each side. */
function around(day: string): HouseHours[] {
  const files: HouseHours[] = [];
  for (let d = -GRID_AROUND_DAYS; d <= GRID_AROUND_DAYS; d++) files.push(hours(dayOf(day, d)));
  return files;
}

function weekOf(sunday: string): HouseWeek {
  let week: HouseWeek | null = null;
  for (let d = 0; d < 7; d++) {
    const day = dayOf(sunday, d);
    week = foldDay(week, "us", 114, day, dayCells(around(day), day));
  }
  return week!;
}

describe("the long grid", () => {
  it("puts a moment in its UTC hour of the week", () => {
    expect(gridCell(Date.parse("2026-11-29T00:30:00Z") / 1000)).toBe(0);
    expect(gridCell(Date.parse("2026-11-30T01:59:00Z") / 1000)).toBe(25);
    expect(gridCell(Date.parse("2026-12-05T23:00:00Z") / 1000)).toBe(167);
    expect(gridWeek("2026-12-02")).toBe("2026-11-29");
    expect(gridWeek("2026-11-29")).toBe("2026-11-29");
    expect(gridWeek("2026-12-05")).toBe("2026-11-29");
    expect(oldestGridWeek("2026-12-02")).toBe("2026-09-06");
  });

  it("keeps a value as one letter in whole percents", () => {
    expect(gridValue(gridLetter(0.05))).toBeCloseTo(0.05);
    expect(gridValue(gridLetter(-0.104))).toBeCloseTo(-0.1);
    expect(gridValue(gridLetter(0.9))).toBeCloseTo(0.31);
    expect(gridValue(gridLetter(-2))).toBeCloseTo(-0.31);
    expect(gridLetter(NaN)).toBe(".");
    expect(gridValue(".")).toBeNaN();
    expect(gridLetter(0)).toBe("V");
  });

  it("works out the hours of one day for the plain items only, against the week around them", () => {
    const day = "2026-12-01";
    const cells = dayCells(around(day), day);
    expect([...cells.keys()]).toEqual(["1001"]);
    // Only one day on each side: not enough of the week around the hours.
    expect(dayCells([hours(dayOf(day, -1)), hours(day), hours(dayOf(day, 1))], day).size).toBe(0);
    expect(dayCells([hours(dayOf(day, -1))], day).size).toBe(0);
    const list = cells.get("1001")!;
    expect(list).toHaveLength(24);
    const tuesday = 2 * 24;
    const at = new Map(list.map(([cell, dev]) => [cell, dev]));
    expect(at.get(tuesday + 4)).toBeCloseTo(Math.log(0.9));
    expect(at.get(tuesday + 12)).toBeCloseTo(0);
  });

  it("folds each day once, and a new week starts a new file", () => {
    const day = "2026-12-01";
    const cells = dayCells(around(day), day);
    const week = foldDay(null, "us", 114, day, cells);
    expect(week.week).toBe("2026-11-29");
    expect(week.days).toEqual([day]);
    expect(week.items["1001"]).toHaveLength(GRID_LIMITS.cells);
    expect(foldDay(week, "us", 114, day, cells)).toBe(week);
    const next = foldDay(week, "us", 114, "2026-12-06", cells);
    expect(next.week).toBe("2026-12-06");
    expect(next.days).toEqual(["2026-12-06"]);
    expect(isHouseWeek(week)).toBe(true);
    expect(isHouseWeek({ v: 1 })).toBe(false);
  });

  it("joins the weeks: the median of each cell, shown from 3 weeks on", () => {
    const weeks = ["2026-11-08", "2026-11-15", "2026-11-22"].map(weekOf);
    const two = joinWeeks(weeks.slice(0, 2), "us", 114, 1);
    expect(two.items["1001"]).toBeUndefined();
    const grid = joinWeeks(weeks, "us", 114, 1);
    expect(isHouseGrid(grid)).toBe(true);
    expect(grid.weeks).toEqual(["2026-11-08", "2026-11-15", "2026-11-22"]);
    const item = readGridItem(grid.items["1001"])!;
    expect(item.counts[4]).toBe(3);
    expect(item.values[4]).toBeCloseTo(-0.11);
    expect(item.values[24 * 3 + 4]).toBeCloseTo(-0.11);
    expect(item.values[12]).toBeCloseTo(0);
    const text = gridForAddon(grid.items["1001"]);
    expect(text).toHaveLength(GRID_LIMITS.cells * 2);
    expect(gridValue(text[4])).toBeCloseTo(-0.11);
    expect(readGridItem(text)!.counts[4]).toBe(3);
    expect(gridForAddon("bad")).toBe("");
  });

  it("keeps only the last 13 weeks", () => {
    const weeks: HouseWeek[] = [];
    for (let i = 0; i < 15; i++) {
      weeks.push({ v: 1, region: "us", house: 114, week: dayOf("2026-08-30", i * 7), days: [], items: {} });
    }
    const grid = joinWeeks(weeks, "us", 114, 1);
    expect(grid.weeks).toHaveLength(13);
    expect(grid.weeks[0]).toBe("2026-09-13");
  });
});
