/**
 * The sentences of the Goblin Manager screen, built from what the main process sends: why a row of
 * Today is worth doing (its reason and numbers) and what happened in an event of the Summary.
 * Pure functions of the text function: tests run them in every language.
 */
import type { GoblinSummaryEvent, TodayRow } from "@apedo/shared";

/** The text function (translate with the language already chosen). */
export type T = (key: string, vars?: Record<string, string | number>) => string;

/** Money as words for a sentence ("37g 50s", "1s 50c"); zero parts are left out. */
export function goldText(copper: string | number | undefined, locale: string): string {
  const c = Math.round(Math.abs(Number(copper) || 0));
  const g = Math.floor(c / 10_000);
  const s = Math.floor((c % 10_000) / 100);
  const k = c % 100;
  const parts: string[] = [];
  if (g > 0) parts.push(`${g.toLocaleString(locale)}g`);
  if (s > 0) parts.push(`${s}s`);
  if (k > 0 && g === 0) parts.push(`${k}c`);
  return parts.length ? parts.join(" ") : "0c";
}

/** A count in a sentence: the key's ".one" text for exactly 1 ("1 item"), else the key with {count}. */
export function plural(t: T, key: string, count: number, locale: string): string {
  return count === 1 ? t(`${key}.one`) : t(key, { count: count.toLocaleString(locale) });
}

/** The item of a row or an event: its name when the main process found one ("#id" is no name). */
export const nameOf = (itemId: number | null, vars: Record<string, string | number>): string | null =>
  typeof vars.item === "string" && vars.item !== `#${itemId}` ? vars.item : null;

/** Why a row of Today is worth doing, in the user's language, from its reason and its numbers. */
export function todayReason(row: TodayRow, t: T, locale: string): string {
  const v = row.vars;
  const money = (k: string): string => goldText(v[k], locale);
  const num = (k: string): string => Number(v[k]).toLocaleString(locale, { maximumFractionDigits: 1 });
  const has = (k: string): boolean => v[k] !== undefined && v[k] !== null && v[k] !== "";
  const sells = has("soldPerDay") && Number(v.soldPerDay) > 0 ? ` ${t("gm.why.sells", { count: num("soldPerDay") })}` : "";
  const at = has("character") && ["bags", "bank", "mail"].includes(String(v.where)) ? ` ${t(`gm.why.at.${String(v.where)}`, { character: String(v.character) })}` : "";
  switch (row.reason) {
    case "undercutLive":
      return t("gm.why.undercutLive", { price: money("price"), mine: money("mine") });
    case "sellNow":
      return t("gm.why.sellNow", { price: money("price"), normal: money("normal") }) + at;
    case "lowSupply":
      return (has("normalQuantity")
        ? t("gm.why.lowSupply", { quantity: num("quantity"), normalQuantity: num("normalQuantity") })
        : t("gm.why.lowSupply.short", { quantity: num("quantity") })) + at;
    case "dealFlip":
      return t("gm.why.dealFlip", { price: money("price"), normal: money("normal") }) + sells;
    case "dealNpc":
      return t("gm.why.dealNpc", { price: money("price"), profit: goldText(row.gold, locale) }) + sells;
    case "dealDe":
      return t("gm.why.dealDe", { price: money("price"), profit: goldText(row.gold, locale) }) + sells;
    case "cheapMats":
    case "recipeProfit":
      return t(`gm.why.${row.reason}`, { name: String(v.name ?? ""), profit: money("profit"), character: String(v.character ?? "?") });
    default:
      return t(`gm.a.${row.reason}`);
  }
}

/** What happened in one event of the Summary, in the user's language. */
export function eventText(e: GoblinSummaryEvent, t: T, locale: string): string {
  const n = (x: number): string => x.toLocaleString(locale);
  switch (e.kind) {
    case "sold": {
      if (e.quantity === null) return t("gm.ev.sold.one");
      const stacks = e.stacks ?? 1;
      if (stacks <= 1) return e.quantity === 1 ? t("gm.ev.sold.single") : t("gm.ev.sold", { quantity: n(e.quantity) });
      if (e.quantity % stacks === 0) return t("gm.ev.sold.stacks", { stacks: n(stacks), each: n(e.quantity / stacks) });
      return t("gm.ev.sold.mails", { quantity: n(e.quantity), stacks: n(stacks) });
    }
    case "expired": {
      if (e.quantity === null) return t("gm.ev.expired.plain");
      const stacks = e.stacks ?? 1;
      return stacks > 1 ? t("gm.ev.expired.many", { stacks: n(stacks), quantity: n(e.quantity) }) : t("gm.ev.expired", { quantity: n(e.quantity) });
    }
    case "undercut":
      return e.vars.price !== undefined && e.vars.mine !== undefined
        ? t("gm.ev.undercut", { price: goldText(e.vars.price, locale), mine: goldText(e.vars.mine, locale) })
        : t("gm.ev.undercut.plain");
    case "mail": {
      const days = e.vars.days;
      if (days === undefined) return t("gm.ev.mail.plain");
      return Number(days) === 1 ? t("gm.ev.mail.one") : t("gm.ev.mail", { days: n(Number(days)) });
    }
  }
}
