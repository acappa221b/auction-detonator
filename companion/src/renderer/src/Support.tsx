/**
 * "Ask for help": change the e-mail of my characters, sign-in problems, other. The request goes to
 * the project's server (backend/functions/src/support.ts); the team answers by e-mail.
 */
import { useState, type JSX } from "react";
import type { SupportInput } from "../../common/api";
import { useApp } from "./context";
import type { TextKey } from "./i18n";

const KINDS: Array<[SupportInput["kind"], TextKey]> = [
  ["email_change", "support.kind.email"],
  ["login", "support.kind.login"],
  ["other", "support.kind.other"],
];

export function SupportDialog({ initial = "email_change", onClose }: { initial?: SupportInput["kind"]; onClose(): void }): JSX.Element {
  const { t, license } = useApp();
  const [kind, setKind] = useState<SupportInput["kind"]>(initial);
  const [newEmail, setNewEmail] = useState(license?.email ?? "");
  const [message, setMessage] = useState("");
  const [state, setState] = useState<"idle" | "sending" | "sent" | TextKey>("idle");

  const send = async (): Promise<void> => {
    setState("sending");
    const result = await window.apedo.sendSupport({ kind, message, newEmail: kind === "email_change" ? newEmail.trim() || null : null });
    setState(result.ok ? "sent" : (`support.error.${result.reason}` as TextKey));
  };

  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog" role="dialog" aria-modal="true" aria-labelledby="support-title" onMouseDown={(e) => e.stopPropagation()}
        onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2 id="support-title">{t("support.title")}</h2>
        {state === "sent" ? (
          <p className="notice" role="status">{t("support.sent")}</p>
        ) : (
          <>
            <p className="hint">{t("support.text")}</p>
            <div className="field">
              <label htmlFor="support-kind">{t("support.kind")}</label>
              <select id="support-kind" className="select" value={kind} onChange={(e) => setKind(e.target.value as SupportInput["kind"])}>
                {KINDS.map(([k, label]) => <option key={k} value={k}>{t(label)}</option>)}
              </select>
            </div>
            {kind === "email_change" && (
              <div className="field">
                <label htmlFor="support-email">{t("support.newEmail")}</label>
                <input id="support-email" className="input" type="email" value={newEmail} onChange={(e) => setNewEmail(e.target.value)} />
                <span className="hint">{t("support.newEmail.hint")}</span>
              </div>
            )}
            <div className="field">
              <label htmlFor="support-message">{t("support.message")}</label>
              <textarea id="support-message" className="input" rows={4} maxLength={2000} value={message}
                onChange={(e) => setMessage(e.target.value)} />
            </div>
            {state !== "idle" && state !== "sending" && <p className="error-text" role="alert">{t(state)}</p>}
          </>
        )}
        <div className="row wrap" style={{ justifyContent: "flex-end", marginTop: 14 }}>
          {license?.supportEmail && (
            <button className="button quiet" onClick={() => void window.apedo.openSupportEmail()}>{t("support.byEmail")}</button>
          )}
          <button className="button" onClick={onClose}>{t("tx.close")}</button>
          {state !== "sent" && (
            <button className="button primary" disabled={state === "sending" || (kind !== "email_change" && !message.trim())}
              onClick={() => void send()}>{t("support.send")}</button>
          )}
        </div>
      </div>
    </div>
  );
}
