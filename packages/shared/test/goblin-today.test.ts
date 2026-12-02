import { describe, expect, it } from "vitest";
import {
  GOBLIN_DEFAULTS,
  rankToday,
  type GoblinSettings,
  type MarketFacts,
  type MarketItemFact,
  type PlayerFacts,
} from "../src/goblin";

/** Saturday 2025-10-25 12:00 UTC. */
const NOW = 1_761_393_600;
const G = 10_000;
const S = 100;

const ARCANITE = 12360;
const POTION = 13446;
const LOTUS = 13468;

function fact(itemId: number, over: Partial<MarketItemFact> = {}): MarketItemFact {
  return {
    itemId, price: 10_000, quantity: 50, seenAt: NOW - 60, senders: 3, mine: false, normal: 10_000, normalQuantity: 50,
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

/** The default filters; 52g against 64g is 18.75% below normal, so the discount is 15%. */
const settings = (over: Partial<GoblinSettings> = {}): GoblinSettings => ({ ...GOBLIN_DEFAULTS, discount: 0.15, ...over });

const auction = (n: number) => ({ key: `a${n}`, itemId: ARCANITE, character: "Thalindra", unitPrice: 38 * G, quantity: 1, endsAt: NOW + 7_200 + n, expiredTimes: 0 });

/** The design's example: 3 Arcanite Bars undercut, 40 Major Healing Potions with 3 on sale, Black Lotus at 52g. */
function example(): { market: MarketFacts; player: PlayerFacts } {
  return {
    market: market([
      fact(ARCANITE, { price: 36 * G, normal: 37 * G + 50 * S, soldPerDay: 12 }),
      fact(POTION, { price: 2 * G + 40 * S, normal: 2 * G, quantity: 3, normalQuantity: 40, soldPerDay: 40 }),
      fact(LOTUS, { price: 52 * G, normal: 64 * G, quantity: 2, soldPerDay: 6 }),
    ]),
    player: player({
      auctions: [auction(1), auction(2), auction(3)],
      holdings: [
        { itemId: POTION, character: "Borrin", where: "bank", quantity: 30, heldSince: null },
        { itemId: POTION, character: "Thalindra", where: "bags", quantity: 10, heldSince: null },
      ],
    }),
  };
}

describe("rankToday", () => {
  it("the design's example (tuned: a 15% discount, 52g is 18.75% below 64g): repost, then post, then buy", () => {
    const { market: m, player: p } = example();
    const rows = rankToday(m, p, settings());
    expect(rows.map((r) => [r.action, r.itemId])).toEqual([["repost", ARCANITE], ["post", POTION], ["buy", LOTUS]]);
    // Repost: the units of your undercut auctions, at the price that sells now.
    expect(rows[0]).toMatchObject({ count: 3, gold: 3 * 36 * G, reason: "undercutLive", vars: { item: `#${ARCANITE}`, mine: 38 * G, price: 36 * G } });
    // Post: what you hold (up to a day of sales), its premium over normal; the biggest pile says where they are.
    expect(rows[1]).toMatchObject({ count: 40, gold: 40 * 40 * S, reason: "lowSupply", vars: { quantity: 3, normalQuantity: 40, character: "Borrin", where: "bank" } });
    // Buy: one unit (the quantity is everything on sale), its profit: 64g less the 5% cut is 60g80s.
    expect(rows[2]).toMatchObject({ count: 1, gold: 8 * G + 80 * S, reason: "dealFlip", vars: { price: 52 * G, normal: 64 * G, soldPerDay: 6 } });
  });

  it("says where its prices came from: your own scans or the community", () => {
    const { market: m, player: p } = example();
    // Community prices: every row is "cloud"; posting and flipping read the normal price anyway.
    expect(rankToday(m, p, settings()).map((r) => r.source)).toEqual(["cloud", "cloud", "cloud"]);
    // Your own scan alone (no snapshot, no history): the undercut row is "user".
    const own = market([fact(ARCANITE, { price: 36 * G, mine: true, senders: 1, normal: null, normalQuantity: null, soldPerDay: null })]);
    expect(rankToday(own, p, settings())).toMatchObject([{ action: "repost", source: "user" }]);
    // A vendor deal on your own scan is yours; on the community's price it is the cloud's.
    const npc = (mine: boolean): MarketFacts => market([fact(LOTUS, { price: 3 * G, normal: null, vendorSell: 5 * G, quantity: 1, mine, senders: mine ? 1 : 3 })]);
    expect(rankToday(npc(true), player(), settings())).toMatchObject([{ reason: "dealNpc", source: "user" }]);
    expect(rankToday(npc(false), player(), settings())).toMatchObject([{ reason: "dealNpc", source: "cloud" }]);
  });

  it("with the default 20% discount the 52g Black Lotus is no deal", () => {
    const { market: m, player: p } = example();
    expect(rankToday(m, p, GOBLIN_DEFAULTS).map((r) => r.action)).toEqual(["repost", "post"]);
  });

  it("repost: the undercut auctions of one item are one row; mine is the dearest", () => {
    const { market: m, player: p } = example();
    p.auctions[1] = { ...p.auctions[1], unitPrice: 40 * G, quantity: 5 };
    expect(rankToday(m, p, settings())[0]).toMatchObject({ action: "repost", count: 7, gold: 7 * 36 * G, vars: { mine: 40 * G, count: 7 } });
  });

  it("post: up to one day of sales; nothing above normal is no row", () => {
    const { player: p } = example();
    const slow = market([fact(POTION, { price: 2 * G + 40 * S, normal: 2 * G, quantity: 3, normalQuantity: 40, soldPerDay: 10 })]);
    expect(rankToday(slow, p, settings())).toMatchObject([{ action: "post", count: 10, gold: 10 * 40 * S }]);
    // soldPerDay has one decimal: whole units and whole copper.
    const half = market([fact(POTION, { price: 2 * G + 40 * S + 33, normal: 2 * G + 0.3, quantity: 3, normalQuantity: 40, soldPerDay: 12.5 })]);
    const [row] = rankToday(half, p, settings());
    expect(row).toMatchObject({ action: "post", count: 12 });
    expect(row.gold).toBe(48_392); // 12 × 40s 32.7c
    expect(Number.isInteger(row.gold)).toBe(true);
    // Few on sale but at normal: lowSupply fires, Today has nothing to gain.
    const flat = market([fact(POTION, { price: 2 * G, normal: 2 * G, quantity: 3, normalQuantity: 40 })]);
    expect(rankToday(flat, p, settings())).toEqual([]);
    // No normal price yet: no premium to count.
    const fresh = market([fact(POTION, { price: 2 * G, normal: null, quantity: 3, normalQuantity: 40 })]);
    expect(rankToday(fresh, p, settings())).toEqual([]);
  });

  it("ranks whatever the alert switches say (they are about notifications)", () => {
    const { market: m, player: p } = example();
    const off = settings();
    off.on = Object.fromEntries(Object.keys(off.on).map((id) => [id, false])) as GoblinSettings["on"];
    expect(rankToday(m, p, off)).toHaveLength(3);
  });

  it("without the market (free, or no data yet) it is empty", () => {
    expect(rankToday(null, example().player, settings())).toEqual([]);
  });

  it("a jackpot (95% or more below normal) never enters, not even as a vendor deal", () => {
    const m = market([fact(LOTUS, { price: 3 * G, normal: 64 * G, vendorSell: 5 * G, quantity: 1 })]);
    expect(rankToday(m, player(), settings())).toEqual([]);
    // The same vendor deal without the jackpot is a row.
    const fair = market([fact(LOTUS, { price: 3 * G, normal: 4 * G, vendorSell: 5 * G, quantity: 1 })]);
    expect(rankToday(fair, player(), settings())).toMatchObject([{ action: "buy", reason: "dealNpc", count: 1, gold: 2 * G }]);
  });

  it("one row per action and item: the best reason wins", () => {
    // A flip (64g less the 5% cut - 40 = 20g80s) and a vendor deal (45 - 40 = 5g) of the same item.
    const m = market([fact(LOTUS, { price: 40 * G, normal: 64 * G, vendorSell: 45 * G })]);
    expect(rankToday(m, player(), settings())).toMatchObject([{ action: "buy", reason: "dealFlip", gold: 20 * G + 80 * S }]);
  });

  it("respects the limit (5 by default); a tie goes to what sells more per day", () => {
    const deals = [1, 2, 3, 4, 5, 6, 7].map((n) => fact(n, { price: 5 * G, normal: 10 * G, soldPerDay: n }));
    const m = market(deals);
    expect(rankToday(m, player(), settings()).map((r) => r.itemId)).toEqual([7, 6, 5, 4, 3]);
    expect(rankToday(m, player(), settings(), 2).map((r) => r.itemId)).toEqual([7, 6]);
    expect(rankToday(m, player(), settings(), 0)).toEqual([]);
  });

  it("follows the filters of the settings (minProfit)", () => {
    const { market: m, player: p } = example();
    // 15g per row at least: the potions (16g) stay, the Black Lotus (12g) goes.
    expect(rankToday(m, p, settings({ minProfit: 15 * G })).map((r) => r.action)).toEqual(["repost", "post"]);
  });

  it("craft: the profit times what the materials you hold make, at least one", () => {
    // Elixir of the Mongoose: 2 Thorium (30s) + 1 Lotus (20s) make one that sells for 2g (1g90s after the 5% cut): 1g10s profit.
    const recipe = {
      recipeId: 17571, name: "Elixir of the Mongoose", character: "Seraphine", productId: 13452, productCount: 1,
      mats: [{ itemId: 10620, count: 2 }, { itemId: 8831, count: 1 }],
    };
    const m = market([
      fact(13452, { price: 2 * G, normal: 2 * G, soldPerDay: 20 }),
      fact(10620, { price: 30 * S, normal: null, normalQuantity: null }),
      fact(8831, { price: 20 * S, normal: null, normalQuantity: null }),
    ]);
    const held = (thorium: number, lotus: number): PlayerFacts["holdings"] => [
      { itemId: 10620, character: "Seraphine", where: "bags", quantity: thorium, heldSince: null },
      { itemId: 8831, character: "Seraphine", where: "bank", quantity: lotus, heldSince: null },
    ];
    const rows = rankToday(m, player({ recipes: [recipe], holdings: held(20, 7) }), settings());
    expect(rows).toMatchObject([{ action: "craft", itemId: 13452, count: 7, gold: 7 * 110 * S, reason: "recipeProfit",
      vars: { item: "#13452", name: "Elixir of the Mongoose", character: "Seraphine", profit: 110 * S } }]);
    // Nothing held: one, to buy the materials for.
    expect(rankToday(m, player({ recipes: [recipe] }), settings())).toMatchObject([{ action: "craft", count: 1, gold: 110 * S }]);
    // Materials for 500, but 5 sell per day: 5.
    const slow = new Map(m.items);
    slow.set(13452, fact(13452, { price: 2 * G, normal: 2 * G, soldPerDay: 5 }));
    expect(rankToday({ ...m, items: slow }, player({ recipes: [recipe], holdings: held(1_000, 500) }), settings()))
      .toMatchObject([{ action: "craft", count: 5, gold: 5 * 110 * S }]);
    // A yield of 2 with 5 sold per day: 2 crafts.
    expect(rankToday({ ...m, items: slow }, player({ recipes: [{ ...recipe, productCount: 2 }], holdings: held(1_000, 500) }), settings())[0])
      .toMatchObject({ count: 2 });
    // A recipe without materials (a broken row) is no row: never the whole product as profit.
    expect(rankToday(m, player({ recipes: [{ ...recipe, mats: [] }] }), settings())).toEqual([]);
  });
});
