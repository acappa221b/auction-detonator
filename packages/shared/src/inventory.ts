/**
 * What every character owns, as the addon last saw it (Data/Inventory.lua, Activity.SaveOwned,
 * Mailbox.Save). Each part has its own date: an alt's bank is only as new as the last time you
 * opened it with that alt. Pure code.
 *
 * owner: a character key, "account" (the account bank) or "guild:<name>".
 * source: bags, bank, account, guild, auctions, mail (the letters' items, not COD ones).
 * bound: how many of each item are bound (soulbound): they cannot be sold, so they have no value.
 */
import { asList, asTable, type LuaTable, type LuaValue } from "./savedvariables";

export type InventorySource = "bags" | "bank" | "account" | "guild" | "auctions" | "mail";

export interface InventoryPart {
  owner: string;
  source: InventorySource;
  /** Unix seconds when the addon read it, or null when it does not say. */
  at: number | null;
  /** itemID -> count. */
  items: Map<number, number>;
  /** itemID -> how many of them are bound (addon 0.9.4 and newer). */
  bound?: Map<number, number>;
}

export interface OwnedAuction {
  owner: string;
  auctionId: number | null;
  itemId: number | null;
  itemName: string | null;
  quantity: number;
  /** Price of one, copper. */
  unitPrice: number | null;
  /** Unix seconds when it ends (estimated from the time left). */
  endsAt: number | null;
  savedAt: number | null;
}

export interface MailSummary {
  owner: string;
  at: number | null;
  letters: number;
  gold: number;
  /** When the first letter expires. */
  soonest: number | null;
}

export interface InventoryData {
  parts: InventoryPart[];
  auctions: OwnedAuction[];
  mail: MailSummary[];
}

function num(v: LuaValue | undefined): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function counts(value: LuaValue | undefined, into = new Map<number, number>()): Map<number, number> {
  for (const [id, count] of Object.entries(asTable(value) ?? {})) {
    const itemId = Number(id);
    const n = num(count);
    if (Number.isInteger(itemId) && itemId > 0 && n !== null && n > 0) into.set(itemId, (into.get(itemId) ?? 0) + Math.floor(n));
  }
  return into;
}

export function readInventory(globals: Record<string, LuaValue>): InventoryData {
  const account = asTable(globals.AUCTIONDETONATOR_ACCOUNT) ?? {};
  const parts: InventoryPart[] = [];
  const auctions: OwnedAuction[] = [];
  const mail: MailSummary[] = [];

  for (const [key, value] of Object.entries(asTable(account.chars) ?? {})) {
    const record = asTable(value);
    if (!record) continue;
    const inv = asTable(record.inventory);
    if (inv) {
      parts.push({ owner: key, source: "bags", at: num(inv.bagsAt), items: counts(inv.bags), bound: counts(inv.bagsBound) });
      parts.push({ owner: key, source: "bank", at: num(inv.bankAt), items: counts(inv.bank), bound: counts(inv.bankBound) });
    }
    const owned = asTable(record.owned);
    if (owned) {
      const savedAt = num(owned.saved);
      const items = new Map<number, number>();
      for (const raw of asList(owned.auctions)) {
        const a = asTable(raw) as LuaTable | undefined;
        if (!a || a.ended === true) continue;
        const itemId = num(a.itemID);
        const quantity = Math.max(1, Math.floor(num(a.qty) ?? 1));
        auctions.push({
          owner: key,
          auctionId: num(a.id),
          itemId: itemId === null ? null : Math.floor(itemId),
          itemName: typeof a.item === "string" ? a.item : null,
          quantity,
          unitPrice: num(a.price),
          endsAt: num(a.ends),
          savedAt,
        });
        if (itemId !== null) items.set(Math.floor(itemId), (items.get(Math.floor(itemId)) ?? 0) + quantity);
      }
      parts.push({ owner: key, source: "auctions", at: savedAt, items });
    }
    const m = asTable(record.mail);
    if (m) {
      mail.push({ owner: key, at: num(m.at), letters: Math.max(0, Math.floor(num(m.count) ?? 0)), gold: Math.max(0, Math.floor(num(m.gold) ?? 0)), soonest: num(m.soonest) });
      if (asTable(m.items)) parts.push({ owner: key, source: "mail", at: num(m.at), items: counts(m.items) });
    }
  }

  const bank = asTable(account.accountBank);
  if (bank && asTable(bank.items)) parts.push({ owner: "account", source: "account", at: num(bank.at), items: counts(bank.items), bound: counts(bank.bound) });
  for (const [name, value] of Object.entries(asTable(account.guilds) ?? {})) {
    const guild = asTable(value);
    if (!guild) continue;
    const items = new Map<number, number>();
    for (const tab of Object.values(asTable(guild.tabs) ?? {})) counts(tab, items);
    parts.push({ owner: `guild:${name}`, source: "guild", at: num(guild.at), items });
  }
  return { parts, auctions, mail };
}
