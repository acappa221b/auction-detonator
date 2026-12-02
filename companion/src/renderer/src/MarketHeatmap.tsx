/**
 * The auction house heatmap of the Painel (17/11/2026, owner's request): what is traded the most at the
 * auction house of the picked server, by item class (the big boxes) and subclass (the tiles). A tile is
 * as big as the gold that went through it; its color is how its prices moved. A click on a tile lists
 * its busiest items; a click on an item opens its page in the Auction house screen. The numbers come
 * from main/heatmap.ts.
 */
import { useEffect, useMemo, useRef, useState, type JSX } from "react";
import type { HeatClass, HeatSub, MarketHeatmap } from "../../common/api";
import { Money } from "./components";
import { useApp } from "./context";
import type { TextKey } from "./i18n";
import { ItemName } from "./Item";
import { heatStep, squarify } from "./heatmapLayout";

const HEADER = 20;
const GAP = 2;

export function MarketHeatmapCard({ onOpenItem }: { onOpenItem(itemId: number): void }): JSX.Element | null {
  const { t, dataVersion, settings } = useApp();
  const language = settings?.language ?? "en";
  const [market, setMarket] = useState<string | null>(null);
  const [data, setData] = useState<MarketHeatmap | null>(null);
  const [picked, setPicked] = useState<string | null>(null);
  const box = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(900);

  useEffect(() => {
    let live = true;
    void window.apedo.marketHeatmap(market).then((value) => {
      if (live) setData(value);
    });
    return () => {
      live = false;
    };
  }, [market, dataVersion]);

  const loaded = data !== null;
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const observer = new ResizeObserver(([entry]) => setWidth(Math.max(280, Math.round(entry.contentRect.width))));
    observer.observe(el);
    return () => observer.disconnect();
  }, [loaded]);

  const height = Math.round(Math.min(460, Math.max(300, width * 0.45)));
  const percent = useMemo(() => new Intl.NumberFormat(language, { style: "percent", maximumFractionDigits: 1, signDisplay: "exceptZero" }), [language]);
  const changeText = (change: number | null): string => (change === null ? "—" : percent.format(change));
  const className = (c: HeatClass | HeatSub): string => {
    const text = t(`it.class.${c.classId}` as TextKey);
    return text.startsWith("it.class.") ? t("it.class.-1") : text;
  };
  const subName = (s: HeatSub): string => {
    const key = `it.sub.${s.classId}.${s.subclassId}`;
    const text = t(key as TextKey);
    return text === key ? className(s) : text;
  };

  const layout = useMemo(() => {
    if (!data) return [];
    return squarify(data.classes, (c) => c.value, { x: 0, y: 0, w: width, h: height }).map(({ item: group, rect }) => {
      const header = rect.h > HEADER * 2.5 && rect.w > 60 ? HEADER : 0;
      const inner = { x: rect.x + GAP, y: rect.y + header + GAP, w: Math.max(0, rect.w - GAP * 2), h: Math.max(0, rect.h - header - GAP * 2) };
      return { group, rect, header, tiles: squarify(group.subs, (s) => s.value, inner) };
    });
  }, [data, width, height]);

  if (!data) return null;
  const selected = picked ? data.classes.flatMap((c) => c.subs).find((s) => `${s.classId}:${s.subclassId}` === picked) ?? null : null;
  const subtitle = data.source === "house" ? t("heat.subtitle.house", { days: data.days })
    : data.metric === "traded" ? t("heat.subtitle.sold", { days: data.days }) : t("heat.subtitle.onSale");
  const fits = (text: string, w: number, h: number, size: number): boolean => h >= size * 2.6 && text.length * size * 0.58 <= w - 10;

  return (
    <div className="card section heat-card">
      <div className="row page-head" style={{ marginBottom: 6 }}>
        <div>
          <h2 style={{ margin: 0 }}>{t("heat.title")}</h2>
          {data.classes.length > 0 && <p className="hint" style={{ margin: "4px 0 0" }}>{subtitle}</p>}
        </div>
        {data.markets.length > 1 && (
          <select className="select compact" aria-label={t("heat.market")} value={data.market ?? ""}
            onChange={(e) => { setPicked(null); setMarket(e.target.value); }}>
            {data.markets.map((m) => <option key={m} value={m}>{m}</option>)}
          </select>
        )}
      </div>

      {data.classes.length === 0 ? <p className="hint">{t("heat.empty")}</p> : (
        <>
          <div className="heatmap" ref={box} style={{ height }} role="group" aria-label={t("heat.title")}>
            {layout.map(({ group, rect, header, tiles }) => (
              <div key={group.classId} className="heat-class" style={{ left: rect.x, top: rect.y, width: rect.w, height: rect.h }}>
                {header > 0 && fits(className(group), rect.w, 40, 11) && (
                  <span className="heat-class-name">{className(group)}</span>
                )}
                {tiles.map(({ item: sub, rect: r }) => {
                  const key = `${sub.classId}:${sub.subclassId}`;
                  const name = subName(sub);
                  const big = r.w > 150 && r.h > 70;
                  const size = big ? 15 : 12;
                  // A tile too small to click well (under 24 x 28 px) is drawn, but it is not a button:
                  // its group is still in the class around it, and every item is on the Search screen.
                  if (r.w - GAP < 24 || r.h - GAP < 28) {
                    return (
                      <div key={key} className={`heat-tile small heat-${heatStep(sub.change)}`} aria-hidden="true"
                        style={{ left: r.x - rect.x, top: r.y - rect.y, width: Math.max(1, r.w - GAP), height: Math.max(1, r.h - GAP) }}
                        title={`${name} · ${changeText(sub.change)}`} />
                    );
                  }
                  return (
                    <button key={key} type="button" className={`heat-tile heat-${heatStep(sub.change)}${picked === key ? " picked" : ""}`}
                      style={{ left: r.x - rect.x, top: r.y - rect.y, width: Math.max(1, r.w - GAP), height: Math.max(1, r.h - GAP) }}
                      aria-pressed={picked === key} title={`${name} · ${changeText(sub.change)}`}
                      aria-label={`${className(sub)}, ${name}: ${changeText(sub.change)}`}
                      onClick={() => setPicked(picked === key ? null : key)}>
                      {fits(name, r.w, r.h, size) && (
                        <span className="heat-label" style={{ fontSize: size }}>
                          {name}
                          <b style={{ fontSize: size }}>{changeText(sub.change)}</b>
                        </span>
                      )}
                    </button>
                  );
                })}
              </div>
            ))}
          </div>
          <div className="legend heat-legend">
            <span className="sw heat-down-3" />{t("heat.legend.down")}
            <span className="sw heat-flat" />0%
            <span className="sw heat-up-3" />{t("heat.legend.up")}
            <span className="sw heat-none" />{t("heat.legend.none")}
            {data.at !== null && <span className="hint">{t("heat.updated", { date: new Date(data.at * 1000).toLocaleString(language) })}</span>}
          </div>
          {!selected && <p className="hint">{t("heat.hint")}</p>}
        </>
      )}

      {selected && (
        <div className="heat-items">
          <div className="row" style={{ justifyContent: "space-between" }}>
            <h3>{t("heat.items", { group: `${className(selected)} › ${subName(selected)}` })}</h3>
            <button className="button" onClick={() => setPicked(null)}>{t("heat.close")}</button>
          </div>
          <table className="table">
            <thead>
              <tr>
                <th>{t("heat.col.item")}</th>
                <th className="num">{data.metric === "traded" ? t("heat.col.traded") : t("heat.col.onSale")}</th>
                <th className="num">{t("heat.col.units")}</th>
                <th className="num">{t("heat.col.price")}</th>
                <th className="num">{t("heat.col.change", { days: data.days })}</th>
              </tr>
            </thead>
            <tbody>
              {selected.items.map((item) => (
                <tr key={item.id} className="clickable" tabIndex={0} onClick={() => onOpenItem(item.id)}
                  onKeyDown={(e) => { if (e.key === "Enter") onOpenItem(item.id); }}>
                  <td><ItemName id={item.id} name={item.name} /></td>
                  <td className="num"><Money copper={item.value} /></td>
                  <td className="num">{item.units.toLocaleString(language)}</td>
                  <td className="num"><Money copper={item.price} /></td>
                  <td className={`num heat-change ${item.change === null ? "" : item.change >= 0 ? "up" : "down"}`}>{changeText(item.change)}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {selected.count > selected.items.length && <p className="hint">{t("heat.count", { shown: selected.items.length, count: selected.count })}</p>}
        </div>
      )}
    </div>
  );
}
