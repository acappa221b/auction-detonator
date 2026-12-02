import { describe, expect, it } from "vitest";
import { evaluateAlerts, inQuietHours, validateRule, type AlertFacts, type AlertMemory, type AlertRule, type AlertSettings } from "../src/alerts";

const NOW = 1_760_000_000;
const SETTINGS: AlertSettings = { quietStart: null, quietEnd: null, maxPerHour: 20 };

function rule(over: Partial<AlertRule>): AlertRule {
  return { id: 1, kind: "price_below", itemId: 2589, itemName: "Linen Cloth", threshold: 100, percent: null, days: null, cooldownMinutes: 60, enabled: true, ...over };
}

function facts(over: Partial<AlertFacts> = {}): AlertFacts {
  return {
    prices: new Map([[2589, { price: 90, t: NOW - 60, typical: 120, name: "Linen Cloth" }]]),
    mail: [],
    undercut: [],
    mailboxes: [],
    ...over,
  };
}

const memory = (): AlertMemory => ({ last: new Map(), shownTimes: [] });

describe("alert rules", () => {
  it("price below and above a target", () => {
    expect(evaluateAlerts([rule({})], facts(), memory(), SETTINGS, NOW, 12)).toEqual([
      expect.objectContaining({ kind: "price_below", itemId: 2589, delivery: "shown", vars: { item: "Linen Cloth", price: 90, target: 100 } }),
    ]);
    expect(evaluateAlerts([rule({ threshold: 80 })], facts(), memory(), SETTINGS, NOW, 12)).toEqual([]);
    expect(evaluateAlerts([rule({ kind: "price_above", threshold: 80 })], facts(), memory(), SETTINGS, NOW, 12)).toHaveLength(1);
  });

  it("price change against the typical price, up or down", () => {
    const fired = evaluateAlerts([rule({ kind: "price_change", percent: 20, threshold: null })], facts(), memory(), SETTINGS, NOW, 12);
    expect(fired[0].vars).toMatchObject({ change: -25, typical: 120 });
    expect(evaluateAlerts([rule({ kind: "price_change", percent: 30, threshold: null })], facts(), memory(), SETTINGS, NOW, 12)).toEqual([]);
  });

  it("sold and expired mail, for one item or every item", () => {
    const mail: AlertFacts["mail"] = [
      { id: "m1", kind: "sold", itemId: null, itemName: "Linen Cloth", character: "Ann", quantity: 20, total: 1900, t: NOW },
      { id: "m2", kind: "expired", itemId: 4306, itemName: "Silk Cloth", character: "Ann", quantity: 5, total: null, t: NOW },
    ];
    expect(evaluateAlerts([rule({ kind: "sold", threshold: null })], facts({ mail }), memory(), SETTINGS, NOW, 12)).toHaveLength(1);
    expect(evaluateAlerts([rule({ kind: "sold", itemId: null, itemName: null })], facts({ mail }), memory(), SETTINGS, NOW, 12)).toHaveLength(1);
    expect(evaluateAlerts([rule({ kind: "expired", itemId: null, itemName: null })], facts({ mail }), memory(), SETTINGS, NOW, 12)[0].key).toBe("mail:m2");
  });

  it("undercut auctions and mail about to expire", () => {
    const f = facts({
      undercut: [{ key: "A|1", itemId: 2589, itemName: "Linen Cloth", character: "Ann", mine: 100, cheaper: 90 }],
      mailboxes: [{ character: "Ann", soonest: NOW + 2 * 86_400, letters: 3 }, { character: "Bee", soonest: NOW + 9 * 86_400, letters: 1 }],
    });
    expect(evaluateAlerts([rule({ kind: "undercut", itemId: null })], f, memory(), SETTINGS, NOW, 12)).toHaveLength(1);
    const mailbox = evaluateAlerts([rule({ kind: "mail_expiring", itemId: null, days: 3 })], f, memory(), SETTINGS, NOW, 12);
    expect(mailbox.map((a) => a.vars.character)).toEqual(["Ann"]);
  });

  it("disabled rules never fire", () => {
    expect(evaluateAlerts([rule({ enabled: false })], facts(), memory(), SETTINGS, NOW, 12)).toEqual([]);
  });
});

describe("never too many alerts", () => {
  it("the same thing fires once in the cooldown, and again after it", () => {
    const m = memory();
    const r = [rule({ kind: "undercut", itemId: null, cooldownMinutes: 30 })];
    const f = facts({ undercut: [{ key: "A|1", itemId: 2589, itemName: "Linen Cloth", character: "Ann", mine: 100, cheaper: 90 }] });
    expect(evaluateAlerts(r, f, m, SETTINGS, NOW, 12)).toHaveLength(1);
    expect(evaluateAlerts(r, f, m, SETTINGS, NOW + 600, 12)).toHaveLength(0);
    expect(evaluateAlerts(r, f, m, SETTINGS, NOW + 1801, 12)).toHaveLength(1);
  });

  it("at most maxPerHour are shown; the rest are kept as limited", () => {
    const m = memory();
    const mail = Array.from({ length: 5 }, (_, i) => ({ id: `m${i}`, kind: "sold" as const, itemId: 1, itemName: "X", character: "Ann", quantity: 1, total: 1, t: NOW }));
    const fired = evaluateAlerts([rule({ kind: "sold", itemId: null })], facts({ mail }), m, { ...SETTINGS, maxPerHour: 3 }, NOW, 12);
    expect(fired.map((a) => a.delivery)).toEqual(["shown", "shown", "shown", "limited", "limited"]);
    // An hour later there is room again.
    const later = evaluateAlerts([rule({ kind: "sold", itemId: null })], facts({ mail: [{ ...mail[0], id: "new" }] }), m, { ...SETTINGS, maxPerHour: 3 }, NOW + 3601, 12);
    expect(later[0].delivery).toBe("shown");
  });

  it("quiet hours keep alerts silent (also across midnight)", () => {
    const quiet = { ...SETTINGS, quietStart: 22, quietEnd: 7 };
    expect(inQuietHours(quiet, 23)).toBe(true);
    expect(inQuietHours(quiet, 3)).toBe(true);
    expect(inQuietHours(quiet, 7)).toBe(false);
    expect(inQuietHours({ ...SETTINGS, quietStart: 13, quietEnd: 15 }, 14)).toBe(true);
    expect(evaluateAlerts([rule({})], facts(), memory(), quiet, NOW, 23)[0].delivery).toBe("silenced");
  });
});

describe("rule checks", () => {
  it("refuses incomplete rules", () => {
    const base = { kind: "price_below" as const, itemId: 1, itemName: "X", threshold: 10, percent: null, days: null, cooldownMinutes: 60, enabled: true };
    expect(validateRule(base)).toBeNull();
    expect(validateRule({ ...base, itemId: null })).toBe("item");
    expect(validateRule({ ...base, threshold: 0 })).toBe("threshold");
    expect(validateRule({ ...base, kind: "price_change", percent: null })).toBe("percent");
    expect(validateRule({ ...base, kind: "mail_expiring", itemId: null, days: 99 })).toBe("days");
    expect(validateRule({ ...base, cooldownMinutes: 0 })).toBe("cooldown");
    expect(validateRule({ ...base, kind: "sold", itemId: null, threshold: null })).toBeNull();
  });
});

describe("price alerts and scans", () => {
  it("the same scan never fires twice; a newer scan does, after the cooldown", () => {
    const m = memory();
    const r = [rule({ cooldownMinutes: 5 })];
    expect(evaluateAlerts(r, facts(), m, SETTINGS, NOW, 12)).toHaveLength(1);
    expect(evaluateAlerts(r, facts(), m, SETTINGS, NOW + 3600, 12)).toHaveLength(0);
    const newer = facts({ prices: new Map([[2589, { price: 85, t: NOW + 3500, typical: 120, name: "Linen Cloth" }]]) });
    expect(evaluateAlerts(r, newer, m, SETTINGS, NOW + 3600, 12)).toHaveLength(1);
  });
});
