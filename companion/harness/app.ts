/**
 * Starts the real Companion (the built app in companion/out) with Playwright, on a made-up WoW
 * folder full of demo data, in its own user data folder. It never touches the real game folder,
 * the real app data or the cloud (sharing and community prices stay off).
 */
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { _electron as electron, type ElectronApplication, type Page } from "playwright";
import { buildAddonFile } from "./fixture";

export const ROOT = resolve(__dirname, "../..");
export const COMPANION = resolve(__dirname, "..");

export interface Harness {
  app: ElectronApplication;
  page: Page;
  dir: string;
  /** Errors the window wrote to its console. */
  consoleErrors: string[];
  close(): Promise<void>;
}

export interface LaunchOptions {
  /** false = an empty WoW folder (first run, empty states). */
  data?: boolean;
  now?: number;
  /** A real addon file (companion/harness/real/*.lua) instead of the demo data. */
  file?: string;
  /** The license the app gets (never asked to the server). Default: "free" (the cloud open), so every screen opens. */
  license?: "free" | "conflict" | "signin" | "offline" | "checking" | "local";
  /** Stay on the welcome steps (a new install shows them once). Default: they were done. */
  onboarding?: boolean;
  /** The e-mail of the fake license (a team e-mail shows Admin and Diagnostics). */
  email?: string;
  /** A _anniversary_ folder too, with characters on two realms (TBC, 28/10/2026). */
  tbc?: boolean;
}

/** What the window shows first: the app, or the door (sign in...). */
const SHELL = (options: LaunchOptions): string =>
  ["free", "local", undefined].includes(options.license) ? ".shell, .onboarding" : ".gate-card";

/** A character of the deleted Forever Beta: the harness checks it never shows. */
export const BETA_CHARACTER = "Betaonly";

/**
 * The install as WoW: Forever makes it (26/10/2026): .build.info at the top, the _forever_ folder,
 * and the old _classic_beta_ folder of the Forever Beta (deleted: another game, never read).
 */
function makeWow(dir: string, options: LaunchOptions): string {
  const root = join(dir, "World of Warcraft");
  const game = join(root, "_forever_");
  mkdirSync(join(game, "Interface", "AddOns", "AuctionDetonator"), { recursive: true });
  writeFileSync(join(root, ".build.info"), [
    "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Version!STRING:0|Product!STRING:0",
    "us|1|a1|b1|1.60.2.71000|wow_forever",
    "us|1|a2|b2|1.60.1.70425|wow_classic_beta",
  ].join("\r\n"));
  writeFileSync(join(game, ".flavor.info"), "Product Flavor!STRING:0\r\nwow_forever\r\n");
  const beta = join(root, "_classic_beta_");
  const betaSv = join(beta, "WTF", "Account", "DEMO", "SavedVariables");
  mkdirSync(join(beta, "Interface", "AddOns", "AuctionDetonator"), { recursive: true });
  mkdirSync(betaSv, { recursive: true });
  writeFileSync(join(beta, ".flavor.info"), "Product Flavor!STRING:0\r\nwow_classic_beta\r\n");
  writeFileSync(join(beta, "Interface", "AddOns", "AuctionDetonator", "AuctionDetonator.toc"), "## Interface: 16001\n## Version: v0.0.1\n");
  writeFileSync(join(betaSv, "AuctionDetonator.lua"), `AUCTIONDETONATOR_ACCOUNT = {
["chars"] = { ["Player-9999-0BE7A000"] = { ["name"] = "${BETA_CHARACTER}", ["class"] = "ROGUE", ["faction"] = "Horde", ["realm"] = "ClassicBetaPvE", ["ruleset"] = "normal" } },
}
`);
  writeFileSync(join(game, "Interface", "AddOns", "AuctionDetonator", "AuctionDetonator.toc"), "## Interface: 16001\n## Title: Auction Detonator\n");
  if (options.tbc) {
    // TBC (28/10/2026): the _anniversary_ folder, its product "wow", characters on two realms.
    const tbc = join(root, "_anniversary_");
    const tbcSv = join(tbc, "WTF", "Account", "DEMO", "SavedVariables");
    mkdirSync(join(tbc, "Interface", "AddOns", "AuctionDetonator"), { recursive: true });
    mkdirSync(tbcSv, { recursive: true });
    writeFileSync(join(root, ".build.info"), [
      "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Version!STRING:0|Product!STRING:0",
      "us|1|a1|b1|1.60.2.71000|wow_forever",
      "us|1|a2|b2|1.60.1.70425|wow_classic_beta",
      "us|1|a3|b3|2.5.6.70577|wow_anniversary",
    ].join("\r\n"));
    writeFileSync(join(tbc, ".flavor.info"), "Product Flavor!STRING:0\r\nwow_anniversary\r\n");
    writeFileSync(join(tbc, "Interface", "AddOns", "AuctionDetonator", "AuctionDetonator.toc"), "## Interface: 20506\n## Title: Auction Detonator\n");
    writeFileSync(join(tbcSv, "AuctionDetonator.lua"), `AUCTIONDETONATOR_ACCOUNT = {
["chars"] = {
  ["Player-3209-0AAAAAAA"] = { ["name"] = "Maiadazor", ["class"] = "MAGE", ["faction"] = "Horde", ["realm"] = "Dreamscythe", ["lastSeen"] = ${Math.floor(Date.now() / 1000)} },
  ["Player-3208-0BBBBBBB"] = { ["name"] = "Goblinho", ["class"] = "ROGUE", ["faction"] = "Alliance", ["realm"] = "Nightslayer", ["lastSeen"] = ${Math.floor(Date.now() / 1000) - 60} },
},
}
`);
  }
  if (options.data !== false) {
    const sv = join(game, "WTF", "Account", "DEMO", "SavedVariables");
    mkdirSync(sv, { recursive: true });
    if (options.file) {
      copyFileSync(options.file, join(sv, "AuctionDetonator.lua"));
    } else {
      const now = Math.floor((options.now ?? Date.now()) / 1000);
      writeFileSync(join(sv, "AuctionDetonator.lua"), buildAddonFile({ now }));
    }
  }
  return root;
}

export async function launch(options: LaunchOptions = {}): Promise<Harness> {
  const dir = mkdtempSync(join(tmpdir(), "apedo-ui-"));
  const wowRoot = makeWow(dir, options);
  const env: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined && !k.startsWith("ELECTRON_RENDERER_URL")) env[k] = v;
  const app = await electron.launch({
    executablePath: join(ROOT, "node_modules", "electron", "dist", process.platform === "win32" ? "electron.exe" : "electron"),
    args: [COMPANION, `--user-data-dir=${join(dir, "userdata")}`, "--force-device-scale-factor=1", "--lang=en-US"],
    env: { ...env, APEDO_WOW_ROOT: wowRoot, APEDO_HARNESS: "1", APEDO_LICENSE: options.license ?? "free",
      ...(options.email ? { APEDO_LICENSE_EMAIL: options.email } : {}) },
    timeout: 60_000,
  });
  const page = await app.firstWindow();
  const consoleErrors: string[] = [];
  page.on("console", (m) => {
    if (m.type() === "error") consoleErrors.push(m.text());
  });
  page.on("pageerror", (e) => consoleErrors.push(e.message));
  await page.waitForSelector(SHELL(options), { timeout: 30_000 });
  const opens = SHELL(options) !== ".gate-card";
  if (opens && !options.onboarding && await page.locator(".onboarding").count()) {
    await page.evaluate(async () => {
      const api = (window as unknown as { apedo: { setSetting(k: string, v: boolean): Promise<unknown> } }).apedo;
      await api.setSetting("onboardingDone", true);
    });
    await page.reload();
    await page.waitForSelector(".shell", { timeout: 30_000 });
  }
  if (options.data !== false && opens && !options.onboarding) {
    // Wait until the demo file is read and the transactions are built.
    // (waitForFunction takes a promise as "ready": ask in a loop instead.)
    const until = Date.now() + 60_000;
    for (;;) {
      const events = await page.evaluate(async () => {
        const api = (window as unknown as { apedo: { syncStatus(): Promise<{ totals: { events: number } }> } }).apedo;
        return (await api.syncStatus()).totals.events;
      });
      if (events > 0) break;
      if (Date.now() > until) throw new Error("the demo data was never read");
      await page.waitForTimeout(250);
    }
    await page.reload();
    await page.waitForSelector(".shell");
  }
  return {
    app,
    page,
    dir,
    consoleErrors,
    async close() {
      await app.close().catch(() => undefined);
      rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    },
  };
}

/** Theme and language through the app's own settings, then a reload so every screen sees them. */
export async function setLook(h: Harness, theme: "dark" | "light", language: string): Promise<void> {
  await h.page.evaluate(async ([t, l]) => {
    const api = (window as unknown as { apedo: { setSetting(k: string, v: string): Promise<unknown> } }).apedo;
    await api.setSetting("theme", t);
    await api.setSetting("language", l);
  }, [theme, language] as const);
  await h.page.reload();
  await h.page.waitForSelector(".shell, .gate-card, .onboarding");
  await h.page.waitForFunction((t) => document.documentElement.dataset.theme === t, theme);
}

/** The window's content size (the app's minimum is 980 x 620). */
export async function setSize(h: Harness, width: number, height: number): Promise<void> {
  await h.app.evaluate(({ BrowserWindow }, [w, ht]) => {
    const win = BrowserWindow.getAllWindows()[0];
    win.setContentSize(w, ht);
  }, [width, height] as const);
  await h.page.waitForFunction(([w, ht]) => Math.abs(window.innerWidth - w) <= 2 && Math.abs(window.innerHeight - ht) <= 2,
    [width, height] as const, { timeout: 5_000 }).catch(() => undefined);
}

/**
 * Opens a screen from the menu (its position in the menu) and waits until it stops changing:
 * no "…" placeholder and the same content for two frames in a row. Returns the time it took.
 */
export async function openScreen(h: Harness, index: number): Promise<number> {
  const started = Date.now();
  const item = h.page.locator(".sidebar .nav-item").nth(index);
  const id = await item.getAttribute("data-module");
  await item.click();
  await h.page.waitForFunction(() => {
    const main = document.querySelector("main.content");
    if (!main) return false;
    const text = main.textContent ?? "";
    const w = window as unknown as { __last?: string; __same?: number };
    if (text === w.__last) w.__same = (w.__same ?? 0) + 1;
    else {
      w.__last = text;
      w.__same = 0;
    }
    return !text.includes("…") && text.trim().length > 0 && (w.__same ?? 0) >= 3;
  }, null, { polling: 50, timeout: 15_000 }).catch(async (error: Error) => {
    const text = await h.page.locator("main.content").textContent().catch(() => "");
    throw new Error(`${id}: the screen never settled (${error.message.slice(0, 60)}). Text: ${(text ?? "").slice(0, 300)}`);
  });
  return Date.now() - started;
}
