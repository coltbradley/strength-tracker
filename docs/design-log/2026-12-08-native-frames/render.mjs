#!/usr/bin/env node
// Renders every frame in the boards to PNG with Playwright Chromium, plus one
// full-page image per board.
//
//   node docs/design-log/2026-12-08-native-frames/render.mjs [outDir] [--scale=1]
//
// outDir defaults to ./out (gitignored by convention: do not commit it). The
// committed contact sheets in sheets/ come from sheets.mjs.
// Playwright comes from the environment (`require('playwright')` resolves
// from any directory in the cloud container); elsewhere use pwa/'s copy.
import { createRequire } from "node:module";
import { mkdirSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(join(here, "../../../pwa/node_modules/playwright"))); }

const args = process.argv.slice(2);
const out = resolve(args.find((a) => !a.startsWith("--")) || join(here, "out"));
const scale = Number((args.find((a) => a.startsWith("--scale=")) || "--scale=1").split("=")[1]);
mkdirSync(join(out, "frames"), { recursive: true });
mkdirSync(join(out, "boards"), { recursive: true });

const boards = readdirSync(here).filter((f) => f.endsWith(".html") && f !== "index.html");
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1600, height: 1000 }, deviceScaleFactor: scale });
let n = 0;
for (const b of boards) {
  await page.goto(pathToFileURL(join(here, b)).href, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  const fonts = await page.evaluate(() => [...document.fonts].filter((f) => f.status === "loaded").map((f) => f.family));
  if (!fonts.some((f) => f.includes("Chivo"))) throw new Error(`${b}: Chivo did not load (run from a checkout so ../../../pwa/public/fonts resolves)`);
  for (const el of await page.locator(".ph[id], .mac[id]").all()) {
    const id = await el.getAttribute("id");
    await el.screenshot({ path: join(out, "frames", `${id}.png`) });
    n++;
  }
  await page.screenshot({ path: join(out, "boards", b.replace(".html", ".png")), fullPage: true });
}
await browser.close();
console.log(`rendered ${n} frames from ${boards.length} boards into ${out}`);
