#!/usr/bin/env node
// Renders each board as one compact contact sheet (two phone pairs per row)
// and quantises it to a 64-colour PNG so all sheets together stay under ~3 MB.
// These are the committed images the PR body embeds.
//
//   node docs/design-log/2026-12-08-native-frames/sheets.mjs
//
// Needs Playwright Chromium (as render.mjs) and python3 with Pillow for the
// quantise step. Writes sheets/<board>.png next to this file.
import { createRequire } from "node:module";
import { mkdirSync, mkdtempSync, readdirSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(join(here, "../../../pwa/node_modules/playwright"))); }

const outDir = join(here, "sheets");
mkdirSync(outDir, { recursive: true });
const raw = mkdtempSync(join(tmpdir(), "frames-sheets-"));

// Phone boards: 1,760 px fits two light+dark pairs per row. Desk boards keep
// one Mac per row.
const WIDTH = { "mac.html": 1600, "entry-points.html": 1600 };
const boards = readdirSync(here).filter((f) => f.endsWith(".html") && f !== "index.html");

const browser = await chromium.launch();
for (const b of boards) {
  const page = await browser.newPage({ viewport: { width: WIDTH[b] || 1760, height: 1000 }, deviceScaleFactor: 1 });
  await page.goto(pathToFileURL(join(here, b)).href, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: join(raw, b.replace(".html", ".png")), fullPage: true });
  await page.close();
}
await browser.close();

const py = `
import sys, os
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]
for f in sorted(os.listdir(src)):
    im = Image.open(os.path.join(src, f)).convert("RGB")
    q = im.quantize(colors=64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    q.save(os.path.join(dst, f), optimize=True)
`;
const r = spawnSync("python3", ["-I", "-c", py, raw, outDir], { stdio: "inherit" });
if (r.status !== 0) throw new Error("quantise step failed (needs python3 with Pillow)");

let total = 0;
for (const f of readdirSync(outDir)) {
  const n = statSync(join(outDir, f)).size;
  total += n;
  console.log(`${f}  ${Math.round(n / 1024)} KB`);
}
console.log(`total ${(total / 1024 / 1024).toFixed(2)} MB in ${outDir}`);
