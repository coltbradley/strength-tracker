// The region pack builder, end to end on a made-up hill (no downloads).
//   node --test scripts/map-pack/build.test.mjs
// Needs what build.mjs needs; without those tools the end-to-end case skips.

import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { BARE, PARTS, style, THEMES } from "./style.mjs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { build, calm, checkBbox, metres, network, TERRAIN_ZOOM, tileRange, wholeTiles } from "./build.mjs";
import { ask, cut, tell, under } from "./facts.mjs";
import { grow, spread, squares, srgb } from "./ground.mjs";

const PMTILES = process.env.PMTILES ?? "pmtiles";
const has = (cmd, args) => spawnSync(cmd, args).status === 0;
const sh = (cmd, ...args) => execFileSync(cmd, args, { maxBuffer: 1 << 26, stdio: ["ignore", "pipe", "pipe"] });
const skip = has(PMTILES, ["--help"]) && has("gdalinfo", ["--version"]) ? false : "needs pmtiles and the GDAL tools";

test("the shipped regions are valid boxes", () => {
  const regions = JSON.parse(readFileSync(new URL("regions.json", import.meta.url), "utf8"));
  for (const r of Object.values(regions)) checkBbox(r.bbox);
  assert.throws(() => checkBbox([-121, 36, -123, 38]));
});

test("tile numbers and elevation decoding match the published schemes", () => {
  // Mount Diablo, 37.8816 N 121.9142 W.
  assert.deepEqual(tileRange([-121.9142, 37.8816, -121.9142, 37.8816], 11), { x0: 330, x1: 330, y0: 790, y1: 790 });
  assert.deepEqual(wholeTiles([-100, -10, 100, 10], 1).map((v) => +v.toFixed(3)), [-180, -85.051, 180, 85.051]);
  const [west, south, east, north] = wholeTiles([-121.9142, 37.8816, -121.9142, 37.8816], 11);
  assert.ok(west < -121.9142 && east > -121.9142 && south < 37.8816 && north > 37.8816 && Math.abs(east - west - 360 / 2048) < 1e-9);
  assert.equal(metres(128, 0, 0), 0);
  assert.equal(metres(132, 151, 128), 1175.5);
});

test("a trail's name gets a line without the switchbacks", () => {
  const zigzag = Array.from({ length: 41 }, (_, i) => [i * 40, i % 2 ? 40 : 0]);
  const line = calm(zigzag);
  assert.ok(line.slice(8, -8).every(([, y]) => Math.abs(y - 20) < 4));
  assert.deepEqual(line[0], [0, 0]);
  for (let i = 1; i < line.length; i++) assert.ok(line[i][0] > line[i - 1][0]);
});

test("junctions and the ground between them", () => {
  // A crossroads at the origin; its east arm is cut by a tile edge, 2 m apart.
  const { junctions, legs } = network([[[0, 0], [500, 0]], [[502, 0], [1000, 0]], [[-700, 0], [0, 0]], [[0, 0], [0, 100]]]);
  assert.deepEqual(junctions, [[0, 0]]);
  assert.deepEqual(legs.map((l) => Math.round(l.length)).sort((a, b) => a - b), [700, 1000]);
  // Two kilometres of Mercator at 38 degrees north are 1.58 on the ground.
  assert.equal(Math.round(network([[[0, 4579425], [2000, 4579425]]]).legs[0].length), 1576);
});

test("a style reads only the addresses it was given", () => {
  for (const theme of Object.keys(THEMES)) {
    const s = style({ theme, base: "file:///pack", glyphs: "file:///fonts" });
    assert.deepEqual(JSON.stringify(s).match(/[a-z]+:\/\/[^"]*/g).filter((u) => !/^(pmtiles|file):\/\/.*(\/pack\/|\/fonts\/)/.test(u)), []);
    for (const l of s.layers) if (l.source) assert.ok(s.sources[l.source], l.id);
    assert.equal(new Set(s.layers.map((l) => l.id)).size, s.layers.length);
    for (const id of Object.values(PARTS).flat()) assert.equal(s.layers.some((l) => l.id === id), !(THEMES[theme].bare && BARE.includes(id)), id);
  }
});

const y = (h) => [0.2126, 0.7152, 0.0722].reduce((sum, w, i) => {
  const v = parseInt(h.slice(1 + i * 2, 3 + i * 2), 16) / 255;
  return sum + w * (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
}, 0);
const contrast = (a, b) => (Math.max(y(a), y(b)) + 0.05) / (Math.min(y(a), y(b)) + 0.05);

test("height lines are brown on earth, dark on rock and blue on ice, and brown when nothing says", () => {
  for (const theme of ["light", "dark"]) {
    const c = THEMES[theme], line = style({ theme, base: "P", glyphs: "F" }).layers.find((l) => l.id === "contour");
    assert.deepEqual(line.paint["line-color"], ["match", ["coalesce", ["get", "ground"], ""], "rock", c.contourOn.rock, "ice", c.contourOn.ice, c.contour]);
    for (const on of Object.values(c.contourOn)) for (const ground of [c.land, c.rock]) assert.ok(contrast(on, ground) >= 3, `${theme} ${on} on ${ground}`);
  }
});

test("in the sun the run stands out from all it crosses, and every word from what is under it", () => {
  const c = THEMES.sunlight, s = style({ theme: "sunlight", base: "P", glyphs: "F" });
  assert.ok(!s.layers.some((l) => l.type === "hillshade") && y(c.land) === 1);
  // Every colour drawn under the run, read from the style itself.
  const under = s.layers.slice(0, s.layers.findIndex((l) => l.id === "route")).map((l) => [l.id, l.paint["background-color"] ?? l.paint["fill-color"] ?? l.paint["line-color"]]);
  assert.ok(under.length > 10);
  for (const [id, color] of under) assert.ok(contrast(c.route, color) >= 3, `the run on ${id}: ${contrast(c.route, color)}`);
  for (const l of s.layers.filter((l) => l.type === "symbol")) {
    for (const ground of [c.land, c.water, c.halo, c.road]) assert.ok(contrast(l.paint["text-color"], ground) >= 4.5, `${l.id} on ${ground}`);
  }
  for (const l of s.layers.filter((l) => l["source-layer"]?.startsWith("contour"))) assert.deepEqual(l.filter, ["==", ["to-number", ["get", "major"]], 1], l.id);
});

test("text, trails and their edges stand out in every look", () => {
  for (const [name, c] of Object.entries(THEMES)) {
    for (const t of ["text", "dim", "pathText", "track", "contourText", "waterText"]) {
      const [a, b] = [y(c[t]), y(c.halo)];
      assert.ok((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 4.5, `${name} ${t}`);
    }
    // The hills darken and lighten the ground, so a trail also has an edge: it
    // stands out from the trail everywhere, and from the ground where the trail does not.
    for (const ground of ["land", "wood", "grass", "park"].filter((g) => c[g])) {
      for (const [l, least] of [["path", 3], ["track", 3], ["line", 2.4], ["contour", 2.4]]) {
        assert.ok(contrast(c[l], c[ground]) >= least, `${name} ${l} on ${ground}: ${contrast(c[l], c[ground])}`);
      }
    }
    for (const l of ["path", "track"]) assert.ok(contrast(c[l], c.halo) >= 6, `${name} ${l} on its edge`);
  }
});

test("ski.py: only what can be skied, OpenStreetMap's own grade, and a name in Latin letters where there is one", () => {
  const rows = {
    lift: [["Old", { "abandoned": "yes" }], ["Off", { "disused:aerialway": "chair_lift" }], ["Soon", { "construction": "yes" }], ["Shut", { "status": "closed" }],
      ["Open", { "disused": "no", "abandoned:highway": "track" }], ["第１ペア", {}, { ja: "第１ペア", en: "No1 Pair Lift" }], ["キング", {}], [null, {}]],
    piste: [["Pié", { "piste:type": "downhill", "piste:difficulty": "novice", "piste:ref": "7a" }], ["Main Road", { "piste:type": "downhill;nordic", highway: "track", ref: "FS 4", "piste:difficulty": "double" }],
      ["Dream", { "piste:type": "downhill", "proposed:piste:type": "downhill" }], ["Loop", { "piste:type": "nordic" }], ["Bowl", { "piste:type": "downhill", area: "yes" }]],
  };
  const script = `import json, sys
sys.path.insert(0, sys.argv[1])
import ski
for kind, rows in json.loads(sys.argv[2]).items():
    for name, tags, *names in rows:
        out = getattr(ski, kind)({"class": "chair_lift", "names": {"primary": name, "common": list(names[0].items()) if names else None}, "source_tags": list(tags.items())})
        if out: print("|".join(str(v if v is not None else "") for v in out.values()))`;
  const got = execFileSync("python3", ["-B", "-c", script, fileURLToPath(new URL(".", import.meta.url)), JSON.stringify(rows)], { encoding: "utf8" });
  assert.deepEqual(got.trim().split("\n"), ["lifts|Open||chair_lift", "lifts|No1 Pair Lift|第１ペア|chair_lift", "lifts|キング||chair_lift", "lifts|||chair_lift",
    "pistes|Pié||7a|novice|", "pistes|||||"]);
});

test("facts: a trail takes the tags of the way under it, and is unknown where there is none", () => {
  const way = (kind, line, facts = {}) => ({ kind, line, facts: { surface: null, sac_scale: null, trail_visibility: null, ...facts } });
  const ways = [way("trail", [[0, 0], [100, 0]], { surface: "dirt", sac_scale: "hiking" }), way("trail", [[100, 0], [200, 0]]),
    way("track", [[0, 1], [200, 1]], { surface: "gravel" }), way("trail", [[50, -50], [50, 50]], { surface: "rock" })];
  const trail = { line: [[0, 0.4], [200, 0.4]], properties: { name: "A", kind: "trail", closed: 0 } };
  const told = tell([trail], { ways, fords: [{ at: [30, 1], kind: "yes" }, { at: [30, 40], kind: "yes" }] });
  // The fire road beside it and the trail across it lie as near, and lend it nothing.
  assert.deepEqual(told.trails, [
    { properties: { name: "A", kind: "trail", closed: 0, surface: "dirt", sac_scale: "hiking" }, lines: [[[0, 0.4], [100, 0.4]]] },
    { properties: { name: "A", kind: "trail", closed: 0 }, lines: [[[100, 0.4], [200, 0.4]]] }]);
  assert.deepEqual([told.about, told.fords.length], [{ matched: 1, share: { surface: 0.5, sac_scale: 0.5, trail_visibility: 0 }, fords: 1 }, 1]);
  assert.equal(under(ways)([20, 5], [1, 0]), null);
  assert.throws(() => tell([{ ...trail, line: [[0, 900], [200, 900]] }], { ways, fords: [] }), /fit only 0%/);
  // Cutting moves no corner and adds one only where the answer changes.
  const bent = [[0, 0], [12, 0], [12, 9]];
  assert.deepEqual(cut(bent, () => 1), [{ is: 1, line: bent }]);
  assert.deepEqual(cut(bent, ([x]) => x < 8).map((r) => r.line), [[[0, 0], [8, 0]], [[8, 0], [12, 0], [12, 9]]]);
});

test("facts: a source that refuses, or sends its web page for the file, stops the build", async () => {
  const dir = mkdtempSync(join(tmpdir(), "map-facts-test-")), real = globalThis.fetch;
  const box = [-1, 2, 3, 4], file = join(dir, "f"), id = "00000000-0000-4000-8000-000000000000";
  try {
    let asked;
    const serve = (answers) => { globalThis.fetch = async (url, init) => { asked ??= init?.body; return new Response(...answers[new URL(url).pathname]); }; };
    serve({ "/api/": ["no", { status: 503 }] });
    await assert.rejects(ask("latest", box, file), /answered 503/);
    assert.deepEqual(JSON.parse(asked), { Name: "none", RegionType: "bbox", RegionData: [2, -1, 4, 3] });
    serve({ "/api/": ["Limit exceeded"] });
    await assert.rejects(ask("latest", box, file), /did not take/);
    const done = { "/api/": [id], [`/api/${id}`]: [JSON.stringify({ Complete: true, SizeBytes: 4, Timestamp: "2026-01-01T00:00:00Z" })] };
    serve({ ...done, [`/files/${id}.osm.pbf`]: ["<!doctype html>"] });
    await assert.rejects((await ask("latest", box, file))(), /did not arrive whole/);
    serve({ ...done, [`/files/${id}.osm.pbf`]: ["data"] });
    assert.equal(await (await ask("latest", box, file))(), "2026-01-01T00:00:00Z");
    assert.equal(readFileSync(file, "utf8"), "data");
  } finally {
    globalThis.fetch = real;
    rmSync(dir, { recursive: true, force: true });
  }
});

test("ground: source squares, the nearest colour and the nearest plants", () => {
  assert.deepEqual(squares([-123.15, 36.9, -121.2, 38.45], 3), ["N36W126", "N36W123"]);
  assert.deepEqual(squares([-0.5, -0.5, 0.5, 0.5], 1), ["S01W001", "S01E000", "N00W001", "N00E000"]);
  assert.deepEqual([0, 0.27, 1, 2].map(srgb), [1, 142, 255, 255]);
  // Two colours at the ends of a strip of 64: each spreads, neither changes, and the middle is out of reach.
  const strip = new Float32Array(64 * 4);
  strip.set([0.5, 0.3, 0.1, 1]);
  strip.set([0.4, 0.4, 0.4, 2], 63 * 4);
  spread(strip, 64, 1, 3);
  const red = (i) => (strip[i * 4 + 3] ? strip[i * 4] / strip[i * 4 + 3] : null);
  assert.deepEqual([red(0), red(63), red(32)].map((v) => v && Number(v.toFixed(3))), [0.5, 0.2, null]);
  assert.ok(Math.abs(red(5) - 0.5) < 1e-6 && Math.abs(red(58) - 0.2) < 1e-6);
  const ids = new Uint16Array(12 * 3);
  ids[12] = 7; ids[23] = 9;
  grow(ids, 12, 3, 4);
  assert.deepEqual([...ids.slice(12, 24)], [7, 7, 7, 7, 7, 0, 0, 9, 9, 9, 9, 9]);
});

/** The three public sources, as small files with the names and the metadata of the real ones. Bare west of `cx`, wood east
 *  of it, with ice on its south; a patch of the bare ground was under snow when the picture was taken. */
function madeUpGround(dir, [cx, cy]) {
  const at = join(dir, "ground"), N = 900, step = 0.0002;
  for (const d of ["map", "rgbnir/2021/N37", "swir/2021/N37", "eco"]) mkdirSync(join(at, d), { recursive: true });
  const write = (file, type, size, bands, value) => {
    const px = type === 12 ? new Uint16Array(size * size * bands) : new Uint8Array(size * size * bands);
    for (let b = 0; b < bands; b++) for (let j = 0; j < size; j++) for (let i = 0; i < size; i++) px[(b * size + j) * size + i] = value(b, (i / size) * 2 - 1, 1 - (j / size) * 2);
    writeFileSync(join(dir, "g.raw"), px);
    writeFileSync(join(dir, "g.hdr"), `ENVI\nsamples = ${size}\nlines = ${size}\nbands = ${bands}\nheader offset = 0\nfile type = ENVI Standard\ndata type = ${type}\ninterleave = bsq\nbyte order = 0\n`);
    const half = (N * step) / 2;
    sh("gdal_translate", "-q", "-of", "COG", "-co", "OVERVIEW_RESAMPLING=NEAREST", "-co", "BLOCKSIZE=128", "-a_srs", "EPSG:4326", "-a_ullr", ...[cx - half, cy + half, cx + half, cy - half].map(String),
      "-mo", "product_version=V2.0.0", "-mo", "time_start=2021-01-01T00:00:00Z", "-mo", "time_end=2021-12-31T23:59:59Z", join(dir, "g.raw"), join(at, file));
  };
  const snowy = (x, y) => x > -0.3 && x < -0.2 && y > 0.1 && y < 0.2;
  // North-east of N36W123, and the picture in squares of one degree.
  write("map/ESA_WorldCover_10m_2021_v200_N36W123_Map.tif", 1, N, 1, (_, x, y) => (x < 0 ? 60 : y < -0.2 ? 70 : 10));
  write("rgbnir/2021/N37/ESA_WorldCover_10m_2021_v200_N37W122_S2RGBNIR.tif", 12, N, 4, (b, x, y) => (snowy(x, y) ? 9000 : x < 0 ? [2700, 1700, 1200, 3000][b] : 300));
  write("swir/2021/N37/ESA_WorldCover_10m_2021_v200_N37W122_SWIR.tif", 1, N / 2, 1, (_, x, y) => (snowy(x, y) ? 20 : 90));
  // The second region stops short of the east edge, as the real outlines do at a shore.
  const square = (west, east, properties) => ({ type: "Feature", properties, geometry: { type: "Polygon", coordinates: [[[west, cy - 1], [east, cy - 1], [east, cy + 1], [west, cy + 1], [west, cy - 1]]] } });
  writeFileSync(join(dir, "eco.geojson"), JSON.stringify({ type: "FeatureCollection", features: [
    square(cx, cx + 0.05, { ECO_ID: 359, ECO_NAME: "Made Up Forest", BIOME_NUM: 5, BIOME_NAME: "Temperate Conifer Forests", REALM: "Nearctic" }),
    square(cx - 1, cx, { ECO_ID: 81, ECO_NAME: "Made Up Desert", BIOME_NUM: 13, BIOME_NAME: "Deserts & Xeric Shrublands", REALM: "Nearctic" }),
    square(cx + 3, cx + 4, { ECO_ID: 5, ECO_NAME: "Far Away", BIOME_NUM: 1, BIOME_NAME: "x", REALM: "x" })] }));
  sh("ogr2ogr", "-q", "-f", "ESRI Shapefile", join(at, "eco"), join(dir, "eco.geojson"), "-nln", "Ecoregions2017");
  sh("python3", "-m", "zipfile", "-c", join(at, "Ecoregions2017.zip"), ...["shp", "shx", "dbf", "prj"].map((e) => join(at, "eco", `Ecoregions2017.${e}`)));
  return at;
}

test("a pack holds unbroken contours, credits and matching hashes", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "map-pack-test-"));
  try {
    // A 510 m cone centred on the corner where four tiles meet.
    const Z = TERRAIN_ZOOM, S = 256, X = 660, Y = 1580, n = 2 ** Z;
    const lon = (x) => (x / n) * 360 - 180;
    const lat = (y) => (Math.atan(Math.sinh(Math.PI * (1 - (2 * y) / n))) * 180) / Math.PI;
    const { DatabaseSync } = await import("node:sqlite");
    const db = new DatabaseSync(join(dir, "t.mbtiles"));
    db.exec("create table metadata (name text, value text); create table tiles (zoom_level int, tile_column int, tile_row int, tile_data blob); create unique index i on tiles (zoom_level, tile_column, tile_row)");
    const meta = db.prepare("insert into metadata values (?, ?)");
    for (const [k, v] of Object.entries({ name: "t", format: "webp", minzoom: String(Z), maxzoom: String(Z),
      bounds: [lon(X), lat(Y + 2), lon(X + 2), lat(Y)].join(",") })) meta.run(k, v);
    const put = db.prepare("insert into tiles values (?, ?, ?, ?)");
    for (const [dx, dy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) {
      const px = Buffer.alloc(S * S * 3);
      for (let j = 0; j < S; j++) for (let i = 0; i < S; i++) {
        const h = Math.max(0, 510 - 3 * Math.hypot(dx * S + i + 0.5 - S, dy * S + j + 0.5 - S)) + 32768;
        px.set([h >> 8, h & 255, Math.floor((h % 1) * 256)], (j * S + i) * 3);
      }
      const ppm = join(dir, "t.ppm"), webp = join(dir, "t.webp");
      writeFileSync(ppm, Buffer.concat([Buffer.from(`P6\n${S} ${S}\n255\n`), px]));
      sh("gdal_translate", "-q", "-of", "WEBP", "-co", "LOSSLESS=YES", ppm, webp);
      put.run(Z, X + dx, n - 1 - (Y + dy), readFileSync(webp));
    }
    db.close();
    sh(PMTILES, "convert", join(dir, "t.mbtiles"), join(dir, "t.pmtiles"));

    const [cx, cy] = [lon(X + 1), lat(Y + 1)];
    // One named trail over many tiles, a closed one, a nameless pavement, and three places.
    const way = (props, dy) => ({ type: "Feature", properties: { kind: "path", access: null, name: null, "name:en": null, ...props },
      geometry: { type: "LineString", coordinates: [[cx - 0.1, cy + dy], [cx + 0.1, cy + dy]] } });
    const spot = (kind, dx) => ({ type: "Feature", properties: { kind, name: kind === "trailhead" ? "Made Up Gate" : null, "name:en": null },
      geometry: { type: "Point", coordinates: [cx + dx, cy] } });
    const layers = {
      roads: [way({ kind_detail: "path", name: "Made Up Trail" }, 0.001), way({ kind_detail: "track", access: "private" }, 0.01), way({ kind_detail: "footway" }, 0.02)],
      pois: [spot("drinking_water", 0.01), spot("trailhead", 0.02), spot("hairdresser", 0.03)],
      // Rock over the cone's east side, ice over the south, and woods, which say nothing.
      landuse: [["bare_rock", cx, cy - 0.05, cx + 0.05, cy + 0.05], ["glacier", cx - 0.05, cy - 0.05, cx + 0.05, cy], ["wood", cx - 0.05, cy, cx, cy + 0.05]].map(([kind, w, s, e, n]) => (
        { type: "Feature", properties: { kind }, geometry: { type: "Polygon", coordinates: [[[w, s], [e, s], [e, n], [w, n], [w, s]]] } })),
    };
    for (const [name, features] of Object.entries(layers)) {
      writeFileSync(join(dir, "s.geojson"), JSON.stringify({ type: "FeatureCollection", features }));
      sh("ogr2ogr", "-q", ...(name === "roads" ? ["-f", "GPKG"] : ["-update"]), join(dir, "s.gpkg"), join(dir, "s.geojson"), "-nln", name);
    }
    sh("ogr2ogr", "-q", "-f", "PMTiles", join(dir, "s.pmtiles"), join(dir, "s.gpkg"), "-dsco", "MAXZOOM=12");
    // Two pistes, one past the box and one without a grade, and a lift, as ski.py writes them.
    const slope = (properties, dy, reach = 0.02) => ({ type: "Feature", properties, geometry: { type: "LineString", coordinates: [[cx - reach, cy + dy], [cx + reach, cy + dy]] } });
    writeFileSync(join(dir, "ski.json"), JSON.stringify({ type: "FeatureCollection", release: "2026-01-01.0", features: [
      slope({ layer: "pistes", name: "Made Up Bowl", name_local: "Erfundene Mulde", ref: "7", difficulty: "freeride", grooming: null }, 0.003, 0.2),
      slope({ layer: "pistes", name: null, difficulty: null, grooming: "classic" }, 0.006), slope({ layer: "lifts", name: "Made Up Chair", kind: "chair_lift" }, 0.009)] }));
    writeFileSync(join(dir, "bare.json"), JSON.stringify({ type: "FeatureCollection", release: "2026-01-01.0", features: [] }));
    writeFileSync(join(dir, "credits.json"), '[{"source":"made up"}]');

    // OpenStreetMap's own ways under them: the trail is dirt to the west and untagged to the east.
    let node = 0;
    const nodes = [], drawn = [];
    const osmWay = (points, tags) => {
      const ids = points.map(([x, y, ford]) => { nodes.push(`<node id="${++node}" version="1" lon="${x}" lat="${y}">${ford ? `<tag k="ford" v="${ford}"/>` : ""}</node>`); return node; });
      drawn.push(`<way id="${drawn.length + 1}" version="1">${ids.map((i) => `<nd ref="${i}"/>`).join("")}${Object.entries(tags).map(([k, v]) => `<tag k="${k}" v="${v}"/>`).join("")}</way>`);
    };
    osmWay([[cx - 0.1, cy + 0.001], [cx - 0.02, cy + 0.001, "stepping_stones"], [cx, cy + 0.001]], { highway: "path", name: "Made Up Trail", surface: "dirt", sac_scale: "mountain_hiking", trail_visibility: "so-so" });
    osmWay([[cx, cy + 0.001], [cx + 0.02, cy + 0.001, "no"], [cx + 0.1, cy + 0.001]], { highway: "path", name: "Made Up Trail" });
    osmWay([[cx - 0.1, cy + 0.01], [cx + 0.01, cy + 0.01, "a big one"], [cx + 0.1, cy + 0.01]], { highway: "track", surface: "dirt;gravel" });
    osmWay([[cx - 0.01, cy + 0.03, "yes"], [cx + 0.01, cy + 0.03]], { highway: "residential", surface: "asphalt" });
    writeFileSync(join(dir, "facts.osm"), `<?xml version="1.0"?><osm version="0.6">${nodes.join("")}${drawn.join("")}</osm>`);

    const out = join(dir, "pack");
    const args = { id: "test", region: { name: "Test", bbox: [cx - 0.06, cy - 0.05, cx + 0.06, cy + 0.05] },
      streets: join(dir, "s.pmtiles"), terrain: join(dir, "t.pmtiles"), credits: join(dir, "credits.json"), ski: join(dir, "ski.json"), out };
    const m = await build(args);

    assert.deepEqual(m.elevation_tiles, { read: 4, missing: 0 });
    for (const f of m.files) {
      assert.equal(createHash("sha256").update(readFileSync(join(out, f.file))).digest("hex"), f.sha256, f.file);
    }
    assert.ok(m.credits.includes("© OpenStreetMap contributors"));

    const read = (zoom) => JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(out, "contours.pmtiles"), "contour",
      "-oo", `ZOOM_LEVEL=${zoom}`, "-t_srs", "EPSG:4326")).features;
    const heights = (fs) => [...new Set(fs.map((f) => f.properties.ele))].sort((a, b) => a - b);
    assert.deepEqual(heights(read(10)), [100, 200, 300, 400, 500]);
    assert.deepEqual(heights(read(13)), Array.from({ length: 25 }, (_, i) => (i + 1) * 20));
    const close = JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(out, "contours.pmtiles"), "contour_close")).features;
    assert.deepEqual(heights(close), Array.from({ length: 26 }, (_, i) => i * 20 + 10).filter((h) => h < 510));
    assert.ok(read(13).every((f) => Boolean(f.properties.major) === (f.properties.ele % 100 === 0)));
    // The 300 m ring lies 70 pixels from the top, on every side of the seam.
    const ring = read(13).filter((f) => f.properties.ele === 300).flatMap((f) => f.geometry.coordinates.flat(f.geometry.type === "LineString" ? 0 : 1));
    const pixel = 360 / n / S;
    for (const [side, reach] of [["east", Math.max(...ring.map((p) => p[0])) - cx], ["west", cx - Math.min(...ring.map((p) => p[0]))]]) {
      assert.ok(Math.abs(reach / pixel - 70) < 1.5, `${side}: ${reach / pixel} pixels`);
    }

    // Ice wins over rock, and a line keeps its length: a quarter of the ring is earth, a quarter rock, half ice.
    const share = {};
    for (const f of read(13).filter((f) => f.properties.ele === 300)) {
      const ground = f.properties.ground ?? "earth";
      for (const l of f.geometry.type === "LineString" ? [f.geometry.coordinates] : f.geometry.coordinates) {
        for (let i = 1; i < l.length; i++) {
          const [x, y] = [(l[i][0] + l[i - 1][0]) / 2 - cx, (l[i][1] + l[i - 1][1]) / 2 - cy];
          if (Math.min(Math.abs(x), Math.abs(y)) > pixel) assert.equal(ground, y < 0 ? "ice" : x > 0 ? "rock" : "earth");
          share[ground] = (share[ground] ?? 0) + Math.hypot(l[i][0] - l[i - 1][0], (l[i][1] - l[i - 1][1]) / Math.cos((cy * Math.PI) / 180)) / (2 * Math.PI * 70 * pixel);
        }
      }
    }
    for (const [ground, of] of [["earth", 0.25], ["rock", 0.25], ["ice", 0.5]]) assert.ok(Math.abs(share[ground] - of) < 0.02, `${ground}: ${share[ground]}`);

    const trails = (layer, zoom) => JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(out, "trails.pmtiles"), layer, "-oo", `ZOOM_LEVEL=${zoom}`)).features;
    for (const zoom of [9, 12, 14]) {
      const seen = new Set(trails("trail", zoom).map((f) => `${f.properties.kind} ${f.properties.closed} ${f.properties.name ?? ""}`));
      assert.deepEqual([...seen].sort(), ["track 1 ", "trail 0 Made Up Trail"], `zoom ${zoom}`);
    }
    assert.deepEqual([...new Set(trails("trail_name", 13).map((f) => f.properties.name))], ["Made Up Trail"]);
    assert.deepEqual([...new Set(trails("place", 13).map((f) => f.properties.kind))].sort(), ["drinking_water", "trailhead"]);

    assert.deepEqual([m.sources.ski, m.credits.at(-1), m.files.map((f) => f.file).includes("ski.pmtiles")], ["2026-01-01.0", "Overture Maps Foundation", true]);
    assert.deepEqual([m.licence.url, m.licence.files], ["https://opendatacommons.org/licenses/odbl/1-0/", ["streets.pmtiles", "trails.pmtiles", "ski.pmtiles"]]);
    for (const zoom of [10, 14]) {
      const skied = (layer) => JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(out, "ski.pmtiles"), layer, "-oo", `ZOOM_LEVEL=${zoom}`, "-t_srs", "EPSG:4326")).features;
      const [pistes, lifts] = [skied("pistes"), skied("lifts")];
      assert.deepEqual([...new Set(pistes.map((f) => `${f.properties.name ?? ""}|${f.properties.name_local ?? ""}|${f.properties.ref ?? ""}|${f.properties.difficulty ?? ""}|${f.properties.grooming ?? ""}`))].sort(), ["Made Up Bowl|Erfundene Mulde|7|freeride|", "||||classic"], `zoom ${zoom}`);
      assert.deepEqual([...new Set(lifts.map((f) => `${f.properties.name}|${f.properties.kind}`))], ["Made Up Chair|chair_lift"]);
      const east = Math.max(...pistes.flatMap((f) => f.geometry.coordinates.flat(Infinity).filter((_, i) => i % 2 === 0)));
      assert.ok(east < cx + 0.061, "cut to the box");
    }
    assert.ok(!("trail_facts" in m || "trail_facts" in m.sources), "no facts asked for: none claimed");
    assert.ok(!/ground|WorldCover/i.test(JSON.stringify(m)), "no ground asked for: no file, no credit");
    const flat = await build({ ...args, out: join(dir, "flat"), ski: join(dir, "bare.json"), ground: madeUpGround(dir, [cx, cy]) });
    assert.ok(!/ski|Overture/.test(JSON.stringify(flat.files) + flat.credits + Object.keys(flat.sources)), "nowhere to ski: no file, no credit");

    // The same trails, close up with what is known of them; far out, and in every other layer, as they were.
    const told = await build({ ...args, out: join(dir, "told"), ski: "none", facts: join(dir, "facts.osm") });
    const both = (layer, zoom) => ["pack", "told"].map((d) => JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(dir, d, "trails.pmtiles"), layer, "-oo", `ZOOM_LEVEL=${zoom}`)).features);
    const east = (fs) => fs.flatMap((f) => f.geometry.coordinates.flat(Infinity).filter((_, i) => i % 2 === 0));
    for (const [layer, zoom] of [["trail_name", 13], ["place", 13], ["leg", 13]]) assert.deepEqual(...both(layer, zoom), layer);
    const [plain, far] = both("trail", 10);
    assert.deepEqual(far.map((f) => [f.geometry, f.properties.name, f.properties.surface ?? null]), plain.map((f) => [f.geometry, f.properties.name, null]));
    for (const zoom of [12, 14]) {
      const [whole, pieces] = both("trail", zoom);
      const say = (f) => [f.properties.kind, f.properties.surface, f.properties.sac_scale, f.properties.trail_visibility].map((v) => v ?? "?").join(" ");
      assert.deepEqual([...new Set(pieces.map(say))].sort(), ["track ? ? ?", "trail ? ? ?", "trail dirt mountain_hiking ?"], `zoom ${zoom}`);
      const dirt = pieces.filter((f) => f.properties.surface), rest = pieces.filter((f) => f.properties.kind === "trail" && !f.properties.surface);
      const seam = ((cx * Math.PI) / 180) * 6378137;
      assert.ok(Math.abs(Math.max(...east(dirt)) - seam) < 25 && Math.abs(Math.min(...east(rest)) - seam) < 25, "cut where the way ends");
      assert.deepEqual([Math.min(...east(pieces)), Math.max(...east(pieces))], [Math.min(...east(whole)), Math.max(...east(whole))]);
    }
    const fords = JSON.parse(sh("ogr2ogr", "-f", "GeoJSON", "/vsistdout/", join(dir, "told", "trails.pmtiles"), "ford")).features.map((f) => f.properties.kind ?? null);
    assert.deepEqual(fords.sort(), [null, "stepping_stones"], "on a trail, and never where the map says no");
    assert.deepEqual([told.trail_facts.matched, told.trail_facts.fords, told.sources.trail_facts, told.trail_facts.share.trail_visibility], [1, 2, join(dir, "facts.osm"), 0]);
    assert.deepEqual(told.licence.files, ["streets.pmtiles", "trails.pmtiles"]);

    // The ground: ESA's own numbers, meeting exactly where two tiles do.
    const g = flat.ground, land = join(dir, "flat", "ground.pmtiles");
    const tile = (z, x, y) => {
      writeFileSync(join(dir, "g.webp"), sh(PMTILES, "tile", land, String(z), String(x), String(y)));
      sh("gdal_translate", "-q", "-of", "ENVI", "-co", "INTERLEAVE=BIP", join(dir, "g.webp"), join(dir, "g.px"));
      const px = readFileSync(join(dir, "g.px")), side = Math.sqrt(px.length / 3);
      assert.equal(side, g.tile_size);
      return (c, r) => [...px.subarray((r * side + c) * 3, (r * side + c) * 3 + 3)];
    };
    const [desert, wood, ice] = [tile(g.cover_zoom, X, Y), tile(g.cover_zoom, X + 1, Y), tile(g.cover_zoom, X + 1, Y + 1)];
    for (const r of [200, 511]) assert.deepEqual([desert(511, r), wood(0, r)], [[60, 1, 0], [10, 2, 0]]);
    assert.deepEqual([ice(0, 0), ice(0, 500)], [[10, 2, 0], [70, 2, 0]]);
    assert.deepEqual(wood(500, 300), [10, 2, 0], "the plants reach a little past their outline");
    assert.deepEqual(g.ecoregions.map(({ index, id, name, biome, biome_name }) => [index, id, name, biome, biome_name]),
      [[1, 81, "Made Up Desert", 13, "Deserts & Xeric Shrublands"], [2, 359, "Made Up Forest", 5, "Temperate Conifer Forests"]]);
    // The seam lies at column 128 of its tint tile (tile 661 is the second of four). Snow in the picture colours nothing.
    const tint = tile(g.tint_zoom, X >> 2, Y >> 2), found = new Set();
    for (let r = 0; r < 256; r++) for (let c = 0; c < 120; c++) found.add(tint(c, r).join());
    const sand = [0.27, 0.17, 0.12].map(srgb);
    found.add(tint(150, 100).join());
    for (const v of found) assert.ok(v.split(",").every((n, k) => Math.abs(n - sand[k]) <= 3), `tint ${v}`);
    assert.deepEqual([tint(120, 100), tint(400, 100)], [sand, [0, 0, 0]], "spread into the wood, but not for ever");
    assert.deepEqual([g.cover_dates, g.licence.url, g.licence.files], [{ from: "2021-01-01", to: "2021-12-31" }, "https://creativecommons.org/licenses/by/4.0/", ["ground.pmtiles"]]);
    assert.ok(flat.files.some((f) => f.file === "ground.pmtiles") && flat.credits.some((c) => c.startsWith("© ESA WorldCover project 2021")) && flat.credits.includes("RESOLVE Ecoregions 2017"));
    assert.ok(!flat.licence.files.includes("ground.pmtiles"), "not under the streets' licence");
    assert.deepEqual(JSON.parse(sh(PMTILES, "show", "--metadata", land)).ground, JSON.parse(JSON.stringify(g)), "the file can be read without the manifest");
    await assert.rejects(build({ ...args, out: join(dir, "nowhere"), ground: dir }), /nothing for this region/);
    rmSync(join(dir, "ground", "swir"), { recursive: true });
    await assert.rejects(build({ ...args, out: join(dir, "blind"), ground: join(dir, "ground") }), /land at N37W122 but no swir picture/);

    await assert.rejects(build(args), /EEXIST/);
    const broken = join(dir, "broken");
    await assert.rejects(build({ ...args, out: broken, credits: join(dir, "none.json") }), /ENOENT/);
    assert.equal(existsSync(broken), false, "a failed build leaves no folder");
    assert.ok(existsSync(join(out, "manifest.json")), "the finished pack is untouched");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
