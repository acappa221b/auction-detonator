import { afterEach, beforeEach, describe, expect, it } from "vitest";
import {
  addRule,
  financeReport,
  financeSummary,
  listTransactions,
  rebuildTransactions,
  setTransactionCategory,
  toCsv,
  transactionsCsv,
} from "../src/main/accounting";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import type { TxFilter } from "../src/common/api";

const DAY = 86_400;
const D = 20_380;
const T = D * DAY + 7_200;
let db: Database;

const ALL: TxFilter = { from: null, to: null, character: null, category: null, type: null, itemId: null, search: "", limit: 100, offset: 0 };

// Two characters: Ann sells on the AH, mails 7g to Bee, buys thread at a vendor; the money per day
// has the AH payment (never counted again) and more vendor spending than the hook saw.
const FILE = `
AUCTIONDETONATOR_DB = { ["names"] = { ["locale"] = "enUS", ["map"] = { [2592] = "Wool Cloth", [2320] = "Coarse Thread" } } }
AUCTIONDETONATOR_ACCOUNT = { ["chars"] = {
["A"] = { ["name"] = "Ann", ["class"] = "MAGE",
  ["ledger"] = { ["entries"] = {
    { ["t"] = ${T}, ["k"] = "sold", ["n"] = "Wool Cloth", ["q"] = 20, ["g"] = 1500, ["p"] = "Buyer", ["u"] = "sale0001" },
    { ["t"] = ${T + 10}, ["k"] = "expired", ["n"] = "=HYPERLINK(1)", ["q"] = 1, ["g"] = 0, ["d"] = 0, ["u"] = "exp00001" },
  } },
  ["money"] = { ["entries"] = {
    { ["t"] = ${T + 20}, ["k"] = "mailSent", ["p"] = "Bee", ["alt"] = "B", ["o"] = 70000, ["d"] = 30, ["u"] = "mail0001" },
    { ["t"] = ${T + 30}, ["k"] = "npcBuy", ["sub"] = "item", ["id"] = 2320, ["n"] = "Coarse Thread", ["q"] = 5, ["o"] = 50, ["u"] = "npc00001" },
  } },
  ["finance"] = { ["days"] = { [${D}] = { ["ahIn"] = 1500, ["mailOut"] = 70030, ["vendorOut"] = 450, ["money"] = 999999 } } },
},
["B"] = { ["name"] = "Bee", ["class"] = "PRIEST",
  ["money"] = { ["entries"] = {
    { ["t"] = ${T + 60}, ["k"] = "mailTaken", ["p"] = "Ann", ["alt"] = "A", ["g"] = 70000, ["u"] = "take0001" },
  } },
  ["finance"] = { ["days"] = { [${D}] = { ["mailIn"] = 70000, ["loot"] = 250 } } },
},
} }
`;

beforeEach(() => {
  db = openDatabase(":memory:");
  migrate(db);
  ingestFile(db, { path: "x.lua", account: "ACC", gameFolder: "_classic_" }, { read: () => Buffer.from(FILE), now: () => T * 1000 });
  rebuildTransactions(db, () => T * 1000);
});

afterEach(() => db.close());

describe("accounting in the database", () => {
  it("builds the transactions without counting anything twice", () => {
    const s = financeSummary(db, { from: null, to: null, character: null });
    // income: the sale (1500) + loot (250). expense: postage 30 + thread 50 + the rest of the vendor box (400).
    expect(s.income).toEqual({ total: 1750, count: 2, unknown: 0 });
    expect(s.expense).toEqual({ total: 480, count: 4, unknown: 1 }); // the lost deposit is unknown
    expect(s.profit).toBe(1270);
    expect(s.transfers).toEqual({ total: 140_000, count: 2, unknown: 0 });
    expect(s.byCharacter.map((c) => [c.name, c.profit])).toEqual([["Ann", 1020], ["Bee", 250]]);
    expect(s.topItems[0]).toMatchObject({ itemName: "Wool Cloth", itemId: 2592, profit: 1500 });
    expect(s.series.unit).toBe("day");
  });

  it("every number opens the transactions that make it", () => {
    const income = listTransactions(db, { ...ALL, type: "income" });
    expect(income.total).toBe(2);
    const npc = listTransactions(db, { ...ALL, category: "exp.npc" });
    expect(npc.rows.map((r) => [r.categoryId, r.totalValue]).sort()).toEqual([["exp.npc", 400], ["exp.npc.items", 50]]);
    const bee = listTransactions(db, { ...ALL, character: "B" });
    expect(bee.rows.every((r) => r.characterName === "Bee")).toBe(true);
    expect(listTransactions(db, { ...ALL, search: "wool" }).rows[0].itemId).toBe(2592);
  });

  it("an unknown value stays unknown (NULL), never 0", () => {
    const lost = listTransactions(db, { ...ALL, category: "exp.deposit_lost" }).rows[0];
    expect(lost.totalValue).toBeNull();
    expect(lost.confidence).toBe("unknown");
  });

  it("manual changes and rules survive every rebuild", () => {
    const sale = listTransactions(db, { ...ALL, type: "income", search: "wool" }).rows[0];
    expect(setTransactionCategory(db, sale.id, "inc.players")).toBe(true);
    rebuildTransactions(db);
    const after = listTransactions(db, { ...ALL, search: "wool" }).rows[0];
    expect(after).toMatchObject({ categoryId: "inc.players", status: "reclassified", manual: true });
    addRule(db, { field: "item_name", value: "coarse thread", categoryId: "exp.crafting" });
    expect(listTransactions(db, { ...ALL, category: "exp.crafting" }).total).toBe(1);
    expect(setTransactionCategory(db, sale.id, "nope")).toBe(false);
    expect(() => addRule(db, { field: "item_name", value: "  ", categoryId: "exp.other" })).toThrow();
  });

  it("reports by item, category, character and day", () => {
    const items = financeReport(db, { from: null, to: null, character: null, groupBy: "item" });
    expect(items[0]).toMatchObject({ label: "Wool Cloth", income: 1500, quantitySold: 20 });
    const days = financeReport(db, { from: null, to: null, character: null, groupBy: "day" });
    expect(days[0].label).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(financeReport(db, { from: T + DAY, to: null, character: null, groupBy: "category" })).toEqual([]);
  });

  it("CSV: UTF-8 with BOM, quoted cells, and no formula ever runs in a spreadsheet", () => {
    const csv = transactionsCsv(db, ALL);
    expect(csv.startsWith("﻿date_utc,")).toBe(true);
    expect(csv).toContain("'=HYPERLINK(1)");
    expect(toCsv(["a"], [["x,y"], ['say "hi"'], [null]])).toBe('﻿a\r\n"x,y"\r\n"say ""hi"""\r\n\r\n');
  });

  it("migration 5 goes down and up again", () => {
    migrate(db, 4);
    expect(() => db.prepare("SELECT * FROM finance_days").all()).toThrow();
    migrate(db);
    expect(rebuildTransactions(db)).toBeGreaterThan(0);
  });
});
