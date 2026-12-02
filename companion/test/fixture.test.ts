import { describe, expect, it } from "vitest";
import { parseSavedVariables } from "@apedo/shared";
import { buildAddonFile } from "../harness/fixture";
import { financeSummary, rebuildTransactions } from "../src/main/accounting";
import { openDatabase } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { ingestFile } from "../src/main/ingest";

describe("the harness demo data", () => {
  it("is a valid addon file that fills every screen", () => {
    const now = 1_760_000_000;
    const text = buildAddonFile({ now });
    expect(() => parseSavedVariables(text)).not.toThrow();
    expect(buildAddonFile({ now })).toBe(text); // the same every time
    const db = openDatabase(":memory:");
    migrate(db);
    const read = ingestFile(db, { path: "demo.lua", account: "DEMO", gameFolder: "_forever_" }, { read: () => Buffer.from(text), now: () => now * 1000 });
    expect(read.status, read.error).toBe("ok");
    expect(read.added).toBeGreaterThan(1000);
    expect(rebuildTransactions(db, () => now * 1000)).toBeGreaterThan(1000);
    const s = financeSummary(db, { from: now - 30 * 86_400, to: null, character: null });
    expect(s.income.total).toBeGreaterThan(0);
    expect(s.expense.total).toBeGreaterThan(0);
    expect(s.transfers.count).toBeGreaterThan(0);
    expect(s.byCharacter.length).toBe(4);
    db.close();
  });
});
