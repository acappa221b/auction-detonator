import { describe, expect, it } from "vitest";
import { visibleModules } from "../src/renderer/src/modules";

describe("the menu", () => {
  it("without the cloud there is no Goblin Manager (not even a locked one); with it, there is", () => {
    const ids = (admin: boolean, goblin: boolean): string[] => visibleModules(admin, goblin).map((m) => m.id);
    expect(ids(false, false)).not.toContain("goblin");
    expect(ids(false, true)).toContain("goblin");
    expect(ids(false, false)).toContain("alerts"); // the alerts of your own scans stay
    expect(ids(false, false)).not.toContain("diagnostics");
    expect(ids(true, false)).toEqual(expect.arrayContaining(["admin", "diagnostics"]));
    expect(ids(true, false)).not.toContain("goblin");
  });
});
