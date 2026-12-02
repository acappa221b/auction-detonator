/**
 * "Support our team" (top bar, every screen). Everything in the app is free for everyone (owner's
 * decision, 03/11/2026): this window only thanks the player and offers two voluntary donations,
 * PayPal and Patreon (DONATION_URLS). A donation turns nothing on. The phone app's downloads have
 * their own button since 16/11/2026 (PhoneApp.tsx).
 */
import type { JSX } from "react";
import { useApp } from "./context";

export function DonateDialog({ onClose }: { onClose(): void }): JSX.Element {
  const { t } = useApp();

  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog donate-dialog" role="dialog" aria-modal="true" aria-labelledby="donate-title" aria-describedby="donate-text"
        onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2 id="donate-title">{t("donate.title")}</h2>
        <p id="donate-text">{t("donate.text")}</p>
        <section className="donate-box" aria-labelledby="donate-box-title">
          <h3 id="donate-box-title">{t("donate.box.title")}</h3>
          <p className="hint">{t("donate.box.text")}</p>
          <div className="row wrap">
            <button className="button primary" onClick={() => void window.apedo.openDonation("paypal")}>{t("donate.paypal")}</button>
            <button className="button" onClick={() => void window.apedo.openDonation("patreon")}>{t("donate.patreon")}</button>
          </div>
        </section>
        <div className="row wrap" style={{ justifyContent: "flex-end", marginTop: 14 }}>
          <button className="button" autoFocus onClick={onClose}>{t("tx.close")}</button>
        </div>
      </div>
    </div>
  );
}
