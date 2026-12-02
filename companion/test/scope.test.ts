import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { financeSummary, listCharacters, rebuildTransactions } from "../src/main/accounting";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { listMarkets } from "../src/main/market";
import { applyScope, currentScope, keepForgotten, listServers, resolveServer, serverKey, setForgotten } from "../src/main/scope";
import type { GameFolder } from "../src/common/api";
import { inventoryView } from "../src/main/stock";

const NOW = 1_790_000_000;
let dir: string;
let db: Database;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-scope-"));
  db = openDatabase(":memory:");
  migrate(db);
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

/** One addon file: one character, one sale, its bags, one market. */
function file(name: string, o: { key: string; char: string; realm: string | null; market: string; sold: number; lastSeen: number; item: number }): string {
  const path = join(dir, `${name}.lua`);
  writeFileSync(path, `
AUCTIONDETONATOR_DB = {
["markets"] = { ["${o.market}"] = { ["items"] = { [${o.item}] = { ["m"] = 500, ["t"] = ${o.lastSeen}, ["q"] = 3 } } } },
}
AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["${o.key}"] = {
  ["name"] = "${o.char}", ["class"] = "DRUID", ["faction"] = "Horde", ["ruleset"] = "normal",
  ${o.realm ? `["realm"] = "${o.realm}",` : ""} ["lastSeen"] = ${o.lastSeen},
  ["inventory"] = { ["bagsAt"] = ${o.lastSeen}, ["bags"] = { [${o.item}] = 4 } },
  ["ledger"] = { ["entries"] = {
    { ["t"] = ${o.lastSeen - 100}, ["k"] = "sold", ["n"] = "Item ${o.item}", ["q"] = 1, ["g"] = ${o.sold}, ["u"] = "led${o.item}abc" },
  } },
} },
}
`);
  return path;
}

describe("servers: the data of each server stays apart", () => {
  // The install: the Forever folder, the old Forever Beta folder (deleted on 26/10/2026: another
  // game now, as gameFolders() says) and an old WoW Classic folder.
  const FOLDERS: GameFolder[] = [
    { folder: "_classic_beta_", product: "wow_classic_beta", version: "1.60.1.70425", game: "other", addonInstalled: true, files: 1 },
    { folder: "_forever_", product: "wow_forever", version: "1.60.2.71000", game: "forever", addonInstalled: true, files: 1 },
    { folder: "_classic_era_", product: "wow_classic_era", version: "1.15.8.65300", game: "other", addonInstalled: false, files: 1 },
  ];

  function load(live = false): void {
    // An old WoW Classic character and a Forever Beta one (an earlier app read them); maybe a Forever one.
    ingestFile(db, { path: file("classic", { key: "Player-4385-0A1B2C3D", char: "Tauren", realm: null, market: "US:normal:Horde", sold: 1000, lastSeen: NOW - 86_400 * 200, item: 1111 }), account: "ACC", gameFolder: "_classic_era_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("beta", { key: "Player-4618-00D80954", char: "Bubbledude", realm: "ClassicBetaPvE", market: "R110:normal:Horde", sold: 7000, lastSeen: NOW - 60, item: 2222 }), account: "ACC", gameFolder: "_classic_beta_" }, { now: () => NOW * 1000 });
    if (live) {
      ingestFile(db, { path: file("live", { key: "Player-5000-0000AAAA", char: "Novato", realm: "Doomhowl", market: "US:normal:Horde", sold: 300, lastSeen: NOW - 86_400, item: 3333 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    }
    rebuildTransactions(db, () => NOW * 1000);
  }

  it("only Forever: the beta and other games never show", () => {
    load(true);
    const servers = listServers(db, FOLDERS);
    expect(servers.map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve"]);
    expect(servers[0]).toMatchObject({ realms: ["PvE"] }); // a Forever realm: its kind, never its inner name
    expect(servers[0].characters.map((c) => c.name)).toEqual(["Novato"]);
    expect(servers[1]).toMatchObject({ game: "forever", realm: null, rules: "pve", realms: ["PvE"] });
    expect(serverKey("_x_")).toBe("_x_");
    // Also when the folder info is old (it still says "forever") or the folders are not on disk.
    const stale = FOLDERS.map((f) => (f.folder === "_classic_beta_" ? { ...f, game: "forever" as const } : f));
    expect(listServers(db, stale).map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve"]);
    expect(listServers(db, []).map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve"]);
    expect(listServers(db, [{ folder: "_ptr_", product: null, version: null, game: "unknown", addonInstalled: true, files: 1 }])
      .map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve"]);
  });

  it("a character removed in Settings leaves the server list and every screen; played again, it comes back", () => {
    load(true);
    ingestFile(db, { path: file("alt", { key: "Player-5000-0000BBBB", char: "Deleted", realm: "Doomhowl", market: "US:normal:Horde", sold: 50, lastSeen: NOW - 86_400 * 3, item: 4444 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    rebuildTransactions(db, () => NOW * 1000);
    applyScope(db, "", FOLDERS);
    expect(listServers(db, FOLDERS)[0].characters.map((c) => c.name)).toEqual(["Deleted", "Novato"]);
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Deleted", "Novato"]);
    // Removed: off the server list and off every screen (in_scope), on every server.
    setForgotten(db, ["Player-5000-0000BBBB"]);
    applyScope(db, "", FOLDERS);
    expect(listServers(db, FOLDERS)[0].characters.map((c) => c.name)).toEqual(["Novato"]);
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Novato"]);
    applyScope(db, "*", FOLDERS);
    expect(listCharacters(db, true).map((c) => c.name)).not.toContain("Deleted");
    // It stays removed while the game has not seen it since; seen again, it comes back.
    const removedAt = (NOW - 3600) * 1000;
    expect(keepForgotten(db, { "Player-5000-0000BBBB": { at: removedAt, name: "Deleted" } })).toHaveProperty(["Player-5000-0000BBBB"]);
    ingestFile(db, { path: file("alt2", { key: "Player-5000-0000BBBB", char: "Deleted", realm: "Doomhowl", market: "US:normal:Horde", sold: 60, lastSeen: NOW - 60, item: 4445 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    expect(keepForgotten(db, { "Player-5000-0000BBBB": { at: removedAt, name: "Deleted" } })).toEqual({});
    setForgotten(db, []);
  });

  it("not picked yet: the Forever folder; a beta picked before never comes back", () => {
    load();
    expect(resolveServer(db, "", FOLDERS)).toBe("-"); // only the beta's and another game's data: nothing
    expect(resolveServer(db, "_classic_beta_", FOLDERS)).toBe("-");
    load(true);
    expect(resolveServer(db, "", FOLDERS)).toBe("_forever_");
    expect(resolveServer(db, "_classic_beta_", FOLDERS)).toBe("_forever_");
    expect(resolveServer(db, "_classic_era_", FOLDERS)).toBe("_forever_"); // never another game
  });

  it("every screen shows only the Forever folder", () => {
    load(true);
    const all = { from: null, to: null, character: null };
    expect(financeSummary(db, all).income.total).toBe(8300); // no scope yet: everything

    expect(applyScope(db, "_classic_beta_", FOLDERS)).toBe("_forever_");
    expect(currentScope(db)).toBe("_forever_");
    expect(financeSummary(db, all).income.total).toBe(300);
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Novato"]);
    expect(listCharacters(db).length).toBe(3); // the accounting still knows every name
    expect(inventoryView(db).owners.map((o) => o.name)).toEqual(["Novato"]);
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:normal:Horde"]);
  });

  it("only the beta's or other games' characters: nothing shows", () => {
    load();
    applyScope(db, "", FOLDERS);
    expect(financeSummary(db, { from: null, to: null, character: null }).income.total).toBe(0);
    expect(inventoryView(db).owners).toHaveLength(0);
    expect(listMarkets(db)).toHaveLength(0);
    expect(listServers(db, FOLDERS)).toHaveLength(0);
  });

  it("a file read before version 0.4 is read again to learn its server", () => {
    const path = file("live", { key: "Player-5000-0000AAAA", char: "Novato", realm: "Doomhowl", market: "US:normal:Horde", sold: 300, lastSeen: NOW, item: 3333 });
    ingestFile(db, { path, account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    migrate(db, 9); // like a database of version 0.3.0: no servers
    migrate(db);
    expect(listServers(db, FOLDERS)).toHaveLength(0);
    const again = ingestFile(db, { path, account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    expect(again.status).toBe("ok");
    expect(again.added).toBe(0); // nothing twice
    expect(listServers(db, FOLDERS).map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve"]);
    // A folder removed in Settings: its characters leave the picker, and nothing is shown.
    expect(listServers(db, FOLDERS, ["_forever_"])).toHaveLength(0);
  });
});

describe("Classic Era (29/10/2026): the game at the top, then the realm (Hardcore is one more realm)", () => {
  const FOLDERS: GameFolder[] = [
    { folder: "_forever_", product: "wow_forever", version: "1.60.2.71000", game: "forever", addonInstalled: true, files: 1 },
    { folder: "_classic_era_", product: "wow_classic_era", version: "1.15.9.70576", game: "era", addonInstalled: true, files: 1 },
    { folder: "_classic_era_ptr_", product: "wow_classic_era_ptr", version: "1.15.9.70600", game: "other", addonInstalled: true, files: 1 },
  ];

  function load(): void {
    ingestFile(db, { path: file("forever", { key: "Player-5000-0000AAAA", char: "Novato", realm: "Doomhowl", market: "US:normal:Horde", sold: 300, lastSeen: NOW - 86_400, item: 3333 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("hardcore", { key: "Player-5826-0AAAAAAA", char: "Cuidadoso", realm: "Doomhowl", market: "US:era:Doomhowl:Horde", sold: 4000, lastSeen: NOW - 60, item: 4444 }), account: "ACC", gameFolder: "_classic_era_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("whitemane", { key: "Player-4395-0BBBBBBB", char: "Veterano", realm: "Whitemane", market: "US:era:Whitemane:Alliance", sold: 900, lastSeen: NOW - 120, item: 5555 }), account: "ACC2", gameFolder: "_classic_era_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("eraptr", { key: "Player-9998-0CCCCCCC", char: "Tester", realm: "PTR", market: "US:era:PTR:Horde", sold: 9, lastSeen: NOW, item: 6666 }), account: "ACC", gameFolder: "_classic_era_ptr_" }, { now: () => NOW * 1000 });
    rebuildTransactions(db, () => NOW * 1000);
  }

  it("lists Forever and Classic Era, and each Era realm right after its folder; never the PTR", () => {
    load();
    const servers = listServers(db, FOLDERS);
    expect(servers.map((s) => s.key)).toEqual(["_classic_era_", "_classic_era_|Doomhowl", "_classic_era_|Whitemane", "_forever_", "_forever_|rules:pve"]);
    expect(servers[0]).toMatchObject({ game: "era", realm: null });
    expect(servers[1]).toMatchObject({ game: "era", realm: "Doomhowl" });
  });

  it("one Era realm shows only its characters and its auction house", () => {
    load();
    const all = { from: null, to: null, character: null };
    expect(applyScope(db, "_classic_era_", FOLDERS)).toBe("_classic_era_");
    expect(financeSummary(db, all).income.total).toBe(4900);
    expect(applyScope(db, "_classic_era_|Doomhowl", FOLDERS)).toBe("_classic_era_|Doomhowl");
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Cuidadoso"]);
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:era:Doomhowl:Horde"]);
    // A Forever character on a realm of the same name stays in Forever.
    expect(applyScope(db, "_forever_", FOLDERS)).toBe("_forever_");
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:normal:Horde"]);
  });
});

describe("WoW: Forever (05/11/2026): the game at the top, then the kind of realm", () => {
  const FOLDERS: GameFolder[] = [
    { folder: "_forever_", product: "wow_forever", version: "1.60.2.71000", game: "forever", addonInstalled: true, files: 1 },
  ];

  /** Novato on a PvE realm, Lutador on a PvP one, Bardo on an RP-PvP one (the game's inner realm names). */
  function load(): void {
    ingestFile(db, { path: file("pve", { key: "Player-5000-0000AAAA", char: "Novato", realm: "CAMWOWUS2Realm7PvE", market: "US:normal:Horde", sold: 300, lastSeen: NOW - 60, item: 3333 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    const pvp = file("pvp", { key: "Player-5001-0000BBBB", char: "Lutador", realm: "CAMWOWUS2Realm3PvP", market: "US:pvp:Horde", sold: 700, lastSeen: NOW - 120, item: 4444 });
    writeFileSync(pvp, readFileSync(pvp, "utf8").replace('["ruleset"] = "normal"', '["ruleset"] = "pvp"'));
    ingestFile(db, { path: pvp, account: "ACC2", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    const rppvp = file("rppvp", { key: "Player-5002-0000CCCC", char: "Bardo", realm: "CAMWOWUS2Realm9RPPvP", market: "US:pvp:Alliance", sold: 50, lastSeen: NOW - 180, item: 5555 });
    writeFileSync(rppvp, readFileSync(rppvp, "utf8").replace('["ruleset"] = "normal"', '["ruleset"] = "pvp"'));
    ingestFile(db, { path: rppvp, account: "ACC3", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    rebuildTransactions(db, () => NOW * 1000);
  }

  it("lists each kind right after the folder, by its name, never the realm's inner name", () => {
    load();
    const servers = listServers(db, FOLDERS);
    expect(servers.map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pve", "_forever_|rules:pvp", "_forever_|rules:rppvp"]);
    expect([...servers[0].realms].sort()).toEqual(["PvE", "PvP", "RP-PvP"]);
    expect(servers[3]).toMatchObject({ rules: "rppvp", realm: null });
  });

  it("one kind shows only its characters and its auction houses", () => {
    load();
    const all = { from: null, to: null, character: null };
    expect(applyScope(db, "_forever_", FOLDERS)).toBe("_forever_");
    expect(financeSummary(db, all).income.total).toBe(1050);
    expect(applyScope(db, "_forever_|rules:pve", FOLDERS)).toBe("_forever_|rules:pve");
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Novato"]);
    expect(financeSummary(db, all).income.total).toBe(300);
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:normal:Horde"]);
    expect(applyScope(db, "_forever_|rules:pvp", FOLDERS)).toBe("_forever_|rules:pvp");
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Lutador"]);
    // RP-PvP shares the PvP auction houses in the addon (its market key says "pvp").
    expect(applyScope(db, "_forever_|rules:rppvp", FOLDERS)).toBe("_forever_|rules:rppvp");
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Bardo"]);
    expect(listMarkets(db).map((m) => m.key).sort()).toEqual(["US:pvp:Alliance", "US:pvp:Horde"]);
  });
});

describe("TBC (28/10/2026): the game at the top, then the realm", () => {
  const FOLDERS: GameFolder[] = [
    { folder: "_forever_", product: "wow_forever", version: "1.60.2.71000", game: "forever", addonInstalled: true, files: 1 },
    { folder: "_anniversary_", product: "wow_anniversary", version: "2.5.6.70577", game: "tbc", addonInstalled: true, files: 1 },
    { folder: "_ptr_", product: "wowt", version: "12.1.7.70493", game: "other", addonInstalled: true, files: 1 },
  ];

  function load(): void {
    ingestFile(db, { path: file("forever", { key: "Player-5000-0000AAAA", char: "Novato", realm: "Doomhowl", market: "US:normal:Horde", sold: 300, lastSeen: NOW - 86_400, item: 3333 }), account: "ACC", gameFolder: "_forever_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("azralon", { key: "Player-3209-0AAAAAAA", char: "Maiadazor", realm: "Dreamscythe", market: "US:tbc:Dreamscythe:Horde", sold: 5000, lastSeen: NOW - 60, item: 4444 }), account: "ACC", gameFolder: "_anniversary_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("gallywix", { key: "Player-3208-0BBBBBBB", char: "Goblinho", realm: "Nightslayer", market: "US:tbc:Nightslayer:Alliance", sold: 700, lastSeen: NOW - 120, item: 5555 }), account: "ACC2", gameFolder: "_anniversary_" }, { now: () => NOW * 1000 });
    ingestFile(db, { path: file("ptr", { key: "Player-9999-0CCCCCCC", char: "Tester", realm: "PTR", market: "US:PTR", sold: 9, lastSeen: NOW, item: 6666 }), account: "ACC", gameFolder: "_ptr_" }, { now: () => NOW * 1000 });
    rebuildTransactions(db, () => NOW * 1000);
  }

  it("lists Forever and TBC, and each TBC realm right after its folder; never the PTR", () => {
    load();
    const servers = listServers(db, FOLDERS);
    expect(servers.map((s) => s.key)).toEqual(["_anniversary_", "_anniversary_|Dreamscythe", "_anniversary_|Nightslayer", "_forever_", "_forever_|rules:pve"]);
    expect(servers[0]).toMatchObject({ game: "tbc", realm: null });
    expect(servers[1]).toMatchObject({ game: "tbc", realm: "Dreamscythe" });
    expect(servers[3]).toMatchObject({ game: "forever", realm: null });
    expect(resolveServer(db, "", FOLDERS)).toBe("_anniversary_"); // the newest game, every realm
  });

  it("TBC with every realm, one realm, or Forever: each screen shows only those characters", () => {
    load();
    const all = { from: null, to: null, character: null };
    expect(applyScope(db, "_anniversary_", FOLDERS)).toBe("_anniversary_");
    expect(financeSummary(db, all).income.total).toBe(5700);
    expect(listMarkets(db).map((m) => m.key).sort()).toEqual(["US:tbc:Dreamscythe:Horde", "US:tbc:Nightslayer:Alliance"]);

    expect(applyScope(db, "_anniversary_|Dreamscythe", FOLDERS)).toBe("_anniversary_|Dreamscythe");
    expect(financeSummary(db, all).income.total).toBe(5000);
    expect(listCharacters(db, true).map((c) => c.name)).toEqual(["Maiadazor"]);
    expect(inventoryView(db).owners.map((o) => o.name)).toEqual(["Maiadazor"]);
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:tbc:Dreamscythe:Horde"]);

    expect(applyScope(db, "_forever_", FOLDERS)).toBe("_forever_");
    expect(financeSummary(db, all).income.total).toBe(300);
    expect(listMarkets(db).map((m) => m.key)).toEqual(["US:normal:Horde"]);
  });
});
