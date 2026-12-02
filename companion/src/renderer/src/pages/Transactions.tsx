import { useCallback, useEffect, useState, type JSX } from "react";
import type { CategoryRuleRow, TxFilter, TxPage, TxRow } from "../../../common/api";
import { categoryLabel, CharacterPicker, formatDate, Money, useCategories } from "../components";
import { useApp } from "../context";
import type { TextKey } from "../i18n";
import { ItemName } from "../Item";

const PAGE = 100;

export const EMPTY_FILTER: TxFilter = {
  from: null, to: null, character: null, category: null, type: null, itemId: null, search: "", limit: PAGE, offset: 0,
};

const TYPES: Array<TxFilter["type"]> = ["profit", "income", "expense", "transfer", "neutral"];

/** Phase 3: every gold move, with its category, origin, confidence and state. */
export function Transactions({ initial }: { initial: Partial<TxFilter> }): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const categories = useCategories();
  const [filter, setFilter] = useState<TxFilter>({ ...EMPTY_FILTER, ...initial });
  const [page, setPage] = useState<TxPage | null>(null);
  const [open, setOpen] = useState<TxRow | null>(null);
  const [rules, setRules] = useState<CategoryRuleRow[] | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const language = settings?.language ?? "pt-BR";
  const events = dataVersion;

  const load = useCallback(async () => {
    setPage(await window.apedo.listTransactions(filter));
  }, [filter]);

  useEffect(() => {
    void load();
  }, [load, events]);

  const change = (patch: Partial<TxFilter>): void => setFilter((f) => ({ ...f, ...patch, offset: 0 }));
  const label = (id: string): string => categoryLabel(t, categories, id);

  const exportCsv = async (): Promise<void> => {
    const path = await window.apedo.exportTransactionsCsv(filter);
    setNotice(path ? t("tx.exported", { path }) : null);
  };

  const reclassify = async (row: TxRow, categoryId: string | null): Promise<void> => {
    await window.apedo.setTransactionCategory(row.id, categoryId);
    await load();
    setOpen(null);
  };

  const addRule = async (field: CategoryRuleRow["field"], value: string, categoryId: string): Promise<void> => {
    setRules(await window.apedo.addRule({ field, value, categoryId }));
    await load();
    setOpen(null);
    setNotice(t("tx.rule.added"));
  };

  const showRules = async (): Promise<void> => {
    setRules(rules ? null : await window.apedo.listRules());
  };

  const active = filter.from !== null || filter.character || filter.category || filter.type || filter.search || filter.itemId !== null;

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.transactions")}</h1>
          <p className="page-subtitle">{t("tx.subtitle")}</p>
        </div>
        <div className="row wrap">
          <button className="button" onClick={() => void showRules()}>{t("tx.rules")}</button>
          <button className="button" onClick={() => void exportCsv()}>{t("tx.export")}</button>
        </div>
      </div>

      <div className="toolbar">
        <input className="input" type="search" placeholder={t("tx.search")} aria-label={t("tx.search")} value={filter.search}
          onChange={(e) => change({ search: e.target.value })} />
        <CharacterPicker value={filter.character} onChange={(character) => change({ character })} />
        <select className="select compact" aria-label={t("tx.type")} value={filter.type ?? ""}
          onChange={(e) => change({ type: (e.target.value || null) as TxFilter["type"] })}>
          <option value="">{t("tx.type.all")}</option>
          {TYPES.map((type) => <option key={type} value={type ?? ""}>{t(`tx.type.${type}` as TextKey)}</option>)}
        </select>
        <select className="select compact" aria-label={t("tx.category")} value={filter.category ?? ""}
          onChange={(e) => change({ category: e.target.value || null })}>
          <option value="">{t("tx.category.all")}</option>
          {categories.map((c) => <option key={c.id} value={c.id}>{label(c.id)}</option>)}
        </select>
        {active && <button className="button" onClick={() => setFilter(EMPTY_FILTER)}>{t("tx.clear")}</button>}
      </div>
      {filter.from !== null && (
        <p className="hint">{t("tx.since", { date: formatDate(filter.from, language) })}</p>
      )}
      {notice && <p className="notice">{notice}</p>}

      {rules && (
        <div className="card section">
          <h2>{t("tx.rules")}</h2>
          {rules.length === 0 ? <p className="hint">{t("tx.rules.none")}</p> : (
            <table className="table">
              <tbody>
                {rules.map((r) => (
                  <tr key={r.id}>
                    <td>{t(`rule.field.${r.field}` as TextKey)} = <b>{r.value}</b></td>
                    <td>→ {label(r.categoryId)}</td>
                    <td className="num">
                      <button className="button" onClick={() => void window.apedo.deleteRule(r.id).then((list) => { setRules(list); void load(); })}>
                        {t("tx.rule.delete")}
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          <p className="hint">{t("tx.rules.hint")}</p>
        </div>
      )}

      {page && page.rows.length === 0 && (
        <div className="empty section"><div><h2>{t("tx.none")}</h2><p>{t(active ? "tx.none.filter" : "tx.none.hint")}</p></div></div>
      )}

      {page && page.rows.length > 0 && (
        <div className="summary-strip" aria-live="polite">
          <span><b>{page.total.toLocaleString()}</b> {t("rep.count").toLowerCase()}</span>
          <span>{t("dash.income")} <Money copper={page.sums.income} /></span>
          <span>{t("dash.expense")} <Money copper={page.sums.expense} /></span>
          <span>{t("dash.profit")} <Money copper={page.sums.income - page.sums.expense} signed /></span>
          {page.sums.transfers > 0 && <span>{t("dash.transfers")} <Money copper={page.sums.transfers} /></span>}
          {page.sums.unknown > 0 && <span className="hint">{t("dash.unknown", { count: page.sums.unknown })}</span>}
        </div>
      )}

      {page && page.rows.length > 0 && (
        <div className="card section table-card">
          <table className="table data">
            <thead>
              <tr>
                <th>{t("tx.col.date")}</th>
                <th>{t("tx.col.character")}</th>
                <th>{t("tx.col.category")}</th>
                <th>{t("tx.col.item")}</th>
                <th className="num">{t("tx.col.qty")}</th>
                <th className="num">{t("tx.col.value")}</th>
                <th>{t("tx.col.other")}</th>
                <th>{t("tx.col.confidence")}</th>
              </tr>
            </thead>
            <tbody>
              {page.rows.map((row) => (
                <tr key={row.id} className="clickable" onClick={() => setOpen(row)} tabIndex={0}
                  onKeyDown={(e) => { if (e.key === "Enter") setOpen(row); }}>
                  <td className="nowrap">{formatDate(row.occurredAt, language, row.timePrecision)}</td>
                  <td className="cut" title={row.characterName ?? undefined}>{row.characterName ?? "—"}</td>
                  <td className="cut" title={label(row.categoryId)}>
                    {label(row.categoryId)}
                    {row.manual && <span className="tag">{t("tx.manual")}</span>}
                    {row.ruleId?.startsWith("rule:") && <span className="tag">{t("tx.byRule")}</span>}
                  </td>
                  <td className="cut"><ItemName id={row.itemId} name={row.itemName} /></td>
                  <td className="num">{row.quantity ?? "—"}</td>
                  <td className="num"><TxValue row={row} /></td>
                  <td className="cut" title={row.counterparty ?? row.destination ?? row.origin ?? undefined}>{row.counterparty ?? row.destination ?? row.origin ?? "—"}</td>
                  <td><span className={`conf ${row.confidence}`}>{t(`conf.${row.confidence}` as TextKey)}</span></td>
                </tr>
              ))}
            </tbody>
          </table>
          <div className="row pager">
            <span className="hint">{t("tx.page", { from: filter.offset + 1, to: filter.offset + page.rows.length, total: page.total })}</span>
            <div className="topbar-spacer" />
            <button className="button" disabled={filter.offset === 0}
              onClick={() => setFilter((f) => ({ ...f, offset: Math.max(0, f.offset - PAGE) }))}>{t("tx.prev")}</button>
            <button className="button" disabled={filter.offset + PAGE >= page.total}
              onClick={() => setFilter((f) => ({ ...f, offset: f.offset + PAGE }))}>{t("tx.next")}</button>
          </div>
        </div>
      )}

      {open && (
        <TxDetails row={open} label={label} categories={categories.map((c) => c.id)} onClose={() => setOpen(null)}
          onReclassify={(c) => void reclassify(open, c)} onRule={(field, value, c) => void addRule(field, value, c)} />
      )}
    </>
  );
}

/** Income in green (+), expense in red (-), transfers and neutral moves without a sign. */
function TxValue({ row }: { row: TxRow }): JSX.Element {
  if (row.totalValue === null) return <Money copper={null} />;
  if (row.type === "income") return <Money copper={row.totalValue} signed />;
  if (row.type === "expense") return <Money copper={-row.totalValue} signed />;
  return <span className="muted"><Money copper={row.totalValue} /></span>;
}

function TxDetails({ row, label, categories, onClose, onReclassify, onRule }: {
  row: TxRow;
  label(id: string): string;
  categories: string[];
  onClose(): void;
  onReclassify(categoryId: string | null): void;
  onRule(field: CategoryRuleRow["field"], value: string, categoryId: string): void;
}): JSX.Element {
  const { t, settings } = useApp();
  const [category, setCategory] = useState(row.categoryId);
  const language = settings?.language ?? "pt-BR";
  const transfer = row.type === "transfer_in" || row.type === "transfer_out";
  const fields: Array<[TextKey, string | number | JSX.Element | null]> = [
    ["tx.col.date", formatDate(row.occurredAt, language, row.timePrecision)],
    ["tx.col.character", row.characterName],
    ["tx.col.type", t(`tx.type.${row.type}` as TextKey)],
    ["tx.col.category", label(row.categoryId)],
    ["tx.col.item", row.itemName ? `${row.itemName}${row.itemId ? ` (#${row.itemId})` : ""}` : null],
    ["tx.col.qty", row.quantity],
    ["tx.col.unit", <Money key="u" copper={row.unitValue} />],
    ["tx.col.value", <Money key="v" copper={row.totalValue} />],
    ["tx.col.origin", row.origin],
    ["tx.col.destination", row.destination],
    ["tx.col.other", row.counterparty],
    ["tx.col.source", t(`src.${row.source}` as TextKey)],
    ["tx.col.confidence", t(`conf.${row.confidence}` as TextKey)],
    ["tx.col.status", t(`status.${row.status}` as TextKey)],
  ];
  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog" role="dialog" aria-modal="true" aria-label={t("tx.details")} onMouseDown={(e) => e.stopPropagation()}
        onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2>{t("tx.details")}</h2>
        <dl className="details">
          {fields.map(([key, value]) => (
            <div key={key}><dt>{t(key)}</dt><dd>{value ?? "—"}</dd></div>
          ))}
        </dl>
        {row.timePrecision !== "exact" && <p className="hint">{t(`precision.${row.timePrecision}` as TextKey)}</p>}
        {transfer && <p className="hint">{t("tx.transfer.hint")}</p>}
        <div className="field">
          <label htmlFor="tx-category">{t("tx.reclassify")}</label>
          <div className="row">
            <select id="tx-category" className="select" value={category} onChange={(e) => setCategory(e.target.value)} autoFocus>
              {categories.map((id) => <option key={id} value={id}>{label(id)}</option>)}
            </select>
            <button className="button primary" disabled={category === row.categoryId} onClick={() => onReclassify(category)}>{t("tx.save")}</button>
          </div>
          {row.manual && <button className="link" onClick={() => onReclassify(null)}>{t("tx.automatic")}</button>}
        </div>
        {!transfer && (row.itemName || row.counterparty) && (
          <div className="field">
            <label>{t("tx.rule.make")}</label>
            <div className="row wrap">
              {row.itemName && (
                <button className="button" onClick={() => onRule("item_name", row.itemName!, category)}>
                  {t("tx.rule.item", { item: row.itemName, category: label(category) })}
                </button>
              )}
              {row.counterparty && (
                <button className="button" onClick={() => onRule("counterparty", row.counterparty!, category)}>
                  {t("tx.rule.player", { player: row.counterparty, category: label(category) })}
                </button>
              )}
            </div>
          </div>
        )}
        <div className="row" style={{ justifyContent: "flex-end" }}>
          <button className="button" onClick={onClose}>{t("tx.close")}</button>
        </div>
      </div>
    </div>
  );
}
