/**
 * Database migrations: numbered steps, each with "up" and "down". The current version is kept in
 * schema_migrations. Every step runs in one transaction. Never edit a released step: add a new one.
 */
import { transaction, type Database } from "./database";

export interface Migration {
  version: number;
  name: string;
  up: string;
  down: string;
}

export const MIGRATIONS: Migration[] = [
  {
    version: 1,
    name: "settings",
    up: `
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );`,
    down: "DROP TABLE settings;",
  },
  {
    version: 2,
    name: "ingest files and events",
    // Every file read (to skip a file already read) and every event taken from it.
    // events.id is deterministic (Phase 2): reading the same file twice adds nothing.
    up: `
      CREATE TABLE ingest_files (
        id INTEGER PRIMARY KEY,
        path TEXT NOT NULL,
        sha256 TEXT NOT NULL,
        size INTEGER NOT NULL,
        modified_at INTEGER NOT NULL,
        read_at INTEGER NOT NULL,
        addon_version TEXT,
        status TEXT NOT NULL CHECK (status IN ('ok', 'error')),
        error TEXT,
        UNIQUE (path, sha256)
      );
      CREATE TABLE events (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        occurred_at INTEGER,
        character_key TEXT,
        market_key TEXT,
        payload TEXT NOT NULL,
        source TEXT NOT NULL,
        file_id INTEGER REFERENCES ingest_files (id),
        created_at INTEGER NOT NULL
      );
      CREATE INDEX events_kind_time ON events (kind, occurred_at);`,
    down: `
      DROP INDEX events_kind_time;
      DROP TABLE events;
      DROP TABLE ingest_files;`,
  },
  {
    version: 3,
    name: "characters, categories and transactions",
    // The financial model of docs/COMPANION-FASE0.md, section 8. Unknown values stay NULL.
    up: `
      CREATE TABLE characters (
        key TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        surname TEXT,
        class TEXT,
        faction TEXT,
        market_key TEXT,
        last_seen INTEGER,
        last_sync INTEGER
      );
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        parent_id TEXT REFERENCES categories (id),
        kind TEXT NOT NULL CHECK (kind IN ('income', 'expense', 'transfer', 'special')),
        label_key TEXT NOT NULL,
        sort INTEGER NOT NULL DEFAULT 0,
        builtin INTEGER NOT NULL DEFAULT 1
      );
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY,
        occurred_at INTEGER,
        time_precision TEXT NOT NULL DEFAULT 'exact'
          CHECK (time_precision IN ('exact', 'mail_estimate', 'day')),
        character_key TEXT REFERENCES characters (key),
        market_key TEXT,
        faction TEXT,
        type TEXT NOT NULL CHECK (type IN ('income', 'expense', 'transfer_in', 'transfer_out', 'neutral')),
        category_id TEXT REFERENCES categories (id),
        item_id INTEGER,
        item_variant INTEGER,
        item_name TEXT,
        quantity INTEGER,
        unit_value INTEGER,
        total_value INTEGER,
        origin TEXT,
        destination TEXT,
        counterparty TEXT,
        source TEXT NOT NULL,
        confidence TEXT NOT NULL CHECK (confidence IN ('confirmed', 'probable', 'inferred', 'unknown')),
        status TEXT NOT NULL CHECK (status IN ('confirmed', 'pending', 'unconfirmed', 'reclassified')),
        dedupe_key TEXT,
        raw_ref TEXT,
        rule_id TEXT,
        manual_override INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
      CREATE INDEX transactions_time ON transactions (occurred_at);
      CREATE INDEX transactions_character ON transactions (character_key, occurred_at);
      CREATE INDEX transactions_category ON transactions (category_id, occurred_at);
      CREATE INDEX transactions_item ON transactions (item_id, occurred_at);
      CREATE INDEX transactions_dedupe ON transactions (dedupe_key);`,
    down: `
      DROP INDEX transactions_dedupe;
      DROP INDEX transactions_item;
      DROP INDEX transactions_category;
      DROP INDEX transactions_character;
      DROP INDEX transactions_time;
      DROP TABLE transactions;
      DROP TABLE categories;
      DROP TABLE characters;`,
  },
  {
    version: 4,
    name: "sync: prices, scans, outboxes, community",
    // price_points: our own prices, every scan (the addon keeps 48 hours; we keep them all).
    // addon_outboxes: what each WoW account's outbox holds; its seq goes back as the "ack".
    // cloud_outbox: uploads waiting for the network (retried, never lost).
    // community_markets: the last community snapshot of each market we play in.
    up: `
      ALTER TABLE events ADD COLUMN updated_at INTEGER;
      CREATE TABLE price_points (
        market TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        t INTEGER NOT NULL,
        price INTEGER NOT NULL,
        quantity INTEGER NOT NULL,
        PRIMARY KEY (market, item_id, t)
      ) WITHOUT ROWID;
      CREATE TABLE scans (
        id TEXT PRIMARY KEY,
        market TEXT NOT NULL,
        flavor TEXT,
        started_at INTEGER NOT NULL,
        ended_at INTEGER NOT NULL,
        items INTEGER NOT NULL,
        kind TEXT NOT NULL,
        ok INTEGER NOT NULL,
        account TEXT,
        game_folder TEXT,
        file_id INTEGER REFERENCES ingest_files (id)
      );
      CREATE INDEX scans_time ON scans (ended_at);
      CREATE TABLE addon_outboxes (
        id TEXT PRIMARY KEY,
        account TEXT NOT NULL,
        game_folder TEXT NOT NULL,
        seq INTEGER NOT NULL,
        lost INTEGER NOT NULL,
        pending INTEGER NOT NULL,
        share INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
      CREATE TABLE cloud_outbox (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL CHECK (kind IN ('contribution')),
        market TEXT,
        payload BLOB NOT NULL,
        created_at INTEGER NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        next_attempt_at INTEGER NOT NULL,
        last_error TEXT,
        status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'sent', 'rejected')),
        sent_at INTEGER
      );
      CREATE INDEX cloud_outbox_due ON cloud_outbox (status, next_attempt_at);
      CREATE TABLE community_markets (
        market TEXT PRIMARY KEY,
        version INTEGER NOT NULL,
        generated_at INTEGER NOT NULL,
        items INTEGER NOT NULL,
        data TEXT NOT NULL,
        fetched_at INTEGER NOT NULL
      );`,
    down: `
      DROP TABLE community_markets;
      DROP INDEX cloud_outbox_due;
      DROP TABLE cloud_outbox;
      DROP TABLE addon_outboxes;
      DROP INDEX scans_time;
      DROP TABLE scans;
      DROP TABLE price_points;
      ALTER TABLE events DROP COLUMN updated_at;`,
  },
  {
    version: 5,
    name: "accounting: money per day, item names, rules, manual changes",
    // finance_days: the money per day and box of every character (the addon keeps 180 days).
    // item_names: the addon's name catalog (the auction mail gives names only).
    // category_rules and transaction_overrides survive every rebuild of the transactions.
    // The built-in categories are written at start (accounting.ts), not here.
    up: `
      CREATE TABLE finance_days (
        character_key TEXT NOT NULL,
        day INTEGER NOT NULL,
        kind TEXT NOT NULL,
        amount INTEGER NOT NULL,
        PRIMARY KEY (character_key, day, kind)
      ) WITHOUT ROWID;
      CREATE TABLE item_names (
        item_id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
      CREATE INDEX item_names_name ON item_names (name);
      CREATE TABLE category_rules (
        id INTEGER PRIMARY KEY,
        field TEXT NOT NULL CHECK (field IN ('item_name', 'item_id', 'counterparty', 'category')),
        value TEXT NOT NULL,
        category_id TEXT NOT NULL REFERENCES categories (id),
        created_at INTEGER NOT NULL
      );
      CREATE TABLE transaction_overrides (
        id TEXT PRIMARY KEY,
        category_id TEXT NOT NULL REFERENCES categories (id),
        updated_at INTEGER NOT NULL
      );`,
    down: `
      DROP TABLE transaction_overrides;
      DROP TABLE category_rules;
      DROP INDEX item_names_name;
      DROP TABLE item_names;
      DROP TABLE finance_days;
      DELETE FROM transactions;
      DELETE FROM categories WHERE builtin = 1;`,
  },
  {
    version: 6,
    name: "inventory: parts with their date, auctions, mail",
    // One row per (owner, source) with the date the addon read it; a part is replaced only by a
    // newer one. owner: a character key, "account" or "guild:<name>".
    up: `
      CREATE TABLE inventory_parts (
        owner TEXT NOT NULL,
        source TEXT NOT NULL CHECK (source IN ('bags', 'bank', 'account', 'guild', 'auctions')),
        at INTEGER,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (owner, source)
      );
      CREATE TABLE inventory_items (
        owner TEXT NOT NULL,
        source TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        count INTEGER NOT NULL,
        PRIMARY KEY (owner, source, item_id)
      ) WITHOUT ROWID;
      CREATE INDEX inventory_items_item ON inventory_items (item_id);
      CREATE TABLE owned_auctions (
        owner TEXT NOT NULL,
        n INTEGER NOT NULL,
        auction_id INTEGER,
        item_id INTEGER,
        item_name TEXT,
        quantity INTEGER NOT NULL,
        unit_price INTEGER,
        ends_at INTEGER,
        saved_at INTEGER,
        PRIMARY KEY (owner, n)
      );
      CREATE TABLE mail_summaries (
        owner TEXT PRIMARY KEY,
        at INTEGER,
        letters INTEGER NOT NULL,
        gold INTEGER NOT NULL,
        soonest INTEGER
      );`,
    down: `
      DROP TABLE mail_summaries;
      DROP TABLE owned_auctions;
      DROP INDEX inventory_items_item;
      DROP TABLE inventory_items;
      DROP TABLE inventory_parts;`,
  },
  {
    version: 7,
    name: "market history: price days and sold days",
    // The addon keeps 30 days of each; the app keeps them all. sold_days are estimates (probable).
    up: `
      CREATE TABLE price_days (
        market TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        day INTEGER NOT NULL,
        low INTEGER NOT NULL,
        high INTEGER NOT NULL,
        avg INTEGER NOT NULL,
        max_quantity INTEGER NOT NULL,
        scans INTEGER NOT NULL,
        PRIMARY KEY (market, item_id, day)
      ) WITHOUT ROWID;
      CREATE TABLE sold_days (
        market TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        day INTEGER NOT NULL,
        units INTEGER NOT NULL,
        total INTEGER NOT NULL,
        low INTEGER NOT NULL,
        high INTEGER NOT NULL,
        PRIMARY KEY (market, item_id, day)
      ) WITHOUT ROWID;
      CREATE INDEX price_points_item ON price_points (item_id, t);`,
    down: `
      DROP INDEX price_points_item;
      DROP TABLE sold_days;
      DROP TABLE price_days;`,
  },
  {
    version: 8,
    name: "alerts: rules, history, memory",
    // alert_memory: when each rule last fired for each thing (the cooldown survives a restart).
    // alert_meta: the newest auction mail already looked at (old mail never fires an alert).
    up: `
      CREATE TABLE alert_rules (
        id INTEGER PRIMARY KEY,
        kind TEXT NOT NULL,
        item_id INTEGER,
        item_name TEXT,
        threshold INTEGER,
        percent REAL,
        days INTEGER,
        cooldown_minutes INTEGER NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE alert_log (
        id INTEGER PRIMARY KEY,
        rule_id INTEGER,
        kind TEXT NOT NULL,
        key TEXT NOT NULL,
        item_id INTEGER,
        vars TEXT NOT NULL,
        at INTEGER NOT NULL,
        delivery TEXT NOT NULL CHECK (delivery IN ('shown', 'silenced', 'limited')),
        read INTEGER NOT NULL DEFAULT 0
      );
      CREATE INDEX alert_log_at ON alert_log (at);
      CREATE TABLE alert_memory (
        memo TEXT PRIMARY KEY,
        last_at INTEGER NOT NULL
      );
      CREATE TABLE alert_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );`,
    down: `
      DROP TABLE alert_meta;
      DROP TABLE alert_memory;
      DROP INDEX alert_log_at;
      DROP TABLE alert_log;
      DROP TABLE alert_rules;`,
  },
  {
    version: 9,
    name: "professions: levels, recipes, cooldowns, queue, vendor prices",
    // Each file has every character of its WoW account: their rows are replaced by the file's.
    up: `
      CREATE TABLE professions (
        character_key TEXT NOT NULL,
        name TEXT NOT NULL,
        profession_id INTEGER,
        rank INTEGER NOT NULL,
        max INTEGER NOT NULL,
        icon TEXT,
        PRIMARY KEY (character_key, name)
      );
      CREATE TABLE recipes (
        character_key TEXT NOT NULL,
        recipe_id INTEGER NOT NULL,
        name TEXT,
        profession TEXT,
        output_id INTEGER,
        yield REAL NOT NULL,
        reagents TEXT NOT NULL,
        PRIMARY KEY (character_key, recipe_id)
      );
      CREATE INDEX recipes_output ON recipes (output_id);
      CREATE TABLE cooldowns (
        character_key TEXT NOT NULL,
        recipe_id INTEGER NOT NULL,
        name TEXT,
        profession TEXT,
        ready_at INTEGER NOT NULL,
        PRIMARY KEY (character_key, recipe_id)
      );
      CREATE TABLE craft_queue (
        account TEXT NOT NULL,
        recipe_id INTEGER NOT NULL,
        name TEXT,
        profession TEXT,
        output_id INTEGER,
        yield REAL NOT NULL,
        target INTEGER NOT NULL,
        reagents TEXT NOT NULL,
        PRIMARY KEY (account, recipe_id)
      );
      CREATE TABLE vendor_prices (
        item_id INTEGER PRIMARY KEY,
        price INTEGER NOT NULL
      );`,
    down: `
      DROP TABLE vendor_prices;
      DROP TABLE craft_queue;
      DROP TABLE cooldowns;
      DROP INDEX recipes_output;
      DROP TABLE recipes;
      DROP TABLE professions;`,
  },
  {
    version: 10,
    name: "servers: the realm and game folder of each character, the game folder of each market",
    // The files already read are read once more (their hash is marked old): their characters get
    // their realm. Reading again adds nothing twice (stable ids).
    up: `
      ALTER TABLE characters ADD COLUMN realm TEXT;
      ALTER TABLE characters ADD COLUMN ruleset TEXT;
      ALTER TABLE characters ADD COLUMN game_folder TEXT;
      ALTER TABLE characters ADD COLUMN account TEXT;
      ALTER TABLE characters ADD COLUMN server TEXT;
      CREATE INDEX characters_server ON characters (server);
      CREATE TABLE market_sources (
        market TEXT NOT NULL,
        game_folder TEXT NOT NULL,
        PRIMARY KEY (market, game_folder)
      ) WITHOUT ROWID;
      INSERT OR IGNORE INTO market_sources (market, game_folder)
        SELECT DISTINCT market, game_folder FROM scans WHERE game_folder IS NOT NULL;
      UPDATE ingest_files SET sha256 = sha256 || '-v9' WHERE status = 'ok';`,
    down: `
      DROP TABLE market_sources;
      DROP INDEX characters_server;
      ALTER TABLE characters DROP COLUMN server;
      ALTER TABLE characters DROP COLUMN account;
      ALTER TABLE characters DROP COLUMN game_folder;
      ALTER TABLE characters DROP COLUMN ruleset;
      ALTER TABLE characters DROP COLUMN realm;`,
  },
  {
    version: 11,
    name: "servers are game folders (Forever Beta, Forever)",
    up: "UPDATE characters SET server = game_folder;",
    down: "UPDATE characters SET server = game_folder || '|' || COALESCE(realm, '?') WHERE game_folder IS NOT NULL;",
  },
  {
    version: 12,
    name: "item lists made in the app or in the game",
    up: `
      CREATE TABLE item_lists (
        name TEXT PRIMARY KEY,
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER,
        source TEXT NOT NULL CHECK (source IN ('app', 'game'))
      );
      CREATE TABLE item_list_items (
        list_name TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        qty INTEGER NOT NULL DEFAULT 1,
        target INTEGER,
        sort INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (list_name, item_id)
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE item_list_items;
      DROP TABLE item_lists;`,
  },
  {
    version: 13,
    name: "cloud backup: what went up and when",
    up: `
      CREATE TABLE cloud_backups (
        file TEXT PRIMARY KEY,
        sha256 TEXT NOT NULL,
        uploaded_at INTEGER NOT NULL
      );`,
    down: "DROP TABLE cloud_backups;",
  },
  {
    version: 14,
    name: "inventory: the mail's items, and how many of each item are bound",
    up: `
      CREATE TABLE inventory_parts_new (
        owner TEXT NOT NULL,
        source TEXT NOT NULL CHECK (source IN ('bags', 'bank', 'account', 'guild', 'auctions', 'mail')),
        at INTEGER,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (owner, source)
      );
      INSERT INTO inventory_parts_new (owner, source, at, updated_at) SELECT owner, source, at, updated_at FROM inventory_parts;
      DROP TABLE inventory_parts;
      ALTER TABLE inventory_parts_new RENAME TO inventory_parts;
      ALTER TABLE inventory_items ADD COLUMN bound INTEGER NOT NULL DEFAULT 0;`,
    down: `
      DELETE FROM inventory_items WHERE source = 'mail';
      ALTER TABLE inventory_items DROP COLUMN bound;
      CREATE TABLE inventory_parts_old (
        owner TEXT NOT NULL,
        source TEXT NOT NULL CHECK (source IN ('bags', 'bank', 'account', 'guild', 'auctions')),
        at INTEGER,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (owner, source)
      );
      INSERT INTO inventory_parts_old (owner, source, at, updated_at)
        SELECT owner, source, at, updated_at FROM inventory_parts WHERE source <> 'mail';
      DROP TABLE inventory_parts;
      ALTER TABLE inventory_parts_old RENAME TO inventory_parts;`,
  },
  {
    version: 15,
    name: "net worth and the Sniper's book, every day (the addon keeps 30)",
    up: `
      CREATE TABLE worth_days (
        character_key TEXT NOT NULL,
        day INTEGER NOT NULL,
        gold INTEGER NOT NULL,
        items INTEGER NOT NULL,
        auctions INTEGER NOT NULL,
        PRIMARY KEY (character_key, day)
      );
      CREATE TABLE sniper_days (
        character_key TEXT NOT NULL,
        day INTEGER NOT NULL,
        spent INTEGER NOT NULL,
        profit INTEGER NOT NULL,
        revenue INTEGER NOT NULL,
        cost INTEGER NOT NULL,
        units INTEGER NOT NULL,
        PRIMARY KEY (character_key, day)
      );`,
    down: `
      DROP TABLE sniper_days;
      DROP TABLE worth_days;`,
  },
  {
    version: 16,
    name: "Goblin Manager: the community's prices, one row per item per day",
    // community_days: one row per market, item and Brasília day (UTC-3), written on every new snapshot.
    // samples: the day's [price, quantity] observations, kept only for today and yesterday (then null).
    // sold: the quantity drops between the day's snapshots, only when the senders stayed the same
    // (else the median just moved to another person's scan). 60 days are kept.
    up: `
      CREATE TABLE community_days (
        market TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        day INTEGER NOT NULL,
        median_price INTEGER NOT NULL,
        median_quantity INTEGER NOT NULL,
        last_price INTEGER NOT NULL,
        last_quantity INTEGER NOT NULL,
        last_seen INTEGER NOT NULL,
        last_senders INTEGER NOT NULL DEFAULT 0,
        sold INTEGER NOT NULL DEFAULT 0,
        samples TEXT,
        PRIMARY KEY (market, item_id, day)
      ) WITHOUT ROWID;
      CREATE INDEX community_days_day ON community_days (market, day);`,
    down: `
      DROP INDEX community_days_day;
      DROP TABLE community_days;`,
  },
  {
    version: 17,
    name: "Goblin Manager: since when each character holds each item",
    // goblin_held: the first time the app saw the owner holding the item (bags, bank or mail); a row
    // goes when the item is gone. "Idle gold" counts from here.
    up: `
      CREATE TABLE goblin_held (
        owner TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        since INTEGER NOT NULL,
        PRIMARY KEY (owner, item_id)
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE goblin_held;`,
  },
  {
    version: 18,
    name: "own prices: by market and time",
    // The Goblin checks about once a minute: the newest price of a market (MAX(t)) and the prices
    // of the last hours (t >= ?) read this index instead of every price of the market.
    up: `
      CREATE INDEX price_points_market_time ON price_points (market, t);`,
    down: `
      DROP INDEX price_points_market_time;`,
  },
  {
    version: 19,
    name: "data mode of each WoW account: shared or 100% local",
    // The addon's answer (asked at the first scan), per addon file. One "local" keeps the whole app
    // off the cloud (datamode.ts).
    up: `
      CREATE TABLE data_modes (
        account TEXT NOT NULL,
        game_folder TEXT NOT NULL,
        mode TEXT NOT NULL CHECK (mode IN ('shared', 'local', 'unset')),
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (account, game_folder)
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE data_modes;`,
  },
  {
    version: 20,
    name: "cloud copy files brought to this PC, for the game",
    // Each addon file of the cloud copy that this PC read (index.ts restoreFromCloud): its version,
    // and the file itself (gzip) for the data addon. The game of this PC gets the account at its
    // next /reload (dataaddon.ts, the addon's Data/Companion.lua ApplyRestore).
    up: `
      CREATE TABLE cloud_restores (
        file TEXT PRIMARY KEY,
        account TEXT NOT NULL,
        game_folder TEXT NOT NULL,
        sha256 TEXT NOT NULL,
        saved_at INTEGER NOT NULL,
        content BLOB NOT NULL,
        restored_at INTEGER NOT NULL
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE cloud_restores;`,
  },
  {
    version: 21,
    name: "which auction house of Blizzard's API is which market of ours",
    // The server reads every WoW: Forever auction house from Blizzard's API (houses.ts); the API does
    // not say which house is which market. A market's house is the one whose prices match the newest
    // scan made there: the share of the scan's prices found (score) and the scan it was (scan_at).
    up: `
      CREATE TABLE house_markets (
        market TEXT PRIMARY KEY,
        region TEXT NOT NULL,
        house INTEGER NOT NULL,
        score REAL NOT NULL,
        scan_at INTEGER NOT NULL,
        matched_at INTEGER NOT NULL
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE house_markets;`,
  },
  {
    version: 22,
    name: "each realm's clock and weekly reset, as the game told the addon",
    // The addon reads them at login (Data/Realm.lua): the realm's clock minus UTC and the next weekly
    // reset. The hourly charts (hourly.ts) put their weeks on the real reset and offer the realm's clock.
    up: `
      CREATE TABLE realm_clocks (
        realm TEXT PRIMARY KEY,
        region TEXT NOT NULL,
        offset INTEGER,
        reset INTEGER,
        seen INTEGER NOT NULL
      ) WITHOUT ROWID;`,
    down: `
      DROP TABLE realm_clocks;`,
  },
];

export const LATEST_VERSION = MIGRATIONS[MIGRATIONS.length - 1].version;

function ensureTable(db: Database): void {
  db.exec(`CREATE TABLE IF NOT EXISTS schema_migrations (
    version INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    applied_at INTEGER NOT NULL
  );`);
}

export function currentVersion(db: Database): number {
  ensureTable(db);
  const row = db.prepare("SELECT MAX(version) AS v FROM schema_migrations").get() as { v: number | null };
  return row.v ?? 0;
}

/**
 * Moves the database to `target` (default: the latest version), up or down, one step at a time.
 * Returns the versions applied (up) or undone (down).
 */
export function migrate(db: Database, target = LATEST_VERSION, now: () => number = Date.now): number[] {
  if (!Number.isInteger(target) || target < 0 || target > LATEST_VERSION) {
    throw new Error(`unknown schema version ${target}`);
  }
  const done: number[] = [];
  let version = currentVersion(db);
  while (version < target) {
    const step = MIGRATIONS.find((m) => m.version === version + 1);
    if (!step) throw new Error(`missing migration ${version + 1}`);
    transaction(db, () => {
      db.exec(step.up);
      db.prepare("INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?)")
        .run(step.version, step.name, now());
    });
    done.push(step.version);
    version = step.version;
  }
  while (version > target) {
    const step = MIGRATIONS.find((m) => m.version === version);
    if (!step) throw new Error(`missing migration ${version}`);
    transaction(db, () => {
      db.exec(step.down);
      db.prepare("DELETE FROM schema_migrations WHERE version = ?").run(step.version);
    });
    done.push(step.version);
    version = step.version - 1;
  }
  return done;
}
