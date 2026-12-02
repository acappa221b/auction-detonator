import { describe, expect, it } from "vitest";
import { GOBLIN_ALERTS, GOBLIN_DEFAULTS, readGoblinSettings, type GoblinAlertId } from "../src/goblin";

const byId = (id: GoblinAlertId) => GOBLIN_ALERTS.find((a) => a.id === id)!;

describe("goblin catalog", () => {
  it("has 25 alerts: 12 quality of life and 13 money, with unique ids", () => {
    expect(GOBLIN_ALERTS).toHaveLength(25);
    expect(new Set(GOBLIN_ALERTS.map((a) => a.id)).size).toBe(25);
    expect(GOBLIN_ALERTS.filter((a) => a.side === "qol")).toHaveLength(12);
    expect(GOBLIN_ALERTS.filter((a) => a.side === "money")).toHaveLength(13);
  });

  it("free alerts read only the player's data; money alerts use the community", () => {
    for (const a of GOBLIN_ALERTS) {
      if (a.side === "qol") expect(a.data, a.id).toBe("user");
      else expect(a.data, a.id).not.toBe("user");
    }
  });

  it("keeps the design's order, groups, data sources and filters", () => {
    expect(GOBLIN_ALERTS.map((a) => a.id)).toEqual([
      "sold", "mailGold", "expired", "ending", "mailExpiring", "cooldown", "daily", "goal",
      "undercut", "below", "above", "change",
      "dealList", "dealNpc", "dealDe", "dealFlip", "vendorToAh",
      "undercutLive", "sellNow", "lowSupply", "bestDay", "notSelling", "idleGold",
      "cheapMats", "recipeProfit",
    ]);
    expect(byId("dealList")).toMatchObject({ group: "buy", data: "cloudUser", filters: ["lists", "discount", "perHour"] });
    expect(byId("dealFlip")).toMatchObject({ group: "buy", data: "cloud", filters: ["discount", "minProfit", "budget"] });
    expect(byId("bestDay")).toMatchObject({ group: "sell", data: "cloudHistory", filters: [] });
    expect(byId("recipeProfit")).toMatchObject({ group: "craft", data: "cloudUser", filters: ["minProfit"] });
  });

  it("maps the 7 existing alerts to their legacy kind and leaves the other 18 null", () => {
    const legacy: Partial<Record<GoblinAlertId, string>> = {
      sold: "sold", expired: "expired", mailExpiring: "mail_expiring", undercut: "undercut",
      below: "price_below", above: "price_above", change: "price_change",
    };
    for (const a of GOBLIN_ALERTS) expect(a.legacy, a.id).toBe(legacy[a.id] ?? null);
    expect(GOBLIN_ALERTS.filter((a) => a.legacy === null)).toHaveLength(18);
  });

  it("says how many days of history each alert needs", () => {
    const two: GoblinAlertId[] = ["change", "dealFlip", "sellNow", "lowSupply", "cheapMats", "notSelling"];
    for (const a of GOBLIN_ALERTS) {
      const expected = two.includes(a.id) ? 2 : a.id === "bestDay" ? 21 : a.id === "idleGold" ? 7 : 0;
      expect(a.historyDays, a.id).toBe(expected);
    }
  });
});

describe("goblin settings", () => {
  it("has the defaults", () => {
    expect(GOBLIN_DEFAULTS).toMatchObject({
      minProfit: 10_000, budget: 1_000_000, discount: 0.2, perHour: 6, phone: true, idleDays: 7, weeklyGoal: 10_000_000,
    });
    for (const a of GOBLIN_ALERTS) expect(GOBLIN_DEFAULTS.on[a.id], a.id).toBe(a.defaultOn);
    expect(Object.keys(GOBLIN_DEFAULTS.on)).toHaveLength(25);
  });

  it("matches the design's default on/off", () => {
    const off = GOBLIN_ALERTS.filter((a) => !a.defaultOn).map((a) => a.id);
    expect(off).toEqual(["ending", "goal", "dealDe", "vendorToAh", "bestDay", "idleGold"]);
  });

  it("reads a partial value: clamps perHour, keeps known switches, ignores unknown ones", () => {
    const s = readGoblinSettings({ perHour: 999, on: { dealNpc: false, nope: true } });
    expect(s.perHour).toBe(60);
    expect(s.on.dealNpc).toBe(false);
    expect(s.on).not.toHaveProperty("nope");
    expect(s.on.sold).toBe(true);
    expect({ ...s, perHour: 6, on: GOBLIN_DEFAULTS.on }).toEqual({ ...GOBLIN_DEFAULTS, on: GOBLIN_DEFAULTS.on });
  });

  it("returns the defaults for junk", () => {
    for (const junk of ["lixo", null, undefined, 5, [], true]) expect(readGoblinSettings(junk)).toEqual(GOBLIN_DEFAULTS);
  });

  it("does not share the defaults object with the caller", () => {
    const s = readGoblinSettings("lixo");
    s.on.sold = false;
    expect(GOBLIN_DEFAULTS.on.sold).toBe(true);
  });

  it("clamps perHour to 1..60 and falls back for non-numbers", () => {
    expect(readGoblinSettings({ perHour: 0 }).perHour).toBe(1);
    expect(readGoblinSettings({ perHour: -5 }).perHour).toBe(1);
    expect(readGoblinSettings({ perHour: 12 }).perHour).toBe(12);
    expect(readGoblinSettings({ perHour: 2.6 }).perHour).toBe(3);
    expect(readGoblinSettings({ perHour: "9" }).perHour).toBe(6);
    expect(readGoblinSettings({ perHour: NaN }).perHour).toBe(6);
  });

  it("keeps only boolean switches", () => {
    const s = readGoblinSettings({ on: { sold: "no", ending: true, goal: 1 }, phone: "yes" });
    expect(s.on.sold).toBe(true);
    expect(s.on.ending).toBe(true);
    expect(s.on.goal).toBe(false);
    expect(s.phone).toBe(true);
    expect(readGoblinSettings({ phone: false }).phone).toBe(false);
    expect(readGoblinSettings({ on: "x" }).on).toEqual(GOBLIN_DEFAULTS.on);
  });

  it("needs finite non-negative integers for the money and day fields", () => {
    expect(readGoblinSettings({ minProfit: 50_000, budget: 0, idleDays: 30, weeklyGoal: 1 })).toMatchObject({
      minProfit: 50_000, budget: 0, idleDays: 30, weeklyGoal: 1,
    });
    const bad = readGoblinSettings({ minProfit: -1, budget: 1.5, idleDays: Infinity, weeklyGoal: "5" });
    expect(bad).toMatchObject({ minProfit: 10_000, budget: 1_000_000, idleDays: 7, weeklyGoal: 10_000_000 });
  });

  it("takes discount only between 0 and 1", () => {
    expect(readGoblinSettings({ discount: 0.35 }).discount).toBe(0.35);
    expect(readGoblinSettings({ discount: 0 }).discount).toBe(0);
    expect(readGoblinSettings({ discount: 1 }).discount).toBe(1);
    expect(readGoblinSettings({ discount: 1.5 }).discount).toBe(0.2);
    expect(readGoblinSettings({ discount: -0.1 }).discount).toBe(0.2);
    expect(readGoblinSettings({ discount: NaN }).discount).toBe(0.2);
  });
});
