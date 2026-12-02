/**
 * The days and lists of a price record of the addon (AUCTIONDETONATOR_DB.markets.*.items.*).
 *
 * Up to addon v0.21.24 they were tables: `d = { [day] = { low, high, quantity, sum, scans } }`,
 * `h = { time, price, quantity, ... }`. Since v0.21.25 the addon saves them as short text
 * (AuctionDetonator/Data/Pack.lua), one line per field, so its file stays small:
 *
 *   days   "20768:100,120,5,220,2;20769:..."     the days in order; an empty place is "no number"
 *   lists  "time,price,quantity,time,price,quantity"
 *
 * These readers take both forms: a file of an older addon, or of a newer one.
 */
import { asList, asTable, type LuaValue } from "./savedvariables";

function numberOf(text: string): number | null {
  if (text === "") return null;
  const value = Number(text);
  return Number.isFinite(value) ? value : null;
}

/** A list field of a record ("h", "o", "e"): its values in order. */
export function packedList(value: LuaValue | undefined): LuaValue[] {
  if (typeof value !== "string") return asList(value);
  if (value === "") return [];
  return value.split(",").map(numberOf);
}

/** A days field of a record ("d", "s"): day -> the values of its row, in order. */
export function packedDays(value: LuaValue | undefined): Record<string, LuaValue[]> {
  const out: Record<string, LuaValue[]> = {};
  if (typeof value === "string") {
    for (const part of value.split(";")) {
      const at = part.indexOf(":");
      if (at <= 0) continue;
      const day = part.slice(0, at);
      if (!/^-?\d+$/.test(day)) continue;
      out[day] = part.slice(at + 1).split(",").map(numberOf);
    }
    return out;
  }
  for (const [day, row] of Object.entries(asTable(value) ?? {})) out[day] = asList(row);
  return out;
}
