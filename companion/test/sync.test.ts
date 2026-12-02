import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { DATA_ADDON_FILE, LIMITS, marketFileId, PATHS, type Contribution, type ScanRecord } from "@apedo/shared";
import { CloudAuth, CloudClient, MemoryTokenStore, type FetchFn } from "../src/main/cloud/client";
import { CommunityFetcher, interestingMarkets } from "../src/main/cloud/community";
import type { CloudConfig } from "../src/main/cloud/config";
import { backoffSeconds, buildContribution, dropExpired, enqueueContribution, outboxCounts, Uploader } from "../src/main/cloud/outbox";
import { EncryptedFileTokenStore } from "../src/main/cloud/tokenstore";
import { writeDataAddon } from "../src/main/dataaddon";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { Logger } from "../src/main/logger";
import { DEFAULT_SETTINGS } from "../src/main/settings";
import { COMMUNITY_EVERY_MS, SyncService } from "../src/main/sync";
import { SavedVariablesWatcher } from "../src/main/watcher";
import type { SavedVariablesFile, Settings } from "../src/common/api";

const NOW = 1_760_000_000;
let dir: string;
let db: Database;
let logger: Logger;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-sync-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

/** An addon file like the game writes. `extra` adds ledger entries; `share` the addon option. */
function addonFile(options: { extra?: string; sold?: number; share?: boolean; seq?: number } = {}): string {
  return `
AUCTIONDETONATOR_DB = {
["markets"] = { ["US:pvp:Horde"] = { ["items"] = {
[2589] = { ["m"] = 120, ["t"] = ${NOW - 30}, ["q"] = 500, ["h"] = { ${NOW - 30}, 120, 500 } },
[2592] = { ["m"] = 80, ["t"] = ${NOW - 25}, ["q"] = 50 },
} } },
["scans"] = {
{ ["u"] = "scan0001aa", ["t"] = ${NOW - 60}, ["e"] = ${NOW - 20}, ["m"] = "US:pvp:Horde", ["f"] = "forever", ["n"] = 2, ["k"] = "summary", ["ok"] = true },
},
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["Player-1"] = { ["name"] = "Bubbledude", ["class"] = "MAGE", ["ledger"] = { ["entries"] = {
{ ["t"] = ${NOW - 100}, ["k"] = "sold", ["n"] = "Wool Cloth", ["q"] = 20, ["g"] = 1500, ["u"] = "led0001xyz" },
{ ["t"] = ${NOW - 90}, ["k"] = "posted", ["n"] = "Old Entry", ["q"] = 1, ["g"] = 0, ["d"] = 5 },
${options.extra ?? ""}
} } } },
["disenchant"] = { ["entries"] = {
{ ["t"] = ${NOW - 70}, ["char"] = "Player-1", ["itemID"] = 1, ["u"] = "dis0001xyz", ["mats"] = { { ["itemID"] = 10940, ["qty"] = 2, ["sold"] = ${options.sold ?? 0} } } },
} },
["companion"] = { ["id"] = "box0001abc", ["seq"] = ${options.seq ?? 3}, ["lost"] = 0, ["outbox"] = {} },
}
AUCTIONDETONATOR_CONFIG = { ["communityShare"] = ${options.share ? "true" : "false"} }
`;
}

/** A WoW folder with one account's addon file, and (optionally) the addon installed. */
function makeWow(text: string, installed = true): { root: string; file: SavedVariablesFile } {
  const root = join(dir, "World of Warcraft");
  const sv = join(root, "_classic_", "WTF", "Account", "ACC1", "SavedVariables");
  mkdirSync(sv, { recursive: true });
  const path = join(sv, "AuctionDetonator.lua");
  writeFileSync(path, text);
  if (installed) {
    const addon = join(root, "_classic_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n## Title: Auction Detonator\n");
  }
  return { root, file: { flavor: "_classic_", account: "ACC1", path, size: text.length, modifiedAt: NOW, game: "unknown" } };
}

const count = (sql: string): number => (db.prepare(sql).get() as { n: number }).n;

describe("ingest: reading the same thing twice adds nothing", () => {
  it("the same file twice: the second read is skipped", () => {
    const { file } = makeWow(addonFile());
    const target = { path: file.path, account: "ACC1", gameFolder: "_classic_" };
    const first = ingestFile(db, target, { now: () => NOW * 1000 });
    expect(first).toMatchObject({ status: "ok", added: 4, updated: 0, prices: 3 });
    expect(first.newScans.map((s) => s.id)).toEqual(["scan0001aa"]);
    const second = ingestFile(db, target, { now: () => NOW * 1000 });
    expect(second.status).toBe("skipped");
    expect(count("SELECT COUNT(*) AS n FROM events")).toBe(4);
    expect(count("SELECT COUNT(*) AS n FROM characters")).toBe(1);
  });

  it("net worth and the Sniper's book: every day is kept, also after the addon forgets it (30 days)", () => {
    const day = Math.floor(NOW / 86_400);
    const withDays = (days: number[]) => addonFile().replace(`["name"] = "Bubbledude",`, `["name"] = "Bubbledude",
      ["worth"] = { ${days.map((d) => `[${d}] = { 1000, 500, 200 }`).join(", ")} },
      ["sniper"] = { ["lots"] = {}, ["days"] = { ${days.map((d) => `[${d}] = { ["spent"] = 300, ["profit"] = 90, ["revenue"] = 390, ["cost"] = 300, ["units"] = 3 }`).join(", ")} } },`);
    const { file } = makeWow(withDays([day - 40, day]));
    const target = { path: file.path, account: "ACC1", gameFolder: "_classic_" };
    ingestFile(db, target);
    expect(count("SELECT COUNT(*) AS n FROM worth_days")).toBe(2);
    expect(count("SELECT COUNT(*) AS n FROM sniper_days")).toBe(2);
    // The addon dropped the old day (30 days): the Companion still has it.
    writeFileSync(file.path, withDays([day]) + "\n-- newer\n");
    ingestFile(db, target);
    expect(count(`SELECT COUNT(*) AS n FROM worth_days WHERE day = ${day - 40}`)).toBe(1);
    expect(count(`SELECT COUNT(*) AS n FROM sniper_days WHERE day = ${day - 40} AND profit = 90 AND units = 3`)).toBe(1);
    expect(count(`SELECT gold + items + auctions AS n FROM worth_days WHERE day = ${day}`)).toBe(1700);
  });

  it("a new file with old entries adds only the new ones; a changed entry is updated, not doubled", () => {
    const { file } = makeWow(addonFile());
    const target = { path: file.path, account: "ACC1", gameFolder: "_classic_" };
    ingestFile(db, target);
    writeFileSync(file.path, addonFile({
      sold: 1,
      seq: 5,
      extra: `{ ["t"] = ${NOW - 10}, ["k"] = "bought", ["n"] = "Linen", ["q"] = 1, ["g"] = 9, ["u"] = "led0002xyz" },`,
    }));
    const again = ingestFile(db, target);
    expect(again).toMatchObject({ status: "ok", added: 1, updated: 1 });
    expect(again.newScans).toEqual([]);
    // Recent prices are written again (the addon may have merged them), never doubled.
    expect(count("SELECT COUNT(*) AS n FROM price_points")).toBe(2);
    expect(count("SELECT COUNT(*) AS n FROM events")).toBe(5);
    expect(count("SELECT COUNT(*) AS n FROM scans")).toBe(1);
    expect(db.prepare("SELECT seq FROM addon_outboxes WHERE id = 'box0001abc'").get()).toEqual({ seq: 5 });
  });

  it("a half-written file is an error now, and is read when it is whole", () => {
    const { file } = makeWow("AUCTIONDETONATOR_DB = { broken");
    const target = { path: file.path, account: "ACC1", gameFolder: "_classic_" };
    expect(ingestFile(db, target).status).toBe("error");
    writeFileSync(file.path, addonFile());
    expect(ingestFile(db, target).status).toBe("ok");
    expect(ingestFile(db, { ...target, path: join(dir, "missing.lua") }).status).toBe("error");
  });
});

// ---------------------------------------------------------------- a fake Firebase

interface FakeCloud {
  fetch: FetchFn;
  uploads: Map<string, Uint8Array>;
  calls: string[];
  /** Fail the next n calls with no network. */
  down: number;
  status: Map<string, number>;
  markets: Map<string, { version: number; generatedAt: number; items: number }>;
  files: Map<string, Uint8Array>;
}

const CONFIG: CloudConfig = { apiKey: "test-key", projectId: "demo-apedo", storageBucket: "demo-apedo.appspot.com", databaseId: "(default)" };

function fakeCloud(): FakeCloud {
  const cloud: FakeCloud = {
    uploads: new Map(), calls: [], down: 0, status: new Map(), markets: new Map(), files: new Map(),
    fetch: (async (input: string | URL | Request, init?: RequestInit) => {
      const url = String(input);
      cloud.calls.push(url.replace(/\?.*$/, ""));
      if (cloud.down > 0) {
        cloud.down--;
        throw new TypeError("fetch failed");
      }
      for (const [part, code] of cloud.status) {
        if (url.includes(part)) return new Response("refused", { status: code });
      }
      if (url.includes("accounts:signUp")) {
        return Response.json({ idToken: "id-1", refreshToken: "refresh-1", localId: "uid-1", expiresIn: "3600" });
      }
      if (url.includes("securetoken")) {
        return Response.json({ id_token: "id-2", refresh_token: "refresh-2", user_id: "uid-1", expires_in: "3600" });
      }
      if (url.includes("/o?uploadType=media")) {
        const name = decodeURIComponent(new URL(url).searchParams.get("name") ?? "");
        cloud.uploads.set(name, new Uint8Array(init?.body as Uint8Array));
        return Response.json({ name });
      }
      if (url.includes("/documents/markets/")) {
        const id = decodeURIComponent(url.split("/documents/markets/")[1]);
        const info = cloud.markets.get(id);
        if (!info) return new Response("", { status: 404 });
        return Response.json({ fields: {
          version: { integerValue: String(info.version) },
          generatedAt: { integerValue: String(info.generatedAt) },
          items: { integerValue: String(info.items) },
        } });
      }
      if (url.includes("?alt=media")) {
        const path = decodeURIComponent(url.split("/o/")[1].replace(/\?alt=media$/, ""));
        const data = cloud.files.get(path);
        return data ? new Response(data) : new Response("", { status: 404 });
      }
      return new Response("unknown", { status: 500 });
    }) as FetchFn,
  };
  return cloud;
}

function clientOf(cloud: FakeCloud, tokens = new MemoryTokenStore()): CloudClient {
  return new CloudClient(CONFIG, new CloudAuth(CONFIG, tokens, cloud.fetch, () => NOW * 1000), cloud.fetch);
}

const SCAN: ScanRecord = { id: "scan0001aa", market: "US:pvp:Horde", flavor: "forever", startedAt: NOW - 60, endedAt: NOW - 20, items: 1, kind: "summary", ok: true };

function contribution(): Contribution {
  const c = buildContribution(SCAN, [{ market: "US:pvp:Horde", itemId: 2589, t: NOW - 30, price: 120, quantity: 500 }], NOW);
  if (!c) throw new Error("no contribution");
  return c;
}

describe("cloud: sign-in, the outbox and retries", () => {
  it("signs in anonymously once, then refreshes with the kept token", async () => {
    const cloud = fakeCloud();
    const tokens = new MemoryTokenStore();
    expect(await new CloudAuth(CONFIG, tokens, cloud.fetch).token()).toEqual({ idToken: "id-1", uid: "uid-1" });
    expect(JSON.parse(tokens.load() as string)).toEqual({ refreshToken: "refresh-1", provider: "anonymous" });
    expect(await new CloudAuth(CONFIG, tokens, cloud.fetch).token()).toEqual({ idToken: "id-2", uid: "uid-1" });
    expect(JSON.parse(tokens.load() as string).refreshToken).toBe("refresh-2");
  });

  it("keeps the token encrypted, and writes nothing without encryption", () => {
    const fakeCrypto = (available: boolean) => ({
      isEncryptionAvailable: () => available,
      encryptString: (t: string) => Buffer.from(`enc:${t}`),
      decryptString: (b: Buffer) => b.toString().replace(/^enc:/, ""),
    });
    const path = join(dir, "token.bin");
    new EncryptedFileTokenStore(path, fakeCrypto(true)).save("secret-refresh");
    expect(readFileSync(path, "utf8")).toBe("enc:secret-refresh");
    expect(new EncryptedFileTokenStore(path, fakeCrypto(true)).load()).toBe("secret-refresh");
    new EncryptedFileTokenStore(path, fakeCrypto(false)).save("secret-refresh");
    expect(() => readFileSync(path)).toThrow();
  });

  it("builds one upload per scan, queued once, with prices only", () => {
    const c = contribution();
    expect(c).toEqual({ v: 1, id: "scan0001aa", market: "forever:US:pvp:Horde", scannedAt: NOW - 20, kind: "summary", items: [[2589, 120, 500, NOW - 30]] });
    expect(buildContribution({ ...SCAN, flavor: null }, [], NOW)).toBeNull(); // a scan from before 0.9: unknown game
    // TBC and Classic Era share too (03/11/2026); another game's scans stay on the PC.
    expect(buildContribution({ ...SCAN, flavor: "tbc", market: "US:tbc:Dreamscythe:Horde" },
      [{ market: "US:tbc:Dreamscythe:Horde", itemId: 2589, t: NOW - 30, price: 120, quantity: 500 }], NOW)?.market)
      .toBe("tbc:US:tbc:Dreamscythe:Horde");
    expect(buildContribution({ ...SCAN, flavor: "_anniversary_", market: "US:tbc:Dreamscythe:Horde" },
      [{ market: "US:tbc:Dreamscythe:Horde", itemId: 2589, t: NOW - 30, price: 120, quantity: 500 }], NOW)).toBeNull();
    expect(enqueueContribution(db, c, NOW)).toBe(true);
    expect(enqueueContribution(db, c, NOW)).toBe(false);
    expect(outboxCounts(db).pending).toBe(1);
  });

  it("no network: nothing is lost, it is sent later, and only once", async () => {
    const cloud = fakeCloud();
    let now = NOW;
    const uploader = new Uploader(db, clientOf(cloud), logger, () => now);
    enqueueContribution(db, contribution(), now);
    cloud.down = 1;
    expect(await uploader.runOnce()).toEqual({ sent: 0, failed: 1, rejected: 0 });
    expect(outboxCounts(db)).toMatchObject({ pending: 1, nextAttemptAt: now + backoffSeconds(1) });
    expect(await uploader.runOnce()).toEqual({ sent: 0, failed: 0, rejected: 0 }); // not due yet
    now += 61;
    expect(await uploader.runOnce()).toEqual({ sent: 1, failed: 0, rejected: 0 });
    expect(await uploader.runOnce()).toEqual({ sent: 0, failed: 0, rejected: 0 });
    const sent = cloud.uploads.get(PATHS.upload("uid-1", "scan0001aa"));
    expect(JSON.parse(gunzipSync(sent as Uint8Array).toString())).toEqual(contribution());
    expect(cloud.uploads.size).toBe(1);
  });

  it("an upload the server refuses as bad is not retried forever", async () => {
    const cloud = fakeCloud();
    cloud.status.set("uploadType=media", 400);
    enqueueContribution(db, contribution(), NOW);
    const result = await new Uploader(db, clientOf(cloud), logger, () => NOW).runOnce();
    expect(result.rejected).toBe(1);
    expect(outboxCounts(db)).toMatchObject({ pending: 0, rejected: 1 });
    expect(backoffSeconds(30)).toBe(3600);
  });
});

describe("community prices", () => {
  function publish(cloud: FakeCloud, market: string, version: number, items: Record<string, [number, number, number, number]>): void {
    cloud.markets.set(marketFileId(market), { version, generatedAt: NOW, items: Object.keys(items).length });
    cloud.files.set(PATHS.snapshot(market), gzipSync(JSON.stringify({ v: 1, market, generatedAt: NOW, items })));
  }

  it("downloads a snapshot only when its version changed, and refuses a bad one", async () => {
    const cloud = fakeCloud();
    const fetcher = new CommunityFetcher(db, clientOf(cloud), logger, () => NOW);
    publish(cloud, "forever:US:pvp:Horde", 1, { "2589": [115, NOW, 900, 4] });
    expect(await fetcher.refresh(["forever:US:pvp:Horde", "forever:EU:pvp:Alliance"])).toEqual(["forever:US:pvp:Horde"]);
    // The manifest is read first (none here: the version comes from Firestore), then the snapshot.
    const downloads = () => cloud.calls.filter((u) => u.includes("snapshots") && !u.includes("manifest")).length;
    expect(downloads()).toBe(1);
    // Goblin Manager: the snapshot's day goes into the community history.
    expect(db.prepare("SELECT item_id, median_price, last_quantity FROM community_days WHERE market = ?").all("forever:US:pvp:Horde"))
      .toEqual([{ item_id: 2589, median_price: 115, last_quantity: 900 }]);
    expect(await fetcher.refresh(["forever:US:pvp:Horde"])).toEqual([]);
    expect(downloads()).toBe(1);
    publish(cloud, "forever:US:pvp:Horde", 2, { "2589": [0, NOW, 900, 4] }); // price 0: refused
    expect(await fetcher.refresh(["forever:US:pvp:Horde"])).toEqual([]);
    expect(db.prepare("SELECT version FROM community_markets").get()).toEqual({ version: 1 });
  });

  it("the account from the cloud copy goes to the game until the game says it read it", () => {
    const { root, file } = makeWow("AUCTIONDETONATOR_DB = { markets = {} }");
    const cloudFile = "_classic_--0123456789abcdef.lua.gz";
    const saved = [
      'AUCTIONDETONATOR_ACCOUNT = { ["chars"] = { ["Player-1-0A"] = { ["name"] = "Alt" } } }',
      'AUCTIONDETONATOR_DB = { ["markets"] = {} }',
      'OTHER_ADDON = { ["x"] = 1 }',
    ].join("\n");
    db.prepare("INSERT INTO cloud_restores (file, account, game_folder, sha256, saved_at, content, restored_at) VALUES (?, ?, ?, ?, ?, ?, ?)")
      .run(cloudFile, "ACC1", "_classic_", "abc", NOW, gzipSync(Buffer.from(saved)), NOW);
    // 100% local: nothing from the cloud.
    expect(writeDataAddon(db, root, "_classic_", false)).toMatchObject({ restores: 0 });
    const first = writeDataAddon(db, root, "_classic_", true);
    expect(first).toMatchObject({ written: true, restores: 1 });
    const lua = readFileSync(first?.path as string, "utf8");
    expect(lua).toContain(`file="${cloudFile}",stamp=${NOW}`);
    expect(lua).toContain('["Player-1-0A"]');
    expect(lua).not.toContain("OTHER_ADDON"); // only the addon's own tables
    // The addon read it (its file has the stamp): it leaves the data addon.
    writeFileSync(file.path, `AUCTIONDETONATOR_ACCOUNT = { ["restoredFrom"] = { ["${cloudFile}"] = ${NOW} } }`);
    expect(writeDataAddon(db, root, "_classic_", true)).toMatchObject({ written: true, restores: 0 });
    // A newer version of the file (another PC played): it goes again.
    db.prepare("UPDATE cloud_restores SET saved_at = ?").run(NOW + 60);
    expect(writeDataAddon(db, root, "_classic_", true)).toMatchObject({ restores: 1 });
  });

  it("the data addon: acks and prices, only where the addon is installed, unchanged = not written", () => {
    const { root, file } = makeWow(addonFile());
    ingestFile(db, { path: file.path, account: "ACC1", gameFolder: "_classic_" });
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run("forever:US:pvp:Horde", NOW, JSON.stringify({ v: 1, market: "forever:US:pvp:Horde", generatedAt: NOW, items: { "2589": [115, NOW, 900, 4] } }), NOW);
    const first = writeDataAddon(db, root, "_classic_", true);
    expect(first).toMatchObject({ written: true, markets: 1, items: 1 });
    const lua = readFileSync(first?.path as string, "utf8");
    expect(lua).toContain('D.ack["box0001abc"] = 3');
    expect(lua).toContain("i[2589]={115,1760000000,900,4}");
    const toc = readFileSync(join(root, "_classic_", "Interface", "AddOns", "AuctionDetonatorData", "AuctionDetonatorData.toc"), "utf8");
    expect(toc).toContain("## Interface: 16001");
    expect(writeDataAddon(db, root, "_classic_", true)?.written).toBe(false);
    expect(writeDataAddon(db, root, "_classic_", false)).toMatchObject({ written: true, markets: 0 });
    expect(writeDataAddon(db, root, "_anniversary_", true)).toBeNull(); // the addon is not installed there
    // TBC (28/10/2026): the addon has its own _TBC.toc, and the data addon gets one too.
    const tbcAddon = join(root, "_anniversary_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(tbcAddon, { recursive: true });
    writeFileSync(join(tbcAddon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    writeFileSync(join(tbcAddon, "AuctionDetonator_TBC.toc"), "## Interface: 20506\n");
    expect(writeDataAddon(db, root, "_anniversary_", true)).toMatchObject({ written: true });
    const tbcToc = readFileSync(join(root, "_anniversary_", "Interface", "AddOns", "AuctionDetonatorData", "AuctionDetonatorData_TBC.toc"), "utf8");
    expect(tbcToc).toContain("## Interface: 20506");
    expect(tbcToc).not.toContain("AllowLoadGameType");
    // Classic Era (29/10/2026): its _Vanilla.toc gets one too.
    const eraAddon = join(root, "_classic_era_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(eraAddon, { recursive: true });
    writeFileSync(join(eraAddon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    writeFileSync(join(eraAddon, "AuctionDetonator_Vanilla.toc"), "## Interface: 11509, 16001\n");
    expect(writeDataAddon(db, root, "_classic_era_", true)).toMatchObject({ written: true });
    const eraToc = readFileSync(join(root, "_classic_era_", "Interface", "AddOns", "AuctionDetonatorData", "AuctionDetonatorData_Vanilla.toc"), "utf8");
    expect(eraToc).toContain("## Interface: 11509, 16001");
    expect(eraToc).not.toContain("AllowLoadGameType");
  });

  it("a character that never scanned gets its market's prices (03/11/2026)", () => {
    const root = join(dir, "World of Warcraft");
    const sv = join(root, "_forever_", "WTF", "Account", "ACC1", "SavedVariables");
    mkdirSync(sv, { recursive: true });
    const path = join(sv, "AuctionDetonator.lua");
    writeFileSync(path, `AUCTIONDETONATOR_ACCOUNT = { ["chars"] = { ["Player-2"] = { ["name"] = "Newbie", ["faction"] = "Alliance", ["market"] = "EU:normal:Alliance" } } }\n`);
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    ingestFile(db, { path, account: "ACC1", gameFolder: "_forever_" });
    expect(interestingMarkets(db)).toEqual(["forever:EU:normal:Alliance"]);
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run("forever:EU:normal:Alliance", NOW, JSON.stringify({ v: 1, market: "forever:EU:normal:Alliance", generatedAt: NOW, items: { "2589": [99, NOW, 10, 3] } }), NOW);
    const written = writeDataAddon(db, root, "_forever_", true);
    expect(written).toMatchObject({ written: true, markets: 1, items: 1 });
    expect(readFileSync(written?.path as string, "utf8")).toContain("i[2589]={99,1760000000,10,3}");
  });

  it("the first data addon is written empty: it turns on the addon's outbox", () => {
    const { root } = makeWow(addonFile());
    const result = writeDataAddon(db, root, "_classic_", false);
    expect(result).toMatchObject({ written: true, markets: 0, items: 0 });
    expect(readFileSync(result?.path as string, "utf8")).toContain("AUCTIONDETONATOR_DATA = { version = 1, generatedAt = 0");
  });
});

describe("the watcher and the sync service", () => {
  it("sees a new and a changed file, once per change", async () => {
    const files: SavedVariablesFile[] = [{ flavor: "_classic_", account: "A", path: join(dir, "a.lua"), size: 1, modifiedAt: 1, game: "forever" }];
    const seen: string[] = [];
    const watcher = new SavedVariablesWatcher(dir, (f) => seen.push(`${f.account}:${f.size}`), { debounceMs: 5, pollMs: 60_000, find: () => files });
    watcher.check(true);
    watcher.check(false);
    files[0] = { ...files[0], size: 2 };
    await new Promise((r) => setTimeout(r, 20));
    watcher.check(false);
    await new Promise((r) => setTimeout(r, 20));
    watcher.stop();
    expect(seen).toEqual(["A:1", "A:2"]);
  });

  function service(settings: Partial<Settings>, cloud: FakeCloud | null, cloudOn = true): { sync: SyncService; root: string; file: SavedVariablesFile } {
    const { root, file } = makeWow(addonFile({ share: settings.communityShare }));
    const all: Settings = { ...DEFAULT_SETTINGS, wowRoot: root, ...settings };
    const sync = new SyncService({
      db, logger, settings: () => all, cloudConfig: CONFIG, cloud: cloud ? clientOf(cloud) : null, now: () => NOW * 1000,
      cloudAccess: () => cloudOn,
    });
    return { sync, root, file };
  }

  it("shares a scan only when the addon option AND the app setting are on", async () => {
    const cloud = fakeCloud();
    const { sync, file } = service({ communityShare: true }, cloud);
    await sync.syncFile(file);
    expect(outboxCounts(db).pending + outboxCounts(db).sent).toBe(1);
    expect(sync.status()).toMatchObject({ totals: { events: 4, scans: 1, characters: 1 }, cloud: { configured: true } });
  });

  it("an anonymous account shares nothing: the scans wait in the queue for the Google sign-in", async () => {
    const cloud = fakeCloud();
    const { root, file } = makeWow(addonFile({ share: true }));
    const all: Settings = { ...DEFAULT_SETTINGS, wowRoot: root, communityShare: true };
    const anonymous = new SyncService({ db, logger, settings: () => all, cloudConfig: CONFIG, cloud: clientOf(cloud), now: () => NOW * 1000, cloudAccess: () => true });
    await anonymous.syncFile(file);
    await anonymous.upload();
    await anonymous.upload();
    expect(cloud.calls.filter((u) => u.includes("uploadType"))).toEqual([]);
    expect(outboxCounts(db)).toMatchObject({ pending: 1, sent: 0, rejected: 0 });
    expect(count("SELECT attempts AS n FROM cloud_outbox")).toBe(0); // no attempt was used up
    // Signed in with Google: the same scan goes up.
    const google = new MemoryTokenStore(JSON.stringify({ refreshToken: "refresh-g", provider: "google", email: "p@gmail.com" }));
    const signedIn = new SyncService({ db, logger, settings: () => all, cloudConfig: CONFIG, cloud: clientOf(cloud, google), now: () => NOW * 1000, cloudAccess: () => true });
    await signedIn.upload();
    expect(outboxCounts(db)).toMatchObject({ pending: 0, sent: 1 });
    expect(cloud.uploads.has(PATHS.upload("uid-1", "scan0001aa"))).toBe(true);
  });

  it("nothing leaves the PC with the default settings (community prices only come in, with the cloud)", async () => {
    const cloud = fakeCloud();
    const { sync, file } = service({}, cloud);
    await sync.syncFile(file);
    await sync.upload();
    await sync.refreshCommunity(true);
    expect(outboxCounts(db).pending).toBe(0);
    expect(cloud.calls.filter((u) => u.includes("uploadType"))).toEqual([]);
    expect(cloud.calls.length).toBeGreaterThan(0); // the community prices are downloaded by default
    // The data addon still gets the ack, so the addon can forget what the app has read.
    expect(sync.status().outboxes).toMatchObject([{ id: "box0001abc", seq: 3, share: false }]);
  });

  it("the cloud refreshes the community every 10 minutes (no fast mode); a cloud that opens downloads at the next tick", async () => {
    expect(COMMUNITY_EVERY_MS).toBe(10 * 60_000);
    const { root } = makeWow(addonFile());
    const all: Settings = { ...DEFAULT_SETTINGS, wowRoot: root };
    const run = async (cloudFrom: number): Promise<number[]> => {
      const cloud = fakeCloud();
      let now = NOW * 1000;
      let seconds = 0;
      const sync = new SyncService({
        db, logger, settings: () => all, cloudConfig: CONFIG, cloud: clientOf(cloud), now: () => now, cloudAccess: () => seconds >= cloudFrom,
      });
      const asked: number[] = [];
      for (const afterSeconds of [0, 60, 120, 540, 600, 780]) {
        seconds = afterSeconds;
        now = NOW * 1000 + afterSeconds * 1000;
        const before = cloud.calls.length;
        await sync.refreshCommunity();
        if (cloud.calls.length > before) asked.push(afterSeconds);
      }
      return asked;
    };
    expect(await run(0)).toEqual([0, 600]);
    expect(await run(120)).toEqual([120, 780]); // 540 and 600: less than 10 minutes after 120
    expect(await run(Infinity)).toEqual([]); // without the cloud it never downloads
  });

  it("without the cloud everything stays local: nothing is queued or sent, and the community is never downloaded", async () => {
    const cloud = fakeCloud();
    const google = new MemoryTokenStore(JSON.stringify({ refreshToken: "refresh-g", provider: "google", email: "p@gmail.com" }));
    const { root, file } = makeWow(addonFile({ share: true }));
    const all: Settings = { ...DEFAULT_SETTINGS, wowRoot: root, communityShare: true };
    // Community prices left in the database from before: they do not reach the game.
    db.prepare("INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 1, ?, ?)")
      .run("forever:US:pvp:Horde", NOW, JSON.stringify({ v: 1, market: "forever:US:pvp:Horde", generatedAt: NOW, items: { "2589": [115, NOW, 900, 4] } }), NOW);
    let cloudOn = false;
    const local = new SyncService({ db, logger, settings: () => all, cloudConfig: CONFIG, cloud: clientOf(cloud, google), now: () => NOW * 1000, cloudAccess: () => cloudOn });
    await local.syncFile(file);
    const dataAddon = (): string => readFileSync(join(root, "_classic_", "Interface", "AddOns", "AuctionDetonatorData", DATA_ADDON_FILE), "utf8");
    expect(dataAddon()).not.toContain("i[2589]=");
    await local.upload();
    await local.upload();
    // Only with the cloud open it shares: nothing was queued, nothing went up, no error.
    expect(outboxCounts(db)).toMatchObject({ pending: 0, sent: 0, rejected: 0, lastError: null });
    expect(cloud.calls.filter((u) => u.includes("uploadType"))).toEqual([]);
    const before = cloud.calls.length;
    await local.refreshCommunity(true);
    await local.syncNow();
    expect(cloud.calls.slice(before).filter((u) => u.includes("snapshots") || u.includes("/documents/markets/"))).toEqual([]);
    expect(cloud.calls.filter((u) => u.includes("uploadType"))).toEqual([]);
    expect(local.status().cloud.communityMarkets).toBe(0);
    // The cloud opens: the data addon gets the prices at once.
    cloudOn = true;
    await local.cloudAccessChanged();
    expect(dataAddon()).toContain("i[2589]={115,1760000000,900,4}");
  });

  it("a queue left from before waits untried without the cloud, goes when the cloud opens, and old scans leave it", async () => {
    const cloud = fakeCloud();
    const google = new MemoryTokenStore(JSON.stringify({ refreshToken: "refresh-g", provider: "google", email: "p@gmail.com" }));
    const { root } = makeWow(addonFile({ share: true }));
    const all: Settings = { ...DEFAULT_SETTINGS, wowRoot: root, communityShare: true, communityPrices: false }; // no download in this test
    let cloudOn = false;
    let now = NOW;
    const sync = new SyncService({ db, logger, settings: () => all, cloudConfig: CONFIG, cloud: clientOf(cloud, google), now: () => now * 1000, cloudAccess: () => cloudOn });
    enqueueContribution(db, contribution(), NOW);
    await sync.upload();
    expect(cloud.calls.filter((u) => u.includes("uploadType"))).toEqual([]);
    expect(outboxCounts(db)).toMatchObject({ pending: 1, sent: 0, rejected: 0 });
    expect(count("SELECT attempts AS n FROM cloud_outbox")).toBe(0);
    // The cloud again: it goes at once.
    cloudOn = true;
    await sync.cloudAccessChanged();
    expect(outboxCounts(db)).toMatchObject({ pending: 0, sent: 1 });
    // A scan queued more than 3 days ago is removed (the server would refuse it), cloud or not.
    cloudOn = false;
    db.prepare("INSERT INTO cloud_outbox (id, kind, market, payload, created_at, next_attempt_at) VALUES ('scan:old', 'contribution', 'm', ?, ?, ?)")
      .run(new Uint8Array([1]), NOW, NOW);
    now = NOW + LIMITS.maxScanAgeSeconds + 60;
    await sync.upload();
    expect(outboxCounts(db).pending).toBe(0);
    expect(dropExpired(db, now)).toBe(0);
  });

  it("the app setting alone is not enough: the addon option is off", async () => {
    const cloud = fakeCloud();
    const { sync, root, file } = service({}, cloud);
    const shareInApp: Settings = { ...DEFAULT_SETTINGS, wowRoot: root, communityShare: true };
    const other = new SyncService({ db, logger, settings: () => shareInApp, cloudConfig: CONFIG, cloud: clientOf(cloud), now: () => NOW * 1000 });
    await other.syncFile(file);
    expect(outboxCounts(db).pending).toBe(0);
    sync.stop();
  });
});
