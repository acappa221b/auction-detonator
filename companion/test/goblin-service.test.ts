import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { GoblinFired, TodayRow } from "@apedo/shared";
import { buildAddonFile } from "../harness/fixture";
import { openDatabase, type Database } from "../src/main/db/database";
import { migrate } from "../src/main/db/migrations";
import { playerFacts } from "../src/main/goblin/player";
import { currentMarket, GoblinService, marketKeys } from "../src/main/goblin/service";
import { ingestFile } from "../src/main/ingest";
import { Logger } from "../src/main/logger";
import { listMarkets } from "../src/main/market";
import { DEFAULT_SETTINGS } from "../src/main/settings";
import type { Settings } from "../src/common/api";

const NOW = 1_760_000_000;
let db: Database;
let dir: string;
let shown: Array<[string, string]>;
let settings: Settings;
let allowed: boolean;
let facts: GoblinFired[];

function service(): GoblinService {
  return new GoblinService({
    db,
    logger: new Logger({ dir: join(dir, "logs") }),
    settings: () => settings,
    notifier: { supported: () => true, show: (title, body) => shown.push([title, body]) },
    allowed: () => allowed,
    now: () => NOW * 1000,
    localHour: () => 12,
    evaluate: () => facts.map((f) => ({ ...f, vars: { ...f.vars } })),
  });
}

const fired = (alert: GoblinFired["alert"], key: string, gold: number | null = null): GoblinFired =>
  ({ alert, key, itemId: 12360, vars: { item: "Arcanite Bar", character: "Thalindra", price: 1000 }, gold, at: NOW });

function deliveries(): Array<{ kind: string; delivery: string }> {
  return db.prepare("SELECT kind, delivery FROM alert_log ORDER BY id").all() as Array<{ kind: string; delivery: string }>;
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-goblin-"));
  db = openDatabase(":memory:");
  migrate(db);
  const read = ingestFile(db, { path: "demo.lua", account: "DEMO", gameFolder: "_forever_" },
    { read: () => Buffer.from(buildAddonFile({ now: NOW })), now: () => NOW * 1000 });
  expect(read.status, read.error).toBe("ok");
  shown = [];
  settings = { ...DEFAULT_SETTINGS, language: "en" };
  allowed = true;
  facts = [];
});

afterEach(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

describe("goblin player facts", () => {
  it("finds the 4 characters, Thalindra's auctions and Seraphine's cooldowns", () => {
    const p = playerFacts(db, "US:pvp:Alliance", NOW);
    expect(p.now).toBe(NOW);
    expect(new Set(p.holdings.map((h) => h.character)).size).toBe(4);
    expect(p.holdings.every((h) => ["bags", "bank", "mail"].includes(h.where) && h.quantity > 0)).toBe(true);
    const thalindra = p.auctions.filter((a) => a.character === "Thalindra");
    expect(thalindra.length).toBeGreaterThan(0);
    expect(thalindra.every((a) => a.endsAt === null || a.endsAt > NOW)).toBe(true);
    expect(p.cooldowns.filter((c) => c.character === "Seraphine").map((c) => c.name).sort())
      .toEqual(["Mooncloth", "Transmute: Arcanite"]);
    expect(p.recipes.some((r) => r.character === "Seraphine" && r.productId === 12360 && r.mats.length === 2)).toBe(true);
    // Yesterday (local midnight to midnight) and this week (from local Monday), counted straight from the mail.
    const midnight = (days: number): number => {
      const d = new Date(NOW * 1000);
      d.setHours(0, 0, 0, 0);
      d.setDate(d.getDate() + days);
      return Math.floor(d.getTime() / 1000);
    };
    const monday = midnight(-((new Date(NOW * 1000).getDay() + 6) % 7));
    const mail = (k: string, from: number, to: number): { n: number; g: number } => db.prepare(
      `SELECT COUNT(*) AS n, COALESCE(SUM(json_extract(payload, '$.g')), 0) AS g FROM events
       WHERE kind = 'ledger' AND json_extract(payload, '$.k') = ? AND occurred_at >= ? AND occurred_at < ?`,
    ).get(k, from, to) as { n: number; g: number };
    const sold = mail("sold", midnight(-1), midnight(0));
    expect(sold.n).toBeGreaterThan(0); // the fixture sells every day
    expect(p.yesterday).toMatchObject({ sold: sold.n, soldGold: Math.round(sold.g), expired: mail("expired", midnight(-1), midnight(0)).n });
    const week = mail("sold", monday, NOW + 1);
    expect(week.g).toBeGreaterThan(0);
    expect(p.weekGold).toBe(Math.round(week.g));
  });
});

/** One realm, two factions: Ann (Alliance, played last) and Hob (Horde), each with an auction and bags. */
function twoFactions(): string {
  const char = (name: string, faction: string, lastSeen: number, itemId: number): string => `{
    ["name"] = "${name}", ["faction"] = "${faction}", ["ruleset"] = "pvp", ["realm"] = "Nightslayer", ["lastSeen"] = ${lastSeen},
    ["owned"] = { ["saved"] = ${NOW - 600}, ["auctions"] = { { ["id"] = 1, ["itemID"] = ${itemId}, ["item"] = "Item ${itemId}", ["qty"] = 5, ["price"] = 900, ["ends"] = ${NOW + 7200} } } },
    ["inventory"] = { ["bags"] = { [${itemId}] = 20 }, ["bank"] = {}, ["bagsAt"] = ${NOW - 60}, ["bankAt"] = ${NOW - 60} },
    ["mail"] = { ["at"] = ${NOW - 60}, ["count"] = 1, ["gold"] = 50000, ["soonest"] = ${NOW + 86400} },
  }`;
  return `
AUCTIONDETONATOR_DB = {
["markets"] = {
  ["US:pvp:Horde"] = { ["items"] = { [2592] = { ["m"] = 80, ["t"] = ${NOW - 30}, ["q"] = 100 } } },
  ["US:pvp:Alliance"] = { ["items"] = { [2589] = { ["m"] = 90, ["t"] = ${NOW - 60}, ["q"] = 300 } } },
},
["names"] = { ["locale"] = "enUS", ["map"] = { [2589] = "Linen Cloth", [2592] = "Wool Cloth" } },
}
AUCTIONDETONATOR_ACCOUNT = { ["chars"] = {
  ["Player-4401-0000000A"] = ${char("Ann", "Alliance", NOW - 60, 2589)},
  ["Player-4401-0000000B"] = ${char("Hob", "Horde", NOW - 9000, 2592)},
} }
`;
}

describe("goblin facts of one auction house", () => {
  it("a Horde alt is not checked against Alliance prices; the market is the one of the character played last", () => {
    db.close();
    db = openDatabase(":memory:");
    migrate(db);
    const read = ingestFile(db, { path: "two.lua", account: "TWO", gameFolder: "_forever_" },
      { read: () => Buffer.from(twoFactions()), now: () => NOW * 1000 });
    expect(read.status, read.error).toBe("ok");
    expect(currentMarket(db)).toBe("forever:US:pvp:Alliance"); // Ann played last, though Horde was scanned last
    expect(marketKeys(db)).toEqual(listMarkets(db).map((m) => m.key));
    const p = playerFacts(db, "US:pvp:Alliance", NOW);
    expect(p.auctions.map((a) => a.character)).toEqual(["Ann"]);
    expect([...new Set(p.holdings.map((h) => h.character))]).toEqual(["Ann"]);
    expect(p.mailGold.map((m) => m.character)).toEqual(["Ann"]);
    expect(playerFacts(db, "US:pvp:Horde", NOW).auctions.map((a) => a.character)).toEqual(["Hob"]);
  });

  it("marketKeys gives the markets of listMarkets, newest first, with the community's before a first scan", () => {
    expect(marketKeys(db)).toEqual(listMarkets(db).map((m) => m.key)); // the fixture
    const community = db.prepare(
      "INSERT INTO community_markets (market, version, generated_at, items, data, fetched_at) VALUES (?, 1, ?, 0, '{}', ?)",
    );
    community.run("forever:EU:pvp:Horde", NOW, NOW);
    expect(marketKeys(db)).toEqual(listMarkets(db).map((m) => m.key));
    db.prepare("DELETE FROM price_points").run();
    community.run("forever:US:pve:Alliance", NOW - 60, NOW);
    expect(marketKeys(db)).toEqual(["EU:pvp:Horde", "US:pve:Alliance"]);
    expect(marketKeys(db)).toEqual(listMarkets(db).map((m) => m.key));
    // The newest price of a market reads the index on (market, t), not every price of it.
    const plan = (db.prepare("EXPLAIN QUERY PLAN SELECT MAX(t) AS t FROM price_points WHERE market = ?").all("x") as Array<{ detail: string }>)
      .map((r) => r.detail).join(" ");
    expect(plan).toMatch(/price_points_market_time/);
  });
});

describe("goblin service", () => {
  it("the same fact checked twice fires once", () => {
    facts = [fired("cooldown", "Seraphine:Mooncloth")];
    const g = service();
    expect(g.check()).toHaveLength(1);
    expect(g.check()).toHaveLength(0);
    expect(deliveries()).toEqual([{ kind: "cooldown", delivery: "shown" }]);
    expect(shown).toHaveLength(1);
  });

  it("with maxPerHour = 2 and 5 facts: the 2 worth the most are shown; the 3 others leave no trace and come later", () => {
    settings = { ...settings, maxAlertsPerHour: 2 };
    facts = [["a", 1_000], ["b", 9_000], ["c", null], ["d", 50_000], ["e", 5_000]].map(([k, g]) => fired("dealFlip", k as string, g as number | null));
    const g = service();
    expect(g.check(NOW).map((a) => [a.key, a.delivery])).toEqual([["d", "shown"], ["b", "shown"]]);
    expect(deliveries()).toEqual([{ kind: "dealFlip", delivery: "shown" }, { kind: "dealFlip", delivery: "shown" }]);
    expect(shown).toHaveLength(2);
    // Neither logged nor remembered: the next hour they may come (the best first).
    const memos = (db.prepare("SELECT memo FROM alert_memory WHERE memo LIKE 'goblin:%' ORDER BY memo").all() as Array<{ memo: string }>).map((m) => m.memo);
    expect(memos).toEqual(["goblin:dealFlip|b", "goblin:dealFlip|d"]);
    expect(g.check(NOW + 3_601).map((a) => a.key)).toEqual(["e", "a"]);
    expect(g.check(NOW + 7_202).map((a) => a.key)).toEqual(["c"]);
  });

  it("the Goblin's own limit per hour (perHour) keeps the most gold too", () => {
    settings = { ...settings, goblin: { ...settings.goblin, perHour: 1 } };
    facts = [fired("cooldown", "c"), fired("mailGold", "m", 20_000)];
    expect(service().check(NOW).map((a) => a.alert)).toEqual(["mailGold"]);
    expect(deliveries()).toEqual([{ kind: "mailGold", delivery: "shown" }]);
  });

  it("the state: a new game waits for history; no community snapshot is not fresh", () => {
    const state = service().state();
    expect(state.allowed).toBe(true);
    expect(state.ready.sold).toEqual({ ready: true, daysLeft: 0 });
    expect(state.ready.bestDay).toEqual({ ready: false, daysLeft: 21 });
    expect(state.fresh).toBeNull();
    expect(state.settings.on.dealFlip).toBe(true);
  });

  it("gives the engine the local hour and puts the item name in place of #id", () => {
    db.prepare("INSERT INTO item_names (item_id, name, updated_at) VALUES (?, ?, ?) ON CONFLICT (item_id) DO UPDATE SET name = excluded.name").run(12360, "Arcanite Bar", NOW);
    let hour = -1;
    const g = new GoblinService({
      db, logger: new Logger({ dir: join(dir, "logs") }), settings: () => settings,
      notifier: { supported: () => true, show: (title, body) => shown.push([title, body]) },
      allowed: () => true, now: () => NOW * 1000, localHour: () => 9,
      evaluate: (_s, _m, _p, _memory, _now, localHour) => {
        hour = localHour;
        return [{ alert: "ending", key: "auction:a1", itemId: 12360, vars: { item: "#12360", character: "Ann", minutes: 5 }, gold: null, at: NOW }];
      },
    });
    settings = { ...settings, goblin: { ...settings.goblin, on: { ...settings.goblin.on, ending: true } } };
    const out = g.check();
    expect(hour).toBe(9);
    expect(out[0].vars.item).toBe("Arcanite Bar");
    expect(shown[0][0]).toBe("Ending: Arcanite Bar");
  });

  it("keeps the recipe profits the engine learns between checks", () => {
    const seen: Array<number | undefined> = [];
    const g = new GoblinService({
      db, logger: new Logger({ dir: join(dir, "logs") }), settings: () => settings,
      notifier: { supported: () => true, show: () => undefined }, allowed: () => true, now: () => NOW * 1000,
      evaluate: (_s, _m, _p, memory) => {
        seen.push(memory.profit?.get("m:1"));
        memory.profit?.set("m:1", -300 + seen.length);
        return [];
      },
    });
    g.check();
    g.check();
    expect(seen).toEqual([undefined, -299]);
  });

  it("a once-only alert (a day, a week, a cycle) not shown waits for a later check", () => {
    settings = { ...settings, maxAlertsPerHour: 1 };
    facts = [fired("dealFlip", "a", 5000), { ...fired("daily", "day:2025-10-25"), once: true }];
    const g = service();
    expect(g.check(NOW).map((a) => [a.alert, a.delivery])).toEqual([["dealFlip", "shown"]]); // daily limited: not logged
    expect(g.check(NOW + 60)).toEqual([]);
    expect(g.check(NOW + 3_601).map((a) => [a.alert, a.delivery])).toEqual([["daily", "shown"]]);
    expect(deliveries()).toEqual([{ kind: "dealFlip", delivery: "shown" }, { kind: "daily", delivery: "shown" }]);
  });

  it("forgets Goblin memory older than 8 days and keeps the cooldown cycles between checks", () => {
    const keep = db.prepare("INSERT INTO alert_memory (memo, last_at) VALUES (?, ?)");
    keep.run("goblin:dealFlip|item:1", NOW - 8 * 86_400 - 1);
    keep.run("goblin:dealFlip|item:2", NOW - 7 * 86_400);
    keep.run("rule:1|item:1", NOW - 30 * 86_400);
    const seen: Array<number | undefined> = [];
    const g = new GoblinService({
      db, logger: new Logger({ dir: join(dir, "logs") }), settings: () => settings,
      notifier: { supported: () => true, show: () => undefined }, allowed: () => true, now: () => NOW * 1000,
      evaluate: (_s, _m, _p, memory) => {
        seen.push(memory.readyAt?.get("Sera:Mooncloth"));
        memory.readyAt?.set("Sera:Mooncloth", NOW + 100);
        return [];
      },
    });
    g.check();
    g.check();
    expect(seen).toEqual([undefined, NOW + 100]);
    const memos = (db.prepare("SELECT memo FROM alert_memory ORDER BY memo").all() as Array<{ memo: string }>).map((m) => m.memo);
    expect(memos).toEqual(["goblin:dealFlip|item:2", "rule:1|item:1"]);
  });

  it("the free Companion (no Goblin Manager): nothing fires, not even the alerts of its own data", () => {
    allowed = false;
    facts = [fired("dealFlip", "a", 5000), fired("undercutLive", "b"), fired("cooldown", "c"), fired("mailGold", "d", 20_000)];
    expect(service().check()).toEqual([]);
    expect(deliveries()).toEqual([]);
    expect(shown).toEqual([]);
  });
});

describe("goblin today", () => {
  const row = (itemId: number, gold: number): TodayRow =>
    ({ action: "buy", itemId, count: 1, gold, reason: "dealFlip", vars: { item: `#${itemId}`, price: 1000 }, source: "cloud" });

  function today(limits: number[]): GoblinService {
    return new GoblinService({
      db, logger: new Logger({ dir: join(dir, "logs") }), settings: () => settings,
      notifier: { supported: () => true, show: () => undefined }, allowed: () => allowed, now: () => NOW * 1000,
      rank: (_market, player, _settings, limit = 5) => {
        expect(player.now).toBe(NOW);
        limits.push(limit);
        return [row(12360, 900), row(999_999, 500)].slice(0, limit);
      },
    });
  }

  it("ranks five with the Goblin Manager and puts the item name in place of #id", () => {
    db.prepare("INSERT INTO item_names (item_id, name, updated_at) VALUES (?, ?, ?) ON CONFLICT (item_id) DO UPDATE SET name = excluded.name").run(12360, "Arcanite Bar", NOW);
    const limits: number[] = [];
    const rows = today(limits).today();
    expect(limits).toEqual([5]);
    expect(rows.map((r) => r.vars.item)).toEqual(["Arcanite Bar", "#999999"]);
  });

  it("free: only the best row (the screen shows it as the teaser)", () => {
    allowed = false;
    const limits: number[] = [];
    expect(today(limits).today().map((r) => r.itemId)).toEqual([12360]);
    expect(limits).toEqual([1]);
  });

  it("the real ranking runs on the fixture", () => {
    const rows = service().today();
    expect(rows.length).toBeGreaterThan(0);
    expect(rows.length).toBeLessThanOrEqual(5);
    for (let i = 1; i < rows.length; i++) expect(rows[i - 1].gold).toBeGreaterThanOrEqual(rows[i].gold);
  });
});

describe("goblin summary", () => {
  /** Local midnight (this PC's time zone) of NOW's day, `days` days later. */
  const midnight = (days: number): number => {
    const d = new Date(NOW * 1000);
    d.setHours(0, 0, 0, 0);
    d.setDate(d.getDate() + days);
    return Math.floor(d.getTime() / 1000);
  };
  const Y = midnight(-1);
  const T = midnight(0);

  function empty(): void {
    db.close();
    db = openDatabase(":memory:");
    migrate(db);
    db.prepare("INSERT INTO characters (key, name) VALUES (?, ?)").run("Player-4401-0000000A", "Thalindra");
    db.prepare("INSERT INTO characters (key, name) VALUES (?, ?)").run("Player-4401-0000000C", "Borrin");
    db.prepare("INSERT INTO mail_summaries (owner, at, letters, gold, soonest) VALUES (?, ?, ?, ?, ?)").run("Player-4401-0000000C", NOW, 2, 420_000, NOW + 2 * 86_400);
    db.prepare("INSERT INTO item_names (item_id, name, updated_at) VALUES (?, ?, ?)").run(14047, "Runecloth", NOW);
  }
  let n = 0;
  const ledger = (at: number, payload: Record<string, unknown>): void => {
    db.prepare("INSERT INTO events (id, kind, occurred_at, character_key, payload, source, created_at) VALUES (?, 'ledger', ?, ?, ?, 'test', 0)")
      .run(`t${n++}`, at, "Player-4401-0000000A", JSON.stringify(payload));
  };
  const logged = (at: number, kind: string, itemId: number | null, vars: Record<string, unknown>): void => {
    db.prepare("INSERT INTO alert_log (rule_id, kind, key, item_id, vars, at, delivery) VALUES (NULL, ?, ?, ?, ?, ?, 'shown')")
      .run(kind, `k${n++}`, itemId, JSON.stringify(vars), at);
  };

  it("yesterday's timeline, newest first: sales and expired auctions from the mail, undercut and mail alerts", () => {
    empty();
    ledger(Y + 80_000, { k: "sold", n: "Runecloth", q: 80, g: 112_000 }); // the item from its name
    ledger(Y + 60_000, { k: "sold", n: "Arcanite Bar", id: 12360, q: 2, g: 760_000 });
    ledger(Y + 50_000, { k: "expired", n: "Thorium Ore", id: 10620, q: 20, g: 0 });
    ledger(Y + 40_000, { k: "posted", n: "Thorium Ore", id: 10620, q: 20, g: 0 }); // not news
    ledger(T + 60, { k: "sold", n: "Runecloth", q: 20, g: 28_000 }); // today
    ledger(Y - 60, { k: "sold", n: "Runecloth", q: 20, g: 28_000 }); // the day before
    logged(Y + 70_000, "undercut", 12360, { item: "Arcanite Bar", character: "Thalindra", mine: 380_000, cheaper: 360_000 });
    logged(Y + 65_000, "undercutLive", 12360, { item: "Arcanite Bar", character: "Thalindra", mine: 380_000, price: 360_000 });
    logged(Y + 30_000, "mail_expiring", null, { character: "Borrin", days: 2 });
    logged(Y + 25_000, "mail_expiring", null, { character: "Borrin", days: 3 }); // older news of the same mailbox
    logged(Y + 20_000, "sold", 12360, { item: "Arcanite Bar", character: "Thalindra", quantity: 2, total: 760_000 }); // the mail has it
    logged(Y + 10_000, "dealFlip", 13468, { item: "Black Lotus", price: 520_000 }); // not a summary event
    logged(T + 60, "undercut", 12360, { item: "Arcanite Bar", character: "Thalindra" }); // today
    logged(Y + 66_000, "undercut", 12360, { item: "Arcanite Bar", character: "Stranger", mine: 1, cheaper: 1 }); // not a character shown

    const s = service().summary();
    expect(s.events).toEqual([
      { at: Y + 80_000, kind: "sold", itemId: 14047, character: "Thalindra", gold: 112_000, quantity: 80, stacks: 1, vars: { item: "Runecloth" } },
      // The rule's undercut and the Goblin's of the same auction: one, the newest; its price is the cheaper one.
      { at: Y + 70_000, kind: "undercut", itemId: 12360, character: "Thalindra", gold: null, quantity: null, stacks: null,
        vars: { item: "Arcanite Bar", mine: 380_000, price: 360_000 } },
      { at: Y + 60_000, kind: "sold", itemId: 12360, character: "Thalindra", gold: 760_000, quantity: 2, stacks: 1, vars: { item: "Arcanite Bar" } },
      { at: Y + 50_000, kind: "expired", itemId: 10620, character: "Thalindra", gold: null, quantity: 20, stacks: 1, vars: { item: "Thorium Ore" } },
      // The mail's gold: what is in Borrin's mailbox.
      { at: Y + 30_000, kind: "mail", itemId: null, character: "Borrin", gold: 420_000, quantity: null, stacks: null, vars: { days: 2 } },
    ]);
    expect(s.yesterday).toEqual({ sold: 2, soldGold: 872_000, undercut: 1, expired: 1 }); // one undercut: the same auction, and Stranger is not shown
    expect(s.weeklyGoal).toBe(settings.goblin.weeklyGoal);
  });

  it("mails of one kind, item and character 10 minutes apart or less are one event", () => {
    empty();
    const sold = (at: number, q: number, g: number, n = "Runecloth"): void => ledger(at, { k: "sold", n, q, g });
    sold(Y + 5_000, 20, 28_000);
    sold(Y + 5_300, 20, 28_000);
    sold(Y + 5_400, 2, 760_000, "Arcanite Bar"); // another item in between
    sold(Y + 5_900, 20, 28_000); // 600 s after the last one: still the same
    sold(Y + 6_600, 20, 28_000); // 700 s: a new event
    ledger(Y + 6_700, { k: "expired", n: "Runecloth", q: 20, g: 0 }); // another kind
    const events = service().summary().events;
    expect(events.map((e) => [e.at, e.kind, e.itemId, e.stacks, e.quantity, e.gold])).toEqual([
      [Y + 6_700, "expired", 14047, 1, 20, null],
      [Y + 6_600, "sold", 14047, 1, 20, 28_000],
      [Y + 5_900, "sold", 14047, 3, 60, 84_000],
      [Y + 5_400, "sold", null, 1, 2, 760_000],
    ]);
  });

  it("free: the Goblin's live undercuts (a Money alert) are not listed or counted", () => {
    empty();
    logged(Y + 65_000, "undercutLive", 12360, { item: "Arcanite Bar", character: "Thalindra", mine: 380_000, price: 360_000 });
    logged(Y + 60_000, "undercut", 14047, { item: "Runecloth", character: "Thalindra", mine: 2_000, cheaper: 1_900 });
    allowed = false;
    let s = service().summary();
    expect(s.events.map((e) => [e.kind, e.itemId])).toEqual([["undercut", 14047]]);
    expect(s.yesterday.undercut).toBe(1);
    allowed = true;
    s = service().summary();
    expect(s.events.map((e) => [e.kind, e.itemId])).toEqual([["undercut", 12360], ["undercut", 14047]]);
    expect(s.yesterday.undercut).toBe(2);
  });

  it("at most 20 events", () => {
    empty();
    for (let i = 0; i < 25; i++) ledger(Y + 1_000 * (i + 1), { k: "sold", n: "Runecloth", q: 20, g: 28_000 }); // 1000 s apart: not merged
    const events = service().summary().events;
    expect(events).toHaveLength(20);
    expect(events[0].at).toBe(Y + 25_000);
  });
});
