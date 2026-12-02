/**
 * Professions as the addon saved them: each character's professions and levels, the recipes it
 * knows (materials, what they make, how many), profession cooldowns, the crafting queue and the
 * vendor prices of materials. Pure code.
 */
import { asList, asTable, type LuaValue } from "./savedvariables";

export interface ProfessionLevel {
  characterKey: string;
  professionId: number | null;
  name: string;
  rank: number;
  max: number;
  icon: string | null;
}

export interface KnownRecipe {
  characterKey: string;
  recipeId: number;
  name: string | null;
  profession: string | null;
  outputId: number | null;
  /** How many one craft makes (the average of min and max). */
  yield: number;
  reagents: Array<[number, number]>;
}

export interface ProfessionCooldown {
  characterKey: string;
  recipeId: number;
  name: string | null;
  profession: string | null;
  /** Unix seconds when it is ready again; 0 = ready. */
  readyAt: number;
}

export interface QueuedCraft {
  recipeId: number;
  name: string | null;
  profession: string | null;
  outputId: number | null;
  yield: number;
  target: number;
  reagents: Array<[number, number]>;
}

export interface ProfessionData {
  levels: ProfessionLevel[];
  recipes: KnownRecipe[];
  cooldowns: ProfessionCooldown[];
  queue: QueuedCraft[];
  /** itemID -> what a vendor asks for one (copper). */
  vendorPrices: Map<number, number>;
}

function num(v: LuaValue | undefined): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function str(v: LuaValue | undefined): string | null {
  return typeof v === "string" && v !== "" ? v : null;
}

function reagents(value: LuaValue | undefined): Array<[number, number]> {
  const out: Array<[number, number]> = [];
  for (const raw of asList(value)) {
    const pair = asList(raw);
    const id = num(pair[0]);
    const qty = num(pair[1]);
    if (id !== null && qty !== null && id > 0 && qty > 0) out.push([Math.floor(id), qty]);
  }
  return out;
}

export function readProfessions(globals: Record<string, LuaValue>): ProfessionData {
  const account = asTable(globals.AUCTIONDETONATOR_ACCOUNT) ?? {};
  const db = asTable(globals.AUCTIONDETONATOR_DB) ?? {};
  const levels: ProfessionLevel[] = [];
  const recipes: KnownRecipe[] = [];
  const cooldowns: ProfessionCooldown[] = [];

  for (const [key, value] of Object.entries(asTable(account.chars) ?? {})) {
    const record = asTable(value);
    if (!record) continue;
    for (const raw of asList(record.professions)) {
      const p = asTable(raw);
      const name = p && str(p.name);
      if (!p || !name) continue;
      levels.push({ characterKey: key, professionId: num(p.id), name, rank: Math.max(0, num(p.rank) ?? 0), max: Math.max(0, num(p.max) ?? 0), icon: str(p.icon) });
    }
    for (const [id, raw] of Object.entries(asTable(record.recipes) ?? {})) {
      const r = asTable(raw);
      const recipeId = Number(id);
      if (!r || !Number.isInteger(recipeId) || r.learned === false) continue;
      const qn = num(r.qn) ?? 1;
      const qx = num(r.qx) ?? qn;
      const output = num(r.o);
      recipes.push({
        characterKey: key, recipeId, name: str(r.n), profession: str(r.p), outputId: output && output > 0 ? output : null,
        yield: Math.max(1, (qn + qx) / 2), reagents: reagents(r.r),
      });
    }
    for (const [id, raw] of Object.entries(asTable(record.cooldowns) ?? {})) {
      const c = asTable(raw);
      const recipeId = Number(id);
      if (!c || !Number.isInteger(recipeId)) continue;
      cooldowns.push({ characterKey: key, recipeId, name: str(c.name), profession: str(c.profession), readyAt: Math.max(0, num(c.readyAt) ?? 0) });
    }
  }

  const queue: QueuedCraft[] = [];
  for (const [id, raw] of Object.entries(asTable(asTable(account.craftQueue)?.recipes) ?? {})) {
    const q = asTable(raw);
    const recipeId = Number(id);
    if (!q || !Number.isInteger(recipeId)) continue;
    const output = num(q.output);
    queue.push({
      recipeId, name: str(q.name), profession: str(q.profession), outputId: output && output > 0 ? output : null,
      yield: Math.max(1, num(q.yield) ?? 1), target: Math.max(0, Math.floor(num(q.target) ?? 0)), reagents: reagents(q.reagents),
    });
  }

  const vendorPrices = new Map<number, number>();
  for (const [id, price] of Object.entries(asTable(db.vendorBuy) ?? {})) {
    const itemId = Number(id);
    const p = num(price);
    if (Number.isInteger(itemId) && itemId > 0 && p !== null && p > 0) vendorPrices.set(itemId, p);
  }
  return { levels, recipes, cooldowns, queue, vendorPrices };
}
