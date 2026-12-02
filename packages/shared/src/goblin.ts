/**
 * Goblin Manager: the catalog of the 25 alerts and the settings that go with them. Pure data and
 * pure code, shared by the Companion and the phone app.
 *
 * The rule: what reads only the player's own data is free (`data: "user"`); what needs the prices
 * of the whole community is Goblin Manager (`cloud`, `cloudUser`, `cloudHistory`). Money is in
 * copper (integers). Nothing here goes into the game.
 */
import { AH_CUT } from "./accounting";
import type { AlertKind } from "./alerts";

export type GoblinSide = "qol" | "money";
export type GoblinGroup = "protect" | "own" | "buy" | "sell" | "craft";
export type GoblinData = "user" | "cloud" | "cloudUser" | "cloudHistory";
export type GoblinFilter = "minProfit" | "budget" | "perHour" | "discount" | "lists";

export type GoblinAlertId =
  | "sold" | "mailGold" | "expired" | "ending" | "mailExpiring" | "cooldown" | "daily" | "goal"
  | "undercut" | "below" | "above" | "change"
  | "dealList" | "dealNpc" | "dealDe" | "dealFlip" | "vendorToAh"
  | "undercutLive" | "sellNow" | "lowSupply" | "bestDay" | "notSelling" | "idleGold"
  | "cheapMats" | "recipeProfit";

export interface GoblinAlertDef {
  id: GoblinAlertId;
  side: GoblinSide;
  group: GoblinGroup;
  data: GoblinData;
  /** Days of price history the alert needs before it wakes up (0 = works on day one). */
  historyDays: number;
  defaultOn: boolean;
  filters: GoblinFilter[];
  /** The kind of the alert rule that already exists in alerts.ts, or null for a new alert. */
  legacy: AlertKind | null;
}

type Row = [
  id: GoblinAlertId, side: GoblinSide, group: GoblinGroup, data: GoblinData, historyDays: number,
  defaultOn: boolean, filters: GoblinFilter[], legacy: AlertKind | null,
];

const ROWS: Row[] = [
  ["sold", "qol", "protect", "user", 0, true, [], "sold"],
  ["mailGold", "qol", "protect", "user", 0, true, [], null],
  ["expired", "qol", "protect", "user", 0, true, [], "expired"],
  ["ending", "qol", "protect", "user", 0, false, [], null],
  ["mailExpiring", "qol", "protect", "user", 0, true, [], "mail_expiring"],
  ["cooldown", "qol", "protect", "user", 0, true, [], null],
  ["daily", "qol", "protect", "user", 0, true, [], null],
  ["goal", "qol", "protect", "user", 0, false, [], null],
  ["undercut", "qol", "own", "user", 0, true, [], "undercut"],
  ["below", "qol", "own", "user", 0, true, [], "price_below"],
  ["above", "qol", "own", "user", 0, true, [], "price_above"],
  ["change", "qol", "own", "user", 2, true, [], "price_change"],
  ["dealList", "money", "buy", "cloudUser", 0, true, ["lists", "discount", "perHour"], null],
  ["dealNpc", "money", "buy", "cloud", 0, true, ["minProfit", "budget", "perHour"], null],
  ["dealDe", "money", "buy", "cloud", 0, false, ["minProfit", "budget", "perHour"], null],
  ["dealFlip", "money", "buy", "cloud", 2, true, ["discount", "minProfit", "budget"], null],
  ["vendorToAh", "money", "buy", "cloud", 0, false, ["minProfit"], null],
  ["undercutLive", "money", "sell", "cloudUser", 0, true, [], null],
  ["sellNow", "money", "sell", "cloudUser", 2, true, ["minProfit"], null],
  ["lowSupply", "money", "sell", "cloud", 2, true, ["minProfit"], null],
  ["bestDay", "money", "sell", "cloudHistory", 21, false, [], null],
  ["notSelling", "money", "sell", "cloudUser", 2, true, [], null],
  ["idleGold", "money", "sell", "cloudUser", 7, false, [], null],
  ["cheapMats", "money", "craft", "cloudUser", 2, true, ["minProfit"], null],
  ["recipeProfit", "money", "craft", "cloudUser", 0, true, ["minProfit"], null],
];

/** The 25 alerts, in the order of the screen. */
export const GOBLIN_ALERTS: readonly GoblinAlertDef[] = ROWS.map(
  ([id, side, group, data, historyDays, defaultOn, filters, legacy]) => ({ id, side, group, data, historyDays, defaultOn, filters, legacy }),
);

export interface GoblinSettings {
  /** Which alerts are on. */
  on: Record<GoblinAlertId, boolean>;
  /** Copper: smallest profit worth an alert. */
  minProfit: number;
  /** Copper: most to spend on one deal. */
  budget: number;
  /** 0..1: how far below normal a deal must be (0.2 = 20%). */
  discount: number;
  /** Most Goblin alerts per hour, 1..60. */
  perHour: number;
  /** Also send the alerts to the phone. */
  phone: boolean;
  /** Days an item must sit idle before "idle gold" counts it. */
  idleDays: number;
  /** Copper: the weekly goal. */
  weeklyGoal: number;
}

function defaultOn(): Record<GoblinAlertId, boolean> {
  return Object.fromEntries(GOBLIN_ALERTS.map((a) => [a.id, a.defaultOn])) as Record<GoblinAlertId, boolean>;
}

export const GOBLIN_DEFAULTS: GoblinSettings = {
  on: defaultOn(),
  minProfit: 10_000,
  budget: 1_000_000,
  discount: 0.2,
  perHour: 6,
  phone: true,
  idleDays: 7,
  weeklyGoal: 10_000_000,
};

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** A finite integer >= 0, else the fallback. */
function count(value: unknown, fallback: number): number {
  return typeof value === "number" && Number.isInteger(value) && value >= 0 ? value : fallback;
}

/** Reads settings saved earlier (or sent by the phone): whatever is wrong falls back to the default. */
export function readGoblinSettings(value: unknown): GoblinSettings {
  const out: GoblinSettings = { ...GOBLIN_DEFAULTS, on: defaultOn() };
  if (!isRecord(value)) return out;
  if (isRecord(value.on)) {
    for (const a of GOBLIN_ALERTS) {
      const flag = value.on[a.id];
      if (typeof flag === "boolean") out.on[a.id] = flag;
    }
  }
  out.minProfit = count(value.minProfit, out.minProfit);
  out.budget = count(value.budget, out.budget);
  out.idleDays = count(value.idleDays, out.idleDays);
  out.weeklyGoal = count(value.weeklyGoal, out.weeklyGoal);
  if (typeof value.discount === "number" && value.discount >= 0 && value.discount <= 1) out.discount = value.discount;
  if (typeof value.perHour === "number" && Number.isFinite(value.perHour)) {
    out.perHour = Math.min(60, Math.max(1, Math.round(value.perHour)));
  }
  if (typeof value.phone === "boolean") out.phone = value.phone;
  return out;
}

/**
 * What the alert engine knows about one item of one market. Money in copper, times in Unix seconds.
 * Every "normal" value is null on a new game (fewer than 2 previous days): no alert may fire on it.
 */
export interface MarketItemFact {
  itemId: number;
  /**
   * The price now: of your own newest scan and the community's newest price (each within 6 hours),
   * the newer one; the lower one only when both were seen in the last 30 minutes.
   */
  price: number | null;
  /** Units on sale at that price's observation (0 when there is no price). */
  quantity: number;
  /** When the chosen price was seen. */
  seenAt: number | null;
  /** People behind the community price (your own scan alone: 1; no price: 0). */
  senders: number;
  /** True when the chosen price is your own scan. */
  mine: boolean;
  /** Median of the daily prices of the previous days (up to 7, without today), with 2 days or more. */
  normal: number | null;
  /** The same for the quantity on sale. */
  normalQuantity: number | null;
  /** Units that left the auction house per day (drops of quantity inside one day), previous days. */
  soldPerDay: number | null;
  /** What a vendor pays for one. */
  vendorSell: number | null;
  /** What a vendor asks for one (a vendor you opened, else the CMaNGOS table); null when no vendor sells it. */
  vendorBuy: number | null;
  /** What disenchanting one is expected to give (materials at min(price, normal)); null when unknown. */
  deValue: number | null;
  /** Median daily price Sunday..Saturday (Brasília), only with 21 days of history or more. */
  weekday: Array<number | null> | null;
}

export interface MarketFacts {
  /** The community market id, e.g. "forever:US:pvp:Horde". */
  market: string;
  /** When the community snapshot was made (else your newest scan, else the time asked). */
  generatedAt: number;
  /** Previous days (not today) with community data for this market. */
  historyDays: number;
  items: Map<number, MarketItemFact>;
}

/**
 * What the player has, read from the addon files (free data). Money in copper, times in Unix
 * seconds. Characters are named by their character name.
 */
export interface PlayerFacts {
  now: number;
  /** The auctions still up (not sold, expired or ended). expiredTimes: how often this character's
   * auctions of this item expired in the last 14 days. */
  auctions: Array<{
    key: string; itemId: number; character: string; unitPrice: number; quantity: number;
    endsAt: number | null; expiredTimes: number;
  }>;
  /** Items in the bags, the bank and the mail (bound units left out). heldSince: when the app first
   * saw this character holding the item (null: not known). */
  holdings: Array<{ itemId: number; character: string; where: "bags" | "bank" | "mail"; quantity: number; heldSince: number | null }>;
  /** Gold waiting in each mailbox. */
  mailGold: Array<{ character: string; copper: number }>;
  cooldowns: Array<{ character: string; name: string; readyAt: number }>;
  recipes: Array<{
    recipeId: number; name: string; character: string; productId: number; productCount: number;
    mats: Array<{ itemId: number; count: number }>;
  }>;
  lists: Array<{ name: string; items: Array<{ itemId: number; target: number | null }> }>;
  /** Yesterday (local day): sales, their gold, undercut alerts and expired auctions. */
  yesterday: { sold: number; soldGold: number; undercut: number; expired: number };
  /** Gold of this week's sales (since Monday 00:00, local time). */
  weekGold: number;
}

/**
 * One alert the engine found. `key` is what it is about (an item, an auction, a mailbox): the same
 * alert and key fire again only after GOBLIN_REPEAT_SECONDS. `gold`: the gold it is worth, when
 * that has a meaning (copper). `vars` are the parts of the sentence; the Windows texts
 * (companion/src/main/goblin/texts.ts) read item, character, name, price, normal, mine, quantity,
 * count, times, days, minutes, vendorBuy, sold, soldGold, undercut, expired.
 */
export interface GoblinFired {
  alert: GoblinAlertId;
  key: string;
  itemId: number | null;
  vars: Record<string, string | number>;
  gold: number | null;
  at: number;
  /** The key names a period or one event (a day, a week, one cooldown cycle): it never fires again.
   * The service records it only once it was shown, so a limited or quiet first check loses nothing. */
  once?: boolean;
}

export interface GoblinMemory {
  /** alert|key -> when it last fired. */
  last: Map<string, number>;
  /**
   * market:recipeId -> the profit of one craft the last time the engine looked (copper). The
   * engine writes it on every run ("recipe turned profitable" compares with it); the caller keeps it.
   */
  profit?: Map<string, number>;
  /**
   * character:cooldown -> the last real readyAt seen (the addon writes 0 for "ready" once the
   * profession window was read). The engine writes it on every run; the caller keeps it.
   */
  readyAt?: Map<string, number>;
}

/** The same alert about the same thing is not shown again before this (seconds). */
export const GOBLIN_REPEAT_SECONDS = 6 * 3_600;

/** One row of the Today tab: what to do, why and the gold it should bring (copper). */
export interface TodayRow {
  action: "repost" | "post" | "buy" | "craft";
  itemId: number;
  count: number;
  gold: number;
  reason: GoblinAlertId;
  vars: Record<string, string | number>;
  /**
   * Where the prices behind the row came from: "user" when every price it reads is your own scan,
   * "cloud" when one of them is the community's (a price now, or a "normal" price, which is
   * always the community's history).
   */
  source: "user" | "cloud";
}

/**
 * One event of the Summary's timeline. Sales and expired auctions: `quantity` (units) and `stacks`
 * (mails merged into this event). Undercut: vars { mine, price }. Mail: vars { days }.
 */
export interface GoblinSummaryEvent {
  at: number;
  kind: "sold" | "undercut" | "expired" | "mail";
  itemId: number | null;
  character: string;
  gold: number | null;
  quantity: number | null;
  stacks: number | null;
  vars: Record<string, string | number>;
}

/** The Summary tab: yesterday, its timeline and the weekly goal. */
export interface GoblinSummary {
  yesterday: PlayerFacts["yesterday"];
  events: GoblinSummaryEvent[];
  weekGold: number;
  weeklyGoal: number;
}

/**
 * Is the alert awake on this market: it needs `historyDays` previous days of community history.
 * daysLeft: days still missing (0 when ready).
 */
export function goblinReady(def: GoblinAlertDef, market: MarketFacts | null): { ready: boolean; daysLeft: number } {
  const have = market?.historyDays ?? 0;
  return {
    ready: def.historyDays === 0 || (market !== null && market.historyDays >= def.historyDays),
    daysLeft: Math.max(0, def.historyDays - have),
  };
}

/**
 * The Goblin switch of an alert rule kind of alerts.ts (sold, undercut...): off turns off every
 * rule of that kind. A kind without a Goblin alert is always on.
 */
export function legacyKindEnabled(settings: GoblinSettings, kind: AlertKind): boolean {
  const def = GOBLIN_ALERTS.find((a) => a.legacy === kind);
  return def ? settings.on[def.id] : true;
}

/** The memory key of an alert about a thing (the service stores it the same way). */
export function goblinMemo(alert: GoblinAlertId, key: string): string {
  return `${alert}|${key}`;
}

const DAY = 86_400;
const DEFS = new Map(GOBLIN_ALERTS.map((a) => [a.id, a]));

/** Mail gold worth an alert: 1 gold. */
const MAIL_GOLD_MIN = 10_000;
/** An auction ends "soon" inside this (seconds). */
const ENDING_SECONDS = 1_800;
/** The summary of yesterday comes at this local hour (or the first check after it). */
const DAILY_HOUR = 9;

/** What the engine looks at in one run. */
interface Run {
  settings: GoblinSettings;
  market: MarketFacts | null;
  player: PlayerFacts;
  memory: GoblinMemory;
  now: number;
  localHour: number;
  /** The alert is on, new (not legacy) and awake on this market. */
  may: (id: GoblinAlertId) => boolean;
  /** once: the key names a period or a single event (a day, a week, one ready cooldown): it never repeats. */
  fire: (alert: GoblinAlertId, key: string, itemId: number | null, vars: GoblinFired["vars"], gold: number | null, once?: boolean) => void;
}

/**
 * The local time zone in seconds (whole hours, -11..+12), from the local hour now. The engine gets
 * the local hour, not the zone; this is enough to tell local days and weeks apart.
 */
function localOffset(now: number, localHour: number): number {
  const utc = Math.floor(now / 3_600) % 24;
  const diff = (((localHour - utc) % 24) + 24) % 24;
  return (diff > 12 ? diff - 24 : diff) * 3_600;
}

/** The local calendar day (day 0 = Thursday 1970-01-01). */
function localDay(now: number, localHour: number): number {
  return Math.floor((now + localOffset(now, localHour)) / DAY);
}

/** "2026-10-24" of a day number. */
function dateOf(day: number): string {
  return new Date(day * DAY * 1000).toISOString().slice(0, 10);
}

/** An item in a sentence: the service puts the name in place of "#id". */
const itemVar = (itemId: number): string => `#${itemId}`;

/** Quality of life: the player's own data only (free). */
function qualityOfLife(r: Run): void {
  const { player, now } = r;
  if (r.may("mailGold")) {
    for (const m of player.mailGold) {
      if (m.copper >= MAIL_GOLD_MIN) r.fire("mailGold", `mail:${m.character}`, null, { character: m.character }, m.copper);
    }
  }
  if (r.may("ending")) {
    for (const a of player.auctions) {
      if (a.endsAt === null) continue;
      const left = a.endsAt - now;
      if (left <= 0 || left > ENDING_SECONDS) continue;
      r.fire("ending", `auction:${a.key}`, a.itemId, { item: itemVar(a.itemId), character: a.character, minutes: Math.ceil(left / 60) }, null);
    }
  }
  // One alert per cycle: the key carries the cycle's readyAt. readyAt 0 means "ready" (the addon
  // read the profession window): the cycle is the last real readyAt seen; never seen, it repeats
  // every GOBLIN_REPEAT_SECONDS like any other alert.
  const before = r.memory.readyAt ?? new Map<string, number>();
  const seen = new Map<string, number>();
  for (const c of player.cooldowns) {
    const id = `${c.character}:${c.name}`;
    const cycle = c.readyAt > 0 ? c.readyAt : before.get(id) ?? null;
    if (cycle !== null) seen.set(id, cycle);
    if (!r.may("cooldown") || c.readyAt > now) continue;
    const vars = { name: c.name, character: c.character };
    if (cycle !== null) r.fire("cooldown", `cooldown:${id}:${cycle}`, null, vars, null, true);
    else r.fire("cooldown", `cooldown:${id}:0`, null, vars, null);
  }
  r.memory.readyAt = seen; // cooldowns gone are forgotten
  const today = localDay(now, r.localHour);
  if (r.may("daily") && r.localHour >= DAILY_HOUR) {
    const y = player.yesterday;
    // A day with nothing to tell is not news.
    if (y.sold + y.undercut + y.expired > 0) {
      r.fire("daily", `day:${dateOf(today)}`, null, { sold: y.sold, soldGold: y.soldGold, undercut: y.undercut, expired: y.expired }, null, true);
    }
  }
  if (r.may("goal") && r.settings.weeklyGoal > 0 && player.weekGold >= r.settings.weeklyGoal) {
    const monday = today - ((today + 3) % 7); // day 0 is a Thursday
    r.fire("goal", `week:${dateOf(monday)}`, null, {}, player.weekGold, true);
  }
}

/** A community snapshot older than this gives no "live" alert (undercutLive, dealList). */
export const GOBLIN_LIVE_SECONDS = 30 * 60;
/** A price older than this is not "now": no Money alert reads it. */
const PRICE_FRESH_SECONDS = 6 * 3_600;
/** The Sniper's vendor rule (Engine/Opportunities.lua): 50 copper a unit and 10% of the price. */
const VENDOR_MIN_PROFIT = 50;
const VENDOR_MIN_SHARE = 0.1;
/** The Sniper's jackpot: 95% or more below normal is a bait or a mistake, not a deal to count on. */
const JACKPOT_SHARE = 0.05;
/** A price 95% or more below normal: a bait or a mistake (the Sniper's jackpot), never a deal to count on. */
export function isJackpot(f: { price: number | null; normal: number | null }): boolean {
  return f.price !== null && f.normal !== null && f.price <= f.normal * JACKPOT_SHARE;
}
/** A vendor item worth posting: the auction house pays 3 times what the vendor asks. */
const VENDOR_TO_AH_TIMES = 3;

/** A market item with a price seen in the last 6 hours. */
type Priced = MarketItemFact & { price: number; seenAt: number };

/** The item's fact when its price is "now" (seen in the last 6 hours), else null. */
function priced(r: Run, itemId: number): Priced | null {
  const f = r.market?.items.get(itemId);
  if (!f || f.price === null || f.price <= 0 || f.seenAt === null || r.now - f.seenAt > PRICE_FRESH_SECONDS) return null;
  return f as Priced;
}

/** A price to buy at: seen in the last 30 minutes (an older listing may be gone). */
function livePrice(r: Run, itemId: number): Priced | null {
  const f = priced(r, itemId);
  return f && r.now - f.seenAt <= GOBLIN_LIVE_SECONDS ? f : null;
}

/** What selling on the auction house brings: the price minus the 5% cut (whole copper). */
export function afterAhCut(copper: number): number {
  return Math.floor(copper * (1 - AH_CUT));
}

/** Every market item with a price to buy at (seen in the last 30 minutes). */
function liveItems(r: Run): Priced[] {
  const out: Priced[] = [];
  for (const id of r.market?.items.keys() ?? []) {
    const f = livePrice(r, id);
    if (f) out.push(f);
  }
  return out;
}

/** The community snapshot is younger than 30 minutes. */
const live = (r: Run): boolean => r.market !== null && r.now - r.market.generatedAt <= GOBLIN_LIVE_SECONDS;

/**
 * Buy cheap: lists, vendor, disenchant, flip and vendor-to-auction-house deals, only on a price seen
 * in the last 30 minutes. What is sold again on the auction house counts without its 5% cut.
 */
function buyCheap(r: Run): void {
  const { settings } = r;
  if (r.may("dealList") && live(r)) {
    for (const list of r.player.lists) {
      for (const i of list.items) {
        const f = livePrice(r, i.itemId);
        if (!f) continue;
        const hit = i.target !== null ? f.price <= i.target : f.normal !== null && f.price <= f.normal * (1 - settings.discount);
        if (!hit) continue;
        const vars: GoblinFired["vars"] = { item: itemVar(f.itemId), price: f.price };
        if (i.target !== null) vars.target = i.target;
        if (f.normal !== null) vars.normal = f.normal;
        r.fire("dealList", `item:${f.itemId}`, f.itemId, vars, null);
      }
    }
  }
  for (const f of liveItems(r)) {
    // A deal is one unit (quantity is everything on sale, not the units at this price): the
    // profit is of one, and one must fit the budget.
    const affordable = f.price <= settings.budget;
    if (r.may("dealNpc") && f.vendorSell !== null && affordable) {
      const each = f.vendorSell - f.price;
      if (each >= VENDOR_MIN_PROFIT && each >= f.price * VENDOR_MIN_SHARE && each >= settings.minProfit) {
        r.fire("dealNpc", `item:${f.itemId}`, f.itemId, { item: itemVar(f.itemId), price: f.price }, each);
      }
    }
    if (r.may("dealDe") && f.deValue !== null && affordable) {
      const each = afterAhCut(f.deValue) - f.price; // the materials are sold on the auction house
      if (each >= settings.minProfit) {
        r.fire("dealDe", `item:${f.itemId}`, f.itemId, { item: itemVar(f.itemId), price: f.price }, each);
      }
    }
    if (r.may("dealFlip") && f.normal !== null && affordable) {
      const cheap = f.price <= f.normal * (1 - settings.discount) && !isJackpot(f);
      const sells = f.soldPerDay !== null && f.soldPerDay > 0;
      const trusted = f.senders >= 2 || f.mine;
      const each = afterAhCut(f.normal) - f.price;
      if (cheap && sells && trusted && each >= settings.minProfit) {
        r.fire("dealFlip", `item:${f.itemId}`, f.itemId, { item: itemVar(f.itemId), price: f.price, normal: f.normal }, each);
      }
    }
    // Day one has no sales yet (null): only "nobody buys it" (0) stops it.
    if (r.may("vendorToAh") && f.vendorBuy !== null && f.soldPerDay !== 0) {
      const each = afterAhCut(f.price) - f.vendorBuy;
      if (f.price >= f.vendorBuy * VENDOR_TO_AH_TIMES && each >= settings.minProfit) {
        r.fire("vendorToAh", `item:${f.itemId}`, f.itemId, { item: itemVar(f.itemId), price: f.price, vendorBuy: f.vendorBuy }, each);
      }
    }
  }
}

/** Sell now: the price is 25% above normal. */
const SELL_NOW_SHARE = 1.25;
/** Few on sale: at most 20% of the normal quantity. */
const LOW_SUPPLY_SHARE = 0.2;
/** The best weekday is 10% above the week's average. */
const BEST_DAY_SHARE = 1.1;
/** Expired this many times: the price does not sell. */
const NOT_SELLING_TIMES = 3;
/** Brasília is UTC-3 all year (the weekday pattern is of Brasília days). */
const BRASILIA_OFFSET = -3 * 3_600;

/** Units the player has of each item (bags, bank and mail of every character of the market). */
function heldCounts(player: PlayerFacts): Map<number, number> {
  const out = new Map<number, number>();
  for (const h of player.holdings) out.set(h.itemId, (out.get(h.itemId) ?? 0) + h.quantity);
  return out;
}

/** Sell better: undercut now, sell now, few on sale, the best weekday, a price that does not sell, idle gold. */
function sellBetter(r: Run): void {
  const { settings, player, now } = r;
  if (r.may("undercutLive") && live(r)) {
    // One alert per item and character (10 stacks undercut are one alert); "mine" is the dearest.
    const undercut = new Map<string, { itemId: number; character: string; mine: number; price: number }>();
    for (const a of player.auctions) {
      const f = priced(r, a.itemId);
      // The lowest price may be your own listing: then nobody undercut you.
      const cheapest = !!f && player.auctions.some((o) => o.itemId === a.itemId && o.unitPrice <= f.price);
      if (!f || a.unitPrice <= f.price || cheapest) continue;
      const id = `${a.itemId}:${a.character}`;
      const before = undercut.get(id);
      if (!before || a.unitPrice > before.mine) undercut.set(id, { itemId: a.itemId, character: a.character, mine: a.unitPrice, price: f.price });
    }
    for (const [id, u] of undercut) {
      r.fire("undercutLive", `item:${id}`, u.itemId, { item: itemVar(u.itemId), character: u.character, mine: u.mine, price: u.price }, null);
    }
  }

  const tomorrow = Math.floor((now + BRASILIA_OFFSET) / DAY) + 1;
  const weekdayTomorrow = (((tomorrow + 4) % 7) + 7) % 7; // day 0 is a Thursday; 0 = Sunday
  for (const [itemId, count] of heldCounts(player)) {
    const f = priced(r, itemId);
    if (!f || count <= 0) continue;
    if (r.may("sellNow") && f.normal !== null && f.price >= f.normal * SELL_NOW_SHARE) {
      const gain = (f.price - f.normal) * count;
      if (gain >= settings.minProfit) {
        r.fire("sellNow", `item:${itemId}`, itemId, { item: itemVar(itemId), price: f.price, normal: f.normal, count }, gain);
      }
    }
    if (r.may("lowSupply") && f.normalQuantity !== null && f.normalQuantity > 0 && f.quantity <= f.normalQuantity * LOW_SUPPLY_SHARE) {
      // minProfit: what the units you have bring now. gold: what they bring above normal.
      const worth = f.price * count;
      const gold = f.normal !== null ? Math.max(0, (f.price - f.normal) * count) : null;
      if (worth >= settings.minProfit) {
        r.fire("lowSupply", `item:${itemId}`, itemId, { item: itemVar(itemId), quantity: f.quantity, count }, gold);
      }
    }
    if (r.may("bestDay") && f.weekday) {
      const best = f.weekday[weekdayTomorrow];
      const known = f.weekday.filter((p): p is number => p !== null);
      const average = known.reduce((s, p) => s + p, 0) / known.length;
      if (best !== null && best !== undefined && best === Math.max(...known) && best >= average * BEST_DAY_SHARE) {
        r.fire("bestDay", `item:${itemId}:${dateOf(tomorrow)}`, itemId, { item: itemVar(itemId), price: best }, Math.round((best - average) * count), true);
      }
    }
  }

  if (r.may("notSelling")) {
    for (const a of player.auctions) {
      const f = priced(r, a.itemId);
      // The suggestion is the normal price: only when the auction asks more than that.
      if (!f || f.normal === null || a.expiredTimes < NOT_SELLING_TIMES || a.unitPrice <= f.normal) continue;
      r.fire("notSelling", `item:${a.itemId}:${a.character}`, a.itemId, { item: itemVar(a.itemId), character: a.character, times: a.expiredTimes, normal: f.normal }, null);
    }
  }

  if (r.may("idleGold")) {
    const idle = new Map<number, { count: number; since: number }>();
    for (const h of player.holdings) {
      if (h.heldSince === null || now - h.heldSince < settings.idleDays * DAY) continue;
      const i = idle.get(h.itemId) ?? { count: 0, since: h.heldSince };
      idle.set(h.itemId, { count: i.count + h.quantity, since: Math.min(i.since, h.heldSince) });
    }
    for (const [itemId, i] of idle) {
      const f = priced(r, itemId);
      if (!f || f.normal === null || i.count <= 0) continue;
      r.fire("idleGold", `item:${itemId}`, itemId, { item: itemVar(itemId), count: i.count, days: Math.floor((now - i.since) / DAY) }, i.count * f.normal);
    }
  }
}

/** A material 15% below its normal price is "cheap". */
const CHEAP_MAT_SHARE = 0.85;

/**
 * The profit of one craft with today's prices: the product (its price now, else its normal price)
 * less the 5% auction house cut, minus the materials at their price now. Null when the product or
 * any material has no price, or the recipe has no materials (a broken row is no free profit).
 */
function craftProfit(r: Run, recipe: PlayerFacts["recipes"][number]): number | null {
  if (recipe.mats.length === 0) return null;
  const product = r.market?.items.get(recipe.productId);
  const sells = priced(r, recipe.productId)?.price ?? product?.normal ?? null;
  if (sells === null) return null;
  let cost = 0;
  for (const m of recipe.mats) {
    const f = priced(r, m.itemId);
    if (!f) return null;
    cost += f.price * m.count;
  }
  return afterAhCut(sells * recipe.productCount) - cost;
}

/** Craft: cheap materials for a recipe of yours, a recipe that turned profitable. */
function craft(r: Run): void {
  const { settings, market, memory } = r;
  if (!market) return;
  const profits = (memory.profit ??= new Map());
  const seen = new Set<number>();
  for (const recipe of r.player.recipes) {
    if (seen.has(recipe.recipeId)) continue; // two characters know it: one alert
    seen.add(recipe.recipeId);
    const profit = craftProfit(r, recipe);
    if (profit === null) continue;
    const vars = { name: recipe.name, character: recipe.character };
    const key = `recipe:${recipe.recipeId}`;
    if (r.may("cheapMats") && profit >= settings.minProfit) {
      const cheap = recipe.mats.some((m) => {
        const f = priced(r, m.itemId);
        return !!f && f.normal !== null && f.price <= f.normal * CHEAP_MAT_SHARE;
      });
      if (cheap) r.fire("cheapMats", key, recipe.productId, vars, profit);
    }
    // From a loss the last time it looked to minProfit or more now. It learns even when off.
    const memo = `${market.market}:${recipe.recipeId}`;
    const before = profits.get(memo);
    if (r.may("recipeProfit") && before !== undefined && before < 0 && profit >= settings.minProfit) {
      r.fire("recipeProfit", key, recipe.productId, vars, profit);
    }
    profits.set(memo, profit);
  }
}

/**
 * The 18 new alerts (the 7 with `legacy` are the rules of alerts.ts) against the facts. Returns
 * what fires now. An alert fires only when it is on, awake on this market (goblinReady) and not
 * fired about the same key inside GOBLIN_REPEAT_SECONDS (`memory`, the service's own record). The
 * Money alerts need the market (null for the free version). `localHour` (0-23) places the daily
 * summary and the week. The engine writes `memory.profit` (the recipes' profit now) and
 * `memory.readyAt` (the cooldown cycles); the rest of the memory is the caller's.
 */
export function evaluateGoblin(
  settings: GoblinSettings,
  market: MarketFacts | null,
  player: PlayerFacts,
  memory: GoblinMemory,
  now: number,
  localHour: number,
): GoblinFired[] {
  const out: GoblinFired[] = [];
  const taken = new Set<string>();
  const run: Run = {
    settings, market, player, memory, now, localHour,
    may: (id) => {
      const def = DEFS.get(id);
      return !!def && def.legacy === null && settings.on[id] && (def.side === "qol" || market !== null) && goblinReady(def, market).ready;
    },
    fire: (alert, key, itemId, vars, gold, once = false) => {
      const memo = goblinMemo(alert, key);
      const last = memory.last.get(memo);
      if (taken.has(memo) || (last !== undefined && (once || now - last < GOBLIN_REPEAT_SECONDS))) return;
      taken.add(memo);
      out.push(once ? { alert, key, itemId, vars, gold, at: now, once } : { alert, key, itemId, vars, gold, at: now });
    },
  };
  qualityOfLife(run);
  if (market) {
    buyCheap(run);
    sellBetter(run);
    craft(run);
  }
  return out;
}

/** The alerts the Today tab ranks, and what each one asks the player to do. */
const TODAY_ACTIONS: Partial<Record<GoblinAlertId, TodayRow["action"]>> = {
  undercutLive: "repost",
  sellNow: "post",
  lowSupply: "post",
  dealFlip: "buy",
  dealNpc: "buy",
  dealDe: "buy",
  cheapMats: "craft",
  recipeProfit: "craft",
};

/**
 * Does the row read a community price for this item: its price now when that is fresh and not
 * your own scan, else its normal price (the community's daily history) when there is one.
 */
function communityPrice(fact: MarketItemFact | undefined, now: number): boolean {
  if (!fact) return false;
  const fresh = fact.price !== null && fact.price > 0 && fact.seenAt !== null && now - fact.seenAt <= PRICE_FRESH_SECONDS;
  return fresh ? !fact.mine : fact.normal !== null;
}

/** What one alert means as a row of Today, or null when it is no row. */
function todayRow(f: GoblinFired, action: TodayRow["action"], market: MarketFacts, player: PlayerFacts, held: Map<number, number>): TodayRow | null {
  if (f.itemId === null) return null;
  const itemId = f.itemId;
  const fact = market.items.get(itemId);
  const cloud = (...ids: number[]): TodayRow["source"] => (ids.some((id) => communityPrice(market.items.get(id), player.now)) ? "cloud" : "user");
  // Posting reads the normal price, and so does a deal to resell: always the community's history.
  const source = action === "post" || f.alert === "dealFlip" ? "cloud" : cloud(itemId);
  const base = { action, itemId, reason: f.alert, source };
  switch (action) {
    case "repost": {
      // The units of that character's undercut auctions of the item, at the price that sells now.
      const price = Number(f.vars.price);
      const count = player.auctions
        .filter((o) => o.itemId === itemId && o.character === f.vars.character && o.unitPrice > price)
        .reduce((sum, o) => sum + o.quantity, 0);
      if (count <= 0) return null;
      return { ...base, count, gold: Math.floor(count * price), vars: { ...f.vars, count } };
    }
    case "post": {
      // What you hold, up to one day of sales; the gold is what they bring above normal. Nothing
      // above normal (a lowSupply with no price above normal) is no row: the alert itself still fires.
      if (!fact || fact.price === null || fact.normal === null || fact.price <= fact.normal) return null;
      // soldPerDay has one decimal: whole units, whole copper.
      const count = Math.min(held.get(itemId) ?? 0, Math.max(1, Math.floor(fact.soldPerDay ?? 1)));
      const gold = Math.floor((fact.price - fact.normal) * count);
      if (count <= 0 || gold <= 0) return null;
      const where = player.holdings.filter((h) => h.itemId === itemId).sort((x, y) => y.quantity - x.quantity)[0];
      const vars: TodayRow["vars"] = { ...f.vars, count, normal: fact.normal };
      if (fact.normalQuantity !== null) vars.normalQuantity = fact.normalQuantity;
      if (where) Object.assign(vars, { character: where.character, where: where.where });
      return { ...base, count, gold, vars };
    }
    case "buy": {
      // One unit (quantity is everything on sale, not the units at this price). No jackpot: a bait or a mistake.
      if (fact && isJackpot(fact)) return null;
      const vars: TodayRow["vars"] = { ...f.vars };
      if (fact?.normal != null) vars.normal = fact.normal;
      if (fact?.soldPerDay != null) vars.soldPerDay = fact.soldPerDay;
      return { ...base, count: 1, gold: Math.floor(f.gold ?? 0), vars };
    }
    case "craft": {
      // As many as the materials you hold make, up to one day of sales of the product; at least
      // one (its materials are on sale).
      const recipe = player.recipes.find((r) => `recipe:${r.recipeId}` === f.key);
      if (!recipe || f.gold === null) return null;
      const make = Math.min(...recipe.mats.map((m) => Math.floor((held.get(m.itemId) ?? 0) / Math.max(1, m.count))));
      const sold = fact?.soldPerDay ?? 0;
      const cap = sold > 0 ? Math.max(1, Math.floor(sold / recipe.productCount)) : 1;
      const count = Math.max(1, Math.min(Number.isFinite(make) ? make : 1, cap));
      return {
        ...base, source: cloud(recipe.productId, ...recipe.mats.map((m) => m.itemId)), count, gold: Math.floor(f.gold * count),
        vars: { item: itemVar(itemId), ...f.vars, profit: f.gold, count },
      };
    }
  }
}

/**
 * The Today tab: what to do now to make the most gold with what is in your bags and banks. Repost
 * what was undercut, post what is scarce or dear, buy the deals, craft what pays. The SAME rules
 * and filters as the alerts (evaluateGoblin), whatever the alert switches say (those are about
 * notifications), with no memory: everything true now counts. A deal is one unit; posting and
 * crafting count up to one day of sales. A jackpot never enters. Most gold first; a tie goes to
 * what sells more per day. Needs the community market: without it (the free version) it is empty.
 */
export function rankToday(market: MarketFacts | null, player: PlayerFacts, settings: GoblinSettings, limit = 5): TodayRow[] {
  if (!market || limit <= 0) return [];
  const on = Object.fromEntries(GOBLIN_ALERTS.map((a) => [a.id, a.id in TODAY_ACTIONS])) as GoblinSettings["on"];
  // Today asks "does it pay now", not "did it turn profitable": every recipe comes from a loss.
  const profit = new Map(player.recipes.map((r) => [`${market.market}:${r.recipeId}`, -1]));
  // The local hour only places the daily summary and the week (quality of life, off here).
  const fired = evaluateGoblin({ ...settings, on }, market, player, { last: new Map(), profit }, player.now, 12);
  const held = heldCounts(player);
  const rows = new Map<string, TodayRow>();
  for (const f of fired) {
    const action = TODAY_ACTIONS[f.alert];
    const row = action ? todayRow(f, action, market, player, held) : null;
    if (!row) continue;
    const id = `${row.action}:${row.itemId}`;
    const before = rows.get(id);
    if (before && row.action === "repost") {
      // Several undercut auctions of one item: one row with all their units; "mine" is the dearest
      // of them (the one most undercut).
      const count = before.count + row.count;
      const mine = Math.max(Number(before.vars.mine), Number(row.vars.mine));
      rows.set(id, { ...before, count, gold: before.gold + row.gold, vars: { ...before.vars, count, mine } });
    } else if (!before || row.gold > before.gold) {
      rows.set(id, row); // one row per action and item: the reason worth the most
    }
  }
  const sells = (itemId: number): number => market.items.get(itemId)?.soldPerDay ?? -1;
  return [...rows.values()].sort((a, b) => b.gold - a.gold || sells(b.itemId) - sells(a.itemId)).slice(0, limit);
}
