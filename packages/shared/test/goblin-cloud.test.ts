import { describe, expect, it } from "vitest";
import { GOBLIN_DEFAULTS, type TodayRow } from "../src/goblin";
import {
  buildGoblinCloudFile,
  goblinCloudContent,
  goblinCloudPath,
  GOBLIN_CLOUD_MAX_LOG,
  newGoblinAlerts,
  readGoblinCloudFile,
  type GoblinCloudAlert,
  type GoblinCloudInput,
} from "../src/goblin-cloud";

const row: TodayRow = { action: "buy", itemId: 14047, count: 20, gold: 12_000, reason: "dealFlip", vars: { item: "Runecloth", price: 900, normal: 1400 }, source: "cloud" };

function input(over: Partial<GoblinCloudInput> = {}): GoblinCloudInput {
  return {
    generatedAt: 1_000_000,
    market: "forever:US:pvp:Horde",
    fresh: 900,
    today: [row],
    summary: {
      yesterday: { sold: 3, soldGold: 50_000, undercut: 1, expired: 0 },
      events: [{ at: 800, kind: "sold", itemId: 14047, character: "Grizzlik", gold: 27_550, quantity: 20, stacks: 1, vars: { item: "Runecloth" } }],
      weekGold: 400_000,
      weeklyGoal: 10_000_000,
    },
    mail: { copper: 1_835_000, characters: 1 },
    idle: { copper: 500_000, items: 4 },
    settings: GOBLIN_DEFAULTS,
    ready: { dealFlip: { ready: true, daysLeft: 0 }, bestDay: { ready: false, daysLeft: 5 }, change: { ready: false, daysLeft: 3 } },
    log: [
      { id: 7, at: 950, kind: "dealFlip", itemId: 14047, vars: { item: "Runecloth", price: 900, normal: 1400, gold: 12_000 }, delivery: "shown" },
      { id: 6, at: 940, kind: "sold", itemId: 14047, vars: {}, delivery: "shown" }, // an id of the catalog: kept
      { id: 5, at: 930, kind: "price_below", itemId: 1, vars: {}, delivery: "shown" }, // a rule's kind: left out
      { id: 4, at: 920, kind: "goal", itemId: null, vars: { gold: 10_000_000 }, delivery: "limited" }, // never delivered: left out
    ],
    ...over,
  };
}

describe("Goblin Manager for the phone (goblin-cloud)", () => {
  it("lives next to the whole history", () => {
    expect(goblinCloudPath("U1")).toBe("private/U1/history/goblin.json.gz");
  });

  it("builds a file the phone reads back the same", () => {
    const file = buildGoblinCloudFile(input());
    expect(file.waiting).toEqual({ bestDay: 5 }); // "change" is an old alert: always awake
    expect(file.log.map((a) => a.id)).toEqual([7, 6]);
    expect(file.log[0].gold).toBe(12_000);
    const back = readGoblinCloudFile(JSON.parse(JSON.stringify(file)));
    expect(back).toEqual(file);
  });

  it("leaves the time out of the content (the same data is not sent twice)", () => {
    const a = buildGoblinCloudFile(input());
    const b = buildGoblinCloudFile(input({ generatedAt: 9_999_999 }));
    expect(goblinCloudContent(a)).toBe(goblinCloudContent(b));
    expect(goblinCloudContent(a)).not.toBe(goblinCloudContent(buildGoblinCloudFile(input({ today: [] }))));
  });

  it("refuses a broken or unknown file and cleans a hostile one", () => {
    expect(readGoblinCloudFile(null)).toBeNull();
    expect(readGoblinCloudFile({ v: 2 })).toBeNull();
    const file = readGoblinCloudFile({
      v: 1,
      generatedAt: "soon",
      today: [row, { ...row, action: "steal" }, { ...row, reason: "nope" }, { ...row, itemId: "x" }, { ...row, vars: { item: { deep: 1 }, n: Infinity, ok: 3 } }],
      summary: { yesterday: { sold: "many" }, events: [{ at: 1, kind: "boom" }, { at: 2, kind: "mail", vars: { days: 2 } }] },
      mail: { copper: 5 },
      idle: { copper: 10, items: 2 },
      settings: { on: { dealFlip: false }, perHour: 999 },
      waiting: { bestDay: 4, nope: 3, dealDe: -1 },
      log: Array.from({ length: GOBLIN_CLOUD_MAX_LOG + 50 }, (_, i) => ({ id: i, at: i, kind: "dealNpc", itemId: 2, vars: {}, delivery: "x" })),
    });
    expect(file).not.toBeNull();
    expect(file!.generatedAt).toBe(0);
    expect(file!.today).toHaveLength(2);
    expect(file!.today[1].vars).toEqual({ ok: 3 });
    expect(file!.summary.yesterday.sold).toBe(0);
    expect(file!.summary.events).toHaveLength(1);
    expect(file!.mail).toBeNull();
    expect(file!.idle).toEqual({ copper: 10, items: 2 });
    expect(file!.settings.on.dealFlip).toBe(false);
    expect(file!.settings.perHour).toBe(60);
    expect(file!.waiting).toEqual({ bestDay: 4 });
    expect(file!.log).toHaveLength(GOBLIN_CLOUD_MAX_LOG);
    expect(file!.log[0].at).toBeGreaterThan(file!.log[1].at); // newest first
    expect(file!.log[0].delivery).toBe("shown");
  });

  it("finds the new alerts: the first look only learns where the log is", () => {
    const a = (id: number, at: number): GoblinCloudAlert => ({ id, at, kind: "dealNpc", itemId: 1, vars: {}, gold: 10, delivery: "shown" });
    const log = [a(3, 300), a(2, 200), a(1, 100)];
    const first = newGoblinAlerts(log, null);
    expect(first.added).toEqual([]);
    expect(first.seen).toEqual({ at: 300, id: 3 });
    const later = newGoblinAlerts([a(5, 300), a(4, 300), ...log], first.seen);
    expect(later.added.map((x) => x.id)).toEqual([4, 5]); // oldest first; same second: by id
    expect(later.seen).toEqual({ at: 300, id: 5 });
    expect(newGoblinAlerts(log, later.seen)).toEqual({ added: [], seen: later.seen });
    expect(newGoblinAlerts([], null)).toEqual({ added: [], seen: null });
  });
});
