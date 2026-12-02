import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { disenchantView, inventoryView } from "../src/main/stock";

const NOW = 1_760_000_000;
let db: Database;

function file(options: { bagsAt: number; linen: number; bankAt?: number }): string {
  return `
AUCTIONDETONATOR_DB = {
["markets"] = { ["US:pvp:Alliance"] = { ["items"] = {
[2589] = { ["m"] = 120, ["t"] = ${NOW - 60}, ["q"] = 400 },
[16204] = { ["m"] = 6000, ["t"] = ${NOW - 60}, ["q"] = 50 },
} } },
["names"] = { ["locale"] = "enUS", ["map"] = { [2589] = "Linen Cloth", [16204] = "Illusion Dust", [99999] = "Mystery" } },
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["A"] = { ["name"] = "Ann", ["surname"] = "Gold", ["class"] = "MAGE",
  ["inventory"] = { ["bags"] = { [2589] = ${options.linen}, [99999] = 2, [19019] = 1 }, ["bagsAt"] = ${options.bagsAt},
                    ["bagsBound"] = { [2589] = 4 },
                    ["bank"] = { [16204] = 10 }, ["bankAt"] = ${options.bankAt ?? NOW - 9 * 86400} },
  ["owned"] = { ["saved"] = ${options.bagsAt}, ["auctions"] = {
    { ["id"] = 1, ["itemID"] = 2589, ["item"] = "Linen Cloth", ["qty"] = 20, ["price"] = 130, ["ends"] = ${NOW + 3600} },
    { ["id"] = 2, ["itemID"] = 2589, ["qty"] = 5, ["price"] = 130, ["ends"] = ${NOW - 3600}, ["ended"] = true },
  } },
  ["mail"] = { ["at"] = ${options.bagsAt}, ["count"] = 3, ["gold"] = 25000, ["soonest"] = ${NOW + 5 * 86400}, ["items"] = { [16204] = 2 } },
} },
["accountBank"] = { ["items"] = { [16204] = 4 }, ["at"] = ${NOW - 86400} },
["guilds"] = { ["Goblins"] = { ["tabs"] = { [1] = { [2589] = 100 }, [2] = { [2589] = 50 } }, ["at"] = ${NOW - 2 * 86400} } },
["disenchant"] = { ["entries"] = {
  { ["t"] = ${NOW - 500}, ["char"] = "A", ["itemID"] = 5001, ["name"] = "Bought Cloak", ["paid"] = 30000, ["source"] = "AH", ["u"] = "de000001",
    ["mats"] = { { ["itemID"] = 16204, ["name"] = "Illusion Dust", ["qty"] = 3, ["sold"] = 1, ["soldGold"] = 5700 } } },
  { ["t"] = ${NOW - 400}, ["char"] = "A", ["itemID"] = 5002, ["name"] = "Found Ring", ["paid"] = 0, ["source"] = "FOUND", ["u"] = "de000002",
    ["mats"] = { { ["itemID"] = 16204, ["qty"] = 1, ["sold"] = 1, ["soldGold"] = 5800 } } },
  { ["t"] = ${NOW - 300}, ["char"] = "A", ["itemID"] = 5003, ["name"] = "Old Entry", ["u"] = "de000003",
    ["mats"] = { { ["itemID"] = 99999, ["qty"] = 2, ["sold"] = 0, ["soldGold"] = 0 } } },
} },
}
`;
}

function read(text: string, path = "a.lua"): void {
  const r = ingestFile(db, { path, account: "ACC", gameFolder: "_classic_" }, { read: () => Buffer.from(text), now: () => NOW * 1000 });
  expect(r.status, r.error).toBe("ok");
}

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
});
afterEach(() => db.close());

describe("inventory", () => {
  it("one line per item and place, with the AH price of one and the total; bound and soulbound left out", () => {
    read(file({ bagsAt: NOW - 3600, linen: 40 }));
    const v = inventoryView(db);
    expect(v.owners.find((o) => o.owner === "A")!.name).toBe("Ann Gold");
    expect(v.owners.some((o) => o.kind === "account") && v.owners.some((o) => o.kind === "guild")).toBe(true);
    const line = (owner: string, source: string, itemId: number | null) => v.rows.find((r) => r.owner === owner && r.source === source && r.itemId === itemId);
    // 40 linen in the bags, 4 of them bound: 36 can be sold.
    expect(line("A", "bags", 2589)).toMatchObject({ quantity: 36, unit: 120, total: 36 * 120, at: NOW - 3600, name: "Linen Cloth" });
    expect(line("A", "auctions", 2589)).toMatchObject({ quantity: 20, total: 20 * 120 }); // the active one, at the AH price
    expect(line("A", "bank", 16204)).toMatchObject({ quantity: 10, unit: 6000 });
    expect(line("account", "account", 16204)).toMatchObject({ quantity: 4 });
    expect(line("guild:Goblins", "guild", 2589)).toMatchObject({ quantity: 150 });
    expect(line("A", "mail", 16204)).toMatchObject({ quantity: 2, total: 12000 });
    expect(line("A", "mail", null)).toMatchObject({ total: 25000 }); // the gold in the mailbox
    expect(line("A", "bags", 99999)).toMatchObject({ unit: null, total: null, name: "Mystery" }); // no price: never 0
    expect(line("A", "bags", 19019)).toBeUndefined(); // soulbound (binds when picked up)
    expect(v.bound).toBe(4 + 1);
    expect(v.priceAt).toBe(NOW - 60);
  });

  it("an older file never brings back old counts", () => {
    read(file({ bagsAt: NOW - 60, linen: 40 }), "new.lua");
    read(file({ bagsAt: NOW - 7200, linen: 999, bankAt: NOW - 20 * 86400 }), "old.lua");
    const v = inventoryView(db);
    expect(v.rows.find((r) => r.source === "bags" && r.itemId === 2589)!.quantity).toBe(36);
    expect(v.rows.find((r) => r.source === "bank")!.at).toBe(NOW - 9 * 86400);
  });
});

describe("disenchant book", () => {
  it("BOUGHT has its cost; FOUND and UNKNOWN never show a cost of 0; UNKNOWN has no profit", () => {
    read(file({ bagsAt: NOW - 60, linen: 40 }));
    const v = disenchantView(db, { from: null, to: null, character: null });
    const [unknown, found, bought] = v.rows; // newest first
    expect(bought).toMatchObject({ origin: "BOUGHT", cost: 30000, sold: 5700, real: 5700 - 30000 });
    expect(bought.unsoldValue).toBe(Math.floor(6000 * 0.95 * 2));
    expect(found).toMatchObject({ origin: "FOUND", cost: null, sold: 5800, real: 5800, unsoldValue: 0, estimate: 5800 });
    expect(unknown).toMatchObject({ origin: "UNKNOWN", cost: null, real: null, unsoldValue: null, estimate: null });
    expect(unknown.mats[0].name).toBe("Mystery");
    expect(v.summary).toMatchObject({ count: 3, bought: 1, found: 1, unknown: 1, paid: 30000, sold: 11500 });
  });
});
