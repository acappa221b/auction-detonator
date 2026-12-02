import { useEffect, useState, type JSX } from "react";
import type { AuctionRow, AuctionState, AuctionsView } from "../../../common/api";
import { Money } from "../components";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";
import { ItemName } from "../Item";

const STATES: Array<AuctionState | null> = [null, "active", "undercut", "sold", "expired", "cancelled", "unknown"];

/**
 * Phase 5: your auctions and what happened to each one. Sold, expired and cancelled come only from
 * the auction house mail; an auction that ended without its mail is "unknown" (never "sold").
 */
export function Auctions(): JSX.Element {
  const { t, dataVersion } = useApp();
  const [view, setView] = useState<AuctionsView | null>(null);
  const [state, setState] = useState<AuctionState | null>(null);
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.auctions().then(setView);
  }, [events]);

  const rows = (view?.rows ?? []).filter((r) => !state || r.state === state);
  const c = view?.counts;
  return (
    <>
      <div className="page-head">
        <h1 className="page-title">{t("nav.auctions")}</h1>
        <p className="page-subtitle">{t("auc.subtitle")}</p>
      </div>
      {view && view.rows.length === 0 ? (
        <div className="empty"><div><h2>{t("auc.none")}</h2><p>{t("auc.none.hint")}</p></div></div>
      ) : view && c && (
        <>
          <div className="grid kpis">
            <div className="card kpi static">
              <h2>{t("auc.active")}</h2>
              <div className="value">{(c.active + c.undercut).toLocaleString()}</div>
              <div className="hint">{t("auc.listed")} <Money copper={view.listedValue} /></div>
            </div>
            <div className={`card kpi static${c.undercut > 0 ? " warn" : ""}`}>
              <h2>{t("auc.state.undercut")}</h2>
              <div className="value">{c.undercut.toLocaleString()}</div>
              <div className="hint">{t("auc.undercut.hint")}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("auc.done")}</h2>
              <div className="value">{(c.sold + c.expired + c.cancelled).toLocaleString()}</div>
              <div className="hint">{t("auc.done.hint", { sold: c.sold, expired: c.expired, cancelled: c.cancelled })}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("auc.state.unknown")}</h2>
              <div className="value">{c.unknown.toLocaleString()}</div>
              <div className="hint">{t("auc.unknown.hint")}</div>
            </div>
          </div>
          <div className="toolbar section">
            <div className="segmented" role="group" aria-label={t("auc.filter")}>
              {STATES.map((s) => (
                <button key={s ?? "all"} aria-pressed={state === s} onClick={() => setState(s)}>
                  {s ? `${t(`auc.state.${s}` as TextKey)} (${c[s]})` : t("de.origin.all")}
                </button>
              ))}
            </div>
          </div>
          {rows.length === 0 ? (
            <div className="empty"><div><h2>{t("auc.none")}</h2><p>{t("tx.none.filter")}</p></div></div>
          ) : <AuctionsTable rows={rows} />}
        </>
      )}
    </>
  );
}

export function AuctionsTable({ rows }: { rows: AuctionRow[] }): JSX.Element {
  const { t, settings } = useApp();
  const language = settings?.language ?? "pt-BR";
  const nowS = Date.now() / 1000;
  const left = (r: AuctionRow): string => {
    if (r.resolvedAt !== null) return ago(language, r.resolvedAt * 1000);
    if (r.endsAt === null) return "—";
    const s = r.endsAt - nowS;
    if (s <= 0) return t("auc.ended", { date: ago(language, r.endsAt * 1000) });
    return s >= 3600 ? t("auc.leftH", { n: Math.floor(s / 3600) }) : t("auc.leftM", { n: Math.max(1, Math.floor(s / 60)) });
  };
  return (
    <div className="card table-card" tabIndex={0} role="region" aria-label={t("nav.auctions")}>
      <table className="table data">
        <thead>
          <tr>
            <th>{t("tx.col.item")}</th>
            <th>{t("tx.col.character")}</th>
            <th className="num">{t("tx.col.qty")}</th>
            <th className="num">{t("inv.col.price")}</th>
            <th className="num">{t("inv.col.value")}</th>
            <th>{t("auc.col.state")}</th>
            <th>{t("auc.col.when")}</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={`${r.owner}|${i}|${r.itemId}|${r.endsAt}`}>
              <td className="cut"><ItemName id={r.itemId} name={r.itemName} /></td>
              <td className="cut" title={r.ownerName}>{r.ownerName}</td>
              <td className="num">{r.quantity.toLocaleString()}</td>
              <td className="num"><Money copper={r.unitPrice} /></td>
              <td className="num"><Money copper={r.unitPrice === null ? null : r.unitPrice * r.quantity} /></td>
              <td className="nowrap">
                <span className={`badge state-${r.state}`}>{t(`auc.state.${r.state}` as TextKey)}</span>
                {r.lowestNow !== null && <span className="hint"> {t("auc.cheaper")} <Money copper={r.lowestNow} /></span>}
              </td>
              <td className="nowrap">{left(r)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
