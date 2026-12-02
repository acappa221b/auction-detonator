import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { AddonPlace } from "../src/common/api";
import { AddonUpdater, readManifest } from "../src/main/addon-updater";
import { buildFromPieces, planUpdate, readBlockMap, type BlockMap } from "../src/main/blockmap";
import { cdnUrl, downloadSource, fetchFirst } from "../src/main/cdn";
import type { FetchFn } from "../src/main/cloud/client";
import { Logger } from "../src/main/logger";
import { installerName, Updater } from "../src/main/updater";

const CDN = "https://updates.example.workers.dev";
let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-cdn-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

const sha512 = (b: Buffer): string => createHash("sha512").update(b).digest("hex");
const sha256 = (b: Buffer): string => createHash("sha256").update(b).digest("hex");

/** A file cut in pieces (like electron-builder's blockmap) and its blockmap. */
function pieces(parts: Buffer[]): { file: Buffer; map: BlockMap } {
  return {
    file: Buffer.concat(parts),
    map: { version: "2", files: [{ name: "file", offset: 0, checksums: parts.map((p) => sha256(p).slice(0, 22)), sizes: parts.map((p) => p.length) }] },
  };
}

/** Serves files by URL; answers Range with 206 (or 200 when `noRange`). Counts the bytes sent. */
function server(files: Record<string, Buffer | string>, noRange = false): { fetch: FetchFn; sent: () => number; urls: string[] } {
  let sent = 0;
  const urls: string[] = [];
  const fetchFn = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    urls.push(url);
    const body = files[url];
    if (body === undefined) return new Response("", { status: 404 });
    const bytes = Buffer.isBuffer(body) ? body : Buffer.from(body);
    const range = /bytes=(\d+)-(\d+)/.exec(String((init?.headers as Record<string, string> | undefined)?.Range ?? ""));
    if (range && !noRange) {
      const part = bytes.subarray(Number(range[1]), Number(range[2]) + 1);
      sent += part.length;
      return new Response(part, { status: 206 });
    }
    sent += bytes.length;
    return new Response(bytes);
  }) as FetchFn;
  return { fetch: fetchFn, sent: () => sent, urls };
}

describe("the Cloudflare copy", () => {
  it("addresses, and Firebase when the copy fails", async () => {
    expect(cdnUrl("updates/companion/latest.json", CDN + "/")).toBe(`${CDN}/updates/companion/latest.json`);
    expect(cdnUrl("updates/x", "")).toBeNull();
    const { fetch } = server({ "https://firebase/latest.json": "{}" });
    expect((await fetchFirst(fetch, [`${CDN}/latest.json`, "https://firebase/latest.json"])).status).toBe(200);
    expect((await fetchFirst(fetch, [null, "https://firebase/none"])).status).toBe(404);
    const broken = (async () => { throw new Error("offline"); }) as unknown as FetchFn;
    await expect(fetchFirst(broken, [`${CDN}/a`, "https://firebase/a"])).rejects.toThrow("offline");
  });

  it("the log says where a download came from", async () => {
    const answers: Record<string, Response> = {
      [`${CDN}/a`]: new Response("a", { headers: { "x-adeto-source": "r2" } }),
      [`${CDN}/down`]: new Response("no", { status: 503 }),
      "https://firebase/down": new Response("b"),
    };
    const fetchFn = (async (url: string) => answers[url]) as unknown as FetchFn;
    expect(downloadSource(await fetchFirst(fetchFn, [`${CDN}/a`, "https://firebase/a"]), CDN)).toBe("cloudflare:r2");
    expect(downloadSource(await fetchFirst(fetchFn, [`${CDN}/down`, "https://firebase/down"]), CDN)).toBe("firebase");
    expect(downloadSource(new Response("x"), CDN)).toBe("firebase");
  });
});

describe("only the changed pieces of the installer", () => {
  const a = Buffer.alloc(300_000, 1);
  const b = Buffer.alloc(200_000, 2);
  const c = Buffer.alloc(400_000, 3);
  const x = Buffer.alloc(150_000, 9);

  it("plans copies and downloads, and builds the same file", async () => {
    const old = pieces([a, b, c]);
    const next = pieces([a, x, c, b]);
    const plan = planUpdate(old.map, next.map);
    expect(plan.size).toBe(next.file.length);
    expect(plan.download).toBe(x.length);
    writeFileSync(join(dir, "old.exe"), old.file);
    const { fetch, sent } = server({ [`${CDN}/new.exe`]: next.file });
    await buildFromPieces(fetch, `${CDN}/new.exe`, join(dir, "old.exe"), join(dir, "new.exe"), plan.steps);
    expect(readFileSync(join(dir, "new.exe")).equals(next.file)).toBe(true);
    expect(sent()).toBe(x.length);
    expect(readBlockMap(gzipSync(JSON.stringify(next.map))).files[0].sizes).toEqual([a.length, x.length, c.length, b.length]);
    expect(() => readBlockMap(gzipSync("{}"))).toThrow();
  });

  it("a server without Range is refused (the caller downloads it all)", async () => {
    const old = pieces([a, b]);
    const next = pieces([a, x]);
    writeFileSync(join(dir, "old.exe"), old.file);
    const { fetch } = server({ [`${CDN}/new.exe`]: next.file }, true);
    await expect(buildFromPieces(fetch, `${CDN}/new.exe`, join(dir, "old.exe"), join(dir, "new.exe"), planUpdate(old.map, next.map).steps))
      .rejects.toThrow("range: HTTP 200");
  });

  it("the updater uses the old installer, and falls back to the whole one", async () => {
    const old = pieces([a, b, c]);
    const next = pieces([a, x, c]);
    const updates = join(dir, "updates");
    mkdirSync(updates, { recursive: true });
    writeFileSync(join(updates, installerName("0.2.2")), old.file);
    writeFileSync(join(updates, installerName("0.1.0")), "very old");
    const latest = { version: "0.3.0", file: installerName("0.3.0"), size: next.file.length, sha512: sha512(next.file) };
    const base = `${CDN}/updates/companion`;
    const files = {
      [`${base}/latest.json`]: JSON.stringify(latest),
      [`${base}/${latest.file}`]: next.file,
      [`${base}/${latest.file}.blockmap`]: gzipSync(JSON.stringify(next.map)),
      [`${base}/${installerName("0.2.2")}.blockmap`]: gzipSync(JSON.stringify(old.map)),
    };
    const { fetch, sent } = server(files);
    const u = new Updater({
      currentVersion: "0.2.2", bucket: "b", dir: updates, logger: new Logger({ dir: join(dir, "logs") }),
      fetchFn: fetch, enabled: true, platform: "win32", run: () => undefined, quit: () => undefined, cdn: CDN,
    });
    expect(await u.check()).toMatchObject({ state: "ready", version: "0.3.0" });
    expect(readFileSync(join(updates, latest.file)).equals(next.file)).toBe(true);
    expect(sent()).toBeLessThan(x.length + 10_000); // latest.json, two blockmaps and the new piece
    expect(existsSync(join(updates, installerName("0.1.0")))).toBe(false); // tidied
    expect(existsSync(join(updates, installerName("0.2.2")))).toBe(true); // kept: the running version

    // Without the old installer: the whole file, from the copy.
    rmSync(updates, { recursive: true, force: true });
    const whole = server(files);
    const fresh = new Updater({
      currentVersion: "0.2.2", bucket: "b", dir: updates, logger: new Logger({ dir: join(dir, "logs") }),
      fetchFn: whole.fetch, enabled: true, platform: "win32", run: () => undefined, quit: () => undefined, cdn: CDN,
    });
    expect(await fresh.check()).toMatchObject({ state: "ready" });
    expect(whole.urls).toContain(`${base}/${latest.file}`);
  });
});

describe("only the changed files of the addon", () => {
  function place(root: string, folder: string): AddonPlace {
    return { root, folder, path: join(root, folder), game: "forever", addonInstalled: existsSync(join(root, folder, "Interface", "AddOns", "AuctionDetonator")), hidden: false } as AddonPlace;
  }

  it("reuses the files it has, downloads the others, checks each one", async () => {
    const root = join(dir, "World of Warcraft");
    const addon = join(root, "_forever_", "Interface", "AddOns", "AuctionDetonator");
    mkdirSync(join(addon, "Core"), { recursive: true });
    writeFileSync(join(addon, "AuctionDetonator.toc"), "## Interface: 16001\n## Version: 0.19.0-beta\n");
    const big = Buffer.alloc(500_000, 7);
    writeFileSync(join(addon, "Core", "Big.lua"), big);
    const newToc = Buffer.from("## Interface: 16001\n## Version: 0.20.0-beta\n");
    const changed = Buffer.from("-- new code\n");
    const manifest = gzipSync(JSON.stringify({ v: 1, name: "AuctionDetonator", version: "0.20.0-beta", files: {
      "AuctionDetonator.toc": [sha256(newToc), newToc.length],
      "Core/Big.lua": [sha256(big), big.length],
      "Core/New.lua": [sha256(changed), changed.length],
    } }));
    expect(readManifest(manifest).files.size).toBe(3);
    expect(() => readManifest(gzipSync(JSON.stringify({ v: 1, name: "AuctionDetonator", version: "1.0.0", files: { "../x": ["a", 1] } })))).toThrow();
    const base = `${CDN}/updates/addon`;
    const latest = {
      version: "0.20.0-beta", file: "AuctionDetonator-0.20.0-beta.json.gz", size: 10, sha512: "0".repeat(128), games: ["forever"],
      manifest: { file: "AuctionDetonator-0.20.0-beta.files.json.gz", size: manifest.length, sha512: sha512(manifest) },
    };
    const { fetch, sent } = server({
      [`${base}/latest.json`]: JSON.stringify(latest),
      [`${base}/${latest.manifest.file}`]: manifest,
      [`${base}/files/${sha256(newToc)}`]: newToc,
      [`${base}/files/${sha256(changed)}`]: Buffer.from("-- tampered\n"), // a wrong file: the whole package is tried
    });
    const make = (fetchFn: FetchFn): AddonUpdater => new AddonUpdater({
      bucket: "b", logger: new Logger({ dir: join(dir, "logs") }), places: () => [place(root, "_forever_")],
      allowed: () => true, auto: () => false, fetchFn, cdn: CDN,
    });
    expect(await make(fetch).install()).toEqual([]); // the tampered file is refused; no package to fall back to
    expect(readFileSync(join(addon, "AuctionDetonator.toc"), "utf8")).toContain("0.19.0-beta");

    const good = server({
      [`${base}/latest.json`]: JSON.stringify(latest),
      [`${base}/${latest.manifest.file}`]: manifest,
      [`${base}/files/${sha256(newToc)}`]: newToc,
      [`${base}/files/${sha256(changed)}`]: changed,
    });
    const done = await make(good.fetch).install();
    expect(done).toEqual([join(root, "_forever_")]);
    expect(readFileSync(join(addon, "Core", "New.lua")).equals(changed)).toBe(true);
    expect(readFileSync(join(addon, "Core", "Big.lua")).equals(big)).toBe(true);
    expect(good.sent()).toBeLessThan(10_000); // the big file was not downloaded
    void sent;
  });
});
