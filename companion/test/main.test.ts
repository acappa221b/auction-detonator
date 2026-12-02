import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { openDatabase, transaction, type Database } from "../src/main/db/database";
import { currentVersion, LATEST_VERSION, migrate, MIGRATIONS } from "../src/main/db/migrations";
import { Logger, redact } from "../src/main/logger";
import { DEFAULT_SETTINGS, SettingsError, SettingsStore } from "../src/main/settings";
import {
  findSavedVariables, gameFolders, gameKind, guessWowRoot, inspectFile, isAllowedFile, readBuildInfo, readFlavorInfo,
  registryWowRoot, regExe, resolveWowRoot,
} from "../src/main/wow";

let dir: string;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-test-"));
});

afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

function tables(db: Database): string[] {
  return (db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name").all() as Array<{ name: string }>)
    .map((r) => r.name);
}

describe("migrations", () => {
  it("go all the way up, and all the way down again", () => {
    const db = openDatabase(":memory:");
    expect(currentVersion(db)).toBe(0);
    expect(migrate(db)).toEqual(MIGRATIONS.map((m) => m.version));
    expect(currentVersion(db)).toBe(LATEST_VERSION);
    expect(tables(db)).toEqual(expect.arrayContaining(["settings", "ingest_files", "events", "characters",
      "categories", "transactions", "schema_migrations"]));
    expect(migrate(db)).toEqual([]); // nothing left to do
    expect(migrate(db, 0)).toEqual([...MIGRATIONS].reverse().map((m) => m.version));
    expect(currentVersion(db)).toBe(0);
    expect(tables(db)).toEqual(["schema_migrations"]);
    expect(() => migrate(db, LATEST_VERSION + 1)).toThrow(/unknown schema version/);
  });

  it("keep the data when they go up on a file database", () => {
    const path = join(dir, "c.sqlite");
    let db = openDatabase(path);
    migrate(db, 1);
    db.prepare("INSERT INTO settings (key, value, updated_at) VALUES ('theme', '\"dark\"', 1)").run();
    db.close();
    db = openDatabase(path);
    migrate(db);
    expect(db.prepare("SELECT value FROM settings WHERE key = 'theme'").get()).toEqual({ value: '"dark"' });
    db.close();
  });

  it("18 adds the index of own prices by market and time, and its down drops it", () => {
    const db = openDatabase(":memory:");
    const index = (): unknown => db.prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'price_points_market_time'").get();
    migrate(db, 17);
    db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES ('US:pvp:Horde', 2589, 100, 90, 3)").run();
    expect(index()).toBeUndefined();
    expect(migrate(db, 18)).toEqual([18]);
    expect(index()).toEqual({ name: "price_points_market_time" });
    expect(db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?").get("US:pvp:Horde")).toEqual({ t: 100 });
    expect(migrate(db, 17)).toEqual([18]);
    expect(index()).toBeUndefined();
    expect(db.prepare("SELECT COUNT(*) AS n FROM price_points").get()).toEqual({ n: 1 }); // the prices stay
  });

  it("a failed step changes nothing (one transaction)", () => {
    const db = openDatabase(":memory:");
    migrate(db);
    expect(() =>
      transaction(db, () => {
        db.prepare("INSERT INTO settings (key, value, updated_at) VALUES ('a', '1', 1)").run();
        throw new Error("boom");
      }),
    ).toThrow("boom");
    expect(db.prepare("SELECT COUNT(*) AS c FROM settings").get()).toEqual({ c: 0 });
  });

  it("the transactions table refuses an unknown type or confidence", () => {
    const db = openDatabase(":memory:");
    migrate(db);
    const insert = db.prepare(
      "INSERT INTO transactions (id, type, source, confidence, status, created_at) VALUES (?, ?, 'test', ?, 'pending', 1)",
    );
    insert.run("a", "income", "confirmed");
    expect(() => insert.run("b", "profit", "confirmed")).toThrow();
    expect(() => insert.run("c", "income", "sure")).toThrow();
    // An unknown value stays NULL, never 0.
    expect(db.prepare("SELECT total_value FROM transactions WHERE id = 'a'").get()).toEqual({ total_value: null });
  });
});

describe("settings", () => {
  it("defaults, save, and refuse bad values", () => {
    const db = openDatabase(":memory:");
    migrate(db);
    const store = new SettingsStore(db, () => 42);
    expect(store.all()).toEqual(DEFAULT_SETTINGS);
    // The data addon and the community prices are part of the app: always on, whatever was saved.
    store.set("communityShare", false);
    expect(store.all()).toMatchObject({ communityShare: true, communityPrices: true, writeDataAddon: true, theme: "dark" });
    expect(() => store.set("theme", "system")).toThrow(SettingsError);
    expect(store.set("hiddenFolders", ["_classic_era_"]).hiddenFolders).toEqual(["_classic_era_"]);
    expect(() => store.set("hiddenFolders", ["../x"])).toThrow(SettingsError);
    // Characters removed in Settings (13/11/2026): key -> when and name.
    expect(store.all().forgottenCharacters).toEqual({});
    expect(store.set("forgottenCharacters", { "Player-1-0A": { at: 1_790_000_000_000, name: "Old" } }).forgottenCharacters)
      .toEqual({ "Player-1-0A": { at: 1_790_000_000_000, name: "Old" } });
    expect(() => store.set("forgottenCharacters", { "Player-1-0A": { at: -1, name: "Old" } })).toThrow(SettingsError);
    expect(() => store.set("forgottenCharacters", { 'bad"key': { at: 1, name: "x" } })).toThrow(SettingsError);
    expect(() => store.set("forgottenCharacters", ["Player-1-0A"])).toThrow(SettingsError);
    expect(store.set("theme", "light").theme).toBe("light");
    expect(store.set("retentionDays", 365).retentionDays).toBe(365);
    expect(() => store.set("theme", "pink")).toThrow(SettingsError);
    expect(() => store.set("retentionDays", -1)).toThrow(SettingsError);
    expect(() => store.set("wowRoot", "a\0b")).toThrow(SettingsError);
    expect(() => store.set("nope" as never, 1)).toThrow(/unknown setting/);
    // Inherited names (Object.prototype) are not settings either.
    for (const name of ["toString", "constructor", "__proto__", "hasOwnProperty"]) {
      expect(() => store.set(name as never, 1)).toThrow(/unknown setting/);
    }
    db.prepare("INSERT INTO settings (key, value, updated_at) VALUES ('toString', '1', 1)").run();
    expect(Object.hasOwn(store.all(), "toString")).toBe(false);
    // The Goblin Manager settings keep their good parts; a wrong part is its default.
    const goblin = store.set("goblin", { on: { dealFlip: false, sold: "x" }, perHour: 500, minProfit: -3 }).goblin;
    expect(goblin).toMatchObject({ perHour: 60, minProfit: DEFAULT_SETTINGS.goblin.minProfit });
    expect([goblin.on.dealFlip, goblin.on.sold]).toEqual([false, true]);
    expect(() => store.set("goblin", [])).toThrow(SettingsError);
  });

  it("a broken saved value falls back to the default", () => {
    const db = openDatabase(":memory:");
    migrate(db);
    db.prepare("INSERT INTO settings (key, value, updated_at) VALUES ('theme', 'not json', 1)").run();
    db.prepare("INSERT INTO settings (key, value, updated_at) VALUES ('language', '\"klingon\"', 1)").run();
    expect(new SettingsStore(db).all()).toEqual(DEFAULT_SETTINGS);
  });
});

describe("logger", () => {
  it("writes JSON lines per day, keeps recent ones in memory, hides secrets", () => {
    const logger = new Logger({ dir, now: () => Date.parse("2026-10-19T10:00:00Z") });
    logger.info("test", "hello", { token: "abc", nested: { password: "x", ok: 1 }, count: 2 });
    logger.error("test", "bad");
    const file = join(dir, "companion-2026-10-19.log");
    const lines = readFileSync(file, "utf8").trim().split("\n").map((l) => JSON.parse(l));
    expect(lines).toHaveLength(2);
    expect(lines[0].data).toEqual({ token: "[hidden]", nested: { password: "[hidden]", ok: 1 }, count: 2 });
    expect(logger.recent().map((e) => e.message)).toEqual(["hello", "bad"]);
    expect(redact({ apiKey: "k", Authorization: "Bearer" })).toEqual({ apiKey: "[hidden]", Authorization: "[hidden]" });
  });

  it("deletes files older than keepDays", () => {
    writeFileSync(join(dir, "companion-2026-09-01.log"), "{}\n");
    writeFileSync(join(dir, "companion-2026-10-18.log"), "{}\n");
    writeFileSync(join(dir, "other.txt"), "x");
    new Logger({ dir, keepDays: 14, now: () => Date.parse("2026-10-19T10:00:00Z") });
    expect(readdirSync(dir).sort()).toEqual(["companion-2026-10-18.log", "other.txt"]);
  });
});

describe("SavedVariables files", () => {
  function makeWow(): string {
    const root = join(dir, "World of Warcraft");
    const sv = join(root, "_classic_", "WTF", "Account", "ACCOUNT1", "SavedVariables");
    mkdirSync(sv, { recursive: true });
    writeFileSync(join(sv, "AuctionDetonator.lua"), 'AUCTIONDETONATOR_DB = { ["markets"] = {} }\n');
    writeFileSync(join(sv, "OtherAddon.lua"), "X = 1\n");
    mkdirSync(join(root, "_anniversary_", "WTF", "Account", "ACCOUNT2", "SavedVariables"), { recursive: true });
    mkdirSync(join(root, "Data"), { recursive: true });
    return root;
  }

  it("finds only the addon's files, in every game folder and account", () => {
    const root = makeWow();
    const files = findSavedVariables(root);
    expect(files).toHaveLength(1);
    expect(files[0]).toMatchObject({ flavor: "_classic_", account: "ACCOUNT1" });
    expect(findSavedVariables(join(dir, "nowhere"))).toEqual([]);
    expect(findSavedVariables("")).toEqual([]);
  });

  it("guesses the WoW folder from a list of usual places", () => {
    const root = makeWow();
    const noRegistry = (): string => "";
    expect(guessWowRoot([join(dir, "missing"), root], noRegistry)).toBe(root);
    expect(guessWowRoot([join(dir, "missing")], noRegistry)).toBe("");
    expect(guessWowRoot([], () => root)).toBe(root); // the Battle.net install path wins
  });

  it("reads only the addon's files: any other path is refused", () => {
    const root = makeWow();
    const file = findSavedVariables(root)[0].path;
    expect(isAllowedFile(root, file)).toBe(true);
    expect(isAllowedFile(root, join(root, "_classic_", "WTF", "Account", "ACCOUNT1", "SavedVariables", "OtherAddon.lua"))).toBe(false);
    expect(isAllowedFile(root, join(root, "..", "secret.txt"))).toBe(false);
    expect(isAllowedFile("", file)).toBe(false);
  });

  it("inspects a file, and reports a broken one without throwing", () => {
    const root = makeWow();
    const file = findSavedVariables(root)[0].path;
    const ok = inspectFile(file);
    expect(ok.ok).toBe(true);
    expect(ok.summary?.globals).toEqual(["AUCTIONDETONATOR_DB"]);
    writeFileSync(file, "AUCTIONDETONATOR_DB = { broken");
    const bad = inspectFile(file);
    expect(bad.ok).toBe(false);
    expect(bad.error).toMatch(/line 1/);
  });
});

describe("finding the WoW install and WoW: Forever", () => {
  const CRLF = "\r\n";

  // An install like the real one (26/10/2026): .build.info at the top, .flavor.info in each game
  // folder. The official _forever_ folder, the old Forever Beta folder (its server was deleted: now
  // another game) and two other games.
  function makeInstall(base = dir, foreverProduct = "wow_forever"): string {
    const root = join(base, "World of Warcraft");
    mkdirSync(root, { recursive: true });
    writeFileSync(join(root, ".build.info"), [
      "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Install Key!HEX:16|IM Size!DEC:4|CDN Path!STRING:0|Tags!STRING:0|Version!STRING:0|Product!STRING:0",
      `us|1|a1|b1|c1||tpr/wow|Windows x86_64 US? acct-USA? geoip-US?|1.60.2.71000|${foreverProduct}`,
      "us|1|aa|bb|cc||tpr/wow|Windows x86_64 US?|1.60.1.70425|wow_classic_beta",
      "us|1|cc|dd|ee||tpr/wow|Windows x86_64 US?|1.15.8.65300|wow_classic_era",
      "us|1|ee|ff|gg||tpr/wow|Windows x86_64 US?|2.5.6.70577|wow_anniversary",
    ].join(CRLF));
    const games: Array<[string, string]> = [
      ["_forever_", foreverProduct], ["_classic_beta_", "wow_classic_beta"], ["_classic_era_", "wow_classic_era"], ["_anniversary_", "wow_anniversary"],
    ];
    for (const [folder, product] of games) {
      const sv = join(root, folder, "WTF", "Account", "ACC1", "SavedVariables");
      mkdirSync(sv, { recursive: true });
      writeFileSync(join(sv, "AuctionDetonator.lua"), "AUCTIONDETONATOR_DB = {}");
      writeFileSync(join(root, folder, ".flavor.info"), ["Product Flavor!STRING:0", product, ""].join(CRLF));
      const addon = join(root, folder, "Interface", "AddOns", "AuctionDetonator");
      mkdirSync(addon, { recursive: true });
      writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001");
    }
    return root;
  }

  it("any folder inside the install leads to the install", () => {
    const root = makeInstall();
    expect(resolveWowRoot(root)).toBe(root);
    expect(resolveWowRoot(join(root, "_forever_"))).toBe(root);
    expect(resolveWowRoot(join(root, "_forever_", "Interface", "AddOns"))).toBe(root);
    expect(resolveWowRoot(join(root, "_forever_", "WTF", "Account", "ACC1", "SavedVariables"))).toBe(root);
    expect(resolveWowRoot(join(dir, "elsewhere"))).toBe("");
    expect(resolveWowRoot("")).toBe("");
  });

  it("tells WoW: Forever from the other games (the beta is another game now)", () => {
    const root = makeInstall();
    expect(readBuildInfo(["Version!STRING:0|Product!STRING:0", "1.60.2|wow_forever"].join(CRLF)).get("wow_forever"))
      .toBe("1.60.2");
    expect(readFlavorInfo(["Product Flavor!STRING:0", "wow_forever", ""].join(CRLF))).toBe("wow_forever");
    expect(gameKind("1.60.2.71000", "_forever_", "wow_forever")).toBe("forever");
    expect(gameKind("1.60.2.71000", "_forever_", "wow_classic")).toBe("forever");
    expect(gameKind("1.61.0.72000", "_classic_", "wow_classic")).toBe("forever"); // by its version
    expect(gameKind(null, "_forever_")).toBe("forever"); // the folder name alone is enough
    expect(gameKind("1.60.1.70425", "_classic_beta_", "wow_classic_beta")).toBe("other");
    expect(gameKind(null, "_classic_beta_")).toBe("other");
    expect(gameKind("1.60.2.71000", "_classic_ptr_", "wow_classic_ptr")).toBe("other");
    expect(gameKind("1.60.2.71000", "_forever_", "wow_forever_ptr")).toBe("other");
    expect(gameKind("1.15.8.65300", "_classic_era_")).toBe("era"); // Classic Era since 29/10/2026
    expect(gameKind("1.15.9.70576", "_classic_era_", "wow_classic_era")).toBe("era");
    expect(gameKind(null, "_classic_era_")).toBe("era"); // the folder name alone is enough
    expect(gameKind("1.15.9.70576", "_classic_era_ptr_", "wow_classic_era_ptr")).toBe("other"); // its test realm
    expect(gameKind("2.5.6.70577", "_classic_era_", "wow_classic_era")).toBe("other"); // not a 1.x game
    expect(gameKind("2.5.6.70577", "_anniversary_")).toBe("tbc"); // TBC Anniversary since 28/10/2026
    expect(gameKind("12.1.5.70391", "_anniversary_")).toBe("other"); // TBC is not ours (28/10/2026)
    expect(gameKind("1.15.8.70000", "_anniversary_", "wow_anniversary")).toBe("other"); // a Classic Anniversary
    expect(gameKind("12.1.7.70493", "_ptr_", "wowt")).toBe("other"); // its test realm is not
    expect(gameKind("2.5.6.70577", "_anniversary_", "wow_anniversary")).toBe("tbc");
    expect(gameKind(null, "_classic_")).toBe("unknown");
    const games = Object.fromEntries(gameFolders(root).map((g) => [g.folder, g]));
    expect(games._forever_).toMatchObject({ game: "forever", product: "wow_forever", version: "1.60.2.71000", addonInstalled: true, files: 1 });
    expect(games._classic_beta_).toMatchObject({ game: "other", version: "1.60.1.70425" });
    expect(games._classic_era_.game).toBe("era");
    expect(games._anniversary_.game).toBe("tbc");
  });

  it("finds _forever_ with any product name, and with no .build.info or .flavor.info", () => {
    const classic = makeInstall(join(dir, "a"), "wow_classic");
    expect(gameFolders(classic).find((g) => g.folder === "_forever_")).toMatchObject({ game: "forever", product: "wow_classic" });
    const bare = join(dir, "b", "World of Warcraft");
    const sv = join(bare, "_forever_", "WTF", "Account", "ACC1", "SavedVariables");
    mkdirSync(sv, { recursive: true });
    writeFileSync(join(sv, "AuctionDetonator.lua"), "AUCTIONDETONATOR_DB = {}");
    expect(gameFolders(bare)).toEqual([expect.objectContaining({ folder: "_forever_", game: "forever", product: null, version: null })]);
    expect(findSavedVariables(join(bare, "_forever_", "WTF")).map((f) => f.flavor)).toEqual(["_forever_"]);
    expect(guessWowRoot([join(dir, "missing"), bare], () => "")).toBe(bare);
  });

  it("reads only the WoW: Forever, TBC and Classic Era files: the beta folder next to it is never read", () => {
    const root = makeInstall();
    expect(findSavedVariables(join(root, "_forever_")).map((f) => f.flavor).sort()).toEqual(["_anniversary_", "_classic_era_", "_forever_"]);
    expect(findSavedVariables(root, true).map((f) => `${f.flavor}:${f.game}`).sort())
      .toEqual(["_anniversary_:tbc", "_classic_beta_:other", "_classic_era_:era", "_forever_:forever"]);
    const era = join(root, "_classic_era_", "WTF", "Account", "ACC1", "SavedVariables", "AuctionDetonator.lua");
    expect(isAllowedFile(join(root, "_forever_"), era)).toBe(true); // a Classic Era file (29/10/2026)
  });

  it("prefers the install with a WoW: Forever folder (an old one with only the beta loses)", () => {
    const old = join(dir, "c", "World of Warcraft");
    mkdirSync(join(old, "_classic_beta_", "WTF"), { recursive: true });
    writeFileSync(join(old, "_classic_beta_", ".flavor.info"), ["Product Flavor!STRING:0", "wow_classic_beta", ""].join(CRLF));
    const root = makeInstall(join(dir, "d"));
    expect(guessWowRoot([old, root], () => "")).toBe(root);
    expect(guessWowRoot([old, root], () => old)).toBe(root); // also over the registry
    expect(guessWowRoot([old], () => "")).toBe(old); // nothing better: still the install
  });

  it("reads the install path the Battle.net launcher wrote in the registry", () => {
    const root = makeInstall();
    const answer = ["", "HKEY_LOCAL_MACHINE\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\World of Warcraft",
      `    InstallPath    REG_SZ    ${join(root, "_anniversary_")}\\`, ""].join(CRLF);
    const ran: string[] = [];
    expect(registryWowRoot(((file: string) => { ran.push(file); return answer; }) as never)).toBe(root);
    expect(registryWowRoot((() => { throw new Error("no key"); }) as never)).toBe("");
    // Always Windows' own reg.exe by its full path, never a "reg" found in the PATH.
    expect(ran[0]).toMatch(/^[A-Za-z]:\\.*\\System32\\reg\.exe$/i);
    expect(regExe("D:\\Win")).toBe("D:\\Win\\System32\\reg.exe");
    expect(regExe("")).toBe("C:\\Windows\\System32\\reg.exe");
    expect(regExe("relative")).toBe("C:\\Windows\\System32\\reg.exe");
  });
});
