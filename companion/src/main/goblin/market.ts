/**
 * Goblin Manager: the market facts the alert engine reads (packages/shared). Per item of one
 * community market: the price now (your own scan or the community: the newer one, the lower one
 * when both are from the last 30 minutes), the "normal" price and quantity from the community's
 * daily history, sold per day, the vendor prices and the weekday pattern, and what disenchanting
 * it is expected to give.
 *
 * The history is community_days: one row per item per Brasília day (UTC-3, no summer time),
 * written on every new community snapshot. "Normal" follows the Sniper's rule: the median of the
 * previous days (up to 7, without today), only with 2 days or more. On a new game it is null.
 *
 * Cost (5,000 items x 60 days): marketFacts reads only the 7 days it needs (28 for the weekday
 * pattern), the screens and the engine read it through cachedMarketFacts (one build per new data),
 * and recordCommunityDay touches only the items whose price, quantity or senders changed.
 */
import {
  disenchantYield,
  GOBLIN_LIVE_SECONDS,
  lowerMedian,
  splitMarketId,
  type MarketFacts,
  type MarketItemFact,
  type Snapshot,
  type SnapshotItem,
} from "@apedo/shared";
import vendorTable from "../../../../packages/shared/src/vendor-prices.json";
import { transaction, type Database } from "../db/database";
import { itemFacts } from "../items";

/** What a vendor asks for one, from the CMaNGOS lists the addon's NPC To AH uses (tools/gen-vendors.py). */
const VENDOR_PRICES = vendorTable as Record<string, number>;

const DAY = 86_400;
/** Brasília is UTC-3 all year. */
const BRASILIA_OFFSET = -3 * 3_600;
/** Days of history kept per market (today included). */
export const KEEP_DAYS = 60;
/** The normal price looks at this many previous days... */
const NORMAL_DAYS = 7;
/** ...and needs at least this many of them (the Sniper's MIN_HISTORY_DAYS). */
const MIN_NORMAL_DAYS = 2;
/** The weekday pattern needs 3 weeks of history... */
const WEEKDAY_MIN_DAYS = 21;
/** ...and reads the last 4 weeks (each weekday 4 times). */
const WEEKDAY_DAYS = 28;
/** A price older than this is not "now". */
const FRESH_SECONDS = 6 * 3_600;
/** Observations kept for one day; past this, every other one is dropped (the newest stays). */
export const MAX_SAMPLES = 128;
/** The cached facts are built again at least this often (the "price now" window moves with time). */
const CACHE_SECONDS = 600;
/** One drop bigger than this share of the quantity is not a sale (a listing taken off, a bait gone). */
const MAX_DROP_SHARE = 0.5;

/** The Brasília calendar day of a Unix time (day 0 = Thursday 1970-01-01). */
export function brasiliaDay(t: number): number {
  return Math.floor((t + BRASILIA_OFFSET) / DAY);
}

/** 0 = Sunday .. 6 = Saturday. */
function weekdayOf(day: number): number {
  return (((day + 4) % 7) + 7) % 7;
}

interface OpenDay {
  lastPrice: number;
  lastQuantity: number;
  lastSenders: number;
  sold: number;
  /** Read (and parsed) only when the item changed. */
  samples: Array<[number, number]> | null;
}

/** The day each market's closed days were last cleaned (once a day is enough), per database. */
const cleaned = new WeakMap<Database, Map<string, number>>();

function readSamples(text: string | null): Array<[number, number]> {
  if (!text) return [];
  try {
    const parsed = JSON.parse(text) as unknown;
    return Array.isArray(parsed) ? (parsed as Array<[number, number]>) : [];
  } catch {
    return [];
  }
}

/**
 * Writes the days of one new snapshot. An item counts only when its price, quantity or senders
 * changed (the same price seen again adds nothing), so a snapshot read twice changes nothing and
 * only the changed items read their samples. The day is the day the price was seen; only today
 * and yesterday are written. Returns the rows written.
 *
 * Sold: a quantity drop between two snapshots of the same day counts only when the senders stayed
 * the same (else the median just moved to another person's scan), a single drop above half the
 * quantity is ignored, and a day never sells more than its highest quantity.
 */
export function recordCommunityDay(db: Database, snapshot: Snapshot, now: number): number {
  const market = snapshot.market;
  const today = brasiliaDay(now);
  return transaction(db, () => {
    const open = new Map<string, OpenDay>();
    const rows = db.prepare(
      "SELECT item_id AS id, day, last_price, last_quantity, last_senders, sold FROM community_days WHERE market = ? AND day >= ?",
    ).all(market, today - 1) as Array<{ id: number; day: number; last_price: number; last_quantity: number; last_senders: number; sold: number }>;
    for (const r of rows) {
      open.set(`${r.id}:${r.day}`, { lastPrice: r.last_price, lastQuantity: r.last_quantity, lastSenders: r.last_senders, sold: r.sold, samples: null });
    }
    const samplesOf = db.prepare("SELECT samples FROM community_days WHERE market = ? AND item_id = ? AND day = ?");
    const upsert = db.prepare(
      `INSERT INTO community_days (market, item_id, day, median_price, median_quantity, last_price, last_quantity, last_seen, last_senders, sold, samples)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (market, item_id, day) DO UPDATE SET median_price = excluded.median_price,
         median_quantity = excluded.median_quantity, last_price = excluded.last_price, last_quantity = excluded.last_quantity,
         last_seen = excluded.last_seen, last_senders = excluded.last_senders, sold = excluded.sold, samples = excluded.samples`,
    );
    let written = 0;
    for (const [key, row] of Object.entries(snapshot.items) as Array<[string, SnapshotItem]>) {
      const [price, seenAt, quantity, senders] = row;
      const itemId = Number(key);
      const day = brasiliaDay(seenAt);
      // Yesterday's late prices still count; older ones were already written (or are too old).
      if (!Number.isInteger(itemId) || day < today - 1 || day > today + 1) continue;
      const prev = open.get(`${itemId}:${day}`);
      if (prev && prev.lastPrice === price && prev.lastQuantity === quantity && prev.lastSenders === senders) continue;
      const before = !prev ? [] : prev.samples
        ?? readSamples((samplesOf.get(market, itemId, day) as { samples: string | null } | undefined)?.samples ?? null);
      let samples = [...before, [price, quantity] as [number, number]];
      if (samples.length > MAX_SAMPLES) samples = samples.filter((_, i) => (samples.length - 1 - i) % 2 === 0);
      // Units that left between two snapshots of the same day (sold, or taken off: we cannot tell).
      const drop = prev && prev.lastSenders === senders ? prev.lastQuantity - quantity : 0;
      const counted = drop > 0 && drop <= prev!.lastQuantity * MAX_DROP_SHARE ? drop : 0;
      let highest = 0;
      for (const s of samples) highest = Math.max(highest, s[1]);
      const sold = Math.min((prev?.sold ?? 0) + counted, highest);
      upsert.run(
        market, itemId, day, lowerMedian(samples.map((s) => s[0])), lowerMedian(samples.map((s) => s[1])),
        price, quantity, seenAt, senders, sold, JSON.stringify(samples),
      );
      open.set(`${itemId}:${day}`, { lastPrice: price, lastQuantity: quantity, lastSenders: senders, sold, samples });
      written++;
    }
    // Closed days keep only their medians; past KEEP_DAYS they go. Once a day per market.
    const done = cleaned.get(db) ?? new Map<string, number>();
    cleaned.set(db, done);
    if (done.get(market) !== today) {
      db.prepare("UPDATE community_days SET samples = NULL WHERE market = ? AND day < ? AND samples IS NOT NULL").run(market, today - 1);
      db.prepare("DELETE FROM community_days WHERE market = ? AND day <= ?").run(market, today - KEEP_DAYS);
      done.set(market, today);
    }
    return written;
  });
}

interface Seen {
  price: number;
  quantity: number;
  at: number;
}

interface PastDay {
  day: number;
  price: number;
  quantity: number;
  sold: number;
}

/**
 * How many previous days (without today, the last KEEP_DAYS) have community history: what the
 * alerts wait for (goblinReady). One index lookup per day, without reading the rows.
 */
export function historyDaysOf(db: Database, market: string, now: number): number {
  const today = brasiliaDay(now);
  const any = db.prepare("SELECT 1 FROM community_days WHERE market = ? AND day = ? LIMIT 1");
  let days = 0;
  for (let day = today - KEEP_DAYS + 1; day < today; day++) if (any.get(market, day)) days++;
  return days;
}

const factsCache = new WeakMap<Database, Map<string, { key: string; facts: MarketFacts | null }>>();

/**
 * marketFacts, built once per new data: the same object comes back until a new community snapshot
 * (generated_at), a newer own scan of the market, a new file read (vendor prices), a new day or
 * CACHE_SECONDS (the "price now" window) changes the key. Nobody may change the object.
 */
export function cachedMarketFacts(db: Database, market: string, now: number): MarketFacts | null {
  const split = splitMarketId(market);
  if (!split) return null;
  const snapshot = (db.prepare("SELECT generated_at AS t FROM community_markets WHERE market = ?").get(market) as { t: number } | undefined)?.t ?? 0;
  const own = (db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?").get(split.marketKey) as { t: number | null }).t ?? 0;
  const file = (db.prepare("SELECT MAX(id) AS id FROM ingest_files").get() as { id: number | null }).id ?? 0;
  const key = `${snapshot}|${own}|${file}|${brasiliaDay(now)}|${Math.floor(now / CACHE_SECONDS)}`;
  const markets = factsCache.get(db) ?? new Map<string, { key: string; facts: MarketFacts | null }>();
  factsCache.set(db, markets);
  const hit = markets.get(market);
  if (hit && hit.key === key) return hit.facts;
  const facts = marketFacts(db, market, now);
  markets.set(market, { key, facts });
  return facts;
}

/**
 * The facts of one community market ("forever:US:pvp:Horde"). Your own scans are the ones of the
 * same market key ("US:pvp:Horde"). Null when the id is not a market or nothing is known of it.
 */
export function marketFacts(db: Database, market: string, now: number): MarketFacts | null {
  const split = splitMarketId(market);
  if (!split) return null;
  const today = brasiliaDay(now);
  const fresh = now - FRESH_SECONDS;

  let generatedAt: number | null = null;
  const community = new Map<number, Seen & { senders: number }>();
  const stored = db.prepare("SELECT generated_at AS t, data FROM community_markets WHERE market = ?").get(market) as
    | { t: number; data: string }
    | undefined;
  if (stored) {
    generatedAt = stored.t;
    try {
      const items = (JSON.parse(stored.data) as Partial<Snapshot>).items ?? {};
      for (const [id, [price, at, quantity, senders]] of Object.entries(items)) {
        community.set(Number(id), { price, at, quantity, senders });
      }
    } catch {
      // A broken snapshot is ignored: the next download replaces it.
    }
  }

  const own = new Map<number, Seen>();
  // SQLite returns the row of the MAX() for the bare columns. The index on (market, t) reads only
  // the last hours (left alone, SQLite reads every price of the market to skip the GROUP BY sort).
  for (const r of db.prepare(
    "SELECT item_id AS id, price, quantity, MAX(t) AS t FROM price_points INDEXED BY price_points_market_time WHERE market = ? AND t >= ? GROUP BY item_id",
  ).all(split.marketKey, fresh) as Array<{ id: number; price: number; quantity: number; t: number }>) {
    own.set(r.id, { price: r.price, quantity: r.quantity, at: r.t });
  }

  // Only the days used: the last 7 (normal, sold), or the last 28 once the weekday pattern exists.
  const historyDays = historyDaysOf(db, market, now);
  const window = historyDays >= WEEKDAY_MIN_DAYS ? WEEKDAY_DAYS : NORMAL_DAYS;
  const history = new Map<number, PastDay[]>();
  for (const r of db.prepare(
    "SELECT item_id AS id, day, median_price AS price, median_quantity AS quantity, sold FROM community_days WHERE market = ? AND day < ? AND day >= ?",
  ).all(market, today, today - window) as Array<{ id: number; day: number; price: number; quantity: number; sold: number }>) {
    const list = history.get(r.id) ?? [];
    list.push({ day: r.day, price: r.price, quantity: r.quantity, sold: r.sold });
    history.set(r.id, list);
  }

  if (!stored && own.size === 0 && historyDays === 0) return null;
  // The vendors you opened (the addon reads them) win over the CMaNGOS table.
  const vendorSeen = new Map(
    (db.prepare("SELECT item_id AS id, price FROM vendor_prices").all() as Array<{ id: number; price: number }>).map((r) => [r.id, r.price]),
  );

  const items = new Map<number, MarketItemFact>();
  for (const itemId of new Set([...community.keys(), ...own.keys(), ...history.keys()])) {
    const shared = community.get(itemId);
    const sharedNow = shared && shared.at >= fresh ? shared : null;
    const mine = own.get(itemId) ?? null;
    // Both seen in the last 30 minutes: the lower price wins (at the same price, the newer one).
    // Else the newer one: a cheap listing seen hours ago may be gone.
    let chosen: Seen | null = sharedNow ?? mine;
    if (sharedNow && mine) {
      const bothLive = sharedNow.at >= now - GOBLIN_LIVE_SECONDS && mine.at >= now - GOBLIN_LIVE_SECONDS;
      const mineWins = bothLive
        ? mine.price < sharedNow.price || (mine.price === sharedNow.price && mine.at > sharedNow.at)
        : mine.at > sharedNow.at || (mine.at === sharedNow.at && mine.price < sharedNow.price);
      if (mineWins) chosen = mine;
    }

    const past = history.get(itemId) ?? [];
    const recent = past.filter((d) => d.day >= today - NORMAL_DAYS);
    const enough = recent.length >= MIN_NORMAL_DAYS;
    const sellPrice = itemFacts(itemId)?.sellPrice ?? 0;
    items.set(itemId, {
      itemId,
      price: chosen?.price ?? null,
      quantity: chosen?.quantity ?? 0,
      seenAt: chosen?.at ?? null,
      senders: sharedNow ? sharedNow.senders : mine ? 1 : 0,
      mine: chosen !== null && chosen === mine,
      normal: enough ? lowerMedian(recent.map((d) => d.price)) : null,
      normalQuantity: enough ? lowerMedian(recent.map((d) => d.quantity)) : null,
      soldPerDay: recent.length > 0 ? Math.round((recent.reduce((s, d) => s + d.sold, 0) / recent.length) * 10) / 10 : null,
      vendorSell: sellPrice > 0 ? sellPrice : null,
      vendorBuy: vendorSeen.get(itemId) ?? VENDOR_PRICES[String(itemId)] ?? null,
      deValue: null, // below: it needs the materials' facts
      weekday: historyDays >= WEEKDAY_MIN_DAYS ? weekdayMedians(past) : null,
    });
  }
  for (const fact of items.values()) fact.deValue = disenchantValue(fact.itemId, items);
  let newestOwn = 0;
  for (const o of own.values()) newestOwn = Math.max(newestOwn, o.at);
  return { market, generatedAt: generatedAt ?? (newestOwn || now), historyDays, items };
}

/**
 * What a material is worth for the disenchant value: min(price now, normal) when there is a normal
 * price (the normal alone when nothing is on sale now); without one, the price now only when 2
 * senders or more agree or it is your own scan (one person's listing can be a bait).
 */
function materialPrice(fact: MarketItemFact | undefined): number | null {
  if (!fact) return null;
  if (fact.normal !== null) return fact.price !== null ? Math.min(fact.price, fact.normal) : fact.normal;
  if (fact.price !== null && (fact.senders >= 2 || fact.mine)) return fact.price;
  return null;
}

/**
 * The expected value of disenchanting one: the sum of expected amount x material price over the
 * materials that have a price (a missing one makes the value lower, never higher). Null when the
 * item cannot be disenchanted or no material has a price.
 */
function disenchantValue(itemId: number, items: Map<number, MarketItemFact>): number | null {
  const facts = itemFacts(itemId);
  if (!facts) return null;
  const mats = disenchantYield({ id: itemId, itemLevel: facts.itemLevel, quality: facts.quality, classId: facts.classId });
  if (!mats) return null;
  let value = 0;
  let priced = false;
  for (const m of mats) {
    const price = materialPrice(items.get(m.itemId));
    if (price === null) continue;
    value += m.expected * price;
    priced = true;
  }
  return priced ? Math.floor(value) : null;
}

/** Median daily price of each weekday, Sunday..Saturday (null: no day of that weekday). */
function weekdayMedians(past: PastDay[]): Array<number | null> {
  const out: Array<number | null> = [];
  for (let w = 0; w < 7; w++) {
    const prices = past.filter((d) => weekdayOf(d.day) === w).map((d) => d.price);
    out.push(prices.length ? lowerMedian(prices) : null);
  }
  return out;
}
