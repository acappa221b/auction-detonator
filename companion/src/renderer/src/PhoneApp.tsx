/**
 * "Phone app" (top bar, every screen, only with the cloud open for the account): the two downloads,
 * App Store (iPhone) and Google Play (Android). Owner, 16/11/2026: its own button, no longer inside
 * "Support our team". The phone app reads the account's cloud copy, so it shows only with the cloud,
 * and its downloads show only in the Companion (never on the site, never in the addon).
 */
import type { JSX } from "react";
import { useApp } from "./context";
import { Icon } from "./icons";

export function PhoneAppDialog({ onClose }: { onClose(): void }): JSX.Element {
  const { t } = useApp();
  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog phone-dialog" role="dialog" aria-modal="true" aria-labelledby="phone-title" aria-describedby="phone-text"
        onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2 id="phone-title">{t("phone.title")}</h2>
        <p id="phone-text">{t("phone.text")}</p>
        <div className="phone-stores">
          <button className="button primary" onClick={() => void window.apedo.openPhoneApp("ios")}>
            <Icon name="phone" size={16} />
            {t("phone.ios")}
          </button>
          <button className="button primary" onClick={() => void window.apedo.openPhoneApp("android")}>
            <Icon name="phone" size={16} />
            {t("phone.android")}
          </button>
        </div>
        <p className="hint">{t("phone.hint")}</p>
        <div className="row wrap" style={{ justifyContent: "flex-end", marginTop: 14 }}>
          <button className="button" autoFocus onClick={onClose}>{t("tx.close")}</button>
        </div>
      </div>
    </div>
  );
}
