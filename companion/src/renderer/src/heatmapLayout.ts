/**
 * The layout of the Painel's heatmap (MarketHeatmap.tsx): pure code, no React, so the tests of the
 * main process read it too.
 */
export interface Rect { x: number; y: number; w: number; h: number }

/** Squarified treemap: boxes as close to squares as the sizes allow, biggest first. */
export function squarify<T>(items: T[], size: (item: T) => number, rect: Rect): Array<{ item: T; rect: Rect }> {
  const total = items.reduce((s, i) => s + Math.max(0, size(i)), 0);
  const out: Array<{ item: T; rect: Rect }> = [];
  if (!(total > 0) || rect.w <= 0 || rect.h <= 0) return out;
  const scale = (rect.w * rect.h) / total;
  const areas = items.map((item) => ({ item, area: Math.max(0, size(item)) * scale })).filter((a) => a.area > 0);
  let free = { ...rect };
  const worst = (row: typeof areas, side: number): number => {
    const sum = row.reduce((s, a) => s + a.area, 0);
    let max = 0;
    let min = Infinity;
    for (const a of row) {
      if (a.area > max) max = a.area;
      if (a.area < min) min = a.area;
    }
    return Math.max((side * side * max) / (sum * sum), (sum * sum) / (side * side * min));
  };
  const place = (row: typeof areas): void => {
    const sum = row.reduce((s, a) => s + a.area, 0);
    if (free.w >= free.h) {
      const w = sum / free.h;
      let y = free.y;
      for (const a of row) {
        const h = a.area / w;
        out.push({ item: a.item, rect: { x: free.x, y, w, h } });
        y += h;
      }
      free = { x: free.x + w, y: free.y, w: free.w - w, h: free.h };
    } else {
      const h = sum / free.w;
      let x = free.x;
      for (const a of row) {
        const w = a.area / h;
        out.push({ item: a.item, rect: { x, y: free.y, w, h } });
        x += w;
      }
      free = { x: free.x, y: free.y + h, w: free.w, h: free.h - h };
    }
  };
  let row: typeof areas = [];
  let i = 0;
  while (i < areas.length) {
    const side = Math.min(free.w, free.h);
    const next = [...row, areas[i]];
    if (row.length === 0 || worst(next, side) <= worst(row, side)) {
      row = next;
      i++;
    } else {
      place(row);
      row = [];
    }
  }
  if (row.length > 0) place(row);
  return out;
}

/** The color step of a change: "up-3" ... "flat" ... "down-3", or "none" without an earlier price. */
export function heatStep(change: number | null): string {
  if (change === null) return "none";
  const size = Math.abs(change);
  if (size < 0.02) return "flat";
  const level = size < 0.1 ? 1 : size < 0.3 ? 2 : 3;
  return `${change > 0 ? "up" : "down"}-${level}`;
}

