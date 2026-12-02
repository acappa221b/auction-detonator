import { describe, expect, it } from "vitest";
import {
  applyClassification,
  buildTransactions,
  isProfitType,
  type AccountingEvent,
  type FinanceDay,
  type Transaction,
} from "../src/accounting";
import type { LuaTable } from "../src/savedvariables";

const DAY = 86_400;
const D = 20_380; // a day index
const T = D * DAY + 3_600; // a time inside that day

const ledger = (id: string, payload: LuaTable, char = "A"): AccountingEvent => ({ id, kind: "ledger", characterKey: char, payload });
const money = (id: string, payload: LuaTable, char = "A"): AccountingEvent => ({ id, kind: "money", characterKey: char, payload });

function profit(txs: Transaction[]): number {
  let sum = 0;
  for (const tx of txs) {
    if (!isProfitType(tx.type) || tx.totalValue === null) continue;
    sum += tx.type === "income" ? tx.totalValue : -tx.totalValue;
  }
  return sum;
}

describe("accounting: never counted twice", () => {
  it("an auction sale is its invoice; the mail gold of it (ahIn, with the deposit back) is not new income", () => {
    const txs = buildTransactions({
      events: [
        ledger("ledger:p1", { t: T - 600, k: "posted", n: "Wool Cloth", q: 20, d: 300 }),
        ledger("ledger:s1", { t: T, k: "sold", n: "Wool Cloth", q: 20, g: 1500, d: 300, p: "Buyer" }),
      ],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 1800, ahOut: 300 } }],
      idByName: new Map([["Wool Cloth", 2592]]),
    });
    expect(txs.map((t) => t.type).sort()).toEqual(["income", "neutral"]);
    expect(txs.find((t) => t.id === "ledger:s1")).toMatchObject({
      type: "income", categoryId: "inc.ah", totalValue: 1500, unitValue: 75, itemId: 2592, quantity: 20,
      counterparty: "Buyer", confidence: "confirmed", timePrecision: "mail_estimate",
    });
    expect(profit(txs)).toBe(1500);
  });

  it("gold between your alts is a transfer on both sides, never profit, and leaves no finance rest", () => {
    const finance: FinanceDay[] = [
      { characterKey: "A", day: D, kinds: { mailOut: 70_030 } },
      { characterKey: "B", day: D, kinds: { mailIn: 70_000 } },
    ];
    const txs = buildTransactions({
      events: [
        money("money:m1", { t: T, k: "mailSent", p: "Bee", alt: "B", o: 70_000, d: 30 }, "A"),
        money("money:m2", { t: T + 60, k: "mailTaken", p: "Ann", alt: "A", g: 70_000 }, "B"),
      ],
      financeDays: finance,
      characters: new Map([["A", "Ann"], ["B", "Bee"]]),
    });
    const types = txs.map((t) => `${t.type}:${t.categoryId}:${t.totalValue}`).sort();
    expect(types).toEqual(["expense:exp.postage:30", "transfer_in:xfer.gold:70000", "transfer_out:xfer.gold:70000"]);
    expect(profit(txs)).toBe(-30); // only the postage is a cost
    const out = txs.find((t) => t.type === "transfer_out")!;
    const back = txs.find((t) => t.type === "transfer_in")!;
    expect(out.dedupeKey).toBe(back.dedupeKey);
    expect(out.destination).toBe("Bee");
  });

  it("the money per day becomes a transaction only for what nothing else explains", () => {
    const txs = buildTransactions({
      events: [
        money("money:n1", { t: T, k: "npcBuy", sub: "item", id: 2320, n: "Coarse Thread", q: 5, o: 50 }),
        money("money:n2", { t: T, k: "npcBuy", sub: "repair", o: 1234 }),
        money("money:n3", { t: T, k: "npcBuy", sub: "training", n: "Expert Tailoring", o: 5000 }),
      ],
      financeDays: [{ characterKey: "A", day: D, kinds: { vendorOut: 1500, otherOut: 5000, loot: 900, vendorIn: 0 } }],
    });
    const rest = txs.filter((t) => t.source === "finance_delta");
    expect(rest.map((t) => [t.categoryId, t.totalValue, t.confidence, t.timePrecision]).sort()).toEqual([
      ["exp.npc", 216, "inferred", "day"], // 1500 - 50 - 1234
      ["inc.loot", 900, "inferred", "day"],
    ]);
    expect(txs.find((t) => t.id === "money:n3:out")).toMatchObject({ categoryId: "exp.npc.training", totalValue: 5000 });
    expect(txs.find((t) => t.id === "money:n2:out")).toMatchObject({ categoryId: "exp.npc.repair" });
  });

  it("a deposit is a cost only when it is lost; an unknown one stays unknown (never 0)", () => {
    const txs = buildTransactions({
      events: [
        ledger("ledger:p1", { t: T, k: "posted", n: "Iron Ore", q: 20, d: 60 }),
        ledger("ledger:e1", { t: T + DAY, k: "expired", n: "Iron Ore", q: 20, d: 60 }),
        ledger("ledger:c1", { t: T + DAY, k: "cancelled", n: "Copper Ore", q: 5, d: 0 }),
      ],
      financeDays: [],
    });
    expect(txs.find((t) => t.id === "ledger:p1")).toMatchObject({ type: "neutral", status: "pending", totalValue: 60 });
    expect(txs.find((t) => t.id === "ledger:e1")).toMatchObject({ type: "expense", categoryId: "exp.deposit_lost", totalValue: 60, confidence: "probable" });
    expect(txs.find((t) => t.id === "ledger:c1")).toMatchObject({ totalValue: null, confidence: "unknown", status: "unconfirmed" });
    expect(profit(txs)).toBe(-60);
  });

  it("trades: gold for items is a direct sale; a refunded bid is not income", () => {
    const txs = buildTransactions({
      events: [
        money("money:t1", { t: T, k: "trade", p: "Buyerguy", g: 25_000, o: 0, gi: [{ id: 2592, q: 20, n: "Wool Cloth" }], ri: [] }),
        money("money:t2", { t: T, k: "trade", p: "Seller", g: 0, o: 9_000, gi: [], ri: [{ id: 2589, q: 10, n: "Linen Cloth" }] }),
        money("money:r1", { t: T, k: "mailTaken", p: "Auction House", g: 4_000, sub: "refund" }),
      ],
      financeDays: [{ characterKey: "A", day: D, kinds: { otherIn: 25_000, otherOut: 9_000, mailIn: 4_000 } }],
    });
    expect(txs.find((t) => t.id === "money:t1:in")).toMatchObject({ type: "income", categoryId: "inc.players", itemId: 2592, quantity: 20 });
    expect(txs.find((t) => t.id === "money:t2:out")).toMatchObject({ type: "expense", categoryId: "exp.players", itemId: 2589 });
    expect(txs.find((t) => t.id === "money:r1:gold")).toMatchObject({ type: "neutral", categoryId: "inc.refund" });
    expect(txs.some((t) => t.source === "finance_delta")).toBe(false);
    expect(profit(txs)).toBe(16_000);
  });

  it("auction gold no invoice explains is inferred; gold taken days later still pays its sale", () => {
    const txs = buildTransactions({
      events: [ledger("ledger:s1", { t: T, k: "sold", n: "Iron Ore", q: 20, g: 4000 })],
      financeDays: [
        { characterKey: "A", day: D + 2, kinds: { ahIn: 4000 } }, // the sale's gold, taken 2 days later
        { characterKey: "A", day: D + 3, kinds: { ahIn: 2500, ahOut: 900 } }, // a sale and a buy the addon missed
      ],
    });
    const inferred = txs.filter((t) => t.source === "finance_delta").map((t) => [t.categoryId, t.totalValue, t.occurredAt]);
    expect(inferred.sort()).toEqual([["exp.ah", 900, (D + 3) * DAY], ["inc.ah", 2500, (D + 3) * DAY]]);
    expect(profit(txs)).toBe(4000 + 2500 - 900);
  });

  it("a commodity sale saved by an old addon as minus the cut is repaired (probable)", () => {
    // Iron Ore x8 sold for 4560: the cut is 228 (5%), the addon saved -228. You got 4332.
    const txs = buildTransactions({
      events: [ledger("ledger:s1", { t: T, k: "sold", n: "Iron Ore", q: 8, g: -228, d: 720 }), ledger("ledger:s2", { t: T, k: "sold", n: "Key", q: 1, g: 0 })],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 4332 + 720 } }],
    });
    expect(txs.find((t) => t.id === "ledger:s1")).toMatchObject({ totalValue: 4332, unitValue: 541, confidence: "probable", source: "ah_invoice_repaired" });
    expect(txs.find((t) => t.id === "ledger:s2")).toMatchObject({ totalValue: null, confidence: "unknown" });
    expect(txs.some((t) => t.source === "finance_delta")).toBe(false); // the repaired sale explains the mail gold
  });

  it("a commodity purchase saved by an old addon as its quantity is unknown; the gold that left shows it", () => {
    const txs = buildTransactions({
      events: [ledger("ledger:b1", { t: T, k: "bought", n: "Healing Potion", q: 10, g: 10 }), ledger("ledger:b2", { t: T, k: "bought", n: "Fire Wand", q: 1, g: 100 })],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahOut: 2100 } }],
    });
    expect(txs.find((t) => t.id === "ledger:b1")).toMatchObject({ totalValue: null, confidence: "unknown", source: "ah_invoice_repaired" });
    expect(txs.find((t) => t.id === "ledger:b2")).toMatchObject({ totalValue: 100, confidence: "confirmed" });
    expect(txs.find((t) => t.source === "finance_delta")).toMatchObject({ categoryId: "exp.ah", totalValue: 2000, confidence: "inferred" });
  });

  it("the same input gives the same transactions and ids", () => {
    const input = {
      events: [ledger("ledger:s1", { t: T, k: "sold", n: "X", q: 1, g: 10 }), ledger("ledger:b1", { t: T, k: "bought", n: "Y", q: 2, g: 30 })],
      financeDays: [{ characterKey: "A", day: D, kinds: { loot: 5 } }],
    };
    expect(buildTransactions(input)).toEqual(buildTransactions(input));
  });
});

describe("accounting: gold sent by mail and gold filed in the wrong box (12/11/2026)", () => {
  const expenses = (txs: Transaction[]): string[] =>
    txs.filter((t) => t.type === "expense").map((t) => `${t.categoryId}:${t.totalValue}`).sort();

  it("an older addon saved the postage with the letter's gold in it: only the postage is a cost", () => {
    const txs = buildTransactions({
      events: [
        // 2g41s16c to an alt, no item: the game's price of the letter was 2g41s46c.
        money("money:g1", { t: T, k: "mailSent", p: "Bee", alt: "B", o: 24_116, d: 24_146 }),
        // 30s and 7 items: 30s + 7 x 30c.
        money("money:g2", { t: T + 60, k: "mailSent", p: "Bee", alt: "B", o: 3_000, d: 3_210,
          items: [1, 2, 3, 4, 5, 6, 7].map((i) => ({ id: 2589, q: i, n: "Linen Cloth" })) }),
        // Items only: nothing to take out.
        money("money:g3", { t: T + 120, k: "mailSent", p: "Bee", alt: "B", o: 0, d: 360,
          items: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((i) => ({ id: 2589, q: i, n: "Linen Cloth" })) }),
      ],
      financeDays: [{ characterKey: "A", day: D, kinds: { mailOut: 24_146 + 3_210 + 360 } }],
      characters: new Map([["B", "Bee"]]),
    });
    expect(expenses(txs)).toEqual(["exp.postage:210", "exp.postage:30", "exp.postage:360"]);
    expect(profit(txs)).toBe(-600); // the gold itself only changed character
  });

  it("a newer addon saves the postage alone: it is taken as it is", () => {
    const txs = buildTransactions({
      events: [
        money("money:n1", { t: T, k: "mailSent", p: "Bee", alt: "B", o: 24_116, d: 30 }),
        // A little gold and many items: the postage is more than the gold, and still the postage.
        money("money:n2", { t: T + 60, k: "mailSent", p: "Bee", alt: "B", o: 60, d: 360,
          items: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((i) => ({ id: 2589, q: i, n: "Linen Cloth" })) }),
      ],
      financeDays: [{ characterKey: "A", day: D, kinds: { mailOut: 24_146 + 420 } }],
      characters: new Map([["B", "Bee"]]),
    });
    expect(expenses(txs)).toEqual(["exp.postage:30", "exp.postage:360"]);
  });

  it("trainer gold the addon filed in the mail's box is one expense, not two", () => {
    const txs = buildTransactions({
      events: [
        money("money:t1", { t: T, k: "npcBuy", sub: "training", n: "Expert Tailoring", o: 30_000, p: "Trainer" }),
        money("money:t2", { t: T + 60, k: "npcBuy", sub: "training", n: "Journeyman Cook", o: 3_090, p: "Trainer" }),
      ],
      // The mailbox still counted as open: all of it went to "mailOut", almost nothing to "otherOut".
      financeDays: [{ characterKey: "A", day: D, kinds: { mailOut: 32_892, otherOut: 198 } }],
    });
    expect(expenses(txs)).toEqual(["exp.npc.training:30000", "exp.npc.training:3090"]);
    expect(profit(txs)).toBe(-33_090);
  });

  it("gold in another box that nothing explains is still an expense; another day, another character too", () => {
    const txs = buildTransactions({
      events: [money("money:t1", { t: T, k: "npcBuy", sub: "training", n: "Expert Tailoring", o: 30_000, p: "Trainer" })],
      financeDays: [
        { characterKey: "A", day: D, kinds: { mailOut: 35_000 } }, // 5,000 more than the training
        { characterKey: "A", day: D + 5, kinds: { mailOut: 700 } }, // days later: not this purchase
        { characterKey: "B", day: D, kinds: { mailOut: 900 } }, // another character
      ],
    });
    expect(expenses(txs)).toEqual(["exp.npc.training:30000", "exp.other:5000", "exp.other:700", "exp.other:900"]);
  });

  it("gold that came in is never mixed between boxes: a sale not collected yet does not hide the loot", () => {
    const txs = buildTransactions({
      events: [ledger("ledger:s1", { t: T, k: "sold", n: "Wool Cloth", q: 20, g: 1_500, p: "Buyer" })],
      financeDays: [{ characterKey: "A", day: D, kinds: { loot: 1_500 } }], // the sale's gold is still in the mailbox
    });
    expect(txs.filter((t) => t.type === "income").map((t) => `${t.categoryId}:${t.totalValue}`).sort())
      .toEqual(["inc.ah:1500", "inc.loot:1500"]);
  });
});

describe("accounting: purchases that took no gold and letters read twice (13/11/2026)", () => {
  const list = (txs: Transaction[], type: string): string[] =>
    txs.filter((t) => t.type === type).map((t) => `${t.categoryId}:${t.totalValue}`).sort();
  const train = (id: string, t: number, cost: number): AccountingEvent =>
    money(id, { t, k: "npcBuy", sub: "training", n: `Skill ${id}`, o: cost, p: "Trainer" });

  it("a purchase no gold left for (an old addon saved a click that did nothing) is left out", () => {
    const txs = buildTransactions({
      events: [train("money:p1", T, 10_000), train("money:p2", T + 2 * DAY, 10_000), train("money:p3", T + 4 * DAY, 8_000)],
      financeDays: [
        { characterKey: "A", day: D, kinds: { loot: 100 } }, // the addon kept the record that day: no gold left
        { characterKey: "A", day: D + 2, kinds: { otherOut: 10_000 } },
        { characterKey: "A", day: D + 4, kinds: { mailOut: 8_000 } }, // filed in the mail's box
      ],
    });
    // Before: the first one took the gold of the second day, and 28,000 were counted for 18,000 that left.
    expect(list(txs, "expense")).toEqual(["exp.npc.training:10000", "exp.npc.training:8000"]);
    expect(profit(txs)).toBe(100 - 18_000);
  });

  it("the gold of a day pays the purchases of that day, never those of a far day", () => {
    const txs = buildTransactions({
      events: [train("money:f1", T, 5_000)],
      financeDays: [
        { characterKey: "A", day: D, kinds: { loot: 1 } },
        { characterKey: "A", day: D + 6, kinds: { otherOut: 5_000 } }, // another thing, days later
      ],
    });
    expect(list(txs, "expense")).toEqual(["exp.other:5000"]); // what left, once
  });

  it("the day next to it still counts (the addon and the app cut the day at another hour)", () => {
    const txs = buildTransactions({
      events: [train("money:n1", T, 5_000)],
      financeDays: [{ characterKey: "A", day: D + 1, kinds: { otherOut: 5_000 } }],
    });
    expect(list(txs, "expense")).toEqual(["exp.npc.training:5000"]);
  });

  it("with no money record near that day the purchase is kept as it is", () => {
    const txs = buildTransactions({
      events: [train("money:k1", T, 5_000)],
      financeDays: [{ characterKey: "A", day: D + 9, kinds: { loot: 1 } }],
    });
    expect(list(txs, "expense")).toEqual(["exp.npc.training:5000"]);
  });

  it("a purchase the gold only partly explains is worth what left", () => {
    const txs = buildTransactions({
      events: [train("money:h1", T, 10_000)],
      financeDays: [{ characterKey: "A", day: D, kinds: { otherOut: 6_000 } }],
    });
    expect(list(txs, "expense")).toEqual(["exp.npc.training:6000"]);
    expect(txs.find((t) => t.categoryId === "exp.npc.training")?.confidence).toBe("probable");
  });

  it("the same sale letter read again is one sale, while its gold came once", () => {
    const sale = (id: string, t: number, buyer: string | null): AccountingEvent =>
      ledger(id, { t, k: "sold", n: "Crawler Meat", q: 5, g: 2_000, ...(buyer ? { p: buyer } : {}) });
    const twice = [sale("ledger:a", T, null), sale("ledger:b", T + 27, "Buyer")];
    const once = buildTransactions({ events: twice, financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 2_000 } }] });
    expect(list(once, "income")).toEqual(["inc.ah:2000"]);
    // Read a third time: still one.
    const thrice = buildTransactions({
      events: [...twice, sale("ledger:c", T + 300, "Buyer")],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 2_000 } }],
    });
    expect(list(thrice, "income")).toEqual(["inc.ah:2000"]);
    // The gold of two sales came: two real sales of the same lot.
    const both = buildTransactions({ events: twice, financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 4_000 } }] });
    expect(list(both, "income")).toEqual(["inc.ah:2000", "inc.ah:2000"]);
    // Two buyers, or letters within the addon's own 5 seconds: never the same letter.
    const buyers = buildTransactions({
      events: [sale("ledger:a", T, "One"), sale("ledger:b", T + 27, "Two")],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 2_000 } }],
    });
    expect(list(buyers, "income")).toEqual(["inc.ah:2000", "inc.ah:2000"]);
    const close = buildTransactions({
      events: [sale("ledger:a", T, null), sale("ledger:b", T + 3, null)],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahIn: 2_000 } }],
    });
    expect(list(close, "income")).toEqual(["inc.ah:2000", "inc.ah:2000"]);
  });

  it("the same purchase letter read again is one purchase", () => {
    const buy = (id: string, t: number): AccountingEvent => ledger(id, { t, k: "bought", n: "Wool Cloth", q: 16, g: 800 });
    const txs = buildTransactions({
      events: [buy("ledger:x", T), buy("ledger:y", T + 6)],
      financeDays: [{ characterKey: "A", day: D, kinds: { ahOut: 800 } }],
    });
    expect(list(txs, "expense")).toEqual(["exp.ah:800"]);
  });
});

describe("accounting: rules and manual changes", () => {
  const txs = buildTransactions({
    events: [
      ledger("ledger:b1", { t: T, k: "bought", n: "Arcane Dust", q: 10, g: 3000 }),
      money("money:m1", { t: T, k: "mailSent", p: "Bee", alt: "B", o: 500 }),
    ],
    financeDays: [],
  });

  it("a rule moves matching transactions; a manual change wins over it", () => {
    const rules = [{ id: 1, field: "item_name" as const, value: "arcane dust", categoryId: "exp.crafting" }];
    const ruled = applyClassification(txs, rules, new Map());
    expect(ruled.find((t) => t.id === "ledger:b1")).toMatchObject({ categoryId: "exp.crafting", type: "expense", ruleId: "rule:1" });
    const manual = applyClassification(txs, rules, new Map([["ledger:b1", "inc.other"]]));
    expect(manual.find((t) => t.id === "ledger:b1")).toMatchObject({ categoryId: "inc.other", type: "income", status: "reclassified", ruleId: "manual" });
  });

  it("a rule never turns a transfer between alts into profit", () => {
    const rules = [{ id: 2, field: "counterparty" as const, value: "bee", categoryId: "exp.other" }];
    const ruled = applyClassification(txs, rules, new Map());
    expect(ruled.find((t) => t.id === "money:m1:gold")).toMatchObject({ type: "transfer_out", categoryId: "xfer.gold" });
  });
});
