import { useEffect, useState, type JSX } from "react";
import type { DataModeView } from "../../../common/api";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";

const MODE_TEXT: Record<DataModeView["mode"], TextKey> = { shared: "mode.shared", local: "mode.local", unset: "mode.unset" };
const ANSWER_TEXT: Record<DataModeView["mode"], TextKey> = {
  shared: "mode.answer.shared", local: "mode.answer.local", unset: "mode.answer.unset",
};

/** Shared or 100% local: chosen in the addon (asked at the first scan), read from its files. */
function DataModeCard({ view }: { view: DataModeView }): JSX.Element {
  const { t } = useApp();
  const mixed = view.mode === "local" && view.accounts.some((a) => a.mode !== "local");
  return (
    <div className="card section" id="datamode">
      <h2>{t("mode.title")}</h2>
      <span className={`pill ${view.mode === "shared" ? "ok" : "off"}`}>
        <span className="dot" />
        {t(ANSWER_TEXT[view.mode === "unset" ? "local" : view.mode])}
      </span>
      <p>{t(MODE_TEXT[view.mode])}</p>
      {mixed && <p className="hint">{t("mode.mixed")}</p>}
      <p className="hint">{t("mode.how")}</p>
      {view.accounts.length > 0 && (
        <table className="table">
          <thead>
            <tr><th>{t("col.account")}</th><th>{t("col.flavor")}</th><th>{t("mode.col.answer")}</th></tr>
          </thead>
          <tbody>
            {view.accounts.map((a) => (
              <tr key={`${a.account}|${a.gameFolder}`}>
                <td>{a.account}</td>
                <td>{a.gameFolder}</td>
                <td>{t(ANSWER_TEXT[a.mode])}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}

/** Inside Settings: what the app read, what waits in the outboxes, and the community cloud. */
export function SyncSection(): JSX.Element {
  const { settings, t, sync, setSync, license } = useApp();
  const [working, setWorking] = useState(false);
  const [mode, setMode] = useState<DataModeView | null>(null);
  // Read again after every sync (a new file may bring a new answer) and every license change.
  useEffect(() => {
    let alive = true;
    void window.apedo.dataMode().then((view) => {
      if (alive) setMode(view);
    });
    return () => {
      alive = false;
    };
  }, [sync?.lastSyncAt, license?.status]);
  const [google, setGoogle] = useState<"idle" | "wait" | "failed">("idle");
  const language = settings?.language ?? "pt-BR";

  const syncNow = async (): Promise<void> => {
    setWorking(true);
    try {
      setSync(await window.apedo.syncNow());
    } finally {
      setWorking(false);
    }
  };

  const signInWithGoogle = async (): Promise<void> => {
    setGoogle("wait");
    try {
      setSync(await window.apedo.cloudGoogleSignIn());
      setGoogle("idle");
    } catch {
      setGoogle("failed");
    }
  };

  if (!sync) return <></>;
  const last = sync.last;
  const queue = sync.cloud.queue;

  return (
    <>
      <div className="row section" style={{ justifyContent: "space-between", alignItems: "flex-start" }} id="sync">
        <div>
          <h2 className="section-title">{t("sync.title")}</h2>
          <p className="hint">{t("sync.subtitle")}</p>
        </div>
        <button className="button primary" disabled={working} onClick={() => void syncNow()}>
          {working ? t("sync.working") : t("sync.now")}
        </button>
      </div>

      {mode && <DataModeCard view={mode} />}

      <div className="grid section">
        <div className="card">
          <h2>{t("sync.watch")}</h2>
          <span className={`pill ${sync.watching ? "ok" : "off"}`}>
            <span className="dot" />
            {sync.watching ? t("sync.watch.on", { count: sync.files }) : t("sync.watch.off")}
          </span>
        </div>
        <div className="card">
          <h2>{t("sync.last")}</h2>
          {!last || !sync.lastSyncAt ? (
            <div className="hint">{t("sync.last.never")}</div>
          ) : (
            <>
              <div className="value" style={{ fontSize: 15 }}>{ago(language, sync.lastSyncAt)}</div>
              {last.status === "error" ? (
                <div className="error-text" role="status">{t("sync.last.error")}</div>
              ) : (
                <div className="hint">
                  {t("sync.last.ok", { added: last.added, updated: last.updated, prices: last.prices, scans: last.scans, ms: last.tookMs })}
                </div>
              )}
            </>
          )}
        </div>
        <div className="card">
          <h2>{t("sync.totals")}</h2>
          <div className="hint">{t("sync.totals.text", { ...sync.totals })}</div>
        </div>
      </div>

      <div className="card section">
        <h2>{t("sync.outboxes")}</h2>
        <p className="hint">{t("sync.outboxes.hint")}</p>
        {sync.outboxes.length === 0 ? (
          <p className="hint">{t("sync.outboxes.none")}</p>
        ) : (
          <table className="table">
            <thead>
              <tr>
                <th>{t("col.account")}</th><th>{t("col.flavor")}</th><th className="num">{t("col.seq")}</th>
                <th className="num">{t("col.pending")}</th><th className="num">{t("col.lost")}</th><th>{t("col.share")}</th>
              </tr>
            </thead>
            <tbody>
              {sync.outboxes.map((o) => (
                <tr key={o.id}>
                  <td>{o.account}</td>
                  <td>{o.gameFolder}</td>
                  <td className="num">{o.seq}</td>
                  <td className="num">{o.pending}</td>
                  <td className={`num${o.lost > 0 ? " error-text" : ""}`}>{o.lost}</td>
                  <td>{o.share ? t("yes") : t("no")}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      {/* 100% local: nothing of the cloud, not even the sign-in. */}
      {license?.status !== "local" && <div className="card section">
        <h2>{t("sync.cloud")}</h2>
        {!sync.cloud.configured ? (
          <p className="hint">{t("sync.cloud.unconfigured")}</p>
        ) : (
          <>
            <p>
              {sync.cloud.provider === "google"
                ? t("sync.cloud.google.as", { email: sync.cloud.email ?? sync.cloud.name ?? "?" })
                : sync.cloud.signedIn ? t("sync.cloud.signedin") : t("sync.cloud.signedout")}
            </p>
            {sync.cloud.googleAvailable && sync.cloud.provider !== "google" && (
              <div className="section">
                <button className="button primary" disabled={google === "wait"} onClick={() => void signInWithGoogle()}>
                  {google === "wait" ? t("sync.cloud.google.wait") : t("sync.cloud.google")}
                </button>
                <p className="hint">{t("sync.cloud.google.hint")}</p>
                {google === "failed" && <p className="error-text" role="status">{t("sync.cloud.google.failed")}</p>}
              </div>
            )}
            <p className="hint">{t("sync.cloud.queue", { pending: queue.pending, sent: queue.sent, rejected: queue.rejected })}</p>
            {/* Only with the cloud open the community comes in. */}
            {license?.cloud && <p className="hint">{t("sync.cloud.markets", { count: sync.cloud.communityMarkets })}</p>}
            {queue.lastError && <p className="error-text">{t("sync.cloud.error", { error: queue.lastError })}</p>}
            {sync.cloud.signedIn && (
              <button className="button" onClick={() => void window.apedo.cloudSignOut().then(setSync)}>
                {t("sync.cloud.signout")}
              </button>
            )}
          </>
        )}
      </div>}
    </>
  );
}
