// The region pack builder, end to end on a made-up hill (no downloads).
//   node --test scripts/map-pack/build.test.mjs
// Needs what build.mjs needs; without those tools the end-to-end case skips.

import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { build, checkBbox, metres, tileRange } from "./build.mjs";

const PMTILES = process.env.PMTILES ?? "pmtiles";
const has = (cmd, args) => spawnSync(cmd, args).status === 0;
const skip = has(PMTILES, ["--help"]) && has("gdalinfo", ["--version"]) ? false : "needs pmtiles and the GDAL tools";

test("the shipped regions are valid boxes", () => {
  const regions = JSON.parse(readFileSync(new URL("regions.json", import.meta.url), "utf8"));
  for (const r of Object.values(regions)) checkBbox(r.bbox);
  assert.throws(() => checkBbox([-121, 36, -123, 38]));
});

test("tile numbers and elevation decoding match the published schemes", () => {
  // Mount Diablo, 37.8816 N 121.9142 W.
  assert.deepEqual(tileRange([-121.9142, 37.8816, -121.9142, 37.8816], 11), { x0: 330, x1: 330, y0: 790, y1: 790 });
  assert.equal(metres(128, 0, 0), 0);
  assert.equal(metres(132, 151, 128), 1175.5);
});

test("a pack holds unbroken contours, credits and matching hashes", { skip }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "map-pack-test-"));
  try {
    const sh = (cmd, ...args) => execFileSync(cmd, args, { maxBuffer: 1 << 26, stdio: ["ignore", "pipe", "pipe"] });
    // A 510 m cone centred on the corner where four zoom 11 tiles meet.
    const Z = 11, S = 256, X = 330, Y = 790, n = 2 ** Z;
    const lon = (x) => (x / n) * 360 - 180;
    const lat = (y) => (Math.atan(Math.sinh(Math.PI * (1 - (2 * y) / n))) * 180) / Math.PI;
    const { DatabaseSync } = await import("node:sqlite");
    const db = new DatabaseSync(join(dir, "t.mbtiles"));
    db.exec("create table metadata (name text, value text); create table tiles (zoom_level int, tile_column int, tile_row int, tile_data blob); create unique index i on tiles (zoom_level, tile_column, tile_row)");
    const meta = db.prepare("insert into metadata values (?, ?)");
    for (const [k, v] of Object.entries({ name: "t", format: "webp", minzoom: "11", maxzoom: "11",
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
    writeFileSync(join(dir, "s.geojson"), JSON.stringify({ type: "FeatureCollection", features: [
      { type: "Feature", properties: { kind: "path" }, geometry: { type: "LineString", coordinates: [[cx - 0.1, cy], [cx + 0.1, cy]] } }] }));
    sh("ogr2ogr", "-q", "-f", "PMTiles", join(dir, "s.pmtiles"), join(dir, "s.geojson"), "-dsco", "MAXZOOM=12", "-nln", "roads");
    writeFileSync(join(dir, "credits.json"), '[{"source":"made up"}]');

    const out = join(dir, "pack");
    const args = { id: "test", region: { name: "Test", bbox: [cx - 0.12, cy - 0.1, cx + 0.12, cy + 0.1] },
      streets: join(dir, "s.pmtiles"), terrain: join(dir, "t.pmtiles"), credits: join(dir, "credits.json"), out };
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
    assert.ok(read(13).every((f) => Boolean(f.properties.major) === (f.properties.ele % 100 === 0)));
    // The 300 m ring lies 70 pixels from the top, on every side of the seam.
    const ring = read(13).filter((f) => f.properties.ele === 300).flatMap((f) => f.geometry.coordinates.flat(f.geometry.type === "LineString" ? 0 : 1));
    const pixel = 360 / n / S;
    for (const [side, reach] of [["east", Math.max(...ring.map((p) => p[0])) - cx], ["west", cx - Math.min(...ring.map((p) => p[0]))]]) {
      assert.ok(Math.abs(reach / pixel - 70) < 1.5, `${side}: ${reach / pixel} pixels`);
    }

    await assert.rejects(build(args), /EEXIST/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
