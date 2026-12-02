/**
 * The Goblin Manager for the phone: the phone has none of the facts the engine needs (the
 * community days, your scans, the player facts), so the Companion sends its RESULTS (Today, the
 * Summary, the newest Goblin alerts and the settings: packages/shared/src/goblin-cloud.ts) to
 * Storage private/<uid>/history/goblin.json.gz, next to the whole history.
 *
 * Only with the cloud copy option on, a Google account and the cloud open for it (mayExportGoblin);
 * at most once every 10 minutes, and only when the content changed (its hash leaves the time out).
 * Without the cloud nothing of it is sent.
 */
import { createHash } from "node:crypto";
import { gzipSync } from "node:zlib";
import {
  buildGoblinCloudFile,
  goblinCloudContent,
  goblinCloudPath,
  GOBLIN_CLOUD_MAX_LOG,
  type GoblinCloudFile,
} from "../../../../packages/shared/src/goblin-cloud";
import type { Database } from "../db/database";
import type { GoblinService } from "../goblin/service";
import { currentMarket } from "../goblin/service";
import type { Logger } from "../logger";
import { inventoryView } from "../stock";
import type { CloudClient } from "./client";

export const GOBLIN_CLOUD_EVERY_MS = 10 * 60_000;
const MAX_GZIP_BYTES = 2 * 1024 * 1024;
const ROW_NAME = "history/goblin.json.gz";

/** What decides whether the Goblin results go up. */
export interface GoblinExportGate {
  /** "Cloud copy" in Settings. */
  cloudBackup: boolean;
  /** The cloud sign-in ("google", "anonymous" or none). */
  provider: string | null | undefined;
  /** The account may use the cloud and the Goblin Manager (license.cloud). */
  cloud: boolean;
}

/** The same gate as the history: cloud copy, Google and the cloud open for the account. */
export function mayExportGoblin(gate: GoblinExportGate): boolean {
  return gate.cloudBackup && gate.provider === "google" && gate.cloud;
}

/** The file from the Goblin service and the database (pure apart from the reads: the tests call it). */
export function buildGoblinCloud(db: Database, goblin: Pick<GoblinService, "state" | "today" | "summary">, now: () => number = Date.now): GoblinCloudFile {
  const state = goblin.state();
  // The same KPIs as the Today tab: the gold in the mailboxes, the priced items in bags and banks.
  const inventory = inventoryView(db);
  const mailRows = inventory.rows.filter((r) => r.source === "mail" && r.itemId === null && (r.total ?? 0) > 0);
  const idleRows = inventory.rows.filter((r) => r.itemId !== null && (r.source === "bags" || r.source === "bank") && r.total !== null && r.total > 0);
  const log = (db.prepare(
    "SELECT id, kind, item_id AS itemId, vars, at, delivery FROM alert_log WHERE rule_id IS NULL ORDER BY at DESC, id DESC LIMIT ?",
  ).all(GOBLIN_CLOUD_MAX_LOG) as Array<{ id: number; kind: string; itemId: number | null; vars: string; at: number; delivery: string }>)
    .map((r) => {
      let vars: Record<string, unknown> = {};
      try {
        vars = JSON.parse(r.vars) as Record<string, unknown>;
      } catch {
        // a broken row keeps its kind and time
      }
      return { ...r, vars };
    });
  return buildGoblinCloudFile({
    generatedAt: now(),
    market: currentMarket(db),
    fresh: state.fresh,
    today: goblin.today(),
    summary: goblin.summary(),
    mail: mailRows.length ? { copper: mailRows.reduce((s, r) => s + (r.total ?? 0), 0), characters: new Set(mailRows.map((r) => r.owner)).size } : null,
    idle: idleRows.length ? { copper: idleRows.reduce((s, r) => s + (r.total ?? 0), 0), items: new Set(idleRows.map((r) => r.itemId)).size } : null,
    settings: state.settings,
    ready: state.ready,
    log,
  });
}

export interface CloudGoblinDeps {
  db: Database;
  cloud: CloudClient;
  logger: Logger;
  /** The file to send (index.ts: buildGoblinCloud with the Goblin service). */
  build: () => GoblinCloudFile;
  /** The gate (mayExportGoblin with the settings and the license of now). */
  allowed: () => boolean;
  now?: () => number;
}

export class CloudGoblin {
  private flushing: Promise<boolean> | null = null;
  /** When the file was last built (built at most every 10 minutes, sent only when it changed). */
  private builtAt: number | null = null;
  private readonly now: () => number;

  constructor(private readonly deps: CloudGoblinDeps) {
    this.now = deps.now ?? Date.now;
  }

  /** Something changed now (new alerts, new settings): the next flush builds again. */
  changed(): void {
    this.builtAt = null;
  }

  /** Sends the Goblin results when they changed (one flush at a time). True when they went up. */
  flush(): Promise<boolean> {
    if (!this.flushing) {
      this.flushing = this.send().finally(() => {
        this.flushing = null;
      });
    }
    return this.flushing;
  }

  private async send(): Promise<boolean> {
    if (!this.deps.allowed()) return false;
    const { db } = this.deps;
    const now = this.now();
    if (this.builtAt !== null && now - this.builtAt < GOBLIN_CLOUD_EVERY_MS) return false;
    const last = db.prepare("SELECT sha256, uploaded_at AS at FROM cloud_backups WHERE file = ?").get(ROW_NAME) as
      { sha256: string; at: number } | undefined;
    if (last && now - last.at < GOBLIN_CLOUD_EVERY_MS) return false; // later: the next flush
    const file = this.deps.build();
    this.builtAt = now;
    const hash = createHash("sha256").update(goblinCloudContent(file)).digest("hex");
    if (last?.sha256 === hash) return false;
    const gz = gzipSync(JSON.stringify(file), { level: 9 });
    if (gz.length > MAX_GZIP_BYTES) {
      this.deps.logger.warn("goblin", "Goblin results too big for the cloud", { bytes: gz.length });
      return false;
    }
    const { uid } = await this.deps.cloud.auth.token();
    try {
      await this.deps.cloud.upload(goblinCloudPath(uid), gz);
    } catch (error) {
      this.builtAt = null; // try again on the next flush
      throw error;
    }
    db.prepare(
      "INSERT INTO cloud_backups (file, sha256, uploaded_at) VALUES (?, ?, ?) ON CONFLICT (file) DO UPDATE SET sha256 = excluded.sha256, uploaded_at = excluded.uploaded_at",
    ).run(ROW_NAME, hash, now);
    this.deps.logger.info("goblin", "Goblin results sent", { today: file.today.length, log: file.log.length, bytes: gz.length });
    return true;
  }
}
