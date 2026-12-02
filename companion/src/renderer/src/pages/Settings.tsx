import { useEffect, useState, type JSX, type KeyboardEvent } from "react";
import type { BackupStatus, GameFolder, ServerInfo, Settings } from "../../../common/api";
import { useApp } from "../context";
import type { TextKey } from "../i18n";
import { LANGUAGES } from "../../../common/languages";
import { SupportDialog } from "../Support";
import { SyncSection } from "./Sync";

/**
 * Four tabs (owner, 15/11/2026: not everything on one long page):
 * - general: how the app looks, how it starts and closes (the background and start-with-the-computer
 *   options live here only, no longer in Alerts) and the welcome steps;
 * - game: the World of Warcraft folder with its game folders, and the characters;
 * - sync: what the app read, the auction house prices mode, the outboxes, the community cloud;
 * - account: the account, the cloud copy, the local history and the privacy notes.
 */
const TABS = ["general", "game", "sync", "account"] as const;
export type SettingsTab = (typeof TABS)[number];
const TAB_TEXT: Record<SettingsTab, TextKey> = {
  general: "settings.tab.general", game: "settings.tab.game", sync: "sync.title", account: "settings.tab.account",
};

/** A tab to open, and a part of it to scroll to (the pills of the top bar). */
export interface SettingsJump {
  tab: SettingsTab;
  anchor?: string;
}

/** The tab that was open: Settings opens on it again while the app runs. */
let lastTab: SettingsTab = "general";

export function SettingsPage({ jump = null, onJumped }: { jump?: SettingsJump | null; onJumped?: () => void }): JSX.Element {
  const { settings, update, t, license, setLicense } = useApp();
  const [tab, setTabState] = useState<SettingsTab>(jump?.tab ?? lastTab);
  const [wowRoot, setWowRoot] = useState(settings?.wowRoot ?? "");
  const [games, setGames] = useState<GameFolder[] | null>(null);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);
  const [help, setHelp] = useState(false);
  const [backup, setBackup] = useState<BackupStatus | null>(null);
  const [restoring, setRestoring] = useState<"idle" | "busy" | number>("idle");
  const [removing, setRemoving] = useState<string | null>(null);
  const [servers, setServers] = useState<ServerInfo[]>([]);
  const [forgetting, setForgetting] = useState<{ key: string; name: string } | null>(null);

  const setTab = (id: SettingsTab): void => {
    lastTab = id;
    setTabState(id);
  };

  // A pill of the top bar asks for a tab and a part of it (also while Settings is already open).
  useEffect(() => {
    if (!jump) return;
    lastTab = jump.tab;
    setTabState(jump.tab);
    const anchor = jump.anchor;
    if (anchor) window.setTimeout(() => document.getElementById(anchor)?.scrollIntoView({ block: "start" }), 50);
    onJumped?.();
  }, [jump, onJumped]);

  useEffect(() => {
    void window.apedo.backupStatus().then(setBackup);
  }, [restoring]);

  useEffect(() => {
    setWowRoot(settings?.wowRoot ?? "");
    void window.apedo.gameFolders().then(setGames);
  }, [settings?.wowRoot, settings?.hiddenFolders]);

  // Every character the app knows, once (the whole-folder entries), for the Characters card.
  useEffect(() => {
    void window.apedo.servers().then((scope) => setServers(scope.servers));
  }, [settings?.forgottenCharacters, settings?.hiddenFolders, settings?.wowRoot]);

  if (!settings) return <></>;

  const save = async <K extends keyof Settings>(key: K, value: Settings[K]): Promise<void> => {
    try {
      await update(key, value);
      setMessage({ ok: true, text: t("settings.saved") });
    } catch (error) {
      const text = (error as Error).message;
      setMessage({ ok: false, text: /no World of Warcraft install/.test(text) ? t("settings.wow.notfound") : text });
    }
  };

  /** Arrow keys, Home and End move between the tabs (the selected one is the only one in the Tab order). */
  const onTabKey = (e: KeyboardEvent<HTMLDivElement>): void => {
    const at = TABS.indexOf(tab);
    const to = e.key === "ArrowRight" ? (at + 1) % TABS.length
      : e.key === "ArrowLeft" ? (at - 1 + TABS.length) % TABS.length
        : e.key === "Home" ? 0
          : e.key === "End" ? TABS.length - 1 : -1;
    if (to < 0) return;
    e.preventDefault();
    setTab(TABS[to]);
    document.getElementById(`set-tab-${TABS[to]}`)?.focus();
  };

  const themes: Array<Settings["theme"]> = ["dark", "light"];
  const hidden = settings.hiddenFolders;
  const forgotten = settings.forgottenCharacters;
  const characters = servers
    .filter((s) => s.realm === null && s.rules === null)
    .flatMap((s) => s.characters.map((c) => ({ ...c, folder: s.gameFolder })));
  const hasAccount = license?.status !== "dev" && license?.status !== "local";

  return (
    <>
      <h1 className="page-title">{t("settings.title")}</h1>
      <p className="page-subtitle">
        {message && <span className={message.ok ? "notice" : "error-text"} role="status">{message.text}</span>}
      </p>

      <div className="gm-tabs" role="tablist" aria-label={t("settings.title")} onKeyDown={onTabKey}>
        {TABS.map((id) => (
          <button key={id} id={`set-tab-${id}`} role="tab" aria-selected={tab === id} aria-controls={`set-panel-${id}`}
            tabIndex={tab === id ? 0 : -1} className={tab === id ? "on" : ""} onClick={() => setTab(id)}>
            {t(TAB_TEXT[id])}
          </button>
        ))}
      </div>

      {/* General: how the app looks, how it starts and closes, and the welcome steps. */}
      <div id="set-panel-general" role="tabpanel" aria-labelledby="set-tab-general" hidden={tab !== "general"}>
        <div className="card">
          <h2>{t("settings.appearance")}</h2>
          <div className="field">
            <label id="theme-label">{t("settings.theme")}</label>
            <div className="segmented" role="group" aria-labelledby="theme-label">
              {themes.map((theme) => (
                <button key={theme} aria-pressed={settings.theme === theme} onClick={() => void save("theme", theme)}>
                  {t(`settings.theme.${theme}` as TextKey)}
                </button>
              ))}
            </div>
          </div>
          <div className="field">
            <label htmlFor="language">{t("settings.language")}</label>
            <select id="language" className="select" style={{ maxWidth: 240 }} value={settings.language}
              onChange={(e) => void save("language", e.target.value as Settings["language"])}>
              {LANGUAGES.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}
            </select>
          </div>
        </div>

        <div className="card section" id="startup">
          <h2>{t("settings.startup")}</h2>
          <div className="field">
            <label className="toggle">
              <input type="checkbox" checked={settings.runInBackground} onChange={(e) => void save("runInBackground", e.target.checked)} />
              {t("al.opt.background")}
            </label>
            <label className="toggle">
              <input type="checkbox" checked={settings.startWithWindows} disabled={!settings.runInBackground}
                onChange={(e) => void save("startWithWindows", e.target.checked)} />
              {t("al.opt.startup")}
            </label>
            <span className="hint">{t("settings.startup.hint")}</span>
          </div>
        </div>

        <div className="card section">
          <h2>{t("settings.onboarding")}</h2>
          <div className="row wrap">
            <button className="button" onClick={() => void update("onboardingDone", false)}>{t("settings.onboarding.button")}</button>
            <span className="hint">{t("settings.onboarding.hint")}</span>
          </div>
        </div>
      </div>

      {/* Game: where the game is, and the characters. */}
      <div id="set-panel-game" role="tabpanel" aria-labelledby="set-tab-game" hidden={tab !== "game"}>
        <div className="card">
          <h2 id="wow-title">{t("settings.wow")}</h2>
          <div className="field">
            <div className="row">
              <input id="wowRoot" className="input" aria-labelledby="wow-title" value={wowRoot} onChange={(e) => setWowRoot(e.target.value)}
                onBlur={() => wowRoot !== settings.wowRoot && void save("wowRoot", wowRoot.trim())} />
              <button className="button" onClick={async () => {
                const folder = await window.apedo.chooseFolder();
                if (folder) await save("wowRoot", folder);
              }}>{t("settings.wow.choose")}</button>
            </div>
            <span className="hint">{t("settings.wow.hint")}</span>
            {games !== null && games.length > 0 && (
              <table className="table" aria-label={t("settings.wow.games")}>
                <thead>
                  <tr><th>{t("col.folder")}</th><th>{t("col.flavor")}</th><th>{t("col.addon")}</th><th className="num">{t("col.files")}</th><th><span className="sr">{t("settings.wow.remove")}</span></th></tr>
                </thead>
                <tbody>
                  {games.map((g) => (
                    <tr key={g.folder}>
                      <td className="mono">{g.folder}</td>
                      <td className={g.game === "forever" || g.game === "tbc" || g.game === "era" ? "status-ok" : undefined}>
                        {g.game === "forever"
                          ? t("settings.wow.forever", { version: g.version ?? "?" })
                          : g.game === "tbc" ? t("settings.wow.tbc", { version: g.version ?? "?" })
                          : g.game === "era" ? t("settings.wow.era", { version: g.version ?? "?" })
                          : g.game === "other" ? t("settings.wow.other") : t("settings.wow.unknown")}
                      </td>
                      <td>{g.addonInstalled ? t("yes") : t("no")}</td>
                      <td className="num">{g.files}</td>
                      <td className="actions">
                        <button className="button" aria-label={t("settings.wow.remove.label", { folder: g.folder })}
                          onClick={() => setRemoving(g.folder)}>{t("settings.wow.remove")}</button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
            {games !== null && !games.some((g) => g.game !== "other" && g.files > 0) && (
              <span className="hint">{t("settings.wow.nofiles")}</span>
            )}
            {hidden.length > 0 && (
              <div className="row wrap">
                <span className="hint">{t("settings.wow.hidden")}</span>
                {hidden.map((folder) => (
                  <button key={folder} className="button" aria-label={t("settings.wow.restore.label", { folder })}
                    onClick={() => void save("hiddenFolders", hidden.filter((f) => f !== folder))}>
                    <span className="mono">{folder}</span> · {t("settings.wow.restore")}
                  </button>
                ))}
              </div>
            )}
          </div>
        </div>

        <div className="card section">
          <h2>{t("settings.chars.title")}</h2>
          <p className="hint">{t("settings.chars.hint")}</p>
          {characters.length > 0 ? (
            <table className="table" aria-label={t("settings.chars.title")}>
              <thead>
                <tr><th>{t("settings.chars.name")}</th><th>{t("settings.chars.realm")}</th><th>{t("col.folder")}</th><th><span className="sr">{t("settings.chars.remove")}</span></th></tr>
              </thead>
              <tbody>
                {characters.map((c) => (
                  <tr key={c.key}>
                    <td>{c.name}</td>
                    <td>{c.realm ?? "-"}</td>
                    <td className="mono">{c.folder}</td>
                    <td className="actions">
                      <button className="button" aria-label={t("settings.chars.remove.label", { name: c.name })}
                        onClick={() => setForgetting({ key: c.key, name: c.name })}>{t("settings.chars.remove")}</button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          ) : <p className="hint">{t("settings.chars.none")}</p>}
          {Object.keys(forgotten).length > 0 && (
            <div className="row wrap">
              <span className="hint">{t("settings.chars.removed")}</span>
              {Object.entries(forgotten).sort((a, b) => a[1].name.localeCompare(b[1].name)).map(([key, entry]) => (
                <button key={key} className="button" aria-label={t("settings.chars.restore.label", { name: entry.name })}
                  onClick={() => {
                    const next = { ...forgotten };
                    delete next[key];
                    void save("forgottenCharacters", next);
                  }}>
                  {entry.name} · {t("settings.wow.restore")}
                </button>
              ))}
            </div>
          )}
        </div>
      </div>

      {/* Sync: what the app read, the prices mode, the outboxes and the community cloud. */}
      <div id="set-panel-sync" role="tabpanel" aria-labelledby="set-tab-sync" hidden={tab !== "sync"}>
        <SyncSection />
        <div className="card section">
          <h2>{t("settings.always")}</h2>
          <ul className="plain-list">
            <li>{t("settings.dataaddon")}</li>
            {license?.cloud && <li>{t("settings.prices")}</li>}
            <li>{t("settings.community")}</li>
          </ul>
          <p className="hint">{t("settings.always.hint")}</p>
        </div>
      </div>

      {/* Account and data. 100% local: no account and no cloud copy. */}
      <div id="set-panel-account" role="tabpanel" aria-labelledby="set-tab-account" hidden={tab !== "account"}>
        {license?.status !== "local" && (
          <div className="card">
            <h2>{t("settings.account")}</h2>
            {/* Only the signed-in e-mail (or the dev build). */}
            {license && (license.email || license.status === "dev") && (
              <p>{license.email ? <b>{license.email}</b> : t("settings.account.status.dev")}</p>
            )}
            {license?.fromCache && <p className="hint">{t("settings.account.cached")}</p>}
            {help && <SupportDialog onClose={() => setHelp(false)} />}
            {hasAccount && (
              <div className="row wrap">
                <button className="button" onClick={() => void window.apedo.signOut().then(setLicense)}>{t("settings.account.signout")}</button>
                <button className="button" onClick={() => setHelp(true)}>{t("support.open")}</button>
              </div>
            )}
          </div>
        )}

        {license?.status !== "local" && <div className="card section">
          <h2>{t("backup.title")}</h2>
          <div className="field">
            <label className="toggle">
              <input type="checkbox" checked={settings.cloudBackup} disabled={!license?.cloud}
                onChange={(e) => void save("cloudBackup", e.target.checked)} />
              {t("backup.toggle")}
            </label>
            <span className="hint">{t("backup.hint")}</span>
          </div>
          {backup?.available && backup.files.length > 0 ? (
            <ul className="plain-list">
              {backup.files.map((f) => (
                <li key={`${f.gameFolder}|${f.account}`}>
                  {f.gameFolder} · {f.account} · {t("backup.saved", { date: new Date(f.savedAt).toLocaleString(settings.language) })}
                </li>
              ))}
            </ul>
          ) : (
            <p className="hint">{!license?.cloud ? t("backup.nocloud") : backup?.available ? t("backup.none") : t("backup.unavailable")}</p>
          )}
          <div className="row wrap">
            <button className="button" disabled={restoring === "busy" || !backup?.available || backup.files.length === 0}
              onClick={() => {
                setRestoring("busy");
                void window.apedo.restoreBackup().then(setRestoring);
              }}>{t("backup.restore")}</button>
            {typeof restoring === "number" && <span className="notice" role="status">{t("backup.restored", { count: restoring })}</span>}
          </div>
        </div>}

        <div className={license?.status !== "local" ? "card section" : "card"}>
          <h2>{t("settings.history")}</h2>
          <div className="field">
            <label htmlFor="retention">{t("settings.retention")}</label>
            <input id="retention" className="input" style={{ maxWidth: 140 }} type="number" min={0} max={36500}
              defaultValue={settings.retentionDays}
              onBlur={(e) => {
                const value = Number(e.target.value);
                if (Number.isInteger(value) && value !== settings.retentionDays) void save("retentionDays", value);
              }} />
            <span className="hint">{t("settings.retention.hint")}</span>
          </div>
        </div>

        <div className="card section privacy">
          <h2>{t("privacy.title")}</h2>
          <ul>
            <li><b>{t("privacy.reads.title")}</b> {t("privacy.reads")}</li>
            <li><b>{t("privacy.local.title")}</b> {t("privacy.local")}</li>
            <li><b>{t("privacy.cloud.title")}</b> {t("privacy.cloud")}</li>
            <li><b>{t("privacy.logs.title")}</b> {t("privacy.logs")}</li>
            <li><b>{t("privacy.delete.title")}</b> {t("privacy.delete")}</li>
          </ul>
        </div>
      </div>

      {forgetting && (
        <div className="overlay" role="presentation" onMouseDown={() => setForgetting(null)}>
          <div className="dialog" role="alertdialog" aria-modal="true" aria-labelledby="forget-title" aria-describedby="forget-text"
            onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => { if (e.key === "Escape") setForgetting(null); }}>
            <h2 id="forget-title">{t("settings.chars.remove.title", { name: forgetting.name })}</h2>
            <p id="forget-text">{t("settings.chars.remove.text")}</p>
            <div className="row" style={{ justifyContent: "flex-end", marginTop: 14 }}>
              <button className="button" autoFocus onClick={() => setForgetting(null)}>{t("tx.close")}</button>
              <button className="button danger" onClick={() => {
                const { key, name } = forgetting;
                setForgetting(null);
                void save("forgottenCharacters", { ...forgotten, [key]: { at: Date.now(), name } });
              }}>{t("settings.chars.remove")}</button>
            </div>
          </div>
        </div>
      )}

      {removing && (
        <div className="overlay" role="presentation" onMouseDown={() => setRemoving(null)}>
          <div className="dialog" role="alertdialog" aria-modal="true" aria-labelledby="remove-title" aria-describedby="remove-text"
            onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => { if (e.key === "Escape") setRemoving(null); }}>
            <h2 id="remove-title">{t("settings.wow.remove.title", { folder: removing })}</h2>
            <p id="remove-text">{t("settings.wow.remove.text")}</p>
            <div className="row" style={{ justifyContent: "flex-end", marginTop: 14 }}>
              <button className="button" autoFocus onClick={() => setRemoving(null)}>{t("tx.close")}</button>
              <button className="button danger" onClick={() => {
                const folder = removing;
                setRemoving(null);
                void save("hiddenFolders", [...hidden, folder]);
              }}>{t("settings.wow.remove")}</button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
