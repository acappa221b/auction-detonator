/**
 * What the Auction Detonator addon writes in its SavedVariables (see AuctionDetonator.toc).
 * Phase 1 only reads a summary, to check the file and show it in Diagnostics. The full mapping
 * to transactions comes in Phase 2 (docs/COMPANION-FASE0.md, section 3).
 */
import { asList, asTable, type LuaValue } from "./savedvariables";

/** The account-wide file: WTF\Account\<ACCOUNT>\SavedVariables\AuctionDetonator.lua */
export const ADDON_FILE = "AuctionDetonator.lua";

export const ADDON_GLOBALS = [
  "AUCTIONDETONATOR_DB",
  "AUCTIONDETONATOR_ACCOUNT",
  "AUCTIONDETONATOR_LISTS",
  "AUCTIONDETONATOR_CONFIG",
] as const;

export interface AddonSummary {
  /** Globals found in the file. */
  globals: string[];
  markets: Array<{ key: string; items: number }>;
  characters: Array<{ key: string; name: string; class: string | null; ledgerEntries: number; lastSeen: number | null }>;
  activityEntries: number;
  disenchantEntries: number;
  /** Globals the addon writes that are missing (an old version, or not written yet). */
  missing: string[];
}

function count(value: LuaValue | undefined): number {
  const table = asTable(value);
  return table ? Object.keys(table).length : 0;
}

function num(value: LuaValue | undefined): number | null {
  return typeof value === "number" ? value : null;
}

function str(value: LuaValue | undefined): string | null {
  return typeof value === "string" ? value : null;
}

export function summarizeAddon(globals: Record<string, LuaValue>): AddonSummary {
  const db = asTable(globals.AUCTIONDETONATOR_DB);
  const account = asTable(globals.AUCTIONDETONATOR_ACCOUNT);
  const markets = Object.entries(asTable(db?.markets) ?? {}).map(([key, market]) => ({
    key,
    items: count(asTable(market)?.items),
  }));
  const characters = Object.entries(asTable(account?.chars) ?? {}).map(([key, value]) => {
    const record = asTable(value) ?? {};
    return {
      key,
      name: str(record.name) ?? key,
      class: str(record.class),
      ledgerEntries: asList(asTable(record.ledger)?.entries).length,
      lastSeen: num(record.lastSeen),
    };
  });
  return {
    globals: Object.keys(globals).sort(),
    markets,
    characters,
    activityEntries: asList(asTable(account?.activity)?.entries).length,
    disenchantEntries: asList(asTable(account?.disenchant)?.entries).length,
    missing: ADDON_GLOBALS.filter((name) => !(name in globals)),
  };
}
