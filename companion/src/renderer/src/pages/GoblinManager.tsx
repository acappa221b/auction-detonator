/**
 * Goblin Manager: "Today" (where to make gold now), "Alerts" (every alert with its switch: Quality
 * of life and Money) and "Summary" (what happened to the player's auctions yesterday). Everything comes from the main process (goblinState, goblinToday,
 * goblinSummary); the catalog of the 25 alerts is GOBLIN_ALERTS of @apedo/shared.
 *
 * Without the Goblin Manager (state.allowed false) the Money alerts are locked and Today shows only
 * its first row: the rest are fixed placeholder shapes under the button, never real data.
 */
import { useEffect, useState, type JSX, type KeyboardEvent } from "react";
import {
  GOBLIN_ALERTS,
  type GoblinAlertDef,
  type GoblinAlertId,
  type GoblinData,
  type GoblinGroup,
  type GoblinSettings,
  type GoblinSide,
} from "@apedo/shared";
import type { GoblinState, GoblinSummary, InventoryView, Language, TodayRow } from "../../../common/api";
import { localeOf } from "../../../common/languages";
import { Money } from "../components";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";
import { eventText, goldText, nameOf, plural, todayReason, type T } from "../goblinTexts";
import { ItemName } from "../Item";
import { TorpedoMark } from "../Logo";

type Tab = "today" | "alerts" | "summary";
const TABS: Tab[] = ["today", "alerts", "summary"];

const GROUPS: Record<GoblinSide, GoblinGroup[]> = { qol: ["protect", "own"], money: ["buy", "sell", "craft"] };
const DEFS = new Map(GOBLIN_ALERTS.map((a) => [a.id, a]));
const MONEY_COUNT = GOBLIN_ALERTS.filter((a) => a.side === "money").length;

/** The choices of each filter (copper, share or count). The saved value joins them when it is another one. */
const MIN_PROFIT = [5_000, 10_000, 20_000, 50_000, 100_000, 250_000, 500_000, 1_000_000];
const BUDGET = [100_000, 500_000, 1_000_000, 2_500_000, 5_000_000, 10_000_000, 50_000_000];
const DISCOUNT = [0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5];
const PER_HOUR = [1, 3, 6, 10, 20, 30, 60];
const WEEKLY_GOAL = [1_000_000, 2_500_000, 5_000_000, 10_000_000, 25_000_000, 50_000_000, 100_000_000];

const withValue = (options: number[], value: number): number[] => (options.includes(value) ? options : [...options, value].sort((a, b) => a - b));

export function GoblinManager(): JSX.Element {
  const { settings, t: translate, dataVersion, license } = useApp();
  const language: Language = settings?.language ?? "en";
  const t: T = (key, vars) => translate(key as TextKey, vars);
  const [tab, setTab] = useState<Tab>("today");
  const [state, setState] = useState<GoblinState | null>(null);
  const [rows, setRows] = useState<TodayRow[] | null>(null);
  const [summary, setSummary] = useState<GoblinSummary | null>(null);
  const [inventory, setInventory] = useState<InventoryView | null>(null);
  const [lists, setLists] = useState<string[]>([]);
  const [failed, setFailed] = useState(false);
  const [saveFailed, setSaveFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const cloud = license?.cloud;

  // Loads again on new data, when the cloud access changes (the license answers later than the window opens) and on "Try again".
  useEffect(() => {
    let live = true;
    void Promise.all([
      window.apedo.goblinState(),
      window.apedo.goblinToday(),
      window.apedo.goblinSummary(),
      window.apedo.inventory().catch(() => null),
      window.apedo.lists().catch(() => []),
    ]).then(([s, today, sum, inv, l]) => {
      if (!live) return;
      setState(s);
      setRows(today);
      setSummary(sum);
      setInventory(inv);
      setLists(l.map((x) => x.name));
      setFailed(false);
    }).catch(() => {
      if (live) setFailed(true);
    });
    return () => {
      live = false;
    };
  }, [dataVersion, cloud, attempt]);

  /**
   * Saves the settings (the switch moves at once; the main process answers with what it kept).
   * When the save fails, the switch goes back to what it was and the screen says so.
   */
  const save = (next: GoblinSettings): void => {
    const before = state?.settings;
    setState((s) => (s ? { ...s, settings: next } : s));
    setSaveFailed(false);
    window.apedo.setGoblinSettings(next).then(setState).catch(() => {
      // Only undo this change: a newer one keeps its place.
      setState((s) => (s && before && s.settings === next ? { ...s, settings: before } : s));
      setSaveFailed(true);
    });
  };

  const mail = mailOf(inventory);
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
    document.getElementById(`gm-tab-${TABS[to]}`)?.focus();
  };
  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title gm-title">
            <span className="gm-mark" aria-hidden="true"><TorpedoMark size={22} /></span>
            Goblin Manager
          </h1>
          <p className="page-subtitle">{t("gm.subtitle")}</p>
        </div>
      </div>

      <div className="gm-tabs" role="tablist" aria-label="Goblin Manager" onKeyDown={onTabKey}>
        {TABS.map((id) => (
          <button key={id} id={`gm-tab-${id}`} role="tab" aria-selected={tab === id} aria-controls={`gm-panel-${id}`}
            tabIndex={tab === id ? 0 : -1} className={tab === id ? "on" : ""} onClick={() => setTab(id)}>
            {t(`gm.tab.${id}`)}
          </button>
        ))}
      </div>
      {saveFailed && <p className="error-text gm-save-error" role="alert">{t("gm.save.error")}</p>}

      {TABS.map((id) => (
        <div key={id} id={`gm-panel-${id}`} role="tabpanel" aria-labelledby={`gm-tab-${id}`} hidden={tab !== id}>
          {tab === id && failed && (
            <div className="empty">
              <div>
                <h2>{t("gm.error")}</h2>
                <p>{t("gm.error.hint")}</p>
                <button className="button primary gm-retry" onClick={() => setAttempt((n) => n + 1)}>{t("gm.retry")}</button>
              </div>
            </div>
          )}
          {tab === id && !failed && state && rows && summary && (
            <>
              {id === "today" && <Today t={t} language={language} state={state} rows={rows} inventory={inventory} mail={mail} />}
              {id === "alerts" && <Alerts t={t} language={language} state={state} lists={lists} save={save} />}
              {id === "summary" && <Summary t={t} language={language} summary={summary} mail={mail}
                goal={state.settings.weeklyGoal} setGoal={(weeklyGoal) => save({ ...state.settings, weeklyGoal })} />}
            </>
          )}
        </div>
      ))}
    </>
  );
}

/** The gold waiting in the mailboxes (the inventory's mail rows without an item), or null without data. */
function mailOf(inventory: InventoryView | null): { copper: number; characters: number } | null {
  if (!inventory || inventory.rows.length === 0) return null;
  const rows = inventory.rows.filter((r) => r.source === "mail" && r.itemId === null && (r.total ?? 0) > 0);
  return { copper: rows.reduce((sum, r) => sum + (r.total ?? 0), 0), characters: new Set(rows.map((r) => r.owner)).size };
}

/** Opens the Goblin Manager page of the site. */
function Cta({ t }: { t: T }): JSX.Element {
  return <button className="button primary" onClick={() => void window.apedo.openGoblinSite()}>{t("gm.lock.cta")}</button>;
}

function DataChip({ data, t }: { data: GoblinData; t: T }): JSX.Element {
  const cloud = data !== "user";
  return (
    <span className={`gm-data ${cloud ? "cloud" : "user"}`} title={t(cloud ? "gm.data.cloud.tip" : "gm.data.user.tip")}>
      <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        {cloud
          ? <path d="M7 18h10a4 4 0 0 0 .6-7.96A6 6 0 0 0 6.2 9.3 4.4 4.4 0 0 0 7 18z" />
          : <path d="M4 5h16v11H4zM9 20h6M12 16v4" />}
      </svg>
      {t(`gm.data.${data}`)}
    </span>
  );
}

/** The fixed shapes under the lock of Today (no real data: the locked view only has the first row). */
const PLACEHOLDERS: Array<{ action: TodayRow["action"]; what: number; why: number }> = [
  { action: "post", what: 38, why: 62 },
  { action: "buy", what: 30, why: 54 },
  { action: "craft", what: 44, why: 70 },
  { action: "buy", what: 26, why: 48 },
];

function Today({ t, language, state, rows, inventory, mail }: {
  t: T; language: Language; state: GoblinState; rows: TodayRow[]; inventory: InventoryView | null;
  mail: { copper: number; characters: number } | null;
}): JSX.Element {
  const locale = localeOf(language);
  const locked = !state.allowed;
  const total = rows.reduce((sum, r) => sum + r.gold, 0);
  const idleRows = (inventory?.rows ?? []).filter((r) => r.itemId !== null && (r.source === "bags" || r.source === "bank") && r.total !== null && r.total > 0);
  const idle = idleRows.reduce((sum, r) => sum + (r.total ?? 0), 0);
  const fresh = state.fresh;
  const live = fresh !== null && Date.now() / 1000 - fresh <= 30 * 60;
  return (
    <>
      <div className="grid kpis">
        {(locked || rows.length > 0) && <div className="card kpi static accent">
          <h2>{t("gm.today.kpi.gain")}</h2>
          {locked
            ? <div className="value gm-blur" aria-hidden="true"><span className="gm-ph" style={{ width: 120, height: 22 }} /></div>
            : <div className="value"><Money copper={total} /></div>}
          <div className="hint">{locked ? t("gm.today.kpi.gain.locked") : plural(t, "gm.today.kpi.gain.hint", rows.length, locale)}</div>
        </div>}
        {mail && (
          <div className="card kpi static">
            <h2>{t("gm.today.kpi.mail")}</h2>
            <div className="value"><Money copper={mail.copper} /></div>
            <div className="hint">{plural(t, "gm.today.kpi.mail.hint", mail.characters, locale)}</div>
          </div>
        )}
        {idleRows.length > 0 && (
          <div className="card kpi static">
            <h2>{t("gm.today.kpi.idle")}</h2>
            <div className="value"><Money copper={idle} /></div>
            <div className="hint">{plural(t, "gm.today.kpi.idle.hint", new Set(idleRows.map((r) => r.itemId)).size, locale)}</div>
          </div>
        )}
        <div className="card kpi static">
          <h2>{t("gm.today.kpi.fresh")}</h2>
          <div className="value gm-fresh">
            {fresh !== null ? <>{live && <span className="gm-live" aria-hidden="true" />}{ago(language, fresh * 1000)}</> : t("gm.today.kpi.fresh.none")}
          </div>
          <div className="hint">{t(fresh !== null ? "gm.today.kpi.fresh.hint" : "gm.today.kpi.fresh.none.hint")}</div>
        </div>
      </div>

      {rows.length === 0 ? (
        <div className="section">
          <div className="empty"><div><h2>{t("gm.today.none")}</h2><p>{t("gm.today.none.hint")}</p></div></div>
          {locked && <LockCard t={t} />}
        </div>
      ) : (
        <div className="card section">
          <div className="row gm-card-head">
            <div>
              <h2>{t("gm.today.title")}</h2>
              <p className="hint">{t("gm.today.text")}</p>
            </div>
          </div>
          <ol className="gm-rank">
            {rows.slice(0, locked ? 1 : rows.length).map((r, i) => (
              <li key={`${r.action}:${r.itemId}`}>
                <span className="gm-pos">{i + 1}</span>
                <span className={`gm-action ${r.action}`}>{t(`gm.action.${r.action}`)}</span>
                <div className="gm-what">
                  <div className="gm-item">{r.count.toLocaleString(locale)} × <ItemName id={r.itemId} name={nameOf(r.itemId, r.vars)} /></div>
                  <div className="hint">{todayReason(r, t, locale)}</div>
                </div>
                <DataChip data={r.source === "user" ? "user" : DEFS.get(r.reason)?.data ?? "cloud"} t={t} />
                <div className="gm-gold"><Money copper={r.gold} signed /></div>
              </li>
            ))}
            {locked && PLACEHOLDERS.map((p, i) => (
              <li key={`ph${i}`} className="gm-locked-row" aria-hidden="true">
                <span className="gm-pos">{i + 2}</span>
                <span className={`gm-action ${p.action}`}><span className="gm-ph" style={{ width: 46 }} /></span>
                <div className="gm-what">
                  <div className="gm-item"><span className="gm-ph" style={{ width: `${p.what}%` }} /></div>
                  <div className="hint"><span className="gm-ph thin" style={{ width: `${p.why}%` }} /></div>
                </div>
                <span className="gm-data cloud"><span className="gm-ph" style={{ width: 70 }} /></span>
                <div className="gm-gold"><span className="gm-ph" style={{ width: 80 }} /></div>
              </li>
            ))}
            {locked && (
              <li className="gm-lock-over">
                <div>
                  <strong>{t("gm.today.lock")}</strong>
                  <p className="hint">{t("gm.today.lock.text")}</p>
                </div>
                <Cta t={t} />
              </li>
            )}
          </ol>
        </div>
      )}
      <p className="hint gm-foot">{t("gm.today.where")}</p>
    </>
  );
}

function LockCard({ t }: { t: T }): JSX.Element {
  return (
    <div className="gm-lock">
      <div>
        <strong>{t("gm.lock.title", { count: MONEY_COUNT })}</strong>
        <p className="hint">{t("gm.lock.text")}</p>
      </div>
      <Cta t={t} />
    </div>
  );
}

function Switch({ on, disabled, label, describedBy, onChange }: {
  on: boolean; disabled?: boolean; label: string; describedBy?: string; onChange(on: boolean): void;
}): JSX.Element {
  return (
    <input type="checkbox" role="switch" className="gm-switch" checked={on} disabled={disabled} aria-label={label}
      aria-describedby={describedBy} onChange={(e) => onChange(e.target.checked)} />
  );
}

function Alerts({ t, language, state, lists, save }: {
  t: T; language: Language; state: GoblinState; lists: string[]; save(next: GoblinSettings): void;
}): JSX.Element {
  const [open, setOpen] = useState<GoblinAlertId | null>("dealList");
  const s = state.settings;
  const side = (which: GoblinSide): JSX.Element => {
    const all = GOBLIN_ALERTS.filter((a) => a.side === which);
    const locked = which === "money" && !state.allowed;
    const count = all.filter((a) => s.on[a.id]).length;
    return (
      <div className={`card gm-side gm-side-${which}`}>
        <div className="row gm-card-head">
          <div>
            <h2>{t(`gm.side.${which}`)}</h2>
            <p className="hint">{t(`gm.side.${which}.text`)}</p>
          </div>
          <div className="gm-side-meta">
            <span className="hint">{t("gm.counts", { on: locked ? 0 : count, total: all.length })}</span>
          </div>
        </div>
        {locked && <LockCard t={t} />}
        {GROUPS[which].map((group) => (
          <div key={group} className="gm-group">
            <h3>{t(`gm.group.${group}`)}</h3>
            <ul className="gm-alerts">
              {all.filter((a) => a.group === group).map((a) => (
                <AlertRow key={a.id} alert={a} t={t} language={language} locked={locked} on={!locked && s.on[a.id]} open={open === a.id}
                  // The 7 old alerts run on the player's own scans: always awake.
                  wait={a.legacy === null && !state.ready[a.id].ready ? state.ready[a.id].daysLeft : 0}
                  settings={s} lists={lists} save={save}
                  onToggle={(v) => save({ ...s, on: { ...s.on, [a.id]: v } })} onOpen={() => setOpen(open === a.id ? null : a.id)} />
              ))}
            </ul>
          </div>
        ))}
      </div>
    );
  };
  return (
    <>
      <div className="gm-phone">
        {/* The phone app reads the Goblin Manager from the cloud (cloud/goblin.ts) and tells you there. */}
        <Switch on={s.phone} label={t("gm.phone")} describedBy="gm-phone-tip" onChange={(phone) => save({ ...s, phone })} />
        <span aria-hidden="true">{t("gm.phone")}</span>
        <span className="hint" id="gm-phone-tip">{t("gm.phone.tip")}</span>
      </div>
      <div className="columns two gm-sides">
        {side("qol")}
        {side("money")}
      </div>
      <p className="hint gm-foot">{t("gm.rules.more")}</p>
    </>
  );
}

function AlertRow({ alert, t, language, locked, on, open, wait, settings, lists, save, onToggle, onOpen }: {
  alert: GoblinAlertDef; t: T; language: Language; locked: boolean; on: boolean; open: boolean; wait: number;
  settings: GoblinSettings; lists: string[]; save(next: GoblinSettings): void; onToggle(v: boolean): void; onOpen(): void;
}): JSX.Element {
  const money = alert.side === "money";
  const locale = localeOf(language);
  const exists = alert.legacy !== null;
  const select = (label: string, value: number, options: number[], text: (v: number) => string, change: (v: number) => GoblinSettings): JSX.Element => (
    <label className="gm-filter">
      {label}
      <select className="select compact" disabled={locked} value={String(value)} onChange={(e) => save(change(Number(e.target.value)))}>
        {withValue(options, value).map((o) => <option key={o} value={String(o)}>{text(o)}</option>)}
      </select>
    </label>
  );
  return (
    <li className={`gm-alert ${open ? "open" : ""} ${locked ? "locked" : ""}`}>
      <div className="gm-alert-row">
        <Switch on={on} disabled={locked} label={t(`gm.a.${alert.id}`)} onChange={onToggle} />
        <button className="gm-alert-name" onClick={onOpen} aria-expanded={open}>
          <span>{t(`gm.a.${alert.id}`)}</span>
          <span className={exists ? "gm-tag old" : "gm-tag new"}>{t(exists ? "gm.exists" : "gm.new")}</span>
          {wait > 0 && <span className="gm-tag wait">{wait === 1 ? t("gm.wait.one") : t("gm.wait", { days: wait })}</span>}
        </button>
        <DataChip data={alert.data} t={t} />
        <span className="gm-where" role="img" aria-label={money && settings.phone ? `${t("gm.where.windows")}, ${t("gm.where.phone")}` : t("gm.where.windows")}>
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="M4 5h16v11H4zM9 20h6M12 16v4" /></svg>
          <svg className={money && settings.phone ? undefined : "off"} width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><rect x="7" y="3" width="10" height="18" rx="2" /><path d="M11 18h2" /></svg>
        </span>
      </div>
      {open && (
        <div className="gm-alert-more">
          <div className="gm-toast">
            <span className="gm-toast-ic" aria-hidden="true"><TorpedoMark size={19} /></span>
            <div>
              <div className="gm-toast-meta">Auction Detonator · {t("gm.preview")}</div>
              <div className="gm-toast-title">{t(`gm.a.${alert.id}`)}</div>
              <div className="gm-toast-body">{t(`gm.a.${alert.id}.ex`)}</div>
            </div>
          </div>
          {alert.filters.length > 0 && (
            <div className="gm-filters">
              <span className="hint">{t("gm.filters")}</span>
              {alert.filters.map((f) => {
                switch (f) {
                  case "minProfit":
                    return <span key={f}>{select(t("gm.filter.minProfit"), settings.minProfit, MIN_PROFIT, (v) => goldText(v, locale), (v) => ({ ...settings, minProfit: v }))}</span>;
                  case "budget":
                    return <span key={f}>{select(t("gm.filter.budget"), settings.budget, BUDGET, (v) => goldText(v, locale), (v) => ({ ...settings, budget: v }))}</span>;
                  case "discount":
                    return <span key={f}>{select(t("gm.filter.discount"), settings.discount, DISCOUNT, (v) => `${Math.round(v * 100)}%`, (v) => ({ ...settings, discount: v }))}</span>;
                  case "perHour":
                    return <span key={f}>{select(t("gm.filter.perHour"), settings.perHour, PER_HOUR, (v) => t("gm.filter.perHour.value", { count: v }), (v) => ({ ...settings, perHour: v }))}</span>;
                  case "lists":
                    // Every list counts (the settings have no list choice): what they are, read only.
                    return (
                      <span key={f} className="gm-filter">
                        {t("gm.filter.lists")}
                        <span className="gm-lists" title={lists.join(", ")}>
                          {lists.length ? `${t("gm.filter.lists.all")} (${lists.length})` : t("gm.filter.lists.none")}
                        </span>
                      </span>
                    );
                }
              })}
              <span className="hint gm-filters-note">{t("gm.filters.shared")}</span>
            </div>
          )}
        </div>
      )}
    </li>
  );
}

function Summary({ t, language, summary, mail, goal, setGoal }: {
  t: T; language: Language; summary: GoblinSummary; mail: { copper: number; characters: number } | null; goal: number; setGoal(v: number): void;
}): JSX.Element {
  const locale = localeOf(language);
  const y = summary.yesterday;
  const nothing = summary.events.length === 0 && y.sold + y.undercut + y.expired === 0 && summary.weekGold === 0;
  if (nothing) return <div className="empty"><div><h2>{t("gm.sum.none")}</h2><p>{t("gm.sum.none.hint")}</p></div></div>;
  const pct = goal > 0 ? Math.min(100, Math.round((summary.weekGold / goal) * 100)) : 0;
  const time = (at: number): string => new Date(at * 1000).toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit", hourCycle: "h23" });
  return (
    <>
      <div className="grid kpis">
        <div className="card kpi static accent">
          <h2>{t("gm.sum.sold")} · {t("gm.sum.yesterday")}</h2>
          <div className="value"><span className="gm-num">{y.sold.toLocaleString(locale)}</span> <Money copper={y.soldGold} signed /></div>
        </div>
        <div className="card kpi static">
          <h2>{t("gm.sum.undercut")}</h2>
          <div className={`value gm-num${y.undercut > 0 ? " warn" : ""}`}>{y.undercut.toLocaleString(locale)}</div>
        </div>
        <div className="card kpi static">
          <h2>{t("gm.sum.expired")}</h2>
          <div className="value gm-num">{y.expired.toLocaleString(locale)}</div>
        </div>
        {mail && (
          <div className="card kpi static">
            <h2>{t("gm.sum.mail")}</h2>
            <div className="value"><Money copper={mail.copper} /></div>
          </div>
        )}
      </div>

      <div className="columns gm-summary section">
        <div className="card">
          <h2>{t("gm.sum.events")} · {t("gm.sum.yesterday")}</h2>
          {summary.events.length === 0 ? <p className="hint">{t("gm.sum.quiet")}</p> : (
            <ul className="gm-timeline">
              {summary.events.map((e, i) => (
                <li key={i} className={e.kind}>
                  <span className="gm-time">{time(e.at)}</span>
                  <span className={`gm-dot ${e.kind}`} aria-hidden="true" />
                  <div>
                    <div>
                      <strong>{e.kind === "mail" ? t("gm.a.mailExpiring") : <ItemName id={e.itemId} name={nameOf(e.itemId, e.vars)} />}</strong>{" "}
                      <span className="hint">· {e.character}</span>
                    </div>
                    <div className="hint">{eventText(e, t, locale)}</div>
                  </div>
                  {e.gold !== null ? <div className="gm-gold"><Money copper={e.gold} signed={e.kind === "sold"} /></div> : <span />}
                </li>
              ))}
            </ul>
          )}
        </div>
        <div className="card">
          <div className="row gm-card-head">
            <h2>{t("gm.sum.goal")}</h2>
            <select className="select compact" aria-label={t("gm.sum.goal.pick")} value={String(goal)} onChange={(e) => setGoal(Number(e.target.value))}>
              {withValue(WEEKLY_GOAL, goal).map((o) => <option key={o} value={String(o)}>{goldText(o, locale)}</option>)}
            </select>
          </div>
          <div className="gm-goal">
            <div className="gm-goal-bar" role="progressbar" aria-label={t("gm.sum.goal")} aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct}>
              <span style={{ width: `${pct}%` }} />
            </div>
            <div className="row"><span><Money copper={summary.weekGold} /></span><span className="hint">{pct}%</span><span className="hint"><Money copper={goal} /></span></div>
          </div>
          <p className="hint" style={{ marginTop: 16 }}>{t("gm.sum.local")}</p>
        </div>
      </div>
    </>
  );
}
