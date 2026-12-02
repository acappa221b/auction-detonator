import { useEffect, useState, type JSX } from "react";
import type { FinanceSummary, TxFilter } from "../../../common/api";
import { categoryLabel, CharacterPicker, Money, PeriodPicker, periodQuery, ProfitChart, useCategories, type PeriodId } from "../components";
import { useApp } from "../context";
import { SetupSteps, useSetup } from "../Setup";
import type { ModuleId } from "../modules";
import { ItemName } from "../Item";
import { ProjectCostsCard } from "../ProjectCosts";
import { MarketHeatmapCard } from "../MarketHeatmap";

export type Navigate = (id: ModuleId, filter?: Partial<TxFilter>) => void;

/** Phase 3: income, expense and profit of the period; every number opens its transactions. */
export function Dashboard({ onNavigate }: { onNavigate: Navigate }): JSX.Element {
  const { t, dataVersion, sync } = useApp();
  const categories = useCategories();
  const [period, setPeriod] = useState<PeriodId>("30d");
  const [character, setCharacter] = useState<string | null>(null);
  const [summary, setSummary] = useState<FinanceSummary | null>(null);
  const [previous, setPrevious] = useState<FinanceSummary | null>(null);
  const { setup, reload } = useSetup();
  const events = dataVersion;

  useEffect(() => {
    const q = periodQuery(period, character);
    void window.apedo.financeSummary(q).then(setSummary);
    // The same length of time just before: "how am I doing" at a glance.
    if (q.from !== null) {
      const length = Math.floor(Date.now() / 1000) - q.from;
      void window.apedo.financeSummary({ from: q.from - length, to: q.from, character }).then(setPrevious);
    } else {
      setPrevious(null);
    }
  }, [period, character, events]);

  const query = periodQuery(period, character);
  const open = (filter: Partial<TxFilter>): void => onNavigate("transactions", { from: query.from, to: query.to, character, ...filter });
  const empty = summary !== null && summary.income.count + summary.expense.count + summary.transfers.count === 0;
  const hadBefore = previous !== null && previous.income.count + previous.expense.count > 0;
  const delta = summary && hadBefore && previous ? summary.profit - previous.profit : null;
  const margin = summary && summary.income.total > 0 ? Math.round((summary.profit / summary.income.total) * 100) : null;

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("dash.title")}</h1>
          <p className="page-subtitle">{t("dash.money.subtitle")}</p>
        </div>
        <div className="row wrap">
          <CharacterPicker value={character} onChange={setCharacter} />
          <PeriodPicker value={period} onChange={setPeriod} />
        </div>
      </div>

      {setup && setup.step !== "ready" && (
        <div className="card section">
          <h2>{t("setup.title")}</h2>
          <p className="hint" style={{ marginTop: 0 }}>{t("setup.subtitle")}</p>
          <SetupSteps setup={setup} reload={reload} />
        </div>
      )}

      {empty && setup?.step === "ready" && (
        <div className="card section">
          {period === "all" && !character ? (
            <>
              <h2>{t("dash.ready.title")}</h2>
              <p className="hint">{t("dash.ready.text", { characters: setup.characters, prices: sync?.totals.prices ?? 0 })}</p>
              <div className="row wrap">
                <button className="button" onClick={() => onNavigate("inventory")}>{t("dash.ready.inventory")}</button>
                <button className="button" onClick={() => onNavigate("search")}>{t("dash.ready.search")}</button>
              </div>
            </>
          ) : (
            <>
              <h2>{t("dash.nothing")}</h2>
              <p className="hint">{t("dash.nothing.hint")}</p>
            </>
          )}
        </div>
      )}

      {summary && !empty && (
        <>
          <div className="grid kpis">
            <button className="card kpi" onClick={() => open({ type: "income" })}>
              <h2>{t("dash.income")}</h2>
              <div className="value"><Money copper={summary.income.total} /></div>
              <div className="hint">{t("dash.count", { count: summary.income.count })}{summary.income.unknown > 0 && ` · ${t("dash.unknown", { count: summary.income.unknown })}`}</div>
            </button>
            <button className="card kpi" onClick={() => open({ type: "expense" })}>
              <h2>{t("dash.expense")}</h2>
              <div className="value"><Money copper={summary.expense.total} /></div>
              <div className="hint">{t("dash.count", { count: summary.expense.count })}{summary.expense.unknown > 0 && ` · ${t("dash.unknown", { count: summary.expense.unknown })}`}</div>
            </button>
            <button className="card kpi accent" onClick={() => open({ type: "profit" })}>
              <h2>{t("dash.profit")}</h2>
              <div className="value"><Money copper={summary.profit} signed /></div>
              {delta !== null ? (
                <div className={`delta ${delta >= 0 ? "up" : "down"}`}>
                  <span aria-hidden="true">{delta >= 0 ? "▲" : "▼"}</span><Money copper={delta} signed /><span>{t("dash.vsPrevious")}</span>
                </div>
              ) : <div className="hint">{t("dash.profit.hint")}</div>}
              {margin !== null && <div className="hint">{t("dash.margin", { pct: margin })}</div>}
            </button>
            <button className="card kpi" onClick={() => open({ type: "transfer" })}>
              <h2>{t("dash.transfers")}</h2>
              {summary.transfers.count > 0 ? (
                <>
                  <div className="value"><Money copper={summary.transfers.total} /></div>
                  <div className="hint">{t("dash.transfers.hint")}</div>
                </>
              ) : (
                <>
                  <div className="value muted">—</div>
                  <div className="hint">{t("dash.transfers.none")}</div>
                </>
              )}
            </button>
          </div>

          <div className="card section chart-card">
            <h2>{summary.series.unit === "day" ? t("dash.chart.day") : t("dash.chart.month")}</h2>
            <ProfitChart points={summary.series.points} unit={summary.series.unit} />
            <div className="legend">
              <span className="sw income" />{t("dash.income")} <span className="sw expense" />{t("dash.expense")}
              <span className="sw profit" />{t("dash.profit")}
            </div>
          </div>

          <div className="columns section">
            <div className="card">
              <h2>{t("dash.byCategory")}</h2>
              <ul className="bars">
                {summary.byCategory.map((c) => {
                  const max = Math.max(1, ...summary.byCategory.map((x) => x.amount.total));
                  return (
                    <li key={c.categoryId}>
                      <button onClick={() => open({ category: c.categoryId })}>
                        <span className="bar-label" title={categoryLabel(t, categories, c.categoryId)}>{categoryLabel(t, categories, c.categoryId)}</span>
                        <span className={`bar ${c.kind}`} style={{ width: `${Math.max(2, (c.amount.total / max) * 100)}%` }} />
                        <Money copper={c.kind === "expense" ? -c.amount.total : c.amount.total} signed />
                      </button>
                    </li>
                  );
                })}
              </ul>
            </div>
            <div className="card">
              <h2>{t("dash.topItems")}</h2>
              {summary.topItems.length === 0 ? <div className="hint">{t("dash.topItems.none")}</div> : (
                <table className="table">
                  <tbody>
                    {summary.topItems.map((i) => (
                      <tr key={i.itemName} className="clickable" onClick={() => open({ search: i.itemName })}>
                        <td><ItemName id={i.itemId} name={i.itemName} /></td>
                        <td className="num"><Money copper={i.profit} signed /></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
            <div className="card">
              <h2>{t("dash.byCharacter")}</h2>
              <table className="table">
                <tbody>
                  {summary.byCharacter.map((c) => (
                    <tr key={c.characterKey} className="clickable" onClick={() => open({ character: c.characterKey })}>
                      <td>{c.name}</td>
                      <td className="num"><Money copper={c.profit} signed /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
          {summary.neutral.count > 0 && (
            <p className="hint section">
              <button className="link" onClick={() => open({ type: "neutral" })}>{t("dash.neutral", { count: summary.neutral.count })}</button>
            </p>
          )}
        </>
      )}

      <MarketHeatmapCard onOpenItem={(itemId) => onNavigate("search", { itemId })} />

      <ProjectCostsCard />
    </>
  );
}
