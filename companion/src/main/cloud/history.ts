/**
 * The account's whole history in the cloud, for the phone app (packages/shared/src/history.ts). The
 * addon keeps 30 days; the Companion keeps everything and sends it to
 * Storage private/<uid>/history/account.json.gz (only that Google account reads it).
 *
 * It goes up when the data changed, at most once every 10 minutes, with the same switch as the cloud
 * copy ("Cloud copy" in Settings), only with a Google account and the cloud open for it (index.ts:
 * license.cloud). Without the cloud nothing of it is sent.
 */
import { createHash } from "node:crypto";
import { gzipSync } from "node:zlib";
import {
  HISTORY_MAX_MOVES, HISTORY_MAX_PRICE_ROWS, HISTORY_VERSION, historyPath,
  type HistoryDayRow, type HistoryFile, type HistoryMove, type HistorySoldRow,
} from "../../../../packages/shared/src/history";
import type { TxType } from "../../../../packages/shared/src/accounting";
import type { Database } from "../db/database";
import type { Logger } from "../logger";
import type { CloudClient } from "./client";

export const HISTORY_EVERY_MS = 10 * 60_000;
const MAX_GZIP_BYTES = 16 * 1024 * 1024;
const ROW_NAME = "history/account.json.gz";

/** The history file from the database (pure: the tests call it). */
export function buildHistoryFile(db: Database, now: () => number = Date.now): HistoryFile {
  const names = new Map<string, string>();
  for (const c of db.prepare("SELECT key, name FROM characters").all() as Array<{ key: string; name: string }>) names.set(c.key, c.name);

  const moves: HistoryMove[] = (db.prepare(
    `SELECT id, occurred_at AS at, character_key AS c, type, category_id AS categoryId, item_id AS itemId,
            item_name AS itemName, quantity, total_value AS total, source
       FROM transactions WHERE type IN ('income', 'expense')
      ORDER BY occurred_at DESC, id LIMIT ?`,
  ).all(HISTORY_MAX_MOVES) as Array<{
    id: string; at: number | null; c: string | null; type: TxType; categoryId: string | null; itemId: number | null;
    itemName: string | null; quantity: number | null; total: number | null; source: string;
  }>).map((r) => ({
    id: r.id,
    at: r.at,
    character: r.c ? (names.get(r.c) ?? null) : null,
    type: r.type,
    categoryId: r.categoryId ?? "unknown",
    itemId: r.itemId,
    itemName: r.itemName,
    quantity: r.quantity,
    total: r.total,
    source: r.source,
  }));

  // The day prices and sales of the items the account traded (the item page of the phone).
  const traded = "SELECT DISTINCT item_id FROM transactions WHERE item_id IS NOT NULL AND type IN ('income', 'expense')";
  const prices: HistoryFile["prices"] = {};
  const slot = (market: string, itemId: number) => ((prices[market] ??= {})[String(itemId)] ??= { d: [], s: [] });
  let rows = 0;
  for (const r of db.prepare(
    `SELECT market, item_id AS itemId, day, low, avg, high, max_quantity AS q FROM price_days
      WHERE item_id IN (${traded}) ORDER BY day DESC LIMIT ?`,
  ).all(HISTORY_MAX_PRICE_ROWS) as Array<{ market: string; itemId: number; day: number; low: number; avg: number; high: number; q: number }>) {
    slot(r.market, r.itemId).d.push([r.day, r.low, r.avg, r.high, r.q] satisfies HistoryDayRow);
    rows++;
  }
  for (const r of db.prepare(
    `SELECT market, item_id AS itemId, day, units, total FROM sold_days
      WHERE item_id IN (${traded}) AND units > 0 ORDER BY day DESC LIMIT ?`,
  ).all(Math.max(0, HISTORY_MAX_PRICE_ROWS - rows)) as Array<{ market: string; itemId: number; day: number; units: number; total: number }>) {
    slot(r.market, r.itemId).s.push([r.day, r.units, Math.round(r.total / r.units)] satisfies HistorySoldRow);
  }
  for (const items of Object.values(prices)) {
    for (const h of Object.values(items)) {
      h.d.sort((a, b) => a[0] - b[0]);
      h.s.sort((a, b) => a[0] - b[0]);
    }
  }
  return { v: HISTORY_VERSION, generatedAt: now(), moves, prices };
}

export class CloudHistory {
  private dirty = true;
  private flushing: Promise<boolean> | null = null;

  constructor(
    private readonly db: Database,
    private readonly cloud: CloudClient,
    private readonly logger: Logger,
    private readonly now: () => number = Date.now,
  ) {}

  /** New data came in: the history goes up on the next flush. */
  changed(): void {
    this.dirty = true;
  }

  /** Sends the history when it changed (one flush at a time). True when it went up. */
  flush(): Promise<boolean> {
    if (!this.flushing) {
      this.flushing = this.send().finally(() => {
        this.flushing = null;
      });
    }
    return this.flushing;
  }

  private async send(): Promise<boolean> {
    if (!this.dirty) return false;
    const last = this.db.prepare("SELECT sha256, uploaded_at AS at FROM cloud_backups WHERE file = ?").get(ROW_NAME) as
      { sha256: string; at: number } | undefined;
    if (last && this.now() - last.at < HISTORY_EVERY_MS) return false; // later: the next flush
    const file = buildHistoryFile(this.db, this.now);
    // The hash leaves out the time: the same data does not go up twice.
    const hash = createHash("sha256").update(JSON.stringify({ moves: file.moves, prices: file.prices })).digest("hex");
    this.dirty = false;
    if (last?.sha256 === hash) return false;
    const gz = gzipSync(JSON.stringify(file), { level: 9 });
    if (gz.length > MAX_GZIP_BYTES) {
      this.logger.warn("history", "history too big for the cloud", { bytes: gz.length });
      return false;
    }
    const { uid } = await this.cloud.auth.token();
    try {
      await this.cloud.upload(historyPath(uid), gz);
    } catch (error) {
      this.dirty = true; // try again on the next flush
      throw error;
    }
    this.db.prepare(
      "INSERT INTO cloud_backups (file, sha256, uploaded_at) VALUES (?, ?, ?) ON CONFLICT (file) DO UPDATE SET sha256 = excluded.sha256, uploaded_at = excluded.uploaded_at",
    ).run(ROW_NAME, hash, this.now());
    this.logger.info("history", "history sent", { moves: file.moves.length, bytes: gz.length });
    return true;
  }
}
