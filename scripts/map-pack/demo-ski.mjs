// The demo's ski area and a day on it, both made up: two lifts and five pistes
// drawn on Mount Tamalpais, where nobody skis. Tests and the app's demo use
// them; no real person's track and no real resort.
//
//   node scripts/map-pack/demo-ski.mjs
//
// writes the region file native/UITests/MapPack/ski.pmtiles (layers `lifts`:
// name, kind; `pistes`: name and OpenStreetMap's own difficulty) and the Swift fixture of the day.

import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";

const root = new URL("../../", import.meta.url);
export const SWIFT = new URL("native/StrengthUI/Sources/StrengthReads/FixtureSkiDay.swift", root);
const PACK = new URL("native/UITests/MapPack/ski.pmtiles", root);

// ---- the made-up ski area: [lat, lon] ----

const T1 = [37.9245, -122.597], B1 = [37.9095, -122.5965], T2 = [37.922, -122.6045], B2 = [37.9115, -122.6];
const HEIGHT = new Map([[T1, 785], [B1, 345], [T2, 750], [B2, 430]]);
const LIFTS = [
  { name: "Quail Express", kind: "chair_lift", line: [B1, T1] },
  { name: "Raven Chair", kind: "chair_lift", line: [B2, T2] },
];
const PISTES = [
  { name: "Fern Way", difficulty: "novice", line: [T1, [37.9232, -122.5935], [37.921, -122.5925], [37.9195, -122.5895], [37.917, -122.5915], [37.915, -122.589], [37.9125, -122.5905], [37.911, -122.5935], B1] },
  { name: "Long Meadow", difficulty: "intermediate", line: [T1, [37.9225, -122.5988], [37.92, -122.5982], [37.9175, -122.6], [37.915, -122.5985], [37.913, -122.5995], B2] },
  { name: "Raven Gully", difficulty: "advanced", line: [T2, [37.92, -122.606], [37.9175, -122.6055], [37.915, -122.6052], [37.913, -122.603], B2] },
  { name: "Drop Stone", difficulty: "expert", line: [T2, [37.921, -122.602], [37.9185, -122.6017], [37.9158, -122.6008], [37.9133, -122.5978], [37.911, -122.5975], B1] },
  { line: [[37.913, -122.603], [37.9142, -122.6008], [37.915, -122.5985]] }, // a link nobody named or graded
  { name: "Owl Bowl", difficulty: "freeride", line: [T1, [37.9238, -122.6005], [37.922, -122.602], [37.9205, -122.6008], [37.919, -122.5992]] }, // not skied
];
// Between the pistes, so the app says it was off the marked runs.
const TREES = [T2, [37.9205, -122.6043], [37.918, -122.6033], [37.9155, -122.6028], [37.9135, -122.6015], B2];
// Up on skins, west of every run.
const SKINS = [B2, [37.9128, -122.6048], [37.915, -122.6078], [37.918, -122.6085], [37.9205, -122.6075], T2];

// ---- lines ----

const M = 6_371_008.8 * Math.PI / 180;
const metres = (a, b) => Math.hypot(b[0] - a[0], (b[1] - a[1]) * Math.cos(37.917 * Math.PI / 180)) * M;
const length = (line) => line.slice(1).reduce((sum, p, i) => sum + metres(line[i], p), 0);
/** Catmull-Rom through the corners, a point about every `step` metres. */
function smooth(line, step = 30) {
  const out = [];
  for (let i = 0; i + 1 < line.length; i += 1) {
    const [p0, p1, p2, p3] = [line[i - 1] ?? line[i], line[i], line[i + 1], line[i + 2] ?? line[i + 1]];
    const n = Math.max(2, Math.round(metres(p1, p2) / step));
    for (let k = 0; k < n; k += 1) {
      const t = k / n;
      out.push([0, 1].map((c) => 0.5 * (2 * p1[c] + (p2[c] - p0[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t * t + (3 * p1[c] - p0[c] - 3 * p2[c] + p3[c]) * t ** 3)));
    }
  }
  return [...out, line.at(-1)];
}
const round = (p) => p.map((v) => Math.round(v * 1e5) / 1e5);
const drawn = { lifts: LIFTS.map((l) => ({ ...l, line: smooth(l.line, 200) })), pistes: PISTES.map((p) => ({ ...p, line: smooth(p.line) })) };

// ---- the day ----

export function day() {
  const [quail, raven] = drawn.lifts, [fern, meadow, gully, stone] = drawn.pistes;
  const plan = [
    { on: quail, kind: "lift" }, { on: fern, top: 13.1 },
    { on: quail, kind: "lift" }, { on: meadow, top: 15.8 },
    { on: raven, kind: "lift" }, { on: gully, top: 17.4 },
    { on: raven, kind: "lift" }, { on: { line: smooth(TREES) } },
    { on: { line: smooth(SKINS) }, kind: "climb" }, { on: stone, top: 16.2 },
    { on: quail, kind: "lift" }, { on: fern, top: 14.6 },
  ];
  const height = (p) => HEIGHT.get([...HEIGHT.keys()].find((k) => metres(k, p) < 2));
  const track = [], legs = [];
  let t = 0, m = 0, seed = 7;
  const chance = () => (seed = (seed * 16_807) % 2_147_483_647) / 2_147_483_647 - 0.5;
  const at = (p, h) => {
    const last = track.at(-1), q = round(p);
    if (last) m += metres(last.p, q);
    track.push({ p: q, t, m, h });
  };
  for (const { on, kind = "run", top = null } of plan) {
    const from = height(on.line[0]), to = height(on.line.at(-1)), whole = length(on.line), speed = { lift: 4.6, climb: 0.7, run: 7.5 }[kind];
    let done = 0;
    const leg = { kind, vertical: Math.abs(to - from), top, t0: t, m0: m };
    on.line.forEach((p, i) => {
      const step = i ? metres(on.line[i - 1], p) : 0;
      done += step;
      t += step / speed;
      // A skier is seldom on the middle of the piste, and GPS is a little off.
      const off = i && i + 1 < on.line.length ? (kind === "lift" ? 4 : 14) / M : 0;
      at([p[0] + chance() * off, p[1] + chance() * off], from + (to - from) * done / whole);
    });
    legs.push({ ...leg, t1: t, m1: m });
    t += kind === "run" ? 170 : 40; // the queue; off the chair, or the skins
  }
  return { track, legs, metres: m, seconds: t - 170 };
}

// ---- the Swift fixture ----

function polyline(points) {
  let out = "", last = [0, 0];
  for (const p of points) {
    p.forEach((v, i) => {
      const n = Math.round(v * 1e5), d = n - last[i];
      last[i] = n;
      let x = d < 0 ? ~(d << 1) : d << 1;
      while (x >= 32) { out += String.fromCharCode((32 | (x & 31)) + 63); x >>= 5; }
      out += String.fromCharCode(x + 63);
    });
  }
  return out;
}

export function swift() {
  const { track, legs, metres: total, seconds } = day();
  const time = Array.from({ length: Math.floor(seconds / 15) + 1 }, (_, i) => i * 15);
  const read = (key) => time.map((t) => {
    const i = track.findIndex((q) => q.t >= t), b = track[i] ?? track.at(-1), a = track[i - 1] ?? b;
    return Math.round(a[key] + (b[key] - a[key]) * (b.t > a.t ? (t - a.t) / (b.t - a.t) : 0));
  });
  const wrap = (list, n) => list.reduce((rows, v, i) => (i % n ? rows.at(-1).push(v) : rows.push([v]), rows), []).map((r) => `        ${r.join(", ")},`).join("\n");
  const marks = Array.from({ length: Math.floor(total / 1000) }, (_, i) => {
    const q = track.find((p) => p.m >= (i + 1) * 1000);
    return `[${i + 1}, ${q.p[0]}, ${q.p[1]}]`;
  });
  const sum = (kind, of) => legs.filter((l) => l.kind === kind).reduce((s, l) => s + of(l), 0), took = (l) => Math.round(l.t1) - Math.round(l.t0);
  const num = (v) => (v == null ? "nil" : String(v));
  const rows = legs.map((l, i) => `        demoLeg(${i}, "${l.kind}", ${Math.round(l.t0)}, ${Math.round(l.t1)}, ${l.vertical}, ${Math.round(l.m1 - l.m0)}, ${num(l.top)}, ${(l.m0 / total).toFixed(5)}, ${(l.m1 / total).toFixed(5)}),`);
  return `// Written by scripts/map-pack/demo-ski.mjs: change it there. A made-up ski day
// on made-up pistes. No real person's track.

import Foundation

extension FixtureReads {
    static let skiSeconds = ${Math.round(seconds)}.0
    static let skiMetres = ${Math.round(total)}.0
    static let skiDescent = ${sum("run", (l) => l.vertical)}.0

    static let skiTotals = SkiTotals(
        activityId: "a-ski", descentM: skiDescent, descentSource: "watch", ascentM: ${sum("climb", (l) => l.vertical)}, ascentSource: "climbs",
        runs: ${sum("run", () => 1)}, lifts: ${sum("lift", () => 1)}, climbs: ${sum("climb", () => 1)},
        skiS: ${sum("run", took)}, liftS: ${sum("lift", took)}, climbS: ${sum("climb", took)}, maxSpeedMps: ${Math.max(...legs.map((l) => l.top ?? 0))})

    /// Which leg, what it is, its seconds from the start, metres down or up,
    /// metres along, top speed, and its part of the route.
    static let skiLegs = [
${rows.join("\n")}
    ]

    static let skiKm: [[Double]] = [
${wrap(marks, 4)}
    ]

    /// Every 15 seconds.
    static let skiDistance: [Double] = [
${wrap(read("m"), 20)}
    ]
    static let skiAltitude: [Double] = [
${wrap(read("h"), 24)}
    ]

    static let skiRoute = ${JSON.stringify(polyline(track.map((q) => q.p)))}
}
`;
}

// ---- the region file ----

const varint = (n) => { const out = []; let v = BigInt(n); do { const b = Number(v & 127n); v >>= 7n; out.push(v ? b | 128 : b); } while (v); return out; };
const field = (number, bytes) => [...varint((number << 3) | 2), ...varint(bytes.length), ...bytes];
const text = (s) => [...Buffer.from(s, "utf8")];
const zigzag = (n) => (n << 1) ^ (n >> 31);
const world = ([lat, lon]) => [(lon + 180) / 360, (1 - Math.asinh(Math.tan(lat * Math.PI / 180)) / Math.PI) / 2];
const EXTENT = 4096, OVER = 128;

/** The parts of a line inside the tile and its overlap, whole steps at a time. */
function clip(points) {
  const inside = ([x, y]) => x >= -OVER && y >= -OVER && x <= EXTENT + OVER && y <= EXTENT + OVER;
  const out = [];
  let open = false;
  for (let i = 0; i + 1 < points.length; i += 1) {
    if (inside(points[i]) || inside(points[i + 1])) {
      if (!open) out.push([points[i]]);
      out.at(-1).push(points[i + 1]);
      open = true;
    } else open = false;
  }
  return out;
}

function layer(name, things, z, x, y) {
  const keys = [], values = [], features = [];
  const index = (list, v) => (list.includes(v) ? list.indexOf(v) : list.push(v) - 1);
  for (const { line, ...tags } of things) {
    const points = line.map(world).map(([wx, wy]) => [Math.round((wx * 2 ** z - x) * EXTENT), Math.round((wy * 2 ** z - y) * EXTENT)]);
    const parts = clip(points);
    if (!parts.length) continue;
    const shape = [];
    let last = [0, 0];
    const step = (p) => { shape.push(...varint(zigzag(p[0] - last[0]) >>> 0), ...varint(zigzag(p[1] - last[1]) >>> 0)); last = p; };
    for (const part of parts) {
      const kept = part.filter((p, i) => !i || p[0] !== part[i - 1][0] || p[1] !== part[i - 1][1]);
      if (kept.length < 2) continue;
      shape.push(...varint((1 << 3) | 1));
      step(kept[0]);
      shape.push(...varint(((kept.length - 1) << 3) | 2));
      kept.slice(1).forEach(step);
    }
    if (!shape.length) continue;
    const pairs = Object.entries(tags).flatMap(([k, v]) => [...varint(index(keys, k)), ...varint(index(values, v))]);
    features.push(field(2, [...field(2, pairs), ...varint(3 << 3), 2, ...field(4, shape)]));
  }
  if (!features.length) return [];
  return field(3, [...varint(15 << 3), 2, ...field(1, text(name)), ...features.flat(), ...keys.flatMap((k) => field(3, text(k))),
    ...values.flatMap((v) => field(4, field(1, text(v)))), ...varint(5 << 3), ...varint(EXTENT)]);
}

/** Tiles are numbered zoom by zoom, along a Hilbert curve in each (PMTiles version 3). */
function number(z, x, y) {
  let id = (4 ** z - 1) / 3;
  for (let s = 2 ** z / 2; s >= 1; s /= 2) {
    const rx = x & s ? 1 : 0, ry = y & s ? 1 : 0;
    id += s * s * ((3 * rx) ^ ry);
    if (!ry) {
      if (rx) { x = s - 1 - (x & (s - 1)); y = s - 1 - (y & (s - 1)); }
      [x, y] = [y, x];
    }
  }
  return id;
}

export function pack() {
  const LOW = 9, HIGH = 14, tiles = [];
  const all = [...drawn.lifts, ...drawn.pistes].flatMap((d) => d.line);
  const lats = all.map((p) => p[0]), lons = all.map((p) => p[1]);
  const box = [Math.min(...lons), Math.min(...lats), Math.max(...lons), Math.max(...lats)];
  for (let z = LOW; z <= HIGH; z += 1) {
    const [x0, y0] = world([box[3], box[0]]).map((v) => Math.floor(v * 2 ** z)), [x1, y1] = world([box[1], box[2]]).map((v) => Math.floor(v * 2 ** z));
    for (let x = x0; x <= x1; x += 1) {
      for (let y = y0; y <= y1; y += 1) {
        const bytes = [...layer("lifts", drawn.lifts, z, x, y), ...layer("pistes", drawn.pistes, z, x, y)];
        if (bytes.length) tiles.push({ id: number(z, x, y), data: gzipSync(Buffer.from(bytes)) });
      }
    }
  }
  tiles.sort((a, b) => a.id - b.id);
  const directory = gzipSync(Buffer.from([
    ...varint(tiles.length), ...tiles.flatMap((t, i) => varint(t.id - (i ? tiles[i - 1].id : 0))), ...tiles.flatMap(() => varint(1)),
    ...tiles.flatMap((t) => varint(t.data.length)), ...tiles.flatMap((_, i) => varint(i ? 0 : 1)),
  ]));
  const fields = { lifts: { name: "String", kind: "String" }, pistes: { name: "String", difficulty: "String" } };
  const about = gzipSync(JSON.stringify({ name: "ski", description: "A made-up ski area", type: "overlay", format: "pbf",
    vector_layers: Object.entries(fields).map(([id, f]) => ({ id, description: "", minzoom: LOW, maxzoom: HIGH, fields: f })) }));
  const head = Buffer.alloc(127), data = Buffer.concat(tiles.map((t) => t.data));
  head.write("PMTiles");
  head[7] = 3;
  const start = 127 + directory.length + about.length;
  [127, directory.length, 127 + directory.length, about.length, start, 0, start, data.length, tiles.length, tiles.length, tiles.length]
    .forEach((n, i) => head.writeBigUInt64LE(BigInt(n), 8 + i * 8));
  head.set([1, 2, 2, 1, LOW, HIGH], 96); // clustered, gzip, gzip, vector tiles
  box.forEach((v, i) => head.writeInt32LE(Math.round(v * 1e7), 102 + i * 4));
  head[118] = LOW;
  head.writeInt32LE(Math.round((box[0] + box[2]) / 2 * 1e7), 119);
  head.writeInt32LE(Math.round((box[1] + box[3]) / 2 * 1e7), 123);
  return Buffer.concat([head, directory, about, data]);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(PACK, pack());
  writeFileSync(SWIFT, swift());
}
