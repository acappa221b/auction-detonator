import { useState, type JSX } from "react";
import type { AddonGame, AddonUpdateStatus } from "../../../common/api";
import { useApp } from "../context";
import { ago } from "../i18n";
import { TorpedoMark } from "../Logo";

/**
 * Updates, like the CurseForge app: the Auction Detonator addon (into every WoW: Forever, TBC and Classic Era
 * folder) and
 * the Companion itself. One button each, and "Update all". An addon update ends with the /reload
 * window (App.tsx); the app's own update restarts it.
 */
type GameRow = AddonUpdateStatus["installed"][number];

/** The game's name, as the picker at the top says it. */
function gameName(t: ReturnType<typeof useApp>["t"], game: AddonGame): string {
  return game === "tbc" ? t("server.tbc") : game === "era" ? t("server.era") : t("server.live");
}

/** What the folder holds: a development copy, no addon, an older copy, or the newest. */
function rowState(t: ReturnType<typeof useApp>["t"], row: GameRow, latest: string | null): string {
  const base = row.dev ? t("addon.dev")
    : row.version === null ? t("up.game.missing")
      : latest && row.version !== latest ? t("up.game.old", { version: row.version })
        : t("up.game.current", { version: row.version });
  return row.hidden ? `${base} · ${t("up.game.hidden")}` : base;
}

export function Updates({ onReloadThen }: { onReloadThen(next: () => void): void }): JSX.Element {
  const { t, settings, update, updateStatus, addonStatus, setAddonStatus, updatesWaiting } = useApp();
  const [checking, setChecking] = useState(false);
  const [busy, setBusy] = useState(false);
  const language = settings?.language ?? "pt-BR";

  const addonWaiting = Boolean(addonStatus?.latest && addonStatus.targets.length > 0);
  const appReady = updateStatus?.state === "ready";
  const appDownloading = updateStatus?.state === "downloading";
  const addonBusy = busy || Boolean(addonStatus?.busy);

  const checkNow = async (): Promise<void> => {
    setChecking(true);
    try {
      const [addon] = await Promise.all([window.apedo.addonUpdateCheck(), window.apedo.updateCheck()]);
      setAddonStatus(addon);
    } finally {
      setChecking(false);
    }
  };

  /** The addon first (every folder, or only `paths`); the /reload window shows by itself (onAddonInstalled). */
  const updateAddon = async (paths?: string[]): Promise<string[]> => {
    setBusy(true);
    try {
      return await window.apedo.addonUpdateInstall(paths);
    } finally {
      setBusy(false);
      setAddonStatus(await window.apedo.addonUpdateStatus());
    }
  };

  const updateApp = (): void => void window.apedo.updateInstall();

  const updateAll = async (): Promise<void> => {
    const done = addonWaiting ? await updateAddon() : [];
    if (!appReady) return;
    // The app restarts after the /reload window is closed (or at once when no addon was installed).
    if (done.length > 0) onReloadThen(updateApp);
    else updateApp();
  };

  const appState = (): string => {
    if (!updateStatus) return "";
    switch (updateStatus.state) {
      case "ready": return t("up.app.ready", { version: updateStatus.version ?? "?" });
      case "downloading": return t("update.downloading", { version: updateStatus.version ?? "?", percent: updateStatus.percent });
      case "checking": return t("update.checking");
      case "none": return t("up.uptodate");
      case "error": return t("update.error");
      case "disabled": return t("update.disabled");
      default: return t("update.idle");
    }
  };

  return (
    <>
      <div className="row wrap" style={{ justifyContent: "space-between", alignItems: "flex-start" }}>
        <div>
          <h1 className="page-title">{t("up.title")}</h1>
          <p className="page-subtitle">{updatesWaiting > 0 ? t("up.waiting", { count: updatesWaiting }) : t("up.none")}</p>
        </div>
        <div className="row wrap">
          <button className="button" disabled={checking} onClick={() => void checkNow()}>{checking ? t("up.checking") : t("up.check")}</button>
          <button className="button primary" disabled={updatesWaiting === 0 || addonBusy || (!addonWaiting && !appReady)}
            onClick={() => void updateAll()}>{t("up.all")}</button>
        </div>
      </div>

      <div className="update-list">
        <section className="card update-card" aria-labelledby="up-addon">
          <span className="update-mark logo" aria-hidden="true"><TorpedoMark size={26} /></span>
          <div>
            <h2 id="up-addon">{t("up.addon")}</h2>
            <div className="versions">
              <span>{t("up.latest")}: <b>{addonStatus?.latest ?? "—"}</b></span>
              {addonStatus?.checkedAt && <span>{t("up.checked", { ago: ago(language, addonStatus.checkedAt) })}</span>}
              <span className={addonWaiting ? "update-new" : undefined}>
                {addonWaiting ? t("up.addon.new", { version: addonStatus?.latest ?? "?" }) : addonStatus?.latest ? t("up.uptodate") : ""}
              </span>
            </div>
          </div>
          <div className="update-action">
            <button className="button primary" disabled={!addonWaiting || addonBusy} onClick={() => void updateAddon()}>
              {addonBusy ? t("up.busy") : t("up.addon.button")}
            </button>
          </div>
          <div className="update-folders">
            <h3 className="update-games-title">{t("up.games")}</h3>
            {(addonStatus?.installed ?? []).length === 0 ? <p className="hint">{t("addon.none")}</p> : (
              <table className="table update-games" aria-label={t("up.games")}>
                <thead>
                  <tr><th>{t("server.game")}</th><th>{t("col.folder")}</th><th>{t("col.addon")}</th><th><span className="sr">{t("col.action")}</span></th></tr>
                </thead>
                <tbody>
                  {(addonStatus?.installed ?? []).map((row) => {
                    const latest = addonStatus?.latest ?? null;
                    const needs = Boolean(latest) && !row.dev && (row.version === null || row.version !== latest);
                    return (
                      <tr key={row.path}>
                        <td>{gameName(t, row.game)}</td>
                        <td className="mono path">{row.path}</td>
                        <td className={!needs && !row.dev && row.version ? "status-ok" : undefined}>{rowState(t, row, latest)}</td>
                        <td className="actions">
                          {needs && (
                            <button className="button" disabled={addonBusy}
                              aria-label={t("up.game.button.label", { game: gameName(t, row.game), folder: row.path })}
                              onClick={() => void updateAddon([row.path])}>
                              {row.version === null ? t("up.game.install") : t("up.game.update")}
                            </button>
                          )}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            )}
            <p className="hint">{t("up.games.hint")}</p>
            {addonStatus?.error && <p className="error-text" role="status">{t("addon.error")}</p>}
          </div>
        </section>

        <section className="card update-card" aria-labelledby="up-app">
          <span className="update-mark" aria-hidden="true">C</span>
          <div>
            <h2 id="up-app">{t("up.app")}</h2>
            <div className="versions">
              <span>{t("up.current")}: <b>{updateStatus?.current ?? "—"}</b></span>
              {updateStatus?.checkedAt && <span>{t("up.checked", { ago: ago(language, updateStatus.checkedAt) })}</span>}
              <span className={appReady || appDownloading ? "update-new" : undefined}>{appState()}</span>
            </div>
          </div>
          <div className="update-action">
            <button className="button primary" disabled={!appReady} onClick={updateApp}>{t("up.app.button")}</button>
          </div>
          <p className="hint update-folders">{t("up.app.hint")}</p>
        </section>
      </div>

      {settings && (
        <div className="card section">
          <div className="field" style={{ marginBottom: 0 }}>
            <label className="toggle">
              <input type="checkbox" checked={settings.addonAutoUpdate} onChange={(e) => void update("addonAutoUpdate", e.target.checked)} />
              {t("addon.auto")}
            </label>
            <span className="hint">{t("addon.auto.hint")}</span>
          </div>
        </div>
      )}
    </>
  );
}
