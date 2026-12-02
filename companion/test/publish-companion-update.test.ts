// The release workflow's helper that puts a Companion version in the public update folder
// (.github/scripts/publish-companion-update.cjs), with a fake Storage bucket.
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

interface FileInfo {
  path: string;
  file: string;
  size: number;
  sha512: string;
}
interface Script {
  parseArgs(argv: string[]): { version: string; installer: string; notesFile?: string; linux?: string };
  describeFile(path: string): FileInfo;
  publish(bucket: unknown, plan: { version: string; win: FileInfo; linux?: FileInfo; notes: string; date?: string }, log?: (line: string) => void): Promise<Record<string, unknown>>;
  FIXED_NAME: string;
  FIXED_LINUX: string;
}
const script = createRequire(import.meta.url)("../../.github/scripts/publish-companion-update.cjs") as Script;

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-publish-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

function fakeBucket(existing: string[]) {
  const steps: { name: string; metadata: Record<string, unknown> }[] = [];
  const removed: string[] = [];
  let latest = "";
  const bucket = {
    async upload(_path: string, options: { destination: string; metadata: Record<string, unknown> }) {
      steps.push({ name: options.destination, metadata: options.metadata });
    },
    file(name: string) {
      return {
        async save(data: string, options: { metadata: Record<string, unknown> }) {
          steps.push({ name, metadata: options.metadata });
          latest = data;
        },
      };
    },
    async getFiles({ prefix }: { prefix: string }) {
      const names = [...existing, ...steps.map((s) => s.name.slice(prefix.length))];
      return [[...new Set(names)].map((n) => ({ name: prefix + n, delete: async () => removed.push(n) }))];
    },
  };
  return { bucket, steps, removed, latest: () => JSON.parse(latest) as Record<string, unknown> };
}

function files(version: string) {
  const exe = join(dir, `AuctionDetonator-Companion-Setup-${version}.exe`);
  const appImage = join(dir, `AuctionDetonator-Companion-${version}.AppImage`);
  writeFileSync(exe, "MZ windows");
  writeFileSync(appImage, "\x7fELF linux");
  return { exe, appImage };
}

describe("publish-companion-update arguments", () => {
  it("keeps the old Windows-only usage", () => {
    expect(script.parseArgs(["0.7.0", "a/AuctionDetonator-Companion-Setup-0.7.0.exe"])).toMatchObject({ version: "0.7.0", linux: undefined });
    expect(script.parseArgs(["0.7.0", "x.exe", "notes.md"])).toMatchObject({ notesFile: "notes.md", linux: undefined });
  });

  it("takes the AppImage as a flag or as the 4th argument", () => {
    const linux = "r/AuctionDetonator-Companion-0.7.0.AppImage";
    expect(script.parseArgs(["0.7.0", "x.exe", "notes.md", "--linux", linux]).linux).toBe(linux);
    expect(script.parseArgs(["--linux=" + linux, "0.7.0", "x.exe"])).toMatchObject({ linux, notesFile: undefined });
    expect(script.parseArgs(["0.7.0", "x.exe", "notes.md", linux])).toMatchObject({ linux, notesFile: "notes.md" });
    expect(script.parseArgs(["0.7.0", "x.exe", linux])).toMatchObject({ linux, notesFile: undefined });
  });

  it("refuses bad versions and names", () => {
    expect(() => script.parseArgs(["0.7", "x.exe"])).toThrow(/Usage/);
    expect(() => script.parseArgs(["0.7.0", "x.msi"])).toThrow(/Bad installer name/);
    expect(() => script.parseArgs(["0.7.0", "x.exe", "--linux", "AuctionDetonator-Companion-0.6.0.AppImage"])).toThrow(/Bad AppImage name/);
    expect(() => script.parseArgs(["0.7.0", "x.exe", "--linux", "evil name.AppImage"])).toThrow(/Bad AppImage name/);
    expect(() => script.parseArgs(["0.7.0", "x.exe", "--linux"])).toThrow(/Usage/);
    expect(() => script.parseArgs(["0.7.0", "x.exe", "--mac", "y"])).toThrow(/Unknown option/);
  });
});

describe("publish-companion-update upload", () => {
  it("uploads Windows, then Linux, then latest.json, and removes the old versions", async () => {
    const { exe, appImage } = files("0.7.0");
    writeFileSync(`${exe}.blockmap`, "map");
    const win = script.describeFile(exe);
    const linux = script.describeFile(appImage);
    const fake = fakeBucket([
      "AuctionDetonator-Companion-Setup-0.6.0.exe",
      "AuctionDetonator-Companion-Setup-0.6.0.exe.blockmap",
      "AuctionDetonator-Companion-0.6.0.AppImage",
      script.FIXED_NAME,
      script.FIXED_LINUX,
      "latest.json",
    ]);
    await script.publish(fake.bucket, { version: "0.7.0", win, linux, notes: "Hi", date: "2026-10-24T00:00:00.000Z" }, () => {});

    expect(fake.steps.map((s) => s.name)).toEqual([
      "updates/companion/AuctionDetonator-Companion-Setup-0.7.0.exe.blockmap",
      "updates/companion/AuctionDetonator-Companion-Setup-0.7.0.exe",
      "updates/companion/AuctionDetonator-Companion-Setup.exe",
      "updates/companion/AuctionDetonator-Companion-0.7.0.AppImage",
      "updates/companion/AuctionDetonator-Companion.AppImage",
      "updates/companion/latest.json",
    ]);
    expect(fake.steps[4].metadata).toMatchObject({ cacheControl: "no-cache", contentDisposition: 'attachment; filename="AuctionDetonator-Companion.AppImage"' });
    expect(fake.latest()).toEqual({
      version: "0.7.0",
      file: "AuctionDetonator-Companion-Setup-0.7.0.exe",
      size: win.size,
      sha512: win.sha512,
      date: "2026-10-24T00:00:00.000Z",
      notes: "Hi",
      linux: { file: "AuctionDetonator-Companion-0.7.0.AppImage", size: linux.size, sha512: linux.sha512 },
    });
    expect(linux.sha512).toMatch(/^[0-9a-f]{128}$/);
    expect(fake.removed.sort()).toEqual(["AuctionDetonator-Companion-0.6.0.AppImage", "AuctionDetonator-Companion-Setup-0.6.0.exe"]);
  });

  it("without an AppImage publishes Windows only and leaves the Linux files alone", async () => {
    const { exe } = files("0.7.0");
    const fake = fakeBucket(["AuctionDetonator-Companion-Setup-0.6.0.exe", "AuctionDetonator-Companion-0.6.0.AppImage", script.FIXED_LINUX]);
    await script.publish(fake.bucket, { version: "0.7.0", win: script.describeFile(exe), notes: "" }, () => {});

    expect(fake.steps.map((s) => s.name.split("/").pop())).toEqual(["AuctionDetonator-Companion-Setup-0.7.0.exe", "AuctionDetonator-Companion-Setup.exe", "latest.json"]);
    expect(fake.latest()).not.toHaveProperty("linux");
    expect(fake.removed).toEqual(["AuctionDetonator-Companion-Setup-0.6.0.exe"]);
  });
});
