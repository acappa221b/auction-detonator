// The auction house files come from the Cloudflare copy first (free downloads), Firebase when the
// copy does not answer 200 (cloud/client.ts, downloadShared).
import { describe, expect, it } from "vitest";
import { CloudClient, CloudError, type FetchFn } from "../src/main/cloud/client";
import type { CloudConfig } from "../src/main/cloud/config";

const CONFIG: CloudConfig = { apiKey: "k", projectId: "p", storageBucket: "b", databaseId: "(default)" };
const CDN = "https://cdn.example";
const FIREBASE = "https://firebasestorage.googleapis.com/v0/b/b/o/";
const PATH = "houses/us/114/latest.json.gz";

function client(answer: (url: string) => Response | Promise<Response>, config: CloudConfig = CONFIG) {
  const asked: Array<{ url: string; auth: string | null }> = [];
  const fetchFn = (async (url: string, init?: RequestInit) => {
    asked.push({ url, auth: new Headers(init?.headers).get("authorization") });
    return answer(url);
  }) as FetchFn;
  const auth = { token: async () => ({ idToken: "the-token", uid: "u" }), forget: () => undefined } as never;
  return { cloud: new CloudClient(config, auth, fetchFn), asked };
}

const bytes = (text: string) => new TextEncoder().encode(text);

describe("house files from the Cloudflare copy", () => {
  it("the copy answers: Firebase is not asked, and the Worker gets the account's token", async () => {
    const { cloud, asked } = client(() => new Response("table"));
    expect(await cloud.downloadShared(PATH, 1000, CDN)).toEqual(bytes("table"));
    expect(asked).toEqual([{ url: `${CDN}/houses/us/114/latest.json.gz`, auth: "Firebase the-token" }]);
  });

  it("the copy fails (old Worker, refused, down): Firebase answers as before", async () => {
    for (const fail of [() => new Response("no", { status: 404 }), () => new Response("no", { status: 403 }), () => new Response("no", { status: 503 }), () => {
      throw new Error("offline");
    }]) {
      const { cloud, asked } = client((url) => (url.startsWith(CDN) ? fail() : new Response("from firebase")));
      expect(await cloud.downloadShared(PATH, 1000, CDN)).toEqual(bytes("from firebase"));
      expect(asked.map((a) => a.url.startsWith(FIREBASE))).toEqual([false, true]);
    }
  });

  it("a 404 the Worker got from Firebase: the file is not there, Firebase is not asked again", async () => {
    const { cloud, asked } = client(() => new Response("no", { status: 404, headers: { "x-adeto-source": "firebase" } }));
    expect(await cloud.downloadShared(PATH, 1000, CDN)).toBeNull();
    expect(asked).toHaveLength(1);
  });

  it("a file too big from the copy is refused, as from Firebase", async () => {
    const { cloud } = client(() => new Response("x".repeat(50)));
    await expect(cloud.downloadShared(PATH, 10, CDN)).rejects.toBeInstanceOf(CloudError);
  });

  it("only houses/, never with the emulators, never without a copy", async () => {
    const other = client(() => new Response("x"));
    await other.cloud.downloadShared("private/u/saved/index.json.gz", 1000, CDN);
    expect(other.asked[0].url.startsWith(FIREBASE)).toBe(true);
    const none = client(() => new Response("x"));
    await none.cloud.downloadShared(PATH, 1000, "");
    expect(none.asked[0].url.startsWith(FIREBASE)).toBe(true);
    const emulator = client(() => new Response("x"), { ...CONFIG, emulator: { auth: "http://a", storage: "http://s", firestore: "http://f" } } as CloudConfig);
    await emulator.cloud.downloadShared(PATH, 1000, CDN);
    expect(emulator.asked[0].url.startsWith("http://s/")).toBe(true);
  });
});
