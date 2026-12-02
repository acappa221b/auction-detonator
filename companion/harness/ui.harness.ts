/**
 * The UI/UX harness: opens the real Companion on demo data and walks every screen in dark and
 * light, Portuguese and English, at the smallest, the usual and a large window. For each screen:
 * a screenshot, the AAA checks (checks.ts), axe-core (WCAG 2.1 AA and best practices), the time it
 * took, and the keyboard focus. Then companion/harness/out/report.html with everything.
 *
 * npm run harness:ui   (builds the app first). Any error fails the run.
 */
import AxeBuilder from "@axe-core/playwright";
import { existsSync, mkdirSync, readdirSync, renameSync, rmSync } from "node:fs";
import { join } from "node:path";
import { afterAll, describe, expect, it } from "vitest";
import { BETA_CHARACTER, COMPANION, launch, openScreen, setLook, setSize, type Harness } from "./app";
import { focusShows, inspectScreen, type Issue } from "./checks";
import { diffWithPrevious, writeReport, type Shot } from "./report";

const OUT = join(COMPANION, "harness", "out");
const LATEST = join(OUT, "latest");
const PREVIOUS = join(OUT, "previous");
const startedAt = Date.now();
const shots: Shot[] = [];
const SLOW_MS = 1_200;

if (existsSync(LATEST)) {
  rmSync(PREVIOUS, { recursive: true, force: true });
  renameSync(LATEST, PREVIOUS);
}
mkdirSync(LATEST, { recursive: true });

interface Look {
  theme: "dark" | "light";
  language: string;
  width: number;
  height: number;
  /** Goes into the file names: "empty", "real-1"... */
  tag?: string;
}

const LOOKS: Look[] = [
  { theme: "dark", language: "pt-BR", width: 1320, height: 840 },
  { theme: "light", language: "en", width: 1320, height: 840 },
  { theme: "dark", language: "en", width: 980, height: 620 },
  { theme: "light", language: "pt-BR", width: 1680, height: 1050 },
  // The long languages at the smallest window, the others at the usual one.
  { theme: "dark", language: "de", width: 980, height: 620 },
  { theme: "light", language: "ru", width: 1320, height: 840 },
  { theme: "dark", language: "fr", width: 1320, height: 840 },
  { theme: "light", language: "zh-CN", width: 1320, height: 840 },
];

const slug = (s: string): string => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^\w]+/g, "-").replace(/^-|-$/g, "").toLowerCase();

async function capture(h: Harness, look: Look, screen: string, ms: number, extra = ""): Promise<Shot> {
  const page = h.page;
  // Vitest may name functions with a helper the window does not have.
  await page.evaluate("window.__name = window.__name || ((f) => f)");
  const title = (await page.locator("main h1").first().textContent().catch(() => null))?.trim() || screen;
  const size = `${look.width}x${look.height}`;
  const base = `${slug(screen)}${extra}-${look.theme}-${look.language}-${size}${look.tag ? `-${look.tag}` : ""}`;
  const file = `${base}.png`;
  await page.screenshot({ path: join(LATEST, file), animations: "disabled" });
  const issues: Issue[] = await page.evaluate(inspectScreen);
  if (ms > SLOW_MS) issues.push({ rule: "fast-screen", severity: "error", message: `${ms} ms to be ready`, where: screen });
  const errors = h.consoleErrors.splice(0);
  for (const e of errors) issues.push({ rule: "console-clean", severity: "error", message: e.slice(0, 200), where: screen });
  const axe = await new AxeBuilder({ page }).setLegacyMode(true).withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "best-practice"]).analyze();
  const shot: Shot = {
    screen, title: `${title}${extra ? ` (${extra.replace(/^-/, "")})` : ""}`, theme: look.theme, language: look.language, size, file: `latest/${file}`, ms, issues,
    axe: axe.violations.map((v) => ({ id: v.id, impact: v.impact ?? null, help: v.help, nodes: v.nodes.length,
      targets: v.nodes.slice(0, 4).map((n) => `${n.target.join(" ")}${n.any[0]?.message ? ` (${n.any[0].message.slice(0, 90)})` : ""}`) })),
    changed: diffWithPrevious(join(LATEST, file), join(PREVIOUS, file)),
  };
  shots.push(shot);
  // A long screen: a second picture of its end.
  const tall = await page.evaluate(() => {
    const main = document.querySelector("main.content");
    if (!main || main.scrollHeight <= main.clientHeight + 40) return false;
    main.scrollTop = main.scrollHeight;
    return true;
  });
  if (tall && !extra) {
    const endFile = `${base.replace(slug(screen), `${slug(screen)}-end`)}.png`;
    await page.waitForTimeout(80);
    await page.screenshot({ path: join(LATEST, endFile), animations: "disabled" });
    shots.push({ ...shot, title: `${shot.title} (end)`, file: `latest/${endFile}`, issues: [], axe: [], changed: diffWithPrevious(join(LATEST, endFile), join(PREVIOUS, endFile)) });
    await page.evaluate(() => {
      const main = document.querySelector("main.content");
      if (main) main.scrollTop = 0;
    });
  }
  return shot;
}

/** Goblin Manager: the Alerts tab (one alert open with its filters) and the Summary tab, opened by clicking. */
async function goblinTabs(h: Harness, look: Look, name: string): Promise<void> {
  const tabs = h.page.locator(".gm-tabs [role=tab]");
  for (const [i, extra] of [[1, "-alerts"], [2, "-summary"]] as const) {
    await tabs.nth(i).click();
    await h.page.waitForSelector(`.gm-tabs [role=tab]:nth-child(${i + 1})[aria-selected=true]`);
    await h.page.waitForTimeout(100);
    await capture(h, look, name, 0, extra);
  }
  await tabs.nth(0).click();
}

/** Alerts: the Rules tab (the rules and when and where to show), opened by clicking; then back to Alerts. */
async function alertTabs(h: Harness, look: Look, name: string): Promise<void> {
  const tabs = h.page.locator("#al-tab-rules");
  if (!(await tabs.count())) return;
  await tabs.click();
  await h.page.waitForSelector("#al-tab-rules[aria-selected=true]");
  // How the app starts and closes is in Settings > General: only the notification options here.
  expect(await h.page.locator("#al-panel-rules .options-grid input[type=checkbox]").count()).toBe(1);
  await h.page.waitForTimeout(100);
  await capture(h, look, name, 0, "-rules");
  await h.page.locator("#al-tab-alerts").click();
}

/** Settings: the Game, Sync and Account tabs, opened by clicking; then back to General. */
async function settingsTabs(h: Harness, look: Look, name: string): Promise<void> {
  if (!(await h.page.locator("#set-tab-general").count())) return;
  // The background and start-with-the-computer options live here, and no longer in Alerts.
  expect(await h.page.locator("#set-panel-general #startup input[type=checkbox]").count()).toBe(2);
  for (const id of ["game", "sync", "account"]) {
    await h.page.locator(`#set-tab-${id}`).click();
    await h.page.waitForSelector(`#set-tab-${id}[aria-selected=true]`);
    await h.page.waitForTimeout(100);
    await capture(h, look, name, 0, `-${id}`);
  }
  await h.page.locator("#set-tab-general").click();
}

async function walk(h: Harness, look: Look, withExtras: boolean): Promise<void> {
  await setLook(h, look.theme, look.language);
  await setSize(h, look.width, look.height);
  const count = await h.page.locator(".sidebar .nav-item").count();
  expect(count).toBeGreaterThan(5);
  for (let i = 0; i < count; i++) {
    const name = (await h.page.locator(".sidebar .nav-item").nth(i).textContent())?.trim() ?? `screen-${i}`;
    const id = await h.page.locator(".sidebar .nav-item").nth(i).getAttribute("data-module");
    const ms = await openScreen(h, i);
    // The menu text ends with a phase tag (F6) or the unread count (12): not part of the name.
    // The file name: the screen's own name, or its id when the name has no Latin letters (Russian, Chinese).
    const plain = name.replace(/(F\d+|\d+)$/, "");
    await capture(h, look, slug(plain) ? plain : id ?? `screen-${i}`, ms);
    // The item page also at the smallest and the biggest window (its hourly charts change layout there).
    if ((withExtras || look.width !== 1320) && id === "search") {
      // The item tooltip, like the game's: the mouse on the first item name.
      const firstItem = h.page.locator("main .item[data-item]").first();
      if (await firstItem.count()) {
        await firstItem.hover();
        await h.page.waitForSelector(".item-tip .item-tip-name", { timeout: 5_000 }).catch(() => undefined);
        await capture(h, look, name, 0, "-tooltip");
        await h.page.mouse.move(2, 2);
      }
      // Search: the page of an item (price chart, sales, stock). Twice: an item with an odd id (the hourly
      // charts from your scans) and one with an even id (the auction house view: index.ts, harness only).
      for (const kind of ["scans", "house"] as const) {
        const ids = await h.page.locator("main tr.clickable .item[data-item]").evaluateAll((els) => els.map((el) => Number(el.getAttribute("data-item"))));
        const index = ids.findIndex((itemId) => itemId % 2 === (kind === "house" ? 0 : 1));
        if (index < 0) continue;
        const row = h.page.locator("main tr.clickable").nth(index);
        const tag = kind === "house" ? "-house" : "";
        await row.click();
        await h.page.waitForSelector(".price-chart");
        await h.page.waitForTimeout(150);
        if (kind === "scans") await capture(h, look, name, 0, "-item");
        // The hourly charts (HourlySection.tsx): the section, then its table and the past weeks.
        const hourly = h.page.locator("main .hourly");
        await hourly.waitFor({ timeout: 5_000 }).catch(() => undefined);
        if (await hourly.count()) {
          // Scroll the content (not the window): the section's top at the top of the screen.
          await hourly.evaluate((el) => {
            const main = el.closest("main.content");
            if (main) main.scrollTop += el.getBoundingClientRect().top - main.getBoundingClientRect().top - 8;
          });
          await capture(h, look, name, 0, `-hourly${tag}`);
          const pastWeeks = hourly.locator(".pager button[aria-pressed]");
          if (await pastWeeks.count()) await pastWeeks.first().click();
          const tableButton = hourly.locator(".hourly-subhead .segmented button").nth(1);
          if (await tableButton.count()) await tableButton.click();
          await h.page.waitForTimeout(100);
          // The table's block at the top (a click scrolls the page only a little: the pager would sit under the top bar).
          await hourly.locator(".heat-table").first().evaluate((el) => {
            const block = el.closest(".hourly-block") ?? el;
            const main = el.closest("main.content");
            if (main) main.scrollTop += block.getBoundingClientRect().top - main.getBoundingClientRect().top - 8;
          }).catch(() => undefined);
          await capture(h, look, name, 0, `-hourly-table${tag}`);
          // A click on a day of the calendar opens its week.
          const day = hourly.locator(".cal-day").first();
          if (await day.count()) {
            await day.click();
            await h.page.waitForTimeout(400);
            await capture(h, look, name, 0, `-hourly-day${tag}`);
          }
        }
        await h.page.keyboard.press("Escape");
        await h.page.waitForSelector("main tr.clickable", { timeout: 5_000 }).catch(() => undefined);
      }
      // The "Hour by hour" view: your items with now vs usual, the hour pattern and the reset (HourlyTable.tsx).
      const hourlyView = h.page.locator("main .toolbar .segmented").first().locator("button").nth(1);
      if (await hourlyView.count()) {
        await hourlyView.click();
        await h.page.waitForSelector("main .hourly-table, main .hourly-list .empty:not([role=status])", { timeout: 30_000 }).catch(() => undefined);
        await h.page.waitForTimeout(150);
        await capture(h, look, name, 0, "-hourly-list");
        await h.page.locator("main .toolbar .segmented").first().locator("button").nth(0).click();
        await h.page.waitForSelector("main tr.clickable", { timeout: 5_000 }).catch(() => undefined);
      }
    }
    if (id === "goblin") await goblinTabs(h, look, name);
    if (id === "alerts") await alertTabs(h, look, slug(plain) ? plain : id); // the name without the unread count
    if (id === "settings") await settingsTabs(h, look, slug(plain) ? plain : id);
    if (withExtras && id === "transactions") {
      // Transactions: the details of one transaction.
      const row = h.page.locator("main tr.clickable").first();
      if (await row.count()) {
        await row.click();
        await h.page.waitForSelector(".dialog");
        await capture(h, look, name, 0, "-details");
        await h.page.keyboard.press("Escape");
        await h.page.locator(".dialog").waitFor({ state: "detached", timeout: 2_000 }).catch(async () => {
          await h.page.locator(".dialog .button", { hasText: /Fechar|Close/ }).click();
        });
      }
    }
  }
  if (withExtras) {
    await openScreen(h, 0);
    await h.page.keyboard.press("Control+k");
    await h.page.waitForSelector(".palette");
    await capture(h, look, "palette", 0, "-open");
    await h.page.keyboard.press("Escape");
    // The keyboard: every one of the first 30 stops shows where the focus is.
    const missing: string[] = [];
    await h.page.locator("body").click({ position: { x: 5, y: 5 } });
    for (let i = 0; i < 30; i++) {
      await h.page.keyboard.press("Tab");
      const f = await h.page.evaluate(focusShows);
      if (!f.ok) missing.push(f.where);
    }
    if (missing.length > 0) {
      shots[shots.length - 1].issues.push(...missing.slice(0, 8).map((where) => ({ rule: "focus-ring", severity: "error" as const, message: "No visible focus", where })));
    }
  }
}

describe("Companion UI harness", () => {
  let h: Harness | null = null;

  afterAll(async () => {
    await h?.close();
    const { errors, warnings } = writeReport(OUT, shots, startedAt);
    console.log(`\nUI harness: ${shots.length} screenshots, ${errors} errors, ${warnings} warnings -> ${join(OUT, "report.html")}`);
  });

  it("the door: sign in, checking, characters of another account, no internet", async () => {
    for (const license of ["signin", "checking", "conflict", "offline"] as const) {
      const door = await launch({ data: false, license });
      try {
        for (const look of license === "signin" ? [LOOKS[0], LOOKS[1], LOOKS[2]] : [LOOKS[0], LOOKS[1]]) {
          await setLook(door, look.theme, look.language);
          await setSize(door, look.width, look.height);
          await door.page.waitForTimeout(150);
          await capture(door, { ...look, tag: "door" }, `door-${license}`, 0);
        }
      } finally {
        await door.close();
      }
    }
  });

  it("no data yet: open, with the Goblin Manager, and only the heart of Support our team in the top bar", async () => {
    const over = await launch({ data: false, license: "free" });
    try {
      expect(await over.page.locator(".gate-card").count()).toBe(0);
      const state = await over.page.evaluate(async () => {
        const api = (window as unknown as { apedo: { license(): Promise<{ status: string; allowed: boolean; cloud: boolean }> } }).apedo;
        return { license: await api.license() };
      });
      expect(state.license).toMatchObject({ status: "free", allowed: true, cloud: true });
      expect(await over.page.locator('.sidebar .nav-item[data-module="goblin"]').count()).toBe(1);
      // No pill about the account in the top bar (only the heart of "Support our team").
      expect(await over.page.locator(".topbar .pill", { hasText: /^(Grátis|Free)$/ }).count()).toBe(0);
    } finally {
      await over.close();
    }
  });

  it("100% local: opens without a sign-in, says so in the top bar, and the Settings show the mode", async () => {
    const local = await launch({ license: "local" });
    try {
      expect(await local.page.locator(".gate-card").count()).toBe(0);
      expect(await local.page.locator('.sidebar .nav-item[data-module="goblin"]').count()).toBe(0);
      for (const look of [LOOKS[0], LOOKS[1], LOOKS[2]]) {
        await setLook(local, look.theme, look.language);
        await setSize(local, look.width, look.height);
        const pill = local.page.locator(".topbar .pill", { hasText: /100% local/ });
        expect(await pill.count()).toBe(1);
        await pill.click();
        await local.page.waitForSelector("#datamode");
        await local.page.waitForTimeout(150);
        // Nothing of the cloud: no sign-in button, no community cloud card.
        expect(await local.page.locator(".button", { hasText: /Google/ }).count()).toBe(0);
        expect(await local.page.locator(".card h2", { hasText: /^(Nuvem da comunidade|Community cloud)$/ }).count()).toBe(0);
        expect(await local.page.locator(".button", { hasText: /^(Sair da conta|Sign out)$/ }).count()).toBe(0);
        await capture(local, { ...look, tag: "local" }, "local-mode", 0);
      }
    } finally {
      await local.close();
    }
  });

  it("Support our team: a thank you and the two donations; the phone app has its own button", async () => {
    const app = await launch();
    try {
      for (const look of [LOOKS[0], LOOKS[1], LOOKS[2], LOOKS[4]]) {
        await setLook(app, look.theme, look.language);
        await setSize(app, look.width, look.height);
        const button = app.page.locator(".topbar .support-pill");
        expect(await button.count()).toBe(1);
        await button.click();
        await app.page.waitForSelector(".donate-dialog");
        await app.page.waitForTimeout(100);
        // PayPal and Patreon: voluntary, they turn nothing on.
        expect(await app.page.locator(".donate-box .button").count()).toBe(2);
        // The phone app is no longer here (16/11/2026): it has its own button.
        expect(await app.page.locator(".donate-dialog .button", { hasText: /iPhone|Android/ }).count()).toBe(0);
        await capture(app, { ...look, tag: "support" }, "support-our-team", 0);
        await app.page.keyboard.press("Escape");
        await app.page.locator(".donate-dialog").waitFor({ state: "detached", timeout: 2_000 });
        // "Phone app": the App Store and Google Play, only in the Companion (never on the site).
        const phone = app.page.locator(".topbar .phone-pill");
        expect(await phone.count()).toBe(1);
        await phone.click();
        await app.page.waitForSelector(".phone-dialog");
        await app.page.waitForTimeout(100);
        expect(await app.page.locator(".phone-stores .button").count()).toBe(2);
        expect(await app.page.locator(".phone-stores .button", { hasText: /iPhone/ }).count()).toBe(1);
        expect(await app.page.locator(".phone-stores .button", { hasText: /Android/ }).count()).toBe(1);
        await capture(app, { ...look, tag: "phone" }, "phone-app", 0);
        await app.page.keyboard.press("Escape");
        await app.page.locator(".phone-dialog").waitFor({ state: "detached", timeout: 2_000 });
      }
    } finally {
      await app.close();
    }
  });

  it("welcome steps: look, game, server, what each screen does", async () => {
    const welcome = await launch({ onboarding: true });
    try {
      for (const look of [LOOKS[0], LOOKS[2]]) {
        await setLook(welcome, look.theme, look.language);
        await setSize(welcome, look.width, look.height);
        // Wait for the demo file: the game step turns green, the server step lists the server.
        await welcome.page.locator(".onb-actions .button.primary").click();
        await welcome.page.waitForSelector(".setup-step.done:nth-child(5)", { timeout: 60_000 }).catch(() => undefined);
        await welcome.page.locator(".onb-actions .button", { hasText: /Voltar|Back/ }).click();
        for (let step = 0; step < 4; step++) {
          await welcome.page.waitForTimeout(200);
          await capture(welcome, { ...look, tag: "welcome" }, `welcome-${step + 1}`, 0);
          if (step < 3) await welcome.page.locator(".onb-actions .button.primary").click();
        }
      }
    } finally {
      await welcome.close();
    }
  });

  it("first run: no data yet, every screen explains what to do", async () => {
    const empty = await launch({ data: false, license: "free", email: "player@gmail.com" });
    try {
      await walk(empty, { theme: "dark", language: "pt-BR", width: 1320, height: 840, tag: "empty" }, false);
      for (const s of shots) s.title = `${s.title} · empty`;
    } finally {
      await empty.close();
    }
  });

  it("demo data: every screen, both themes, both languages, three sizes", async () => {
    h = await launch();
    // A few alert rules, so the Alerts screen shows rules and a history.
    await h.page.evaluate(async () => {
      const api = (window as unknown as { apedo: { addAlertRule(r: unknown): Promise<unknown> } }).apedo;
      const base = { itemId: null, itemName: null, threshold: null, percent: null, days: null, cooldownMinutes: 60, enabled: true };
      await api.addAlertRule({ ...base, kind: "price_below", itemId: 14047, itemName: "Runecloth", threshold: 50_000 });
      await api.addAlertRule({ ...base, kind: "price_change", itemId: 13468, itemName: "Black Lotus", percent: 3 });
      await api.addAlertRule({ ...base, kind: "undercut" });
      await api.addAlertRule({ ...base, kind: "sold", cooldownMinutes: 15 });
      await api.addAlertRule({ ...base, kind: "mail_expiring", days: 30 });
      // Two item lists, like a player makes them.
      const lists = (window as unknown as { apedo: { saveList(l: unknown): Promise<unknown> } }).apedo;
      await lists.saveList({ name: "Farm de tecido", items: [
        { itemId: 14047, qty: 200, target: 4_500 }, { itemId: 4338, qty: 80, target: null }, { itemId: 4306, qty: 120, target: 1_200 },
      ] });
      await lists.saveList({ name: "Raros para revender", items: [
        { itemId: 13468, qty: 5, target: 600_000 }, { itemId: 12360, qty: 10, target: null }, { itemId: 19019, qty: 1, target: null },
      ] });
    });
    // The Forever Beta folder next to _forever_ is another game (deleted 26/10/2026): never read,
    // never a server, never updated; the top shows Forever only, as a label.
    const seen = await h.page.evaluate(async () => {
      const api = (window as unknown as { apedo: {
        servers(): Promise<{ servers: Array<{ key: string; characters: Array<{ name: string }> }>; current: string }>;
        findSavedVariables(): Promise<Array<{ flavor: string; game: string }>>;
        addonUpdateStatus(): Promise<{ installed: Array<{ folder: string }>; targets: string[] }>;
      } }).apedo;
      return { scope: await api.servers(), files: await api.findSavedVariables(), addon: await api.addonUpdateStatus() };
    });
    expect(seen.scope.servers.map((s) => s.key)).toEqual(["_forever_", "_forever_|rules:pvp"]); // the folder, then its kind of realm
    expect(seen.scope.current).toBe("_forever_");
    expect(seen.scope.servers.flatMap((s) => s.characters.map((c) => c.name))).not.toContain(BETA_CHARACTER);
    expect(seen.files.find((f) => f.flavor === "_classic_beta_")?.game).toBe("other");
    expect(seen.addon.installed.map((i) => i.folder)).toEqual(["_forever_"]);
    expect(seen.addon.targets).not.toContain("_classic_beta_");
    // The game, then its one kind of realm (05/11/2026): never the realm's inner name.
    await expect.poll(() => h!.page.locator(".topbar .server-name").allTextContents()).toEqual(["Forever", "PvP"]);
    expect(await h.page.locator(".topbar .server-picker:not(.lang-picker) select").count()).toBe(0);
    expect(await h.page.locator("body").textContent()).not.toMatch(/Forever Beta/);
    for (const [i, look] of LOOKS.entries()) await walk(h, look, i < 2);
    // The Painel's heatmap (17/11/2026): a click on a box lists its busiest items; a click on an
    // item opens its page in the Auction house screen.
    for (const look of [LOOKS[0], LOOKS[2]]) {
      await setLook(h, look.theme, look.language);
      await setSize(h, look.width, look.height);
      await h.page.locator('.sidebar .nav-item[data-module="dashboard"]').click();
      const tile = h.page.locator(".heat-card .heat-tile").first();
      await tile.waitFor({ timeout: 10_000 });
      await tile.click();
      await h.page.waitForSelector(".heat-items tbody tr");
      expect(await tile.getAttribute("aria-pressed")).toBe("true");
      // From the top, like every screen (the list is in the second picture, the end of the page).
      await h.page.evaluate(() => {
        const main = document.querySelector("main.content");
        if (main) main.scrollTop = 0;
      });
      await capture(h, { ...look, tag: "heatmap" }, "heatmap-items", 0);
      await h.page.locator(".heat-items tbody tr").first().click();
      await expect.poll(() => h!.page.locator('.sidebar .nav-item[data-module="search"]').getAttribute("aria-current")).toBe("page");
    }
  });

  // Your own data (never committed): every addon file in companion/harness/real/.
  const realDir = join(COMPANION, "harness", "real");
  const realFiles = existsSync(realDir) ? readdirSync(realDir).filter((f) => f.toLowerCase().endsWith(".lua")) : [];
  it.skipIf(realFiles.length === 0)("real data: your own addon files", async () => {
    for (const [n, file] of realFiles.entries()) {
      const real = await launch({ file: join(realDir, file) });
      try {
        const first = shots.length;
        await walk(real, { theme: "dark", language: "pt-BR", width: 1320, height: 840, tag: `real-${n + 1}` }, false);
        for (const s of shots.slice(first)) s.title = `${s.title} · real (${file})`;
      } finally {
        await real.close();
      }
    }
  });

  it("TBC (28/10/2026): the game at the top, then the realm", async () => {
    const r = await launch({ tbc: true });
    try {
      const servers = async (): Promise<{ servers: Array<{ key: string }>; current: string }> => r.page.evaluate(async () =>
        (window as unknown as { apedo: { servers(): Promise<{ servers: Array<{ key: string }>; current: string }> } }).apedo.servers());
      await expect.poll(async () => (await servers()).servers.map((s) => s.key).sort(), { timeout: 60_000 })
        .toEqual(["_anniversary_", "_anniversary_|Dreamscythe", "_anniversary_|Nightslayer", "_forever_", "_forever_|rules:pvp"]);
      await r.page.reload();
      await r.page.waitForSelector(".shell");
      const selects = r.page.locator(".topbar .server-picker:not(.lang-picker) select");
      await selects.first().selectOption("_anniversary_");
      await expect.poll(() => selects.count()).toBe(2);
      const realms = await selects.nth(1).locator("option").allTextContents();
      expect(realms.slice(1)).toEqual(["Dreamscythe", "Nightslayer"]); // after "every realm"
      await selects.nth(1).selectOption("_anniversary_|Dreamscythe");
      await expect.poll(async () => (await servers()).current).toBe("_anniversary_|Dreamscythe");
      await r.page.locator(".topbar").screenshot({ path: join(LATEST, "tbc-topbar.png"), animations: "disabled" });
      await selects.first().selectOption("_forever_");
      await expect.poll(() => selects.count()).toBe(1);
    } finally {
      await r.close();
    }
  });

  it("passes every check (see companion/harness/out/report.html)", () => {
    const errors = shots.flatMap((s) => [
      ...s.issues.filter((i) => i.severity === "error").map((i) => `${s.file}: ${i.rule}: ${i.message} @ ${i.where}`),
      ...s.axe.filter((a) => a.impact === "serious" || a.impact === "critical").map((a) => `${s.file}: axe ${a.id}: ${a.help}`),
    ]);
    expect(errors.slice(0, 40)).toEqual([]);
  });
});
