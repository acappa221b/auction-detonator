/**
 * The only door between the window (renderer) and the main process. The window has no Node, no
 * file access and no network of its own: it asks the main process through these calls
 * (contextBridge, see src/preload/index.ts). Every input is checked again in the main process.
 */
import type { CalendarDay, HourlyPattern, UnitsProfile } from "@apedo/shared";
import type { AddonSummary, AdminAnswer, DataMode, GoblinAlertId, GoblinSettings, GoblinSummary, LicenseStatus, ProjectCosts, TodayRow } from "@apedo/shared";

export type { GoblinSummary, TodayRow } from "@apedo/shared";

export type Theme = "light" | "dark";

/** A character the user removed: when (ms) and its name (to show it in Settings). */
export interface ForgottenCharacter {
  at: number;
  name: string;
}
export type Language = import("./languages").LanguageId;

export interface Settings {
  theme: Theme;
  language: Language;
  /** The World of Warcraft folder (the one that holds _anniversary_, _classic_, ...). Empty = not set. */
  wowRoot: string;
  /** Send the prices of your scans to the community (no names). Always on (owner's decision, 20/10/2026). */
  communityShare: boolean;
  /** Download community prices and give them to the addon. Always on. */
  communityPrices: boolean;
  /** Write the data addon AuctionDetonatorData (community prices, and what the app has read). Always on. */
  writeDataAddon: boolean;
  /** Game folders the user removed from the app (_classic_era_...): never read, never shown. */
  hiddenFolders: string[];
  /**
   * Characters the user removed (deleted in the game): character key -> when (ms) and its name.
   * They leave every screen, and the data addon tells the addon to forget them (13/11/2026). One
   * seen in the game after that comes back by itself.
   */
  forgottenCharacters: Record<string, ForgottenCharacter>;
  /** Days of local history to keep; 0 = keep everything. */
  retentionDays: number;
  /** Windows notifications for the alert rules. */
  alertsEnabled: boolean;
  /** Quiet hours (local hour 0-23); -1 = none. Alerts are kept but not shown. */
  quietStart: number;
  quietEnd: number;
  maxAlertsPerHour: number;
  /** Closing the window keeps the app in the tray (alerts keep coming). */
  runInBackground: boolean;
  /** The server the screens show: "" = not picked yet (the newest one), "*" = every server. */
  server: string;
  /** The welcome steps were done (or skipped). Settings can show them again. */
  onboardingDone: boolean;
  /** A private copy of the addon files in the cloud (only this Google account reads it). */
  cloudBackup: boolean;
  /** Install new versions of the Auction Detonator addon into WoW: Forever by itself. */
  addonAutoUpdate: boolean;
  startWithWindows: boolean;
  /** The Goblin Manager: which alerts are on and their filters (readGoblinSettings in @apedo/shared). */
  goblin: GoblinSettings;
  /** The hourly charts: the PC's clock, or the realm's (as the game told the addon). */
  hourlyClock: "pc" | "realm";
}

/**
 * "forever" (WoW: Forever), "tbc" (TBC Anniversary: the _anniversary_ folder, 28/10/2026), "era" (Classic
 * Era with its Hardcore and Season of Discovery realms: the _classic_era_ folder, 29/10/2026), "other"
 * (another game: never read) or "unknown" (no version found).
 */
export type GameKind = "forever" | "tbc" | "era" | "other" | "unknown";

/** The games with realms (TBC and Classic Era): one auction house per realm and faction. */
export function hasRealms(game: string): boolean {
  return game === "tbc" || game === "era";
}

/** One game folder of the WoW install (_anniversary_, _forever_...). */
export interface GameFolder {
  folder: string;
  /** The product in its .flavor.info (wow_classic_era...), or null. */
  product: string | null;
  /** Its version from the install's .build.info (1.60.1.70425...), or null. */
  version: string | null;
  game: GameKind;
  addonInstalled: boolean;
  /** Accounts with an AuctionDetonator.lua file. */
  files: number;
}

/** The games the Auction Detonator addon works in (owner's decisions of 28/10 and 29/10/2026). */
export type AddonGame = "forever" | "tbc" | "era";

/**
 * A game folder the addon works in, on any WoW install of this PC (src/main/wow.ts addonPlaces): the
 * install in Settings, the one the Battle.net launcher wrote in the registry, and the usual folders of
 * every drive. Two installs may each have a _forever_ folder: `path` tells them apart.
 */
export interface AddonPlace {
  /** The game folder itself (D:\World of Warcraft\_classic_era_). */
  path: string;
  /** The WoW install that holds it, and the folder's name in it. */
  root: string;
  folder: string;
  game: AddonGame;
  version: string | null;
  /** Removed in Settings (its files are never read): listed, but only the button installs there. */
  hidden: boolean;
  addonInstalled: boolean;
}

/**
 * May this PC use the app now? (src/main/license.ts). The server decides; the app keeps the last
 * answer for 3 days without internet.
 * - checking: asking the server now; offline: no internet and no recent answer;
 * - dev: a build without the cloud keys, run from the source (never the installed app).
 * - allowed: the app opens (a Google account without a conflict).
 * - cloud: the account may use the cloud now: the cloud copy, the phone, the community prices of
 *   the whole auction house and the Goblin Manager (cloudAllowed in @apedo/shared; off when the last
 *   answer is older than 3 days).
 */
export interface LicenseState {
  /** "local": 100% local mode (src/main/datamode.ts): open, no cloud, the server is never asked. */
  status: LicenseStatus | "checking" | "offline" | "dev" | "local";
  allowed: boolean;
  cloud: boolean;
  email: string | null;
  name: string | null;
  conflicts: number;
  ownerHint: string | null;
  /** When the server last answered (ms), and whether this answer is that old one (no internet). */
  checkedAt: number | null;
  fromCache: boolean;
  /** "Sign in with Google" can open (the build has the Google client). */
  googleAvailable: boolean;
  /** An e-mail address for help, or null (only the form). */
  supportEmail: string | null;
}

/** Shared or 100% local (src/main/datamode.ts): the app's mode and each WoW account's answer. */
export interface DataModeView {
  mode: DataMode;
  accounts: Array<{ account: string; gameFolder: string; mode: DataMode; updatedAt: number }>;
}

/** One call of the team's admin tools (backend/functions/src/admin.ts checks the e-mail again). */
export interface AdminRequest {
  action: "overview" | "lookup" | "freeCharacters" | "closeSupport";
  email?: string;
  id?: string;
}

export type AdminResult = AdminAnswer | { ok: false; reason: "offline" | "signin" };

/** The addon in each WoW: Forever folder and the newest one (src/main/addon-updater.ts). */
export interface AddonUpdateStatus {
  latest: string | null;
  /**
   * Every game folder of this PC the addon works in (WoW: Forever, TBC Anniversary, Classic Era, on every
   * install); version null = no addon there, or a copy from the source (dev).
   */
  installed: Array<{ folder: string; path: string; root: string; game: AddonGame; version: string | null; dev: boolean; hidden: boolean }>;
  /** The folders (paths) the newest version goes to by itself (an older copy, or none yet; never a removed one). */
  targets: string[];
  /** Installing now. */
  busy: boolean;
  checkedAt: number | null;
  error: string | null;
}

/** The cloud copy of the addon files (src/main/cloud/backup.ts). */
export interface BackupStatus {
  available: boolean;
  files: Array<{ gameFolder: string; account: string; size: number; savedAt: number }>;
}

/** An item list (made in the app or in the game) and its items, with the price now. */
export interface ItemListView {
  name: string;
  /** Unix seconds of the last change (here or in the game). */
  updatedAt: number;
  source: "app" | "game";
  items: Array<{ itemId: number; name: string | null; qty: number; target: number | null; priceNow: number | null }>;
}

export interface ItemListInput {
  name: string;
  items: Array<{ itemId: number; qty: number; target: number | null }>;
}

/** Quality of each item and the id of each name (src/main/items.ts): colors every item name in the app. */
export interface ItemIndex {
  quality: Record<number, number>;
  /** Lower-case name -> item id. */
  byName: Record<string, number>;
}

/** What shows when the mouse is over an item: the game's facts and what Auction Detonator knows. */
export interface ItemTooltip {
  id: number;
  /** The game's English name; localName is the name the addon saw (your game language). */
  name: string;
  localName: string | null;
  /** 0 poor (grey) ... 5 legendary, 6 artifact, 7 heirloom. */
  quality: number;
  itemLevel: number;
  requiredLevel: number;
  inventoryType: number;
  bonding: number;
  stack: number;
  sellPrice: number;
  classId: number;
  subclassId: number;
  flavor: string | null;
  prices: { now: number | null; at: number | null; typical7: number | null; sold7: number | null; soldUnits7: number };
  owned: number;
  vendorBuy: number | null;
}

/** A help request ("change my e-mail"), sent to the project's server (backend/functions/src/support.ts). */
export interface SupportInput {
  kind: "email_change" | "login" | "other";
  message: string;
  newEmail: string | null;
}
export type SupportResult = { ok: true; id: string } | { ok: false; reason: "signin" | "invalid" | "too_soon" | "offline" | "local" };

/**
 * One server, Forever (a WoW: Forever game folder), and its characters (src/main/scope.ts). The
 * Forever Beta server was deleted (26/10/2026): a beta or PTR folder is never a server.
 */
export interface ServerInfo {
  /**
   * The game folder ("_forever_", "_anniversary_"), or "_anniversary_|Dreamscythe" for one TBC or Era realm,
   * or "_forever_|rules:pve" for one kind of Forever realm (PvE, PvP, RP, RP-PvP, Hardcore).
   */
  key: string;
  gameFolder: string;
  /** The game of the folder. */
  game: "forever" | "tbc" | "era";
  /** TBC and Classic Era: the one realm this entry shows (null: every realm of the folder). */
  realm: string | null;
  /** WoW: Forever: the one kind of realm this entry shows ("pve", "pvp", "rp", "rppvp", "hardcore"; null: every kind). */
  rules: string | null;
  /** The realms of its characters (WoW: Forever: the kinds, "PvE", "PvP"; its realms have inner names). */
  realms: string[];
  characters: Array<{ key: string; name: string; class: string | null; faction: string | null; realm: string | null }>;
  lastSeen: number | null;
}

/** The servers, and the one the screens show now ("*" = no Forever data yet, "-" = none to show). */
export interface ServerScope {
  servers: ServerInfo[];
  current: string;
}

/** First run: what is ready and what is missing (src/main/setup.ts). */
export interface SetupStatus {
  /** The first thing missing; "ready" when a file was read. */
  step: "noWow" | "noForever" | "noAddon" | "noFile" | "notRead" | "ready";
  /** The WoW install ("" = not found). */
  wowRoot: string;
  /** WoW: Forever game folders (and folders whose game is unknown). */
  forever: Array<{ folder: string; version: string | null; addonInstalled: boolean; accounts: number; files: number }>;
  /** Folders of other games (never read). */
  otherGames: number;
  /** Addon files found in those folders. */
  files: number;
  /** Characters read into the app. */
  characters: number;
  lastReadAt: number | null;
  /** The last read failed (after the last good one): why. */
  lastError: string | null;
}

export interface SavedVariablesFile {
  /** Game folder like "_forever_". */
  flavor: string;
  game: GameKind;
  account: string;
  path: string;
  size: number;
  modifiedAt: number;
}

export interface InspectResult {
  ok: boolean;
  path: string;
  /** Milliseconds to read and parse. */
  tookMs: number;
  summary?: AddonSummary;
  error?: string;
}

export interface LogEntry {
  t: number;
  level: "debug" | "info" | "warn" | "error";
  scope: string;
  message: string;
  data?: Record<string, unknown>;
}

export interface AppInfo {
  version: string;
  electron: string;
  node: string;
  schemaVersion: number;
  userDataDir: string;
  logDir: string;
  /** The PC's system, as Node names it ("win32", "linux", "darwin"); missing on older builds = Windows. */
  platform?: string;
}

export interface SyncStatus {
  /** True while the app watches the addon files. */
  watching: boolean;
  files: number;
  lastSyncAt: number | null;
  last: {
    status: "ok" | "skipped" | "error";
    path: string;
    tookMs: number;
    added: number;
    updated: number;
    prices: number;
    scans: number;
    error: string | null;
  } | null;
  totals: { events: number; prices: number; scans: number; characters: number };
  /** One per WoW account that has the outbox (the data addon is installed). */
  outboxes: Array<{
    id: string;
    account: string;
    gameFolder: string;
    seq: number;
    lost: number;
    pending: number;
    share: boolean;
    updatedAt: number;
  }>;
  cloud: {
    /** False until the project owner fills the Firebase config: the app is then offline only. */
    configured: boolean;
    signedIn: boolean;
    /** "anonymous" (no name, no e-mail) or "google". */
    provider: "anonymous" | "google" | null;
    email: string | null;
    name: string | null;
    /** True when this build can sign in with Google. */
    googleAvailable: boolean;
    queue: { pending: number; sent: number; rejected: number; nextAttemptAt: number | null; lastError: string | null };
    communityMarkets: number;
    lastCommunityAt: number | null;
  };
}

export interface UpdateStatus {
  /** disabled (development), idle, checking, none (up to date), downloading, ready, error */
  state: "disabled" | "idle" | "checking" | "none" | "downloading" | "ready" | "error";
  current: string;
  /** The new version, when there is one. */
  version: string | null;
  percent: number;
  error: string | null;
  checkedAt: number | null;
}

/** A time window in Unix seconds; null = no limit. `character` null = every character. */
export interface PeriodQuery {
  from: number | null;
  to: number | null;
  character: string | null;
}

export type TxType = "income" | "expense" | "transfer_in" | "transfer_out" | "neutral";

export interface TxRow {
  id: string;
  occurredAt: number | null;
  timePrecision: "exact" | "mail_estimate" | "day";
  characterKey: string | null;
  characterName: string | null;
  type: TxType;
  categoryId: string;
  itemId: number | null;
  itemName: string | null;
  quantity: number | null;
  unitValue: number | null;
  /** null = unknown (never shown as 0). */
  totalValue: number | null;
  origin: string | null;
  destination: string | null;
  counterparty: string | null;
  source: string;
  confidence: "confirmed" | "probable" | "inferred" | "unknown";
  status: "confirmed" | "pending" | "unconfirmed" | "reclassified";
  ruleId: string | null;
  manual: boolean;
}

export interface TxFilter extends PeriodQuery {
  /** A category and its children. */
  category: string | null;
  type: TxType | "profit" | "transfer" | null;
  itemId: number | null;
  /** Text in the item name, the other player or the category. */
  search: string;
  limit: number;
  offset: number;
}

export interface TxPage {
  rows: TxRow[];
  total: number;
  /** Sums of every transaction the filter finds (not only this page). */
  sums: { income: number; expense: number; transfers: number; unknown: number };
}

/** Sums with the number of transactions whose value is unknown (left out of the sum). */
export interface Amount {
  total: number;
  count: number;
  unknown: number;
}

export interface FinanceSummary {
  income: Amount;
  expense: Amount;
  /** income - expense (transfers and neutral moves are not profit). */
  profit: number;
  transfers: Amount;
  neutral: Amount;
  byCategory: Array<{ categoryId: string; kind: "income" | "expense" | "transfer" | "special"; amount: Amount }>;
  byCharacter: Array<{ characterKey: string; name: string; income: number; expense: number; profit: number }>;
  topItems: Array<{ itemId: number | null; itemName: string; income: number; expense: number; profit: number }>;
  /** Profit over time: per day (up to 92 days), else per month. `start` in Unix seconds. */
  series: { unit: "day" | "month"; points: Array<{ start: number; income: number; expense: number }> };
  /** The oldest and newest transaction (for "complete history"). */
  first: number | null;
  last: number | null;
}

export type ReportGroup = "item" | "category" | "character" | "day" | "month";

export interface ReportQuery extends PeriodQuery {
  groupBy: ReportGroup;
}

export interface ReportRow {
  key: string;
  label: string;
  income: number;
  expense: number;
  profit: number;
  count: number;
  unknown: number;
  quantitySold: number;
  quantityBought: number;
}

export interface CategoryInfo {
  id: string;
  parentId: string | null;
  kind: "income" | "expense" | "transfer" | "special";
  label: string;
}

export interface CharacterRow {
  key: string;
  name: string;
  surname: string | null;
  class: string | null;
  faction: string | null;
  lastSeen: number | null;
}

export interface CategoryRuleRow {
  id: number;
  field: "item_name" | "item_id" | "counterparty" | "category";
  value: string;
  categoryId: string;
  createdAt: number;
}

export type InventorySource = "bags" | "bank" | "account" | "guild" | "auctions" | "mail";

/** A character, the account bank or a guild bank. */
export interface InventoryOwner {
  owner: string;
  kind: "character" | "account" | "guild";
  name: string;
  class: string | null;
  lastSeen: number | null;
}

/**
 * One line of the inventory: an item in one place of one owner (or the gold waiting in a mailbox).
 * Only what can be sold: soulbound and quest items are left out, and the bound copies of an item
 * (a bind-on-equip already equipped) are not counted.
 */
export interface InventoryRow {
  owner: string;
  source: InventorySource;
  /** null: the gold in the mailbox. */
  itemId: number | null;
  name: string | null;
  quantity: number;
  /** The auction house price of one at the last scan (of the server shown), or null. */
  unit: number | null;
  /** quantity x unit (or the mail's gold); null without a price. */
  total: number | null;
  /** When the addon saw this place. */
  at: number | null;
}

export interface InventoryView {
  owners: InventoryOwner[];
  rows: InventoryRow[];
  /** The newest auction house price used (when the last scan was). */
  priceAt: number | null;
  /** Units left out because they are bound or soulbound. */
  bound: number;
}

export type DisenchantOrigin = "BOUGHT" | "FOUND" | "UNKNOWN";

export interface DisenchantRow {
  id: string;
  at: number | null;
  characterKey: string | null;
  characterName: string | null;
  itemId: number | null;
  itemName: string | null;
  origin: DisenchantOrigin;
  /** What you paid on the auction house; null when it was not bought (never shown as 0). */
  cost: number | null;
  mats: Array<{ itemId: number | null; name: string | null; qty: number; sold: number; soldGold: number; unsoldValue: number | null }>;
  sold: number;
  /** The materials not sold yet at today's price (after the 5% cut); null when a price is unknown. */
  unsoldValue: number | null;
  /** sold - cost; null when the origin is unknown. */
  real: number | null;
  estimate: number | null;
}

export interface DisenchantView {
  rows: DisenchantRow[];
  summary: { count: number; bought: number; found: number; unknown: number; paid: number; sold: number; unsold: number; real: number; estimate: number };
}

export interface MarketInfo {
  key: string;
  items: number;
  lastSeen: number | null;
}

/** One item of the auction house heatmap (Painel). Prices in copper. */
export interface HeatItem {
  id: number;
  name: string;
  /** The size: gold that left the auction house (sold, or so it seems) in the days, or the gold on sale now. */
  value: number;
  /** Units that left the auction house in the days, or the units on sale now. */
  units: number;
  /** The market price now. */
  price: number;
  /** The change of the price since `days` ago (0.12 = +12%), or null when one end is missing. */
  change: number | null;
}

/** One subclass of the heatmap (Herb, Cloth...) with its busiest items. */
export interface HeatSub {
  classId: number;
  subclassId: number;
  value: number;
  change: number | null;
  /** All the items of the subclass with a value. */
  count: number;
  items: HeatItem[];
}

/** One item class of the heatmap (Trade Goods, Consumable...). */
export interface HeatClass {
  classId: number;
  value: number;
  change: number | null;
  subs: HeatSub[];
}

/**
 * What is traded the most at the auction house of a market: "house" from the hour by hour list of
 * the market's own auction house (units that left it in the last days x their price), "scans" from
 * the player's own last scan (the gold on sale), "none" without either.
 */
export interface MarketHeatmap {
  market: string | null;
  markets: string[];
  source: "house" | "scans" | "none";
  metric: "traded" | "onSale";
  days: number;
  /** The newest reading, unix seconds. */
  at: number | null;
  total: number;
  classes: HeatClass[];
}

export interface MarketQuery {
  market: string | null;
  search: string;
  sort: "value" | "name" | "change" | "sold";
  limit: number;
}

/** Where a price comes from: your own scans, or the community (other players' scans). */
export type PriceSource = "scan" | "community";

export interface MarketRow {
  itemId: number;
  name: string | null;
  /** The newest lowest price (one unit). */
  price: number | null;
  priceAt: number | null;
  quantity: number | null;
  source: PriceSource | null;
  /** The middle of the typical daily prices of the last 7 days. */
  typical7: number | null;
  /** price vs typical7: 0.1 = 10% dearer. */
  change7: number | null;
  /** Units the addon saw sell per day (last 7 days, estimated). */
  soldPerDay: number | null;
  soldPrice: number | null;
  owned: number;
}

export interface ItemDetail {
  itemId: number;
  name: string | null;
  market: string | null;
  current: { price: number; at: number; quantity: number; source: PriceSource } | null;
  community: { price: number; at: number; quantity: number; senders: number } | null;
  typical7: number | null;
  typical30: number | null;
  soldPrice7: number | null;
  soldUnits7: number;
  points: Array<{ t: number; price: number; quantity: number }>;
  days: Array<{ day: number; low: number; high: number; avg: number; maxQuantity: number }>;
  /** Estimated by the addon from listings that left the auction house: probable, never confirmed. */
  sold: Array<{ day: number; units: number; avg: number; low: number; high: number }>;
  /** Your own sales and purchases from the auction house mail: confirmed. */
  mine: Array<{ t: number | null; kind: "sold" | "bought"; quantity: number | null; unit: number | null; total: number | null; character: string | null; confidence: string }>;
  stock: Array<{ owner: string; ownerName: string; source: InventorySource; count: number; at: number | null }>;
  auctions: AuctionRow[];
}

export type AuctionState = "active" | "undercut" | "sold" | "expired" | "cancelled" | "unknown";

export interface AuctionRow {
  owner: string;
  ownerName: string;
  itemId: number | null;
  itemName: string | null;
  quantity: number;
  unitPrice: number | null;
  endsAt: number | null;
  savedAt: number | null;
  /** sold, expired and cancelled come only from the auction house mail; an ended auction without it is unknown. */
  state: AuctionState;
  resolvedAt: number | null;
  /** The lowest price seen after you listed it, when cheaper than yours. */
  lowestNow: number | null;
}

export interface AuctionsView {
  rows: AuctionRow[];
  counts: Record<AuctionState, number>;
  /** What the active auctions are listed for. */
  listedValue: number;
}

export type AlertKind = "price_below" | "price_above" | "price_change" | "sold" | "expired" | "undercut" | "mail_expiring";

export interface AlertRuleRow {
  id: number;
  kind: AlertKind;
  itemId: number | null;
  itemName: string | null;
  threshold: number | null;
  percent: number | null;
  days: number | null;
  cooldownMinutes: number;
  enabled: boolean;
  createdAt: number;
}

export type AlertRuleInput = Omit<AlertRuleRow, "id" | "createdAt">;

export interface AlertLogRow {
  id: number;
  /** null: a Goblin Manager alert (its kind is the alert id). */
  ruleId: number | null;
  kind: AlertKind | GoblinAlertId;
  itemId: number | null;
  /** The parts of the sentence (item, price, character...): the window writes it in its language. */
  vars: Record<string, string | number>;
  at: number;
  delivery: "shown" | "silenced" | "limited";
  read: boolean;
}

/** The Goblin Manager page of the site (the "See Goblin Manager" button). */
export const GOBLIN_SITE = "https://auctiondetonator.com.br/#goblin";

/**
 * The phone app in the two stores. Only the Companion shows them (the "Phone app" button of the top
 * bar, with the cloud open), never the site and never the addon.
 */
export const PHONE_APP_URLS = {
  ios: "https://apps.apple.com/app/id6825913040",
  android: "https://play.google.com/store/apps/details?id=com.auctionatorpedo.app",
} as const;

export type PhoneStore = keyof typeof PHONE_APP_URLS;

/** Donations (the same links as the site): voluntary, they turn nothing on. */
export const DONATION_URLS = {
  paypal: "https://www.paypal.com/ncp/payment/BPQEQ9SRJF8AW",
  patreon: "https://www.patreon.com/c/flowlyxdeveloper/membership",
} as const;
export type DonationPlace = keyof typeof DONATION_URLS;

/** The Goblin Manager screen: its settings, whether it is open, which alerts have the history they need. */
export interface GoblinState {
  settings: GoblinSettings;
  /** The account may use the Goblin Manager (license.cloud): else none of its alerts fire. */
  allowed: boolean;
  /** Per alert: awake, or the days of community history still missing. */
  ready: Record<GoblinAlertId, { ready: boolean; daysLeft: number }>;
  /** When the community snapshot of the market shown was made (null: none). */
  fresh: number | null;
}

export interface AlertsState {
  rules: AlertRuleRow[];
  log: AlertLogRow[];
  unread: number;
  /** False when Windows cannot show notifications (the app still keeps the history). */
  notificationsSupported: boolean;
}

/** An item your characters can craft, and what its sales brought in the period. */
export interface CraftedItemRow {
  itemId: number | null;
  name: string;
  professions: string[];
  crafters: string[];
  unitsSold: number;
  revenue: number;
  avgPrice: number;
  /**
   * What you paid for the materials of one (packages/shared/src/craftcost.ts): what you bought costs
   * what you paid, what you farmed costs nothing. An estimate: the addon does not log each craft.
   */
  costEach: number | null;
  profit: number | null;
  /** Profit over cost; null when the cost is 0 (all farmed). */
  margin: number | null;
  lastSale: number | null;
  priceNow: number | null;
  /** Materials for one at today's prices (AH or vendor, the cheaper); null when a material has no price. */
  marketCostEach: number | null;
  /** The share of the materials you did not buy, by value: 1 = all farmed, 0 = all bought. */
  farmedShare: number;
}

export interface CraftOpportunity {
  recipeId: number;
  name: string;
  profession: string | null;
  itemId: number | null;
  itemName: string;
  crafters: string[];
  costEach: number | null;
  /** What one sells for after the 5% cut: what SOLD in 7 days, else the lowest listing. */
  sellEach: number | null;
  sellSource: "sold" | "listed" | null;
  profit: number | null;
  margin: number | null;
  soldPerDay: number | null;
  /** Materials without a price (so the cost is unknown). */
  missing: string[];
}

export interface ProfessionCard {
  characterKey: string;
  characterName: string;
  class: string | null;
  professions: Array<{ name: string; rank: number; max: number; recipes: number }>;
  cooldowns: Array<{ name: string; profession: string | null; readyAt: number }>;
}

export interface ProfessionsView {
  totals: {
    revenue: number;
    units: number;
    /** What you paid for the materials of what you sold (farmed materials cost nothing). */
    cost: number;
    costUnknown: number;
    profit: number;
    margin: number | null;
    /** Materials you really bought on the auction house and from vendors in the period. */
    materialsBought: number;
    items: number;
    recipes: number;
  };
  byProfession: Array<{ profession: string; revenue: number; profit: number; units: number }>;
  series: { unit: "day" | "month"; points: Array<{ start: number; income: number; expense: number }> };
  items: CraftedItemRow[];
  opportunities: CraftOpportunity[];
  characters: ProfessionCard[];
  queue: Array<{ recipeId: number; name: string; profession: string | null; target: number; have: number; missing: number; costEach: number | null }>;
}

export interface CompanionApi {
  getSettings(): Promise<Settings>;
  setSetting<K extends keyof Settings>(key: K, value: Settings[K]): Promise<Settings>;
  /** Looks for the addon's SavedVariables under the WoW folder (never touches the game process). */
  findSavedVariables(): Promise<SavedVariablesFile[]>;
  /** Reads one of the files found above (any other path is refused). */
  inspectFile(path: string): Promise<InspectResult>;
  recentLogs(limit?: number): Promise<LogEntry[]>;
  appInfo(): Promise<AppInfo>;
  /** Asks the main process to pick a folder (the WoW folder, or any folder inside it). */
  chooseFolder(): Promise<string | null>;
  /** The game folders of the WoW install, and which one is WoW: Forever. */
  gameFolders(): Promise<GameFolder[]>;
  syncStatus(): Promise<SyncStatus>;
  /** Reads every addon file now, sends the queue and refreshes community prices. */
  syncNow(): Promise<SyncStatus>;
  /** Signs out of the cloud account on this PC (the account itself stays). */
  cloudSignOut(): Promise<SyncStatus>;
  /** Opens the browser on Google's page and signs in (an anonymous account becomes the Google one). */
  cloudGoogleSignIn(): Promise<SyncStatus>;
  updateStatus(): Promise<UpdateStatus>;
  /** Looks for a new version now (and downloads it). */
  updateCheck(): Promise<UpdateStatus>;
  /** Installs the downloaded version and starts the app again. */
  updateInstall(): Promise<boolean>;
  /** Called with every change of the update status. Returns a function that stops listening. */
  onUpdateStatus(listener: (status: UpdateStatus) => void): () => void;
  characters(): Promise<CharacterRow[]>;
  categories(): Promise<CategoryInfo[]>;
  financeSummary(query: PeriodQuery): Promise<FinanceSummary>;
  listTransactions(filter: TxFilter): Promise<TxPage>;
  financeReport(query: ReportQuery): Promise<ReportRow[]>;
  /** Moves one transaction to a category by hand (null = back to automatic). */
  setTransactionCategory(id: string, categoryId: string | null): Promise<boolean>;
  listRules(): Promise<CategoryRuleRow[]>;
  addRule(rule: Omit<CategoryRuleRow, "id" | "createdAt">): Promise<CategoryRuleRow[]>;
  deleteRule(id: number): Promise<CategoryRuleRow[]>;
  /** Saves a CSV file (the user picks where). Returns the path, or null when cancelled. */
  exportTransactionsCsv(filter: TxFilter): Promise<string | null>;
  exportReportCsv(query: ReportQuery): Promise<string | null>;
  inventory(): Promise<InventoryView>;
  disenchants(query: PeriodQuery): Promise<DisenchantView>;
  markets(): Promise<MarketInfo[]>;
  searchMarket(query: MarketQuery): Promise<MarketRow[]>;
  /** What is traded the most at a market's auction house (the Painel's heatmap); null = the newest market. */
  marketHeatmap(market: string | null): Promise<MarketHeatmap>;
  itemDetail(itemId: number, market: string | null): Promise<ItemDetail>;
  itemHourly(itemId: number, market: string | null): Promise<HourlyView>;
  hourlyList(market: string | null): Promise<HourlyListView>;
  auctions(): Promise<AuctionsView>;
  professions(query: PeriodQuery): Promise<ProfessionsView>;
  alerts(): Promise<AlertsState>;
  addAlertRule(rule: AlertRuleInput): Promise<AlertsState>;
  setAlertRuleEnabled(id: number, enabled: boolean): Promise<AlertsState>;
  deleteAlertRule(id: number): Promise<AlertsState>;
  markAlertsRead(): Promise<AlertsState>;
  /** Shows a sample notification now (to see that Windows shows them). */
  testAlert(): Promise<boolean>;
  /** Item names that start with or contain the text (for picking an item in a rule). */
  findItems(text: string): Promise<Array<{ itemId: number; name: string }>>;
  /** The Goblin Manager: settings, license and which alerts are awake. */
  goblinState(): Promise<GoblinState>;
  /** Saves the Goblin Manager settings (whatever is wrong falls back to the default). */
  setGoblinSettings(settings: GoblinSettings): Promise<GoblinState>;
  /** The Today tab: the best things to do now, most gold first. */
  goblinToday(): Promise<TodayRow[]>;
  /** The Summary tab: yesterday, its timeline and the weekly goal. */
  goblinSummary(): Promise<GoblinSummary>;
  /** Opens the Goblin Manager page of the site in the browser (GOBLIN_SITE, nothing else). */
  openGoblinSite(): Promise<boolean>;
  /** Opens the phone app's page in the App Store or Google Play (PHONE_APP_URLS, nothing else). */
  openPhoneApp(store: PhoneStore): Promise<boolean>;
  /** Opens a donation page (DONATION_URLS, nothing else) in the browser. */
  openDonation(place: DonationPlace): Promise<boolean>;
  /** The main process asks the window to open a screen (a notification was clicked). */
  onNavigate(listener: (screen: string) => void): () => void;
  /** New alerts came in. */
  onAlerts(listener: () => void): () => void;
  /** First run: what is ready and what is missing. */
  setupStatus(): Promise<SetupStatus>;
  /** A file was read (new data): the screens load again. */
  onDataChanged(listener: () => void): () => void;
  /** May this PC use the app now (Google account and license). */
  license(): Promise<LicenseState>;
  /** Asks the server again. */
  checkLicense(): Promise<LicenseState>;
  /** Signs in with Google in the browser, then checks the license. */
  signIn(): Promise<LicenseState>;
  /** Signs out of the Google account on this PC (the app locks). */
  signOut(): Promise<LicenseState>;
  onLicense(listener: (state: LicenseState) => void): () => void;
  /** Shared or 100% local: chosen in the addon, read from its files. */
  dataMode(): Promise<DataModeView>;
  /** The addon versions installed and the newest one. */
  addonUpdateStatus(): Promise<AddonUpdateStatus>;
  /** Looks for a new addon now (and installs it when the option is on). */
  addonUpdateCheck(): Promise<AddonUpdateStatus>;
  /**
   * Installs the newest addon into every game folder that needs it, or only into `paths` (the button of
   * one game: also a removed folder, which then shows again). Returns the folders done.
   */
  addonUpdateInstall(paths?: string[]): Promise<string[]>;
  /** The addon status changed (checked, installed). */
  onAddonUpdate(listener: (status: AddonUpdateStatus) => void): () => void;
  /** The addon was installed into these folders (by the button or by itself): time for a /reload. */
  onAddonInstalled(listener: (folders: string[]) => void): () => void;
  /** The files of the cloud copy (empty when there is none or no internet). */
  backupStatus(): Promise<BackupStatus>;
  /** Reads the cloud copy into this PC now. Returns how many files were read. */
  restoreBackup(): Promise<number>;
  /** The item lists (app and game). */
  lists(): Promise<ItemListView[]>;
  /** Creates a list or replaces its items; the addon gets it on the next /reload. */
  saveList(list: ItemListInput): Promise<ItemListView[]>;
  renameList(from: string, to: string): Promise<ItemListView[]>;
  deleteList(name: string): Promise<ItemListView[]>;
  /** Quality of every item and the id of each name. */
  itemIndex(): Promise<ItemIndex>;
  /** The tooltip of one item. */
  itemTooltip(itemId: number): Promise<ItemTooltip | null>;
  /** What the project costs the team this month (public numbers), or null when unknown. */
  projectCosts(): Promise<ProjectCosts | null>;
  /** Opens the site's "Support us" part in the browser. */
  openSupportPage(): Promise<void>;
  /** The team's admin tools (only the e-mails of ADMIN_EMAILS get an answer). */
  adminCall(request: AdminRequest): Promise<AdminResult>;
  /** Sends a help request (works on the sign-in screen too). */
  sendSupport(input: SupportInput): Promise<SupportResult>;
  /** Opens the user's e-mail program with the help address (when the build has one). */
  openSupportEmail(): Promise<boolean>;
  /** The servers with data and the one shown now. */
  servers(): Promise<ServerScope>;
  /** Shows one server ("*" = every server). */
  setServer(key: string): Promise<ServerScope>;
}

export const IPC = {
  getSettings: "settings:get",
  setSetting: "settings:set",
  findSavedVariables: "wow:find",
  inspectFile: "addon:inspect",
  recentLogs: "logs:recent",
  appInfo: "app:info",
  chooseFolder: "dialog:folder",
  gameFolders: "wow:games",
  syncStatus: "sync:status",
  syncNow: "sync:now",
  cloudSignOut: "cloud:signout",
  cloudGoogleSignIn: "cloud:google",
  updateStatus: "update:status",
  updateCheck: "update:check",
  updateInstall: "update:install",
  updateChanged: "update:changed",
  characters: "data:characters",
  categories: "acc:categories",
  financeSummary: "acc:summary",
  listTransactions: "acc:list",
  financeReport: "acc:report",
  setTransactionCategory: "acc:set-category",
  listRules: "acc:rules",
  addRule: "acc:rule-add",
  deleteRule: "acc:rule-delete",
  exportTransactionsCsv: "acc:export-transactions",
  exportReportCsv: "acc:export-report",
  inventory: "inv:view",
  disenchants: "inv:disenchants",
  markets: "ah:markets",
  searchMarket: "ah:search",
  marketHeatmap: "ah:heatmap",
  itemDetail: "ah:item",
  itemHourly: "ah:item-hourly",
  hourlyList: "ah:hourly-list",
  auctions: "ah:auctions",
  professions: "prof:view",
  alerts: "alerts:state",
  addAlertRule: "alerts:add",
  setAlertRuleEnabled: "alerts:enable",
  deleteAlertRule: "alerts:delete",
  markAlertsRead: "alerts:read",
  testAlert: "alerts:test",
  findItems: "items:find",
  goblinState: "goblin:state",
  setGoblinSettings: "goblin:settings",
  goblinToday: "goblin:today",
  goblinSummary: "goblin:summary",
  openGoblinSite: "goblin:site",
  openPhoneApp: "phone:open",
  openDonation: "donate:open",
  navigate: "nav:go",
  alertsChanged: "alerts:changed",
  setupStatus: "setup:status",
  dataChanged: "data:changed",
  servers: "scope:servers",
  license: "license:state",
  checkLicense: "license:check",
  signIn: "license:signin",
  signOut: "license:signout",
  licenseChanged: "license:changed",
  sendSupport: "support:send",
  adminCall: "admin:call",
  itemIndex: "items:index",
  lists: "lists:all",
  backupStatus: "backup:status",
  dataMode: "data-mode:get",
  addonUpdateStatus: "addon-update:status",
  addonUpdateCheck: "addon-update:check",
  addonUpdateInstall: "addon-update:install",
  addonUpdateChanged: "addon-update:changed",
  addonInstalled: "addon-update:installed",
  restoreBackup: "backup:restore",
  saveList: "lists:save",
  renameList: "lists:rename",
  deleteList: "lists:delete",
  itemTooltip: "items:tooltip",
  projectCosts: "costs:project",
  openSupportPage: "costs:support",
  openSupportEmail: "support:email",
  setServer: "scope:set",
} as const;

/**
 * The hourly charts of one item (docs/PLANO-GRAFICO-HORARIO.md, phase 2; main/hourly.ts). From the
 * market's own auction house, hour by hour (with the cloud), else from your own scans.
 */
export interface HourlyView {
  source: "house" | "scans" | null;
  market: string | null;
  /** The clock in use, and whether the realm's clock is known (the game told the addon). */
  clock: "pc" | "realm";
  realmClockKnown: boolean;
  /** The weekly reset came from the game (true) or from the region's table (false). */
  resetFromGame: boolean;
  region: string;
  /** The last 30 days, oldest first: hour (UTC), market price, units on sale, the clock's offset then. */
  points: Array<{ t: number; v: number; q: number; o: number }>;
  pattern: HourlyPattern;
  /** The day x hour map comes from the house's long grid of this many weeks (null: from the 30 days). */
  longWeeks?: number | null;
  /** Units on sale and units gone by hour: only from the auction house. */
  units: UnitsProfile | null;
  calendar: CalendarDay[];
  /** The weekly resets inside the data (UTC), oldest first. */
  resets: number[];
  /** The newest reading, and the usual price for that hour (null when there is not enough to say). */
  now: { t: number; price: number; usual: number | null } | null;
}

/** One item of yours in the "Hour by hour" view of the Search screen (main/hourlyList.ts). */
export interface HourlyListRow {
  itemId: number;
  name: string | null;
  source: "house" | "scans" | null;
  /** The newest reading's market price, and when (unix seconds). */
  price: number | null;
  at: number | null;
  /** The price now against the usual price of this hour and day (log; null: not enough to say). */
  vsUsual: number | null;
  /** The local day of the week (0 = Sunday) and hour of the newest reading. */
  usualWeekday: number | null;
  usualHour: number | null;
  /** The hour-of-day profile (log, 24 values; null: no readings). */
  hours: Array<number | null>;
  gate: "ok" | "few-weeks" | "small" | "inconsistent";
  /** Only when the pattern repeats week after week (the gate). */
  cheapest: { start: number; dev: number } | null;
  dearest: { start: number; dev: number } | null;
  resetUp: number;
  resetTotal: number;
  /** The middle of the resets' effects (a share; null: no reset seen). */
  resetEffect: number | null;
}

export interface HourlyListView {
  market: string | null;
  rows: HourlyListRow[];
  /** Your items looked at, and the most looked at. */
  total: number;
  max: number;
}
