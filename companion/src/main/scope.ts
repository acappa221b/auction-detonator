/**
 * The server shown at the top of the window (owner's decisions of 20/10, 27/10 and 29/10/2026): the
 * game, WoW: Forever (the _forever_ folder), TBC (the _anniversary_ folder) or Classic Era (the
 * _classic_era_ folder), and in TBC and Classic Era one realm or all of them ("_anniversary_|Dreamscythe"). The Forever Beta server was deleted (26/10/2026):
 * a beta or PTR folder (_classic_beta_) is another game now, so its characters, like those of an old
 * WoW Classic character read by an earlier app version, never show.
 *
 * The queries ask SQLite: in_scope(character_key) is 1 for a character of the picked server (and
 * for owners that are no character: the account bank, guild banks, rows without a character), and
 * in_market_scope(market) is 1 for an auction house read from that game folder.
 * "*" is only used before any WoW: Forever data exists (then there is nothing to hide).
 */
import { foreverMarketRuleset, foreverRules, rulesLabel, type ForeverRules } from "@apedo/shared";
import { hasRealms, type GameFolder, type ServerInfo } from "../common/api";
import type { Database } from "./db/database";
import { isTestFolder } from "./wow";

export const ALL_SERVERS = "*";
/** The order of the kinds of Forever realms in the picker. */
const RULES_ORDER: ForeverRules[] = ["pve", "pvp", "rp", "rppvp", "hardcore"];
/** Nothing to show: there are characters, but none of a WoW: Forever folder. */
const NO_SERVER = "-";

interface ScopeState {
  server: string;
  characters: Set<string> | null;
  markets: Set<string> | null;
  /** Characters the user removed (Settings): never on any screen, whatever the server. */
  forgotten?: Set<string>;
}

/** The characters the user removed (settings.forgottenCharacters): they leave every screen. */
export function setForgotten(db: Database, keys: Iterable<string>): void {
  const state = states.get(db) ?? { server: ALL_SERVERS, characters: null, markets: null };
  states.set(db, { ...state, forgotten: new Set(keys) });
}

function forgottenOf(db: Database): Set<string> {
  return states.get(db)?.forgotten ?? new Set<string>();
}

/**
 * The removed characters that stay removed: one the game saw again after it was removed (the
 * addon's lastSeen, in seconds) comes back by itself (it was not deleted after all).
 */
export function keepForgotten<T extends { at: number }>(db: Database, forgotten: Record<string, T>): Record<string, T> {
  const seen = db.prepare("SELECT last_seen AS lastSeen FROM characters WHERE key = ?");
  const kept: Record<string, T> = {};
  for (const [key, entry] of Object.entries(forgotten)) {
    const row = seen.get(key) as { lastSeen: number | null } | undefined;
    if (!row || (row.lastSeen ?? 0) * 1000 <= entry.at) kept[key] = entry;
  }
  return kept;
}

const states = new WeakMap<Database, ScopeState>();

/** The server number in a character id ("Player-4618-00D80954" -> "4618"), or null. */
export function serverIdOf(characterKey: string): string | null {
  const match = /^Player-(\d+)-/.exec(characterKey);
  return match ? match[1] : null;
}

/** The server of a character: its game folder (null when the folder is not known). */
export function serverKey(gameFolder: string | null): string | null {
  return gameFolder || null;
}

/** A Forever entry of one kind of realm: "_forever_|rules:pve". */
const RULES_PREFIX = "rules:";

/**
 * "_anniversary_|Dreamscythe" -> the folder and the realm; "_forever_|rules:pve" -> the folder and the
 * kind of realm; "_forever_" -> the folder alone.
 */
export function splitServerKey(key: string): { folder: string; realm: string | null; rules: string | null } {
  const at = key.indexOf("|");
  if (at < 0) return { folder: key, realm: null, rules: null };
  const rest = key.slice(at + 1);
  if (rest.startsWith(RULES_PREFIX)) return { folder: key.slice(0, at), realm: null, rules: rest.slice(RULES_PREFIX.length) || null };
  return { folder: key.slice(0, at), realm: rest || null, rules: null };
}

/** The ruleset part of a Forever market key ("US:pvp:Horde" -> "pvp"), or null. */
function foreverMarketPart(market: string): string | null {
  const parts = market.split(":");
  return parts.length === 3 ? parts[1] : null;
}

/** The game of a folder that has characters, or null when it is not ours to show (a beta, another game). */
function gameOf(gameFolder: string, folder: GameFolder | undefined): ServerInfo["game"] | null {
  if (isTestFolder(gameFolder, folder?.product ?? null)) return null;
  if (folder) {
    if (folder.game === "tbc" || folder.game === "era") return folder.game;
    return folder.game === "other" ? null : "forever";
  }
  // A folder no longer on disk: its name tells (an old database keeps its data).
  // (A _classic_era_ folder not on disk stays hidden: an older app version read WoW Classic files too.)
  if (/forever/i.test(gameFolder)) return "forever";
  return /^_anniversary_$/i.test(gameFolder) ? "tbc" : null;
}

/**
 * A TBC or Classic Era market key ("US:tbc:Dreamscythe:Horde", "US:era:Doomhowl:Horde") is of this realm
 * (names compared without spaces or case).
 */
function marketOfRealm(market: string, realm: string): boolean {
  const parts = market.split(":");
  const plain = (s: string): string => s.replace(/[\s'-]/g, "").toLowerCase();
  return parts.length === 4 && hasRealms(parts[1]) && plain(parts[2]) === plain(realm);
}

/** Called once per connection (openDatabase): the two functions, with every server picked. */
export function registerScope(db: Database): void {
  states.set(db, { server: ALL_SERVERS, characters: null, markets: null });
  const state = (): ScopeState => states.get(db) ?? { server: ALL_SERVERS, characters: null, markets: null };
  db.function("in_scope", { deterministic: false }, (key: unknown) => {
    if (typeof key === "string" && state().forgotten?.has(key)) return 0; // removed in Settings
    const set = state().characters;
    if (!set || typeof key !== "string" || !key.startsWith("Player-")) return 1;
    return set.has(key) ? 1 : 0;
  });
  db.function("in_market_scope", { deterministic: false }, (market: unknown) => {
    const set = state().markets;
    if (!set || typeof market !== "string") return 1;
    return set.has(market) ? 1 : 0;
  });
}

/**
 * The servers with data: each WoW: Forever or TBC folder, the newest first, and right after a
 * TBC folder one entry per realm ("_anniversary_|Dreamscythe"). `folders` are the game folders of the
 * install: a folder of another game (a beta or PTR folder too) is left out; a folder no longer on
 * disk counts only when its name says Forever or _anniversary_ and it is no beta or PTR folder (an old
 * database keeps its data).
 */
export function listServers(db: Database, folders: GameFolder[] = [], hidden: readonly string[] = []): ServerInfo[] {
  const byFolder = new Map(folders.map((f) => [f.folder, f]));
  const removed = new Set(hidden.map((f) => f.toLowerCase()));
  const forgotten = forgottenOf(db);
  const rows = db.prepare(
    `SELECT key, name, class, faction, realm, ruleset, game_folder AS gameFolder, last_seen AS lastSeen
     FROM characters WHERE game_folder IS NOT NULL ORDER BY name COLLATE NOCASE`,
  ).all() as Array<{ key: string; name: string; class: string | null; faction: string | null; realm: string | null; ruleset: string | null; gameFolder: string; lastSeen: number | null }>;
  const servers = new Map<string, ServerInfo>();
  // TBC or Classic Era folder -> realm -> entry; WoW: Forever folder -> kind of realm -> entry.
  const realmEntries = new Map<string, Map<string, ServerInfo>>();
  const add = (s: ServerInfo, r: (typeof rows)[number], realmName: string | null): void => {
    s.characters.push({ key: r.key, name: r.name, class: r.class, faction: r.faction, realm: realmName });
    if (realmName && !s.realms.includes(realmName)) s.realms.push(realmName);
    if (r.lastSeen !== null && (s.lastSeen === null || r.lastSeen > s.lastSeen)) s.lastSeen = r.lastSeen;
  };
  for (const r of rows) {
    if (removed.has(r.gameFolder.toLowerCase())) continue; // a folder removed in Settings
    if (forgotten.has(r.key)) continue; // a character removed in Settings
    const game = gameOf(r.gameFolder, byFolder.get(r.gameFolder));
    if (!game) continue;
    // A Forever realm has an inner name ("CAMWOWUS2Realm7PvE"): the player knows its kind ("PvE").
    const rules = game === "forever" ? foreverRules(r.realm, r.ruleset) : null;
    const realmName = rules ? rulesLabel(rules) : r.realm;
    let s = servers.get(r.gameFolder);
    if (!s) {
      s = { key: r.gameFolder, gameFolder: r.gameFolder, game, realm: null, rules: null, realms: [], characters: [], lastSeen: null };
      servers.set(r.gameFolder, s);
    }
    add(s, r, realmName);
    const sub = rules ?? (hasRealms(game) ? r.realm : null);
    if (sub) {
      const byRealm = realmEntries.get(r.gameFolder) ?? new Map<string, ServerInfo>();
      realmEntries.set(r.gameFolder, byRealm);
      let one = byRealm.get(sub);
      if (!one) {
        one = rules
          ? { key: `${r.gameFolder}|${RULES_PREFIX}${rules}`, gameFolder: r.gameFolder, game, realm: null, rules, realms: [], characters: [], lastSeen: null }
          : { key: `${r.gameFolder}|${sub}`, gameFolder: r.gameFolder, game, realm: sub, rules: null, realms: [], characters: [], lastSeen: null };
        byRealm.set(sub, one);
      }
      add(one, r, realmName);
    }
  }
  const out: ServerInfo[] = [];
  for (const s of [...servers.values()].sort((a, b) => (b.lastSeen ?? 0) - (a.lastSeen ?? 0))) {
    out.push(s);
    const realms = [...(realmEntries.get(s.gameFolder)?.values() ?? [])];
    const order = (e: ServerInfo): number => (e.rules ? RULES_ORDER.indexOf(e.rules as ForeverRules) : 0);
    out.push(...realms.sort((a, b) => order(a) - order(b) || (a.realm ?? "").localeCompare(b.realm ?? "")));
  }
  return out;
}

/**
 * The server the screens show: the one picked when it still has data (a beta folder picked before
 * 26/10/2026 never has); else the Forever folder. With no Forever data at all: "*" when there is
 * nothing else either, or "-" (show nothing) when only other games' (or the beta's) characters exist.
 */
export function resolveServer(db: Database, picked: string, folders: GameFolder[] = [], hidden: readonly string[] = []): string {
  const servers = listServers(db, folders, hidden);
  if (servers.length === 0) {
    const any = (db.prepare("SELECT COUNT(*) AS n FROM characters WHERE game_folder IS NOT NULL").get() as { n: number }).n;
    return any > 0 ? NO_SERVER : ALL_SERVERS;
  }
  if (picked && servers.some((s) => s.key === picked)) return picked;
  return servers[0].key; // a whole folder (realm entries come after their folder)
}

/** Applies a server to every query of this connection. Returns the server applied. */
export function applyScope(db: Database, picked: string, folders: GameFolder[] = [], hidden: readonly string[] = []): string {
  const server = resolveServer(db, picked, folders, hidden);
  const forgotten = states.get(db)?.forgotten;
  if (server === ALL_SERVERS) {
    states.set(db, { server, characters: null, markets: null, forgotten });
    return server;
  }
  const { folder, realm, rules } = splitServerKey(server);
  // TBC or Classic Era with one realm picked: only that realm's characters, and its auction house.
  // WoW: Forever with one kind of realm picked (PvE, PvP...): only the characters of that kind.
  const rows = (db.prepare(
    "SELECT key, realm, ruleset FROM characters WHERE game_folder = ? AND (? IS NULL OR realm = ?)",
  ).all(folder, realm, realm) as Array<{ key: string; realm: string | null; ruleset: string | null }>)
    .filter((r) => !rules || foreverRules(r.realm, r.ruleset) === rules);
  const characters = new Set(rows.map((r) => r.key));
  // Forever: the auction houses of that kind (RP-PvP shares the PvP one): the addon's ruleset of its
  // characters (the middle of a Forever market key), else the kind's.
  const rulesets = new Set(rows.map((r) => r.ruleset).filter((m): m is string => !!m));
  if (rules && rulesets.size === 0) rulesets.add(foreverMarketRuleset(rules as ForeverRules));
  // The auction houses read from that game folder, and those your characters' own events name.
  const markets = new Set((db.prepare("SELECT market FROM market_sources WHERE game_folder = ?").all(folder) as Array<{ market: string }>)
    .map((r) => r.market)
    .filter((m) => (!realm || marketOfRealm(m, realm)) && (!rules || rulesets.has(foreverMarketPart(m) ?? ""))));
  const eventMarket = db.prepare("SELECT DISTINCT market_key AS m FROM events WHERE market_key IS NOT NULL AND character_key = ?");
  for (const key of characters) {
    for (const r of eventMarket.all(key) as Array<{ m: string }>) markets.add(r.m);
  }
  states.set(db, { server, characters, markets, forgotten });
  return server;
}

/** The server applied now ("*" = every server, "-" = none). */
export function currentScope(db: Database): string {
  return states.get(db)?.server ?? ALL_SERVERS;
}
