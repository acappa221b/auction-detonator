import { GOBLIN_ALERTS, type GoblinSummaryEvent, type TodayRow } from "@apedo/shared";
import { describe, expect, it } from "vitest";
import type { Language } from "../src/common/api";
import { LANGUAGES, localeOf } from "../src/common/languages";
import { goblinNotification } from "../src/main/goblin/texts";
import { eventText, goldText, plural, todayReason } from "../src/renderer/src/goblinTexts";
import { translate, type TextKey } from "../src/renderer/src/i18n";

const VARS = {
  item: "Arcanite Bar", character: "Thalindra", name: "Transmute: Arcanite", price: 360_000, normal: 380_000, mine: 385_000,
  quantity: 3, count: 5, times: 3, days: 2, minutes: 12, vendorBuy: 20_000, sold: 6, soldGold: 255_115, undercut: 1, expired: 2,
};
const NEW = GOBLIN_ALERTS.filter((a) => a.legacy === null).map((a) => a.id);
const languages = LANGUAGES.map((l) => l.id as Language);

describe("Goblin Manager notifications", () => {
  for (const language of languages) {
    it(`${language}: every new alert has its own words, with every value filled in`, () => {
      for (const alert of NEW) {
        const text = goblinNotification(language, alert, VARS, 12_345);
        expect(text, alert).not.toBeNull();
        const [title, body] = text!;
        expect(`${title} ${body}`, alert).not.toMatch(/[{}]|notify\.|undefined|\?/);
        if (language !== "en") expect(text, `${language} ${alert} is not English`).not.toEqual(goblinNotification("en", alert, VARS, 12_345));
      }
    });
  }
});

const ROWS: TodayRow[] = [
  { action: "repost", itemId: 13465, reason: "undercutLive", count: 20, gold: 79_840, vars: { item: "Mountain Silversage", character: "Thalindra", mine: 4_255, price: 3_992, count: 20 }, source: "cloud" },
  { action: "post", itemId: 13446, reason: "lowSupply", count: 6, gold: 9_000, vars: { item: "Major Healing Potion", quantity: 3, count: 6, normal: 6_200, normalQuantity: 40, character: "Borrin", where: "bank" }, source: "cloud" },
  { action: "post", itemId: 14047, reason: "sellNow", count: 20, gold: 12_000, vars: { item: "Runecloth", price: 2_100, normal: 1_450, count: 20, character: "Borrin", where: "bags" }, source: "cloud" },
  { action: "buy", itemId: 13468, reason: "dealFlip", count: 1, gold: 120_000, vars: { item: "Black Lotus", price: 520_000, normal: 640_000, soldPerDay: 6.5 }, source: "cloud" },
  { action: "buy", itemId: 3858, reason: "dealNpc", count: 1, gold: 50, vars: { item: "Mithril Ore", price: 150 }, source: "cloud" },
  { action: "buy", itemId: 14256, reason: "dealDe", count: 1, gold: 3_000, vars: { item: "Felcloth", price: 18_000 }, source: "cloud" },
  { action: "craft", itemId: 12360, reason: "recipeProfit", count: 1, gold: 459_030, vars: { item: "Arcanite Bar", name: "Transmute: Arcanite", character: "Seraphine", profit: 459_030, count: 1 }, source: "cloud" },
  { action: "craft", itemId: 12360, reason: "cheapMats", count: 2, gold: 18_000, vars: { item: "Arcanite Bar", name: "Transmute: Arcanite", character: "Seraphine", profit: 9_000, count: 2 }, source: "cloud" },
];

const event = (e: Partial<GoblinSummaryEvent>): GoblinSummaryEvent =>
  ({ at: 1_792_775_290, kind: "sold", itemId: 2771, character: "Thalindra", gold: null, quantity: null, stacks: null, vars: {}, ...e });
const EVENTS: GoblinSummaryEvent[] = [
  event({ kind: "sold", quantity: 80, stacks: 4, gold: 112_000 }),
  event({ kind: "sold", quantity: 25, stacks: 2, gold: 5_000 }),
  event({ kind: "sold", quantity: 5, stacks: 1, gold: 15_500 }),
  event({ kind: "sold" }),
  event({ kind: "expired", quantity: 20, stacks: 1 }),
  event({ kind: "expired", quantity: 40, stacks: 2 }),
  event({ kind: "undercut", vars: { mine: 380_000, price: 360_000 } }),
  event({ kind: "undercut" }),
  event({ kind: "mail", itemId: null, vars: { days: 2 } }),
  event({ kind: "mail", itemId: null, vars: { days: 1 } }),
  event({ kind: "mail", itemId: null }),
];

describe("the Goblin Manager screen's sentences", () => {
  for (const language of languages) {
    it(`${language}: Today's reasons and the Summary's events read whole`, () => {
      const t = (key: string, vars?: Record<string, string | number>): string => translate(language, key as TextKey, vars);
      const locale = localeOf(language);
      for (const row of ROWS) expect(todayReason(row, t, locale), row.reason).not.toMatch(/[{}]|gm\.|undefined|NaN/);
      for (const e of EVENTS) expect(eventText(e, t, locale), e.kind).not.toMatch(/[{}]|gm\.|undefined|NaN/);
    });
  }

  it("says the numbers the design shows", () => {
    const t = (key: string, vars?: Record<string, string | number>): string => translate("pt-BR", key as TextKey, vars);
    expect(eventText(EVENTS[0], t, "pt-BR")).toBe("4 pilhas de 20 vendidas");
    expect(eventText(EVENTS[4], t, "pt-BR")).toBe("voltou pelo correio (20)");
    expect(eventText(event({ kind: "undercut", vars: { mine: 380_000, price: 360_000 } }), t, "pt-BR")).toBe("alguém pôs a 36g; o seu está a 38g");
    expect(eventText(EVENTS[8], t, "pt-BR")).toBe("carta com ouro vence em 2 dias");
    expect(todayReason(ROWS[2], t, "pt-BR")).toBe("Agora 21s; o normal é 14s 50c. Estão na bolsa de Borrin.");
    expect(goldText(375_000, "en-US")).toBe("37g 50s");
    expect(goldText(150, "en-US")).toBe("1s 50c");
    expect(goldText(12_345_600, "en-US")).toBe("1,234g 56s");
  });

  for (const language of languages) {
    it(`${language}: one of a thing is never written as many ("1 itens", "somando as 1 ações")`, () => {
      const t = (key: string, vars?: Record<string, string | number>): string => translate(language, key as TextKey, vars);
      const locale = localeOf(language);
      for (const key of ["gm.today.kpi.gain.hint", "gm.today.kpi.mail.hint", "gm.today.kpi.idle.hint"]) {
        expect(plural(t, key, 1, locale), key).toMatch(/1/);
        expect(plural(t, key, 1, locale), key).not.toMatch(/[{}]|gm\./);
      }
      expect(eventText(event({ kind: "sold", quantity: 1, stacks: 1 }), t, locale)).not.toMatch(/[{}]|gm\./);
    });
  }

  it("says 1 the way each language says it", () => {
    const pt = (key: string, vars?: Record<string, string | number>): string => translate("pt-BR", key as TextKey, vars);
    expect(plural(pt, "gm.today.kpi.idle.hint", 1, "pt-BR")).toBe("1 item com preço do último scan");
    expect(plural(pt, "gm.today.kpi.idle.hint", 1_200, "pt-BR")).toBe("1.200 itens com preço do último scan");
    expect(eventText(event({ kind: "sold", quantity: 1, stacks: 1 }), pt, "pt-BR")).toBe("1 vendido");
    expect(eventText(event({ kind: "sold", quantity: 5, stacks: 1 }), pt, "pt-BR")).toBe("5 vendidos");
  });
});
