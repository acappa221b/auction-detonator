import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import {
  GRID_PATHS, gridLetter, HOUSE_PATHS, houseFaction, hourlyPattern, renderDataAddon, tableTotals, WEEKLY_RESETS, type HouseGrid, type HouseIndex, type HouseTable,
} from "@apedo/shared";
import { writeDataAddon } from "../src/main/dataaddon";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { HOUSE_GRID, HouseFetcher, houseGridForAddon, houseItemGrid, HouseStore } from "../src/main/houses";
import { longGrid } from "../src/main/hourly";
import { Logger } from "../src/main/logger";

const T0 = Date.parse("2026-12-02T10:22:38Z") / 1000;
const MARKET = "forever:US:normal:Horde";
let dir: string;
let db: Database;
let logger: Logger;
let now: number;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-grid-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
  now = T0 + 600;
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

function fakeCloud() {
  const files = new Map<string, Buffer>();
  const asked: string[] = [];
  return {
    files,
    asked,
    put(path: string, value: unknown) {
      files.set(path, gzipSync(JSON.stringify(value)));
    },
    async download(path: string): Promise<Uint8Array | null> {
      asked.push(path);
      return files.get(path) ?? null;
    },
  };
}

function tableOf(house: number, name: string, at: number, count: number, base: number): HouseTable {
  const items: HouseTable["items"] = {};
  for (let id = 1; id <= count; id++) items[String(id)] = [base + id, base + id, 10, 2];
  return { v: 1, region: "us", house, name, at, items };
}

/** Our Horde house 114 (the scan's prices) and another Horde house. */
function publish(cloud: ReturnType<typeof fakeCloud>, at: number): void {
  const tables = [tableOf(113, "Horde Auction House", at, 400, 5000), tableOf(114, "Horde Auction House", at, 400, 1000)];
  const index: HouseIndex = {
    v: 1, region: "us", checkedAt: at + 300,
    houses: tables.map((t) => ({ id: t.house, name: t.name, faction: houseFaction(t.name), modified: new Date(t.at * 1000).toUTCString(), at: t.at, ...tableTotals(t) })),
  };
  cloud.put(HOUSE_PATHS.index("us"), index);
  for (const table of tables) cloud.put(HOUSE_PATHS.latest("us", table.house), table);
}

function scan(count: number, base: number, at: number): void {
  const insert = db.prepare("INSERT OR REPLACE INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)");
  for (let id = 1; id <= count; id++) insert.run("US:normal:Horde", id, at, base + id, 10);
  db.prepare("INSERT OR REPLACE INTO scans (id, market, flavor, started_at, ended_at, items, kind, ok, game_folder) VALUES (?, ?, 'forever', ?, ?, ?, 'summary', 1, '_forever_')")
    .run(`scan-${at}`, "US:normal:Horde", at - 60, at, count);
}

/** One item of a grid: a value per UTC cell (NaN = empty) and the same count of weeks in every cell. */
function gridText(value: (cell: number) => number, weeks: number): string {
  let cells = "";
  let counts = "";
  for (let c = 0; c < 168; c++) {
    const v = value(c);
    cells += gridLetter(v);
    counts += (Number.isFinite(v) ? weeks : 0).toString(36);
  }
  return cells + counts;
}

function gridOf(weeks: number, at: number, items: Record<string, string>, house = 114): HouseGrid {
  const list: string[] = [];
  for (let w = 0; w < weeks; w++) list.push(new Date(Date.parse("2026-09-06T00:00:00Z") + w * 7 * 86_400_000).toISOString().slice(0, 10));
  return { v: 1, region: "us", house, at, weeks: list, items };
}

async function followed(cloud: ReturnType<typeof fakeCloud>) {
  publish(cloud, T0);
  scan(400, 1000, T0 - 1800);
  const store = new HouseStore(join(dir, "houses"));
  const houses = new HouseFetcher(db, cloud, store, logger, () => now);
  return { store, houses };
}

describe("the long grid on this PC", () => {
  it("downloads the grid of the followed house, again only after 6 hours, and keeps the newest", async () => {
    const cloud = fakeCloud();
    cloud.put(GRID_PATHS.grid("us", 114), gridOf(13, T0 - 3600, { "5": gridText(() => -0.1, 13) }));
    cloud.put(GRID_PATHS.grid("us", 113), gridOf(13, T0 - 3600, { "5": gridText(() => 0.2, 13) }, 113));
    const { store, houses } = await followed(cloud);
    expect(await houses.refresh([MARKET])).toEqual([MARKET]);
    expect(store.grid("us", 114)?.weeks).toHaveLength(13);
    expect(store.grid("us", 113)).toBeNull(); // not our house
    const item = houseItemGrid(db, store, MARKET, 5)!;
    expect(item.weeks).toBe(13);
    expect(item.values[0]).toBeCloseTo(-0.1);
    expect(item.counts[0]).toBe(13);
    expect(houseItemGrid(db, store, MARKET, 6)).toBeNull();

    // An hour later the grid is not asked for again; 6 hours later a newer one replaces it.
    cloud.put(GRID_PATHS.grid("us", 114), gridOf(13, T0 + 3600, { "5": gridText(() => 0.05, 13) }));
    now += 3600;
    await houses.refresh([MARKET]);
    expect(cloud.asked.filter((p) => p.endsWith("grid.json.gz"))).toHaveLength(1);
    now += HOUSE_GRID.refreshSeconds;
    expect(await houses.refresh([MARKET])).toEqual([MARKET]);
    expect(houseItemGrid(db, store, MARKET, 5)!.values[0]).toBeCloseTo(0.05);

    // A grid of another house or of another shape is refused; no grid on the server changes nothing.
    cloud.put(GRID_PATHS.grid("us", 114), { ...gridOf(13, T0 + 9000, {}), house: 113 });
    now += HOUSE_GRID.refreshSeconds;
    expect(await houses.refresh([MARKET])).toEqual([]);
    cloud.files.delete(GRID_PATHS.grid("us", 114));
    now += HOUSE_GRID.refreshSeconds;
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(houseItemGrid(db, store, MARKET, 5)!.values[0]).toBeCloseTo(0.05);
  });

  it("goes to the game from 5 weeks on: plain items, empty cells as dots", async () => {
    const cloud = fakeCloud();
    cloud.put(GRID_PATHS.grid("us", 114), gridOf(4, T0 - 3600, { "5": gridText(() => -0.1, 4) }));
    const { store, houses } = await followed(cloud);
    await houses.refresh([MARKET]);
    expect(houseGridForAddon(db, store, MARKET)).toBeNull(); // the game's own 30 days are as good

    const items = {
      "5": gridText((c) => (c < 24 ? -0.12 : NaN), 6),
      "6": gridText(() => NaN, 0),
      "7:b12720": gridText(() => 0.1, 6),
    };
    cloud.put(GRID_PATHS.grid("us", 114), gridOf(6, T0, items));
    now += HOUSE_GRID.refreshSeconds;
    await houses.refresh([MARKET]);
    const grid = houseGridForAddon(db, store, MARKET)!;
    expect(grid.weeks).toBe(6);
    expect(Object.keys(grid.items)).toEqual(["5"]);
    expect(grid.items["5"]).toHaveLength(336);
    expect(grid.items["5"].slice(0, 24)).toBe(gridLetter(-0.12).repeat(24));
    expect(grid.items["5"].slice(24, 168)).toBe(".".repeat(144));
    expect(grid.items["5"].slice(168)).toBe("6".repeat(24) + "0".repeat(144));

    // The data addon carries it under the addon's market key.
    const root = join(dir, "wow");
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    const written = writeDataAddon(db, root, "_forever_", true, store);
    const lua = readFileSync(written?.path as string, "utf8");
    expect(lua).toContain('D.grid["US:normal:Horde"] = { t = ' + T0 + ", weeks = 6, items = {} }");
    expect(lua).toContain(`i[5]="${grid.items["5"]}"`);
  });

  it("never lets anything but the grid's letters into the Lua file", () => {
    const lua = renderDataAddon({
      generatedAt: 1, ack: {}, markets: {},
      grids: { "US:normal:Horde": { t: 5, weeks: 6, items: {
        "5": "V".repeat(168) + "6".repeat(168), "6": '"'.repeat(336), "7": "V".repeat(10), "-1": "V".repeat(336), "8": "V".repeat(168) + "Z".repeat(168),
      } } },
    });
    expect(lua).toContain(`i[5]="${"V".repeat(168)}${"6".repeat(168)}"`);
    expect(lua).not.toContain("i[8]");
    expect(lua).not.toContain("i[6]");
    expect(lua).not.toContain("i[7]");
    expect(lua).not.toContain("i[-1]");
  });

  it("moves the UTC cells to the clock shown and pulls them toward the profiles", () => {
    const points: Array<{ t: number; v: number }> = [];
    for (let k = 0; k < 24 * 7; k++) points.push({ t: T0 - k * 3600, v: 100 });
    const pattern = hourlyPattern(points, { offset: () => 0, reset: WEEKLY_RESETS.us, resetAnchor: null });
    const values = new Array<number>(168).fill(NaN);
    values[2 * 24 + 15] = -0.2; // Tuesday 15:00 UTC
    const counts = new Array<number>(168).fill(0);
    counts[2 * 24 + 15] = 8;
    const moved = longGrid(pattern, { values, counts }, -5 * 3600); // UTC-5: Tuesday 10:00
    expect(moved.grid[2][10].n).toBe(8);
    expect(moved.grid[2][10].thin).toBe(false);
    expect(moved.grid[2][10].raw).toBeCloseTo(-0.2);
    expect(moved.grid[2][10].value).toBeCloseTo((8 * -0.2) / 10);
    expect(moved.grid[2][15]).toEqual(pattern.grid[2][15]);
    // Sunday 02:00 UTC is Saturday 21:00 at UTC-5.
    values[2] = 0.1;
    counts[2] = 4;
    expect(longGrid(pattern, { values, counts }, -5 * 3600).grid[6][21].raw).toBeCloseTo(0.1);
  });
});
