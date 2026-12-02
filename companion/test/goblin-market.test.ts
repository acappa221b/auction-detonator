/**
 * Goblin Manager market facts: the community's daily history (community_days), the "normal" price
 * (like the Sniper: median of the previous days, without today, 2 days or more), sold per day, the
 * vendor prices and the weekday pattern.
 */
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Snapshot, SnapshotItem } from "@apedo/shared";
import vendorPrices from "../../packages/shared/src/vendor-prices.json";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { brasiliaDay, cachedMarketFacts, historyDaysOf, marketFacts, MAX_SAMPLES, recordCommunityDay } from "../src/main/goblin/market";
import { itemFacts } from "../src/main/items";

const MARKET = "forever:US:pvp:Horde";
const KEY = "US:pvp:Horde";
const HOUR = 3_600;
const DAY = 86_400;
const NOW = 1_760_000_000;
const TODAY = brasiliaDay(NOW);
/** Noon (Brasília) of a day index, plus some hours. */
const at = (day: number, hours = 0): number => day * DAY + 3 * HOUR + 12 * HOUR + hours * HOUR;

let db: Database;

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
});
afterEach(() => db.close());

function snap(t: number, items: Record<string, SnapshotItem>): Snapshot {
  return { v: 1, market: MARKET, generatedAt: t, items };
}

/** Stores the snapshot as the fetcher does and writes its day. */
function receive(t: number, items: Record<string, SnapshotItem>): void {
  const s = snap(t, items);
  db.prepare(
    `INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, ?, ?, ?)
     ON CONFLICT (market) DO UPDATE SET generated_at = excluded.generated_at, items = excluded.items, data = excluded.data, fetched_at = excluded.fetched_at`,
  ).run(MARKET, t, Object.keys(items).length, JSON.stringify(s), t);
  recordCommunityDay(db, s, t);
}

function ownScan(item: number, t: number, price: number, quantity: number): void {
  db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)").run(KEY, item, t, price, quantity);
}

describe("Brasília days", () => {
  it("a day starts at 03:00 UTC (UTC-3, no summer time)", () => {
    const start = TODAY * DAY + 3 * HOUR;
    expect(brasiliaDay(start)).toBe(TODAY);
    expect(brasiliaDay(start - 1)).toBe(TODAY - 1);
  });
});

describe("market facts", () => {
  it("a new game: no previous day, normal is null and historyDays is 0", () => {
    receive(NOW - 60, { "2589": [100, NOW - 120, 40, 3] });
    const facts = marketFacts(db, MARKET, NOW)!;
    expect(facts.market).toBe(MARKET);
    expect(facts.historyDays).toBe(0);
    const linen = facts.items.get(2589)!;
    expect(linen).toMatchObject({ price: 100, quantity: 40, seenAt: NOW - 120, senders: 3, normal: null, normalQuantity: null, soldPerDay: null, weekday: null });
  });

  it("normal = median of the previous days: 100/120/110 gives 110", () => {
    receive(at(TODAY - 3), { "2589": [100, at(TODAY - 3), 40, 2] });
    receive(at(TODAY - 2), { "2589": [120, at(TODAY - 2), 50, 2] });
    receive(at(TODAY - 1), { "2589": [110, at(TODAY - 1), 60, 2] });
    receive(NOW - 60, { "2589": [500, NOW - 60, 10, 2] }); // today does not count
    const facts = marketFacts(db, MARKET, NOW)!;
    expect(facts.historyDays).toBe(3);
    expect(facts.items.get(2589)).toMatchObject({ price: 500, normal: 110, normalQuantity: 50 });
  });

  it("one previous day is not enough for a normal price", () => {
    receive(at(TODAY - 1), { "2589": [110, at(TODAY - 1), 60, 2] });
    expect(marketFacts(db, MARKET, NOW)!.items.get(2589)!.normal).toBeNull();
  });

  it("only the last 7 days make the normal price", () => {
    receive(at(TODAY - 9), { "2589": [9000, at(TODAY - 9), 40, 2] });
    receive(at(TODAY - 8), { "2589": [9000, at(TODAY - 8), 40, 2] });
    receive(at(TODAY - 2), { "2589": [100, at(TODAY - 2), 40, 2] });
    receive(at(TODAY - 1), { "2589": [100, at(TODAY - 1), 40, 2] });
    expect(marketFacts(db, MARKET, NOW)!.items.get(2589)!.normal).toBe(100);
  });

  it("a day's median comes from all of its snapshots", () => {
    receive(at(TODAY - 1, -3), { "2589": [90, at(TODAY - 1, -3), 40, 2] });
    receive(at(TODAY - 1, -2), { "2589": [200, at(TODAY - 1, -2), 40, 2] });
    receive(at(TODAY - 1, -1), { "2589": [100, at(TODAY - 1, -1), 40, 2] });
    const row = db.prepare("SELECT median_price, median_quantity, last_quantity FROM community_days WHERE item_id = 2589").get();
    expect(row).toEqual({ median_price: 100, median_quantity: 40, last_quantity: 40 });
  });

  it("quantity 40 -> 25 -> 30 in one day counts 15 sold", () => {
    receive(at(TODAY - 1, -3), { "2589": [100, at(TODAY - 1, -3), 40, 2] });
    receive(at(TODAY - 1, -2), { "2589": [100, at(TODAY - 1, -2), 25, 2] });
    receive(at(TODAY - 1, -1), { "2589": [100, at(TODAY - 1, -1), 30, 2] });
    expect(db.prepare("SELECT sold, last_quantity FROM community_days WHERE item_id = 2589").get()).toEqual({ sold: 15, last_quantity: 30 });
    // The first snapshot of the next day is no sale (only drops inside one day count).
    receive(at(TODAY, -2), { "2589": [100, at(TODAY, -2), 5, 2] });
    expect(db.prepare("SELECT sold FROM community_days WHERE item_id = 2589 AND day = ?").get(TODAY)).toEqual({ sold: 0 });
    expect(marketFacts(db, MARKET, NOW)!.items.get(2589)!.soldPerDay).toBe(15);
  });

  it("a seesaw of senders (200 -> 5 -> 200 -> 5, the median moves between people) is no sale", () => {
    receive(at(TODAY - 1, -4), { "2589": [100, at(TODAY - 1, -4), 200, 1] });
    receive(at(TODAY - 1, -3), { "2589": [100, at(TODAY - 1, -3), 5, 2] });
    receive(at(TODAY - 1, -2), { "2589": [100, at(TODAY - 1, -2), 200, 1] });
    receive(at(TODAY - 1, -1), { "2589": [100, at(TODAY - 1, -1), 5, 2] });
    expect(db.prepare("SELECT sold, last_senders FROM community_days WHERE item_id = 2589").get()).toEqual({ sold: 0, last_senders: 2 });
  });

  it("one drop of more than half the quantity is ignored, and a day never sells more than its highest quantity", () => {
    receive(at(TODAY - 2, -2), { "2589": [100, at(TODAY - 2, -2), 200, 2] });
    receive(at(TODAY - 2, -1), { "2589": [100, at(TODAY - 2, -1), 5, 2] });
    expect(db.prepare("SELECT sold FROM community_days WHERE item_id = 2589").get()).toEqual({ sold: 0 });
    for (let i = 0; i < 6; i++) {
      const t = at(TODAY - 1, -6 + i);
      receive(t, { "2589": [100, t, i % 2 ? 60 : 100, 2] }); // 100 -> 60 -> 100 -> 60 -> 100 -> 60: 120 drops
    }
    expect(db.prepare("SELECT sold FROM community_days WHERE item_id = 2589 AND day = ?").get(TODAY - 1)).toEqual({ sold: 100 });
  });

  it("the same snapshot read twice changes nothing", () => {
    receive(at(TODAY - 1, -3), { "2589": [100, at(TODAY - 1, -3), 40, 2] });
    receive(at(TODAY - 1, -2), { "2589": [100, at(TODAY - 1, -3), 40, 2] });
    receive(at(TODAY - 1, -2), { "2589": [100, at(TODAY - 1, -2), 30, 2] });
    receive(at(TODAY - 1, -1), { "2589": [100, at(TODAY - 1, -2), 30, 2] });
    expect(db.prepare("SELECT sold FROM community_days WHERE item_id = 2589").get()).toEqual({ sold: 10 });
  });

  it("vendor prices: Arcanite Bar's sell price comes from the item facts, the buy price from the vendors", () => {
    receive(NOW - 60, { "12360": [400_000, NOW - 60, 5, 2], "2589": [100, NOW - 60, 5, 2], "159": [40, NOW - 60, 20, 2] });
    db.prepare("INSERT INTO vendor_prices (item_id, price) VALUES (2589, 133)").run();
    let facts = marketFacts(db, MARKET, NOW)!;
    const bar = facts.items.get(12360)!;
    expect(bar.vendorSell).toBe(itemFacts(12360)!.sellPrice);
    expect(bar.vendorSell).toBe(5000);
    expect(bar.vendorBuy).toBeNull(); // no vendor sells it
    expect(facts.items.get(2589)!.vendorBuy).toBe(133); // a vendor you opened
    // Refreshing Spring Water: the CMaNGOS table (Data/VendorData.lua) knows its price, no vendor opened.
    expect(facts.items.get(159)!.vendorBuy).toBe((vendorPrices as Record<string, number>)["159"]);
    expect(facts.items.get(159)!.vendorBuy).not.toBeNull();
    db.prepare("INSERT INTO vendor_prices (item_id, price) VALUES (159, 4)").run();
    facts = marketFacts(db, MARKET, NOW)!;
    expect(facts.items.get(159)!.vendorBuy).toBe(4); // what you saw wins over the table
  });

  it("deValue: the expected materials at min(price, normal); without a normal, only a price of 2 senders or yours", () => {
    const GLOVES = 1302; // Black Whelp Gloves: green armor, item level 18
    const DUST = 10940; // 0.75 x 2.5 = 1.875 each
    const ESSENCE = 10939; // 0.20 x 1.5 = 0.3 each
    const SHARD = 10978; // 0.05 each
    receive(at(TODAY - 2), { [DUST]: [80, at(TODAY - 2), 50, 3] });
    receive(at(TODAY - 1), { [DUST]: [80, at(TODAY - 1), 50, 3] });
    receive(NOW - 60, {
      [GLOVES]: [5000, NOW - 60, 1, 2],
      [DUST]: [100, NOW - 60, 50, 3], // normal 80 is lower: 80
      [ESSENCE]: [1000, NOW - 60, 5, 1], // one sender, no normal: not used
      "2589": [100, NOW - 60, 40, 3],
    });
    ownScan(SHARD, NOW - 100, 2000, 3); // your own scan: used
    let items = marketFacts(db, MARKET, NOW)!.items;
    expect(items.get(GLOVES)!.deValue).toBe(Math.floor(1.875 * 80 + 0.05 * 2000));
    expect(items.get(2589)!.deValue).toBeNull(); // Linen Cloth cannot be disenchanted
    db.prepare("DELETE FROM community_days").run();
    db.prepare("DELETE FROM price_points").run();
    receive(NOW - 30, { [GLOVES]: [5000, NOW - 30, 1, 2], [DUST]: [100, NOW - 30, 50, 1] });
    items = marketFacts(db, MARKET, NOW)!.items;
    expect(items.get(GLOVES)!.deValue).toBeNull(); // no material has a price to trust
  });

  it("weekday exists only with 21 days of history: 7 medians, Sunday to Saturday", () => {
    for (let d = TODAY - 20; d < TODAY; d++) receive(at(d), { "2589": [100 + ((d + 4) % 7), at(d), 40, 2] });
    let facts = marketFacts(db, MARKET, NOW)!;
    expect(facts.historyDays).toBe(20);
    expect(facts.items.get(2589)!.weekday).toBeNull();
    receive(at(TODAY - 21), { "2589": [100 + ((TODAY - 21 + 4) % 7), at(TODAY - 21), 40, 2] });
    facts = marketFacts(db, MARKET, NOW)!;
    expect(facts.historyDays).toBe(21);
    expect(facts.items.get(2589)!.weekday).toEqual([100, 101, 102, 103, 104, 105, 106]);
  });

  it("keeps at most 60 days", () => {
    receive(at(TODAY - 70), { "2589": [100, at(TODAY - 70), 40, 2] });
    receive(at(TODAY - 1), { "2589": [100, at(TODAY - 1), 40, 2] });
    const days = db.prepare("SELECT day FROM community_days ORDER BY day").all() as Array<{ day: number }>;
    expect(days.map((r) => r.day)).toEqual([TODAY - 1]);
  });

  it("price: the lower of your own scan and the community, each the newest within 6 hours", () => {
    receive(NOW - 600, { "2589": [100, NOW - 600, 40, 3], "2592": [80, NOW - 600, 10, 2], "4306": [700, NOW - 7 * HOUR, 5, 2] });
    ownScan(2589, NOW - 120, 95, 30); // cheaper: yours
    ownScan(2592, NOW - 9 * HOUR, 10, 99); // too old
    ownScan(2592, NOW - 300, 90, 12); // newest of yours, dearer than the community
    ownScan(2770, NOW - 200, 50, 7); // only you saw it
    const items = marketFacts(db, MARKET, NOW)!.items;
    expect(items.get(2589)).toMatchObject({ price: 95, quantity: 30, seenAt: NOW - 120, senders: 3, mine: true });
    expect(items.get(2592)).toMatchObject({ price: 80, quantity: 10, seenAt: NOW - 600, senders: 2, mine: false });
    expect(items.get(2770)).toMatchObject({ price: 50, quantity: 7, seenAt: NOW - 200, senders: 1, mine: true });
    expect(items.get(4306)).toMatchObject({ price: null, quantity: 0, seenAt: null, senders: 0, mine: false }); // the community's is too old
  });

  it("price: one of the two older than 30 minutes, the newer one wins (a cheap listing seen hours ago may be gone)", () => {
    receive(NOW - 60, { "2589": [100, NOW - 2 * HOUR, 40, 3], "2592": [80, NOW - 60, 10, 2], "2770": [60, NOW - 31 * 60, 5, 2] });
    ownScan(2589, NOW - 120, 120, 30); // dearer, but newer: yours
    ownScan(2592, NOW - 3 * HOUR, 10, 99); // cheaper, but hours old: the community's
    ownScan(2770, NOW - 29 * 60, 70, 4); // the community's is 31 minutes old: yours, the newer one
    const items = marketFacts(db, MARKET, NOW)!.items;
    expect(items.get(2589)).toMatchObject({ price: 120, quantity: 30, seenAt: NOW - 120, mine: true });
    expect(items.get(2592)).toMatchObject({ price: 80, quantity: 10, seenAt: NOW - 60, mine: false });
    expect(items.get(2770)).toMatchObject({ price: 70, quantity: 4, seenAt: NOW - 29 * 60, mine: true });
  });

  it("an unknown market gives null", () => {
    expect(marketFacts(db, MARKET, NOW)).toBeNull();
    expect(marketFacts(db, "not a market", NOW)).toBeNull();
  });
});

describe("market facts: cache and cost", () => {
  it("the cache returns the same object until new data arrives (a snapshot, your own scan, a file read)", () => {
    receive(NOW - 60, { "2589": [100, NOW - 60, 40, 3] });
    const first = cachedMarketFacts(db, MARKET, NOW);
    expect(first).not.toBeNull();
    expect(cachedMarketFacts(db, MARKET, NOW + 30)).toBe(first);
    expect(cachedMarketFacts(db, MARKET, NOW + 30)).toEqual(marketFacts(db, MARKET, NOW + 30));
    receive(NOW + 40, { "2589": [90, NOW + 40, 40, 3] }); // a new community snapshot
    const second = cachedMarketFacts(db, MARKET, NOW + 50);
    expect(second).not.toBe(first);
    expect(second!.items.get(2589)!.price).toBe(90);
    expect(cachedMarketFacts(db, MARKET, NOW + 55)).toBe(second);
    ownScan(2589, NOW + 56, 80, 5); // your own scan
    const third = cachedMarketFacts(db, MARKET, NOW + 57);
    expect(third).not.toBe(second);
    expect(third!.items.get(2589)!.price).toBe(80);
    db.prepare("INSERT INTO ingest_files (path, sha256, size, modified_at, read_at, status) VALUES ('x.lua', 'abc', 1, 1, 1, 'ok')").run();
    expect(cachedMarketFacts(db, MARKET, NOW + 58)).not.toBe(third); // a file read (vendor prices come with it)
    expect(cachedMarketFacts(db, "forever:EU:pvp:Alliance", NOW)).toBeNull();
  });

  it("historyDaysOf counts the previous days like marketFacts", () => {
    expect(historyDaysOf(db, MARKET, NOW)).toBe(0);
    for (const d of [TODAY - 30, TODAY - 9, TODAY - 2, TODAY - 1]) receive(at(d), { "2589": [100, at(d), 40, 2] });
    receive(NOW - 60, { "2589": [100, NOW - 60, 40, 2] }); // today does not count
    expect(historyDaysOf(db, MARKET, NOW)).toBe(4);
    expect(marketFacts(db, MARKET, NOW)!.historyDays).toBe(4);
  });

  it("a snapshot that only saw the same price again (same quantity and senders) writes nothing", () => {
    expect(recordCommunityDay(db, snap(at(TODAY - 1, -3), { "2589": [100, at(TODAY - 1, -3), 40, 2] }), NOW)).toBe(1);
    expect(recordCommunityDay(db, snap(at(TODAY - 1, -2), { "2589": [100, at(TODAY - 1, -2), 40, 2] }), NOW)).toBe(0);
    const row = db.prepare("SELECT samples FROM community_days WHERE item_id = 2589").get() as { samples: string };
    expect(JSON.parse(row.samples)).toHaveLength(1);
  });

  it("a day keeps at most 128 samples", () => {
    expect(MAX_SAMPLES).toBe(128);
    for (let i = 0; i < 300; i++) {
      recordCommunityDay(db, snap(at(TODAY - 1, -6), { "2589": [100 + (i % 50), at(TODAY - 1, -6) + i, 40, 2] }), NOW);
    }
    const row = db.prepare("SELECT samples FROM community_days WHERE item_id = 2589").get() as { samples: string };
    expect((JSON.parse(row.samples) as unknown[]).length).toBeLessThanOrEqual(MAX_SAMPLES);
  });

  it("5,000 items x 59 days: a cached read is instant and an unchanged snapshot is cheap", () => {
    const ITEMS = 5_000;
    const insert = db.prepare(
      `INSERT INTO community_days (market, item_id, day, median_price, median_quantity, last_price, last_quantity, last_seen, last_senders, sold, samples)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    db.exec("BEGIN");
    for (let d = TODAY - 59; d <= TODAY; d++) {
      for (let i = 0; i < ITEMS; i++) {
        const open = d >= TODAY - 1 ? JSON.stringify(Array.from({ length: 100 }, () => [1000 + i, 20])) : null;
        insert.run(MARKET, 100_000 + i, d, 1000 + i, 20, 1000 + i, 20, at(d), 3, 1, open);
      }
    }
    db.exec("COMMIT");
    const items: Record<string, SnapshotItem> = {};
    for (let i = 0; i < ITEMS; i++) items[String(100_000 + i)] = [1000 + i, NOW - 60, 20, 3];
    receive(NOW - 60, items); // today's row of every item already holds this price

    let t = performance.now();
    const same = recordCommunityDay(db, snap(NOW - 30, Object.fromEntries(Object.entries(items).map(([k, r]) => [k, [r[0], NOW - 30, r[2], r[3]]]))), NOW);
    const unchangedMs = performance.now() - t;
    expect(same).toBe(0);

    t = performance.now();
    const facts = cachedMarketFacts(db, MARKET, NOW)!;
    const firstMs = performance.now() - t;
    expect(facts.historyDays).toBe(59);
    expect(facts.items.size).toBe(ITEMS);
    t = performance.now();
    for (let i = 0; i < 10; i++) expect(cachedMarketFacts(db, MARKET, NOW)).toBe(facts);
    const cachedMs = (performance.now() - t) / 10;
    t = performance.now();
    historyDaysOf(db, MARKET, NOW);
    const daysMs = performance.now() - t;
    console.log(`goblin market cost: unchanged snapshot ${unchangedMs.toFixed(1)} ms, facts ${firstMs.toFixed(1)} ms, cached ${cachedMs.toFixed(2)} ms, historyDays ${daysMs.toFixed(2)} ms`);
    // Generous bounds (a slow PC): the point is the order of magnitude.
    expect(cachedMs).toBeLessThan(20);
    expect(daysMs).toBeLessThan(20);
    expect(unchangedMs).toBeLessThan(250);
  }, 60_000);
});
