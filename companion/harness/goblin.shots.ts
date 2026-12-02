/**
 * The pictures of the Goblin Manager screen: the real app on the harness's demo data (fixture.ts),
 * every tab, in Portuguese and English (license "free": the cloud open). Without the cloud there is
 * no Goblin Manager at all, so there is no locked view to shoot. The tabs are opened by clicking,
 * like a player. Saved in docs/goblin-manager/<language>-goblin-<tab>.jpg.
 *
 * The demo data has no community snapshot: the market is your own scans (price now), so Today
 * shows the rows that need no "normal" price (undercut now, recipes that pay) and the alerts that
 * need history say how many days they still wait. Run: npm run goblin:shots
 */
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { launch, openScreen, ROOT, setLook, setSize, type Harness } from "./app";

const OUT = join(ROOT, "docs", "goblin-manager");
const LANGUAGES: Array<[string, string]> = [["pt-BR", "pt"], ["en", "en"]];
const TABS = ["today", "alerts", "summary"] as const;

/** The whole screen, not only the part that fits: the content stops scrolling inside the window. */
const FULL = "html, body, #root { height: auto !important; } .shell { height: auto !important; min-height: 100vh; } .content { overflow: visible !important; }";

async function shoot(h: Harness): Promise<void> {
  // Two item lists, like a player makes them (the "lists" filter of "deal on your list" names them).
  await h.page.evaluate(async () => {
    const api = (window as unknown as { apedo: { saveList(l: unknown): Promise<unknown> } }).apedo;
    await api.saveList({ name: "Farm de tecido", items: [{ itemId: 14047, qty: 200, target: 4_500 }, { itemId: 4338, qty: 80, target: null }] });
    await api.saveList({ name: "Raros para revender", items: [{ itemId: 13468, qty: 5, target: 600_000 }, { itemId: 12360, qty: 10, target: null }] });
  });
  await setSize(h, 1440, 900);
  for (const [language, short] of LANGUAGES) {
    await setLook(h, "dark", language);
    const goblin = await h.page.evaluate(() =>
      [...document.querySelectorAll(".sidebar .nav-item")].findIndex((b) => b.getAttribute("data-module") === "goblin"));
    expect(goblin).toBeGreaterThanOrEqual(0);
    await openScreen(h, goblin);
    for (const [i, tab] of TABS.entries()) {
      await h.page.locator(".gm-tabs [role=tab]").nth(i).click();
      await h.page.waitForSelector(`.gm-tabs [role=tab]:nth-child(${i + 1})[aria-selected=true]`);
      const style = await h.page.addStyleTag({ content: FULL });
      await h.page.waitForTimeout(200);
      await h.page.screenshot({ path: join(OUT, `${short}-goblin-${tab}.jpg`), type: "jpeg", quality: 88, fullPage: true });
      await style.evaluate((el) => (el as unknown as { remove(): void }).remove());
    }
  }
  expect(h.consoleErrors).toEqual([]);
}

describe("Goblin Manager pictures", () => {
  it("every tab", async () => {
    mkdirSync(OUT, { recursive: true });
    const h = await launch({ license: "free" });
    try {
      await shoot(h);
    } finally {
      await h.close();
    }
  });
});
