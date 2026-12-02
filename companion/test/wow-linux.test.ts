import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { childPath, defaultRoots, findPath, findSavedVariables, gameFolders, guessWowRoot, linuxRoots } from "../src/main/wow";

let home: string;
beforeEach(() => {
  home = mkdtempSync(join(tmpdir(), "apedo-linux-"));
});
afterEach(() => {
  rmSync(home, { recursive: true, force: true });
});

/** A WoW install with one game folder, as the game writes it. */
function makeWow(root: string, names = { wtf: "WTF", account: "Account", sv: "SavedVariables" }): string {
  const sv = join(root, "_forever_", names.wtf, names.account, "ACCOUNT1", names.sv);
  mkdirSync(sv, { recursive: true });
  writeFileSync(join(sv, "AuctionDetonator.lua"), 'AUCTIONDETONATOR_DB = { ["markets"] = {} }\n');
  return root;
}

/** Windows does not tell upper from lower case: there a path in any case is the same path. */
const disk = (path: string): string => (process.platform === "win32" ? path.toLowerCase() : path);

const WOW = ["drive_c", "Program Files (x86)", "World of Warcraft"];

describe("the WoW folder on Linux (Wine prefixes)", () => {
  it("finds WoW in Lutris, Wine, Bottles and Steam/Proton prefixes", () => {
    const lutris = makeWow(join(home, "Games", "battlenet", ...WOW));
    const wine = makeWow(join(home, ".wine", ...WOW));
    const bottles = makeWow(join(home, ".var", "app", "com.usebottles.bottles", "data", "bottles", "bottles", "Battle-net", ...WOW));
    const steam = makeWow(join(home, ".steam", "steam", "steamapps", "compatdata", "2805730123", "pfx", ...WOW));
    const roots = linuxRoots(home);
    expect(roots).toEqual(expect.arrayContaining([lutris, wine, bottles, steam]));
    expect(roots).toHaveLength(4); // only folders that exist
    expect(guessWowRoot(roots, () => "")).toBe(lutris);
  });

  it("finds nothing in an empty home folder", () => {
    expect(linuxRoots(home)).toEqual([]);
    expect(linuxRoots("")).toEqual([]);
    expect(guessWowRoot(linuxRoots(home), () => "")).toBe("");
  });

  it("Windows keeps its drive letters", () => {
    expect(defaultRoots("win32")).toContain("C:\\Program Files (x86)\\World of Warcraft");
    expect(defaultRoots("win32")).toContain("D:\\World of Warcraft"); // the usual WoW: Forever install
  });

  it("reads the addon file whatever the case of WTF, Account and SavedVariables", () => {
    const root = makeWow(join(home, "wow"), { wtf: "wtf", account: "account", sv: "savedvariables" });
    const files = findSavedVariables(root);
    expect(files).toHaveLength(1);
    expect(disk(files[0].path)).toBe(disk(join(root, "_forever_", "wtf", "account", "ACCOUNT1", "savedvariables", "AuctionDetonator.lua")));
    expect(gameFolders(root)[0]).toMatchObject({ folder: "_forever_", files: 1 });
  });

  it("sees the addon in Interface/Addons as well as Interface/AddOns", () => {
    const root = makeWow(join(home, "wow"));
    const addon = join(root, "_forever_", "Interface", "Addons", "AuctionDetonator");
    mkdirSync(addon, { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n");
    expect(gameFolders(root)[0].addonInstalled).toBe(true);
  });

  it("childPath keeps the name as given when nothing is there", () => {
    expect(childPath(join(home, "missing"), "WTF")).toBe(join(home, "missing", "WTF"));
    mkdirSync(join(home, "Interface"));
    expect(disk(findPath(home, "interface", "AddOns"))).toBe(disk(join(home, "Interface", "AddOns")));
    if (process.platform === "linux") expect(findPath(home, "interface", "AddOns")).toBe(join(home, "Interface", "AddOns"));
  });
});
