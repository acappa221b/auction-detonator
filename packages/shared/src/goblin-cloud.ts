/**
 * The Goblin Manager for the phone (decision of 25/10/2026). The engine (goblin.ts) needs facts
 * only the Companion has (its database of community days, your own scans, the player facts), so
 * the Companion sends its RESULTS, gzipped, to Storage private/<uid>/history/goblin.json.gz
 * (next to the whole history, same rules: only that Google account, with cloud access). The phone only
 * reads it: the three tabs (Today, Alerts, Summary) and the notifications of new Goblin alerts.
 *
 * - today: the Today ranking, as the Companion's goblin service gives it (names already in vars.item);
 * - summary: yesterday, its timeline and the weekly goal;
 * - mail / idle: the gold waiting in the mailboxes and the value sitting in bags and banks;
 * - settings: which alerts are on and the filters (read only on the phone);
 * - waiting: the alerts still gathering community history (days left);
 * - log: the newest Goblin alerts the Companion logged (the Alerts history), newest first.
 *
 * Money in copper, times in Unix seconds (generatedAt in ms, like the history file).
 */
import {
  GOBLIN_ALERTS,
  readGoblinSettings,
  type GoblinAlertId,
  type GoblinSettings,
  type GoblinSummary,
  type GoblinSummaryEvent,
  type TodayRow,
} from "./goblin";

export const GOBLIN_CLOUD_VERSION = 1;
export const GOBLIN_CLOUD_FILE = "goblin.json.gz";
export const goblinCloudPath = (uid: string): string => `private/${uid}/history/${GOBLIN_CLOUD_FILE}`;

/** Limits that keep the file small (and a broken or hostile file harmless). */
export const GOBLIN_CLOUD_MAX_LOG = 200;
export const GOBLIN_CLOUD_MAX_TODAY = 20;
export const GOBLIN_CLOUD_MAX_EVENTS = 300;
const MAX_VARS = 24;

/** One Goblin alert of the Companion's history (alert_log without a rule). */
export interface GoblinCloudAlert {
  /** The Companion's log id: with `at`, what the phone already notified. */
  id: number;
  at: number;
  kind: GoblinAlertId;
  itemId: number | null;
  /** The alert's numbers and names (item, name, character, price...), as in the history. */
  vars: Record<string, string | number>;
  gold: number | null;
  delivery: "shown" | "silenced";
}

export interface GoblinCloudFile {
  v: typeof GOBLIN_CLOUD_VERSION;
  /** Unix ms. */
  generatedAt: number;
  /** The community market id the Companion shows ("forever:US:pvp:Horde"), or null. */
  market: string | null;
  /** When that market's community snapshot was made (Unix seconds), or null. */
  fresh: number | null;
  today: TodayRow[];
  summary: GoblinSummary;
  mail: { copper: number; characters: number } | null;
  idle: { copper: number; items: number } | null;
  settings: GoblinSettings;
  /** Alerts still gathering community history: days left. */
  waiting: Partial<Record<GoblinAlertId, number>>;
  log: GoblinCloudAlert[];
}

/** What the Companion gives to build the file (its own shapes; the log as alert_log rows). */
export interface GoblinCloudInput {
  generatedAt: number;
  market: string | null;
  fresh: number | null;
  today: TodayRow[];
  summary: GoblinSummary;
  mail: { copper: number; characters: number } | null;
  idle: { copper: number; items: number } | null;
  settings: GoblinSettings;
  ready: Partial<Record<GoblinAlertId, { ready: boolean; daysLeft: number }>>;
  /** alert_log rows of the Goblin (no rule), newest first. */
  log: Array<{ id: number; at: number; kind: string; itemId: number | null; vars: Record<string, unknown>; delivery: string }>;
}

const IDS = new Set<string>(GOBLIN_ALERTS.map((a) => a.id));
const ACTIONS = new Set(["repost", "post", "buy", "craft"]);
const EVENT_KINDS = new Set(["sold", "undercut", "expired", "mail"]);

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const int = (v: unknown): number | null => (typeof v === "number" && Number.isInteger(v) ? v : null);
const str = (v: unknown, max = 200): string | null => (typeof v === "string" ? v.slice(0, max) : null);

/** The names and numbers of an alert or a row: strings and finite numbers only, a few of them. */
function readVars(value: unknown): Record<string, string | number> {
  const out: Record<string, string | number> = {};
  if (!isRecord(value)) return out;
  let n = 0;
  for (const [k, v] of Object.entries(value)) {
    if (n >= MAX_VARS || k.length > 40) continue;
    if (typeof v === "string") out[k] = v.slice(0, 200);
    else if (typeof v === "number" && Number.isFinite(v)) out[k] = v;
    else continue;
    n++;
  }
  return out;
}

function readToday(value: unknown): TodayRow | null {
  if (!isRecord(value) || !ACTIONS.has(String(value.action)) || !IDS.has(String(value.reason))) return null;
  const itemId = int(value.itemId);
  const count = num(value.count);
  const gold = num(value.gold);
  if (itemId === null || count === null || gold === null) return null;
  return {
    action: value.action as TodayRow["action"],
    itemId,
    count,
    gold: Math.round(gold),
    reason: value.reason as GoblinAlertId,
    vars: readVars(value.vars),
    source: value.source === "user" ? "user" : "cloud",
  };
}

function readEvent(value: unknown): GoblinSummaryEvent | null {
  if (!isRecord(value) || !EVENT_KINDS.has(String(value.kind))) return null;
  const at = num(value.at);
  if (at === null) return null;
  return {
    at,
    kind: value.kind as GoblinSummaryEvent["kind"],
    itemId: int(value.itemId),
    character: str(value.character, 60) ?? "?",
    gold: num(value.gold),
    quantity: num(value.quantity),
    stacks: num(value.stacks),
    vars: readVars(value.vars),
  };
}

function readSummary(value: unknown): GoblinSummary {
  const v = isRecord(value) ? value : {};
  const y = isRecord(v.yesterday) ? v.yesterday : {};
  const events: GoblinSummaryEvent[] = [];
  for (const e of Array.isArray(v.events) ? v.events.slice(0, GOBLIN_CLOUD_MAX_EVENTS) : []) {
    const event = readEvent(e);
    if (event) events.push(event);
  }
  return {
    yesterday: { sold: num(y.sold) ?? 0, soldGold: num(y.soldGold) ?? 0, undercut: num(y.undercut) ?? 0, expired: num(y.expired) ?? 0 },
    events,
    weekGold: num(v.weekGold) ?? 0,
    weeklyGoal: num(v.weeklyGoal) ?? 0,
  };
}

function readAlert(value: unknown): GoblinCloudAlert | null {
  if (!isRecord(value) || !IDS.has(String(value.kind))) return null;
  const id = int(value.id);
  const at = num(value.at);
  if (id === null || at === null) return null;
  return {
    id,
    at,
    kind: value.kind as GoblinAlertId,
    itemId: int(value.itemId),
    vars: readVars(value.vars),
    gold: num(value.gold),
    delivery: value.delivery === "silenced" ? "silenced" : "shown",
  };
}

function readAmount<K extends string>(value: unknown, count: K): ({ copper: number } & Record<K, number>) | null {
  if (!isRecord(value)) return null;
  const copper = num(value.copper);
  const n = num(value[count]);
  return copper === null || n === null ? null : ({ copper, [count]: n } as { copper: number } & Record<K, number>);
}

/** The file from the Companion's data: only Goblin alerts, everything within its limits. */
export function buildGoblinCloudFile(input: GoblinCloudInput): GoblinCloudFile {
  const waiting: GoblinCloudFile["waiting"] = {};
  for (const a of GOBLIN_ALERTS) {
    const r = input.ready[a.id];
    // The 7 old alerts run on your own scans: always awake (as the Companion's screen shows them).
    if (a.legacy === null && r && !r.ready && r.daysLeft > 0) waiting[a.id] = r.daysLeft;
  }
  const log: GoblinCloudAlert[] = [];
  for (const row of input.log) {
    if (log.length >= GOBLIN_CLOUD_MAX_LOG) break;
    const vars = readVars(row.vars);
    const gold = num(vars.gold);
    const alert = readAlert({ ...row, vars, gold });
    if (alert && (row.delivery === "shown" || row.delivery === "silenced")) log.push(alert);
  }
  return {
    v: GOBLIN_CLOUD_VERSION,
    generatedAt: input.generatedAt,
    market: input.market,
    fresh: input.fresh,
    today: input.today.slice(0, GOBLIN_CLOUD_MAX_TODAY),
    summary: { ...input.summary, events: input.summary.events.slice(0, GOBLIN_CLOUD_MAX_EVENTS) },
    mail: input.mail,
    idle: input.idle,
    settings: input.settings,
    waiting,
    log,
  };
}

/** The content without its time: the same content is not sent twice (the Companion hashes this). */
export function goblinCloudContent(file: GoblinCloudFile): string {
  const { generatedAt: _time, ...content } = file;
  return JSON.stringify(content);
}

/** Reads the file; anything broken is left out (a broken or unknown file is null). */
export function readGoblinCloudFile(value: unknown): GoblinCloudFile | null {
  if (!isRecord(value) || value.v !== GOBLIN_CLOUD_VERSION) return null;
  const today: TodayRow[] = [];
  for (const r of Array.isArray(value.today) ? value.today.slice(0, GOBLIN_CLOUD_MAX_TODAY) : []) {
    const row = readToday(r);
    if (row) today.push(row);
  }
  const log: GoblinCloudAlert[] = [];
  for (const a of Array.isArray(value.log) ? value.log.slice(0, GOBLIN_CLOUD_MAX_LOG) : []) {
    const alert = readAlert(a);
    if (alert) log.push(alert);
  }
  log.sort((a, b) => b.at - a.at || b.id - a.id);
  const waiting: GoblinCloudFile["waiting"] = {};
  if (isRecord(value.waiting)) {
    for (const [id, days] of Object.entries(value.waiting)) {
      const d = int(days);
      if (IDS.has(id) && d !== null && d > 0) waiting[id as GoblinAlertId] = Math.min(d, 365);
    }
  }
  return {
    v: GOBLIN_CLOUD_VERSION,
    generatedAt: num(value.generatedAt) ?? 0,
    market: str(value.market, 120),
    fresh: num(value.fresh),
    today,
    summary: readSummary(value.summary),
    mail: readAmount(value.mail, "characters"),
    idle: readAmount(value.idle, "items"),
    settings: readGoblinSettings(value.settings),
    waiting,
    log,
  };
}

/** The newest Goblin alert the phone already knows. */
export interface GoblinSeen {
  at: number;
  id: number;
}

const newer = (a: GoblinSeen, b: GoblinSeen): boolean => a.at > b.at || (a.at === b.at && a.id > b.id);

/**
 * The alerts of the log newer than `seen`, oldest first, and the new `seen`. The first look (seen
 * null) only learns where the log is: old alerts are not news.
 */
export function newGoblinAlerts(log: GoblinCloudAlert[], seen: GoblinSeen | null): { added: GoblinCloudAlert[]; seen: GoblinSeen | null } {
  let top: GoblinSeen | null = seen;
  for (const a of log) if (!top || newer(a, top)) top = { at: a.at, id: a.id };
  if (!seen) return { added: [], seen: top };
  const added = log.filter((a) => newer(a, seen)).sort((a, b) => a.at - b.at || a.id - b.id);
  return { added, seen: top };
}
