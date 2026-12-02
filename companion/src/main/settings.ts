/**
 * All the Companion's settings in one place, with their defaults and their checks. Stored in the
 * local database (table settings), never sent anywhere unless a later phase says so.
 * ALWAYS_ON: the data addon and the community prices (both ways) are part of the app (owner's
 * decision, 20/10/2026): they read as true whatever was saved. The addon keeps its own option to
 * share scans, so a player still decides in the game.
 * goblin: the Goblin Manager settings are read through readGoblinSettings (a wrong part falls
 * back to its default, the rest is kept).
 */
import { GOBLIN_DEFAULTS, readGoblinSettings, type GoblinSettings } from "@apedo/shared";
import type { Database } from "./db/database";
import type { Settings } from "../common/api";
import { isLanguage } from "../common/languages";

export const DEFAULT_SETTINGS: Settings = {
  theme: "dark",
  language: "pt-BR",
  wowRoot: "",
  communityShare: true,
  communityPrices: true,
  writeDataAddon: true,
  retentionDays: 0,
  alertsEnabled: true,
  quietStart: -1,
  quietEnd: -1,
  maxAlertsPerHour: 12,
  runInBackground: false,
  startWithWindows: false,
  server: "",
  onboardingDone: false,
  cloudBackup: true,
  addonAutoUpdate: true,
  hiddenFolders: [],
  forgottenCharacters: {},
  goblin: GOBLIN_DEFAULTS,
  hourlyClock: "pc",
};

export const ALWAYS_ON = ["communityShare", "communityPrices", "writeDataAddon"] as const;

/** A game folder name as WoW makes them ("_forever_"). */
const FOLDER_NAME = /^_[a-z0-9_]{1,40}_$/i;

/** A character key as the addon writes it ("Player-4618-00D80954", or "Name-Realm" without a GUID). */
const CHARACTER_KEY = /^[^\0"\\]{1,80}$/;

function isForgotten(v: unknown): boolean {
  if (typeof v !== "object" || v === null || Array.isArray(v)) return false;
  const entries = Object.entries(v as Record<string, unknown>);
  return entries.length <= 1000 && entries.every(([key, entry]) => {
    if (!CHARACTER_KEY.test(key) || typeof entry !== "object" || entry === null) return false;
    const { at, name } = entry as { at?: unknown; name?: unknown };
    return typeof at === "number" && Number.isFinite(at) && at > 0 && typeof name === "string" && name.length <= 80;
  });
}

const hour = (v: unknown): boolean => typeof v === "number" && Number.isInteger(v) && v >= -1 && v <= 23;

type Validator<K extends keyof Settings> = (value: unknown) => value is Settings[K];

const VALIDATORS: { [K in keyof Settings]: Validator<K> } = {
  theme: (v): v is Settings["theme"] => v === "light" || v === "dark",
  language: (v): v is Settings["language"] => isLanguage(v),
  wowRoot: (v): v is string => typeof v === "string" && v.length <= 1024 && !v.includes("\0"),
  communityShare: (v): v is boolean => typeof v === "boolean",
  communityPrices: (v): v is boolean => typeof v === "boolean",
  writeDataAddon: (v): v is boolean => typeof v === "boolean",
  retentionDays: (v): v is number => typeof v === "number" && Number.isInteger(v) && v >= 0 && v <= 36_500,
  alertsEnabled: (v): v is boolean => typeof v === "boolean",
  quietStart: (v): v is number => hour(v),
  quietEnd: (v): v is number => hour(v),
  maxAlertsPerHour: (v): v is number => typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 120,
  runInBackground: (v): v is boolean => typeof v === "boolean",
  startWithWindows: (v): v is boolean => typeof v === "boolean",
  server: (v): v is string => typeof v === "string" && v.length <= 300 && !v.includes("\0"),
  onboardingDone: (v): v is boolean => typeof v === "boolean",
  cloudBackup: (v): v is boolean => typeof v === "boolean",
  addonAutoUpdate: (v): v is boolean => typeof v === "boolean",
  hiddenFolders: (v): v is string[] => Array.isArray(v) && v.length <= 20 && v.every((f) => typeof f === "string" && FOLDER_NAME.test(f)),
  forgottenCharacters: (v): v is Settings["forgottenCharacters"] => isForgotten(v),
  hourlyClock: (v): v is Settings["hourlyClock"] => v === "pc" || v === "realm",
  // Any object: readGoblinSettings keeps its good parts.
  goblin: (v): v is GoblinSettings => typeof v === "object" && v !== null && !Array.isArray(v),
};

export class SettingsError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "SettingsError";
  }
}

export class SettingsStore {
  private readonly db: Database;
  private readonly now: () => number;

  constructor(db: Database, now: () => number = Date.now) {
    this.db = db;
    this.now = now;
  }

  /** Every setting: the saved value when it is valid, else the default. */
  all(): Settings {
    const settings: Settings = { ...DEFAULT_SETTINGS, goblin: readGoblinSettings(undefined) };
    const rows = this.db.prepare("SELECT key, value FROM settings").all() as Array<{ key: string; value: string }>;
    for (const row of rows) {
      if (!Object.hasOwn(VALIDATORS, row.key)) continue;
      const key = row.key as keyof Settings;
      try {
        const value: unknown = JSON.parse(row.value);
        if (VALIDATORS[key](value)) {
          (settings as unknown as Record<string, unknown>)[key] = key === "goblin" ? readGoblinSettings(value) : value;
        }
      } catch {
        // A broken value falls back to the default.
      }
    }
    for (const key of ALWAYS_ON) settings[key] = true;
    return settings;
  }

  /** True when the setting was saved once (not the default). */
  has(key: keyof Settings): boolean {
    return this.db.prepare("SELECT 1 FROM settings WHERE key = ?").get(key) !== undefined;
  }

  set<K extends keyof Settings>(key: K, value: unknown): Settings {
    if (!Object.hasOwn(VALIDATORS, key)) {
      throw new SettingsError(`unknown setting ${String(key)}`);
    }
    if (!VALIDATORS[key](value)) {
      throw new SettingsError(`invalid value for ${String(key)}`);
    }
    if (key === "goblin") value = readGoblinSettings(value);
    this.db.prepare(
      "INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?) " +
        "ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
    ).run(key, JSON.stringify(value), this.now());
    return this.all();
  }
}
