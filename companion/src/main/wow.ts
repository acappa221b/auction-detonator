/**
 * Finds the WoW install and the addon's SavedVariables files. Only reads folders and files: it
 * never looks at, opens or touches the game process (Blizzard's anti-cheat watches programs that do).
 *
 * Layout: <WoW>\<_game_>\WTF\Account\<ACCOUNT>\SavedVariables\AuctionDetonator.lua
 *
 * The addon is made for WoW: Forever only. The official install has the game folder _forever_
 * (D:\World of Warcraft\_forever_). Each game folder (_anniversary_, _classic_era_, _forever_...) says its
 * product in ".flavor.info", and the install's ".build.info" gives each product's version: WoW:
 * Forever is version 1.60 or newer (Classic Era is 1.15); the folder name _forever_ alone is enough.
 * The Forever Beta server was deleted (26/10/2026): a beta or PTR folder (_classic_beta_, _ptr_, or
 * a product that says beta/ptr) is another game now. Files of another game are listed as such and
 * never read.
 *
 * Linux: the game runs in a Wine prefix (Lutris, Bottles, Steam/Proton, plain Wine), so the install
 * is <prefix>/drive_c/Program Files (x86)/World of Warcraft. Linux folder names are case-sensitive:
 * the known names (WTF, Account, SavedVariables, Interface, AddOns) are found in any case.
 */
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, normalize, parse, resolve, sep, win32 } from "node:path";
import { ADDON_FILE, parseSavedVariables, summarizeAddon } from "@apedo/shared";
import { hasRealms, type AddonPlace, type GameFolder, type GameKind, type InspectResult, type SavedVariablesFile } from "../common/api";

/** Usual install folders, on every drive, tried when the user has not picked one. */
const USUAL_PLACES = [
  "World of Warcraft",
  "Games\\World of Warcraft",
  "Program Files (x86)\\World of Warcraft",
  "Program Files\\World of Warcraft",
  "Blizzard\\World of Warcraft",
  "Battle.net\\World of Warcraft",
  "Program Files (x86)\\Battle.net\\World of Warcraft",
];

export function commonRoots(drives: string[] = "CDEFGHIJKLMNOPQRSTUVWXYZ".split("")): string[] {
  return drives.flatMap((d) => USUAL_PLACES.map((place) => `${d}:\\${place}`));
}

/** Kept for older callers and tests. */
export const COMMON_ROOTS = commonRoots(["C", "D", "E"]);

function dirs(path: string): string[] {
  try {
    return readdirSync(path, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name);
  } catch {
    return [];
  }
}

/** The folders in `path`, also those reached by a link (Steam's folders often are). */
function linkedDirs(path: string): string[] {
  try {
    return readdirSync(path).filter((name) => {
      try {
        return statSync(join(path, name)).isDirectory();
      } catch {
        return false;
      }
    });
  } catch {
    return [];
  }
}

/** Where WoW is inside a Wine prefix. */
const PREFIX_PLACES = [
  ["drive_c", "Program Files (x86)", "World of Warcraft"],
  ["drive_c", "Program Files", "World of Warcraft"],
  ["drive_c", "Games", "World of Warcraft"],
  ["drive_c", "World of Warcraft"],
];

/**
 * The usual Wine prefixes under the home folder, with "*" for "every folder here": Lutris
 * (~/Games/battlenet...), plain Wine, winetricks, Bottles (Flatpak and not), Steam/Proton.
 */
const LINUX_PREFIXES = [
  ["Games", "*"],
  [".wine"],
  [".local", "share", "wineprefixes", "*"],
  [".var", "app", "com.usebottles.bottles", "data", "bottles", "bottles", "*"],
  [".local", "share", "bottles", "bottles", "*"],
  [".steam", "steam", "steamapps", "compatdata", "*", "pfx"],
  [".local", "share", "Steam", "steamapps", "compatdata", "*", "pfx"],
  [".var", "app", "com.valvesoftware.Steam", ".local", "share", "Steam", "steamapps", "compatdata", "*", "pfx"],
];

function expand(base: string, parts: string[]): string[] {
  if (parts.length === 0) return [base];
  const [first, ...rest] = parts;
  const next = first === "*" ? linkedDirs(base).map((name) => join(base, name)) : [join(base, first)];
  return next.flatMap((path) => expand(path, rest));
}

/** The usual WoW install folders on Linux, under the home folder (only folders that exist are listed). */
export function linuxRoots(home: string = homedir()): string[] {
  if (!home) return [];
  const prefixes = LINUX_PREFIXES.flatMap((parts) => expand(home, parts));
  const roots = prefixes.flatMap((prefix) => PREFIX_PLACES.map((place) => join(prefix, ...place)));
  return [...new Set(roots)].filter((root) => existsSync(root));
}

/** The usual install folders of this system. */
export function defaultRoots(platform: NodeJS.Platform = process.platform): string[] {
  return platform === "linux" ? linuxRoots() : commonRoots();
}

/**
 * `parent`/`name`, with the name as it is on the disk: Linux tells "AddOns" from "Addons", Wine
 * and the player may write either. The name as given when nothing matches.
 */
export function childPath(parent: string, name: string): string {
  const exact = join(parent, name);
  if (existsSync(exact)) return exact;
  try {
    const lower = name.toLowerCase();
    const found = readdirSync(parent).find((entry) => entry.toLowerCase() === lower);
    if (found) return join(parent, found);
  } catch {
    // No such folder.
  }
  return exact;
}

/** `root`/a/b/c, each name found in any case (see childPath). */
export function findPath(root: string, ...names: string[]): string {
  return names.reduce((path, name) => childPath(path, name), root);
}

/** Windows (and macOS) do not tell upper from lower case in file names; Linux does. */
const FOLD_CASE = process.platform === "win32" || process.platform === "darwin";

function sameCase(path: string): string {
  return FOLD_CASE ? path.toLowerCase() : path;
}

export function isGameFolderName(name: string): boolean {
  return /^_[a-z0-9_]+_$/i.test(name);
}

function hasGameFolders(path: string): boolean {
  return dirs(path).some(isGameFolderName);
}

/**
 * The WoW install folder from any folder the user picked inside it: the install itself, a game
 * folder (D:\World of Warcraft\_forever_), its AddOns or WTF folder, an account folder...
 * Returns "" when the path is not inside a WoW install.
 */
export function resolveWowRoot(path: string): string {
  if (!path || typeof path !== "string") return "";
  const picked = normalize(resolve(path.trim()));
  let current = picked;
  for (let i = 0; i < 10; i++) {
    if (hasGameFolders(current)) return current.replace(/[\\/]+$/, "") || current;
    const parent = dirname(current);
    if (parent === current || parse(current).root === current) break;
    current = parent;
  }
  // Linux: the player may pick the Wine prefix itself (~/Games/battlenet).
  if (process.platform === "linux") {
    for (const place of PREFIX_PLACES) {
      const root = findPath(picked, ...place);
      if (hasGameFolders(root)) return root;
    }
  }
  return "";
}

/**
 * Windows' own reg.exe by its full path: a bare "reg" could run a reg.exe or reg.bat from the
 * current folder or the PATH.
 */
export function regExe(systemRoot: string | undefined = process.env.SystemRoot ?? process.env.windir): string {
  const root = systemRoot && /^[A-Za-z]:\\/.test(systemRoot) ? systemRoot : "C:\\Windows";
  return win32.join(root, "System32", "reg.exe");
}

/** The install folder the Battle.net launcher wrote in the Windows registry, or "". */
export function registryWowRoot(run: typeof execFileSync = execFileSync): string {
  if (process.platform !== "win32" && run === execFileSync) return "";
  const keys = [
    "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\World of Warcraft",
    "HKLM\\SOFTWARE\\Blizzard Entertainment\\World of Warcraft",
  ];
  for (const key of keys) {
    try {
      const out = String(run(regExe(), ["query", key, "/v", "InstallPath"], { encoding: "utf8", timeout: 3000, windowsHide: true }));
      const match = /InstallPath\s+REG_\w+\s+(.+)/i.exec(out);
      const root = match ? resolveWowRoot(match[1].trim()) : "";
      if (root) return root;
    } catch {
      // No such key.
    }
  }
  return "";
}

/**
 * The WoW install: the registry first, then the usual folders (every drive; Wine prefixes on Linux).
 * An install with a WoW: Forever folder (_forever_) wins over one with other games only (an old
 * install on C: with _classic_beta_ and the new one on D:). Or "".
 */
export function guessWowRoot(candidates: string[] = defaultRoots(), registry: () => string = registryWowRoot): string {
  const fromRegistry = registry();
  if (fromRegistry && hasForever(fromRegistry)) return fromRegistry;
  let first = fromRegistry;
  for (const root of candidates) {
    if (!hasGameFolders(root)) continue;
    if (hasForever(root)) return root;
    if (!first) first = root;
  }
  return first;
}

function hasForever(root: string): boolean {
  return gameFolders(root).some((g) => g.game === "forever" || hasRealms(g.game));
}

function readText(path: string): string | null {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

/** Product -> version, from the install's .build.info ("Branch!STRING:0|...|Version!STRING:0|Product!STRING:0"). */
export function readBuildInfo(text: string | null): Map<string, string> {
  const out = new Map<string, string>();
  const lines = (text ?? "").split(/\r?\n/).filter((l) => l.trim() !== "");
  if (lines.length < 2) return out;
  const header = lines[0].split("|").map((h) => h.split("!")[0].trim().toLowerCase());
  const version = header.indexOf("version");
  const product = header.indexOf("product");
  if (version < 0 || product < 0) return out;
  for (const line of lines.slice(1)) {
    const cells = line.split("|");
    if (cells[product] && cells[version]) out.set(cells[product].trim(), cells[version].trim());
  }
  return out;
}

/** The product of a game folder, from its .flavor.info (the last line that is not a header). */
export function readFlavorInfo(text: string | null): string | null {
  const lines = (text ?? "").split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.includes("!"));
  return lines.length > 0 ? lines[lines.length - 1] : null;
}

/** A beta or PTR game folder (its name or product says so): the Forever Beta is gone (26/10/2026). */
export function isTestFolder(folder: string, product: string | null = null): boolean {
  return /beta|ptr/i.test(`${folder} ${product ?? ""}`);
}

/**
 * WoW: Forever is the folder _forever_, or version 1.60 or newer of the 1.x line. TBC is the folder
 * _anniversary_, or the product "wow_anniversary", version 2.x (28/10/2026). Classic Era (with its
 * Hardcore and Season of Discovery realms) is the folder _classic_era_, or the product
 * "wow_classic_era", version 1.x under 1.60 (29/10/2026). Any other known version is another game, and
 * so is a beta or PTR folder (whatever its version).
 */
export function gameKind(version: string | null, folder: string, product: string | null = null): GameKind {
  if (isTestFolder(folder, product)) return "other";
  if (/forever/i.test(`${folder} ${product ?? ""}`)) return "forever";
  if (/^_anniversary_$/i.test(folder) || product === "wow_anniversary") {
    // TBC Anniversary is 2.x; another Anniversary game (a new Classic one) is not ours yet.
    return !version || /^2\./.test(version) ? "tbc" : "other";
  }
  if (/^_classic_era_$/i.test(folder) || product === "wow_classic_era") {
    const era = version ? /^1\.(\d+)\./.exec(version) : null;
    return !version || (era !== null && Number(era[1]) < 60) ? "era" : "other";
  }
  const match = version ? /^(\d+)\.(\d+)\./.exec(version) : null;
  if (!match) return "unknown";
  return Number(match[1]) === 1 && Number(match[2]) >= 60 ? "forever" : "other";
}

/** Every game folder of the install, with its game, version and addon state. */
export function gameFolders(wowRoot: string, hidden: readonly string[] = []): GameFolder[] {
  if (!wowRoot || !existsSync(wowRoot)) return [];
  const versions = readBuildInfo(readText(join(wowRoot, ".build.info")));
  const skip = new Set(hidden.map((f) => f.toLowerCase()));
  return dirs(wowRoot).filter((folder) => isGameFolderName(folder) && !skip.has(folder.toLowerCase())).map((folder) => {
    const product = readFlavorInfo(readText(join(wowRoot, folder, ".flavor.info")));
    const version = product ? versions.get(product) ?? null : null;
    const accountsDir = findPath(wowRoot, folder, "WTF", "Account");
    const accounts = dirs(accountsDir);
    const files = accounts.filter((a) => existsSync(findPath(accountsDir, a, "SavedVariables", ADDON_FILE))).length;
    return {
      folder,
      product,
      version,
      game: gameKind(version, folder, product),
      addonInstalled: existsSync(findPath(wowRoot, folder, "Interface", "AddOns", "AuctionDetonator", "AuctionDetonator.toc")),
      files,
    };
  });
}

/**
 * Every game folder of this PC the addon works in (WoW: Forever, TBC Anniversary, Classic Era), on every
 * WoW install it can find: the one in Settings first, then the one in the registry, then the usual
 * folders of every drive (Wine prefixes on Linux). A folder removed in Settings is listed as hidden
 * (only in the install of Settings, where the list of removed folders belongs). A beta or PTR folder,
 * and any other game, never shows.
 */
export function addonPlaces(primary: string, hidden: readonly string[] = [], candidates: string[] = defaultRoots(),
  registry: () => string = registryWowRoot): AddonPlace[] {
  const main = resolveWowRoot(primary);
  const roots: string[] = [];
  const seen = new Set<string>();
  for (const root of [main, registry(), ...candidates.filter((c) => hasGameFolders(c))]) {
    if (!root) continue;
    const key = sameCase(normalize(root)).replace(/[\\/]+$/, "");
    if (seen.has(key)) continue;
    seen.add(key);
    roots.push(root);
  }
  const removed = new Set(hidden.map((f) => f.toLowerCase()));
  const places: AddonPlace[] = [];
  for (const root of roots) {
    for (const g of gameFolders(root)) {
      const game = g.game === "forever" || g.game === "tbc" || g.game === "era" ? g.game
        : g.game === "unknown" && g.addonInstalled ? "forever" : null; // an unknown folder that holds the addon
      if (!game) continue;
      places.push({
        path: findPath(root, g.folder), root, folder: g.folder, game, version: g.version,
        hidden: root === main && removed.has(g.folder.toLowerCase()), addonInstalled: g.addonInstalled,
      });
    }
  }
  return places;
}

/**
 * The addon's files under the WoW folder, newest first: WoW: Forever folders (and folders whose
 * game is unknown). `includeOtherGames` lists the others too (Diagnostics), marked as such.
 */
export function findSavedVariables(wowRoot: string, includeOtherGames = false, hidden: readonly string[] = []): SavedVariablesFile[] {
  const found: SavedVariablesFile[] = [];
  const root = resolveWowRoot(wowRoot);
  if (!root) return found;
  for (const game of gameFolders(root, hidden)) {
    if (game.game === "other" && !includeOtherGames) continue;
    const accounts = findPath(root, game.folder, "WTF", "Account");
    for (const account of dirs(accounts)) {
      const path = findPath(accounts, account, "SavedVariables", ADDON_FILE);
      try {
        const stat = statSync(path);
        if (stat.isFile()) {
          found.push({ flavor: game.folder, account, path, size: stat.size, modifiedAt: stat.mtimeMs, game: game.game });
        }
      } catch {
        // No file for this account.
      }
    }
  }
  return found.sort((a, b) => b.modifiedAt - a.modifiedAt);
}

/** True when `path` is exactly one of the addon files under the WoW folder (nothing else is read). */
export function isAllowedFile(wowRoot: string, path: string): boolean {
  if (!wowRoot || typeof path !== "string") return false;
  const full = normalize(resolve(path));
  const root = resolveWowRoot(wowRoot);
  if (!root || !sameCase(full).startsWith(sameCase(normalize(root) + sep))) return false;
  return findSavedVariables(root, true).some((file) => sameCase(normalize(resolve(file.path))) === sameCase(full));
}

/** Reads and summarizes one addon file. Never throws: errors come back in the result. */
export function inspectFile(path: string, now: () => number = () => performance.now()): InspectResult {
  const started = now();
  try {
    const text = readFileSync(path, "utf8");
    const summary = summarizeAddon(parseSavedVariables(text));
    return { ok: true, path, tookMs: Math.round(now() - started), summary };
  } catch (error) {
    return { ok: false, path, tookMs: Math.round(now() - started), error: (error as Error).message };
  }
}
