/**
 * The app's names. Since 0.7.4 everything says "Auction Detonator Companion": the window, the
 * program file, the install folder of a new install, the data folder and the installer files.
 * Kept: the app id (an update must find the installed app, or Windows would install a second one).
 * The data folder of 0.7.3 and older moves to the new name once, at start (userDataFolder).
 */
import { existsSync, renameSync } from "node:fs";
import { join } from "node:path";

/** The name on screen: window, tray, notifications, sign-in page, shortcuts. */
export const APP_NAME = "Auction Detonator Companion";

/** The data folder (database, settings, sign-in, logs, downloaded updates). */
export const DATA_FOLDER = APP_NAME;

/** The data folder of version 0.7.3 and older: moved to DATA_FOLDER once. */
export const OLD_DATA_FOLDER = "AuctionaTorpedo Companion";

/** The database file: the folder that has it is the one in use. */
export const DATABASE_FILE = "companion.sqlite";

/** The installer's appId and the Windows AppUserModelId. Never change it. */
export const APP_ID = "com.auctionatorpedo.companion";

export interface FolderFs {
  existsSync(path: string): boolean;
  renameSync(from: string, to: string): void;
}

/**
 * Where the app keeps its data. The first start after the update moves the old folder to the new
 * name. When it cannot (a file in use, or a new folder already there without a database), the app
 * keeps using the old folder, so nothing is ever lost. A --user-data-dir switch (the UI harness,
 * tests) wins: then null, and Electron uses that folder.
 */
export function userDataFolder(appData: string, userDataSwitch: boolean, fs: FolderFs = { existsSync, renameSync }): string | null {
  if (userDataSwitch) return null;
  const folder = join(appData, DATA_FOLDER);
  const old = join(appData, OLD_DATA_FOLDER);
  if (!fs.existsSync(old)) return folder;
  if (!fs.existsSync(folder)) {
    try {
      fs.renameSync(old, folder);
      return folder;
    } catch {
      return old;
    }
  }
  const hasData = (dir: string): boolean => fs.existsSync(join(dir, DATABASE_FILE));
  return !hasData(folder) && hasData(old) ? old : folder;
}
