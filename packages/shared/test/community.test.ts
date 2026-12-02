import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  buildSnapshot,
  communityMarketId,
  emptyState,
  interfaceFromToc,
  LIMITS,
  lowerMedian,
  luaString,
  median,
  marketFileId,
  marketFromFileId,
  mergeContribution,
  normalizeAddon,
  packContribution,
  parseSavedVariables,
  pricesOfScan,
  readState,
  renderDataAddon,
  renderDataAddonToc,
  splitMarketId,
  validateContribution,
  validateSnapshot,
  weightedMiddle,
  type Contribution,
} from "../src/index";

const hash = (text: string): string => createHash("sha256").update(text).digest("hex").slice(0, 32);
const NOW = 1_760_000_000;

const ADDON = `
AUCTIONDETONATOR_DB = {
["markets"] = {
["US:pvp:Horde"] = {
["items"] = {
[2589] = { ["m"] = 120, ["t"] = ${NOW - 30}, ["q"] = 500, ["h"] = { ${NOW - 7200}, 130, 400, ${NOW - 30}, 120, 500 } },
[2592] = { ["m"] = 99, ["t"] = ${NOW - 30}, ["q"] = 5, ["i"] = true },
},
},
},
["scans"] = {
{ ["u"] = "scan0001aa", ["t"] = ${NOW - 60}, ["e"] = ${NOW - 20}, ["m"] = "US:pvp:Horde", ["f"] = "forever", ["n"] = 2, ["k"] = "summary", ["ok"] = true },
},
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = {
["Player-1"] = {
["name"] = "Bubbledude",
["class"] = "MAGE",
["ledger"] = { ["entries"] = {
{ ["t"] = ${NOW - 100}, ["k"] = "sold", ["n"] = "Wool Cloth", ["q"] = 20, ["g"] = 1500, ["d"] = 10, ["u"] = "led0001xyz" },
{ ["t"] = ${NOW - 90}, ["k"] = "posted", ["n"] = "Old Entry", ["q"] = 1, ["g"] = 0, ["d"] = 5 },
{ ["t"] = ${NOW - 90}, ["k"] = "posted", ["n"] = "Old Entry", ["q"] = 1, ["g"] = 0, ["d"] = 5 },
} },
},
},
["activity"] = { ["entries"] = {
{ ["t"] = ${NOW - 80}, ["kind"] = "sold", ["char"] = "Player-1", ["item"] = "Wool Cloth", ["u"] = "act0001xyz" },
} },
["disenchant"] = { ["entries"] = {
{ ["t"] = ${NOW - 70}, ["char"] = "Player-1", ["itemID"] = 1, ["paid"] = 0, ["source"] = "FOUND", ["u"] = "dis0001xyz", ["mats"] = { { ["itemID"] = 10940, ["qty"] = 2, ["sold"] = 1 } } },
} },
["companion"] = {
["id"] = "box0001abc", ["seq"] = 7, ["lost"] = 1,
["outbox"] = {
{ ["s"] = 6, ["k"] = "ledger", ["c"] = "Player-1", ["e"] = { ["t"] = ${NOW - 5000}, ["k"] = "bought", ["n"] = "Pruned", ["q"] = 1, ["g"] = 7, ["u"] = "led0000old" } },
{ ["s"] = 7, ["k"] = "disenchant", ["c"] = "Player-1", ["e"] = { ["t"] = ${NOW - 70}, ["u"] = "dis0001xyz", ["mats"] = {} } },
},
},
}
AUCTIONDETONATOR_CONFIG = { ["communityShare"] = true }
`;

describe("normalizeAddon", () => {
  const normalized = normalizeAddon(parseSavedVariables(ADDON), hash);

  it("gives every event a stable id, and the same ids on a second read", () => {
    const ids = normalized.events.map((e) => e.id).sort();
    expect(ids).toContain("ledger:led0001xyz");
    expect(ids).toContain("ledger:led0000old"); // only in the outbox: not lost
    expect(ids).toContain("activity:act0001xyz");
    expect(ids).toContain("scan:scan0001aa");
    expect(new Set(ids).size).toBe(ids.length);
    // Two identical old entries keep two ids.
    expect(ids.filter((id) => id.startsWith("ledger:h:"))).toHaveLength(2);
    const again = normalizeAddon(parseSavedVariables(ADDON), hash).events.map((e) => e.id).sort();
    expect(again).toEqual(ids);
  });

  it("the main list wins over the outbox copy (it has the newest state)", () => {
    const de = normalized.events.find((e) => e.id === "disenchant:dis0001xyz");
    expect(Array.isArray(de?.payload.mats) && de.payload.mats.length).toBe(1);
  });

  it("reads characters, outbox, scans, the share option and prices", () => {
    expect(normalized.characters[0]).toMatchObject({ key: "Player-1", name: "Bubbledude", class: "MAGE" });
    expect(normalized.outbox).toEqual({ id: "box0001abc", seq: 7, lost: 1, pending: 2 });
    expect(normalized.scans).toEqual([
      { id: "scan0001aa", market: "US:pvp:Horde", flavor: "forever", startedAt: NOW - 60, endedAt: NOW - 20, items: 2, kind: "summary", ok: true },
    ]);
    expect(normalized.share).toBe(true);
    expect(normalized.markets).toEqual(["US:pvp:Horde"]);
    // 2589: two samples and the newest record. 2592 was imported: never ours to share.
    expect(normalized.prices.filter((p) => p.itemId === 2589)).toHaveLength(3);
    expect(normalized.prices.filter((p) => p.itemId === 2592)).toHaveLength(0);
  });

  it("a scan's prices: the newest point of each item inside the scan time", () => {
    const points = pricesOfScan(normalized.prices, normalized.scans[0]);
    expect(points).toEqual([{ market: "US:pvp:Horde", itemId: 2589, t: NOW - 30, price: 120, quantity: 500 }]);
  });

  it("a file without the new tables still works (addon before 0.9)", () => {
    const old = normalizeAddon(parseSavedVariables("AUCTIONDETONATOR_DB = { markets = {} }"), hash);
    expect(old).toMatchObject({ events: [], scans: [], outbox: null, share: false });
  });
});

function contribution(overrides: Partial<Contribution> = {}): Contribution {
  return {
    v: 1,
    id: "scan0001aa",
    market: "forever:US:pvp:Horde",
    scannedAt: NOW,
    kind: "summary",
    items: [[2589, 120, 500, NOW - 10], [2592, 99, 5, NOW - 20]],
    ...overrides,
  };
}

describe("community: contributions", () => {
  it("market ids and safe file names", () => {
    const id = communityMarketId("vanilla", "US:Kel'Thuzad Raceway:Alliance");
    expect(splitMarketId(id)).toEqual({ flavor: "vanilla", marketKey: "US:Kel'Thuzad Raceway:Alliance" });
    const file = marketFileId(id);
    expect(file).toMatch(/^[A-Za-z0-9_-]+$/);
    expect(marketFromFileId(file)).toBe(id);
    expect(marketFromFileId("not valid!")).toBeNull();
    expect(splitMarketId("../etc")).toBeNull();
  });

  it("accepts a good scan and refuses every kind of bad one", () => {
    expect(validateContribution(contribution(), NOW).ok).toBe(true);
    for (const market of ["forever:EU:hardcore:Alliance", "forever:R3:normal:Neutral", "forever:?:rp:Horde",
      "tbc:US:tbc:Dreamscythe:Horde", "era:EU:era:Mirage Raceway:Alliance", "era:US:era:Kel'Thuzad:Neutral", "tbc:R72:tbc:Пламегор:Horde"]) {
      expect(validateContribution(contribution({ market }), NOW).ok).toBe(true);
    }
    const bad: Array<[unknown, string]> = [
      [null, "not an object"],
      [{ ...contribution(), v: 2 }, "unknown version"],
      [contribution({ id: "../x" }), "bad scan id"],
      [contribution({ market: "a/b" }), "bad market"],
      // Only "forever:" + the addon's region:ruleset:faction.
      [contribution({ market: "vanilla:US:pvp:Horde" }), "bad market"],
      [contribution({ market: "forever:US:Kel'Thuzad:Alliance" }), "bad market"],
      [contribution({ market: "forever:US:pvp:Horde:extra" }), "bad market"],
      [contribution({ market: "forever:US:pvp:horde" }), "bad market"],
      // A made-up region would add a market to the manifest every Premium client downloads.
      [contribution({ market: "forever:ZZZZ:pvp:Horde" }), "bad market"],
      [contribution({ market: "forever:R123:pvp:Horde" }), "bad market"],
      // TBC and Classic Era: the game twice (it is in the addon's key too), a realm without colons.
      [contribution({ market: "tbc:US:era:Dreamscythe:Horde" }), "bad market"],
      [contribution({ market: "era:US:era:Bad:Realm:Horde" }), "bad market"],
      [contribution({ market: "tbc:US:tbc::Horde" }), "bad market"],
      [contribution({ market: `era:US:era:${"x".repeat(49)}:Horde` }), "bad market"],
      [contribution({ items: Array.from({ length: LIMITS.maxItems + 1 }, (_, i): [number, number, number, number] => [i + 1, 10, 1, NOW]) }), "bad item count"],
      [contribution({ scannedAt: NOW - LIMITS.maxScanAgeSeconds - 1 }), "scan too old or in the future"],
      [contribution({ scannedAt: NOW + 3600 }), "scan too old or in the future"],
      [contribution({ items: [] }), "bad item count"],
      [contribution({ items: [[2589, 0, 1, NOW]] }), "bad price"],
      [contribution({ items: [[2589, 1.5, 1, NOW]] }), "bad price"],
      [contribution({ items: [[-1, 10, 1, NOW]] }), "bad item id"],
      [contribution({ items: [[2589, 10, -1, NOW]] }), "bad quantity"],
      [contribution({ items: [[2589, 10, 1, NOW + 9999]] }), "bad time"],
      [contribution({ items: [[2589, 10, 1, NOW], [2589, 11, 1, NOW]] }), "item twice"],
    ];
    for (const [value, error] of bad) {
      expect(validateContribution(value, NOW)).toEqual({ ok: false, error });
    }
  });
});

describe("community: one sender cannot set a price (31/10/2026)", () => {
  it("the true median: the middle value, or the average of the two middle ones", () => {
    expect(median([5])).toBe(5);
    expect(median([1, 100])).toBe(51); // 50.5 rounded
    expect(median([1, 100, 104])).toBe(100);
    expect(median([1, 1, 100, 100])).toBe(51);
    expect(lowerMedian([5, 1])).toBe(1); // still there for the Companion's own charts
  });

  it("the server publishes an item only with minSendersToPublish (3) different senders", () => {
    expect(LIMITS.minSendersToPublish).toBe(3);
    const state = emptyState("m:x", NOW);
    mergeContribution(state, contribution({ items: [[1, 999, 1, NOW], [2, 100, 4, NOW]] }), "mallory", NOW);
    mergeContribution(state, contribution({ items: [[1, 999, 1, NOW], [2, 110, 6, NOW]] }), "mallory2", NOW);
    expect(buildSnapshot(state, NOW, LIMITS.minSendersToPublish).items).toEqual({});
    mergeContribution(state, contribution({ items: [[2, 120, 8, NOW]] }), "honest", NOW);
    const items = buildSnapshot(state, NOW, LIMITS.minSendersToPublish).items;
    expect(items["1"]).toBeUndefined();
    expect(items["2"]).toEqual([110, NOW, 6, 3]);
  });

  it("a time later than the server's is kept as the server's; a full item keeps the older accounts", () => {
    const state = emptyState("m:x", NOW);
    for (let i = 0; i < LIMITS.maxContributorsPerItem; i++) {
      mergeContribution(state, contribution({ items: [[1, 1, 1, NOW + 120]] }), `fake${i}`, NOW, { since: NOW - 3 * 86_400 });
    }
    expect(state.items["1"].every((e) => e[3] === NOW)).toBe(true);
    // An honest account older than the fakes stays, even with an older price.
    expect(mergeContribution(state, contribution({ items: [[1, 100, 1, NOW - 600]] }), "honest", NOW + 60, { since: NOW - 300 * 86_400 })).toBe(1);
    expect(state.items["1"].some((e) => e[0] === "honest")).toBe(true);
    // A newer account than all of them is not kept, and changes nothing.
    expect(mergeContribution(state, contribution({ items: [[1, 5, 1, NOW]] }), "newbie", NOW + 60, { since: NOW })).toBe(0);
    expect(state.items["1"].some((e) => e[0] === "newbie")).toBe(false);
  });
});

describe("community: the server's merge and snapshot", () => {
  it("one sender counts once; a newer price of the same sender replaces the old one", () => {
    const state = emptyState("forever:US:pvp:Horde", NOW);
    expect(mergeContribution(state, contribution(), "alice", NOW)).toBe(2);
    expect(mergeContribution(state, contribution(), "alice", NOW)).toBe(0); // the same scan twice
    mergeContribution(state, contribution({ items: [[2589, 110, 400, NOW]] }), "alice", NOW);
    expect(state.items["2589"]).toEqual([["alice", 110, 400, NOW, 1, NOW]]);
  });

  it("the median of the fresh prices: one fake sender cannot move the price", () => {
    const state = emptyState("m:x", NOW);
    mergeContribution(state, contribution({ items: [[2589, 100, 10, NOW]] }), "a", NOW);
    mergeContribution(state, contribution({ items: [[2589, 104, 20, NOW]] }), "b", NOW);
    mergeContribution(state, contribution({ items: [[2589, 1, 30, NOW]] }), "fake", NOW);
    mergeContribution(state, contribution({ items: [[2589, 1, 30, NOW - LIMITS.freshSeconds - 60]] }), "old", NOW);
    const snapshot = buildSnapshot(state, NOW);
    expect(snapshot.items["2589"]).toEqual([100, NOW, 20, 3]);
    expect(lowerMedian([5, 1])).toBe(1);
    expect(validateSnapshot(snapshot, "m:x").ok).toBe(true);
    expect(validateSnapshot(snapshot, "m:other").ok).toBe(false);
  });

  it("forgets old prices, and keeps at most 20 senders per item", () => {
    const state = emptyState("m:x", NOW);
    for (let i = 0; i < 30; i++) {
      mergeContribution(state, contribution({ items: [[1, 100 + i, 1, NOW - i]] }), `s${i}`, NOW);
    }
    expect(state.items["1"]).toHaveLength(LIMITS.maxContributorsPerItem);
    mergeContribution(state, contribution({ items: [[2, 5, 1, NOW]] }), "s", NOW);
    expect(Object.keys(buildSnapshot(state, NOW + LIMITS.keepSeconds + 10).items)).toEqual([]);
  });
});

describe("community: cheap accounts cannot set a price (31/10/2026, rounds 2 and 3)", () => {
  const ITEM = 2589;
  const AGED = NOW - 3 * 86_400;
  const OLD = NOW - 400 * 86_400;
  const SENDER = { since: AGED };
  const row = (price: number, at = NOW): Contribution => contribution({ items: [[ITEM, price, 5, at]] });
  /** The published price of the item, with the server's rule (3 senders). */
  const publish = (state: ReturnType<typeof emptyState>, now = NOW) =>
    buildSnapshot(state, now, LIMITS.minSendersToPublish).items[String(ITEM)] ?? null;
  const senders = (state: ReturnType<typeof emptyState>, list: Array<[string, number, { since: number }]>, now = NOW) => {
    for (const [who, price, standing] of list) mergeContribution(state, row(price, now), who, now, standing);
  };

  it("the weighted middle: always a value sent, a strict minority never moves it, a far tie publishes nothing", () => {
    expect(weightedMiddle([[100, 1]])).toBe(100);
    expect(weightedMiddle([[100, 1], [1e12, 1]])).toBeNull(); // 1 vs 1, far apart: nothing (never ~5e11)
    expect(weightedMiddle([[100, 1], [110, 1]])).toBe(100); // 1 vs 1, close: the lower one
    expect(weightedMiddle([[100, 1], [100, 1], [100, 1], [1e12, 1], [1e12, 1], [1e12, 1]])).toBeNull(); // 3 vs 3
    expect(weightedMiddle([[100, 1], [100, 1], [100, 1], [1, 1], [1, 1], [1, 1]])).toBeNull(); // pulled down: nothing
    expect(weightedMiddle([[100, 1], [101, 1], [102, 1], [1e12, 1], [1e12, 1]])).toBe(102);
    expect(weightedMiddle([[5, 0]])).toBeNull();
  });

  it("two senders publish nothing, even on an item nobody else reports", () => {
    const state = emptyState("m:x", NOW);
    senders(state, [["sybil1", 1e12, SENDER], ["sybil2", 1e12, SENDER]]);
    expect(publish(state)).toBeNull();
  });

  it("a tie (1 vs 1, 3 vs 3) never publishes half of a huge value", () => {
    const one = emptyState("m:x", NOW);
    senders(one, [["honest", 10_000, SENDER], ["sybil", 1e12, SENDER]]);
    expect(publish(one)).toBeNull();
    const three = emptyState("m:x", NOW);
    senders(three, [["h1", 10_000, SENDER], ["h2", 10_000, SENDER], ["h3", 10_000, SENDER], ["s1", 1e12, SENDER], ["s2", 1e12, SENDER], ["s3", 1e12, SENDER]]);
    expect(publish(three)).toBeNull();
    // Three honest vs two fakes: the honest price.
    const control = emptyState("m:x", NOW);
    senders(control, [["h1", 10_000, SENDER], ["h2", 10_000, SENDER], ["h3", 10_000, SENDER], ["s1", 1e12, SENDER], ["s2", 1e12, SENDER]]);
    expect(publish(control)?.[0]).toBe(10_000);
  });

  it("every sender counts once: an older entry written with weight 3 counts 1 too", () => {
    const state = readState({
      v: 1, market: "m:x", updatedAt: NOW,
      items: { [String(ITEM)]: [["p1", 10_000, 5, NOW, 3, OLD], ["p2", 10_000, 5, NOW, 3, OLD], ["s1", 1e12, 5, NOW, 1, AGED], ["s2", 1e12, 5, NOW, 1, AGED], ["s3", 1e12, 5, NOW, 1, AGED]] },
    }, "m:x", NOW);
    expect(publish(state)?.[0]).toBe(1e12); // 3 of 5
    mergeContribution(state, row(10_500), "p3", NOW, SENDER);
    expect(state.items[String(ITEM)].find((e) => e[0] === "p3")?.slice(4)).toEqual([1, AGED]);
    expect(publish(state)).toBeNull(); // 3 vs 3, far apart: nothing
  });

  it("20 aged fakes uploading every hour do not push out older honest senders", () => {
    const state = emptyState("m:x", NOW);
    for (let i = 0; i < 20; i++) mergeContribution(state, row(10_000, NOW - 1800), `honest${i}`, NOW - 1500, { since: OLD + i });
    for (let hour = 0; hour < 5; hour++) {
      const now = NOW + hour * 3600;
      for (let i = 0; i < 20; i++) {
        const c = validateContribution({ ...row(1e12, now + 420), scannedAt: now + 300 }, now);
        expect(c.ok).toBe(true);
        if (c.ok) mergeContribution(state, c.value, `sybil${i}`, now, SENDER);
      }
    }
    const entries = state.items[String(ITEM)];
    expect(entries).toHaveLength(LIMITS.maxContributorsPerItem);
    expect(entries.every((e) => e[0].startsWith("honest"))).toBe(true);
    // An account older than the newest honest one gets in.
    mergeContribution(state, row(10_100, NOW), "veteran", NOW, { since: OLD - 1 });
    expect(state.items[String(ITEM)].some((e) => e[0] === "veteran")).toBe(true);
    expect(state.items[String(ITEM)]).toHaveLength(LIMITS.maxContributorsPerItem);
  });

  it("no price lock (round 3): once the fakes stop, the honest middle is published again at once", () => {
    const state = emptyState("m:x", NOW);
    senders(state, [["h1", 100, SENDER], ["h2", 100, SENDER], ["h3", 100, SENDER], ["h4", 100, SENDER]], NOW - 3600);
    expect(publish(state, NOW - 3600)?.[0]).toBe(100);
    // Five fakes outnumber the four honest players while their prices are fresh.
    senders(state, [["s1", 1e12, SENDER], ["s2", 1e12, SENDER], ["s3", 1e12, SENDER], ["s4", 1e12, SENDER], ["s5", 1e12, SENDER]], NOW);
    expect(publish(state)?.[0]).toBe(1e12);
    // The honest players scan again later; the fakes' prices are no longer fresh.
    const later = NOW + LIMITS.freshSeconds + 60;
    senders(state, [["h1", 100, SENDER], ["h2", 101, SENDER], ["h3", 102, SENDER], ["h4", 100, SENDER]], later);
    expect(publish(state, later)?.[0]).toBe(100);
  });

  it("an older state (entries without weight and since, old anchors) still reads and publishes; the anchors go", () => {
    const state = readState({
      v: 1, market: "m:x", updatedAt: NOW, published: { "7": [1, NOW, 1] },
      items: { "7": [["a", 100, 1, NOW], ["b", 101, 1, NOW], ["c", 102, 1, NOW]] },
    }, "m:x", NOW);
    expect(state).not.toHaveProperty("published");
    const snapshot = buildSnapshot(state, NOW, 3);
    expect(snapshot.items["7"]).toEqual([101, NOW, 1, 3]);
    expect(validateSnapshot(snapshot, "m:x").ok).toBe(true);
    // An old entry has the lowest standing: it goes first when the item is full.
    for (let i = 0; i < LIMITS.maxContributorsPerItem; i++) mergeContribution(state, contribution({ items: [[7, 100, 1, NOW]] }), `n${i}`, NOW, SENDER);
    expect(state.items["7"].some((e) => ["a", "b", "c"].includes(e[0]))).toBe(false);
  });

  it("an upload with an unknown field is refused; a good one comes back as a fresh copy", () => {
    const pad = { ...contribution(), pad: new Array(1000).fill(0) };
    expect(validateContribution(pad, NOW)).toEqual({ ok: false, error: "unknown field" });
    const raw = contribution();
    const checked = validateContribution(raw, NOW);
    expect(checked.ok).toBe(true);
    if (!checked.ok) return;
    expect(checked.value).toEqual(raw);
    expect(checked.value).not.toBe(raw);
    expect(checked.value.items[0]).not.toBe(raw.items[0]);
    // Packed in a typed array, it merges the same way.
    const packed = packContribution(checked.value);
    expect(packed.rows).toBeInstanceOf(Float64Array);
    expect(packed.rows.length).toBe(raw.items.length * 4);
    const a = emptyState("m:x", NOW);
    const b = emptyState("m:x", NOW);
    mergeContribution(a, raw, "x", NOW, SENDER);
    mergeContribution(b, packed, "x", NOW, SENDER);
    expect(b.items).toEqual(a.items);
  });
});

describe("data addon", () => {
  const input = {
    generatedAt: NOW,
    ack: { box0001abc: 7 },
    markets: {
      "US:Kel'Thuzad \"Raceway\":Alliance": { t: NOW, items: { "2589": [120, NOW, 500, 3] as [number, number, number, number] } },
    },
  };

  it("writes safe Lua strings and a TOC with the addon's games", () => {
    expect(luaString('a"b\\c\nç')).toBe('"a\\"b\\\\c\\010\\195\\167"');
    expect(renderDataAddonToc("16001")).toContain("## Interface: 16001");
    expect(renderDataAddonToc("16001")).toContain("## AllowLoadGameType: forever");
    expect(renderDataAddonToc("20506", null)).not.toContain("AllowLoadGameType"); // TBC: picked by its _TBC name
    expect(renderDataAddonToc("16001; os.exit()")).toMatch(/## Interface: 16001\n/);
    expect(interfaceFromToc("## Title: x\r\n## Interface: 16001\r\n")).toBe("16001");
  });

  it("splits the items in small functions (Lua's constant limit)", () => {
    const many: Record<string, [number, number, number, number]> = {};
    for (let i = 1; i <= 10; i++) many[String(i)] = [i, NOW, 1, 1];
    const lua = renderDataAddon({ generatedAt: NOW, ack: {}, markets: { m: { t: NOW, items: many } } }, 4);
    expect(lua.match(/^f = function\(i\)$/gm)).toHaveLength(3);
  });

  it.skipIf(!hasLuajit())("the game's Lua reads it", () => {
    const dir = mkdtempSync(join(tmpdir(), "apedo-data-"));
    try {
      const file = join(dir, "Data.lua");
      writeFileSync(file, renderDataAddon(input));
      const check = [
        `dofile(${luaString(file.replace(/\\/g, "/"))})`,
        "local D = AUCTIONDETONATOR_DATA",
        "assert(D.version == 1 and D.ack.box0001abc == 7)",
        `local row = D.markets["US:Kel'Thuzad \\"Raceway\\":Alliance"].items[2589]`,
        "assert(row[1] == 120 and row[3] == 500 and row[4] == 3)",
        "print('ok')",
      ].join(" ");
      expect(execFileSync("luajit", ["-e", check], { encoding: "utf8" }).trim()).toBe("ok");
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
