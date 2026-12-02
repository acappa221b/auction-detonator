/**
 * Turns what the addon saved into clean records for the Companion's database:
 * events (ledger, Goblin Gossip, disenchants, scans) with a stable id, price points, the scan log
 * and the outbox state. Pure code: the caller gives the hash function.
 *
 * Ids: an entry the addon gave an id (`u`, addon 0.9+) keeps it. An older entry gets a hash of its
 * own content, so reading the same file twice gives the same ids (nothing is counted twice).
 */
import { readInventory, type InventoryData } from "./inventory";
import { packedDays, packedList } from "./packed";
import { readProfessions, type ProfessionData } from "./professions";
import { asList, asTable, type LuaTable, type LuaValue } from "./savedvariables";

export type EventKind = "ledger" | "activity" | "disenchant" | "scan" | "money";

export interface NormalizedEvent {
  id: string;
  kind: EventKind;
  /** Unix seconds, or null when the entry has no time. */
  occurredAt: number | null;
  characterKey: string | null;
  marketKey: string | null;
  payload: LuaTable;
}

export interface PricePoint {
  market: string;
  itemId: number;
  /** Unix seconds of the scan that saw it. */
  t: number;
  price: number;
  quantity: number;
}

/** One day of an item on one market: the cheapest listings seen that day (Data/DB.lua "d"). */
export interface PriceDay {
  market: string;
  itemId: number;
  /** Days since 1970 (UTC). */
  day: number;
  low: number;
  high: number;
  /** The typical cheapest price of the day: the average of its scans. */
  avg: number;
  maxQuantity: number;
  scans: number;
}

/**
 * What SOLD that day, as the addon estimates it (Data/DB.lua "s"): units that left the auction
 * house between two scans, at the cheapest price, plus your own sales and purchases. Probable,
 * never confirmed: a listing that vanished may have been cancelled.
 */
export interface SoldDay {
  market: string;
  itemId: number;
  day: number;
  units: number;
  total: number;
  low: number;
  high: number;
}

export interface ScanRecord {
  id: string;
  market: string;
  /** The game (forever, mists, tbc, vanilla...), or null for a scan logged before 0.9. */
  flavor: string | null;
  startedAt: number;
  endedAt: number;
  items: number;
  kind: string;
  ok: boolean;
}

export interface OutboxState {
  id: string;
  /** The last number the addon gave: everything up to it is in this file (or was confirmed). */
  seq: number;
  /** Entries the addon dropped because its outbox was full. */
  lost: number;
  pending: number;
}

export interface CharacterInfo {
  key: string;
  name: string;
  surname: string | null;
  class: string | null;
  faction: string | null;
  ruleset: string | null;
  realm: string | null;
  lastSeen: number | null;
  /** The character's auction house market (the addon's market key; addon 0.20 and newer). */
  market?: string | null;
}

/** The money of one character on one day, per box (Data/Finance.lua). */
export interface FinanceDayRecord {
  characterKey: string;
  day: number;
  kinds: Record<string, number>;
}

/** A character's net worth on one day (Data/Worth.lua): its gold, items at the AH price, auctions. */
export interface WorthDayRecord {
  characterKey: string;
  day: number;
  gold: number;
  items: number;
  auctions: number;
}

/** What the Sniper's purchases made on one day (Data/SniperBook.lua). */
export interface SniperDayRecord {
  characterKey: string;
  day: number;
  spent: number;
  profit: number;
  revenue: number;
  cost: number;
  units: number;
}

export interface NormalizedAddon {
  events: NormalizedEvent[];
  financeDays: FinanceDayRecord[];
  /** The addon keeps 30 days of these two: the Companion keeps every day it reads. */
  worthDays?: WorthDayRecord[];
  sniperDays?: SniperDayRecord[];
  /** Item names the addon has seen (its name catalog), in the game's language. */
  names: Array<{ itemId: number; name: string }>;
  /** Bags, banks, guild banks, auctions and mail of every character, each with its date. */
  inventory: InventoryData;
  /** Professions, known recipes, cooldowns, the crafting queue and vendor prices. */
  professions: ProfessionData;
  prices: PricePoint[];
  priceDays: PriceDay[];
  soldDays: SoldDay[];
  scans: ScanRecord[];
  outbox: OutboxState | null;
  /** The addon's "share my prices with the community" option (off when missing): dataMode === "shared". */
  share: boolean;
  /**
   * How this WoW account wants the auction house prices (addon option, asked at the first scan):
   * "shared" (send and get community prices), "local" (no cloud at all) or "unset" (not answered yet).
   * An addon before 0.21.0 has only communityShare: true is "shared".
   */
  dataMode: DataMode;
  characters: CharacterInfo[];
  markets: string[];
  /** The addon's shopping lists (AUCTIONDETONATOR_LISTS): each with when it changed. */
  lists: GameList[];
  /**
   * Each realm's clock and weekly reset as the game told the addon (Data/Realm.lua, 02/12/2026): the
   * realm's clock minus UTC and the next weekly reset (unix seconds), for the hourly charts.
   */
  realms: RealmClock[];
  /** Lists deleted in the game: name -> when. */
  deletedLists: Record<string, number>;
}

export interface RealmClock {
  realm: string;
  region: string;
  offset: number | null;
  reset: number | null;
  seen: number;
}

/** The realms of AUCTIONDETONATOR_ACCOUNT.realms (see NormalizedAddon.realms). */
export function readRealms(account: Record<string, unknown>): RealmClock[] {
  const out: RealmClock[] = [];
  const realms = account.realms;
  if (!realms || typeof realms !== "object") return out;
  const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
  for (const [realm, value] of Object.entries(realms as Record<string, unknown>)) {
    if (!value || typeof value !== "object" || realm === "") continue;
    const record = value as Record<string, unknown>;
    const seen = num(record.seen);
    if (seen === null) continue;
    const offset = num(record.offset);
    const reset = num(record.reset);
    out.push({
      realm: realm.slice(0, 64),
      region: typeof record.region === "string" ? record.region.slice(0, 8).toLowerCase() : "us",
      offset: offset !== null && Math.abs(offset) <= 14 * 3600 ? offset : null,
      reset: reset !== null && reset > 0 ? reset : null,
      seen,
    });
  }
  return out;
}

export interface GameList {
  name: string;
  /** When it changed (unix seconds), or null for a list saved before the addon kept it. */
  u: number | null;
  items: Array<{ id: number; qty: number; target: number | null }>;
}

/** The shopping lists of the addon file. */
export function readLists(globals: Record<string, LuaValue>): { lists: GameList[]; deletedLists: Record<string, number> } {
  const saved = asTable(globals.AUCTIONDETONATOR_LISTS) ?? {};
  const lists: GameList[] = [];
  for (const [name, value] of Object.entries(asTable(saved.lists) ?? {})) {
    const list = asTable(value);
    if (!list || !name || name.length > 100) continue;
    const items: GameList["items"] = [];
    for (const entry of asList(list.items)) {
      const e = asTable(entry);
      const id = num(e?.id);
      if (!e || id === null || !Number.isInteger(id) || id <= 0) continue;
      const target = num(e.target);
      items.push({ id, qty: Math.max(1, Math.floor(num(e.qty) ?? 1)), target: target !== null && target > 0 ? Math.floor(target) : null });
    }
    lists.push({ name, u: num(list.u), items });
  }
  const deletedLists: Record<string, number> = {};
  for (const [name, at] of Object.entries(asTable(saved.deleted) ?? {})) {
    const when = num(at);
    if (when !== null) deletedLists[name] = when;
  }
  return { lists, deletedLists };
}

export type HashFn = (text: string) => string;

function num(value: LuaValue | undefined): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function str(value: LuaValue | undefined): string | null {
  return typeof value === "string" ? value : null;
}

/** JSON with sorted keys: the same table always gives the same text. */
export function canonicalJson(value: LuaValue | undefined): string {
  if (value === undefined || value === null) return "null";
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  if (typeof value === "object") {
    const keys = Object.keys(value).sort();
    return `{${keys.map((k) => `${JSON.stringify(k)}:${canonicalJson(value[k])}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

const KINDS: Record<string, EventKind> = { ledger: "ledger", activity: "activity", disenchant: "disenchant", scan: "scan", money: "money" };

class EventSet {
  readonly byId = new Map<string, NormalizedEvent>();
  private readonly seen = new Map<string, number>();

  constructor(private readonly hash: HashFn) {}

  add(kind: EventKind, entry: LuaTable, characterKey: string | null, marketKey: string | null): void {
    const u = str(entry.u);
    let id: string;
    if (u && /^[A-Za-z0-9_-]{4,64}$/.test(u)) {
      id = `${kind}:${u}`;
    } else {
      // The same entry twice in one list (rare, but possible) keeps two ids.
      const content = `${kind}|${characterKey ?? ""}|${canonicalJson(entry)}`;
      const n = this.seen.get(content) ?? 0;
      this.seen.set(content, n + 1);
      id = `${kind}:h:${this.hash(`${content}|${n}`)}`;
    }
    // The main list wins over the outbox copy: it has the newest state (a disenchant's sales).
    if (this.byId.has(id)) return;
    const t = num(entry.t);
    this.byId.set(id, { id, kind, occurredAt: t === null ? null : Math.floor(t), characterKey, marketKey, payload: entry });
  }
}

function scanOf(entry: LuaTable): ScanRecord | null {
  const id = str(entry.u);
  const market = str(entry.m);
  const startedAt = num(entry.t);
  if (!id || !market || startedAt === null) return null;
  return {
    id,
    market,
    flavor: str(entry.f),
    startedAt: Math.floor(startedAt),
    endedAt: Math.floor(num(entry.e) ?? startedAt),
    items: Math.max(0, Math.floor(num(entry.n) ?? 0)),
    kind: str(entry.k) ?? "summary",
    ok: entry.ok === true,
  };
}

/** Price points of one item record: its scans of the last 48 hours, and the newest one. */
function pricesOf(market: string, itemId: number, record: LuaTable, out: PricePoint[]): void {
  const h = packedList(record.h); // text since addon v0.21.25, a table before (packed.ts)
  for (let i = 0; i + 2 < h.length; i += 3) {
    const t = num(h[i]);
    const price = num(h[i + 1]);
    const quantity = num(h[i + 2]);
    if (t !== null && price !== null && price > 0) {
      out.push({ market, itemId, t: Math.floor(t), price: Math.floor(price), quantity: Math.max(0, Math.floor(quantity ?? 0)) });
    }
  }
  // An imported price (community, guild sync) is not ours: it never goes back to the community.
  const t = num(record.t);
  const price = num(record.m);
  if (record.i !== true && t !== null && price !== null && price > 0) {
    out.push({ market, itemId, t: Math.floor(t), price: Math.floor(price), quantity: Math.max(0, Math.floor(num(record.q) ?? 0)) });
  }
}

export function normalizeAddon(globals: Record<string, LuaValue>, hash: HashFn): NormalizedAddon {
  const db = asTable(globals.AUCTIONDETONATOR_DB) ?? {};
  const account = asTable(globals.AUCTIONDETONATOR_ACCOUNT) ?? {};
  const config = asTable(globals.AUCTIONDETONATOR_CONFIG) ?? {};
  const events = new EventSet(hash);

  const characters: CharacterInfo[] = [];
  const financeDays: FinanceDayRecord[] = [];
  const worthDays: WorthDayRecord[] = [];
  const sniperDays: SniperDayRecord[] = [];
  for (const [key, value] of Object.entries(asTable(account.chars) ?? {})) {
    const record = asTable(value);
    if (!record) continue;
    characters.push({
      key,
      name: str(record.name) ?? key,
      surname: str(record.surname),
      class: str(record.class),
      faction: str(record.faction),
      ruleset: str(record.ruleset),
      realm: str(record.realm),
      lastSeen: num(record.lastSeen),
      market: str(record.market),
    });
    for (const entry of asList(asTable(record.ledger)?.entries)) {
      const table = asTable(entry);
      if (table) events.add("ledger", table, key, null);
    }
    for (const entry of asList(asTable(record.money)?.entries)) {
      const table = asTable(entry);
      if (table) events.add("money", table, key, null);
    }
    for (const [day, bucket] of Object.entries(asTable(asTable(record.finance)?.days) ?? {})) {
      const dayIndex = Number(day);
      const box = asTable(bucket);
      if (!Number.isInteger(dayIndex) || !box) continue;
      const kinds: Record<string, number> = {};
      for (const [kind, amount] of Object.entries(box)) {
        // "money" is the gold at the end of the day, not a move.
        if (kind !== "money" && typeof amount === "number" && Number.isFinite(amount) && amount > 0) kinds[kind] = amount;
      }
      if (Object.keys(kinds).length > 0) financeDays.push({ characterKey: key, day: dayIndex, kinds });
    }
    // Net worth, one snapshot per day: { gold, items, auctions }.
    for (const [day, value] of Object.entries(asTable(record.worth) ?? {})) {
      const dayIndex = Number(day);
      const parts = asList(value);
      if (!Number.isInteger(dayIndex) || parts.length === 0) continue;
      worthDays.push({
        characterKey: key, day: dayIndex,
        gold: Math.max(0, num(parts[0]) ?? 0), items: Math.max(0, num(parts[1]) ?? 0), auctions: Math.max(0, num(parts[2]) ?? 0),
      });
    }
    // The Sniper's book, per day.
    for (const [day, value] of Object.entries(asTable(asTable(record.sniper)?.days) ?? {})) {
      const dayIndex = Number(day);
      const box = asTable(value);
      if (!Number.isInteger(dayIndex) || !box) continue;
      sniperDays.push({
        characterKey: key, day: dayIndex, spent: num(box.spent) ?? 0, profit: num(box.profit) ?? 0,
        revenue: num(box.revenue) ?? 0, cost: num(box.cost) ?? 0, units: num(box.units) ?? 0,
      });
    }
  }
  for (const entry of asList(asTable(account.activity)?.entries)) {
    const table = asTable(entry);
    if (table) events.add("activity", table, str(table.char), null);
  }
  for (const entry of asList(asTable(account.disenchant)?.entries)) {
    const table = asTable(entry);
    if (table) events.add("disenchant", table, str(table.char), null);
  }

  const scans: ScanRecord[] = [];
  const scanIds = new Set<string>();
  const addScan = (table: LuaTable, characterKey: string | null): void => {
    const scan = scanOf(table);
    if (!scan) return;
    events.add("scan", table, characterKey, scan.market);
    if (!scanIds.has(scan.id)) {
      scanIds.add(scan.id);
      scans.push(scan);
    }
  };
  for (const entry of asList(db.scans)) {
    const table = asTable(entry);
    if (table) addScan(table, null);
  }

  // The outbox: copies of entries the main lists may have forgotten already.
  let outbox: OutboxState | null = null;
  const companion = asTable(account.companion);
  if (companion && str(companion.id)) {
    const box = asList(companion.outbox);
    for (const item of box) {
      const table = asTable(item);
      const kind = KINDS[str(table?.k) ?? ""];
      const entry = asTable(table?.e);
      if (!table || !kind || !entry) continue;
      const character = str(table.c);
      if (kind === "scan") addScan(entry, character);
      else events.add(kind, entry, character ?? str(entry.char), null);
    }
    outbox = {
      id: str(companion.id) as string,
      seq: Math.max(0, Math.floor(num(companion.seq) ?? 0)),
      lost: Math.max(0, Math.floor(num(companion.lost) ?? 0)),
      pending: box.length,
    };
  }

  const prices: PricePoint[] = [];
  const priceDays: PriceDay[] = [];
  const soldDays: SoldDay[] = [];
  const markets: string[] = [];
  for (const [market, value] of Object.entries(asTable(db.markets) ?? {})) {
    markets.push(market);
    for (const [id, record] of Object.entries(asTable(asTable(value)?.items) ?? {})) {
      const itemId = Number(id);
      const table = asTable(record);
      if (!Number.isInteger(itemId) || itemId <= 0 || !table) continue;
      pricesOf(market, itemId, table, prices);
      for (const [day, raw] of Object.entries(packedDays(table.d))) {
        const row = raw.map((v) => num(v));
        const d = Number(day);
        const [low, high, maxQuantity, sum, scans] = row;
        if (!Number.isInteger(d) || low === null || low === undefined || low <= 0) continue;
        // A row from before 0.8.6 has no sum: its low, never more than half above it (as the addon does).
        const avg = sum && scans && scans > 0 ? Math.round(sum / scans) : Math.min(high ?? low, Math.floor(low * 1.5));
        priceDays.push({ market, itemId, day: d, low, high: high ?? low, avg, maxQuantity: Math.max(0, maxQuantity ?? 0), scans: Math.max(0, scans ?? 0) });
      }
      for (const [day, raw] of Object.entries(packedDays(table.s))) {
        const [units, total, low, high] = raw.map((v) => num(v));
        const d = Number(day);
        if (!Number.isInteger(d) || !units || units <= 0 || !total || total <= 0) continue;
        soldDays.push({ market, itemId, day: d, units, total, low: low ?? Math.round(total / units), high: high ?? Math.round(total / units) });
      }
    }
  }

  const names: Array<{ itemId: number; name: string }> = [];
  for (const [id, name] of Object.entries(asTable(asTable(db.names)?.map) ?? {})) {
    const itemId = Number(id);
    if (Number.isInteger(itemId) && itemId > 0 && typeof name === "string" && name !== "") names.push({ itemId, name });
  }

  scans.sort((a, b) => a.startedAt - b.startedAt);
  return {
    events: [...events.byId.values()],
    financeDays,
    worthDays,
    sniperDays,
    names,
    inventory: readInventory(globals),
    professions: readProfessions(globals),
    priceDays,
    soldDays,
    prices,
    scans,
    outbox,
    share: readDataMode(config) === "shared",
    dataMode: readDataMode(config),
    characters,
    markets,
    ...readLists(globals),
    realms: readRealms(account),
  };
}

export type DataMode = "shared" | "local" | "unset";

/** The data mode of an AUCTIONDETONATOR_CONFIG table (see NormalizedAddon.dataMode). */
export function readDataMode(config: Record<string, unknown>): DataMode {
  const mode = config.dataMode;
  if (mode === "shared" || mode === "local") return mode;
  return config.communityShare === true && mode === undefined ? "shared" : "unset";
}

/**
 * The prices one scan saw: for each item, the newest point inside the scan's time (a sample
 * merged with an earlier scan within 10 minutes keeps the earlier time, hence the margin).
 */
export function pricesOfScan(prices: PricePoint[], scan: ScanRecord, marginSeconds = 600): PricePoint[] {
  const from = scan.startedAt - marginSeconds;
  const to = scan.endedAt + 60;
  const best = new Map<number, PricePoint>();
  for (const point of prices) {
    if (point.market !== scan.market || point.t < from || point.t > to) continue;
    const current = best.get(point.itemId);
    if (!current || point.t > current.t) best.set(point.itemId, point);
  }
  return [...best.values()];
}
