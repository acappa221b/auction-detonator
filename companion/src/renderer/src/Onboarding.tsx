/**
 * The welcome steps, once, right after the first sign-in: the look, the game folder and the first
 * addon file (live, it turns green by itself), the server, and what each screen does. Every step
 * can be skipped; Settings shows them again.
 */
import { LANGUAGES } from "../../common/languages";
import { useState, type JSX } from "react";
import type { Settings } from "../../common/api";
import { useApp } from "./context";
import { TorpedoMark, Wordmark } from "./Logo";
import type { TextKey } from "./i18n";
import { serverDetail, serverLabel, useServers } from "./ServerPicker";
import { SetupSteps, useSetup } from "./Setup";

const STEPS: TextKey[] = ["onb.step.welcome", "onb.step.game", "onb.step.server", "onb.step.done"];

const TOUR: Array<[TextKey, TextKey]> = [
  ["nav.dashboard", "onb.tour.dashboard"],
  ["nav.goblin", "onb.tour.goblin"],
  ["nav.transactions", "onb.tour.transactions"],
  ["nav.professions", "onb.tour.professions"],
  ["nav.inventory", "onb.tour.inventory"],
  ["nav.search", "onb.tour.search"],
  ["nav.lists", "onb.tour.lists"],
  ["nav.alerts", "onb.tour.alerts"],
];

export function Onboarding(): JSX.Element {
  const { t, settings, update, license } = useApp();
  const [step, setStep] = useState(0);
  const { setup, reload } = useSetup();
  const [scope, pickServer] = useServers();
  if (!settings) return <div className="gate" />;

  const finish = (): void => void update("onboardingDone", true);
  const next = (): void => setStep((s) => Math.min(s + 1, STEPS.length - 1));
  const back = (): void => setStep((s) => Math.max(s - 1, 0));
  const name = license?.name?.split(" ")[0] ?? "";

  return (
    <div className="gate">
      <main className="gate-card onboarding" aria-labelledby="onb-title">
        <div className="row onb-head">
          <div className="gate-brand">
            <div className="brand-mark gate-mark" aria-hidden="true"><TorpedoMark size={32} /></div>
            <div>
              <div className="gate-name"><Wordmark /></div>
              <div className="hint">Companion</div>
            </div>
          </div>
          <ol className="onb-dots" aria-label={t("onb.progress", { step: step + 1, total: STEPS.length })}>
            {STEPS.map((key, i) => (
              <li key={key} className={i === step ? "now" : i < step ? "done" : ""} aria-current={i === step ? "step" : undefined}>
                <span className="sr">{t(key)}</span>
              </li>
            ))}
          </ol>
        </div>

        {step === 0 && (
          <>
            <h1 id="onb-title">{name ? t("onb.welcome.title.name", { name }) : t("onb.welcome.title")}</h1>
            <p>{t("onb.welcome.text")}</p>
            <div className="onb-fields">
              <label>
                {t("settings.language")}
                <select className="select" value={settings.language}
                  onChange={(e) => void update("language", e.target.value as Settings["language"])}>
                  {LANGUAGES.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}
                </select>
              </label>
              <label>
                {t("settings.theme")}
                <select className="select" value={settings.theme}
                  onChange={(e) => void update("theme", e.target.value as Settings["theme"])}>
                  <option value="dark">{t("settings.theme.dark")}</option>
                  <option value="light">{t("settings.theme.light")}</option>
                </select>
              </label>
            </div>
          </>
        )}

        {step === 1 && (
          <>
            <h1 id="onb-title">{t("setup.title")}</h1>
            <p className="hint">{t("setup.subtitle")}</p>
            {setup ? <SetupSteps setup={setup} reload={reload} /> : <p className="hint">{t("gate.checking.text")}</p>}
            {setup?.step === "ready" && <p className="onb-note" role="status">{t("onb.game.ready")}</p>}
          </>
        )}

        {step === 2 && (
          <>
            <h1 id="onb-title">{t("onb.server.title")}</h1>
            <p>{t("onb.server.text")}</p>
            {!scope || scope.servers.length === 0 ? (
              <p className="hint">{t("onb.server.none")}</p>
            ) : (
              <div className="onb-servers" role="radiogroup" aria-label={t("server.label")}>
                {scope.servers.filter((s) => s.realm === null && s.rules === null).map((s) => (
                  <button key={s.key} role="radio" aria-checked={scope.current === s.key}
                    className={`onb-server ${scope.current === s.key ? "on" : ""}`} onClick={() => void pickServer(s.key)}>
                    <span className="onb-server-name">{serverLabel(t, s)}</span>
                    <span className="hint">{serverDetail(s)}</span>
                  </button>
                ))}
              </div>
            )}
          </>
        )}

        {step === 3 && (
          <>
            <h1 id="onb-title">{t("onb.done.title")}</h1>
            <p>{t("onb.done.text")}</p>
            <dl className="onb-tour">
              {/* The Goblin Manager needs the cloud: without it the tour does not list it. */}
              {TOUR.filter(([title]) => title !== "nav.goblin" || license?.cloud).map(([title, text]) => (
                <div key={title}>
                  <dt>{t(title)}</dt>
                  <dd className="hint">{t(text)}</dd>
                </div>
              ))}
            </dl>
          </>
        )}

        <div className="row onb-actions">
          {step > 0 ? <button className="button" onClick={back}>{t("onb.back")}</button> : <span />}
          <div className="row">
            {step < STEPS.length - 1 && <button className="button quiet" onClick={finish}>{t("onb.skip")}</button>}
            {step < STEPS.length - 1
              ? <button className="button primary" onClick={next}>{t("onb.next")}</button>
              : <button className="button primary" onClick={finish}>{t("onb.open")}</button>}
          </div>
        </div>
      </main>
    </div>
  );
}
