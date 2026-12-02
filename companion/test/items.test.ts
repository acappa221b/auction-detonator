import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { itemFacts, itemIndex, itemTooltip, ITEM_DATA_BUILD } from "../src/main/items";

let db: Database;
beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
});
afterEach(() => db.close());

describe("item facts from the game's tables", () => {
  it("knows quality, levels, slot, binding and vendor price", () => {
    expect(ITEM_DATA_BUILD).toMatch(/^1\.\d+/);
    expect(itemFacts(19019)).toMatchObject({ quality: 5, itemLevel: 80, requiredLevel: 60, inventoryType: 13, bonding: 1, classId: 2, subclassId: 7 });
    expect(itemFacts(2589)).toMatchObject({ name: "Linen Cloth", quality: 1, stack: 20, sellPrice: 13 });
    expect(itemFacts(99_999_999)).toBeNull();
  });

  it("the index colors names the addon saw in the game's language too", () => {
    db.prepare("INSERT INTO item_names (item_id, name, updated_at) VALUES (13468, 'Lótus Negra', 1)").run();
    const index = itemIndex(db);
    expect(index.quality[13468]).toBe(2);
    expect(index.byName["lótus negra"]).toBe(13468);
    expect(index.byName["black lotus"]).toBe(13468);
  });

  it("the tooltip adds the prices of the picked server and what you own", () => {
    const now = 1_790_000_000;
    db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES ('US:pvp:Horde', 14047, ?, 900, 40)").run(now - 60);
    db.prepare("INSERT INTO inventory_items (owner, source, item_id, count) VALUES ('Player-1-A', 'bags', 14047, 37)").run();
    const tip = itemTooltip(db, 14047, () => now * 1000);
    expect(tip).toMatchObject({ name: "Runecloth", quality: 1, owned: 37, prices: { now: 900, at: now - 60 } });
    expect(itemTooltip(db, 99_999_999)).toBeNull();
  });
});
