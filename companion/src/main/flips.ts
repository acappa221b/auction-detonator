/**
 * The addon's Opportunities tab (docs/PLANO-GRAFICO-HORARIO.md, phase 5, 02/12/2026): the items worth
 * buying at one hour of the day and selling at another, in each market whose auction house we follow.
 *
 * The addon has every item's price of the last 720 hours (D.history) but not how many units leave the
 * auction house, so the Companion picks the items: the ones that sell the most (units gone in the last 7
 * days, houses.ts HouseSeries.activity) whose price moves the same way day after day (the shared engine,
 * hourlyPattern, with its gate), and enough to pay the auction house cut. The data addon carries them
 * (D.flips: item and units gone per day); the game works out the hours, prices and profit itself, on its
 * own clock, with the same engine (Data/ItemHours.lua), so the tab says what the item's chart says.
 *
 * One house holds thousands of items: only the CANDIDATES that sell the most are worked out (a few ms
 * each), one at a time with a pause between them (the app never freezes), once per new hour of the house.
 */
import { medianOf, hourlyPattern, splitMarketId, type HourlyOptions } from "@apedo/shared";
import type { Database } from "./db/database";
import { houseOfMarket, type HouseSeries, type HouseStore } from "./houses";
import { clockOf } from "./hourly";

export const FLIP_LIMITS = {
  /** Items worked out per market: the ones with the most gold gone in the last 7 days. */
  candidates: 250,
  /** Items the game gets per market. */
  keep: 40,
  /** Fewer units gone a day than this: not worth a place in the list. */
  minPerDay: 5,
  /** The dear hours over the cheap ones at least this much (the auction house cut and some room). */
  minSpread: 0.1,
  /** Days of units gone that count. */
  days: 7,
};

/** The faction houses keep 5% of a sale, the neutral one 15% (the same as the addon's Core/Compat.lua). */
const CUT = { faction: 0.05, neutral: 0.15 };

export interface Flip {
  itemId: number;
  /** Units gone a day (bought, expired or cancelled), the last 7 days. */
  perDay: number;
  /** The dear window over the cheap one, as a share. */
  spread: number;
  /** Profit of one unit after the cut, in copper, at the usual prices of both windows. */
  profit: number;
}

const WEEK = 7 * 86_400;

/** The flips of one house: the items that sell the most, worked out one at a time. */
export async function findFlips(
  series: HouseSeries, options: HourlyOptions, cut: number, pause: () => Promise<void> = () => new Promise((resolve) => setImmediate(resolve)),
): Promise<Flip[]> {
  const L = FLIP_LIMITS;
  const activity = series.activity(L.days * 24);
  const candidates = [...activity.entries()]
    .filter(([key, a]) => !key.includes(":") && a.units / L.days >= L.minPerDay && a.now > 0)
    .sort((a, b) => b[1].gold - a[1].gold || Number(a[0]) - Number(b[0]))
    .slice(0, L.candidates);
  const out: Flip[] = [];
  for (const [key, a] of candidates) {
    const points = series.points(key).map((p) => ({ t: p.t, v: p.price, o: options.offset(p.t) }));
    const pattern = hourlyPattern(points, options);
    await pause();
    if (pattern.gate !== "ok" || !pattern.cheapest || !pattern.dearest) continue;
    const spread = Math.exp(pattern.dearest.dev - pattern.cheapest.dev) - 1;
    if (!(spread >= L.minSpread)) continue;
    const last = points[points.length - 1];
    const reference = medianOf(points.filter((p) => p.t > last.t - WEEK).map((p) => p.v));
    const buy = reference * Math.exp(pattern.cheapest.dev);
    const sell = reference * Math.exp(pattern.dearest.dev);
    const profit = Math.floor(sell * (1 - cut) - buy);
    if (!(profit > 0)) continue;
    out.push({ itemId: Number(key), perDay: a.units / L.days, spread, profit });
  }
  // The most gold a day first: profit of one unit times the units that leave in a day.
  out.sort((a, b) => b.profit * b.perDay - a.profit * a.perDay || a.itemId - b.itemId);
  return out.slice(0, L.keep);
}

interface Held {
  newest: number;
  clock: string;
  flips: Flip[];
}

/** The flips of each market, worked out again when its house has a new hour or the clock changed. */
export class FlipFinder {
  private readonly held = new Map<string, Held>();
  private running = false;

  constructor(private readonly db: Database, private readonly store: HouseStore) {}

  /** Works out the markets whose house moved on; true when one of them changed. */
  async refresh(marketIds: string[], clock: "pc" | "realm"): Promise<boolean> {
    if (this.running) return false;
    this.running = true;
    let changed = false;
    try {
      for (const marketId of marketIds) {
        const mapped = houseOfMarket(this.db, marketId);
        const split = splitMarketId(marketId);
        const series = mapped ? this.store.series(mapped.region, mapped.house) : null;
        if (!mapped || !split || !series || series.newestAt() === 0) continue;
        const { options, useRealm } = clockOf(this.db, split.marketKey, clock);
        const clockKey = `${useRealm ? "realm" : "pc"}:${options.resetAnchor ?? 0}`;
        const held = this.held.get(marketId);
        if (held && held.newest === series.newestAt() && held.clock === clockKey) continue;
        const neutral = split.marketKey.endsWith(":Neutral");
        const flips = await findFlips(series, options, neutral ? CUT.neutral : CUT.faction);
        this.held.set(marketId, { newest: series.newestAt(), clock: clockKey, flips });
        changed = true;
      }
    } finally {
      this.running = false;
    }
    return changed;
  }

  /** The flips of a market as the data addon carries them, or null when none were worked out. */
  forAddon(marketId: string): { t: number; items: Array<[number, number]> } | null {
    const held = this.held.get(marketId);
    if (!held || held.flips.length === 0) return null;
    return { t: held.newest, items: held.flips.map((f) => [f.itemId, Math.max(1, Math.round(f.perDay))]) };
  }

  /** The flips of a market (the tests and the Diagnostics). */
  of(marketId: string): Flip[] {
    return this.held.get(marketId)?.flips ?? [];
  }
}
