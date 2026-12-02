/**
 * The cloud outbox: uploads wait here until the network takes them. A failure is retried later
 * (1 minute, then 2, 4... up to 1 hour); nothing is lost when the network or the PC goes down,
 * because the queue lives in the local database.
 */
import { gunzipSync, gzipSync } from "node:zlib";
import {
  communityMarketId,
  CONTRIBUTION_VERSION,
  LIMITS,
  PATHS,
  pricesOfScan,
  type Contribution,
  type PricePoint,
  type ScanRecord,
} from "@apedo/shared";
import type { Database } from "../db/database";
import type { Logger } from "../logger";
import { CloudError, type CloudClient } from "./client";

const MAX_ATTEMPTS_REFUSED = 5;
/** One upload per market at most every minute (so a scan leaves right after /reload): the scans made meanwhile go together. */
export const MIN_UPLOAD_GAP_SECONDS = 60;

/**
 * Several scans of one market as one upload: the newest point of each item, and only the points the
 * server accepts with the newest scan time (LIMITS.maxPointLagSeconds).
 */
export function mergeContributions(list: Contribution[]): Contribution {
  const newest = list.reduce((a, b) => (b.scannedAt > a.scannedAt ? b : a));
  const byItem = new Map<number, Contribution["items"][number]>();
  for (const c of list) {
    for (const row of c.items) {
      const old = byItem.get(row[0]);
      if (!old || row[3] > old[3]) byItem.set(row[0], row);
    }
  }
  const items = [...byItem.values()]
    .filter((row) => row[3] >= newest.scannedAt - LIMITS.maxPointLagSeconds && row[3] <= newest.scannedAt + 120)
    .sort((a, b) => b[3] - a[3])
    .slice(0, LIMITS.maxItems);
  return { ...newest, kind: list.some((c) => c.kind === "summary") ? "summary" : newest.kind, items };
}

/** The upload for one scan, or null when the scan has nothing to share. */
export function buildContribution(scan: ScanRecord, prices: PricePoint[], nowSeconds: number): Contribution | null {
  if (!scan.flavor || (scan.kind !== "summary" && scan.kind !== "search")) return null;
  // WoW: Forever, TBC Anniversary and Classic Era (the server takes these games' markets).
  if (scan.flavor !== "forever" && scan.flavor !== "tbc" && scan.flavor !== "era") return null;
  if (scan.endedAt < nowSeconds - LIMITS.maxScanAgeSeconds + 3_600) return null; // the server would refuse it
  const points = pricesOfScan(prices, scan)
    .filter((p) => p.t >= scan.endedAt - LIMITS.maxPointLagSeconds && p.t <= scan.endedAt + 120)
    .slice(0, LIMITS.maxItems);
  if (points.length === 0) return null;
  return {
    v: CONTRIBUTION_VERSION,
    id: scan.id,
    market: communityMarketId(scan.flavor, scan.market),
    scannedAt: scan.endedAt,
    kind: scan.kind,
    items: points.map((p) => [p.itemId, p.price, p.quantity, p.t]),
  };
}

/** Queues one upload. The same scan twice is queued once. */
export function enqueueContribution(db: Database, contribution: Contribution, nowSeconds: number): boolean {
  const payload = gzipSync(JSON.stringify(contribution));
  if (payload.length >= LIMITS.maxUploadBytes) return false;
  const result = db.prepare(
    `INSERT OR IGNORE INTO cloud_outbox (id, kind, market, payload, created_at, next_attempt_at)
     VALUES (?, 'contribution', ?, ?, ?, ?)`,
  ).run(`scan:${contribution.id}`, contribution.market, payload, nowSeconds, nowSeconds);
  return result.changes > 0;
}

/**
 * Removes the waiting uploads the server would refuse now (queued more than maxScanAgeSeconds ago,
 * so their scan is older still). Returns how many went.
 */
export function dropExpired(db: Database, nowSeconds: number): number {
  return Number(db.prepare("DELETE FROM cloud_outbox WHERE status = 'pending' AND created_at < ?")
    .run(nowSeconds - LIMITS.maxScanAgeSeconds).changes);
}

export function backoffSeconds(attempts: number): number {
  return Math.min(3_600, 60 * 2 ** Math.max(0, attempts - 1));
}

export interface OutboxCounts {
  pending: number;
  sent: number;
  rejected: number;
  nextAttemptAt: number | null;
  lastError: string | null;
}

export function outboxCounts(db: Database): OutboxCounts {
  const rows = db.prepare("SELECT status, COUNT(*) AS n FROM cloud_outbox GROUP BY status").all() as Array<{ status: string; n: number }>;
  const count = (status: string): number => rows.find((r) => r.status === status)?.n ?? 0;
  const next = db.prepare(
    "SELECT MIN(next_attempt_at) AS t FROM cloud_outbox WHERE status = 'pending'",
  ).get() as { t: number | null };
  const error = db.prepare(
    "SELECT last_error FROM cloud_outbox WHERE last_error IS NOT NULL ORDER BY next_attempt_at DESC LIMIT 1",
  ).get() as { last_error: string } | undefined;
  return { pending: count("pending"), sent: count("sent"), rejected: count("rejected"), nextAttemptAt: next.t, lastError: error?.last_error ?? null };
}

export class Uploader {
  private running = false;

  constructor(
    private readonly db: Database,
    private readonly client: CloudClient,
    private readonly logger: Logger,
    private readonly now: () => number = () => Math.floor(Date.now() / 1000),
  ) {}

  /** Sends what is due. Returns what happened. Never throws. */
  async runOnce(limit = 5): Promise<{ sent: number; failed: number; rejected: number }> {
    const result = { sent: 0, failed: 0, rejected: 0 };
    if (this.running) return result;
    this.running = true;
    try {
      const due = this.db.prepare(
        `SELECT id, market, payload, attempts FROM cloud_outbox WHERE status = 'pending' AND next_attempt_at <= ?
         ORDER BY next_attempt_at LIMIT 200`,
      ).all(this.now()) as Array<{ id: string; market: string; payload: Uint8Array; attempts: number }>;
      // One upload per market: every scan waiting for it goes together, at most every minute.
      const byMarket = new Map<string, typeof due>();
      for (const row of due) byMarket.set(row.market, [...(byMarket.get(row.market) ?? []), row]);
      const lastSent = this.db.prepare("SELECT MAX(sent_at) AS t FROM cloud_outbox WHERE market = ? AND status = 'sent'");
      const batches: Array<{ id: string; ids: string[]; payload: Uint8Array; attempts: number }> = [];
      for (const [market, rows] of byMarket) {
        const last = (lastSent.get(market) as { t: number | null }).t;
        if (last !== null && this.now() - last < MIN_UPLOAD_GAP_SECONDS) {
          const wait = last + MIN_UPLOAD_GAP_SECONDS;
          for (const row of rows) this.db.prepare("UPDATE cloud_outbox SET next_attempt_at = ? WHERE id = ?").run(wait, row.id);
          continue;
        }
        const contributions: Contribution[] = [];
        for (const row of rows) {
          try {
            contributions.push(JSON.parse(gunzipSync(row.payload).toString("utf8")) as Contribution);
          } catch {
            this.db.prepare("UPDATE cloud_outbox SET status = 'rejected', last_error = 'unreadable' WHERE id = ?").run(row.id);
          }
        }
        if (contributions.length === 0) continue;
        const merged = contributions.length === 1 ? contributions[0] : mergeContributions(contributions);
        const payload = contributions.length === 1 ? rows[0].payload : gzipSync(JSON.stringify(merged));
        batches.push({ id: merged.id, ids: rows.map((r) => r.id), payload, attempts: Math.max(...rows.map((r) => r.attempts)) });
        if (batches.length >= limit) break;
      }
      for (const item of batches) {
        const attempts = item.attempts + 1;
        try {
          const { uid } = await this.client.auth.token();
          await this.client.upload(PATHS.upload(uid, item.id), item.payload);
          for (const id of item.ids) {
            this.db.prepare("UPDATE cloud_outbox SET status = 'sent', sent_at = ?, attempts = ?, last_error = NULL WHERE id = ?")
              .run(this.now(), attempts, id);
          }
          result.sent++;
        } catch (error) {
          const cloud = error instanceof CloudError ? error : new CloudError((error as Error).message, null, false);
          const refused = cloud.permanent || (cloud.status === 403 && attempts >= MAX_ATTEMPTS_REFUSED);
          for (const id of item.ids) {
            this.db.prepare(
              "UPDATE cloud_outbox SET status = ?, attempts = ?, next_attempt_at = ?, last_error = ? WHERE id = ?",
            ).run(refused ? "rejected" : "pending", attempts, this.now() + backoffSeconds(attempts), cloud.message.slice(0, 300), id);
          }
          if (refused) result.rejected++;
          else result.failed++;
          this.logger.warn("cloud", refused ? "upload refused" : "upload failed, will retry", { id: item.id, attempts, error: cloud.message });
          if (cloud.status === null) break; // no network: the others would fail too
        }
      }
      // Sent uploads are kept 7 days (for the status screen), then forgotten.
      this.db.prepare("DELETE FROM cloud_outbox WHERE status = 'sent' AND sent_at < ?").run(this.now() - 7 * 86_400);
    } finally {
      this.running = false;
    }
    return result;
  }
}
