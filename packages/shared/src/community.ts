/**
 * The community price base: what a Companion sends (a contribution: the prices of one scan),
 * how the server keeps them (a market state) and what every Companion downloads (a snapshot).
 * Pure code, shared by the Companion and the backend (Cloud Functions).
 *
 * Privacy: a contribution has prices only. No character, no gold, no buyer, no account.
 * The server keeps a hash of the sender (never the account id) to count each sender once.
 *
 * Who counts (31/10/2026, round 3): only accounts the server knows and lets into the cloud send and
 * count (the server decides who: backend/functions/src/plan.ts). Each sender counts once and the
 * plain middle value of 3 or more senders is the price.
 */

export const CONTRIBUTION_VERSION = 1;
export const SNAPSHOT_VERSION = 1;

export const LIMITS = {
  /**
   * Items in one contribution. WoW: Forever has about 19 000 items in all (items-data.json), and a
   * full scan sees fewer (only what is on sale), so 40 000 leaves room for new patches.
   */
  maxItems: 40_000,
  /** Size of one upload, compressed (the Storage rules say the same). */
  maxUploadBytes: 4 * 1024 * 1024,
  /** Size after decompression: a "zip bomb" stops here. */
  maxJsonBytes: 32 * 1024 * 1024,
  /** A scan older than this is not accepted. */
  maxScanAgeSeconds: 3 * 86_400,
  /** A point may be up to this much older than its scan (the addon merges scans within 10 min). */
  maxPointLagSeconds: 4 * 3_600,
  maxPrice: 1e12,
  maxQuantity: 1e7,
  maxItemId: 1e8,
  /**
   * The server keeps this many senders per item. When an item is full, the sender with the lowest
   * standing goes (the newer account first; mergeContribution), never the oldest price: new
   * accounts cannot push out the established ones by uploading often.
   */
  maxContributorsPerItem: 20,
  /** The server publishes an item only with this many different senders (two cheap accounts set no price). */
  minSendersToPublish: 3,
  /**
   * An account counts as established this long after the server first saw it. An item whose fresh
   * senders are all newer accounts needs minSendersAllNew of them (03/11/2026: on launch day every
   * account is new; before, their uploads went unread for 2 days).
   */
  establishedSeconds: 2 * 86_400,
  minSendersAllNew: 5,
  /** The server forgets a price after this time. */
  keepSeconds: 72 * 3_600,
  /** Prices within this time of the newest one make the median. */
  freshSeconds: 6 * 3_600,
  /**
   * An even split (half the senders on each side): the lower of the two middle prices is published
   * only when the upper one is at most this many times it; else the item is not published.
   */
  maxTieRatio: 1.5,
} as const;

/** [itemId, unit price (copper), quantity on sale, seen at (unix seconds)] */
export type ContributionItem = [number, number, number, number];

export interface Contribution {
  v: typeof CONTRIBUTION_VERSION;
  /** The scan id the addon gave (one upload per scan: sending it twice changes nothing). */
  id: string;
  /** The community market: game + the addon's market key, e.g. "forever:US:pvp:Horde". */
  market: string;
  scannedAt: number;
  kind: "summary" | "search";
  items: ContributionItem[];
}

/**
 * [sender hash, price, quantity, seen at, weight, account since (unix seconds)]. The last two came on
 * 31/10/2026: an older entry without "since" has the lowest standing. The weight is always 1 now;
 * an older value stays in the file but is no longer read.
 */
export type StateEntry = [string, number, number, number, number?, number?];

export interface MarketState {
  v: typeof SNAPSHOT_VERSION;
  market: string;
  updatedAt: number;
  items: Record<string, StateEntry[]>;
}

/** What the server knows about a sender (aggregate.ts): since when its account exists. */
export interface SenderStanding {
  /** When the account was first seen (users.firstSeenAt), unix seconds; 0 for an old doc without it. */
  since: number;
}

/**
 * A checked contribution kept small: only the market and the rows, 4 numbers per row
 * (itemId, price, quantity, seen at) in one typed array. The server holds this, never the parsed upload.
 */
export interface PackedContribution {
  market: string;
  rows: Float64Array;
}

/** [price, seen at, quantity, number of senders] */
export type SnapshotItem = [number, number, number, number];

export interface Snapshot {
  v: typeof SNAPSHOT_VERSION;
  market: string;
  generatedAt: number;
  items: Record<string, SnapshotItem>;
}

// Control characters are refused on purpose: a market id becomes a file and document name.
// eslint-disable-next-line no-control-regex
const MARKET_ID = /^[a-z]{2,16}:[^/\\\u0000-\u001f]{1,96}$/;
const SCAN_ID = /^[A-Za-z0-9_-]{6,64}$/;
/**
 * What a Companion uploads: the game ("forever", "tbc", "era") + the addon's market key
 * (Core/Compat.lua GetMarketKey: region:ruleset:faction, or region:game:realm:faction on TBC and
 * Classic Era). The region is "US", "EU", "KR", "TW", "CN", or "R<n>"/"?" when the game has none.
 */
// Only the real regions (a made-up one would add a market to the manifest every client downloads).
// TBC and Classic Era (03/11/2026): region:game:realm:faction (Core/Compat.lua GetMarketKey); a realm
// name has letters, spaces, quotes and dashes, never a colon or a control byte.
// eslint-disable-next-line no-control-regex
const CONTRIBUTION_MARKET = /^(?:forever:(?:US|EU|KR|TW|CN|R[0-9]{1,2}|\?):(?:hardcore|pvp|rp|normal)|(tbc|era):(?:US|EU|KR|TW|CN|R[0-9]{1,2}|\?):\1:[^:/\\\u0000-\u001f]{1,48}):(?:Horde|Alliance|Neutral)$/;

/** The community market of a game and an addon market key. */
export function communityMarketId(flavor: string, marketKey: string): string {
  return `${flavor}:${marketKey}`;
}

export function isValidMarketId(id: unknown): id is string {
  return typeof id === "string" && MARKET_ID.test(id);
}

/** Splits "forever:US:pvp:Horde" into the game and the addon's market key. */
export function splitMarketId(id: string): { flavor: string; marketKey: string } | null {
  if (!isValidMarketId(id)) return null;
  const at = id.indexOf(":");
  return { flavor: id.slice(0, at), marketKey: id.slice(at + 1) };
}

/** Stricter than isValidMarketId: only the markets the addon makes can receive uploads. */
export function isContributionMarket(id: unknown): id is string {
  return typeof id === "string" && CONTRIBUTION_MARKET.test(id);
}

export function isValidScanId(id: unknown): id is string {
  return typeof id === "string" && SCAN_ID.test(id);
}

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

/** A market id as a safe file and document name (realm names have spaces and quotes). */
export function marketFileId(marketId: string): string {
  const bytes = new TextEncoder().encode(marketId);
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const n = (bytes[i] << 16) | ((bytes[i + 1] ?? 0) << 8) | (bytes[i + 2] ?? 0);
    out += B64[(n >> 18) & 63] + B64[(n >> 12) & 63];
    if (i + 1 < bytes.length) out += B64[(n >> 6) & 63];
    if (i + 2 < bytes.length) out += B64[n & 63];
  }
  return out;
}

export function marketFromFileId(fileId: string): string | null {
  if (!/^[A-Za-z0-9_-]+$/.test(fileId)) return null;
  const bytes: number[] = [];
  let buffer = 0;
  let bits = 0;
  for (const ch of fileId) {
    buffer = (buffer << 6) | B64.indexOf(ch);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes.push((buffer >> bits) & 0xff);
    }
  }
  try {
    const text = new TextDecoder("utf-8", { fatal: true }).decode(new Uint8Array(bytes));
    return isValidMarketId(text) && marketFileId(text) === fileId ? text : null;
  } catch {
    return null;
  }
}

/** Where things live in Cloud Storage. */
export const PATHS = {
  upload: (uid: string, scanId: string) => `incoming/${uid}/${scanId}.json.gz`,
  state: (marketId: string) => `state/${marketFileId(marketId)}.json.gz`,
  snapshot: (marketId: string) => `snapshots/${marketFileId(marketId)}.json.gz`,
};

export type Validation<T> = { ok: true; value: T } | { ok: false; error: string };

function isInt(value: unknown, min: number, max: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

const CONTRIBUTION_FIELDS = new Set(["v", "id", "market", "scannedAt", "kind", "items"]);

/**
 * Checks everything a sender can get wrong (or fake). One bad row refuses the whole upload, and so
 * does a field we do not know (31/10/2026: a huge extra field must not ride along). The value
 * returned is a fresh copy with only the checked fields and rows: nothing of the parsed upload stays.
 */
export function validateContribution(value: unknown, now: number): Validation<Contribution> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return { ok: false, error: "not an object" };
  const c = value as Record<string, unknown>;
  for (const key of Object.keys(c)) {
    if (!CONTRIBUTION_FIELDS.has(key)) return { ok: false, error: "unknown field" };
  }
  if (c.v !== CONTRIBUTION_VERSION) return { ok: false, error: "unknown version" };
  if (!isValidScanId(c.id)) return { ok: false, error: "bad scan id" };
  if (!isContributionMarket(c.market)) return { ok: false, error: "bad market" };
  if (c.kind !== "summary" && c.kind !== "search") return { ok: false, error: "bad kind" };
  if (!isInt(c.scannedAt, now - LIMITS.maxScanAgeSeconds, now + 300)) return { ok: false, error: "scan too old or in the future" };
  if (!Array.isArray(c.items) || c.items.length === 0 || c.items.length > LIMITS.maxItems) {
    return { ok: false, error: "bad item count" };
  }
  const scannedAt = c.scannedAt;
  const seen = new Set<number>();
  const items: ContributionItem[] = [];
  for (const row of c.items as unknown[]) {
    if (!Array.isArray(row) || row.length !== 4) return { ok: false, error: "bad row" };
    const [itemId, price, quantity, seenAt] = row as unknown[];
    if (!isInt(itemId, 1, LIMITS.maxItemId)) return { ok: false, error: "bad item id" };
    if (!isInt(price, 1, LIMITS.maxPrice)) return { ok: false, error: "bad price" };
    if (!isInt(quantity, 0, LIMITS.maxQuantity)) return { ok: false, error: "bad quantity" };
    if (!isInt(seenAt, scannedAt - LIMITS.maxPointLagSeconds, scannedAt + 120)) return { ok: false, error: "bad time" };
    if (seen.has(itemId)) return { ok: false, error: "item twice" };
    seen.add(itemId);
    items.push([itemId, price, quantity, seenAt]);
  }
  return { ok: true, value: { v: CONTRIBUTION_VERSION, id: c.id, market: c.market, scannedAt, kind: c.kind, items } };
}

/** A checked contribution as a small typed array (what the server holds while a pass runs). */
export function packContribution(contribution: Contribution): PackedContribution {
  const rows = new Float64Array(contribution.items.length * 4);
  contribution.items.forEach((row, i) => rows.set(row, i * 4));
  return { market: contribution.market, rows };
}

export function emptyState(market: string, now: number): MarketState {
  return { v: SNAPSHOT_VERSION, market, updatedAt: now, items: {} };
}

/**
 * Checks a state read back from Storage (an old or broken file starts again from empty). The price
 * anchors of an older server ("published") are dropped: they are not used any more.
 */
export function readState(value: unknown, market: string, now: number): MarketState {
  const s = value as (MarketState & { published?: unknown }) | null;
  if (!s || s.v !== SNAPSHOT_VERSION || s.market !== market || typeof s.items !== "object" || s.items === null) {
    return emptyState(market, now);
  }
  delete s.published;
  return s;
}

/** An entry without a known start counts as the newest account (the lowest standing). */
const sinceOf = (e: StateEntry): number => (typeof e[5] === "number" ? e[5] : Number.MAX_SAFE_INTEGER);

/**
 * Who stays when an item is full: the older account first, then the newer price, then the hash
 * (the same order on every run). Negative: a goes before b.
 */
export function compareStanding(a: StateEntry, b: StateEntry): number {
  return sinceOf(a) - sinceOf(b) || b[3] - a[3] || (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0);
}

/**
 * Adds one sender's scan. A newer price of the same sender replaces the older one. A time later than
 * the server's (now) is kept as now. When an item has more than maxContributorsPerItem senders, the
 * lowest standing goes (compareStanding): a new account that uploads every hour cannot push out an
 * older one. `standing` defaults to a sender first seen now (demos and tests).
 */
export function mergeContribution(
  state: MarketState, contribution: Contribution | PackedContribution, sender: string, now: number,
  standing: SenderStanding = { since: now },
): number {
  let changed = 0;
  const packed = "rows" in contribution ? contribution.rows : null;
  const count = packed ? packed.length / 4 : (contribution as Contribution).items.length;
  const since = Math.max(0, Math.floor(standing.since));
  for (let i = 0; i < count; i++) {
    const [itemId, price, quantity, claimedAt] = packed
      ? [packed[i * 4], packed[i * 4 + 1], packed[i * 4 + 2], packed[i * 4 + 3]]
      : (contribution as Contribution).items[i];
    const seenAt = Math.min(claimedAt, now);
    const key = String(itemId);
    const entries = state.items[key] ?? (state.items[key] = []);
    const entry: StateEntry = [sender, price, quantity, seenAt, 1, since];
    const mine = entries.findIndex((e) => e[0] === sender);
    if (mine >= 0) {
      if (entries[mine][3] >= seenAt) continue;
      entries[mine] = entry;
    } else {
      entries.push(entry);
    }
    if (entries.length > LIMITS.maxContributorsPerItem) {
      entries.sort(compareStanding);
      entries.length = LIMITS.maxContributorsPerItem;
      if (!entries.includes(entry)) continue; // the lowest standing: not kept, nothing changed
    }
    changed++;
  }
  state.updatedAt = now;
  return changed;
}

/** Forgets prices older than keepSeconds. */
export function pruneState(state: MarketState, now: number): void {
  const cutoff = now - LIMITS.keepSeconds;
  for (const [key, entries] of Object.entries(state.items)) {
    const kept = entries.filter((e) => e[3] >= cutoff);
    if (kept.length === 0) delete state.items[key];
    else state.items[key] = kept;
  }
}

/** The lower middle value: with two senders, the cheaper one (a single high fake cannot win). */
export function lowerMedian(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor((sorted.length - 1) / 2)];
}

/**
 * The middle value; with an even count, the average of the two middle ones (rounded). Not used for
 * the community prices any more (an average lets a tie set any price): see weightedMiddle.
 */
export function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : Math.round((sorted[mid - 1] + sorted[mid]) / 2);
}

/**
 * The weighted middle value of [value, weight] pairs: the value where more than half of the weight
 * is at or below it. Senders with less than half the weight can never move it, and it is always one
 * of the values sent, never an average. An exact even split: the lower middle value when the upper
 * one is at most maxTieRatio times it, else null (nothing to publish).
 */
export function weightedMiddle(pairs: Array<[number, number]>, maxTieRatio: number = LIMITS.maxTieRatio): number | null {
  const sorted = pairs.filter((p) => p[1] > 0).sort((a, b) => a[0] - b[0]);
  const total = sorted.reduce((sum, p) => sum + p[1], 0);
  let cum = 0;
  for (let i = 0; i < sorted.length; i++) {
    cum += sorted[i][1];
    if (cum * 2 > total) return sorted[i][0];
    if (cum * 2 === total) {
      const lower = sorted[i][0];
      const upper = sorted[i + 1][0];
      return upper <= lower * maxTieRatio ? lower : null;
    }
  }
  return null;
}

/**
 * The snapshot every Companion downloads: per item, the middle value of the fresh prices, each
 * sender counted once (weightedMiddle with weight 1: always a price someone sent, never an
 * average; a far even split publishes nothing). The server passes minSenders
 * (LIMITS.minSendersToPublish): an item with fewer different fresh senders is not published. The
 * default 1 is for demos and tests. There is no cap on how far a price may move (31/10/2026,
 * round 3): the old cap kept a short burst of fake prices for weeks; with known senders only and
 * 3 of them needed, the plain middle value is enough.
 */
export function buildSnapshot(
  state: MarketState, now: number, minSenders: number = 1, newAccounts?: NewAccountRule,
): Snapshot {
  pruneState(state, now);
  const items: Record<string, SnapshotItem> = {};
  for (const [key, entries] of Object.entries(state.items)) {
    const newest = Math.max(...entries.map((e) => e[3]));
    const fresh = entries.filter((e) => e[3] >= newest - LIMITS.freshSeconds);
    const senders = new Set(fresh.map((e) => e[0])).size;
    if (senders < minSenders) continue;
    if (newAccounts && senders < newAccounts.minSenders && !fresh.some((e) => sinceOf(e) <= newAccounts.establishedBefore)) continue;
    const price = weightedMiddle(fresh.map((e) => [e[1], 1]));
    if (price === null) continue;
    const quantity = weightedMiddle(fresh.map((e) => [e[2], 1]), Infinity) ?? 0;
    items[key] = [price, newest, quantity, senders];
  }
  return { v: SNAPSHOT_VERSION, market: state.market, generatedAt: now, items };
}

/**
 * The server's rule for new accounts: an item whose fresh senders all came after establishedBefore
 * (unix seconds) needs minSenders of them.
 */
export interface NewAccountRule {
  establishedBefore: number;
  minSenders: number;
}

/** Checks a downloaded snapshot before it goes into the game. */
export function validateSnapshot(value: unknown, market: string): Validation<Snapshot> {
  const s = value as Snapshot | null;
  if (!s || s.v !== SNAPSHOT_VERSION || s.market !== market || typeof s.items !== "object" || s.items === null) {
    return { ok: false, error: "bad snapshot" };
  }
  for (const [key, row] of Object.entries(s.items)) {
    if (!isInt(Number(key), 1, LIMITS.maxItemId) || !Array.isArray(row) || row.length !== 4) {
      return { ok: false, error: "bad snapshot row" };
    }
    if (!isInt(row[0], 1, LIMITS.maxPrice) || !isInt(row[1], 0, 4e9) || !isInt(row[2], 0, LIMITS.maxQuantity)) {
      return { ok: false, error: "bad snapshot value" };
    }
  }
  return { ok: true, value: s };
}
