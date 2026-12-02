/**
 * Watches the addon's SavedVariables files. The game writes them on /reload, on a character
 * change and on logout. Windows file events can be missed or doubled, so a slow poll checks the
 * size and time of each file too, and finds new accounts and game folders.
 */
import { watch, type FSWatcher } from "node:fs";
import { dirname } from "node:path";
import { ADDON_FILE } from "@apedo/shared";
import type { SavedVariablesFile } from "../common/api";
import { findSavedVariables } from "./wow";

export interface WatcherOptions {
  debounceMs?: number;
  pollMs?: number;
  /** While no file exists yet (first run, the game still open): look this often. */
  waitingPollMs?: number;
  find?: (root: string) => SavedVariablesFile[];
}

export class SavedVariablesWatcher {
  private readonly known = new Map<string, string>();
  private readonly watchers = new Map<string, FSWatcher>();
  private readonly timers = new Map<string, NodeJS.Timeout>();
  private poll: NodeJS.Timeout | null = null;
  private running = false;
  private readonly debounceMs: number;
  private readonly pollMs: number;
  private readonly waitingPollMs: number;
  private readonly find: (root: string) => SavedVariablesFile[];

  constructor(
    private readonly root: string,
    private readonly onChange: (file: SavedVariablesFile) => void,
    options: WatcherOptions = {},
  ) {
    this.debounceMs = options.debounceMs ?? 2_000;
    this.pollMs = options.pollMs ?? 30_000;
    this.waitingPollMs = options.waitingPollMs ?? 5_000;
    this.find = options.find ?? findSavedVariables;
  }

  /** Starts watching. Every file found now counts as changed once (the caller skips known ones). */
  start(): void {
    this.running = true;
    this.check(true);
    this.next();
  }

  /** The next look: soon while there is no file yet (the game writes it on /reload or logout). */
  private next(): void {
    if (!this.running) return;
    this.poll = setTimeout(() => {
      this.check(false);
      this.next();
    }, this.known.size === 0 ? this.waitingPollMs : this.pollMs);
    this.poll.unref?.();
  }

  stop(): void {
    this.running = false;
    if (this.poll) clearTimeout(this.poll);
    this.poll = null;
    for (const w of this.watchers.values()) w.close();
    this.watchers.clear();
    for (const t of this.timers.values()) clearTimeout(t);
    this.timers.clear();
  }

  files(): number {
    return this.known.size;
  }

  /** Looks at every file now: a new or changed one is reported (after the debounce). */
  check(initial = false): void {
    for (const file of this.find(this.root)) {
      const stamp = `${file.size}:${file.modifiedAt}`;
      const before = this.known.get(file.path);
      this.known.set(file.path, stamp);
      this.watchDir(file);
      if (initial || before !== stamp) this.schedule(file);
    }
  }

  private watchDir(file: SavedVariablesFile): void {
    const dir = dirname(file.path);
    if (this.watchers.has(dir)) return;
    try {
      const w = watch(dir, (_event, name) => {
        if (name && name.toString().toLowerCase() === ADDON_FILE.toLowerCase()) this.check(false);
      });
      w.on("error", () => {
        w.close();
        this.watchers.delete(dir);
      });
      this.watchers.set(dir, w);
    } catch {
      // The poll still sees the file.
    }
  }

  private schedule(file: SavedVariablesFile): void {
    const previous = this.timers.get(file.path);
    if (previous) clearTimeout(previous);
    const timer = setTimeout(() => {
      this.timers.delete(file.path);
      this.onChange(file);
    }, this.debounceMs);
    timer.unref?.();
    this.timers.set(file.path, timer);
  }
}
