import { describe, expect, it } from "vitest";
import { disenchantYield } from "../src/disenchant";

const STRANGE_DUST = 10940;
const GREATER_MAGIC = 10939;
const SMALL_GLIMMERING = 10978;
const ARMOR = 4;
const WEAPON = 2;

const byId = (rows: Array<{ itemId: number; expected: number }> | null) => new Map((rows ?? []).map((r) => [r.itemId, r.expected]));

describe("disenchant yield (the 1.12 tables of the addon's Data/Disenchant.lua)", () => {
  it("green armor of item level 18: mostly dust", () => {
    const mats = byId(disenchantYield({ id: 1, itemLevel: 18, quality: 2, classId: ARMOR }));
    expect(mats.get(STRANGE_DUST)).toBeCloseTo(0.75 * 2.5);
    expect(mats.get(GREATER_MAGIC)).toBeCloseTo(0.2 * 1.5);
    expect(mats.get(SMALL_GLIMMERING)).toBeCloseTo(0.05);
  });

  it("green weapon of item level 18: dust and essence chances swap", () => {
    const mats = byId(disenchantYield({ id: 1, itemLevel: 18, quality: 2, classId: WEAPON }));
    expect(mats.get(STRANGE_DUST)).toBeCloseTo(0.2 * 2.5);
    expect(mats.get(GREATER_MAGIC)).toBeCloseTo(0.75 * 1.5);
    expect(mats.get(SMALL_GLIMMERING)).toBeCloseTo(0.05);
  });

  it("blue gives one shard, epic gives shards or crystals", () => {
    expect(disenchantYield({ id: 1, itemLevel: 22, quality: 3, classId: ARMOR })).toEqual([{ itemId: SMALL_GLIMMERING, expected: 1 }]);
    expect(disenchantYield({ id: 1, itemLevel: 60, quality: 4, classId: WEAPON })).toEqual([{ itemId: 20725, expected: 1 }]);
  });

  it("nothing for items that cannot be disenchanted", () => {
    expect(disenchantYield({ id: 4614, itemLevel: 35, quality: 2, classId: ARMOR })).toBeNull(); // the game says so
    expect(disenchantYield({ id: 1, itemLevel: 35, quality: 1, classId: ARMOR })).toBeNull(); // white
    expect(disenchantYield({ id: 1, itemLevel: 35, quality: 2, classId: 7 })).toBeNull(); // trade goods
    expect(disenchantYield({ id: 1, itemLevel: 200, quality: 4, classId: ARMOR })).toBeNull(); // past the table
  });
});
