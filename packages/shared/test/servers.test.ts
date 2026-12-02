import { describe, expect, it } from "vitest";
import { characterServer, compareServers, foreverRules, marketOfServer, serverLabel } from "../src/servers";

describe("servers", () => {
  it("reads the rules at the end of a Forever realm name", () => {
    expect(foreverRules("CAMWOWUS2Realm7PvE", "normal")).toBe("pve");
    expect(foreverRules("CAMWOWUS2Realm3PvP", "pvp")).toBe("pvp");
    expect(foreverRules("CAMWOWUS2Realm5RP", "rp")).toBe("rp");
    expect(foreverRules("CAMWOWUS2Realm9RPPvP", "pvp")).toBe("rppvp");
    expect(foreverRules("CAMWOWUS2Realm9RP-PvP", "pvp")).toBe("rppvp");
    expect(foreverRules("CAMWOWUS2Realm2Hardcore", "hardcore")).toBe("hardcore");
  });

  it("uses the addon's ruleset when the name says nothing", () => {
    expect(foreverRules("Forever", "pvp")).toBe("pvp");
    expect(foreverRules(null, "rp")).toBe("rp");
    expect(foreverRules(null, "normal")).toBe("pve");
    expect(foreverRules(null, null)).toBe("pve");
  });

  it("names every server", () => {
    const pve = characterServer({ realm: "CAMWOWUS2Realm7PvE", ruleset: "normal", market: "US:normal:Horde" });
    expect(pve).toEqual({ id: "forever:pve", game: "forever", rules: "pve", realm: null });
    expect(serverLabel(pve.id)).toBe("Forever PvE");
    expect(serverLabel("forever:rppvp")).toBe("Forever RP-PvP");
    const tbc = characterServer({ realm: "Dreamscythe", ruleset: "normal", gameFolder: "_anniversary_" });
    expect(tbc.id).toBe("tbc:Dreamscythe");
    expect(serverLabel(tbc.id)).toBe("TBC · Dreamscythe");
    expect(characterServer({ realm: "Doomhowl", ruleset: null, market: "US:era:Doomhowl:Horde" }).id).toBe("era:Doomhowl");
    expect(serverLabel("era:Doomhowl")).toBe("Classic Era · Doomhowl");
  });

  it("sorts Forever first, then TBC, then Classic Era", () => {
    expect(["era:A", "tbc:B", "forever:pvp", "forever:pve"].sort(compareServers)).toEqual(["forever:pve", "forever:pvp", "tbc:B", "era:A"]);
  });

  it("knows the markets of a server", () => {
    const pvp = characterServer({ realm: "CAMWOWUS2Realm3PvP", ruleset: "pvp" });
    expect(marketOfServer("forever:US:pvp:Horde", pvp)).toBe(true);
    expect(marketOfServer("forever:US:normal:Horde", pvp)).toBe(false);
    const rppvp = characterServer({ realm: "CAMWOWUS2Realm9RPPvP", ruleset: "pvp" });
    expect(marketOfServer("forever:US:pvp:Alliance", rppvp)).toBe(true);
    const tbc = characterServer({ realm: "Dreamscythe", ruleset: null, gameFolder: "_anniversary_" });
    expect(marketOfServer("tbc:US:tbc:Dreamscythe:Horde", tbc)).toBe(true);
    expect(marketOfServer("tbc:US:tbc:Nightslayer:Horde", tbc)).toBe(false);
    expect(marketOfServer("forever:US:pvp:Horde", tbc)).toBe(false);
  });
});
