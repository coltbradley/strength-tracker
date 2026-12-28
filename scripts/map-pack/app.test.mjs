import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { validateStyleMin } from "@maplibre/maplibre-gl-style-spec";
import { PLACES } from "./build.mjs";
import { pack, swift, SWIFT } from "./demo-ski.mjs";
import { style, THEMES } from "./style.mjs";

const app = new URL("../../native/App/Map/", import.meta.url);
const read = (name) => JSON.parse(readFileSync(new URL(name, app), "utf8"));

test("the iPhone app ships the current style and the fonts it names", () => {
  for (const theme of Object.keys(THEMES)) {
    const s = read(`topo-${theme}.json`);
    assert.deepEqual(s, JSON.parse(JSON.stringify(style({ theme, base: "PACK", glyphs: "FONTS" }))),
      `run: node scripts/map-pack/style.mjs --theme ${theme} --base PACK --glyphs FONTS > native/App/Map/topo-${theme}.json`);
    assert.deepEqual(validateStyleMin(style({ theme, base: "file:///pack", glyphs: "file:///fonts" })).map((e) => e.message), [], theme);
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
    // Skiing is only where a region has lifts; the app offers its switch by the file.
    assert.deepEqual(r.files.map((f) => f.file).filter((f) => f !== "ski.pmtiles"), ["streets.pmtiles", "terrain.pmtiles", "contours.pmtiles", "trails.pmtiles"]);
    // Without it the app gives the level in words, never a colour that is wrong there.
    if (r.files.some((f) => f.file === "ski.pmtiles")) assert.match(r.skiSigns ?? "", /^(north-america|europe|japan)$/, `${r.id}: skiSigns`);
    for (const f of r.files) assert.ok(/^[0-9a-f]{64}$/.test(f.sha256) && f.bytes > 0, f.file);
  }
});

test("the demo's ski day and its map come from one made-up drawing", () => {
  assert.equal(readFileSync(SWIFT, "utf8"), swift(), "run: node scripts/map-pack/demo-ski.mjs");
  assert.deepEqual(readFileSync(new URL("../../native/UITests/MapPack/ski.pmtiles", import.meta.url)), pack(), "run: node scripts/map-pack/demo-ski.mjs");
});
