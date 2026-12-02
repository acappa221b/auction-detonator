/**
 * Item lists, made in the Companion or in the game (the addon's shopping lists). Both sides edit
 * them; each list keeps when it changed and the newest wins. The app writes its lists into the data
 * addon (dataaddon.ts) and the addon takes them on the next /reload (Data/Companion.lua, A10). In the
 * game a list feeds the Sniper, the Invest tab and the Alerts tab.
 */
import type { GameList } from "@apedo/shared";
import type { ItemListInput, ItemListView } from "../common/api";
import { transaction, type Database } from "./db/database";

export const LIST_NAME_MAX = 60;
export const LIST_ITEMS_MAX = 500;
/** Deleted lists are told to the addon for this long, then forgotten. */
const KEEP_DELETED_SECONDS = 90 * 86_400;

export class ListError extends Error {}

const seconds = (now: () => number): number => Math.floor(now() / 1000);

/** A list name the addon accepts: 1 to 60 characters, no ":" (the addon's export format). */
export function cleanListName(raw: unknown): string {
  // Control characters become spaces: they never belong in a name.
  // eslint-disable-next-line no-control-regex
  const name = typeof raw === "string" ? raw.replace(/[\x00-\x1F\x7F]/g, " ").replace(/\s+/g, " ").trim() : "";
  if (!name || name.length > LIST_NAME_MAX || name.includes(":")) throw new ListError("invalid list name");
  return name;
}

function cleanItems(raw: unknown): Array<{ itemId: number; qty: number; target: number | null }> {
  if (!Array.isArray(raw)) throw new ListError("invalid items");
  const seen = new Set<number>();
  const items: Array<{ itemId: number; qty: number; target: number | null }> = [];
  for (const entry of raw.slice(0, LIST_ITEMS_MAX)) {
    const e = (entry ?? {}) as Record<string, unknown>;
    const itemId = Number(e.itemId);
    if (!Number.isInteger(itemId) || itemId <= 0 || seen.has(itemId)) continue;
    seen.add(itemId);
    const qty = Number.isInteger(e.qty) && (e.qty as number) > 0 ? Math.min(e.qty as number, 100_000) : 1;
    const target = Number.isInteger(e.target) && (e.target as number) > 0 ? Math.min(e.target as number, 9_999_999_999) : null;
    items.push({ itemId, qty, target });
  }
  return items;
}

function writeItems(db: Database, name: string, items: Array<{ itemId: number; qty: number; target: number | null }>): void {
  db.prepare("DELETE FROM item_list_items WHERE list_name = ?").run(name);
  const insert = db.prepare("INSERT INTO item_list_items (list_name, item_id, qty, target, sort) VALUES (?, ?, ?, ?, ?)");
  items.forEach((item, i) => insert.run(name, item.itemId, item.qty, item.target, i));
}

/** Every list with its items, their names and the price now (of the picked server). */
export function listsView(db: Database): ItemListView[] {
  const lists = db.prepare(
    "SELECT name, updated_at AS updatedAt, source FROM item_lists WHERE deleted_at IS NULL ORDER BY name COLLATE NOCASE",
  ).all() as Array<{ name: string; updatedAt: number; source: "app" | "game" }>;
  const items = db.prepare(
    `SELECT i.item_id AS itemId, i.qty, i.target, n.name,
       (SELECT p.price FROM price_points p WHERE p.item_id = i.item_id AND in_market_scope(p.market) ORDER BY p.t DESC LIMIT 1) AS priceNow
     FROM item_list_items i LEFT JOIN item_names n ON n.item_id = i.item_id WHERE i.list_name = ? ORDER BY i.sort, i.item_id`,
  );
  return lists.map((l) => ({ ...l, items: items.all(l.name) as unknown as ItemListView["items"] }));
}

/** Creates a list, or replaces its items. */
export function saveList(db: Database, input: ItemListInput, now: () => number = Date.now): ItemListView[] {
  const name = cleanListName(input.name);
  const items = cleanItems(input.items);
  transaction(db, () => {
    db.prepare(
      `INSERT INTO item_lists (name, updated_at, deleted_at, source) VALUES (?, ?, NULL, 'app')
       ON CONFLICT (name) DO UPDATE SET updated_at = excluded.updated_at, deleted_at = NULL, source = 'app'`,
    ).run(name, seconds(now));
    writeItems(db, name, items);
  });
  return listsView(db);
}

export function renameList(db: Database, from: unknown, to: unknown, now: () => number = Date.now): ItemListView[] {
  const oldName = cleanListName(from);
  const newName = cleanListName(to);
  if (oldName === newName) return listsView(db);
  const exists = db.prepare("SELECT 1 FROM item_lists WHERE name = ? AND deleted_at IS NULL");
  if (!exists.get(oldName)) throw new ListError("no such list");
  if (exists.get(newName)) throw new ListError("a list with this name exists");
  const items = (db.prepare("SELECT item_id AS itemId, qty, target FROM item_list_items WHERE list_name = ? ORDER BY sort")
    .all(oldName) as Array<{ itemId: number; qty: number; target: number | null }>);
  transaction(db, () => {
    deleteRow(db, oldName, seconds(now));
    db.prepare(
      `INSERT INTO item_lists (name, updated_at, deleted_at, source) VALUES (?, ?, NULL, 'app')
       ON CONFLICT (name) DO UPDATE SET updated_at = excluded.updated_at, deleted_at = NULL, source = 'app'`,
    ).run(newName, seconds(now));
    writeItems(db, newName, items);
  });
  return listsView(db);
}

function deleteRow(db: Database, name: string, at: number): void {
  db.prepare("UPDATE item_lists SET deleted_at = ?, updated_at = ? WHERE name = ?").run(at, at, name);
  db.prepare("DELETE FROM item_list_items WHERE list_name = ?").run(name);
}

export function deleteList(db: Database, raw: unknown, now: () => number = Date.now): ItemListView[] {
  deleteRow(db, cleanListName(raw), seconds(now));
  return listsView(db);
}

/**
 * The lists of an addon file. A game list newer than ours replaces ours; a list deleted in the
 * game after our last change goes away. A list saved before the addon kept its time (u = null)
 * only comes in when we do not have it.
 */
export function storeGameLists(db: Database, lists: GameList[], deleted: Record<string, number>, now: () => number = Date.now): number {
  const get = db.prepare("SELECT updated_at AS updatedAt, deleted_at AS deletedAt FROM item_lists WHERE name = ?");
  const upsert = db.prepare(
    `INSERT INTO item_lists (name, updated_at, deleted_at, source) VALUES (?, ?, NULL, 'game')
     ON CONFLICT (name) DO UPDATE SET updated_at = excluded.updated_at, deleted_at = NULL, source = 'game'`,
  );
  let changed = 0;
  for (const list of lists) {
    let name: string;
    try {
      name = cleanListName(list.name);
    } catch {
      continue;
    }
    const row = get.get(name) as { updatedAt: number; deletedAt: number | null } | undefined;
    const u = list.u ?? null;
    if (row) {
      if (u === null) continue;
      if (row.deletedAt !== null && row.deletedAt >= u) continue;
      if (row.deletedAt === null && row.updatedAt >= u) continue;
    }
    upsert.run(name, u ?? seconds(now));
    writeItems(db, name, list.items.slice(0, LIST_ITEMS_MAX).map((i) => ({ itemId: i.id, qty: i.qty, target: i.target })));
    changed++;
  }
  for (const [rawName, at] of Object.entries(deleted)) {
    const row = get.get(rawName) as { updatedAt: number; deletedAt: number | null } | undefined;
    if (row && row.deletedAt === null && row.updatedAt <= at) {
      deleteRow(db, rawName, at);
      changed++;
    }
  }
  return changed;
}

/** What the data addon carries: every list, and the lists deleted lately. */
export function listsForAddon(db: Database, now: () => number = Date.now): {
  lists: Record<string, { u: number; items: Array<[number, number, number | null]> }>;
  deletedLists: Record<string, number>;
} {
  const lists: Record<string, { u: number; items: Array<[number, number, number | null]> }> = {};
  const deletedLists: Record<string, number> = {};
  const items = db.prepare("SELECT item_id AS id, qty, target FROM item_list_items WHERE list_name = ? ORDER BY sort");
  for (const row of db.prepare("SELECT name, updated_at AS u, deleted_at AS d FROM item_lists").all() as Array<{ name: string; u: number; d: number | null }>) {
    if (row.d !== null) {
      if (row.d > seconds(now) - KEEP_DELETED_SECONDS) deletedLists[row.name] = row.d;
      continue;
    }
    lists[row.name] = {
      u: row.u,
      items: (items.all(row.name) as Array<{ id: number; qty: number; target: number | null }>).map((i) => [i.id, i.qty, i.target]),
    };
  }
  return { lists, deletedLists };
}
