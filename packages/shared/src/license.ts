/**
 * The account check, as the server answers it (backend/functions/src/license.ts) and the Companion
 * (companion/src/main/license.ts) and the phone app (mobile/src/data/license.ts) read it. The addon
 * never asks for any of this.
 *
 * Statuses the apps act on:
 * - signin: no trusted sign-in (no Google account, or an e-mail Google did not verify).
 * - conflict: the server refused the account for characters of another account.
 * - any other: signed in. `cloud` says if the account may use the cloud (the cloud copy, the phone
 *   app, the community's prices and the Goblin Manager).
 * Characters of another account never cost an account its access (31/10/2026): the answer reports
 * them in `conflicts` and `ownerHint`.
 */
export const MAX_CHARACTERS = 200;

export type LicenseStatus = string;

export interface LicenseAnswer {
  status: LicenseStatus;
  email: string | null;
  /** The account may use the cloud. An older server does not send it: then "free" means yes. */
  cloud?: boolean;
  /** Characters that belong to another account. */
  conflicts: number;
  /** That account's e-mail, masked ("a***@gmail.com"), so the player knows which one to use. */
  ownerHint: string | null;
  checkedAt: number;
  /**
   * The server changed the account's pass (a claim of its sign-in): the app must take a new sign-in
   * token before it reads or writes the cloud (storage.rules checks the claim).
   */
  passChanged?: boolean;
}

/** True when the account signed in (not "signin", not "conflict"). */
export function signedIn(answer: Pick<LicenseAnswer, "status">): boolean {
  return answer.status !== "signin" && answer.status !== "conflict";
}

/** May this account use the cloud copy, the phone app, the community's prices and the Goblin Manager? */
export function cloudAllowed(answer: Pick<LicenseAnswer, "status" | "cloud">): boolean {
  if (!signedIn(answer)) return false;
  return answer.cloud ?? answer.status === "free";
}

/** "player@gmail.com" -> "p***@gmail.com". */
export function maskEmail(email: string): string {
  const at = email.lastIndexOf("@");
  if (at <= 0) return "***";
  return `${email[0]}***${email.slice(at)}`;
}

/** A character id sent to the server: sha256 hex of "apedo-char:" + its game id (never its name). */
export const CHARACTER_HASH_PREFIX = "apedo-char:";
export const CHARACTER_HASH = /^[0-9a-f]{64}$/;
