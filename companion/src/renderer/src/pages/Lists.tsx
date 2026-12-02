/**
 * Item lists: made here or in the game. A list goes into the game on the next /reload (the data
 * addon), where it feeds the Sniper, the Invest tab and the Alerts tab ("Alerts from a list").
 * Every change is saved at once.
 */
import { useEffect, useMemo, useState, type JSX } from "react";
import type { ItemListView } from "../../../common/api";
import { Money } from "../components";
import { useApp } from "../context";
import { ItemName } from "../Item";

const COPPER_PER_GOLD = 10_000;

function goldText(copper: number | null): string {
  return copper === null ? "" : String(Math.round((copper / COPPER_PER_GOLD) * 10_000) / 10_000);
}

export function Lists(): JSX.Element {
  const { t, dataVersion, settings } = useApp();
  const [lists, setLists] = useState<ItemListView[] | null>(null);
  const [picked, setPicked] = useState<string | null>(null);
  const [newName, setNewName] = useState("");
  const [query, setQuery] = useState("");
  const [found, setFound] = useState<Array<{ itemId: number; name: string }>>([]);
  const [error, setError] = useState<string | null>(null);
  const [rename, setRename] = useState<string | null>(null);

  useEffect(() => {
    void window.apedo.lists().then(setLists);
  }, [dataVersion]);
  useEffect(() => {
    if (!query.trim()) {
      setFound([]);
      return;
    }
    const timer = setTimeout(() => void window.apedo.findItems(query).then(setFound), 120);
    return () => clearTimeout(timer);
  }, [query]);

  const list = useMemo(() => lists?.find((l) => l.name === picked) ?? lists?.[0] ?? null, [lists, picked]);
  const language = settings?.language ?? "pt-BR";

  const run = async (fn: () => Promise<ItemListView[]>, select?: string | null): Promise<void> => {
    setError(null);
    try {
      setLists(await fn());
      if (select !== undefined) setPicked(select);
    } catch {
      setError(t("ls.error"));
    }
  };
  const saveItems = (items: ItemListView["items"]): Promise<void> => list
    ? run(() => window.apedo.saveList({ name: list.name, items: items.map((i) => ({ itemId: i.itemId, qty: i.qty, target: i.target })) }))
    : Promise.resolve();
  const create = (): void => {
    const name = newName.trim();
    if (!name) return;
    void run(() => window.apedo.saveList({ name, items: [] }), name).then(() => setNewName(""));
  };
  const add = (item: { itemId: number; name: string }): void => {
    if (!list) return;
    setQuery("");
    setFound([]);
    if (list.items.some((i) => i.itemId === item.itemId)) return;
    void saveItems([...list.items, { itemId: item.itemId, name: item.name, qty: 1, target: null, priceNow: null }]);
  };
  const change = (itemId: number, patch: Partial<{ qty: number; target: number | null }>): void => {
    if (!list) return;
    void saveItems(list.items.map((i) => (i.itemId === itemId ? { ...i, ...patch } : i)));
  };

  if (!lists) return <><h1 className="page-title">{t("nav.lists")}</h1></>;

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.lists")}</h1>
          <p className="page-subtitle">{t("ls.subtitle")}</p>
        </div>
      </div>
      {error && <p className="error-text" role="alert">{error}</p>}
      <div className="lists-layout">
        <div className="card lists-side">
          <h2>{t("ls.all")}</h2>
          <form className="row" onSubmit={(e) => { e.preventDefault(); create(); }}>
            <input className="input" value={newName} maxLength={60} placeholder={t("ls.new.placeholder")} aria-label={t("ls.new")}
              onChange={(e) => setNewName(e.target.value)} />
            <button className="button primary" type="submit" disabled={!newName.trim() || newName.includes(":")}>{t("ls.new")}</button>
          </form>
          {lists.length === 0 ? (
            <p className="hint">{t("ls.none")}</p>
          ) : (
            <ul className="lists-names">
              {lists.map((l) => (
                <li key={l.name}>
                  <button className="lists-name" aria-current={list?.name === l.name ? "true" : undefined} onClick={() => setPicked(l.name)}>
                    <span className="cut">{l.name}</span>
                    <span className="hint">{t("ls.count", { count: l.items.length })} · {t(l.source === "game" ? "ls.fromGame" : "ls.fromApp")}</span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          <p className="hint">{t("ls.reload")}</p>
        </div>

        {list ? (
          <div className="card lists-main">
            <div className="row wrap" style={{ justifyContent: "space-between" }}>
              {rename === null ? (
                <h2 className="lists-title">{list.name}</h2>
              ) : (
                <form className="row" onSubmit={(e) => {
                  e.preventDefault();
                  void run(() => window.apedo.renameList(list.name, rename), rename.trim()).then(() => setRename(null));
                }}>
                  <input className="input" value={rename} maxLength={60} aria-label={t("ls.rename")} autoFocus onChange={(e) => setRename(e.target.value)} />
                  <button className="button primary" type="submit">{t("ls.save")}</button>
                  <button className="button" type="button" onClick={() => setRename(null)}>{t("tx.close")}</button>
                </form>
              )}
              <div className="row">
                <span className="hint">{t("ls.changed", { date: new Date(list.updatedAt * 1000).toLocaleString(language) })}</span>
                <button className="button" onClick={() => setRename(list.name)}>{t("ls.rename")}</button>
                <button className="button" onClick={() => void run(() => window.apedo.deleteList(list.name), null)}>{t("ls.delete")}</button>
              </div>
            </div>

            <div className="field">
              <label htmlFor="ls-add">{t("ls.add")}</label>
              <input id="ls-add" className="input" value={query} placeholder={t("al.item.placeholder")} autoComplete="off"
                onChange={(e) => setQuery(e.target.value)} />
              {found.length > 0 && (
                <div className="suggest" role="listbox" aria-label={t("ls.add")}>
                  {found.map((f) => (
                    <button key={f.itemId} role="option" aria-selected={false} onClick={() => add(f)}>
                      <ItemName id={f.itemId} name={f.name} /> <span className="hint">#{f.itemId}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>

            {list.items.length === 0 ? (
              <p className="hint">{t("ls.empty")}</p>
            ) : (
              <div className="table-card">
                <table className="table">
                  <thead>
                    <tr>
                      <th>{t("ls.col.item")}</th>
                      <th className="num">{t("ls.col.qty")}</th>
                      <th className="num">{t("ls.col.target")}</th>
                      <th className="num">{t("ls.col.now")}</th>
                      <th><span className="sr">{t("ls.remove")}</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {list.items.map((i) => (
                      <tr key={`${list.name}:${i.itemId}`}>
                        <td className="cut"><ItemName id={i.itemId} name={i.name} /></td>
                        <td className="num">
                          <input className="input small-input" type="number" min={1} max={100000} defaultValue={i.qty}
                            aria-label={t("ls.col.qty")}
                            onBlur={(e) => {
                              const qty = Math.max(1, Math.floor(Number(e.target.value) || 1));
                              if (qty !== i.qty) change(i.itemId, { qty });
                            }} />
                        </td>
                        <td className="num">
                          <input className="input small-input" type="number" min={0} step="0.01" defaultValue={goldText(i.target)}
                            placeholder="g" aria-label={t("ls.col.target")}
                            onBlur={(e) => {
                              const gold = Number(e.target.value);
                              const target = e.target.value.trim() === "" || !(gold > 0) ? null : Math.round(gold * COPPER_PER_GOLD);
                              if (target !== i.target) change(i.itemId, { target });
                            }} />
                        </td>
                        <td className="num">{i.priceNow !== null ? <Money copper={i.priceNow} /> : "—"}</td>
                        <td className="num">
                          <button className="button" aria-label={t("ls.remove")}
                            onClick={() => void saveItems(list.items.filter((x) => x.itemId !== i.itemId))}>×</button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        ) : (
          <div className="card lists-main"><p className="hint">{t("ls.pick")}</p></div>
        )}
      </div>
    </>
  );
}
