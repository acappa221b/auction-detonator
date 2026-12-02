/**
 * The account's whole history in the cloud (decision of 22/10/2026). The addon keeps only 30 days;
 * the Companion keeps everything in its database and sends it, gzipped, to
 * Storage private/<uid>/history/account.json.gz (only that Google account reads it:
 * backend/storage.rules). The phone joins it with the 30 days of the addon files: the ids are the
 * same on both sides (packages/shared/src/accounting.ts), so nothing counts twice.
 *
 * - moves: every income and expense, newest first.
 * - prices: the day prices and day sales of the items the account traded, per market.
 */
import type { TxType } from "./accounting";

export const HISTORY_VERSION = 1;
export const HISTORY_FILE = "account.json.gz";
export const historyPath = (uid: string): string => `private/${uid}/history/${HISTORY_FILE}`;

/** Limits that keep the file small enough for a phone (and the Storage rule of 16 MB gzipped). */
export const HISTORY_MAX_MOVES = 30_000;
export const HISTORY_MAX_PRICE_ROWS = 200_000;

export interface HistoryMove {
  id: string;
  /** Unix seconds. */
  at: number | null;
  /** The character's name (not its game id). */
  character: string | null;
  type: TxType;
  categoryId: string;
  itemId: number | null;
  itemName: string | null;
  quantity: number | null;
  total: number | null;
  source: string;
}

/** [day (days since 1970), low, average, high, most on sale] */
export type HistoryDayRow = [number, number, number, number, number];
/** [day, units sold, average price] */
export type HistorySoldRow = [number, number, number];

export interface HistoryFile {
  v: typeof HISTORY_VERSION;
  /** Unix ms. */
  generatedAt: number;
  moves: HistoryMove[];
  /** market -> item id -> day prices (d) and day sales (s), oldest first. */
  prices: Record<string, Record<string, { d: HistoryDayRow[]; s: HistorySoldRow[] }>>;
}

const TX_TYPES = new Set(["income", "expense", "transfer_in", "transfer_out", "neutral"]);
const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const str = (v: unknown, max = 200): string | null => (typeof v === "string" ? v.slice(0, max) : null);
const isRow = (r: unknown, n: number): boolean => Array.isArray(r) && r.length === n && r.every((x) => typeof x === "number" && Number.isFinite(x));

function readMove(value: unknown): HistoryMove | null {
  const m = value as Record<string, unknown> | null;
  if (!m || typeof m.id !== "string" || !TX_TYPES.has(String(m.type))) return null;
  return {
    id: m.id.slice(0, 200),
    at: num(m.at),
    character: str(m.character, 60),
    type: m.type as TxType,
    categoryId: str(m.categoryId, 60) ?? "unknown",
    itemId: num(m.itemId),
    itemName: str(m.itemName),
    quantity: num(m.quantity),
    total: num(m.total),
    source: str(m.source, 40) ?? "",
  };
}

/** Reads the file; anything broken is left out (a broken file is null: the phone shows the 30 days). */
export function readHistoryFile(value: unknown): HistoryFile | null {
  const v = value as Partial<HistoryFile> | null;
  if (!v || v.v !== HISTORY_VERSION || !Array.isArray(v.moves)) return null;
  const moves: HistoryMove[] = [];
  for (const m of v.moves.slice(0, HISTORY_MAX_MOVES)) {
    const move = readMove(m);
    if (move) moves.push(move);
  }
  const prices: HistoryFile["prices"] = {};
  let rows = 0;
  for (const [market, items] of Object.entries(v.prices ?? {})) {
    if (typeof items !== "object" || items === null) continue;
    for (const [itemId, h] of Object.entries(items)) {
      if (!/^\d{1,9}$/.test(itemId) || rows >= HISTORY_MAX_PRICE_ROWS) continue;
      const d = (Array.isArray(h?.d) ? h.d : []).filter((r) => isRow(r, 5)) as HistoryDayRow[];
      const s = (Array.isArray(h?.s) ? h.s : []).filter((r) => isRow(r, 3)) as HistorySoldRow[];
      if (d.length === 0 && s.length === 0) continue;
      rows += d.length + s.length;
      (prices[market.slice(0, 120)] ??= {})[itemId] = { d, s };
    }
  }
  return { v: HISTORY_VERSION, generatedAt: num(v.generatedAt) ?? 0, moves, prices };
}

/**
 * Joins two lists of moves: the same id once (the first list wins: the addon's newer copy), newest
 * first, at most `max`.
 */
export function mergeMoves<T extends { id: string; at: number | null }>(first: T[], second: T[], max: number = HISTORY_MAX_MOVES): T[] {
  const seen = new Set<string>();
  const out: T[] = [];
  for (const m of [...first, ...second]) {
    if (seen.has(m.id)) continue;
    seen.add(m.id);
    out.push(m);
  }
  return out.sort((a, b) => (b.at ?? 0) - (a.at ?? 0)).slice(0, max);
}

/** Joins day rows by day (the first list wins on the same day), oldest first. */
export function mergeDays<T extends number[]>(first: T[], second: T[]): T[] {
  const by = new Map<number, T>();
  for (const r of second) by.set(r[0], r);
  for (const r of first) by.set(r[0], r);
  return [...by.values()].sort((a, b) => a[0] - b[0]);
}
