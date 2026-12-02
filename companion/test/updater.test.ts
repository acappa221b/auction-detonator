import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { FetchFn } from "../src/main/cloud/client";
import { Logger } from "../src/main/logger";
import {
  ATTEMPT_FILE, compareVersions, INSTALL_TIME_MS, installRunning, readAttempt, readLinuxUpdate, readUpdateInfo, updateFor, Updater, updateUrl,
} from "../src/main/updater";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-update-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

const INSTALLER = Buffer.from("MZ fake installer ".repeat(5000));
const SHA = createHash("sha512").update(INSTALLER).digest("hex");

function server(latest: unknown, installer: Buffer = INSTALLER): { fetch: FetchFn; urls: string[] } {
  const urls: string[] = [];
  const fetchFn = (async (input: string | URL | Request) => {
    const url = String(input);
    urls.push(url);
    if (url.includes(encodeURIComponent("updates/companion/latest.json"))) {
      return latest === null ? new Response("", { status: 404 }) : Response.json(latest);
    }
    if (url.includes(encodeURIComponent("updates/companion/"))) return new Response(installer);
    return new Response("", { status: 500 });
  }) as FetchFn;
  return { fetch: fetchFn, urls };
}

function updater(fetchFn: FetchFn, current = "0.2.2", now: () => number = Date.now) {
  const ran: Array<{ file: string; args: string[] }> = [];
  const steps: string[] = [];
  let quit = 0;
  const u = new Updater({
    currentVersion: current, bucket: "b", dir: join(dir, "updates"), logger: new Logger({ dir: join(dir, "logs") }),
    fetchFn, enabled: true, platform: "win32", cdn: "", now,
    run: (file, args) => {
      ran.push({ file, args });
      steps.push("run");
    },
    quit: () => {
      quit++;
      steps.push("quit");
    },
    installing: (version) => {
      steps.push(`told ${version}`);
    },
  });
  return { u, ran, steps, quits: () => quit };
}

const LATEST = { version: "0.3.0", file: "AuctionDetonator-Companion-Setup-0.3.0.exe", size: INSTALLER.length, sha512: SHA };

describe("updates by itself", () => {
  it("versions and the update file are checked", () => {
    expect(compareVersions("0.3.0", "0.2.9")).toBe(1);
    expect(compareVersions("0.2.10", "0.2.9")).toBe(1);
    expect(compareVersions("1.0.0", "1.0.0")).toBe(0);
    expect(compareVersions("0.2.1", "0.2.2")).toBe(-1);
    expect(readUpdateInfo(LATEST)).toEqual(LATEST);
    expect(readUpdateInfo({ ...LATEST, file: "..\\evil.exe" })).toBeNull();
    expect(readUpdateInfo({ ...LATEST, file: "setup.bat" })).toBeNull();
    expect(readUpdateInfo({ ...LATEST, sha512: "abc" })).toBeNull();
    expect(updateUrl("auctionatorpedo.firebasestorage.app", "latest.json"))
      .toBe("https://firebasestorage.googleapis.com/v0/b/auctionatorpedo.firebasestorage.app/o/updates%2Fcompanion%2Flatest.json?alt=media");
  });

  it("a newer version is downloaded, checked, and installed with one click", async () => {
    const { u, ran, quits } = updater(server(LATEST).fetch);
    const status = await u.check();
    expect(status).toMatchObject({ state: "ready", version: "0.3.0", percent: 100 });
    expect(existsSync(join(dir, "updates", LATEST.file))).toBe(true);
    expect(u.installNow()).toBe(true);
    expect(ran).toEqual([{ file: join(dir, "updates", LATEST.file), args: ["/S", "--force-run"] }]);
    expect(quits()).toBe(1);
    expect(readAttempt(join(dir, "updates"))?.version).toBe("0.3.0"); // a start in the next minute waits for it
    expect(u.installNow()).toBe(false); // once
    u.installOnQuit();
    expect(ran).toHaveLength(1);
  });

  // 15/11/2026, a player had to install the app again every day: the app closed, the quiet installer
  // started, the PC went off, and the installer stopped after it took the old version out.
  it("closing the app never runs the installer on Windows: the next start installs it", async () => {
    const first = updater(server(LATEST).fetch);
    expect(first.u.waiting()).toBeNull(); // nothing downloaded yet
    await first.u.check();
    first.u.installOnQuit();
    first.u.installOnQuit();
    expect(first.ran).toEqual([]);
    expect(first.quits()).toBe(0);
    expect(existsSync(join(dir, "updates", ATTEMPT_FILE))).toBe(false);

    // The next start of the app: the installer of the newest version waits in the download folder.
    const next = updater(server(LATEST).fetch, "0.2.2", () => 1_000_000);
    expect(next.u.waiting()).toBe("0.3.0");
    expect(await next.u.installAtStart()).toBe(true);
    expect(next.ran).toEqual([{ file: join(dir, "updates", LATEST.file), args: ["/S", "--force-run"] }]);
    expect(next.steps).toEqual(["told 0.3.0", "run", "quit"]); // the player is told first
    expect(readAttempt(join(dir, "updates"))).toEqual({ version: "0.3.0", at: 1_000_000 });
    expect(await next.u.installAtStart()).toBe(false); // once
    expect(next.u.installNow()).toBe(false);
    expect(next.ran).toHaveLength(1);
  });

  it("a start while the installer is at work ends at once; a minute later the app opens again", async () => {
    await updater(server(LATEST).fetch).u.check();
    const updates = join(dir, "updates");
    expect(installRunning(updates, "0.2.2", 1_000_000)).toBe(false); // no install began
    expect(await updater(server(LATEST).fetch, "0.2.2", () => 1_000_000).u.installAtStart()).toBe(true);
    expect(installRunning(updates, "0.2.2", 1_000_000 + 20_000)).toBe(true);
    expect(installRunning(updates, "0.2.2", 1_000_000 + INSTALL_TIME_MS)).toBe(false);
    expect(installRunning(updates, "0.3.0", 1_000_000 + 20_000)).toBe(false); // the new version itself opens
    writeFileSync(join(updates, ATTEMPT_FILE), "not json");
    expect(installRunning(updates, "0.2.2", 1_000_000)).toBe(false);
  });

  it("an install at start that did not work is never tried again by itself", async () => {
    await updater(server(LATEST).fetch).u.check();
    expect(await updater(server(LATEST).fetch).u.installAtStart()).toBe(true);
    // The app is still 0.2.2 at the next start: the window opens, and only the button installs.
    const again = updater(server(LATEST).fetch);
    expect(again.u.waiting()).toBeNull();
    expect(await again.u.installAtStart()).toBe(false);
    expect(again.ran).toEqual([]);
    expect(await again.u.check()).toMatchObject({ state: "ready", version: "0.3.0" });
    expect(again.u.installNow()).toBe(true);
    expect(again.ran).toHaveLength(1);
    // A newer version later gets its own try.
    writeFileSync(join(dir, "updates", "AuctionDetonator-Companion-Setup-0.3.1.exe"), INSTALLER);
    expect(updater(server(LATEST).fetch).u.waiting()).toBe("0.3.1");
  });

  it("after the update the note goes, and nothing waits", async () => {
    await updater(server(LATEST).fetch).u.check();
    expect(await updater(server(LATEST).fetch).u.installAtStart()).toBe(true);
    const updated = updater(server(LATEST).fetch, "0.3.0");
    expect(updated.u.waiting()).toBeNull();
    expect(existsSync(join(dir, "updates", ATTEMPT_FILE))).toBe(false);
    expect(await updated.u.installAtStart()).toBe(false);
    expect(updated.ran).toEqual([]);
  });

  it("at start the file is checked against the server: no answer, an older download or a changed file never runs", async () => {
    await updater(server(LATEST).fetch).u.check();
    const file = join(dir, "updates", LATEST.file);
    // No network: the app opens as it is.
    const offline = updater((async () => { throw new Error("offline"); }) as FetchFn);
    expect(offline.u.waiting()).toBe("0.3.0");
    expect(await offline.u.installAtStart()).toBe(false);
    // The server has a newer version than the file on the disk: the usual check downloads it.
    const newer = updater(server({ ...LATEST, version: "0.3.1", file: "AuctionDetonator-Companion-Setup-0.3.1.exe" }).fetch);
    expect(await newer.u.installAtStart()).toBe(false);
    // The file changed on the disk after the download.
    writeFileSync(file, Buffer.from("MZ swapped ".repeat(5000)));
    const swapped = updater(server(LATEST).fetch);
    expect(await swapped.u.installAtStart()).toBe(false);
    for (const u of [offline, newer, swapped]) {
      expect(u.ran).toEqual([]);
      expect(u.quits()).toBe(0);
    }
    expect(existsSync(join(dir, "updates", ATTEMPT_FILE))).toBe(false); // no try was spent
  });

  it("an installer changed on the disk after the download is never run", async () => {
    const { u, ran, quits } = updater(server(LATEST).fetch);
    await u.check();
    writeFileSync(join(dir, "updates", LATEST.file), Buffer.from("MZ swapped ".repeat(5000)));
    expect(u.installNow()).toBe(false);
    expect(ran).toEqual([]);
    expect(quits()).toBe(0);
    expect(u.getStatus()).toMatchObject({ state: "error" });
    expect(existsSync(join(dir, "updates", LATEST.file))).toBe(false);
  });

  it("the same or an older version: nothing to do", async () => {
    expect((await updater(server({ ...LATEST, version: "0.2.2" }).fetch).u.check()).state).toBe("none");
    expect((await updater(server(null).fetch).u.check()).state).toBe("none");
  });

  it("a broken download is refused and never run", async () => {
    const { u, ran } = updater(server(LATEST, Buffer.from("not the right file")).fetch);
    const status = await u.check();
    expect(status.state).toBe("error");
    expect(status.error).toMatch(/checksum/);
    expect(existsSync(join(dir, "updates", LATEST.file))).toBe(false);
    expect(u.installNow()).toBe(false);
    expect(ran).toEqual([]);
  });

  it("no network: an error now, and it tries again later", async () => {
    const offline = (async () => { throw new TypeError("fetch failed"); }) as FetchFn;
    const { u } = updater(offline);
    expect((await u.check()).state).toBe("error");
  });

  it("in development nothing runs", async () => {
    const { fetch: fetchFn, urls } = server(LATEST);
    const u = new Updater({
      currentVersion: "0.2.2", bucket: "b", dir, logger: new Logger({ dir: join(dir, "logs") }), fetchFn, enabled: false, platform: "win32", cdn: "",
      run: () => undefined, quit: () => undefined,
    });
    expect((await u.check()).state).toBe("disabled");
    expect(urls).toEqual([]);
  });
});

describe("the update test server", () => {
  it("must be on this PC", async () => {
    const { localTestHost } = await import("../src/main/updater");
    expect(localTestHost("http://127.0.0.1:9199")).toBe("http://127.0.0.1:9199");
    expect(localTestHost("http://localhost:8080/x")).toBe("http://localhost:8080");
    expect(localTestHost("https://evil.example.com")).toBeUndefined();
    expect(localTestHost("http://192.168.0.5:9199")).toBeUndefined();
    expect(localTestHost("not a url")).toBeUndefined();
    expect(localTestHost(undefined)).toBeUndefined();
  });
});

describe("updates by itself on Linux (AppImage)", () => {
  const APPIMAGE = Buffer.from("\x7fELF fake AppImage ".repeat(4000));
  const APP_SHA = createHash("sha512").update(APPIMAGE).digest("hex");
  const LINUX = { file: "AuctionDetonator-Companion-0.3.0.AppImage", size: APPIMAGE.length, sha512: APP_SHA };

  function linuxServer(latest: unknown): { fetch: FetchFn; urls: string[] } {
    const urls: string[] = [];
    const fetchFn = (async (input: string | URL | Request) => {
      const url = String(input);
      urls.push(url);
      if (url.includes(encodeURIComponent("updates/companion/latest.json"))) return Response.json(latest);
      if (url.includes(encodeURIComponent(`updates/companion/${LINUX.file}`))) return new Response(APPIMAGE);
      if (url.includes(encodeURIComponent("updates/companion/"))) return new Response(INSTALLER);
      return new Response("", { status: 500 });
    }) as FetchFn;
    return { fetch: fetchFn, urls };
  }

  function linuxUpdater(fetchFn: FetchFn, appImage: string | undefined) {
    const ran: string[] = [];
    const relaunched: string[] = [];
    let quit = 0;
    const u = new Updater({
      currentVersion: "0.2.2", bucket: "b", dir: join(dir, "updates"), logger: new Logger({ dir: join(dir, "logs") }),
      fetchFn, enabled: true, platform: "linux", appImage, cdn: "",
      run: (file) => ran.push(file), quit: () => quit++, relaunch: (path) => relaunched.push(path),
    });
    return { u, ran, relaunched, quits: () => quit };
  }

  function currentAppImage(): string {
    const apps = join(dir, "Applications");
    mkdirSync(apps, { recursive: true });
    const path = join(apps, "AuctionDetonator-Companion.AppImage");
    writeFileSync(path, "old version");
    return path;
  }

  it("reads the linux part of latest.json, and never a bad file name", () => {
    expect(updateFor({ ...LATEST, linux: LINUX }, "linux")).toMatchObject({ version: "0.3.0", ...LINUX });
    expect(updateFor({ ...LATEST, linux: LINUX }, "win32")).toEqual(LATEST); // Windows reads only its own fields
    expect(updateFor(LATEST, "linux")).toBe("none");
    expect(readLinuxUpdate({ ...LINUX, file: "../evil.AppImage" })).toBeNull();
    expect(readLinuxUpdate({ ...LINUX, file: "setup.sh" })).toBeNull();
    expect(readLinuxUpdate({ ...LINUX, sha512: "abc" })).toBeNull();
    expect(updateFor({ ...LATEST, linux: { ...LINUX, file: "x/y.AppImage" } }, "linux")).toBe("bad");
  });

  it("downloads the AppImage, replaces the running one and starts it again", async () => {
    const appImage = currentAppImage();
    const { fetch: fetchFn, urls } = linuxServer({ ...LATEST, linux: LINUX });
    const { u, ran, relaunched, quits } = linuxUpdater(fetchFn, appImage);
    expect(await u.check()).toMatchObject({ state: "ready", version: "0.3.0" });
    expect(urls.some((url) => url.includes(LATEST.file))).toBe(false); // never the Windows installer
    expect(u.installNow()).toBe(true);
    expect(readFileSync(appImage).equals(APPIMAGE)).toBe(true);
    if (process.platform !== "win32") expect(statSync(appImage).mode & 0o777).toBe(0o755);
    expect(readdirSync(dirname(appImage))).toEqual(["AuctionDetonator-Companion.AppImage"]); // no temporary file left
    expect(relaunched).toEqual([appImage]);
    expect(quits()).toBe(1);
    expect(ran).toEqual([]);
    expect(u.installNow()).toBe(false); // once
  });

  it("closing the app replaces the AppImage without starting it again", async () => {
    const appImage = currentAppImage();
    const { u, relaunched, quits } = linuxUpdater(linuxServer({ ...LATEST, linux: LINUX }).fetch, appImage);
    await u.check();
    expect(u.waiting()).toBeNull(); // Linux has no installer that waits
    expect(await u.installAtStart()).toBe(false);
    u.installOnQuit();
    expect(readFileSync(appImage).equals(APPIMAGE)).toBe(true);
    expect(relaunched).toEqual([]);
    expect(quits()).toBe(0);
  });

  it("no linux build in latest.json: nothing to do", async () => {
    const appImage = currentAppImage();
    const { fetch: fetchFn, urls } = linuxServer(LATEST);
    const { u } = linuxUpdater(fetchFn, appImage);
    expect((await u.check()).state).toBe("none");
    expect(urls).toHaveLength(1);
    expect(readFileSync(appImage, "utf8")).toBe("old version");
  });

  it("a bad AppImage name is refused and nothing is downloaded", async () => {
    const appImage = currentAppImage();
    const { fetch: fetchFn, urls } = linuxServer({ ...LATEST, linux: { ...LINUX, file: "../../bin/evil.AppImage" } });
    const { u } = linuxUpdater(fetchFn, appImage);
    expect((await u.check()).state).toBe("error");
    expect(urls).toHaveLength(1);
    expect(u.installNow()).toBe(false);
    expect(readFileSync(appImage, "utf8")).toBe("old version");
  });

  it("not running as an AppImage: the updater is off", async () => {
    const { fetch: fetchFn, urls } = linuxServer({ ...LATEST, linux: LINUX });
    const { u } = linuxUpdater(fetchFn, undefined);
    expect((await u.check()).state).toBe("disabled");
    expect(urls).toEqual([]);
  });
});
