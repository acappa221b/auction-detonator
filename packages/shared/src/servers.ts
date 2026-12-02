/**
 * The server of a character, with a name a player knows (owner's request, 05/11/2026).
 *
 * WoW: Forever gives its realms inner names ("CAMWOWUS2Realm7PvE"): the end of the name says the
 * rules (PvP, PvE, RP, RP-PvP, Hardcore). Forever has one auction house per region, rules and
 * faction, so a Forever server here is its rules: "Forever PvE". TBC Anniversary and Classic Era
 * have real realms: the game and the realm ("TBC · Dreamscythe").
 *
 * Pure code: the phone (and later the Companion) uses it.
 */

export type ServerGame = "forever" | "tbc" | "era";
export type ForeverRules = "pvp" | "pve" | "rp" | "rppvp" | "hardcore";

export interface CharacterServer {
  /** "forever:pve", "tbc:Dreamscythe", "era:Doomhowl". */
  id: string;
  game: ServerGame;
  /** Forever only: the rules of the realm. */
  rules: ForeverRules | null;
  /** TBC and Classic Era only: the realm. */
  realm: string | null;
}

/** Every server: no filter. */
export const ALL_SERVERS = "*";

// The end of a Forever realm name. RP-PvP first: "RPPvP" also ends in "PvP".
const RULES_SUFFIX: Array<[RegExp, ForeverRules]> = [
  [/(rp[-_ ]?pvp|pvp[-_ ]?rp)$/i, "rppvp"],
  [/(hardcore|hc)$/i, "hardcore"],
  [/pvp$/i, "pvp"],
  [/(pve|normal)$/i, "pve"],
  [/rp$/i, "rp"],
];

/** The rules of a Forever realm: from the end of its name, else from the addon's ruleset. */
export function foreverRules(realm: string | null | undefined, ruleset: string | null | undefined): ForeverRules {
  const name = (realm ?? "").trim();
  if (name) {
    for (const [pattern, rules] of RULES_SUFFIX) {
      if (pattern.test(name)) return rules;
    }
  }
  switch ((ruleset ?? "").toLowerCase()) {
    case "pvp":
      return "pvp";
    case "rp":
      return "rp";
    case "hardcore":
      return "hardcore";
    default:
      return "pve";
  }
}

/** The game of a WoW folder ("_forever_", "_anniversary_", "_classic_era_"), or null. */
export function gameOfFolder(folder: string | null | undefined): ServerGame | null {
  if (!folder) return null;
  if (/anniversary/i.test(folder)) return "tbc";
  if (/classic_era/i.test(folder)) return "era";
  if (/forever/i.test(folder)) return "forever";
  return null;
}

/** The game of an addon market key: "US:tbc:Dreamscythe:Horde" is TBC; "US:pvp:Horde" is Forever. */
export function gameOfMarket(market: string | null | undefined): ServerGame | null {
  if (!market) return null;
  const parts = market.split(":");
  if (parts.length === 4 && (parts[1] === "tbc" || parts[1] === "era")) return parts[1];
  return parts.length === 3 ? "forever" : null;
}

export function characterServer(c: {
  realm: string | null | undefined;
  ruleset: string | null | undefined;
  market?: string | null;
  gameFolder?: string | null;
}): CharacterServer {
  const game = gameOfFolder(c.gameFolder) ?? gameOfMarket(c.market) ?? "forever";
  if (game === "forever") {
    const rules = foreverRules(c.realm, c.ruleset);
    return { id: `forever:${rules}`, game, rules, realm: null };
  }
  const realm = c.realm?.trim() || "?";
  return { id: `${game}:${realm}`, game, rules: null, realm };
}

const RULES_LABEL: Record<ForeverRules, string> = {
  pvp: "PvP",
  pve: "PvE",
  rp: "RP",
  rppvp: "RP-PvP",
  hardcore: "Hardcore",
};

/** "PvE", "RP-PvP" (names of the game: the same in every language). */
export function rulesLabel(rules: string): string {
  return RULES_LABEL[rules as ForeverRules] ?? rules;
}

const GAME_LABEL: Record<ServerGame, string> = { forever: "Forever", tbc: "TBC", era: "Classic Era" };

/** "Forever PvE", "TBC · Dreamscythe" (names of the game: the same in every language). */
export function serverLabel(id: string): string {
  const at = id.indexOf(":");
  const game = (at < 0 ? id : id.slice(0, at)) as ServerGame;
  const rest = at < 0 ? "" : id.slice(at + 1);
  if (game === "forever") return `Forever ${RULES_LABEL[rest as ForeverRules] ?? rest}`.trim();
  const name = GAME_LABEL[game] ?? game;
  return rest ? `${name} · ${rest}` : name;
}

/** The order of the servers in a list: Forever first (PvE, PvP, RP, RP-PvP, Hardcore), then TBC, then Classic Era. */
export function compareServers(a: string, b: string): number {
  const rank = (id: string): number => {
    const [game, rest] = [id.slice(0, id.indexOf(":")), id.slice(id.indexOf(":") + 1)];
    const g = game === "forever" ? 0 : game === "tbc" ? 10 : 20;
    const r = game === "forever" ? ["pve", "pvp", "rp", "rppvp", "hardcore"].indexOf(rest) : 0;
    return g + Math.max(0, r);
  };
  return rank(a) - rank(b) || a.localeCompare(b);
}

/** The ruleset part of a Forever market key for these rules (RP-PvP shares the PvP market in the addon). */
export function foreverMarketRuleset(rules: ForeverRules): string {
  return rules === "pve" ? "normal" : rules === "rppvp" ? "pvp" : rules;
}

/**
 * The server of a community market id, for the admin panel's counts: "forever:US:pvp:Horde" ->
 * { id: "forever:US:pvp", label: "Forever PvP · US", faction: "Horde" }; "tbc:US:tbc:Dreamscythe:Horde" ->
 * "TBC · Dreamscythe · US". RP-PvP characters use the PvP market (the addon), so they count there.
 */
export function communityServer(marketId: string): { id: string; label: string; faction: string } | null {
  const parts = marketId.split(":");
  const game = parts[0];
  if (game === "forever" && parts.length === 4) {
    const rules = parts[2] === "normal" ? "pve" : parts[2];
    return { id: parts.slice(0, 3).join(":"), label: `Forever ${rulesLabel(rules)} · ${parts[1]}`, faction: parts[3] };
  }
  if ((game === "tbc" || game === "era") && parts.length === 5) {
    return { id: parts.slice(0, 4).join(":"), label: `${GAME_LABEL[game]} · ${parts[3]} · ${parts[1]}`, faction: parts[4] };
  }
  return null;
}

const plain = (s: string): string => s.replace(/[\s'-]/g, "").toLowerCase();

/**
 * Is this community market id ("forever:US:pvp:Horde", "tbc:US:tbc:Dreamscythe:Horde") of the server?
 * `rulesets`: for a Forever server, the market rulesets its characters use (their own markets).
 */
export function marketOfServer(marketId: string, server: CharacterServer, rulesets?: Set<string>): boolean {
  const parts = marketId.split(":");
  if (server.game === "forever") {
    if (parts[0] !== "forever" || parts.length !== 4) return false;
    const allowed = rulesets && rulesets.size > 0 ? rulesets : new Set([foreverMarketRuleset(server.rules ?? "pve")]);
    return allowed.has(parts[2]);
  }
  return parts.length === 5 && parts[0] === server.game && plain(parts[3]) === plain(server.realm ?? "");
}
