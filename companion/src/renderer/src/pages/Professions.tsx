import { useEffect, useState, type JSX } from "react";
import type { ProfessionsView } from "../../../common/api";
import { CharacterPicker, formatDate, Money, PeriodPicker, periodQuery, ProfitChart, type PeriodId } from "../components";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";
import { ItemName } from "../Item";
import { formatMoney } from "@apedo/shared";

/**
 * The gold your characters made with their professions: what they crafted and sold, what the
 * materials cost (at today's prices: an estimate), the margin, what to craft now, every
 * character's professions, cooldowns and the crafting queue.
 */
export function Professions(): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const [period, setPeriod] = useState<PeriodId>("30d");
  const [character, setCharacter] = useState<string | null>(null);
  const [view, setView] = useState<ProfessionsView | null>(null);
  const [showAll, setShowAll] = useState(false);
  const language = settings?.language ?? "pt-BR";
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.professions(periodQuery(period, character)).then(setView);
  }, [period, character, events]);

  const v = view;
  const nothing = v !== null && v.characters.length === 0 && v.items.length === 0;
  const opportunities = (v?.opportunities ?? []).slice(0, showAll ? 60 : 12);
  const maxProf = Math.max(1, ...(v?.byProfession ?? []).map((p) => p.revenue));
  const pct = (m: number | null): string => (m === null ? "—" : `${m >= 0 ? "+" : ""}${Math.round(m * 100)}%`);

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.professions")}</h1>
          <p className="page-subtitle">{t("pr.subtitle")}</p>
        </div>
        <div className="row wrap">
          <CharacterPicker value={character} onChange={setCharacter} />
          <PeriodPicker value={period} onChange={setPeriod} />
        </div>
      </div>

      {nothing && <div className="empty"><div><h2>{t("pr.none")}</h2><p>{t("pr.none.hint")}</p></div></div>}

      {v && !nothing && (
        <>
          <div className="grid kpis">
            <div className="card kpi static">
              <h2>{t("pr.revenue")}</h2>
              <div className="value"><Money copper={v.totals.revenue} /></div>
              <div className="hint">{t("pr.units", { units: v.totals.units.toLocaleString(), items: v.totals.items })}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("pr.cost")}</h2>
              <div className="value"><Money copper={v.totals.cost} /></div>
              <div className="hint">{v.totals.costUnknown > 0 ? t("pr.cost.unknown", { count: v.totals.costUnknown }) : t("pr.cost.hint")}</div>
            </div>
            <div className="card kpi static accent">
              <h2>{t("pr.profit")}</h2>
              <div className="value"><Money copper={v.totals.profit} signed /></div>
              <div className="hint">{t("pr.margin", { pct: pct(v.totals.margin) })}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("pr.bought")}</h2>
              <div className="value"><Money copper={v.totals.materialsBought} /></div>
              <div className="hint">{t("pr.bought.hint")}</div>
            </div>
          </div>

          <div className="card section chart-card">
            <h2>{t("pr.chart")}</h2>
            <ProfitChart points={v.series.points} unit={v.series.unit} />
            <div className="legend">
              <span className="sw income" />{t("pr.legend.sales")} <span className="sw expense" />{t("pr.legend.materials")}
              <span className="sw profit" />{t("pr.legend.profit")}
            </div>
          </div>

          <div className="columns section">
            <div className="card">
              <h2>{t("pr.byProfession")}</h2>
              {v.byProfession.length === 0 ? <p className="hint">{t("pr.noSales")}</p> : (
                <ul className="bars static">
                  {v.byProfession.map((p) => (
                    <li key={p.profession}>
                      <span className="bar-label" title={p.profession}>{p.profession}</span>
                      <span className="bar income" style={{ width: `${Math.max(2, (p.revenue / maxProf) * 100)}%` }} />
                      <Money copper={p.revenue} />
                    </li>
                  ))}
                </ul>
              )}
            </div>
            {v.characters.map((c) => (
              <div key={c.characterKey} className="card">
                <div className="owner-head">
                  <span className={`class-dot ${c.class?.toLowerCase() ?? ""}`} aria-hidden="true" />
                  <h2 className="flush" title={c.characterName}>{c.characterName}</h2>
                </div>
                <ul className="skills">
                  {c.professions.map((p) => (
                    <li key={p.name}>
                      <div className="skill-head">
                        <span>{p.name}</span>
                        <span className="hint">{p.rank}/{p.max} · {t("pr.recipes", { count: p.recipes })}</span>
                      </div>
                      <div className="meter" role="meter" aria-label={p.name} aria-valuemin={0} aria-valuemax={p.max} aria-valuenow={p.rank}>
                        <span style={{ width: `${p.max > 0 ? Math.min(100, (p.rank / p.max) * 100) : 0}%` }} />
                      </div>
                    </li>
                  ))}
                </ul>
                {c.cooldowns.length > 0 && (
                  <ul className="cooldowns">
                    {c.cooldowns.map((cd) => {
                      const ready = cd.readyAt <= Date.now() / 1000;
                      return (
                        <li key={cd.name}>
                          <span>{cd.name}</span>
                          <span className={ready ? "ready" : "hint"}>{ready ? t("pr.ready") : t("pr.readyIn", { when: formatDate(cd.readyAt, language) })}</span>
                        </li>
                      );
                    })}
                  </ul>
                )}
              </div>
            ))}
          </div>

          <h2 className="section-title">{t("pr.items")}</h2>
          {v.items.length === 0 ? (
            <div className="empty"><div><h2>{t("pr.noSales")}</h2><p>{t("pr.noSales.hint")}</p></div></div>
          ) : (
            <div className="card table-card" tabIndex={0} role="region" aria-label={t("pr.items")}>
              <table className="table data">
                <thead>
                  <tr>
                    <th>{t("tx.col.item")}</th>
                    <th>{t("pr.col.profession")}</th>
                    <th className="num">{t("rep.sold")}</th>
                    <th className="num">{t("pr.col.revenue")}</th>
                    <th className="num">{t("pr.col.avg")}</th>
                    <th className="num">{t("pr.col.cost")}</th>
                    <th className="num">{t("pr.col.profit")}</th>
                    <th className="num">{t("pr.col.margin")}</th>
                    <th>{t("pr.col.last")}</th>
                  </tr>
                </thead>
                <tbody>
                  {v.items.map((i) => (
                    <tr key={i.itemId ?? i.name}>
                      <td className="cut" title={i.crafters.join(", ")}>
                        <ItemName id={i.itemId} name={i.name} />
                        {i.farmedShare >= 0.995 && <span className="tag" title={t("pr.farmed.hint")}>{t("pr.farmed")}</span>}
                        {i.farmedShare > 0.005 && i.farmedShare < 0.995 && (
                          <span className="tag" title={t("pr.farmed.hint")}>{t("pr.farmedPart", { pct: Math.round(i.farmedShare * 100) })}</span>
                        )}
                      </td>
                      <td className="cut" title={i.professions.join(", ")}>{i.professions.join(", ") || "—"}</td>
                      <td className="num">{i.unitsSold.toLocaleString()}</td>
                      <td className="num"><Money copper={i.revenue} /></td>
                      <td className="num"><Money copper={i.avgPrice} /></td>
                      <td className="num" title={i.marketCostEach !== null ? t("pr.cost.market", { cost: formatMoney(i.marketCostEach) }) : undefined}>
                        <Money copper={i.costEach} />
                      </td>
                      <td className="num">{i.profit === null ? <Money copper={null} /> : <Money copper={i.profit} signed />}</td>
                      <td className="num"><span className={i.margin === null ? "muted" : i.margin >= 0 ? "change down" : "change up"}>{pct(i.margin)}</span></td>
                      <td className="nowrap">{i.lastSale ? ago(language, i.lastSale * 1000) : "—"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          <div className="row page-head section">
            <div>
              <h2 className="section-title flush">{t("pr.now")}</h2>
              <p className="hint">{t("pr.now.hint")}</p>
            </div>
            {(v.opportunities.length ?? 0) > 12 && (
              <button className="button" onClick={() => setShowAll((s) => !s)}>{showAll ? t("pr.less") : t("pr.more", { count: v.opportunities.length })}</button>
            )}
          </div>
          <div className="card table-card" tabIndex={0} role="region" aria-label={t("pr.now")}>
            <table className="table data">
              <thead>
                <tr>
                  <th>{t("pr.col.recipe")}</th>
                  <th>{t("pr.col.who")}</th>
                  <th className="num">{t("pr.col.cost")}</th>
                  <th className="num">{t("pr.col.sells")}</th>
                  <th className="num">{t("pr.col.profit")}</th>
                  <th className="num">{t("pr.col.margin")}</th>
                  <th className="num">{t("ah.col.soldDay")}</th>
                </tr>
              </thead>
              <tbody>
                {opportunities.map((o) => (
                  <tr key={o.recipeId}>
                    <td className="cut" title={o.missing.length ? t("pr.missing", { items: o.missing.join(", ") }) : `${o.itemName} · ${o.profession ?? ""}`}>
                      <ItemName id={o.itemId} name={o.itemName} />{o.missing.length > 0 && <span className="tag">{t("pr.noPrice")}</span>}
                    </td>
                    <td className="cut" title={o.crafters.join(", ")}>{o.crafters.join(", ")}</td>
                    <td className="num"><Money copper={o.costEach} /></td>
                    <td className="num">
                      <Money copper={o.sellEach} />
                      {o.sellSource && <span className="hint"> {t(`pr.source.${o.sellSource}` as TextKey)}</span>}
                    </td>
                    <td className="num">{o.profit === null ? <Money copper={null} /> : <Money copper={o.profit} signed />}</td>
                    <td className="num"><span className={o.margin === null ? "muted" : o.margin >= 0 ? "change down" : "change up"}>{pct(o.margin)}</span></td>
                    <td className="num">{o.soldPerDay === null ? "—" : o.soldPerDay.toLocaleString()}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {v.queue.length > 0 && (
            <div className="card section">
              <h2>{t("pr.queue")}</h2>
              <table className="table data">
                <thead>
                  <tr>
                    <th>{t("pr.col.recipe")}</th>
                    <th className="num">{t("pr.col.target")}</th>
                    <th className="num">{t("pr.col.have")}</th>
                    <th className="num">{t("pr.col.toMake")}</th>
                    <th className="num">{t("pr.col.cost")}</th>
                  </tr>
                </thead>
                <tbody>
                  {v.queue.map((q) => (
                    <tr key={q.recipeId}>
                      <td className="cut" title={q.profession ?? undefined}><ItemName name={q.name} /></td>
                      <td className="num">{q.target}</td>
                      <td className="num">{q.have}</td>
                      <td className="num">{q.missing > 0 ? q.missing : "—"}</td>
                      <td className="num"><Money copper={q.costEach} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  );
}
