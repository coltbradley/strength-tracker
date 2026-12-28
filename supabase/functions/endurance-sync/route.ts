// GPS route geometry (ST-178), as the owner decided in ST-177 (docs/decisions.md
// 2026-12-09): one simplified route per activity, owner-only, start and end
// trimmed for privacy, never sent to the coach or any model.
//
// Pure. A stored file's bytes become its positioned track (trackFromFile), and
// the track becomes what activity_routes stores (deriveRoute). Nothing here
// touches the database: ingest.ts writes the row (writeRoute, backfillRoutes).
//
// THE TRIM. Every point within the radius of the track's first point or of its
// last point is dropped, wherever in the activity it falls, and the line is
// broken there (a new segment) rather than drawn across the circle: a loop
// that passes the front door mid-run hides that pass too. A fragment shorter
// than MIN_SEGMENT_M between hidden stretches is dropped as well: it is GPS
// jitter at the circle's edge and would only trace the circle. The trim runs
// on the full-resolution track, before simplifying, so no stored point is
// inside a circle (a simplified chord between two kept points may cross one).
// The radius is never below MIN_PRIVACY_RADIUS_M: deriveRoute refuses a
// smaller one, as the table's check does.
//
// SIMPLIFYING. Douglas-Peucker ranks every point by the deviation at which it
// would be kept (a child never outranks its parent), piece by piece so that the
// cost is bounded whatever the file. Every point that moves the line by
// TOLERANCE_M or more is kept, and every segment's two ends: no count that a
// real day meets. MAX_ROUTE_POINTS is for a damaged file, and keeps the most
// significant ones.
//
// STORED. Each segment as an encoded polyline (Google's algorithm, precision 5:
// 1e-5 degree steps, about a metre: finer than the watch knows where it is),
// the same line again with few points for lists and maps of many activities
// (light_segments: of the stored points, so trimmed alike), the bounding box,
// and where each whole kilometre from the TRUE start falls (the file's own
// distance when every point has one, else summed along the track), kept only
// on a stretch that is drawn. A ski day keeps its legs' ends too
// (deriveSkiRoute, ski.ts). No row (null) when the file has no GPS or
// nothing is left after the trim: an empty route is never stored.
import { Decoder, Stream } from "@garmin/fitsdk";
import { attr, blocks, detectFormat, haversine, ParseError, tag } from "./parse.ts";

/**
 * Bump when the derivation changes; the backfill re-derives every row that is
 * not at its sport's version. The two never share a number, so a sport the
 * owner corrects to or from skiing re-derives too.
 */
export const ROUTE_VERSION = 3;
export const SKI_ROUTE_VERSION = 4;
/** user_config.route_privacy_radius_m's default (20261209270000). */
export const DEFAULT_PRIVACY_RADIUS_M = 200;
/** user_config.route_privacy_radius_m and activity_routes.trim_radius_m bounds. */
export const MIN_PRIVACY_RADIUS_M = 100;
export const MAX_PRIVACY_RADIUS_M = 2000;
/**
 * For damaged or absurd files only: a wandering 100-mile run of 30 hours at a
 * point a second keeps under half of this. activity_routes.point_count's bound; a point
 * costs at most six characters until two of them are 18 km apart, which is its
 * segments' 300 kB.
 */
export const MAX_ROUTE_POINTS = 50_000;
/** The light line's: what a phone-width map can show. At most 3 kB; its bound is 20 kB. */
export const MAX_LIGHT_POINTS = 500;
/** activity_routes.segments' cardinality bound. */
export const MAX_SEGMENTS = 50;
/**
 * A point that moves the line by less than this is GPS noise, not shape: a
 * watch is a metre or more off from one second to the next, and precision 5
 * moves a point by up to 0.79 m.
 */
export const TOLERANCE_M = 1;
/** The same for the light line. */
export const LIGHT_TOLERANCE_M = 2;
/** A stretch between hidden ones shorter than this is dropped (above). */
export const MIN_SEGMENT_M = 50;
/**
 * The most points ranked together. Douglas-Peucker is quadratic at worst (a
 * zigzag splits one point at a time), so a long track is cut into pieces of
 * this many, each keeping its two ends: at worst half of this many steps a
 * point, whatever the file, for one more stored point in each thousand.
 */
export const MAX_DP_INPUT = 1_000;
/** Points ranked in all: 55 hours at one a second. A longer track is thinned evenly first. */
export const MAX_TRACK_POINTS = 200_000;
/**
 * A file's own distance past this (10,000 km) is damage, not an activity: the
 * track is measured instead. Kilometre markers are never looked for past it,
 * so the work is bounded by distance as well as by how many are drawn.
 */
export const MAX_DISTANCE_M = 10_000_000;
/** activity_routes.km_markers' length bound. */
export const MAX_KM_MARKERS = 1000;
/** The most rounding to 1e-5 degrees moves a point (0.79 m at worst), rounded up. */
export const ROUNDING_SLACK_M = 1;

export interface TrackPoint {
  lat: number;
  lon: number;
  /** Metres from the activity's start as the file measured it, or null. */
  dist: number | null;
  /**
   * GPX track segment. A new one follows a loss of signal, so the line breaks
   * there and the gap is never measured. FIT and TCX have none.
   */
  seg?: number;
  /** When, in ms. Only a ski day's track has it: its legs are placed by time. */
  t?: number;
}

/** What activity_routes stores, less the activity, its owner and the file's hash. */
export interface RouteGeometry {
  segments: string[];
  /** The same line with few points. */
  light_segments: string[];
  point_count: number;
  min_lat: number;
  max_lat: number;
  min_lon: number;
  max_lon: number;
  /** [km, lat, lon] */
  km_markers: [number, number, number][];
  source_points: number;
  trim_radius_m: number;
  derivation_version: number;
}

// ------------------------------------------------------------- reading

/** A coordinate the file really gave: finite, in range, and not the 0,0 a watch writes before a fix. */
function position(lat: number | null, lon: number | null): { lat: number; lon: number } | null {
  if (lat === null || lon === null || !Number.isFinite(lat) || !Number.isFinite(lon)) return null;
  if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
  if (lat === 0 && lon === 0) return null;
  return { lat, lon };
}

/** A number from XML text; empty is absent, never 0 (Number("") is 0). */
function xmlNumber(s: string | null): number | null {
  if (s === null || s.trim() === "") return null;
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}

/** Semicircles (FIT's sint32 angle) to degrees. */
const SEMICIRCLE_DEG = 180 / 2 ** 31;

export type RawMessages = Record<string, Record<string, unknown>[] | undefined>;

/** A FIT file's messages with scales applied and nothing else: dates and type names stay numbers. */
export function rawFit(bytes: Uint8Array): RawMessages {
  const whole = bytes.buffer instanceof ArrayBuffer && bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength;
  const stream = Stream.fromArrayBuffer(whole ? bytes.buffer as ArrayBuffer : bytes.slice().buffer);
  if (!Decoder.isFIT(stream)) throw new ParseError("not a FIT file");
  const decoder = new Decoder(stream);
  if (!decoder.checkIntegrity()) throw new ParseError("FIT file failed its integrity check (CRC or size)");
  // Positions and distance only: no component expansion or type names, a
  // quarter of parse.ts's decode.
  const { messages, errors } = decoder.read({
    applyScaleAndOffset: true,
    expandSubFields: false,
    expandComponents: false,
    convertTypesToStrings: false,
    convertDateTimesToDates: false,
    mergeHeartRates: false,
  });
  if (errors.length > 0) throw new ParseError(`FIT decode: ${String((errors[0] as Error)?.message ?? errors[0])}`);
  return messages as RawMessages;
}

/** Where a FIT record was taken, or null. */
export function fitPosition(r: Record<string, unknown>): { lat: number; lon: number } | null {
  const lat = typeof r.positionLat === "number" ? r.positionLat * SEMICIRCLE_DEG : null;
  const lon = typeof r.positionLong === "number" ? r.positionLong * SEMICIRCLE_DEG : null;
  return position(lat, lon);
}

function fitTrack(bytes: Uint8Array): TrackPoint[] {
  const out: TrackPoint[] = [];
  for (const r of rawFit(bytes).recordMesgs ?? []) {
    const p = fitPosition(r);
    if (!p) continue;
    const d = typeof r.distance === "number" && Number.isFinite(r.distance) && r.distance >= 0 ? r.distance : null;
    out.push({ ...p, dist: d });
  }
  return out;
}

/** Every <trkpt> in file order. A point needs no <time>: a drawn GPX has none. */
export function gpxTrack(text: string): TrackPoint[] {
  const out: TrackPoint[] = [];
  const segs = blocks(text, "trkseg");
  (segs.length > 0 ? segs.map((s) => s.body) : [text]).forEach((body, seg) => {
    for (const p of blocks(body, "trkpt")) {
      const pos = position(xmlNumber(attr(p.attrs, "lat")), xmlNumber(attr(p.attrs, "lon")));
      if (pos) out.push({ ...pos, dist: null, seg });
    }
  });
  return out;
}

/** Every <Trackpoint> with a <Position>, in file order, with its DistanceMeters. */
export function tcxTrack(text: string): TrackPoint[] {
  const out: TrackPoint[] = [];
  for (const tp of blocks(text, "Trackpoint")) {
    const where = tag(tp.body, "Position");
    if (where === null) continue;
    const pos = position(xmlNumber(tag(where, "LatitudeDegrees")), xmlNumber(tag(where, "LongitudeDegrees")));
    if (!pos) continue;
    const d = xmlNumber(tag(tp.body, "DistanceMeters"));
    out.push({ ...pos, dist: d !== null && d >= 0 ? d : null });
  }
  return out;
}

/** The positioned points of a stored FIT, GPX or TCX, in file order. None is []. */
export function trackFromFile(name: string, bytes: Uint8Array): TrackPoint[] {
  const fmt = detectFormat(name, bytes);
  if (fmt === "fit") return fitTrack(bytes);
  if (fmt === "gpx") return gpxTrack(new TextDecoder().decode(bytes));
  if (fmt === "tcx") return tcxTrack(new TextDecoder().decode(bytes));
  throw new ParseError(`${name}: not a FIT, GPX or TCX file`);
}

// ------------------------------------------------------------- geometry

const metres = (a: TrackPoint, b: TrackPoint) => haversine([a.lat, a.lon], [b.lat, b.lon]);
const round5 = (v: number) => Math.round(v * 1e5) / 1e5;

/** Squared distance from (px, py) to the segment (ax, ay)-(bx, by), in the same units. */
function toSegment2(px: number, py: number, ax: number, ay: number, bx: number, by: number): number {
  const dx = bx - ax;
  const dy = by - ay;
  const len2 = dx * dx + dy * dy;
  const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2));
  const x = px - (ax + t * dx);
  const y = py - (ay + t * dy);
  return x * x + y * y;
}

/**
 * Douglas-Peucker as ranks: rank[i] is the tolerance at which point i would
 * still be kept, capped by its parent's so a child never outranks it. The
 * ends are Infinity. Below `floor` nothing is told apart: such points rank 0.
 * Iterative: a long track never recurses.
 */
export function dpRanks(xs: number[], ys: number[], floor = 0): Float64Array {
  const n = xs.length;
  const rank = new Float64Array(n);
  if (n === 0) return rank;
  rank[0] = Infinity;
  rank[n - 1] = Infinity;
  const stack: [number, number, number][] = [[0, n - 1, Infinity]];
  while (stack.length > 0) {
    const [a, b, cap] = stack.pop()!;
    if (b - a < 2) continue;
    let best = a + 1;
    let bestD = -1;
    for (let i = a + 1; i < b; i++) {
      const d = toSegment2(xs[i], ys[i], xs[a], ys[a], xs[b], ys[b]);
      if (d > bestD) {
        bestD = d;
        best = i;
      }
    }
    const r = Math.min(Math.sqrt(bestD), cap);
    if (r < floor) continue;
    rank[best] = r;
    stack.push([a, best, r], [best, b, r]);
  }
  return rank;
}

/** Google's encoded polyline, precision 5, for already-rounded points. */
export function encodePolyline(points: { lat: number; lon: number }[]): string {
  let out = "";
  let pLat = 0;
  let pLon = 0;
  const one = (v: number) => {
    let s = v < 0 ? ~(v << 1) : v << 1;
    let chunk = "";
    while (s >= 0x20) {
      chunk += String.fromCharCode((0x20 | (s & 0x1f)) + 63);
      s >>>= 5;
    }
    return chunk + String.fromCharCode(s + 63);
  };
  for (const p of points) {
    const lat = Math.round(p.lat * 1e5);
    const lon = Math.round(p.lon * 1e5);
    out += one(lat - pLat) + one(lon - pLon);
    pLat = lat;
    pLon = lon;
  }
  return out;
}

/** The inverse of encodePolyline (what a map client does; the tests use it). */
export function decodePolyline(s: string): { lat: number; lon: number }[] {
  const out: { lat: number; lon: number }[] = [];
  let i = 0;
  let lat = 0;
  let lon = 0;
  const one = (): number => {
    let shift = 0;
    let result = 0;
    let b: number;
    do {
      if (i >= s.length) throw new Error("truncated polyline");
      b = s.charCodeAt(i++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    return result & 1 ? ~(result >> 1) : result >> 1;
  };
  while (i < s.length) {
    lat += one();
    lon += one();
    out.push({ lat: lat / 1e5, lon: lon / 1e5 });
  }
  return out;
}

/** The signal was lost between these two consecutive points. */
const gap = (a: TrackPoint, b: TrackPoint) => a.seg !== b.seg;

/**
 * Metres from the start along the track: the file's own when every point has
 * one, it never falls and it is a distance an activity can cover. Otherwise
 * measured, a gap between GPX segments counting nothing (as parse.ts does).
 */
function cumulative(track: TrackPoint[]): number[] {
  const own = track.every((p, i) => p.dist !== null && (i === 0 || p.dist >= track[i - 1].dist!)) &&
    track[track.length - 1].dist! <= MAX_DISTANCE_M;
  if (own) return track.map((p) => p.dist!);
  const out = [0];
  for (let i = 1; i < track.length; i++) out.push(out[i - 1] + (gap(track[i - 1], track[i]) ? 0 : metres(track[i - 1], track[i])));
  return out;
}

/**
 * The route activity_routes stores for this track, trimmed by `radiusM`
 * around its first and last point, or null when nothing is left to draw (no
 * GPS, or every point hidden). A radius outside the column's bounds throws.
 */
export function deriveRoute(track: TrackPoint[], radiusM: number): RouteGeometry | null {
  return derive(track, radiusM, ROUTE_VERSION, []).route;
}

/** A stretch of the stored route, 0 to 1 along the length of its segments (gaps between them count nothing). */
export interface Placed {
  start: number;
  end: number;
}

/**
 * A ski day's route, and where on it each leg lies. `legs` are [from, to] in
 * ms, in order and apart; the track's points carry `t`. A leg's first and last
 * DRAWN points are always kept, so its ends survive simplifying, and each leg
 * is ranked by itself, so a straight lift never costs a run its turns. A leg
 * none of which is drawn is null. The trim is the same as for every route.
 */
export function deriveSkiRoute(
  track: TrackPoint[],
  radiusM: number,
  legs: [number, number][],
): { route: RouteGeometry | null; placed: (Placed | null)[] } {
  return derive(track, radiusM, SKI_ROUTE_VERSION, legs);
}

/** The stored lines again with at most MAX_LIGHT_POINTS points, the most significant ones. */
function light(lines: { lat: number; lon: number }[][]): string[] {
  const k = Math.cos((lines[0][0].lat * Math.PI) / 180);
  const perDegree = (6371008.8 * Math.PI) / 180;
  const ranks = lines.map((line) => {
    const rank = new Float64Array(line.length);
    for (let from = 0; from < line.length - 1; from += MAX_DP_INPUT - 1) {
      const piece = line.slice(from, from + MAX_DP_INPUT);
      rank.set(dpRanks(piece.map((p) => p.lon * k * perDegree), piece.map((p) => p.lat * perDegree), LIGHT_TOLERANCE_M), from);
    }
    return rank;
  });
  const all = ranks.flatMap((r) => [...r]).filter((r) => r >= LIGHT_TOLERANCE_M).sort((a, b) => b - a);
  const least = all.length > MAX_LIGHT_POINTS ? all[MAX_LIGHT_POINTS - 1] : LIGHT_TOLERANCE_M;
  let left = MAX_LIGHT_POINTS - all.filter((r) => r > least).length;
  return lines.map((line, i) => encodePolyline(line.filter((_, j) => ranks[i][j] > least || (ranks[i][j] === least && left-- > 0))));
}

function derive(
  track: TrackPoint[],
  radiusM: number,
  version: number,
  legs: [number, number][],
): { route: RouteGeometry | null; placed: (Placed | null)[] } {
  const nothing = { route: null, placed: legs.map(() => null) };
  if (!Number.isInteger(radiusM) || radiusM < MIN_PRIVACY_RADIUS_M || radiusM > MAX_PRIVACY_RADIUS_M) {
    throw new RangeError(`privacy radius ${radiusM} m is outside ${MIN_PRIVACY_RADIUS_M}..${MAX_PRIVACY_RADIUS_M} m`);
  }
  const pts = track.filter((p) => position(p.lat, p.lon) !== null);
  if (pts.length < 2) return nothing;
  const first = pts[0];
  const last = pts[pts.length - 1];
  // Rounding to 1e-5 degrees moves a point by under a metre, so the circles
  // are a metre wider than the radius: no STORED point is inside the radius.
  const reach = radiusM + ROUNDING_SLACK_M;
  const hidden = (p: TrackPoint) => metres(p, first) <= reach || metres(p, last) <= reach;

  // 1. The trim: runs of consecutive points outside both circles, each within
  // one GPX segment.
  let runs: { from: number; to: number; length: number }[] = [];
  let start = -1;
  const close = (end: number) => {
    if (start < 0) return;
    let length = 0;
    for (let i = start + 1; i <= end; i++) length += metres(pts[i - 1], pts[i]);
    runs.push({ from: start, to: end, length });
    start = -1;
  };
  for (let i = 0; i < pts.length; i++) {
    if (i > 0 && gap(pts[i - 1], pts[i])) close(i - 1);
    if (hidden(pts[i])) close(i - 1);
    else if (start < 0) start = i;
  }
  close(pts.length - 1);
  runs = runs.filter((r) => r.to > r.from && r.length >= MIN_SEGMENT_M);
  if (runs.length > MAX_SEGMENTS) {
    const keep = new Set([...runs].sort((a, b) => b.length - a.length || a.from - b.from).slice(0, MAX_SEGMENTS));
    runs = runs.filter((r) => keep.has(r));
  }
  if (runs.length === 0) return nothing;

  // Each leg's first and last point on a stretch that is kept.
  const ends: ([number, number] | null)[] = legs.map(([from, to]) => {
    let a = -1;
    let b = -1;
    for (const r of runs) {
      for (let i = r.from; i <= r.to; i++) {
        const t = pts[i].t;
        if (t === undefined || t < from || t > to) continue;
        if (a < 0) a = i;
        b = i;
      }
    }
    return a < b ? [a, b] : null;
  });
  const cuts = new Set(ends.flatMap((e) => e ?? []));

  // 2. Rank, on a local metric projection. A run of points is cut at the legs'
  // ends and after every MAX_DP_INPUT, and every piece keeps both of its ends.
  const total = runs.reduce((n, r) => n + r.to - r.from + 1, 0);
  const stride = Math.max(1, Math.ceil(total / MAX_TRACK_POINTS));
  let latSum = 0;
  for (const r of runs) for (let i = r.from; i <= r.to; i++) latSum += pts[i].lat;
  const cosLat = Math.cos(((latSum / total) * Math.PI) / 180);
  const R = 6371008.8;
  const toRad = Math.PI / 180;
  const ranked: { seg: number; idx: number; rank: number }[] = [];
  runs.forEach((r, seg) => {
    let from = r.from;
    for (let to = r.from + 1; to <= r.to; to++) {
      if (to !== r.to && !cuts.has(to) && to - from < (MAX_DP_INPUT - 1) * stride) continue;
      const idx: number[] = [];
      for (let i = from; i <= to; i++) if ((i - from) % stride === 0 || i === to) idx.push(i);
      const xs = idx.map((i) => R * pts[i].lon * toRad * cosLat);
      const ys = idx.map((i) => R * pts[i].lat * toRad);
      const rank = dpRanks(xs, ys, TOLERANCE_M);
      // The point two pieces share is ranked once.
      idx.forEach((i, k) => (k > 0 || from === r.from) && ranked.push({ seg, idx: i, rank: rank[k] }));
      from = to;
    }
  });

  // 3. Keep every segment's ends, then the most significant points.
  let kept = ranked.filter((p) => p.rank >= TOLERANCE_M);
  if (kept.length > MAX_ROUTE_POINTS) {
    kept = kept.sort((a, b) => b.rank - a.rank || a.seg - b.seg || a.idx - b.idx)
      .slice(0, MAX_ROUTE_POINTS).sort((a, b) => a.seg - b.seg || a.idx - b.idx);
  }

  // 4. Round, drop a point that rounds onto the one before it, encode.
  const segments: string[] = [];
  const lines: { lat: number; lon: number }[][] = [];
  /** The runs that became a segment: markers go only where a line is drawn. */
  const drawnRuns: number[] = [];
  let pointCount = 0;
  /** Metres along the stored line, and where each kept point falls on it. */
  let drawnM = 0;
  const along = new Map<number, number>();
  let minLat = Infinity, maxLat = -Infinity, minLon = Infinity, maxLon = -Infinity;
  for (let seg = 0; seg < runs.length; seg++) {
    const line: { lat: number; lon: number }[] = [];
    let length = 0;
    const here: [number, number][] = [];
    for (const k of kept) {
      if (k.seg !== seg) continue;
      const p = { lat: round5(pts[k.idx].lat), lon: round5(pts[k.idx].lon) };
      const prev = line[line.length - 1];
      const moved = prev ? haversine([prev.lat, prev.lon], [p.lat, p.lon]) : 0;
      length += moved;
      here.push([k.idx, drawnM + length]);
      if (prev && prev.lat === p.lat && prev.lon === p.lon) continue;
      line.push(p);
    }
    if (line.length < 2) continue;
    drawnM += length;
    for (const [idx, m] of here) along.set(idx, m);
    drawnRuns.push(seg);
    segments.push(encodePolyline(line));
    lines.push(line);
    pointCount += line.length;
    for (const p of line) {
      minLat = Math.min(minLat, p.lat);
      maxLat = Math.max(maxLat, p.lat);
      minLon = Math.min(minLon, p.lon);
      maxLon = Math.max(maxLon, p.lon);
    }
  }
  if (segments.length === 0) return nothing;
  const fraction = (idx: number) => Math.round((along.get(idx)! / drawnM) * 1e6) / 1e6;
  const placed = ends.map((e) => {
    if (e === null || !along.has(e[0]) || !along.has(e[1])) return null;
    const [start, end] = [fraction(e[0]), fraction(e[1])];
    return start < end ? { start, end } : null;
  });

  // 5. Kilometre markers, from the true start, only on a drawn stretch.
  const cum = cumulative(pts);
  const drawn = new Int32Array(pts.length).fill(-1);
  for (const seg of drawnRuns) drawn.fill(seg, runs[seg].from, runs[seg].to + 1);
  const markers: [number, number, number][] = [];
  const end = Math.min(cum[cum.length - 1], MAX_DISTANCE_M);
  let i = 1;
  for (let km = 1; markers.length < MAX_KM_MARKERS && km * 1000 <= end; km++) {
    const at = km * 1000;
    while (i < cum.length && cum[i] < at) i++;
    if (i >= cum.length) break;
    if (cum[i - 1] > at || drawn[i - 1] < 0 || drawn[i - 1] !== drawn[i]) continue;
    const span = cum[i] - cum[i - 1];
    const f = span > 0 ? (at - cum[i - 1]) / span : 0;
    const p: TrackPoint = {
      lat: pts[i - 1].lat + f * (pts[i].lat - pts[i - 1].lat),
      lon: pts[i - 1].lon + f * (pts[i].lon - pts[i - 1].lon),
      dist: null,
    };
    if (hidden(p)) continue;
    markers.push([km, round5(p.lat), round5(p.lon)]);
  }

  const route = {
    segments,
    light_segments: light(lines),
    point_count: pointCount,
    min_lat: minLat,
    max_lat: maxLat,
    min_lon: minLon,
    max_lon: maxLon,
    km_markers: markers,
    source_points: pts.length,
    trim_radius_m: radiusM,
    derivation_version: version,
  };
  return { route, placed };
}
