// What OpenStreetMap says about each trail: its surface, how hard it is, how
// well it shows on the ground, and where it is forded. The Protomaps build that
// the streets come from drops all four, and so does Overture Maps (it keeps a
// coarser surface), so they come from the region's own cut of OpenStreetMap,
// made by SliceOSM, a free service of OpenStreetMap US: one request a build.
//
// Its ways carry the tags and the pack's lines carry none, not even a number to
// join by. Both are the same drawing, so a piece of trail takes the tags of the
// way that lies under it (`under`). A trail nobody has tagged says nothing.

import { execFile } from "node:child_process";
import { copyFile, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { promisify } from "node:util";

const run = promisify(execFile);
const SLICE = "https://slice.openstreetmap.us";
/** The Bay Area took 11 minutes, most of it spent beside the rest of the build. */
const PATIENCE_MS = 20 * 60e3;

/** OpenStreetMap's own keys and values, as its wiki has them. Any other value is somebody's own words, and unknown. */
export const FACTS = {
  surface: ["paved", "asphalt", "chipseal", "concrete", "concrete:lanes", "concrete:plates", "paving_stones", "bricks", "brick", "sett", "cobblestone", "unhewn_cobblestone",
    "metal", "metal_grid", "wood", "rubber", "tartan", "artificial_turf", "unpaved", "compacted", "fine_gravel", "gravel", "pebblestone", "shells", "rock", "bare_rock", "scree", "stone",
    "ground", "dirt", "earth", "grass", "grass_paver", "mud", "sand", "woodchips", "mulch", "clay", "stepping_stones", "snow", "ice", "salt"],
  sac_scale: ["strolling", "hiking", "mountain_hiking", "demanding_mountain_hiking", "alpine_hiking", "demanding_alpine_hiking", "difficult_alpine_hiking"],
  trail_visibility: ["excellent", "good", "intermediate", "bad", "horrible", "no"],
};
const FORDS = ["yes", "stepping_stones", "seasonal", "intermittent"];
/** What a way is called in the pack, as `trails` of build.mjs names it. */
const KIND = { path: "trail", bridleway: "trail", track: "track", footway: "foot", steps: "foot", cycleway: "foot", pedestrian: "foot" };

async function answer(path, init) {
  const res = await fetch(SLICE + path, init);
  if (!res.ok) throw new Error(`the trail facts' source answered ${res.status}`);
  return res;
}

/** Asks for the region's cut, and returns what waits for it: it takes minutes, and the build has other work. */
export async function ask(from, [west, south, east, north], file) {
  if (from !== "latest") return async () => { await copyFile(from, file); return from; };
  const id = (await (await answer("/api/", { method: "POST", body: JSON.stringify({ Name: "none", RegionType: "bbox", RegionData: [south, west, north, east] }) })).text()).trim();
  if (!/^[0-9a-f-]{36}$/.test(id)) throw new Error("the trail facts' source did not take the request");
  const until = Date.now() + PATIENCE_MS;
  return async () => {
    for (;;) {
      const { Complete, SizeBytes, Timestamp } = await (await answer(`/api/${id}`)).json();
      if (Complete) {
        await writeFile(file, (await answer(`/files/${id}.osm.pbf`)).body);
        // A file it does not have comes back as its web page, and as a success.
        if ((await stat(file)).size !== SizeBytes) throw new Error("the trail facts did not arrive whole");
        return Timestamp;
      }
      if (Date.now() > until) throw new Error(`the trail facts were not ready after ${PATIENCE_MS / 60e3} minutes`);
      await new Promise((r) => setTimeout(r, 10e3));
    }
  };
}

const known = (key, value) => (FACTS[key].includes(value) ? value : null);

/** The ways that may be a trail in the pack, tagged or not, and the fords, in Web Mercator metres. */
export async function read(pbf, work) {
  const conf = join(work, "osmconf.ini");
  await writeFile(conf, `closed_ways_are_polygons=\nattribute_name_laundering=no\n[points]\nosm_id=no\nattributes=ford\n[lines]\nosm_id=no\nattributes=highway,name,ford,${Object.keys(FACTS)}\n[multipolygons]\n[multilinestrings]\n[other_relations]\n`);
  const layer = async (name, where) => JSON.parse((await run("ogr2ogr", ["-f", "GeoJSON", "/vsistdout/", pbf, name, "-where", where, "-t_srs", "EPSG:3857", "-lco", "RFC7946=NO", "-lco", "COORDINATE_PRECISION=1"],
    { maxBuffer: 2 ** 30, env: { ...process.env, OSM_CONFIG_FILE: conf } })).stdout).features;
  const quoted = (kinds) => Object.keys(KIND).filter((k) => kinds.includes(KIND[k])).map((k) => `'${k}'`).join(",");
  const ways = (await layer("lines", `highway in (${quoted(["trail", "track"])}) or (name is not null and highway in (${quoted(["foot"])}))`)).map(({ properties: p, geometry }) => ({
    kind: KIND[p.highway], name: p.name, ford: p.ford, line: geometry.coordinates,
    facts: Object.fromEntries(Object.keys(FACTS).map((key) => [key, known(key, p[key])])) }));
  const ford = (at, value) => ({ at, kind: FORDS.includes(value) ? value : null });
  const fords = (await layer("points", "ford is not null and ford <> 'no'")).map(({ properties: p, geometry }) => ford(geometry.coordinates, p.ford));
  // A few are drawn as a stretch of the way: one mark, at its middle, unless a point already marks it.
  for (const { ford: value, line } of ways) {
    if (!value || value === "no") continue;
    const at = line[line.length >> 1];
    if (!fords.some((f) => Math.hypot(f.at[0] - at[0], f.at[1] - at[1]) < 30)) fords.push(ford(at, value));
  }
  return { ways, fords };
}

const CELL = 64;
/** How far apart two drawings of one trail lie at most. Measured at 1 to 5, it hardly matters. */
export const NEAR_M = 2;

/** Finds the way under a spot: the nearest within `near`, running the same way, of the same kind if one is given. */
export function under(ways, near = NEAR_M) {
  const cells = new Map();
  ways.forEach(({ line }, w) => {
    for (let i = 1; i < line.length; i++) {
      const [[ax, ay], [bx, by]] = [line[i - 1], line[i]], length = Math.hypot(bx - ax, by - ay);
      if (!length) continue;
      const seg = { ax, ay, ux: (bx - ax) / length, uy: (by - ay) / length, length, w };
      const cell = (v) => Math.floor(v / CELL);
      for (let x = cell(Math.min(ax, bx) - near); x <= cell(Math.max(ax, bx) + near); x++) {
        for (let y = cell(Math.min(ay, by) - near); y <= cell(Math.max(ay, by) + near); y++) {
          const k = `${x},${y}`;
          if (cells.has(k)) cells.get(k).push(seg); else cells.set(k, [seg]);
        }
      }
    }
  });
  return ([x, y], heading, kind) => {
    let best = near, found = null;
    for (const s of cells.get(`${Math.floor(x / CELL)},${Math.floor(y / CELL)}`) ?? []) {
      if (kind && ways[s.w].kind !== kind) continue;
      if (heading && Math.abs(heading[0] * s.ux + heading[1] * s.uy) < 0.7) continue;
      const along = Math.max(0, Math.min(s.length, (x - s.ax) * s.ux + (y - s.ay) * s.uy));
      const off = Math.hypot(x - s.ax - along * s.ux, y - s.ay - along * s.uy);
      if (off < best) { best = off; found = ways[s.w]; }
    }
    return found;
  };
}

/** Cuts a line where `of(spot, heading)` changes, to within `step` metres. */
export function cut(line, of, step = 5) {
  const runs = [];
  for (let i = 1; i < line.length; i++) {
    const [a, b] = [line[i - 1], line[i]], length = Math.hypot(b[0] - a[0], b[1] - a[1]), n = Math.ceil(length / step);
    if (!n) continue;
    const at = (t) => (t === 0 ? a : t === 1 ? b : [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
    for (let j = 0; j < n; j++) {
      const is = of(at((j + 0.5) / n), [(b[0] - a[0]) / length, (b[1] - a[1]) / length]);
      const last = runs.at(-1);
      if (!last || last.is !== is) runs.push({ is, line: [at(j / n), at((j + 1) / n)] });
      // The same way all along this segment needs no corner of its own.
      else if (j) last.line[last.line.length - 1] = at((j + 1) / n);
      else last.line.push(at(1 / n));
    }
  }
  return runs;
}

/** Less than this and the two are not the same trails, so nothing they say can be trusted. Tahoe is 0.998. */
const MATCHED = 0.95;

/**
 * The pack's own lines, cut where the facts change, each piece with what is
 * known of it: a key that is missing is unknown. Fords only where one of those
 * lines runs. `share` is how much of the trails and fire roads, by length, says each.
 */
export function tell(lines, { ways, fords }) {
  const find = under(ways), out = new Map(), length = { all: 0, matched: 0 }, says = Object.fromEntries(Object.keys(FACTS).map((k) => [k, 0]));
  const keys = new Map(ways.map((w) => [w, JSON.stringify(Object.fromEntries(Object.entries(w.facts).filter(([, v]) => v)))]));
  lines.forEach(({ line, properties }, n) => {
    const runs = cut(line, (spot, heading) => {
      const way = find(spot, heading, properties.kind);
      length.all++;
      if (way) length.matched++;
      return keys.get(way) ?? "{}";
    });
    for (const { is, line: piece } of runs) {
      const facts = JSON.parse(is);
      if (properties.kind !== "foot") {
        const metres = piece.reduce((sum, [x, y], i) => (i ? sum + Math.hypot(x - piece[i - 1][0], y - piece[i - 1][1]) : 0), 0);
        for (const k of ["length", ...Object.keys(facts)]) says[k] = (says[k] ?? 0) + metres;
      }
      // A named trail stays one thing, as `trails` joined it; the nameless were never joined.
      const key = `${properties.name === null ? n : ""}|${JSON.stringify(properties)}|${is}`;
      if (!out.has(key)) out.set(key, { properties: { ...properties, ...facts }, lines: [] });
      out.get(key).lines.push(piece);
    }
  });
  if (length.matched < MATCHED * length.all) throw new Error(`the trail facts fit only ${Math.round((100 * length.matched) / length.all)}% of the trails`);
  const near = under(lines), here = fords.filter((f) => near(f.at));
  const { length: whole = 1, ...said } = says;
  return { trails: [...out.values()], fords: here,
    about: { matched: +(length.matched / (length.all || 1)).toFixed(4), share: Object.fromEntries(Object.entries(said).map(([k, m]) => [k, +(m / whole).toFixed(3)])), fords: here.length } };
}
