// The release workflows' copy to Cloudflare R2 (.github/scripts/r2.cjs and publish-r2.cjs).
import { createHash } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { readManifest, readAddonUpdateInfo } from "../src/main/addon-updater";

interface Store {
  put(key: string, body: Buffer, options?: Record<string, string>): Promise<void>;
  has(key: string): Promise<boolean>;
}
const req = createRequire(import.meta.url);
const r2 = req("../../.github/scripts/r2.cjs") as {
  sign(args: Record<string, unknown>): string;
  encodePath(path: string): string;
  client(env: Record<string, string>, fetchFn?: unknown): Store | null;
};
const publish = req("../../.github/scripts/publish-r2.cjs") as {
  addon(store: Store, version: string, folder: string, notes?: string, log?: (l: string) => void): Promise<Record<string, unknown>>;
  companion(store: Store, argv: string[], log?: (l: string) => void): Promise<Record<string, unknown>>;
};

function memory(): Store & { files: Map<string, Buffer>; order: string[] } {
  const files = new Map<string, Buffer>();
  const order: string[] = [];
  return {
    files,
    order,
    put: async (key, body) => {
      files.set(key, body);
      order.push(key);
    },
    has: async (key) => files.has(key),
  };
}

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-r2-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

describe("R2 copy", () => {
  it("signs like AWS's own example (Signature Version 4, GET with Range)", () => {
    const authorization = r2.sign({
      method: "GET", path: "/test.txt", amzDate: "20130524T000000Z", region: "us-east-1", service: "s3",
      keyId: "AKIAIOSFODNN7EXAMPLE", secret: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
      payloadHash: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      headers: {
        host: "examplebucket.s3.amazonaws.com", range: "bytes=0-9",
        "x-amz-content-sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "x-amz-date": "20130524T000000Z",
      },
    });
    expect(authorization).toBe("AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, "
      + "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41");
    expect(r2.encodePath("/b/updates/a (1)!.exe")).toBe("/b/updates/a%20%281%29%21.exe");
    expect(r2.client({})).toBeNull(); // no secrets: nothing to do
  });

  it("the addon: each file once, the list, the package, latest.json last", async () => {
    const store = memory();
    const root = join(__dirname, "..", "..", "AuctionDetonator");
    const latest = await publish.addon(store, "v0.20.0-beta", root, undefined, () => undefined);
    expect(store.order[store.order.length - 1]).toBe("updates/addon/latest.json");
    const info = readAddonUpdateInfo(JSON.parse(String(store.files.get("updates/addon/latest.json"))));
    expect(info?.version).toBe("0.20.0-beta");
    expect(info?.manifest?.file).toBe("AuctionDetonator-0.20.0-beta.files.json.gz");
    const list = store.files.get(`updates/addon/${info?.manifest?.file}`) as Buffer;
    expect(createHash("sha512").update(list).digest("hex")).toBe(info?.manifest?.sha512);
    const manifest = readManifest(list);
    const toc = manifest.files.get("AuctionDetonator.toc");
    expect(store.files.has(`updates/addon/files/${toc?.sha256}`)).toBe(true);
    expect(latest.games).toEqual(["forever", "tbc", "era"]);
    // A second run sends no file again.
    const before = store.order.length;
    await publish.addon(store, "0.20.0-beta", root, undefined, () => undefined);
    expect(store.order.slice(before).filter((k) => k.includes("/files/"))).toEqual([]);
  });

  it("the Companion: installer, blockmap, AppImage, fixed names, latest.json last", async () => {
    const exe = join(dir, "AuctionDetonator-Companion-Setup-0.15.0.exe");
    const appImage = join(dir, "AuctionDetonator-Companion-0.15.0.AppImage");
    writeFileSync(exe, "MZ");
    writeFileSync(`${exe}.blockmap`, "map");
    writeFileSync(appImage, "ELF");
    const store = memory();
    const latest = await publish.companion(store, ["0.15.0", exe, "--linux", appImage], () => undefined);
    expect(store.order).toEqual([
      "updates/companion/AuctionDetonator-Companion-Setup-0.15.0.exe.blockmap",
      "updates/companion/AuctionDetonator-Companion-Setup-0.15.0.exe",
      "updates/companion/AuctionDetonator-Companion-Setup.exe",
      "updates/companion/AuctionDetonator-Companion-0.15.0.AppImage",
      "updates/companion/AuctionDetonator-Companion.AppImage",
      "updates/companion/latest.json",
    ]);
    expect(latest).toMatchObject({ version: "0.15.0", file: "AuctionDetonator-Companion-Setup-0.15.0.exe", linux: { file: "AuctionDetonator-Companion-0.15.0.AppImage" } });
  });
});
