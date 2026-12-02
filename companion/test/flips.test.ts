import { describe, expect, it } from "vitest";
import { renderDataAddon, WEEKLY_RESETS } from "@apedo/shared";
import { openDatabase } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { FLIP_LIMITS, FlipFinder, findFlips } from "../src/main/flips";
import { HouseSeries, type HouseStore } from "../src/main/houses";

const HOUR = 3600;
const NOW = Date.parse("2026-12-02T12:00:00Z") / 1000;
const MARKET = "US:pve:Horde";
const options = { offset: () => 0, reset: WEEKLY_RESETS.us };
const noPause = async (): Promise<void> => undefined;

/**
 * 21 days of a house, one reading an hour. 1001: cheap at 07-10 UTC, dear at 22-01 UTC, 120 units leave a
 * day. 1002: the same hours but only 2 units a day. 1003: flat price, many units. 1004: a small swing (3%).
 */
function house(): HouseSeries {
  const series = new HouseSeries();
  const end = Math.floor(NOW / HOUR) * HOUR;
  for (let i = 21 * 24; i >= 0; i--) {
    const t = end - i * HOUR;
    const h = new Date(t * 1000).getUTCHours();
    const swing = h >= 7 && h < 10 ? 800 : h >= 22 || h < 1 ? 1250 : 1000 + ((i * 7) % 11);
    const small = h >= 7 && h < 10 ? 985 : h >= 22 || h < 1 ? 1015 : 1000;
    // Units on sale fall through the day and come back at midnight: units leave every hour.
    series.add(t, [
      ["1001", swing, 400 - h * 5],
      ["1002", swing, 100 - (h >= 12 ? 1 : 0)],
      ["1003", 1000, 400 - h * 5],
      ["1004", small, 400 - h * 5],
    ]);
  }
  return series;
}

describe("the items to buy at one hour and sell at another", () => {
  it("keeps the items that sell and swing enough, best first", async () => {
    const flips = await findFlips(house(), options, 0.05, noPause);
    expect(flips.map((f) => f.itemId)).toEqual([1001]);
    const [flip] = flips;
    expect(flip.perDay).toBeGreaterThanOrEqual(FLIP_LIMITS.minPerDay);
    expect(flip.spread).toBeGreaterThan(0.3);
    // Bought near 800, sold near 1250 less the 5% cut.
    expect(flip.profit).toBeGreaterThan(300);
    expect(flip.profit).toBeLessThan(450);
  });

  it("a bigger cut (the neutral house) leaves less profit", async () => {
    const faction = await findFlips(house(), options, 0.05, noPause);
    const neutral = await findFlips(house(), options, 0.15, noPause);
    expect(neutral[0].profit).toBeLessThan(faction[0].profit);
  });

  it("works a market out again only when its house has a new hour", async () => {
    const db = openDatabase(":memory:");
    migrate(db);
    db.prepare("INSERT INTO house_markets (market, region, house, score, scan_at, matched_at) VALUES (?, ?, ?, ?, ?, ?)")
      .run(`forever:${MARKET}`, "us", 114, 0.9, NOW, NOW);
    const series = house();
    const store = { series: () => series } as unknown as HouseStore;
    const finder = new FlipFinder(db, store);
    expect(await finder.refresh([`forever:${MARKET}`], "pc")).toBe(true);
    expect(await finder.refresh([`forever:${MARKET}`], "pc")).toBe(false);
    expect(finder.forAddon(`forever:${MARKET}`)).toEqual({ t: series.newestAt(), items: [[1001, expect.any(Number)]] });
    // A market with no house: nothing.
    expect(await finder.refresh(["forever:US:pve:Alliance"], "pc")).toBe(false);
    expect(finder.forAddon("forever:US:pve:Alliance")).toBeNull();
    db.close();
  });

  it("goes to the game in the data addon", () => {
    const lua = renderDataAddon({
      generatedAt: 1, ack: {}, markets: {},
      flips: { [MARKET]: { t: 1796205600, items: [[1001, 120], [0, 5], [1002, 0]] } },
    });
    expect(lua).toContain("D.flips = {}");
    expect(lua).toContain('D.flips["US:pve:Horde"] = { t = 1796205600, items = {{1001,120}} }');
  });
});
