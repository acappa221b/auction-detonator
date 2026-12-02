/**
 * "Keep the local history for N days" (Settings): older events, prices, days, scans and alerts are
 * removed after each read. 0 keeps everything (the default). The rules, the manual changes and
 * what each character owns now are never removed.
 */
import { transaction, type Database } from "./db/database";

const DAY = 86_400;

export function pruneHistory(db: Database, days: number, now: () => number = Date.now): Record<string, number> {
  if (!Number.isInteger(days) || days <= 0) return {};
  const cutoff = Math.floor(now() / 1000) - days * DAY;
  const cutDay = Math.floor(cutoff / DAY);
  const steps: Array<[string, string, number]> = [
    ["events", "DELETE FROM events WHERE occurred_at IS NOT NULL AND occurred_at < ?", cutoff],
    ["prices", "DELETE FROM price_points WHERE t < ?", cutoff],
    ["priceDays", "DELETE FROM price_days WHERE day < ?", cutDay],
    ["soldDays", "DELETE FROM sold_days WHERE day < ?", cutDay],
    ["financeDays", "DELETE FROM finance_days WHERE day < ?", cutDay],
    ["worthDays", "DELETE FROM worth_days WHERE day < ?", cutDay],
    ["sniperDays", "DELETE FROM sniper_days WHERE day < ?", cutDay],
    ["scans", "DELETE FROM scans WHERE ended_at < ?", cutoff],
    ["alerts", "DELETE FROM alert_log WHERE at < ?", cutoff],
  ];
  return transaction(db, () => {
    const removed: Record<string, number> = {};
    for (const [name, sql, value] of steps) {
      const n = Number(db.prepare(sql).run(value).changes);
      if (n > 0) removed[name] = n;
    }
    return removed;
  });
}
