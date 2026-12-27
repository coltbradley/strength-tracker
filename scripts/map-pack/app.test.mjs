import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { PLACES } from "./build.mjs";
import { style, THEMES } from "./style.mjs";

const app = new URL("../../native/App/Map/", import.meta.url);
const read = (name) => JSON.parse(readFileSync(new URL(name, app), "utf8"));

test("the iPhone app ships the current style and the fonts it names", () => {
  for (const theme of Object.keys(THEMES)) {
    const s = read(`topo-${theme}.json`);
    assert.deepEqual(s, JSON.parse(JSON.stringify(style({ theme, base: "PACK", glyphs: "FONTS" }))),
      `run: node scripts/map-pack/style.mjs --theme ${theme} --base PACK --glyphs FONTS > native/App/Map/topo-${theme}.json`);
    for (const [font] of s.layers.map((l) => l.layout?.["text-font"]).filter(Boolean)) {
      assert.ok(existsSync(new URL(`fonts/${encodeURIComponent(font)}/0-255.pbf`, app)), font);
    }
  }
});

test("the app draws a symbol for every place the pack holds", () => {
  const swift = readFileSync(new URL("../../native/App/Sources/MapSymbols.swift", import.meta.url), "utf8");
  for (const kind of PLACES) assert.match(swift, new RegExp(`"${kind}": "`));
});

test("each region the app offers names one published release and its hashes", () => {
  const regions = JSON.parse(readFileSync(new URL("regions.json", import.meta.url), "utf8"));
  for (const r of read("regions.json")) {
    assert.deepEqual(r.bbox, regions[r.id].bbox);
    assert.match(r.release, new RegExp(`^https://github\\.com/coltbradley/strength-tracker/releases/download/map-${r.id}-\\d{8}$`));
    assert.deepEqual(r.files.map((f) => f.file), ["streets.pmtiles", "terrain.pmtiles", "contours.pmtiles", "trails.pmtiles"]);
    for (const f of r.files) assert.ok(/^[0-9a-f]{64}$/.test(f.sha256) && f.bytes > 0, f.file);
  }
});
