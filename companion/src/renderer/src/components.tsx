/** Small pieces the economy screens share: money, period picker, character picker, bar chart. */
import { localeOf } from "../../common/languages";
import { useEffect, useRef, useState, type JSX } from "react";
import type { CategoryInfo, CharacterRow, PeriodQuery } from "../../common/api";
import { useApp } from "./context";
import type { TextKey } from "./i18n";

/** Gold, silver and copper with their colors. null = unknown: "-----", never 0. */
export function Money({ copper, signed = false }: { copper: number | null | undefined; signed?: boolean }): JSX.Element {
  const { t } = useApp();
  if (copper === null || copper === undefined || Number.isNaN(copper)) {
    return <span className="money unknown" title={t("money.unknown")}>-----</span>;
  }
  const negative = copper < 0;
  const abs = Math.round(Math.abs(copper));
  const g = Math.floor(abs / 10_000);
  const s = Math.floor((abs % 10_000) / 100);
  const c = abs % 100;
  return (
    <span className={`money${signed ? (negative ? " negative" : copper > 0 ? " positive" : "") : ""}`}>
      {negative ? "-" : signed && copper > 0 ? "+" : ""}
      {g > 0 && <><span className="g">{g.toLocaleString()}</span><i className="coin g" aria-hidden="true" /><span className="sr">g </span></>}
      {(g > 0 || s > 0) && <><span className="s">{s}</span><i className="coin s" aria-hidden="true" /><span className="sr">s </span></>}
      <span className="c">{c}</span><i className="coin c" aria-hidden="true" /><span className="sr">c</span>
    </span>
  );
}

export type PeriodId = "24h" | "7d" | "30d" | "90d" | "365d" | "all";
export const PERIODS: PeriodId[] = ["24h", "7d", "30d", "90d", "365d", "all"];
const PERIOD_DAYS: Record<PeriodId, number | null> = { "24h": 1, "7d": 7, "30d": 30, "90d": 90, "365d": 365, all: null };

export function periodQuery(id: PeriodId, character: string | null, now = Date.now()): PeriodQuery {
  const days = PERIOD_DAYS[id];
  const nowSeconds = Math.floor(now / 1000);
  return { from: days === null ? null : nowSeconds - days * 86_400, to: null, character };
}

export function PeriodPicker({ value, onChange }: { value: PeriodId; onChange(id: PeriodId): void }): JSX.Element {
  const { t } = useApp();
  return (
    <div className="segmented" role="group" aria-label={t("period.label")}>
      {PERIODS.map((p) => (
        <button key={p} aria-pressed={p === value} onClick={() => onChange(p)}>{t(`period.${p}` as TextKey)}</button>
      ))}
    </div>
  );
}

export function useCharacters(): CharacterRow[] {
  const { dataVersion } = useApp();
  const [list, setList] = useState<CharacterRow[]>([]);
  useEffect(() => {
    void window.apedo.characters().then(setList);
  }, [dataVersion]);
  return list;
}

export function CharacterPicker({ value, onChange }: { value: string | null; onChange(key: string | null): void }): JSX.Element {
  const { t } = useApp();
  const characters = useCharacters();
  return (
    <select className="select compact" aria-label={t("filter.character")} value={value ?? ""}
      onChange={(e) => onChange(e.target.value || null)}>
      <option value="">{t("filter.allCharacters")}</option>
      {characters.map((c) => <option key={c.key} value={c.key}>{c.surname ? `${c.name} ${c.surname}` : c.name}</option>)}
    </select>
  );
}

export function useCategories(): CategoryInfo[] {
  const [list, setList] = useState<CategoryInfo[]>([]);
  useEffect(() => {
    void window.apedo.categories().then(setList);
  }, []);
  return list;
}

/** The name of a category in the user's language (a sub-category shows its parent too). */
export function categoryLabel(t: (key: TextKey) => string, categories: CategoryInfo[], id: string): string {
  const own = categories.find((c) => c.id === id);
  if (!own) return id;
  const label = t(own.label as TextKey);
  const parent = own.parentId ? categories.find((c) => c.id === own.parentId) : undefined;
  return parent ? `${t(parent.label as TextKey)} › ${label}` : label;
}

/** A short money label for an axis: 25g, 2.5g, 40s, 12c. */
export function shortMoney(copper: number): string {
  const abs = Math.abs(copper);
  const sign = copper < 0 ? "-" : "";
  const trim = (n: number): string => (Number.isInteger(n) ? String(n) : n.toFixed(n < 10 ? 1 : 0));
  if (abs >= 10_000) return `${sign}${trim(abs / 10_000)}g`;
  if (abs >= 100) return `${sign}${trim(abs / 100)}s`;
  return abs === 0 ? "0" : `${sign}${Math.round(abs)}c`;
}

/** The smallest "nice" number (1, 2, 5 x 10^n) at or above v. */
function niceCeil(v: number): number {
  if (v <= 0) return 1;
  const exp = 10 ** Math.floor(Math.log10(v));
  const f = v / exp;
  return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10) * exp;
}

interface ChartPoint {
  start: number;
  income: number;
  expense: number;
}

/**
 * Income up, expense down, per day or month, with the profit as a line and a value axis.
 * Hover (or focus) a bucket: its numbers. Plain SVG, no library.
 */
export function ProfitChart({ points, unit }: { points: ChartPoint[]; unit: "day" | "month" }): JSX.Element {
  const { t, settings } = useApp();
  const [hover, setHover] = useState<number | null>(null);
  // The chart is drawn at the width it has: its text stays the same size in any window.
  const box = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(820);
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const observer = new ResizeObserver(([entry]) => setWidth(Math.max(360, Math.round(entry.contentRect.width))));
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  if (points.length === 0 || points.every((p) => p.income === 0 && p.expense === 0)) {
    return <div className="chart-wrap" ref={box}><div className="hint">{t("chart.empty")}</div></div>;
  }
  const W = width;
  const H = 230;
  const left = 56;
  const right = 12;
  const top = 10;
  const bottom = 26;
  const plotW = W - left - right;
  const plotH = H - top - bottom;
  const mid = top + plotH / 2;
  const max = niceCeil(Math.max(1, ...points.map((p) => Math.max(p.income, p.expense, Math.abs(p.income - p.expense)))));
  const y = (v: number): number => mid - (v / max) * (plotH / 2);
  const step = plotW / points.length;
  const bar = Math.max(3, Math.min(30, step * 0.6));
  const x = (i: number): number => left + i * step + step / 2;
  const locale = localeOf(settings?.language);
  const label = (start: number): string => new Date(start * 1000).toLocaleDateString(locale,
    unit === "day" ? { day: "2-digit", month: "2-digit", timeZone: "UTC" } : { month: "short", year: "2-digit", timeZone: "UTC" });
  const every = Math.max(1, Math.ceil(points.length / Math.max(3, Math.floor(plotW / 80))));
  const ticks = [max, max / 2, 0, -max / 2, -max];
  const profit = points.map((p, i) => `${x(i).toFixed(1)},${y(p.income - p.expense).toFixed(1)}`).join(" ");
  const shown = hover !== null ? points[hover] : null;
  return (
    <div className="chart-wrap" ref={box}>
      <svg className="chart" viewBox={`0 0 ${W} ${H}`} role="img" aria-label={t("chart.label")}
        onMouseLeave={() => setHover(null)}>
        {ticks.map((v) => (
          <g key={v}>
            <line x1={left} x2={W - right} y1={y(v)} y2={y(v)} className={v === 0 ? "chart-axis" : "chart-grid"} />
            <text x={left - 8} y={y(v) + 3.5} className="chart-value" textAnchor="end">{shortMoney(v)}</text>
          </g>
        ))}
        {points.map((p, i) => {
          const r = Math.min(3, bar / 3);
          const up = y(p.income);
          const down = y(-p.expense);
          return (
            <g key={p.start}>
              {p.income > 0 && <rect x={x(i) - bar / 2} y={up} width={bar} height={Math.max(1, mid - up)} rx={r} className="chart-income" />}
              {p.expense > 0 && <rect x={x(i) - bar / 2} y={mid} width={bar} height={Math.max(1, down - mid)} rx={r} className="chart-expense" />}
              <rect x={left + i * step} y={top} width={step} height={plotH} className="chart-hit" onMouseEnter={() => setHover(i)} />
              {i % every === 0 && (
                <text x={x(i)} y={H - 8} className="chart-label"
                  textAnchor={i === 0 ? "start" : i + every >= points.length && i * step > plotW - 40 ? "end" : "middle"}
                  dx={i === 0 ? -step / 2 + 2 : 0}>
                  {label(p.start)}
                </text>
              )}
            </g>
          );
        })}
        {points.length > 1 && <polyline points={profit} className="chart-profit" />}
        {shown && hover !== null && <circle cx={x(hover)} cy={y(shown.income - shown.expense)} r="4" className="chart-dot" />}
      </svg>
      {shown && hover !== null && (
        <div className="chart-tip" style={{ left: `${(x(hover) / W) * 100}%`, top: 8, transform: `translateX(${hover > points.length / 2 ? "-105%" : "8px"})` }}>
          <b>{label(shown.start)}</b>
          <div>{t("dash.income")}: <Money copper={shown.income} /></div>
          <div>{t("dash.expense")}: <Money copper={shown.expense} /></div>
          <div>{t("dash.profit")}: <Money copper={shown.income - shown.expense} signed /></div>
        </div>
      )}
    </div>
  );
}

export function formatDate(seconds: number | null, language: string, precision: "exact" | "mail_estimate" | "day" = "exact"): string {
  if (seconds === null) return "—";
  const locale = localeOf(language);
  const date = new Date(seconds * 1000);
  if (precision === "day") return date.toLocaleDateString(locale, { timeZone: "UTC" });
  const text = date.toLocaleString(locale, { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" });
  return precision === "mail_estimate" ? `~${text}` : text;
}
