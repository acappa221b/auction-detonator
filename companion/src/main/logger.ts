/**
 * Technical log of the Companion: one JSON line per event, one file per day
 * (logs/companion-YYYY-MM-DD.log), the last 14 days kept. The recent lines also stay in memory for
 * the Diagnostics screen. Values that look like secrets are never written.
 */
import { appendFileSync, mkdirSync, readdirSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import type { LogEntry } from "../common/api";

const SECRET_KEY = /token|secret|password|apikey|api_key|authorization|credential/i;

export interface LoggerOptions {
  dir: string;
  keepDays?: number;
  memory?: number;
  now?: () => number;
  /** Also print to the console (development). */
  echo?: boolean;
}

/** Copies the data without the values whose names look like secrets. */
export function redact(data: Record<string, unknown> | undefined): Record<string, unknown> | undefined {
  if (!data) return undefined;
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(data)) {
    if (SECRET_KEY.test(key)) {
      out[key] = "[hidden]";
    } else if (value && typeof value === "object" && !Array.isArray(value)) {
      out[key] = redact(value as Record<string, unknown>);
    } else {
      out[key] = value;
    }
  }
  return out;
}

export class Logger {
  private readonly dir: string;
  private readonly keepDays: number;
  private readonly memorySize: number;
  private readonly now: () => number;
  private readonly echo: boolean;
  private readonly recentEntries: LogEntry[] = [];

  constructor(options: LoggerOptions) {
    this.dir = options.dir;
    this.keepDays = options.keepDays ?? 14;
    this.memorySize = options.memory ?? 500;
    this.now = options.now ?? Date.now;
    this.echo = options.echo ?? false;
    mkdirSync(this.dir, { recursive: true });
    this.prune();
  }

  private fileFor(t: number): string {
    const day = new Date(t).toISOString().slice(0, 10);
    return join(this.dir, `companion-${day}.log`);
  }

  write(level: LogEntry["level"], scope: string, message: string, data?: Record<string, unknown>): LogEntry {
    const entry: LogEntry = { t: this.now(), level, scope, message, data: redact(data) };
    this.recentEntries.push(entry);
    if (this.recentEntries.length > this.memorySize) {
      this.recentEntries.shift();
    }
    try {
      appendFileSync(this.fileFor(entry.t), JSON.stringify(entry) + "\n", "utf8");
    } catch {
      // A full or locked disk must never break the app: the entry stays in memory.
    }
    if (this.echo) {
      console[level === "debug" ? "log" : level](`[${scope}] ${message}`, entry.data ?? "");
    }
    return entry;
  }

  debug(scope: string, message: string, data?: Record<string, unknown>): LogEntry {
    return this.write("debug", scope, message, data);
  }
  info(scope: string, message: string, data?: Record<string, unknown>): LogEntry {
    return this.write("info", scope, message, data);
  }
  warn(scope: string, message: string, data?: Record<string, unknown>): LogEntry {
    return this.write("warn", scope, message, data);
  }
  error(scope: string, message: string, data?: Record<string, unknown>): LogEntry {
    return this.write("error", scope, message, data);
  }

  /** Newest last. */
  recent(limit = 200): LogEntry[] {
    return this.recentEntries.slice(-limit);
  }

  /** Deletes log files older than keepDays. */
  prune(): number {
    const cutoff = this.now() - this.keepDays * 86_400_000;
    let removed = 0;
    for (const name of readdirSync(this.dir)) {
      const match = /^companion-(\d{4}-\d{2}-\d{2})\.log$/.exec(name);
      if (match && Date.parse(match[1] + "T23:59:59Z") < cutoff) {
        try {
          unlinkSync(join(this.dir, name));
          removed++;
        } catch {
          // Locked by another program: try again next start.
        }
      }
    }
    return removed;
  }
}
