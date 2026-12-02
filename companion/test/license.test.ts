import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { LicenseAnswer } from "@apedo/shared";
import { MemoryTokenStore, type CloudClient } from "../src/main/cloud/client";
import { characterHash, LicenseService, OFFLINE_GRACE_MS, type LicenseDeps } from "../src/main/license";
import { Logger } from "../src/main/logger";

const NOW = 1_790_000_000_000;
const DAY = 86_400_000;
let dir: string;
let logger: Logger;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-license-"));
  logger = new Logger({ dir: join(dir, "logs") });
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

function answer(extra: Partial<LicenseAnswer> = {}): LicenseAnswer {
  return { status: "free", cloud: true, email: "p@gmail.com", conflicts: 0, ownerHint: null, checkedAt: NOW, ...extra };
}

/** A cloud client whose server answers `reply` (or fails when it is an Error). */
function fakeCloud(provider: "google" | "anonymous" | null, reply: () => LicenseAnswer | Error, email = "p@gmail.com") {
  const calls: unknown[] = [];
  const forgot = { count: 0 };
  const cloud = {
    auth: {
      status: () => ({ signedIn: provider !== null, uid: "U", provider, email: provider === "google" ? email : null, name: "P" }),
      forget: () => { forgot.count += 1; },
    },
    async callFunction(name: string, data: unknown) {
      calls.push({ name, data });
      const r = reply();
      if (r instanceof Error) throw r;
      return r;
    },
  } as unknown as CloudClient;
  return { cloud, calls, forgot };
}

function service(cloud: CloudClient | null, extra: Partial<LicenseDeps> = {}, now = () => NOW): LicenseService {
  return new LicenseService({
    cloud, googleAvailable: true, cache: new MemoryTokenStore(), characters: () => ["Player-4618-00D80954", "account"],
    logger, appVersion: "0.4.0", now, ...extra,
  });
}

describe("the license on this PC", () => {
  it("no Google account: locked, and the server is not asked", async () => {
    const { cloud, calls } = fakeCloud("anonymous", () => answer());
    const s = service(cloud);
    expect(s.state()).toMatchObject({ status: "signin", allowed: false, cloud: false });
    expect(await s.check()).toMatchObject({ status: "signin", allowed: false, cloud: false });
    expect(calls).toHaveLength(0);
  });

  it("asks the server with the characters as hashes (never their names) and opens with the cloud", async () => {
    const { cloud, calls } = fakeCloud("google", () => answer());
    const s = service(cloud);
    const state = await s.check();
    expect(state).toMatchObject({ status: "free", allowed: true, cloud: true, email: "p@gmail.com", fromCache: false });
    expect(calls[0]).toEqual({ name: "license", data: { characters: [characterHash("Player-4618-00D80954")], appVersion: "0.4.0" } });
    expect(JSON.stringify(calls)).not.toContain("Player-");
  });

  it("characters of another account: locked, no cloud", async () => {
    expect(await service(fakeCloud("google", () => answer({ status: "conflict", conflicts: 2, ownerHint: "a***@gmail.com" })).cloud).check())
      .toMatchObject({ status: "conflict", allowed: false, cloud: false, ownerHint: "a***@gmail.com" });
  });

  it("the server decides the cloud: cloud false opens the app without it; an older server's \"free\" means yes", async () => {
    const ask = async (extra: Partial<LicenseAnswer>) => service(fakeCloud("google", () => answer(extra)).cloud).check();
    expect(await ask({ cloud: false })).toMatchObject({ allowed: true, cloud: false });
    expect(await ask({ cloud: undefined })).toMatchObject({ status: "free", allowed: true, cloud: true });
    expect(await ask({ status: "other", cloud: undefined })).toMatchObject({ allowed: true, cloud: false });
    expect(await service(null, { dev: true }).check()).toMatchObject({ status: "dev", allowed: true, cloud: true });
  });

  it("keeps only the fields it knows from the server's answer (an older server sends more)", async () => {
    const old = { ...answer(), endsAt: NOW + DAY, left: 1 } as LicenseAnswer;
    const state = await service(fakeCloud("google", () => old).cloud).check();
    expect(state).not.toHaveProperty("endsAt");
    expect(state).not.toHaveProperty("left");
  });

  it("without internet, the last answer counts for 3 days; after that the app stays open without the cloud", async () => {
    let online = true;
    const cache = new MemoryTokenStore();
    const { cloud } = fakeCloud("google", () => (online ? answer() : new Error("offline")));
    let now = NOW;
    await service(cloud, { cache }, () => now).check();
    online = false;

    now = NOW + DAY;
    const offline = service(cloud, { cache }, () => now);
    expect(offline.state()).toMatchObject({ status: "free", allowed: true, cloud: true, fromCache: true });
    expect(await offline.check()).toMatchObject({ allowed: true, cloud: true, fromCache: true });

    now = NOW + OFFLINE_GRACE_MS + 1;
    const late = await service(cloud, { cache }, () => now).check();
    expect(late).toMatchObject({ status: "free", allowed: true, cloud: false, fromCache: true });
  });

  it("a saved answer dated in the future (moved clock, edited file) gives no cloud", async () => {
    const { cloud } = fakeCloud("google", () => new Error("offline"));
    const future = new MemoryTokenStore(JSON.stringify(answer({ checkedAt: NOW + 300 * DAY })));
    const s = service(cloud, { cache: future }, () => NOW);
    expect(s.state()).toMatchObject({ allowed: true, cloud: false });
    expect(await s.check()).toMatchObject({ allowed: true, cloud: false });
    // A few minutes ahead (the server's clock) is fine.
    const close = new MemoryTokenStore(JSON.stringify(answer({ checkedAt: NOW + 60_000 })));
    expect(service(cloud, { cache: close }, () => NOW).state()).toMatchObject({ cloud: true });
  });

  it("an answer kept for more than 3 days while the app is open turns the cloud off, not a lock", () => {
    const { cloud } = fakeCloud("google", () => new Error("offline"));
    let now = NOW;
    const s = service(cloud, { cache: new MemoryTokenStore(JSON.stringify(answer())) }, () => now);
    expect(s.state()).toMatchObject({ allowed: true, cloud: true });
    now = NOW + OFFLINE_GRACE_MS + 1;
    expect(s.state()).toMatchObject({ status: "free", allowed: true, cloud: false, fromCache: true });
  });

  it("the server answers again: the cloud comes back", async () => {
    let online = false;
    let now = NOW + OFFLINE_GRACE_MS + 1;
    const cache = new MemoryTokenStore(JSON.stringify(answer()));
    const { cloud } = fakeCloud("google", () => (online ? answer({ checkedAt: now }) : new Error("offline")));
    const s = service(cloud, { cache }, () => now);
    expect(await s.check()).toMatchObject({ allowed: true, cloud: false });
    online = true;
    now += DAY;
    expect(await s.check()).toMatchObject({ status: "free", allowed: true, cloud: true, fromCache: false });
  });

  it("locked only with no usable answer: never asked on this PC, or a conflict", async () => {
    const down = fakeCloud("google", () => new Error("offline")).cloud;
    expect(await service(down).check()).toMatchObject({ status: "offline", allowed: false, cloud: false });
    const conflict = new MemoryTokenStore(JSON.stringify(answer({ status: "conflict", conflicts: 2, checkedAt: NOW - 5 * DAY })));
    const s = service(down, { cache: conflict });
    expect(s.state()).toMatchObject({ status: "conflict", allowed: false, cloud: false });
    expect(await s.check()).toMatchObject({ status: "conflict", allowed: false });
  });

  it("a new pass from the server: the next cloud call takes a new token (the cloud copy checks it)", async () => {
    const same = fakeCloud("google", () => answer());
    await service(same.cloud).check();
    expect(same.forgot.count).toBe(0);
    const changed = fakeCloud("google", () => answer({ passChanged: true }));
    await service(changed.cloud).check();
    expect(changed.forgot.count).toBe(1);
  });

  it("the last answer of another account is not used", async () => {
    const cache = new MemoryTokenStore(JSON.stringify(answer({ email: "other@gmail.com" })));
    const { cloud } = fakeCloud("google", () => new Error("offline"));
    expect(service(cloud, { cache }).state().status).toBe("checking");
  });

  it("asks again when new characters are read, not for the same ones", async () => {
    const chars = ["Player-1-A"];
    const { cloud, calls } = fakeCloud("google", () => answer());
    const s = service(cloud, { characters: () => chars });
    await s.check();
    await s.charactersChanged();
    expect(calls).toHaveLength(1);
    chars.push("Player-1-B");
    await s.charactersChanged();
    expect(calls).toHaveLength(2);
  });

  it("signing out locks and forgets the last answer", async () => {
    const cache = new MemoryTokenStore();
    const { cloud } = fakeCloud("google", () => answer());
    const s = service(cloud, { cache });
    await s.check();
    expect(cache.load()).toBeTruthy();
    expect(s.signedOut()).toMatchObject({ status: "signin", allowed: false, cloud: false });
    expect(cache.load()).toBeNull();
  });

  it("run from the source without cloud keys, and the UI harness: no server", async () => {
    expect(await service(null, { dev: true }).check()).toMatchObject({ status: "dev", allowed: true });
    const fake = service(null, { fake: "free" });
    expect(await fake.check()).toMatchObject({ status: "free", allowed: true, cloud: true });
    expect(await service(null, { fake: "conflict" }).check()).toMatchObject({ allowed: false, cloud: false });
    expect(await service(null, { fake: "offline" }).check()).toMatchObject({ allowed: false, cloud: false });
  });
});
