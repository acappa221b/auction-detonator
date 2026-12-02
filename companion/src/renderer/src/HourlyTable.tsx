/**
 * The "Hour by hour" view of the Search screen (docs/PLANO-GRAFICO-HORARIO.md, phase 3, C16): your
 * items with the price now against the usual price of this hour, their 24-hour pattern and what the
 * weekly reset does to them (main/hourlyList.ts). A click on a row opens the item's page, where the
 * "Hour by hour" section has the details. Same colours as there: blue = cheaper than usual, orange =
 * pricier, never the colour alone.
 */
import { useEffect, useMemo, useState, type JSX } from "react";
import type { HourlyListRow, HourlyListView } from "../../common/api";
import { localeOf } from "../../common/languages";
import { Money } from "./components";
import { useApp } from "./context";
import { ItemName } from "./Item";

type Sort = "now" | "reset" | "name";
const SORTS: Sort[] = ["now", "reset", "name"];
const USUAL_PCT = 2;

function pct(dev: number): number {
  return Math.round((Math.exp(dev) - 1) * 100);
}

function tone(dev: number | null): "cheaper" | "dearer" | "usual" {
  if (dev === null || !Number.isFinite(dev)) return "usual";
  const p = (Math.exp(dev) - 1) * 100;
  return p <= -USUAL_PCT ? "cheaper" : p >= USUAL_PCT ? "dearer" : "usual";
}

function hh(h: number): string {
  return String(((h % 24) + 24) % 24).padStart(2, "0");
}

function weekdayName(weekday: number, locale: string): string {
  return new Date(Date.UTC(2026, 10, 1 + weekday)).toLocaleDateString(locale, { weekday: "short", timeZone: "UTC" });
}

/** 24 small bars from a middle line: below = cheaper hours (blue), above = pricier (orange). */
function Pattern({ hours, label }: { hours: Array<number | null>; label: string }): JSX.Element {
  const span = Math.max(Math.log(1.05), ...hours.map((h) => (h === null ? 0 : Math.abs(h))));
  return (
    <svg className="hr-spark" viewBox="0 0 72 20" width={72} height={20} aria-hidden="true" data-label={label}>
      <line x1={0} x2={72} y1={10} y2={10} className="hr-spark-mid" />
      {hours.map((h, i) => {
        if (h === null) return null;
        const size = Math.max(1, (Math.abs(h) / span) * 9);
        const kind = tone(h);
        return <rect key={i} x={i * 3} y={h < 0 ? 10 : 10 - size} width={2.2} height={size} className={`hr-spark-bar ${kind}`} />;
      })}
    </svg>
  );
}

export function HourlyTable({ market, search, onOpen }: { market: string | null; search: string; onOpen(itemId: number): void }): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const locale = localeOf(settings?.language);
  const [view, setView] = useState<HourlyListView | null>(null);
  const [sort, setSort] = useState<Sort>("now");
  const clock = settings?.hourlyClock ?? "pc";

  useEffect(() => {
    let live = true;
    setView(null);
    void window.apedo.hourlyList(market).then((v) => { if (live) setView(v); });
    return () => { live = false; };
  }, [market, dataVersion, clock]);

  const rows = useMemo(() => {
    const needle = search.trim().toLowerCase();
    const list = (view?.rows ?? []).filter((r) => !needle || (r.name ?? "").toLowerCase().includes(needle) || String(r.itemId) === needle);
    const key = (r: HourlyListRow): number => (sort === "now" ? (r.vsUsual ?? Infinity) : sort === "reset" ? -(r.resetEffect ?? -Infinity) : 0);
    return [...list].sort((a, b) => (sort === "name"
      ? (a.name ?? "").localeCompare(b.name ?? "", locale)
      : key(a) - key(b) || (a.name ?? "").localeCompare(b.name ?? "", locale)));
  }, [view, search, sort, locale]);

  const range = (start: number): string => `${hh(start)}–${hh(start + 3)}h`;
  const nowText = (r: HourlyListRow): string => {
    if (r.vsUsual === null || r.usualWeekday === null || r.usualHour === null) return "—";
    const vars = { pct: `${Math.abs(pct(r.vsUsual))}%`, day: weekdayName(r.usualWeekday, locale), hour: hh(r.usualHour) };
    const kind = tone(r.vsUsual);
    return kind === "cheaper" ? t("hr.chip.below", vars) : kind === "dearer" ? t("hr.chip.above", vars) : t("hr.chip.usual", vars);
  };
  const patternText = (r: HourlyListRow): string => (r.cheapest
    ? t("hr.list.cheapest", { range: range(r.cheapest.start), pct: `${pct(r.cheapest.dev)}%`.replace("-", "−") })
    : r.gate === "few-weeks" ? t("hr.list.fewWeeks") : t("hr.list.noPattern"));
  const resetCell = (r: HourlyListRow): JSX.Element => {
    if (r.resetEffect === null || r.resetTotal === 0) return <span className="muted">—</span>;
    const p = Math.round(r.resetEffect * 100);
    return (
      <>
        <b>{`${p > 0 ? "+" : p < 0 ? "−" : ""}${Math.abs(p)}%`}</b>
        <span className="hint hr-reset-sub">
          {r.resetEffect < 0 ? t("hr.list.reset.fell", { n: r.resetTotal - r.resetUp, total: r.resetTotal })
            : t("hr.list.reset.weeks", { up: r.resetUp, total: r.resetTotal })}
        </span>
      </>
    );
  };

  return (
    <div className="hourly-list">
      <div className="row wrap hourly-list-head">
        <div className="legend hourly-list-legend">
          <span>{t("hr.list.col.pattern")}: {t("hr.list.legend")}</span>
          <span className="sw hr-cheapersw" />{t("hr.legend.cheaper")}
          <span className="sw hr-dearersw" />{t("hr.legend.dearer")}
        </div>
        <div className="segmented" role="group" aria-label={t("ah.sort")}>
          {SORTS.map((s) => <button key={s} aria-pressed={sort === s} onClick={() => setSort(s)}>{t(`hr.list.sort.${s}` as "hr.list.sort.now")}</button>)}
        </div>
      </div>
      {!view && <div className="empty slim" role="status"><div><h2>{t("hr.list.working")}</h2><p>{t("hr.list.working.hint")}</p></div></div>}
      {view && view.total === 0 && (
        <div className="empty"><div><h2>{t("hr.list.noItems")}</h2><p>{t("hr.list.noItems.hint")}</p></div></div>
      )}
      {view && view.total > 0 && rows.length === 0 && (
        <div className="empty"><div><h2>{t(search ? "hr.list.noMatch" : "hr.list.none")}</h2><p>{t(search ? "tx.none.filter" : "hr.list.none.hint")}</p></div></div>
      )}
      {view && rows.length > 0 && (
        <div className="card table-card">
          <table className="table data hourly-table">
            <thead>
              <tr>
                <th>{t("tx.col.item")}</th>
                <th className="num">{t("hr.list.col.price")}</th>
                <th>{t("hr.list.col.now")}</th>
                <th>{t("hr.list.col.pattern")}</th>
                <th className="num" title={t("hr.list.col.reset.tip")}>{t("hr.list.col.reset")}</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.itemId} className="clickable" tabIndex={0} onClick={() => onOpen(r.itemId)}
                  onKeyDown={(e) => { if (e.key === "Enter") onOpen(r.itemId); }}>
                  <td className="cut"><ItemName id={r.itemId} name={r.name} /></td>
                  <td className="num"><Money copper={r.price} /></td>
                  <td>
                    {r.vsUsual === null ? <span className="muted">—</span> : (
                      <span className={`hr-chip ${tone(r.vsUsual)}`} title={nowText(r)}>
                        <span aria-hidden="true">
                          {tone(r.vsUsual) === "cheaper" ? `▼ ${Math.abs(pct(r.vsUsual))}%`
                            : tone(r.vsUsual) === "dearer" ? `▲ ${Math.abs(pct(r.vsUsual))}%` : t("hr.list.usual")}
                        </span>
                        <span className="sr">{nowText(r)}</span>
                      </span>
                    )}
                  </td>
                  <td>
                    <span className="hr-pattern">
                      <Pattern hours={r.hours} label={patternText(r)} />
                      <span className="hint">{patternText(r)}</span>
                    </span>
                  </td>
                  <td className="num hr-reset-cell">{resetCell(r)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
