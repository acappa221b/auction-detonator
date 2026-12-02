/**
 * The app opens only with a Google account and no conflict (header of packages/shared/src/license.ts).
 * Everything is free for everyone (owner's decision, 03/11/2026): the server answers "free" and
 * `cloud: true` to every Google account. The server still decides who may use the cloud (the cloud
 * copy, the phone, the community prices of the whole auction house, the Goblin Manager); the app
 * only asks and shows the answer.
 *
 * - No Google account on this PC: "signin" (the server is not even asked).
 * - The characters read from the addon go with the question, as hashes: a character belongs to one
 *   e-mail, so a new e-mail with the same characters may get "conflict".
 * - Without internet, the last answer still counts for 3 days. After that the cloud waits for the
 *   server, but the app stays open with the player's own data. The answer is kept encrypted by the
 *   system, like the account token.
 * - "offline" (locked) only when there is no usable answer at all: never asked on this PC, or
 *   another account's answer.
 * - Run from the source without the cloud keys: "dev" (the installed app always has the keys).
 * - 100% local (datamode.ts: no WoW account chose to share): "local". The app opens without a
 *   sign-in and the server is never asked; it only reads the scans of this PC.
 */
import { createHash } from "node:crypto";
import { CHARACTER_HASH_PREFIX, cloudAllowed, signedIn, type LicenseAnswer } from "@apedo/shared";
import type { LicenseState } from "../common/api";
import type { DataMode } from "@apedo/shared";
import type { CloudClient, TokenStore } from "./cloud/client";
import type { Logger } from "./logger";

export const OFFLINE_GRACE_MS = 3 * 86_400_000;
/** The server's clock may be a little ahead of the PC's; a saved answer further in the future is stale. */
const CLOCK_SKEW_MS = 10 * 60_000;
/** A saved answer too old for the cloud, or dated in the future (a moved clock or an edited file). */
const staleCheck = (checkedAt: number, now: number): boolean =>
  now - checkedAt > OFFLINE_GRACE_MS || checkedAt - now > CLOCK_SKEW_MS;
export const CHECK_EVERY_MS = 6 * 3_600_000;

export function characterHash(key: string): string {
  return createHash("sha256").update(CHARACTER_HASH_PREFIX + key).digest("hex");
}

export interface LicenseDeps {
  cloud: CloudClient | null;
  googleAvailable: boolean;
  supportEmail?: string | null;
  /** Where the last answer is kept (encrypted). */
  cache: TokenStore;
  /** The game ids of the characters read so far (Player-4618-...). */
  characters: () => string[];
  logger: Logger;
  appVersion: string;
  now?: () => number;
  /** Tests and the UI harness: a fixed answer, never asked to the server. Ignored in the installed app. */
  fake?: LicenseState["status"] | null;
  /** The e-mail of the fake answer (the harness opens the team's screens with one of theirs). */
  fakeEmail?: string | null;
  /** No cloud keys and run from the source. */
  dev?: boolean;
  /** Shared or 100% local (datamode.ts). Anything but "shared" is the local mode. Missing: shared. */
  mode?: () => DataMode;
  onChange?: (state: LicenseState) => void;
}

/** What a fake answer (tests, the UI harness) looks like, so each screen shows real-looking words. */
const FAKE_DETAILS: Partial<Record<LicenseState["status"], Partial<LicenseState>>> = {
  free: { email: "jogador@gmail.com", name: "Jogador Teste" },
  conflict: { email: "outro.email@gmail.com", conflicts: 2, ownerHint: "j***@gmail.com" },
  offline: { email: "jogador@gmail.com" },
};

const EMPTY = { email: null, name: null, conflicts: 0, ownerHint: null, checkedAt: null, fromCache: false };

/** What the server said, without anything else it sent (an older server sends more fields). */
function fromAnswer(answer: LicenseAnswer): Partial<LicenseState> {
  return {
    email: answer.email ?? null,
    conflicts: Number(answer.conflicts) || 0,
    ownerHint: answer.ownerHint ?? null,
    checkedAt: answer.checkedAt,
  };
}

export class LicenseService {
  private current: LicenseState;
  private readonly now: () => number;
  private lastCharacters = "";
  private running: Promise<LicenseState> | null = null;

  constructor(private readonly deps: LicenseDeps) {
    this.now = deps.now ?? Date.now;
    this.current = this.initial();
  }

  /** The state of a status; `serverCloud` is what the server said about the cloud (cloudAllowed). */
  private base(status: LicenseState["status"], extra: Partial<LicenseState> = {}, serverCloud?: boolean): LicenseState {
    const auth = this.deps.cloud?.auth.status();
    const google = auth?.provider === "google";
    // The door: a Google account without a conflict (or the dev build, or the 100% local mode).
    const allowed = status === "dev" || status === "local" || (status !== "checking" && status !== "offline" && signedIn({ status }));
    return {
      ...EMPTY,
      email: google ? auth?.email ?? null : null,
      name: google ? auth?.name ?? null : null,
      googleAvailable: this.deps.googleAvailable,
      supportEmail: this.deps.supportEmail || null,
      ...extra,
      status,
      allowed,
      cloud: status === "dev" || (status !== "local" && allowed && cloudAllowed({ status, cloud: serverCloud })),
    };
  }

  private initial(): LicenseState {
    if (this.deps.fake) {
      const details = FAKE_DETAILS[this.deps.fake] ?? {};
      return this.base(this.deps.fake, this.deps.fakeEmail ? { ...details, email: this.deps.fakeEmail } : details, true);
    }
    if (this.local()) return this.base("local");
    if (this.deps.dev) return this.base("dev");
    if (!this.hasGoogle()) return this.base("signin");
    // The last answer, while the server is asked again: the app opens at once.
    return this.cached() ?? this.base("checking");
  }

  /** 100% local: no WoW account chose to share (a fake answer of the harness wins). */
  private local(): boolean {
    return !this.deps.fake && this.deps.mode !== undefined && this.deps.mode() !== "shared";
  }

  /**
   * The addon's answer may have changed (a file was read): local now, or ask the server (it may be
   * shared now). Only when it changed.
   */
  async modeChanged(): Promise<LicenseState> {
    const local = this.local();
    if (local === (this.current.status === "local")) return this.current;
    if (local) return this.set(this.base("local"));
    this.set(this.initial());
    return this.check();
  }

  private hasGoogle(): boolean {
    return this.deps.cloud?.auth.status().provider === "google";
  }

  /**
   * The state now. A saved answer older than 3 days (no internet) turns the cloud off at once (not
   * at the next server check, up to 6 hours later): the app stays open with the player's own data.
   */
  state(): LicenseState {
    const c = this.current;
    if (!c.cloud || c.status === "dev" || c.status === "local" || this.deps.fake) return c;
    if (c.fromCache && c.checkedAt != null && staleCheck(c.checkedAt, this.now())) {
      return this.set({ ...c, cloud: false });
    }
    return c;
  }

  private set(state: LicenseState): LicenseState {
    const changed = JSON.stringify(state) !== JSON.stringify(this.current);
    this.current = state;
    if (changed) this.deps.onChange?.(state);
    return state;
  }

  /**
   * The last answer of this account, else null. Older than 3 days, it still opens the app, without
   * the cloud (never a lock: only a conflict or no answer locks).
   */
  private cached(): LicenseState | null {
    let answer: LicenseAnswer | null;
    try {
      const text = this.deps.cache.load();
      answer = text ? (JSON.parse(text) as LicenseAnswer) : null;
    } catch {
      answer = null;
    }
    if (!answer || typeof answer.checkedAt !== "number" || typeof answer.status !== "string") return null;
    const email = this.deps.cloud?.auth.status().email?.toLowerCase() ?? null;
    if (!email || answer.email !== email) return null; // another account signed in since
    const old = staleCheck(answer.checkedAt, this.now());
    return this.base(answer.status, { ...fromAnswer(answer), fromCache: true }, old ? false : answer.cloud);
  }

  /** Asks the server (one question at a time). */
  check(): Promise<LicenseState> {
    if (!this.running) {
      this.running = this.ask().finally(() => {
        this.running = null;
      });
    }
    return this.running;
  }

  /** New characters were read: ask again only when the list changed. */
  async charactersChanged(): Promise<void> {
    const list = this.deps.characters().filter((k) => k.startsWith("Player-")).sort().join(",");
    if (list !== this.lastCharacters) await this.check();
  }

  private async ask(): Promise<LicenseState> {
    const { cloud, logger } = this.deps;
    if (this.deps.fake) return this.current;
    if (this.local()) return this.set(this.base("local")); // never asks the server
    if (this.deps.dev) return this.set(this.base("dev"));
    if (!cloud || !this.hasGoogle()) return this.set(this.base("signin"));
    const characters = this.deps.characters().filter((k) => k.startsWith("Player-"));
    try {
      if (this.current.status !== "checking" && !this.current.allowed) this.set(this.base("checking"));
      const answer = await cloud.callFunction<LicenseAnswer>("license", {
        characters: characters.map(characterHash),
        appVersion: this.deps.appVersion,
      });
      this.lastCharacters = [...characters].sort().join(",");
      // The server changed the account's pass: the next cloud call takes a new token that carries it.
      if (answer.passChanged) cloud.auth.forget();
      this.deps.cache.save(JSON.stringify(answer));
      logger.info("license", "checked", { status: answer.status, characters: characters.length });
      return this.set(this.base(answer.status, fromAnswer(answer), answer.cloud));
    } catch (error) {
      logger.warn("license", "not checked", { error: (error as Error).message });
      return this.set(this.cached() ?? this.base("offline"));
    }
  }

  /** The Google account left this PC: lock, and forget the last answer. */
  signedOut(): LicenseState {
    this.deps.cache.save(null);
    this.lastCharacters = "";
    if (this.local()) return this.set(this.base("local"));
    return this.set(this.base(this.deps.fake ?? (this.deps.dev ? "dev" : "signin")));
  }
}
