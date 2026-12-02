import { describe, expect, it } from "vitest";
import { openDatabase } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { pruneHistory } from "../src/main/retention";

const NOW = 1_760_000_000;

describe("keep the history for N days", () => {
  it("removes only what is older; 0 keeps everything; rules stay", () => {
    const db = openDatabase(":memory:");
    migrate(db);
    const add = (t: number, id: string): void => {
      db.prepare("INSERT INTO events (id, kind, occurred_at, payload, source, created_at) VALUES (?, 'ledger', ?, '{}', 'test', 0)").run(id, t);
      db.prepare("INSERT INTO price_points (market, item_id, t, price, quantity) VALUES ('M', 1, ?, 10, 1)").run(t);
    };
    add(NOW - 100 * 86_400, "old");
    add(NOW - 86_400, "new");
    db.prepare("INSERT INTO alert_rules (kind, cooldown_minutes, created_at) VALUES ('sold', 60, 0)").run();
    expect(pruneHistory(db, 0, () => NOW * 1000)).toEqual({});
    expect(pruneHistory(db, 30, () => NOW * 1000)).toEqual({ events: 1, prices: 1 });
    expect(db.prepare("SELECT id FROM events").all()).toEqual([{ id: "new" }]);
    expect((db.prepare("SELECT COUNT(*) AS n FROM alert_rules").get() as { n: number }).n).toBe(1);
    db.close();
  });
});
