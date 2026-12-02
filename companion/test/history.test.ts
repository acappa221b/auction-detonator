import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { readHistoryFile } from "../../packages/shared/src/history";
import { ensureCategories } from "../src/main/accounting";
import type { CloudClient } from "../src/main/cloud/client";
import { buildHistoryFile, CloudHistory, HISTORY_EVERY_MS } from "../src/main/cloud/history";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { Logger } from "../src/main/logger";

let dir: string;
let db: Database;
let logger: Logger;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-history-"));
  db = openDatabase(":memory:");
  migrate(db);
  ensureCategories(db);
  logger = new Logger({ dir: join(dir, "logs") });
});
afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

const DAY = 86_400;

function tx(id: string, at: number, type: string, category: string, itemId: number | null, total: number) {
  db.prepare(
    `INSERT INTO transactions (id, occurred_at, character_key, type, category_id, item_id, item_name, quantity, total_value,
       source, confidence, status, created_at)
     VALUES (?, ?, 'Player-1-0A', ?, ?, ?, ?, 1, ?, 'sold', 'confirmed', 'confirmed', 0)`,
  ).run(id, at, type, category, itemId, itemId ? `Item ${itemId}` : null, total);
}

function seed() {
  db.prepare("INSERT INTO characters (key, name) VALUES ('Player-1-0A', 'Grizzlik')").run();
  // A sale from a year ago (the addon forgot it long ago) and one from today.
  tx("old-sale", 1_700_000_000, "income", "inc.ah", 14047, 5000);
  tx("new-sale", 1_700_000_000 + 365 * DAY, "income", "inc.ah", 14047, 7000);
  tx("repair", 1_700_000_000 + 10 * DAY, "expense", "exp.npc", null, 300);
  tx("moved", 1_700_000_000 + 11 * DAY, "transfer_out", "exp.ah", null, 999); // not money: left out
  const day = Math.floor(1_700_000_000 / DAY);
  db.prepare("INSERT INTO price_days VALUES ('forever:US:pvp:Horde', 14047, ?, 10, 30, 20, 50, 2)").run(day);
  db.prepare("INSERT INTO price_days VALUES ('forever:US:pvp:Horde', 99999, ?, 10, 30, 20, 50, 2)").run(day); // never traded
  db.prepare("INSERT INTO sold_days VALUES ('forever:US:pvp:Horde', 14047, ?, 4, 100, 20, 30)").run(day);
}

function fakeCloud() {
  const files = new Map<string, Uint8Array>();
  const cloud = {
    auth: { token: async () => ({ idToken: "t", uid: "U1" }), status: () => ({ provider: "google" }) },
    async upload(path: string, body: Uint8Array) { files.set(path, body); },
  } as unknown as CloudClient;
  return { cloud, files };
}

describe("the whole history for the phone", () => {
  it("has every money move (with the character's name) and the prices of the traded items", () => {
    seed();
    const file = buildHistoryFile(db, () => 123);
    expect(file.moves.map((m) => m.id)).toEqual(["new-sale", "repair", "old-sale"]);
    expect(file.moves[0]).toMatchObject({ character: "Grizzlik", type: "income", categoryId: "inc.ah", itemId: 14047, total: 7000 });
    const h = file.prices["forever:US:pvp:Horde"];
    expect(Object.keys(h)).toEqual(["14047"]);
    expect(h["14047"].d[0]).toEqual([Math.floor(1_700_000_000 / DAY), 10, 20, 30, 50]);
    expect(h["14047"].s[0]).toEqual([Math.floor(1_700_000_000 / DAY), 4, 25]);
    // what the phone reads back
    expect(readHistoryFile(JSON.parse(JSON.stringify(file)))?.moves).toHaveLength(3);
  });

  it("goes up to the account's private folder, again only when the data changed, at most every 10 minutes", async () => {
    seed();
    const { cloud, files } = fakeCloud();
    let now = 1_000_000;
    const history = new CloudHistory(db, cloud, logger, () => now);
    expect(await history.flush()).toBe(true);
    const body = files.get("private/U1/history/account.json.gz");
    expect(body).toBeDefined();
    expect(JSON.parse(gunzipSync(Buffer.from(body!)).toString("utf8")).moves).toHaveLength(3);

    // a new sale right after: too soon, it waits
    tx("newest", 1_700_000_000 + 400 * DAY, "income", "inc.ah", 14047, 1);
    history.changed();
    now += 1000;
    expect(await history.flush()).toBe(false);
    // 10 minutes later it goes up
    now += HISTORY_EVERY_MS;
    expect(await history.flush()).toBe(true);
    expect(JSON.parse(gunzipSync(Buffer.from(files.get("private/U1/history/account.json.gz")!)).toString("utf8")).moves).toHaveLength(4);

    // nothing new: nothing goes up, even after 10 minutes
    history.changed();
    now += HISTORY_EVERY_MS + 1;
    expect(await history.flush()).toBe(false);
  });
});
