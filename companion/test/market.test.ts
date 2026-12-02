import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { rebuildTransactions } from "../src/main/accounting";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { auctionsView, itemDetail, listMarkets, searchMarket } from "../src/main/market";

const DAY = 86_400;
const NOW = 1_760_000_000;
const TODAY = Math.floor(NOW / DAY);
const M = "US:pvp:Alliance";
let db: Database;
const now = (): number => NOW * 1000;

const FILE = `
AUCTIONDETONATOR_DB = {
["markets"] = { ["${M}"] = { ["items"] = {
[2589] = { ["m"] = 90, ["t"] = ${NOW - 600}, ["q"] = 300, ["h"] = { ${NOW - 7200}, 110, 400, ${NOW - 600}, 90, 300 },
  ["d"] = { [${TODAY - 2}] = { 95, 130, 500, 330, 3 }, [${TODAY - 1}] = { 100, 120, 450, 220, 2 }, [${TODAY}] = { 90, 110, 400, 200, 2 } },
  ["s"] = { [${TODAY - 1}] = { 40, 4400, 100, 120 }, [${TODAY}] = { 20, 1800, 90, 90 } } },
[4306] = { ["m"] = 600, ["t"] = ${NOW - 900}, ["q"] = 20 },
} } },
["names"] = { ["locale"] = "enUS", ["map"] = { [2589] = "Linen Cloth", [4306] = "Silk Cloth" } },
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["A"] = { ["name"] = "Ann", ["class"] = "MAGE",
  ["ledger"] = { ["entries"] = {
    { ["t"] = ${NOW - 5000}, ["k"] = "sold", ["n"] = "Linen Cloth", ["q"] = 20, ["g"] = 1900, ["u"] = "led00001" },
    { ["t"] = ${NOW - 4000}, ["k"] = "expired", ["n"] = "Silk Cloth", ["q"] = 5, ["g"] = 0, ["d"] = 30, ["u"] = "led00002" },
  } },
  ["inventory"] = { ["bags"] = { [2589] = 60 }, ["bagsAt"] = ${NOW - 100} },
  ["owned"] = { ["saved"] = ${NOW - 9000}, ["auctions"] = {
    { ["id"] = 1, ["itemID"] = 2589, ["item"] = "Linen Cloth", ["qty"] = 20, ["price"] = 100, ["ends"] = ${NOW + 3600} },
    { ["id"] = 2, ["itemID"] = 4306, ["item"] = "Silk Cloth", ["qty"] = 5, ["price"] = 700, ["ends"] = ${NOW - 3600} },
    { ["id"] = 3, ["itemID"] = 4306, ["item"] = "Silk Cloth", ["qty"] = 5, ["price"] = 650, ["ends"] = ${NOW - 1800} },
    { ["id"] = 4, ["itemID"] = 2589, ["item"] = "Linen Cloth", ["qty"] = 10, ["price"] = 95, ["ends"] = ${NOW + 7200} },
    { ["id"] = 5, ["itemID"] = 2589, ["item"] = "Linen Cloth", ["qty"] = 5, ["price"] = 85, ["ends"] = ${NOW + 7200} },
  } },
} },
}
`;

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
  const r = ingestFile(db, { path: "a.lua", account: "A", gameFolder: "_classic_" }, { read: () => Buffer.from(FILE), now });
  expect(r.status, r.error).toBe("ok");
  rebuildTransactions(db, now);
});
afterEach(() => db.close());

describe("market", () => {
  it("search: newest price, the typical price of 7 days, sales per day, your stock", () => {
    expect(listMarkets(db)[0]).toMatchObject({ key: M, items: 2 });
    const rows = searchMarket(db, { market: null, search: "", sort: "value", limit: 50 }, now);
    const linen = rows.find((r) => r.itemId === 2589)!;
    expect(linen).toMatchObject({ name: "Linen Cloth", price: 90, quantity: 300, source: "scan", typical7: 110, owned: 60 + 20 + 10 + 5 }); // bags + on the auction house
    expect(linen.change7).toBeCloseTo((90 - 110) / 110);
    expect(linen.soldPerDay).toBeCloseTo(60 / 7, 1);
    expect(linen.soldPrice).toBe(Math.round(6200 / 60));
    expect(searchMarket(db, { market: M, search: "silk", sort: "name", limit: 50 }, now).map((r) => r.itemId)).toEqual([4306]);
  });

  it("a newer community price wins, marked as such", () => {
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run(`forever:${M}`, NOW, JSON.stringify({ items: { 4306: [550, NOW - 60, 40, 3] } }), NOW);
    const silk = searchMarket(db, { market: M, search: "silk", sort: "value", limit: 5 }, now)[0];
    expect(silk).toMatchObject({ price: 550, source: "community", quantity: 40 });
  });

  it("the free Companion: only its own scans, never the community (search, item page, markets)", () => {
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 2, ?, ?)")
      .run(`forever:${M}`, NOW, JSON.stringify({ items: { 4306: [550, NOW - 60, 40, 3], 99999: [10, NOW - 60, 1, 1] } }), NOW);
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run("forever:EU:pvp:Alliance", NOW, JSON.stringify({ items: { 4306: [1, NOW, 1, 1] } }), NOW);
    const rows = searchMarket(db, { market: M, search: "", sort: "value", limit: 50 }, now, false);
    expect(rows.every((r) => r.source !== "community")).toBe(true);
    expect(rows.some((r) => r.itemId === 99999)).toBe(false);
    expect(rows.find((r) => r.itemId === 4306)?.source).toBe("scan");
    expect(itemDetail(db, 4306, M, now, false).community).toBeNull();
    expect(itemDetail(db, 4306, M, now).community).not.toBeNull();
    expect(listMarkets(db, false).map((m) => m.key)).toEqual([M]);
    expect(listMarkets(db).map((m) => m.key)).toContain(M);
  });

  it("item page: your sales are confirmed; the addon's sales are only probable", () => {
    const d = itemDetail(db, 2589, null, now);
    expect(d.points.map((p) => p.price)).toEqual([110, 90]);
    expect(d.days).toHaveLength(3);
    expect(d.sold.map((s) => s.units)).toEqual([40, 20]);
    expect(d.mine).toEqual([expect.objectContaining({ kind: "sold", quantity: 20, total: 1900, confidence: "confirmed" })]);
    expect(d.stock[0]).toMatchObject({ owner: "A", source: "bags", count: 60 });
    expect(d.typical7).toBe(110);
  });

  it("auctions: only the mail says sold or expired; an ended one without it is unknown; cheaper listings mean undercut", () => {
    const v = auctionsView(db, now);
    const state = (id: number, price: number) => v.rows.find((r) => r.itemId === id && r.unitPrice === price)!.state;
    expect(state(2589, 100)).toBe("sold"); // the mail of 20 Linen Cloth sold
    expect(state(4306, 700)).toBe("expired"); // its mail came
    expect(state(4306, 650)).toBe("unknown"); // ended, no mail yet: never "sold"
    expect(state(2589, 95)).toBe("undercut"); // someone lists it at 90
    expect(v.rows.find((r) => r.unitPrice === 95)!.lowestNow).toBe(90);
    expect(state(2589, 85)).toBe("active");
    expect(v.counts).toMatchObject({ sold: 1, undercut: 1, active: 1, expired: 1, unknown: 1 });
    expect(v.listedValue).toBe(95 * 10 + 85 * 5);
  });
});

describe("market: bait listings", () => {
  it("a price far above its typical one never tops the most valuable", () => {
    db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES (?, 9999, ?, 11111111100, 1)").run(M, NOW - 100);
    db.prepare("INSERT INTO price_days (market, item_id, day, low, high, avg, max_quantity, scans) VALUES (?, 9999, ?, 1000, 1000, 1000, 1, 1)").run(M, TODAY);
    const rows = searchMarket(db, { market: M, search: "", sort: "value", limit: 50 }, now);
    expect(rows[rows.length - 1].itemId).toBe(9999);
    expect(rows[0].itemId).toBe(2589); // the one that really sells
  });
});
