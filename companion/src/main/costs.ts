/**
 * What the project costs the team each month (packages/shared/src/costs.ts), for the Dashboard card.
 * It reads Firestore public/costs, which anyone may read: no sign-in, no data of the player sent.
 * Kept for 30 minutes (the cloud number changes a few times a day). A build without the cloud, or
 * no internet: null, and the card does not show.
 */
import { costsFromDocument, publicCostsUrl, type ProjectCosts } from "@apedo/shared";
import { cloudConfig, type CloudConfig } from "./cloud/config";

const KEEP_MS = 30 * 60_000;
let kept: { at: number; costs: ProjectCosts } | null = null;

export async function projectCosts(
  now = Date.now(),
  fetcher: typeof fetch = fetch,
  config: CloudConfig = cloudConfig(),
): Promise<ProjectCosts | null> {
  if (kept && now - kept.at < KEEP_MS) return kept.costs;
  if (!config.apiKey || config.emulator) return kept?.costs ?? null;
  try {
    const answer = await fetcher(`${publicCostsUrl(config.projectId, config.databaseId)}?key=${encodeURIComponent(config.apiKey)}`, {
      signal: AbortSignal.timeout(10_000),
    });
    if (!answer.ok) return kept?.costs ?? null;
    const costs = costsFromDocument(await answer.json());
    if (costs) kept = { at: now, costs };
    return costs ?? kept?.costs ?? null;
  } catch {
    return kept?.costs ?? null;
  }
}

/** The site's "Support us" part, opened in the browser. */
export const SUPPORT_PAGE = "https://auctiondetonator.com.br/#support";

/** Example numbers for the UI harness (never in the installed app). */
export const DEMO_COSTS: ProjectCosts = {
  v: 1, currency: "USD", month: "2026-10", cloud: 3.42, cloudAt: Date.UTC(2026, 9, 24, 12),
  fixed: [{ name: "Apple Developer", amount: 99, per: "year" }, { name: "Google Play", amount: 25, per: "year" }, { name: "Codemagic", amount: 0, per: "month" }],
  fixedMonthly: 10.33, totalMonthly: 13.75, updatedAt: Date.UTC(2026, 9, 24, 12),
};
