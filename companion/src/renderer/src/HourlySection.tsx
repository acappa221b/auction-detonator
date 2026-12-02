/**
 * "Hour by hour" on an item page (docs/PLANO-GRAFICO-HORARIO.md, phase 2, the owner's choices of
 * 02/12/2026): when the item is usually cheaper or pricier. The data and the math come ready from the
 * main process (main/hourly.ts, the shared engine packages/shared/src/hourly.ts).
 *
 * The parts, top to bottom: the best-time cards (C8, only when the pattern repeats: the "gate"), the
 * hour-of-day profile (C5) with a 24-hour clock (C7), the week hour by hour with a pager and the past
 * weeks (C1 + C3), the day x hour map with a table (C4), the units gone by hour (C12, from the auction
 * house only) and the last 30 days (C15: a click on a day opens its week). NowChip (C9) sits next to
 * the price on the item page.
 *
 * Colours: blue = cheaper than usual, orange = pricier, purple dashed = the weekly reset; never the
 * colour alone (an arrow and the number go with it, and every chart has a name and a text summary).
 * "Now" is the newest reading everywhere (the chip, the clock's hand, the map's outline).
 * Reviewed by a UX/UI expert before release (the owner's rule): nothing overlaps, AAA.
 */
import { useEffect, useMemo, useRef, useState, type JSX, type MouseEvent, type RefObject } from "react";
import type { HourlyView } from "../../common/api";
import { localeOf } from "../../common/languages";
import { Money, shortMoney } from "./components";
import { useApp } from "./context";

const HOUR = 3600;
const DAY = 86_400;
const WEEK = 7 * DAY;
/** The most a colour says: 15% from usual is full colour. */
const FULL = Math.log(1.15);
/** Under 2% from usual is "usual" (grey): no colour, no arrow. */
const USUAL_PCT = 2;

type T = ReturnType<typeof useApp>["t"];

function share(dev: number): number {
  return Math.exp(dev) - 1;
}

/** "−9%", "+12%", "0%". */
export function pctText(dev: number): string {
  if (!Number.isFinite(dev)) return "—";
  const p = Math.round(share(dev) * 100);
  return p > 0 ? `+${p}%` : p < 0 ? `−${Math.abs(p)}%` : "0%";
}

/** "9%" without a sign (the words say which way). */
function absPct(dev: number): string {
  return Number.isFinite(dev) ? `${Math.abs(Math.round(share(dev) * 100))}%` : "—";
}

function tone(dev: number): "cheaper" | "dearer" | "usual" {
  if (!Number.isFinite(dev)) return "usual";
  const p = share(dev) * 100;
  return p <= -USUAL_PCT ? "cheaper" : p >= USUAL_PCT ? "dearer" : "usual";
}

function arrow(dev: number): string {
  const k = tone(dev);
  return k === "cheaper" ? "▼" : k === "dearer" ? "▲" : "≈";
}

/** A cell's colour: blue for cheaper, orange for pricier, stronger with the size (capped at 15%). */
function heatColor(dev: number): string {
  if (!Number.isFinite(dev) || tone(dev) === "usual") return "var(--surface-3)";
  const strength = Math.min(1, Math.abs(dev) / FULL);
  const color = dev < 0 ? "var(--cheaper)" : "var(--dearer)";
  return `color-mix(in srgb, ${color} ${Math.round(22 + strength * 66)}%, var(--surface))`;
}

function weekdayName(weekday: number, locale: string, form: "short" | "long" = "short"): string {
  // 01/11/2026 was a Sunday.
  return new Date(Date.UTC(2026, 10, 1 + weekday)).toLocaleDateString(locale, { weekday: form, timeZone: "UTC" });
}

function localHour(t: number, o: number): number {
  const lt = t + o;
  return Math.floor((lt - Math.floor(lt / DAY) * DAY) / HOUR);
}

function localWeekday(t: number, o: number): number {
  return (((Math.floor((t + o) / DAY) + 4) % 7) + 7) % 7;
}

function localDate(t: number, o: number, locale: string, opts: Intl.DateTimeFormatOptions): string {
  return new Date((t + o) * 1000).toLocaleString(locale, { ...opts, timeZone: "UTC" });
}

function hh(h: number): string {
  return String(((h % 24) + 24) % 24).padStart(2, "0");
}

function offsetText(o: number): string {
  const sign = o < 0 ? "−" : "+";
  const abs = Math.abs(o);
  const h = Math.floor(abs / HOUR);
  const m = Math.round((abs % HOUR) / 60);
  return `UTC${sign}${h}${m ? `:${String(m).padStart(2, "0")}` : ""}`;
}

/** The middle value (the mean of the two middle ones for an even count). */
function middle(values: number[]): number {
  const s = [...values].sort((a, b) => a - b);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

/** The width of a box, followed as the window changes. */
function useWidth(initial: number): [RefObject<HTMLDivElement | null>, number] {
  const ref = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(initial);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const observer = new ResizeObserver(([entry]) => setWidth(Math.max(240, Math.round(entry.contentRect.width))));
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  return [ref, width];
}

interface Tip {
  x: number;
  y: number;
  lines: string[];
}

function TipBox({ tip, width }: { tip: Tip | null; width: number }): JSX.Element | null {
  if (!tip) return null;
  return (
    <div className="chart-tip" role="presentation" style={{ left: tip.x, top: tip.y, transform: `translateX(${tip.x > width / 2 ? "-105%" : "12px"})` }}>
      {tip.lines.map((line, i) => <div key={i} className={i === 0 ? "tip-head" : undefined}>{line}</div>)}
    </div>
  );
}

/** "Now": the newest reading (the chip, the clock's hand and the map's outline all use it). */
function nowOf(view: HourlyView): { t: number; o: number } {
  const last = view.points[view.points.length - 1];
  return { t: view.now?.t ?? Math.floor(Date.now() / 1000), o: last?.o ?? 0 };
}

/** C9: the price now against the usual price of this hour and day. */
export function NowChip({ view }: { view: HourlyView }): JSX.Element | null {
  const { t, settings } = useApp();
  const locale = localeOf(settings?.language);
  const now = view.now;
  if (!now || now.usual === null || !(now.usual > 0)) return null;
  const dev = Math.log(now.price / now.usual);
  const { o } = nowOf(view);
  const vars = { pct: absPct(dev), day: weekdayName(localWeekday(now.t, o), locale), hour: hh(localHour(now.t, o)) };
  const kind = tone(dev);
  const text = kind === "cheaper" ? t("hr.chip.below", vars) : kind === "dearer" ? t("hr.chip.above", vars) : t("hr.chip.usual", vars);
  return <span className={`hr-chip ${kind}`} title={t("hr.chip.tip")}>{text}</span>;
}

export function HourlySection({ view }: { view: HourlyView }): JSX.Element {
  const { t, settings, update } = useApp();
  const locale = localeOf(settings?.language);
  const p = view.pattern;
  // Reset to reset; the days before the first reset make a partial week of their own.
  const weeks = view.resets.length > 0
    ? (view.points.length && view.points[0].t < view.resets[0] ? [view.resets[0] - WEEK, ...view.resets] : view.resets)
    : view.points.length ? [view.points[0].t] : [];
  // The week chart opens on this week; a week that started less than 2 days ago opens on the week
  // before (a nearly empty chart says nothing). A click on a calendar day opens its week.
  const opening = (): number => {
    const lastWeek = weeks[weeks.length - 1];
    const read = view.points.filter((q) => q.t >= lastWeek).length;
    return weeks.length > 1 && read < 48 ? weeks.length - 2 : weeks.length - 1;
  };
  const [page, setPage] = useState(opening);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => setPage(opening()), [weeks.length, view.source]);
  const weekRef = useRef<HTMLDivElement>(null);
  const openDay = (t0: number): void => {
    const found = weeks.findIndex((w) => w <= t0 && t0 < w + WEEK);
    setPage(found >= 0 ? found : weeks.length - 1);
    weekRef.current?.scrollIntoView({ block: "start", behavior: "smooth" });
    weekRef.current?.focus({ preventScroll: true });
  };

  const clockName = view.clock === "realm" ? t("hr.clock.realm") : t("hr.clock.pc");
  const source = view.source === "house" ? t("hr.source.house") : t("hr.source.scans");
  return (
    <div className="card section hourly">
      <div className="row wrap hourly-head">
        <div className="hourly-title">
          <h2>{t("hr.title")}</h2>
          <p className="hint">{t("hr.subtitle")}</p>
        </div>
        <div className="hourly-tools">
          <div className="segmented" role="group" aria-label={t("hr.clock")}>
            <button aria-pressed={view.clock === "pc"} onClick={() => void update("hourlyClock", "pc")}>{t("hr.clock.pc")}</button>
            <button aria-pressed={view.clock === "realm"} aria-disabled={!view.realmClockKnown}
              aria-describedby={view.realmClockKnown ? undefined : "hr-realm-why"}
              onClick={() => { if (view.realmClockKnown) void update("hourlyClock", "realm"); }}>{t("hr.clock.realm")}</button>
          </div>
          {!view.realmClockKnown && <p id="hr-realm-why" className="hint hourly-why">{t("hr.clock.realm.unknown")}</p>}
        </div>
      </div>

      {!view.source ? (
        <div className="empty slim"><div><h3>{t("hr.none")}</h3><p>{t("hr.none.hint")}</p></div></div>
      ) : (
        <>
          <p className="hint hourly-basis">
            <span title={view.source === "scans" ? t("hr.source.scans.tip") : undefined}>
              {t("hr.basis", { source, weeks: p.weeks, clock: clockName, offset: offsetText(nowOf(view).o) })}
            </span>
            {" · "}{view.resetFromGame ? t("hr.reset.game") : t("hr.reset.table")}
          </p>
          <BestCards view={view} t={t} />
          <div className="hourly-pair">
            <HourProfile view={view} />
            <ClockFace view={view} />
          </div>
          <div ref={weekRef} tabIndex={-1} className="hourly-anchor">
            <WeekChart view={view} locale={locale} weeks={weeks} page={page} setPage={setPage} />
          </div>
          <DayHourMap view={view} locale={locale} />
          <DemandBars view={view} />
          <MonthCalendar view={view} locale={locale} onOpen={openDay} />
        </>
      )}
    </div>
  );
}

/** C8: when to act, only when the pattern repeats week after week (the gate). */
function BestCards({ view, t }: { view: HourlyView; t: T }): JSX.Element {
  const p = view.pattern;
  if (p.gate !== "ok" || !p.cheapest) {
    const text = p.gate === "small" ? t("hr.gate.small", { pct: `${Math.round(p.spread * 100)}%` })
      : p.gate === "inconsistent" ? t("hr.gate.inconsistent")
        : t("hr.gate.few", { weeks: p.weeks });
    return <div className="notice-card hourly-gate" role="note"><b>{t("hr.gate.title")}</b> {text}</div>;
  }
  const range = (start: number): string => t("hr.window", { start: hh(start), end: hh(start + 3) });
  const units = view.units;
  const cheap = (
    <div className="card kpi static">
      <h3>{t("hr.card.cheap")}</h3>
      <div className="value cheaper">▼ {range(p.cheapest.start)}</div>
      <div className="hint">{t("hr.card.cheap.hint", { pct: absPct(p.cheapest.dev), agree: p.cheapest.weeksAgree, total: p.cheapest.weeksTotal })}</div>
    </div>
  );
  // Without the auction house there are no units: only the cheap hours, and one line on what is missing.
  if (!units) {
    return (
      <div className="hour-cards single">
        {cheap}
        <p className="hint">{t("hr.card.more")}</p>
      </div>
    );
  }
  return (
    <div className="hour-cards">
      {cheap}
      <div className="card kpi static">
        <h3>{t("hr.card.post")}</h3>
        {units.fewest ? (
          <>
            <div className="value">{range(units.fewest.start)}</div>
            <div className="hint">{t("hr.card.post.hint", { pct: absPct(units.fewest.dev) })}</div>
          </>
        ) : <div className="hint">{t("hr.tip.none")}</div>}
      </div>
      <div className="card kpi static">
        <h3>{t("hr.card.buy")}</h3>
        {units.busiest ? (
          <>
            <div className="value">{range(units.busiest.start)}</div>
            <div className="hint">{t("hr.card.buy.hint", { pct: `${Math.round(units.busiest.share * 100)}%` })}</div>
          </>
        ) : <div className="hint">{t("hr.tip.none")}</div>}
      </div>
    </div>
  );
}

/** C5: how much each hour of the day is usually above or below normal: a box (the usual range), a dot (the middle). */
function HourProfile({ view }: { view: HourlyView }): JSX.Element {
  const { t } = useApp();
  const [box, width] = useWidth(640);
  const [tip, setTip] = useState<Tip | null>(null);
  const p = view.pattern;
  const H = 200;
  const left = 50;
  const right = 10;
  const top = 18;
  const bottom = 22;
  const plotW = width - left - right;
  const plotH = H - top - bottom;
  const values = p.hours.flatMap((s) => [s.q10, s.q90]).filter(Number.isFinite);
  const span = Math.max(Math.log(1.06), ...values.map(Math.abs)) * 1.1;
  const y = (dev: number): number => top + plotH / 2 - (dev / span) * (plotH / 2);
  const bw = plotW / 24;
  const x = (h: number): number => left + h * bw;
  const cheap = p.gate === "ok" ? p.cheapest : null;
  const dear = p.gate === "ok" ? p.dearest : null;
  const band = (w: { start: number; hours: number } | null, cls: string): JSX.Element[] => {
    if (!w) return [];
    return Array.from({ length: w.hours }, (_, i) => (w.start + i) % 24).map((h) => (
      <rect key={`${cls}${h}`} x={x(h)} y={top} width={bw} height={plotH} className={cls} />
    ));
  };
  const cheapest = p.cheapest ? t("hr.profile.cheapest", { range: `${hh(p.cheapest.start)}–${hh(p.cheapest.start + 3)}h`, pct: pctText(p.cheapest.dev) }) : "";
  const dearest = p.dearest ? t("hr.profile.dearest", { range: `${hh(p.dearest.start)}–${hh(p.dearest.start + 3)}h`, pct: pctText(p.dearest.dev) }) : "";
  const onMove = (e: MouseEvent<SVGSVGElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - rect.left) / rect.width) * width;
    const h = Math.floor((px - left) / bw);
    if (h < 0 || h > 23) return setTip(null);
    const s = p.hours[h];
    setTip({
      x: x(h) + bw / 2, y: 6,
      lines: Number.isFinite(s.median)
        ? [t("hr.tip.hour", { hour: hh(h), pct: pctText(s.median) }), t("hr.tip.range", { lo: pctText(s.q25), hi: pctText(s.q75) }), t("hr.tip.n", { n: s.n })]
        : [`${hh(h)}h`, t("hr.tip.none")],
    });
  };
  return (
    <div className="hourly-block">
      <h3>{t("hr.profile")}</h3>
      <div className="chart-wrap" ref={box}>
        <svg className="chart" viewBox={`0 0 ${width} ${H}`} role="img" aria-label={`${t("hr.profile.label")}. ${cheapest} ${dearest}`}
          onMouseMove={onMove} onMouseLeave={() => setTip(null)}>
          {band(cheap, "hr-band-cheaper")}
          {band(dear, "hr-band-dearer")}
          <line x1={left} x2={width - right} y1={y(0)} y2={y(0)} className="chart-grid" />
          <text x={left - 6} y={y(0) + 3.5} textAnchor="end" className="chart-value">{t("hr.profile.usual")}</text>
          <text x={left - 6} y={top + 8} textAnchor="end" className="chart-value">{pctText(span)}</text>
          <text x={left - 6} y={top + plotH} textAnchor="end" className="chart-value">{pctText(-span)}</text>
          {p.hours.map((s, h) => {
            const cx = x(h) + bw / 2;
            if (!Number.isFinite(s.median)) return null;
            return (
              <g key={h}>
                <line x1={cx} x2={cx} y1={y(s.q90)} y2={y(s.q10)} className="hr-whisker" />
                <rect x={cx - bw * 0.3} y={y(s.q75)} width={bw * 0.6} height={Math.max(1, y(s.q25) - y(s.q75))} className="hr-box" />
                <circle cx={cx} cy={y(s.median)} r={3.4} className={`hr-dot ${tone(s.median)}`} />
              </g>
            );
          })}
          {Array.from({ length: 8 }, (_, i) => i * 3).map((h) => (
            <text key={h} x={x(h) + bw / 2} y={H - 6} textAnchor="middle" className="chart-label">{`${h}h`}</text>
          ))}
        </svg>
        <TipBox tip={tip} width={width} />
      </div>
      <div className="legend">
        <span className="sw hr-boxsw" />{t("hr.legend.box")}
        <span className="sw hr-dotsw" />{t("hr.legend.dot")}
        <span className="sw hr-dotsw cheaper" />{t("hr.legend.cheaper")}
        <span className="sw hr-dotsw dearer" />{t("hr.legend.dearer")}
        {cheap && <><span className="sw hr-cheapbandsw" />{t("hr.legend.cheapHours")}</>}
        {dear && <><span className="sw hr-dearbandsw" />{t("hr.legend.dearHours")}</>}
      </div>
      <p className="hint">{cheapest} {dearest}</p>
    </div>
  );
}

/** C7: the same profile as a 24-hour clock, with a hand at the hour now. Decoration next to C5, never instead. */
function ClockFace({ view }: { view: HourlyView }): JSX.Element {
  const { t } = useApp();
  const p = view.pattern;
  const size = 200;
  const c = size / 2;
  const R = 78;
  const r = 50;
  const now = nowOf(view);
  const hourNow = localHour(now.t, now.o);
  const nowDev = view.now && view.now.usual ? Math.log(view.now.price / view.now.usual) : NaN;
  const pt = (a: number, rr: number): string => `${(c + rr * Math.cos(a)).toFixed(1)},${(c + rr * Math.sin(a)).toFixed(1)}`;
  const angle = (h: number): number => (h / 24) * 2 * Math.PI - Math.PI / 2;
  const labels: Array<{ h: number; anchor: "start" | "end" | "middle"; dy: number }> = [
    { h: 0, anchor: "middle", dy: 0 }, { h: 6, anchor: "start", dy: 4 }, { h: 12, anchor: "middle", dy: 9 }, { h: 18, anchor: "end", dy: 4 },
  ];
  return (
    <div className="hourly-block clock-block">
      <h3>{t("hr.clockface")}</h3>
      <svg className="chart clock" viewBox="-8 -8 216 216" width={size} height={size} role="img"
        aria-label={`${t("hr.clockface")}. ${t("hr.now")}: ${Number.isFinite(nowDev) ? t("hr.now.vs", { pct: pctText(nowDev) }) : "—"}`}>
        {p.hours.map((s, h) => (
          <path key={h} className="hr-wedge" fill={heatColor(s.median)}
            d={`M${pt(angle(h), R)}A${R},${R} 0 0 1 ${pt(angle(h + 1), R)}L${pt(angle(h + 1), r)}A${r},${r} 0 0 0 ${pt(angle(h), r)}Z`} />
        ))}
        {labels.map(({ h, anchor, dy }) => {
          const a = angle(h);
          return <text key={h} x={c + (R + 12) * Math.cos(a)} y={c + (R + 12) * Math.sin(a) + dy} textAnchor={anchor} className="chart-label">{`${h}h`}</text>;
        })}
        <line x1={c} y1={c} x2={c + (R + 2) * Math.cos(angle(hourNow + 0.5))} y2={c + (R + 2) * Math.sin(angle(hourNow + 0.5))} className="hr-hand" />
        <circle cx={c} cy={c} r={r - 6} className="hr-face" />
        <text x={c} y={c - 3} textAnchor="middle" className="hr-face-title">{t("hr.now")}</text>
        <text x={c} y={c + 14} textAnchor="middle" className={`hr-face-value ${tone(nowDev)}`}>
          {Number.isFinite(nowDev) ? `${arrow(nowDev)} ${pctText(nowDev)}` : "—"}
        </text>
      </svg>
    </div>
  );
}

/** C1 + C3: one week hour by hour (reset to reset), a pager, and the past weeks behind it. */
function WeekChart({ view, locale, weeks, page, setPage }: {
  view: HourlyView; locale: string; weeks: number[]; page: number; setPage(page: number): void;
}): JSX.Element {
  const { t } = useApp();
  const [box, width] = useWidth(700);
  const [tip, setTip] = useState<Tip | null>(null);
  const [past, setPast] = useState(false);
  const start = weeks[Math.max(0, Math.min(page, weeks.length - 1))] ?? 0;
  const end = start + WEEK;
  const inWeek = (from: number) => view.points.filter((q) => q.t >= from && q.t < from + WEEK);
  const shown = inWeek(start);
  const others = past ? weeks.filter((w) => w !== start).map((w) => ({ w, pts: inWeek(w) })) : [];
  // The typical week: the middle price of the OTHER weeks at each hour of the week.
  const typical = useMemo(() => {
    if (!past || weeks.length < 2) return [];
    const byHour = new Map<number, number[]>();
    for (const w of weeks) {
      if (w === start) continue;
      for (const q of inWeek(w)) {
        const k = Math.floor((q.t - w) / HOUR);
        byHour.set(k, [...(byHour.get(k) ?? []), q.v]);
      }
    }
    return [...byHour.entries()].sort((a, b) => a[0] - b[0]).map(([k, vs]) => ({ k, v: middle(vs) }));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [past, start, weeks.join(","), view.points]);
  const H = 240;
  const left = 56;
  const right = 10;
  const top = 26;
  const bottom = 24;
  const plotW = width - left - right;
  const plotH = H - top - bottom;
  const all = [...shown.map((q) => q.v), ...others.flatMap((o) => o.pts.map((q) => q.v)), ...typical.map((q) => q.v)];
  const lo = all.length ? Math.min(...all) : 0;
  const hi = all.length ? Math.max(...all) : 1;
  const pad = Math.max(1, (hi - lo) * 0.08);
  const y = (v: number): number => top + plotH - ((v - (lo - pad)) / Math.max(1, hi - lo + 2 * pad)) * plotH;
  const xAt = (k: number): number => left + (k / 168) * plotW;
  const xT = (s: number): number => xAt((s - start) / HOUR);
  // A line that breaks over a missing hour (never drawn across a gap).
  const path = (pts: Array<{ k: number; v: number }>): string => {
    let d = "";
    let prev = -2;
    for (const q of pts) {
      d += `${q.k === prev + 1 ? "L" : "M"}${xAt(q.k + 0.5).toFixed(1)},${y(q.v).toFixed(1)}`;
      prev = q.k;
    }
    return d;
  };
  const rel = (pts: typeof shown, from: number) => pts.map((q) => ({ k: Math.floor((q.t - from) / HOUR), v: q.v }));
  const o = shown[0]?.o ?? nowOf(view).o;
  // The day bands follow the local midnights (the week itself starts at the reset hour).
  const midnight = Math.floor((start + o) / DAY) * DAY - o;
  const bands = Array.from({ length: 8 }, (_, d) => midnight + d * DAY)
    .map((m) => ({ m, a: Math.max(start, m), b: Math.min(end, m + DAY) }))
    .filter((band) => band.b > band.a);
  const label = `${localDate(start, o, locale, { day: "2-digit", month: "2-digit" })} – ${localDate(end - 1, o, locale, { day: "2-digit", month: "2-digit" })}`;
  const onMove = (e: MouseEvent<SVGSVGElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - rect.left) / rect.width) * width;
    const k = Math.floor(((px - left) / plotW) * 168);
    const q = shown.find((s) => Math.floor((s.t - start) / HOUR) === k);
    if (!q) return setTip(null);
    setTip({
      x: xAt(k + 0.5), y: 8,
      lines: [
        localDate(q.t, q.o, locale, { weekday: "short", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }),
        `${t("hr.tip.market")}: ${shortMoney(q.v)}`,
        ...(view.source === "house" ? [t("hr.tip.onSale", { count: q.q.toLocaleString(locale) })] : []),
      ],
    });
  };
  return (
    <div className="hourly-block">
      <div className="row wrap hourly-subhead">
        <h3>{t("hr.week")}</h3>
        <div className="row wrap pager">
          <button className="button icon-button" aria-label={t("hr.week.prev")} title={t("hr.week.prev")} disabled={page <= 0} onClick={() => setPage(page - 1)}>◀</button>
          <span className="pager-label" aria-live="polite">{label}</span>
          <button className="button icon-button" aria-label={t("hr.week.next")} title={t("hr.week.next")} disabled={page >= weeks.length - 1} onClick={() => setPage(page + 1)}>▶</button>
          <button className="button" disabled={page === weeks.length - 1} onClick={() => setPage(weeks.length - 1)}>{t("hr.week.this")}</button>
          <button className="button" aria-pressed={past} disabled={weeks.length < 2} onClick={() => setPast(!past)}>{t("hr.week.past")}</button>
        </div>
      </div>
      <div className="chart-wrap" ref={box}>
        <svg className="chart" viewBox={`0 0 ${width} ${H}`} role="img" aria-label={`${t("hr.week.label")} ${label}`}
          onMouseMove={onMove} onMouseLeave={() => setTip(null)}>
          {bands.map((band, i) => {
            const w = xT(band.b) - xT(band.a);
            return (
              <g key={band.m}>
                <rect x={xT(band.a)} y={top} width={w} height={plotH} className={i % 2 ? "hr-day odd" : "hr-day"} />
                {w >= 40 && <text x={xT(band.a) + 4} y={top - 8} className="chart-label">{localDate(band.m + HOUR, o, locale, { weekday: "short", day: "2-digit" })}</text>}
              </g>
            );
          })}
          {view.resets.filter((r) => r >= start && r < end).map((r) => (
            <g key={r}>
              <line x1={xT(r)} x2={xT(r)} y1={top} y2={top + plotH} className="hr-reset" />
              <text x={xT(r) + 4} y={top + 12} className="hr-reset-label">⟳ {t("hr.legend.reset")}</text>
            </g>
          ))}
          {others.map((w) => <path key={w.w} d={path(rel(w.pts, w.w))} className="hr-past" />)}
          <path d={path(rel(shown, start))} className="hr-line" />
          {typical.length > 1 && <path d={path(typical)} className="hr-typical" />}
          <text x={left - 6} y={y(hi) + 4} textAnchor="end" className="chart-value">{shortMoney(hi)}</text>
          <text x={left - 6} y={y(lo) + 4} textAnchor="end" className="chart-value">{shortMoney(lo)}</text>
        </svg>
        <TipBox tip={tip} width={width} />
      </div>
      {shown.length < 24 && <p className="hint">{t("hr.week.few", { n: shown.length })}</p>}
      <div className="legend">
        <span className="sw hr-this" />{t("hr.legend.this")}
        {past && <><span className="sw hr-pastsw" />{t("hr.legend.past")}<span className="sw hr-typicalsw" />{t("hr.legend.typical")}</>}
        {view.resets.some((r) => r >= start && r < end) && <><span className="sw hr-resetsw" />{t("hr.legend.reset")}</>}
      </div>
    </div>
  );
}

/** C4: day of the week x hour of the day, each square how far from usual; a table with the numbers. */
function DayHourMap({ view, locale }: { view: HourlyView; locale: string }): JSX.Element {
  const { t } = useApp();
  const [box, width] = useWidth(700);
  const [tip, setTip] = useState<Tip | null>(null);
  const [table, setTable] = useState(false);
  const p = view.pattern;
  const now = nowOf(view);
  // The weeks start at the reset (B4): its weekday is the first row.
  const first = view.resets.length ? localWeekday(view.resets[view.resets.length - 1], now.o) : 1;
  const rows = Array.from({ length: 7 }, (_, i) => (first + i) % 7);
  const resetDay = view.resets.length ? first : -1;
  const left = 60;
  const top = 18;
  const cw = (width - left - 4) / 24;
  const ch = 24;
  const H = top + 7 * ch + 6;
  const showNumbers = cw >= 34;
  const nowRow = localWeekday(now.t, now.o);
  const nowCol = localHour(now.t, now.o);
  const cellText = (w: number, h: number): string => {
    const c = p.grid[w][h];
    return t("hr.heat.tip", { day: weekdayName(w, locale, "long"), hour: hh(h), pct: pctText(c.value) })
      + (c.thin ? ` · ${t("hr.heat.thin")}` : "");
  };
  const onMove = (e: MouseEvent<SVGSVGElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - rect.left) / rect.width) * width;
    const py = ((e.clientY - rect.top) / rect.height) * H;
    const h = Math.floor((px - left) / cw);
    const r = Math.floor((py - top) / ch);
    if (h < 0 || h > 23 || r < 0 || r > 6) return setTip(null);
    const w = rows[r];
    setTip({ x: left + h * cw + cw / 2, y: top + r * ch + ch + 4, lines: [cellText(w, h), t("hr.heat.n", { n: p.grid[w][h].n })] });
  };
  return (
    <div className="hourly-block">
      <div className="row wrap hourly-subhead">
        <h3>{t("hr.heat")}</h3>
        <div className="segmented" role="group" aria-label={t("hr.heat")}>
          <button aria-pressed={!table} onClick={() => setTable(false)}>{t("hr.heat.grid")}</button>
          <button aria-pressed={table} onClick={() => setTable(true)}>{t("hr.heat.table")}</button>
        </div>
      </div>
      {view.longWeeks ? <p className="hint">{t("hr.heat.long", { weeks: view.longWeeks })}</p> : null}
      <div ref={box}>
      {table ? (
        <div className="table-scroll" tabIndex={0} role="region" aria-label={t("hr.heat.caption")}>
          {(width < 900 ? [[0, 12], [12, 24]] : [[0, 24]]).map(([from, to]) => (
            <table key={from} className="table data heat-table">
              <caption className="hint">{t("hr.heat.caption")}{to - from < 24 ? ` · ${from}–${to - 1}h` : ""}</caption>
              <thead>
                <tr><th scope="col">{t("hr.heat.day")}</th>{Array.from({ length: to - from }, (_, i) => <th key={i} scope="col" className="num">{from + i}</th>)}</tr>
              </thead>
              <tbody>
                {rows.map((w) => (
                  <tr key={w}>
                    <th scope="row">{weekdayName(w, locale)}{w === resetDay ? " ⟳" : ""}</th>
                    {Array.from({ length: to - from }, (_, i) => {
                      const c = p.grid[w][from + i];
                      return <td key={i} className={`num ${tone(c.value)}${c.thin ? " thin" : ""}`}>{pctText(c.value).replace("%", "")}</td>;
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          ))}
        </div>
      ) : (
        <div className="chart-wrap">
          <svg className="chart" viewBox={`0 0 ${width} ${H}`} role="img" aria-label={t("hr.heat.label")}
            onMouseMove={onMove} onMouseLeave={() => setTip(null)}>
            {Array.from({ length: 8 }, (_, i) => i * 3).map((h) => (
              <text key={h} x={left + h * cw + 2} y={top - 6} className="chart-label">{`${h}h`}</text>
            ))}
            {rows.map((w, r) => (
              <g key={w}>
                <text x={4} y={top + r * ch + 16} className={w === resetDay ? "hr-row reset" : "hr-row"}>{`${w === resetDay ? "⟳ " : ""}${weekdayName(w, locale)}`}</text>
                {Array.from({ length: 24 }, (_, h) => {
                  const c = p.grid[w][h];
                  return (
                    <g key={h}>
                      <rect x={left + h * cw} y={top + r * ch} width={cw - 2} height={ch - 2} rx={3} fill={heatColor(c.value)}
                        className={c.thin ? "hr-cell thin" : "hr-cell"} />
                      {showNumbers && <text x={left + h * cw + cw / 2 - 1} y={top + r * ch + 15} textAnchor="middle" className="hr-cell-text">{pctText(c.value).replace("%", "")}</text>}
                    </g>
                  );
                })}
              </g>
            ))}
            <rect x={left + nowCol * cw - 1} y={top + rows.indexOf(nowRow) * ch - 1} width={cw} height={ch} className="hr-now" />
          </svg>
          <TipBox tip={tip} width={width} />
        </div>
      )}
      </div>
      {!table && !showNumbers && <p className="hint">{t("hr.heat.point")}</p>}
      <div className="legend">
        <span className="sw hr-cheapersw" />{t("hr.legend.cheaper")}
        <span className="sw hr-dearersw" />{t("hr.legend.dearer")}
        <span className="sw hr-thinsw" />{t("hr.heat.thin")}
        <span className="sw hr-nowsw" />{t("hr.legend.now")}
      </div>
    </div>
  );
}

/** C12: the units that leave the auction house each hour (median of the days): bought, expired or cancelled. */
function DemandBars({ view }: { view: HourlyView }): JSX.Element | null {
  const { t } = useApp();
  const [box, width] = useWidth(700);
  const [tip, setTip] = useState<Tip | null>(null);
  const units = view.units;
  if (!units) return null;
  const H = 160;
  const left = 50;
  const top = 10;
  const bottom = 22;
  const plotW = width - left - 10;
  const plotH = H - top - bottom;
  const max = Math.max(1, ...units.gone.filter(Number.isFinite));
  const bw = plotW / 24;
  const busiest = units.busiest;
  const inBusy = (h: number): boolean => !!busiest && (h - busiest.start + 24) % 24 < 3;
  const busyText = busiest ? t("hr.demand.busiest", { range: `${hh(busiest.start)}–${hh(busiest.start + 3)}h` }) : "";
  return (
    <div className="hourly-block">
      <h3>{t("hr.demand")}</h3>
      <p className="hint">{t("hr.demand.hint")}</p>
      <div className="chart-wrap" ref={box}>
        <svg className="chart" viewBox={`0 0 ${width} ${H}`} role="img" aria-label={`${t("hr.demand.label")} ${busyText}`}
          onMouseMove={(e) => {
            const rect = e.currentTarget.getBoundingClientRect();
            const h = Math.floor(((((e.clientX - rect.left) / rect.width) * width) - left) / bw);
            if (h < 0 || h > 23) return setTip(null);
            const g = units.gone[h];
            setTip({ x: left + h * bw + bw / 2, y: 6, lines: [t("hr.demand.tip", { hour: hh(h), units: Number.isFinite(g) ? Math.round(g).toLocaleString() : "—" })] });
          }}
          onMouseLeave={() => setTip(null)}>
          <line x1={left} x2={width - 10} y1={top + plotH} y2={top + plotH} className="chart-axis" />
          <text x={left - 6} y={top + 8} textAnchor="end" className="chart-value">{Math.round(max).toLocaleString()}</text>
          {units.gone.map((g, h) => Number.isFinite(g) ? (
            <rect key={h} x={left + h * bw + 2} y={top + plotH - (g / max) * plotH} width={bw - 4} height={(g / max) * plotH}
              rx={2} className={inBusy(h) ? "hr-bar busy" : "hr-bar"} />
          ) : <text key={h} x={left + h * bw + bw / 2} y={top + plotH - 4} textAnchor="middle" className="hr-nodata">–</text>)}
          {Array.from({ length: 8 }, (_, i) => i * 3).map((h) => (
            <text key={h} x={left + h * bw + bw / 2} y={H - 6} textAnchor="middle" className="chart-label">{`${h}h`}</text>
          ))}
        </svg>
        <TipBox tip={tip} width={width} />
      </div>
      {busyText && <p className="hint">{busyText}</p>}
    </div>
  );
}

/** C15: the last 30 days, one square each (its 24 hours as a small line, the day against the month); a click opens its week. */
function MonthCalendar({ view, locale, onOpen }: { view: HourlyView; locale: string; onOpen(t: number): void }): JSX.Element | null {
  const { t } = useApp();
  const days = view.calendar.slice(-35);
  const o = nowOf(view).o;
  if (days.length === 0) return null;
  const firstWeekday = localWeekday(days[0].start + 1, o);
  return (
    <div className="hourly-block">
      <h3>{t("hr.cal")}</h3>
      <div className="cal-grid">
        {Array.from({ length: 7 }, (_, i) => <div key={`h${i}`} className="cal-head" aria-hidden="true">{weekdayName((firstWeekday + i) % 7, locale)}</div>)}
        {days.map((d) => {
          const values = d.hours.filter(Number.isFinite);
          const lo = values.length ? Math.min(...values) : 0;
          const hi = values.length ? Math.max(...values) : 1;
          const pts = d.hours.map((v, h) => (Number.isFinite(v) ? `${(2 + (h / 23) * 76).toFixed(1)},${(22 - ((v - lo) / Math.max(1, hi - lo)) * 18).toFixed(1)}` : null))
            .filter(Boolean).join(" ");
          const date = localDate(d.start + 1, o, locale, { day: "2-digit", month: "2-digit" });
          const text = t("hr.cal.tip", { date, price: Number.isFinite(d.median) ? shortMoney(d.median) : "—", pct: pctText(d.dev) })
            + (d.reset ? ` · ${t("hr.cal.reset")}` : "");
          return (
            <button key={d.start} type="button" className={`cal-day ${tone(d.dev)}`} title={`${text}. ${t("hr.cal.open")}`}
              aria-label={`${text}. ${t("hr.cal.open")}`} onClick={() => onOpen(d.start)}>
              <span className="cal-top">
                <span className="cal-date">{date}{d.reset ? " ⟳" : ""}</span>
                <span className={`cal-pct ${tone(d.dev)}`}>{pctText(d.dev)}</span>
              </span>
              <svg viewBox="0 0 80 24" className="cal-spark" aria-hidden="true" preserveAspectRatio="none">
                <polyline points={pts} />
              </svg>
            </button>
          );
        })}
      </div>
      <p className="hint">{t("hr.cal.hint")} <Money copper={medianDay(view)} /></p>
    </div>
  );
}

function medianDay(view: HourlyView): number | null {
  const values = view.calendar.map((d) => d.median).filter(Number.isFinite);
  return values.length ? Math.round(middle(values)) : null;
}
