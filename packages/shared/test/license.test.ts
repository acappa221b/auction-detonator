import { describe, expect, it } from "vitest";
import { cloudAllowed, signedIn } from "../src/license";

describe("cloudAllowed (the cloud copy, the phone, the community's prices, the Goblin Manager)", () => {
  it("the server's answer decides", () => {
    expect(cloudAllowed({ status: "free", cloud: true })).toBe(true);
    expect(cloudAllowed({ status: "free", cloud: false })).toBe(false);
    expect(cloudAllowed({ status: "other", cloud: true })).toBe(true);
  });

  it("an older server without `cloud`: only \"free\" opens it", () => {
    expect(cloudAllowed({ status: "free" })).toBe(true);
    expect(cloudAllowed({ status: "other" })).toBe(false);
  });

  it("never without a sign-in or with characters of another account", () => {
    for (const status of ["signin", "conflict"]) {
      expect(signedIn({ status })).toBe(false);
      expect(cloudAllowed({ status, cloud: true })).toBe(false);
    }
    expect(signedIn({ status: "free" })).toBe(true);
  });
});
