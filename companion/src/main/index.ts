/**
 * Auction Detonator Companion: the main process. It owns the disk (SavedVariables, the database,
 * the logs) and answers the window through a small, checked set of calls (src/common/api.ts).
 *
 * Security: the window has no Node, runs sandboxed, cannot open new windows or navigate away, and
 * only loads our own files (Content-Security-Policy). The app never touches the game process and
 * never sends input to the game.
 */
import { app, BrowserWindow, dialog, ipcMain, Menu, nativeImage, Notification, safeStorage, session, shell, Tray } from "electron";
import { spawn } from "node:child_process";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { DONATION_URLS, GOBLIN_SITE, IPC, PHONE_APP_URLS, type AdminResult, type AppInfo, type ItemListInput, type LicenseState, type ReportQuery, type Settings, type SupportResult, type TxFilter } from "../common/api";
import { readFileSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import {
  addRule, deleteRule, financeReport, financeSummary, listCategories, listCharacters, listRules, listTransactions,
  rebuildTransactions, reportCsv, setTransactionCategory, transactionsCsv,
} from "./accounting";
import { disenchantView, inventoryView } from "./stock";
import { auctionsView, itemDetail, listMarkets, searchMarket } from "./market";
import { marketHeatmap } from "./heatmap";
import { itemHourly } from "./hourly";
import { forgetHourlyRows, yourItemsHourly } from "./hourlyList";
import { AlertService, findItems } from "./alerts";
import { professionsView } from "./crafting";
import createParseWorker from "./parse.worker?nodeWorker";
import { isAdminEmail, legacyKindEnabled, maskEmail, type AdminAnswer, type NormalizedAddon } from "@apedo/shared";
import { GoblinService } from "./goblin/service";
import type { Worker } from "node:worker_threads";
import { openDatabase, type Database } from "./db/database";
import { currentVersion, migrate } from "./db/migrations";
import { CloudAuth, CloudClient } from "./cloud/client";
import { cloudConfig, isCloudConfigured } from "./cloud/config";
import { GOOGLE_AUTH_URL, googleSignIn } from "./cloud/google";
import { allowBasicTextOnLinux, EncryptedFileTokenStore } from "./cloud/tokenstore";
import { applyLinuxAutostart } from "./autostart";
import { applyScope, currentScope, keepForgotten, listServers, setForgotten } from "./scope";
import { setupStatus } from "./setup";
import { APP_ID, APP_NAME, DATABASE_FILE, userDataFolder } from "./identity";
import { mainText } from "./texts";
import { languageOfLocale } from "../common/languages";
import { ingestFileAsync } from "./ingest";
import { itemIndex, itemTooltip } from "./items";
import { DEMO_COSTS, projectCosts, SUPPORT_PAGE } from "./costs";
import { deleteList, ListError, listsView, renameList, saveList } from "./lists";
import { CHECK_EVERY_MS, LicenseService } from "./license";
import { CloudBackup } from "./cloud/backup";
import { CloudHistory } from "./cloud/history";
import { buildGoblinCloud, CloudGoblin, mayExportGoblin } from "./cloud/goblin";
import { AddonUpdater } from "./addon-updater";
import { appDataMode, dataModeView } from "./datamode";
import { SyncService } from "./sync";
import { installRunning, localTestHost, Updater } from "./updater";
import { Logger } from "./logger";
import { isDevPage, isTrustedPage } from "./ipc-guard";
import { contentSecurityPolicy } from "./csp";
import { SettingsError, SettingsStore } from "./settings";
import { addonPlaces, findSavedVariables, gameFolders, guessWowRoot, inspectFile, isAllowedFile, resolveWowRoot } from "./wow";

/** The dev server's page: only an unpackaged app (npm run dev) may load one. */
const DEV_URL = !app.isPackaged ? process.env.ELECTRON_RENDERER_URL || undefined : undefined;
const DEV = Boolean(DEV_URL);
/** The UI harness (npm run harness:ui) runs an unpackaged build; the installed app ignores the flag. */
const HARNESS = !app.isPackaged && Boolean(process.env.APEDO_HARNESS);
/** The cloud settings: APEDO_* overrides only count in an unpackaged app (dev, harness, tests). */
const appCloudConfig = (): ReturnType<typeof cloudConfig> => cloudConfig(process.env, !app.isPackaged);
/** The app's own page, inside the package. */
const RENDERER_FILE = join(__dirname, "../renderer/index.html");
const CSP = contentSecurityPolicy(DEV);

let logger: Logger;
let db: Database;
let settings: SettingsStore;
let sync: SyncService;
let cloud: CloudClient | null = null;
let updater: Updater;
let window: BrowserWindow | null = null;
let googleBusy = false;
let alerts: AlertService;
let goblin: GoblinService;
let license: LicenseService;
/** The cloud at the last license change (the data addon and the community follow it). */
let hadCloud = false;
let backup: CloudBackup | null = null;
let history: CloudHistory | null = null;
/** The Goblin Manager's results for the phone (cloud/goblin.ts). */
let goblinCloud: CloudGoblin | null = null;
let addonUpdater: AddonUpdater;
let restoredThisRun = false;
let tray: Tray | null = null;
let quitting = false;
/** A downloaded update may install at this start (updater.installAtStart): no window until we know. */
let holdWindow = false;
/** The window's page is drawn (it can show without a blank flash). */
let windowReady = false;
/** Started by Windows at login with "keep running in the background": no window until asked. */
const startHidden = process.argv.includes("--hidden");
/** Linux: the AppImage file the app runs from (set by the AppImage itself), or undefined. */
const APPIMAGE = process.platform === "linux" && process.env.APPIMAGE ? process.env.APPIMAGE : undefined;
/** Linux: flags the player started the AppImage with that it needs again (Ubuntu's sandbox rules). */
const KEEP_FLAGS = process.argv.filter((a) => a === "--no-sandbox");
const ALERTS_EVERY_MS = 5 * 60_000;

/** The game folders of the WoW install (which ones are WoW: Forever). */
function folders(): ReturnType<typeof gameFolders> {
  const s = settings.all();
  return gameFolders(resolveWowRoot(s.wowRoot), s.hiddenFolders);
}

/** An error whose message the window may show as it is. */
class UserError extends Error {}

/**
 * What the window may call without a license (the sign-in screen, settings, updates, logs). Every
 * other call is refused here too, not only hidden by the window.
 */
const OPEN_WITHOUT_LICENSE = new Set<string>([
  IPC.getSettings, IPC.setSetting, IPC.appInfo, IPC.recentLogs, IPC.syncStatus, IPC.updateStatus, IPC.updateCheck,
  IPC.updateInstall, IPC.license, IPC.checkLicense, IPC.signIn, IPC.signOut, IPC.cloudGoogleSignIn, IPC.cloudSignOut,
  IPC.sendSupport, IPC.openSupportEmail, IPC.addonUpdateStatus, IPC.dataMode,
]);

/** The Goblin Manager's calls: only with the cloud (license.cloud), refused here too, not only hidden. */
const GOBLIN_ONLY = new Set<string>([
  IPC.goblinState, IPC.setGoblinSettings, IPC.goblinToday, IPC.goblinSummary, IPC.openGoblinSite,
]);

const FAKE_LICENSES = ["free", "conflict", "signin", "offline", "checking", "local"];

/** The cloud open for the account now (or the dev build): the cloud copy and the community prices. */
function cloudOpen(): boolean {
  return license.state().cloud;
}

/** 100% local (datamode.ts): nothing of the cloud, not even a sign-in. */
function localMode(): boolean {
  return license.state().status === "local";
}

/** Refuses a cloud call in the 100% local mode (the window hides these buttons too). */
function notLocal(): void {
  if (localMode()) throw new UserError("100% local mode: change it in the addon's options to share");
}

function createWindow(): void {
  window = new BrowserWindow({
    width: 1320,
    height: 840,
    minWidth: 980,
    minHeight: 620,
    show: false,
    backgroundColor: "#15161a",
    title: APP_NAME,
    autoHideMenuBar: true,
    // Linux shows this in the dock and the window list (Windows takes the .exe's icon).
    ...(process.platform === "linux" ? { icon: appIcon() } : {}),
    webPreferences: {
      preload: join(__dirname, "../preload/index.js"),
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      webSecurity: true,
      spellcheck: false,
    },
  });
  windowReady = false;
  window.once("ready-to-show", () => {
    windowReady = true;
    if (!holdWindow && (!startHidden || !settings.all().runInBackground)) window?.show();
  });
  // "Keep running in the background": closing the window hides it; the tray brings it back.
  window.on("close", (event) => {
    if (!quitting && settings.all().runInBackground) {
      event.preventDefault();
      window?.hide();
      ensureTray();
    }
  });
  // Errors of the window go to the log (a blank window is never silent).
  window.webContents.on("console-message", (event) => {
    if (event.level === "error" || event.level === "warning") {
      logger.warn("window", event.message.slice(0, 500), { level: event.level, line: event.lineNumber });
    }
  });
  window.webContents.on("did-fail-load", (_event, code, description, url) => {
    logger.error("window", "page did not load", { code, description, url });
  });
  window.webContents.on("render-process-gone", (_event, details) => {
    logger.error("window", "window process stopped", { reason: details.reason });
  });
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  window.webContents.on("will-navigate", (event, url) => {
    if (!isDevPage(url, DEV_URL)) {
      event.preventDefault();
      logger.warn("window", "navigation blocked", { url });
    }
  });
  window.on("closed", () => {
    window = null;
  });
  if (DEV_URL) {
    void window.loadURL(DEV_URL);
  } else {
    void window.loadFile(RENDERER_FILE);
  }
}

/** The addon file is parsed in a worker thread; the main process (and the window) never waits. */
let parser: Worker | null = null;
let parseId = 0;
const parsing = new Map<number, { resolve(v: NormalizedAddon): void; reject(e: Error): void }>();

function parseInWorker(text: string): Promise<NormalizedAddon> {
  if (!parser) {
    parser = createParseWorker({});
    parser.on("message", (m: { id: number; result?: NormalizedAddon; error?: string }) => {
      const job = parsing.get(m.id);
      parsing.delete(m.id);
      if (m.error !== undefined || !m.result) job?.reject(new Error(m.error ?? "no result"));
      else job?.resolve(m.result);
    });
    parser.on("error", (error) => {
      logger.error("worker", "parse worker failed", { error: error.message });
      for (const job of parsing.values()) job.reject(error);
      parsing.clear();
      parser = null; // a new one next time
    });
    parser.unref();
  }
  const id = ++parseId;
  return new Promise((resolve, reject) => {
    parsing.set(id, { resolve, reject });
    parser?.postMessage({ id, text });
  });
}

/** Shows the window (made again if it was closed) and, when asked, opens a screen. */
function showWindow(screen?: string): void {
  if (!window) createWindow();
  const w = window;
  if (!w) return;
  if (w.isMinimized()) w.restore();
  w.show();
  w.focus();
  if (screen) {
    if (w.webContents.isLoading()) w.webContents.once("did-finish-load", () => w.webContents.send(IPC.navigate, screen));
    else w.webContents.send(IPC.navigate, screen);
  }
}

/** The app icon file: the .ico on Windows, the 512 px .png elsewhere (Linux cannot read .ico). */
function iconFile(): string {
  const name = process.platform === "win32" ? "icon.ico" : "icon.png";
  return app.isPackaged ? join(process.resourcesPath, name) : join(__dirname, "../../build", name);
}

function appIcon(): Electron.NativeImage {
  return nativeImage.createFromPath(iconFile());
}

function trayIcon(): Electron.NativeImage {
  const image = appIcon();
  const size = process.platform === "win32" ? 16 : 24;
  return image.isEmpty() ? image : image.resize({ width: size, height: size });
}

function ensureTray(): void {
  if (tray) return;
  tray = new Tray(trayIcon());
  tray.setToolTip(APP_NAME);
  const language = settings.all().language;
  const pt = language === "pt-BR";
  const label = (key: string, ptText: string, enText: string): string => mainText(language, key) ?? (pt ? ptText : enText);
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: label("tray.open", "Abrir", "Open"), click: () => showWindow() },
    { label: label("tray.alerts", "Alertas", "Alerts"), click: () => showWindow("alerts") },
    { type: "separator" },
    { label: label("tray.quit", "Sair", "Quit"), click: () => { quitting = true; app.quit(); } },
  ]));
  tray.on("click", () => showWindow());
}

/**
 * The background options: the tray, and starting with the computer (installed app only; the
 * setting keeps its old name startWithWindows). Linux: an autostart file, only for an AppImage.
 */
function applyBackground(): void {
  const s = settings.all();
  if (s.runInBackground) ensureTray();
  else if (tray) {
    tray.destroy();
    tray = null;
  }
  if (process.platform === "linux") {
    try {
      const done = applyLinuxAutostart(s.startWithWindows, APPIMAGE, { extraArgs: KEEP_FLAGS });
      if (done === "written" || done === "removed") logger.info("app", `start with the computer: autostart file ${done}`);
    } catch (error) {
      logger.warn("app", "autostart file not written", { error: (error as Error).message });
    }
  } else if (app.isPackaged) {
    app.setLoginItemSettings({ openAtLogin: s.startWithWindows, args: ["--hidden"] });
  }
}

/** Every call from the window goes through here: errors are logged and come back as plain messages. */
function handle<A extends unknown[], R>(channel: string, fn: (...args: A) => R | Promise<R>): void {
  ipcMain.handle(channel, async (event, ...args: unknown[]) => {
    // Only our own page in the main window may call: never a frame inside it, never another page.
    const frame = event.senderFrame;
    if (!frame || !window || window.isDestroyed() || frame !== window.webContents.mainFrame
      || !isTrustedPage(true, frame.url, { devUrl: DEV_URL, rendererFile: RENDERER_FILE })) {
      logger.warn("ipc", `${channel} refused: not the app's page`, { url: frame?.url?.slice(0, 200) ?? null });
      throw new Error("not allowed");
    }
    if (!OPEN_WITHOUT_LICENSE.has(channel) && !license.state().allowed) {
      throw new Error("sign in with Google first");
    }
    if (GOBLIN_ONLY.has(channel) && !license.state().cloud) {
      throw new Error("the Goblin Manager needs the cloud");
    }
    try {
      return await fn(...(args as A));
    } catch (error) {
      const message = error instanceof SettingsError || error instanceof UserError ? error.message : "internal error";
      logger.error("ipc", `${channel} failed`, { error: (error as Error).message });
      // The cause stays in the log: the window only gets a plain message, never internal details.
      // eslint-disable-next-line preserve-caught-error
      throw new Error(message);
    }
  });
}

// The window's queries are checked again here: numbers or null, and short strings only.
function n(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}
function s(value: unknown, max = 200): string | null {
  return typeof value === "string" && value !== "" ? value.slice(0, max) : null;
}
function periodOf(raw: unknown): { from: number | null; to: number | null; character: string | null } {
  const q = (raw ?? {}) as Record<string, unknown>;
  return { from: n(q.from), to: n(q.to), character: s(q.character) };
}
function filterOf(raw: unknown): TxFilter {
  const f = (raw ?? {}) as Record<string, unknown>;
  const types = ["income", "expense", "transfer_in", "transfer_out", "neutral", "profit", "transfer"];
  return {
    ...periodOf(raw),
    category: s(f.category),
    type: types.includes(String(f.type)) ? (f.type as TxFilter["type"]) : null,
    itemId: n(f.itemId),
    search: s(f.search, 100) ?? "",
    limit: n(f.limit) ?? 100,
    offset: n(f.offset) ?? 0,
  };
}
function reportOf(raw: unknown): ReportQuery {
  const groups = ["item", "category", "character", "day", "month"];
  const g = (raw as Record<string, unknown> | null)?.groupBy;
  return { ...periodOf(raw), groupBy: groups.includes(String(g)) ? (g as ReportQuery["groupBy"]) : "item" };
}

async function saveCsv(name: string, text: string): Promise<string | null> {
  const day = new Date().toISOString().slice(0, 10);
  const result = await dialog.showSaveDialog(window ?? undefined!, {
    defaultPath: join(app.getPath("documents"), `${name}-${day}.csv`),
    filters: [{ name: "CSV", extensions: ["csv"] }],
  });
  if (result.canceled || !result.filePath) return null;
  writeFileSync(result.filePath, text, "utf8");
  logger.info("export", "csv saved", { bytes: text.length });
  return result.filePath;
}

/** A removed character the game saw again (played after it was removed) comes back by itself. */
function reviveForgotten(): void {
  const forgotten = settings.all().forgottenCharacters;
  const kept = keepForgotten(db, forgotten);
  if (Object.keys(kept).length === Object.keys(forgotten).length) return;
  settings.set("forgottenCharacters", kept);
  setForgotten(db, Object.keys(kept));
  logger.info("settings", "a removed character was played again: back on the screens");
}

function registerIpc(): void {
  handle(IPC.getSettings, () => settings.all());
  handle(IPC.setSetting, (key: keyof Settings, value: unknown) => {
    if (key === "wowRoot" && typeof value === "string" && value.trim() !== "") {
      // Any folder inside the install works (the game folder, AddOns, WTF...): keep the install itself.
      const root = resolveWowRoot(value);
      if (!root) throw new SettingsError("no World of Warcraft install found in this folder");
      value = root;
    }
    const next = settings.set(key, value);
    logger.info("settings", "changed", { key });
    if (key === "runInBackground" || key === "startWithWindows") applyBackground();
    if (key === "forgottenCharacters") {
      // A character removed (or brought back): every screen, and the addon forgets it at its next /reload.
      setForgotten(db, Object.keys(settings.all().forgottenCharacters));
      applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders);
      forgetHourlyRows();
      window?.webContents.send(IPC.dataChanged);
      sync.writeAllAddons();
    }
    if (key === "wowRoot" || key === "hiddenFolders") applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders);
    if (key === "hiddenFolders") {
      forgetHourlyRows();
      window?.webContents.send(IPC.dataChanged); // its characters leave every screen
      void license.modeChanged(); // a removed folder's answer no longer counts
    }
    sync.settingsChanged();
    return next;
  });
  handle(IPC.findSavedVariables, () => findSavedVariables(settings.all().wowRoot, true, settings.all().hiddenFolders));
  handle(IPC.gameFolders, () => folders());
  handle(IPC.inspectFile, (path: unknown) => {
    const root = settings.all().wowRoot;
    if (typeof path !== "string" || !isAllowedFile(root, path)) {
      logger.warn("inspect", "refused a path outside the addon files");
      throw new SettingsError("this file is not an Auction Detonator SavedVariables file");
    }
    const result = inspectFile(path);
    logger.info("inspect", result.ok ? "read" : "failed", { tookMs: result.tookMs, error: result.error });
    return result;
  });
  handle(IPC.recentLogs, (limit: unknown) => logger.recent(typeof limit === "number" ? Math.min(limit, 500) : 200));
  handle(IPC.appInfo, (): AppInfo => ({
    version: app.getVersion(),
    electron: process.versions.electron,
    node: process.versions.node,
    schemaVersion: currentVersion(db),
    userDataDir: app.getPath("userData"),
    logDir: join(app.getPath("userData"), "logs"),
    platform: process.platform,
  }));
  handle(IPC.chooseFolder, async () => {
    const result = await dialog.showOpenDialog(window ?? undefined!, { properties: ["openDirectory"] });
    return result.canceled ? null : (result.filePaths[0] ?? null);
  });
  handle(IPC.syncStatus, () => sync.status());
  handle(IPC.updateStatus, () => updater.getStatus());
  handle(IPC.updateCheck, () => updater.check());
  handle(IPC.updateInstall, () => updater.installNow());
  handle(IPC.syncNow, () => sync.syncNow());
  handle(IPC.characters, () => listCharacters(db, true));
  handle(IPC.categories, () => listCategories(db));
  handle(IPC.financeSummary, (q: unknown) => financeSummary(db, periodOf(q)));
  handle(IPC.listTransactions, (f: unknown) => listTransactions(db, filterOf(f)));
  handle(IPC.financeReport, (q: unknown) => financeReport(db, reportOf(q)));
  handle(IPC.setTransactionCategory, (id: unknown, category: unknown) =>
    setTransactionCategory(db, String(id), typeof category === "string" ? category : null));
  handle(IPC.listRules, () => listRules(db));
  handle(IPC.addRule, (rule: unknown) => {
    try {
      return addRule(db, rule as Parameters<typeof addRule>[1]);
    } catch {
      throw new UserError("this rule is not valid");
    }
  });
  handle(IPC.deleteRule, (id: unknown) => deleteRule(db, Number(id)));
  handle(IPC.exportTransactionsCsv, (f: unknown) => saveCsv("auction-detonator-transactions", transactionsCsv(db, filterOf(f))));
  handle(IPC.exportReportCsv, (q: unknown) => {
    const query = reportOf(q);
    return saveCsv(`auction-detonator-report-${query.groupBy}`, reportCsv(db, query));
  });
  handle(IPC.inventory, () => inventoryView(db));
  handle(IPC.disenchants, (q: unknown) => disenchantView(db, periodOf(q)));
  // Without the cloud: only its own scans (no community prices), also on the item pages.
  handle(IPC.markets, () => listMarkets(db, cloudOpen()));
  handle(IPC.searchMarket, (q: unknown) => {
    const r = (q ?? {}) as Record<string, unknown>;
    const sorts = ["value", "name", "change", "sold"];
    return searchMarket(db, {
      market: s(r.market), search: s(r.search, 100) ?? "", limit: n(r.limit) ?? 300,
      sort: sorts.includes(String(r.sort)) ? (r.sort as "value") : "value",
    }, Date.now, cloudOpen(), sync?.houseFiles());
  });
  // The Painel's heatmap: what is traded the most at the auction house of a market (main/heatmap.ts).
  handle(IPC.marketHeatmap, (market: unknown) => marketHeatmap(db, s(market), cloudOpen(), sync?.houseFiles()));
  handle(IPC.itemDetail, (id: unknown, market: unknown) => {
    const itemId = n(id);
    if (itemId === null || !Number.isInteger(itemId) || itemId <= 0) throw new UserError("unknown item");
    return itemDetail(db, itemId, s(market), Date.now, cloudOpen(), sync?.houseFiles());
  });
  // The hourly charts of an item page (main/hourly.ts).
  handle(IPC.itemHourly, (id: unknown, market: unknown) => {
    const itemId = n(id);
    if (itemId === null || !Number.isInteger(itemId) || itemId <= 0) throw new UserError("unknown item");
    // The UI harness: an item with an even id shows the auction house view (from its scans), an odd one your scans.
    return itemHourly(db, itemId, s(market), settings.all().hourlyClock, cloudOpen(), sync?.houseFiles(), Date.now, HARNESS && itemId % 2 === 0);
  });
  // The "Hour by hour" view of the Search screen: your items (main/hourlyList.ts).
  handle(IPC.hourlyList, (market: unknown) =>
    yourItemsHourly(db, s(market), settings.all().hourlyClock, cloudOpen(), sync?.houseFiles(), Date.now, (itemId) => HARNESS && itemId % 2 === 0));
  handle(IPC.auctions, () => auctionsView(db));
  handle(IPC.professions, (q: unknown) => professionsView(db, periodOf(q)));
  handle(IPC.alerts, () => alerts.state());
  handle(IPC.addAlertRule, (rule: unknown) => {
    try {
      return alerts.addRule(rule as Parameters<AlertService["addRule"]>[0]);
    } catch {
      throw new UserError("this alert rule is not complete");
    }
  });
  handle(IPC.setAlertRuleEnabled, (id: unknown, enabled: unknown) => alerts.setEnabled(Number(id), enabled === true));
  handle(IPC.deleteAlertRule, (id: unknown) => alerts.deleteRule(Number(id)));
  handle(IPC.markAlertsRead, () => alerts.markRead());
  handle(IPC.testAlert, () => alerts.test());
  handle(IPC.findItems, (text: unknown) => findItems(db, s(text, 60) ?? ""));
  handle(IPC.goblinState, () => goblin.state());
  handle(IPC.setGoblinSettings, (value: unknown) => {
    settings.set("goblin", value); // readGoblinSettings keeps the good parts
    logger.info("settings", "changed", { key: "goblin" });
    goblinCloud?.changed();
    return goblin.state();
  });
  handle(IPC.goblinToday, () => goblin.today());
  handle(IPC.goblinSummary, () => goblin.summary());
  handle(IPC.openGoblinSite, async () => {
    if (HARNESS) return false; // the UI harness never opens the browser
    await shell.openExternal(GOBLIN_SITE);
    return true;
  });
  handle(IPC.openPhoneApp, async (store: unknown) => {
    if (store !== "ios" && store !== "android") throw new UserError("unknown store");
    if (!license.state().cloud) throw new UserError("the phone app needs the cloud");
    if (process.env.APEDO_HARNESS) return false; // the UI harness never opens the browser
    await shell.openExternal(PHONE_APP_URLS[store]);
    return true;
  });
  handle(IPC.openDonation, async (place: unknown) => {
    if (place !== "paypal" && place !== "patreon") throw new UserError("unknown donation page");
    if (process.env.APEDO_HARNESS) return false; // the UI harness never opens the browser
    await shell.openExternal(DONATION_URLS[place]);
    return true;
  });
  handle(IPC.setupStatus, () => setupStatus(db, settings.all().wowRoot));
  handle(IPC.servers, () => ({ servers: listServers(db, folders(), settings.all().hiddenFolders), current: currentScope(db) }));
  handle(IPC.setServer, (key: unknown) => {
    const servers = listServers(db, folders(), settings.all().hiddenFolders);
    if (typeof key !== "string" || !servers.some((s) => s.key === key)) throw new UserError("unknown server");
    settings.set("server", key);
    const current = applyScope(db, key, folders(), settings.all().hiddenFolders);
    logger.info("scope", "server picked", { server: current });
    forgetHourlyRows();
    window?.webContents.send(IPC.dataChanged);
    return { servers, current };
  });
  handle(IPC.cloudSignOut, () => {
    cloud?.auth.signOut();
    license.signedOut();
    logger.info("cloud", "signed out");
    return sync.status();
  });
  handle(IPC.license, () => license.state());
  handle(IPC.dataMode, () => dataModeView(db, settings.all().hiddenFolders));
  handle(IPC.itemIndex, () => itemIndex(db));
  // A list change goes into the data addon at once: the game takes it on the next /reload.
  const listChange = (fn: () => ReturnType<typeof listsView>): ReturnType<typeof listsView> => {
    try {
      const result = fn();
      sync.writeAllAddons();
      return result;
    } catch (error) {
      if (error instanceof ListError) throw new UserError(error.message);
      throw error;
    }
  };
  handle(IPC.lists, () => listsView(db));
  handle(IPC.backupStatus, async () => {
    // The cloud copy needs the cloud open for the account.
    if (!backup || cloud?.auth.status().provider !== "google" || !cloudOpen()) return { available: false, files: [] };
    try {
      const files = await backup.list();
      return { available: true, files: files.map((f) => ({ gameFolder: f.gameFolder, account: f.account, size: f.size, savedAt: f.savedAt })) };
    } catch (error) {
      logger.warn("backup", "list failed", { error: (error as Error).message });
      return { available: false, files: [] };
    }
  });
  handle(IPC.restoreBackup, () => restoreFromCloud(true));
  handle(IPC.addonUpdateStatus, () => addonUpdater.getStatus());
  handle(IPC.addonUpdateCheck, () => addonUpdater.check());
  handle(IPC.addonUpdateInstall, async (paths: unknown) => {
    const list = Array.isArray(paths) ? paths.filter((p): p is string => typeof p === "string").slice(0, 50) : undefined;
    const done = await addonUpdater.install(list);
    // The button of a removed folder (Settings) brings it back: the player wants the addon there.
    if (list && done.length > 0) {
      const back = addonUpdater.getStatus().installed.filter((i) => i.hidden && done.includes(i.path)).map((i) => i.folder.toLowerCase());
      if (back.length > 0) {
        settings.set("hiddenFolders", settings.all().hiddenFolders.filter((f) => !back.includes(f.toLowerCase())));
        applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders);
        sync.settingsChanged();
        forgetHourlyRows();
        window?.webContents.send(IPC.dataChanged);
      }
    }
    return done;
  });
  handle(IPC.saveList, (list: unknown) => listChange(() => saveList(db, (list ?? {}) as ItemListInput)));
  handle(IPC.renameList, (from: unknown, to: unknown) => listChange(() => renameList(db, from, to)));
  handle(IPC.deleteList, (name: unknown) => listChange(() => deleteList(db, name)));
  // The UI harness checks the card with example numbers (never in the installed app).
  // 100% local: the card stays empty (it is read from Firestore).
  handle(IPC.projectCosts, () => (HARNESS ? DEMO_COSTS : localMode() ? null : projectCosts(Date.now(), fetch, appCloudConfig())));
  handle(IPC.openSupportPage, () => shell.openExternal(SUPPORT_PAGE));
  handle(IPC.itemTooltip, (id: unknown) => {
    const itemId = n(id);
    return itemId !== null && Number.isInteger(itemId) && itemId > 0 ? itemTooltip(db, itemId) : null;
  });
  handle(IPC.sendSupport, async (raw: unknown): Promise<SupportResult> => {
    const r = (raw ?? {}) as Record<string, unknown>;
    const kinds = ["email_change", "login", "other"];
    if (localMode()) return { ok: false, reason: "local" };
    if (!cloud || cloud.auth.status().provider !== "google") return { ok: false, reason: "signin" };
    const state = license.state();
    try {
      return await cloud.callFunction<SupportResult>("support", {
        kind: kinds.includes(String(r.kind)) ? r.kind : "other",
        message: s(r.message, 2000) ?? "",
        newEmail: s(r.newEmail, 254),
        ownerHint: state.ownerHint,
        characters: listCharacters(db).filter((c) => c.key.startsWith("Player-")).length,
        appVersion: app.getVersion(),
      });
    } catch (error) {
      logger.warn("support", "not sent", { error: (error as Error).message });
      return { ok: false, reason: "offline" };
    }
  });
  // The team's admin tools: the server checks the Google e-mail of the token again (admin.ts).
  handle(IPC.adminCall, async (raw: unknown): Promise<AdminResult> => {
    if (!isAdminEmail(license.state().email) || localMode()) return { ok: false, reason: "forbidden" };
    if (!cloud || cloud.auth.status().provider !== "google") return { ok: false, reason: "signin" };
    const r = (raw ?? {}) as Record<string, unknown>;
    const actions = ["overview", "lookup", "freeCharacters", "closeSupport"];
    if (!actions.includes(String(r.action))) return { ok: false, reason: "invalid" };
    const request: Record<string, unknown> = { action: r.action };
    if (typeof r.email === "string") request.email = r.email.slice(0, 254);
    if (typeof r.id === "string") request.id = r.id.slice(0, 40);
    try {
      const answer = await cloud.callFunction<AdminAnswer>("admin", request);
      logger.info("admin", "call", { action: request.action, ok: answer.ok });
      return answer;
    } catch (error) {
      logger.warn("admin", "not answered", { error: (error as Error).message });
      return { ok: false, reason: "offline" };
    }
  });
  handle(IPC.openSupportEmail, async () => {
    const to = appCloudConfig().supportEmail;
    if (!to || !/^[^\s@/?&]+@[^\s@/?&]+$/.test(to)) return false;
    const subject = encodeURIComponent(APP_NAME);
    await shell.openExternal(`mailto:${to}?subject=${subject}`);
    return true;
  });
  handle(IPC.checkLicense, () => license.check());
  handle(IPC.signIn, async () => {
    notLocal();
    await googleFlow();
    return license.check();
  });
  handle(IPC.signOut, () => {
    cloud?.auth.signOut();
    logger.info("cloud", "signed out");
    return license.signedOut();
  });
  handle(IPC.cloudGoogleSignIn, async () => {
    notLocal();
    await googleFlow();
    void license.check();
    return sync.status();
  });
}

/**
 * This PC's id for the cloud copy (each PC sends its own file): random, kept in the app's data
 * folder. Nothing about the PC itself.
 */
function pcId(dataFolder: string): string {
  const path = join(dataFolder, "pc-id");
  try {
    const kept = readFileSync(path, "utf8").trim();
    if (/^[0-9a-f]{8,16}$/.test(kept)) return kept;
  } catch {
    // first time: made below
  }
  const made = randomBytes(6).toString("hex");
  try {
    writeFileSync(path, made, "utf8");
  } catch {
    // read-only folder: this run still has an id
  }
  return made;
}

/**
 * Brings the account's cloud copy into this PC: always when asked; by itself once per run, right
 * after a good license check (signing in, opening the app). By itself it reads only the files this
 * PC has not read yet, or that changed since (another PC played), never the ones this PC sent.
 * Each file read also goes to the game of this PC: the data addon carries it, and the addon adds
 * what it does not have at the next /reload (dataaddon.ts, the addon's ApplyRestore).
 */
async function restoreFromCloud(asked = false): Promise<number> {
  if (!backup || cloud?.auth.status().provider !== "google" || !cloudOpen()) return 0;
  if (!asked && (restoredThisRun || !settings.all().cloudBackup)) return 0;
  restoredThisRun = true;
  const readHere = db.prepare("SELECT sha256 FROM cloud_restores WHERE file = ?");
  const sentHere = db.prepare("SELECT sha256 FROM cloud_backups WHERE file = ?");
  const keep = db.prepare(
    `INSERT INTO cloud_restores (file, account, game_folder, sha256, saved_at, content, restored_at) VALUES (?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT (file) DO UPDATE SET account = excluded.account, game_folder = excluded.game_folder, sha256 = excluded.sha256,
       saved_at = excluded.saved_at, content = excluded.content, restored_at = excluded.restored_at`,
  );
  try {
    const count = await backup.restore(async (target, bytes) => {
      const result = await ingestFileAsync(db, target, parseInWorker, { read: () => bytes });
      return result.status === "ok";
    }, {
      only: (entry) => asked || (entry.pc !== backup?.pc
        && (readHere.get(entry.file) as { sha256: string } | undefined)?.sha256 !== entry.sha256
        && (sentHere.get(entry.file) as { sha256: string } | undefined)?.sha256 !== entry.sha256),
      keep: (entry, bytes) => {
        keep.run(entry.file, entry.account, entry.gameFolder, entry.sha256, Math.floor((entry.savedAt || Date.now()) / 1000),
          gzipSync(bytes), Date.now());
      },
    });
    if (count > 0) {
      rebuildTransactions(db);
      applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders);
      void license.charactersChanged();
      forgetHourlyRows();
      window?.webContents.send(IPC.dataChanged);
      sync?.writeAllAddons(); // the game gets the account at its next /reload
    }
    return count;
  } catch (error) {
    logger.warn("backup", "restore failed", { error: (error as Error).message });
    return 0;
  }
}

/** Google sign-in in the browser; the cloud account becomes (or is) the Google one. */
async function googleFlow(): Promise<void> {
  const google = appCloudConfig().google;
  if (!cloud || !google) throw new UserError("google sign-in is not available in this build");
  if (googleBusy) throw new UserError("google sign-in is already open in the browser");
  googleBusy = true;
  try {
    const idToken = await googleSignIn({
      ...google,
      openBrowser: (url) => {
        if (!url.startsWith(`${GOOGLE_AUTH_URL}?`)) throw new Error("refused to open an unknown address");
        return shell.openExternal(url);
      },
    });
    const status = await cloud.auth.signInWithGoogle(idToken);
    logger.info("cloud", "signed in with Google", { email: status.email ? maskEmail(status.email) : null });
  } catch (error) {
    logger.warn("cloud", "google sign-in failed", { error: (error as Error).message });
    throw new UserError("google sign-in did not finish");
  } finally {
    googleBusy = false;
  }
}

function start(): void {
  const userData = app.getPath("userData");
  logger = new Logger({ dir: join(userData, "logs"), echo: !app.isPackaged });
  logger.info("app", "start", { version: app.getVersion(), electron: process.versions.electron });
  db = openDatabase(join(userData, DATABASE_FILE));
  const applied = migrate(db);
  if (applied.length > 0) {
    logger.info("db", "migrated", { applied });
  }
  settings = new SettingsStore(db);
  // A new install speaks the system's language (English when the app does not have it).
  if (!settings.has("language")) settings.set("language", languageOfLocale(app.getLocale()));
  try {
    const count = rebuildTransactions(db);
    logger.info("accounting", "transactions built", { count });
  } catch (error) {
    logger.error("accounting", "transactions not built", { error: (error as Error).message });
  }
  // The saved folder can be a folder inside the install (a game folder, AddOns...): keep the install.
  // Nothing saved, or nothing found there: look in the registry and the usual places.
  // APEDO_WOW_ROOT (the UI harness, tests): this folder and nothing else, never the real game.
  const forced = !app.isPackaged ? process.env.APEDO_WOW_ROOT : undefined;
  const saved = forced || settings.all().wowRoot;
  const root = resolveWowRoot(saved) || (forced ? "" : guessWowRoot());
  if (root && root !== settings.all().wowRoot) {
    settings.set("wowRoot", root);
    logger.info("wow", "found the WoW folder", { path: root, games: gameFolders(root).map((g) => `${g.folder}:${g.game}`) });
  }
  setForgotten(db, Object.keys(settings.all().forgottenCharacters)); // removed in Settings: off every screen
  applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders);
  session.defaultSession.webRequest.onHeadersReceived((details, callback) => {
    callback({ responseHeaders: { ...details.responseHeaders, "Content-Security-Policy": [CSP] } });
  });
  const config = appCloudConfig();
  // Linux without a keyring: keep the sign-in with safeStorage's basic_text backend (see tokenstore.ts).
  if (allowBasicTextOnLinux(safeStorage)) {
    logger.warn("cloud", "no system keyring: the sign-in is kept with Electron's basic_text storage");
  }
  if (isCloudConfigured(config)) {
    const tokens = new EncryptedFileTokenStore(join(userData, "cloud-token.bin"), safeStorage);
    cloud = new CloudClient(config, new CloudAuth(config, tokens, fetch, Date.now, false));
    backup = new CloudBackup(db, cloud, logger, Date.now, undefined, pcId(userData));
    history = new CloudHistory(db, cloud, logger);
  }
  const fake = !app.isPackaged && FAKE_LICENSES.includes(process.env.APEDO_LICENSE ?? "")
    ? (process.env.APEDO_LICENSE as LicenseState["status"]) : null;
  license = new LicenseService({
    cloud,
    googleAvailable: Boolean(config.google) && isCloudConfigured(config),
    supportEmail: config.supportEmail,
    cache: new EncryptedFileTokenStore(join(userData, "license.bin"), safeStorage),
    characters: () => listCharacters(db).map((c) => c.key),
    logger,
    appVersion: app.getVersion(),
    fake,
    fakeEmail: fake && process.env.APEDO_LICENSE_EMAIL ? process.env.APEDO_LICENSE_EMAIL.slice(0, 254) : null,
    dev: !app.isPackaged && !cloud,
    // Shared or 100% local, from the addon files (datamode.ts): local never asks the server.
    mode: () => appDataMode(db, settings.all().hiddenFolders),
    onChange: (state) => {
      window?.webContents.send(IPC.licenseChanged, state);
      if (state.allowed && !state.fromCache && state.status !== "dev" && state.status !== "local") void restoreFromCloud();
      // The cloud opened or closed: the community prices come in now, or leave the data addon.
      if (state.cloud !== hadCloud) {
        hadCloud = state.cloud;
        void sync?.cloudAccessChanged();
        forgetHourlyRows();
        window?.webContents.send(IPC.dataChanged);
      }
    },
  });
  hadCloud = license.state().cloud;
  // Windows shows notifications of an app only with its id (the same as the installer's appId).
  app.setAppUserModelId(APP_ID);
  // A click opens the screen of the notification: Alerts for the rules, the Goblin Manager for its own.
  const notifierFor = (screen: "alerts" | "goblin") => ({
    supported: () => Notification.isSupported(),
    show: (title: string, body: string) => {
      if (HARNESS) return; // the UI harness never pops notifications on the PC
      const note = new Notification({ title, body, icon: process.platform === "win32" ? trayIcon() : appIcon() });
      note.on("click", () => showWindow(screen));
      note.show();
    },
  });
  const notifier = notifierFor("alerts");
  const alertsChanged = (): void => window?.webContents.send(IPC.alertsChanged);
  // The Goblin Manager's switches of the 7 old kinds turn their rules on and off. Without the cloud
  // there is no Goblin Manager: the alert rules work by their own switch only.
  alerts = new AlertService(db, logger, () => settings.all(), notifier, Date.now, () => new Date().getHours(), alertsChanged,
    (kind) => !license.state().cloud || legacyKindEnabled(settings.all().goblin, kind));
  goblin = new GoblinService({ db, logger, settings: () => settings.all(), notifier: notifierFor("goblin"), allowed: () => license.state().cloud,
    onChange: () => {
      alertsChanged();
      goblinCloud?.changed();
    } });
  if (cloud) {
    const client = cloud;
    // The phone's Goblin Manager: the results of this one (cloud + Google + cloud copy, like the history).
    goblinCloud = new CloudGoblin({
      db, cloud: client, logger, build: () => buildGoblinCloud(db, goblin),
      allowed: () => mayExportGoblin({ cloudBackup: settings.all().cloudBackup, provider: client.auth.status().provider, cloud: license.state().cloud }),
    });
  }
  sync = new SyncService({ db, logger, settings: () => settings.all(), cloudConfig: config, cloud, housesDir: join(userData, "houses"),
    // Only with the cloud open it sends its scans and downloads the community (every 10 minutes); else local.
    cloudAccess: cloudOpen,
    // Always queued (one entry per file): the timer below sends it only with the option and the cloud,
    // so a file read while the cloud was off still goes up when it comes back.
    onFileRead: (file) => {
      backup?.changed({ path: file.path, account: file.account, gameFolder: file.flavor });
    },
    onData: () => {
    history?.changed();
    reviveForgotten();
    applyScope(db, settings.all().server, folders(), settings.all().hiddenFolders); // a new character may bring a new server
    // The addon's answer may have changed (shared or 100% local), then the characters (the server).
    void license.modeChanged().then(() => license.charactersChanged());
    // After every file read and every new community snapshot. Without the cloud: your own data, no Goblin Manager.
    if (license.state().allowed) {
      alerts.check();
      if (license.state().cloud) goblin.check();
    }
    forgetHourlyRows();
    window?.webContents.send(IPC.dataChanged);
  }, parse: parseInWorker });
  // Also every few minutes: an auction ending, a cooldown ready, the morning summary need no new data.
  setInterval(() => {
    if (!license.state().allowed) return;
    alerts.check();
    if (license.state().cloud) goblin.check();
  }, ALERTS_EVERY_MS).unref?.();
  // Updates come from the public update folder of the project's Storage (see updater.ts).
  // Only the installed app updates itself; APEDO_UPDATE_HOST points it to a local test server.
  // Linux: only a running AppImage (APPIMAGE) updates itself; the new file takes its place.
  updater = new Updater({
    currentVersion: app.getVersion(),
    bucket: config.storageBucket,
    dir: join(userData, "updates"),
    logger,
    enabled: app.isPackaged || Boolean(localTestHost(process.env.APEDO_UPDATE_HOST)),
    emulator: localTestHost(process.env.APEDO_UPDATE_HOST),
    // 100% local: only the Cloudflare copy, never Firebase.
    firebase: () => !localMode(),
    run: (file, args) => {
      spawn(file, args, { detached: true, stdio: "ignore" }).unref();
    },
    quit: () => app.quit(),
    // The app closes for a moment while the update installs: the system's notification says so (it
    // stays on the screen after the app quits). A short wait lets it out.
    installing: (version) => {
      if (HARNESS || !Notification.isSupported()) return;
      const language = settings.all().language;
      const body = mainText(language, "update.installing", { version }) ?? (language === "pt-BR"
        ? `Instalando a versão ${version}. O app abre de novo sozinho, em instantes.`
        : `Installing version ${version}. The app opens again by itself in a moment.`);
      new Notification({ title: APP_NAME, body, icon: process.platform === "win32" ? trayIcon() : appIcon() }).show();
      return new Promise<void>((resolve) => setTimeout(resolve, 1200));
    },
    platform: process.platform,
    appImage: APPIMAGE,
    // The new AppImage, with the same flags (a restart shows the window: no --hidden).
    relaunch: (execPath) => app.relaunch({ execPath, args: process.argv.slice(1).filter((a) => a !== "--hidden") }),
  });
  // The addon updates from the same public update folder (only the installed app, or a local test host).
  addonUpdater = new AddonUpdater({
    bucket: config.storageBucket,
    logger,
    // Every WoW install of this PC (Settings, the registry, the usual folders of every drive); the UI
    // harness looks only at its own fake install.
    places: () => {
      const s = settings.all();
      return HARNESS ? addonPlaces(s.wowRoot, s.hiddenFolders, [], () => "") : addonPlaces(s.wowRoot, s.hiddenFolders);
    },
    allowed: () => app.isPackaged || Boolean(localTestHost(process.env.APEDO_UPDATE_HOST)),
    auto: () => settings.all().addonAutoUpdate,
    emulator: localTestHost(process.env.APEDO_UPDATE_HOST),
    firebase: () => !localMode(),
    onChange: (status) => window?.webContents.send(IPC.addonUpdateChanged, status),
    onInstalled: (done) => window?.webContents.send(IPC.addonInstalled, done),
  });
  registerIpc();
  // A version downloaded in an earlier run installs now, before the window shows (Windows never
  // installs while the app closes: updater.ts says why). Nothing waits: the window shows as always.
  holdWindow = updater.waiting() !== null;
  createWindow();
  if (holdWindow) {
    void updater.installAtStart().then((installing) => {
      holdWindow = false;
      if (!installing && windowReady && (!startHidden || !settings.all().runInBackground)) window?.show();
    });
  }
  applyBackground();
  sync.start();
  void license.check();
  setInterval(() => void license.check(), CHECK_EVERY_MS).unref?.();
  setInterval(() => {
    if (backup && settings.all().cloudBackup && cloud?.auth.status().provider === "google" && cloudOpen()) {
      void backup.flush().catch((error: Error) => logger.warn("backup", "not sent", { error: error.message }));
      // The whole history for the phone (the addon files hold only 30 days).
      if (history) {
        void history.flush().catch((error: Error) => logger.warn("history", "not sent", { error: error.message }));
      }
      // The Goblin Manager's results for the phone (Today, Summary, the newest alerts).
      void goblinCloud?.flush().catch((error: Error) => logger.warn("goblin", "not sent", { error: error.message }));
    }
  }, 60_000).unref?.();
  updater.start((status) => window?.webContents.send(IPC.updateChanged, status));
  if (!HARNESS) addonUpdater.start();
}

// The data folder (identity.ts: the old one moves to the new name once).
// Before the single-instance lock: the lock lives in this folder too.
const dataFolder = userDataFolder(app.getPath("appData"), app.commandLine.hasSwitch("user-data-dir"));
if (dataFolder) app.setPath("userData", dataFolder);

/**
 * Windows: the installer the last start began is still at work (updater.installRunning). This start
 * would hold the files it replaces: it ends at once, and the installer opens the new version.
 */
function installerAtWork(): boolean {
  return process.platform === "win32" && app.isPackaged
    && installRunning(join(app.getPath("userData"), "updates"), app.getVersion());
}

/**
 * The app could not start (a database that does not open, a disk that is full): a plain message
 * and the app ends. Before, it kept running with no window, and every new start found that one and
 * ended without a word: the app "did not open". After the window exists the app works: only the log.
 */
function startFailed(error: Error): void {
  try {
    logger?.error("app", "did not start", { error: error.message });
  } catch {
    // The log is what failed.
  }
  if (window) return;
  const language = languageOfLocale(app.getLocale());
  const text = mainText(language, "app.nostart") ?? (language === "pt-BR"
    ? "O app não conseguiu abrir. Mande para nós o arquivo mais novo desta pasta:"
    : "The app could not start. Please send us the newest file of this folder:");
  dialog.showErrorBox(APP_NAME, `${text}\n${join(app.getPath("userData"), "logs")}\n\n${error.message.slice(0, 300)}`);
  app.exit(1);
}

if (!app.requestSingleInstanceLock() || installerAtWork()) {
  app.quit();
} else {
  app.on("second-instance", () => showWindow());
  app.on("before-quit", () => {
    quitting = true;
  });
  void app.whenReady().then(start).catch(startFailed);
  app.on("will-quit", () => {
    updater?.installOnQuit(); // Linux: the new AppImage takes its place. Windows: at the next start.
  });
  app.on("window-all-closed", () => {
    if (!quitting && settings?.all().runInBackground) return; // alive in the tray
    sync?.stop();
    updater?.stop();
    db?.close();
    app.quit();
  });
}
