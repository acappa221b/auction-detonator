/**
 * The Companion's languages: the same as the addon (enUS, ptBR, deDE, frFR, esES, itIT, ruRU, zhCN).
 * Portuguese and English are written by hand in renderer/src/i18n.ts; the others live in
 * renderer/src/locales/<id>.json, with English as the fallback for a missing text.
 */
export const LANGUAGES = [
  { id: "en", name: "English", locale: "en-US" },
  { id: "pt-BR", name: "Português (Brasil)", locale: "pt-BR" },
  { id: "de", name: "Deutsch", locale: "de-DE" },
  { id: "fr", name: "Français", locale: "fr-FR" },
  { id: "es", name: "Español", locale: "es-ES" },
  { id: "it", name: "Italiano", locale: "it-IT" },
  { id: "ru", name: "Русский", locale: "ru-RU" },
  { id: "zh-CN", name: "简体中文", locale: "zh-CN" },
] as const;

export type LanguageId = (typeof LANGUAGES)[number]["id"];

export function isLanguage(value: unknown): value is LanguageId {
  return LANGUAGES.some((l) => l.id === value);
}

/** The locale for dates and numbers of a language ("de" -> "de-DE"). */
export function localeOf(language: string | undefined): string {
  return LANGUAGES.find((l) => l.id === language)?.locale ?? "en-US";
}

/** The app language for a system locale ("de-AT" -> "de", "pt-PT" -> "pt-BR", "zh-Hans-CN" -> "zh-CN"), English when none fits. */
export function languageOfLocale(locale: string | undefined): LanguageId {
  const base = (locale ?? "").toLowerCase().split(/[-_]/)[0];
  if (base === "pt") return "pt-BR";
  if (base === "zh") return "zh-CN";
  const found = LANGUAGES.find((l) => l.id === base);
  return found ? found.id : "en";
}
