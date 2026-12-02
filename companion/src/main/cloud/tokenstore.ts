/**
 * Keeps the anonymous account's refresh token in a file, encrypted by Windows for this user
 * (Electron safeStorage, DPAPI). Without encryption available, nothing is written: the app signs
 * in again next time instead of leaving a token in plain text.
 *
 * Linux: safeStorage uses the system keyring (GNOME Keyring, KWallet). Without one Electron picks
 * its "basic_text" backend and says encryption is not available, so the sign-in would never be
 * kept. There (and only there) allowBasicTextOnLinux turns that backend on: still safeStorage, with
 * Electron's fixed key, which keeps the token out of plain sight but is not a keyring.
 */
import { chmodSync, existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import type { TokenStore } from "./client";

export interface Encryptor {
  isEncryptionAvailable(): boolean;
  encryptString(text: string): Buffer;
  decryptString(data: Buffer): string;
  /** Linux only (Electron safeStorage). */
  getSelectedStorageBackend?(): string;
  /** Linux only (Electron safeStorage). */
  setUsePlainTextEncryption?(usePlainText: boolean): void;
}

/**
 * Linux without a keyring: lets safeStorage use its basic_text backend. Call after the app is
 * ready. True when it was turned on (the caller logs it).
 */
export function allowBasicTextOnLinux(crypto: Encryptor, platform: NodeJS.Platform = process.platform): boolean {
  if (platform !== "linux" || crypto.isEncryptionAvailable()) return false;
  if (crypto.getSelectedStorageBackend?.() !== "basic_text" || !crypto.setUsePlainTextEncryption) return false;
  crypto.setUsePlainTextEncryption(true);
  return crypto.isEncryptionAvailable();
}

export class EncryptedFileTokenStore implements TokenStore {
  private cached: string | null | undefined;

  constructor(
    private readonly path: string,
    private readonly crypto: Encryptor,
  ) {}

  load(): string | null {
    if (this.cached !== undefined) return this.cached;
    this.cached = null;
    try {
      if (existsSync(this.path) && this.crypto.isEncryptionAvailable()) {
        this.cached = this.crypto.decryptString(readFileSync(this.path)) || null;
      }
    } catch {
      this.cached = null; // a broken file: sign in again
    }
    return this.cached;
  }

  save(refreshToken: string | null): void {
    this.cached = refreshToken;
    if (refreshToken && this.crypto.isEncryptionAvailable()) {
      // Only this user may read it (Linux, macOS; Windows keeps the profile's own rights).
      writeFileSync(this.path, this.crypto.encryptString(refreshToken), { mode: 0o600 });
      try {
        chmodSync(this.path, 0o600); // a file made before keeps its old mode otherwise
      } catch {
        // not supported here: the encryption still protects it
      }
    } else {
      rmSync(this.path, { force: true });
    }
  }
}
