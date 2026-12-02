import { useEffect, useState, type JSX } from "react";
import type { DisenchantOrigin, DisenchantView } from "../../../common/api";
import { CharacterPicker, formatDate, Money, PeriodPicker, periodQuery, type PeriodId } from "../components";
import { useApp } from "../context";
import type { TextKey } from "../i18n";
import { ItemName } from "../Item";

const ORIGINS: Array<DisenchantOrigin | null> = [null, "BOUGHT", "FOUND", "UNKNOWN"];

/**
 * Phase 4: every disenchant, where the item came from (BOUGHT with its price, FOUND, or UNKNOWN for
 * entries older than the addon's origin), the materials, what they sold for and the real profit.
 * An item that was not bought never shows a cost of 0: it shows "-----".
 */
export function Disenchant(): JSX.Element {
  const { t, settings, dataVersion } = useApp();
  const [period, setPeriod] = useState<PeriodId>("all");
  const [character, setCharacter] = useState<string | null>(null);
  const [origin, setOrigin] = useState<DisenchantOrigin | null>(null);
  const [view, setView] = useState<DisenchantView | null>(null);
  const language = settings?.language ?? "pt-BR";
  const events = dataVersion;

  useEffect(() => {
    void window.apedo.disenchants(periodQuery(period, character)).then(setView);
  }, [period, character, events]);

  const rows = (view?.rows ?? []).filter((r) => !origin || r.origin === origin);
  const s = view?.summary;
  // One character only: its name in every row says nothing.
  const manyChars = new Set(rows.map((r) => r.characterKey)).size > 1;

  return (
    <>
      <div className="row page-head">
        <div>
          <h1 className="page-title">{t("nav.disenchant")}</h1>
          <p className="page-subtitle">{t("de.subtitle")}</p>
        </div>
        <div className="row wrap">
          <CharacterPicker value={character} onChange={setCharacter} />
          <PeriodPicker value={period} onChange={setPeriod} />
        </div>
      </div>

      <p className="notice-card section">{t("de.where")}</p>

      {s && s.count === 0 ? (
        <div className="empty"><div><h2>{t("de.none")}</h2><p>{t("de.none.hint")}</p></div></div>
      ) : s && (
        <>
          <div className="grid kpis">
            <div className="card kpi static">
              <h2>{t("de.count")}</h2>
              <div className="value">{s.count.toLocaleString()}</div>
              <div className="hint">{t("de.split", { bought: s.bought, found: s.found, unknown: s.unknown })}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("de.paid")}</h2>
              <div className="value"><Money copper={s.paid} /></div>
              <div className="hint">{t("de.paid.hint")}</div>
            </div>
            <div className="card kpi static">
              <h2>{t("de.sold")}</h2>
              <div className="value"><Money copper={s.sold} /></div>
              <div className="hint">{t("de.unsold")} <Money copper={s.unsold} /></div>
            </div>
            <div className="card kpi static accent">
              <h2>{t("de.real")}</h2>
              <div className="value"><Money copper={s.real} signed /></div>
              <div className="hint">{t("de.estimate")} <Money copper={s.estimate} signed /></div>
            </div>
          </div>

          <div className="toolbar section">
            <div className="segmented" role="group" aria-label={t("de.origin")}>
              {ORIGINS.map((o) => (
                <button key={o ?? "all"} aria-pressed={origin === o} onClick={() => setOrigin(o)}>
                  {o ? t(`de.origin.${o}` as TextKey) : t("de.origin.all")}
                </button>
              ))}
            </div>
            <span className="hint">{t("de.dash.hint")}</span>
          </div>

          {rows.length === 0 ? (
            <div className="empty"><div><h2>{t("de.none")}</h2><p>{t("tx.none.filter")}</p></div></div>
          ) : (
            <div className="card table-card" tabIndex={0} role="region" aria-label={t("nav.disenchant")}>
              <table className="table data">
                <thead>
                  <tr>
                    <th>{t("tx.col.date")}</th>
                    {manyChars && <th>{t("tx.col.character")}</th>}
                    <th>{t("tx.col.item")}</th>
                    <th>{t("de.col.origin")}</th>
                    <th className="num">{t("de.col.cost")}</th>
                    <th>{t("de.col.mats")}</th>
                    <th className="num">{t("de.col.sold")}</th>
                    <th className="num">{t("de.col.unsold")}</th>
                    <th className="num">{t("de.col.real")}</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((r) => {
                    const mats = r.mats.map((m) => `${m.qty}x ${m.name ?? `#${m.itemId}`}`).join(", ");
                    return (
                      <tr key={r.id}>
                        <td className="nowrap">{formatDate(r.at, language, "day")}</td>
                        {manyChars && <td className="cut" title={r.characterName ?? undefined}>{r.characterName ?? "—"}</td>}
                        <td className="cut"><ItemName id={r.itemId} name={r.itemName} /></td>
                        <td><span className={`badge ${r.origin.toLowerCase()}`}>{t(`de.origin.${r.origin}` as TextKey)}</span></td>
                        <td className="num"><Money copper={r.cost} /></td>
                        <td className="cut" title={mats}>{mats || "—"}</td>
                        <td className="num"><Money copper={r.sold} /></td>
                        <td className="num"><Money copper={r.unsoldValue} /></td>
                        <td className="num">{r.real === null ? <Money copper={null} /> : <Money copper={r.real} signed />}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  );
}
