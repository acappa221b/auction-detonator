/**
 * The data addon AuctionDetonatorData, written by the Companion into the game's AddOns folder.
 * The Auction Detonator addon reads it at login (Data/Companion.lua): community prices, and the
 * last outbox entry the Companion has read for each WoW account ("ack").
 *
 * Lua limits a function to about 260 000 constants, so the items go in small functions.
 */

import type { LuaValue } from "./savedvariables";

export const DATA_ADDON_FOLDER = "AuctionDetonatorData";
export const DATA_ADDON_FILE = "Data.lua";
export const DATA_ADDON_VERSION = 1;

/** WoW: Forever (the only game of the addon), used when the addon's own TOC cannot be read. */
export const DEFAULT_INTERFACE = "16001";

export interface DataAddonMarket {
  /** When the community snapshot was made. */
  t: number;
  /** itemId -> [price, seen at, quantity, number of senders] */
  items: Record<string, [number, number, number, number]>;
  /**
   * "house": the prices of the market's auction house, read by the server from Blizzard's API (the
   * price is the market price, the last number the listings). The addon then needs no scan of yours
   * for the others, so it does not ask for a /reload after one.
   */
  src?: "house";
}

/**
 * The price of every item of a market, one per hour, for the last `slots` hours (30 days): the
 * history the game shows in its charts. Slot k is the hour that starts at t0 + k * step.
 */
export interface DataAddonHistory {
  t0: number;
  step: number;
  slots: number;
  /** itemId -> the slots as text (encodeSlots). */
  items: Record<string, string>;
}

/**
 * Hourly prices as short text the game reads fast (a Lua string, decoded only for the item on
 * screen): the slots in order, separated by ","; a price in base 36; "*n" (base 36) after it when
 * the next n slots are the same; an empty price = none on sale in that hour.
 *   [0, 0, 100, 100, 100, 0, 105]  ->  "*2,2s*3,,2x"
 * Returns "" when no slot has a price.
 */
export function encodeSlots(values: ArrayLike<number>): string {
  const tokens: string[] = [];
  let any = false;
  for (let i = 0; i < values.length;) {
    const value = values[i] > 0 ? Math.floor(values[i]) : 0;
    let run = 1;
    while (i + run < values.length && (values[i + run] > 0 ? Math.floor(values[i + run]) : 0) === value) run++;
    if (value > 0) any = true;
    tokens.push((value > 0 ? value.toString(36) : "") + (run > 1 ? `*${run.toString(36)}` : ""));
    i += run;
  }
  return any ? tokens.join(",") : "";
}

/** The slots of an encoded text (the game does the same in Data/Companion.lua). */
export function decodeSlots(text: string, slots: number): number[] {
  const out: number[] = [];
  if (text === "") return new Array<number>(slots).fill(0);
  for (const token of text.split(",")) {
    const [value, run] = token.split("*");
    const price = value ? parseInt(value, 36) : 0;
    const count = run ? parseInt(run, 36) : 1;
    for (let i = 0; i < count && out.length < slots; i++) out.push(price);
  }
  while (out.length < slots) out.push(0);
  return out;
}

/** The flips of one market: when they were worked out, and [itemId, units gone a day], best first. */
export interface DataAddonFlips {
  t: number;
  items: Array<[number, number]>;
}

/**
 * The long grid of one market's house (docs/PLANO-GRAFICO-HORARIO.md, phase 6): per item 168 letters,
 * one per UTC hour of the week (weekday 0 = Sunday * 24 + hour), the usual distance from the week's
 * price (packages/shared/src/grid.ts), "." for an empty cell; then 168 base-36 digits, the weeks of
 * each cell. `weeks`: how many weeks the grid joins.
 */
export interface DataAddonGrid {
  t: number;
  weeks: number;
  items: Record<string, string>;
}

export interface DataAddonInput {
  generatedAt: number;
  ack: Record<string, number>;
  /** Keyed by the addon's own market key (without the game). */
  markets: Record<string, DataAddonMarket>;
  /** The hourly price history of a market, keyed like markets. */
  history?: Record<string, DataAddonHistory>;
  /**
   * The Opportunities tab of the addon: per market, the items worth buying at one hour and selling at
   * another, with the units that leave the auction house a day (companion/src/main/flips.ts).
   */
  flips?: Record<string, DataAddonFlips>;
  /** The long grid (13 weeks) of a market's house, keyed like markets. */
  grids?: Record<string, DataAddonGrid>;
  /** Lists made or changed in the Companion: name -> when it changed and [itemId, quantity, target]. */
  lists?: Record<string, { u: number; items: Array<[number, number, number | null]> }>;
  /** Lists deleted in the Companion: name -> when. */
  deletedLists?: Record<string, number>;
  /** The account from the cloud copy, for a PC whose game does not have it yet. */
  restore?: DataAddonRestore[];
  /**
   * Characters removed in the Companion: character key -> when (seconds). The addon forgets them
   * (Data/Companion.lua ApplyForget), unless one was played after that.
   */
  forget?: Record<string, number>;
}

/**
 * One addon file of the cloud copy (backup.ts), for the game of this PC. At login the addon adds
 * what it does not have yet (Data/Companion.lua ApplyRestore) and remembers the file and stamp.
 */
export interface DataAddonRestore {
  /** The cloud copy's file name. */
  file: string;
  /** When that version was saved (seconds): a newer one is read again. */
  stamp: number;
  /** The globals of the addon file (AUCTIONDETONATOR_ACCOUNT, _DB, _LISTS, _CONFIG). */
  data: Record<string, LuaValue>;
}

/** A Lua string literal: only printable ASCII stays as it is. */
export function luaString(text: string): string {
  let out = '"';
  for (const byte of new TextEncoder().encode(text)) {
    if (byte === 0x22) out += '\\"';
    else if (byte === 0x5c) out += "\\\\";
    else if (byte >= 0x20 && byte < 0x7f) out += String.fromCharCode(byte);
    // Always three digits: "\1" followed by the text "5" would read as byte 15.
    else out += `\\${String(byte).padStart(3, "0")}`;
  }
  return `${out}"`;
}

function int(value: number): string | null {
  return Number.isFinite(value) ? String(Math.floor(value)) : null;
}

export function renderDataAddon(input: DataAddonInput, chunkSize = 4000): string {
  const lines: string[] = [
    "-- Auction Detonator Data: written by the Auction Detonator Companion. Do not edit: the app writes it again.",
    `AUCTIONDETONATOR_DATA = { version = ${DATA_ADDON_VERSION}, generatedAt = ${int(input.generatedAt) ?? 0}, ack = {}, markets = {} }`,
    "local D = AUCTIONDETONATOR_DATA",
    "local f",
  ];
  for (const [id, seq] of Object.entries(input.ack).sort()) {
    const value = int(seq);
    if (value !== null) lines.push(`D.ack[${luaString(id)}] = ${value}`);
  }
  if (input.forget && Object.keys(input.forget).length > 0) {
    lines.push("D.forget = {}");
    for (const [key, at] of Object.entries(input.forget).sort()) {
      const value = int(at);
      if (value !== null) lines.push(`D.forget[${luaString(key)}] = ${value}`);
    }
  }
  if (input.lists || input.deletedLists) lines.push("D.lists = {}", "D.deletedLists = {}");
  for (const [name, list] of Object.entries(input.lists ?? {}).sort()) {
    const rows = list.items
      .map(([id, qty, target]) => [int(id), int(qty), target === null ? null : int(target)] as const)
      .filter(([id, qty]) => id !== null && qty !== null)
      .map(([id, qty, target]) => `{${id},${qty}${target !== null ? `,${target}` : ""}}`);
    lines.push(`D.lists[${luaString(name)}] = { u = ${int(list.u) ?? 0}, items = {${rows.join(",")}} }`);
  }
  for (const [name, at] of Object.entries(input.deletedLists ?? {}).sort()) {
    const value = int(at);
    if (value !== null) lines.push(`D.deletedLists[${luaString(name)}] = ${value}`);
  }
  for (const [market, data] of Object.entries(input.markets).sort()) {
    const key = luaString(market);
    lines.push(`D.markets[${key}] = { t = ${int(data.t) ?? 0}, items = {}${data.src === "house" ? ', src = "house"' : ""} }`);
    const rows: string[] = [];
    for (const [itemId, row] of Object.entries(data.items)) {
      const id = Number(itemId);
      const values = row.map(int);
      if (!Number.isInteger(id) || id <= 0 || values.some((v) => v === null)) continue;
      rows.push(`i[${id}]={${values.join(",")}}`);
    }
    for (let start = 0; start < rows.length; start += chunkSize) {
      lines.push("f = function(i)");
      lines.push(...rows.slice(start, start + chunkSize));
      lines.push("end");
      lines.push(`f(D.markets[${key}].items)`);
    }
  }
  const histories = Object.entries(input.history ?? {}).sort();
  if (histories.length > 0) lines.push("D.history = {}");
  for (const [market, history] of histories) {
    const key = luaString(market);
    const t0 = int(history.t0);
    const step = int(history.step);
    const slots = int(history.slots);
    if (t0 === null || step === null || slots === null) continue;
    lines.push(`D.history[${key}] = { t0 = ${t0}, step = ${step}, n = ${slots}, items = {} }`);
    const rows: string[] = [];
    for (const [itemId, text] of Object.entries(history.items)) {
      const id = Number(itemId);
      // Only the alphabet of encodeSlots: nothing else may reach a Lua file.
      if (!Number.isInteger(id) || id <= 0 || text === "" || !/^[0-9a-z,*]+$/.test(text)) continue;
      rows.push(`i[${id}]="${text}"`);
    }
    for (let start = 0; start < rows.length; start += chunkSize) {
      lines.push("f = function(i)");
      lines.push(...rows.slice(start, start + chunkSize));
      lines.push("end");
      lines.push(`f(D.history[${key}].items)`);
    }
  }
  const flips = Object.entries(input.flips ?? {}).sort();
  if (flips.length > 0) lines.push("D.flips = {}");
  for (const [market, data] of flips) {
    const rows = data.items
      .map(([id, perDay]) => [int(id), int(perDay)] as const)
      .filter(([id, perDay]) => id !== null && perDay !== null && Number(id) > 0 && Number(perDay) > 0)
      .map(([id, perDay]) => `{${id},${perDay}}`);
    lines.push(`D.flips[${luaString(market)}] = { t = ${int(data.t) ?? 0}, items = {${rows.join(",")}} }`);
  }
  const grids = Object.entries(input.grids ?? {}).sort();
  if (grids.length > 0) lines.push("D.grid = {}");
  for (const [market, grid] of grids) {
    const key = luaString(market);
    const t = int(grid.t);
    const weeks = int(grid.weeks);
    if (t === null || weeks === null) continue;
    lines.push(`D.grid[${key}] = { t = ${t}, weeks = ${weeks}, items = {} }`);
    const rows: string[] = [];
    for (const [itemId, text] of Object.entries(grid.items)) {
      const id = Number(itemId);
      // Only the alphabet of the grid (shared/grid.ts), 168 + 168 letters: nothing else may reach a Lua file.
      if (!Number.isInteger(id) || id <= 0 || !/^[0-9A-Za-z_.]{168}[0-9a-z]{168}$/.test(text)) continue;
      rows.push(`i[${id}]="${text}"`);
    }
    for (let start = 0; start < rows.length; start += chunkSize) {
      lines.push("f = function(i)");
      lines.push(...rows.slice(start, start + chunkSize));
      lines.push("end");
      lines.push(`f(D.grid[${key}].items)`);
    }
  }
  if (input.restore && input.restore.length > 0) {
    lines.push("D.restore = {}");
    const out = new ChunkWriter(lines, "D.restore");
    input.restore.forEach((restore, index) => {
      const root = `R[${index + 1}]`;
      out.add(`${root}={file=${luaString(restore.file)},stamp=${int(restore.stamp) ?? 0},data={}}`, 4);
      for (const [name, value] of Object.entries(restore.data).sort(([a], [b]) => a.localeCompare(b))) {
        if (!/^[A-Z][A-Z0-9_]*$/.test(name) || value === null) continue;
        emitValue(out, `${root}.data${luaKey(name)}`, value);
      }
    });
    out.close();
  }
  lines.push("");
  return lines.join("\n");
}

// ---------------------------------------------------------------- any data as Lua
// The restore carries the addon's own tables, as they are. Lua limits one function to about
// 260 000 constants, so a big table is filled by statements, a few thousand per function.

/** A key: a whole number as a number key ([2589]: item ids), else a string. */
function luaKey(key: string | number): string {
  const text = String(key);
  return /^-?(0|[1-9][0-9]{0,14})$/.test(text) ? `[${text}]` : `[${luaString(text)}]`;
}

function luaNumber(value: number): string {
  return Number.isFinite(value) ? String(value) : "0";
}

function entriesOf(value: LuaValue[] | Record<string, LuaValue>): Array<[string | number, LuaValue]> {
  return Array.isArray(value) ? value.map((v, i) => [i + 1, v] as [number, LuaValue]) : Object.entries(value);
}

/** How many constants a value brings (keys and leaves), stopping once over `cap`. */
function weight(value: LuaValue, cap = Number.POSITIVE_INFINITY): number {
  if (value === null || typeof value !== "object") return 1;
  let total = 1;
  for (const [, child] of entriesOf(value)) {
    total += 1 + weight(child, cap - total);
    if (total > cap) return total;
  }
  return total;
}

/** A value as one Lua expression. */
export function luaLiteral(value: LuaValue): string {
  if (value === null) return "nil";
  if (typeof value === "boolean") return value ? "true" : "false";
  if (typeof value === "number") return luaNumber(value);
  if (typeof value === "string") return luaString(value);
  if (Array.isArray(value)) return `{${value.map(luaLiteral).join(",")}}`;
  return `{${Object.entries(value).map(([k, v]) => `${luaKey(k)}=${luaLiteral(v)}`).join(",")}}`;
}

/** Statements in small functions: each one gets the root table as R. */
class ChunkWriter {
  private body: string[] = [];
  private used = 0;

  constructor(private readonly lines: string[], private readonly root: string, private readonly budget = 30_000) {}

  add(statement: string, cost: number): void {
    if (this.body.length > 0 && (this.used + cost > this.budget || this.body.length >= 3000)) this.close();
    this.body.push(statement);
    this.used += cost;
  }

  close(): void {
    if (this.body.length === 0) return;
    this.lines.push("f = function(R)", ...this.body, "end", `f(${this.root})`);
    this.body = [];
    this.used = 0;
  }
}

/** A small table goes in one statement; a big one is made empty, then filled key by key. */
const LEAF_WEIGHT = 2000;

function emitValue(out: ChunkWriter, path: string, value: LuaValue): void {
  const pathCost = path.split("[").length + 1;
  if (value === null || typeof value !== "object") {
    out.add(`${path}=${luaLiteral(value)}`, pathCost + 1);
    return;
  }
  const size = weight(value, LEAF_WEIGHT + 1);
  if (size <= LEAF_WEIGHT) {
    out.add(`${path}=${luaLiteral(value)}`, pathCost + size);
    return;
  }
  out.add(`${path}={}`, pathCost);
  for (const [key, child] of entriesOf(value)) {
    if (child !== null) emitValue(out, `${path}${luaKey(key)}`, child);
  }
}


/**
 * The TOC: the same game as the Auction Detonator addon. WoW: Forever's TOC names its game type;
 * TBC's (AuctionDetonatorData_TBC.toc, 28/10/2026) is picked by the game from its name: gameType null.
 */
export function renderDataAddonToc(interfaceLine: string = DEFAULT_INTERFACE, gameType: string | null = "forever"): string {
  const safe = /^[0-9, ]+$/.test(interfaceLine.trim()) ? interfaceLine.trim() : DEFAULT_INTERFACE;
  return [
    `## Interface: ${safe}`,
    "## Title: Auction Detonator Data",
    "## Notes: Community prices for Auction Detonator. Written by the Auction Detonator Companion app.",
    "## Author: Auction Detonator Companion",
    `## Version: ${DATA_ADDON_VERSION}`,
    "## X-License: GPL-3.0",
    ...(gameType ? [`## AllowLoadGameType: ${gameType}`] : []),
    "",
    DATA_ADDON_FILE,
    "",
  ].join("\n");
}

/** Reads the "## Interface:" line of the installed addon's TOC. */
export function interfaceFromToc(toc: string): string | null {
  const match = /^## Interface:\s*([0-9, ]+)\s*$/m.exec(toc);
  return match ? match[1].trim() : null;
}
