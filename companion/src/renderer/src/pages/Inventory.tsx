import { useEffect, useMemo, useState, type JSX } from "react";
import type { InventoryOwner, InventoryRow, InventorySource, InventoryView } from "../../../common/api";
import { Money } from "../components";
import { useApp } from "../context";
import { ago, type TextKey } from "../i18n";
import { ItemName } from "../Item";

/** A part older than this is marked as old: the alt has not opened it for a while. */
const OLD_SECONDS = 7 * 86_400;
const PAGE = 200;
const SOURCES: InventorySource[] = ["bags", "bank", "mail", "auctions", "account", "guild"];

/**
 * Everything your characters can sell, in one list: each item in each place, with the auction house
 * price of one at the last scan and the total. Pick the characters to show; the total at the bottom
 * is the total of the whole list shown.
 */
export function Inventory(): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const [view, setView] = useState<InventoryView | null>(null);
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [source, setSource] = useState<InventorySource | null>(null);
  const [search, setSearch] = useState("");
  const [shown, setShown] = useState(PAGE);
  const language = settings?.language ?? "pt-BR";

  useEffect(() => {
    void window.apedo.inventory().then(setView);
  }, [dataVersion]);

  const ownerName = useMemo(() => {
    const map = new Map<string, string>();
    for (const o of view?.owners ?? []) map.set(o.owner, nameOf(o, t));
    return map;
  }, [view, t]);

  const rows = useMemo(() => {
    const q = search.trim().toLowerCase();
    const mailGold = t("inv.mailGold").toLowerCase();
    return (view?.rows ?? []).filter((r) =>
      (picked.size === 0 || picked.has(r.owner))
      && (!source || r.source === source)
      && (!q || (r.itemId === null ? mailGold.includes(q) : (r.name ?? "").toLowerCase().includes(q) || String(r.itemId) === q)));
  }, [view, picked, source, search, t]);

  const sum = useMemo(() => rows.reduce((s, r) => s + (r.total ?? 0), 0), [rows]);

  if (!view) return <h1 className="page-title">{t("nav.inventory")}</h1>;

  const agoS = (s: number | null): string => (s === null ? t("inv.noDate") : ago(language, s * 1000));
  const filtered = picked.size > 0 || source !== null || search !== "";
  const toggle = (owner: string): void => {
    const next = new Set(picked);
    if (next.has(owner)) next.delete(owner);
    else next.add(owner);
    setPicked(next);
    setShown(PAGE);
  };

  return (
    <>
      <div className="page-head">
        <h1 className="page-title">{t("nav.inventory")}</h1>
        <p className="page-subtitle">{t("inv.subtitle")}</p>
      </div>

      {view.owners.length === 0 ? (
        <div className="empty"><div><h2>{t("inv.none")}</h2><p>{t("inv.none.hint")}</p></div></div>
      ) : (
        <>
          <div className="owner-chips" role="group" aria-label={t("inv.owners")}>
            <span className="hint">{t("inv.owners")}</span>
            <button className="chip" aria-pressed={picked.size === 0} onClick={() => { setPicked(new Set()); setShown(PAGE); }}>
              {t("inv.owners.all")}
            </button>
            {view.owners.map((o) => (
              <button key={o.owner} className="chip" aria-pressed={picked.has(o.owner)} onClick={() => toggle(o.owner)}>
                <span className={`class-dot ${o.class?.toLowerCase() ?? o.kind}`} aria-hidden="true" />
                {nameOf(o, t)}
              </button>
            ))}
          </div>

          <div className="toolbar section">
            <input className="input" type="search" placeholder={t("inv.search")} aria-label={t("inv.search")} value={search}
              onChange={(e) => { setSearch(e.target.value); setShown(PAGE); }} />
            <select className="select compact" aria-label={t("inv.source")} value={source ?? ""}
              onChange={(e) => { setSource((e.target.value || null) as InventorySource | null); setShown(PAGE); }}>
              <option value="">{t("inv.source.all")}</option>
              {SOURCES.map((s) => <option key={s} value={s}>{t(`inv.src.${s}` as TextKey)}</option>)}
            </select>
            {filtered && (
              <button className="button" onClick={() => { setPicked(new Set()); setSource(null); setSearch(""); setShown(PAGE); }}>{t("tx.clear")}</button>
            )}
          </div>

          <p className="hint inv-notes">
            {view.priceAt !== null && <span>{t("inv.priceAt", { ago: agoS(view.priceAt) })}</span>}
            {view.bound > 0 && <span>{t("inv.bound", { count: view.bound.toLocaleString() })}</span>}
          </p>

          {rows.length === 0 ? (
            <div className="empty"><div><h2>{t("inv.nothing")}</h2><p>{t("tx.none.filter")}</p></div></div>
          ) : (
            <div className="card table-card" tabIndex={0} role="region" aria-label={t("nav.inventory")}>
              <table className="table data">
                <thead>
                  <tr>
                    <th>{t("inv.col.owner")}</th>
                    <th>{t("inv.col.where")}</th>
                    <th>{t("tx.col.item")}</th>
                    <th className="num">{t("inv.col.qty")}</th>
                    <th className="num">{t("inv.col.price")}</th>
                    <th className="num">{t("inv.col.sum")}</th>
                    <th>{t("inv.col.seen")}</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.slice(0, shown).map((r) => (
                    <Row key={`${r.owner}|${r.source}|${r.itemId ?? "gold"}`} row={r} owner={ownerName.get(r.owner) ?? r.owner} agoS={agoS} />
                  ))}
                </tbody>
                <tfoot>
                  <tr className="sum-row">
                    <td colSpan={5}>
                      <b>{t("inv.sum")}</b>
                      <span className="hint"> · {t("inv.sum.hint", { count: rows.length.toLocaleString() })}</span>
                    </td>
                    <td className="num"><b><Money copper={sum} /></b></td>
                    <td />
                  </tr>
                </tfoot>
              </table>
              {rows.length > shown && (
                <div className="row pager">
                  <span className="hint">{t("inv.showing", { shown, total: rows.length })}</span>
                  <div className="topbar-spacer" />
                  <button className="button" onClick={() => setShown((n) => n + PAGE)}>{t("inv.more")}</button>
                </div>
              )}
            </div>
          )}
        </>
      )}
    </>
  );
}

function nameOf(o: InventoryOwner, t: (key: TextKey) => string): string {
  if (o.kind === "account") return t("inv.src.account");
  if (o.kind === "guild") return `<${o.name}>`;
  return o.name;
}

function Row({ row, owner, agoS }: { row: InventoryRow; owner: string; agoS(s: number | null): string }): JSX.Element {
  const { t } = useApp();
  const old = row.at !== null && Date.now() / 1000 - row.at > OLD_SECONDS;
  const gold = row.itemId === null;
  return (
    <tr>
      <td className="cut" title={owner}>{owner}</td>
      <td className="nowrap">{t(`inv.src.${row.source}` as TextKey)}</td>
      <td className="cut">{gold ? <span className="gold-line">{t("inv.mailGold")}</span> : <ItemName id={row.itemId} name={row.name} />}</td>
      <td className="num">{gold ? "—" : row.quantity.toLocaleString()}</td>
      <td className="num">{gold ? "—" : <Money copper={row.unit} />}</td>
      <td className="num"><Money copper={row.total} /></td>
      <td className={old || row.at === null ? "nowrap age-old" : "nowrap"} title={row.at ? new Date(row.at * 1000).toLocaleString() : undefined}>
        {old ? `⚠ ${agoS(row.at)}` : agoS(row.at)}
      </td>
    </tr>
  );
}
