/**
 * What the project costs the team each month, for everyone to see (the site and the Companion).
 * - cloud: what Google Cloud (Firebase) has cost this month so far. Google's budget sends it to the
 *   function projectCosts several times a day (backend/functions/src/costs.ts).
 * - fixed: the other bills the team pays (store accounts, build service...), typed by an admin in the
 *   site's #admin panel. A yearly bill counts as a twelfth each month.
 * The server keeps it in Firestore public/costs (field "json"), which anyone may read: no account,
 * no e-mail, no personal data in it.
 */
export type CostPeriod = "month" | "year";

export interface CostItem {
  name: string;
  amount: number;
  per: CostPeriod;
}

export interface ProjectCosts {
  v: 1;
  /** ISO 4217 code of every amount ("USD", "BRL"): the currency Google Cloud bills in. */
  currency: string;
  /** "2026-10": the month of the cloud amount. */
  month: string;
  /** Google Cloud this month so far, or null before Google's first message. */
  cloud: number | null;
  /** When Google last sent the cloud amount (Unix ms). */
  cloudAt: number | null;
  fixed: CostItem[];
  /** The fixed bills as one month (yearly ones divided by 12). */
  fixedMonthly: number;
  /** cloud + fixedMonthly. */
  totalMonthly: number;
  updatedAt: number;
}

/** Firestore document (collection/id) of the public costs. */
export const PUBLIC_COSTS = { collection: "public", id: "costs" } as const;
export const MAX_COST_ITEMS = 20;
const MAX_AMOUNT = 1_000_000;

const cents = (n: number): number => Math.round(n * 100) / 100;

export function monthlyOf(item: CostItem): number {
  return cents(item.per === "year" ? item.amount / 12 : item.amount);
}

export function cleanCurrency(value: unknown): string | null {
  return typeof value === "string" && /^[A-Z]{3}$/.test(value) ? value : null;
}

/** "2026-10" of a date (UTC). */
export function monthOf(ms: number): string {
  return new Date(ms).toISOString().slice(0, 7);
}

/** The fixed bills an admin typed, checked: a short name, an amount, month or year. Null if any is wrong. */
export function cleanCostItems(input: unknown): CostItem[] | null {
  if (!Array.isArray(input) || input.length > MAX_COST_ITEMS) return null;
  const items: CostItem[] = [];
  for (const raw of input) {
    if (!raw || typeof raw !== "object") return null;
    const { name, amount, per } = raw as Record<string, unknown>;
    if (typeof name !== "string") return null;
    // Printable text only: no control characters, no tags.
    const clean = [...name].filter((ch) => ch.charCodeAt(0) >= 32 && ch !== "<" && ch !== ">").join("").replace(/\s+/g, " ").trim().slice(0, 60);
    if (!clean) return null;
    if (typeof amount !== "number" || !Number.isFinite(amount) || amount < 0 || amount > MAX_AMOUNT) return null;
    if (per !== "month" && per !== "year") return null;
    items.push({ name: clean, amount: cents(amount), per });
  }
  return items;
}

export interface CloudCost {
  amount: number;
  month: string;
  at: number;
  currency: string;
}

/** The public costs from what the server keeps. */
export function buildCosts(input: { currency: string | null; cloud: CloudCost | null; items: CostItem[] }, now: number): ProjectCosts {
  const fixedMonthly = cents(input.items.reduce((sum, item) => sum + monthlyOf(item), 0));
  const cloud = input.cloud ? cents(input.cloud.amount) : null;
  return {
    v: 1,
    currency: input.cloud?.currency ?? input.currency ?? "USD",
    month: input.cloud?.month ?? monthOf(now),
    cloud,
    cloudAt: input.cloud?.at ?? null,
    fixed: input.items,
    fixedMonthly,
    totalMonthly: cents((cloud ?? 0) + fixedMonthly),
    updatedAt: now,
  };
}

/** Reads the public costs (the "json" field), or null when it is missing or wrong. */
export function parseCosts(json: unknown): ProjectCosts | null {
  if (typeof json !== "string" || json.length > 20_000) return null;
  try {
    const data = JSON.parse(json) as Partial<ProjectCosts>;
    if (data.v !== 1 || !cleanCurrency(data.currency) || typeof data.month !== "string") return null;
    const items = cleanCostItems(data.fixed);
    if (!items || typeof data.totalMonthly !== "number" || typeof data.fixedMonthly !== "number") return null;
    return {
      v: 1, currency: data.currency!, month: data.month, cloud: typeof data.cloud === "number" ? data.cloud : null,
      cloudAt: typeof data.cloudAt === "number" ? data.cloudAt : null, fixed: items, fixedMonthly: data.fixedMonthly,
      totalMonthly: data.totalMonthly, updatedAt: typeof data.updatedAt === "number" ? data.updatedAt : 0,
    };
  } catch {
    return null;
  }
}

/** The Firestore REST address of the public costs (no sign-in needed). */
export function publicCostsUrl(projectId: string, databaseId: string): string {
  return `https://firestore.googleapis.com/v1/projects/${projectId}/databases/${encodeURIComponent(databaseId)}/documents/${PUBLIC_COSTS.collection}/${PUBLIC_COSTS.id}`;
}

/** The costs out of a Firestore REST answer ({ fields: { json: { stringValue } } }). */
export function costsFromDocument(doc: unknown): ProjectCosts | null {
  const fields = (doc as { fields?: { json?: { stringValue?: unknown } } } | null)?.fields;
  return parseCosts(fields?.json?.stringValue);
}
