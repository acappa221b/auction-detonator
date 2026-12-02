import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Contribution } from "@apedo/shared";
import type { CloudClient } from "../src/main/cloud/client";
import { enqueueContribution, mergeContributions, MIN_UPLOAD_GAP_SECONDS, outboxCounts, Uploader } from "../src/main/cloud/outbox";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { Logger } from "../src/main/logger";

const NOW = 1_790_000_000;
let dir: string;
let db: Database;
let logger: Logger;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-batch-"));
  db = openDatabase(":memory:");
  migrate(db);
  logger = new Logger({ dir: join(dir, "logs") });
});
afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

const scan = (id: string, at: number, items: Contribution["items"], market = "forever:US:pvp:Horde"): Contribution =>
  ({ v: 1, id, market, scannedAt: at, kind: "search", items });

describe("uploads in batches", () => {
  it("several scans of one market become one upload with the newest price of each item", () => {
    const merged = mergeContributions([
      scan("scan000001", NOW - 600, [[2589, 100, 5, NOW - 600], [2592, 50, 2, NOW - 600]]),
      scan("scan000002", NOW, [[2589, 120, 9, NOW]]),
      scan("scan000003", NOW - 5 * 3600, [[14047, 1, 1, NOW - 5 * 3600]]), // too old for the newest scan time
    ]);
    expect(merged.id).toBe("scan000002");
    expect(merged.scannedAt).toBe(NOW);
    expect(merged.items.sort((a, b) => a[0] - b[0])).toEqual([[2589, 120, 9, NOW], [2592, 50, 2, NOW - 600]]);
  });

  it("one upload per market at most every minute; the scans meanwhile wait and go together", async () => {
    const uploads: Array<{ path: string; c: Contribution }> = [];
    const client = {
      auth: { token: async () => ({ idToken: "t", uid: "U1" }) },
      async upload(path: string, body: Uint8Array) { uploads.push({ path, c: JSON.parse(gunzipSync(body).toString()) }); },
    } as unknown as CloudClient;
    let now = NOW;
    const uploader = new Uploader(db, client, logger, () => now);
    enqueueContribution(db, scan("scan000001", now, [[2589, 100, 5, now]]), now);
    enqueueContribution(db, scan("scan000002", now, [[2592, 50, 2, now]]), now);
    expect((await uploader.runOnce()).sent).toBe(1);
    expect(uploads).toHaveLength(1);
    expect(uploads[0].c.items).toHaveLength(2);
    expect(outboxCounts(db)).toMatchObject({ sent: 2, pending: 0 });

    now += 30;
    enqueueContribution(db, scan("scan000003", now, [[2589, 110, 5, now]]), now);
    expect((await uploader.runOnce()).sent).toBe(0); // too soon: waits
    now += MIN_UPLOAD_GAP_SECONDS;
    expect((await uploader.runOnce()).sent).toBe(1);
    expect(uploads[1].path).toBe("incoming/U1/scan000003.json.gz");
  });

  it("two scans 90 seconds apart leave as two uploads (right after /reload)", async () => {
    expect(MIN_UPLOAD_GAP_SECONDS).toBe(60);
    const uploads: string[] = [];
    const client = {
      auth: { token: async () => ({ idToken: "t", uid: "U1" }) },
      async upload(path: string) { uploads.push(path); },
    } as unknown as CloudClient;
    let now = NOW;
    const uploader = new Uploader(db, client, logger, () => now);
    enqueueContribution(db, scan("scan000001", now, [[2589, 100, 5, now]]), now);
    expect((await uploader.runOnce()).sent).toBe(1);
    now += 90;
    enqueueContribution(db, scan("scan000002", now, [[2589, 110, 5, now]]), now);
    expect((await uploader.runOnce()).sent).toBe(1);
    expect(uploads).toEqual(["incoming/U1/scan000001.json.gz", "incoming/U1/scan000002.json.gz"]);
  });
});
