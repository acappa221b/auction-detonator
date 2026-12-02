import { useCallback, useEffect, useState, type JSX } from "react";
import type { AppInfo, InspectResult, LogEntry, SavedVariablesFile } from "../../../common/api";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";

function kb(bytes: number): string {
  return bytes >= 1_048_576 ? `${(bytes / 1_048_576).toFixed(1)} MB` : `${Math.ceil(bytes / 1024)} KB`;
}

export function Diagnostics(): JSX.Element {
  const { settings, t, updateStatus } = useApp();
  const [checking, setChecking] = useState(false);
  const language = settings?.language ?? "pt-BR";
  const [info, setInfo] = useState<AppInfo | null>(null);
  const [files, setFiles] = useState<SavedVariablesFile[]>([]);
  const [reading, setReading] = useState<string | null>(null);
  const [result, setResult] = useState<InspectResult | null>(null);
  const [logs, setLogs] = useState<LogEntry[]>([]);

  const refreshLogs = useCallback(() => {
    void window.apedo.recentLogs(200).then((entries) => setLogs([...entries].reverse()));
  }, []);

  useEffect(() => {
    void window.apedo.appInfo().then(setInfo);
    void window.apedo.findSavedVariables().then(setFiles);
    refreshLogs();
  }, [refreshLogs, settings?.wowRoot]);

  const read = async (file: SavedVariablesFile): Promise<void> => {
    setReading(file.path);
    try {
      setResult(await window.apedo.inspectFile(file.path));
    } catch (error) {
      setResult({ ok: false, path: file.path, tookMs: 0, error: (error as Error).message });
    } finally {
      setReading(null);
      refreshLogs();
    }
  };

  const summary = result?.summary;

  return (
    <>
      <h1 className="page-title">{t("diag.title")}</h1>
      <p className="page-subtitle" />
      <div className="card">
        <h2>{t("diag.app")}</h2>
        {info && (
          <table className="table kv">
            <tbody>
              <tr><td>{t("diag.version")}</td><td>{info.version} (Electron {info.electron}, Node {info.node})</td></tr>
              <tr><td>{t("diag.schema")}</td><td>{info.schemaVersion}</td></tr>
              <tr><td>{t("diag.data")}</td><td className="mono">{info.userDataDir}</td></tr>
              <tr><td>{t("diag.logs.dir")}</td><td className="mono">{info.logDir}</td></tr>
            </tbody>
          </table>
        )}
      </div>

      <div className="card section">
        <h2>{t("update.title")}</h2>
        <p className={updateStatus?.state === "error" ? "error-text" : "hint"} role="status">
          {updateStatus ? t(`update.${updateStatus.state}` as TextKey, {
            version: updateStatus.version ?? "", percent: updateStatus.percent,
          }) : ""}
        </p>
        <p className="hint">{t("update.hint")}</p>
        <div className="row">
          {updateStatus?.state === "ready" ? (
            <button className="button primary" onClick={() => void window.apedo.updateInstall()}>
              {t("update.ready", { version: updateStatus.version ?? "" })}
            </button>
          ) : (
            <button className="button" disabled={checking || updateStatus?.state === "disabled" || updateStatus?.state === "downloading"}
              onClick={async () => {
                setChecking(true);
                try {
                  await window.apedo.updateCheck();
                } finally {
                  setChecking(false);
                }
              }}>
              {t("update.check")}
            </button>
          )}
        </div>
      </div>

      <div className="card section">
        <h2>{t("diag.files")}</h2>
        {files.length === 0 ? (
          <p className="hint">{t("diag.files.none")}</p>
        ) : (
          <table className="table">
            <thead>
              <tr>
                <th>{t("col.flavor")}</th><th>{t("col.account")}</th><th>{t("col.size")}</th>
                <th>{t("col.modified")}</th><th><span className="sr">{t("col.action")}</span></th>
              </tr>
            </thead>
            <tbody>
              {files.map((file) => (
                <tr key={file.path}>
                  <td>{file.flavor}{file.game === "other" ? ` · ${t("settings.wow.other")}` : ""}</td>
                  <td>{file.account}</td>
                  <td className="num">{kb(file.size)}</td>
                  <td>{ago(language, file.modifiedAt)}</td>
                  <td style={{ textAlign: "right" }}>
                    <button className="button" disabled={reading !== null} onClick={() => void read(file)}>
                      {reading === file.path ? t("diag.reading") : t("diag.read")}
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {result && (
          <div className="section" role="status">
            {result.ok && summary ? (
              <>
                <p className="status-ok">{t("diag.result.ok", { ms: result.tookMs })}</p>
                <table className="table kv">
                  <tbody>
                    <tr>
                      <td>{t("diag.result.markets")}</td>
                      <td>{summary.markets.map((m) => `${m.key}: ${m.items} ${t("diag.result.items")}`).join(" · ") || "-"}</td>
                    </tr>
                    <tr>
                      <td>{t("diag.result.chars")}</td>
                      <td>{summary.characters.map((c) => `${c.name} (${c.ledgerEntries} ${t("diag.result.ledger")})`).join(" · ") || "-"}</td>
                    </tr>
                    <tr><td>{t("diag.result.activity")}</td><td>{summary.activityEntries}</td></tr>
                    <tr><td>{t("diag.result.disenchant")}</td><td>{summary.disenchantEntries}</td></tr>
                    {summary.missing.length > 0 && (
                      <tr><td>{t("diag.result.missing")}</td><td className="mono">{summary.missing.join(", ")}</td></tr>
                    )}
                  </tbody>
                </table>
              </>
            ) : (
              <p className="status-error">{result.error}</p>
            )}
          </div>
        )}
      </div>

      <div className="card section">
        <div className="row" style={{ justifyContent: "space-between" }}>
          <h2 style={{ margin: 0 }}>{t("diag.logs")}</h2>
          <button className="button" onClick={refreshLogs}>{t("diag.logs.refresh")}</button>
        </div>
        {logs.length === 0 ? (
          <p className="hint">{t("diag.logs.empty")}</p>
        ) : (
          <table className="table section">
            <thead>
              <tr><th>{t("col.time")}</th><th>{t("col.level")}</th><th>{t("col.scope")}</th><th>{t("col.message")}</th></tr>
            </thead>
            <tbody>
              {logs.map((entry, i) => (
                <tr key={`${entry.t}-${i}`}>
                  <td className="mono">{new Date(entry.t).toLocaleTimeString()}</td>
                  <td className={`level-${entry.level}`}>{entry.level}</td>
                  <td>{entry.scope}</td>
                  <td>
                    {entry.message}
                    {entry.data && <span className="mono" style={{ color: "var(--faint)" }}> {JSON.stringify(entry.data)}</span>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </>
  );
}
