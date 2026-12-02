import { describe, expect, it } from "vitest";
import {
  addHour, dayBefore, dayRow, houseDay, houseFaction, houseMonth, houseTable, isHouseDays, isHouseHours, isHouseIndex, isHouseTable, marketPrice,
  monthBefore, readListings, setDay, tableTotals, type HouseHours, type HouseTable,
} from "../src/houses";

const T0 = Date.parse("2026-11-10T20:22:38Z") / 1000;

function book(...rows: Array<[number, number]>): Map<number, number> {
  return new Map(rows);
}

function table(at: number, items: HouseTable["items"]): HouseTable {
  return { v: 1, region: "us", house: 114, name: "Horde Auction House", at, items };
}

describe("market price of an item", () => {
  it("is the price when there is one", () => {
    expect(marketPrice(book([250, 40]))).toBe(250);
    expect(marketPrice(book())).toBe(0);
  });

  it("reads the cheapest units only: the dear half does not count", () => {
    expect(marketPrice(book([100, 100], [500, 100]))).toBe(100);
  });

  it("stops at a price jump once the first 15% are read", () => {
    // 100 units: 15 always, 30 at most. The 20 cheap ones are read, then 200 is more than 20% above 100.
    expect(marketPrice(book([100, 20], [200, 80]))).toBe(100);
  });

  it("goes on while the price climbs slowly, up to 30% of the units", () => {
    // 120 units: 18 always, 36 at most: 100, 110, 120 are read (30 units), 300 is a jump.
    expect(marketPrice(book([100, 10], [110, 10], [120, 10], [300, 90]))).toBe(110);
  });

  it("leaves out one bait listing far below the rest", () => {
    // 1 unit at 1 copper is in the first 15%, but it is far from the mean of what was read.
    expect(marketPrice(book([1, 1], [100, 99]))).toBe(100);
  });

  it("with one unit on sale, that unit is the price", () => {
    expect(marketPrice(book([7_500, 1]))).toBe(7_500);
  });
});

describe("Blizzard's listings as a price table", () => {
  const auctions = [
    { id: 1, item: { id: 14119, bonus_lists: [12720] }, buyout: 3000, quantity: 1, time_left: "LONG" },
    { id: 2, item: { id: 14119, bonus_lists: [12731] }, buyout: 5000, quantity: 1, time_left: "LONG" },
    { id: 3, item: { id: 14119, bonus_lists: [12731], modifiers: [{ type: 28, value: 5254 }] }, buyout: 4000, quantity: 1, time_left: "SHORT" },
    { id: 4, item: { id: 4727, context: 1 }, buyout: 3400, quantity: 1, time_left: "LONG" },
    { id: 5, item: { id: 4727 }, bid: 100, quantity: 1, time_left: "SHORT" }, // only a bid: no price
    { id: 6, item: { id: 900 }, buyout: 1000, quantity: 4, time_left: "LONG" }, // a stack with a buyout: 250 each
  ];
  const commodities = [
    { id: 7, item: { id: 2589 }, quantity: 30, unit_price: 20, time_left: "LONG" },
    { id: 8, item: { id: 2589 }, quantity: 10, unit_price: 18, time_left: "LONG" },
    { id: 9, item: { id: 2589 }, quantity: 60, unit_price: 90, time_left: "LONG" },
  ];

  it("keys the plain item and each random bonus, one unit price each", () => {
    const made = houseTable("us", 114, "Horde Auction House", T0, auctions, commodities);
    expect(made).toMatchObject({ v: 1, region: "us", house: 114, at: T0 });
    expect(made.items["14119"]).toEqual([3000, 3000, 3, 3]);
    expect(made.items["14119:b12720"]).toEqual([3000, 3000, 1, 1]);
    expect(made.items["14119:b12731"]).toEqual([4000, 4000, 2, 2]); // the modifier is not part of the key
    expect(made.items["4727"]).toEqual([3400, 3400, 1, 1]);
    expect(made.items["900"]).toEqual([250, 250, 4, 1]);
    // 100 units: 18 and 20 are read (30 units at most, and 90 is a jump); 10 at 18 and 20 at 20.
    expect(made.items["2589"]).toEqual([18, 19, 100, 3]);
    expect(isHouseTable(made)).toBe(true);
    expect(tableTotals(made)).toEqual({ items: 6, listings: 8, units: 108 });
  });

  it("skips what is not a sane listing and takes missing lists as empty", () => {
    const books = readListings(
      [null, 7, {}, { item: {} }, { item: { id: -1 }, buyout: 5 }, { item: { id: 5 }, buyout: 0 }, { item: { id: 5 }, buyout: 10, quantity: 0 },
        { item: { id: 5 }, buyout: 1e13 }, { item: { id: 5.5 }, buyout: 10 }, { item: { id: 5, bonus_lists: ["x"] }, buyout: 10 }],
      undefined,
    );
    expect([...books.keys()]).toEqual(["5"]); // only the last one: a bad bonus list is ignored, the item counts
    expect(houseTable("eu", 110, "Alliance Auction House", T0, undefined, "nope").items).toEqual({});
  });

  it("names the faction of a house", () => {
    expect(houseFaction("Alliance Auction House")).toBe("Alliance");
    expect(houseFaction("Horde Auction House")).toBe("Horde");
    expect(houseFaction("Blackwater Auction House")).toBe("Neutral");
  });
});

describe("the hour file of a day", () => {
  it("adds each reading once, in time order, and pads what was not on sale", () => {
    const first = addHour(null, table(T0, { "1": [10, 11, 5, 2], "2": [20, 21, 1, 1] }));
    expect(first).toEqual({ v: 1, region: "us", house: 114, day: "2026-11-10", hours: [T0], items: { "1": [10, 11, 5], "2": [20, 21, 1] } });

    const second = addHour(first, table(T0 + 3600, { "1": [9, 10, 7, 3], "3": [30, 31, 2, 1] }));
    expect(second.hours).toEqual([T0, T0 + 3600]);
    expect(second.items).toEqual({ "1": [10, 11, 5, 9, 10, 7], "2": [20, 21, 1, 0, 0, 0], "3": [0, 0, 0, 30, 31, 2] });
    expect(isHouseHours(second)).toBe(true);
    expect(first.hours).toEqual([T0]); // the file given is not changed

    expect(addHour(second, table(T0 + 3600, { "9": [1, 1, 1, 1] }))).toBe(second); // the same reading again
    expect(addHour(second, table(T0, { "9": [1, 1, 1, 1] }))).toBe(second); // an older one
  });

  it("starts a new file on another day or for another house", () => {
    const first = addHour(null, table(T0, { "1": [10, 11, 5, 2] }));
    const next = addHour(first, table(T0 + 86_400, { "1": [12, 12, 5, 2] }));
    expect(next).toMatchObject({ day: "2026-11-11", hours: [T0 + 86_400], items: { "1": [12, 12, 5] } });
    const other = addHour(first, { ...table(T0 + 60, { "1": [1, 1, 1, 1] }), house: 113 });
    expect(other).toMatchObject({ house: 113, hours: [T0 + 60] });
  });
});

describe("the month file", () => {
  const day10: HouseHours = {
    v: 1, region: "us", house: 114, day: "2026-11-10", hours: [1, 2, 3],
    items: { "1": [10, 12, 5, 8, 10, 9, 0, 0, 0], "2": [0, 0, 0, 0, 0, 0, 0, 0, 0], "3": [50, 60, 1, 50, 70, 2, 40, 80, 1] },
  };

  it("makes one row per item per day from the readings on sale", () => {
    expect(dayRow(day10.items["1"])).toEqual([8, 11, 12, 9]); // lowest buyout, mean market, highest market, most units
    expect(dayRow(day10.items["2"])).toEqual([0, 0, 0, 0]);
    expect(dayRow([])).toEqual([0, 0, 0, 0]);
  });

  it("replaces a day that grows and keeps the days in date order", () => {
    const first = setDay(null, day10);
    expect(first).toEqual({
      v: 1, region: "us", house: 114, month: "2026-11", days: ["2026-11-10"],
      items: { "1": [8, 11, 12, 9], "3": [40, 70, 80, 2] }, // item 2 was never on sale: no row
    });
    expect(isHouseDays(first)).toBe(true);

    // The same day with one more reading: replaced, not added.
    const grown = setDay(first, { ...day10, hours: [1, 2, 3, 4], items: { "1": [10, 12, 5, 8, 10, 9, 0, 0, 0, 6, 8, 20] } });
    expect(grown.days).toEqual(["2026-11-10"]);
    expect(grown.items["1"]).toEqual([6, 10, 12, 20]);
    expect(grown.items["3"]).toEqual([0, 0, 0, 0]); // gone from the day's file

    // A later day, then an earlier one that goes in before both.
    const day12 = setDay(first, { ...day10, day: "2026-11-12", hours: [9], items: { "1": [7, 7, 1], "4": [3, 3, 3] } });
    expect(day12.days).toEqual(["2026-11-10", "2026-11-12"]);
    expect(day12.items).toEqual({ "1": [8, 11, 12, 9, 7, 7, 7, 1], "3": [40, 70, 80, 2, 0, 0, 0, 0], "4": [0, 0, 0, 0, 3, 3, 3, 3] });
    const day09 = setDay(day12, { ...day10, day: "2026-11-09", hours: [0], items: { "3": [5, 5, 5] } });
    expect(day09.days).toEqual(["2026-11-09", "2026-11-10", "2026-11-12"]);
    expect(day09.items["3"]).toEqual([5, 5, 5, 5, 40, 70, 80, 2, 0, 0, 0, 0]);
    expect(day09.items["1"]).toEqual([0, 0, 0, 0, 8, 11, 12, 9, 7, 7, 7, 1]);
    expect(isHouseDays(day09)).toBe(true);
  });

  it("starts a new file for another month", () => {
    const first = setDay(null, day10);
    const december = setDay(first, { ...day10, day: "2026-12-01", hours: [5], items: { "1": [1, 1, 1] } });
    expect(december).toMatchObject({ month: "2026-12", days: ["2026-12-01"], items: { "1": [1, 1, 1, 1] } });
  });
});

describe("days, months and file checks", () => {
  it("names days and months in UTC", () => {
    expect(houseDay(T0)).toBe("2026-11-10");
    expect(houseDay(Date.parse("2026-12-31T23:59:59Z") / 1000)).toBe("2026-12-31");
    expect(houseMonth("2026-11-10")).toBe("2026-11");
    expect(dayBefore("2026-11-10", 30)).toBe("2026-10-11");
    expect(dayBefore("2027-01-01", 1)).toBe("2026-12-31");
    expect(monthBefore("2026-11", 13)).toBe("2025-10");
    expect(monthBefore("2027-01", 1)).toBe("2026-12");
    expect(monthBefore("2026-12", 0)).toBe("2026-12");
  });

  it("refuses files of another shape", () => {
    expect(isHouseTable({ v: 1, region: "us", house: 114, name: "x", at: T0, items: { "1": [1, 2, 3] } })).toBe(false);
    expect(isHouseTable({ v: 2, region: "us", house: 114, name: "x", at: T0, items: {} })).toBe(false);
    expect(isHouseTable({ v: 1, region: "cn", house: 114, name: "x", at: T0, items: {} })).toBe(false);
    expect(isHouseHours({ v: 1, region: "us", house: 114, day: "2026-11-10", hours: [1, 2], items: { "1": [1, 2, 3] } })).toBe(false); // 2 readings, 3 numbers
    expect(isHouseHours({ v: 1, region: "us", house: 114, day: "10/11/2026", hours: [], items: {} })).toBe(false);
    expect(isHouseDays({ v: 1, region: "us", house: 114, month: "2026-11", days: ["2026-11-10"], items: { "1": [1, 2, -3, 4] } })).toBe(false);
    expect(isHouseIndex({ v: 1, region: "us", checkedAt: T0, houses: [{ id: 114, name: "Horde Auction House", faction: "Horde", modified: "x", at: T0, items: 1, listings: 2, units: 3 }] })).toBe(true);
    expect(isHouseIndex({ v: 1, region: "us", checkedAt: T0, houses: [{ id: 114, name: "x", faction: "Goblin", modified: "x", at: T0, items: 1, listings: 2, units: 3 }] })).toBe(false);
    expect(isHouseIndex(null)).toBe(false);
  });
});
