/**
 * Shared or 100% local (owner's decision, 04/11/2026). The addon asks each WoW account at its first
 * scan, and the player changes it any time in the addon's options. The app reads the answer from
 * every addon file (table data_modes, written by ingest.ts):
 * - one account "local": the whole app stays off the cloud. No sign-in, no license, no community
 *   prices, no cloud copy, no help form: it only reads the scans of this PC (license.ts "local").
 *   The updates of the app and the addon come only from the Cloudflare copy, never from Firebase;
 * - else one account "shared": the app works with the cloud (sign-in, community prices every hour,
 *   the phone);
 * - no answer yet ("unset", or no addon file): local too, until the player answers in the game.
 * A removed game folder (hiddenFolders) does not count.
 */
import type { DataMode } from "@apedo/shared";
import type { DataModeView } from "../common/api";
import type { Database } from "./db/database";

interface Row { account: string; gameFolder: string; mode: DataMode; updatedAt: number }

function rows(db: Database, hiddenFolders: readonly string[]): Row[] {
  const hidden = new Set(hiddenFolders.map((f) => f.toLowerCase()));
  return (db.prepare(
    "SELECT account, game_folder AS gameFolder, mode, updated_at AS updatedAt FROM data_modes ORDER BY account, game_folder",
  ).all() as unknown as Row[]).filter((r) => !hidden.has(r.gameFolder.toLowerCase()));
}

/** The mode of the whole app (see the header). */
export function appDataMode(db: Database, hiddenFolders: readonly string[] = []): DataMode {
  const modes = rows(db, hiddenFolders).map((r) => r.mode);
  if (modes.includes("local")) return "local";
  if (modes.includes("shared")) return "shared";
  return "unset";
}

/** The cloud may be used: some account chose to share and none chose 100% local. */
export function cloudWanted(mode: DataMode): boolean {
  return mode === "shared";
}

/** What the Settings screen shows: the app's mode and each account's answer. */
export function dataModeView(db: Database, hiddenFolders: readonly string[] = []): DataModeView {
  return {
    mode: appDataMode(db, hiddenFolders),
    accounts: rows(db, hiddenFolders).map((r) => ({ account: r.account, gameFolder: r.gameFolder, mode: r.mode, updatedAt: r.updatedAt })),
  };
}
