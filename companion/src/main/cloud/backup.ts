/**
 * The cloud backup: a private copy of each addon file of the account (one per WoW account, game
 * folder and PC) in Storage private/<uid>/saved/, plus a small index. One per PC (10/11/2026): with
 * one name per account, the PC that saved last wrote over the copy of the other PC. Only the Google account that made it
 * reads it (backend/storage.rules). On a new PC, signing in with the same Google account brings the
 * characters, sales and inventory back before the first /reload; later the phone app and the site
 * can show them too.
 *
 * A file goes up after it was read and changed, at most once every 10 minutes per file (the game
 * writes it on every /reload). Turned off in Settings ("Cloud copy"). Only with the cloud open for
 * the account (index.ts: license.cloud); else everything stays on the PC.
 */
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { gunzipSync, gzipSync } from "node:zlib";
import type { Database } from "../db/database";
import type { Logger } from "../logger";
import type { CloudClient } from "./client";

export const BACKUP_EVERY_MS = 10 * 60_000;
const MAX_FILE_BYTES = 64 * 1024 * 1024;
const MAX_GZIP_BYTES = 16 * 1024 * 1024;
/** The index lists a few files; a bigger one is broken (or a zip bomb). */
const MAX_INDEX_BYTES = 1024 * 1024;

export interface BackupTarget {
  path: string;
  account: string;
  gameFolder: string;
}

export interface BackupIndexEntry {
  file: string;
  gameFolder: string;
  account: string;
  sha256: string;
  size: number;
  savedAt: number;
  /** The PC that sent it (pc-id in the app's data folder); none in copies before 10/11/2026. */
  pc?: string;
}

interface BackupIndex {
  v: 1;
  files: BackupIndexEntry[];
}

const sha = (data: Buffer | string): string => createHash("sha256").update(data).digest("hex");

/**
 * The cloud file name of one addon file: the game folder, a hash of the account (no account name)
 * and the PC (each PC has its own copy).
 */
export function backupName(gameFolder: string, account: string, pc = ""): string {
  const folder = gameFolder.replace(/[^A-Za-z0-9_]/g, "").slice(0, 40) || "game";
  const safePc = pc.replace(/[^A-Za-z0-9]/g, "").slice(0, 16);
  return `${folder}--${sha(account).slice(0, 16)}${safePc ? `--${safePc}` : ""}.lua.gz`;
}

export class CloudBackup {
  private readonly pending = new Map<string, BackupTarget>();
  private flushing: Promise<number> | null = null;

  constructor(
    private readonly db: Database,
    private readonly cloud: CloudClient,
    private readonly logger: Logger,
    private readonly now: () => number = Date.now,
    private readonly read: (path: string) => Promise<Buffer> = (path) => readFile(path),
    /** This PC (its files get their own names). */
    readonly pc: string = "",
  ) {}

  private async folder(): Promise<string> {
    const { uid } = await this.cloud.auth.token();
    return `private/${uid}/saved`;
  }

  /** A file was read and may have changed: it goes up on the next flush. */
  changed(target: BackupTarget): void {
    this.pending.set(target.path, target);
  }

  /** Sends what changed (one flush at a time). Returns how many files went up. */
  flush(): Promise<number> {
    if (!this.flushing) {
      this.flushing = this.send().finally(() => {
        this.flushing = null;
      });
    }
    return this.flushing;
  }

  private async readIndex(folder: string): Promise<BackupIndex> {
    const data = await this.cloud.download(`${folder}/index.json.gz`, MAX_GZIP_BYTES);
    if (!data) return { v: 1, files: [] };
    try {
      const index = JSON.parse(gunzipSync(Buffer.from(data), { maxOutputLength: MAX_INDEX_BYTES }).toString("utf8")) as BackupIndex;
      return Array.isArray(index.files) ? { v: 1, files: index.files } : { v: 1, files: [] };
    } catch {
      return { v: 1, files: [] };
    }
  }

  private async send(): Promise<number> {
    if (this.pending.size === 0) return 0;
    const due: Array<{ target: BackupTarget; bytes: Buffer; hash: string; name: string }> = [];
    const last = this.db.prepare("SELECT sha256, uploaded_at AS at FROM cloud_backups WHERE file = ?");
    for (const [path, target] of this.pending) {
      const name = backupName(target.gameFolder, target.account, this.pc);
      let bytes: Buffer;
      try {
        bytes = await this.read(path);
      } catch {
        this.pending.delete(path);
        continue;
      }
      if (bytes.length === 0 || bytes.length > MAX_FILE_BYTES) {
        this.pending.delete(path);
        continue;
      }
      const hash = sha(bytes);
      const row = last.get(name) as { sha256: string; at: number } | undefined;
      if (row?.sha256 === hash) {
        this.pending.delete(path);
        continue;
      }
      if (row && this.now() - row.at < BACKUP_EVERY_MS) continue; // later: the next flush
      due.push({ target, bytes, hash, name });
    }
    if (due.length === 0) return 0;
    const folder = await this.folder();
    const index = await this.readIndex(folder);
    let sent = 0;
    for (const file of due) {
      const gz = gzipSync(file.bytes, { level: 9 });
      if (gz.length > MAX_GZIP_BYTES) {
        this.logger.warn("backup", "file too big for the cloud copy", { bytes: gz.length });
        this.pending.delete(file.target.path);
        continue;
      }
      await this.cloud.upload(`${folder}/${file.name}`, gz);
      const entry: BackupIndexEntry = {
        file: file.name, gameFolder: file.target.gameFolder, account: file.target.account, sha256: file.hash,
        size: file.bytes.length, savedAt: this.now(), ...(this.pc ? { pc: this.pc } : {}),
      };
      index.files = [...index.files.filter((f) => f.file !== file.name), entry];
      this.db.prepare(
        "INSERT INTO cloud_backups (file, sha256, uploaded_at) VALUES (?, ?, ?) ON CONFLICT (file) DO UPDATE SET sha256 = excluded.sha256, uploaded_at = excluded.uploaded_at",
      ).run(file.name, file.hash, this.now());
      this.pending.delete(file.target.path);
      sent++;
    }
    if (sent > 0) {
      await this.cloud.upload(`${folder}/index.json.gz`, gzipSync(JSON.stringify(index)));
      this.logger.info("backup", "cloud copy sent", { files: sent });
    }
    return sent;
  }

  /** The files of the cloud copy (for Settings and the restore). */
  async list(): Promise<BackupIndexEntry[]> {
    return (await this.readIndex(await this.folder())).files;
  }

  /**
   * Brings the cloud copy back: each file is read like the game's file (stable ids: reading it
   * again later adds nothing twice). Returns how many files were read.
   * only: which files to bring (default: all). keep: each file read, for the game of this PC
   * (the data addon carries it, dataaddon.ts).
   */
  async restore(
    ingest: (target: BackupTarget, bytes: Buffer) => Promise<boolean>,
    options: { only?: (entry: BackupIndexEntry) => boolean; keep?: (entry: BackupIndexEntry, bytes: Buffer) => void } = {},
  ): Promise<number> {
    const folder = await this.folder();
    const index = await this.readIndex(folder);
    let read = 0;
    for (const entry of index.files) {
      if (!/^[A-Za-z0-9_.-]{1,100}\.gz$/.test(entry.file)) continue;
      if (options.only && !options.only(entry)) continue;
      const data = await this.cloud.download(`${folder}/${entry.file}`, MAX_GZIP_BYTES);
      if (!data) continue;
      let bytes: Buffer;
      try {
        bytes = gunzipSync(Buffer.from(data), { maxOutputLength: MAX_FILE_BYTES });
      } catch {
        this.logger.warn("backup", "cloud copy file unreadable", { file: entry.file });
        continue;
      }
      if (await ingest({ path: `cloud:${entry.file}`, account: entry.account, gameFolder: entry.gameFolder }, bytes)) {
        read++;
        options.keep?.(entry, bytes);
      }
    }
    if (read > 0) this.logger.info("backup", "cloud copy restored", { files: read });
    return read;
  }
}
