import { describe, expect, it } from "vitest";
import {
  evaluateGoblin,
  GOBLIN_DEFAULTS,
  GOBLIN_REPEAT_SECONDS,
  type GoblinAlertId,
  type GoblinFired,
  type GoblinMemory,
  type GoblinSettings,
  type MarketFacts,
  type MarketItemFact,
  type PlayerFacts,
} from "../src/goblin";

/** Saturday 2025-10-25 12:00 UTC (09:00 in Brasília). */
const NOW = 1_761_393_600;
const DAY = 86_400;

/** Every alert on, the default filters. */
function settings(over: Partial<GoblinSettings> = {}): GoblinSettings {
  const on = Object.fromEntries(Object.keys(GOBLIN_DEFAULTS.on).map((id) => [id, true])) as GoblinSettings["on"];
  return { ...GOBLIN_DEFAULTS, on, ...over };
}

function fact(itemId: number, over: Partial<MarketItemFact> = {}): MarketItemFact {
  return {
    itemId, price: 10_000, quantity: 5, seenAt: NOW - 60, senders: 3, mine: false, normal: 10_000, normalQuantity: 50,
    soldPerDay: 4, vendorSell: null, vendorBuy: null, deValue: null, weekday: null, ...over,
  };
}

function market(items: MarketItemFact[], over: Partial<MarketFacts> = {}): MarketFacts {
  return { market: "forever:US:pvp:Alliance", generatedAt: NOW - 120, historyDays: 30, items: new Map(items.map((i) => [i.itemId, i])), ...over };
}

function player(over: Partial<PlayerFacts> = {}): PlayerFacts {
  return {
    now: NOW, auctions: [], holdings: [], mailGold: [], cooldowns: [], recipes: [], lists: [],
    yesterday: { sold: 0, soldGold: 0, undercut: 0, expired: 0 }, weekGold: 0, ...over,
  };
}

const empty = (): GoblinMemory => ({ last: new Map() });

interface Run {
  settings?: GoblinSettings;
  market?: MarketFacts | null;
  player?: PlayerFacts;
  memory?: GoblinMemory;
  now?: number;
  localHour?: number;
}

function run(r: Run = {}): GoblinFired[] {
  return evaluateGoblin(r.settings ?? settings(), r.market === undefined ? null : r.market, r.player ?? player(), r.memory ?? empty(), r.now ?? NOW, r.localHour ?? 12);
}

const of = (out: GoblinFired[], alert: GoblinAlertId): GoblinFired[] => out.filter((f) => f.alert === alert);

describe("goblin alerts: quality of life", () => {
  it("mailGold", () => {
    const p = player({ mailGold: [{ character: "Ann", copper: 25_000 }, { character: "Bob", copper: 9_999 }] });
    const out = of(run({ player: p }), "mailGold");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ key: "mail:Ann", itemId: null, gold: 25_000, vars: { character: "Ann" }, at: NOW });
    // Exactly 1g is enough.
    expect(of(run({ player: player({ mailGold: [{ character: "Bob", copper: 10_000 }] }) }), "mailGold")).toHaveLength(1);
  });

  it("ending", () => {
    const auction = (key: string, endsAt: number | null) => ({ key, itemId: 12360, character: "Ann", unitPrice: 5000, quantity: 1, endsAt, expiredTimes: 0 });
    const p = player({ auctions: [auction("a1", NOW + 1800), auction("a2", NOW + 1801), auction("a3", null), auction("a4", NOW + 61)] });
    const out = of(run({ player: p }), "ending");
    expect(out.map((f) => f.key)).toEqual(["auction:a1", "auction:a4"]);
    expect(out[0]).toMatchObject({ itemId: 12360, gold: null, vars: { item: "#12360", character: "Ann", minutes: 30 } });
    expect(out[1].vars.minutes).toBe(2);
  });

  it("cooldown", () => {
    const p = player({ cooldowns: [
      { character: "Sera", name: "Mooncloth", readyAt: NOW },
      { character: "Sera", name: "Transmute: Arcanite", readyAt: NOW + 1 },
    ] });
    const out = of(run({ player: p }), "cooldown");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ itemId: null, gold: null, vars: { name: "Mooncloth", character: "Sera" } });
    // The same cooldown fires once; the next time it is ready (a new readyAt) it fires again.
    const memory: GoblinMemory = { last: new Map([[`cooldown|${out[0].key}`, NOW - 7 * 3_600]]) };
    expect(of(run({ player: p, memory, now: NOW + 7 * 3_600 }), "cooldown").filter((f) => f.vars.name === "Mooncloth")).toHaveLength(0);
    const later = player({ cooldowns: [{ character: "Sera", name: "Mooncloth", readyAt: NOW + 2 * DAY }] });
    expect(of(run({ player: later, memory, now: NOW + 2 * DAY }), "cooldown")).toHaveLength(1);
  });

  it("cooldown: readyAt 0 (ready, the window was read) belongs to the last real readyAt", () => {
    const at = (readyAt: number) => player({ cooldowns: [{ character: "Sera", name: "Mooncloth", readyAt }] });
    const memory: GoblinMemory = { last: new Map() };
    const remember = (out: GoblinFired[]): GoblinFired[] => {
      for (const f of out) memory.last.set(`${f.alert}|${f.key}`, f.at);
      return out;
    };
    const t1 = NOW + 3_600;
    const t2 = NOW + 4 * DAY;
    // Cycle 1: not ready yet, then ready (T1), then the addon writes 0: one alert.
    expect(remember(of(run({ player: at(t1), memory }), "cooldown"))).toHaveLength(0);
    const first = remember(of(run({ player: at(t1), memory, now: t1 }), "cooldown"));
    expect(first).toHaveLength(1);
    expect(first[0]).toMatchObject({ key: `cooldown:Sera:Mooncloth:${t1}`, once: true });
    expect(of(run({ player: at(0), memory, now: t1 + 7 * 3_600 }), "cooldown")).toHaveLength(0);
    expect(of(run({ player: at(0), memory, now: t1 + 2 * DAY }), "cooldown")).toHaveLength(0);
    // Cycle 2: used again (a new T2 in the future), then 0 once it is ready: one more alert.
    expect(remember(of(run({ player: at(t2), memory, now: t1 + 3 * DAY }), "cooldown"))).toHaveLength(0);
    const second = remember(of(run({ player: at(0), memory, now: t2 + 60 }), "cooldown"));
    expect(second.map((f) => f.key)).toEqual([`cooldown:Sera:Mooncloth:${t2}`]);
    expect(of(run({ player: at(0), memory, now: t2 + DAY }), "cooldown")).toHaveLength(0);
    // Never a real readyAt: 0 repeats like any alert (every GOBLIN_REPEAT_SECONDS).
    const fresh: GoblinMemory = { last: new Map() };
    const zero = of(run({ player: at(0), memory: fresh }), "cooldown");
    expect(zero).toHaveLength(1);
    expect(zero[0].once).toBeUndefined();
    fresh.last.set(`cooldown|${zero[0].key}`, NOW);
    expect(of(run({ player: at(0), memory: fresh, now: NOW + GOBLIN_REPEAT_SECONDS - 1 }), "cooldown")).toHaveLength(0);
    expect(of(run({ player: at(0), memory: fresh, now: NOW + GOBLIN_REPEAT_SECONDS }), "cooldown")).toHaveLength(1);
  });

  it("daily", () => {
    const p = player({ yesterday: { sold: 4, soldGold: 120_000, undercut: 2, expired: 1 } });
    expect(of(run({ player: p, localHour: 8 }), "daily")).toHaveLength(0);
    const out = of(run({ player: p, localHour: 9 }), "daily");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ itemId: null, gold: null, vars: { sold: 4, soldGold: 120_000, undercut: 2, expired: 1 } });
    // Once per local day: later the same day it is quiet, the next day it fires again.
    const memory: GoblinMemory = { last: new Map([[`daily|${out[0].key}`, NOW]]) };
    expect(of(run({ player: p, memory, now: NOW + 8 * 3_600, localHour: 17 }), "daily")).toHaveLength(0);
    const next = of(run({ player: p, memory, now: NOW + DAY, localHour: 9 }), "daily");
    expect(next).toHaveLength(1);
    expect(next[0].key).not.toBe(out[0].key);
    // A day with nothing to tell is quiet.
    expect(of(run({ localHour: 10 }), "daily")).toHaveLength(0);
  });

  it("goal", () => {
    expect(of(run({ player: player({ weekGold: 9_999_999 }) }), "goal")).toHaveLength(0);
    const p = player({ weekGold: 10_000_000 });
    const out = of(run({ player: p }), "goal");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ itemId: null, gold: 10_000_000 });
    // Once per week (Monday to Sunday): Sunday is the same week, Monday is a new one.
    const memory: GoblinMemory = { last: new Map([[`goal|${out[0].key}`, NOW]]) };
    expect(of(run({ player: p, memory, now: NOW + DAY }), "goal")).toHaveLength(0);
    expect(of(run({ player: p, memory, now: NOW + 2 * DAY }), "goal")).toHaveLength(1);
    // A goal of 0 is no goal.
    expect(of(run({ settings: settings({ weeklyGoal: 0 }), player: p }), "goal")).toHaveLength(0);
  });

  it("works without the community (free) and respects each switch", () => {
    const p = player({ mailGold: [{ character: "Ann", copper: 25_000 }], weekGold: 20_000_000 });
    expect(run({ player: p, market: null }).map((f) => f.alert).sort()).toEqual(["goal", "mailGold"]);
    const off = settings();
    off.on.mailGold = false;
    expect(run({ settings: off, player: p }).map((f) => f.alert)).toEqual(["goal"]);
  });

  it("does not fire the same alert and key again inside GOBLIN_REPEAT_SECONDS", () => {
    const p = player({ mailGold: [{ character: "Ann", copper: 25_000 }] });
    const recent: GoblinMemory = { last: new Map([["mailGold|mail:Ann", NOW - GOBLIN_REPEAT_SECONDS + 1]]) };
    expect(of(run({ player: p, memory: recent }), "mailGold")).toHaveLength(0);
    const old: GoblinMemory = { last: new Map([["mailGold|mail:Ann", NOW - GOBLIN_REPEAT_SECONDS]]) };
    expect(of(run({ player: p, memory: old }), "mailGold")).toHaveLength(1);
  });

  it("never evaluates the 7 legacy alerts", () => {
    const p = player({
      auctions: [{ key: "a1", itemId: 1, character: "Ann", unitPrice: 50_000, quantity: 1, endsAt: NOW + 600, expiredTimes: 5 }],
      mailGold: [{ character: "Ann", copper: 25_000 }],
    });
    const legacy: GoblinAlertId[] = ["sold", "expired", "mailExpiring", "undercut", "below", "above", "change"];
    const out = run({ player: p, market: market([fact(1, { price: 1_000 })]) });
    expect(out.some((f) => legacy.includes(f.alert))).toBe(false);
  });
});

describe("goblin alerts: buy cheap", () => {
  const lists = (items: Array<{ itemId: number; target: number | null }>) => player({ lists: [{ name: "Mats", items }] });

  it("dealList", () => {
    const m = market([
      fact(1, { price: 8_000 }), // target 9000
      fact(2, { price: 7_900 }), // no target: 20% below the normal 10000 = 8000
      fact(3, { price: 8_001 }), // no target, not cheap enough
      fact(4, { price: 8_000 }), // target 7000
      fact(5, { price: 1_000, normal: null }), // no target and no normal
      fact(6, { price: 9_000, normal: null }), // a target needs no normal
    ]);
    const p = lists([
      { itemId: 1, target: 9_000 }, { itemId: 2, target: null }, { itemId: 3, target: null },
      { itemId: 4, target: 7_000 }, { itemId: 5, target: null }, { itemId: 6, target: 9_000 }, { itemId: 99, target: null },
    ]);
    const out = of(run({ market: m, player: p }), "dealList");
    expect(out.map((f) => f.itemId)).toEqual([1, 2, 6]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: null, vars: { item: "#1", price: 8_000, target: 9_000, normal: 10_000 } });
    expect(out[2].vars).toEqual({ item: "#6", price: 9_000, target: 9_000 });
    // The same item in two lists fires once.
    const twice = player({ lists: [{ name: "A", items: [{ itemId: 1, target: 9_000 }] }, { name: "B", items: [{ itemId: 1, target: null }] }] });
    expect(of(run({ market: m, player: twice }), "dealList")).toHaveLength(1);
  });

  it("dealNpc", () => {
    // One unit: quantity is everything on sale, not the units at this price.
    const m = market([
      fact(1, { price: 90_000, quantity: 20, vendorSell: 100_000, normal: null }), // 10000 a unit
      fact(2, { price: 90_000, vendorSell: 98_000 }), // 8000 < 10% of 90000
      fact(4, { price: 95_000, vendorSell: 104_999 }), // 9999 < minProfit
    ]);
    const out = of(run({ market: m }), "dealNpc");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: 10_000, vars: { item: "#1", price: 90_000 } });
    // One must fit the budget.
    expect(of(run({ market: m, settings: settings({ budget: 90_000 }) }), "dealNpc")).toHaveLength(1);
    expect(of(run({ market: m, settings: settings({ budget: 89_999 }) }), "dealNpc")).toHaveLength(0);
    // The Sniper's rule: exactly 50 copper and exactly 10% pass; 40 copper or 59 of 600 do not.
    const edge = market([
      fact(5, { price: 500, vendorSell: 550 }), fact(6, { price: 100, vendorSell: 140 }), fact(7, { price: 600, vendorSell: 659 }),
    ]);
    expect(of(run({ market: edge, settings: settings({ minProfit: 0 }) }), "dealNpc").map((f) => f.itemId)).toEqual([5]);
  });

  it("dealDe", () => {
    const m = market([
      // The materials are sold on the auction house: 26316 less the 5% cut is 25000.
      fact(1, { price: 15_000, quantity: 30, deValue: 26_316, normal: null }),
      fact(2, { price: 15_000, deValue: 26_315 }), // 24999 after the cut: 9999 < minProfit
      fact(3, { price: 15_000, deValue: null }),
    ]);
    const out = of(run({ market: m }), "dealDe");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: 10_000, vars: { item: "#1", price: 15_000 } });
    expect(of(run({ market: m, settings: settings({ budget: 14_999 }) }), "dealDe")).toHaveLength(0);
  });

  it("dealFlip", () => {
    const m = market([
      fact(1, { price: 80_000, quantity: 5, normal: 100_000 }), // 20% below: 95000 after the 5% cut, 15000 a unit
      fact(2, { price: 80_001, normal: 100_000 }), // not 20% below
      fact(3, { price: 70_000, normal: 100_000, soldPerDay: 0 }), // nobody buys it
      fact(4, { price: 70_000, normal: 100_000, soldPerDay: null }), // sales not known
      fact(5, { price: 28_001, normal: 40_000 }), // 38000 after the cut: 9999 a unit < minProfit
    ]);
    const out = of(run({ market: m }), "dealFlip");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: 15_000, vars: { item: "#1", price: 80_000, normal: 100_000 } });
    // Exactly minProfit after the cut passes.
    expect(of(run({ market: market([fact(5, { price: 28_000, normal: 40_000 })]) }), "dealFlip")).toMatchObject([{ gold: 10_000 }]);
    expect(of(run({ market: m, settings: settings({ discount: 0.1 }) }), "dealFlip").map((f) => f.itemId)).toEqual([1, 2]);
    expect(of(run({ market: m, settings: settings({ budget: 79_999 }) }), "dealFlip")).toHaveLength(0);
    // It needs 2 days of history.
    expect(of(run({ market: { ...m, historyDays: 1 } }), "dealFlip")).toHaveLength(0);
  });

  it("vendorToAh", () => {
    const m = market([
      fact(1, { price: 30_000, vendorBuy: 1_000, soldPerDay: null }), // day one: sales not known yet
      fact(2, { price: 2_999, vendorBuy: 1_000 }), // not 3 times
      fact(3, { price: 30_000, vendorBuy: 1_000, soldPerDay: 0 }), // nobody buys it
      fact(4, { price: 14_736, vendorBuy: 4_000 }), // 13999 after the 5% cut: 9999 < minProfit
      fact(5, { price: 30_000, vendorBuy: null }),
    ]);
    const out = of(run({ market: m }), "vendorToAh");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    // 30000 less the 5% cut is 28500.
    expect(out[0]).toMatchObject({ key: "item:1", gold: 27_500, vars: { item: "#1", price: 30_000, vendorBuy: 1_000 } });
  });

  it("needs the Goblin Manager market and respects the switches", () => {
    const p = lists([{ itemId: 1, target: 9_000 }]);
    expect(of(run({ market: null, player: p }), "dealList")).toHaveLength(0);
    const off = settings();
    off.on.dealList = false;
    expect(of(run({ market: market([fact(1, { price: 8_000 })]), player: p, settings: off }), "dealList")).toHaveLength(0);
  });
});

describe("goblin alerts: sell better", () => {
  type Holding = PlayerFacts["holdings"][number];
  type Auction = PlayerFacts["auctions"][number];
  const held = (itemId: number, quantity: number, character = "Ann", heldSince: number | null = NOW - DAY): Holding =>
    ({ itemId, character, where: "bags", quantity, heldSince });
  const auction = (key: string, itemId: number, unitPrice: number, expiredTimes = 0, character = "Ann"): Auction =>
    ({ key, itemId, character, unitPrice, quantity: 1, endsAt: NOW + 3 * 3_600, expiredTimes });

  it("undercutLive", () => {
    const m = market([fact(1, { price: 8_000 }), fact(2, { price: 8_000 })]);
    const p = player({ auctions: [auction("a1", 1, 9_000), auction("a2", 2, 8_000), auction("a3", 3, 9_000)] });
    const out = of(run({ market: m, player: p }), "undercutLive");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ key: "item:1:Ann", itemId: 1, gold: null, vars: { item: "#1", character: "Ann", mine: 9_000, price: 8_000 } });
    // The lowest price is your own other listing: nobody undercut you.
    const own = player({ auctions: [auction("a1", 1, 9_000), auction("b1", 1, 8_000, 0, "Bob")] });
    expect(of(run({ market: m, player: own }), "undercutLive")).toHaveLength(0);
    // Many stacks undercut: one alert per item and character ("mine" is the dearest).
    const stacks = player({ auctions: [
      ...Array.from({ length: 10 }, (_, i) => auction(`s${i}`, 1, 9_000 + i * 10)), auction("c1", 1, 8_500, 0, "Cid"),
    ] });
    const many = of(run({ market: m, player: stacks }), "undercutLive");
    expect(many.map((f) => [f.key, f.vars.mine])).toEqual([["item:1:Ann", 9_090], ["item:1:Cid", 8_500]]);
  });

  it("sellNow", () => {
    const m = market([
      fact(1, { price: 12_500 }), // 25% above the normal 10000
      fact(2, { price: 12_499 }),
      fact(3, { price: 19_999 }), // 9999 more for the one you have: too little
      fact(4, { price: 50_000, normal: null }),
      fact(5, { price: 50_000 }), // you have none
    ]);
    const p = player({ holdings: [held(1, 3), held(1, 2, "Bob"), held(2, 10), held(3, 1), held(4, 10)] });
    const out = of(run({ market: m, player: p }), "sellNow");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: 12_500, vars: { item: "#1", price: 12_500, normal: 10_000, count: 5 } });
    expect(of(run({ market: { ...m, historyDays: 1 }, player: p }), "sellNow")).toHaveLength(0);
  });

  it("lowSupply", () => {
    const m = market([
      fact(1, { quantity: 10, price: 15_000 }), // 20% of the normal 50 on sale
      fact(2, { quantity: 11 }),
      fact(3, { quantity: 1 }), // you have none
      fact(4, { quantity: 1, price: 9_999 }), // your 1 is worth less than minProfit
      fact(5, { quantity: 1, normalQuantity: null }),
      fact(6, { quantity: 1, normal: null }), // no normal price: no gold to promise
      fact(7, { quantity: 1, price: 8_000 }), // below normal: nothing above it
    ]);
    const p = player({ holdings: [held(1, 2), held(2, 5), held(4, 1), held(5, 5), held(6, 2), held(7, 2)] });
    const out = of(run({ market: m, player: p }), "lowSupply");
    expect(out.map((f) => f.itemId)).toEqual([1, 6, 7]);
    // gold: what your units bring above the normal price.
    expect(out[0]).toMatchObject({ key: "item:1", gold: 10_000, vars: { item: "#1", quantity: 10, count: 2 } });
    expect(out[1].gold).toBeNull();
    expect(out[2].gold).toBe(0);
  });

  it("bestDay", () => {
    // NOW is a Saturday in Brasília: tomorrow is Sunday (0).
    const m = market([
      fact(1, { weekday: [13_000, 10_000, 10_000, 10_000, 10_000, 10_000, 10_000] }), // 24.7% above the average
      fact(2, { weekday: [11_000, 10_000, 10_000, 10_000, 10_000, 10_000, 10_000] }), // 8.5%: too little
      fact(3, { weekday: [10_000, 13_000, 10_000, 10_000, 10_000, 10_000, 10_000] }), // Monday is the day
      fact(4, { weekday: null }),
      fact(5, { weekday: [13_000, null, null, null, 10_000, 10_000, 10_000] }), // the days known
    ]);
    const p = player({ holdings: [held(1, 2), held(2, 2), held(3, 2), held(4, 2), held(5, 1)] });
    const out = of(run({ market: m, player: p }), "bestDay");
    expect(out.map((f) => f.itemId)).toEqual([1, 5]);
    expect(out[0]).toMatchObject({ key: "item:1:2025-10-26", gold: 5_143, vars: { item: "#1", price: 13_000 } });
    // Once for that day (no 6 h repeat).
    const memory: GoblinMemory = { last: new Map([[`bestDay|${out[0].key}`, NOW - 7 * 3_600]]) };
    expect(of(run({ market: m, player: p, memory }), "bestDay").map((f) => f.itemId)).toEqual([5]);
    // Not something you do not have, and only with 3 weeks of history.
    expect(of(run({ market: m }), "bestDay")).toHaveLength(0);
    expect(of(run({ market: { ...m, historyDays: 20 }, player: p }), "bestDay")).toHaveLength(0);
  });

  it("notSelling", () => {
    const m = market([fact(1), fact(2), fact(3)]);
    const p = player({ auctions: [
      auction("a1", 1, 15_000, 3), auction("a1b", 1, 15_000, 3), // the same item and character: one alert
      auction("a2", 2, 15_000, 2), // not 3 times yet
      auction("a3", 3, 9_000, 5), // already at or below the normal price
    ] });
    const out = of(run({ market: m, player: p }), "notSelling");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ key: "item:1:Ann", itemId: 1, gold: null, vars: { item: "#1", character: "Ann", times: 3, normal: 10_000 } });
  });

  it("idleGold", () => {
    const m = market([fact(1), fact(2), fact(3)]);
    const p = player({ holdings: [
      held(1, 3, "Ann", NOW - 8 * DAY), held(1, 2, "Bob", NOW - 7 * DAY),
      held(2, 9, "Ann", NOW - 6 * DAY), held(3, 9, "Ann", null),
    ] });
    const out = of(run({ market: m, player: p }), "idleGold");
    expect(out.map((f) => f.itemId)).toEqual([1]);
    expect(out[0]).toMatchObject({ key: "item:1", gold: 50_000, vars: { item: "#1", count: 5, days: 8 } });
    expect(of(run({ market: m, player: p, settings: settings({ idleDays: 5 }) }), "idleGold").map((f) => f.itemId)).toEqual([1, 2]);
    expect(of(run({ market: { ...m, historyDays: 6 }, player: p }), "idleGold")).toHaveLength(0);
  });
});

describe("goblin alerts: craft", () => {
  type Recipe = PlayerFacts["recipes"][number];
  /** Transmute: Arcanite: 1 Thorium Bar (2) + 1 Arcane Crystal (3) make 1 Arcanite Bar (1). */
  const arcanite: Recipe = {
    recipeId: 17187, name: "Transmute: Arcanite", character: "Sera", productId: 1, productCount: 1,
    mats: [{ itemId: 2, count: 1 }, { itemId: 3, count: 1 }],
  };
  const craft = (thorium: Partial<MarketItemFact>, bar: Partial<MarketItemFact> = {}, crystal: Partial<MarketItemFact> = {}, over: Partial<MarketFacts> = {}) => market([
    fact(1, { price: 100_000, normal: 100_000, ...bar }),
    fact(2, { price: 8_000, normal: 10_000, ...thorium }),
    fact(3, { price: 75_000, normal: 75_000, ...crystal }),
  ], over);
  // The bar sells for 100000 less the 5% cut (95000); the materials cost 83000: 12000 a craft.
  const p = player({ recipes: [arcanite, { ...arcanite, character: "Bob" }] });
  const cheap = (m: MarketFacts, s = settings()) => of(run({ market: m, player: p, settings: s }), "cheapMats");

  it("cheapMats", () => {
    const out = cheap(craft({}));
    expect(out).toHaveLength(1); // two characters know it: one alert
    expect(out[0]).toMatchObject({ key: "recipe:17187", itemId: 1, gold: 12_000, vars: { name: "Transmute: Arcanite", character: "Sera" } });
    expect(cheap(craft({ price: 8_500 }))).toHaveLength(1); // exactly 15% below
    expect(cheap(craft({ price: 8_501 }))).toHaveLength(0); // no material 15% below
    expect(cheap(craft({}, { price: 95_000 }))).toHaveLength(0); // 90250 - 83000 = 7250 profit < minProfit
    expect(cheap(craft({}, {}, { price: null }))).toHaveLength(0); // a material without a price
    expect(cheap(craft({ normal: null }))).toHaveLength(0); // "below normal" needs the normal
    // The product not on sale now: its normal price.
    expect(cheap(craft({}, { price: null }))[0]).toMatchObject({ gold: 12_000 });
    expect(cheap(craft({}, {}, {}, { historyDays: 1 }))).toHaveLength(0);
    // Yield 2: twice the product (190000 after the cut).
    expect(of(run({ market: craft({}), player: player({ recipes: [{ ...arcanite, productCount: 2 }] }) }), "cheapMats")[0].gold).toBe(107_000);
  });

  it("a recipe without materials (a broken row) is skipped, never the whole product as profit", () => {
    const broken = player({ recipes: [{ ...arcanite, mats: [] }] });
    const out = run({ market: craft({}), player: broken, memory: { last: new Map(), profit: new Map([["forever:US:pvp:Alliance:17187", -1]]) } });
    expect(of(out, "cheapMats")).toHaveLength(0);
    expect(of(out, "recipeProfit")).toHaveLength(0);
  });

  it("recipeProfit", () => {
    // Day one: no normal price yet; the prices now are enough.
    const day1 = (barPrice: number) => craft({ normal: null }, { price: barPrice, normal: null }, { normal: null }, { historyDays: 0 });
    const memory: GoblinMemory = { last: new Map() };
    // The first look only learns the profit.
    expect(of(run({ market: day1(80_000), player: p, memory }), "recipeProfit")).toHaveLength(0);
    expect(memory.profit?.get("forever:US:pvp:Alliance:17187")).toBe(-7_000); // 76000 after the cut - 83000
    // Still below minProfit: quiet, and the profit is learned.
    expect(of(run({ market: day1(95_000), player: p, memory }), "recipeProfit")).toHaveLength(0);
    expect(memory.profit?.get("forever:US:pvp:Alliance:17187")).toBe(7_250);
    memory.profit?.set("forever:US:pvp:Alliance:17187", -1);
    const out = of(run({ market: day1(98_000), player: p, memory }), "recipeProfit");
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ key: "recipe:17187", itemId: 1, gold: 10_100, vars: { name: "Transmute: Arcanite", character: "Sera" } });
    expect(memory.profit?.get("forever:US:pvp:Alliance:17187")).toBe(10_100);
    // From a profit (not from a loss) it does not fire.
    expect(of(run({ market: day1(120_000), player: p, memory }), "recipeProfit")).toHaveLength(0);
    // Switched off: it still learns, so turning it on later does not fire on old news.
    const off = settings();
    off.on.recipeProfit = false;
    memory.profit?.set("forever:US:pvp:Alliance:17187", -1);
    expect(of(run({ market: day1(120_000), player: p, memory, settings: off }), "recipeProfit")).toHaveLength(0);
    expect(memory.profit?.get("forever:US:pvp:Alliance:17187")).toBe(31_000);
  });
});

describe("goblin alerts: guards", () => {
  it("normal null: nothing that needs the normal price fires", () => {
    const everything = (normal: number | null) => market([
      fact(1, { price: 70_000, quantity: 10, normal: normal === null ? null : 100_000 }),
      fact(2, { price: 20_000, quantity: 2, normal, normalQuantity: normal === null ? null : 50 }),
      fact(3, { price: 100_000, normal: normal === null ? null : 100_000 }),
      fact(4, { price: 8_000, normal }),
    ]);
    const p = player({
      lists: [{ name: "L", items: [{ itemId: 1, target: null }] }],
      holdings: [{ itemId: 2, character: "Ann", where: "bank", quantity: 10, heldSince: NOW - 30 * DAY }],
      auctions: [{ key: "a1", itemId: 2, character: "Ann", unitPrice: 20_000, quantity: 1, endsAt: null, expiredTimes: 3 }],
      recipes: [{ recipeId: 9, name: "Make 3", character: "Ann", productId: 3, productCount: 1, mats: [{ itemId: 4, count: 1 }] }],
    });
    const needs: GoblinAlertId[] = ["dealList", "dealFlip", "sellNow", "lowSupply", "notSelling", "idleGold", "cheapMats"];
    const withNormal = run({ market: everything(10_000), player: p }).map((f) => f.alert);
    for (const id of needs) expect(withNormal, id).toContain(id);
    const without = run({ market: everything(null), player: p }).map((f) => f.alert);
    for (const id of needs) expect(without, id).not.toContain(id);
  });

  it("senders: one person's price is no flip, unless it is your own scan", () => {
    const flip = (over: Partial<MarketItemFact>) => of(run({ market: market([fact(1, { price: 70_000, normal: 100_000, ...over })]) }), "dealFlip");
    expect(flip({ senders: 1 })).toHaveLength(0);
    expect(flip({ senders: 1, mine: true })).toHaveLength(1);
    expect(flip({ senders: 2 })).toHaveLength(1);
  });

  it("jackpot: 95% or more below normal is no dealFlip (a vendor deal stays a vendor deal)", () => {
    const m = market([
      fact(1, { price: 50_000, normal: 1_000_000 }), // exactly 5% of the normal
      fact(2, { price: 50_001, normal: 1_000_000 }),
      fact(3, { price: 1, vendorSell: 20_000 }), // a 1 copper listing a vendor pays 2g for
    ]);
    expect(of(run({ market: m }), "dealFlip").map((f) => f.itemId)).toEqual([2]);
    expect(of(run({ market: m }), "dealNpc").map((f) => f.itemId)).toEqual([3]);
  });

  it("stale snapshot: no dealList or undercutLive from a market older than 30 min; no price older than 6 h fires", () => {
    const p = player({
      lists: [{ name: "L", items: [{ itemId: 1, target: 90_000 }] }],
      auctions: [{ key: "a1", itemId: 1, character: "Ann", unitPrice: 90_000, quantity: 1, endsAt: null, expiredTimes: 0 }],
    });
    const items = [fact(1, { price: 70_000, normal: 100_000 })];
    const fresh = run({ market: market(items, { generatedAt: NOW - 1_800 }), player: p });
    expect(of(fresh, "dealList")).toHaveLength(1);
    expect(of(fresh, "undercutLive")).toHaveLength(1);
    const stale = run({ market: market(items, { generatedAt: NOW - 1_801 }), player: p });
    expect(of(stale, "dealList")).toHaveLength(0);
    expect(of(stale, "undercutLive")).toHaveLength(0);
    expect(of(stale, "dealFlip")).toHaveLength(1); // a price of 1 min ago is still now
    const old = run({ market: market([fact(1, { price: 7_000, seenAt: NOW - 6 * 3_600 - 1, vendorSell: 20_000, deValue: 50_000, vendorBuy: 100 })]), player: p });
    expect(old).toEqual([]);
    expect(run({ market: market([fact(1, { price: 7_000, seenAt: null })]), player: p })).toEqual([]);
  });

  it("a buy alert needs a price seen in the last 30 minutes; selling still reads 6 hours", () => {
    const p = player({
      lists: [{ name: "L", items: [{ itemId: 1, target: 90_000 }] }],
      holdings: [{ itemId: 2, character: "Ann", where: "bags", quantity: 5, heldSince: NOW - DAY }],
    });
    const items = (seenAt: number) => [
      fact(1, { price: 12_000, seenAt, normal: 100_000, vendorSell: 30_000, deValue: 50_000, vendorBuy: 100 }),
      fact(2, { price: 20_000, seenAt }), // 2 times the normal 10000: sell now
    ];
    const buys: GoblinAlertId[] = ["dealList", "dealNpc", "dealDe", "dealFlip", "vendorToAh"];
    const live = run({ market: market(items(NOW - 1_800)), player: p }).map((f) => f.alert);
    for (const id of buys) expect(live, id).toContain(id);
    const older = run({ market: market(items(NOW - 1_801)), player: p }).map((f) => f.alert);
    for (const id of buys) expect(older, id).not.toContain(id);
    expect(older).toContain("sellNow");
  });
});
