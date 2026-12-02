/**
 * Accounting in the local database: the transactions are rebuilt from the events and the money
 * per day (packages/shared/src/accounting.ts) every time new data comes in, with the user's rules
 * and manual changes on top. Then the sums for the dashboard, the list, the reports and CSV.
 * Unknown values stay NULL: every sum also says how many values were unknown.
 */
import {
  applyClassification,
  buildTransactions,
  CATEGORIES,
  formatMoney,
  type AccountingEvent,
  type CategoryRule,
  type FinanceDay,
  type LuaTable,
} from "@apedo/shared";
import type {
  Amount,
  CategoryInfo,
  CategoryRuleRow,
  CharacterRow,
  FinanceSummary,
  PeriodQuery,
  ReportQuery,
  ReportRow,
  TxFilter,
  TxPage,
  TxRow,
} from "../common/api";
import { transaction, type Database } from "./db/database";

const DAY = 86_400;

/** Writes the built-in categories (new ones of a newer version come in too). */
export function ensureCategories(db: Database): void {
  const upsert = db.prepare(
    `INSERT INTO categories (id, parent_id, kind, label_key, sort, builtin) VALUES (?, ?, ?, ?, ?, 1)
     ON CONFLICT (id) DO UPDATE SET parent_id = excluded.parent_id, kind = excluded.kind,
       label_key = excluded.label_key, sort = excluded.sort`,
  );
  transaction(db, () => {
    // Parents first (the foreign key).
    for (const c of [...CATEGORIES].sort((a, b) => Number(a.parent !== null) - Number(b.parent !== null))) {
      upsert.run(c.id, c.parent, c.kind, c.label, c.sort);
    }
  });
}

export function listCategories(db: Database): CategoryInfo[] {
  return db.prepare("SELECT id, parent_id AS parentId, kind, label_key AS label FROM categories ORDER BY sort, id")
    .all() as unknown as CategoryInfo[];
}

/** The characters; `scoped`: only those of the server picked at the top (the pickers). */
export function listCharacters(db: Database, scoped = false): CharacterRow[] {
  return db.prepare(
    `SELECT key, name, surname, class, faction, last_seen AS lastSeen FROM characters
     ${scoped ? "WHERE in_scope(key) AND name <> key" : ""} ORDER BY name COLLATE NOCASE`,
  ).all() as unknown as CharacterRow[];
}

function readRules(db: Database): CategoryRule[] {
  return (db.prepare("SELECT id, field, value, category_id AS categoryId FROM category_rules ORDER BY id").all() as unknown as CategoryRule[]);
}

/** Builds every transaction again. Returns how many there are. */
export function rebuildTransactions(db: Database, now: () => number = Date.now): number {
  ensureCategories(db);
  const events: AccountingEvent[] = (db.prepare(
    "SELECT id, kind, character_key AS characterKey, payload FROM events WHERE kind IN ('ledger', 'money')",
  ).all() as Array<{ id: string; kind: string; characterKey: string | null; payload: string }>).map((row) => ({
    id: row.id,
    kind: row.kind,
    characterKey: row.characterKey,
    payload: JSON.parse(row.payload) as LuaTable,
  }));

  const days = new Map<string, FinanceDay>();
  for (const row of db.prepare("SELECT character_key AS c, day, kind, amount FROM finance_days").all() as Array<{ c: string; day: number; kind: string; amount: number }>) {
    const key = `${row.c}|${row.day}`;
    let day = days.get(key);
    if (!day) {
      day = { characterKey: row.c, day: row.day, kinds: {} };
      days.set(key, day);
    }
    day.kinds[row.kind] = row.amount;
  }

  // A name that two items share says nothing: it is left out.
  const idByName = new Map<string, number>();
  for (const row of db.prepare("SELECT name, MIN(item_id) AS id FROM item_names GROUP BY name HAVING COUNT(*) = 1").all() as Array<{ name: string; id: number }>) {
    idByName.set(row.name, row.id);
  }
  const characters = new Map<string, string>();
  for (const c of listCharacters(db)) characters.set(c.key, c.name);

  const overrides = new Map<string, string>();
  for (const row of db.prepare("SELECT id, category_id AS c FROM transaction_overrides").all() as Array<{ id: string; c: string }>) {
    overrides.set(row.id, row.c);
  }
  const txs = applyClassification(buildTransactions({ events, financeDays: [...days.values()], idByName, characters }),
    readRules(db), overrides);

  const at = now();
  return transaction(db, () => {
    db.exec("DELETE FROM transactions");
    const knownChar = db.prepare("INSERT OR IGNORE INTO characters (key, name) VALUES (?, ?)");
    const insert = db.prepare(
      `INSERT INTO transactions (id, occurred_at, time_precision, character_key, market_key, faction, type, category_id,
         item_id, item_variant, item_name, quantity, unit_value, total_value, origin, destination, counterparty, source,
         confidence, status, dedupe_key, raw_ref, rule_id, manual_override, created_at)
       VALUES (?, ?, ?, ?, NULL, NULL, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    for (const tx of txs) {
      if (tx.characterKey) knownChar.run(tx.characterKey, tx.characterKey);
      insert.run(tx.id, tx.occurredAt, tx.timePrecision, tx.characterKey, tx.type, tx.categoryId, tx.itemId, tx.itemName,
        tx.quantity, tx.unitValue, tx.totalValue, tx.origin, tx.destination, tx.counterparty, tx.source, tx.confidence,
        tx.status, tx.dedupeKey, tx.rawRef, tx.ruleId, tx.ruleId === "manual" ? 1 : 0, at);
    }
    return txs.length;
  });
}

// ---------------------------------------------------------------- queries

interface Where {
  sql: string;
  params: Array<string | number | null>;
}

function periodWhere(q: PeriodQuery, alias = ""): Where {
  // Only the server picked at the top (scope.ts).
  const parts: string[] = [`in_scope(${alias}character_key)`];
  const params: Array<string | number | null> = [];
  if (q.from !== null) {
    parts.push(`${alias}occurred_at >= ?`);
    params.push(q.from);
  }
  if (q.to !== null) {
    parts.push(`${alias}occurred_at < ?`);
    params.push(q.to);
  }
  if (q.character) {
    parts.push(`${alias}character_key = ?`);
    params.push(q.character);
  }
  return { sql: parts.join(" AND "), params };
}

function filterWhere(f: TxFilter): Where {
  const w = periodWhere(f, "t.");
  const parts = [w.sql];
  const params = [...w.params];
  if (f.category) {
    parts.push("(t.category_id = ? OR t.category_id LIKE ?)");
    params.push(f.category, `${f.category}.%`);
  }
  if (f.type === "profit") parts.push("t.type IN ('income', 'expense')");
  else if (f.type === "transfer") parts.push("t.type IN ('transfer_in', 'transfer_out')");
  else if (f.type) {
    parts.push("t.type = ?");
    params.push(f.type);
  }
  if (f.itemId !== null) {
    parts.push("t.item_id = ?");
    params.push(f.itemId);
  }
  const search = f.search.trim().toLowerCase();
  if (search) {
    parts.push("(LOWER(COALESCE(t.item_name, '')) LIKE ? OR LOWER(COALESCE(t.counterparty, '')) LIKE ? OR t.category_id LIKE ?)");
    const like = `%${search.replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
    params.push(like, like, like);
  }
  return { sql: parts.join(" AND ").replace(/LIKE \?/g, "LIKE ? ESCAPE '\\'"), params };
}

const ROW_SELECT = `SELECT t.id, t.occurred_at AS occurredAt, t.time_precision AS timePrecision, t.character_key AS characterKey,
  c.name AS characterName, t.type, t.category_id AS categoryId, t.item_id AS itemId, t.item_name AS itemName,
  t.quantity, t.unit_value AS unitValue, t.total_value AS totalValue, t.origin, t.destination, t.counterparty,
  t.source, t.confidence, t.status, t.rule_id AS ruleId, t.manual_override AS manual
  FROM transactions t LEFT JOIN characters c ON c.key = t.character_key`;

function toRow(raw: Record<string, unknown>): TxRow {
  return { ...(raw as unknown as TxRow), manual: Boolean(raw.manual) };
}

export function listTransactions(db: Database, f: TxFilter): TxPage {
  const w = filterWhere(f);
  const totals = db.prepare(
    `SELECT COUNT(*) AS n,
       COALESCE(SUM(CASE WHEN t.type = 'income' THEN t.total_value END), 0) AS income,
       COALESCE(SUM(CASE WHEN t.type = 'expense' THEN t.total_value END), 0) AS expense,
       COALESCE(SUM(CASE WHEN t.type IN ('transfer_in', 'transfer_out') THEN t.total_value END), 0) AS transfers,
       COALESCE(SUM(t.total_value IS NULL), 0) AS unknown
     FROM transactions t WHERE ${w.sql}`,
  ).get(...w.params) as { n: number; income: number; expense: number; transfers: number; unknown: number };
  const total = totals.n;
  const limit = Math.max(1, Math.min(1000, Math.floor(f.limit) || 100));
  const offset = Math.max(0, Math.floor(f.offset) || 0);
  const rows = db.prepare(`${ROW_SELECT} WHERE ${w.sql} ORDER BY t.occurred_at DESC, t.id LIMIT ? OFFSET ?`)
    .all(...w.params, limit, offset) as Array<Record<string, unknown>>;
  return {
    rows: rows.map(toRow),
    total,
    sums: { income: totals.income, expense: totals.expense, transfers: totals.transfers, unknown: totals.unknown },
  };
}

function amount(db: Database, w: Where, typeSql: string): Amount {
  const row = db.prepare(
    `SELECT COUNT(*) AS count, COALESCE(SUM(total_value), 0) AS total, COALESCE(SUM(total_value IS NULL), 0) AS unknown
     FROM transactions WHERE ${w.sql} AND ${typeSql}`,
  ).get(...w.params) as unknown as Amount;
  return { total: row.total, count: row.count, unknown: row.unknown };
}

const INCOME = "COALESCE(SUM(CASE WHEN type = 'income' THEN total_value END), 0)";
const EXPENSE = "COALESCE(SUM(CASE WHEN type = 'expense' THEN total_value END), 0)";

export function financeSummary(db: Database, q: PeriodQuery): FinanceSummary {
  const w = periodWhere(q);
  const income = amount(db, w, "type = 'income'");
  const expense = amount(db, w, "type = 'expense'");
  const transfers = amount(db, w, "type IN ('transfer_in', 'transfer_out')");
  const neutral = amount(db, w, "type = 'neutral'");

  const byCategory = (db.prepare(
    `SELECT t.category_id AS categoryId, c.kind, COUNT(*) AS count, COALESCE(SUM(t.total_value), 0) AS total,
       COALESCE(SUM(t.total_value IS NULL), 0) AS unknown
     FROM transactions t JOIN categories c ON c.id = t.category_id
     WHERE ${periodWhere(q, "t.").sql} AND t.type IN ('income', 'expense')
     GROUP BY t.category_id ORDER BY total DESC`,
  ).all(...w.params) as Array<{ categoryId: string; kind: CategoryInfo["kind"]; count: number; total: number; unknown: number }>)
    .map((r) => ({ categoryId: r.categoryId, kind: r.kind, amount: { total: r.total, count: r.count, unknown: r.unknown } }));

  const byCharacter = db.prepare(
    `SELECT t.character_key AS characterKey, COALESCE(c.name, t.character_key) AS name, ${INCOME} AS income, ${EXPENSE} AS expense
     FROM transactions t LEFT JOIN characters c ON c.key = t.character_key
     WHERE ${periodWhere(q, "t.").sql} AND t.character_key IS NOT NULL AND t.type IN ('income', 'expense')
     GROUP BY t.character_key ORDER BY (income - expense) DESC`,
  ).all(...w.params) as Array<{ characterKey: string; name: string; income: number; expense: number }>;

  const topItems = db.prepare(
    `SELECT MAX(item_id) AS itemId, item_name AS itemName, ${INCOME} AS income, ${EXPENSE} AS expense
     FROM transactions WHERE ${w.sql} AND item_name IS NOT NULL AND type IN ('income', 'expense')
     GROUP BY item_name ORDER BY (income - expense) DESC LIMIT 10`,
  ).all(...w.params) as Array<{ itemId: number | null; itemName: string; income: number; expense: number }>;

  const range = db.prepare(`SELECT MIN(occurred_at) AS first, MAX(occurred_at) AS last FROM transactions WHERE ${periodWhere({ ...q, from: null, to: null }).sql}`)
    .get(...periodWhere({ ...q, from: null, to: null }).params) as { first: number | null; last: number | null };
  const from = q.from ?? range.first ?? 0;
  const to = q.to ?? (range.last !== null ? range.last + 1 : from + DAY);
  const unit: "day" | "month" = to - from <= 92 * DAY ? "day" : "month";
  const bucket = unit === "day"
    ? `(occurred_at / ${DAY}) * ${DAY}`
    : "CAST(strftime('%s', strftime('%Y-%m-01', occurred_at, 'unixepoch')) AS INTEGER)";
  const points = db.prepare(
    `SELECT ${bucket} AS start, ${INCOME} AS income, ${EXPENSE} AS expense FROM transactions
     WHERE ${w.sql} AND occurred_at IS NOT NULL AND type IN ('income', 'expense') GROUP BY start ORDER BY start`,
  ).all(...w.params) as Array<{ start: number; income: number; expense: number }>;
  // Every day (or month) of the period, the quiet ones too: the chart shows time as it went.
  const byStart = new Map(points.map((p) => [p.start, p]));
  const filled: Array<{ start: number; income: number; expense: number }> = [];
  if (unit === "day") {
    for (let day = Math.floor(from / DAY) * DAY; day < to && filled.length < 400; day += DAY) {
      filled.push(byStart.get(day) ?? { start: day, income: 0, expense: 0 });
    }
  } else {
    const first = new Date(from * 1000);
    for (let m = Date.UTC(first.getUTCFullYear(), first.getUTCMonth(), 1); m / 1000 < to && filled.length < 400;) {
      const start = m / 1000;
      filled.push(byStart.get(start) ?? { start, income: 0, expense: 0 });
      const d = new Date(m);
      m = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1);
    }
  }

  return {
    income,
    expense,
    profit: income.total - expense.total,
    transfers,
    neutral,
    byCategory,
    byCharacter: byCharacter.map((c) => ({ ...c, profit: c.income - c.expense })),
    topItems: topItems.map((i) => ({ ...i, profit: i.income - i.expense })),
    series: { unit, points: filled.length > 0 ? filled : points },
    first: range.first,
    last: range.last,
  };
}

export function financeReport(db: Database, q: ReportQuery): ReportRow[] {
  const w = periodWhere(q, "t.");
  const group: Record<ReportQuery["groupBy"], { key: string; label: string; join?: string }> = {
    item: { key: "COALESCE('i:' || t.item_id, 'n:' || t.item_name)", label: "MAX(t.item_name)" },
    category: { key: "t.category_id", label: "t.category_id" },
    character: { key: "t.character_key", label: "COALESCE(MAX(c.name), t.character_key)", join: "LEFT JOIN characters c ON c.key = t.character_key" },
    day: { key: `CAST((t.occurred_at / ${DAY}) * ${DAY} AS TEXT)`, label: `strftime('%Y-%m-%d', (t.occurred_at / ${DAY}) * ${DAY}, 'unixepoch')` },
    month: { key: "strftime('%Y-%m', t.occurred_at, 'unixepoch')", label: "strftime('%Y-%m', t.occurred_at, 'unixepoch')" },
  };
  const g = group[q.groupBy] ?? group.item;
  const rows = db.prepare(
    `SELECT ${g.key} AS key, ${g.label} AS label,
       COALESCE(SUM(CASE WHEN t.type = 'income' THEN t.total_value END), 0) AS income,
       COALESCE(SUM(CASE WHEN t.type = 'expense' THEN t.total_value END), 0) AS expense,
       COUNT(*) AS count, COALESCE(SUM(t.total_value IS NULL), 0) AS unknown,
       COALESCE(SUM(CASE WHEN t.type = 'income' AND t.category_id IN ('inc.ah', 'inc.players') THEN t.quantity END), 0) AS quantitySold,
       COALESCE(SUM(CASE WHEN t.type = 'expense' AND t.category_id IN ('exp.ah', 'exp.players', 'exp.npc.items') THEN t.quantity END), 0) AS quantityBought
     FROM transactions t ${g.join ?? ""}
     WHERE ${w.sql} AND t.type IN ('income', 'expense') AND ${g.key} IS NOT NULL
     GROUP BY ${g.key}`,
  ).all(...w.params) as Array<Omit<ReportRow, "profit">>;
  const out = rows.map((r) => ({ ...r, key: String(r.key), label: String(r.label ?? r.key), profit: r.income - r.expense }));
  if (q.groupBy === "day" || q.groupBy === "month") out.sort((a, b) => b.key.localeCompare(a.key));
  else out.sort((a, b) => b.profit - a.profit);
  return out;
}

// ---------------------------------------------------------------- rules and manual changes

export function setTransactionCategory(db: Database, id: string, categoryId: string | null, now: () => number = Date.now): boolean {
  if (typeof id !== "string" || id.length > 200) return false;
  if (categoryId === null) {
    db.prepare("DELETE FROM transaction_overrides WHERE id = ?").run(id);
  } else {
    if (!CATEGORIES.some((c) => c.id === categoryId)) return false;
    db.prepare(
      "INSERT INTO transaction_overrides (id, category_id, updated_at) VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET category_id = excluded.category_id, updated_at = excluded.updated_at",
    ).run(id, categoryId, now());
  }
  rebuildTransactions(db, now);
  return true;
}

export function listRules(db: Database): CategoryRuleRow[] {
  return db.prepare("SELECT id, field, value, category_id AS categoryId, created_at AS createdAt FROM category_rules ORDER BY id")
    .all() as unknown as CategoryRuleRow[];
}

const RULE_FIELDS = new Set(["item_name", "item_id", "counterparty", "category"]);

export function addRule(db: Database, rule: Omit<CategoryRuleRow, "id" | "createdAt">, now: () => number = Date.now): CategoryRuleRow[] {
  const value = typeof rule.value === "string" ? rule.value.trim() : "";
  if (!RULE_FIELDS.has(rule.field) || value === "" || value.length > 200 || !CATEGORIES.some((c) => c.id === rule.categoryId)) {
    throw new Error("invalid rule");
  }
  db.prepare("INSERT INTO category_rules (field, value, category_id, created_at) VALUES (?, ?, ?, ?)")
    .run(rule.field, value, rule.categoryId, now());
  rebuildTransactions(db, now);
  return listRules(db);
}

export function deleteRule(db: Database, id: number, now: () => number = Date.now): CategoryRuleRow[] {
  db.prepare("DELETE FROM category_rules WHERE id = ?").run(Number(id));
  rebuildTransactions(db, now);
  return listRules(db);
}

// ---------------------------------------------------------------- CSV

function csvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  const text = String(value);
  // A cell that starts like a formula is quoted with a ' so a spreadsheet never runs it.
  const safe = /^[=+\-@\t\r]/.test(text) && typeof value === "string" ? `'${text}` : text;
  return /[",\n\r;]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
}

export function toCsv(header: string[], rows: unknown[][]): string {
  // The BOM tells Excel the file is UTF-8 (accents and other alphabets).
  return `\uFEFF${[header, ...rows].map((r) => r.map(csvCell).join(",")).join("\r\n")}\r\n`;
}

const gold = (copper: number | null): string => (copper === null ? "" : (copper / 10_000).toFixed(4));

export function transactionsCsv(db: Database, f: TxFilter): string {
  const w = filterWhere(f);
  const rows = (db.prepare(`${ROW_SELECT} WHERE ${w.sql} ORDER BY t.occurred_at, t.id`).all(...w.params) as Array<Record<string, unknown>>).map(toRow);
  return toCsv(
    ["date_utc", "character", "type", "category", "item_id", "item", "quantity", "unit_copper", "total_copper", "total_gold",
      "total_text", "origin", "destination", "other_player", "source", "confidence", "status", "time_precision", "id"],
    rows.map((r) => [
      r.occurredAt === null ? "" : new Date(r.occurredAt * 1000).toISOString(), r.characterName ?? r.characterKey, r.type,
      r.categoryId, r.itemId, r.itemName, r.quantity, r.unitValue, r.totalValue, gold(r.totalValue), formatMoney(r.totalValue, ""),
      r.origin, r.destination, r.counterparty, r.source, r.confidence, r.status, r.timePrecision, r.id,
    ]),
  );
}

export function reportCsv(db: Database, q: ReportQuery): string {
  return toCsv(
    [q.groupBy, "income_copper", "expense_copper", "profit_copper", "profit_gold", "transactions", "unknown_values", "sold", "bought"],
    financeReport(db, q).map((r) => [r.label, r.income, r.expense, r.profit, gold(r.profit), r.count, r.unknown, r.quantitySold, r.quantityBought]),
  );
}
