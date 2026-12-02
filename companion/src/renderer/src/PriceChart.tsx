/**
 * The price history of one item: the day's range (lowest to highest cheapest listing) as a band,
 * the typical price of each day as a line, every scan of the last days as a thinner line, what the
 * addon saw SELL as dots (bigger = more units), and how many were on sale as bars at the bottom.
 * Zoom: pick a range, or drag across the chart; double-click (or "Reset") goes back.
 */
import { localeOf } from "../../common/languages";
import { useEffect, useMemo, useRef, useState, type JSX, type MouseEvent } from "react";
import { Money, shortMoney } from "./components";
import { useApp } from "./context";
import type { TextKey } from "./i18n";

const DAY = 86_400;

export interface PriceSeries {
  points: Array<{ t: number; price: number; quantity: number }>;
  days: Array<{ day: number; low: number; high: number; avg: number; maxQuantity: number }>;
  sold: Array<{ day: number; units: number; avg: number }>;
}

type Range = "48h" | "7d" | "30d" | "all";
const RANGES: Range[] = ["48h", "7d", "30d", "all"];
const RANGE_SECONDS: Record<Range, number | null> = { "48h": 2 * DAY, "7d": 7 * DAY, "30d": 30 * DAY, all: null };

function niceStep(span: number, ticks: number): number {
  const raw = span / Math.max(1, ticks);
  const exp = 10 ** Math.floor(Math.log10(raw || 1));
  const f = raw / exp;
  return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10) * exp;
}

export function PriceChart({ series }: { series: PriceSeries }): JSX.Element {
  const { t, settings } = useApp();
  const box = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(820);
  const [range, setRange] = useState<Range>("30d");
  const [zoom, setZoom] = useState<[number, number] | null>(null);
  const [drag, setDrag] = useState<[number, number] | null>(null);
  const [hover, setHover] = useState<number | null>(null);
  const locale = localeOf(settings?.language);

  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const observer = new ResizeObserver(([entry]) => setWidth(Math.max(360, Math.round(entry.contentRect.width))));
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  const latest = Math.max(
    series.points.length ? series.points[series.points.length - 1].t : 0,
    series.days.length ? series.days[series.days.length - 1].day * DAY + DAY : 0,
  );
  const earliest = Math.min(
    series.points.length ? series.points[0].t : Infinity,
    series.days.length ? series.days[0].day * DAY : Infinity,
  );
  const span = RANGE_SECONDS[range];
  const d0 = zoom ? zoom[0] : span ? latest - span : earliest;
  const d1 = zoom ? zoom[1] : latest;
  const domain: [number, number] = [d0, d1];

  const visible = useMemo(() => {
    const [a, b] = [d0, d1];
    return {
      days: series.days.filter((d) => d.day * DAY + DAY > a && d.day * DAY < b),
      points: series.points.filter((p) => p.t >= a && p.t <= b),
      sold: series.sold.filter((s) => s.day * DAY + DAY > a && s.day * DAY < b),
    };
  }, [series, d0, d1]);

  const H = 280;
  const left = 58;
  const right = 14;
  const top = 12;
  const qtyH = 40;
  const bottom = 26;
  const plotW = width - left - right;
  const priceH = H - top - bottom - qtyH - 18;
  const values = [
    ...visible.days.flatMap((d) => [d.low, d.high]),
    ...visible.points.map((p) => p.price),
    ...visible.sold.map((s) => s.avg),
  ];
  const empty = values.length === 0 || !(domain[1] > domain[0]);
  const lo = empty ? 0 : Math.min(...values);
  const hi = empty ? 1 : Math.max(...values);
  const step = niceStep(Math.max(1, hi - lo), 4);
  const yMin = Math.max(0, Math.floor(lo / step) * step - (lo === hi ? step : 0));
  const yMax = Math.ceil(hi / step) * step + (lo === hi ? step : 0);
  const x = (s: number): number => left + ((s - domain[0]) / (domain[1] - domain[0])) * plotW;
  const y = (v: number): number => top + priceH - ((v - yMin) / Math.max(1, yMax - yMin)) * priceH;
  const qtyMax = Math.max(1, ...visible.days.map((d) => d.maxQuantity), ...visible.points.map((p) => p.quantity));
  const qtyTop = top + priceH + 18;
  const qy = (q: number): number => qtyTop + qtyH - (q / qtyMax) * qtyH;
  const ticks: number[] = [];
  for (let v = yMin; v <= yMax + 0.5; v += step) ticks.push(v);
  const short = domain[1] - domain[0] <= 3 * DAY;
  const label = (s: number): string => new Date(s * 1000).toLocaleString(locale, short
    ? { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }
    : { day: "2-digit", month: "2-digit", timeZone: "UTC" });
  const labels = Math.max(2, Math.floor(plotW / 110));
  const xTicks = Array.from({ length: labels }, (_, i) => domain[0] + ((domain[1] - domain[0]) * (i + 0.5)) / labels);

  const band = visible.days.length > 1
    ? `M${visible.days.map((d) => `${x(d.day * DAY + DAY / 2).toFixed(1)},${y(d.high).toFixed(1)}`).join("L")}`
      + `L${[...visible.days].reverse().map((d) => `${x(d.day * DAY + DAY / 2).toFixed(1)},${y(d.low).toFixed(1)}`).join("L")}Z`
    : "";
  const typical = visible.days.map((d) => `${x(d.day * DAY + DAY / 2).toFixed(1)},${y(d.avg).toFixed(1)}`).join(" ");
  const scans = visible.points.map((p) => `${x(p.t).toFixed(1)},${y(p.price).toFixed(1)}`).join(" ");
  const maxUnits = Math.max(1, ...visible.sold.map((s) => s.units));

  // The nearest thing to the mouse, for the tip.
  const at = hover;
  const near = at === null ? null : {
    t: at,
    day: visible.days.reduce<PriceSeries["days"][number] | null>((best, d) => (Math.abs(d.day * DAY + DAY / 2 - at) < Math.abs((best ? best.day * DAY + DAY / 2 : Infinity) - at) ? d : best), null),
    point: visible.points.reduce<PriceSeries["points"][number] | null>((best, p) => (Math.abs(p.t - at) < Math.abs((best?.t ?? Infinity) - at) ? p : best), null),
    sold: visible.sold.find((s) => Math.abs(s.day * DAY + DAY / 2 - at) < DAY / 2) ?? null,
  };

  const toTime = (e: MouseEvent<SVGSVGElement>): number => {
    const rect = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - rect.left) / rect.width) * width;
    return domain[0] + ((Math.min(Math.max(px, left), left + plotW) - left) / plotW) * (domain[1] - domain[0]);
  };

  return (
    <div className="price-chart">
      <div className="row wrap chart-tools">
        <div className="segmented" role="group" aria-label={t("item.range")}>
          {RANGES.map((r) => (
            <button key={r} aria-pressed={!zoom && range === r} onClick={() => { setRange(r); setZoom(null); }}>{t(`item.range.${r}` as TextKey)}</button>
          ))}
        </div>
        {zoom && <button className="button" onClick={() => setZoom(null)}>{t("item.zoom.reset")}</button>}
        <span className="hint">{t("item.zoom.hint")}</span>
      </div>
      <div className="chart-wrap" ref={box}>
        {empty ? <p className="hint">{t("item.chart.empty")}</p> : (
          <svg className="chart" viewBox={`0 0 ${width} ${H}`} role="img" aria-label={t("item.chart.label")}
            onMouseDown={(e) => { const s = toTime(e); setDrag([s, s]); }}
            onMouseMove={(e) => { const s = toTime(e); setHover(s); if (drag) setDrag([drag[0], s]); }}
            onMouseUp={() => {
              if (drag && Math.abs(x(drag[1]) - x(drag[0])) > 8) setZoom([Math.min(...drag), Math.max(...drag)]);
              setDrag(null);
            }}
            onMouseLeave={() => { setHover(null); setDrag(null); }}
            onDoubleClick={() => setZoom(null)}>
            {ticks.map((v) => (
              <g key={v}>
                <line x1={left} x2={width - right} y1={y(v)} y2={y(v)} className="chart-grid" />
                <text x={left - 8} y={y(v) + 3.5} textAnchor="end" className="chart-value">{shortMoney(v)}</text>
              </g>
            ))}
            {band && <path d={band} className="chart-band" />}
            {visible.days.length > 1 && <polyline points={typical} className="chart-typical" />}
            {visible.points.length > 1 && <polyline points={scans} className="chart-scans" />}
            {visible.sold.map((s) => (
              <circle key={s.day} cx={x(s.day * DAY + DAY / 2)} cy={y(s.avg)} r={3 + 5 * Math.sqrt(s.units / maxUnits)} className="chart-sold" />
            ))}
            <line x1={left} x2={width - right} y1={qtyTop + qtyH} y2={qtyTop + qtyH} className="chart-axis" />
            {(visible.points.length > 3 ? visible.points.map((p) => ({ t: p.t, q: p.quantity, w: 3 }))
              : visible.days.map((d) => ({ t: d.day * DAY + DAY / 2, q: d.maxQuantity, w: Math.max(3, (plotW / Math.max(1, visible.days.length)) * 0.6) })))
              .map((b) => <rect key={b.t} x={x(b.t) - b.w / 2} y={qy(b.q)} width={b.w} height={qtyTop + qtyH - qy(b.q)} className="chart-qty" />)}
            <text x={left - 8} y={qtyTop + 8} textAnchor="end" className="chart-value" aria-hidden="true">{qtyMax.toLocaleString()}</text>
            {xTicks.map((s) => <text key={s} x={x(s)} y={H - 8} textAnchor="middle" className="chart-label">{label(s)}</text>)}
            {drag && <rect x={Math.min(x(drag[0]), x(drag[1]))} y={top} width={Math.abs(x(drag[1]) - x(drag[0]))} height={priceH} className="chart-brush" />}
            {near && !drag && <line x1={x(near.t)} x2={x(near.t)} y1={top} y2={qtyTop + qtyH} className="chart-cursor" />}
          </svg>
        )}
        {near && !drag && !empty && (
          <div className="chart-tip" style={{ left: `${(x(near.t) / width) * 100}%`, top: 8, transform: `translateX(${x(near.t) > width / 2 ? "-105%" : "10px"})` }}>
            {near.point && Math.abs(near.point.t - near.t) < (domain[1] - domain[0]) / 40 && (
              <div><b>{new Date(near.point.t * 1000).toLocaleString(locale, { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" })}</b>: <Money copper={near.point.price} /> · {t("item.onSale", { count: near.point.quantity })}</div>
            )}
            {near.day && (
              <div>{t("item.typical")}: <Money copper={near.day.avg} /> ({shortMoney(near.day.low)}–{shortMoney(near.day.high)})</div>
            )}
            {near.sold && <div className="sold-line">{t("item.soldDay", { units: near.sold.units })} <Money copper={near.sold.avg} /></div>}
          </div>
        )}
      </div>
      <div className="legend">
        <span className="sw band" />{t("item.legend.range")}
        <span className="sw typical" />{t("item.legend.typical")}
        <span className="sw scans" />{t("item.legend.scans")}
        <span className="sw sold" />{t("item.legend.sold")}
        <span className="sw qty" />{t("item.legend.qty")}
      </div>
    </div>
  );
}
