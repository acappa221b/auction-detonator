import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { Logger } from "../src/main/logger";
import { DEFAULT_SETTINGS } from "../src/main/settings";
import { setupStatus } from "../src/main/setup";
import { SyncService } from "../src/main/sync";
import { SavedVariablesWatcher } from "../src/main/watcher";
import type { SavedVariablesFile, Settings } from "../src/common/api";

const CRLF = "\r\n";
let dir: string;
let db: Database;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-setup-"));
  db = openDatabase(":memory:");
  migrate(db);
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

/** A WoW install with one game folder (WoW: Forever or TBC). */
function install(product: "wow_forever" | "wow_classic_beta" | "wow_anniversary", version: string, folder: string): string {
  const root = join(dir, "World of Warcraft");
  mkdirSync(join(root, folder), { recursive: true });
  writeFileSync(join(root, ".build.info"), [
    "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Version!STRING:0|Product!STRING:0",
    `us|1|aa|bb|${version}|${product}`,
  ].join(CRLF));
  writeFileSync(join(root, folder, ".flavor.info"), ["Product Flavor!STRING:0", product, ""].join(CRLF));
  return root;
}

function addAddon(root: string, folder: string): void {
  const addon = join(root, folder, "Interface", "AddOns", "AuctionDetonator");
  mkdirSync(addon, { recursive: true });
  writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001");
}

const FILE = `
AUCTIONDETONATOR_DB = {
["markets"] = { ["US:normal:Horde"] = { ["items"] = { [2589] = { ["m"] = 120, ["t"] = 1760000000, ["q"] = 5 } } } },
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["Player-4618-00D80954"] = { ["name"] = "Bubbledude", ["class"] = "WARRIOR", ["realm"] = "Forever PvE", ["ruleset"] = "normal", ["faction"] = "Horde" } },
}
`;

describe("first run (a player who opens the app with the game still open)", () => {
  it("says what is missing, one step at a time", () => {
    expect(setupStatus(db, "").step).toBe("noWow");
    // TBC counts too (28/10/2026): with no addon there, the next step is installing it.
    const tbc = install("wow_anniversary", "2.5.6.70577", "_anniversary_");
    expect(setupStatus(db, tbc).step).toBe("noAddon");
    rmSync(tbc, { recursive: true, force: true });
    // The Forever Beta server was deleted (26/10/2026): its folder is another game now.
    const beta = install("wow_classic_beta", "1.60.1.70425", "_classic_beta_");
    addAddon(beta, "_classic_beta_");
    expect(setupStatus(db, beta)).toMatchObject({ step: "noForever", otherGames: 1 });
    rmSync(beta, { recursive: true, force: true });

    const root = install("wow_forever", "1.60.2.71000", "_forever_");
    const noAddon = setupStatus(db, root);
    expect(noAddon.step).toBe("noAddon");
    expect(noAddon.forever[0]).toMatchObject({ folder: "_forever_", version: "1.60.2.71000", addonInstalled: false });

    addAddon(root, "_forever_");
    // The game created the account folder, but writes the addon's file only on /reload or logout.
    mkdirSync(join(root, "_forever_", "WTF", "Account", "JAMIL", "SavedVariables"), { recursive: true });
    const noFile = setupStatus(db, root);
    expect(noFile.step).toBe("noFile");
    expect(noFile.forever[0].accounts).toBe(1);
  });

  it("finds the first file a few seconds after the /reload and reads it", async () => {
    const root = install("wow_forever", "1.60.2.71000", "_forever_");
    addAddon(root, "_forever_");
    const sv = join(root, "_forever_", "WTF", "Account", "JAMIL", "SavedVariables");
    mkdirSync(sv, { recursive: true });
    const settings: Settings = { ...DEFAULT_SETTINGS, wowRoot: root };
    let changed = 0;
    const sync = new SyncService({
      db, logger: new Logger({ dir: join(dir, "logs") }), settings: () => settings,
      cloudConfig: { apiKey: "", projectId: "", storageBucket: "", databaseId: "" }, cloud: null,
      onData: () => changed++,
    });
    // The real service polls every 5 s while waiting; here the watcher is driven by hand.
    const seen: SavedVariablesFile[] = [];
    const watcher = new SavedVariablesWatcher(root, (f) => seen.push(f), { debounceMs: 1, waitingPollMs: 10, pollMs: 60_000 });
    watcher.start();
    await new Promise((r) => setTimeout(r, 30));
    expect(seen).toHaveLength(0);

    writeFileSync(join(sv, "AuctionDetonator.lua"), FILE); // the player typed /reload
    expect(setupStatus(db, root).step).toBe("notRead");
    for (let i = 0; i < 50 && seen.length === 0; i++) await new Promise((r) => setTimeout(r, 10));
    watcher.stop();
    expect(seen).toHaveLength(1);

    await sync.syncFile(seen[0]);
    const ready = setupStatus(db, root);
    expect(ready.step).toBe("ready");
    expect(ready.characters).toBe(1);
    expect(changed).toBe(1); // the window is told to load again
  });
});
