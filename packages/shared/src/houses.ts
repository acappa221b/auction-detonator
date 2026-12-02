/**
 * The auction houses of WoW: Forever as Blizzard's Game Data API lists them (10/11/2026): every
 * listing of every house, about once an hour. The server reads them (backend/functions/src/houses.ts),
 * works out a price for each item and keeps the history; the Companion downloads the files.
 * Pure code, shared by the server and the apps.
 *
 * A house is a number of Blizzard's (110 to 125), one per auction house of a region. Which house is
 * which market of the addon is not said by the API: docs/WOW-FOREVER-API.md has what was measured.
 *
 * The files (Cloud Storage, gzip JSON):
 *   houses/<region>/index.json.gz               the houses of a region and how fresh each one is
 *   houses/<region>/<house>/latest.json.gz      the newest price of every item (HouseTable)
 *   houses/<region>/<house>/hours/<day>.json.gz every reading of one UTC day (HouseHours)
 *   houses/<region>/<house>/days/<month>.json.gz one row per item per day of a month (HouseDays)
 */

export const HOUSES_VERSION = 1;

/** China has its own gateway and its own client: not read. */
export const HOUSE_REGIONS = ["us", "eu", "kr", "tw"] as const;
export type HouseRegion = (typeof HOUSE_REGIONS)[number];

export type HouseFaction = "Alliance" | "Horde" | "Neutral";

export const HOUSE_LIMITS = {
  /**
   * The market price of an item reads its cheapest units, in price order: always this share of the
   * units on sale...
   */
  alwaysShare: 0.15,
  /** ...then on to this share, while each next price is at most maxStep times the one before. */
  upToShare: 0.3,
  maxStep: 1.2,
  /** Of the units read, those further than this many standard deviations from their mean are left out. */
  spread: 1.5,
  maxPrice: 1e12,
  maxQuantity: 1e7,
  maxItemId: 1e8,
  /** The server keeps the hour files this many days, and the month files this many months. */
  hoursKeepDays: 30,
  daysKeepMonths: 13,
} as const;

/** [lowest buyout, market price, units on sale, listings]. Prices are copper for one unit. */
export type HouseRow = [number, number, number, number];

export interface HouseTable {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  house: number;
  name: string;
  /** When Blizzard made this list (its Last-Modified), unix seconds. */
  at: number;
  /**
   * The item id, or "<item id>:b<bonus id>" for one random bonus of an item ("of the Bear"): the
   * plain key mixes every bonus. The bonus id is Blizzard's, not the suffix number the game's own
   * auction house gives the addon.
   */
  items: Record<string, HouseRow>;
}

/** The numbers kept per reading: lowest buyout, market price, units on sale. */
export const HOUR_WIDTH = 3;
/** The numbers kept per day: lowest buyout of the day, mean market price, highest market price, most units. */
export const DAY_WIDTH = 4;

export interface HouseHours {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  house: number;
  /** The UTC day, "2026-11-10". */
  day: string;
  /** The readings of the day, oldest first (unix seconds). */
  hours: number[];
  /** HOUR_WIDTH numbers per reading, in the order of hours; 0, 0, 0 = none on sale then. */
  items: Record<string, number[]>;
}

export interface HouseDays {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  house: number;
  /** The UTC month, "2026-11". */
  month: string;
  /** The days held, oldest first. */
  days: string[];
  /** DAY_WIDTH numbers per day, in the order of days; zeros = never on sale that day. */
  items: Record<string, number[]>;
}

export interface HouseIndexEntry {
  id: number;
  name: string;
  faction: HouseFaction;
  /** The list we hold: Blizzard's Last-Modified, as sent (asked again with If-Modified-Since) and as unix seconds. */
  modified: string;
  at: number;
  /** Item keys with a price, listings with a buyout, units on sale. All 0 for an empty house. */
  items: number;
  listings: number;
  units: number;
}

export interface HouseIndex {
  v: typeof HOUSES_VERSION;
  region: HouseRegion;
  /** When the server last asked Blizzard, unix seconds. */
  checkedAt: number;
  houses: HouseIndexEntry[];
}

export const HOUSE_PATHS = {
  root: "houses/",
  index: (region: HouseRegion) => `houses/${region}/index.json.gz`,
  latest: (region: HouseRegion, house: number) => `houses/${region}/${house}/latest.json.gz`,
  hoursFolder: (region: HouseRegion, house: number) => `houses/${region}/${house}/hours/`,
  hours: (region: HouseRegion, house: number, day: string) => `houses/${region}/${house}/hours/${day}.json.gz`,
  daysFolder: (region: HouseRegion, house: number) => `houses/${region}/${house}/days/`,
  days: (region: HouseRegion, house: number, month: string) => `houses/${region}/${house}/days/${month}.json.gz`,
};

export function isHouseRegion(value: unknown): value is HouseRegion {
  return typeof value === "string" && (HOUSE_REGIONS as readonly string[]).includes(value);
}

/** "Alliance Auction House", "Horde Auction House"; anything else (Blackwater) is the neutral one. */
export function houseFaction(name: string): HouseFaction {
  if (/alliance/i.test(name)) return "Alliance";
  if (/horde/i.test(name)) return "Horde";
  return "Neutral";
}

/** The UTC day of a unix time, "2026-11-10". */
export function houseDay(at: number): string {
  return new Date(at * 1000).toISOString().slice(0, 10);
}

/** The UTC month of a day, "2026-11". */
export function houseMonth(day: string): string {
  return day.slice(0, 7);
}

/** The day `days` before a day (UTC). */
export function dayBefore(day: string, days: number): string {
  return houseDay(Date.parse(day + "T00:00:00Z") / 1000 - days * 86_400);
}

/** The month `months` before a month. */
export function monthBefore(month: string, months: number): string {
  const total = Number(month.slice(0, 4)) * 12 + (Number(month.slice(5, 7)) - 1) - months;
  return `${String(Math.floor(total / 12)).padStart(4, "0")}-${String((total % 12) + 1).padStart(2, "0")}`;
}

function isInt(value: unknown, min: number, max: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

/** The units on sale of one item key, by price. */
export interface Book {
  prices: Map<number, number>;
  listings: number;
}

function addToBook(books: Map<string, Book>, key: string, unit: number, quantity: number): void {
  let book = books.get(key);
  if (!book) books.set(key, (book = { prices: new Map(), listings: 0 }));
  book.prices.set(unit, (book.prices.get(unit) ?? 0) + quantity);
  book.listings += 1;
}

/**
 * Blizzard's listings of one house as books: `auctions` is the "auctions" list of the house document
 * (one item each, with a buyout) and `commodities` the one of its commodities document (stacks, with
 * a unit price). A listing with only a bid has no price to buy at and counts for nothing. Anything
 * that is not a sane listing is skipped: the API has no written contract.
 */
export function readListings(auctions: unknown, commodities: unknown): Map<string, Book> {
  const books = new Map<string, Book>();
  for (const list of [auctions, commodities]) {
    if (!Array.isArray(list)) continue;
    for (const raw of list) {
      if (!raw || typeof raw !== "object") continue;
      const listing = raw as { item?: { id?: unknown; bonus_lists?: unknown }; quantity?: unknown; unit_price?: unknown; buyout?: unknown };
      const id = listing.item?.id;
      if (!isInt(id, 1, HOUSE_LIMITS.maxItemId)) continue;
      const quantity = listing.quantity === undefined ? 1 : listing.quantity;
      if (!isInt(quantity, 1, HOUSE_LIMITS.maxQuantity)) continue;
      let unit: number;
      if (typeof listing.unit_price === "number") unit = listing.unit_price;
      else if (typeof listing.buyout === "number") unit = Math.floor(listing.buyout / quantity);
      else continue;
      if (!isInt(unit, 1, HOUSE_LIMITS.maxPrice)) continue;
      addToBook(books, String(id), unit, quantity);
      const bonus = listing.item?.bonus_lists;
      if (Array.isArray(bonus) && bonus.length > 0 && bonus.every((b) => isInt(b, 1, HOUSE_LIMITS.maxItemId))) {
        addToBook(books, `${id}:b${[...(bonus as number[])].sort((a, b) => a - b).join(".")}`, unit, quantity);
      }
    }
  }
  return books;
}

/**
 * The market price of one item: what its cheapest units really cost, where one bait listing or one
 * dear listing does not decide. The units are read in price order: the first alwaysShare of them
 * always, then on to upToShare of them while the price climbs by at most maxStep from one price to
 * the next. Of those, the ones far from their mean (spread standard deviations) are left out, and
 * the mean of the rest is the price.
 */
export function marketPrice(prices: Map<number, number>): number {
  const sorted = [...prices.entries()].filter(([price, quantity]) => price > 0 && quantity > 0).sort((a, b) => a[0] - b[0]);
  let total = 0;
  for (const [, quantity] of sorted) total += quantity;
  if (total === 0) return 0;
  const always = Math.max(1, Math.ceil(total * HOUSE_LIMITS.alwaysShare));
  const upTo = Math.max(always, Math.ceil(total * HOUSE_LIMITS.upToShare));
  const read: Array<[number, number]> = [];
  let taken = 0;
  let before = 0;
  for (const [price, quantity] of sorted) {
    if (taken >= upTo) break;
    if (taken >= always && price > before * HOUSE_LIMITS.maxStep) break;
    const take = Math.min(quantity, upTo - taken);
    read.push([price, take]);
    taken += take;
    before = price;
  }
  let sum = 0;
  for (const [price, quantity] of read) sum += price * quantity;
  const mean = sum / taken;
  let squares = 0;
  for (const [price, quantity] of read) squares += (price - mean) * (price - mean) * quantity;
  const reach = Math.sqrt(squares / taken) * HOUSE_LIMITS.spread;
  let keptSum = 0;
  let kept = 0;
  for (const [price, quantity] of read) {
    if (Math.abs(price - mean) <= reach) {
      keptSum += price * quantity;
      kept += quantity;
    }
  }
  return Math.round(kept > 0 ? keptSum / kept : mean);
}

/** The price row of one book. */
export function houseRow(book: Book): HouseRow {
  let min = 0;
  let units = 0;
  for (const [price, quantity] of book.prices) {
    if (min === 0 || price < min) min = price;
    units += quantity;
  }
  return [min, marketPrice(book.prices), units, book.listings];
}

/** The price table of one house from Blizzard's two lists. */
export function houseTable(region: HouseRegion, house: number, name: string, at: number, auctions: unknown, commodities: unknown): HouseTable {
  const items: Record<string, HouseRow> = {};
  for (const [key, book] of readListings(auctions, commodities)) items[key] = houseRow(book);
  return { v: HOUSES_VERSION, region, house, name, at, items };
}

/** Listings and units of a table, counted on the plain item keys only (a bonus key repeats them). */
export function tableTotals(table: HouseTable): { items: number; listings: number; units: number } {
  let items = 0;
  let listings = 0;
  let units = 0;
  for (const [key, row] of Object.entries(table.items)) {
    items += 1;
    if (key.includes(":")) continue;
    units += row[2];
    listings += row[3];
  }
  return { items, listings, units };
}

/**
 * A reading added to the hour file of its day. Returns the same file when the reading is already
 * there or is older than the newest one held; a file of another day (or none) starts a new one.
 */
export function addHour(file: HouseHours | null, table: HouseTable): HouseHours {
  const day = houseDay(table.at);
  if (file && file.day === day && file.region === table.region && file.house === table.house) {
    const newest = file.hours[file.hours.length - 1] ?? 0;
    if (table.at <= newest) return file;
  } else {
    file = { v: HOUSES_VERSION, region: table.region, house: table.house, day, hours: [], items: {} };
  }
  const held = file.hours.length * HOUR_WIDTH;
  const items: Record<string, number[]> = {};
  for (const [key, numbers] of Object.entries(file.items)) {
    const row = table.items[key];
    items[key] = row ? [...numbers, row[0], row[1], row[2]] : [...numbers, 0, 0, 0];
  }
  for (const [key, row] of Object.entries(table.items)) {
    if (items[key]) continue;
    const numbers = new Array<number>(held).fill(0);
    numbers.push(row[0], row[1], row[2]);
    items[key] = numbers;
  }
  return { ...file, hours: [...file.hours, table.at], items };
}

/** One item's day from its readings: [lowest buyout, mean market price, highest market price, most units]. */
export function dayRow(numbers: number[]): [number, number, number, number] {
  let low = 0;
  let sum = 0;
  let seen = 0;
  let high = 0;
  let units = 0;
  for (let i = 0; i + HOUR_WIDTH <= numbers.length; i += HOUR_WIDTH) {
    const min = numbers[i];
    const market = numbers[i + 1];
    const quantity = numbers[i + 2];
    if (!(min > 0) || !(market > 0)) continue;
    if (low === 0 || min < low) low = min;
    sum += market;
    seen += 1;
    if (market > high) high = market;
    if (quantity > units) units = quantity;
  }
  return seen > 0 ? [low, Math.round(sum / seen), high, units] : [0, 0, 0, 0];
}

/**
 * The day of an hour file written into the month file of its month: a day already there is
 * replaced (the day grows reading by reading), a new one goes in at its place in date order.
 */
export function setDay(file: HouseDays | null, hours: HouseHours): HouseDays {
  const month = houseMonth(hours.day);
  if (!file || file.month !== month || file.region !== hours.region || file.house !== hours.house) {
    file = { v: HOUSES_VERSION, region: hours.region, house: hours.house, month, days: [], items: {} };
  }
  let at = file.days.indexOf(hours.day);
  const days = [...file.days];
  const items: Record<string, number[]> = {};
  if (at < 0) {
    at = days.findIndex((day) => day > hours.day);
    if (at < 0) at = days.length;
    days.splice(at, 0, hours.day);
    for (const [key, numbers] of Object.entries(file.items)) {
      const copy = [...numbers];
      copy.splice(at * DAY_WIDTH, 0, 0, 0, 0, 0);
      items[key] = copy;
    }
  } else {
    for (const [key, numbers] of Object.entries(file.items)) items[key] = [...numbers];
  }
  const width = days.length * DAY_WIDTH;
  for (const [key, numbers] of Object.entries(hours.items)) {
    const row = dayRow(numbers);
    let target = items[key];
    if (!target) {
      if (row[0] === 0) continue;
      target = items[key] = new Array<number>(width).fill(0);
    }
    for (let i = 0; i < DAY_WIDTH; i++) target[at * DAY_WIDTH + i] = row[i];
  }
  // An item of the month that the day's file does not have at all: it was never on sale that day.
  for (const [key, numbers] of Object.entries(items)) {
    if (!hours.items[key]) for (let i = 0; i < DAY_WIDTH; i++) numbers[at * DAY_WIDTH + i] = 0;
  }
  return { ...file, days, items };
}

function isNumbers(value: unknown, multipleOf: number, length?: number): value is number[] {
  return Array.isArray(value) && value.length % multipleOf === 0 && (length === undefined || value.length === length) &&
    value.every((n) => typeof n === "number" && Number.isFinite(n) && n >= 0);
}

function isHeader(value: unknown): value is { v: number; region: HouseRegion; house: number; items: Record<string, unknown> } {
  if (!value || typeof value !== "object") return false;
  const file = value as { v?: unknown; region?: unknown; house?: unknown; items?: unknown };
  return file.v === HOUSES_VERSION && isHouseRegion(file.region) && isInt(file.house, 1, 1e6) && !!file.items && typeof file.items === "object" && !Array.isArray(file.items);
}

/** Checks a downloaded table: the apps never trust a file's shape. */
export function isHouseTable(value: unknown): value is HouseTable {
  if (!isHeader(value)) return false;
  const file = value as unknown as { name?: unknown; at?: unknown; items: Record<string, unknown> };
  return typeof file.name === "string" && isInt(file.at, 1, 1e11) && Object.values(file.items).every((row) => isNumbers(row, 4, 4));
}

export function isHouseHours(value: unknown): value is HouseHours {
  if (!isHeader(value)) return false;
  const file = value as unknown as { day?: unknown; hours?: unknown; items: Record<string, unknown> };
  if (typeof file.day !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(file.day) || !isNumbers(file.hours, 1)) return false;
  const width = file.hours.length * HOUR_WIDTH;
  return Object.values(file.items).every((numbers) => isNumbers(numbers, HOUR_WIDTH, width));
}

export function isHouseDays(value: unknown): value is HouseDays {
  if (!isHeader(value)) return false;
  const file = value as unknown as { month?: unknown; days?: unknown; items: Record<string, unknown> };
  if (typeof file.month !== "string" || !/^\d{4}-\d{2}$/.test(file.month) || !Array.isArray(file.days)) return false;
  if (!file.days.every((day) => typeof day === "string" && /^\d{4}-\d{2}-\d{2}$/.test(day))) return false;
  const width = file.days.length * DAY_WIDTH;
  return Object.values(file.items).every((numbers) => isNumbers(numbers, DAY_WIDTH, width));
}

export function isHouseIndex(value: unknown): value is HouseIndex {
  if (!value || typeof value !== "object") return false;
  const file = value as { v?: unknown; region?: unknown; checkedAt?: unknown; houses?: unknown };
  if (file.v !== HOUSES_VERSION || !isHouseRegion(file.region) || !isInt(file.checkedAt, 0, 1e11) || !Array.isArray(file.houses)) return false;
  return file.houses.every((raw) => {
    if (!raw || typeof raw !== "object") return false;
    const house = raw as Partial<HouseIndexEntry>;
    return isInt(house.id, 1, 1e6) && typeof house.name === "string" && (house.faction === "Alliance" || house.faction === "Horde" || house.faction === "Neutral") &&
      typeof house.modified === "string" && isInt(house.at, 0, 1e11) && isInt(house.items, 0, 1e7) && isInt(house.listings, 0, 1e8) && isInt(house.units, 0, 1e10);
  });
}
