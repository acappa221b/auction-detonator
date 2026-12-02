import { describe, expect, it } from "vitest";
import {
  asList,
  asTable,
  parseSavedVariables,
  SavedVariablesParseError,
  summarizeAddon,
} from "../src/index";

// The way the game writes the file: one entry per line, "-- [n]" after list entries.
const SAMPLE = `
AUCTIONDETONATOR_DB = {
["markets"] = {
["EU:Normal:Horde"] = {
["items"] = {
[2589] = {
["m"] = 120,
["t"] = 1760000000,
["q"] = 500,
["d"] = {
[20372] = {
119, -- [1]
125, -- [2]
480, -- [3]
2440, -- [4]
20, -- [5]
},
},
},
},
},
},
["wholeSilverChecked"] = true,
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = {
["Player-1-0001"] = {
["name"] = "Bubbledude",
["class"] = "MAGE",
["lastSeen"] = 1760000100,
["ledger"] = {
["entries"] = {
{
["t"] = 1760000050,
["k"] = "sold",
["n"] = "Linen Cloth",
["q"] = 20,
["g"] = 2280,
["d"] = 0,
["p"] = "Buyer",
}, -- [1]
},
},
},
},
["activity"] = {
["entries"] = {
},
},
}
AUCTIONDETONATOR_CONFIG = nil
`;

describe("parseSavedVariables", () => {
  it("reads the game's own format", () => {
    const globals = parseSavedVariables(SAMPLE);
    expect(Object.keys(globals).sort()).toEqual(["AUCTIONDETONATOR_ACCOUNT", "AUCTIONDETONATOR_DB"]);
    const item = asTable(asTable(asTable(asTable(asTable(globals.AUCTIONDETONATOR_DB)?.markets)?.["EU:Normal:Horde"])
      ?.items)?.["2589"]);
    expect(item?.m).toBe(120);
    expect(asTable(item?.d)?.["20372"]).toEqual([119, 125, 480, 2440, 20]);
    expect(asTable(globals.AUCTIONDETONATOR_DB)?.wholeSilverChecked).toBe(true);
  });

  it("turns 1..n keys into a list, other keys into an object", () => {
    const g = parseSavedVariables('A = { "a", "b", [3] = "c" } B = { [1] = "x", [3] = "y" } C = { [2] = 1, [1] = 2 }');
    expect(g.A).toEqual(["a", "b", "c"]);
    expect(g.B).toEqual({ "1": "x", "3": "y" });
    expect(g.C).toEqual([2, 1]);
  });

  it("reads empty tables, names as keys, ; separators and nil values", () => {
    const g = parseSavedVariables("A = {} B = { x = 1; y = nil, z = false }");
    expect(g.A).toEqual({});
    expect(g.B).toEqual({ x: 1, z: false });
  });

  it("reads numbers: negative, decimal, exponent, hex", () => {
    const g = parseSavedVariables("A = { -5, 0.25, 1e+15, -2.5e-3, 0x1F, .5 }");
    expect(g.A).toEqual([-5, 0.25, 1e15, -0.0025, 31, 0.5]);
  });

  it("reads string escapes", () => {
    const g = parseSavedVariables('A = "a\\"b\\\\c\\nd\\065\\x42" B = \'it\\\'s\' C = [[long\nline]] D = [==[x]]y]==]');
    expect(g.A).toBe('a"b\\c\ndAB');
    expect(g.B).toBe("it's");
    expect(g.C).toBe("long\nline");
    expect(g.D).toBe("x]]y");
  });

  it("accepts a BOM, Windows line ends and comments of every kind", () => {
    const g = parseSavedVariables("﻿-- header\r\nA = {\r\n1, -- [1]\r\n--[[ block\r\n comment ]]\r\n2, -- [2]\r\n}\r\n");
    expect(g.A).toEqual([1, 2]);
  });

  it("never runs code: a function call is an error", () => {
    expect(() => parseSavedVariables('A = os.execute("format c:")')).toThrow(SavedVariablesParseError);
    expect(() => parseSavedVariables("A = { [1] = 1 + 2 }")).toThrow(SavedVariablesParseError);
    expect(() => parseSavedVariables("A = function() end")).toThrow(SavedVariablesParseError);
    expect(() => parseSavedVariables("A = { x = y }")).toThrow(/only literal values/);
  });

  it("says where a broken file breaks", () => {
    try {
      parseSavedVariables('A = {\n["x"] = "unfinished\n}');
      expect.unreachable();
    } catch (error) {
      expect(error).toBeInstanceOf(SavedVariablesParseError);
      expect((error as SavedVariablesParseError).line).toBe(2);
    }
    expect(() => parseSavedVariables("A = { 1, 2")).toThrow(SavedVariablesParseError);
    expect(() => parseSavedVariables("A = { [true] = 1 }")).toThrow(/key/);
  });

  it("refuses tables nested too deep and files too large", () => {
    const deep = "A = " + "{".repeat(50) + "}".repeat(50);
    expect(() => parseSavedVariables(deep, { maxDepth: 20 })).toThrow(/too deep/);
    expect(() => parseSavedVariables("A = 1", { maxLength: 2 })).toThrow(/too large/);
  });

  it("reads a big file fast (50,000 items)", () => {
    const lines = ["AUCTIONDETONATOR_DB = {", '["markets"] = {', '["EU:Normal:Horde"] = {', '["items"] = {'];
    for (let id = 1; id <= 50_000; id++) {
      lines.push(`[${id}] = {`, `["m"] = ${id * 3},`, `["t"] = 1760000000,`, `["q"] = 7,`, "},");
    }
    lines.push("},", "},", "},", "}");
    const started = performance.now();
    const g = parseSavedVariables(lines.join("\n"));
    const took = performance.now() - started;
    const items = asTable(asTable(asTable(asTable(g.AUCTIONDETONATOR_DB)?.markets)?.["EU:Normal:Horde"])?.items);
    expect(Object.keys(items ?? {}).length).toBe(50_000);
    expect(took).toBeLessThan(3000);
  });
});

describe("asList / asTable", () => {
  it("convert between the two shapes", () => {
    expect(asList({ "1": "a", "2": "b" })).toEqual(["a", "b"]);
    expect(asList(undefined)).toEqual([]);
    expect(asTable(["a"])).toEqual({ "1": "a" });
    expect(asTable(5)).toBeUndefined();
  });
});

describe("summarizeAddon", () => {
  it("counts markets, items, characters and ledger entries", () => {
    const summary = summarizeAddon(parseSavedVariables(SAMPLE));
    expect(summary.markets).toEqual([{ key: "EU:Normal:Horde", items: 1 }]);
    expect(summary.characters).toEqual([
      { key: "Player-1-0001", name: "Bubbledude", class: "MAGE", ledgerEntries: 1, lastSeen: 1760000100 },
    ]);
    expect(summary.activityEntries).toBe(0);
    expect(summary.missing).toEqual(["AUCTIONDETONATOR_LISTS", "AUCTIONDETONATOR_CONFIG"]);
  });
});

describe("parseSavedVariables: hostile keys and big tables", () => {
  it("keeps a __proto__ key as data and never changes a prototype", () => {
    const parsed = parseSavedVariables(`X = { ["__proto__"] = { polluted = true }, a = 1 }\n__proto__ = { b = 2 }`);
    const x = parsed.X as Record<string, unknown>;
    expect(Object.getPrototypeOf(x)).toBe(Object.prototype);
    expect(Object.getPrototypeOf(parsed)).toBe(Object.prototype);
    expect((x as { polluted?: unknown }).polluted).toBeUndefined();
    expect(Object.keys(x).sort()).toEqual(["__proto__", "a"]);
    expect(Object.entries(x).find(([k]) => k === "__proto__")?.[1]).toEqual({ polluted: true });
    expect(Object.keys(parsed).sort()).toEqual(["X", "__proto__"]);
    expect(({} as { polluted?: unknown }).polluted).toBeUndefined();
  });

  it("reads a list with 200 000 entries (no spread over Math.max)", () => {
    const n = 200_000;
    const rows: string[] = [];
    for (let i = 1; i <= n; i++) rows.push(`[${i}] = ${i}`);
    const parsed = parseSavedVariables(`L = { ${rows.join(", ")} }`, { maxLength: 10_000_000 });
    expect(Array.isArray(parsed.L)).toBe(true);
    expect((parsed.L as number[]).length).toBe(n);
  });
});
