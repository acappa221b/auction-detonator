import { useEffect, useState, type JSX } from "react";
import type { ReportGroup, ReportRow } from "../../../common/api";
import { categoryLabel, CharacterPicker, Money, PeriodPicker, periodQuery, useCategories, type PeriodId } from "../components";
import { useApp } from "../context";
import type { TextKey } from "../i18n";
import type { Navigate } from "./Dashboard";

const GROUPS: ReportGroup[] = ["item", "category", "character", "day", "month"];

/** Phase 3: income, expense and profit per item, category, character, day or month. Exports CSV. */
export function Reports({ onNavigate }: { onNavigate: Navigate }): JSX.Element {
  const { t, dataVersion } = useApp();
  const categories = useCategories();
  const [group, setGroup] = useState<ReportGroup>("item");
  const [period, setPeriod] = useState<PeriodId>("30d");
  const [character, setCharacter] = useState<string | null>(null);
  const [rows, setRows] = useState<ReportRow[] | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.financeReport({ ...periodQuery(period, character), groupBy: group }).then(setRows);
  }, [group, period, character, events]);

  const exportCsv = async (): Promise<void> => {
    const path = await window.apedo.exportReportCsv({ ...periodQuery(period, character), groupBy: group });
    setNotice(path ? t("tx.exported", { path }) : null);
  };

  const open = (row: ReportRow): void => {
    const q = periodQuery(period, character);
    if (group === "item") onNavigate("transactions", { ...q, search: row.label });
    else if (group === "category") onNavigate("transactions", { ...q, category: row.key });
    else if (group === "character") onNavigate("transactions", { ...q, character: row.key });
    else if (group === "day") onNavigate("transactions", { ...q, from: Number(row.key), to: Number(row.key) + 86_400 });
    else {
      const [y, m] = row.key.split("-").map(Number);
      onNavigate("transactions", { ...q, from: Date.UTC(y, m - 1, 1) / 1000, to: Date.UTC(y, m, 1) / 1000 });
    }
  };

  const name = (row: ReportRow): string => (group === "category" ? categoryLabel(t, categories, row.key) : row.label);
  const totals = (rows ?? []).reduce((s, r) => ({ income: s.income + r.income, expense: s.expense + r.expense }), { income: 0, expense: 0 });

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.reports")}</h1>
          <p className="page-subtitle">{t("rep.subtitle")}</p>
        </div>
        <button className="button" onClick={() => void exportCsv()}>{t("tx.export")}</button>
      </div>
      <div className="toolbar">
        <div className="segmented" role="group" aria-label={t("rep.group")}>
          {GROUPS.map((g) => (
            <button key={g} aria-pressed={g === group} onClick={() => setGroup(g)}>{t(`rep.by.${g}` as TextKey)}</button>
          ))}
        </div>
        <CharacterPicker value={character} onChange={setCharacter} />
        <PeriodPicker value={period} onChange={setPeriod} />
      </div>
      {notice && <p className="notice">{notice}</p>}
      {rows && rows.length === 0 && (
        <div className="empty section"><div><h2>{t("tx.none")}</h2><p>{t("dash.nothing.hint")}</p></div></div>
      )}
      {rows && rows.length > 0 && (
        <div className="card section table-card">
          <table className="table">
            <thead>
              <tr>
                <th>{t(`rep.by.${group}` as TextKey)}</th>
                <th className="num">{t("dash.income")}</th>
                <th className="num">{t("dash.expense")}</th>
                <th className="num">{t("dash.profit")}</th>
                {group === "item" && <th className="num">{t("rep.sold")}</th>}
                {group === "item" && <th className="num">{t("rep.bought")}</th>}
                <th className="num">{t("rep.count")}</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={row.key} className="clickable" tabIndex={0} onClick={() => open(row)}
                  onKeyDown={(e) => { if (e.key === "Enter") open(row); }}>
                  <td>{name(row)}</td>
                  <td className="num"><Money copper={row.income} /></td>
                  <td className="num"><Money copper={row.expense} /></td>
                  <td className="num"><Money copper={row.profit} signed /></td>
                  {group === "item" && <td className="num">{row.quantitySold || "—"}</td>}
                  {group === "item" && <td className="num">{row.quantityBought || "—"}</td>}
                  <td className="num">{row.count}{row.unknown > 0 && <span className="hint" title={t("money.unknown")}> ({t("dash.unknown", { count: row.unknown })})</span>}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <td><b>{t("rep.total")}</b></td>
                <td className="num"><Money copper={totals.income} /></td>
                <td className="num"><Money copper={totals.expense} /></td>
                <td className="num"><Money copper={totals.income - totals.expense} signed /></td>
                {group === "item" && <td />}
                {group === "item" && <td />}
                <td />
              </tr>
            </tfoot>
          </table>
        </div>
      )}
    </>
  );
}
