// Builds one offline topo map region (docs/decisions.md, 2026-12-25).
//
//   node scripts/map-pack/build.mjs --region bay-area --streets 20261225 --out <new folder>
//
// Writes streets.pmtiles (OpenStreetMap, cut from a Protomaps daily build),
// terrain.pmtiles (elevation, cut from Mapterhorn, for hill shading),
// contours.pmtiles (computed here from that elevation), trails.pmtiles (the
// streets' own trails and trail places, for every zoom, and what is known of them), ski.pmtiles (ski lifts
// and downhill pistes, only where there are any), ground.pmtiles (what covers
// the ground, and its colour; ground.mjs), terrain-credits.json
// (Mapterhorn's own list) and manifest.json (sizes, hashes, credits).
// --streets, --terrain, --terrain-fine and --terrain-credits also take a local
// file. Fine elevation exists for some countries only; `--terrain-fine none`
// builds without it. --ski takes an Overture Maps release (the newest without
// one), a GeoJSON as ski.py writes it, or `none`. --ground takes `none` or a
// folder in place of the year. --facts, what OpenStreetMap says about each trail
// (facts.mjs), takes an .osm.pbf in place of `latest`, or `none`.
//
// Needs `pmtiles` (go install github.com/protomaps/go-pmtiles@latest; or set
// PMTILES to its path), the GDAL command-line tools with WEBP and PMTiles, and
// for the ski lifts a Python with pyarrow (PYTHON).

import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { copyFile, mkdir, mkdtemp, open, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs, promisify } from "node:util";
import { fileURLToPath } from "node:url";
import { ask, FACTS, read, tell } from "./facts.mjs";
import { ground, YEAR } from "./ground.mjs";

const run = promisify(execFile);
const PMTILES = process.env.PMTILES ?? "pmtiles", PYTHON = process.env.PYTHON ?? "python3";
const BIG = { maxBuffer: 64 * 1024 * 1024, encoding: "buffer" };

/** The closest streets hold the trails; the pack itself carries one zoom less, which is 140 MB smaller here. */
const TRAILS_ZOOM = 15, STREETS_ZOOM = 14;
/** About 15 m a pixel in the Bay Area. */
export const TERRAIN_ZOOM = 12;
/** Half that, where the source has it. */
const FINE_ZOOM = 13;
/** Mapterhorn cuts its fine elevation into the tiles of this zoom. */
const FINE_FILE_ZOOM = 6;
/** Every other line is drawn only close up. */
export const CONTOUR_STEP_M = 10;
/** Of Web Mercator, so a little less on the ground. */
const CONTOUR_SLACK_M = 3;
export const INDEX_STEP_M = 100;
const NODATA = -32768;
/** Half the width of the Web Mercator square, in metres. */
const MERCATOR = 20037508.342789244;

export function tileRange([west, south, east, north], z) {
  const n = 2 ** z;
  const x = (lon) => Math.min(n - 1, Math.max(0, Math.floor(((lon + 180) / 360) * n)));
  const y = (lat) => {
    const r = (lat * Math.PI) / 180;
    return Math.min(n - 1, Math.max(0, Math.floor(((1 - Math.asinh(Math.tan(r)) / Math.PI) / 2) * n)));
  };
  return { x0: x(west), x1: x(east), y0: y(north), y1: y(south) };
}

/** The box out to the edges of its tiles, which is what a pack really holds. */
export function wholeTiles(bbox, z) {
  const { x0, x1, y0, y1 } = tileRange(bbox, z), n = 2 ** z;
  const lon = (x) => (x / n) * 360 - 180, lat = (y) => (Math.atan(Math.sinh(Math.PI * (1 - (2 * y) / n))) * 180) / Math.PI;
  return [lon(x0), lat(y1 + 1), lon(x1 + 1), lat(y0)];
}

export function checkBbox(b) {
  const ok = Array.isArray(b) && b.length === 4 && b.every(Number.isFinite) &&
    b[0] >= -180 && b[2] <= 180 && b[1] >= -85 && b[3] <= 85 && b[0] < b[2] && b[1] < b[3];
  if (!ok) throw new Error("a region needs [west, south, east, north] in degrees");
  return b;
}

/** Terrarium encoding: red * 256 + green + blue / 256 - 32768, in metres. */
export const metres = (r, g, b) => r * 256 + g + b / 256 - 32768;

const source = (value, url) => (/^(https:|\/|\.)/.test(value) ? value : url(value));

/** Elevation for the region as one GeoTIFF, so contours cross tile edges unbroken. */
async function elevation(terrain, zoom, bbox, work) {
  const { x0, x1, y0, y1 } = tileRange(bbox, zoom);
  const cols = x1 - x0 + 1, rows = y1 - y0 + 1;
  let size = 0, grid, found = 0;
  const jobs = [];
  for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) jobs.push([x, y]);
  const one = async ([x, y]) => {
    // A tile the source does not have comes back empty: it stays unknown, never sea level.
    const { stdout } = await run(PMTILES, ["tile", terrain, String(zoom), String(x), String(y)], BIG);
    if (stdout.length === 0) return;
    const webp = join(work, `${x}-${y}.webp`), raw = join(work, `${x}-${y}.raw`);
    await writeFile(webp, stdout);
    await run("gdal_translate", ["-q", "-of", "ENVI", "-co", "INTERLEAVE=BIP", "-b", "1", "-b", "2", "-b", "3", webp, raw]);
    const px = await readFile(raw);
    const side = Math.sqrt(px.length / 3);
    if (!Number.isInteger(side) || (size && side !== size)) throw new Error(`terrain tile ${x},${y} is not the size of the others`);
    if (!grid) { size = side; grid = new Float32Array(cols * rows * size * size).fill(NODATA); }
    for (let j = 0; j < size; j++) {
      const start = ((y - y0) * size + j) * cols * size + (x - x0) * size;
      for (let i = 0; i < size; i++) {
        const p = (j * size + i) * 3;
        grid[start + i] = metres(px[p], px[p + 1], px[p + 2]);
      }
    }
    found++;
    await Promise.all([rm(webp), rm(raw)]);
  };
  // The first tile alone sets the grid's size; then four at a time.
  while (jobs.length && !grid) await one(jobs.shift());
  await Promise.all(Array.from({ length: 4 }, async () => { while (jobs.length) await one(jobs.shift()); }));
  if (!found) throw new Error("the elevation source has nothing for this region");

  const raw = join(work, "dem"), tif = join(work, "dem.tif");
  const f = await open(raw, "w");
  const bytes = Buffer.from(grid.buffer);
  for (let at = 0; at < bytes.length; at += 1 << 28) await f.writeFile(bytes.subarray(at, at + (1 << 28)));
  await f.close();
  await writeFile(`${raw}.hdr`, `ENVI\nsamples = ${cols * size}\nlines = ${rows * size}\nbands = 1\nheader offset = 0\n` +
    `file type = ENVI Standard\ndata type = 4\ninterleave = bsq\nbyte order = 0\n`);
  const tile = (2 * MERCATOR) / 2 ** zoom;
  await run("gdal_translate", ["-q", "-a_srs", "EPSG:3857", "-a_nodata", String(NODATA), "-a_ullr",
    ...[x0 * tile - MERCATOR, MERCATOR - y0 * tile, (x1 + 1) * tile - MERCATOR, MERCATOR - (y1 + 1) * tile].map(String), raw, tif]);
  await rm(raw);
  return { tif, tiles: found, missing: cols * rows - found };
}

/**
 * Cuts the height lines where OpenStreetMap has bare rock or lasting ice, and
 * says which in `ground`, for the map to draw them as the Swiss maps do. A line
 * without it lies on earth, or where nobody has drawn the ground.
 */
async function onGround(lines, streets, out) {
  // Opened at its closest zoom, each tile clipped to itself so nothing comes twice.
  await run("ogr2ogr", ["-q", "-update", lines, streets, "landuse", "-nln", "cover", "-nlt", "PROMOTE_TO_MULTI", "-where", "kind in ('bare_rock', 'glacier')"]);
  // In the file's own SQL, which knows its spatial indexes. Ice wins where both are drawn.
  const met = `met as (select l.fid as id, l.ele, l.geom as line, st_union(st_makevalid(c.geom)) as hard,
      st_union(case when c.kind = 'glacier' then st_makevalid(c.geom) end) as ice
    from contour l join rtree_contour_geom a on a.id = l.fid
      join rtree_cover_geom b on a.minx <= b.maxx and a.maxx >= b.minx and a.miny <= b.maxy and a.maxy >= b.miny
      join cover c on c.fid = b.id group by l.fid)`;
  const piece = (ground, shape, where) => `select ele, ${ground} as ground, st_collectionextract(${shape}, 2) as geom from met where ${where}`;
  await run("ogr2ogr", ["-q", "-f", "GPKG", out, lines, "-nln", "contour", "-nlt", "PROMOTE_TO_MULTI", "-a_srs", "EPSG:3857", "-sql", `with ${met}
    select * from (select ele, null as ground, geom from contour where fid not in (select id from met)
      union all ${piece("null", "st_difference(line, hard)", "1")}
      union all ${piece("'rock'", "st_intersection(line, hard)", "ice is null")}
      union all ${piece("'rock'", "st_difference(st_intersection(line, hard), ice)", "ice is not null")}
      union all ${piece("'ice'", "st_intersection(line, ice)", "ice is not null")})
    where geom is not null and not st_isempty(geom)`]);
}

async function contours(tif, bbox, streets, out, work) {
  const lines = join(work, "contours.gpkg");
  const every = join(work, "every.gpkg");
  await run("gdal_contour", ["-q", "-a", "ele", "-i", String(CONTOUR_STEP_M), "-nln", "contour", "-f", "GPKG", tif, every]);
  // A corner every few metres, that nobody can see, is half the file.
  await run("ogr2ogr", ["-q", "-simplify", String(CONTOUR_SLACK_M), "-f", "GPKG", lines, every, "contour"]);
  const placed = join(work, "placed.gpkg");
  await onGround(lines, streets, placed);
  // Zoomed out only the hundreds are drawn. Sea level is the coast, which the streets already draw.
  const conf = {
    far: { target_name: "contour", minzoom: 9, maxzoom: 11 },
    near: { target_name: "contour", minzoom: 12, maxzoom: 14 },
    close: { target_name: "contour_close", minzoom: 14, maxzoom: 14 },
  };
  const layer = join(work, "layers.gpkg");
  const pick = (name, where, extra) => run("ogr2ogr", ["-q", ...extra, "-f", "GPKG", layer, placed, "-nln", name, "-nlt", "MULTILINESTRING",
    "-t_srs", "EPSG:4326", "-clipdst", ...bbox.map(String), "-dialect", "SQLite",
    "-sql", `select geom, cast(ele as integer) as ele, cast(ele as integer) % ${INDEX_STEP_M} = 0 as major, ground from contour where ele > 0${where}`]);
  await pick("far", ` and cast(ele as integer) % ${INDEX_STEP_M} = 0`, []);
  await pick("near", ` and cast(ele as integer) % ${2 * CONTOUR_STEP_M} = 0`, ["-update"]);
  await pick("close", ` and cast(ele as integer) % ${2 * CONTOUR_STEP_M} <> 0`, ["-update"]);
  await run("ogr2ogr", ["-q", "-f", "PMTiles", out, layer, "-dsco", "MINZOOM=9", "-dsco", "MAXZOOM=14",
    "-dsco", `CONF=${JSON.stringify(conf)}`, "-dsco", "NAME=contours"]);
}

/** What a runner looks for on a trail map: the rest of the map's places are shops and trees. */
export const PLACES = ["drinking_water", "spring", "toilets", "trailhead", "ranger_station", "viewpoint", "camp_site", "parking"];

/** A trail winds too much to bend a name along, so its name gets a calmer line: each point the mean of about 200 m. */
export function calm(line, step = 25, reach = 4) {
  const even = [line[0]];
  let left = step;
  for (let i = 1; i < line.length; i++) {
    let [x, y] = line[i - 1];
    const [bx, by] = line[i];
    for (let d = Math.hypot(bx - x, by - y); d >= left; d = Math.hypot(bx - x, by - y)) {
      x += ((bx - x) * left) / d; y += ((by - y) * left) / d;
      even.push([x, y]);
      left = step;
    }
    left -= Math.hypot(bx - x, by - y);
  }
  const mean = (at, k) => at.reduce((sum, p) => sum + p[k], 0) / at.length;
  const once = (pts) => pts.map((_, i) => {
    const w = Math.min(reach, i, pts.length - 1 - i), near = pts.slice(i - w, i + w + 1);
    return [mean(near, 0), mean(near, 1)];
  });
  return once(once(even));
}

/**
 * Where trails meet, and how far it is along each from one meeting to the next.
 * Lines come cut at tile edges, so two loose ends within 3 m are one place.
 * Lengths are ground metres: web Mercator's own are longer away from the equator.
 */
export function network(lines, shortest = 400) {
  const nodes = new Map(), key = (x, y) => `${Math.round(x)},${Math.round(y)}`;
  const node = ([x, y]) => {
    const k = key(x, y);
    if (!nodes.has(k)) nodes.set(k, { at: [x, y], next: new Set() });
    return k;
  };
  const join = (a, b) => { if (a !== b) { nodes.get(a).next.add(b); nodes.get(b).next.add(a); } };
  for (const line of lines) for (let i = 1; i < line.length; i++) join(node(line[i - 1]), node(line[i]));
  for (const [k, n] of nodes) {
    if (n.next.size !== 1) continue;
    const [x, y] = n.at.map(Math.round);
    near: for (let dx = -3; dx <= 3; dx++) for (let dy = -3; dy <= 3; dy++) {
      const other = `${x + dx},${y + dy}`;
      if (other !== k && nodes.has(other) && !n.next.has(other)) { join(k, other); break near; }
    }
  }
  const junctions = [...nodes.values()].filter((n) => n.next.size > 2).map((n) => n.at);
  const legs = [], done = new Set();
  for (const [start, n] of nodes) {
    if (n.next.size === 2) continue;
    for (const first of n.next) {
      if (done.has(`${start}|${first}`)) continue;
      const path = [n.at];
      let before = start, here = first, length = 0;
      for (;;) {
        const h = nodes.get(here), last = path.at(-1);
        length += Math.hypot(h.at[0] - last[0], h.at[1] - last[1]) / Math.cosh(h.at[1] / 6378137);
        path.push(h.at);
        if (h.next.size !== 2) break;
        const [a, b] = h.next;
        [before, here] = [here, a === before ? b : a];
      }
      done.add(`${here}|${before}`);
      if (length >= shortest) legs.push({ line: path, length });
    }
  }
  return { junctions, legs };
}

/**
 * The street tiles hold narrow trails only from zoom 13, their names from 14,
 * and water and toilets at 15 alone. This takes them from the closest zoom and
 * joins each named trail again, so its name has a line to sit on. With `osm`, a
 * trail also says close up what OpenStreetMap does about it, and fords have a
 * layer; what comes back is how much of the trails says so.
 */
async function trails(streets, out, work, osm) {
  const raw = join(work, "raw.gpkg"), layer = join(work, "trails.gpkg");
  const quoted = (list) => list.map((k) => `'${k}'`).join(",");
  // Opened at its closest zoom, each tile clipped to itself so nothing comes twice.
  await run("ogr2ogr", ["-q", "-f", "GPKG", raw, streets, "roads", "-nln", "roads", "-where", "kind = 'path'"]);
  await run("ogr2ogr", ["-q", "-update", raw, streets, "pois", "-nln", "pois", "-where", `kind in (${quoted(PLACES)})`]);
  // The file lists a layer's fields as its furthest zoom has them, and a reader may go by that list.
  const facts = osm ? Object.keys(FACTS).map((k) => `, cast(null as text) as ${k}`).join("") : "";
  const pick = `select nullif(coalesce("name:en", name), '') as name,
      case when kind_detail in ('path', 'bridleway') then 'trail' when kind_detail = 'track' then 'track' else 'foot' end as kind,
      case when access in ('no', 'private', 'customers') then 1 else 0 end as closed, SnapToGrid(geom, 1.0) as geom
    from roads where kind_detail in ('path', 'bridleway', 'track')
      or (name is not null and kind_detail in ('footway', 'steps', 'cycleway', 'pedestrian'))`;
  await run("ogr2ogr", ["-q", "-f", "GPKG", layer, raw, "-nln", "trail", "-nlt", "PROMOTE_TO_MULTI", "-dialect", "SQLite", "-sql",
    `select name, kind, closed${facts}, coalesce(ST_LineMerge(ST_Union(geom)), ST_Union(geom)) as geom from (${pick}) where name is not null group by name, kind, closed
     union all select name, kind, closed${facts}, geom from (${pick}) where name is null`]);
  await run("ogr2ogr", ["-q", "-update", layer, raw, "-nln", "place", "-dialect", "SQLite", "-sql",
    `select nullif(coalesce("name:en", name), '') as name, kind, geom from pois`]);
  // Snapped to a metre, the shortest stub is no line at all.
  const lines = async (where) => {
    const { stdout } = await run("ogr2ogr", ["-f", "GeoJSON", "/vsistdout/", layer, "trail", "-where", where], { maxBuffer: 2 ** 30 });
    return JSON.parse(stdout).features.filter((f) => f.geometry).flatMap(({ properties, geometry: g }) =>
      (g.type === "LineString" ? [g.coordinates] : g.coordinates).map((line) => ({ line, properties })));
  };
  const add = async (name, features) => {
    const at = join(work, `${name}.geojson`);
    await writeFile(at, JSON.stringify({ type: "FeatureCollection", crs: { type: "name", properties: { name: "urn:ogc:def:crs:EPSG::3857" } },
      features: features.map(([type, coordinates, properties]) => ({ type: "Feature", properties, geometry: { type, coordinates } })) }));
    await run("ogr2ogr", ["-q", "-update", layer, at, "-nln", name]);
  };
  await add("trail_name", (await lines("name is not null and closed = 0")).map(({ line, properties: { name, kind } }) => ["LineString", calm(line), { name, kind }])
    .filter(([, line]) => line.length > 8));
  const { junctions, legs } = network((await lines("closed = 0 and kind <> 'foot'")).map(({ line }) => line));
  await add("junction", junctions.map((p) => ["Point", p, {}]));
  await add("leg", legs.map(({ line, length }) => ["LineString", calm(line), { km: (length / 1000).toFixed(1) }]));
  let told = null;
  if (osm) {
    told = tell(await lines("1"), await read(osm, work));
    await add("trail_near", told.trails.map(({ lines, properties }) => ["MultiLineString", lines, properties]));
    if (told.fords.length) await add("ford", told.fords.map(({ at, kind }) => ["Point", at, { kind }]));
  }
  const conf = { junction: { minzoom: 13, maxzoom: 14 }, leg: { minzoom: 13, maxzoom: 14 }, trail_name: { minzoom: 12, maxzoom: 14 }, place: { minzoom: 11, maxzoom: 14 },
    // Further out a trail is drawn whole, and nobody reads what it is made of.
    ...(told ? { trail: { minzoom: 9, maxzoom: 11 }, trail_near: { target_name: "trail", minzoom: 12, maxzoom: 14 }, ford: { minzoom: 12, maxzoom: 14 } } : { trail: { minzoom: 9, maxzoom: 14 } }) };
  await run("ogr2ogr", ["-q", "-f", "PMTiles", out, layer, "-dsco", "MINZOOM=9", "-dsco", "MAXZOOM=14", "-dsco", "MAX_SIZE=1500000",
    "-dsco", `CONF=${JSON.stringify(conf)}`, "-dsco", "NAME=trails"]);
  return told?.about;
}

/**
 * Ski lifts and downhill pistes. The streets' own build keeps cable cars and
 * drops the rest, so they come from Overture Maps' copy of OpenStreetMap
 * (ski.py). Null when the region has none, and then there is no file.
 */
async function ski(from, bbox, out, work) {
  if (from === "none") return null;
  const text = from.endsWith(".json") ? await readFile(from, "utf8")
    : (await run(PYTHON, [fileURLToPath(new URL("ski.py", import.meta.url)), ...bbox.map(String), ...(from === "latest" ? [] : [from])], { maxBuffer: 2 ** 30 })).stdout;
  const { release = null, features } = JSON.parse(text);
  if (!features.length) return null;
  const layer = join(work, "ski.gpkg");
  for (const [i, name] of ["lifts", "pistes"].entries()) {
    const at = join(work, `${name}.geojson`);
    // An empty layer still has its fields, so a style may name them.
    const fields = name === "lifts" ? ["name", "name_local", "kind"] : ["name", "name_local", "ref", "difficulty", "grooming"];
    await writeFile(at, JSON.stringify({ type: "FeatureCollection", features: features.filter((f) => f.properties.layer === name)
      .map((f) => ({ ...f, properties: Object.fromEntries(fields.map((k) => [k, f.properties[k] ?? null])) })) }));
    await run("ogr2ogr", ["-q", ...(i ? ["-update"] : []), "-f", "GPKG", layer, at, "-nln", name, "-nlt", "PROMOTE_TO_MULTI", "-clipdst", ...bbox.map(String)]);
  }
  const conf = Object.fromEntries(["lifts", "pistes"].map((name) => [name, { minzoom: 10, maxzoom: 14 }]));
  await run("ogr2ogr", ["-q", "-f", "PMTiles", out, layer, "-dsco", "MINZOOM=10", "-dsco", "MAXZOOM=14", "-dsco", `CONF=${JSON.stringify(conf)}`, "-dsco", "NAME=ski"]);
  return release ?? from;
}

async function describe(path, file) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return { file, bytes: (await stat(path)).size, sha256: hash.digest("hex") };
}

export async function build({ id, region, streets, terrain, fine = [], credits, ski: lifts = "none", ground: covered = "none", facts = "none", out }) {
  const bbox = checkBbox(region.bbox);
  await mkdir(out); // refuses a folder that exists, so an old pack is never half replaced
  const work = await mkdtemp(join(tmpdir(), "map-pack-"));
  try {
    const at = (f) => join(out, f);
    const cut = (from, to, zoom) => run(PMTILES, ["extract", from, to, `--bbox=${bbox.join(",")}`, `--maxzoom=${zoom}`, "--quiet"], BIG);
    // Asked first and collected last: it takes minutes to make, elsewhere.
    const osm = join(work, "region.osm.pbf"), arrived = facts === "none" ? null : await ask(facts, wholeTiles(bbox, TRAILS_ZOOM), osm);
    // First, so that a source which does not answer fails in minutes. Only its name, `none`, leaves it out.
    const land = covered === "none" ? null : await ground({ from: covered, bbox, tileRange, pmtiles: PMTILES, out: at("ground.pmtiles"), work });
    const closest = join(work, "streets.pmtiles"), coarse = join(work, "coarse.pmtiles");
    const pieces = fine.map((_, i) => join(work, `fine-${i}.pmtiles`));
    await Promise.all([cut(streets, closest, TRAILS_ZOOM), cut(terrain, coarse, TERRAIN_ZOOM), ...fine.map((f, i) => cut(f, pieces[i], FINE_ZOOM))]);
    await cut(closest, at("streets.pmtiles"), STREETS_ZOOM);
    if (fine.length) await run(PMTILES, ["merge", coarse, ...pieces, at("terrain.pmtiles"), "--quiet"], BIG);
    else await copyFile(coarse, at("terrain.pmtiles"));
    if (credits.startsWith("https:")) {
      const res = await fetch(credits);
      if (!res.ok) throw new Error(`the terrain credits answered ${res.status}`);
      await writeFile(at("terrain-credits.json"), Buffer.from(await res.arrayBuffer()));
    } else await copyFile(credits, at("terrain-credits.json"));
    JSON.parse(await readFile(at("terrain-credits.json"), "utf8"));
    const dem = await elevation(at("terrain.pmtiles"), fine.length ? FINE_ZOOM : TERRAIN_ZOOM, bbox, work);
    await contours(dem.tif, bbox, closest, at("contours.pmtiles"), work);
    const asOf = await arrived?.();
    const told = await trails(closest, at("trails.pmtiles"), work, asOf && osm);
    const skied = await ski(lifts, bbox, at("ski.pmtiles"), work);
    const files = await Promise.all(["streets.pmtiles", "terrain.pmtiles", "contours.pmtiles", "trails.pmtiles", ...(skied ? ["ski.pmtiles"] : []), ...(land ? ["ground.pmtiles"] : []), "terrain-credits.json"].map((f) => describe(at(f), f)));
    const manifest = {
      format: 1, id, name: region.name, bbox, contour_step_m: CONTOUR_STEP_M,
      sources: { streets, terrain, fine, ...(skied && { ski: skied }), ...(land && { ground: land.sources }), ...(told && { trail_facts: asOf }) }, elevation_tiles: { read: dem.tiles, missing: dem.missing },
      credits: ["© OpenStreetMap contributors", "Protomaps", "Mapterhorn", ...(skied ? ["Overture Maps Foundation"] : []), ...(land?.credits ?? [])],
      // The vector files are made from OpenStreetMap's data, so they are under its licence (4.2, 4.4).
      licence: { name: "Open Database License (ODbL) 1.0", url: "https://opendatacommons.org/licenses/odbl/1-0/",
        files: ["streets.pmtiles", "trails.pmtiles", ...(skied ? ["ski.pmtiles"] : [])] },
      ...(land && { ground: land.about }), ...(told && { trail_facts: told }), files,
    };
    await writeFile(at("manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
    return manifest;
  } catch (e) {
    await rm(out, { recursive: true, force: true }); // never leave half a pack
    throw e;
  } finally {
    await rm(work, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { values: v } = parseArgs({ options: {
    region: { type: "string" }, streets: { type: "string" }, out: { type: "string" },
    terrain: { type: "string", default: "https://download.mapterhorn.com/planet.pmtiles" },
    "terrain-fine": { type: "string", default: "https://download.mapterhorn.com" },
    "terrain-credits": { type: "string", default: "https://download.mapterhorn.com/attribution.json" },
    ski: { type: "string", default: "latest" }, ground: { type: "string", default: String(YEAR) }, facts: { type: "string", default: "latest" },
  } });
  const regions = JSON.parse(await readFile(new URL("regions.json", import.meta.url), "utf8"));
  if (!regions[v.region] || !v.streets || !v.out) {
    console.error(`usage: build.mjs --region ${Object.keys(regions).join("|")} --streets <YYYYMMDD or file> --out <new folder> [--ski none] [--ground none] [--facts none]`);
    process.exit(2);
  }
  const base = v["terrain-fine"], { x0, x1, y0, y1 } = tileRange(regions[v.region].bbox, FINE_FILE_ZOOM), fine = [];
  if (base.endsWith(".pmtiles")) fine.push(base);
  else if (base !== "none") for (let x = x0; x <= x1; x++) for (let y = y0; y <= y1; y++) fine.push(`${base}/${FINE_FILE_ZOOM}-${x}-${y}.pmtiles`);
  const m = await build({ id: v.region, fine, region: regions[v.region], out: v.out, terrain: v.terrain, credits: v["terrain-credits"], ski: v.ski, ground: v.ground, facts: v.facts,
    streets: source(v.streets, (day) => `https://build.protomaps.com/${day}.pmtiles`) });
  for (const f of m.files) console.log(`${(f.bytes / 1e6).toFixed(1).padStart(8)} MB  ${f.file}`);
  if (m.elevation_tiles.missing) console.log(`${m.elevation_tiles.missing} elevation tiles were not in the source; no contours are drawn there`);
}
