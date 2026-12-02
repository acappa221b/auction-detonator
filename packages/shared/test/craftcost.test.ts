import { describe, expect, it } from "vitest";
import { paidCosts, type CraftRecipe } from "../src/index";

// Copper Ore (2770) -> Copper Bar (2840); Tin Ore (2771) -> Tin Bar (3576);
// Copper Bar + Tin Bar -> 2 Bronze Bars (2841); 2 Bronze Bars + Weak Flux (2880) -> Bronze Tube (4371).
const RECIPES: CraftRecipe[] = [
  { outputId: 2840, yield: 1, reagents: [[2770, 1]] },
  { outputId: 3576, yield: 1, reagents: [[2771, 1]] },
  { outputId: 2841, yield: 2, reagents: [[2840, 1], [3576, 1]] },
  { outputId: 4371, yield: 1, reagents: [[2841, 2], [2880, 1]] },
];
const T = 1_794_000_000;

describe("the paid cost of a crafted item you sold", () => {
  it("ore you mined yourself costs nothing: the bars are all profit", () => {
    const [cost] = paidCosts({ recipes: RECIPES, purchases: [], sales: [{ t: T, itemId: 2840, quantity: 20 }] });
    expect(cost).toEqual({ paid: 0, farmedShare: 1 });
  });

  it("ore you bought costs what you paid, the oldest purchase first", () => {
    const costs = paidCosts({
      recipes: RECIPES,
      purchases: [
        { t: T - 300, itemId: 2770, quantity: 10, total: 1000 }, // 1s each
        { t: T - 200, itemId: 2770, quantity: 10, total: 3000 }, // 3s each
      ],
      sales: [{ t: T, itemId: 2840, quantity: 12 }, { t: T + 60, itemId: 2840, quantity: 12 }],
    });
    expect(costs[0]).toEqual({ paid: 10 * 100 + 2 * 300, farmedShare: 0 });
    // The second sale takes the 8 bought units left; the other 4 were farmed.
    expect(costs[1].paid).toBe(8 * 300);
    expect(costs[1].farmedShare).toBeCloseTo(4 / 12);
  });

  it("a purchase made after the sale is not part of it", () => {
    const [cost] = paidCosts({
      recipes: RECIPES,
      purchases: [{ t: T + 3600, itemId: 2770, quantity: 50, total: 5000 }],
      sales: [{ t: T, itemId: 2840, quantity: 5 }],
    });
    expect(cost).toEqual({ paid: 0, farmedShare: 1 });
  });

  it("sales are paid in the order they happened, whatever the order they are given in", () => {
    const costs = paidCosts({
      recipes: RECIPES,
      purchases: [{ t: T - 300, itemId: 2770, quantity: 5, total: 500 }],
      sales: [{ t: T + 100, itemId: 2840, quantity: 5 }, { t: T, itemId: 2840, quantity: 5 }],
    });
    expect(costs.map((c) => c.paid)).toEqual([0, 500]); // the earlier sale took the bought ore
  });

  it("a chain: the tube is made of bars made of ores; what you bought on any step is its cost", () => {
    // 1 tube = 2 bronze bars + 1 flux = (1 copper bar + 1 tin bar) + 1 flux = 1 copper ore + 1 tin ore + 1 flux.
    const [cost] = paidCosts({
      recipes: RECIPES,
      purchases: [
        { t: T - 100, itemId: 2880, quantity: 10, total: 1000 }, // the flux, from a vendor: 1s each
        { t: T - 100, itemId: 3576, quantity: 2, total: 800 }, // 2 tin bars bought ready: 4s each
      ],
      sales: [{ t: T, itemId: 4371, quantity: 4 }],
    });
    // 4 tubes: 4 flux (4s) + 4 tin bars (2 bought: 8s, 2 from farmed ore) + 4 copper bars (farmed ore).
    expect(cost.paid).toBe(400 + 800);
    // By units: bought 4 flux + 2 tin bars = 6 of 4 flux + 4 tin + 4 copper = 12.
    expect(cost.farmedShare).toBeCloseTo(0.5);
  });

  it("the item itself bought and sold again costs what you paid for it", () => {
    const [cost] = paidCosts({
      recipes: RECIPES,
      purchases: [{ t: T - 100, itemId: 2840, quantity: 10, total: 2000 }],
      sales: [{ t: T, itemId: 2840, quantity: 10 }],
    });
    expect(cost).toEqual({ paid: 2000, farmedShare: 0 });
  });

  it("the farmed share goes by what the materials are worth, when told", () => {
    // A tube: flux worth 1s (bought), tin ore worth 10s and copper ore worth 9s (both farmed).
    const value = new Map([[2880, 100], [2771, 1000], [2770, 900]]);
    const [cost] = paidCosts({
      recipes: RECIPES,
      purchases: [{ t: T - 100, itemId: 2880, quantity: 1, total: 100 }],
      sales: [{ t: T, itemId: 4371, quantity: 1 }],
      worthOf: (id) => value.get(id) ?? null,
    });
    expect(cost.paid).toBe(100);
    expect(cost.farmedShare).toBeCloseTo(1900 / 2000);
  });

  it("a recipe that needs itself, or bad numbers, never loops or breaks", () => {
    const loop: CraftRecipe[] = [{ outputId: 1, yield: 1, reagents: [[2, 1]] }, { outputId: 2, yield: 1, reagents: [[1, 1]] }];
    const costs = paidCosts({
      recipes: loop,
      purchases: [{ t: T - 1, itemId: 2, quantity: 0, total: 50 }, { t: T - 1, itemId: 2, quantity: 1, total: Number.NaN }],
      sales: [{ t: T, itemId: 1, quantity: 3 }, { t: T, itemId: 1, quantity: 0 }],
    });
    expect(costs).toEqual([{ paid: 0, farmedShare: 1 }, { paid: 0, farmedShare: 0 }]);
  });
});
