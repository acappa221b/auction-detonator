/**
 * The server at the top of the window: every screen shows only its characters, so another game's
 * character (an old WoW Classic one, or one of the Forever Beta, deleted on 26/10/2026) never shows
 * (src/main/scope.ts). First the game, WoW: Forever, TBC or Classic Era (owner's decisions of 27/10 and
 * 29/10/2026); in TBC and Classic Era, then the realm (or every realm); in WoW: Forever, the kind of realm
 * (PvE, PvP, RP, RP-PvP, Hardcore, or every kind: 05/11/2026; its realms have inner names like
 * "CAMWOWUS2Realm7PvE"). With one game and nothing more to pick, a label shows it.
 */
import { rulesLabel } from "@apedo/shared";
import { useEffect, useState, type JSX } from "react";
import { hasRealms, type ServerInfo, type ServerScope, type Settings } from "../../common/api";
import { LANGUAGES } from "../../common/languages";
import { useApp } from "./context";

/** "Forever", "TBC" or "Classic Era" (the game of the folder); a realm entry: the realm's name. */
export function serverLabel(t: ReturnType<typeof useApp>["t"], s: ServerInfo): string {
  if (s.game === "tbc") return s.realm ?? t("server.tbc");
  if (s.game === "era") return s.realm ?? t("server.era");
  return s.rules ? `${t("server.live")} ${rulesLabel(s.rules)}` : t("server.live");
}

/** The name of a realm entry in the second list: the realm (TBC, Era) or the kind (Forever: "PvE"). */
function subLabel(s: ServerInfo): string {
  return s.rules ? rulesLabel(s.rules) : s.realm ?? "";
}

/** The realms and characters of a server, for a hint or a tooltip. */
export function serverDetail(s: ServerInfo): string {
  const realms = s.realms.length > 0 ? `${s.realms.join(", ")} · ` : "";
  return `${realms}${s.characters.map((c) => c.name).join(", ")}`;
}

/** The servers and the one shown; loads again when new data comes in. */
export function useServers(): [ServerScope | null, (key: string) => Promise<void>] {
  const { dataVersion, bumpData } = useApp();
  const [scope, setScope] = useState<ServerScope | null>(null);
  useEffect(() => {
    void window.apedo.servers().then(setScope);
  }, [dataVersion]);
  const pick = async (key: string): Promise<void> => {
    setScope(await window.apedo.setServer(key));
    bumpData();
  };
  return [scope, pick];
}

/** `onChange`: a new server was picked (the page starts fresh: its character filter was of the old one). */
export function ServerPicker({ onChange }: { onChange?(): void }): JSX.Element | null {
  const { t } = useApp();
  const [scope, pick] = useServers();
  if (!scope || scope.servers.length === 0) return null;
  const current = scope.servers.find((s) => s.key === scope.current);
  // The games (a whole folder each) and, for the folder picked, its realms (TBC, Classic Era) or its
  // kinds of realm (WoW: Forever).
  const games = scope.servers.filter((s) => s.realm === null && s.rules === null);
  const folder = current?.gameFolder ?? games[0]?.gameFolder;
  const game = games.find((s) => s.gameFolder === folder) ?? games[0];
  const realms = scope.servers.filter((s) => (s.realm !== null || s.rules !== null) && s.gameFolder === folder);
  const forever = game?.game === "forever";
  const choose = (key: string): void => void pick(key).then(() => onChange?.());
  const tip = `${t("server.tip")}${current ? `\n${serverDetail(current)}` : ""}`;
  // Two folders of one game (rare): the folder tells them apart.
  const sameGame = (s: ServerInfo): boolean => games.filter((g) => g.game === s.game).length > 1;
  return (
    <span className="server-picker" title={tip}>
      <span className="server-label">{t("server.label")}</span>
      {games.length === 1 ? (
        <span className="server-name">{serverLabel(t, games[0])}</span>
      ) : (
        <select className="select compact" aria-label={t("server.game")} value={game?.key ?? ""}
          onChange={(e) => choose(e.target.value)}>
          {games.map((s) => (
            <option key={s.key} value={s.key}>{sameGame(s) ? `${serverLabel(t, s)} · ${s.gameFolder}` : serverLabel(t, s)}</option>
          ))}
        </select>
      )}
      {game && (hasRealms(game.game) || forever) && realms.length > 1 && (
        <select className="select compact" aria-label={t(forever ? "server.kind" : "server.realm")}
          value={current && (current.realm || current.rules) ? current.key : game.key}
          onChange={(e) => choose(e.target.value)}>
          <option value={game.key}>{t(forever ? "server.allKinds" : "server.allRealms")}</option>
          {realms.map((s) => <option key={s.key} value={s.key}>{subLabel(s)}</option>)}
        </select>
      )}
      {game && (hasRealms(game.game) || forever) && realms.length === 1 && <span className="server-name">{subLabel(realms[0])}</span>}
      {current && <span className="sr">{serverDetail(current)}</span>}
    </span>
  );
}

/** The app's language, at the top of the window (the same setting as in Settings). */
export function LanguagePicker(): JSX.Element | null {
  const { t, settings, update } = useApp();
  if (!settings) return null;
  return (
    <label className="server-picker lang-picker" title={t("settings.language")}>
      <svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="1.8">
        <circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18" />
      </svg>
      <select className="select compact" aria-label={t("settings.language")} value={settings.language}
        onChange={(e) => void update("language", e.target.value as Settings["language"])}>
        {LANGUAGES.map((l) => <option key={l.id} value={l.id} lang={l.locale}>{l.name}</option>)}
      </select>
    </label>
  );
}
