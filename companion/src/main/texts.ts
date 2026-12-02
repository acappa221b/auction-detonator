/**
 * The main process's own words in the languages translated from English (renderer/src/locales):
 * Windows notifications and the tray menu. Portuguese and English stay in alerts.ts and index.ts.
 */
import type { Language } from "../common/api";
import de from "../renderer/src/locales/de.json";
import es from "../renderer/src/locales/es.json";
import fr from "../renderer/src/locales/fr.json";
import it from "../renderer/src/locales/it.json";
import ru from "../renderer/src/locales/ru.json";
import zh from "../renderer/src/locales/zh-CN.json";

const TRANSLATED: Partial<Record<Language, Record<string, string>>> = { de, fr, es, it, ru, "zh-CN": zh };

/** A text of a translated language with its {values}, or null (Portuguese, English, a missing text). */
export function mainText(language: Language, key: string, vars: Record<string, string | number> = {}): string | null {
  const text = TRANSLATED[language]?.[key];
  if (typeof text !== "string") return null;
  return Object.entries(vars).reduce((out, [k, v]) => out.replaceAll(`{${k}}`, String(v)), text);
}
