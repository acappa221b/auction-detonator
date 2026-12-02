/**
 * The alert engine: the user's rules against what the app knows now. Pure code: the caller gives
 * the facts, the rules, what already fired and the time; it gets the alerts to show back.
 *
 * Never too many: a rule fires again for the same thing only after its cooldown, and at most
 * `maxPerHour` alerts are shown in an hour (the rest are kept in the history as "limited"). In the
 * quiet hours alerts are kept as "silenced" and shown nowhere.
 */

export type AlertKind = "price_below" | "price_above" | "price_change" | "sold" | "expired" | "undercut" | "mail_expiring";

export const ALERT_KINDS: AlertKind[] = ["price_below", "price_above", "price_change", "sold", "expired", "undercut", "mail_expiring"];

export interface AlertRule {
  id: number;
  kind: AlertKind;
  /** The item it watches (price rules need it; sold/expired/undercut: null = every item). */
  itemId: number | null;
  itemName: string | null;
  /** Copper, for price_below / price_above. */
  threshold: number | null;
  /** Percent, for price_change (a move of at least this, up or down). */
  percent: number | null;
  /** Days, for mail_expiring. */
  days: number | null;
  /** Minutes before the same rule fires again for the same thing. */
  cooldownMinutes: number;
  enabled: boolean;
}

/** What the app knows now. Times in Unix seconds. */
export interface AlertFacts {
  prices: Map<number, { price: number; t: number; typical: number | null; name: string | null }>;
  /** Auction house mail read since the last check: sold and expired. */
  mail: Array<{ id: string; kind: "sold" | "expired"; itemId: number | null; itemName: string | null; character: string; quantity: number; total: number | null; t: number }>;
  undercut: Array<{ key: string; itemId: number | null; itemName: string | null; character: string; mine: number; cheaper: number }>;
  mailboxes: Array<{ character: string; soonest: number | null; letters: number }>;
}

export interface AlertSettings {
  /** Local hours [start, end): 22 and 7 = from 22:00 to 07:00. null = no quiet hours. */
  quietStart: number | null;
  quietEnd: number | null;
  maxPerHour: number;
}

export type Delivery = "shown" | "silenced" | "limited";

export interface FiredAlert {
  ruleId: number;
  kind: AlertKind;
  /** What it is about (an item, an auction, a mailbox): the same key does not fire twice in the cooldown. */
  key: string;
  itemId: number | null;
  /** Text parts for the app's language: the window writes the sentence. */
  vars: Record<string, string | number>;
  at: number;
  delivery: Delivery;
}

export interface AlertMemory {
  /** ruleId|key -> when it last fired. */
  last: Map<string, number>;
  /** How many were shown in the last hour (times). */
  shownTimes: number[];
}

/** True when the local hour is inside [start, end) (it may cross midnight). */
export function inQuietHours(settings: AlertSettings, localHour: number): boolean {
  const { quietStart: a, quietEnd: b } = settings;
  if (a === null || b === null || a === b) return false;
  return a < b ? localHour >= a && localHour < b : localHour >= a || localHour < b;
}

export function evaluateAlerts(
  rules: AlertRule[],
  facts: AlertFacts,
  memory: AlertMemory,
  settings: AlertSettings,
  now: number,
  localHour: number,
): FiredAlert[] {
  const out: FiredAlert[] = [];
  const quiet = inQuietHours(settings, localHour);
  const shown = memory.shownTimes.filter((t) => now - t < 3600);
  // seenAt: when the fact was seen (a scan). A fact not newer than the last alert is old news.
  const fire = (rule: AlertRule, key: string, itemId: number | null, vars: FiredAlert["vars"], seenAt?: number): void => {
    const memo = `${rule.id}|${key}`;
    const last = memory.last.get(memo);
    if (last !== undefined && now - last < rule.cooldownMinutes * 60) return;
    if (last !== undefined && seenAt !== undefined && seenAt <= last) return;
    memory.last.set(memo, now);
    let delivery: Delivery = "shown";
    if (quiet) delivery = "silenced";
    else if (shown.length >= settings.maxPerHour) delivery = "limited";
    else shown.push(now);
    out.push({ ruleId: rule.id, kind: rule.kind, key, itemId, vars, at: now, delivery });
  };
  const matches = (rule: AlertRule, itemId: number | null, itemName: string | null): boolean =>
    rule.itemId === null || rule.itemId === itemId || (itemId === null && !!itemName && itemName === rule.itemName);

  for (const rule of rules) {
    if (!rule.enabled) continue;
    switch (rule.kind) {
      case "price_below":
      case "price_above": {
        const p = rule.itemId !== null ? facts.prices.get(rule.itemId) : undefined;
        if (!p || rule.threshold === null) break;
        const hit = rule.kind === "price_below" ? p.price <= rule.threshold : p.price >= rule.threshold;
        // The same scan seen again is the same news: only a newer scan fires again (after the cooldown).
        if (hit) fire(rule, `item:${rule.itemId}`, rule.itemId, { item: p.name ?? rule.itemName ?? `#${rule.itemId}`, price: p.price, target: rule.threshold }, p.t);
        break;
      }
      case "price_change": {
        const p = rule.itemId !== null ? facts.prices.get(rule.itemId) : undefined;
        if (!p || !p.typical || rule.percent === null) break;
        const change = ((p.price - p.typical) / p.typical) * 100;
        if (Math.abs(change) >= rule.percent) {
          fire(rule, `item:${rule.itemId}`, rule.itemId, { item: p.name ?? rule.itemName ?? `#${rule.itemId}`, price: p.price, typical: p.typical, change: Math.round(change) }, p.t);
        }
        break;
      }
      case "sold":
      case "expired":
        for (const m of facts.mail) {
          if (m.kind !== rule.kind || !matches(rule, m.itemId, m.itemName)) continue;
          fire(rule, `mail:${m.id}`, m.itemId, { item: m.itemName ?? `#${m.itemId}`, character: m.character, quantity: m.quantity, total: m.total ?? 0 });
        }
        break;
      case "undercut":
        for (const u of facts.undercut) {
          if (!matches(rule, u.itemId, u.itemName)) continue;
          fire(rule, `auction:${u.key}`, u.itemId, { item: u.itemName ?? `#${u.itemId}`, character: u.character, mine: u.mine, cheaper: u.cheaper });
        }
        break;
      case "mail_expiring": {
        const days = rule.days ?? 3;
        for (const box of facts.mailboxes) {
          if (box.soonest === null || box.letters <= 0) continue;
          const left = (box.soonest - now) / 86_400;
          if (left >= 0 && left <= days) {
            // Once per letter date: a new soonest letter is new news.
            fire(rule, `mailbox:${box.character}:${box.soonest}`, null, { character: box.character, days: Math.max(0, Math.floor(left)) });
          }
        }
        break;
      }
    }
  }
  memory.shownTimes = shown;
  return out;
}

/** Checks a rule from the window. Returns an error key, or null when it is fine. */
export function validateRule(rule: Omit<AlertRule, "id">): string | null {
  if (!ALERT_KINDS.includes(rule.kind)) return "kind";
  const priced = rule.kind === "price_below" || rule.kind === "price_above" || rule.kind === "price_change";
  if (priced && (rule.itemId === null || !Number.isInteger(rule.itemId) || rule.itemId <= 0)) return "item";
  if ((rule.kind === "price_below" || rule.kind === "price_above") && (rule.threshold === null || !(rule.threshold > 0))) return "threshold";
  if (rule.kind === "price_change" && (rule.percent === null || !(rule.percent > 0) || rule.percent > 1000)) return "percent";
  if (rule.kind === "mail_expiring" && (rule.days === null || !(rule.days >= 0) || rule.days > 30)) return "days";
  if (!Number.isFinite(rule.cooldownMinutes) || rule.cooldownMinutes < 1 || rule.cooldownMinutes > 7 * 24 * 60) return "cooldown";
  return null;
}
