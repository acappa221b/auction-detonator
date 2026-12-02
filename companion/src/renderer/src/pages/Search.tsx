import { useEffect, useState, type JSX } from "react";
import type { HourlyView, ItemDetail, MarketInfo, MarketQuery, MarketRow, PriceSource, Language } from "../../../common/api";
import { formatDate, Money } from "../components";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";
import { PriceChart } from "../PriceChart";
import { HourlySection, NowChip } from "../HourlySection";
import { HourlyTable } from "../HourlyTable";
import { AuctionsTable } from "./Auctions";
import { ItemName } from "../Item";

const SORTS: Array<MarketQuery["sort"]> = ["value", "sold", "change", "name"];

/** Phase 5: every item the auction house showed you, and the page of each one. */
export function Search({ focus }: { focus: number | null }): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const [markets, setMarkets] = useState<MarketInfo[]>([]);
  const [market, setMarket] = useState<string | null>(null);
  const [search, setSearch] = useState("");
  const [sort, setSort] = useState<MarketQuery["sort"]>("value");
  const [rows, setRows] = useState<MarketRow[] | null>(null);
  const [item, setItem] = useState<number | null>(focus);
  // Prices (every item the auction house showed you) or Hour by hour (your items: HourlyTable).
  const [view, setViewState] = useState<"prices" | "hourly">(() => {
    try {
      return sessionStorage.getItem("searchView") === "hourly" ? "hourly" : "prices";
    } catch {
      return "prices";
    }
  });
  const setView = (next: "prices" | "hourly"): void => {
    setViewState(next);
    try {
      sessionStorage.setItem("searchView", next);
    } catch {
      // a blocked storage: the view is only kept until the screen changes
    }
  };
  const language = settings?.language ?? "pt-BR";
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.markets().then(setMarkets);
  }, [events]);

  useEffect(() => {
    if (view !== "prices") return;
    const timer = setTimeout(() => {
      void window.apedo.searchMarket({ market, search, sort, limit: 300 }).then(setRows);
    }, 120);
    return () => clearTimeout(timer);
  }, [market, search, sort, events, view]);

  if (item !== null) return <ItemPage itemId={item} market={market} onBack={() => setItem(null)} />;

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.search")}</h1>
          <p className="page-subtitle">{view === "hourly" ? t("hr.list.hint", { max: 150 }) : t("ah.subtitle")}</p>
        </div>
        {markets.length > 1 && (
          <select className="select compact" aria-label={t("ah.market")} value={market ?? markets[0]?.key ?? ""} onChange={(e) => setMarket(e.target.value)}>
            {markets.map((m) => <option key={m.key} value={m.key}>{m.key} ({m.items})</option>)}
          </select>
        )}
      </div>
      <div className="toolbar">
        <div className="segmented" role="group" aria-label={t("hr.view.label")}>
          <button aria-pressed={view === "prices"} onClick={() => setView("prices")}>{t("hr.view.prices")}</button>
          <button aria-pressed={view === "hourly"} onClick={() => setView("hourly")}>{t("hr.view.hourly")}</button>
        </div>
        <input className="input" type="search" autoFocus placeholder={t("ah.search")} aria-label={t("ah.search")} value={search}
          onChange={(e) => setSearch(e.target.value)} />
        {view === "prices" && (
          <div className="segmented" role="group" aria-label={t("ah.sort")}>
            {SORTS.map((s) => <button key={s} aria-pressed={sort === s} onClick={() => setSort(s)}>{t(`ah.sort.${s}` as TextKey)}</button>)}
          </div>
        )}
      </div>
      {view === "hourly" && <HourlyTable market={market} search={search} onOpen={setItem} />}
      {view === "prices" && rows && rows.length === 0 && (
        <div className="empty"><div><h2>{t("ah.none")}</h2><p>{t(search ? "tx.none.filter" : "ah.none.hint")}</p></div></div>
      )}
      {view === "prices" && rows && rows.length > 0 && (
        <div className="card table-card">
          <table className="table data">
            <thead>
              <tr>
                <th>{t("tx.col.item")}</th>
                <th className="num">{t("ah.col.price")}</th>
                <th>{t("ah.col.source")}</th>
                <th className="num">{t("ah.col.typical")}</th>
                <th className="num">{t("ah.col.change")}</th>
                <th className="num">{t("ah.col.soldDay")}</th>
                <th className="num">{t("ah.col.soldPrice")}</th>
                <th className="num">{t("ah.col.owned")}</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.itemId} className="clickable" tabIndex={0} onClick={() => setItem(r.itemId)}
                  onKeyDown={(e) => { if (e.key === "Enter") setItem(r.itemId); }}>
                  <td className="cut"><ItemName id={r.itemId} name={r.name} /></td>
                  <td className="num"><Money copper={r.price} /></td>
                  <td className="nowrap"><SourceTag source={r.source} at={r.priceAt} language={language} /></td>
                  <td className="num"><Money copper={r.typical7} /></td>
                  <td className="num"><Change value={r.change7} /></td>
                  <td className="num">{r.soldPerDay === null ? "—" : r.soldPerDay.toLocaleString()}</td>
                  <td className="num"><Money copper={r.soldPrice} /></td>
                  <td className="num">{r.owned > 0 ? r.owned.toLocaleString() : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

export function SourceTag({ source, at, language }: { source: PriceSource | null; at: number | null; language: Language }): JSX.Element {
  const { t } = useApp();
  if (!source) return <span className="hint">—</span>;
  return (
    <span className={`source ${source}`} title={at ? new Date(at * 1000).toLocaleString() : undefined}>
      {t(`ah.source.${source}` as TextKey)}{at ? ` · ${ago(language, at * 1000)}` : ""}
    </span>
  );
}

function Change({ value }: { value: number | null }): JSX.Element {
  if (value === null) return <span className="muted">—</span>;
  const pct = Math.round(value * 100);
  // Far above the typical price: a bait or a joke listing, not a real move.
  if (pct > 500) return <span className="change up" title={`+${pct.toLocaleString()}%`}>&gt; +500%</span>;
  if (pct < -90) return <span className="change down" title={`${pct}%`}>&lt; -90%</span>;
  return <span className={pct > 0 ? "change up" : pct < 0 ? "change down" : "change"}>{pct > 0 ? "+" : ""}{pct}%</span>;
}

function ItemPage({ itemId, market, onBack }: { itemId: number; market: string | null; onBack(): void }): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const [d, setD] = useState<ItemDetail | null>(null);
  const [hourly, setHourly] = useState<HourlyView | null>(null);
  const language = settings?.language ?? "pt-BR";
  const clock = settings?.hourlyClock ?? "pc";
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.itemDetail(itemId, market).then(setD);
  }, [itemId, market, events]);

  // The hourly charts (HourlySection): their own call, so the page shows before they are ready.
  useEffect(() => {
    void window.apedo.itemHourly(itemId, market).then(setHourly);
  }, [itemId, market, events, clock]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === "Escape" || (e.altKey && e.key === "ArrowLeft")) onBack();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onBack]);

  const owned = d?.stock.reduce((n, s) => n + s.count, 0) ?? 0;
  return (
    <>
      <button className="button back" onClick={onBack}>← {t("ah.back")}</button>
      <div className="page-head">
        <h1 className="page-title"><ItemName id={itemId} name={d?.name ?? null} /></h1>
        <p className="page-subtitle">{t("item.subtitle", { id: itemId, market: d?.market ?? "—" })}</p>
      </div>
      {d && (
        <>
          <div className="grid kpis">
            <div className="card kpi static">
              <h2>{t("item.now")}</h2>
              <div className="value"><Money copper={d.current?.price ?? null} /></div>
              <div className="hint">{d.current ? `${t("item.onSale", { count: d.current.quantity })} · ${ago(language, d.current.at * 1000)}` : t("item.never")}</div>
              {hourly && <NowChip view={hourly} />}
            </div>
            <div className="card kpi static">
              <h2>{t("item.typical")}</h2>
              <div className="value"><Money copper={d.typical7} /></div>
              <div className="hint">{t("item.typical30")} <Money copper={d.typical30} /></div>
            </div>
            <div className="card kpi static">
              <h2>{t("item.sold7")}</h2>
              <div className="value">{d.soldUnits7.toLocaleString()}</div>
              <div className="hint">{t("item.sold7.hint")} <Money copper={d.soldPrice7} /></div>
            </div>
            <div className="card kpi static">
              <h2>{t("ah.col.owned")}</h2>
              <div className="value">{owned.toLocaleString()}</div>
              <div className="hint">{d.current && owned > 0 ? <>{t("item.worth")} <Money copper={owned * d.current.price} /></> : t("item.stock.hint")}</div>
            </div>
          </div>

          {d.community && (
            <div className="notice-card section">
              <b>{t("ah.source.community")}</b> <Money copper={d.community.price} /> · {t("item.onSale", { count: d.community.quantity })}
              {" · "}{t("item.senders", { count: d.community.senders })} · {ago(language, d.community.at * 1000)}
            </div>
          )}

          <div className="card section">
            <h2>{t("item.history")}</h2>
            <PriceChart series={d} />
          </div>

          {hourly && <HourlySection view={hourly} />}

          <div className="columns section">
            <div className="card">
              <h2>{t("item.mine")}</h2>
              <p className="hint">{t("item.mine.hint")}</p>
              {d.mine.length === 0 ? <p className="hint">{t("item.mine.none")}</p> : (
                <table className="table data">
                  <tbody>
                    {d.mine.slice(0, 12).map((m, i) => (
                      <tr key={i}>
                        <td className="nowrap">{formatDate(m.t, language, "mail_estimate")}</td>
                        <td><span className={`badge ${m.kind === "sold" ? "found" : "bought"}`}>{t(`item.kind.${m.kind}` as TextKey)}</span></td>
                        <td className="num">{m.quantity ?? "—"}</td>
                        <td className="num"><Money copper={m.unit} /></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
            <div className="card">
              <h2>{t("item.estimated")}</h2>
              <p className="hint">{t("item.estimated.hint")}</p>
              {d.sold.length === 0 ? <p className="hint">{t("item.estimated.none")}</p> : (
                <table className="table data">
                  <tbody>
                    {[...d.sold].reverse().slice(0, 12).map((s) => (
                      <tr key={s.day}>
                        <td className="nowrap">{formatDate(s.day * 86_400, language, "day")}</td>
                        <td className="num">{t("item.units", { count: s.units })}</td>
                        <td className="num"><Money copper={s.avg} /></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
            <div className="card">
              <h2>{t("item.stock")}</h2>
              {d.stock.length === 0 ? <p className="hint">{t("item.stock.none")}</p> : (
                <ul className="places plain">
                  {d.stock.map((s) => (
                    <li key={`${s.owner}|${s.source}`}>
                      <b>{s.ownerName || t("inv.src.account")}</b> · {t(`inv.src.${s.source}` as TextKey)}: {s.count.toLocaleString()}
                      <span className="hint"> · {s.at ? ago(language, s.at * 1000) : t("inv.noDate")}</span>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </div>

          {d.auctions.length > 0 && (
            <div className="section">
              <h2 className="section-title">{t("item.auctions")}</h2>
              <AuctionsTable rows={d.auctions} />
            </div>
          )}
        </>
      )}
    </>
  );
}
