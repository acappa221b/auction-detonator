import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { GOBLIN_ALERTS } from "@apedo/shared";
import { LANGUAGES, languageOfLocale, localeOf } from "../src/common/languages";
import { ENGLISH, osNameOf, setOsName, translate } from "../src/renderer/src/i18n";

const placeholders = (text: string): string[] => (text.match(/\{[a-zA-Z0-9_]+\}/g) ?? []).sort();

describe("the app in the addon's 8 languages", () => {
  for (const lang of ["de", "fr", "es", "it", "ru", "zh-CN"]) {
    it(`${lang}: every text of the window, with the same {placeholders}`, () => {
      const texts = JSON.parse(readFileSync(join(__dirname, "..", "src", "renderer", "src", "locales", `${lang}.json`), "utf8")) as Record<string, string>;
      const missing = Object.keys(ENGLISH).filter((k) => !(k in texts));
      expect(missing, "translate the new texts into this language too").toEqual([]);
      for (const [key, english] of Object.entries(ENGLISH)) {
        expect(placeholders(texts[key]), key).toEqual(placeholders(english));
      }
    });
  }

  it("every Goblin Manager alert has a title (the Alerts history shows it, not the id)", () => {
    const missing = GOBLIN_ALERTS.map((a) => `gm.a.${a.id}`).filter((k) => !(k in ENGLISH));
    expect(missing).toEqual([]);
    expect(translate("pt-BR", "gm.a.daily")).not.toBe("gm.a.daily");
  });

  it("{os} is the PC's system: Windows by default (and when the main process does not say), Linux on Linux", () => {
    expect(osNameOf(undefined)).toBe("Windows");
    expect(osNameOf("win32")).toBe("Windows");
    expect(osNameOf("darwin")).toBe("macOS");
    try {
      setOsName(undefined);
      expect(translate("pt-BR", "al.opt.startup")).toBe("Abrir com o Windows (escondido, perto do relógio)");
      expect(translate("en", "al.opt.windows")).toBe("Show Windows notifications");
      setOsName("linux");
      expect(translate("pt-BR", "al.subtitle")).toContain("aparecem no Linux");
      expect(translate("de", "al.subtitle")).toContain("unter Linux");
      expect(translate("en", "gm.where.windows")).toBe("Linux");
      expect(translate("en", "gm.where.windows", { os: "macOS" })).toBe("macOS");
      // No text shows the raw placeholder, in any language.
      for (const lang of LANGUAGES) {
        for (const key of Object.keys(ENGLISH) as (keyof typeof ENGLISH)[]) {
          const text = translate(lang.id, key);
          expect(text, `${lang.id} ${key}`).not.toContain("{os}");
          expect(text, `${lang.id} ${key}`).not.toContain("Windows");
        }
      }
    } finally {
      setOsName(undefined);
    }
  });

  it("a missing text falls back to English; dates and numbers follow the language", () => {
    expect(translate("de", "nav.dashboard")).not.toBe("");
    expect(LANGUAGES).toHaveLength(8);
    expect(localeOf("zh-CN")).toBe("zh-CN");
    expect(localeOf("nope")).toBe("en-US");
    expect(languageOfLocale("de-AT")).toBe("de");
    expect(languageOfLocale("pt-PT")).toBe("pt-BR");
    expect(languageOfLocale("zh-Hans-CN")).toBe("zh-CN");
    expect(languageOfLocale("ja-JP")).toBe("en");
  });
});
