import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import { normalizeAddon, packedDays, packedList, parseSavedVariables } from "../src/index";

const hash = (text: string): string => createHash("sha256").update(text).digest("hex").slice(0, 32);
const NOW = 1_794_400_000;

/** One market with one item, as an addon up to v0.21.24 saved it (tables). */
const TABLES = `
AUCTIONDETONATOR_DB = {
["markets"] = {
["US:normal:Horde"] = {
["items"] = {
[2589] = {
["m"] = 120, ["t"] = ${NOW - 30}, ["q"] = 500,
["d"] = { [20766] = { 110, 130, 400, 240, 2 }, [20768] = { 120, 120, 500, 120, 1 }, [20760] = { 100, 140, 9 } },
["s"] = { [20767] = { 3, 390, 130, 130, nil, nil, 1 }, [20768] = { 10, 1200, 110, 130, 4, 480, 2 } },
["h"] = { ${NOW - 7200}, 130, 400, ${NOW - 30}, 120, 500 },
},
},
},
},
}
`;

/** The same, as the addon saves it since v0.21.25 (text). */
const TEXT = `
AUCTIONDETONATOR_DB = {
["markets"] = {
["US:normal:Horde"] = {
["items"] = {
[2589] = {
["m"] = 120, ["t"] = ${NOW - 30}, ["q"] = 500,
["d"] = "20760:100,140,9;20766:110,130,400,240,2;20768:120,120,500,120,1",
["s"] = "20767:3,390,130,130,,,1;20768:10,1200,110,130,4,480,2",
["h"] = "${NOW - 7200},130,400,${NOW - 30},120,500",
},
},
},
},
}
`;

describe("the packed days and lists of a price record", () => {
  it("reads a list as text or as a table", () => {
    expect(packedList("10,20,,30")).toEqual([10, 20, null, 30]);
    expect(packedList("")).toEqual([]);
    expect(packedList("1e+14,5")).toEqual([1e14, 5]);
    expect(packedList([10, 20, 30])).toEqual([10, 20, 30]);
    expect(packedList(undefined)).toEqual([]);
    expect(packedList("abc,7")).toEqual([null, 7]);
  });

  it("reads the days as text or as a table", () => {
    expect(packedDays("20766:9,9,1;20767:3,900,300,300,,,1")).toEqual({
      "20766": [9, 9, 1],
      "20767": [3, 900, 300, 300, null, null, 1],
    });
    expect(packedDays("")).toEqual({});
    expect(packedDays("garbage;:1,2;x:3;20768:5")).toEqual({ "20768": [5] });
    expect(packedDays({ "20766": [9, 9, 1] })).toEqual({ "20766": [9, 9, 1] });
    expect(packedDays(undefined)).toEqual({});
  });

  it("the Companion gets the same prices, days and sales from both forms of the addon's file", () => {
    const tables = normalizeAddon(parseSavedVariables(TABLES), hash);
    const text = normalizeAddon(parseSavedVariables(TEXT), hash);
    const byDay = <T extends { day: number }>(rows: T[]): T[] => [...rows].sort((a, b) => a.day - b.day);
    expect(text.prices).toEqual(tables.prices);
    expect(byDay(text.priceDays)).toEqual(byDay(tables.priceDays));
    expect(byDay(text.soldDays)).toEqual(byDay(tables.soldDays));
    // And they are what the record says.
    expect(text.prices).toHaveLength(3); // two scans and the newest price
    expect(byDay(text.priceDays).map((d) => [d.day, d.low, d.high, d.avg, d.scans])).toEqual([
      [20760, 100, 140, 140, 0], // a row from before 0.8.6: no sum
      [20766, 110, 130, 120, 2],
      [20768, 120, 120, 120, 1],
    ]);
    expect(byDay(text.soldDays).map((d) => [d.day, d.units, d.total, d.low, d.high])).toEqual([
      [20767, 3, 390, 130, 130],
      [20768, 10, 1200, 110, 130],
    ]);
  });
});
