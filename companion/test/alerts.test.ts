import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AlertService, findItems } from "../src/main/alerts";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";
import { Logger } from "../src/main/logger";
import { DEFAULT_SETTINGS } from "../src/main/settings";
import type { Settings } from "../src/common/api";

const NOW = 1_760_000_000;
let db: Database;
let dir: string;
let shown: Array<[string, string]>;
let settings: Settings;
let clock: number;
let hour: number;

function file(extraLedger = ""): string {
  return `
AUCTIONDETONATOR_DB = {
["markets"] = { ["US:pvp:Alliance"] = { ["items"] = { [2589] = { ["m"] = 90, ["t"] = ${NOW - 60}, ["q"] = 300 } } } },
["names"] = { ["locale"] = "enUS", ["map"] = { [2589] = "Linen Cloth", [2592] = "Wool Cloth" } },
}
AUCTIONDETONATOR_ACCOUNT = { ["chars"] = { ["A"] = { ["name"] = "Ann",
  ["ledger"] = { ["entries"] = {
    { ["t"] = ${NOW - 9000}, ["k"] = "sold", ["n"] = "Wool Cloth", ["q"] = 20, ["g"] = 500, ["u"] = "old00001" },
    ${extraLedger}
  } },
  ["mail"] = { ["at"] = ${NOW}, ["count"] = 2, ["gold"] = 0, ["soonest"] = ${NOW + 86400} },
} } }
`;
}

function read(text: string, path: string): void {
  const r = ingestFile(db, { path, account: "A", gameFolder: "_classic_" }, { read: () => Buffer.from(text), now: () => clock });
  expect(r.status, r.error).toBe("ok");
}

function service(): AlertService {
  return new AlertService(db, new Logger({ dir: join(dir, "logs") }), () => settings,
    { supported: () => true, show: (title, body) => shown.push([title, body]) }, () => clock, () => hour);
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-alerts-"));
  db = openDatabase(":memory:");
  migrate(db);
  shown = [];
  settings = { ...DEFAULT_SETTINGS, language: "en" };
  clock = NOW * 1000;
  hour = 12;
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

describe("alert service", () => {
  it("old mail never fires; new mail does, once, with a Windows notification", () => {
    read(file(), "a.lua");
    const a = service();
    a.addRule({ kind: "sold", itemId: null, itemName: null, threshold: null, percent: null, days: null, cooldownMinutes: 60, enabled: true });
    expect(a.state().log).toHaveLength(0); // the sale from before the rule is old news
    clock += 60_000;
    read(file(`{ ["t"] = ${NOW + 30}, ["k"] = "sold", ["n"] = "Linen Cloth", ["q"] = 10, ["g"] = 900, ["u"] = "new00001" },`), "b.lua");
    const fired = a.check();
    expect(fired).toHaveLength(1);
    expect(shown).toEqual([["Sold: Linen Cloth", "Ann sold 10 for 9s 0c."]]);
    expect(a.check()).toHaveLength(0); // nothing new
    const state = a.state();
    expect(state.unread).toBe(1);
    expect(state.log[0]).toMatchObject({ kind: "sold", itemId: 2589, delivery: "shown", vars: { item: "Linen Cloth", quantity: 10 } });
    expect(a.markRead().unread).toBe(0);
  });

  it("a price rule fires once per scan; quiet hours and the switch keep Windows silent", () => {
    read(file(), "a.lua");
    const a = service();
    hour = 23;
    settings = { ...settings, quietStart: 22, quietEnd: 7 };
    a.addRule({ kind: "price_below", itemId: 2589, itemName: "Linen Cloth", threshold: 100, percent: null, days: null, cooldownMinutes: 5, enabled: true });
    expect(a.state().log[0]).toMatchObject({ kind: "price_below", delivery: "silenced" });
    expect(shown).toHaveLength(0);
    clock += 10 * 60_000;
    expect(a.check()).toHaveLength(0); // the same scan is the same news
    settings = { ...settings, quietStart: -1, quietEnd: -1, alertsEnabled: false };
    a.addRule({ kind: "mail_expiring", itemId: null, itemName: null, threshold: null, percent: null, days: 3, cooldownMinutes: 60, enabled: true });
    expect(a.state().log[0]).toMatchObject({ kind: "mail_expiring", delivery: "shown" });
    expect(shown).toHaveLength(0); // notifications off: only the history
  });

  it("the Goblin Manager's switch of a kind turns its rules off (the rules stay)", () => {
    read(file(), "a.lua");
    let mailOn = true;
    const a = new AlertService(db, new Logger({ dir: join(dir, "logs") }), () => settings,
      { supported: () => true, show: (title, body) => shown.push([title, body]) }, () => clock, () => hour, () => undefined,
      (kind) => kind !== "mail_expiring" || mailOn);
    mailOn = false;
    a.addRule({ kind: "mail_expiring", itemId: null, itemName: null, threshold: null, percent: null, days: 3, cooldownMinutes: 60, enabled: true });
    expect(a.state().log).toHaveLength(0);
    expect(a.state().rules).toHaveLength(1);
    mailOn = true;
    expect(a.check()).toHaveLength(1);
  });

  it("refuses an incomplete rule; finds items by name", () => {
    read(file(), "a.lua");
    const a = service();
    expect(() => a.addRule({ kind: "price_below", itemId: null, itemName: null, threshold: 100, percent: null, days: null, cooldownMinutes: 60, enabled: true })).toThrow();
    expect(findItems(db, "lin")).toEqual([{ itemId: 2589, name: "Linen Cloth" }]);
    expect(findItems(db, "l")).toEqual([]);
  });
});
