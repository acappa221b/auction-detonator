/**
 * Goblin Manager: the player facts the alert engine reads (packages/shared PlayerFacts). What your
 * characters of the server shown have: auctions still up, bags, bank and mail, the gold in the
 * mail, profession cooldowns, recipes, item lists, yesterday's summary and this week's gold.
 * Only the addon files' own data: nothing here needs the community.
 *
 * One auction house at a time: a market key is region:ruleset:faction ("US:pvp:Alliance", the
 * addon's Compat.GetMarketKey). Auctions, bags/bank/mail, mail gold and recipes are of the
 * characters of that market only (a Horde alt is never checked against Alliance prices).
 * Cooldowns, lists, yesterday and the week are the player's: every character of the server shown.
 */
import type { GoblinSummaryEvent, PlayerFacts } from "@apedo/shared";
import { transaction, type Database } from "../db/database";
import { listsView } from "../lists";
import { auctionsView } from "../market";
import { inventoryView } from "../stock";

const DAY = 86_400;
/** "Not selling" counts the expired auctions of this many days. */
const EXPIRED_DAYS = 14;
const HELD_SOURCES = ["bags", "bank", "mail"] as const;
/** The Summary's timeline keeps the newest this many events. */
const SUMMARY_EVENTS = 20;
/** Auction house mails of one kind, item and character this close are one event (seconds). */
const MERGE_SECONDS = 600;

interface CharacterRow {
  key: string;
  faction: string | null;
  ruleset: string | null;
  lastSeen: number | null;
}

/** The markets each character scanned (events of kind scan): where it really plays. */
function scannedMarkets(db: Database): Map<string, Set<string>> {
  const out = new Map<string, Set<string>>();
  for (const r of db.prepare(
    "SELECT DISTINCT character_key AS c, market_key AS m FROM events WHERE kind = 'scan' AND character_key IS NOT NULL AND market_key IS NOT NULL",
  ).all() as Array<{ c: string; m: string }>) {
    const set = out.get(r.c) ?? new Set<string>();
    set.add(r.m);
    out.set(r.c, set);
  }
  return out;
}

/** Does the character play on this market: the markets it scanned, else its faction and ruleset. */
function playsOn(c: CharacterRow, marketKey: string, scanned: Map<string, Set<string>>): boolean {
  const own = scanned.get(c.key);
  if (own && own.size > 0) return own.has(marketKey);
  const parts = marketKey.split(":");
  if (parts.length < 3) return false;
  const ruleset = parts[1];
  const faction = parts.slice(2).join(":");
  return c.faction === faction && (c.ruleset === null || c.ruleset === ruleset);
}

/** The characters of the server shown, the one played last first. */
function characterRows(db: Database): CharacterRow[] {
  return db.prepare(
    "SELECT key, faction, ruleset, last_seen AS lastSeen FROM characters WHERE key LIKE 'Player-%' AND in_scope(key) ORDER BY last_seen DESC",
  ).all() as unknown as CharacterRow[];
}

/** The characters (keys) of the server shown that play on a market ("US:pvp:Alliance"). */
export function marketCharacters(db: Database, marketKey: string): Set<string> {
  const scanned = scannedMarkets(db);
  return new Set(characterRows(db).filter((c) => playsOn(c, marketKey, scanned)).map((c) => c.key));
}

/**
 * Of these market keys (the newest first), the one of the character played last; else the first.
 * Keeps the Goblin on the auction house you are playing, whatever was scanned last.
 */
export function marketOfPlayer(db: Database, markets: string[]): string | null {
  if (markets.length === 0) return null;
  const scanned = scannedMarkets(db);
  for (const c of characterRows(db)) {
    if (c.lastSeen === null) continue;
    const found = markets.find((m) => playsOn(c, m, scanned));
    if (found) return found;
  }
  return markets[0];
}

/** Local midnight (this PC's time zone) of the day of a Unix time, `days` days later. */
function localMidnight(t: number, days = 0): number {
  const d = new Date(t * 1000);
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() + days);
  return Math.floor(d.getTime() / 1000);
}

/** Yesterday (the local day before the day of `now`): from its midnight to today's. */
function yesterdayWindow(now: number): { start: number; end: number } {
  return { start: localMidnight(now, -1), end: localMidnight(now) };
}

/** Monday 00:00 (local) of the week of a Unix time. */
function localWeekStart(t: number): number {
  const weekday = new Date(t * 1000).getDay(); // 0 = Sunday
  return localMidnight(t, -((weekday + 6) % 7));
}

/**
 * Keeps since when each owner holds each item (table goblin_held): a new item starts now, an item
 * gone loses its row. Every owner, not only the server shown. Call it before playerFacts.
 */
export function recordHoldings(db: Database, now: number): void {
  transaction(db, () => {
    const held = db.prepare(
      `SELECT DISTINCT owner, item_id AS itemId FROM inventory_items
       WHERE source IN ('bags', 'bank', 'mail') AND count - bound > 0`,
    ).all() as Array<{ owner: string; itemId: number }>;
    const keep = new Set(held.map((h) => `${h.owner}|${h.itemId}`));
    const insert = db.prepare("INSERT OR IGNORE INTO goblin_held (owner, item_id, since) VALUES (?, ?, ?)");
    for (const h of held) insert.run(h.owner, h.itemId, now);
    const remove = db.prepare("DELETE FROM goblin_held WHERE owner = ? AND item_id = ?");
    for (const r of db.prepare("SELECT owner, item_id AS itemId FROM goblin_held").all() as Array<{ owner: string; itemId: number }>) {
      if (!keep.has(`${r.owner}|${r.itemId}`)) remove.run(r.owner, r.itemId);
    }
  });
}

/**
 * The facts of the server shown now (in_scope) for one market key ("US:pvp:Alliance"; null: no
 * auction house known, every character), at `now` (Unix seconds).
 */
/** `goblin`: the account has the Goblin Manager; without it, its Money alerts (undercutLive) are not counted. */
export function playerFacts(db: Database, market: string | null, now: number, goblin = true): PlayerFacts {
  const names = new Map((db.prepare("SELECT key, name FROM characters").all() as Array<{ key: string; name: string }>).map((c) => [c.key, c.name]));
  const nameOf = (key: string): string => names.get(key) ?? key;
  const players = market ? marketCharacters(db, market) : null;
  const here = (key: string): boolean => players === null || players.has(key);

  // Expired auctions of the last days, per character and item name.
  const expiredBy = new Map<string, number>();
  for (const r of db.prepare(
    `SELECT character_key AS c, json_extract(payload, '$.n') AS n, COUNT(*) AS times FROM events
     WHERE kind = 'ledger' AND json_extract(payload, '$.k') = 'expired' AND occurred_at >= ? AND in_scope(character_key)
     GROUP BY character_key, json_extract(payload, '$.n')`,
  ).all(now - EXPIRED_DAYS * DAY) as Array<{ c: string | null; n: string | null; times: number }>) {
    if (r.c && r.n) expiredBy.set(`${r.c}|${r.n}`, r.times);
  }

  const auctions: PlayerFacts["auctions"] = [];
  for (const a of auctionsView(db, () => now * 1000).rows) {
    if ((a.state !== "active" && a.state !== "undercut") || a.itemId === null || a.unitPrice === null || !here(a.owner)) continue;
    auctions.push({
      key: `${a.owner}|${a.itemId}|${a.unitPrice}|${a.endsAt}`, itemId: a.itemId, character: nameOf(a.owner), unitPrice: a.unitPrice,
      quantity: a.quantity, endsAt: a.endsAt, expiredTimes: a.itemName ? expiredBy.get(`${a.owner}|${a.itemName}`) ?? 0 : 0,
    });
  }

  const since = new Map((db.prepare("SELECT owner, item_id AS itemId, since FROM goblin_held").all() as Array<{ owner: string; itemId: number; since: number }>)
    .map((h) => [`${h.owner}|${h.itemId}`, h.since]));
  const holdings: PlayerFacts["holdings"] = [];
  for (const r of inventoryView(db).rows) {
    const where = HELD_SOURCES.find((s) => s === r.source);
    if (!where || r.itemId === null || !names.has(r.owner) || !here(r.owner)) continue;
    holdings.push({ itemId: r.itemId, character: nameOf(r.owner), where, quantity: r.quantity, heldSince: since.get(`${r.owner}|${r.itemId}`) ?? null });
  }

  const mailGold = (db.prepare("SELECT owner, gold FROM mail_summaries WHERE in_scope(owner) AND gold > 0 ORDER BY owner").all() as Array<{ owner: string; gold: number }>)
    .filter((m) => here(m.owner)).map((m) => ({ character: nameOf(m.owner), copper: m.gold }));

  const cooldowns = (db.prepare("SELECT character_key AS c, name, ready_at AS readyAt FROM cooldowns WHERE in_scope(character_key) ORDER BY ready_at").all() as Array<{
    c: string; name: string | null; readyAt: number;
  }>).map((cd) => ({ character: nameOf(cd.c), name: cd.name ?? "?", readyAt: cd.readyAt }));

  const recipes = (db.prepare(
    "SELECT character_key AS c, recipe_id AS recipeId, name, output_id AS productId, yield, reagents FROM recipes WHERE in_scope(character_key) AND output_id IS NOT NULL",
  ).all() as Array<{ c: string; recipeId: number; name: string | null; productId: number; yield: number; reagents: string }>).filter((r) => here(r.c)).map((r) => {
    let mats: Array<{ itemId: number; count: number }> = [];
    try {
      mats = (JSON.parse(r.reagents) as Array<[number, number]>).map(([itemId, count]) => ({ itemId, count }));
    } catch {
      // A broken row has no materials: the engine skips a recipe without materials.
    }
    return { recipeId: r.recipeId, name: r.name ?? `#${r.recipeId}`, character: nameOf(r.c), productId: r.productId, productCount: Math.max(1, r.yield), mats };
  });

  const lists = listsView(db).map((l) => ({ name: l.name, items: l.items.map((i) => ({ itemId: i.itemId, target: i.target })) }));

  // Yesterday and this week: the auction house mail of your characters (sold, expired).
  const { start: yesterdayStart, end: today } = yesterdayWindow(now);
  const mail = db.prepare(
    `SELECT json_extract(payload, '$.k') AS k, COUNT(*) AS n, COALESCE(SUM(json_extract(payload, '$.g')), 0) AS g FROM events
     WHERE kind = 'ledger' AND json_extract(payload, '$.k') IN ('sold', 'expired') AND occurred_at >= ? AND occurred_at < ? AND in_scope(character_key)
     GROUP BY json_extract(payload, '$.k')`,
  );
  const y = new Map((mail.all(yesterdayStart, today) as Array<{ k: string; n: number; g: number }>).map((r) => [r.k, r]));
  const week = new Map((mail.all(localWeekStart(now), now + 1) as Array<{ k: string; n: number; g: number }>).map((r) => [r.k, r]));
  // The undercuts the Summary lists (one per item and character, of the characters shown).
  const undercut = alertEvents(db, yesterdayStart, today, goblin).filter((e) => e.kind === "undercut").length;

  return {
    now,
    auctions,
    holdings,
    mailGold,
    cooldowns,
    recipes,
    lists,
    yesterday: { sold: y.get("sold")?.n ?? 0, soldGold: Math.round(y.get("sold")?.g ?? 0), undercut, expired: y.get("expired")?.n ?? 0 },
    weekGold: Math.round(week.get("sold")?.g ?? 0),
  };
}

/**
 * Yesterday's timeline for the Summary, newest first (at most 20). Sales and expired auctions come
 * from the auction house mail, like yesterday's counts (an alert rule is not needed for them, and
 * the time is the mail's own): the mails of one kind, item and character 10 minutes or less
 * apart are one event (`stacks` mails, their units and gold added up). Undercut and mail-expiring
 * come from the alert history (rules and Goblin): one undercut per item and character and one mail
 * alert per character (the newest). Without the Goblin Manager (`goblin` false) its live undercuts
 * (a Money alert) are left out.
 * Characters of the server shown.
 */
export function summaryEvents(db: Database, now: number, goblin = true): GoblinSummaryEvent[] {
  const { start, end } = yesterdayWindow(now);
  const names = new Map((db.prepare("SELECT key, name FROM characters").all() as Array<{ key: string; name: string }>).map((c) => [c.key, c.name]));
  const idOf = db.prepare("SELECT item_id AS id FROM item_names WHERE name = ? LIMIT 1");
  const out: GoblinSummaryEvent[] = [];

  // Newest first: a mail joins the open event of its kind, item and character when it is at most
  // 10 minutes older than that event's oldest mail.
  const open = new Map<string, { event: GoblinSummaryEvent; oldest: number }>();
  for (const m of db.prepare(
    `SELECT occurred_at AS at, character_key AS c, json_extract(payload, '$.k') AS k, json_extract(payload, '$.n') AS n,
       json_extract(payload, '$.id') AS itemId, json_extract(payload, '$.q') AS q, json_extract(payload, '$.g') AS g FROM events
     WHERE kind = 'ledger' AND json_extract(payload, '$.k') IN ('sold', 'expired') AND occurred_at >= ? AND occurred_at < ? AND in_scope(character_key)
     ORDER BY occurred_at DESC, id`,
  ).all(start, end) as Array<{ at: number; c: string | null; k: "sold" | "expired"; n: string | null; itemId: number | null; q: number | null; g: number | null }>) {
    const itemId = m.itemId ?? (m.n ? (idOf.get(m.n) as { id: number } | undefined)?.id ?? null : null);
    const character = m.c ? names.get(m.c) ?? m.c : "?";
    const gold = m.k === "sold" && m.g !== null && m.g > 0 ? Math.round(m.g) : null;
    const quantity = typeof m.q === "number" && m.q > 0 ? m.q : null;
    const id = `${m.k}|${itemId ?? m.n}|${character}`;
    const group = open.get(id);
    if (group && group.oldest - m.at <= MERGE_SECONDS) {
      const e = group.event;
      e.stacks = (e.stacks ?? 1) + 1;
      if (quantity !== null) e.quantity = (e.quantity ?? 0) + quantity;
      if (gold !== null) e.gold = (e.gold ?? 0) + gold;
      group.oldest = m.at;
      continue;
    }
    const event: GoblinSummaryEvent = { at: m.at, kind: m.k, itemId, character, gold, quantity, stacks: 1, vars: m.n ? { item: m.n } : {} };
    open.set(id, { event, oldest: m.at });
    out.push(event);
  }

  out.push(...alertEvents(db, start, end, goblin));
  // Stable: at the same second the mail comes before the alerts.
  return out.sort((x, y) => y.at - x.at).slice(0, SUMMARY_EVENTS);
}

/**
 * Undercut and mail-expiring alerts of a period (alert history: rules and Goblin), newest first, of
 * the characters shown. One undercut per item and character (the rule and the Goblin see the same
 * auction) and one mail alert per character: the newest. The Goblin's undercutLive only with `goblin`.
 */
function alertEvents(db: Database, start: number, end: number, goblin: boolean): GoblinSummaryEvent[] {
  const characters = db.prepare("SELECT key, name FROM characters WHERE in_scope(key)").all() as Array<{ key: string; name: string }>;
  const keyOf = new Map(characters.map((c) => [c.name, c.key]));
  const out: GoblinSummaryEvent[] = [];
  const mailGold = db.prepare("SELECT gold FROM mail_summaries WHERE owner = ? AND gold > 0");
  const undercut = new Set<string>();
  const mail = new Set<string>();
  for (const a of db.prepare(
    `SELECT at, kind, item_id AS itemId, vars FROM alert_log WHERE kind IN ('undercut', ?, 'mail_expiring') AND at >= ? AND at < ?
     ORDER BY at DESC, id DESC`,
  ).all(goblin ? "undercutLive" : "undercut", start, end) as Array<{ at: number; kind: string; itemId: number | null; vars: string }>) {
    let vars: Record<string, unknown>;
    try {
      vars = JSON.parse(a.vars) as Record<string, unknown>;
    } catch {
      continue; // a broken row tells nothing
    }
    const character = typeof vars.character === "string" ? vars.character : null;
    const owner = character !== null ? keyOf.get(character) : undefined;
    if (character === null || owner === undefined) continue; // not a character shown
    const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
    if (a.kind === "mail_expiring") {
      if (mail.has(character)) continue; // one per character: the newest
      mail.add(character);
      const gold = num(vars.gold) ?? (mailGold.get(owner) as { gold: number } | undefined)?.gold ?? null;
      const days = num(vars.days);
      out.push({ at: a.at, kind: "mail", itemId: null, character, gold, quantity: null, stacks: null, vars: days !== null ? { days } : {} });
      continue;
    }
    const id = `${a.itemId}|${character}`;
    if (undercut.has(id)) continue; // the rule and the Goblin saw the same undercut
    undercut.add(id);
    const ev: GoblinSummaryEvent["vars"] = {};
    const mine = num(vars.mine);
    const price = num(vars.cheaper) ?? num(vars.price);
    if (mine !== null) ev.mine = mine;
    if (price !== null) ev.price = price;
    if (typeof vars.item === "string") ev.item = vars.item;
    out.push({ at: a.at, kind: "undercut", itemId: a.itemId, character, gold: null, quantity: null, stacks: null, vars: ev });
  }
  return out;
}
