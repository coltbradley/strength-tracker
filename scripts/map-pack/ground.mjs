// ground.pmtiles: what covers the ground, and the colour of bare ground
// (docs/decisions.md, 2026-12-27 "A pack can say what the ground is").
//
// Two kinds of picture in one file, told apart by zoom, both 512 pixels a side
// and lossless WebP, so the phone reads them with the decoder it has for the
// elevation and every number arrives as written:
//   zoom 12  red: the WorldCover class; green: the ecoregion, as a number in the
//            list that travels with the file, 0 for none; blue: always 0.
//   zoom 10  the colour of the nearest bare ground, as an ordinary sRGB colour;
//            black where there is none within a few kilometres.
// The classes are ESA's own numbers, untouched. "Snow and ice" is where it lay
// for most of 2021, never a claim about a day. A tile with nothing in it is absent.
//
// Read from public buckets, no login: only the parts of the rasters that the
// region needs, but the whole ecoregion file (150 MB), because it is one zip.

import { execFile } from "node:child_process";
import { readFile, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { promisify } from "node:util";

const run = promisify(execFile);
const options = (more) => ({ maxBuffer: 2 ** 28, env: { ...process.env, GDAL_HTTP_MAX_RETRY: "4", GDAL_HTTP_RETRY_DELAY: "2", CPL_VSIL_CURL_CHUNK_SIZE: "524288", GDAL_DISABLE_READDIR_ON_OPEN: "TRUE", ...more } });
const ENV = options();
/** Without this, GDAL asks the bucket for twenty companions of every file that are never there. */
const RASTER = options({ CPL_VSIL_CURL_ALLOWED_EXTENSIONS: ".tif" });

/** About 15 m a pixel in the Bay Area, on the elevation's own grid; the source is read at 20 m. */
export const COVER_ZOOM = 12;
/** About 60 m. */
export const TINT_ZOOM = 10;
export const TILE = 512;
export const YEAR = 2021;
const VERSION = "V2.0.0";
const BARE = 60, WATER = 80;
/** As the source's own legend has them. */
export const CLASSES = { 0: "No data", 10: "Tree cover", 20: "Shrubland", 30: "Grassland", 40: "Cropland", 50: "Built-up", 60: "Bare/sparse vegetation",
  70: "Snow and ice", 80: "Permanent water bodies", 90: "Herbaceous wetland", 95: "Mangroves", 100: "Moss and lichen" };
export const CREDITS = [`© ESA WorldCover project ${YEAR} / Contains modified Copernicus Sentinel data (${YEAR}) processed by ESA WorldCover consortium`, "RESOLVE Ecoregions 2017"];
export const LICENCE = { name: "Creative Commons Attribution 4.0 International (CC BY 4.0)", url: "https://creativecommons.org/licenses/by/4.0/",
  files: ["ground.pmtiles"], changes: "Cut to the region, resampled and combined into one file." };

const BUCKETS = { cover: `https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/${YEAR}/map`, composite: "https://esa-worldcover-s2.s3.eu-central-1.amazonaws.com",
  // The number names this exact upload of the file.
  ecoregions: "https://storage.googleapis.com/teow2016/Ecoregions2017.zip?generation=1557190379773656" };

/** Of the snow index (green against short-wave infrared). 0.4 is the usual mark; lower also drops rock half under
 *  snow, and the whitest ground checked, the gypsum of White Sands, stays under 0.21. */
const SNOW = 0.25;
/** How far a tint and an ecoregion reach past their own edges, in halvings and in pixels (2 to 4 km, and 5 km). */
const TINT_REACH = 5, ECO_REACH = 42;
/** Ecoregion pixels are this many cover pixels wide. */
const ECO_STEP = 8;
const MERCATOR = 20037508.342789244;

/** The names of the source squares over a box, each `step` degrees wide and named by its south-west corner. */
export function squares([west, south, east, north], step) {
  const out = [], first = (v) => Math.floor(v / step) * step;
  const name = (v, digits, [plus, minus]) => (v < 0 ? minus : plus) + String(Math.abs(v)).padStart(digits, "0");
  for (let lat = first(south); lat < north; lat += step) for (let lon = first(west); lon < east; lon += step) out.push(`${name(lat, 2, "NS")}${name(lon, 3, "EW")}`);
  return out;
}

/** Those of the files that exist, and their own dates. Open sea has none; any other trouble is an error. */
async function present(paths) {
  const found = await Promise.all(paths.map(async (path) => {
    let info;
    try {
      info = JSON.parse((await run("gdalinfo", ["-json", path], RASTER)).stdout);
    } catch (e) {
      if (/HTTP response code: 404|No such file or directory/.test(e.stderr)) return [];
      throw new Error(`the ground source did not answer for ${path}; --ground none builds without it\n${e.stderr}`);
    }
    const about = info.metadata[""] ?? {};
    if (about.product_version !== VERSION) throw new Error(`${path} is version ${about.product_version}, not ${VERSION}`);
    return [{ path, dates: [about.time_start.slice(0, 10), about.time_end.slice(0, 10)] }];
  }));
  return { files: found.flat().map((f) => f.path), dates: found.flat().flatMap((f) => f.dates).sort() };
}

/** Bare ground's colour spread to its neighbours: squares of doubling size take the mean of what they hold, and an empty
 *  one asks the next. The largest also ask those beside them; where even they are empty, so is everything inside. */
export function spread(level, columns, rows, depth) {
  if (depth === 0) {
    const own = level.slice();
    for (let r = 0; r < rows; r++) for (let c = 0; c < columns; c++) {
      if (own[(r * columns + c) * 4 + 3]) continue;
      for (let y = Math.max(0, r - 1); y <= Math.min(rows - 1, r + 1); y++) for (let x = Math.max(0, c - 1); x <= Math.min(columns - 1, c + 1); x++) {
        for (let k = 0; k < 4; k++) level[(r * columns + c) * 4 + k] += own[(y * columns + x) * 4 + k];
      }
    }
    return;
  }
  const c2 = Math.ceil(columns / 2), r2 = Math.ceil(rows / 2), up = new Float32Array(c2 * r2 * 4);
  for (let r = 0; r < rows; r++) for (let c = 0; c < columns; c++) {
    const from = (r * columns + c) * 4, to = ((r >> 1) * c2 + (c >> 1)) * 4;
    for (let k = 0; k < 4; k++) up[to + k] += level[from + k];
  }
  spread(up, c2, r2, depth - 1);
  for (let r = 0; r < rows; r++) for (let c = 0; c < columns; c++) {
    const at = (r * columns + c) * 4;
    if (level[at + 3] || !up[((r >> 1) * c2 + (c >> 1)) * 4 + 3]) continue;
    // The four nearest squares above, by closeness; each counts once however much it holds.
    const r0 = (r >> 1) + (r & 1 ? 0 : -1), c0 = (c >> 1) + (c & 1 ? 0 : -1), sum = [0, 0, 0, 0];
    for (const [y, wy] of [[r0, r & 1 ? 0.75 : 0.25], [r0 + 1, r & 1 ? 0.25 : 0.75]]) for (const [x, wx] of [[c0, c & 1 ? 0.75 : 0.25], [c0 + 1, c & 1 ? 0.25 : 0.75]]) {
      if (y < 0 || x < 0 || y >= r2 || x >= c2) continue;
      const from = (y * c2 + x) * 4, held = up[from + 3];
      if (!held) continue;
      for (let k = 0; k < 3; k++) sum[k] += (wx * wy * up[from + k]) / held;
      sum[3] += wx * wy;
    }
    level.set(sum, at);
  }
}

/** Every empty pixel takes the number of the nearest full one within reach: the outlines are coarse and miss the shore. */
export function grow(ids, columns, rows, reach) {
  const far = new Float32Array(ids.length).fill(Infinity);
  for (let i = 0; i < ids.length; i++) if (ids[i]) far[i] = 0;
  const look = (i, j, d) => { if (far[j] + d < far[i] && far[j] + d <= reach) { far[i] = far[j] + d; ids[i] = ids[j]; } };
  const pass = (way) => {
    for (let n = 0; n < ids.length; n++) {
      const i = way > 0 ? n : ids.length - 1 - n, r = Math.floor(i / columns), c = i % columns;
      const back = way > 0 ? c > 0 : c < columns - 1, on = way > 0 ? c < columns - 1 : c > 0;
      if (back) look(i, i - way, 1);
      if (way > 0 ? r === 0 : r === rows - 1) continue;
      look(i, i - way * columns, 1);
      if (back) look(i, i - way * (columns + 1), Math.SQRT2);
      if (on) look(i, i - way * (columns - 1), Math.SQRT2);
    }
  };
  pass(1);
  pass(-1);
}

/** A reflectance as the sRGB number that shows it; never 0, which is "not known". */
export const srgb = (v) => Math.max(1, Math.round(255 * (v <= 0.0031308 ? 12.92 * Math.max(0, v) : 1.055 * Math.min(1, v) ** (1 / 2.4) - 0.055)));

/**
 * Writes `out`, and answers what the manifest says about it. `from` is the year
 * (the public buckets) or a folder with the same files: map/, rgbnir/, swir/
 * and Ecoregions2017.zip.
 */
export async function ground({ from, bbox, tileRange, pmtiles, out, work }) {
  const web = from === String(YEAR), wide = tileRange(bbox, TINT_ZOOM), inner = tileRange(bbox, COVER_ZOOM);
  const ratio = 2 ** (COVER_ZOOM - TINT_ZOOM), tile = (2 * MERCATOR) / 2 ** TINT_ZOOM;
  const across = wide.x1 - wide.x0 + 1, down = wide.y1 - wide.y0 + 1;
  const edges = [wide.x0 * tile - MERCATOR, MERCATOR - (wide.y1 + 1) * tile, (wide.x1 + 1) * tile - MERCATOR, MERCATOR - wide.y0 * tile];
  const lat = (m) => (Math.atan(Math.sinh((m / MERCATOR) * Math.PI)) * 180) / Math.PI, lon = (m) => (m / MERCATOR) * 180;
  const box = [lon(edges[0]), lat(edges[1]), lon(edges[2]), lat(edges[3])];
  const stem = `ESA_WorldCover_10m_${YEAR}_v200_`;
  const at = (folder, base) => (web ? `/vsicurl/${base}` : join(from, folder));
  const cover = await present(squares(box, 3).map((s) => `${at("map", BUCKETS.cover)}/${stem}${s}_Map.tif`));
  if (!cover.files.length) throw new Error("WorldCover has nothing for this region; --ground none builds without it");
  const degree = squares(box, 1);
  const composite = async (kind) => {
    const { files } = await present(degree.map((s) => `${at(kind, `${BUCKETS.composite}/${kind}`)}/${YEAR}/${s.slice(0, 3)}/${stem}${s}_${kind === "swir" ? "SWIR" : "S2RGBNIR"}.tif`));
    // Only open sea may go without a picture.
    for (const s of degree) if (!files.some((f) => f.includes(s)) && landIn(s)) throw new Error(`the ground source has land at ${s} but no ${kind} picture of it; --ground none builds without it`);
    return files;
  };

  /** Pixels of the sources over the whole grid, `scale` to a tint pixel. */
  const warp = async (name, files, scale, extra) => {
    const raw = join(work, `ground-${name}`);
    const { stderr } = await run("gdalwarp", ["-q", "-of", "ENVI", "-t_srs", "EPSG:3857", "-te", ...edges.map(String), "-ts", String(across * TILE * scale), String(down * TILE * scale),
      "-wm", "256", "-multi", ...extra, ...files, raw], RASTER);
    if (/ERROR/.test(stderr)) throw new Error(`the ground source broke off: ${stderr}`);
    const bytes = await readFile(raw);
    await rm(raw);
    return bytes;
  };
  const columns = across * TILE * ratio, rows = down * TILE * ratio;
  // The source's own 20 m copy, in which each pixel is the commonest class of its four.
  const classes = await warp("cover", cover.files, ratio, ["-r", "near", "-ovr", "0"]);
  if (classes.length !== columns * rows) throw new Error("the ground classes are not the size asked for");
  for (const c of new Set(classes)) if (!(c in CLASSES)) throw new Error(`the ground source has a class ${c} that this does not know`);

  /** Away from the square's own edge, where a pixel may belong to the next. */
  const margin = 0.001, landIn = (square) => {
    const west = Number(square.slice(4)) * (square[3] === "W" ? -1 : 1), south = Number(square.slice(1, 3)) * (square[0] === "S" ? -1 : 1);
    for (let r = 0; r < rows; r += 4) {
      const y = lat(edges[3] - ((r + 0.5) / rows) * (edges[3] - edges[1]));
      if (y < south + margin || y > south + 1 - margin) continue;
      for (let c = 0; c < columns; c += 4) {
        const x = box[0] + ((c + 0.5) / columns) * (box[2] - box[0]), k = classes[r * columns + c];
        if (x > west + margin && x < west + 1 - margin && k !== 0 && k !== WATER) return true;
      }
    }
    return false;
  };

  // Colour, only from pixels that are bare all through and under no snow in the picture.
  const tw = across * TILE, th = down * TILE, half = tw * 2;
  const tint = new Float32Array(tw * th * 4);
  const [colours, infrared] = [await composite("rgbnir"), await composite("swir")];
  if (colours.length) {
    const rgb = await warp("colour", colours, 2, ["-r", "bilinear", "-ovr", "1", "-b", "1", "-b", "2", "-b", "3", "-dstnodata", "0"]);
    const swir = await warp("swir", infrared, 2, ["-r", "bilinear", "-ovr", "0", "-b", "1", "-dstnodata", "255"]);
    const band = new Uint16Array(rgb.buffer, rgb.byteOffset, rgb.length / 2), tall = th * 2, size = half * tall, step = ratio / 2;
    const snowy = new Uint8Array(size);
    for (let p = 0; p < size; p++) {
      const green = band[size + p] / 10000, far = swir[p] * 0.004;
      snowy[p] = band[p] && swir[p] < 255 && (green - far) / (green + far) > SNOW ? 1 : 0;
    }
    for (let r = 0; r < tall; r++) for (let c = 0; c < half; c++) {
      const p = r * half + c;
      // Ground is never bluer than it is red: that is shade, or a little snow.
      let use = band[p] > 0 && swir[p] < 255 && band[p] >= band[2 * size + p];
      for (let j = 0; use && j < step; j++) for (let i = 0; use && i < step; i++) use = classes[(r * step + j) * columns + c * step + i] === BARE;
      // The picture is a little soft, so snow whitens its neighbours too.
      for (let j = Math.max(0, r - 1); use && j <= Math.min(tall - 1, r + 1); j++) for (let i = Math.max(0, c - 1); use && i <= Math.min(half - 1, c + 1); i++) use = !snowy[j * half + i];
      if (!use) continue;
      const to = ((r >> 1) * tw + (c >> 1)) * 4;
      for (let k = 0; k < 3; k++) tint[to + k] += band[k * size + p] / 10000;
      tint[to + 3] += 1;
    }
  }
  spread(tint, tw, th, TINT_REACH);

  // Which plants belong here. Burnt in degrees, because some outlines reach the pole, then brought to the grid.
  const shapes = join(work, "eco.gpkg"), degrees = join(work, "eco.tif");
  const zip = web ? `/vsizip/{/vsicurl/${BUCKETS.ecoregions}}` : `/vsizip/${join(from, "Ecoregions2017.zip")}`;
  await run("ogr2ogr", ["-q", "-f", "GPKG", shapes, `${zip}/Ecoregions2017.shp`, "-nln", "eco", "-nlt", "PROMOTE_TO_MULTI", "-spat", ...box.map(String),
    "-select", "ECO_ID,ECO_NAME,BIOME_NUM,BIOME_NAME,REALM"], ENV);
  await run("gdal_rasterize", ["-q", "-a", "ECO_ID", "-l", "eco", "-ot", "Int16", "-init", "-1", "-a_nodata", "-1", "-te", ...box.map(String), "-tr", "0.001", "0.001", shapes, degrees], ENV);
  const ew = columns / ECO_STEP, eh = rows / ECO_STEP;
  const burnt = await warp("eco", [degrees], ratio / ECO_STEP, ["-r", "near", "-dstnodata", "-1"]);
  const ids = Uint16Array.from(new Int16Array(burnt.buffer, burnt.byteOffset, burnt.length / 2), (v) => v + 1);
  grow(ids, ew, eh, ECO_REACH);
  const span = { x: (inner.x0 - wide.x0 * ratio) * TILE, y: (inner.y0 - wide.y0 * ratio) * TILE, w: (inner.x1 - inner.x0 + 1) * TILE, h: (inner.y1 - inner.y0 + 1) * TILE };
  const seen = new Set();
  for (let r = span.y / ECO_STEP; r < (span.y + span.h) / ECO_STEP; r++) for (let c = span.x / ECO_STEP; c < (span.x + span.w) / ECO_STEP; c++) seen.add(ids[r * ew + c]);
  seen.delete(0);
  const { features } = JSON.parse((await run("ogr2ogr", ["-f", "GeoJSON", "/vsistdout/", shapes, "-dialect", "SQLite", "-sql",
    "select distinct ECO_ID, ECO_NAME, BIOME_NUM, BIOME_NAME, REALM from eco order by ECO_ID"], ENV)).stdout);
  const ecoregions = features.map((f) => f.properties).filter((p) => seen.has(p.ECO_ID + 1))
    .map((p, i) => ({ index: i + 1, id: p.ECO_ID, name: p.ECO_NAME, biome: p.BIOME_NUM, biome_name: p.BIOME_NAME, realm: p.REALM }));
  if (ecoregions.length > 255) throw new Error("more ecoregions than one channel can number");
  const index = new Map(ecoregions.map((e) => [e.id + 1, e.index]));

  const about = { file: "ground.pmtiles", tile_size: TILE, cover_zoom: COVER_ZOOM, tint_zoom: TINT_ZOOM, classes: CLASSES,
    cover_dates: { from: cover.dates[0], to: cover.dates.at(-1) }, ecoregions, licence: LICENCE };
  const db = join(work, "ground.mbtiles");
  const tiles = new DatabaseSync(db);
  try {
    tiles.exec("create table metadata (name text, value text); create table tiles (zoom_level int, tile_column int, tile_row int, tile_data blob); create unique index i on tiles (zoom_level, tile_column, tile_row); begin");
    const say = tiles.prepare("insert into metadata values (?, ?)"), put = tiles.prepare("insert into tiles values (?, ?, ?, ?)");
    for (const [k, v] of Object.entries({ name: "ground", format: "webp", minzoom: String(TINT_ZOOM), maxzoom: String(COVER_ZOOM), bounds: bbox.join(","),
      attribution: CREDITS.join("; "), json: JSON.stringify({ ground: about }) })) say.run(k, v);
    const jobs = [];
    for (let y = inner.y0; y <= inner.y1; y++) for (let x = inner.x0; x <= inner.x1; x++) jobs.push([COVER_ZOOM, x, y]);
    for (let y = wide.y0; y <= wide.y1; y++) for (let x = wide.x0; x <= wide.x1; x++) jobs.push([TINT_ZOOM, x, y]);
    const one = async ([z, x, y]) => {
      const px = Buffer.alloc(TILE * TILE * 3);
      let any = false;
      for (let j = 0; j < TILE; j++) for (let i = 0; i < TILE; i++) {
        const to = (j * TILE + i) * 3;
        if (z === COVER_ZOOM) {
          const r = (y - wide.y0 * ratio) * TILE + j, c = (x - wide.x0 * ratio) * TILE + i;
          px[to] = classes[r * columns + c];
          px[to + 1] = index.get(ids[Math.floor(r / ECO_STEP) * ew + Math.floor(c / ECO_STEP)]) ?? 0;
          any ||= px[to] > 0;
        } else {
          const p = (((y - wide.y0) * TILE + j) * tw + (x - wide.x0) * TILE + i) * 4, n = tint[p + 3];
          if (!n) continue;
          for (let k = 0; k < 3; k++) px[to + k] = srgb(tint[p + k] / n);
          any = true;
        }
      }
      if (!any) return;
      const ppm = join(work, `${z}-${x}-${y}.ppm`), webp = join(work, `${z}-${x}-${y}.webp`);
      await writeFile(ppm, Buffer.concat([Buffer.from(`P6\n${TILE} ${TILE}\n255\n`), px]));
      await run("gdal_translate", ["-q", "-of", "WEBP", "-co", "LOSSLESS=YES", ppm, webp], ENV);
      put.run(z, x, 2 ** z - 1 - y, await readFile(webp));
      await Promise.all([ppm, webp, `${webp}.aux.xml`].map((f) => rm(f, { force: true })));
    };
    await Promise.all(Array.from({ length: 4 }, async () => { while (jobs.length) await one(jobs.shift()); }));
    tiles.exec("commit");
  } finally {
    tiles.close();
  }
  await run(pmtiles, ["convert", db, out, "--quiet"], ENV);
  return { about, credits: CREDITS, sources: { cover: web ? BUCKETS.cover : from, composite: web ? BUCKETS.composite : from, ecoregions: web ? BUCKETS.ecoregions : from, version: VERSION } };
}
