import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { GOBLIN_ALERTS, GOBLIN_DEFAULTS, type TodayRow } from "../../packages/shared/src/goblin";
import { readGoblinCloudFile, type GoblinCloudFile } from "../../packages/shared/src/goblin-cloud";
import type { GoblinState } from "../src/common/api";
import type { CloudClient } from "../src/main/cloud/client";
import { buildGoblinCloud, CloudGoblin, GOBLIN_CLOUD_EVERY_MS, mayExportGoblin } from "../src/main/cloud/goblin";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { Logger } from "../src/main/logger";

let dir: string;
let db: Database;
let logger: Logger;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-goblin-cloud-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
});
afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

const ROW: TodayRow = { action: "buy", itemId: 14047, count: 20, gold: 12_000, reason: "dealFlip", vars: { item: "Runecloth", price: 900, normal: 1400 }, source: "cloud" };

/** A Goblin service with fixed answers (the engine has its own tests). */
function fakeGoblin(today: TodayRow[] = [ROW]) {
  const ready = Object.fromEntries(GOBLIN_ALERTS.map((a) => [a.id, { ready: a.id !== "bestDay", daysLeft: a.id === "bestDay" ? 4 : 0 }])) as GoblinState["ready"];
  return {
    today: () => today,
    state: (): GoblinState => ({ settings: GOBLIN_DEFAULTS, allowed: true, ready, fresh: 1_700_000_000 }),
    summary: () => ({ yesterday: { sold: 2, soldGold: 30_000, undercut: 1, expired: 0 }, events: [], weekGold: 30_000, weeklyGoal: GOBLIN_DEFAULTS.weeklyGoal }),
  };
}

function log(id: number, ruleId: number | null, kind: string, at: number, vars: Record<string, unknown>, delivery = "shown") {
  db.prepare("INSERT INTO alert_log (id, rule_id, kind, key, item_id, vars, at, delivery) VALUES (?, ?, ?, 'k', 14047, ?, ?, ?)")
    .run(id, ruleId, kind, JSON.stringify(vars), at, delivery);
}

function fakeCloud() {
  const files = new Map<string, Uint8Array>();
  const cloud = {
    auth: { token: async () => ({ idToken: "t", uid: "U1" }), status: () => ({ provider: "google" }) },
    async upload(path: string, body: Uint8Array) { files.set(path, body); },
  } as unknown as CloudClient;
  return { cloud, files };
}

const sent = (files: Map<string, Uint8Array>): GoblinCloudFile =>
  readGoblinCloudFile(JSON.parse(gunzipSync(Buffer.from(files.get("private/U1/history/goblin.json.gz")!)).toString("utf8")))!;

describe("the Goblin Manager for the phone (cloud/goblin.ts)", () => {
  it("goes up only with the cloud copy, Google and the cloud open for the account", () => {
    const all = { cloudBackup: true, provider: "google", cloud: true };
    expect(mayExportGoblin(all)).toBe(true);
    expect(mayExportGoblin({ ...all, cloudBackup: false })).toBe(false);
    expect(mayExportGoblin({ ...all, provider: "anonymous" })).toBe(false);
    expect(mayExportGoblin({ ...all, provider: null })).toBe(false);
    expect(mayExportGoblin({ ...all, cloud: false })).toBe(false);
  });

  it("has Today, the Summary, the KPIs, the waiting alerts and only the Goblin's own alerts", () => {
    db.prepare("INSERT INTO characters (key, name) VALUES ('Player-1-0A', 'Grizzlik')").run();
    db.prepare("INSERT INTO mail_summaries (owner, at, letters, gold, soonest) VALUES ('Player-1-0A', 1, 2, 55000, NULL)").run();
    log(1, null, "dealFlip", 100, { item: "Runecloth", price: 900, normal: 1400, gold: 12_000 });
    log(2, 7, "price_below", 200, { item: "Runecloth", price: 900 }); // a rule of the Alerts screen: not the Goblin's
    log(3, null, "dealNpc", 300, { item: "Runecloth" }, "limited"); // never delivered
    log(4, null, "mailGold", 400, {});
    db.prepare("UPDATE alert_log SET vars = '{not json' WHERE id = 4").run();
    const file = buildGoblinCloud(db, fakeGoblin(), () => 42);
    expect(file.generatedAt).toBe(42);
    expect(file.today).toEqual([ROW]);
    expect(file.summary.yesterday.sold).toBe(2);
    expect(file.mail).toEqual({ copper: 55_000, characters: 1 });
    expect(file.idle).toBeNull();
    expect(file.waiting).toEqual({ bestDay: 4 });
    expect(file.log.map((a) => [a.id, a.kind, a.gold])).toEqual([[4, "mailGold", null], [1, "dealFlip", 12_000]]);
    expect(file.fresh).toBe(1_700_000_000);
  });

  it("goes up again only when the content changed, at most every 10 minutes, and never without the gate", async () => {
    const { cloud, files } = fakeCloud();
    let now = 1_000_000;
    let allowed = false;
    let today = [ROW];
    const goblin = new CloudGoblin({ db, cloud, logger, build: () => buildGoblinCloud(db, fakeGoblin(today), () => now), allowed: () => allowed, now: () => now });
    expect(await goblin.flush()).toBe(false); // the free Companion: nothing
    expect(files.size).toBe(0);

    allowed = true;
    expect(await goblin.flush()).toBe(true);
    expect(sent(files).today).toHaveLength(1);

    // a new alert right after: too soon, it waits
    log(1, null, "dealFlip", 100, { item: "Runecloth", gold: 12_000 });
    goblin.changed();
    now += 1000;
    expect(await goblin.flush()).toBe(false);
    // 10 minutes later it goes up
    now += GOBLIN_CLOUD_EVERY_MS;
    expect(await goblin.flush()).toBe(true);
    expect(sent(files).log).toHaveLength(1);

    // nothing new (only the time moved): nothing goes up
    now += GOBLIN_CLOUD_EVERY_MS + 1;
    expect(await goblin.flush()).toBe(false);
    // built a moment ago: not built again before 10 minutes, even with new content
    today = [];
    now += 1000;
    expect(await goblin.flush()).toBe(false);
    now += GOBLIN_CLOUD_EVERY_MS;
    expect(await goblin.flush()).toBe(true);
    expect(sent(files).today).toEqual([]);
  });

  it("tries again on the next flush when the upload fails", async () => {
    let fail = true;
    const files = new Map<string, Uint8Array>();
    const cloud = {
      auth: { token: async () => ({ idToken: "t", uid: "U1" }) },
      async upload(path: string, body: Uint8Array) {
        if (fail) throw new Error("offline");
        files.set(path, body);
      },
    } as unknown as CloudClient;
    const goblin = new CloudGoblin({ db, cloud, logger, build: () => buildGoblinCloud(db, fakeGoblin(), () => 1), allowed: () => true, now: () => 1 });
    await expect(goblin.flush()).rejects.toThrow("offline");
    fail = false;
    expect(await goblin.flush()).toBe(true);
    expect(files.size).toBe(1);
  });
});
