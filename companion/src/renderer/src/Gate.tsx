/**
 * The door of the app: nothing opens without a Google account and a license (src/main/license.ts).
 * Sign in, characters of another account, no internet: each one says what happened and what to do,
 * in plain words. Every signed-in account without a conflict opens the app (main.tsx).
 */
import { LANGUAGES } from "../../common/languages";
import { useState, type JSX } from "react";
import type { LicenseState } from "../../common/api";
import { useApp } from "./context";
import { TorpedoMark, Wordmark } from "./Logo";
import type { TextKey } from "./i18n";
import { SupportDialog } from "./Support";

function GoogleMark(): JSX.Element {
  return (
    <svg width="18" height="18" viewBox="0 0 48 48" aria-hidden="true">
      <path fill="#FFC107" d="M43.6 20.5H42V20H24v8h11.3C33.7 32.7 29.2 36 24 36c-6.6 0-12-5.4-12-12s5.4-12 12-12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 12.9 4 4 12.9 4 24s8.9 20 20 20 20-8.9 20-20c0-1.3-.1-2.4-.4-3.5z" />
      <path fill="#FF3D00" d="M6.3 14.7l6.6 4.8C14.7 15.1 19 12 24 12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 16.3 4 9.7 8.3 6.3 14.7z" />
      <path fill="#4CAF50" d="M24 44c5.2 0 9.9-2 13.4-5.2l-6.2-5.2C29.2 35.1 26.7 36 24 36c-5.2 0-9.6-3.3-11.3-8l-6.5 5C9.5 39.6 16.2 44 24 44z" />
      <path fill="#1976D2" d="M43.6 20.5H42V20H24v8h11.3c-.8 2.2-2.2 4.2-4.1 5.6l6.2 5.2C37 39.2 44 34 44 24c0-1.3-.1-2.4-.4-3.5z" />
    </svg>
  );
}

const TITLES: Partial<Record<LicenseState["status"], TextKey>> = {
  signin: "gate.signin.title",
  checking: "gate.checking.title",
  conflict: "gate.conflict.title",
  offline: "gate.offline.title",
};

export function Gate(): JSX.Element {
  const { t, license, setLicense, settings, update } = useApp();
  const [busy, setBusy] = useState<"idle" | "google" | "check" | "failed">("idle");
  const [help, setHelp] = useState(false);
  const state = license;
  if (!state || !settings) return <div className="gate" />;

  const signIn = async (): Promise<void> => {
    setBusy("google");
    try {
      setLicense(await window.apedo.signIn());
      setBusy("idle");
    } catch {
      setBusy("failed");
    }
  };
  const checkAgain = async (): Promise<void> => {
    setBusy("check");
    try {
      setLicense(await window.apedo.checkLicense());
    } finally {
      setBusy("idle");
    }
  };
  const signOut = async (): Promise<void> => setLicense(await window.apedo.signOut());

  const s = state.status;
  return (
    <div className="gate">
      <main className="gate-card" aria-labelledby="gate-title">
        <div className="gate-brand">
          <div className="brand-mark gate-mark" aria-hidden="true"><TorpedoMark size={32} /></div>
          <div>
            <div className="gate-name"><Wordmark /></div>
            <div className="hint">Companion</div>
          </div>
        </div>
        <h1 id="gate-title">{t(TITLES[s] ?? "gate.signin.title")}</h1>

        {s === "signin" && (
          <>
            <p>{t("gate.signin.text")}</p>
            <ul className="gate-points">
              <li>{t("gate.signin.point1")}</li>
              <li>{t("gate.signin.point2")}</li>
              <li>{t("gate.signin.point3")}</li>
            </ul>
            {state.googleAvailable ? (
              <button className="button google-button" disabled={busy === "google"} onClick={() => void signIn()}>
                <GoogleMark />
                {busy === "google" ? t("gate.signin.wait") : t("gate.signin.button")}
              </button>
            ) : (
              <p className="error-text">{t("gate.signin.unavailable")}</p>
            )}
            {busy === "failed" && <p className="error-text" role="alert">{t("gate.signin.failed")}</p>}
            <p className="hint gate-small">{t("gate.signin.privacy")}</p>
          </>
        )}

        {s === "checking" && (
          <p className="setup-waiting" role="status"><span className="spinner" aria-hidden="true" />{t("gate.checking.text")}</p>
        )}

        {s === "conflict" && (
          <>
            <p>{t("gate.conflict.text", { count: state.conflicts, owner: state.ownerHint ?? "?" })}</p>
            <p className="hint">{t("gate.conflict.why")}</p>
          </>
        )}

        {s === "offline" && <p>{t("gate.offline.text")}</p>}

        {s !== "signin" && s !== "checking" && (
          <div className="row wrap gate-actions">
            <button className="button primary" disabled={busy === "check"} onClick={() => void checkAgain()}>{t("gate.again")}</button>
            <button className="button" onClick={() => void signOut()}>{t("gate.switch")}</button>
            <button className="button quiet" onClick={() => setHelp(true)}>{s === "conflict" ? t("support.open") : t("support.help")}</button>
          </div>
        )}
        {help && <SupportDialog initial={s === "conflict" ? "email_change" : "login"} onClose={() => setHelp(false)} />}
        {state.email && s !== "signin" && <p className="hint gate-small">{t("gate.as", { email: state.email })}</p>}

        <div className="gate-footer">
          <label className="hint">
            {t("settings.language")}{" "}
            <select className="select compact" value={settings.language} aria-label={t("settings.language")}
              onChange={(e) => void update("language", e.target.value as typeof settings.language)}>
              {LANGUAGES.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}
            </select>
          </label>
        </div>
      </main>
    </div>
  );
}
