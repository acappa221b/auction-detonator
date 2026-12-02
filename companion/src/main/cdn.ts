/**
 * The public update folder ("updates/") has a copy on Cloudflare R2, served by a small Worker
 * (backend/cloudflare-updates/, https://auction-detonator-updates.auctiondetonator.workers.dev): downloads cost nothing there, while Firebase Storage bills every GB
 * (03/11/2026). The apps read the copy first and Firebase when the copy fails, so a missing file or
 * a Cloudflare outage never stops an update. Empty: Firebase only.
 */
import type { FetchFn } from "./cloud/client";

export const UPDATES_CDN = "https://auction-detonator-updates.auctiondetonator.workers.dev";

/** The address of a file of the update folder on the copy ("updates/companion/latest.json"), or null. */
export function cdnUrl(path: string, base: string = UPDATES_CDN): string | null {
  if (!base) return null;
  return `${base.replace(/\/+$/, "")}/${path.split("/").map(encodeURIComponent).join("/")}`;
}

/** Which address answered each response of fetchFirst (for the log: Cloudflare or Firebase). */
const answeredBy = new WeakMap<Response, string>();

/**
 * Where a download came from, for the log: "cloudflare:r2" (the copy), "cloudflare:r2-copied"
 * (copied from Firebase by this request), "cloudflare:firebase" (the Worker asked Firebase) or
 * "firebase" (Firebase directly: the copy failed or there is none). The Worker says it in the
 * header x-adeto-source (backend/cloudflare-updates/src/index.js).
 */
export function downloadSource(response: Response, base: string = UPDATES_CDN): string {
  const url = answeredBy.get(response) ?? response.url ?? "";
  if (!base || !url.startsWith(base.replace(/\/+$/, ""))) return "firebase";
  const from = response.headers?.get?.("x-adeto-source");
  return from ? `cloudflare:${from}` : "cloudflare";
}

/**
 * Fetches the first address that answers 200 (or 206). A 404 of the last one is returned as it is
 * (the caller tells "nothing published" from an error); a failure of an earlier one tries the next.
 */
export async function fetchFirst(fetchFn: FetchFn, urls: Array<string | null>, init?: RequestInit): Promise<Response> {
  const list = urls.filter((u): u is string => !!u);
  let last: Error = new Error("no address");
  for (let i = 0; i < list.length; i++) {
    try {
      const response = await fetchFn(list[i], init);
      if (response && typeof response === "object") answeredBy.set(response, list[i]);
      if (response.ok || i === list.length - 1) return response;
      last = new Error(`HTTP ${response.status}`);
    } catch (error) {
      last = error as Error;
      if (i === list.length - 1) throw last;
    }
  }
  throw last;
}
