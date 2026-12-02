/**
 * Downloads the community snapshots of the markets we play in. It asks for a market's version
 * first (one small read) and downloads the snapshot only when the version changed.
 */
import { gunzipSync } from "node:zlib";
import { LIMITS, marketFileId, PATHS, validateSnapshot } from "@apedo/shared";
import type { Database } from "../db/database";
import { marketsOfFolder } from "../dataaddon";
import { recordCommunityDay } from "../goblin/market";
import type { Logger } from "../logger";
import type { CloudClient } from "./client";

/**
 * Community markets we play in: the game and market of every scan we have, and the markets the
 * addon knows in each game folder (a character's market, before its first scan).
 */
export function interestingMarkets(db: Database): string[] {
  const out = new Set<string>();
  const folders = db.prepare(
    "SELECT game_folder AS f FROM scans WHERE game_folder IS NOT NULL UNION SELECT game_folder FROM market_sources",
  ).all() as Array<{ f: string }>;
  for (const { f } of folders) for (const market of marketsOfFolder(db, f)) out.add(market);
  // Scans from before game folders were kept.
  for (const r of db.prepare("SELECT DISTINCT flavor || ':' || market AS id FROM scans WHERE flavor IS NOT NULL AND game_folder IS NULL").all() as Array<{ id: string }>) {
    out.add(r.id);
  }
  return [...out].sort();
}

/** Before your first scan: the WoW: Forever markets of the manifest (a few), so the app shows prices at once. */
const FIRST_RUN_MARKETS = 12;

interface ManifestEntry {
  market: string;
  version: number;
}

/** snapshots/manifest.json.gz: every market's version in one small file. Null when there is none. */
async function readManifest(client: CloudClient): Promise<Map<string, ManifestEntry> | null> {
  const data = await client.download(MANIFEST, LIMITS.maxUploadBytes);
  if (!data) return null;
  const parsed = JSON.parse(gunzipSync(data, { maxOutputLength: LIMITS.maxJsonBytes }).toString("utf8")) as {
    markets?: Record<string, ManifestEntry>;
  };
  const out = new Map<string, ManifestEntry>();
  for (const entry of Object.values(parsed.markets ?? {})) {
    if (entry && typeof entry.market === "string" && Number.isFinite(entry.version)) out.set(entry.market, entry);
  }
  return out;
}

const MANIFEST = "snapshots/manifest.json.gz";

export class CommunityFetcher {
  private running = false;

  constructor(
    private readonly db: Database,
    private readonly client: CloudClient,
    private readonly logger: Logger,
    private readonly now: () => number = () => Math.floor(Date.now() / 1000),
  ) {}

  /** Returns the markets that changed. Never throws. */
  async refresh(wanted?: string[]): Promise<string[]> {
    const changed: string[] = [];
    if (this.running) return changed;
    this.running = true;
    try {
      // One small file says every market's version; without it, one read per market (older servers).
      let manifest: Map<string, ManifestEntry> | null = null;
      try {
        manifest = await readManifest(this.client);
      } catch (error) {
        this.logger.warn("community", "manifest not read", { error: (error as Error).message });
      }
      let markets = wanted ?? interestingMarkets(this.db);
      if (markets.length === 0 && manifest) {
        markets = [...manifest.keys()].filter((m) => m.startsWith("forever:")).slice(0, FIRST_RUN_MARKETS);
      }
      for (const market of markets) {
        try {
          const info = manifest ? manifest.get(market) ?? null : await this.client.marketInfo(marketFileId(market));
          if (!info) continue;
          const mine = this.db.prepare("SELECT version FROM community_markets WHERE market = ?").get(market) as
            | { version: number }
            | undefined;
          if (mine && mine.version === info.version) continue;
          const data = await this.client.download(PATHS.snapshot(market), LIMITS.maxUploadBytes * 4);
          if (!data) continue;
          const text = gunzipSync(data, { maxOutputLength: LIMITS.maxJsonBytes }).toString("utf8");
          const checked = validateSnapshot(JSON.parse(text), market);
          if (!checked.ok) {
            this.logger.warn("community", "snapshot refused", { market, error: checked.error });
            continue;
          }
          this.db.prepare(
            `INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, ?, ?, ?, ?, ?)
             ON CONFLICT (market) DO UPDATE SET version = excluded.version, generated_at = excluded.generated_at,
               items = excluded.items, data = excluded.data, fetched_at = excluded.fetched_at`,
          ).run(market, info.version, checked.value.generatedAt, Object.keys(checked.value.items).length, text, this.now());
          changed.push(market);
          try {
            // Goblin Manager: the day of this snapshot goes into the community history.
            recordCommunityDay(this.db, checked.value, this.now());
          } catch (error) {
            this.logger.warn("community", "history not written", { market, error: (error as Error).message });
          }
        } catch (error) {
          this.logger.warn("community", "market not refreshed", { market, error: (error as Error).message });
          if ((error as { status?: number | null }).status === null) break; // no network
        }
      }
    } finally {
      this.running = false;
    }
    if (changed.length > 0) this.logger.info("community", "snapshots updated", { markets: changed.length });
    return changed;
  }
}
