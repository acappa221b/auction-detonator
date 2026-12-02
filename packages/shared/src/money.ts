/**
 * Money in WoW is counted in copper: 1 gold = 100 silver = 10,000 copper.
 * Unknown values stay null: they are never shown or summed as zero.
 */

export const COPPER_PER_SILVER = 100;
export const COPPER_PER_GOLD = 10_000;

export interface MoneyParts {
  negative: boolean;
  gold: number;
  silver: number;
  copper: number;
}

export function splitMoney(copper: number): MoneyParts {
  const negative = copper < 0;
  const abs = Math.round(Math.abs(copper));
  return {
    negative,
    gold: Math.floor(abs / COPPER_PER_GOLD),
    silver: Math.floor((abs % COPPER_PER_GOLD) / COPPER_PER_SILVER),
    copper: abs % COPPER_PER_SILVER,
  };
}

/** "12g 3s 40c", "3s 40c", "40c"; null or undefined -> the placeholder (never "0c"). */
export function formatMoney(copper: number | null | undefined, unknown = "-----"): string {
  if (copper === null || copper === undefined || Number.isNaN(copper)) {
    return unknown;
  }
  const { negative, gold, silver, copper: c } = splitMoney(copper);
  const parts: string[] = [];
  if (gold > 0) parts.push(`${gold.toLocaleString("en-US")}g`);
  if (gold > 0 || silver > 0) parts.push(`${silver}s`);
  parts.push(`${c}c`);
  return (negative ? "-" : "") + parts.join(" ");
}

/** Unit price from a total (rounded down, like the game), or null when it cannot be known. */
export function unitPrice(total: number | null | undefined, quantity: number | null | undefined): number | null {
  if (total === null || total === undefined || !quantity || quantity <= 0) {
    return null;
  }
  return Math.floor(total / quantity);
}

/** Sum that stays null when every part is unknown, and says how many parts were unknown. */
export function sumKnown(values: Array<number | null | undefined>): { total: number | null; unknown: number } {
  let total: number | null = null;
  let unknown = 0;
  for (const v of values) {
    if (v === null || v === undefined || Number.isNaN(v)) {
      unknown++;
    } else {
      total = (total ?? 0) + v;
    }
  }
  return { total, unknown };
}
