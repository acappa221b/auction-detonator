/**
 * The Windows notification of each new Goblin Manager alert (the 7 with `legacy` use the texts of
 * alerts.ts). Portuguese and English here; the other languages read notify.goblin.<id>.title and
 * .body from their translation (renderer/src/locales), else English. The window has its own texts.
 */
import type { GoblinAlertId } from "@apedo/shared";
import type { Language } from "../../common/api";
import { gold } from "../alerts";
import { mainText } from "../texts";

type NewAlert = Exclude<GoblinAlertId, "sold" | "expired" | "mailExpiring" | "undercut" | "below" | "above" | "change">;
type Vars = Record<string, string | number>;
type Text = (v: Vars, g: number | null) => [string, string];

const str = (value: string | number | undefined): string => (value === undefined ? "?" : String(value));

const TEXT: Partial<Record<Language, Record<NewAlert, Text>>> = {
  "pt-BR": {
    mailGold: (v, g) => ["Ouro no correio", `${str(v.character)}: ${gold(g ?? 0)} esperando.`],
    ending: (v) => [`Acabando: ${str(v.item)}`, `O leilão de ${str(v.character)} acaba em ${str(v.minutes)} min.`],
    cooldown: (v) => [`Pronto: ${str(v.name)}`, `${str(v.character)} pode usar de novo.`],
    daily: (v) => ["Ontem", `${str(v.sold)} vendas (${gold(v.soldGold)}), ${str(v.undercut)} superados, ${str(v.expired)} expirados.`],
    goal: (_v, g) => ["Meta da semana batida", `Você fez ${gold(g ?? 0)} nesta semana.`],
    dealList: (v) => [`Da sua lista: ${str(v.item)}`, `Agora ${gold(v.price)}.`],
    dealNpc: (v, g) => [`Comprar e vender ao NPC: ${str(v.item)}`, `Lucro de ${gold(g ?? 0)} cada.`],
    dealDe: (v, g) => [`Comprar e desencantar: ${str(v.item)}`, `Lucro de ${gold(g ?? 0)} cada.`],
    dealFlip: (v) => [`Barato: ${str(v.item)}`, `Agora ${gold(v.price)}; o normal é ${gold(v.normal)}.`],
    vendorToAh: (v) => [`Do NPC para o leilão: ${str(v.item)}`, `O NPC cobra ${gold(v.vendorBuy)}; no leilão sai a ${gold(v.price)}.`],
    undercutLive: (v) => [`Superado agora: ${str(v.item)}`, `${str(v.character)} anunciou por ${gold(v.mine)}; agora tem por ${gold(v.price)}.`],
    sellNow: (v) => [`Hora de vender: ${str(v.item)}`, `Agora ${gold(v.price)}; o normal é ${gold(v.normal)}.`],
    lowSupply: (v) => [`Pouco à venda: ${str(v.item)}`, `Só ${str(v.quantity)} no leilão; você tem ${str(v.count)}.`],
    bestDay: (v) => [`Amanhã é o dia: ${str(v.item)}`, `Costuma sair a ${gold(v.price)} nesse dia.`],
    notSelling: (v) => [`Não vende: ${str(v.item)}`, `Expirou ${str(v.times)} vezes; tente ${gold(v.normal)}.`],
    idleGold: (v, g) => [`Ouro parado: ${str(v.item)}`, `${str(v.count)} parados há ${str(v.days)} dias (${gold(g ?? 0)}).`],
    cheapMats: (v, g) => [`Materiais baratos: ${str(v.name)}`, `Lucro de ${gold(g ?? 0)} por craft.`],
    recipeProfit: (v, g) => [`Dá lucro: ${str(v.name)}`, `Agora ${gold(g ?? 0)} por craft.`],
  },
  en: {
    mailGold: (v, g) => ["Gold in the mail", `${str(v.character)}: ${gold(g ?? 0)} waiting.`],
    ending: (v) => [`Ending: ${str(v.item)}`, `${str(v.character)}'s auction ends in ${str(v.minutes)} min.`],
    cooldown: (v) => [`Ready: ${str(v.name)}`, `${str(v.character)} can use it again.`],
    daily: (v) => ["Yesterday", `${str(v.sold)} sales (${gold(v.soldGold)}), ${str(v.undercut)} undercut, ${str(v.expired)} expired.`],
    goal: (_v, g) => ["Weekly goal reached", `You made ${gold(g ?? 0)} this week.`],
    dealList: (v) => [`From your list: ${str(v.item)}`, `Now ${gold(v.price)}.`],
    dealNpc: (v, g) => [`Buy and sell to a vendor: ${str(v.item)}`, `Profit of ${gold(g ?? 0)} each.`],
    dealDe: (v, g) => [`Buy and disenchant: ${str(v.item)}`, `Profit of ${gold(g ?? 0)} each.`],
    dealFlip: (v) => [`Cheap: ${str(v.item)}`, `Now ${gold(v.price)}; it usually is ${gold(v.normal)}.`],
    vendorToAh: (v) => [`Vendor to auction house: ${str(v.item)}`, `A vendor asks ${gold(v.vendorBuy)}; it sells for ${gold(v.price)}.`],
    undercutLive: (v) => [`Undercut now: ${str(v.item)}`, `${str(v.character)} listed it at ${gold(v.mine)}; now it is ${gold(v.price)}.`],
    sellNow: (v) => [`Time to sell: ${str(v.item)}`, `Now ${gold(v.price)}; it usually is ${gold(v.normal)}.`],
    lowSupply: (v) => [`Few on sale: ${str(v.item)}`, `Only ${str(v.quantity)} on the auction house; you have ${str(v.count)}.`],
    bestDay: (v) => [`Tomorrow is the day: ${str(v.item)}`, `It usually sells for ${gold(v.price)} that day.`],
    notSelling: (v) => [`Not selling: ${str(v.item)}`, `It expired ${str(v.times)} times; try ${gold(v.normal)}.`],
    idleGold: (v, g) => [`Idle gold: ${str(v.item)}`, `${str(v.count)} idle for ${str(v.days)} days (${gold(g ?? 0)}).`],
    cheapMats: (v, g) => [`Cheap materials: ${str(v.name)}`, `Profit of ${gold(g ?? 0)} per craft.`],
    recipeProfit: (v, g) => [`Profitable now: ${str(v.name)}`, `${gold(g ?? 0)} per craft now.`],
  },
};

const MONEY = ["price", "normal", "mine", "vendorBuy", "soldGold", "gold"];

/** The notification of a new Goblin alert in the user's language (English when a text is missing). */
export function goblinNotification(language: Language, alert: GoblinAlertId, vars: Vars, g: number | null): [string, string] | null {
  const english = (TEXT.en as Record<string, Text>)[alert];
  if (!english) return null; // a legacy alert: alerts.ts says it
  const own = (TEXT[language] as Record<string, Text> | undefined)?.[alert];
  if (own) return own(vars, g);
  const money: Vars = { ...vars, ...(g !== null ? { gold: g } : {}) };
  for (const k of MONEY) if (k in money) money[k] = gold(money[k]);
  const title = mainText(language, `notify.goblin.${alert}.title`, money);
  const body = mainText(language, `notify.goblin.${alert}.body`, money);
  return title && body ? [title, body] : english(vars, g);
}
