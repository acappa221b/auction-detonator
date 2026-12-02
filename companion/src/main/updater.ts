/**
 * Updates the app by itself. The release workflow puts the newest installer and a small
 * latest.json in the public "updates/companion/" folder of the project's Firebase Storage
 * (anyone may read it; only the release workflow writes it).
 *
 * Every few hours (and at start): read latest.json -> a newer version? -> download the installer
 * in the background -> check its size and SHA-512 -> "ready". Then "Restart now" installs it at
 * once (silent install, the app starts again), or it installs at the next start of the app.
 * In development (not packaged) nothing runs.
 *
 * Windows never installs while the app closes (15/11/2026, a player had to install the app again
 * every day): the installer first takes the old version out and then puts the new one in, and a PC
 * turned off right after the app closed stopped it in the middle. The app was gone. Now the
 * downloaded installer waits in the download folder, and the next start runs it (installAtStart):
 * the player just opened the app, the PC is not going off. latest.json is read again first, so the
 * file is checked against the server's SHA-512, never against a note on the disk. One try per
 * version (ATTEMPT_FILE): an install that did not work is never tried again by itself.
 *
 * Downloads (03/11/2026): from the Cloudflare copy of the folder first (cdn.ts: free downloads),
 * Firebase when it fails. On Windows, when the installer of the running version is still in the
 * download folder, only the pieces that changed are downloaded (blockmap.ts); the result is checked
 * like a full download, and anything odd falls back to the full installer.
 *
 * Linux: the app is one AppImage file. latest.json keeps the Windows fields (old Windows apps read
 * only those) and has a "linux" part with the AppImage. The checked file replaces the running
 * AppImage (APPIMAGE): a temporary file next to it, made executable, then renamed over it. Not
 * running as an AppImage (no APPIMAGE): no updates.
 */
import { createHash } from "node:crypto";
import {
  accessSync, chmodSync, constants, copyFileSync, createWriteStream, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync,
  writeFileSync,
} from "node:fs";
import { basename, dirname, join } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import type { UpdateStatus } from "../common/api";
import { buildFromPieces, MAX_BLOCKMAP, planUpdate, readBlockMap } from "./blockmap";
import { cdnUrl, downloadSource, fetchFirst, UPDATES_CDN } from "./cdn";
import { readCapped } from "./net";
import type { FetchFn } from "./cloud/client";
import type { Logger } from "./logger";

export interface UpdateInfo {
  version: string;
  file: string;
  size: number;
  /** Hex SHA-512 of the installer. */
  sha512: string;
  date?: string;
  notes?: string;
}

/** The "linux" part of latest.json: the AppImage of the same version. */
export interface LinuxUpdate {
  file: string;
  size: number;
  sha512: string;
}

export const UPDATE_FOLDER = "updates/companion";

/** The public URL of a file in the update folder (Firebase Storage REST download). */
export function updateUrl(bucket: string, file: string, emulator?: string): string {
  const base = emulator ?? "https://firebasestorage.googleapis.com";
  return `${base}/v0/b/${bucket}/o/${encodeURIComponent(`${UPDATE_FOLDER}/${file}`)}?alt=media`;
}

/** The Windows installer of a version (the release workflow's name). */
export function installerName(version: string): string {
  return `AuctionDetonator-Companion-Setup-${version}.exe`;
}

/** The note of the install a start of the app began (in the download folder): the version and when. */
export const ATTEMPT_FILE = "install-attempt.json";

/** The quiet installer needs about this long: a start of the app in this time leaves it alone. */
export const INSTALL_TIME_MS = 60_000;

export interface InstallAttempt {
  version: string;
  at: number;
}

export function readAttempt(dir: string): InstallAttempt | null {
  try {
    const v = JSON.parse(readFileSync(join(dir, ATTEMPT_FILE), "utf8")) as Partial<InstallAttempt> | null;
    if (!v || typeof v.version !== "string" || !/^\d+\.\d+\.\d+$/.test(v.version) || typeof v.at !== "number") return null;
    return { version: v.version, at: v.at };
  } catch {
    return null;
  }
}

/**
 * True while the installer a start began a moment ago is (most likely) still at work: the app is
 * still the old version and the note is fresh. An app that opens now would hold the files the
 * installer replaces, so this start must end at once (the installer opens the new version).
 */
export function installRunning(dir: string, current: string, now: number = Date.now()): boolean {
  const attempt = readAttempt(dir);
  return attempt !== null && compareVersions(attempt.version, current) > 0 && Math.abs(now - attempt.at) < INSTALL_TIME_MS;
}

/** A test server for updates must be on this PC: a variable can never send updates elsewhere. */
export function localTestHost(value: string | undefined): string | undefined {
  if (!value) return undefined;
  try {
    const url = new URL(value);
    return url.protocol === "http:" && ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname) ? url.origin : undefined;
  } catch {
    return undefined;
  }
}

/** -1, 0 or 1. Only the x.y.z numbers count. */
export function compareVersions(a: string, b: string): number {
  const pa = a.split(/[.-]/).slice(0, 3).map((n) => Number.parseInt(n, 10) || 0);
  const pb = b.split(/[.-]/).slice(0, 3).map((n) => Number.parseInt(n, 10) || 0);
  for (let i = 0; i < 3; i++) {
    if ((pa[i] ?? 0) !== (pb[i] ?? 0)) return (pa[i] ?? 0) > (pb[i] ?? 0) ? 1 : -1;
  }
  return 0;
}

export function readUpdateInfo(value: unknown): UpdateInfo | null {
  const v = value as Partial<UpdateInfo> | null;
  if (!v || typeof v.version !== "string" || !/^\d+\.\d+\.\d+$/.test(v.version)) return null;
  if (typeof v.file !== "string" || !/^[A-Za-z0-9._-]+\.exe$/.test(v.file)) return null;
  if (typeof v.size !== "number" || v.size <= 0 || v.size > 1024 * 1024 * 1024) return null;
  if (typeof v.sha512 !== "string" || !/^[0-9a-f]{128}$/.test(v.sha512)) return null;
  return { version: v.version, file: v.file, size: v.size, sha512: v.sha512, date: v.date, notes: v.notes };
}

/** The "linux" part of latest.json, or null when it is not there or not right. */
export function readLinuxUpdate(value: unknown): LinuxUpdate | null {
  const v = value as Partial<LinuxUpdate> | null;
  if (!v || typeof v !== "object") return null;
  if (typeof v.file !== "string" || !/^[A-Za-z0-9._-]+\.AppImage$/.test(v.file)) return null;
  if (typeof v.size !== "number" || v.size <= 0 || v.size > 1024 * 1024 * 1024) return null;
  if (typeof v.sha512 !== "string" || !/^[0-9a-f]{128}$/.test(v.sha512)) return null;
  return { file: v.file, size: v.size, sha512: v.sha512 };
}

/**
 * What this computer downloads from latest.json: the Windows installer, or the AppImage on Linux.
 * "none": no build for this system in it; "bad": not right (nothing is downloaded).
 */
export function updateFor(value: unknown, platform: NodeJS.Platform): UpdateInfo | "none" | "bad" {
  if (platform !== "linux") return readUpdateInfo(value) ?? "bad";
  const v = value as { version?: unknown; linux?: unknown; date?: string; notes?: string } | null;
  if (!v || typeof v.version !== "string" || !/^\d+\.\d+\.\d+$/.test(v.version)) return "bad";
  if (v.linux === undefined || v.linux === null) return "none";
  const linux = readLinuxUpdate(v.linux);
  return linux ? { version: v.version, ...linux, date: v.date, notes: v.notes } : "bad";
}

function fileMatches(path: string, info: { size: number; sha512: string }): boolean {
  const data = readFileSync(path);
  return data.length === info.size && createHash("sha512").update(data).digest("hex") === info.sha512;
}

/**
 * Puts a checked AppImage in the place of the running one: a temporary file in the same folder
 * (moved there, or copied when the folders are on different disks), checked again, made
 * executable, then renamed over the old file (one step on the same disk). The running app keeps
 * its open copy until it quits.
 */
export function replaceAppImage(downloaded: string, appImage: string, info: { size: number; sha512: string }): void {
  const temp = join(dirname(appImage), `.${basename(appImage)}.update`);
  rmSync(temp, { force: true });
  try {
    try {
      renameSync(downloaded, temp);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EXDEV") throw error;
      copyFileSync(downloaded, temp);
    }
    if (!fileMatches(temp, info)) throw new Error("AppImage: size or checksum does not match");
    chmodSync(temp, 0o755);
    renameSync(temp, appImage);
  } catch (error) {
    rmSync(temp, { force: true });
    throw error;
  }
  rmSync(downloaded, { force: true });
}

export interface UpdaterDeps {
  currentVersion: string;
  bucket: string;
  /** Where installers are downloaded. */
  dir: string;
  logger: Logger;
  fetchFn?: FetchFn;
  /** Starts the installer (detached) with these arguments (Windows). */
  run: (file: string, args: string[]) => void;
  /** Quits the app (after starting the installer). */
  quit: () => void;
  enabled: boolean;
  emulator?: string;
  /** The Cloudflare copy of the update folder (cdn.ts). Empty: Firebase only. Never with an emulator. */
  cdn?: string;
  /** False: never Firebase, only the Cloudflare copy (the 100% local mode, datamode.ts). Missing: true. */
  firebase?: () => boolean;
  /** The system (process.platform); tests set it. */
  platform?: NodeJS.Platform;
  /** Linux: the running AppImage (process.env.APPIMAGE). Without it the app does not update itself. */
  appImage?: string;
  /** Linux: starts this AppImage again when the app quits (app.relaunch). */
  relaunch?: (execPath: string) => void;
  /** Windows, at start: the installer of this version runs next (the app tells the player, then quits). */
  installing?: (version: string) => void | Promise<void>;
  /** The clock; tests set it. */
  now?: () => number;
}

const EVERY_MS = 6 * 3600 * 1000;

export class Updater {
  private status: UpdateStatus;
  private timer: NodeJS.Timeout | null = null;
  private ready: { file: string; version: string; size: number; sha512: string } | null = null;
  private installing = false;
  private busy = false;

  private readonly platform: NodeJS.Platform;
  private readonly enabled: boolean;

  constructor(private readonly deps: UpdaterDeps) {
    this.platform = deps.platform ?? process.platform;
    // Windows: the installer. Linux: only a running AppImage can be replaced. Other systems: none.
    this.enabled = deps.enabled && (this.platform === "linux" ? Boolean(deps.appImage) : this.platform === "win32");
    this.status = { state: this.enabled ? "idle" : "disabled", current: deps.currentVersion, version: null, percent: 0, error: null, checkedAt: null };
  }

  getStatus(): UpdateStatus {
    return { ...this.status };
  }

  start(onChange: (status: UpdateStatus) => void = () => undefined): void {
    this.onChange = onChange;
    if (!this.enabled) return;
    const first = setTimeout(() => void this.check(), 15_000);
    first.unref?.();
    this.timer = setInterval(() => void this.check(), EVERY_MS);
    this.timer.unref?.();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  private onChange: (status: UpdateStatus) => void = () => undefined;

  private set(patch: Partial<UpdateStatus>): void {
    this.status = { ...this.status, ...patch };
    this.onChange(this.getStatus());
  }

  /** Looks for a newer version and downloads it. Never throws. */
  async check(): Promise<UpdateStatus> {
    if (!this.enabled || this.busy || this.ready) return this.getStatus();
    this.busy = true;
    const fetchFn = this.deps.fetchFn ?? fetch;
    try {
      this.set({ state: "checking", error: null });
      const response = await this.fetchLatest(fetchFn, 30_000);
      if (response.status === 404) {
        this.set({ state: "none", checkedAt: Date.now() });
        return this.getStatus();
      }
      if (!response.ok) throw new Error(`latest.json: HTTP ${response.status}`);
      const info = updateFor(await response.json(), this.platform);
      if (info === "bad") throw new Error("latest.json: bad content");
      if (info === "none") {
        this.set({ state: "none", version: null, checkedAt: Date.now() }); // no build for this system yet
        return this.getStatus();
      }
      if (compareVersions(info.version, this.deps.currentVersion) <= 0) {
        this.set({ state: "none", version: null, checkedAt: Date.now() });
        return this.getStatus();
      }
      if (this.platform === "linux") this.checkWritable();
      this.deps.logger.info("update", "new version found", { version: info.version, from: downloadSource(response, this.deps.cdn ?? UPDATES_CDN) });
      this.set({ state: "downloading", version: info.version, percent: 0 });
      const file = await this.download(info, fetchFn);
      this.ready = { file, version: info.version, size: info.size, sha512: info.sha512 };
      this.set({ state: "ready", percent: 100, checkedAt: Date.now() });
      this.deps.logger.info("update", "ready to install", { version: info.version });
    } catch (error) {
      this.deps.logger.warn("update", "update not done", { error: (error as Error).message });
      this.set({ state: "error", error: (error as Error).message, checkedAt: Date.now() });
    } finally {
      this.busy = false;
    }
    return this.getStatus();
  }

  private fetchLatest(fetchFn: FetchFn, timeoutMs: number): Promise<Response> {
    return fetchFirst(fetchFn, [this.cdn("latest.json"), this.firebaseUrl("latest.json", this.deps.emulator)], {
      cache: "no-store",
      signal: AbortSignal.timeout(timeoutMs),
    });
  }

  /**
   * Windows: the version of a downloaded installer that waits for this start, or null. Only looks at
   * the download folder (no network): the newest installer there that is newer than the app, unless a
   * start already tried that version (it did not work: only "Restart now" tries again).
   */
  waiting(): string | null {
    if (!this.enabled || this.platform !== "win32") return null;
    const dir = this.deps.dir;
    const attempt = readAttempt(dir);
    if (attempt && compareVersions(attempt.version, this.deps.currentVersion) <= 0) {
      rmSync(join(dir, ATTEMPT_FILE), { force: true }); // that install worked: the note has done its job
    }
    let newest: string | null = null;
    try {
      for (const name of readdirSync(dir)) {
        const version = /^AuctionDetonator-Companion-Setup-(\d+\.\d+\.\d+)\.exe$/.exec(name)?.[1];
        if (version && compareVersions(version, this.deps.currentVersion) > 0 && (!newest || compareVersions(version, newest) > 0)) {
          newest = version;
        }
      }
    } catch {
      return null; // no download folder yet
    }
    if (!newest || (attempt && compareVersions(attempt.version, newest) >= 0)) return null;
    return newest;
  }

  /**
   * Windows, at the app's start: the version downloaded in an earlier run installs now, and the app
   * starts again by itself. True: the installer runs and the app quits. False: nothing waits, the
   * server could not be asked, or the file is not the newest version's (then the app opens as it is
   * and the usual check goes on). Never throws.
   */
  async installAtStart(): Promise<boolean> {
    if (this.waiting() === null || this.busy || this.installing || this.ready) return false;
    this.busy = true;
    try {
      const response = await this.fetchLatest(this.deps.fetchFn ?? fetch, 5_000);
      if (!response.ok) return false;
      const info = updateFor(await response.json(), this.platform);
      if (typeof info === "string" || compareVersions(info.version, this.deps.currentVersion) <= 0) return false;
      const file = join(this.deps.dir, info.file);
      if (!existsSync(file) || !this.matches(file, info)) return false; // an older download: the check gets the newest
      // The note first: without it nothing runs, so a failed install can never repeat at every start.
      writeFileSync(join(this.deps.dir, ATTEMPT_FILE), JSON.stringify({ version: info.version, at: (this.deps.now ?? Date.now)() }));
      this.ready = { file, version: info.version, size: info.size, sha512: info.sha512 };
      this.installing = true;
      this.set({ state: "ready", version: info.version, percent: 100, checkedAt: Date.now() });
      this.deps.logger.info("update", "installing at start", { version: info.version });
      await this.deps.installing?.(info.version);
      this.deps.run(file, ["/S", "--force-run"]);
      this.deps.quit();
      return true;
    } catch (error) {
      this.deps.logger.info("update", "not installed at start", { error: (error as Error).message });
      return false;
    } finally {
      this.busy = false;
    }
  }

  /** A file of the update folder on Firebase, or null in the 100% local mode (a local test server always). */
  private firebaseUrl(file: string, emulator?: string): string | null {
    if (!emulator && this.deps.firebase && !this.deps.firebase()) return null;
    return updateUrl(this.deps.bucket, file, emulator);
  }

  /** A file of the update folder on the Cloudflare copy, or null (none, or a local test server). */
  private cdn(file: string): string | null {
    if (this.deps.emulator) return null;
    return cdnUrl(`${UPDATE_FOLDER}/${file}`, this.deps.cdn ?? UPDATES_CDN);
  }

  private async download(info: UpdateInfo, fetchFn: FetchFn): Promise<string> {
    mkdirSync(this.deps.dir, { recursive: true });
    const target = join(this.deps.dir, info.file);
    if (existsSync(target) && this.matches(target, info)) return target; // downloaded before
    const temp = `${target}.part`;
    if (this.platform === "win32" && await this.downloadPieces(info, fetchFn, temp)) {
      renameSync(temp, target);
      this.forgetOldInstallers(info.file);
      return target;
    }
    const response = await fetchFirst(fetchFn, [this.cdn(info.file), this.firebaseUrl(info.file, this.deps.emulator)], {
      signal: AbortSignal.timeout(30 * 60_000),
    });
    if (!response.ok || !response.body) throw new Error(`installer: HTTP ${response.status}`);
    let received = 0;
    let lastPercent = -1;
    const body = Readable.fromWeb(response.body as never);
    body.on("data", (chunk: Buffer) => {
      received += chunk.length;
      const percent = Math.min(99, Math.floor((received / info.size) * 100));
      if (percent !== lastPercent && percent % 5 === 0) {
        lastPercent = percent;
        this.set({ percent });
      }
    });
    await pipeline(body, createWriteStream(temp));
    if (!this.matches(temp, info)) {
      rmSync(temp, { force: true });
      throw new Error("installer: size or checksum does not match");
    }
    renameSync(temp, target);
    this.forgetOldInstallers(info.file);
    this.deps.logger.info("update", "downloaded the whole installer", { bytes: info.size, from: downloadSource(response, this.deps.cdn ?? UPDATES_CDN) });
    return target;
  }

  /**
   * Windows: builds the new installer from the pieces of the running version's installer (kept in
   * the download folder by the last update) and downloads only the other pieces. False when it
   * cannot (then the whole installer is downloaded); never leaves a bad file behind.
   */
  private async downloadPieces(info: UpdateInfo, fetchFn: FetchFn, temp: string): Promise<boolean> {
    const oldFile = installerName(this.deps.currentVersion);
    const oldPath = join(this.deps.dir, oldFile);
    const url = this.cdn(info.file);
    if (!url || oldFile === info.file || !existsSync(oldPath)) return false;
    try {
      const [oldMap, newMap] = await Promise.all([oldFile, info.file].map(async (file) => {
        const response = await fetchFn(this.cdn(`${file}.blockmap`) as string, { signal: AbortSignal.timeout(60_000) });
        if (!response.ok) throw new Error(`blockmap: HTTP ${response.status}`);
        return readBlockMap(await readCapped(response, MAX_BLOCKMAP));
      }));
      const plan = planUpdate(oldMap, newMap);
      if (plan.size !== info.size) throw new Error("blockmap: wrong size");
      if (plan.download > info.size * 0.7) return false; // most of it changed: one plain download
      let received = 0;
      await buildFromPieces(fetchFn, url, oldPath, temp, plan.steps, (bytes) => {
        received += bytes;
        this.set({ percent: Math.min(99, Math.floor((received / Math.max(1, plan.download)) * 100)) });
      });
      if (!this.matches(temp, info)) throw new Error("pieces: size or checksum does not match");
      this.deps.logger.info("update", "downloaded only what changed", { bytes: plan.download, of: info.size, from: "cloudflare" });
      return true;
    } catch (error) {
      rmSync(temp, { force: true });
      this.deps.logger.info("update", "pieces not used, downloading it all", { error: (error as Error).message });
      return false;
    }
  }

  /** Keeps the new installer and the running version's one (the next update is built from it). */
  private forgetOldInstallers(keep: string): void {
    const current = installerName(this.deps.currentVersion);
    try {
      for (const name of readdirSync(this.deps.dir)) {
        if (/^AuctionDetonator-Companion-Setup-.+\.exe$/.test(name) && name !== keep && name !== current) {
          rmSync(join(this.deps.dir, name), { force: true });
        }
      }
    } catch {
      // Only tidying.
    }
  }

  private matches(path: string, info: UpdateInfo): boolean {
    return fileMatches(path, info);
  }

  /** Linux: the AppImage's folder must take the new file (a folder of root's cannot). */
  private checkWritable(): void {
    try {
      accessSync(dirname(this.deps.appImage ?? ""), constants.W_OK);
    } catch {
      throw new Error("the AppImage's folder cannot be written: download the new version from the site");
    }
  }

  /** Linux: the new AppImage takes the place of the running one. False when it could not. */
  private replaceLinux(): boolean {
    const ready = this.ready;
    const appImage = this.deps.appImage;
    if (!ready || !appImage) return false;
    try {
      replaceAppImage(ready.file, appImage, ready);
      return true;
    } catch (error) {
      this.deps.logger.warn("update", "AppImage not replaced", { error: (error as Error).message });
      this.ready = null;
      this.set({ state: "error", error: (error as Error).message, checkedAt: Date.now() });
      return false;
    }
  }

  /**
   * Windows: the installer is checked again (size and SHA-512) right before it runs, so a file
   * changed on the disk after the download never runs. False when it no longer matches.
   */
  private installerStillGood(): boolean {
    const ready = this.ready;
    if (!ready) return false;
    let good: boolean;
    try {
      good = fileMatches(ready.file, ready);
    } catch {
      good = false;
    }
    if (good) return true;
    this.deps.logger.warn("update", "installer changed on the disk: not run", { version: ready.version });
    this.ready = null;
    rmSync(ready.file, { force: true });
    this.set({ state: "error", error: "installer: size or checksum does not match", checkedAt: Date.now() });
    return false;
  }

  /** Installs the downloaded version now and starts the app again. */
  installNow(): boolean {
    if (!this.ready || this.installing) return false;
    this.installing = true;
    this.deps.logger.info("update", "installing now", { version: this.ready.version });
    if (this.platform === "linux") {
      if (!this.replaceLinux()) {
        this.installing = false;
        return false;
      }
      this.deps.relaunch?.(this.deps.appImage ?? "");
      this.deps.quit();
      return true;
    }
    if (!this.installerStillGood()) {
      this.installing = false;
      return false;
    }
    try {
      // A start of the app in the next minute leaves the installer alone (installRunning).
      writeFileSync(join(this.deps.dir, ATTEMPT_FILE), JSON.stringify({ version: this.ready.version, at: (this.deps.now ?? Date.now)() }));
    } catch {
      // The player asked for it: the install goes on without the note.
    }
    this.deps.run(this.ready.file, ["/S", "--force-run"]);
    this.deps.quit();
    return true;
  }

  /**
   * The app is closing. Linux: the new AppImage takes the place of the old one (one rename, safe).
   * Windows: nothing runs here. The installer takes the old version out before it puts the new one
   * in, and a PC turned off right after the app closed left no app at all. The downloaded installer
   * waits for the next start (installAtStart).
   */
  installOnQuit(): void {
    if (!this.ready || this.installing) return;
    if (this.platform !== "linux") {
      this.deps.logger.info("update", "the downloaded version installs at the next start", { version: this.ready.version });
      return;
    }
    this.installing = true;
    this.deps.logger.info("update", "installing on quit", { version: this.ready.version });
    this.replaceLinux();
  }
}
