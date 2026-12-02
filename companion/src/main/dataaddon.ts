/**
 * Writes the data addon AuctionDetonatorData into a game folder:
 *   <WoW>\<_game_>\Interface\AddOns\AuctionDetonatorData\{AuctionDetonatorData.toc, Data.lua}
 * Only where the Auction Detonator addon is installed. The game reads it at the next login or
 * /reload. Writes go to a temporary file first, then a rename: the game never sees half a file.
 */
import { listsForAddon } from "./lists";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { gunzipSync } from "node:zlib";
import {
  DATA_ADDON_FILE,
  parseSavedVariables,
  type DataAddonRestore,
  DATA_ADDON_FOLDER,
  interfaceFromToc,
  renderDataAddon,
  renderDataAddonToc,
  splitMarketId,
  type DataAddonFlips,
  type DataAddonGrid,
  type DataAddonHistory,
  type DataAddonMarket,
  type Snapshot,
} from "@apedo/shared";
import { removeOldFolders } from "./addon-updater";
import type { Database } from "./db/database";
import type { FlipFinder } from "./flips";
import { houseGridForAddon, houseHistoryForAddon, houseMarketForAddon, type HouseStore } from "./houses";
import { findPath, gameKind } from "./wow";

/** The data addon never grows past this many items (the game loads it at every login). */
export const MAX_DATA_ITEMS = 200_000;

export function addonDir(wowRoot: string, gameFolder: string, name: string): string {
  return findPath(wowRoot, gameFolder, "Interface", "AddOns", name);
}

/**
 * The community markets of a game folder: the game + market of every scan made there, and of every
 * market the addon knows there (its characters' markets too, before their first scan).
 */
export function marketsOfFolder(db: Database, gameFolder: string): string[] {
  const out = new Set((db.prepare(
    "SELECT DISTINCT flavor || ':' || market AS id FROM scans WHERE game_folder = ? AND flavor IS NOT NULL",
  ).all(gameFolder) as Array<{ id: string }>).map((r) => r.id));
  const game = gameKind(null, gameFolder);
  if (game === "forever" || game === "tbc" || game === "era") {
    for (const { market } of db.prepare("SELECT market FROM market_sources WHERE game_folder = ?").all(gameFolder) as Array<{ market: string }>) {
      out.add(`${game}:${market}`);
    }
  }
  return [...out].sort();
}

export function hasAddon(wowRoot: string, gameFolder: string): boolean {
  return existsSync(join(addonDir(wowRoot, gameFolder, "AuctionDetonator"), "AuctionDetonator.toc"));
}

function writeAtomic(path: string, text: string): void {
  const temp = `${path}.tmp`;
  writeFileSync(temp, text, "utf8");
  renameSync(temp, path);
}

function readText(path: string): string | null {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

export interface DataAddonResult {
  written: boolean;
  path: string;
  markets: number;
  items: number;
  bytes: number;
  /** Cloud copy files carried for the game (the account, for a PC that does not have it yet). */
  restores: number;
  /** Items with their hourly prices of the last 30 days (the history the game shows). */
  historyItems: number;
}

/** The addon's own tables: the rest of its file stays out. */
const RESTORE_GLOBALS = ["AUCTIONDETONATOR_ACCOUNT", "AUCTIONDETONATOR_DB", "AUCTIONDETONATOR_LISTS", "AUCTIONDETONATOR_CONFIG"];
/** A file this big stays out of the data addon (the game reads it at every login). */
const MAX_RESTORE_BYTES = 48 * 1024 * 1024;

/** The stamp of a cloud copy file that the game of this PC already read (its own file says so). */
function readStamp(wowRoot: string, gameFolder: string, account: string, file: string): number {
  const text = readText(findPath(wowRoot, gameFolder, "WTF", "Account", account, "SavedVariables", "AuctionDetonator.lua"));
  if (!text) return 0;
  const name = file.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = new RegExp(`\\["${name}"\\]\\s*=\\s*(\\d+)`).exec(text);
  return match ? Number(match[1]) : 0;
}

/**
 * The cloud copy files of a game folder that its game still needs (restoreFromCloud keeps them):
 * those whose stamp the WoW account's own file does not have yet. Once the addon added them
 * (ApplyRestore), it writes the stamp and they leave the data addon.
 */
export function restoresFor(db: Database, wowRoot: string, gameFolder: string): DataAddonRestore[] {
  const rows = db.prepare(
    "SELECT file, account, saved_at AS savedAt, content FROM cloud_restores WHERE game_folder = ? ORDER BY file",
  ).all(gameFolder) as Array<{ file: string; account: string; savedAt: number; content: Uint8Array }>;
  const out: DataAddonRestore[] = [];
  for (const row of rows) {
    if (readStamp(wowRoot, gameFolder, row.account, row.file) >= row.savedAt) continue;
    try {
      const text = gunzipSync(Buffer.from(row.content), { maxOutputLength: MAX_RESTORE_BYTES }).toString("utf8");
      const globals = parseSavedVariables(text);
      const data: DataAddonRestore["data"] = {};
      for (const name of RESTORE_GLOBALS) {
        if (globals[name] !== undefined) data[name] = globals[name];
      }
      if (Object.keys(data).length > 0) out.push({ file: row.file, stamp: row.savedAt, data });
    } catch {
      // Unreadable or too big: the game does without it (the app still has the data).
    }
  }
  return out;
}

/**
 * Builds and writes the data addon of one game folder: the outbox acks of its WoW accounts, and
 * the community prices of its markets (when `includePrices`). Unchanged content is not written.
 * A WoW: Forever market whose auction house we know (houses.ts) carries that house's prices, read
 * by the server from Blizzard's API, in place of the community's.
 */
/**
 * The data addon also carries the item lists of the app (lists.ts): the addon takes the newer ones.
 */
export function writeDataAddon(db: Database, wowRoot: string, gameFolder: string, includePrices: boolean, houses?: HouseStore,
  forget: Record<string, number> = {}, flipFinder?: FlipFinder): DataAddonResult | null {
  if (!hasAddon(wowRoot, gameFolder)) return null;
  // The data addon of the old name (before 26/10/2026) goes away: the new one replaces it.
  removeOldFolders(findPath(wowRoot, gameFolder, "Interface", "AddOns"), ["AuctionatorpedoData"]);
  const ack: Record<string, number> = {};
  for (const row of db.prepare("SELECT id, seq FROM addon_outboxes WHERE game_folder = ?").all(gameFolder) as Array<{ id: string; seq: number }>) {
    ack[row.id] = row.seq;
  }
  const markets: Record<string, DataAddonMarket> = {};
  const history: Record<string, DataAddonHistory> = {};
  const flips: Record<string, DataAddonFlips> = {};
  const grids: Record<string, DataAddonGrid> = {};
  let historyItems = 0;
  let generatedAt = 0;
  let items = 0;
  if (includePrices) {
    const read = db.prepare("SELECT data, generated_at FROM community_markets WHERE market = ?");
    for (const id of marketsOfFolder(db, gameFolder)) {
      const split = splitMarketId(id);
      const house = houses && split ? houseMarketForAddon(db, houses, id) : null;
      if (house && split) {
        const count = Object.keys(house.items).length;
        if (items + count > MAX_DATA_ITEMS) continue;
        markets[split.marketKey] = house;
        items += count;
        generatedAt = Math.max(generatedAt, house.t);
        // Every item's price in each of the last 720 hours: the game always has the last 30 days.
        const hourly = houses ? houseHistoryForAddon(db, houses, id) : null;
        if (hourly) {
          history[split.marketKey] = hourly;
          historyItems += Object.keys(hourly.items).length;
          // The Opportunities tab: the items worth buying at one hour and selling at another (flips.ts).
          const best = flipFinder?.forAddon(id);
          if (best) flips[split.marketKey] = best;
          // The day x hour map of the game from 13 weeks, once the server has more than the 30 days.
          const grid = houses ? houseGridForAddon(db, houses, id) : null;
          if (grid) grids[split.marketKey] = grid;
        }
        continue;
      }
      const row = read.get(id) as { data: string; generated_at: number } | undefined;
      if (!row || !split) continue;
      const snapshot = JSON.parse(row.data) as Snapshot;
      const count = Object.keys(snapshot.items).length;
      if (items + count > MAX_DATA_ITEMS) continue;
      markets[split.marketKey] = { t: snapshot.generatedAt, items: snapshot.items };
      items += count;
      generatedAt = Math.max(generatedAt, row.generated_at);
    }
  }
  // Written even when empty: its presence turns on the addon's outbox (the first ack comes later).
  const dir = addonDir(wowRoot, gameFolder, DATA_ADDON_FOLDER);
  mkdirSync(dir, { recursive: true });
  const ownToc = readText(join(addonDir(wowRoot, gameFolder, "AuctionDetonator"), "AuctionDetonator.toc"));
  const toc = renderDataAddonToc(interfaceFromToc(ownToc ?? "") ?? undefined);
  const tocPath = join(dir, `${DATA_ADDON_FOLDER}.toc`);
  if (readText(tocPath) !== toc) writeAtomic(tocPath, toc);
  // TBC and Classic Era: the addon has its own AuctionDetonator_TBC.toc and AuctionDetonator_Vanilla.toc;
  // the data addon gets the same ones.
  for (const suffix of ["_TBC", "_Vanilla"]) {
    const gameToc = readText(join(addonDir(wowRoot, gameFolder, "AuctionDetonator"), `AuctionDetonator${suffix}.toc`));
    const gameInterface = gameToc ? interfaceFromToc(gameToc) : null;
    if (!gameInterface) continue;
    const text = renderDataAddonToc(gameInterface, null);
    const path = join(dir, `${DATA_ADDON_FOLDER}${suffix}.toc`);
    if (readText(path) !== text) writeAtomic(path, text);
  }

  // generatedAt only moves with new community prices, so the addon imports each snapshot once.
  // The account from the cloud copy, only with the cloud open (100% local: nothing from the cloud).
  const restore = includePrices ? restoresFor(db, wowRoot, gameFolder) : [];
  const lua = renderDataAddon({
    generatedAt, ack, markets, ...(historyItems > 0 ? { history } : {}), ...(Object.keys(flips).length > 0 ? { flips } : {}), ...(Object.keys(grids).length > 0 ? { grids } : {}), ...listsForAddon(db), ...(restore.length > 0 ? { restore } : {}),
    // Characters removed in Settings: the addon forgets them (also with the cloud closed: it is your choice).
    ...(Object.keys(forget).length > 0 ? { forget } : {}),
  });
  const path = join(dir, DATA_ADDON_FILE);
  const written = readText(path) !== lua;
  if (written) writeAtomic(path, lua);
  return { written, path, markets: Object.keys(markets).length, items, bytes: Buffer.byteLength(lua), restores: restore.length, historyItems };
}
