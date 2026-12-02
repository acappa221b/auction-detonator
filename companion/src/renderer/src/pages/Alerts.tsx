import { useCallback, useEffect, useState, type JSX, type KeyboardEvent } from "react";
import type { AlertKind, AlertLogRow, AlertRuleInput, AlertRuleRow, AlertsState } from "../../../common/api";
import { formatDate, Money } from "../components";
import { useApp } from "../context";
import { nameOf } from "../goblinTexts";
import type { TextKey } from "../i18n";
import { ItemName } from "../Item";

const KINDS: AlertKind[] = ["price_below", "price_above", "price_change", "sold", "expired", "undercut", "mail_expiring"];
const PRICE_KINDS: AlertKind[] = ["price_below", "price_above", "price_change"];
const COOLDOWNS = [15, 60, 360, 1440];
const HOURS = Array.from({ length: 24 }, (_, h) => h);
const LIMITS = [3, 6, 12, 30, 60];

/** The two tabs: the alerts that fired (the one the module opens on), and the rules with how to show them. */
const TABS = ["alerts", "rules"] as const;
type AlertTab = (typeof TABS)[number];

/**
 * Phase 6: rules that watch prices, sales and mail, with Windows notifications that never flood.
 * Two tabs (owner, 13/11/2026): "Alerts", the list of what fired, is the first thing you see; "Rules"
 * has the rules (make one, turn one off, delete one) and when and where an alert shows. How the app
 * starts and closes (the background, start with the computer) is in Settings > General, not here.
 */
export function Alerts(): JSX.Element {
  const { t, settings, update, dataVersion } = useApp();
  const [state, setState] = useState<AlertsState | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [tab, setTab] = useState<AlertTab>("alerts");
  const events = dataVersion;

  const load = useCallback(async () => setState(await window.apedo.alerts()), []);
  useEffect(() => {
    void load();
    return window.apedo.onAlerts(() => void load());
  }, [load, events]);

  if (!state || !settings) return <h1 className="page-title">{t("nav.alerts")}</h1>;

  const test = async (): Promise<void> => {
    setNotice((await window.apedo.testAlert()) ? t("al.test.sent") : t("al.test.unsupported"));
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
    document.getElementById(`al-tab-${TABS[to]}`)?.focus();
  };

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.alerts")}</h1>
          <p className="page-subtitle">{t("al.subtitle")}</p>
        </div>
      </div>

      <div className="gm-tabs" role="tablist" aria-label={t("nav.alerts")} onKeyDown={onTabKey}>
        {TABS.map((id) => (
          <button key={id} id={`al-tab-${id}`} role="tab" aria-selected={tab === id} aria-controls={`al-panel-${id}`}
            tabIndex={tab === id ? 0 : -1} className={tab === id ? "on" : ""} onClick={() => setTab(id)}>
            {t(`al.tab.${id}` as TextKey)}
            {id === "alerts" && state.unread > 0 && <span className="badge" aria-label={t("al.unread", { count: state.unread })}>{state.unread}</span>}
          </button>
        ))}
      </div>
      {notice && <p className="notice" role="status">{notice}</p>}

      <div id="al-panel-rules" role="tabpanel" aria-labelledby="al-tab-rules" hidden={tab !== "rules"}>
      <div className="columns two">
        <RuleForm onSaved={(s) => { setState(s); setNotice(t("al.rule.saved")); }} />
        <div className="card">
          <h2>{t("al.rules")}</h2>
          {state.rules.length === 0 ? <p className="hint">{t("al.rules.none")}</p> : (
            <ul className="rule-list">
              {state.rules.map((r) => (
                <li key={r.id} className={r.enabled ? "" : "off"}>
                  <label className="toggle">
                    <input type="checkbox" checked={r.enabled} aria-label={t("al.rule.enabled")}
                      onChange={(e) => void window.apedo.setAlertRuleEnabled(r.id, e.target.checked).then(setState)} />
                    <span><RuleText rule={r} /></span>
                  </label>
                  <span className="hint">{t("al.every", { time: cooldownText(t, r.cooldownMinutes) })}</span>
                  <button className="button" onClick={() => void window.apedo.deleteAlertRule(r.id).then(setState)}>{t("tx.rule.delete")}</button>
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>

      <div className="card section">
        <div className="row page-head">
          <h2 className="flush">{t("al.options")}</h2>
          <button className="button" onClick={() => void test()}>{t("al.test")}</button>
        </div>
        <div className="options-grid">
          <label className="toggle">
            <input type="checkbox" checked={settings.alertsEnabled} onChange={(e) => void update("alertsEnabled", e.target.checked)} />
            {t("al.opt.windows")}
          </label>
          <div className="row wrap">
            <span>{t("al.opt.quiet")}</span>
            <select className="select compact" aria-label={t("al.opt.quietFrom")} value={settings.quietStart}
              onChange={(e) => void update("quietStart", Number(e.target.value))}>
              <option value={-1}>{t("al.opt.none")}</option>
              {HOURS.map((h) => <option key={h} value={h}>{`${String(h).padStart(2, "0")}:00`}</option>)}
            </select>
            <span>{t("al.opt.to")}</span>
            <select className="select compact" aria-label={t("al.opt.quietTo")} value={settings.quietEnd}
              onChange={(e) => void update("quietEnd", Number(e.target.value))}>
              <option value={-1}>{t("al.opt.none")}</option>
              {HOURS.map((h) => <option key={h} value={h}>{`${String(h).padStart(2, "0")}:00`}</option>)}
            </select>
          </div>
          <div className="row wrap">
            <span>{t("al.opt.max")}</span>
            <select className="select compact" aria-label={t("al.opt.max")} value={settings.maxAlertsPerHour}
              onChange={(e) => void update("maxAlertsPerHour", Number(e.target.value))}>
              {LIMITS.map((n) => <option key={n} value={n}>{t("al.opt.perHour", { count: n })}</option>)}
            </select>
          </div>
        </div>
        {/* The background and start-with-the-computer options are in Settings > General (15/11/2026). */}
        <p className="hint">{t("al.opt.hint")}</p>
        {!state.notificationsSupported && <p className="error-text">{t("al.test.unsupported")}</p>}
      </div>
      </div>

      <div id="al-panel-alerts" role="tabpanel" aria-labelledby="al-tab-alerts" hidden={tab !== "alerts"}>
      <div className="row page-head">
        <h2 className="section-title flush">{t("al.history")}</h2>
        {state.unread > 0 && <button className="button" onClick={() => void window.apedo.markAlertsRead().then(setState)}>{t("al.markRead", { count: state.unread })}</button>}
      </div>
      {state.log.length === 0 ? (
        <div className="empty">
          <div>
            <h2>{t("al.history.none")}</h2>
            <p>{t("al.history.hint")}</p>
            <button className="button primary" onClick={() => setTab("rules")}>{t("al.history.create")}</button>
          </div>
        </div>
      ) : (
        <div className="card table-card" tabIndex={0} role="region" aria-label={t("al.history")}>
          <table className="table data">
            <thead>
              <tr>
                <th>{t("tx.col.date")}</th>
                <th>{t("al.col.what")}</th>
                <th>{t("al.col.delivery")}</th>
              </tr>
            </thead>
            <tbody>
              {state.log.map((a) => (
                <tr key={a.id} className={a.read ? "" : "unread"}>
                  <td className="nowrap">{formatDate(a.at, settings.language)}</td>
                  <td className="wrap"><LogText row={a} /></td>
                  <td><span className={`badge delivery-${a.delivery}`}>{t(`al.delivery.${a.delivery}` as TextKey)}</span></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      </div>
    </>
  );
}

function cooldownText(t: (k: TextKey, v?: Record<string, string | number>) => string, minutes: number): string {
  return minutes >= 60 ? t("al.hours", { n: Math.round(minutes / 60) }) : t("al.minutes", { n: minutes });
}

function RuleText({ rule }: { rule: AlertRuleRow }): JSX.Element {
  const { t } = useApp();
  const item = rule.itemName ?? (rule.itemId ? `#${rule.itemId}` : t("al.anyItem"));
  switch (rule.kind) {
    case "price_below":
    case "price_above":
      return <>{t(`al.kind.${rule.kind}` as TextKey)}: <b>{item}</b> {rule.kind === "price_below" ? "≤" : "≥"} <Money copper={rule.threshold} /></>;
    case "price_change":
      return <>{t("al.kind.price_change")}: <b>{item}</b> ±{rule.percent}%</>;
    case "mail_expiring":
      return <>{t("al.kind.mail_expiring")}: {t("al.days", { n: rule.days ?? 3 })}</>;
    default:
      return <>{t(`al.kind.${rule.kind}` as TextKey)}: <b>{item}</b></>;
  }
}

function LogText({ row }: { row: AlertLogRow }): JSX.Element {
  const { t } = useApp();
  const v = row.vars;
  const n = (k: string): number => Number(v[k] ?? 0);
  switch (row.kind) {
    case "price_below":
    case "price_above":
      return <><b>{v.item}</b> · <Money copper={n("price")} /> ({t("al.target")} <Money copper={n("target")} />)</>;
    case "price_change":
      return <><b>{v.item}</b> · {n("change") > 0 ? "+" : ""}{n("change")}% · <Money copper={n("price")} /> ({t("al.usual")} <Money copper={n("typical")} />)</>;
    case "sold":
      return <>{t("al.log.sold", { character: String(v.character), quantity: n("quantity") })} <b>{v.item}</b>{n("total") > 0 && <> · <Money copper={n("total")} /></>}</>;
    case "expired":
      return <>{t("al.log.expired", { character: String(v.character), quantity: n("quantity") })} <b>{v.item}</b></>;
    case "undercut":
      return <><b>{v.item}</b> · {t("al.log.undercut", { character: String(v.character) })} <Money copper={n("mine")} /> → <Money copper={n("cheaper")} /></>;
    case "mail_expiring":
      return <>{t("al.log.mail", { character: String(v.character), days: n("days") })}</>;
    default: { // a Goblin Manager alert: its title in your language, then the item or the character
      // An item shows in its quality's color with its tooltip (also when the main process had no name: "#id").
      const what = row.itemId !== null && (v.item !== undefined || v.name === undefined)
        ? <ItemName id={row.itemId} name={nameOf(row.itemId, v)} />
        : v.item ?? v.name ?? v.character;
      return <>{t(`gm.a.${row.kind}` as TextKey)}{what !== undefined && <>: <b>{what}</b></>}{n("gold") > 0 && <> · <Money copper={n("gold")} /></>}</>;
    }
  }
}

function RuleForm({ onSaved }: { onSaved(state: AlertsState): void }): JSX.Element {
  const { t } = useApp();
  const [kind, setKind] = useState<AlertKind>("price_below");
  const [query, setQuery] = useState("");
  const [found, setFound] = useState<Array<{ itemId: number; name: string }>>([]);
  const [item, setItem] = useState<{ itemId: number; name: string } | null>(null);
  const [g, setG] = useState(1);
  const [s, setS] = useState(0);
  const [c, setC] = useState(0);
  const [percent, setPercent] = useState(20);
  const [days, setDays] = useState(3);
  const [cooldown, setCooldown] = useState(60);
  const [error, setError] = useState<string | null>(null);
  const priced = PRICE_KINDS.includes(kind);
  const needsItem = priced;

  useEffect(() => {
    if (item && query === item.name) return;
    const timer = setTimeout(() => void window.apedo.findItems(query).then(setFound), 120);
    return () => clearTimeout(timer);
  }, [query, item]);

  const threshold = Math.max(0, g) * 10_000 + Math.max(0, s) * 100 + Math.max(0, c);
  const ready = (!needsItem || item !== null) && (kind !== "price_below" && kind !== "price_above" || threshold > 0);

  const save = async (): Promise<void> => {
    setError(null);
    const rule: AlertRuleInput = {
      kind,
      itemId: item?.itemId ?? null,
      itemName: item?.name ?? null,
      threshold: kind === "price_below" || kind === "price_above" ? threshold : null,
      percent: kind === "price_change" ? percent : null,
      days: kind === "mail_expiring" ? days : null,
      cooldownMinutes: cooldown,
      enabled: true,
    };
    try {
      onSaved(await window.apedo.addAlertRule(rule));
      setItem(null);
      setQuery("");
    } catch {
      setError(t("al.rule.invalid"));
    }
  };

  return (
    <div className="card">
      <h2>{t("al.new")}</h2>
      <div className="field">
        <label htmlFor="al-kind">{t("al.when")}</label>
        <select id="al-kind" className="select" value={kind} onChange={(e) => setKind(e.target.value as AlertKind)}>
          {KINDS.map((k) => <option key={k} value={k}>{t(`al.kind.${k}` as TextKey)}</option>)}
        </select>
        <span className="hint">{t(`al.kind.${kind}.hint` as TextKey)}</span>
      </div>
      {kind !== "mail_expiring" && (
        <div className="field">
          <label htmlFor="al-item">{needsItem ? t("al.item") : t("al.itemOptional")}</label>
          <input id="al-item" className="input" value={query} placeholder={t("al.item.placeholder")} autoComplete="off"
            onChange={(e) => { setQuery(e.target.value); setItem(null); }} />
          {!item && found.length > 0 && (
            <div className="suggest" role="listbox" aria-label={t("al.item")}>
              {found.map((f) => (
                <button key={f.itemId} role="option" aria-selected={false} onClick={() => { setItem(f); setQuery(f.name); setFound([]); }}>
                  <ItemName id={f.itemId} name={f.name} /> <span className="hint">#{f.itemId}</span>
                </button>
              ))}
            </div>
          )}
        </div>
      )}
      {(kind === "price_below" || kind === "price_above") && (
        <div className="field">
          <span id="al-price">{t("al.price")}</span>
          <div className="row money-input" role="group" aria-labelledby="al-price">
            <input className="input" type="number" min={0} value={g} aria-label={t("al.gold")} onChange={(e) => setG(Number(e.target.value))} /><span className="coin-label g">g</span>
            <input className="input" type="number" min={0} max={99} value={s} aria-label={t("al.silver")} onChange={(e) => setS(Number(e.target.value))} /><span className="coin-label s">s</span>
            <input className="input" type="number" min={0} max={99} value={c} aria-label={t("al.copper")} onChange={(e) => setC(Number(e.target.value))} /><span className="coin-label c">c</span>
          </div>
        </div>
      )}
      {kind === "price_change" && (
        <div className="field">
          <label htmlFor="al-pct">{t("al.percent")}</label>
          <input id="al-pct" className="input" type="number" min={1} max={1000} value={percent} onChange={(e) => setPercent(Number(e.target.value))} />
        </div>
      )}
      {kind === "mail_expiring" && (
        <div className="field">
          <label htmlFor="al-days">{t("al.daysLabel")}</label>
          <input id="al-days" className="input" type="number" min={0} max={30} value={days} onChange={(e) => setDays(Number(e.target.value))} />
        </div>
      )}
      <div className="field">
        <label htmlFor="al-cool">{t("al.cooldown")}</label>
        <select id="al-cool" className="select" value={cooldown} onChange={(e) => setCooldown(Number(e.target.value))}>
          {COOLDOWNS.map((m) => <option key={m} value={m}>{cooldownText(t, m)}</option>)}
        </select>
      </div>
      {error && <p className="error-text">{error}</p>}
      <button className="button primary" disabled={!ready} onClick={() => void save()}>{t("al.create")}</button>
    </div>
  );
}
