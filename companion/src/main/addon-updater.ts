/**
 * Keeps the Auction Detonator addon up to date in every game folder it works in: WoW: Forever, TBC
 * Anniversary and Classic Era (owner's decision of 29/10/2026). The addon release (tag v*) puts the
 * packaged addon in the public "updates/addon/" folder (.github/scripts/publish-addon-update.cjs);
 * here: read latest.json -> newer than the installed "## Version"? -> download -> check size and
 * SHA-512 -> the package has the TOC of that game? -> write the new folder next to the old one ->
 * swap them (the old one is kept until the swap worked). The game takes it on the next /reload. The
 * check runs a few seconds after the app opens and every 6 hours; with the automatic update on it
 * installs at once, also into a game folder of those games that has no addon yet.
 *
 * Downloads (03/11/2026): from the Cloudflare copy of the folder first (cdn.ts), Firebase when it
 * fails. A latest.json with a "manifest" lists every file with its SHA-256: the files already on the
 * PC (in any installed copy) are reused and only the changed ones are downloaded; anything odd, and
 * the whole package is downloaded as before.
 *
 * Only Interface\AddOns\AuctionDetonator is ever written, and only file names of the safe form.
 * The folders of the old name (before 26/10/2026) are removed: see removeOldFolders.
 */
import { createHash } from "node:crypto";
import { existsSync, lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { gunzipSync } from "node:zlib";
import type { AddonGame, AddonPlace, AddonUpdateStatus, GameKind } from "../common/api";
import { cdnUrl, downloadSource, fetchFirst, UPDATES_CDN } from "./cdn";
import type { FetchFn } from "./cloud/client";
import type { Logger } from "./logger";
import { readCapped, TooBigError } from "./net";
import { findPath } from "./wow";

export const ADDON_UPDATE_FOLDER = "updates/addon";
const MAX_PACKAGE = 64 * 1024 * 1024;
const MAX_FILES = 2000;
const SAFE_PATH = /^[A-Za-z0-9_][A-Za-z0-9 _.()-]*(\/[A-Za-z0-9_][A-Za-z0-9 _.()-]*)*$/;
const VERSION = /^\d+\.\d+\.\d+(-[A-Za-z0-9.]+)?$/;

/** The games the addon works in, and the TOC each one loads (the game picks it by its name). */
export const ADDON_TOC_OF: Partial<Record<GameKind, string>> = {
  forever: "AuctionDetonator.toc",
  tbc: "AuctionDetonator_TBC.toc",
  era: "AuctionDetonator_Vanilla.toc",
};
const ADDON_GAMES = Object.keys(ADDON_TOC_OF) as AddonGame[];

export interface AddonUpdateInfo {
  version: string;
  file: string;
  size: number;
  sha512: string;
  notes?: string;
  /** The games of this version (from its TOCs). Missing in a latest.json before 29/10/2026. */
  games?: AddonGame[];
  /** The list of the package's files with their SHA-256 (03/11/2026): only changed files are downloaded. */
  manifest?: { file: string; size: number; sha512: string };
}

/** A manifest's files: path -> SHA-256 and size. */
export interface AddonManifest {
  version: string;
  files: Map<string, { sha256: string; size: number }>;
}

export function addonUpdateUrl(bucket: string, file: string, emulator?: string): string {
  const base = emulator ?? "https://firebasestorage.googleapis.com";
  return `${base}/v0/b/${bucket}/o/${encodeURIComponent(`${ADDON_UPDATE_FOLDER}/${file}`)}?alt=media`;
}

export function readAddonUpdateInfo(value: unknown): AddonUpdateInfo | null {
  const v = value as Partial<AddonUpdateInfo> | null;
  if (!v || typeof v.version !== "string" || !VERSION.test(v.version)) return null;
  if (typeof v.file !== "string" || !/^AuctionDetonator-[A-Za-z0-9.-]+\.json\.gz$/.test(v.file)) return null;
  if (typeof v.size !== "number" || v.size <= 0 || v.size > MAX_PACKAGE) return null;
  if (typeof v.sha512 !== "string" || !/^[0-9a-f]{128}$/.test(v.sha512)) return null;
  const games = Array.isArray(v.games) ? ADDON_GAMES.filter((g) => v.games!.includes(g)) : undefined;
  const m = v.manifest as Partial<NonNullable<AddonUpdateInfo["manifest"]>> | undefined;
  const manifest = m && typeof m.file === "string" && /^AuctionDetonator-[A-Za-z0-9.-]+\.files\.json\.gz$/.test(m.file)
    && typeof m.size === "number" && m.size > 0 && m.size <= MAX_PACKAGE && typeof m.sha512 === "string" && /^[0-9a-f]{128}$/.test(m.sha512)
    ? { file: m.file, size: m.size, sha512: m.sha512 } : undefined;
  return {
    version: v.version, file: v.file, size: v.size, sha512: v.sha512, notes: typeof v.notes === "string" ? v.notes : undefined, games, manifest,
  };
}

/** Reads a manifest (gzip JSON), checked: safe names, SHA-256 and sizes, at most MAX_FILES. */
export function readManifest(data: Buffer): AddonManifest {
  const parsed = JSON.parse(gunzipSync(data, { maxOutputLength: MAX_PACKAGE }).toString("utf8")) as {
    v?: number; name?: string; version?: string; files?: Record<string, unknown>;
  };
  if (parsed.v !== 1 || parsed.name !== "AuctionDetonator" || typeof parsed.version !== "string" || !VERSION.test(parsed.version)) {
    throw new Error("not an addon manifest");
  }
  const entries = Object.entries(parsed.files ?? {});
  if (entries.length === 0 || entries.length > MAX_FILES) throw new Error("bad file count");
  const files = new Map<string, { sha256: string; size: number }>();
  let total = 0;
  for (const [path, value] of entries) {
    const [sha256, size] = Array.isArray(value) ? (value as unknown[]) : [];
    if (!SAFE_PATH.test(path) || path.split("/").some((p) => p === "." || p === "..")
      || typeof sha256 !== "string" || !/^[0-9a-f]{64}$/.test(sha256) || typeof size !== "number" || !Number.isInteger(size) || size < 0) {
      throw new Error(`unsafe file ${path}`);
    }
    total += size;
    files.set(path, { sha256, size });
  }
  if (total > MAX_PACKAGE * 2 || !files.has("AuctionDetonator.toc")) throw new Error("bad manifest");
  return { version: parsed.version, files };
}

/**
 * -1, 0 or 1 for addon versions ("0.9.4-beta", "v0.9.4", "1.0.0"). The numbers first; with the same
 * numbers a release beats a pre-release ("0.9.4" > "0.9.4-beta").
 */
export function compareAddonVersions(a: string, b: string): number {
  const parse = (v: string): { n: number[]; pre: string } => {
    const [main, ...pre] = v.replace(/^v/, "").split("-");
    return { n: main.split(".").map((x) => Number.parseInt(x, 10) || 0), pre: pre.join("-") };
  };
  const pa = parse(a);
  const pb = parse(b);
  for (let i = 0; i < 3; i++) {
    const x = pa.n[i] ?? 0;
    const y = pb.n[i] ?? 0;
    if (x !== y) return x > y ? 1 : -1;
  }
  if (pa.pre === pb.pre) return 0;
  if (!pa.pre) return 1;
  if (!pb.pre) return -1;
  return pa.pre > pb.pre ? 1 : -1;
}

/** The installed version ("## Version:" of the TOC), or null. "@project-version@" (a dev copy) is null. */
export function installedAddonVersion(addonDir: string): string | null {
  try {
    const toc = readFileSync(join(addonDir, "AuctionDetonator.toc"), "utf8");
    const match = /^## Version:\s*(\S+)\s*$/m.exec(toc);
    const version = match?.[1]?.replace(/^v/, "") ?? null;
    return version && VERSION.test(version) ? version : null;
  } catch {
    return null;
  }
}

/** The files of a package, checked: safe names, base64 content, at most MAX_FILES. */
export function readPackage(data: Buffer): { version: string; files: Map<string, Buffer> } {
  const parsed = JSON.parse(gunzipSync(data, { maxOutputLength: MAX_PACKAGE * 2 }).toString("utf8")) as {
    v?: number; name?: string; version?: string; files?: Record<string, string>;
  };
  if (parsed.v !== 1 || parsed.name !== "AuctionDetonator" || typeof parsed.version !== "string" || !VERSION.test(parsed.version)) {
    throw new Error("not an addon package");
  }
  const entries = Object.entries(parsed.files ?? {});
  if (entries.length === 0 || entries.length > MAX_FILES) throw new Error("bad file count");
  const files = new Map<string, Buffer>();
  for (const [path, base64] of entries) {
    if (!SAFE_PATH.test(path) || path.split("/").some((p) => p === "." || p === "..") || typeof base64 !== "string") {
      throw new Error(`unsafe file ${path}`);
    }
    files.set(path, Buffer.from(base64, "base64"));
  }
  if (!files.has("AuctionDetonator.toc")) throw new Error("no TOC");
  return { version: parsed.version, files };
}

/** The folders of this addon and of its data addon before the new name (26/10/2026). */
export const OLD_FOLDERS = ["Auctionatorpedo", "AuctionatorpedoData"];

/**
 * Removes the old folders of our own addon from an AddOns folder (two copies would both run).
 * Only a real folder with our own TOC ("## Title: AuctionaTorpedo..." or "Auction Detonator..."):
 * never a link (a developer's copy) and never someone else's folder. Returns what was removed.
 */
export function removeOldFolders(addonsDir: string, names: string[] = OLD_FOLDERS): string[] {
  const removed: string[] = [];
  for (const name of names) {
    const dir = join(addonsDir, name);
    try {
      if (lstatSync(dir).isSymbolicLink()) continue;
      const toc = readFileSync(join(dir, `${name}.toc`), "utf8");
      if (!/^## Title:\s*(AuctionaTorpedo|Auction Detonator)/m.test(toc)) continue;
      rmSync(dir, { recursive: true, force: true });
      removed.push(name);
    } catch {
      // Not there, or not ours: leave it.
    }
  }
  return removed;
}

/** Writes a package into AddOns\AuctionDetonator: the new folder first, then the swap. */
export function installPackage(addonsDir: string, files: Map<string, Buffer>): void {
  const target = join(addonsDir, "AuctionDetonator");
  const fresh = join(addonsDir, "AuctionDetonator.new");
  const old = join(addonsDir, "AuctionDetonator.old");
  rmSync(fresh, { recursive: true, force: true });
  for (const [path, content] of files) {
    const full = join(fresh, ...path.split("/"));
    mkdirSync(dirname(full), { recursive: true });
    writeFileSync(full, content);
  }
  rmSync(old, { recursive: true, force: true });
  if (existsSync(target)) renameSync(target, old);
  try {
    renameSync(fresh, target);
  } catch (error) {
    if (existsSync(old) && !existsSync(target)) renameSync(old, target); // put the old one back
    throw error;
  }
  rmSync(old, { recursive: true, force: true });
  removeOldFolders(addonsDir);
}

export interface AddonUpdaterDeps {
  bucket: string;
  logger: Logger;
  /** Every game folder of this PC the addon works in, on every WoW install (wow.ts addonPlaces). */
  places: () => AddonPlace[];
  /** May this app write the addon at all (the installed app, or a local test host). */
  allowed: () => boolean;
  /** Install by itself after a check (only over an older copy; a new folder waits for the button). */
  auto: () => boolean;
  fetchFn?: FetchFn;
  emulator?: string;
  /** The Cloudflare copy of the update folder (cdn.ts). Empty: Firebase only. Never with an emulator. */
  cdn?: string;
  /** False: never Firebase, only the Cloudflare copy (the 100% local mode, datamode.ts). Missing: true. */
  firebase?: () => boolean;
  onChange?: (status: AddonUpdateStatus) => void;
  /** The addon went into these folders: the window asks for a /reload. */
  onInstalled?: (folders: string[]) => void;
}

const EVERY_MS = 6 * 3600 * 1000;

interface Installed {
  /** The game folder (its full path) and its name. */
  path: string;
  root: string;
  folder: string;
  game: AddonGame;
  version: string | null;
  dev: boolean;
  present: boolean;
  hidden: boolean;
}

/**
 * Works like the CurseForge app: a check finds the newest version and the folders that need it (an
 * older copy, or a WoW: Forever, TBC or Classic Era folder without the addon); install() puts it
 * there. A copy from the source (no version: a developer's junction) is never touched.
 */
export class AddonUpdater {
  private latest: AddonUpdateInfo | null = null;
  private checkedAt: number | null = null;
  private error: string | null = null;
  private timer: NodeJS.Timeout | null = null;
  private checking = false;
  private installing = false;
  /** The games a downloaded version turned out not to work in (its package has no TOC for them). */
  private notFor: { version: string; games: Set<AddonGame> } = { version: "", games: new Set() };

  constructor(private readonly deps: AddonUpdaterDeps) {}

  getStatus(): AddonUpdateStatus {
    const installed = this.installed();
    return {
      latest: this.latest?.version ?? null,
      installed: installed.map(({ folder, path, root, game, version, dev, hidden }) => ({ folder, path, root, game, version, dev, hidden })),
      targets: this.targets(installed).filter((t) => !t.hidden).map((t) => t.path),
      busy: this.installing,
      checkedAt: this.checkedAt,
      error: this.error,
    };
  }

  private installed(): Installed[] {
    // Every game folder the addon works in, on every install. A beta or PTR folder never is one.
    return this.deps.places().map((p) => {
      const version = p.addonInstalled ? installedAddonVersion(findPath(p.path, "Interface", "AddOns", "AuctionDetonator")) : null;
      return { path: p.path, root: p.root, folder: p.folder, game: p.game, version, dev: p.addonInstalled && version === null, present: p.addonInstalled, hidden: p.hidden };
    });
  }

  /**
   * Where the newest version goes: older released copies, and folders with none, of the games that
   * version works in. Without the list (an older latest.json) the package itself tells at install.
   */
  private targets(installed: Installed[] = this.installed()): Installed[] {
    const latest = this.latest;
    if (!latest) return [];
    const skip = this.notFor.version === latest.version ? this.notFor.games : new Set<AddonGame>();
    return installed.filter((i) => (!latest.games || latest.games.includes(i.game)) && !skip.has(i.game)
      && (i.present ? i.version !== null && compareAddonVersions(latest.version, i.version) > 0 : true));
  }

  private changed(): AddonUpdateStatus {
    const status = this.getStatus();
    this.deps.onChange?.(status);
    return status;
  }

  start(): void {
    const first = setTimeout(() => void this.check(), 5_000); // soon after the app opens
    first.unref?.();
    this.timer = setInterval(() => void this.check(), EVERY_MS);
    this.timer.unref?.();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  /** Reads latest.json; with the auto option on, installs into every folder that needs it at once. */
  async check(): Promise<AddonUpdateStatus> {
    if (this.checking) return this.getStatus();
    this.checking = true;
    const fetchFn = this.deps.fetchFn ?? fetch;
    try {
      const response = await fetchFirst(fetchFn, [this.cdn("latest.json"), this.firebaseUrl("latest.json", this.deps.emulator)],
        { cache: "no-store", signal: AbortSignal.timeout(30_000) });
      if (response.status === 404) {
        this.latest = null;
      } else {
        if (!response.ok) throw new Error(`latest.json: HTTP ${response.status}`);
        const info = readAddonUpdateInfo(await response.json());
        if (!info) throw new Error("latest.json: unreadable");
        this.latest = info;
      }
      this.error = null;
    } catch (error) {
      this.error = (error as Error).message.slice(0, 200);
      this.deps.logger.warn("addon-update", "check failed", { error: (error as Error).message });
    } finally {
      this.checkedAt = Date.now();
      this.checking = false;
    }
    if (!this.error && this.deps.auto() && this.targets().some((t) => !t.hidden)) await this.install();
    return this.changed();
  }

  /**
   * Downloads the newest version (size and SHA-512 checked) and installs it into every folder that
   * needs it (never a removed one), when the package has the TOC of that folder's game. With `paths`
   * (the button of one game): only those folders, also a removed one or a copy already up to date.
   * Returns the folders done.
   */
  async install(paths?: string[]): Promise<string[]> {
    if (this.installing || !this.deps.allowed()) return [];
    if (!this.latest) await this.check();
    const info = this.latest;
    const wanted = paths ? new Set(paths.map((p) => p.toLowerCase())) : null;
    const targets = wanted
      ? this.installed().filter((i) => wanted.has(i.path.toLowerCase()) && !i.dev && (!info?.games || info.games.includes(i.game)))
      : this.targets().filter((t) => !t.hidden);
    if (!info || targets.length === 0) return [];
    this.installing = true;
    this.changed();
    const done: string[] = [];
    const fetchFn = this.deps.fetchFn ?? fetch;
    try {
      const pkg = await this.changedFiles(info, fetchFn) ?? await this.wholePackage(info, fetchFn);
      if (pkg.version !== info.version) throw new Error("package: wrong version");
      let skipped = 0;
      for (const target of targets) {
        if (!pkg.files.has(ADDON_TOC_OF[target.game] ?? "")) {
          skipped += 1; // this version does not work in that game: leave the folder as it is
          if (this.notFor.version !== info.version) this.notFor = { version: info.version, games: new Set() };
          this.notFor.games.add(target.game);
          this.deps.logger.info("addon-update", "not for this game", { folder: target.path, game: target.game, version: info.version });
          continue;
        }
        try {
          const addons = findPath(target.path, "Interface", "AddOns");
          mkdirSync(addons, { recursive: true });
          installPackage(addons, pkg.files);
          done.push(target.path);
          this.deps.logger.info("addon-update", "addon updated", { folder: target.path, from: target.version, to: info.version });
        } catch (error) {
          // The game may hold a file: the next try works.
          this.deps.logger.warn("addon-update", "addon not updated", { folder: target.path, error: (error as Error).message });
        }
      }
      this.error = done.length + skipped === targets.length ? null : "some folders were not updated";
    } catch (error) {
      this.error = (error as Error).message.slice(0, 200);
      this.deps.logger.warn("addon-update", "install failed", { error: (error as Error).message });
    } finally {
      this.installing = false;
    }
    this.changed();
    if (done.length > 0) this.deps.onInstalled?.(done);
    return done;
  }

  /** A file of the update folder on Firebase, or null in the 100% local mode (a local test server always). */
  private firebaseUrl(file: string, emulator?: string): string | null {
    if (!emulator && this.deps.firebase && !this.deps.firebase()) return null;
    return addonUpdateUrl(this.deps.bucket, file, emulator);
  }

  /** A file of the update folder on the Cloudflare copy, or null (none, or a local test server). */
  private cdn(file: string): string | null {
    if (this.deps.emulator) return null;
    return cdnUrl(`${ADDON_UPDATE_FOLDER}/${file}`, this.deps.cdn ?? UPDATES_CDN);
  }

  /** The whole package (size and SHA-512 of latest.json checked). */
  private async wholePackage(info: AddonUpdateInfo, fetchFn: FetchFn): Promise<{ version: string; files: Map<string, Buffer> }> {
    const download = await fetchFirst(fetchFn, [this.cdn(info.file), this.firebaseUrl(info.file, this.deps.emulator)],
      { signal: AbortSignal.timeout(120_000) });
    if (!download.ok) throw new Error(`package: HTTP ${download.status}`);
    const data = Buffer.from(await readCapped(download, info.size).catch((e: unknown) => {
      throw e instanceof TooBigError ? new Error("package: wrong size") : e;
    }));
    if (data.length !== info.size) throw new Error("package: wrong size");
    if (createHash("sha512").update(data).digest("hex") !== info.sha512) throw new Error("package: wrong SHA-512");
    this.deps.logger.info("addon-update", "downloaded the whole package", { bytes: data.length, from: downloadSource(download, this.deps.cdn ?? UPDATES_CDN) });
    return readPackage(data);
  }

  /**
   * The new version from its manifest: each file from an installed copy when its SHA-256 matches,
   * else downloaded from the Cloudflare copy (files/<SHA-256>) and checked. Null when it cannot.
   */
  private async changedFiles(info: AddonUpdateInfo, fetchFn: FetchFn): Promise<{ version: string; files: Map<string, Buffer> } | null> {
    const manifestUrl = info.manifest ? this.cdn(info.manifest.file) : null;
    if (!info.manifest || !manifestUrl) return null;
    try {
      const response = await fetchFn(manifestUrl, { signal: AbortSignal.timeout(60_000) });
      if (!response.ok) throw new Error(`manifest: HTTP ${response.status}`);
      const data = Buffer.from(await readCapped(response, info.manifest.size));
      if (data.length !== info.manifest.size || createHash("sha512").update(data).digest("hex") !== info.manifest.sha512) {
        throw new Error("manifest: wrong size or SHA-512");
      }
      const manifest = readManifest(data);
      if (manifest.version !== info.version) throw new Error("manifest: wrong version");
      const copies = this.installed().filter((i) => i.present).map((i) => findPath(i.path, "Interface", "AddOns", "AuctionDetonator"));
      const sha256 = (bytes: Buffer): string => createHash("sha256").update(bytes).digest("hex");
      const files = new Map<string, Buffer>();
      let downloaded = 0;
      const sources = new Set<string>();
      for (const [path, want] of manifest.files) {
        let content: Buffer | null = null;
        for (const dir of copies) {
          try {
            const bytes = readFileSync(join(dir, ...path.split("/")));
            if (bytes.length === want.size && sha256(bytes) === want.sha256) {
              content = bytes;
              break;
            }
          } catch {
            // Not in this copy.
          }
        }
        if (!content) {
          const file = await fetchFn(this.cdn(`files/${want.sha256}`) as string, { signal: AbortSignal.timeout(120_000) });
          if (!file.ok) throw new Error(`file ${path}: HTTP ${file.status}`);
          content = Buffer.from(await readCapped(file, want.size));
          if (content.length !== want.size || sha256(content) !== want.sha256) throw new Error(`file ${path}: wrong SHA-256`);
          downloaded += content.length;
          sources.add(file.headers?.get?.("x-adeto-source") ?? "?");
        }
        files.set(path, content);
      }
      this.deps.logger.info("addon-update", "downloaded only the changed files", {
        bytes: downloaded, files: manifest.files.size, from: `cloudflare:${[...sources].join("+") || "none"}`,
      });
      return { version: manifest.version, files };
    } catch (error) {
      this.deps.logger.info("addon-update", "manifest not used, downloading the package", { error: (error as Error).message });
      return null;
    }
  }
}
