/**
 * Your own addon files (companion/harness/real/*.lua, never committed): they must read without an
 * error and give books that add up. Skipped when the folder is empty (CI, other PCs).
 */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { financeSummary, listTransactions, rebuildTransactions } from "../src/main/accounting";
import { openDatabase } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";

const DIR = join(__dirname, "..", "harness", "real");
const FILES = existsSync(DIR) ? readdirSync(DIR).filter((f) => f.toLowerCase().endsWith(".lua")) : [];

describe.skipIf(FILES.length === 0)("real addon files", () => {
  for (const file of FILES) {
    it(`${file}: reads, and the books add up`, () => {
      const db = openDatabase(":memory:");
      migrate(db);
      const bytes = readFileSync(join(DIR, file));
      const read = ingestFile(db, { path: file, account: "REAL", gameFolder: "_forever_" }, { read: () => bytes });
      expect(read.status, read.error).toBe("ok");
      const built = rebuildTransactions(db);
      const all = financeSummary(db, { from: null, to: null, character: null });
      const count = (sql: string): number => (db.prepare(sql).get() as { n: number }).n;
      const byKind = db.prepare("SELECT kind, COUNT(*) AS n FROM events GROUP BY kind").all();
      const bySource = db.prepare("SELECT source, type, COUNT(*) AS n, SUM(total_value) AS total, SUM(total_value IS NULL) AS unknown FROM transactions GROUP BY source, type").all();
      console.log(JSON.stringify({
        file, tookMs: read.tookMs, events: byKind, prices: count("SELECT COUNT(*) AS n FROM price_points"),
        scans: count("SELECT COUNT(*) AS n FROM scans"), names: count("SELECT COUNT(*) AS n FROM item_names"),
        financeDays: count("SELECT COUNT(*) AS n FROM finance_days"), characters: db.prepare("SELECT key, name FROM characters").all(),
        transactions: built, bySource,
        perDay: db.prepare(`SELECT f.character_key AS c, f.day, f.kind, f.amount,
            (SELECT COALESCE(SUM(json_extract(payload, '$.g') + COALESCE(json_extract(payload, '$.d'), 0)), 0) FROM events e
              WHERE e.kind = 'ledger' AND e.character_key = f.character_key AND e.occurred_at / 86400 = f.day
              AND json_extract(payload, '$.k') = 'sold') AS soldWithDeposit,
            (SELECT COUNT(*) FROM events e WHERE e.kind = 'ledger' AND e.character_key = f.character_key
              AND e.occurred_at / 86400 = f.day AND json_extract(payload, '$.k') = 'sold') AS soldCount,
            (SELECT COALESCE(SUM(json_extract(payload, '$.g')), 0) FROM events e WHERE e.kind = 'ledger' AND e.character_key = f.character_key
              AND e.occurred_at / 86400 = f.day AND json_extract(payload, '$.k') = 'bought') AS bought,
            (SELECT COALESCE(SUM(json_extract(payload, '$.d')), 0) FROM events e WHERE e.kind = 'ledger' AND e.character_key = f.character_key
              AND e.occurred_at / 86400 = f.day AND json_extract(payload, '$.k') = 'posted') AS posted
          FROM finance_days f WHERE f.kind IN ('ahIn', 'ahOut') ORDER BY f.character_key, f.day, f.kind`).all(),
        financeKinds: db.prepare("SELECT kind, COUNT(*) AS days, SUM(amount) AS total FROM finance_days GROUP BY kind").all(),
        byCategory: db.prepare("SELECT category_id AS c, type, COUNT(*) AS n, SUM(total_value) AS total FROM transactions GROUP BY c, type ORDER BY total DESC").all(), income: all.income, expense: all.expense, profit: all.profit, transfers: all.transfers,
        first: all.first && new Date(all.first * 1000).toISOString(), last: all.last && new Date(all.last * 1000).toISOString(),
      }, null, 1));
      // Every transaction can be listed, and the list total is the same as the sums.
      const income = listTransactions(db, { from: null, to: null, character: null, category: null, type: "income", itemId: null, search: "", limit: 1000, offset: 0 });
      expect(income.total).toBe(all.income.count);
      db.close();
    });
  }
});
