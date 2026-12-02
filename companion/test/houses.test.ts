import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import {
  addHour, decodeSlots, HOUSE_PATHS, houseFaction, setDay, tableTotals, type HouseHours, type HouseIndex, type HouseTable,
} from "@apedo/shared";
import { writeDataAddon } from "../src/main/dataaddon";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import {
  ADDON_HISTORY, HOUSE_MATCH, HouseFetcher, houseHistoryForAddon, houseItemPoints, houseMarketForAddon, houseOfMarket, HouseSeries, HouseStore, houseTarget,
  matchScan, ownScanHours,
} from "../src/main/houses";
import { itemDetail, searchMarket } from "../src/main/market";
import { Logger } from "../src/main/logger";

// 2026-11-10 20:22:38 UTC: a reading of that day, with the days before and after in the same months.
const T0 = Date.parse("2026-11-10T20:22:38Z") / 1000;
const MARKET = "forever:US:normal:Horde";
let dir: string;
let db: Database;
let logger: Logger;
let now: number;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-houses-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
  now = T0 + 600;
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

/** A fake cloud: Storage paths to gzip JSON. It counts every download. */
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

/** A house table: items 1..count at price base + id (lowest buyout and market price the same). */
function tableOf(house: number, name: string, at: number, count: number, base: number): HouseTable {
  const items: HouseTable["items"] = {};
  for (let id = 1; id <= count; id++) items[String(id)] = [base + id, base + id, 10, 2];
  return { v: 1, region: "us", house, name, at, items };
}

function indexOf(tables: HouseTable[], checkedAt: number): HouseIndex {
  return {
    v: 1, region: "us", checkedAt,
    houses: tables.map((t) => ({ id: t.house, name: t.name, faction: houseFaction(t.name), modified: new Date(t.at * 1000).toUTCString(), at: t.at, ...tableTotals(t) })),
  };
}

/** The player's scan of the market: items 1..count at price base + id. */
function scan(count: number, base: number, at: number, marketKey = "US:normal:Horde"): void {
  const insert = db.prepare("INSERT OR REPLACE INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)");
  for (let id = 1; id <= count; id++) insert.run(marketKey, id, at, base + id, 10);
  db.prepare("INSERT OR REPLACE INTO scans (id, market, flavor, started_at, ended_at, items, kind, ok, game_folder) VALUES (?, ?, 'forever', ?, ?, ?, 'summary', 1, '_forever_')")
    .run(`scan-${marketKey}-${at}`, marketKey, at - 60, at, count);
}

/** Three Horde houses (113 is another market, 114 is ours, 115 is empty) and an Alliance one with our very prices. */
function publish(cloud: ReturnType<typeof fakeCloud>, at: number, oursBase = 1000): HouseTable {
  const ours = tableOf(114, "Horde Auction House", at, 400, oursBase);
  const tables = [
    tableOf(110, "Alliance Auction House", at, 400, oursBase),
    tableOf(113, "Horde Auction House", at, 400, 5000),
    ours,
    { ...tableOf(115, "Horde Auction House", at, 0, 0) },
  ];
  cloud.put(HOUSE_PATHS.index("us"), indexOf(tables, at + 300));
  for (const table of tables) cloud.put(HOUSE_PATHS.latest("us", table.house), table);
  return ours;
}

function fetcher(cloud: ReturnType<typeof fakeCloud>, store = new HouseStore(join(dir, "houses"))) {
  return { store, houses: new HouseFetcher(db, cloud, store, logger, () => now) };
}

describe("which house is a market's", () => {
  it("reads the region and the faction of a WoW: Forever market only", () => {
    expect(houseTarget("forever:US:normal:Horde")).toEqual({ region: "us", faction: "Horde" });
    expect(houseTarget("forever:EU:pvp:Alliance")).toEqual({ region: "eu", faction: "Alliance" });
    expect(houseTarget("forever:TW:rp:Neutral")).toEqual({ region: "tw", faction: "Neutral" });
    expect(houseTarget("forever:CN:pvp:Horde")).toBeNull(); // China is not read
    expect(houseTarget("forever:R110:normal:Horde")).toBeNull(); // a game without a region
    expect(houseTarget("tbc:US:tbc:Dreamscythe:Horde")).toBeNull();
    expect(houseTarget("era:US:era:Ashkandi:Alliance")).toBeNull();
  });

  it("counts the scan's items a house sells, and those at the same lowest price", () => {
    const table = tableOf(114, "Horde Auction House", T0, 5, 100);
    expect(matchScan(new Map([[1, 101], [2, 102], [3, 999], [77, 5]]), table)).toEqual({ common: 3, exact: 2 });
  });

  it("matches the market with the house of its faction that has the scan's prices, and follows it", async () => {
    const cloud = fakeCloud();
    publish(cloud, T0);
    scan(400, 1000, T0 - 1800);
    const { store, houses } = fetcher(cloud);

    expect(await houses.refresh([MARKET, "tbc:US:tbc:Dreamscythe:Horde"])).toEqual([MARKET]);
    expect(houseOfMarket(db, MARKET)).toEqual({ market: MARKET, region: "us", house: 114, score: 1, scanAt: T0 - 1800, matchedAt: now });
    // The Alliance house has the same prices and is never looked at; the empty Horde house neither.
    expect(cloud.asked).not.toContain(HOUSE_PATHS.latest("us", 110));
    expect(cloud.asked).not.toContain(HOUSE_PATHS.latest("us", 115));
    expect(cloud.asked.filter((p) => p === HOUSE_PATHS.latest("us", 114))).toHaveLength(1); // the match's download is the one kept

    expect(store.latest("us", 114)?.at).toBe(T0);
    expect(store.hours("us", 114, "2026-11-10")?.hours).toEqual([T0]);
    expect(store.days("us", 114, "2026-11")?.days).toEqual(["2026-11-10"]);
    expect(store.has("us", 113)).toBe(false); // only our house is kept

    // Nothing new: one small file asked, nothing written.
    cloud.asked.length = 0;
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(cloud.asked).toEqual([HOUSE_PATHS.index("us")]);
  });

  it("does not guess: two houses alike, too few items or an old scan make no match, once per scan", async () => {
    const cloud = fakeCloud();
    const ours = publish(cloud, T0);
    cloud.put(HOUSE_PATHS.latest("us", 113), { ...ours, house: 113 }); // the other Horde house has the same prices
    scan(400, 1000, T0 - 1800);
    const { houses } = fetcher(cloud);
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(houseOfMarket(db, MARKET)).toBeNull();
    cloud.asked.length = 0;
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(cloud.asked).toEqual([HOUSE_PATHS.index("us")]); // the same scan is not tried again

    // A new scan, but of too few items.
    publish(cloud, T0);
    db.exec("DELETE FROM price_points");
    scan(HOUSE_MATCH.minCommon - 1, 1000, T0 - 600);
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(houseOfMarket(db, MARKET)).toBeNull();

    // A scan from two days before the house's list: not compared.
    db.exec("DELETE FROM price_points");
    scan(400, 1000, T0 - 2 * 86_400);
    const other = fetcher(cloud).houses;
    cloud.asked.length = 0;
    expect(await other.refresh([MARKET])).toEqual([]);
    expect(cloud.asked).toEqual([HOUSE_PATHS.index("us")]);
  });

  it("keeps a match until it is old, then checks it with a newer scan", async () => {
    const cloud = fakeCloud();
    publish(cloud, T0);
    scan(400, 1000, T0 - 1800);
    const { houses } = fetcher(cloud);
    await houses.refresh([MARKET]);

    // The next day the market's prices are house 113's. A new scan, but the match is one day old: kept.
    now = T0 + 86_400;
    publish(cloud, T0 + 86_000, 5000);
    cloud.put(HOUSE_PATHS.latest("us", 113), tableOf(113, "Horde Auction House", T0 + 86_000, 400, 7000));
    scan(400, 7000, T0 + 86_100);
    await houses.refresh([MARKET]);
    expect(houseOfMarket(db, MARKET)?.house).toBe(114);

    // After a week the next scan is compared again: the market moves to house 113.
    now = T0 + HOUSE_MATCH.recheckSeconds + 700;
    const at = now - 600;
    publish(cloud, at, 5000);
    cloud.put(HOUSE_PATHS.latest("us", 113), tableOf(113, "Horde Auction House", at, 400, 7000));
    scan(400, 7000, at + 100);
    expect(await houses.refresh([MARKET])).toEqual([MARKET]);
    expect(houseOfMarket(db, MARKET)).toMatchObject({ house: 113, scanAt: at + 100 });
  });
});

describe("the history kept on this PC", () => {
  async function matched(cloud: ReturnType<typeof fakeCloud>) {
    publish(cloud, T0);
    scan(400, 1000, T0 - 1800);
    const made = fetcher(cloud);
    await made.houses.refresh([MARKET]);
    return made;
  }

  it("adds each new table to the day here, without downloading the day file again", async () => {
    const cloud = fakeCloud();
    const { store, houses } = await matched(cloud);
    cloud.asked.length = 0;
    now = T0 + 3700;
    publish(cloud, T0 + 3600, 2000);
    expect(await houses.refresh([MARKET])).toEqual([MARKET]);
    expect(cloud.asked).toEqual([HOUSE_PATHS.index("us"), HOUSE_PATHS.latest("us", 114)]);
    const hours = store.hours("us", 114, "2026-11-10") as HouseHours;
    expect(hours.hours).toEqual([T0, T0 + 3600]);
    expect(hours.items["7"]).toEqual([1007, 1007, 10, 2007, 2007, 10]);
    expect(store.days("us", 114, "2026-11")?.items["7"]).toEqual([1007, 1507, 2007, 10]);
    expect(store.latest("us", 114)?.items["7"]).toEqual([2007, 2007, 10, 2]);
  });

  it("takes from the server, once per run, the readings and the days this PC missed", async () => {
    const cloud = fakeCloud();
    // The server has three readings of today and yesterday's row in the month.
    let serverDay: HouseHours | null = null;
    for (const at of [T0 - 7200, T0 - 3600, T0]) serverDay = addHour(serverDay, tableOf(114, "Horde Auction House", at, 400, 1000));
    cloud.put(HOUSE_PATHS.hours("us", 114, "2026-11-10"), serverDay);
    const yesterday = addHour(null, tableOf(114, "Horde Auction House", T0 - 86_400, 400, 900));
    cloud.put(HOUSE_PATHS.days("us", 114, "2026-11"), setDay(setDay(null, yesterday), serverDay as HouseHours));

    const { store } = await matched(cloud);
    expect(store.hours("us", 114, "2026-11-10")?.hours).toEqual([T0 - 7200, T0 - 3600, T0]);
    expect(store.days("us", 114, "2026-11")?.days).toEqual(["2026-11-09", "2026-11-10"]);
    expect(cloud.asked.filter((p) => p === HOUSE_PATHS.hours("us", 114, "2026-11-10"))).toHaveLength(1);
  });

  it("takes the last 30 days of the house once, then gives an item's readings and days from this PC", async () => {
    const cloud = fakeCloud();
    const dayBefore = addHour(addHour(null, tableOf(114, "Horde Auction House", T0 - 90_000, 400, 800)), tableOf(114, "Horde Auction House", T0 - 86_400, 400, 900));
    cloud.put(HOUSE_PATHS.hours("us", 114, "2026-11-09"), dayBefore);
    const october = setDay(null, addHour(null, tableOf(114, "Horde Auction House", Date.parse("2026-10-20T12:00:00Z") / 1000, 400, 500)));
    cloud.put(HOUSE_PATHS.days("us", 114, "2026-10"), october);
    const { store, houses } = await matched(cloud);

    // The first refresh asked for each of the 30 days before today, once (most have no file on the server).
    const asked = cloud.asked.filter((p) => p.startsWith(HOUSE_PATHS.hoursFolder("us", 114)));
    expect(asked).toHaveLength(31); // 30 past days and today's
    expect(new Set(asked).size).toBe(31);
    expect(asked).toContain(HOUSE_PATHS.hours("us", 114, "2026-10-11"));
    expect(asked).not.toContain(HOUSE_PATHS.hours("us", 114, "2026-10-10"));
    expect(store.complete("us", 114).hours).toHaveLength(30);
    expect(store.hours("us", 114, "2026-11-09")?.hours).toEqual([T0 - 90_000, T0 - 86_400]);

    cloud.asked.length = 0;
    const points = await houses.hourly(MARKET, "7", 3);
    expect(points).toEqual([
      { t: T0 - 90_000, min: 807, market: 807, quantity: 10 },
      { t: T0 - 86_400, min: 907, market: 907, quantity: 10 },
      { t: T0, min: 1007, market: 1007, quantity: 10 },
    ]);
    expect(cloud.asked).toEqual([]); // kept here
    // A second fetcher (the next run of the app) asks for no past day again.
    const next = fetcher(cloud, store).houses;
    await next.refresh([MARKET]);
    expect(cloud.asked.filter((p) => p.startsWith(HOUSE_PATHS.hoursFolder("us", 114)))).toEqual([]);
    cloud.asked.length = 0;

    expect(await houses.daily(MARKET, "7", 2)).toEqual([
      { day: "2026-10-20", low: 507, market: 507, high: 507, quantity: 10 },
      { day: "2026-11-10", low: 1007, market: 1007, high: 1007, quantity: 10 },
    ]);
    expect(cloud.asked).toEqual([HOUSE_PATHS.days("us", 114, "2026-10")]);
    expect(await houses.hourly("forever:US:pvp:Horde", "7", 3)).toEqual([]); // a market without a house
    expect(await houses.hourly(MARKET, "999999", 3)).toEqual([]);
  });

  it("removes the hour files older than 30 days on the first reading of a day", async () => {
    const cloud = fakeCloud();
    const { store, houses } = await matched(cloud);
    const old = addHour(null, tableOf(114, "Horde Auction House", Date.parse("2026-10-01T10:00:00Z") / 1000, 5, 1));
    store.saveHours(old);
    store.markComplete("us", 114, "hours", "2026-10-01");
    expect(store.hours("us", 114, "2026-10-01")).not.toBeNull();
    now = T0 + 86_400 + 600;
    publish(cloud, T0 + 86_400, 1000);
    await houses.refresh([MARKET]);
    expect(store.hours("us", 114, "2026-10-01")).toBeNull();
    // The days kept start 30 days before the new day: older ones leave the list too.
    expect(store.complete("us", 114).hours).not.toContain("2026-10-01");
    expect(store.complete("us", 114).hours).not.toContain("2026-10-11");
    expect(store.complete("us", 114).hours).toContain("2026-10-12");
    expect(store.hours("us", 114, "2026-11-10")).not.toBeNull();
  });

  it("refuses a table of another house or of another shape", async () => {
    const cloud = fakeCloud();
    const { store, houses } = await matched(cloud);
    now = T0 + 3700;
    publish(cloud, T0 + 3600, 2000);
    cloud.put(HOUSE_PATHS.latest("us", 114), { ...tableOf(113, "Horde Auction House", T0 + 3600, 400, 2000) });
    expect(await houses.refresh([MARKET])).toEqual([]);
    cloud.files.set(HOUSE_PATHS.latest("us", 114), gzipSync("{\"v\":1}"));
    expect(await houses.refresh([MARKET])).toEqual([]);
    expect(store.latest("us", 114)?.at).toBe(T0);
  });
});

describe("the house prices in the data addon", () => {
  it("carries the market price of the plain items of the market's house, in place of the community's", async () => {
    const cloud = fakeCloud();
    const ours = publish(cloud, T0);
    ours.items["7:b12720"] = [1, 1, 1, 1];
    ours.items["8"] = [1500, 1600, 30, 4];
    cloud.put(HOUSE_PATHS.latest("us", 114), ours);
    scan(400, 1000, T0 - 1800);
    const { store, houses } = fetcher(cloud);
    await houses.refresh([MARKET]);

    const market = houseMarketForAddon(db, store, MARKET);
    expect(market?.t).toBe(T0);
    expect(market?.src).toBe("house");
    expect(market?.items["8"]).toEqual([1600, T0, 30, 4]); // the market price, not the lowest buyout
    expect(market?.items["7:b12720"]).toBeUndefined();
    expect(Object.keys(market?.items ?? {})).toHaveLength(400);
    expect(houseMarketForAddon(db, store, "forever:US:pvp:Horde")).toBeNull();

    // A game folder with the addon: the data addon has the house's prices under the addon's market key.
    const root = join(dir, "wow");
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run(MARKET, T0 - 50, JSON.stringify({ v: 1, market: MARKET, generatedAt: T0 - 50, items: { "8": [1, T0 - 50, 1, 3] } }), T0);
    const written = writeDataAddon(db, root, "_forever_", true, store);
    expect(written).toMatchObject({ written: true, markets: 1, items: 400 });
    expect(written?.historyItems).toBe(400);
    const lua = readFileSync(written?.path as string, "utf8");
    expect(lua).toContain("US:normal:Horde");
    expect(lua).toContain("1600");
    expect(lua).toContain('src = "house"');
    expect(lua).toContain('D.history["US:normal:Horde"] = { t0 = ');
    // Without the house store (or with the cloud closed) the old path stays.
    expect(writeDataAddon(db, root, "_forever_", true)).toMatchObject({ markets: 1, items: 1, historyItems: 0 });
    expect(writeDataAddon(db, root, "_forever_", false, store)).toMatchObject({ markets: 0 });
    expect(existsSync(join(dir, "houses", "us", "114", "latest.json.gz"))).toBe(true);
  });
});

describe("the 30 days of hourly prices the game gets", () => {
  const HOUR = 3600;
  const H0 = Math.floor(T0 / HOUR) * HOUR; // the hour of the newest reading

  it("keeps one price per hour in a ring: a gap is empty, an old hour falls out", () => {
    const series = new HouseSeries();
    expect(series.start()).toBe(0);
    series.add(H0 - 2 * HOUR + 5, [["1", 100, 9], ["2", 50, 3]]);
    series.add(H0 - HOUR + 5, [["1", 100, 8]]); // item 2 not on sale this hour
    series.add(H0 + 5, [["1", 105, 7], ["2", 51, 2], ["3", 0, 5]]);
    expect(series.start()).toBe(H0 - (ADDON_HISTORY.slots - 1) * HOUR);
    const text = series.encode();
    expect(Object.keys(text).sort()).toEqual(["1", "2"]); // item 3 never had a price
    expect(decodeSlots(text["1"], 720).slice(-4)).toEqual([0, 100, 100, 105]);
    expect(decodeSlots(text["2"], 720).slice(-4)).toEqual([0, 50, 0, 51]);
    expect(text["1"]).toBe("*jx,2s*2,2x"); // 717 empty hours, two at 100, one at 105
    expect(series.points("1")).toEqual([
      { t: H0 - 2 * HOUR, price: 100, quantity: 9 }, { t: H0 - HOUR, price: 100, quantity: 8 }, { t: H0, price: 105, quantity: 7 },
    ]);
    expect(series.points("404")).toEqual([]);
    // The player's own scans fill the hours the house has no price for, and only those.
    const own = new Map<string, Array<[number, number]>>([
      ["2", [[H0 / HOUR - 1, 49], [H0 / HOUR, 999]]], // the hour item 2 was missing; and an hour the house has
      ["9", [[H0 / HOUR - 5, 70], [H0 / HOUR - 2000, 1]]], // an item the house never had; and an hour out of the window
    ]);
    const filled = series.encode(own);
    expect(decodeSlots(filled["2"], 720).slice(-4)).toEqual([0, 50, 49, 51]);
    expect(decodeSlots(filled["9"], 720).slice(-6)).toEqual([70, 0, 0, 0, 0, 0]);
    expect(decodeSlots(filled["9"], 720).filter((v) => v > 0)).toHaveLength(1);
    expect(filled["1"]).toBe(text["1"]);

    // Three hours with no reading, then one: the gap stays empty.
    series.add(H0 + 4 * HOUR, [["1", 110, 1]]);
    expect(decodeSlots(series.encode()["1"], 720).slice(-6)).toEqual([100, 105, 0, 0, 0, 110]);
    expect(decodeSlots(series.encode()["2"], 720).slice(-6)).toEqual([0, 51, 0, 0, 0, 0]);

    // A reading 31 days later: everything before fell out of the 720 hours.
    series.add(H0 + 31 * 24 * HOUR, [["1", 200, 1]]);
    expect(series.encode()).toEqual({ "1": "*jz,5k" });
    // A reading older than the window changes nothing.
    series.add(H0, [["2", 999, 1]]);
    expect(series.encode()).toEqual({ "1": "*jz,5k" });
  });

  it("builds the history of a market from the day files, and adds each new table", async () => {
    const cloud = fakeCloud();
    // The server has yesterday (two readings) and a day 29 days back.
    const yesterday = addHour(addHour(null, tableOf(114, "Horde Auction House", T0 - 90_000, 400, 800)), tableOf(114, "Horde Auction House", T0 - 86_400, 400, 900));
    cloud.put(HOUSE_PATHS.hours("us", 114, "2026-11-09"), yesterday);
    const longAgo = Date.parse("2026-10-12T10:00:00Z") / 1000;
    cloud.put(HOUSE_PATHS.hours("us", 114, "2026-10-12"), addHour(null, tableOf(114, "Horde Auction House", longAgo, 400, 300)));
    publish(cloud, T0);
    scan(400, 1000, T0 - 1800);
    const { store, houses } = fetcher(cloud);
    expect(await houses.refresh([MARKET])).toEqual([MARKET]);

    const history = houseHistoryForAddon(db, store, MARKET);
    expect(history).toMatchObject({ t0: H0 - 719 * HOUR, step: 3600, slots: 720 });
    expect(Object.keys(history?.items ?? {})).toHaveLength(400);
    const seven = decodeSlots(history?.items["7"] as string, 720);
    const slot = (at: number) => Math.floor((at - (H0 - 719 * HOUR)) / HOUR);
    expect(seven[slot(T0)]).toBe(1007);
    expect(seven[slot(T0 - 86_400)]).toBe(907);
    expect(seven[slot(T0 - 90_000)]).toBe(807);
    expect(seven[slot(longAgo)]).toBe(307);
    // The player's scan (half an hour before the list, in the hour before): its price fills that hour.
    expect(seven[slot(T0 - 1800)]).toBe(1007);
    expect(slot(T0 - 1800)).toBe(slot(T0) - 1);
    expect(seven.filter((v) => v > 0)).toHaveLength(5);
    expect(houseHistoryForAddon(db, store, "forever:US:pvp:Horde")).toBeNull();

    // The next hour's table goes into the series without reading the files again.
    now = T0 + 3700;
    publish(cloud, T0 + 3600, 2000);
    await houses.refresh([MARKET]);
    const after = houseHistoryForAddon(db, store, MARKET);
    expect(after?.t0).toBe(H0 - 718 * HOUR);
    const next = decodeSlots(after?.items["7"] as string, 720);
    expect(next.slice(-3)).toEqual([1007, 1007, 2007]);
    expect(next.filter((v) => v > 0)).toHaveLength(6);

    // A new run of the app builds the same from the files.
    const again = houseHistoryForAddon(db, new HouseStore(join(dir, "houses")), MARKET);
    expect(again).toEqual(after);
  });
});

describe("the past the API does not have, and the screens", () => {
  it("fills the hours before the server started with the prices of the player's own scans", async () => {
    const cloud = fakeCloud();
    publish(cloud, T0);
    // Scans of the days before: 3 days ago (two in the same hour: the last one counts) and yesterday.
    scan(400, 500, T0 - 3 * 86_400);
    scan(400, 520, T0 - 3 * 86_400 + 60);
    scan(400, 700, T0 - 86_400);
    scan(400, 1000, T0 - 1800);
    const { store, houses } = fetcher(cloud);
    await houses.refresh([MARKET]);

    const own = ownScanHours(db, "US:normal:Horde", T0 - 10 * 86_400);
    expect(own.get("7")).toEqual([
      [Math.floor((T0 - 3 * 86_400) / 3600), 527], [Math.floor((T0 - 86_400) / 3600), 707], [Math.floor((T0 - 1800) / 3600), 1007],
    ]);
    expect(ownScanHours(db, "US:normal:Horde", T0 - 10 * 86_400)).toBe(own); // kept until a new scan

    const history = houseHistoryForAddon(db, store, MARKET);
    const seven = decodeSlots(history?.items["7"] as string, 720);
    const slot = (at: number) => Math.floor(at / 3600) - Math.floor((history?.t0 ?? 0) / 3600);
    expect(seven[slot(T0 - 3 * 86_400)]).toBe(527);
    expect(seven[slot(T0 - 86_400)]).toBe(707);
    expect(seven[slot(T0)]).toBe(1007); // the house's own reading
    expect(seven.filter((v) => v > 0)).toHaveLength(4);
  });

  it("shows the house's prices in the search and its readings on the item page, with the cloud only", async () => {
    const cloud = fakeCloud();
    publish(cloud, T0);
    scan(400, 1000, T0 - 86_400); // yesterday's scan: the only thing this PC saw by itself
    db.prepare("INSERT INTO price_days (market, item_id, day, low, high, avg, max_quantity, scans) VALUES ('US:normal:Horde', 7, ?, 1007, 1007, 1007, 10, 1)")
      .run(Math.floor((T0 - 86_400) / 86_400));
    const { store, houses } = fetcher(cloud);
    await houses.refresh([MARKET]);
    now = T0 + 3700;
    publish(cloud, T0 + 3600, 2000);
    await houses.refresh([MARKET]);
    const clock = () => (T0 + 4000) * 1000;

    const detail = itemDetail(db, 7, "US:normal:Horde", clock, true, store);
    // Yesterday's scan, then the two readings of the house (each at the start of its hour).
    expect(detail.points.map((p) => p.price)).toEqual([1007, 1007, 2007]);
    expect(detail.points[2]).toEqual({ t: Math.floor((T0 + 3600) / 3600) * 3600, price: 2007, quantity: 10 });
    expect(detail.current).toMatchObject({ price: 2007, source: "community" });
    expect(detail.days.map((d) => d.day)).toEqual([Math.floor((T0 - 86_400) / 86_400), Math.floor(T0 / 86_400)]);
    expect(detail.days[1]).toEqual({ day: Math.floor(T0 / 86_400), low: 1007, high: 2007, avg: 1507, maxQuantity: 10 });
    expect(detail.community).toEqual({ price: 2007, at: T0 + 3600, quantity: 10, senders: 2 });

    // Without the cloud, or without the files: only your own scan.
    const alone = itemDetail(db, 7, "US:normal:Horde", clock, false, store);
    expect(alone.points.map((p) => p.price)).toEqual([1007]);
    expect(alone.current).toMatchObject({ price: 1007, source: "scan" });
    expect(itemDetail(db, 7, "US:normal:Horde", clock, true).points).toHaveLength(1);

    // The search: an item you never scanned has the house's price.
    const table = store.latest("us", 114) as HouseTable;
    table.items["90001"] = [800, 850, 30, 4];
    store.saveLatest(table);
    const rows = searchMarket(db, { market: "US:normal:Horde", search: "90001", limit: 10, sort: "value" }, clock, true, store);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ itemId: 90001, price: 850, quantity: 30, source: "community" });
    expect(searchMarket(db, { market: "US:normal:Horde", search: "90001", limit: 10, sort: "value" }, clock, false, store)).toEqual([]);
    expect(houseItemPoints(db, store, "forever:US:pvp:Horde", 7)).toBeNull();
  });
});
