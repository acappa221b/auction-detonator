/**
 * The harness report: one page with every screenshot (theme, language, size) and what each check
 * found. Opens in any browser: companion/harness/out/report.html. Also a JSON copy for tools.
 */
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { PNG } from "pngjs";
import pixelmatch from "pixelmatch";
import { RULES, type Issue } from "./checks";

export interface Shot {
  screen: string;
  title: string;
  theme: string;
  language: string;
  size: string;
  file: string;
  ms: number;
  issues: Issue[];
  axe: Array<{ id: string; impact: string | null; help: string; nodes: number; targets: string[] }>;
  /** Share of pixels that changed since the last run (null: no earlier picture). */
  changed: number | null;
}

/** Compares a new screenshot with the one of the last run. Returns the share of pixels changed. */
export function diffWithPrevious(current: string, previous: string): number | null {
  if (!existsSync(previous)) return null;
  const a = PNG.sync.read(readFileSync(current));
  const b = PNG.sync.read(readFileSync(previous));
  if (a.width !== b.width || a.height !== b.height) return 1;
  const out = new PNG({ width: a.width, height: a.height });
  const n = pixelmatch(a.data, b.data, out.data, a.width, a.height, { threshold: 0.12 });
  return n / (a.width * a.height);
}

const esc = (s: string): string => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c] ?? c);

export function writeReport(dir: string, shots: Shot[], startedAt: number): { errors: number; warnings: number } {
  let errors = 0;
  let warnings = 0;
  for (const s of shots) {
    for (const i of s.issues) {
      if (i.severity === "error") errors++;
      else warnings++;
    }
    for (const a of s.axe) {
      if (a.impact === "serious" || a.impact === "critical") errors++;
      else warnings++;
    }
  }
  const ruleRows = Object.entries(RULES).map(([id, text]) => {
    const fails = shots.reduce((n, s) => n + s.issues.filter((i) => i.rule === id && i.severity === "error").length, 0);
    return `<tr><td class="${fails ? "bad" : "good"}">${fails ? "✗" : "✓"}</td><td><code>${id}</code></td><td>${esc(text)}</td><td class="n">${fails || ""}</td></tr>`;
  }).join("");
  const axeFails = shots.reduce((n, s) => n + s.axe.length, 0);
  const cards = shots.map((s) => {
    const list = [
      ...s.issues.map((i) => `<li class="${i.severity}"><code>${i.rule}</code> ${esc(i.message)} <span>${esc(i.where)}</span></li>`),
      ...s.axe.map((a) => `<li class="${a.impact === "serious" || a.impact === "critical" ? "error" : "warn"}"><code>axe:${a.id}</code> ${esc(a.help)} <span>${a.nodes} element(s): ${esc(a.targets.join(" | "))}</span></li>`),
    ].join("");
    const ok = s.issues.length === 0 && s.axe.length === 0;
    const changed = s.changed === null ? "new" : s.changed < 0.001 ? "same" : `${(s.changed * 100).toFixed(1)}% changed`;
    return `<figure class="${ok ? "ok" : "fail"}" data-theme="${s.theme}" data-lang="${s.language}" data-size="${s.size}">
      <a href="${esc(s.file)}" target="_blank"><img loading="lazy" src="${esc(s.file)}" alt="${esc(s.title)}"></a>
      <figcaption><b>${esc(s.title)}</b><span>${s.theme} · ${s.language} · ${s.size} · ${s.ms} ms · ${changed}</span>
      ${ok ? '<p class="pass">All checks pass</p>' : `<ul>${list}</ul>`}</figcaption></figure>`;
  }).join("");
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Companion UI harness</title><style>
:root{--bg:#0f1014;--s:#17191f;--b:#2a2e37;--t:#ece8dc;--m:#9aa0ac;--g:#4cc26d;--r:#ef6159;--y:#e8b04a;--a:#d9a836}
@media (prefers-color-scheme: light){:root:not([data-theme=dark]){--bg:#f3f1ec;--s:#fff;--b:#ddd6c8;--t:#1d1f24;--m:#5f6573;--g:#1d8a3e;--r:#c4352c;--y:#a86f05;--a:#9c6d06}}
body{margin:0;background:var(--bg);color:var(--t);font:14px/1.5 "Segoe UI",system-ui,sans-serif}
header{padding:28px 32px 8px}h1{margin:0;font-size:24px}header p{color:var(--m);margin:4px 0 0}
.kpis{display:flex;gap:12px;flex-wrap:wrap;padding:16px 32px}.kpi{background:var(--s);border:1px solid var(--b);border-radius:12px;padding:12px 18px;min-width:150px}
.kpi b{display:block;font-size:24px}.kpi.bad b{color:var(--r)}.kpi.good b{color:var(--g)}
table{border-collapse:collapse;margin:8px 32px 20px;background:var(--s);border:1px solid var(--b);border-radius:12px;overflow:hidden}
td{padding:6px 12px;border-bottom:1px solid var(--b)}td.good{color:var(--g)}td.bad{color:var(--r)}td.n{text-align:right}
.filters{padding:0 32px 12px;display:flex;gap:8px;flex-wrap:wrap}.filters button{background:var(--s);color:var(--t);border:1px solid var(--b);border-radius:8px;padding:5px 12px;cursor:pointer}
.filters button[aria-pressed=true]{border-color:var(--a);color:var(--a)}
.gallery{display:grid;grid-template-columns:repeat(auto-fill,minmax(420px,1fr));gap:16px;padding:0 32px 40px}
figure{margin:0;background:var(--s);border:1px solid var(--b);border-radius:12px;overflow:hidden}figure.fail{border-color:var(--r)}
figure img{width:100%;display:block;border-bottom:1px solid var(--b)}figcaption{padding:10px 14px}figcaption span{display:block;color:var(--m);font-size:12px}
ul{margin:8px 0 0;padding-left:18px}li{font-size:12.5px}li.error{color:var(--r)}li.warn{color:var(--y)}li span{color:var(--m)}.pass{color:var(--g);margin:6px 0 0}
code{font-size:12px}
</style></head><body>
<header><h1>Auction Detonator Companion: UI harness</h1><p>${new Date(startedAt).toISOString()} · ${shots.length} screenshots · ${((Date.now() - startedAt) / 1000).toFixed(0)} s</p></header>
<div class="kpis"><div class="kpi ${errors ? "bad" : "good"}"><b>${errors}</b>errors</div><div class="kpi"><b>${warnings}</b>warnings</div>
<div class="kpi ${axeFails ? "bad" : "good"}"><b>${axeFails}</b>accessibility findings</div>
<div class="kpi"><b>${Math.round(shots.reduce((n, s) => n + s.ms, 0) / Math.max(1, shots.length))} ms</b>average screen time</div></div>
<table><tbody>${ruleRows}</tbody></table>
<div class="filters" role="group" aria-label="Filter">
<button data-f="all" aria-pressed="true">All</button><button data-f="fail" aria-pressed="false">Only problems</button>
<button data-f="dark" aria-pressed="false">Dark</button><button data-f="light" aria-pressed="false">Light</button>
<button data-f="small" aria-pressed="false">Smallest window</button></div>
<main class="gallery">${cards}</main>
<script>
document.querySelectorAll(".filters button").forEach(b=>b.onclick=()=>{
 document.querySelectorAll(".filters button").forEach(x=>x.setAttribute("aria-pressed",x===b));
 const f=b.dataset.f;document.querySelectorAll("figure").forEach(fig=>{
  fig.hidden=!(f==="all"||(f==="fail"&&fig.classList.contains("fail"))||fig.dataset.theme===f||(f==="small"&&fig.dataset.size.startsWith("980")));});});
</script></body></html>`;
  writeFileSync(join(dir, "report.html"), html);
  writeFileSync(join(dir, "report.json"), JSON.stringify({ startedAt, errors, warnings, shots }, null, 2));
  return { errors, warnings };
}
