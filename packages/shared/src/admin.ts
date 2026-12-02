/**
 * The site's admin panel (site/src/Admin.tsx) and its server function (backend/functions/src/admin.ts).
 * Only these Google accounts may use it. The server checks the verified e-mail of the token; the
 * site only uses this list to show or hide the panel's button.
 */
import type { ProjectCosts } from "./costs";

export const ADMIN_EMAILS: readonly string[] = [];

export function isAdminEmail(email: string | null | undefined): boolean {
  return typeof email === "string" && ADMIN_EMAILS.includes(email.trim().toLowerCase());
}

export type AdminAction = "overview" | "costs" | "setCosts" | "lookup" | "freeCharacters" | "closeSupport" | "site";

export interface AdminUser {
  uid: string;
  email: string | null;
  status: string | null;
  lastSeenAt: number | null;
  appVersion: string | null;
  characters: number | null;
}

export interface AdminSupport {
  id: string;
  kind: string;
  email: string | null;
  newEmail: string | null;
  message: string | null;
  ownerHint: string | null;
  createdAt: number | null;
  status: string;
}

/** An account is active when it opened the Companion or the phone app in the last ACTIVE_DAYS days. */
export const ACTIVE_DAYS = 7;

/** People (one per e-mail) by the apps they opened (users/<uid>: lastSeenAt, appVersion). */
export interface AdminActivity {
  /** Opened an app in the last ACTIVE_DAYS days. */
  active: number;
  /** Opened an app before, but not in the last ACTIVE_DAYS days. */
  inactive: number;
  /** Of the active ones: opened the Companion (on PC), the phone app, both. */
  companion: number;
  mobile: number;
  both: number;
}

/** "Share" mode: the accounts that sent scans to a server in the last ACTIVE_DAYS days. */
export interface AdminServer {
  /** "forever:US:pvp", "tbc:US:tbc:Dreamscythe". */
  id: string;
  /** "Forever PvP · US". */
  label: string;
  senders: number;
  /** Faction -> senders ("Horde": 12). */
  factions: Record<string, number>;
}

export interface AdminOverview {
  counts: { users: number; openSupport: number };
  /** Since 05/11/2026 (an older server leaves them out). */
  activity?: AdminActivity;
  /** Every server with a sender in the last ACTIVE_DAYS days, the most senders first. */
  servers?: AdminServer[];
  /** Accounts that sent to any server in the last ACTIVE_DAYS days (one account may send to several). */
  sharing?: number;
  /** Every account that opened the app, newest first (one line per e-mail, at most 1000). */
  recentUsers: AdminUser[];
  support: AdminSupport[];
}

export interface AdminLookup {
  email: string;
  users: AdminUser[];
  characters: number;
  backups: Array<{ uid: string; name: string; size: number; created: number }>;
  support: AdminSupport[];
}

/** One day of the website (siteDays/<YYYY-MM-DD>, Brasília time): visits, clicks and what was used. */
export interface SiteDay {
  day: string;
  visits: number;
  clicks: number;
  /** label -> how many (at most SITE_MAX_KEYS labels a day; the rest is "(other)"). */
  pages: Record<string, number>;
  targets: Record<string, number>;
  refs: Record<string, number>;
  devices: Record<string, number>;
  langs: Record<string, number>;
}

/** One visit of the website (siteVisits/<random id>): no name, no IP, nothing that says who it is. */
export interface SiteVisit {
  id: string;
  firstAt: number;
  lastAt: number;
  page: string;
  lang: string | null;
  ref: string | null;
  device: string | null;
  /** In order (at most SITE_MAX_CLICKS). */
  clicks: Array<{ t: number; page: string; target: string }>;
  pages: string[];
}

export interface AdminSite {
  /** The last SITE_DAYS days, oldest first (a day without visits is not there). */
  days: SiteDay[];
  /** The newest visits (the clicks of each, in order). */
  visits: SiteVisit[];
}

export const SITE_DAYS = 30;
export const SITE_MAX_CLICKS = 100;
export const SITE_MAX_KEYS = 300;

export type AdminAnswer =
  | { ok: true; overview: AdminOverview }
  | { ok: true; site: AdminSite }
  | { ok: true; costs: ProjectCosts }
  | { ok: true; lookup: AdminLookup }
  | { ok: true; done: string }
  | { ok: false; reason: "forbidden" | "invalid" };
