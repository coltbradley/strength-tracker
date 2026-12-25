#!/usr/bin/env node
// Builds the design boards for ST-175 / ST-176 (spec:
// docs/superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md).
//
//   node docs/design-log/2026-12-08-native-frames/build.mjs
//
// Each board is a self-contained HTML file: inline CSS, the PWA's real token
// values copied in from pwa/src/styles.css at build time, fonts loaded from
// pwa/public/fonts by relative path (no network). Every frame is drawn twice,
// light and dark. Edit the frames in src/, then rebuild and re-render
// (render.mjs). Design scratch only: nothing here ships.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { frameCss, phone, mac, esc } from "./src/ui.mjs";
import { TODAY_FRAMES } from "./src/today.mjs";
import { WEEK_FRAMES } from "./src/weektrends.mjs";
import { NAV_FRAMES, TRANSITION_FRAMES } from "./src/navtransition.mjs";
import { GARMIN_FRAMES } from "./src/garmin.mjs";
import { PLAN_FRAMES } from "./src/coachplan.mjs";
import { MAC_FRAMES, ENTRY_FRAMES } from "./src/mac.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "../../..");

// ---- tokens, verbatim from the one stylesheet ----
const styles = readFileSync(join(root, "pwa/src/styles.css"), "utf8");
function block(selector) {
  const marker = `${selector} {`;
  const start = styles.indexOf(marker);
  if (start < 0) throw new Error(`token block ${selector} not found in pwa/src/styles.css`);
  let depth = 1, i = start + marker.length;
  const from = i;
  while (depth > 0) { if (styles[i] === "{") depth++; else if (styles[i] === "}") depth--; i++; }
  return styles.slice(from, i - 1);
}
const tokens = `/* Tokens copied from pwa/src/styles.css (light :root, then the dark block). */
.t-light, .t-dark {${block(":root")}}
.t-dark {${block(':root[data-theme="dark"]')}}`;

// ---- frames ----
function phoneFrame(f) {
  const o = f.opts || {};
  const mk = (theme) => phone({ id: f.id, theme, tab: o.tab === undefined ? "Train" : o.tab, back: o.back, noBar: o.noBar, scrolled: o.scrolled, body: f.body(), overlay: o.overlay ? o.overlay() : "" });
  return `<div class="frame" data-frame="${f.id}"><div class="cap"><b>${f.id}</b><span class="ttl">${esc(f.title)}</span><p>${esc(f.purpose)}</p></div>
<div class="pair">${mk("light")}${mk("dark")}</div></div>`;
}

function macFrame(f) {
  const mk = (theme) => mac({ id: f.id, theme, nav: f.nav, recordSub: f.sub, body: f.body(), overlay: f.overlay ? f.overlay() : "" });
  return `<div class="frame" data-frame="${f.id}"><div class="cap" style="max-width:1440px"><b>${f.id}</b><span class="ttl">${esc(f.title)}</span><p>${esc(f.purpose)}</p></div>
<div class="mac-pair">${mk("light")}${mk("dark")}</div></div>`;
}

function diaFrame(f) {
  const mk = (theme) => `<div class="mac t-${theme}" id="${f.id}-${theme}" style="display:block;height:auto;padding:28px 32px"><div style="display:flex;flex-direction:column;gap:16px">${f.body()}</div></div>`;
  return `<div class="frame" data-frame="${f.id}"><div class="cap" style="max-width:1440px"><b>${f.id}</b><span class="ttl">${esc(f.title)}</span><p>${esc(f.purpose)}</p></div>
<div class="mac-pair">${mk("light")}${mk("dark")}</div></div>`;
}

const NAV_TABLE = `<table style="border-collapse:collapse;font-size:15px;background:#f3f1f6;margin-bottom:8px">
<thead><tr>${["", "Strength focus", "Endurance focus", "Balanced", "No focus set"].map((h) => `<th style="text-align:left;padding:10px 14px;border-bottom:2px solid #1c1922">${h}</th>`).join("")}</tr></thead><tbody>
${[
  ["Tabs, in order", "Train · Program · Record · Trends", "same", "same", "same"],
  ["Opens on", "Train (Today)", "Train (Today)", "Train (Today)", "Train (Today)"],
  ["Today: hero slot", "the lift", "the run", "whatever is planned; both if both", "as balanced"],
  ["Today: at-a-glance order", "Load · Strength · Legs · Feel", "Load · Legs · Strength · Feel", "Load · Legs · Strength · Feel", "as balanced"],
  ["Program › Week totals", "Load · Legs (hard sets) · Run · Plan", "Load · Run · Legs · Plan", "Load · Run · Legs · Plan", "as balanced"],
  ["Record opens on", "Strength", "Endurance", "Strength", "Strength"],
  ["Trends card order", "Load · Strength · Legs · Feel", "Load · Legs · Strength · Feel", "Load · Legs · Strength · Feel", "as balanced"],
  ["Mac dashboard, first card", "the lift", "the run", "both, lift first without times", "as balanced"],
  ["Mac sidebar", "Today · Week · Program · Record · Trends · Season · Coach (fixed)", "same", "same", "same"],
].map((r) => `<tr>${r.map((c, i) => `<td style="padding:9px 14px;border-bottom:1px solid #b9b4c2;${i === 0 ? "font-weight:800" : ""}">${c}</td>`).join("")}</tr>`).join("")}
</tbody></table>`;

const BOARDS = [
  { file: "today.html", title: "Today in each focus", tag: "ST-175 · frames 1", intro: "iPhone 393 × 852, light and dark. The block's lead (strength, endurance, balanced) decides what leads Today; the other modality always keeps its own line. Verdict first, always: a guardrail from either side wins placement.", sections: [["Today", TODAY_FRAMES, phoneFrame]] },
  { file: "week-trends.html", title: "Week and Trends in each focus", tag: "ST-175 · frames 2", intro: "Week lives at the top of the Program tab; Trends is its own tab. The lead changes order, never content: both modalities are on every surface.", sections: [["Week (Program tab)", WEEK_FRAMES.filter((f) => f.id.startsWith("W")), phoneFrame], ["Trends", WEEK_FRAMES.filter((f) => f.id.startsWith("R")), phoneFrame]] },
  { file: "navigation-transition.html", title: "Navigation per focus, and the transition moment", tag: "ST-175 · frames 3, 4", intro: "One tab set for every lead, so motor memory never breaks; the lead only sets defaults (table). The focus changes only when the athlete confirms a phase with a new lead, or changes the season.", pre: NAV_TABLE, sections: [["Navigation", NAV_FRAMES, phoneFrame], ["The transition moment", TRANSITION_FRAMES, phoneFrame]] },
  { file: "entry-points.html", title: "Entry points into activity detail and Garmin views", tag: "ST-175 · frame 5", intro: "Desk-size documentation frame in the app's tokens, light and dark.", sections: [["Entry points", ENTRY_FRAMES, diaFrame]] },
  { file: "garmin.html", title: "Garmin: activity list, detail, wellness, partial states", tag: "ST-176", intro: "iPhone compact. Every Garmin-origin value carries attribution. Never drawn: Training Status, Body Battery, load ratio, any composite or readiness score, band or colour zones on load, predicted finish times.", sections: [["Activity list and detail", GARMIN_FRAMES.filter((f) => /^G[12]/.test(f.id)), phoneFrame], ["Empty and partial states", GARMIN_FRAMES.filter((f) => f.id.startsWith("G3")), phoneFrame], ["Wellness", GARMIN_FRAMES.filter((f) => f.id.startsWith("G4")), phoneFrame]] },
  { file: "coach-plan.html", title: "A running coach's plan", tag: "ST-53 · draft for owner approval", spec: "docs/superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md", intro: "iPhone 393 × 852, light and dark. The plan belongs to the coach: the athlete checks it, confirms it, replaces it or withdraws it, and nothing here edits it. Planned and done are never a ratio, and a day is never missed.", sections: [["Import", PLAN_FRAMES.filter((f) => f.id.startsWith("P1")), phoneFrame], ["Week and Today", PLAN_FRAMES.filter((f) => !f.id.startsWith("P1")), phoneFrame]] },
  { file: "mac.html", title: "Mac at desk scale", tag: "ST-175 frame 6 · ST-176 desk layout", intro: "1440 × 900, light and dark. Same reads as iPhone; the dashboard puts the lead's card first.", sections: [["Mac", MAC_FRAMES, macFrame]] },
];

function page(b) {
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>${esc(b.title)} · native frames 2026-12-08</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>${tokens}
${frameCss}</style></head>
<body class="board">
<header><h1>${esc(b.title)}<small>${esc(b.tag)}</small></h1><p>${esc(b.intro)} Spec: <code>${b.spec || "docs/superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md"}</code>. Illustrative data only.</p></header>
${b.pre || ""}
${b.sections.map(([h, frames, fn]) => `<h2>${esc(h)}</h2><div class="rowf">${frames.map(fn).join("\n")}</div>`).join("\n")}
</body></html>`;
}

for (const b of BOARDS) writeFileSync(join(here, b.file), page(b));

const index = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Native frames 2026-12-08 (ST-175, ST-176)</title>
<style>${frameCss}</style></head><body class="board"><header><h1>Native focus and Garmin frames<small>ST-175 · ST-176 · draft for owner approval</small></h1>
<p>Spec: <code>docs/superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md</code>. Rebuild with <code>node build.mjs</code>; render PNGs with <code>node render.mjs</code>.</p></header>
<ul style="font-size:17px;line-height:2;margin-left:20px">${BOARDS.map((b) => `<li><a href="${b.file}">${esc(b.title)}</a> <span style="color:#4a4552">(${esc(b.tag)})</span></li>`).join("")}</ul></body></html>`;
writeFileSync(join(here, "index.html"), index);
console.log(`built ${BOARDS.length} boards: ${BOARDS.map((b) => b.file).join(", ")}`);
export { BOARDS };
