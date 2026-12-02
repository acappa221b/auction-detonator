import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { rebuildTransactions } from "../src/main/accounting";
import { professionsView } from "../src/main/crafting";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";

const DAY = 86_400;
const NOW = 1_760_000_000;
const M = "US:pvp:Alliance";
let db: Database;
const now = (): number => NOW * 1000;

// Ann knows Bolt of Linen Cloth (2 Linen -> 1 Bolt) and a recipe with a material no one prices.
// She sold 10 bolts and 5 Wool Cloth (not crafted); she bought linen on the auction house.
const FILE = `
AUCTIONDETONATOR_DB = {
["markets"] = { ["${M}"] = { ["items"] = {
[2589] = { ["m"] = 100, ["t"] = ${NOW - 60}, ["q"] = 300 },
[2996] = { ["m"] = 400, ["t"] = ${NOW - 60}, ["q"] = 30, ["s"] = { [${Math.floor(NOW / DAY) - 1}] = { 14, 5600, 380, 420 } } },
[2997] = { ["m"] = 900, ["t"] = ${NOW - 60}, ["q"] = 10 },
} } },
["vendorBuy"] = { [2320] = 10, [2589] = 150 },
["names"] = { ["locale"] = "enUS", ["map"] = { [2589] = "Linen Cloth", [2996] = "Bolt of Linen Cloth", [2997] = "Bolt of Woolen Cloth", [2320] = "Coarse Thread", [2592] = "Wool Cloth", [9999] = "Rare Spice" } },
}
AUCTIONDETONATOR_ACCOUNT = { ["chars"] = { ["A"] = { ["name"] = "Ann", ["surname"] = "Gold", ["class"] = "MAGE",
  ["professions"] = { { ["name"] = "Tailoring", ["id"] = 197, ["rank"] = 150, ["max"] = 225 }, { ["name"] = "Cooking", ["id"] = 185, ["rank"] = 40, ["max"] = 75 } },
  ["recipes"] = {
    [2963] = { ["n"] = "Bolt of Linen Cloth", ["p"] = "Tailoring", ["o"] = 2996, ["qn"] = 1, ["qx"] = 1, ["r"] = { { 2589, 2 } }, ["learned"] = true },
    [2964] = { ["n"] = "Bolt of Woolen Cloth", ["p"] = "Tailoring", ["o"] = 2997, ["qn"] = 1, ["qx"] = 1, ["r"] = { { 2592, 3 }, { 2320, 1 } }, ["learned"] = true },
    [7000] = { ["n"] = "Spiced Stew", ["p"] = "Cooking", ["o"] = 7001, ["qn"] = 1, ["qx"] = 1, ["r"] = { { 9999, 1 } }, ["learned"] = true },
  },
  ["cooldowns"] = { [18560] = { ["name"] = "Mooncloth", ["profession"] = "Tailoring", ["readyAt"] = ${NOW + 3600} } },
  ["ledger"] = { ["entries"] = {
    { ["t"] = ${NOW - 2 * DAY}, ["k"] = "sold", ["n"] = "Bolt of Linen Cloth", ["q"] = 10, ["g"] = 3800, ["u"] = "s0000001" },
    { ["t"] = ${NOW - DAY}, ["k"] = "sold", ["n"] = "Wool Cloth", ["q"] = 5, ["g"] = 600, ["u"] = "s0000002" },
    { ["t"] = ${NOW - 3 * DAY}, ["k"] = "bought", ["n"] = "Linen Cloth", ["q"] = 20, ["g"] = 1900, ["u"] = "b0000001" },
  } },
  ["inventory"] = { ["bags"] = { [2996] = 4 }, ["bagsAt"] = ${NOW} },
} },
["craftQueue"] = { ["recipes"] = { [2963] = { ["name"] = "Bolt of Linen Cloth", ["profession"] = "Tailoring", ["output"] = 2996, ["yield"] = 1, ["target"] = 10, ["reagents"] = { { 2589, 2 } } } } },
}
`;

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
  const r = ingestFile(db, { path: "a.lua", account: "ACC", gameFolder: "_classic_" }, { read: () => Buffer.from(FILE), now });
  expect(r.status, r.error).toBe("ok");
  rebuildTransactions(db, now);
});
afterEach(() => db.close());

describe("professions", () => {
  it("the gold made by selling what you craft: the materials cost what you paid for them", () => {
    const v = professionsView(db, { from: null, to: null, character: null }, now);
    expect(v.items).toHaveLength(1); // Wool Cloth is not crafted
    // 10 bolts need 20 linen, and Ann bought 20 linen for 19s before the sale: that is the cost.
    expect(v.items[0]).toMatchObject({
      name: "Bolt of Linen Cloth", unitsSold: 10, revenue: 3800, avgPrice: 380, costEach: 190, profit: 1900, farmedShare: 0,
      marketCostEach: 200, crafters: ["Ann Gold"], professions: ["Tailoring"],
    });
    expect(v.totals).toMatchObject({ revenue: 3800, units: 10, cost: 1900, costUnknown: 0, profit: 1900, materialsBought: 1900, items: 1, recipes: 3 });
    expect(v.totals.margin).toBeCloseTo(1);
    expect(v.byProfession).toEqual([{ profession: "Tailoring", revenue: 3800, profit: 1900, units: 10 }]);
    expect(v.series.points.some((p) => p.income === 3800 && p.expense === 1900)).toBe(true);
  });

  it("materials you farmed cost nothing: the sale is all profit, whatever the market asks for them today", () => {
    db.exec("DELETE FROM transactions WHERE type = 'expense'"); // she never bought the linen
    const v = professionsView(db, { from: null, to: null, character: null }, now);
    expect(v.items[0]).toMatchObject({ unitsSold: 10, revenue: 3800, costEach: 0, profit: 3800, margin: null, farmedShare: 1, marketCostEach: 200 });
    expect(v.totals).toMatchObject({ revenue: 3800, cost: 0, profit: 3800, margin: null, materialsBought: 0 });
    expect(v.series.points.some((p) => p.income === 3800 && p.expense === 0)).toBe(true);
  });

  it("half bought, half farmed; and linen bought after the sale is not in it", () => {
    db.exec("UPDATE transactions SET quantity = 10, total_value = 950 WHERE type = 'expense' AND item_name = 'Linen Cloth'");
    let v = professionsView(db, { from: null, to: null, character: null }, now);
    expect(v.items[0]).toMatchObject({ costEach: 95, profit: 2850, farmedShare: 0.5 });
    db.exec(`UPDATE transactions SET occurred_at = ${NOW - DAY} WHERE type = 'expense' AND item_name = 'Linen Cloth'`); // a day after the sale
    v = professionsView(db, { from: null, to: null, character: null }, now);
    expect(v.items[0]).toMatchObject({ costEach: 0, profit: 3800, farmedShare: 1 });
  });

  it("what to craft now: what sold (after the cut) against the materials; an unpriced material is unknown, never 0", () => {
    const v = professionsView(db, { from: null, to: null, character: null }, now);
    const bolt = v.opportunities.find((o) => o.recipeId === 2963)!;
    expect(bolt).toMatchObject({ costEach: 200, sellSource: "sold", sellEach: Math.floor(400 * 0.95), soldPerDay: 2 });
    expect(bolt.profit).toBe(Math.floor(400 * 0.95) - 200);
    const stew = v.opportunities.find((o) => o.recipeId === 7000)!;
    expect(stew).toMatchObject({ costEach: null, profit: null, missing: ["Rare Spice"] });
    const wool = v.opportunities.find((o) => o.recipeId === 2964)!;
    expect(wool.missing).toEqual(["Wool Cloth"]); // the thread has a vendor price, the wool none
    expect(v.opportunities[0].recipeId).toBe(2963); // known profit first
  });

  it("the characters: levels, recipes, cooldowns; the queue with what you have", () => {
    const v = professionsView(db, { from: null, to: null, character: null }, now);
    expect(v.characters[0]).toMatchObject({ characterName: "Ann Gold", class: "MAGE" });
    expect(v.characters[0].professions).toEqual([{ name: "Tailoring", rank: 150, max: 225, recipes: 2 }, { name: "Cooking", rank: 40, max: 75, recipes: 1 }]);
    expect(v.characters[0].cooldowns).toEqual([{ name: "Mooncloth", profession: "Tailoring", readyAt: NOW + 3600 }]);
    expect(v.queue).toEqual([{ recipeId: 2963, name: "Bolt of Linen Cloth", profession: "Tailoring", target: 10, have: 4, missing: 6, costEach: 200 }]);
  });

  it("the period and the character filter the sales", () => {
    expect(professionsView(db, { from: NOW - DAY, to: null, character: null }, now).items).toHaveLength(0);
    expect(professionsView(db, { from: null, to: null, character: "B" }, now).totals.revenue).toBe(0);
  });
});
