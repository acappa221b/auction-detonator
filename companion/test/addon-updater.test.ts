import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { AddonUpdater, compareAddonVersions, installedAddonVersion, readPackage, removeOldFolders } from "../src/main/addon-updater";
import { Logger } from "../src/main/logger";
import { addonPlaces, gameFolders } from "../src/main/wow";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-addonupd-"));
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

function pkg(version: string, files: Record<string, string>): Buffer {
  const encoded = Object.fromEntries(Object.entries(files).map(([k, v]) => [k, Buffer.from(v).toString("base64")]));
  return gzipSync(JSON.stringify({ v: 1, name: "AuctionDetonator", version, files: encoded }));
}

describe("updating the addon from the Companion", () => {
  it("removes the folders of the old name, only our own real folders", () => {
    const addons = join(dir, "AddOns");
    const folder = (name: string, toc: string): void => {
      mkdirSync(join(addons, name), { recursive: true });
      writeFileSync(join(addons, name, `${name}.toc`), toc);
    };
    folder("Auctionatorpedo", "## Interface: 16001\n## Title: AuctionaTorpedo\n");
    folder("AuctionatorpedoData", "## Interface: 16001\n## Title: Auction Detonator Data\n");
    expect(removeOldFolders(addons).sort()).toEqual(["Auctionatorpedo", "AuctionatorpedoData"]);
    expect(existsSync(join(addons, "Auctionatorpedo"))).toBe(false);
    folder("Auctionatorpedo", "## Interface: 16001\n## Title: Someone else\n");
    expect(removeOldFolders(addons)).toEqual([]);
    expect(existsSync(join(addons, "Auctionatorpedo"))).toBe(true);
  });

  it("compares addon versions; a release beats its beta", () => {
    expect(compareAddonVersions("0.9.4-beta", "0.9.3-beta")).toBe(1);
    expect(compareAddonVersions("v0.9.4", "0.9.4-beta")).toBe(1);
    expect(compareAddonVersions("0.9.4-beta", "0.9.4-beta")).toBe(0);
    expect(compareAddonVersions("0.10.0", "0.9.9")).toBe(1);
  });

  it("the release script's package is read back, and unsafe names are refused", () => {
    const out = join(dir, "addon.json.gz");
    execFileSync("node", [join(__dirname, "..", "..", ".github", "scripts", "publish-addon-update.cjs"), "--pack", "0.9.4-beta",
      join(__dirname, "..", "..", "AuctionDetonator"), out]);
    const read = readPackage(readFileSync(out));
    expect(read.version).toBe("0.9.4-beta");
    expect(read.files.has("AuctionDetonator.toc")).toBe(true);
    expect(read.files.has("Core/Compat.lua")).toBe(true);
    expect(() => readPackage(pkg("1.0.0", { "AuctionDetonator.toc": "x", "../evil.lua": "x" }))).toThrow(/unsafe/);
    expect(() => readPackage(pkg("1.0.0", { "a.lua": "x" }))).toThrow(/TOC/);
  });

  it("installs a newer version where an older one is, never over a development copy nor into the beta", async () => {
    const root = join(dir, "World of Warcraft");
    const addons = (folder: string) => join(root, folder, "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addons("_forever_"), { recursive: true });
    writeFileSync(join(root, "_forever_", ".flavor.info"), "Product Flavor!STRING:0\nwow_forever\n");
    writeFileSync(join(addons("_forever_"), "AuctionDetonator.toc"), "## Version: v0.9.3-beta\n");
    writeFileSync(join(addons("_forever_"), "Old.lua"), "old");
    mkdirSync(addons("_classic_"), { recursive: true }); // game unknown, a developer's junction
    writeFileSync(join(addons("_classic_"), "AuctionDetonator.toc"), "## Version: @project-version@\n");
    // The Forever Beta folder (its server was deleted on 26/10/2026): another game, never written.
    mkdirSync(addons("_classic_beta_"), { recursive: true });
    writeFileSync(join(root, "_classic_beta_", ".flavor.info"), "Product Flavor!STRING:0\nwow_classic_beta\n");
    writeFileSync(join(addons("_classic_beta_"), "AuctionDetonator.toc"), "## Version: v0.9.3-beta\n");
    const data = pkg("0.9.4-beta", { "AuctionDetonator.toc": "## Version: v0.9.4-beta\n", "Core/New.lua": "new" });
    const latest = { version: "0.9.4-beta", file: "AuctionDetonator-0.9.4-beta.json.gz", size: data.length, sha512: createHash("sha512").update(data).digest("hex") };
    const fetchFn = (async (url: string) => {
      if (url.includes("latest.json")) return new Response(JSON.stringify(latest));
      return new Response(data);
    }) as unknown as typeof fetch;
    const games = gameFolders(root);
    expect(games.find((g) => g.folder === "_classic_beta_")?.game).toBe("other");
    const updater = new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }), places: () => addonPlaces(root, [], [], () => ""), allowed: () => true, auto: () => true, fetchFn, onInstalled: (f) => installed.push(...f) });
    const installed: string[] = [];
    const status = await updater.check();
    expect(status.error).toBeNull();
    expect(installed).toEqual([join(root, "_forever_")]);
    expect(installedAddonVersion(addons("_forever_"))).toBe("0.9.4-beta");
    expect(existsSync(join(addons("_forever_"), "Core", "New.lua"))).toBe(true);
    expect(existsSync(join(addons("_forever_"), "Old.lua"))).toBe(false); // the whole folder is the new one
    expect(readFileSync(join(addons("_classic_"), "AuctionDetonator.toc"), "utf8")).toContain("@project-version@");
    expect(installedAddonVersion(addons("_classic_beta_"))).toBe("0.9.3-beta");
    expect(status.installed.map(({ folder, version, dev }) => ({ folder, version, dev })))
      .toEqual([{ folder: "_classic_", version: null, dev: true }, { folder: "_forever_", version: "0.9.4-beta", dev: false }]);
    expect(status.targets).toEqual([]);
    expect(await updater.install()).toEqual([]); // the button never writes into the beta either
    expect(existsSync(join(addons("_classic_beta_"), "Core"))).toBe(false);
  });

  it("the Updates button installs into a WoW: Forever folder without the addon; never the beta", async () => {
    const root = join(dir, "World of Warcraft");
    mkdirSync(join(root, "_forever_"), { recursive: true });
    mkdirSync(join(root, "_classic_beta_"), { recursive: true }); // the old beta folder, no addon
    const data = pkg("0.9.5-beta", { "AuctionDetonator.toc": "## Version: v0.9.5-beta\n" });
    const latest = { version: "0.9.5-beta", file: "AuctionDetonator-0.9.5-beta.json.gz", size: data.length, sha512: createHash("sha512").update(data).digest("hex") };
    const fetchFn = (async (url: string) => url.includes("latest.json") ? new Response(JSON.stringify(latest)) : new Response(data)) as unknown as typeof fetch;
    const updater = new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }), places: () => addonPlaces(root, [], [], () => ""), allowed: () => true, auto: () => false, fetchFn });
    const checked = await updater.check();
    expect(checked.targets).toEqual([join(root, "_forever_")]); // auto off: waits for the button; never the beta
    expect(existsSync(join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator"))).toBe(false);
    expect(await updater.install()).toEqual([join(root, "_forever_")]);
    expect(installedAddonVersion(join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator"))).toBe("0.9.5-beta");
    expect(existsSync(join(root, "_classic_beta_", "Interface"))).toBe(false);
  });

  // Owner's decision of 29/10/2026: every game folder the addon works in, kept up to date by itself.
  function threeGames(): { root: string; addon: (folder: string) => string } {
    const root = join(dir, "World of Warcraft");
    const addon = (folder: string): string => join(root, folder, "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(join(root, "_forever_"), { recursive: true }); // no addon yet
    mkdirSync(addon("_anniversary_"), { recursive: true });
    writeFileSync(join(addon("_anniversary_"), "AuctionDetonator.toc"), "## Version: v0.13.0-beta\n"); // an older copy
    mkdirSync(join(root, "_classic_era_"), { recursive: true }); // no addon yet
    mkdirSync(join(root, "_classic_era_ptr_"), { recursive: true }); // a test realm: never
    return { root, addon };
  }

  function updaterFor(root: string, files: Record<string, string>, games?: string[]): AddonUpdater {
    const data = pkg("0.15.0-beta", files);
    const latest = { version: "0.15.0-beta", file: "AuctionDetonator-0.15.0-beta.json.gz", size: data.length, sha512: createHash("sha512").update(data).digest("hex"), games };
    const fetchFn = (async (url: string) => url.includes("latest.json") ? new Response(JSON.stringify(latest)) : new Response(data)) as unknown as typeof fetch;
    return new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }), places: () => addonPlaces(root, [], [], () => ""), allowed: () => true, auto: () => true, fetchFn });
  }

  const ALL_TOCS = {
    "AuctionDetonator.toc": "## Version: v0.15.0-beta\n",
    "AuctionDetonator_TBC.toc": "## Interface: 20506\n",
    "AuctionDetonator_Vanilla.toc": "## Interface: 11509\n",
  };

  it("auto: installs into every WoW: Forever, TBC and Classic Era folder at once, never a PTR", async () => {
    const { root, addon } = threeGames();
    const status = await updaterFor(root, ALL_TOCS, ["forever", "tbc", "era"]).check();
    expect([...status.targets].sort()).toEqual([]); // all done
    for (const folder of ["_forever_", "_anniversary_", "_classic_era_"]) {
      expect(installedAddonVersion(addon(folder))).toBe("0.15.0-beta");
      expect(existsSync(join(addon(folder), "AuctionDetonator_Vanilla.toc"))).toBe(true);
    }
    expect(existsSync(join(root, "_classic_era_ptr_", "Interface"))).toBe(false);
    expect(status.error).toBeNull();
  });

  it("a version that does not work in a game never goes into its folder", async () => {
    const { root, addon } = threeGames();
    // latest.json says so: Classic Era is not even a target.
    const listed = updaterFor(root, { "AuctionDetonator.toc": ALL_TOCS["AuctionDetonator.toc"], "AuctionDetonator_TBC.toc": "x" }, ["forever", "tbc"]);
    expect([...(await listed.check()).targets]).toEqual([]);
    expect(installedAddonVersion(addon("_anniversary_"))).toBe("0.15.0-beta");
    expect(existsSync(join(root, "_classic_era_", "Interface"))).toBe(false);
  });

  it("an older latest.json (no game list): the package's TOCs tell, and a skipped folder is no error", async () => {
    const { root, addon } = threeGames();
    const status = await updaterFor(root, { "AuctionDetonator.toc": ALL_TOCS["AuctionDetonator.toc"] }).check();
    expect(installedAddonVersion(addon("_forever_"))).toBe("0.15.0-beta");
    expect(installedAddonVersion(addon("_anniversary_"))).toBe("0.13.0-beta"); // no _TBC.toc in it: left as it is
    expect(existsSync(join(root, "_classic_era_", "Interface"))).toBe(false);
    expect(status.error).toBeNull();
    expect(status.targets).toEqual([]); // remembered: the same version is not downloaded again for them
  });

  it("finds the compatible game folders on every WoW install of the PC (29/10/2026)", () => {
    // Settings point at the install on C: (WoW: Forever); Classic Era is in another install, on D:.
    const c = join(dir, "C", "World of Warcraft");
    const d = join(dir, "D", "World of Warcraft");
    mkdirSync(join(c, "_forever_"), { recursive: true });
    mkdirSync(join(c, "_classic_era_"), { recursive: true }); // removed in Settings before 29/10
    mkdirSync(join(d, "_classic_era_", "Interface", "AddOns"), { recursive: true });
    mkdirSync(join(d, "_classic_era_ptr_"), { recursive: true }); // a test realm: never
    mkdirSync(join(d, "_retail_"), { recursive: true });
    writeFileSync(join(d, "_retail_", ".flavor.info"), "Product Flavor!STRING:0\nwow\n");
    writeFileSync(join(d, ".build.info"), "Branch!STRING:0|Version!STRING:0|Product!STRING:0\nus|12.1.5.70575|wow\n");
    const places = addonPlaces(c, ["_classic_era_"], [join(dir, "nowhere"), d, c], () => "");
    expect(places.map((p) => `${p.path}:${p.game}:${p.hidden}`)).toEqual([
      `${join(c, "_classic_era_")}:era:true`, `${join(c, "_forever_")}:forever:false`, `${join(d, "_classic_era_")}:era:false`,
    ]);
    expect(addonPlaces("", [], [d], () => c).map((p) => p.root)).toEqual([c, c, d]); // the registry's install first
  });

  it("the button of one game installs there only, also into a folder removed in Settings", async () => {
    const { root, addon } = threeGames();
    const data = pkg("0.15.0-beta", ALL_TOCS);
    const latest = { version: "0.15.0-beta", file: "AuctionDetonator-0.15.0-beta.json.gz", size: data.length, sha512: createHash("sha512").update(data).digest("hex"), games: ["forever", "tbc", "era"] };
    const fetchFn = (async (url: string) => url.includes("latest.json") ? new Response(JSON.stringify(latest)) : new Response(data)) as unknown as typeof fetch;
    const updater = new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }), places: () => addonPlaces(root, ["_classic_era_"], [], () => ""),
      allowed: () => true, auto: () => true, fetchFn });
    const status = await updater.check(); // auto: every folder but the removed one
    expect(existsSync(join(root, "_classic_era_", "Interface"))).toBe(false);
    expect(status.targets).toEqual([]);
    expect(status.installed.find((i) => i.folder === "_classic_era_")).toMatchObject({ hidden: true, version: null, game: "era" });
    expect(await updater.install([join(root, "_classic_era_")])).toEqual([join(root, "_classic_era_")]);
    expect(installedAddonVersion(addon("_classic_era_"))).toBe("0.15.0-beta");
    expect(await updater.install([join(root, "_somewhere_else_")])).toEqual([]); // only a listed game folder
  });

  it("a package with the wrong SHA-512 is never installed", async () => {
    const root = join(dir, "World of Warcraft");
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Version: v0.9.3-beta\n");
    const data = pkg("0.9.4-beta", { "AuctionDetonator.toc": "x" });
    const fetchFn = (async (url: string) => url.includes("latest.json")
      ? new Response(JSON.stringify({ version: "0.9.4-beta", file: "AuctionDetonator-0.9.4-beta.json.gz", size: data.length, sha512: "0".repeat(128) }))
      : new Response(data)) as unknown as typeof fetch;
    const updater = new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }),
      places: () => addonPlaces(root, [], [], () => ""),
      allowed: () => true, auto: () => true, fetchFn });
    expect((await updater.check()).error).toMatch(/SHA-512/);
    expect(installedAddonVersion(addon)).toBe("0.9.3-beta");
  });

  it("a package bigger than latest.json says is not read past that size", async () => {
    const root = join(dir, "World of Warcraft");
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Version: v0.9.3-beta\n");
    let pulled = 0;
    const endless = () => new Response(new ReadableStream<Uint8Array>({
      pull(controller) {
        pulled += 1;
        if (pulled > 100_000) return controller.close();
        controller.enqueue(new Uint8Array(1024));
      },
    }));
    const fetchFn = (async (url: string) => url.includes("latest.json")
      ? new Response(JSON.stringify({ version: "0.9.4-beta", file: "AuctionDetonator-0.9.4-beta.json.gz", size: 4096, sha512: "0".repeat(128) }))
      : endless()) as unknown as typeof fetch;
    const updater = new AddonUpdater({ bucket: "b", cdn: "", logger: new Logger({ dir: join(dir, "logs") }),
      places: () => addonPlaces(root, [], [], () => ""),
      allowed: () => true, auto: () => true, fetchFn });
    expect((await updater.check()).error).toMatch(/wrong size/);
    expect(pulled).toBeLessThan(20);
    expect(installedAddonVersion(addon)).toBe("0.9.3-beta");
  });
});
