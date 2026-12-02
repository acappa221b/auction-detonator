/**
 * What an item gives when disenchanted: a port of the addon's Data/Disenchant.lua (the 1.12 tables,
 * WoW: Forever uses the 1.12 items) and Data/NoDisenchant.lua (no-disenchant.json, made by
 * tools/gen-no-disenchant.py). Pure code, shared by the Companion and the phone.
 *
 *   * Green armor gives mostly dust; green weapons mostly essence (the chances swap).
 *   * Blue items give one shard; epic items give shards or crystals.
 *   * The item level decides which dust, essence and shard.
 * The amounts are the well-known community averages, so any value made from them is an estimate.
 */
import noDisenchantIds from "./no-disenchant.json";

// Materials.
const STRANGE = 10940, SOUL = 11083, VISION = 11137, DREAM = 11176, ILLUSION = 16204, ARCANE = 22445;
const LMAGIC = 10938, GMAGIC = 10939, LASTRAL = 10998, GASTRAL = 11082, LMYSTIC = 11134, GMYSTIC = 11135;
const LNETHER = 11174, GNETHER = 11175, LETERNAL = 16202, GETERNAL = 16203, LPLANAR = 22447, GPLANAR = 22446;
const SGLIMMER = 10978, LGLIMMER = 11084, SGLOW = 11138, LGLOW = 11139, SRADIANT = 11177, LRADIANT = 11178;
const SBRILLIANT = 14343, LBRILLIANT = 14344, SPRISM = 22448, LPRISM = 22449;
const NEXUS = 20725, VOID = 22450;

/** [material, chance, min, max] */
type Mat = [number, number, number, number];
/** [highest item level, materials] */
type Row = [number, Mat[]];

// Green armor. Weapons swap the dust and essence chances.
const UNCOMMON: Row[] = [
  [15, [[STRANGE, 0.80, 1, 2], [LMAGIC, 0.20, 1, 2]]],
  [20, [[STRANGE, 0.75, 2, 3], [GMAGIC, 0.20, 1, 2], [SGLIMMER, 0.05, 1, 1]]],
  [25, [[STRANGE, 0.75, 4, 6], [LASTRAL, 0.15, 1, 2], [SGLIMMER, 0.10, 1, 1]]],
  [30, [[SOUL, 0.75, 1, 2], [GASTRAL, 0.20, 1, 2], [LGLIMMER, 0.05, 1, 1]]],
  [35, [[SOUL, 0.75, 2, 5], [LMYSTIC, 0.20, 1, 2], [SGLOW, 0.05, 1, 1]]],
  [40, [[VISION, 0.75, 1, 2], [GMYSTIC, 0.20, 1, 2], [LGLOW, 0.05, 1, 1]]],
  [45, [[VISION, 0.75, 2, 5], [LNETHER, 0.20, 1, 2], [SRADIANT, 0.05, 1, 1]]],
  [50, [[DREAM, 0.75, 1, 2], [GNETHER, 0.20, 1, 2], [LRADIANT, 0.05, 1, 1]]],
  [55, [[DREAM, 0.75, 2, 5], [LETERNAL, 0.20, 1, 2], [SBRILLIANT, 0.05, 1, 1]]],
  [60, [[ILLUSION, 0.75, 1, 2], [GETERNAL, 0.20, 1, 2], [LBRILLIANT, 0.05, 1, 1]]],
  [65, [[ILLUSION, 0.75, 2, 5], [GETERNAL, 0.20, 2, 3], [LBRILLIANT, 0.05, 1, 1]]],
  [80, [[ARCANE, 0.75, 1, 3], [LPLANAR, 0.22, 1, 3], [SPRISM, 0.03, 1, 1]]],
  [99, [[ARCANE, 0.75, 2, 3], [LPLANAR, 0.22, 2, 3], [SPRISM, 0.03, 1, 1]]],
  [120, [[ARCANE, 0.75, 2, 5], [GPLANAR, 0.22, 1, 2], [LPRISM, 0.03, 1, 1]]],
];

const RARE: Row[] = [
  [25, [[SGLIMMER, 1, 1, 1]]],
  [30, [[LGLIMMER, 1, 1, 1]]],
  [35, [[SGLOW, 1, 1, 1]]],
  [40, [[LGLOW, 1, 1, 1]]],
  [45, [[SRADIANT, 1, 1, 1]]],
  [50, [[LRADIANT, 1, 1, 1]]],
  [55, [[SBRILLIANT, 1, 1, 1]]],
  [65, [[LBRILLIANT, 0.995, 1, 1], [NEXUS, 0.005, 1, 1]]],
  [99, [[SPRISM, 0.995, 1, 1], [NEXUS, 0.005, 1, 1]]],
  [120, [[LPRISM, 0.995, 1, 1], [VOID, 0.005, 1, 1]]],
];

const EPIC: Row[] = [
  [45, [[SRADIANT, 1, 2, 4]]],
  [50, [[LRADIANT, 1, 2, 4]]],
  [55, [[SBRILLIANT, 1, 2, 4]]],
  [60, [[NEXUS, 1, 1, 1]]],
  [94, [[NEXUS, 1, 1, 2]]],
  [164, [[VOID, 1, 1, 2]]],
];

const TABLES: Record<number, Row[]> = { 2: UNCOMMON, 3: RARE, 4: EPIC };
const WEAPON = 2;
const ARMOR = 4;
const NO_DISENCHANT = new Set<number>(noDisenchantIds as number[]);

export interface DisenchantItem {
  id: number;
  itemLevel: number;
  quality: number;
  classId: number;
}

/**
 * The expected amount of each material from disenchanting one item (chance x average amount), or
 * null when it cannot be disenchanted (not a green, blue or epic weapon or armor, past the tables,
 * or one the game marks "Cannot be disenchanted").
 */
export function disenchantYield(item: DisenchantItem): Array<{ itemId: number; expected: number }> | null {
  const table = TABLES[item.quality];
  if (!table || (item.classId !== WEAPON && item.classId !== ARMOR) || NO_DISENCHANT.has(item.id)) return null;
  const row = table.find(([maxLevel]) => item.itemLevel <= maxLevel);
  if (!row) return null;
  let mats = row[1];
  if (item.quality === 2 && item.classId === WEAPON && mats.length >= 2) {
    // Weapons: the dust and essence chances swap.
    mats = mats.map((m) => [...m] as Mat);
    [mats[0][1], mats[1][1]] = [row[1][1][1], row[1][0][1]];
  }
  return mats.map(([itemId, chance, min, max]) => ({ itemId, expected: (chance * (min + max)) / 2 }));
}
