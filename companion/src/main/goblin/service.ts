/**
 * Goblin Manager in the Companion: after every read of the addon file, every new community
 * snapshot (SyncService onData) and every few minutes, the engine (packages/shared evaluateGoblin)
 * looks at the market facts and the player facts. What fires goes through the SAME limit per hour
 * and quiet hours as the alert rules (alerts.ts), into the same history (the Alerts screen lists
 * both) and becomes a Windows notification through the same Notifier.
 *
 * The 7 alerts with `legacy` are not evaluated here: their switch turns the rules of that kind in
 * alerts.ts on and off. The Goblin Manager needs the cloud (license.cloud): without it nothing
 * here fires (no history, no notification), and its 7 legacy switches leave the alert rules alone
 * (index.ts).
 *
 * The market: the server picked at the top (scope.ts) limits the auction houses (marketKeys);
 * of those, the one of the character played last (else the one scanned last), and its community
 * snapshot ("forever:" + the market key). The player facts are of that market's characters.
 */
import {
  evaluateGoblin,
  GOBLIN_ALERTS,
  GOBLIN_REPEAT_SECONDS,
  goblinMemo,
  goblinReady,
  inQuietHours,
  rankToday,
  splitMarketId,
  type GoblinAlertId,
  type GoblinFired,
  type GoblinMemory,
  type GoblinSettings,
  type GoblinSummary,
  type TodayRow,
} from "@apedo/shared";
import type { GoblinState, Settings } from "../../common/api";
import { alertSettingsOf, logAlerts, shownInLastHour, type Notifier } from "../alerts";
import type { Database } from "../db/database";
import type { Logger } from "../logger";
import { cachedMarketFacts, historyDaysOf } from "./market";
import { marketOfPlayer, playerFacts, recordHoldings, summaryEvents } from "./player";
import { goblinNotification } from "./texts";

const MEMO = "goblin:";
/** The first text after every key that starts with MEMO (";" comes right after ":"). */
const MEMO_END = "goblin;";
/** alert_meta: the profit of each recipe the last time the engine looked ("recipe turned profitable"). */
const PROFITS = "goblin:profit";
/** alert_meta: the last real readyAt of each cooldown (the addon writes 0 for "ready"). */
const READY_AT = "goblin:readyAt";
/** Goblin memory older than this goes (every key of a period carries its date). */
const MEMO_KEEP_SECONDS = 8 * 86_400;
const DEFS = new Map(GOBLIN_ALERTS.map((a) => [a.id, a]));

/** What went into the history: shown, or silenced by the quiet hours (the hourly limit logs nothing). */
export type GoblinDelivered = GoblinFired & { delivery: "shown" | "silenced" };

export interface GoblinDeps {
  db: Database;
  logger: Logger;
  settings: () => Settings;
  notifier: Notifier;
  /** The account may use the Goblin Manager (license.cloud): the Money alerts and the community. */
  allowed: () => boolean;
  now?: () => number;
  localHour?: () => number;
  /** New alerts went into the history. */
  onChange?: () => void;
  /** The engine (tests give their own). */
  evaluate?: typeof evaluateGoblin;
  /** The Today ranking (tests give their own). */
  rank?: typeof rankToday;
}

/**
 * The market keys of listMarkets (market.ts), newest first, without its item counts: one index
 * lookup per market instead of a pass over every price (this runs on every check, about once a
 * minute). The markets come from a skip over the primary key; the newest price of each from
 * price_points_market_time.
 */
export function marketKeys(db: Database): string[] {
  const markets = (db.prepare(
    `WITH RECURSIVE m (market) AS (
       SELECT MIN(market) FROM price_points
       UNION ALL
       SELECT (SELECT MIN(market) FROM price_points WHERE market > m.market) FROM m WHERE m.market IS NOT NULL
     )
     SELECT market FROM m WHERE market IS NOT NULL AND in_market_scope(market)`,
  ).all() as Array<{ market: string }>).map((r) => r.market);
  const newest = db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?");
  const own = markets.map((key) => ({ key, t: (newest.get(key) as { t: number | null }).t ?? 0 })).sort((a, b) => b.t - a.t).map((m) => m.key);
  // Before your first scan: the community markets ("forever:US:pvp:Horde" -> "US:pvp:Horde").
  const known = new Set(own);
  const inScope = db.prepare("SELECT in_market_scope(?) AS ok");
  const shared = (db.prepare("SELECT market FROM community_markets ORDER BY generated_at DESC").all() as Array<{ market: string }>)
    .map((m) => m.market.replace(/^[a-z]+:/, ""))
    .filter((key) => !known.has(key) && (own.length === 0 || (inScope.get(key) as { ok: number }).ok === 1));
  return [...own, ...shared];
}

/** The community market id of the market the screens show, or null before any auction house data. */
export function currentMarket(db: Database): string | null {
  const key = marketOfPlayer(db, marketKeys(db));
  if (!key) return null;
  const ids = (db.prepare("SELECT market FROM community_markets ORDER BY generated_at DESC").all() as Array<{ market: string }>).map((r) => r.market);
  const own = ids.filter((id) => splitMarketId(id)?.marketKey === key);
  return own.find((id) => id.startsWith("forever:")) ?? own[0] ?? `forever:${key}`;
}

/** When the community snapshot of a market was made, or null without one. */
function snapshotAt(db: Database, market: string): number | null {
  return (db.prepare("SELECT generated_at AS t FROM community_markets WHERE market = ?").get(market) as { t: number } | undefined)?.t ?? null;
}

export class GoblinService {
  private readonly db: Database;
  private readonly now: () => number;
  private readonly localHour: () => number;
  private readonly evaluate: typeof evaluateGoblin;
  private readonly rank: typeof rankToday;

  constructor(private readonly deps: GoblinDeps) {
    this.db = deps.db;
    this.now = deps.now ?? Date.now;
    this.localHour = deps.localHour ?? (() => new Date().getHours());
    this.evaluate = deps.evaluate ?? evaluateGoblin;
    this.rank = deps.rank ?? rankToday;
  }

  private seconds(): number {
    return Math.floor(this.now() / 1000);
  }

  /** The market key of a community market id ("forever:US:pvp:Alliance" -> "US:pvp:Alliance"). */
  private key(id: string | null): string | null {
    return id ? splitMarketId(id)?.marketKey ?? null : null;
  }

  state(): GoblinState {
    const id = currentMarket(this.db);
    // Readiness needs only the days of history: a cheap count, not the facts of every item.
    const market = id ? { market: id, generatedAt: 0, historyDays: historyDaysOf(this.db, id, this.seconds()), items: new Map() } : null;
    const ready = Object.fromEntries(GOBLIN_ALERTS.map((a) => [a.id, goblinReady(a, market)])) as GoblinState["ready"];
    // Fresh: the community snapshot itself (your own scans alone are not "the community now").
    return { settings: this.deps.settings().goblin, allowed: this.deps.allowed(), ready, fresh: id ? snapshotAt(this.db, id) : null };
  }

  /**
   * The Today tab: the best things to do now on the market shown, most gold first (5). Without the
   * Goblin Manager only the first row: shown as a sample of what it would find.
   */
  today(): TodayRow[] {
    const now = this.seconds();
    const id = currentMarket(this.db);
    const market = id ? cachedMarketFacts(this.db, id, now) : null;
    const player = playerFacts(this.db, this.key(id), now, this.deps.allowed());
    return this.rank(market, player, this.deps.settings().goblin, this.deps.allowed() ? 5 : 1).map((row) => this.named(row));
  }

  /** The Summary tab (always): yesterday, its timeline and the week from the player facts (without the cloud: no Money alerts). */
  summary(): GoblinSummary {
    const now = this.seconds();
    const goblin = this.deps.allowed();
    const player = playerFacts(this.db, this.key(currentMarket(this.db)), now, goblin);
    return { yesterday: player.yesterday, events: summaryEvents(this.db, now, goblin), weekGold: player.weekGold, weeklyGoal: this.deps.settings().goblin.weeklyGoal };
  }

  /** A map of numbers the engine keeps between checks (alert_meta, JSON). */
  private loadMap(key: string): Map<string, number> {
    const row = this.db.prepare("SELECT value FROM alert_meta WHERE key = ?").get(key) as { value: string } | undefined;
    try {
      const saved = row ? (JSON.parse(row.value) as Record<string, unknown>) : {};
      return new Map(Object.entries(saved).filter((e): e is [string, number] => typeof e[1] === "number"));
    } catch {
      return new Map(); // broken: the engine learns again
    }
  }

  private saveMap(key: string, map: Map<string, number> | undefined): void {
    if (!map) return;
    this.db.prepare("INSERT INTO alert_meta (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value")
      .run(key, JSON.stringify(Object.fromEntries(map)));
  }

  /** The engine names an item "#id"; the history, the notification and Today want its name (item_names). */
  private named<T extends { itemId: number | null; vars: GoblinFired["vars"] }>(f: T): T {
    if (f.itemId === null || f.vars.item !== `#${f.itemId}`) return f;
    const row = this.db.prepare("SELECT name FROM item_names WHERE item_id = ?").get(f.itemId) as { name: string } | undefined;
    return row ? { ...f, vars: { ...f.vars, item: row.name } } : f;
  }

  /** Runs the engine now (Unix seconds). Returns what went into the history. Never throws. */
  check(now: number = this.seconds()): GoblinDelivered[] {
    try {
      const settings = this.deps.settings();
      const allowed = this.deps.allowed();
      // Only the new alerts, and the Money ones only with the Goblin Manager.
      const may = (id: GoblinAlertId): boolean => {
        const def = DEFS.get(id);
        return !!def && def.legacy === null && settings.goblin.on[id] && (def.side !== "money" || allowed);
      };
      const on = Object.fromEntries(GOBLIN_ALERTS.map((a) => [a.id, may(a.id)])) as GoblinSettings["on"];
      recordHoldings(this.db, now); // also with every alert off: "idle" counts from the first sight
      // A range on the primary key ("goblin;" is the first text after every "goblin:..."), not a scan.
      this.db.prepare("DELETE FROM alert_memory WHERE memo >= ? AND memo < ? AND last_at < ?").run(MEMO, MEMO_END, now - MEMO_KEEP_SECONDS);
      // Without the cloud there is no Goblin Manager: nothing fires, not even the alerts of its own data.
      if (!allowed || !Object.values(on).some(Boolean)) return [];

      const id = currentMarket(this.db);
      const market = allowed && id ? cachedMarketFacts(this.db, id, now) : null; // else the player's own data only
      const player = playerFacts(this.db, this.key(id), now, allowed);
      const last = new Map<string, number>();
      for (const m of this.db.prepare("SELECT memo, last_at FROM alert_memory WHERE memo >= ? AND memo < ?").all(MEMO, MEMO_END) as Array<{ memo: string; last_at: number }>) {
        last.set(m.memo.slice(MEMO.length), m.last_at);
      }
      const localHour = this.localHour();
      const memory: GoblinMemory = { last: new Map(last), profit: this.loadMap(PROFITS), readyAt: this.loadMap(READY_AT) };
      const found = this.evaluate({ ...settings.goblin, on }, market, player, memory, now, localHour).map((f) => this.named(f));
      this.saveMap(PROFITS, memory.profit);
      this.saveMap(READY_AT, memory.readyAt);

      // The same alert about the same thing waits GOBLIN_REPEAT_SECONDS.
      const due: GoblinFired[] = [];
      for (const f of found) {
        const memo = goblinMemo(f.alert, f.key);
        const before = last.get(memo);
        if (!may(f.alert) || (before !== undefined && now - before < GOBLIN_REPEAT_SECONDS)) continue;
        last.set(memo, now);
        due.push(f);
      }
      if (due.length === 0) return [];

      // One limit per hour for everything (rules and Goblin), and the Goblin's own one.
      const limits = alertSettingsOf(settings);
      const quiet = inQuietHours(limits, localHour);
      const shown = shownInLastHour(this.db, now);
      let goblinShown = (this.db.prepare("SELECT COUNT(*) AS n FROM alert_log WHERE delivery = 'shown' AND rule_id IS NULL AND at > ?").get(now - 3600) as { n: number }).n;
      // The most gold first: the limit keeps the best ones (no gold counts as 0, in catalog order).
      due.sort((a, b) => (b.gold ?? 0) - (a.gold ?? 0));
      // What the limit leaves out is not logged and its memory is not written: it may come at a
      // later check. A once-only alert (a day, a week, a cooldown cycle) in quiet hours waits too.
      const out: GoblinDelivered[] = [];
      for (const f of due) {
        if (quiet) {
          if (!f.once) out.push({ ...f, at: now, delivery: "silenced" });
          continue;
        }
        if (shown.length >= limits.maxPerHour || goblinShown >= settings.goblin.perHour) continue;
        shown.push(now);
        goblinShown++;
        out.push({ ...f, at: now, delivery: "shown" });
      }
      if (out.length === 0) return [];
      logAlerts(this.db, out.map((a) => ({
        memo: `${MEMO}${goblinMemo(a.alert, a.key)}`, ruleId: null, kind: a.alert, key: a.key, itemId: a.itemId,
        vars: a.gold !== null ? { ...a.vars, gold: a.gold } : a.vars, at: a.at, delivery: a.delivery,
      })));
      const show = out.filter((a) => a.delivery === "shown");
      if (settings.alertsEnabled && this.deps.notifier.supported()) {
        for (const a of show) {
          const text = goblinNotification(settings.language, a.alert, a.vars, a.gold);
          if (text) this.deps.notifier.show(text[0], text[1]);
        }
      }
      this.deps.logger.info("goblin", "fired", { count: out.length, shown: show.length });
      this.deps.onChange?.();
      return out;
    } catch (error) {
      this.deps.logger.error("goblin", "check failed", { error: (error as Error).message });
      return [];
    }
  }
}
