/**
 * "Is everything ready?" for the first run (onboarding, Dashboard): the WoW folder, a WoW: Forever
 * game folder, the addon installed there, the addon's file (the game writes it only on /reload,
 * a character change or logout), and the file read into the database.
 *
 * A player who opens the app with the game running for the first time has no file yet: that is
 * the "noFile" step, and the app waits for it (the watcher looks every few seconds).
 */
import { existsSync, readdirSync } from "node:fs";
import type { GameFolder, SetupStatus } from "../common/api";
import type { Database } from "./db/database";
import { gameFolders, resolveWowRoot, findPath } from "./wow";

function accountsOf(root: string, folder: string): number {
  try {
    return readdirSync(findPath(root, folder, "WTF", "Account"), { withFileTypes: true })
      .filter((d) => d.isDirectory() && d.name !== "SavedVariables").length;
  } catch {
    return 0;
  }
}

export function setupStatus(db: Database, wowRoot: string, folders: (root: string) => GameFolder[] = gameFolders): SetupStatus {
  const root = wowRoot ? resolveWowRoot(wowRoot) : "";
  const all = root ? folders(root) : [];
  // A folder whose game is unknown (no .build.info) is tried too, like the watcher does.
  const forever = all.filter((g) => g.game !== "other").map((g) => ({
    folder: g.folder,
    version: g.version,
    addonInstalled: g.addonInstalled,
    accounts: accountsOf(root, g.folder),
    files: g.files,
  }));
  const files = forever.reduce((n, g) => n + g.files, 0);
  // Only characters of these folders: an old beta character (26/10/2026: no longer Forever) does not count.
  const folderNames = forever.map((g) => g.folder);
  const characters = (db.prepare(
    `SELECT COUNT(*) AS n FROM characters WHERE name <> key
     AND (game_folder IS NULL OR game_folder IN (SELECT value FROM json_each(?)))`,
  ).get(JSON.stringify(folderNames)) as { n: number }).n;
  const lastOk = db.prepare("SELECT MAX(read_at) AS at FROM ingest_files WHERE status = 'ok'").get() as { at: number | null };
  const lastError = db.prepare(
    "SELECT error FROM ingest_files WHERE status = 'error' AND read_at > COALESCE((SELECT MAX(read_at) FROM ingest_files WHERE status = 'ok'), 0) ORDER BY read_at DESC LIMIT 1",
  ).get() as { error: string | null } | undefined;

  let step: SetupStatus["step"];
  if (!root || !existsSync(root)) step = "noWow";
  else if (forever.length === 0) step = "noForever";
  else if (!forever.some((g) => g.addonInstalled) && files === 0) step = "noAddon";
  else if (files === 0) step = "noFile";
  else if (characters === 0) step = "notRead";
  else step = "ready";

  return {
    step,
    wowRoot: root,
    forever,
    otherGames: all.length - forever.length,
    files,
    characters,
    lastReadAt: lastOk?.at ?? null,
    lastError: lastError?.error ?? null,
  };
}
