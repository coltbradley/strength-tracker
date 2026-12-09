#!/usr/bin/env node
// Self-review checks over every device frame in the built boards:
//   1. text is at least 11 px as rendered (SVG text measured after viewBox scaling);
//   2. controls are at least 44 x 44 px;
//   3. every HTML and SVG text run clears WCAG AA against its composited
//      background (4.5:1, or 3:1 for large text).
// Exits 1 on any violation.
//
//   node docs/design-log/2026-12-08-native-frames/check.mjs
import { createRequire } from "node:module";
import { readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(join(here, "../../../pwa/node_modules/playwright"))); }

const CONTROLS = ".bp,.bo,.bg,.chev,.segc > *,.tb a,.side a,.rpe > *";
const boards = readdirSync(here).filter((f) => f.endsWith(".html") && f !== "index.html");
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
const problems = new Map();
let runs = 0, frames = 0, controls = 0, minRatio = 99;

for (const b of boards) {
  await page.goto(pathToFileURL(join(here, b)).href, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  const r = await page.evaluate((CONTROLS) => {
    const parse = (s) => { const m = s.match(/rgba?\(([^)]+)\)/); if (!m) return null; const p = m[1].split(/[ ,/]+/).filter(Boolean).map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
    const over = (fg, bg) => [0, 1, 2].map((i) => fg[i] * fg[3] + bg[i] * (1 - fg[3]));
    const lum = (c) => { const [r, g, b] = c.map((v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
    const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
    const bgOf = (el) => { const stack = []; for (let e = el; e; e = e.parentElement) { const c = parse(getComputedStyle(e).backgroundColor); if (c && c[3] > 0) { stack.push(c); if (c[3] >= 1) break; } } let base = [255, 255, 255]; for (let i = stack.length - 1; i >= 0; i--) base = over(stack[i], base); return base; };
    const out = []; let runs = 0, controls = 0, minRatio = 99;
    const frames = document.querySelectorAll(".ph[id], .mac[id]");
    for (const fr of frames) {
      const id = fr.id.replace(/-(light|dark)$/, "");
      const w = document.createTreeWalker(fr, NodeFilter.SHOW_TEXT); let t;
      while ((t = w.nextNode())) {
        if (!t.textContent.trim()) continue;
        const el = t.parentElement; if (el.closest("svg")) continue;
        const cs = getComputedStyle(el); const fs = parseFloat(cs.fontSize); const fg = parse(cs.color);
        runs++;
        if (fs < 11) out.push([id, `text ${fs}px`, t.textContent.trim().slice(0, 40)]);
        if (!fg) { out.push([id, "colour not parsed", cs.color]); continue; }
        const bg = bgOf(el); const c = ratio(over(fg, bg), bg); minRatio = Math.min(minRatio, c);
        const need = fs >= 24 || (Number(cs.fontWeight) >= 700 && fs >= 18.66) ? 3 : 4.5;
        if (c < need) out.push([fr.id, `contrast ${c.toFixed(2)} < ${need}`, t.textContent.trim().slice(0, 40)]);
      }
      for (const s of fr.querySelectorAll("svg text")) {
        if (!s.textContent.trim()) continue;
        runs++;
        const m = s.getScreenCTM(); const px = parseFloat(getComputedStyle(s).fontSize) * Math.hypot(m.a, m.b);
        if (px < 10.95) out.push([id, `svg text ${px.toFixed(1)}px`, s.textContent.trim().slice(0, 40)]);
        const fg = parse(getComputedStyle(s).fill); if (!fg) continue;
        const bg = bgOf(s.closest("svg").parentElement); const c = ratio(over(fg, bg), bg); minRatio = Math.min(minRatio, c);
        if (c < 4.5) out.push([fr.id, `svg contrast ${c.toFixed(2)}`, s.textContent.trim().slice(0, 40)]);
      }
      for (const c of fr.querySelectorAll(CONTROLS)) {
        const bb = c.getBoundingClientRect(); if (!bb.width) continue;
        controls++;
        if (bb.width < 43.5 || bb.height < 43.5) out.push([id, `control ${Math.round(bb.width)}x${Math.round(bb.height)}`, c.textContent.trim().slice(0, 40)]);
      }
    }
    return { out, runs, controls, minRatio, frames: frames.length };
  }, CONTROLS);
  runs += r.runs; controls += r.controls; frames += r.frames; minRatio = Math.min(minRatio, r.minRatio);
  for (const p of r.out) problems.set(p.join("|"), `${b}  ${p.join("  ")}`);
}
await browser.close();
for (const p of problems.values()) console.log(p);
console.log(`${frames} frames · ${runs} text runs · ${controls} controls · lowest text contrast ${minRatio.toFixed(2)} · ${problems.size} problems`);
process.exit(problems.size ? 1 : 0);
