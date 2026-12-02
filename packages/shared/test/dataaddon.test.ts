import { execFileSync } from "node:child_process";
import { describe, expect, it } from "vitest";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { luaString, renderDataAddon } from "../src/dataaddon";

describe("luaString escapes", () => {
  it("always writes three-digit escapes, so a digit after a control byte stays a digit", () => {
    expect(luaString("\x015")).toBe('"\\0015"');
    expect(luaString("\x196")).toBe('"\\0256"');
    expect(luaString("\n")).toBe('"\\010"');
    expect(luaString("ç")).toBe('"\\195\\167"');
  });

  it.skipIf(!hasLuajit())("Lua reads back the same bytes", () => {
    const samples = ["\x015", "\x196", "a\x00b9", "\x7f1\t2\r3", 'q"\\9', "Lótus 7", "\x1f\x1f99"];
    for (const text of samples) {
      const hex = Buffer.from(text, "utf8").toString("hex");
      const check = `local s = ${luaString(text)} print((s:gsub(".", function(c) return string.format("%02x", c:byte()) end)))`;
      expect(execFileSync("luajit", ["-e", check], { encoding: "utf8" }).trim()).toBe(hex);
    }
  });
});

describe("characters removed in the Companion", () => {
  const lua = renderDataAddon({ generatedAt: 1, ack: {}, markets: {}, forget: { "Player-1-0A": 1_790_000_000, 'Odd"Key': 5 } });

  it("go to the addon as D.forget, key -> seconds", () => {
    expect(lua).toContain("D.forget = {}");
    expect(lua).toContain('D.forget["Player-1-0A"] = 1790000000');
    expect(renderDataAddon({ generatedAt: 1, ack: {}, markets: {} })).not.toContain("D.forget");
  });

  it.skipIf(!hasLuajit())("Lua reads them back", () => {
    const dir = mkdtempSync(join(tmpdir(), "apedo-forget-"));
    try {
      const path = join(dir, "data.lua");
      writeFileSync(path, `${lua}\nprint(AUCTIONDETONATOR_DATA.forget["Player-1-0A"], AUCTIONDETONATOR_DATA.forget['Odd"Key'])`);
      expect(execFileSync("luajit", [path], { encoding: "utf8" }).trim()).toBe("1790000000\t5");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("the account from the cloud copy in the data addon", () => {
  const items: Record<string, unknown> = {};
  for (let id = 1; id <= 30_000; id++) items[String(id)] = { m: id * 3, t: 1_760_000_000 + id, d: { "20400": [id, id + 1, 5, 10, 2] } };
  const lua = renderDataAddon({
    generatedAt: 1, ack: {}, markets: {},
    restore: [{ file: "_forever_--abcd.lua.gz", stamp: 1_760_000_123, data: {
      AUCTIONDETONATOR_ACCOUNT: { chars: { "Player-1-0A": { name: "Ção \"x\"", lastSeen: 5, ledger: { entries: [{ k: "a" }, { k: "b" }] } } } },
      AUCTIONDETONATOR_DB: { markets: { "US:pve:Horde": { items: items as never } } },
      bad_name: 1,
    } }],
  });

  it("big tables go in many small functions, item ids as number keys", () => {
    expect(lua.split("f = function(R)").length).toBeGreaterThan(5);
    expect(lua).toContain('D.restore = {}');
    expect(lua).toContain("[29999]=");
    expect(lua).not.toContain("bad_name");
  });

  it.skipIf(!hasLuajit())("Lua reads it back", () => {
    const dir = mkdtempSync(join(tmpdir(), "apedo-restore-"));
    try {
      const file = join(dir, "Data.lua");
      writeFileSync(file, lua);
      const check = `dofile([[${file}]]) local r = AUCTIONDETONATOR_DATA.restore[1]
local c = r.data.AUCTIONDETONATOR_ACCOUNT.chars["Player-1-0A"]
local it = r.data.AUCTIONDETONATOR_DB.markets["US:pve:Horde"].items
print(r.file, r.stamp, c.name, c.ledger.entries[2].k, it[29999].m, it[7].d[20400][2])`;
      expect(execFileSync("luajit", ["-e", check], { encoding: "utf8" }).trim().split("\t"))
        .toEqual(["_forever_--abcd.lua.gz", "1760000123", "Ção \"x\"", "b", "89997", "8"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

function hasLuajit(): boolean {
  try {
    execFileSync("luajit", ["-v"], { stdio: "ignore" });
    return true;
  } catch {
    return false;
  }
}

describe("the hourly price history in the data addon", () => {
  it("writes the slots as short text and reads them back", async () => {
    const { decodeSlots, encodeSlots, renderDataAddon } = await import("../src/dataaddon");
    expect(encodeSlots([0, 0, 100, 100, 100, 0, 105])).toBe("*2,2s*3,,2x");
    expect(decodeSlots("*2,2s*3,,2x", 7)).toEqual([0, 0, 100, 100, 100, 0, 105]);
    expect(encodeSlots([0, 0, 0])).toBe("");
    expect(decodeSlots("", 3)).toEqual([0, 0, 0]);
    expect(encodeSlots([7])).toBe("7");
    expect(decodeSlots("7", 3)).toEqual([7, 0, 0]); // short text: the rest is empty
    expect(decodeSlots("7*9", 3)).toEqual([7, 7, 7]); // never more than the slots
    const values = Array.from({ length: 720 }, (_, i) => (i % 50 === 0 ? 0 : 1000 + Math.floor(i / 7)));
    expect(decodeSlots(encodeSlots(values), 720)).toEqual(values);

    const lua = renderDataAddon({
      generatedAt: 10, ack: {},
      markets: { "US:normal:Horde": { t: 10, src: "house", items: { "2589": [27, 10, 500, 12] } } },
      history: { "US:normal:Horde": { t0: 3600, step: 3600, slots: 720, items: { "2589": "*2,2s*3,,2x", "0": "5", "77": "", "78": 'x"..os.exit()' } } },
    });
    expect(lua).toContain('D.markets["US:normal:Horde"] = { t = 10, items = {}, src = "house" }');
    expect(lua).toContain('D.history["US:normal:Horde"] = { t0 = 3600, step = 3600, n = 720, items = {} }');
    expect(lua).toContain('i[2589]="*2,2s*3,,2x"');
    expect(lua).toContain('f(D.history["US:normal:Horde"].items)');
    // A bad id, an empty text and a text outside the alphabet never reach the file.
    expect(lua).not.toContain("i[0]");
    expect(lua).not.toContain("i[77]");
    expect(lua).not.toContain("os.exit");
    // Without a history the file has no history table.
    expect(renderDataAddon({ generatedAt: 10, ack: {}, markets: {} })).not.toContain("D.history");
  });
});
