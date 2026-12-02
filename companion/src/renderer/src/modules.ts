/** The screens of the Companion, in menu order. `phase`: when the screen gets its real content. */
import type { TextKey } from "./i18n";

export type ModuleId =
  | "dashboard"
  | "goblin"
  | "transactions"
  | "reports"
  | "professions"
  | "search"
  | "lists"
  | "inventory"
  | "auctions"
  | "disenchant"
  | "alerts"
  | "updates"
  | "settings"
  | "admin"
  | "diagnostics";

export interface ModuleDef {
  id: ModuleId;
  label: TextKey;
  group: "economy" | "market" | "app";
  /** The phase that builds it; 1 = ready now. */
  phase: number;
  /** Text of the empty state until then. */
  description?: TextKey;
  /** Only the team sees it (ADMIN_EMAILS, or a development build). */
  admin?: boolean;
}

/** The phase the app has reached: screens of later phases show what they will do. */
export const CURRENT_PHASE = 6;

export const MODULES: ModuleDef[] = [
  { id: "dashboard", label: "nav.dashboard", group: "economy", phase: 1 },
  { id: "goblin", label: "nav.goblin", group: "economy", phase: 1 },
  { id: "transactions", label: "nav.transactions", group: "economy", phase: 3, description: "phase.transactions" },
  { id: "reports", label: "nav.reports", group: "economy", phase: 3, description: "phase.reports" },
  { id: "professions", label: "nav.professions", group: "economy", phase: 3 },
  { id: "inventory", label: "nav.inventory", group: "economy", phase: 4, description: "phase.inventory" },
  { id: "disenchant", label: "nav.disenchant", group: "economy", phase: 4, description: "phase.disenchant" },
  { id: "search", label: "nav.search", group: "market", phase: 5, description: "phase.search" },
  { id: "lists", label: "nav.lists", group: "market", phase: 1 },
  { id: "auctions", label: "nav.auctions", group: "market", phase: 5, description: "phase.auctions" },
  { id: "alerts", label: "nav.alerts", group: "market", phase: 6, description: "phase.alerts" },
  { id: "updates", label: "nav.updates", group: "app", phase: 1 },
  { id: "settings", label: "nav.settings", group: "app", phase: 1 },
  { id: "admin", label: "nav.admin", group: "app", phase: 1, admin: true },
  { id: "diagnostics", label: "nav.diagnostics", group: "app", phase: 1, admin: true },
];

/**
 * The screens this person may open: Diagnostics only for the team; the Goblin Manager only with
 * the cloud open for the account (license.cloud). Without it the menu does not even show it.
 */
export function visibleModules(admin: boolean, goblin: boolean): ModuleDef[] {
  return MODULES.filter((m) => (!m.admin || admin) && (m.id !== "goblin" || goblin));
}
