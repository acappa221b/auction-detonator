/**
 * Sync: file changed -> read it into the database -> (when allowed) queue the scan prices for the
 * community -> write the data addon (acks, community prices). Timers send the queue and refresh
 * the community prices. Each step logs what it did; an error in one step never stops the others.
 *
 * Consent: prices go to the community only when BOTH are on: the addon option ("share my prices")
 * for that WoW account (off until the player says yes; the addon asks once), and the app setting
 * (always on).
 *
 * The cloud (packages/shared/src/license.ts: cloudAllowed): only an account the server opens the
 * cloud for SENDS its scans and DOWNLOADS the community prices (the server counts only those
 * senders, and the Storage rules refuse the others). Without it everything stays local: nothing is
 * queued and nothing is sent.
 */
import type { SavedVariablesFile, Settings, SyncStatus } from "../common/api";
import { CommunityFetcher, interestingMarkets } from "./cloud/community";
import { FlipFinder } from "./flips";
import { HouseFetcher, HouseStore } from "./houses";
import { isCloudConfigured, type CloudConfig } from "./cloud/config";
import type { CloudClient } from "./cloud/client";
import { buildContribution, dropExpired, enqueueContribution, outboxCounts, Uploader } from "./cloud/outbox";
import { writeDataAddon } from "./dataaddon";
import type { Database } from "./db/database";
import { ingestFile, ingestFileAsync, type IngestResult } from "./ingest";
import type { NormalizedAddon } from "@apedo/shared";
import { rebuildTransactions } from "./accounting";
import { pruneHistory } from "./retention";
import type { Logger } from "./logger";
import { SavedVariablesWatcher } from "./watcher";
import { findSavedVariables, gameFolders, resolveWowRoot } from "./wow";

const UPLOAD_EVERY_MS = 60_000;
/**
 * How often the app looks for new community prices: every 10 minutes (the server joins the uploads
 * every hour, so the manifest changes at most once an hour).
 */
export const COMMUNITY_EVERY_MS = 10 * 60_000;
/** The timer ticks every minute: an account whose cloud just opened gets the prices at once. */
const COMMUNITY_TICK_MS = 60_000;
/** The timer ticks a little before the interval ends; this much early still counts. */
const TICK_SLACK_MS = 2_000;

export interface SyncDeps {
  db: Database;
  logger: Logger;
  settings: () => Settings;
  cloudConfig: CloudConfig;
  cloud: CloudClient | null;
  now?: () => number;
  /**
   * The cloud open for the account now? Only then it shares its scans and downloads the community
   * prices (and puts them in the data addon). Asked every time; without it, never.
   */
  cloudAccess?: () => boolean;
  /** New data came in (a file read, new community prices): the alerts look at it. */
  onData?: () => void;
  /** A file was read and stored (the cloud copy sends it later). */
  onFileRead?: (file: SavedVariablesFile) => void;
  /** Parses a file's text somewhere else (the worker thread). Without it, here. */
  parse?: (text: string) => Promise<NormalizedAddon>;
  /** Where the prices of the auction houses are kept (houses.ts). Without it, no house prices. */
  housesDir?: string;
}

export class SyncService {
  private watcher: SavedVariablesWatcher | null = null;
  private timers: NodeJS.Timeout[] = [];
  private readonly uploader: Uploader | null;
  private readonly fetcher: CommunityFetcher | null;
  /** The auction houses read from Blizzard's API by the server (houses.ts), with the cloud only. */
  private readonly houseStore: HouseStore | null;
  private readonly houses: HouseFetcher | null;
  /** The addon's Opportunities tab: the items to buy at one hour and sell at another (flips.ts). */
  private readonly flips: FlipFinder | null;
  private readonly now: () => number;
  private last: IngestResult | null = null;
  private lastAt: number | null = null;
  private lastCommunityAt: number | null = null;
  private watchedRoot = "";
  private queue: Promise<void> = Promise.resolve();

  constructor(private readonly deps: SyncDeps) {
    this.now = deps.now ?? Date.now;
    const seconds = () => Math.floor(this.now() / 1000);
    this.uploader = deps.cloud ? new Uploader(deps.db, deps.cloud, deps.logger, seconds) : null;
    this.fetcher = deps.cloud ? new CommunityFetcher(deps.db, deps.cloud, deps.logger, seconds) : null;
    this.houseStore = deps.housesDir ? new HouseStore(deps.housesDir) : null;
    // The house files come from the Cloudflare copy first (free downloads), Firebase when it fails.
    const cloud = deps.cloud;
    this.houses = cloud && this.houseStore
      ? new HouseFetcher(deps.db, { download: (path, maxBytes) => cloud.downloadShared(path, maxBytes) }, this.houseStore, deps.logger, seconds)
      : null;
    this.flips = this.houseStore ? new FlipFinder(deps.db, this.houseStore) : null;
  }

  /** The house prices and their history, for the screens (null without the cloud client). */
  houseFetcher(): HouseFetcher | null {
    return this.houses;
  }

  /** The files of the houses on this PC, for the screens (undefined when they are not kept). */
  houseFiles(): HouseStore | undefined {
    return this.houseStore ?? undefined;
  }

  /** Starts (or restarts, after the WoW folder changed) the watcher and the timers. */
  start(): void {
    this.stop();
    const root = this.deps.settings().wowRoot;
    this.watchedRoot = root;
    if (root) {
      this.watcher = new SavedVariablesWatcher(root, (file) => void this.enqueue(file));
      this.watcher.start();
    }
    const every = (ms: number, fn: () => Promise<unknown>) => {
      const timer = setInterval(() => void fn(), ms);
      timer.unref?.();
      this.timers.push(timer);
    };
    every(UPLOAD_EVERY_MS, () => this.upload());
    // Ticks every minute; refreshCommunity() itself skips the ticks the 10 minutes have not reached.
    every(COMMUNITY_TICK_MS, () => this.refreshCommunity());
    void this.upload();
    void this.refreshCommunity();
    this.deps.logger.info("sync", "started", { root: Boolean(root), cloud: this.cloudReady() });
  }

  stop(): void {
    this.watcher?.stop();
    this.watcher = null;
    for (const t of this.timers) clearInterval(t);
    this.timers = [];
  }

  /** Reads every addon file now (a file already read is skipped). */
  async syncNow(): Promise<SyncStatus> {
    for (const file of findSavedVariables(this.deps.settings().wowRoot, false, this.deps.settings().hiddenFolders)) await this.enqueue(file);
    await this.upload();
    await this.refreshCommunity(true);
    return this.status();
  }

  /** One file at a time, in order. */
  enqueue(file: SavedVariablesFile): Promise<void> {
    this.queue = this.queue.then(async () => {
      await this.syncFile(file);
    }).catch((error: unknown) => {
      this.deps.logger.error("sync", "file failed", { error: (error as Error).message });
    });
    return this.queue;
  }

  private cloudReady(): boolean {
    return Boolean(this.deps.cloud) && isCloudConfigured(this.deps.cloudConfig);
  }

  /** The cloud is open: the scans go to the community and its prices come in (else neither). */
  private cloudAccess(): boolean {
    return this.deps.cloudAccess?.() === true;
  }

  async syncFile(file: SavedVariablesFile): Promise<IngestResult> {
    const { db, logger } = this.deps;
    const target = { path: file.path, account: file.account, gameFolder: file.flavor };
    const result = this.deps.parse
      ? await ingestFileAsync(db, target, this.deps.parse, { now: this.now })
      : ingestFile(db, target, { now: this.now });
    this.lastAt = this.now();
    if (result.status === "skipped") return result;
    this.last = { ...result, normalized: undefined };
    if (result.status === "error") {
      logger.warn("sync", "file not read (the game may be writing it)", { account: file.account, error: result.error });
      return result;
    }
    try {
      const removed = pruneHistory(db, this.deps.settings().retentionDays, this.now);
      if (Object.keys(removed).length > 0) logger.info("sync", "old history removed", removed);
      rebuildTransactions(db, this.now);
    } catch (error) {
      logger.error("sync", "transactions not rebuilt", { error: (error as Error).message });
    }
    this.deps.onFileRead?.(file);
    this.deps.onData?.();
    logger.info("sync", "file read", {
      account: file.account, game: file.flavor, tookMs: result.tookMs, added: result.added, updated: result.updated,
      prices: result.prices, scans: result.newScans.length,
    });

    const settings = this.deps.settings();
    // Only with the cloud open (the server counts only those senders): else nothing is queued.
    if (settings.communityShare && result.share && this.cloudReady() && this.cloudAccess() && result.normalized) {
      const nowSeconds = Math.floor(this.now() / 1000);
      let queued = 0;
      for (const scan of result.newScans) {
        const contribution = buildContribution(scan, result.normalized.prices, nowSeconds);
        if (contribution && enqueueContribution(db, contribution, nowSeconds)) queued++;
      }
      if (queued > 0) {
        logger.info("sync", "scans queued for the community", { queued });
        void this.upload();
      }
    }
    this.writeAddon(file.flavor);
    this.fetchNewMarkets();
    return { ...result, normalized: undefined };
  }

  /** Markets already asked for at once (fetchNewMarkets); the 10-minute timer does the rest. */
  private askedMarkets = new Set<string>();

  /**
   * A market we did not play in before (a new character, the first scan): its community prices come
   * now, not at the next timer tick, and the data addon is written again with them.
   */
  private fetchNewMarkets(): void {
    const fresh = interestingMarkets(this.deps.db).filter((m) => !this.askedMarkets.has(m));
    if (fresh.length === 0) return;
    for (const market of fresh) this.askedMarkets.add(market);
    void this.refreshCommunity(true);
  }

  /** Writes the data addon of every WoW: Forever folder again (a list changed in the app). */
  writeAllAddons(): void {
    for (const game of gameFolders(resolveWowRoot(this.deps.settings().wowRoot), this.deps.settings().hiddenFolders)) {
      if (game.game !== "other") this.writeAddon(game.folder);
    }
  }

  private writeAddon(gameFolder: string): void {
    const settings = this.deps.settings();
    if (!settings.writeDataAddon || !settings.wowRoot) return;
    try {
      // The characters removed in Settings: the addon forgets them too (seconds, as the game counts).
      const forget: Record<string, number> = {};
      for (const [key, entry] of Object.entries(settings.forgottenCharacters ?? {})) forget[key] = Math.floor(entry.at / 1000);
      const written = writeDataAddon(this.deps.db, settings.wowRoot, gameFolder,
        settings.communityPrices && this.cloudReady() && this.cloudAccess(), this.houseStore ?? undefined, forget, this.flips ?? undefined);
      if (written?.written) {
        this.deps.logger.info("sync", "data addon written", { game: gameFolder, markets: written.markets, items: written.items, bytes: written.bytes });
      }
    } catch (error) {
      this.deps.logger.error("sync", "data addon not written", { game: gameFolder, error: (error as Error).message });
    }
  }

  async upload(): Promise<void> {
    if (!this.uploader) return;
    // Scans the server would refuse now (too old) leave the queue, sent or not: a queue left from a
    // time without the cloud never waits forever.
    dropExpired(this.deps.db, Math.floor(this.now() / 1000));
    if (!this.cloudReady() || !this.deps.settings().communityShare) return;
    // Only a Google account with the cloud open may share (storage.rules): else the scans wait in the
    // queue, untried (a refused upload would count as an attempt and the scan would be lost).
    if (!this.cloudAccess() || this.deps.cloud?.auth.status().provider !== "google") return;
    await this.uploader.runOnce();
  }

  async refreshCommunity(force = false): Promise<void> {
    const settings = this.deps.settings();
    // Without the cloud the community is never downloaded (and lastCommunityAt stays as it was, so
    // the first tick after the cloud opens downloads at once).
    if (!this.fetcher || !this.cloudReady() || !settings.communityPrices || !this.cloudAccess()) return;
    if (!force && this.lastCommunityAt) {
      if (this.now() - this.lastCommunityAt < COMMUNITY_EVERY_MS - TICK_SLACK_MS) return;
    }
    this.lastCommunityAt = this.now();
    const changed = await this.fetcher.refresh();
    // The auction houses of the same markets, from Blizzard's API (the server reads them every hour).
    if (this.houses) changed.push(...await this.houses.refresh(interestingMarkets(this.deps.db)));
    // The items to buy at one hour and sell at another, once per new hour of each house.
    if (this.flips && await this.flips.refresh(interestingMarkets(this.deps.db), settings.hourlyClock)) changed.push("flips");
    if (changed.length > 0) {
      this.writeAllAddons();
      this.deps.onData?.();
    }
  }

  /**
   * The cloud opened or closed: the data addon is written again (with or without the community
   * prices) and, when it opened, the community prices come in and the waiting scans go now.
   */
  async cloudAccessChanged(): Promise<void> {
    this.writeAllAddons();
    if (this.cloudAccess()) await Promise.all([this.refreshCommunity(), this.upload()]);
  }

  /** The WoW folder changed in the settings. */
  settingsChanged(): void {
    if (this.deps.settings().wowRoot !== this.watchedRoot) this.start();
  }

  status(): SyncStatus {
    const db = this.deps.db;
    const auth = this.deps.cloud?.auth.status();
    const count = (sql: string): number => (db.prepare(sql).get() as { n: number }).n;
    const outboxes = db.prepare(
      "SELECT id, account, game_folder AS gameFolder, seq, lost, pending, share, updated_at AS updatedAt FROM addon_outboxes ORDER BY updated_at DESC",
    ).all() as unknown as SyncStatus["outboxes"];
    return {
      watching: this.watcher !== null,
      files: this.watcher?.files() ?? 0,
      lastSyncAt: this.lastAt,
      last: this.last ? {
        status: this.last.status, path: this.last.path, tookMs: this.last.tookMs, added: this.last.added,
        updated: this.last.updated, prices: this.last.prices, scans: this.last.newScans.length, error: this.last.error ?? null,
      } : null,
      totals: {
        events: count("SELECT COUNT(*) AS n FROM events"),
        prices: count("SELECT COUNT(*) AS n FROM price_points"),
        scans: count("SELECT COUNT(*) AS n FROM scans"),
        characters: count("SELECT COUNT(*) AS n FROM characters"),
      },
      outboxes: outboxes.map((o) => ({ ...o, share: Boolean(o.share) })),
      cloud: {
        configured: isCloudConfigured(this.deps.cloudConfig),
        signedIn: auth?.signedIn ?? false,
        provider: auth?.provider ?? null,
        email: auth?.email ?? null,
        name: auth?.name ?? null,
        googleAvailable: Boolean(this.deps.cloudConfig.google) && isCloudConfigured(this.deps.cloudConfig),
        queue: outboxCounts(db),
        // None without the cloud (they may be left from before).
        communityMarkets: this.cloudAccess() ? count("SELECT COUNT(*) AS n FROM community_markets") : 0,
        lastCommunityAt: this.lastCommunityAt,
      },
    };
  }
}
