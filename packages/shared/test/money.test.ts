import { describe, expect, it } from "vitest";
import { formatMoney, splitMoney, sumKnown, unitPrice } from "../src/index";

describe("money", () => {
  it("splits copper into gold, silver and copper", () => {
    expect(splitMoney(123456)).toEqual({ negative: false, gold: 12, silver: 34, copper: 56 });
    expect(splitMoney(-250)).toEqual({ negative: true, gold: 0, silver: 2, copper: 50 });
  });

  it("formats like the game, and never shows an unknown value as zero", () => {
    expect(formatMoney(123456)).toBe("12g 34s 56c");
    expect(formatMoney(340)).toBe("3s 40c");
    expect(formatMoney(40)).toBe("40c");
    expect(formatMoney(0)).toBe("0c");
    expect(formatMoney(12_340_000)).toBe("1,234g 0s 0c");
    expect(formatMoney(null)).toBe("-----");
    expect(formatMoney(undefined, "?")).toBe("?");
  });

  it("unit price from a total, null when the quantity is unknown", () => {
    expect(unitPrice(2280, 20)).toBe(114);
    expect(unitPrice(100, 3)).toBe(33);
    expect(unitPrice(null, 3)).toBeNull();
    expect(unitPrice(100, 0)).toBeNull();
  });

  it("sums only known values and counts the unknown ones", () => {
    expect(sumKnown([100, null, 50])).toEqual({ total: 150, unknown: 1 });
    expect(sumKnown([null, undefined])).toEqual({ total: null, unknown: 2 });
  });
});
