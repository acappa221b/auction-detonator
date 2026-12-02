/**
 * The AAA checks of a screen, run inside the window. Each rule is something a person would notice
 * as "unfinished": a text key instead of a text, "NaN", cut text, tiny text, buttons too small to
 * hit, things on top of each other, a chart without labels, numbers not lined up, a page with no
 * title. Accessibility (contrast, names, roles) comes from axe-core on top of these.
 *
 * The function below is sent to the window as is: it must not use anything from outside.
 */

export interface Issue {
  rule: string;
  severity: "error" | "warn";
  message: string;
  where: string;
}

export const RULES: Record<string, string> = {
  "no-raw-keys": "Every text is a real text, never a translation key (like dash.title).",
  "no-bad-values": "No NaN, undefined, null, Infinity, [object Object] or Invalid Date on screen.",
  "no-horizontal-scroll": "The page never scrolls sideways.",
  "no-clipped-text": "Text is never cut without an ellipsis and a tooltip.",
  "min-font-size": "No text smaller than 11 px.",
  "target-size": "Every button, field and clickable row is at least 28 px tall (24 px wide).",
  "no-overlap": "Clickable things never sit on top of each other.",
  "page-title": "Every screen has exactly one title (h1).",
  "chart-a11y": "Every chart has a role, a name and at least one mark.",
  "chart-labels": "Chart labels never overlap.",
  "money-format": "Money is always gold/silver/copper, or ----- when unknown.",
  "numbers-right": "Numbers in tables are right-aligned.",
  "images-alt": "Every image has a text alternative.",
  "focus-ring": "The keyboard focus is always visible.",
  "console-clean": "The window writes no errors to its console.",
  "fast-screen": "A screen is ready in less than 1.2 seconds.",
};

/** Runs in the window. Returns the problems found on the screen as it is now. */
export function inspectScreen(): Issue[] {
  const issues: Issue[] = [];
  const describe = (el: Element): string => {
    const id = el.id ? `#${el.id}` : "";
    const cls = typeof el.className === "string" && el.className ? `.${el.className.trim().split(/\s+/).slice(0, 2).join(".")}` : "";
    const text = (el.textContent ?? "").trim().slice(0, 40);
    return `${el.tagName.toLowerCase()}${id}${cls}${text ? ` "${text}"` : ""}`;
  };
  const visible = (el: Element): boolean => {
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) return false;
    const s = getComputedStyle(el);
    if (s.visibility === "hidden" || s.display === "none" || Number(s.opacity) === 0) return false;
    // Screen-reader-only text is meant to be invisible.
    return !(el.closest(".sr"));
  };
  const add = (rule: string, severity: Issue["severity"], message: string, el?: Element): void => {
    if (issues.filter((i) => i.rule === rule).length < 12) issues.push({ rule, severity, message, where: el ? describe(el) : "" });
  };

  // Text nodes.
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  const keyPattern = /^[a-z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$/;
  const bad = /(^|[^A-Za-z])(NaN|undefined|null|Infinity|\[object Object\]|Invalid Date)([^A-Za-z]|$)/;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const text = (node.textContent ?? "").trim();
    const parent = node.parentElement;
    if (!text || !parent || !visible(parent) || parent.closest("script,style,.mono,code,.allow-raw")) continue;
    if (keyPattern.test(text) && !/\.(lua|exe|csv|json|toc|sqlite|log)$/i.test(text)) add("no-raw-keys", "error", `Translation key on screen: ${text}`, parent);
    if (bad.test(text)) add("no-bad-values", "error", `Bad value on screen: ${text.slice(0, 60)}`, parent);
    const size = parseFloat(getComputedStyle(parent).fontSize);
    if (size < 11 && !parent.closest("svg")) add("min-font-size", "error", `Text of ${size}px`, parent);
    if (parent.closest("svg") && size < 9.5) add("min-font-size", "error", `Chart text of ${size}px`, parent);
  }

  // Sideways scroll.
  const main = document.querySelector("main.content");
  if (main && main.scrollWidth > main.clientWidth + 1) add("no-horizontal-scroll", "error", `Content is ${main.scrollWidth - main.clientWidth}px too wide`, main);
  if (document.documentElement.scrollWidth > document.documentElement.clientWidth + 1) add("no-horizontal-scroll", "error", "The window scrolls sideways");

  // Cut text.
  for (const el of Array.from(document.querySelectorAll("main *, .topbar *, .sidebar *"))) {
    if (!visible(el) || el.children.length > 0 && !el.matches("button,td,th,.bar-label")) continue;
    const s = getComputedStyle(el);
    const clips = ["hidden", "clip"].includes(s.overflowX) || ["hidden", "clip"].includes(s.overflow);
    if (!clips || el.closest(".table-card") === el) continue;
    if (el.scrollWidth > el.clientWidth + 1) {
      if (s.textOverflow !== "ellipsis") add("no-clipped-text", "error", "Text is cut", el);
      // An item name has its own tooltip (Item.tsx), like the game's.
      else if (!el.getAttribute("title") && !el.closest("[title]") && !el.closest("[data-item]") && !el.querySelector("[data-item]")) {
        add("no-clipped-text", "warn", "Cut with … but no tooltip", el);
      }
    }
  }

  // Clickable things.
  // With a dialog or the palette open, only what is inside it can be clicked.
  const modal = Array.from(document.querySelectorAll(".overlay")).find(visible) ?? document.body;
  const targets = Array.from(modal.querySelectorAll("button, a[href], input:not([type=checkbox]):not([type=radio]), select, [role=button], tr[tabindex], [tabindex='0']"))
    .filter((el) => visible(el) && !el.matches(".link"));
  const boxes = targets.map((el) => ({ el, r: el.getBoundingClientRect() }));
  for (const { el, r } of boxes) {
    if (r.height < 28 - 0.5 || r.width < 24) add("target-size", "error", `${Math.round(r.width)}x${Math.round(r.height)}px`, el);
  }
  for (let i = 0; i < boxes.length; i++) {
    for (let j = i + 1; j < boxes.length; j++) {
      const a = boxes[i];
      const b = boxes[j];
      if (a.el.contains(b.el) || b.el.contains(a.el)) continue;
      const x = Math.min(a.r.right, b.r.right) - Math.max(a.r.left, b.r.left);
      const y = Math.min(a.r.bottom, b.r.bottom) - Math.max(a.r.top, b.r.top);
      if (x > 2 && y > 2) add("no-overlap", "error", `On top of ${describe(b.el)}`, a.el);
    }
  }

  // One title.
  const titles = Array.from(document.querySelectorAll("main h1")).filter(visible);
  if (titles.length !== 1) add("page-title", "error", `${titles.length} titles (h1) on the screen`);

  // Charts.
  for (const svg of Array.from(document.querySelectorAll("main svg.chart, main svg[data-chart]")).filter(visible)) {
    if (svg.getAttribute("role") !== "img" || !svg.getAttribute("aria-label")) add("chart-a11y", "error", "Chart without role=img and a name", svg);
    if (svg.querySelectorAll("rect, path, circle, polyline, line.mark").length === 0) add("chart-a11y", "error", "Chart without marks", svg);
    const labels = Array.from(svg.querySelectorAll("text")).map((t) => t.getBoundingClientRect()).filter((r) => r.width > 0);
    for (let i = 0; i < labels.length; i++) {
      for (let j = i + 1; j < labels.length; j++) {
        const x = Math.min(labels[i].right, labels[j].right) - Math.max(labels[i].left, labels[j].left);
        const y = Math.min(labels[i].bottom, labels[j].bottom) - Math.max(labels[i].top, labels[j].top);
        if (x > 1 && y > 1) {
          add("chart-labels", "error", "Two chart labels overlap", svg);
          i = labels.length;
          break;
        }
      }
    }
  }

  // Money.
  const money = /^[+-]?(([\d.,\u00a0\u202f]+g)?\s*(\d{1,2}s)?\s*\d{1,2}c|-----)$/;
  for (const el of Array.from(document.querySelectorAll(".money")).filter(visible)) {
    const text = (el.textContent ?? "").replace(/\s+/g, " ").trim().replace(/ /g, "");
    if (!money.test(text)) add("money-format", "error", `Money shown as "${text}"`, el);
  }

  // Numbers in tables.
  // Key/value tables (label, value) are read like text: only data tables line numbers up.
  for (const cell of Array.from(document.querySelectorAll("main td, main th")).filter((c) => visible(c) && !c.closest("table.kv"))) {
    const onlyMoney = cell.children.length >= 1 && Array.from(cell.children).every((c) => c.classList.contains("money"));
    const raw = (cell.textContent ?? "").trim();
    // A date like 20.10.2026 (German, Russian) is a date, not a number.
    const numeric = /^[+-]?[\d.,]+%?$/.test(raw) && !/^\d{1,2}\.\d{1,2}\.\d{2,4}$/.test(raw);
    const align = getComputedStyle(cell).textAlign;
    if ((onlyMoney || numeric) && !["right", "end"].includes(align)) add("numbers-right", "error", "Number not right-aligned", cell);
  }

  // Images.
  for (const img of Array.from(document.querySelectorAll("img")).filter(visible)) {
    if (!img.getAttribute("alt") && img.getAttribute("role") !== "presentation") add("images-alt", "error", "Image without alt", img);
  }
  return issues;
}

/** Runs in the window: is the focused element showing a focus ring? */
export function focusShows(): { ok: boolean; where: string } {
  const el = document.activeElement as HTMLElement | null;
  if (!el || el === document.body) return { ok: true, where: "" };
  const s = getComputedStyle(el);
  const ring = (s.outlineStyle !== "none" && parseFloat(s.outlineWidth) >= 1) || (s.boxShadow && s.boxShadow !== "none");
  return { ok: Boolean(ring), where: `${el.tagName.toLowerCase()} "${(el.textContent ?? "").trim().slice(0, 30)}"` };
}
