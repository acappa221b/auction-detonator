import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { normalizeAddon, parseSavedVariables, renderDataAddon } from "@apedo/shared";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { cleanListName, deleteList, listsForAddon, listsView, renameList, saveList, storeGameLists } from "../src/main/lists";

const NOW = 1_790_000_000;
const at = (s: number) => () => s * 1000;
let db: Database;

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
  db.prepare("INSERT INTO item_names (item_id, name, updated_at) VALUES (2589, 'Linen Cloth', 1)").run();
  db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES ('US:pvp:Horde', 2589, ?, 120, 300)").run(NOW - 60);
});
afterEach(() => db.close());

describe("item lists (app and game)", () => {
  it("creates, renames and deletes, with names and the price now", () => {
    saveList(db, { name: "  Farm  de   pano ", items: [{ itemId: 2589, qty: 20, target: 150 }, { itemId: 2589, qty: 1, target: null }, { itemId: 14047, qty: 0, target: null }] }, at(NOW));
    let lists = listsView(db);
    expect(lists).toHaveLength(1);
    expect(lists[0]).toMatchObject({ name: "Farm de pano", source: "app", updatedAt: NOW });
    expect(lists[0].items).toEqual([
      { itemId: 2589, name: "Linen Cloth", qty: 20, target: 150, priceNow: 120 },
      { itemId: 14047, name: null, qty: 1, target: null, priceNow: null },
    ]);
    lists = renameList(db, "Farm de pano", "Panos", at(NOW + 10));
    expect(lists.map((l) => l.name)).toEqual(["Panos"]);
    expect(lists[0].items).toHaveLength(2);
    expect(() => saveList(db, { name: "bad:name", items: [] })).toThrow();
    expect(deleteList(db, "Panos", at(NOW + 20))).toHaveLength(0);
    // The addon is told about both deletions (the old name and the deleted list).
    expect(listsForAddon(db, at(NOW + 30)).deletedLists).toEqual({ "Farm de pano": NOW + 10, Panos: NOW + 20 });
  });

  it("the newest side wins: a game list newer than ours replaces it, an older one does not", () => {
    saveList(db, { name: "Farm", items: [{ itemId: 2589, qty: 1, target: null }] }, at(NOW));
    expect(storeGameLists(db, [{ name: "Farm", u: NOW - 5, items: [{ id: 1, qty: 1, target: null }] }], {})).toBe(0);
    expect(storeGameLists(db, [{ name: "Farm", u: NOW + 5, items: [{ id: 14047, qty: 3, target: 900 }] }], {})).toBe(1);
    expect(listsView(db)[0]).toMatchObject({ source: "game", updatedAt: NOW + 5, items: [{ itemId: 14047, qty: 3, target: 900 }] });
    // An old list (saved before the addon kept times) only comes in when we do not have it.
    expect(storeGameLists(db, [{ name: "Farm", u: null, items: [] }, { name: "Velha", u: null, items: [] }], {}, at(NOW))).toBe(1);
    // Deleted in the game after our last change: gone. Deleted in the app: a game copy older than that stays out.
    expect(storeGameLists(db, [], { Farm: NOW + 6 })).toBe(1);
    expect(storeGameLists(db, [{ name: "Farm", u: NOW + 5, items: [] }], {})).toBe(0);
    expect(listsView(db).map((l) => l.name)).toEqual(["Velha"]);
  });

  it("the addon file's lists are read, and the app's lists go into the data addon as Lua", () => {
    const text = `AUCTIONDETONATOR_LISTS = { ["lists"] = {
      ["Mats"] = { ["u"] = ${NOW}, ["items"] = { { ["id"] = 2589, ["qty"] = 20, ["target"] = 150 }, { ["id"] = "x" } } },
    }, ["deleted"] = { ["Old"] = ${NOW - 1} } }`;
    const normalized = normalizeAddon(parseSavedVariables(text), (s) => s);
    expect(normalized.lists).toEqual([{ name: "Mats", u: NOW, items: [{ id: 2589, qty: 20, target: 150 }] }]);
    expect(normalized.deletedLists).toEqual({ Old: NOW - 1 });

    saveList(db, { name: "Lótus \"raras\"", items: [{ itemId: 13468, qty: 2, target: 500000 }] }, at(NOW));
    const lua = renderDataAddon({ generatedAt: NOW, ack: {}, markets: {}, ...listsForAddon(db, at(NOW)) });
    expect(lua).toContain("D.lists = {}");
    expect(lua).toContain(`D.lists["L\\195\\179tus \\"raras\\""] = { u = ${NOW}, items = {{13468,2,500000}} }`);
  });

  it("drops control characters from a list name", () => {
    expect(cleanListName("Farm\x015\x7f\x00ore\t\n")).toBe("Farm 5 ore");
    expect(() => cleanListName("\x01\x02")).toThrow();
  });
});
