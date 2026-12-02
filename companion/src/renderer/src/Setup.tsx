/**
 * First run: the steps from "where is WoW" to "your data is here", each one green when done. Used
 * by the onboarding and by the Dashboard while nothing was read yet. It looks again every 5 seconds
 * until the first file is read (the game writes it on /reload or logout, maybe while we wait).
 */
import { useCallback, useEffect, useState, type JSX } from "react";
import type { SetupStatus } from "../../common/api";
import { useApp } from "./context";
import type { TextKey } from "./i18n";

const LOOK_EVERY_MS = 5_000;

/** The setup state, looked at again every few seconds while it is not ready. */
export function useSetup(): { setup: SetupStatus | null; reload(): Promise<void> } {
  const { dataVersion, settings } = useApp();
  const [setup, setSetup] = useState<SetupStatus | null>(null);
  const reload = useCallback(async () => {
    setSetup(await window.apedo.setupStatus());
  }, []);
  useEffect(() => {
    void reload();
  }, [reload, dataVersion, settings?.wowRoot]);
  useEffect(() => {
    if (!setup || setup.step === "ready") return;
    const timer = setInterval(() => void reload(), LOOK_EVERY_MS);
    return () => clearInterval(timer);
  }, [setup, reload]);
  return { setup, reload };
}

const ORDER: Array<SetupStatus["step"]> = ["noWow", "noForever", "noAddon", "noFile", "notRead", "ready"];

type State = "done" | "now" | "later";

function Step({ state, title, children }: { state: State; title: string; children?: JSX.Element | string | false | null }): JSX.Element {
  const { t } = useApp();
  return (
    <li className={`setup-step ${state}`} aria-current={state === "now" ? "step" : undefined}>
      <span className="setup-mark" aria-hidden="true">{state === "done" ? "✓" : ""}</span>
      <div>
        <div className="setup-title">
          {title}
          <span className="sr">{state === "done" ? ` (${t("setup.done")})` : ""}</span>
        </div>
        {children && <div className="hint">{children}</div>}
      </div>
    </li>
  );
}

export function SetupSteps({ setup, reload }: { setup: SetupStatus; reload(): Promise<void> }): JSX.Element {
  const { t, update, setSync } = useApp();
  const [busy, setBusy] = useState(false);
  const at = ORDER.indexOf(setup.step);
  const state = (step: SetupStatus["step"]): State => {
    const i = ORDER.indexOf(step);
    return i < at ? "done" : i === at ? "now" : "later";
  };
  const forever = setup.forever.find((g) => g.addonInstalled) ?? setup.forever[0];

  const pick = async (): Promise<void> => {
    const folder = await window.apedo.chooseFolder();
    if (!folder) return;
    try {
      await update("wowRoot", folder);
    } finally {
      await reload();
    }
  };
  const readNow = async (): Promise<void> => {
    setBusy(true);
    try {
      setSync(await window.apedo.syncNow());
      await reload();
    } finally {
      setBusy(false);
    }
  };
  const text = (key: TextKey, vars?: Record<string, string | number>): string => t(key, vars);

  return (
    <ol className="setup-steps">
      <Step state={state("noWow")} title={t("setup.wow")}>
        {setup.wowRoot ? text("setup.wow.ok", { path: setup.wowRoot }) : (
          <>
            {text("setup.wow.none")}{" "}
            <button className="button" onClick={() => void pick()}>{t("setup.wow.pick")}</button>
          </>
        )}
      </Step>
      <Step state={state("noForever")} title={t("setup.forever")}>
        {setup.step === "noWow" ? null : forever ? text("setup.forever.ok", { folder: forever.folder, version: forever.version ?? "?" }) : (
          <>
            {text("setup.forever.none")}{" "}
            <button className="button" onClick={() => void pick()}>{t("setup.wow.pick")}</button>
          </>
        )}
      </Step>
      <Step state={state("noAddon")} title={t("setup.addon")}>
        {at < ORDER.indexOf("noAddon") || !forever ? null : setup.step === "noAddon"
          ? text("setup.addon.none", { path: `${setup.wowRoot}\\${forever.folder}\\Interface\\AddOns` })
          : text("setup.addon.ok", { folder: forever.folder })}
      </Step>
      <Step state={state("noFile")} title={t("setup.file")}>
        {setup.step === "noFile" ? (
          <>
            {text("setup.file.wait")}
            <span className="setup-waiting" role="status"><span className="spinner" aria-hidden="true" />{t("setup.file.waiting")}</span>
          </>
        ) : at > ORDER.indexOf("noFile") ? text("setup.file.ok", { count: setup.files }) : null}
      </Step>
      <Step state={state("notRead")} title={t("setup.read")}>
        {setup.step === "ready" ? text("setup.read.ok", { count: setup.characters }) : setup.step === "notRead" ? (
          <>
            {setup.lastError ? text("setup.read.error", { error: setup.lastError }) : text("setup.read.wait")}{" "}
            <button className="button" disabled={busy} onClick={() => void readNow()}>{t("setup.readNow")}</button>
          </>
        ) : null}
      </Step>
    </ol>
  );
}
