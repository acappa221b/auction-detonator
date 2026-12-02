import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { describe, expect, it } from "vitest";
import { CloudClient, CloudError, type FetchFn } from "../src/main/cloud/client";
import type { CloudConfig } from "../src/main/cloud/config";
import { contentSecurityPolicy, metaContentSecurityPolicy } from "../src/main/csp";
import { isBundledPage, isDevPage, isTrustedPage } from "../src/main/ipc-guard";
import { readCapped, TooBigError } from "../src/main/net";

/** A body sent in pieces, with no Content-Length (like a chunked answer). */
function chunked(pieces: number, size: number): { response: Response; pulled: () => number } {
  let pulled = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      if (pulled >= pieces) return controller.close();
      pulled += 1;
      controller.enqueue(new Uint8Array(size));
    },
  });
  return { response: new Response(stream), pulled: () => pulled };
}

describe("reading a body with a size cap", () => {
  it("reads a body under the cap", async () => {
    expect((await readCapped(new Response(new Uint8Array([1, 2, 3])), 3))).toEqual(new Uint8Array([1, 2, 3]));
  });

  it("refuses a big Content-Length before reading anything", async () => {
    const response = new Response("x".repeat(10), { headers: { "Content-Length": "999999999" } });
    await expect(readCapped(response, 100)).rejects.toBeInstanceOf(TooBigError);
  });

  it("stops reading an endless body at the cap", async () => {
    const { response, pulled } = chunked(1_000_000, 1024);
    await expect(readCapped(response, 10 * 1024)).rejects.toBeInstanceOf(TooBigError);
    expect(pulled()).toBeLessThan(20);
  });

  it("the cloud download refuses a file bigger than its limit", async () => {
    const config: CloudConfig = { apiKey: "k", projectId: "p", storageBucket: "b", databaseId: "(default)" };
    const fetchFn = (async () => chunked(1000, 1024).response) as FetchFn;
    const auth = { token: async () => ({ idToken: "t" }), forget: () => undefined } as never;
    const client = new CloudClient(config, auth, fetchFn);
    await expect(client.download("x", 4096)).rejects.toBeInstanceOf(CloudError);
  });
});

describe("only the app's own page may call the main process", () => {
  const file = resolve("out", "renderer", "index.html");
  const url = pathToFileURL(file).href;

  it("the bundled page, with any #route", () => {
    expect(isBundledPage(url, file)).toBe(true);
    expect(isBundledPage(`${url}#/alerts`, file)).toBe(true);
    expect(isBundledPage(pathToFileURL(join(file, "..", "other.html")).href, file)).toBe(false);
    expect(isBundledPage("https://evil.example/index.html", file)).toBe(false);
    expect(isBundledPage("not a url", file)).toBe(false);
  });

  it("a folder with '%' in its name (loadFile may leave it unescaped) is still our page", () => {
    const win = "C:\\Games 100%\\Companion\\resources\\app.asar\\out\\renderer\\index.html";
    expect(isBundledPage("file:///C:/Games%20100%/Companion/resources/app.asar/out/renderer/index.html#/x", win, "win32")).toBe(true);
    expect(isBundledPage("file:///C:/Games%20100%25/Companion/resources/app.asar/out/renderer/index.html", win, "win32")).toBe(true);
    expect(isBundledPage("file:///C:/Games%20100%/Other/index.html", win, "win32")).toBe(false);
    const literal = "C:\\a%20b\\index.html"; // a folder really named "a%20b"
    expect(isBundledPage("file:///C:/a%20b/index.html", literal, "win32")).toBe(true);
    const linux = "/home/p/100%/out/renderer/index.html";
    expect(isBundledPage("file:///home/p/100%/out/renderer/index.html", linux, "linux")).toBe(true);
    expect(isBundledPage("file:///home/p/100%/out/renderer/other.html", linux, "linux")).toBe(false);
    expect(isBundledPage("file://evil.example/home/p/100%/out/renderer/index.html", linux, "linux")).toBe(false);
  });

  it("the dev page by origin, never by a look-alike prefix", () => {
    const dev = "http://localhost:5173";
    expect(isDevPage("http://localhost:5173/#/x", dev)).toBe(true);
    expect(isDevPage("http://localhost:5173.evil.example/", dev)).toBe(false);
    expect(isDevPage("http://localhost:51730/", dev)).toBe(false);
    expect(isDevPage("http://localhost:5173@evil.example/", dev)).toBe(false);
    expect(isDevPage("http://localhost:5173/", undefined)).toBe(false);
  });

  it("a frame inside the window, or another page, is refused", () => {
    const rules = { devUrl: undefined, rendererFile: file };
    expect(isTrustedPage(true, url, rules)).toBe(true);
    expect(isTrustedPage(false, url, rules)).toBe(false);
    expect(isTrustedPage(true, "http://localhost:5173/", rules)).toBe(false);
    // With a dev server the bundled file is not the page.
    expect(isTrustedPage(true, url, { devUrl: "http://localhost:5173", rendererFile: file })).toBe(false);
  });
});

describe("Content-Security-Policy", () => {
  it("the built page's <meta> policy is the main process's policy, without frame-ancestors", () => {
    const header = contentSecurityPolicy(false);
    const meta = metaContentSecurityPolicy();
    expect(header).toContain("frame-ancestors 'none'");
    expect(meta).not.toContain("frame-ancestors");
    expect(meta).toContain("script-src 'self';");
    expect(`${meta}; frame-ancestors 'none'`).toBe(header);
  });
});
