// Shared or 100% local (src/main/datamode.ts): the addon's answer, read from its files, decides the
// whole app's mode; the 100% local mode never asks the server and never reads Firebase.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { readDataMode, type DataMode, type LicenseAnswer } from "@apedo/shared";
import { MemoryTokenStore, type CloudClient, type FetchFn } from "../src/main/cloud/client";
import { appDataMode, cloudWanted, dataModeView } from "../src/main/datamode";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { LicenseService } from "../src/main/license";
import { Logger } from "../src/main/logger";
import { AddonUpdater } from "../src/main/addon-updater";
import { Updater } from "../src/main/updater";

let dir: string;
let db: Database;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-mode-"));
  db = openDatabase(":memory:");
  migrate(db);
});
afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

const logger = (): Logger => new Logger({ dir: join(dir, "logs") });

function file(config: string): string {
  return `AUCTIONDETONATOR_CONFIG = { ${config} }\nAUCTIONDETONATOR_DB = {}\nAUCTIONDETONATOR_ACCOUNT = { ["chars"] = {} }\n`;
}

function read(account: string, gameFolder: string, config: string): void {
  const result = ingestFile(db, { path: `${account}-${gameFolder}.lua`, account, gameFolder }, { read: () => Buffer.from(file(config)) });
  expect(result.status).toBe("ok");
}

describe("the addon's answer", () => {
  it("dataMode, and the old communityShare yes of an addon before 0.21.0", () => {
    expect(readDataMode({ dataMode: "shared" })).toBe("shared");
    expect(readDataMode({ dataMode: "local", communityShare: true })).toBe("local");
    expect(readDataMode({ dataMode: "unset", communityShare: false })).toBe("unset");
    expect(readDataMode({ communityShare: true })).toBe("shared");
    expect(readDataMode({ communityShare: false })).toBe("unset");
    expect(readDataMode({ dataMode: "cloud" })).toBe("unset");
    expect(readDataMode({})).toBe("unset");
  });

  it("each file's answer is kept; one local keeps the whole app local; a removed folder does not count", () => {
    expect(appDataMode(db)).toBe("unset");
    read("ACC1", "_forever_", `["dataMode"] = "shared", ["communityShare"] = true`);
    expect(appDataMode(db)).toBe("shared");
    read("ACC2", "_forever_", `["dataMode"] = "unset"`);
    expect(appDataMode(db)).toBe("shared"); // an account that did not answer yet does not block
    read("ACC2", "_anniversary_", `["dataMode"] = "local"`);
    expect(appDataMode(db)).toBe("local");
    expect(appDataMode(db, ["_anniversary_"])).toBe("shared");
    const view = dataModeView(db);
    expect(view.mode).toBe("local");
    expect(view.accounts.map((a) => `${a.account}:${a.gameFolder}:${a.mode}`)).toEqual([
      "ACC1:_forever_:shared", "ACC2:_anniversary_:local", "ACC2:_forever_:unset",
    ]);
    // The player changed it in the game: the next read of the file says so.
    read("ACC2", "_anniversary_", `["dataMode"] = "shared", ["communityShare"] = true`);
    expect(appDataMode(db)).toBe("shared");
    expect(cloudWanted("shared") && !cloudWanted("local") && !cloudWanted("unset")).toBe(true);
  });

  it("the migration goes down and up again", () => {
    migrate(db, 18);
    expect(() => db.prepare("SELECT * FROM data_modes").all()).toThrow();
    migrate(db);
    expect(db.prepare("SELECT * FROM data_modes").all()).toEqual([]);
  });
});

describe("the 100% local mode", () => {
  function fakeCloud() {
    const calls: string[] = [];
    const cloud = {
      auth: {
        status: () => ({ signedIn: true, uid: "U", provider: "google", email: "p@gmail.com", name: "P" }),
        forget: () => undefined,
      },
      async callFunction(name: string): Promise<LicenseAnswer> {
        calls.push(name);
        return { status: "free", cloud: true, email: "p@gmail.com", conflicts: 0, ownerHint: null, checkedAt: Date.now() };
      },
    } as unknown as CloudClient;
    return { cloud, calls };
  }

  it("opens without the cloud and never asks the server; shared asks it; local again closes the cloud", async () => {
    let mode: DataMode = "unset";
    const { cloud, calls } = fakeCloud();
    const s = new LicenseService({
      cloud, googleAvailable: true, cache: new MemoryTokenStore(), characters: () => ["Player-4618-00D80954"],
      logger: logger(), appVersion: "0.16.0", mode: () => mode,
    });
    expect(s.state()).toMatchObject({ status: "local", allowed: true, cloud: false });
    expect(await s.check()).toMatchObject({ status: "local", allowed: true, cloud: false });
    expect(await s.charactersChanged().then(() => s.state())).toMatchObject({ status: "local" });
    expect(calls).toEqual([]);
    mode = "shared";
    expect(await s.modeChanged()).toMatchObject({ status: "free", allowed: true, cloud: true });
    expect(calls).toEqual(["license"]);
    mode = "local";
    expect(await s.modeChanged()).toMatchObject({ status: "local", allowed: true, cloud: false });
    expect(s.signedOut()).toMatchObject({ status: "local", allowed: true });
    expect(calls).toEqual(["license"]);
  });

  it("a fake answer of the UI harness wins over the mode", () => {
    const s = new LicenseService({
      cloud: null, googleAvailable: true, cache: new MemoryTokenStore(), characters: () => [], logger: logger(),
      appVersion: "0.16.0", fake: "free", mode: () => "local",
    });
    expect(s.state()).toMatchObject({ status: "free", cloud: true });
  });

  it("the updates come only from the Cloudflare copy, never from Firebase", async () => {
    const urls: string[] = [];
    const fetchFn = (async (input: string | URL | Request) => {
      urls.push(String(input));
      return new Response("", { status: 503 });
    }) as FetchFn;
    let firebase = false;
    const u = new Updater({
      currentVersion: "0.16.0", bucket: "b", dir: join(dir, "updates"), logger: logger(), fetchFn, enabled: true,
      platform: "win32", cdn: "https://cdn.example", firebase: () => firebase, run: () => undefined, quit: () => undefined,
    });
    await u.check();
    expect(urls.length).toBeGreaterThan(0);
    expect(urls.every((url) => url.startsWith("https://cdn.example/"))).toBe(true);
    const addon = new AddonUpdater({
      bucket: "b", logger: logger(), places: () => [], allowed: () => true, auto: () => false, fetchFn,
      cdn: "https://cdn.example", firebase: () => firebase,
    });
    await addon.check();
    expect(urls.every((url) => url.startsWith("https://cdn.example/"))).toBe(true);
    // Shared: Firebase answers when the copy fails.
    firebase = true;
    urls.length = 0;
    await u.check();
    expect(urls.some((url) => url.includes("firebasestorage.googleapis.com"))).toBe(true);
  });
});
