import { describe, expect, it } from "vitest";
import { readRealms } from "@apedo/shared";
import { openDatabase } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { itemHourly, realmOffsetAt } from "../src/main/hourly";
import { HouseSeries } from "../src/main/houses";

const HOUR = 3600;
const DAY = 86_400;
const NOW = Date.parse("2026-12-02T12:00:00Z");
const MARKET = "US:pve:Horde";
const ITEM = 2589;

function fresh() {
  const db = openDatabase(":memory:");
  migrate(db);
  return db;
}

/** 20 days of scans, one per hour: cheaper at 07-10 UTC, dearer at 22-01 UTC. */
function scans(db: ReturnType<typeof fresh>): void {
  const insert = db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)");
  const end = Math.floor(NOW / 1000 / HOUR) * HOUR;
  for (let i = 20 * 24; i >= 0; i--) {
    const t = end - i * HOUR;
    const h = new Date(t * 1000).getUTCHours();
    const price = h >= 7 && h < 10 ? 880 : h >= 22 || h < 1 ? 1120 : 1000 + ((i * 7) % 11);
    insert.run(MARKET, ITEM, t + 120, price, 300 - h * 5);
  }
}

describe("the hourly view of an item", () => {
  it("comes from your own scans when no auction house is followed", () => {
    const db = fresh();
    scans(db);
    const view = itemHourly(db, ITEM, MARKET, "pc", false, undefined, () => NOW);
    expect(view.source).toBe("scans");
    expect(view.points.length).toBeGreaterThan(400);
    expect(view.points.every((p) => p.t % HOUR === 0)).toBe(true);
    expect(view.units).toBeNull(); // units gone only from the auction house
    expect(view.pattern.cheapest).not.toBeNull();
    expect(view.calendar.length).toBeGreaterThanOrEqual(20);
    expect(view.resets.length).toBeGreaterThanOrEqual(2);
    expect(view.now?.price).toBeGreaterThan(0);
    expect(view.resetFromGame).toBe(false);
    db.close();
  });

  it("has nothing for an item with too few hours", () => {
    const db = fresh();
    db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)").run(MARKET, ITEM, NOW / 1000 - 3600, 100, 1);
    const view = itemHourly(db, ITEM, MARKET, "pc", false, undefined, () => NOW);
    expect(view.source).toBeNull();
    expect(view.points).toEqual([]);
    expect(view.now).toBeNull();
    db.close();
  });

  it("uses the realm's clock and reset the game told the addon", () => {
    const db = fresh();
    scans(db);
    const reset = Date.parse("2026-12-08T15:00:00Z") / 1000;
    db.prepare("INSERT INTO realm_clocks (realm, region, offset, reset, seen) VALUES (?, ?, ?, ?, ?)").run("Test", "us", -8 * HOUR, reset, NOW / 1000);
    const pc = itemHourly(db, ITEM, MARKET, "pc", false, undefined, () => NOW);
    const realm = itemHourly(db, ITEM, MARKET, "realm", false, undefined, () => NOW);
    expect(pc.clock).toBe("pc");
    expect(realm.clock).toBe("realm");
    expect(realm.realmClockKnown).toBe(true);
    expect(realm.resetFromGame).toBe(true);
    expect(realm.points[0].o).toBe(-8 * HOUR);
    expect(realm.resets.every((r) => (reset - r) % (7 * DAY) === 0)).toBe(true);
    db.close();
  });

  it("comes from the auction house when it is followed, with units gone", () => {
    const db = fresh();
    scans(db); // the market must be known
    db.prepare("INSERT INTO house_markets (market, region, house, score, scan_at, matched_at) VALUES (?, ?, ?, ?, ?, ?)")
      .run(`forever:${MARKET}`, "us", 114, 0.9, NOW / 1000, NOW / 1000);
    const series = new HouseSeries();
    const end = Math.floor(NOW / 1000 / HOUR) * HOUR;
    for (let i = 15 * 24; i >= 0; i--) series.add(end - i * HOUR, [[String(ITEM), 1000 + (i % 24), 500 - (i % 24) * 10]]);
    const store = { series: () => series, grid: () => null } as unknown as Parameters<typeof itemHourly>[5];
    const view = itemHourly(db, ITEM, MARKET, "pc", true, store, () => NOW);
    expect(view.source).toBe("house");
    expect(view.units).not.toBeNull();
    expect(view.units!.gone.some((g) => g > 0)).toBe(true);
    expect(view.longWeeks).toBeNull();

    // The house's long grid has more weeks: the day x hour map comes from it (UTC moved to the PC's clock).
    const cells = "V".repeat(3) + "L" + "V".repeat(164);
    const grid = { v: 1, region: "us", house: 114, at: NOW / 1000, weeks: Array.from({ length: 13 }, (_, i) => `w${i}`), items: { [ITEM]: cells + "d".repeat(168) } };
    const withGrid = { series: () => series, grid: () => grid } as unknown as Parameters<typeof itemHourly>[5];
    const long = itemHourly(db, ITEM, MARKET, "pc", true, withGrid, () => NOW);
    expect(long.longWeeks).toBe(13);
    const shift = Math.round(-new Date(NOW).getTimezoneOffset() / 60);
    const local = (((3 + shift) % 168) + 168) % 168;
    const cell = long.pattern.grid[Math.floor(local / 24)][local % 24];
    expect(cell.n).toBe(13);
    expect(cell.raw).toBeCloseTo(-0.1);
    db.close();
  });

  it("moves a realm's clock through summer time", () => {
    const row = { region: "us", offset: -8 * HOUR, reset: null, seen: Date.parse("2026-12-02T12:00:00Z") / 1000 };
    expect(realmOffsetAt(row, Date.parse("2026-07-01T12:00:00Z") / 1000)).toBe(-7 * HOUR);
    expect(realmOffsetAt(row, Date.parse("2026-12-10T12:00:00Z") / 1000)).toBe(-8 * HOUR);
    const summer = { ...row, offset: -7 * HOUR, seen: Date.parse("2026-07-01T12:00:00Z") / 1000 };
    expect(realmOffsetAt(summer, Date.parse("2026-12-10T12:00:00Z") / 1000)).toBe(-8 * HOUR);
  });

  it("reads the realms of the addon file, and drops a broken one", () => {
    const realms = readRealms({
      realms: {
        Good: { offset: -10800, reset: 1796742000, region: "US", seen: 1796205600 },
        Broken: { offset: -6.2e10, seen: 1796205600 },
        NoSeen: { offset: 0 },
      },
    });
    expect(realms).toEqual([
      { realm: "Good", region: "us", offset: -10800, reset: 1796742000, seen: 1796205600 },
      { realm: "Broken", region: "us", offset: null, reset: null, seen: 1796205600 },
    ]);
  });
});

describe("the hour-by-hour view of your items", () => {
  it("works out your items only, one at a time, and keeps them for the hour", async () => {
    const { yourItems, yourItemsHourly, forgetHourlyRows } = await import("../src/main/hourlyList");
    const db = fresh();
    scans(db);
    expect(yourItems(db)).toEqual([]);
    const empty = await yourItemsHourly(db, MARKET, "pc", false, undefined, () => NOW);
    expect(empty.total).toBe(0);
    db.prepare("INSERT INTO item_lists (name, updated_at, source) VALUES (?, ?, ?)").run("Mats", NOW / 1000, "app");
    db.prepare("INSERT INTO item_list_items (list_name, item_id, qty) VALUES (?, ?, ?)").run("Mats", ITEM, 1);
    db.prepare("INSERT INTO item_list_items (list_name, item_id, qty) VALUES (?, ?, ?)").run("Mats", 999_001, 1);
    expect(yourItems(db).sort()).toEqual([ITEM, 999_001].sort());
    forgetHourlyRows();
    const view = await yourItemsHourly(db, MARKET, "pc", false, undefined, () => NOW);
    expect(view.total).toBe(2);
    expect(view.rows.map((r) => r.itemId)).toEqual([ITEM]); // the other has no hours: left out
    const row = view.rows[0];
    expect(row.hours).toHaveLength(24);
    expect(row.price).toBeGreaterThan(0);
    expect(row.resetTotal).toBeGreaterThanOrEqual(1);
    // Kept for the hour: a new price is not seen until the rows are forgotten (new data forgets them).
    db.prepare("UPDATE price_points SET price = price * 2").run();
    expect((await yourItemsHourly(db, MARKET, "pc", false, undefined, () => NOW)).rows[0].price).toBe(row.price);
    forgetHourlyRows();
    expect((await yourItemsHourly(db, MARKET, "pc", false, undefined, () => NOW)).rows[0].price).toBe(row.price! * 2);
    db.close();
  });
});
