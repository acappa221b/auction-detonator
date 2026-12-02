import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { addHour, type HouseHours, type HouseTable } from "@apedo/shared";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { marketHeatmap } from "../src/main/heatmap";
import { HouseSeries, HouseStore } from "../src/main/houses";
import { heatStep, squarify } from "../src/renderer/src/heatmapLayout";

const HOUR = 3600;
const DAY = 86_400;
const T0 = Math.floor(Date.parse("2026-11-17T12:00:00Z") / 1000 / HOUR) * HOUR;
const LINEN = 2589; // Trade Goods > Cloth
const WOOL = 2592; // Trade Goods > Cloth
const PEACEBLOOM = 2447; // Trade Goods > Herb
const POTION = 118; // Consumable > Potion
let dir: string;
let db: Database;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-heat-"));
  db = openDatabase(":memory:");
  migrate(db);
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

describe("HouseSeries.activity", () => {
  it("counts the units that left from one hour to the next, at the price of the hour before", () => {
    const series = new HouseSeries();
    const at = (h: number) => T0 - (10 * 24 - h) * HOUR;
    // 10 days of readings: the price goes from 100 to 200 over the days; 5 units leave every hour.
    for (let h = 0; h < 10 * 24; h++) series.add(at(h), [["7", h < 3 * 24 ? 100 : 200, 1000 - (h % 24) * 5]]);
    const week = series.activity(7 * 24).get("7");
    expect(week).toBeDefined();
    // 7 days of 23 drops of 5 units each (the stock comes back once a day: a rise counts nothing).
    expect(week?.units).toBe(7 * 23 * 5);
    expect(week?.now).toBe(200);
    expect(week?.then).toBe(100);
    expect(week?.unitsNow).toBe(1000 - 23 * 5);
  });

  it("does not count units gone over an hour with no reading", () => {
    const series = new HouseSeries();
    series.add(T0 - 3 * HOUR, [["7", 100, 50]]);
    series.add(T0, [["7", 100, 10]]); // two hours were not read in between
    expect(series.activity(24).get("7")?.units).toBe(0);
  });
});

describe("marketHeatmap", () => {
  function scan(market: string, rows: Array<[number, number, number]>, t: number): void {
    const insert = db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)");
    for (const [id, price, quantity] of rows) insert.run(market, id, t, price, quantity);
  }

  it("groups the estimated sales of your scans by class and subclass, biggest first", () => {
    const market = "US:normal:Horde";
    scan(market, [[LINEN, 100, 50], [WOOL, 300, 20], [PEACEBLOOM, 50, 10], [POTION, 40, 5]], T0 - 600);
    const sold = db.prepare("INSERT INTO sold_days (market, item_id, day, units, total, low, high) VALUES (?, ?, ?, ?, ?, ?, ?)");
    const today = Math.floor(T0 / DAY);
    sold.run(market, LINEN, today, 100, 10_000, 100, 100);
    sold.run(market, WOOL, today - 1, 50, 15_000, 300, 300);
    sold.run(market, PEACEBLOOM, today, 40, 2_000, 50, 50);
    sold.run(market, POTION, today - 2, 10, 400, 40, 40);
    sold.run(market, POTION, today - 30, 999, 999_999, 40, 40); // older than the days: not counted
    const days = db.prepare("INSERT INTO price_days (market, item_id, day, low, high, avg, max_quantity, scans) VALUES (?, ?, ?, ?, ?, ?, ?, 1)");
    days.run(market, LINEN, today, 100, 100, 110, 50);
    days.run(market, LINEN, today - 7, 100, 100, 100, 50);

    const heat = marketHeatmap(db, null, false, undefined, 7, () => T0 * 1000);
    expect(heat).toMatchObject({ market, source: "scans", metric: "traded", days: 7, total: 27_400 });
    expect(heat.classes.map((c) => c.classId)).toEqual([7, 0]);
    const goods = heat.classes[0];
    expect(goods.subs.map((s) => [s.subclassId, s.value])).toEqual([[5, 25_000], [9, 2_000]]);
    const cloth = goods.subs[0];
    expect(cloth.items.map((i) => i.id)).toEqual([WOOL, LINEN]);
    expect(cloth.items[1]).toMatchObject({ id: LINEN, value: 10_000, units: 100, price: 110 });
    expect(cloth.items[1].change).toBeCloseTo(0.1);
    expect(cloth.change).toBeCloseTo(0.1); // wool has no earlier price: only linen counts
    expect(heat.classes[1].subs[0]).toMatchObject({ classId: 0, subclassId: 1, value: 400, change: null });
  });

  it("shows the gold on sale of the newest scan when nothing was sold", () => {
    scan("US:normal:Horde", [[LINEN, 100, 50]], T0 - 600);
    const heat = marketHeatmap(db, null, false, undefined, 7, () => T0 * 1000);
    expect(heat).toMatchObject({ source: "scans", metric: "onSale", total: 5_000 });
  });

  it("uses the market's own auction house, read every hour, with the cloud open", () => {
    const market = "US:normal:Horde";
    scan(market, [[LINEN, 100, 50]], T0 - 600);
    db.prepare("INSERT INTO house_markets (market, region, house, score, scan_at, matched_at) VALUES (?, 'us', 114, 1, ?, ?)")
      .run(`forever:${market}`, T0, T0);
    const store = new HouseStore(join(dir, "houses"));
    let file: HouseHours | null = null;
    let last: HouseTable | null = null;
    for (let h = 8 * 24; h >= 0; h--) {
      const at = T0 - h * HOUR;
      const table: HouseTable = { v: 1, region: "us", house: 114, name: "Horde", at, items: {
        [String(LINEN)]: [90, h >= 7 * 24 ? 100 : 150, 500 - (h % 2) * 10, 5],
        [String(PEACEBLOOM)]: [40, 50, 30, 2],
      } };
      if (file && file.day !== new Date(at * 1000).toISOString().slice(0, 10)) store.saveHours(file);
      file = addHour(file, table);
      last = table;
    }
    if (file) store.saveHours(file);
    if (last) store.saveLatest(last);

    const heat = marketHeatmap(db, null, true, store, 7, () => T0 * 1000);
    expect(heat).toMatchObject({ source: "house", metric: "traded" });
    expect(heat.classes).toHaveLength(1);
    const cloth = heat.classes[0].subs[0];
    expect(cloth.items[0].id).toBe(LINEN);
    expect(cloth.items[0].units).toBeGreaterThan(0);
    expect(cloth.items[0].change).toBeCloseTo(0.5);
    // Peacebloom never moved: it is not traded, it is not in the map.
    expect(heat.classes[0].subs.some((s) => s.subclassId === 9)).toBe(false);
    // Without the cloud: your own scans only.
    expect(marketHeatmap(db, null, false, store, 7, () => T0 * 1000).source).toBe("scans");
  });

  it("is empty without a market", () => {
    expect(marketHeatmap(db, null, true)).toMatchObject({ market: null, source: "none", classes: [] });
  });
});

describe("the heatmap layout", () => {
  it("fills the box with tiles that do not overlap, sized by value", () => {
    const items = [60, 25, 10, 5].map((value, id) => ({ id, value }));
    const placed = squarify(items, (i) => i.value, { x: 0, y: 0, w: 400, h: 200 });
    expect(placed).toHaveLength(4);
    const area = placed.reduce((s, p) => s + p.rect.w * p.rect.h, 0);
    expect(area).toBeCloseTo(400 * 200);
    for (const p of placed) expect(p.rect.w * p.rect.h).toBeCloseTo((p.item.value / 100) * 400 * 200);
    for (const a of placed) {
      for (const b of placed) {
        if (a === b) continue;
        const overlap = Math.max(0, Math.min(a.rect.x + a.rect.w, b.rect.x + b.rect.w) - Math.max(a.rect.x, b.rect.x)) *
          Math.max(0, Math.min(a.rect.y + a.rect.h, b.rect.y + b.rect.h) - Math.max(a.rect.y, b.rect.y));
        expect(overlap).toBeLessThan(0.001);
      }
    }
    expect(squarify([], () => 1, { x: 0, y: 0, w: 10, h: 10 })).toEqual([]);
  });

  it("colors a change by its size", () => {
    expect(heatStep(null)).toBe("none");
    expect(heatStep(0.01)).toBe("flat");
    expect(heatStep(0.05)).toBe("up-1");
    expect(heatStep(-0.2)).toBe("down-2");
    expect(heatStep(4)).toBe("up-3");
  });
});
