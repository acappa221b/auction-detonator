/**
 * What the materials of a crafted item you sold really cost you (12/11/2026).
 *
 * The Professions screens priced the materials of every sale at today's market price. Copper bars
 * smelted from ore you mined yourself then showed a loss whenever ore was dear: but you paid nothing
 * for that ore. The cost of a sale is what you PAID for its materials:
 *
 *   - a material you bought (auction house, vendor, a player) costs what you paid for it, the oldest
 *     purchase first, and only purchases made before the sale;
 *   - a material you did not buy and can craft is made of its own materials, judged the same way
 *     (ore -> bar -> tube);
 *   - anything else was farmed, looted or given: it cost nothing.
 *
 * The addon does not log each craft, so which bought unit went into which sale is an estimate: the
 * materials you bought are taken to be the ones you used first. Pure code, shared by the Companion
 * and the phone app.
 */

export interface CraftRecipe {
  outputId: number;
  /** How many one craft makes. */
  yield: number;
  /** [item id, how many] for one craft. */
  reagents: Array<[number, number]>;
}

/** Something you paid gold for: an auction house purchase, a vendor purchase, a trade. */
export interface MaterialPurchase {
  /** When (unix seconds). */
  t: number;
  itemId: number;
  quantity: number;
  /** What the whole purchase cost, in copper. */
  total: number;
}

export interface CraftSale {
  t: number;
  itemId: number;
  quantity: number;
}

export interface PaidCost {
  /** Copper you paid for what went into this sale (0 when all of it was farmed). */
  paid: number;
  /** The share of its materials you did not buy, by their value: 1 = all farmed, 0 = all bought. */
  farmedShare: number;
}

/** Ore -> bar -> part -> machine: deeper chains than this are taken as farmed. */
const MAX_DEPTH = 5;

interface Lot {
  t: number;
  left: number;
  each: number;
}

/**
 * The paid cost of each sale, in the order the sales were given. `worthOf`: what one unit of an item
 * is worth today (for the farmed share only); without it every unit weighs the same.
 */
export function paidCosts(input: {
  recipes: CraftRecipe[];
  purchases: MaterialPurchase[];
  sales: CraftSale[];
  worthOf?: (itemId: number) => number | null;
}): PaidCost[] {
  const lots = new Map<number, Lot[]>();
  for (const p of [...input.purchases].sort((a, b) => a.t - b.t)) {
    if (!(p.quantity > 0) || !(p.total >= 0) || !Number.isFinite(p.total)) continue;
    let list = lots.get(p.itemId);
    if (!list) lots.set(p.itemId, (list = []));
    list.push({ t: p.t, left: p.quantity, each: p.total / p.quantity });
  }
  // One recipe for each item: the first that makes it.
  const recipeOf = new Map<number, CraftRecipe>();
  for (const r of input.recipes) {
    if (!recipeOf.has(r.outputId) && r.reagents.length > 0) recipeOf.set(r.outputId, r);
  }
  const weight = (itemId: number): number => {
    const value = input.worthOf?.(itemId) ?? null;
    return value !== null && value > 0 ? value : 1;
  };

  /** Takes `units` of an item at a time: what was paid, and the value bought and in all. */
  const take = (itemId: number, units: number, at: number, depth: number, path: Set<number>): { paid: number; bought: number; all: number } => {
    let need = units;
    let paid = 0;
    for (const lot of lots.get(itemId) ?? []) {
      if (need <= 0 || lot.t > at) break;
      if (lot.left <= 0) continue;
      const n = Math.min(lot.left, need);
      lot.left -= n;
      need -= n;
      paid += n * lot.each;
    }
    let bought = (units - need) * weight(itemId);
    let all = bought;
    if (need > 0) {
      const recipe = recipeOf.get(itemId);
      if (recipe && depth < MAX_DEPTH && !path.has(itemId)) {
        path.add(itemId);
        const crafts = need / Math.max(1, recipe.yield);
        for (const [reagent, quantity] of recipe.reagents) {
          const part = take(reagent, crafts * quantity, at, depth + 1, path);
          paid += part.paid;
          bought += part.bought;
          all += part.all;
        }
        path.delete(itemId);
      } else {
        all += need * weight(itemId); // farmed, looted, given: no cost
      }
    }
    return { paid, bought, all };
  };

  const order = input.sales.map((_, index) => index).sort((a, b) => input.sales[a].t - input.sales[b].t || a - b);
  const out: PaidCost[] = input.sales.map(() => ({ paid: 0, farmedShare: 0 }));
  for (const index of order) {
    const sale = input.sales[index];
    if (!(sale.quantity > 0)) continue;
    const result = take(sale.itemId, sale.quantity, sale.t, 0, new Set());
    out[index] = {
      paid: Math.round(result.paid),
      farmedShare: result.all > 0 ? Math.min(1, Math.max(0, 1 - result.bought / result.all)) : 0,
    };
  }
  return out;
}
