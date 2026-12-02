import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { APP_ID, APP_NAME, DATA_FOLDER, OLD_DATA_FOLDER, userDataFolder, type FolderFs } from "../src/main/identity";

const root = join(__dirname, "..");
const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8")) as { productName: string };
const builder = readFileSync(join(root, "electron-builder.yml"), "utf8").replace(/\r\n/g, "\n");

/** A fake disk: the paths that exist, and what was moved. */
function disk(paths: string[], failRename = false): FolderFs & { moved: Array<[string, string]> } {
  const there = new Set(paths);
  const moved: Array<[string, string]> = [];
  return {
    moved,
    existsSync: (p) => there.has(p),
    renameSync: (from, to) => {
      if (failRename) throw new Error("EBUSY");
      moved.push([from, to]);
      there.delete(from);
      there.add(to);
    },
  };
}

describe("the app's names", () => {
  const appData = "/home/x/.config";
  const now = join(appData, DATA_FOLDER);
  const old = join(appData, OLD_DATA_FOLDER);

  it("shows the new name everywhere", () => {
    expect(APP_NAME).toBe("Auction Detonator Companion");
    expect(DATA_FOLDER).toBe(APP_NAME);
    expect(pkg.productName).toBe(APP_NAME);
    expect(builder).toMatch(/^productName: Auction Detonator Companion$/m);
    expect(builder).toContain("artifactName: AuctionDetonator-Companion-Setup-${version}.${ext}");
    expect(builder).toContain("artifactName: AuctionDetonator-Companion-${version}.${ext}");
    expect(builder).toMatch(/^ {2}shortcutName: Auction Detonator Companion$/m);
    expect(builder).toContain("  uninstallDisplayName: Auction Detonator Companion ${version}\n");
    expect(builder).toMatch(/^ {6}Name: Auction Detonator Companion$/m);
  });

  it("keeps the app id, so an update finds the installed app", () => {
    expect(APP_ID).toBe("com.auctionatorpedo.companion");
    expect(builder).toMatch(new RegExp(`^appId: ${APP_ID.replace(/\./g, "\\.")}$`, "m"));
  });

  it("a new install uses the new folder", () => {
    const fs = disk([]);
    expect(userDataFolder(appData, false, fs)).toBe(now);
    expect(fs.moved).toEqual([]);
  });

  it("moves the old data folder to the new name once", () => {
    const fs = disk([old, join(old, "companion.sqlite")]);
    expect(userDataFolder(appData, false, fs)).toBe(now);
    expect(fs.moved).toEqual([[old, now]]);
    expect(userDataFolder(appData, false, fs)).toBe(now);
  });

  it("keeps the old folder when it cannot move it, or when the new one has no database", () => {
    expect(userDataFolder(appData, false, disk([old], true))).toBe(old);
    expect(userDataFolder(appData, false, disk([old, join(old, "companion.sqlite"), now]))).toBe(old);
    expect(userDataFolder(appData, false, disk([old, now, join(now, "companion.sqlite")]))).toBe(now);
  });

  it("lets --user-data-dir win (the UI harness never touches the real folder)", () => {
    expect(userDataFolder(appData, true, disk([old]))).toBeNull();
  });
});
