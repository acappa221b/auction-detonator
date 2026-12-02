/**
 * Reads one addon file into the local database: events, characters, our own prices, the scan
 * log and the outbox state. Safe to run again and again:
 * - the same file (same SHA-256) is skipped;
 * - every event has a stable id, so a new file with old entries adds only the new ones;
 * - everything goes in one transaction: all of it, or nothing.
 */
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import {
  normalizeAddon,
  parseSavedVariables,
  type NormalizedAddon,
  type OutboxState,
  type ScanRecord,
} from "@apedo/shared";
import { serverKey } from "./scope";
import { storeGameLists } from "./lists";
import { transaction, type Database } from "./db/database";

export interface IngestTarget {
  path: string;
  account: string;
  /** The game folder, like "_classic_". */
  gameFolder: string;
}

export interface IngestResult {
  status: "ok" | "skipped" | "error";
  path: string;
  fileId: number | null;
  tookMs: number;
  added: number;
  updated: number;
  prices: number;
  /** Scans this file brought for the first time. */
  newScans: ScanRecord[];
  outbox: OutboxState | null;
  share: boolean;
  error?: string;
  /** Kept for the caller (community contributions); not stored as is. */
  normalized?: NormalizedAddon;
}

export interface IngestOptions {
  now?: () => number;
  read?: (path: string) => Buffer;
}

/** Points this close to the newest one we have are written again (the addon merges recent scans). */
const PRICE_OVERLAP_SECONDS = 3_600;

export function hashId(text: string): string {
  return createHash("sha256").update(text).digest("hex").slice(0, 32);
}

/**
 * Bags, banks, auctions and mail: each part is replaced only by a newer one (an older file, or
 * another account's file without that alt, never brings back old counts).
 */
function storeInventory(db: Database, normalized: NormalizedAddon, at: number): void {
  const known = db.prepare("SELECT at FROM inventory_parts WHERE owner = ? AND source = ?");
  const newer = (stored: { at: number | null } | undefined, next: number | null): boolean =>
    !stored || stored.at === null || (next !== null && next >= stored.at);
  const upsertPart = db.prepare(
    `INSERT INTO inventory_parts (owner, source, at, updated_at) VALUES (?, ?, ?, ?)
     ON CONFLICT (owner, source) DO UPDATE SET at = excluded.at, updated_at = excluded.updated_at`,
  );
  const clearItems = db.prepare("DELETE FROM inventory_items WHERE owner = ? AND source = ?");
  const insertItem = db.prepare("INSERT INTO inventory_items (owner, source, item_id, count, bound) VALUES (?, ?, ?, ?, ?)");
  for (const part of normalized.inventory.parts) {
    if (!newer(known.get(part.owner, part.source) as { at: number | null } | undefined, part.at)) continue;
    upsertPart.run(part.owner, part.source, part.at, at);
    clearItems.run(part.owner, part.source);
    for (const [itemId, count] of part.items) {
      insertItem.run(part.owner, part.source, itemId, count, Math.min(count, part.bound?.get(itemId) ?? 0));
    }
  }
  const byOwner = new Map<string, typeof normalized.inventory.auctions>();
  for (const a of normalized.inventory.auctions) byOwner.set(a.owner, [...(byOwner.get(a.owner) ?? []), a]);
  const clearAuctions = db.prepare("DELETE FROM owned_auctions WHERE owner = ?");
  const insertAuction = db.prepare(
    `INSERT INTO owned_auctions (owner, n, auction_id, item_id, item_name, quantity, unit_price, ends_at, saved_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  );
  for (const part of normalized.inventory.parts.filter((p) => p.source === "auctions")) {
    const stored = db.prepare("SELECT MAX(saved_at) AS at FROM owned_auctions WHERE owner = ?").get(part.owner) as { at: number | null };
    if (stored.at !== null && part.at !== null && part.at < stored.at) continue;
    clearAuctions.run(part.owner);
    for (const [n, a] of (byOwner.get(part.owner) ?? []).entries()) {
      insertAuction.run(a.owner, n, a.auctionId, a.itemId, a.itemName, a.quantity, a.unitPrice, a.endsAt, a.savedAt);
    }
  }
  const mailAt = db.prepare("SELECT at FROM mail_summaries WHERE owner = ?");
  const upsertMail = db.prepare(
    `INSERT INTO mail_summaries (owner, at, letters, gold, soonest) VALUES (?, ?, ?, ?, ?)
     ON CONFLICT (owner) DO UPDATE SET at = excluded.at, letters = excluded.letters, gold = excluded.gold, soonest = excluded.soonest`,
  );
  for (const m of normalized.inventory.mail) {
    if (!newer(mailAt.get(m.owner) as { at: number | null } | undefined, m.at)) continue;
    upsertMail.run(m.owner, m.at, m.letters, m.gold, m.soonest);
  }
}

/** Reads and parses a file's text into clean records (the heavy part: the worker runs this). */
export function normalizeText(text: string): NormalizedAddon {
  return normalizeAddon(parseSavedVariables(text), hashId);
}

type Parse = (text: string) => NormalizedAddon | Promise<NormalizedAddon>;

interface Prepared {
  done(result: Omit<IngestResult, "tookMs" | "path">): IngestResult;
  empty: { added: number; updated: number; prices: number; newScans: ScanRecord[]; outbox: null; share: boolean };
  bytes?: Buffer;
  sha256?: string;
  early?: IngestResult;
}

function prepare(db: Database, target: IngestTarget, options: IngestOptions): Prepared {
  const started = performance.now();
  const empty = { added: 0, updated: 0, prices: 0, newScans: [] as ScanRecord[], outbox: null, share: false };
  const done = (result: Omit<IngestResult, "tookMs" | "path">): IngestResult => ({
    ...result,
    path: target.path,
    tookMs: Math.round(performance.now() - started),
  });
  let bytes: Buffer;
  try {
    bytes = (options.read ?? readFileSync)(target.path);
  } catch (error) {
    return { done, empty, early: done({ status: "error", fileId: null, ...empty, error: (error as Error).message }) };
  }
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  const known = db.prepare("SELECT id FROM ingest_files WHERE path = ? AND sha256 = ? AND status = 'ok'")
    .get(target.path, sha256) as { id: number } | undefined;
  if (known) return { done, empty, early: done({ status: "skipped", fileId: known.id, ...empty }) };
  return { done, empty, bytes, sha256 };
}

function failed(db: Database, target: IngestTarget, p: Prepared, error: unknown, now: () => number): IngestResult {
  // The game may be writing the file right now: the next change reads it again.
  db.prepare(
    "INSERT OR IGNORE INTO ingest_files (path, sha256, size, modified_at, read_at, status, error) VALUES (?, ?, ?, ?, ?, 'error', ?)",
  ).run(target.path, p.sha256 ?? "", p.bytes?.length ?? 0, now(), now(), (error as Error).message);
  return p.done({ status: "error", fileId: null, ...p.empty, error: (error as Error).message });
}

/** Professions of the characters in this file (their rows are replaced), the queue, vendor prices. */
function storeProfessions(db: Database, normalized: NormalizedAddon, account: string): void {
  const p = normalized.professions;
  const chars = normalized.characters.map((c) => c.key);
  for (const key of chars) {
    db.prepare("DELETE FROM professions WHERE character_key = ?").run(key);
    db.prepare("DELETE FROM recipes WHERE character_key = ?").run(key);
    db.prepare("DELETE FROM cooldowns WHERE character_key = ?").run(key);
  }
  const level = db.prepare("INSERT OR REPLACE INTO professions (character_key, name, profession_id, rank, max, icon) VALUES (?, ?, ?, ?, ?, ?)");
  for (const l of p.levels) level.run(l.characterKey, l.name, l.professionId, l.rank, l.max, l.icon);
  const recipe = db.prepare("INSERT OR REPLACE INTO recipes (character_key, recipe_id, name, profession, output_id, yield, reagents) VALUES (?, ?, ?, ?, ?, ?, ?)");
  for (const r of p.recipes) recipe.run(r.characterKey, r.recipeId, r.name, r.profession, r.outputId, r.yield, JSON.stringify(r.reagents));
  const cooldown = db.prepare("INSERT OR REPLACE INTO cooldowns (character_key, recipe_id, name, profession, ready_at) VALUES (?, ?, ?, ?, ?)");
  for (const c of p.cooldowns) cooldown.run(c.characterKey, c.recipeId, c.name, c.profession, c.readyAt);
  db.prepare("DELETE FROM craft_queue WHERE account = ?").run(account);
  const queued = db.prepare("INSERT OR REPLACE INTO craft_queue (account, recipe_id, name, profession, output_id, yield, target, reagents) VALUES (?, ?, ?, ?, ?, ?, ?, ?)");
  for (const q of p.queue) queued.run(account, q.recipeId, q.name, q.profession, q.outputId, q.yield, q.target, JSON.stringify(q.reagents));
  const vendor = db.prepare("INSERT INTO vendor_prices (item_id, price) VALUES (?, ?) ON CONFLICT (item_id) DO UPDATE SET price = excluded.price");
  for (const [id, price] of p.vendorPrices) vendor.run(id, price);
}

export function ingestFile(db: Database, target: IngestTarget, options: IngestOptions = {}): IngestResult {
  const now = options.now ?? Date.now;
  const p = prepare(db, target, options);
  if (p.early) return p.early;
  let normalized: NormalizedAddon;
  try {
    normalized = normalizeText((p.bytes as Buffer).toString("utf8"));
  } catch (error) {
    return failed(db, target, p, error, now);
  }
  return store(db, target, p, normalized, now);
}

/** The same, with the parsing somewhere else (a worker thread: the window never waits for it). */
export async function ingestFileAsync(db: Database, target: IngestTarget, parse: Parse, options: IngestOptions = {}): Promise<IngestResult> {
  const now = options.now ?? Date.now;
  const p = prepare(db, target, options);
  if (p.early) return p.early;
  let normalized: NormalizedAddon;
  try {
    normalized = await parse((p.bytes as Buffer).toString("utf8"));
  } catch (error) {
    return failed(db, target, p, error, now);
  }
  return store(db, target, p, normalized, now);
}

function store(db: Database, target: IngestTarget, p: Prepared, normalized: NormalizedAddon, now: () => number): IngestResult {
  const bytes = p.bytes as Buffer;
  const sha256 = p.sha256 as string;
  const done = p.done;
  const at = now();
  return transaction(db, () => {
    db.prepare("DELETE FROM ingest_files WHERE path = ? AND sha256 = ? AND status = 'error'").run(target.path, sha256);
    const file = db.prepare(
      "INSERT INTO ingest_files (path, sha256, size, modified_at, read_at, status) VALUES (?, ?, ?, ?, ?, 'ok')",
    ).run(target.path, sha256, bytes.length, at, at);
    const fileId = Number(file.lastInsertRowid);

    // Each character with its server (realm and game folder): the screens show one server at a time.
    const upsertCharacter = db.prepare(
      `INSERT INTO characters (key, name, surname, class, faction, market_key, last_seen, last_sync, realm, ruleset, game_folder, account, server)
       VALUES (?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (key) DO UPDATE SET name = excluded.name, surname = excluded.surname, class = excluded.class,
         faction = excluded.faction, last_seen = MAX(COALESCE(characters.last_seen, 0), COALESCE(excluded.last_seen, 0)),
         last_sync = excluded.last_sync, realm = COALESCE(excluded.realm, characters.realm),
         ruleset = COALESCE(excluded.ruleset, characters.ruleset), game_folder = excluded.game_folder,
         account = excluded.account, server = excluded.server`,
    );
    for (const c of normalized.characters) {
      upsertCharacter.run(c.key, c.name, c.surname, c.class, c.faction, c.lastSeen, at, c.realm, c.ruleset,
        target.gameFolder, target.account, serverKey(target.gameFolder));
    }
    const marketSource = db.prepare("INSERT OR IGNORE INTO market_sources (market, game_folder) VALUES (?, ?)");
    // The markets of the characters too: their community prices come before the first scan.
    const markets = new Set<string>([...normalized.markets, ...normalized.scans.map((scan) => scan.market)]);
    for (const c of normalized.characters) if (c.market) markets.add(c.market);
    for (const market of markets) marketSource.run(market, target.gameFolder);

    const insertEvent = db.prepare(
      `INSERT OR IGNORE INTO events (id, kind, occurred_at, character_key, market_key, payload, source, file_id, created_at)
       VALUES (?, ?, ?, ?, ?, ?, 'savedvariables', ?, ?)`,
    );
    const updateEvent = db.prepare("UPDATE events SET payload = ?, updated_at = ? WHERE id = ? AND payload <> ?");
    let added = 0;
    let updated = 0;
    for (const event of normalized.events) {
      const payload = JSON.stringify(event.payload);
      const inserted = insertEvent.run(event.id, event.kind, event.occurredAt, event.characterKey, event.marketKey,
        payload, fileId, at);
      if (inserted.changes > 0) added++;
      else if (updateEvent.run(payload, at, event.id, payload).changes > 0) updated++;
    }

    const newest = db.prepare("SELECT MAX(t) AS t FROM price_points WHERE market = ?");
    const upsertPrice = db.prepare(
      "INSERT OR REPLACE INTO price_points (market, item_id, t, price, quantity) VALUES (?, ?, ?, ?, ?)",
    );
    const watermarks = new Map<string, number>();
    let prices = 0;
    for (const point of normalized.prices) {
      let mark = watermarks.get(point.market);
      if (mark === undefined) {
        mark = ((newest.get(point.market) as { t: number | null }).t ?? 0) - PRICE_OVERLAP_SECONDS;
        watermarks.set(point.market, mark);
      }
      if (point.t < mark) continue;
      upsertPrice.run(point.market, point.itemId, point.t, point.price, point.quantity);
      prices++;
    }

    // The money of a day only grows while the day lasts: an older file never lowers it.
    const upsertFinance = db.prepare(
      `INSERT INTO finance_days (character_key, day, kind, amount) VALUES (?, ?, ?, ?)
       ON CONFLICT (character_key, day, kind) DO UPDATE SET amount = MAX(finance_days.amount, excluded.amount)`,
    );
    for (const f of normalized.financeDays) {
      for (const [kind, amount] of Object.entries(f.kinds)) upsertFinance.run(f.characterKey, f.day, kind, Math.round(amount));
    }
    // Net worth: the day's snapshot (it can go down); the newest read of a day wins.
    const upsertWorth = db.prepare(
      `INSERT INTO worth_days (character_key, day, gold, items, auctions) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (character_key, day) DO UPDATE SET gold = excluded.gold, items = excluded.items, auctions = excluded.auctions`,
    );
    for (const w of normalized.worthDays ?? []) {
      upsertWorth.run(w.characterKey, w.day, Math.round(w.gold), Math.round(w.items), Math.round(w.auctions));
    }
    // The Sniper's book: a day's numbers only grow; an older file never lowers them.
    const upsertSniper = db.prepare(
      `INSERT INTO sniper_days (character_key, day, spent, profit, revenue, cost, units) VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (character_key, day) DO UPDATE SET spent = MAX(sniper_days.spent, excluded.spent),
         profit = CASE WHEN excluded.revenue >= sniper_days.revenue THEN excluded.profit ELSE sniper_days.profit END,
         revenue = MAX(sniper_days.revenue, excluded.revenue), cost = MAX(sniper_days.cost, excluded.cost),
         units = MAX(sniper_days.units, excluded.units)`,
    );
    for (const s of normalized.sniperDays ?? []) {
      upsertSniper.run(s.characterKey, s.day, Math.round(s.spent), Math.round(s.profit), Math.round(s.revenue),
        Math.round(s.cost), Math.round(s.units));
    }
    const upsertName = db.prepare(
      `INSERT INTO item_names (item_id, name, updated_at) VALUES (?, ?, ?)
       ON CONFLICT (item_id) DO UPDATE SET name = excluded.name, updated_at = excluded.updated_at WHERE item_names.name <> excluded.name`,
    );
    for (const n of normalized.names) upsertName.run(n.itemId, n.name, at);

    storeInventory(db, normalized, at);
    storeProfessions(db, normalized, target.account);
    storeGameLists(db, normalized.lists ?? [], normalized.deletedLists ?? {});

    // A day is replaced only by a fuller copy of itself (more scans, more units sold).
    const upsertDay = db.prepare(
      `INSERT INTO price_days (market, item_id, day, low, high, avg, max_quantity, scans) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (market, item_id, day) DO UPDATE SET low = excluded.low, high = excluded.high, avg = excluded.avg,
         max_quantity = excluded.max_quantity, scans = excluded.scans WHERE excluded.scans >= price_days.scans`,
    );
    for (const d of normalized.priceDays) upsertDay.run(d.market, d.itemId, d.day, d.low, d.high, d.avg, d.maxQuantity, d.scans);
    const upsertSold = db.prepare(
      `INSERT INTO sold_days (market, item_id, day, units, total, low, high) VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (market, item_id, day) DO UPDATE SET units = excluded.units, total = excluded.total, low = excluded.low,
         high = excluded.high WHERE excluded.units >= sold_days.units`,
    );
    for (const d of normalized.soldDays) upsertSold.run(d.market, d.itemId, d.day, d.units, d.total, d.low, d.high);

    const insertScan = db.prepare(
      `INSERT OR IGNORE INTO scans (id, market, flavor, started_at, ended_at, items, kind, ok, account, game_folder, file_id)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    const newScans: ScanRecord[] = [];
    for (const scan of normalized.scans) {
      const r = insertScan.run(scan.id, scan.market, scan.flavor, scan.startedAt, scan.endedAt, scan.items, scan.kind,
        scan.ok ? 1 : 0, target.account, target.gameFolder, fileId);
      if (r.changes > 0) newScans.push(scan);
    }

    // Each realm's clock and weekly reset (the newest reading wins; one missing keeps the older one).
    const upsertRealm = db.prepare(
      `INSERT INTO realm_clocks (realm, region, offset, reset, seen) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (realm) DO UPDATE SET region = excluded.region, offset = COALESCE(excluded.offset, realm_clocks.offset),
         reset = COALESCE(excluded.reset, realm_clocks.reset), seen = excluded.seen WHERE excluded.seen >= realm_clocks.seen`,
    );
    for (const r of normalized.realms ?? []) upsertRealm.run(r.realm, r.region, r.offset, r.reset, r.seen);

    // The account's answer, shared or 100% local (also without an outbox: no Companion data addon yet).
    db.prepare(
      `INSERT INTO data_modes (account, game_folder, mode, updated_at) VALUES (?, ?, ?, ?)
       ON CONFLICT (account, game_folder) DO UPDATE SET mode = excluded.mode, updated_at = excluded.updated_at`,
    ).run(target.account, target.gameFolder, normalized.dataMode, at);

    if (normalized.outbox) {
      const o = normalized.outbox;
      db.prepare(
        `INSERT INTO addon_outboxes (id, account, game_folder, seq, lost, pending, share, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (id) DO UPDATE SET account = excluded.account, game_folder = excluded.game_folder,
           seq = MAX(addon_outboxes.seq, excluded.seq), lost = excluded.lost, pending = excluded.pending,
           share = excluded.share, updated_at = excluded.updated_at`,
      ).run(o.id, target.account, target.gameFolder, o.seq, o.lost, o.pending, normalized.share ? 1 : 0, at);
    }

    return done({
      status: "ok",
      fileId,
      added,
      updated,
      prices,
      newScans,
      outbox: normalized.outbox,
      share: normalized.share,
      normalized,
    });
  });
}
