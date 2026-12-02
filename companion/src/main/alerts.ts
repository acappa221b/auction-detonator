/**
 * Phase 6: the alerts. After every read of the addon file (and every few minutes) the rules are
 * checked against what the app knows; what fires goes into the history, and what may be shown
 * becomes a Windows notification. The engine (cooldown, limit per hour, quiet hours) is
 * packages/shared/src/alerts.ts; this file gives it the facts and keeps its memory.
 */
import {
  evaluateAlerts,
  validateRule,
  type AlertFacts,
  type AlertSettings,
  type AlertKind,
  type AlertRule,
  type FiredAlert,
} from "@apedo/shared";
import type { AlertLogRow, AlertRuleInput, AlertRuleRow, AlertsState, Language, Settings } from "../common/api";
import { transaction, type Database } from "./db/database";
import { auctionsView } from "./market";
import { APP_NAME } from "./identity";
import { mainText } from "./texts";
import { latestPrices } from "./stock";
import type { Logger } from "./logger";

const DAY = 86_400;

export interface Notifier {
  supported(): boolean;
  show(title: string, body: string): void;
}

/** The notification's words (the window has its own texts; these are only for Windows). */
const TEXT: Partial<Record<Language, Record<AlertKind | "test", (v: Record<string, string | number>) => [string, string]>>> = {
  "pt-BR": {
    price_below: (v) => [`${v.item}: preço baixo`, `Agora ${gold(v.price)} (seu alvo: ${gold(v.target)}).`],
    price_above: (v) => [`${v.item}: preço alto`, `Agora ${gold(v.price)} (seu alvo: ${gold(v.target)}).`],
    price_change: (v) => [`${v.item}: ${Number(v.change) > 0 ? "+" : ""}${v.change}%`, `Agora ${gold(v.price)}; o normal é ${gold(v.typical)}.`],
    sold: (v) => [`Vendido: ${v.item}`, `${v.character} vendeu ${v.quantity} por ${gold(v.total)}.`],
    expired: (v) => [`Expirou: ${v.item}`, `O leilão de ${v.character} (${v.quantity}) voltou pelo correio.`],
    undercut: (v) => [`Superado: ${v.item}`, `${v.character} anunciou por ${gold(v.mine)}; alguém pôs ${gold(v.cheaper)}.`],
    mail_expiring: (v) => [`Correio de ${v.character}`, `A primeira carta expira em ${v.days} dia(s).`],
    test: () => [APP_NAME, "Os alertas aparecem assim."],
  },
  en: {
    price_below: (v) => [`${v.item}: low price`, `Now ${gold(v.price)} (your target: ${gold(v.target)}).`],
    price_above: (v) => [`${v.item}: high price`, `Now ${gold(v.price)} (your target: ${gold(v.target)}).`],
    price_change: (v) => [`${v.item}: ${Number(v.change) > 0 ? "+" : ""}${v.change}%`, `Now ${gold(v.price)}; it usually is ${gold(v.typical)}.`],
    sold: (v) => [`Sold: ${v.item}`, `${v.character} sold ${v.quantity} for ${gold(v.total)}.`],
    expired: (v) => [`Expired: ${v.item}`, `${v.character}'s auction (${v.quantity}) came back by mail.`],
    undercut: (v) => [`Undercut: ${v.item}`, `${v.character} listed it at ${gold(v.mine)}; someone put ${gold(v.cheaper)}.`],
    mail_expiring: (v) => [`${v.character}'s mail`, `The first letter expires in ${v.days} day(s).`],
    test: () => [APP_NAME, "Alerts look like this."],
  },
};

/** A notification in the user's language: Portuguese and English here, the others from their translation. */
function notification(language: Language, kind: AlertKind | "test", v: Record<string, string | number>): [string, string] {
  const own = TEXT[language];
  if (own) return own[kind](v);
  const money: Record<string, string | number> = { ...v };
  for (const k of ["price", "target", "typical", "total", "mine", "cheaper"]) if (k in v) money[k] = gold(v[k]);
  if (kind === "price_change") money.change = `${Number(v.change) > 0 ? "+" : ""}${v.change}`;
  const title = kind === "test" ? APP_NAME : mainText(language, `notify.${kind}.title`, money);
  const body = mainText(language, `notify.${kind}.body`, money);
  return title && body ? [title, body] : (TEXT.en as NonNullable<typeof TEXT.en>)[kind](v);
}

export function gold(copper: string | number | undefined): string {
  const c = Math.round(Number(copper) || 0);
  const g = Math.floor(c / 10_000);
  const s = Math.floor((c % 10_000) / 100);
  return g > 0 ? `${g.toLocaleString()}g ${s}s` : s > 0 ? `${s}s ${c % 100}c` : `${c % 100}c`;
}

function meta(db: Database, key: string): string | null {
  return (db.prepare("SELECT value FROM alert_meta WHERE key = ?").get(key) as { value: string } | undefined)?.value ?? null;
}

function setMeta(db: Database, key: string, value: string): void {
  db.prepare("INSERT INTO alert_meta (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value").run(key, value);
}

/** The limit per hour and the quiet hours of the settings, for the engines (rules and Goblin). */
export function alertSettingsOf(settings: Settings): AlertSettings {
  const quiet = settings.quietStart >= 0 && settings.quietEnd >= 0;
  return { quietStart: quiet ? settings.quietStart : null, quietEnd: quiet ? settings.quietEnd : null, maxPerHour: settings.maxAlertsPerHour };
}

/** When the alerts of the last hour were shown (rules and Goblin together: one limit per hour). */
export function shownInLastHour(db: Database, now: number): number[] {
  return (db.prepare("SELECT at FROM alert_log WHERE delivery = 'shown' AND at > ?").all(now - 3600) as Array<{ at: number }>).map((r) => r.at);
}

/** One alert into the history, and its memory (memo: what may not fire again before its time). */
export interface LoggedAlert {
  memo: string;
  ruleId: number | null;
  kind: string;
  key: string;
  itemId: number | null;
  vars: Record<string, string | number>;
  at: number;
  delivery: "shown" | "silenced" | "limited";
}

/** Writes alerts into the history (the Alerts screen lists them) and their memory. */
export function logAlerts(db: Database, alerts: LoggedAlert[]): void {
  if (alerts.length === 0) return;
  transaction(db, () => {
    const keep = db.prepare("INSERT INTO alert_memory (memo, last_at) VALUES (?, ?) ON CONFLICT (memo) DO UPDATE SET last_at = excluded.last_at");
    const log = db.prepare("INSERT INTO alert_log (rule_id, kind, key, item_id, vars, at, delivery) VALUES (?, ?, ?, ?, ?, ?, ?)");
    for (const a of alerts) {
      keep.run(a.memo, a.at);
      log.run(a.ruleId, a.kind, a.key, a.itemId, JSON.stringify(a.vars), a.at, a.delivery);
    }
  });
}

function readRules(db: Database): AlertRuleRow[] {
  return (db.prepare(
    `SELECT id, kind, item_id AS itemId, item_name AS itemName, threshold, percent, days, cooldown_minutes AS cooldownMinutes,
       enabled, created_at AS createdAt FROM alert_rules ORDER BY id`,
  ).all() as Array<Omit<AlertRuleRow, "enabled"> & { enabled: number }>).map((r) => ({ ...r, enabled: Boolean(r.enabled) }));
}

function median(values: number[]): number | null {
  if (!values.length) return null;
  const s = [...values].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m] : Math.round((s[m - 1] + s[m]) / 2);
}

export class AlertService {
  constructor(
    private readonly db: Database,
    private readonly logger: Logger,
    private readonly settings: () => Settings,
    private readonly notifier: Notifier,
    private readonly now: () => number = Date.now,
    private readonly localHour: () => number = () => new Date().getHours(),
    private readonly onChange: () => void = () => undefined,
    /** The Goblin Manager's switch of each kind: off = no rule of that kind fires. */
    private readonly kindEnabled: (kind: AlertKind) => boolean = () => true,
  ) {}

  state(limit = 200): AlertsState {
    const log = (this.db.prepare(
      "SELECT id, rule_id AS ruleId, kind, item_id AS itemId, vars, at, delivery, read FROM alert_log ORDER BY at DESC, id DESC LIMIT ?",
    ).all(limit) as Array<Omit<AlertLogRow, "vars" | "read"> & { vars: string; read: number }>)
      .map((r) => ({ ...r, vars: JSON.parse(r.vars) as AlertLogRow["vars"], read: Boolean(r.read) }));
    const unread = (this.db.prepare("SELECT COUNT(*) AS n FROM alert_log WHERE read = 0").get() as { n: number }).n;
    return { rules: readRules(this.db), log, unread, notificationsSupported: this.notifier.supported() };
  }

  addRule(input: AlertRuleInput): AlertsState {
    const rule = {
      kind: input.kind,
      itemId: typeof input.itemId === "number" ? Math.floor(input.itemId) : null,
      itemName: typeof input.itemName === "string" ? input.itemName.slice(0, 120) : null,
      threshold: typeof input.threshold === "number" ? Math.round(input.threshold) : null,
      percent: typeof input.percent === "number" ? input.percent : null,
      days: typeof input.days === "number" ? Math.floor(input.days) : null,
      cooldownMinutes: typeof input.cooldownMinutes === "number" ? Math.floor(input.cooldownMinutes) : 60,
      enabled: input.enabled !== false,
    };
    const error = validateRule(rule);
    if (error) throw new Error(`invalid alert rule: ${error}`);
    this.db.prepare(
      `INSERT INTO alert_rules (kind, item_id, item_name, threshold, percent, days, cooldown_minutes, enabled, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(rule.kind, rule.itemId, rule.itemName, rule.threshold, rule.percent, rule.days, rule.cooldownMinutes, rule.enabled ? 1 : 0,
      Math.floor(this.now() / 1000));
    this.check();
    return this.state();
  }

  setEnabled(id: number, enabled: boolean): AlertsState {
    this.db.prepare("UPDATE alert_rules SET enabled = ? WHERE id = ?").run(enabled ? 1 : 0, id);
    return this.state();
  }

  deleteRule(id: number): AlertsState {
    this.db.prepare("DELETE FROM alert_rules WHERE id = ?").run(id);
    return this.state();
  }

  markRead(): AlertsState {
    this.db.exec("UPDATE alert_log SET read = 1 WHERE read = 0");
    this.onChange();
    return this.state();
  }

  test(): boolean {
    if (!this.notifier.supported()) return false;
    const [title, body] = notification(this.settings().language, "test", {});
    this.notifier.show(title, body);
    return true;
  }

  /** What the rules need to know now. */
  facts(rules: AlertRuleRow[]): AlertFacts {
    const nowS = Math.floor(this.now() / 1000);
    const names = new Map((this.db.prepare("SELECT item_id AS id, name FROM item_names").all() as Array<{ id: number; name: string }>).map((r) => [r.id, r.name]));
    const idByName = new Map([...names].map(([id, name]) => [name, id]));
    const chars = new Map((this.db.prepare("SELECT key, name FROM characters").all() as Array<{ key: string; name: string }>).map((c) => [c.key, c.name]));

    const prices: AlertFacts["prices"] = new Map();
    const watched = new Set(rules.filter((r) => r.itemId !== null && r.kind.startsWith("price")).map((r) => r.itemId as number));
    if (watched.size > 0) {
      const latest = latestPrices(this.db);
      const typical = this.db.prepare("SELECT avg FROM price_days WHERE item_id = ? AND day > ?");
      for (const id of watched) {
        const p = latest.get(id);
        if (!p) continue;
        const days = (typical.all(id, Math.floor(nowS / DAY) - 7) as Array<{ avg: number }>).map((r) => r.avg);
        prices.set(id, { price: p.price, t: p.t, typical: median(days), name: names.get(id) ?? null });
      }
    }

    // Auction mail read since the last check. The first check only marks where "new" starts.
    const mark = Number(meta(this.db, "mailWatermark") ?? "NaN");
    const newest = (this.db.prepare("SELECT MAX(created_at) AS m FROM events WHERE kind = 'ledger'").get() as { m: number | null }).m ?? 0;
    let mail: AlertFacts["mail"] = [];
    if (Number.isFinite(mark)) {
      mail = (this.db.prepare(
        `SELECT id, character_key AS c, occurred_at AS t, json_extract(payload, '$.k') AS k, json_extract(payload, '$.n') AS n,
           json_extract(payload, '$.id') AS itemId, json_extract(payload, '$.q') AS q, json_extract(payload, '$.g') AS g
         FROM events WHERE kind = 'ledger' AND created_at > ? AND json_extract(payload, '$.k') IN ('sold', 'expired') ORDER BY occurred_at`,
      ).all(mark) as Array<{ id: string; c: string | null; t: number | null; k: "sold" | "expired"; n: string | null; itemId: number | null; q: number | null; g: number | null }>)
        .map((m) => ({
          id: m.id, kind: m.k, itemId: m.itemId ?? (m.n ? idByName.get(m.n) ?? null : null), itemName: m.n,
          character: m.c ? chars.get(m.c) ?? m.c : "?", quantity: m.q ?? 1, total: m.k === "sold" && m.g !== null && m.g > 0 ? m.g : null, t: m.t ?? nowS,
        }));
    }
    setMeta(this.db, "mailWatermark", String(newest));

    const undercut = auctionsView(this.db, this.now).rows.filter((a) => a.state === "undercut").map((a) => ({
      key: `${a.owner}|${a.itemId}|${a.unitPrice}|${a.endsAt}`, itemId: a.itemId, itemName: a.itemName, character: a.ownerName,
      mine: a.unitPrice ?? 0, cheaper: a.lowestNow ?? 0,
    }));
    const mailboxes = (this.db.prepare("SELECT owner, soonest, letters FROM mail_summaries").all() as Array<{ owner: string; soonest: number | null; letters: number }>)
      .map((m) => ({ character: chars.get(m.owner) ?? m.owner, soonest: m.soonest, letters: m.letters }));
    return { prices, mail, undercut, mailboxes };
  }

  /** Checks every rule now. Returns what fired. Never throws. */
  check(): FiredAlert[] {
    try {
      const rules = readRules(this.db).filter((r) => r.enabled && this.kindEnabled(r.kind));
      const facts = this.facts(rules);
      if (rules.length === 0) return [];
      const settings = this.settings();
      const nowS = Math.floor(this.now() / 1000);
      const memory = {
        last: new Map((this.db.prepare("SELECT memo, last_at FROM alert_memory").all() as Array<{ memo: string; last_at: number }>).map((m) => [m.memo, m.last_at])),
        shownTimes: shownInLastHour(this.db, nowS),
      };
      const fired = evaluateAlerts(rules as AlertRule[], facts, memory, alertSettingsOf(settings), nowS, this.localHour());
      if (fired.length === 0) return fired;
      logAlerts(this.db, fired.map((a) => ({ ...a, memo: `${a.ruleId}|${a.key}` })));
      const show = fired.filter((a) => a.delivery === "shown");
      if (settings.alertsEnabled && this.notifier.supported()) {
        for (const a of show) {
          const [title, body] = notification(settings.language, a.kind, a.vars);
          this.notifier.show(title, body);
        }
      }
      this.logger.info("alerts", "fired", { count: fired.length, shown: show.length });
      this.onChange();
      return fired;
    } catch (error) {
      this.logger.error("alerts", "check failed", { error: (error as Error).message });
      return [];
    }
  }
}

/** Item names for the rule form: the ones that start with the text first. */
export function findItems(db: Database, text: string): Array<{ itemId: number; name: string }> {
  const q = text.trim().toLowerCase();
  if (q.length < 2) return [];
  const like = `%${q.replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
  return db.prepare(
    `SELECT item_id AS itemId, name FROM item_names WHERE LOWER(name) LIKE ? ESCAPE '\\'
     ORDER BY (LOWER(name) LIKE ? ESCAPE '\\') DESC, LENGTH(name), name LIMIT 12`,
  ).all(like, `${q.replace(/[\\%_]/g, (m) => `\\${m}`)}%`) as Array<{ itemId: number; name: string }>;
}

