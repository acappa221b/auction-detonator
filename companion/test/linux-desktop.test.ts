import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { applyLinuxAutostart, AUTOSTART_FILE, autostartDir, autostartEntry, OLD_AUTOSTART_FILE } from "../src/main/autostart";
import { allowBasicTextOnLinux, EncryptedFileTokenStore, type Encryptor } from "../src/main/cloud/tokenstore";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "apedo-desktop-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

describe("start with the computer on Linux", () => {
  it("the autostart folder follows XDG_CONFIG_HOME", () => {
    expect(autostartDir({ XDG_CONFIG_HOME: "/home/x/conf" }, "/home/x")).toBe(join("/home/x/conf", "autostart"));
    expect(autostartDir({}, "/home/x")).toBe(join("/home/x", ".config", "autostart"));
    expect(autostartDir({ XDG_CONFIG_HOME: "relative" }, "/home/x")).toBe(join("/home/x", ".config", "autostart"));
  });

  it("the entry opens the AppImage hidden, quoted the Desktop Entry way", () => {
    const text = autostartEntry("/home/x/Apps/Auction Detonator Companion.AppImage", ["--no-sandbox"]);
    expect(text).toContain('Exec="/home/x/Apps/Auction Detonator Companion.AppImage" --no-sandbox --hidden\n');
    expect(text).toContain("Type=Application\n");
    expect(autostartEntry('/a/b"$c%.AppImage')).toContain('Exec="/a/b\\\\"\\\\$c%%.AppImage" --hidden');
    expect(autostartEntry("/a.AppImage", ["--evil;rm", "--no-sandbox"])).toContain("--no-sandbox --hidden");
    expect(() => autostartEntry("/a\nExec=x")).toThrow();
  });

  it("writes the file when on, removes it when off, and nothing without an AppImage", () => {
    const file = join(dir, "autostart", AUTOSTART_FILE);
    expect(applyLinuxAutostart(true, undefined, { dir: join(dir, "autostart") })).toBe("skipped");
    expect(existsSync(file)).toBe(false);
    expect(applyLinuxAutostart(true, "/home/x/a.AppImage", { dir: join(dir, "autostart") })).toBe("written");
    expect(readFileSync(file, "utf8")).toContain('Exec="/home/x/a.AppImage" --hidden');
    expect(applyLinuxAutostart(true, "/home/x/a.AppImage", { dir: join(dir, "autostart") })).toBe("unchanged");
    expect(applyLinuxAutostart(true, "/home/x/moved.AppImage", { dir: join(dir, "autostart") })).toBe("written");
    expect(applyLinuxAutostart(false, "/home/x/moved.AppImage", { dir: join(dir, "autostart") })).toBe("removed");
    expect(existsSync(file)).toBe(false);
    expect(applyLinuxAutostart(false, "/home/x/moved.AppImage", { dir: join(dir, "autostart") })).toBe("unchanged");
  });

  it("removes the autostart file of the old name, so the app never starts twice", () => {
    const old = join(dir, "autostart", OLD_AUTOSTART_FILE);
    mkdirSync(join(dir, "autostart"), { recursive: true });
    writeFileSync(old, "[Desktop Entry]\n");
    expect(applyLinuxAutostart(true, "/home/x/a.AppImage", { dir: join(dir, "autostart") })).toBe("written");
    expect(existsSync(old)).toBe(false);
    expect(existsSync(join(dir, "autostart", AUTOSTART_FILE))).toBe(true);
  });
});

describe("keeping the sign-in on Linux without a keyring", () => {
  function linuxCrypto(backend: string): Encryptor & { plain: boolean } {
    const c = {
      plain: false,
      isEncryptionAvailable: () => backend !== "basic_text" || c.plain,
      encryptString: (text: string) => Buffer.from(`enc:${text}`),
      decryptString: (data: Buffer) => data.toString().replace(/^enc:/, ""),
      getSelectedStorageBackend: () => backend,
      setUsePlainTextEncryption: (on: boolean) => {
        c.plain = on;
      },
    };
    return c;
  }

  it("turns on safeStorage's basic_text backend, only on Linux and only for that backend", () => {
    const basic = linuxCrypto("basic_text");
    expect(allowBasicTextOnLinux(basic, "win32")).toBe(false);
    expect(basic.plain).toBe(false);
    expect(allowBasicTextOnLinux(basic, "linux")).toBe(true);
    const store = new EncryptedFileTokenStore(join(dir, "token.bin"), basic);
    store.save("refresh");
    expect(new EncryptedFileTokenStore(join(dir, "token.bin"), basic).load()).toBe("refresh");
    if (process.platform !== "win32") expect(statSync(join(dir, "token.bin")).mode & 0o777).toBe(0o600); // only this user

    const keyring = linuxCrypto("gnome_libsecret");
    expect(allowBasicTextOnLinux(keyring, "linux")).toBe(false); // the keyring works: nothing to do
    expect(keyring.plain).toBe(false);
  });
});
