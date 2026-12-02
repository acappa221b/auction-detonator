import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { CloudClient } from "../src/main/cloud/client";
import { BACKUP_EVERY_MS, backupName, CloudBackup } from "../src/main/cloud/backup";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { Logger } from "../src/main/logger";

let dir: string;
let db: Database;
let logger: Logger;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-backup-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
});
afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

/** Storage in memory, one Google account (uid "U1"). */
function fakeCloud() {
  const files = new Map<string, Uint8Array>();
  const cloud = {
    auth: { token: async () => ({ idToken: "t", uid: "U1" }), status: () => ({ provider: "google" }) },
    async upload(path: string, body: Uint8Array) { files.set(path, body); },
    async download(path: string) { return files.get(path) ?? null; },
  } as unknown as CloudClient;
  return { cloud, files };
}

describe("cloud copy of the addon files", () => {
  it("sends a changed file once, at most every 10 minutes, under a name without the account", async () => {
    const { cloud, files } = fakeCloud();
    let now = 1_000_000;
    let text = "AUCTIONDETONATOR_DB = {}";
    const backup = new CloudBackup(db, cloud, logger, () => now, async () => Buffer.from(text));
    const target = { path: "C:/WoW/_forever_/WTF/Account/JAMIL#1/SavedVariables/AuctionDetonator.lua", account: "JAMIL#1", gameFolder: "_forever_" };
    const name = backupName("_forever_", "JAMIL#1");
    expect(name).toMatch(/^_forever_--[0-9a-f]{16}\.lua\.gz$/);
    expect(name).not.toContain("JAMIL");

    backup.changed(target);
    expect(await backup.flush()).toBe(1);
    expect(gunzipSync(files.get(`private/U1/saved/${name}`)!).toString()).toBe(text);
    backup.changed(target);
    expect(await backup.flush()).toBe(0); // the same file: nothing

    text = "AUCTIONDETONATOR_DB = { x = 1 }";
    now += 60_000;
    backup.changed(target);
    expect(await backup.flush()).toBe(0); // changed, but too soon
    now += BACKUP_EVERY_MS;
    expect(await backup.flush()).toBe(1); // the next flush sends it
    expect((await backup.list()).map((f) => ({ gameFolder: f.gameFolder, account: f.account }))).toEqual([{ gameFolder: "_forever_", account: "JAMIL#1" }]);
  });

  it("a huge index (a zip bomb) is not unpacked: read as empty", async () => {
    const { cloud, files } = fakeCloud();
    const backup = new CloudBackup(db, cloud, logger, () => 1_000_000, async () => Buffer.from("AUCTIONDETONATOR_DB = {}"));
    backup.changed({ path: "C:/WoW/_forever_/WTF/Account/A/SavedVariables/AuctionDetonator.lua", account: "A", gameFolder: "_forever_" });
    expect(await backup.flush()).toBe(1);
    const key = [...files.keys()].find((k) => k.endsWith("index.json.gz"))!;
    const index = JSON.parse(gunzipSync(files.get(key)!).toString("utf8")) as Record<string, unknown>;
    expect(await backup.list()).toHaveLength(1);
    files.set(key, gzipSync(JSON.stringify({ ...index, pad: " ".repeat(2 * 1024 * 1024) })));
    expect(await backup.list()).toEqual([]);
  });

  it("a restore can pick its files and keep each one read", async () => {
    const { cloud } = fakeCloud();
    const first = new CloudBackup(db, cloud, logger, () => 1, async (path) => Buffer.from(`AUCTIONDETONATOR_DB = { p = "${path}" }`));
    first.changed({ path: "a", account: "A", gameFolder: "_forever_" });
    first.changed({ path: "b", account: "B", gameFolder: "_forever_" });
    expect(await first.flush()).toBe(2);
    const kept: string[] = [];
    const fresh = new CloudBackup(db, cloud, logger);
    expect(await fresh.restore(async () => true, {
      only: (entry) => entry.account === "B",
      keep: (entry, bytes) => kept.push(`${entry.account}:${bytes.toString()}`),
    })).toBe(1);
    expect(kept).toEqual(['B:AUCTIONDETONATOR_DB = { p = "b" }']);
    // A file the game could not read is not kept.
    kept.length = 0;
    expect(await fresh.restore(async () => false, { keep: (entry) => kept.push(entry.account) })).toBe(0);
    expect(kept).toEqual([]);
  });

  it("each PC sends its own file: one PC never writes over the copy of another", async () => {
    const { cloud, files } = fakeCloud();
    const home = new CloudBackup(db, cloud, logger, () => 1, async () => Buffer.from("AUCTIONDETONATOR_DB = { home = 1 }"), "aaaa1111");
    home.changed({ path: "h", account: "ACC", gameFolder: "_forever_" });
    expect(await home.flush()).toBe(1);
    const other = openDatabase(":memory:");
    migrate(other);
    const work = new CloudBackup(other, cloud, logger, () => 2, async () => Buffer.from("AUCTIONDETONATOR_DB = { work = 1 }"), "bbbb2222");
    work.changed({ path: "w", account: "ACC", gameFolder: "_forever_" });
    expect(await work.flush()).toBe(1);
    const list = await work.list();
    expect(list.map((f) => f.pc).sort()).toEqual(["aaaa1111", "bbbb2222"]);
    expect(new Set(list.map((f) => f.file)).size).toBe(2);
    const homeFile = list.find((f) => f.pc === "aaaa1111")!.file;
    expect(gunzipSync(files.get(`private/U1/saved/${homeFile}`)!).toString()).toBe("AUCTIONDETONATOR_DB = { home = 1 }");
    expect(homeFile).toMatch(/^_forever_--[0-9a-f]{16}--aaaa1111\.lua\.gz$/);
    other.close();
  });

  it("a new PC reads the copy back like the game's file", async () => {
    const { cloud } = fakeCloud();
    const first = new CloudBackup(db, cloud, logger, () => 1, async () => Buffer.from("AUCTIONDETONATOR_DB = { a = 1 }"));
    first.changed({ path: "x", account: "ACC", gameFolder: "_forever_" });
    await first.flush();

    const other = openDatabase(":memory:");
    migrate(other);
    const fresh = new CloudBackup(other, cloud, logger);
    const read: Array<{ path: string; account: string; gameFolder: string; text: string }> = [];
    expect(await fresh.restore(async (target, bytes) => {
      read.push({ ...target, text: bytes.toString() });
      return true;
    })).toBe(1);
    expect(read).toEqual([{ path: `cloud:${backupName("_forever_", "ACC")}`, account: "ACC", gameFolder: "_forever_", text: "AUCTIONDETONATOR_DB = { a = 1 }" }]);
    other.close();
  });
});
