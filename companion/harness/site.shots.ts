/**
 * The site's pictures of the Companion: every screen of the menu, in every language of the app and
 * in both themes, with the demo data (fixture.ts, never real players). They go to
 * site/src/shots/<language>/<theme>/<screen>.jpg.
 *
 * npm run site:shots   (builds the app first; about 160 pictures)
 */
import { mkdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { describe, it } from "vitest";
import { COMPANION, launch, openScreen, setLook, setSize } from "./app";

const OUT = join(COMPANION, "..", "site", "src", "shots");

/** The app's language -> the site's folder. */
const LANGUAGES: Array<[string, string]> = [
  ["en", "en"], ["pt-BR", "pt"], ["de", "de"], ["fr", "fr"], ["es", "es"], ["it", "it"], ["ru", "ru"], ["zh-CN", "zh"],
];
const THEMES = ["dark", "light"] as const;
/** The menu's order (the site shows them in the same order). */
const SCREENS = ["dashboard", "transactions", "reports", "professions", "inventory", "disenchant", "search", "lists", "auctions", "alerts"];

describe("site pictures", () => {
  it("every screen, every language, both themes", async () => {
    // Everything is free for everyone (owner, 03/11/2026): the app as every player gets it.
    const h = await launch({ license: "free" });
    try {
      await h.page.evaluate(async () => {
        const api = (window as unknown as { apedo: { addAlertRule(r: unknown): Promise<unknown>; saveList(l: unknown): Promise<unknown> } }).apedo;
        const base = { itemId: null, itemName: null, threshold: null, percent: null, days: null, cooldownMinutes: 60, enabled: true };
        await api.addAlertRule({ ...base, kind: "price_below", itemId: 14047, itemName: "Runecloth", threshold: 50_000 });
        await api.addAlertRule({ ...base, kind: "price_change", itemId: 13468, itemName: "Black Lotus", percent: 3 });
        await api.addAlertRule({ ...base, kind: "undercut" });
        await api.addAlertRule({ ...base, kind: "sold", cooldownMinutes: 15 });
        await api.addAlertRule({ ...base, kind: "mail_expiring", days: 30 });
        await api.saveList({ name: "Farm", items: [
          { itemId: 14047, qty: 200, target: 4_500 }, { itemId: 4338, qty: 80, target: null }, { itemId: 4306, qty: 120, target: 1_200 },
        ] });
        await api.saveList({ name: "Flip", items: [
          { itemId: 13468, qty: 5, target: 600_000 }, { itemId: 12360, qty: 10, target: null }, { itemId: 19019, qty: 1, target: null },
        ] });
      });
      for (const [language, folder] of LANGUAGES) {
        for (const theme of THEMES) {
          await setLook(h, theme, language);
          await setSize(h, 1320, 840);
          const dir = join(OUT, folder, theme);
          rmSync(dir, { recursive: true, force: true });
          mkdirSync(dir, { recursive: true });
          for (const screen of SCREENS) {
            const index = await h.page.evaluate((id) =>
              [...document.querySelectorAll(".sidebar .nav-item")].findIndex((b) => b.getAttribute("data-module") === id), screen);
            if (index < 0) throw new Error(`no menu item ${screen}`);
            await openScreen(h, index);
            await h.page.mouse.move(1, 1);
            await h.page.waitForTimeout(120);
            await h.page.screenshot({ path: join(dir, `${screen}.jpg`), type: "jpeg", quality: 82, animations: "disabled" });
          }
        }
      }
    } finally {
      await h.close();
    }
  });
});
