// FIT course encoder (ST-115). A route (GPX points with elevation) plus course
// points (aid stations, water, summits, waypoints) -> the bytes of a `.fit`
// course file (FIT file type 6) that a Garmin watch lists under Navigation >
// Courses, with an elevation plot and ClimbPro.
//
// Layout mirrors the course files Garmin Connect writes to the owner's Fenix
// (read back over USB, 2026-12-07): file_id, course, lap, timer start event,
// course points, records (position, enhanced_altitude, distance, time), timer
// stop event; course capabilities 3 (processed | valid). Record times are virtual: from the pace plan when
// a goal time is given (so they carry the planned split times), otherwise a
// constant pace.
//
// Pure: no I/O. Zero dependencies so the Mac app can port it line for line.
import { MANUFACTURER_DEVELOPMENT, Writer, serialFor, toFitTime, toSemicircles } from './fit-writer.mjs';

export class CourseError extends Error {}

const FILE_TYPE_COURSE = 6;
const SPORT_RUNNING = 1;
export const SUB_SPORT = { generic: 0, trail: 3, street: 2, track: 4 };
// course_capabilities: processed | valid, as Garmin Connect's course service writes
const CAPABILITIES = 0x03;
const EVENT_TIMER = 0;
const EVENT_TYPE_START = 0;
const EVENT_TYPE_STOP_DISABLE_ALL = 9;
export const MAX_COURSE_POINT_NAME = 15; // conservative; device display limit unverified
const MAX_NAME_BYTES = 50;
const DEFAULT_MAX_RECORDS = 10_000;
const WAYPOINT_MAX_OFF_ROUTE_M = 250;
const EARTH_R = 6371008.8;

// FIT SDK profile `course_point` values used here.
export const COURSE_POINT = {
  generic: 0, summit: 1, valley: 2, water: 3, food: 4, danger: 5, first_aid: 9,
  campsite: 27, aid_station: 28, rest_area: 29, general_distance: 30, energy_gel: 32,
  sports_drink: 33, mile_marker: 34, checkpoint: 35, shelter: 36, overlook: 38,
  toilet: 39, crossing: 47, transition: 49, info: 53,
};

const TYPE_WORDS = [
  [/aid|feed|ravito/i, 'aid_station'],
  [/water|drink/i, 'water'],
  [/food/i, 'food'],
  [/summit|peak|top/i, 'summit'],
  [/valley/i, 'valley'],
  [/first.?aid|medic/i, 'first_aid'],
  [/danger|hazard/i, 'danger'],
  [/check.?point|cp\b|timing/i, 'checkpoint'],
  [/toilet|restroom|wc\b/i, 'toilet'],
  [/shelter|hut/i, 'shelter'],
  [/camp/i, 'campsite'],
  [/overlook|view/i, 'overlook'],
  [/crossing/i, 'crossing'],
];

/** Course point type for a waypoint: explicit type name, else GPX <type>/<sym>/<name> words. */
export function courseTypeFor(wpt) {
  if (wpt.type && wpt.type in COURSE_POINT) return wpt.type;
  for (const text of [wpt.type, wpt.sym, wpt.name]) {
    if (!text) continue;
    for (const [re, t] of TYPE_WORDS) if (re.test(text)) return t;
  }
  return 'generic';
}

function haversine(a, b) {
  const r = Math.PI / 180;
  const dLat = (b.lat - a.lat) * r;
  const dLon = (b.lon - a.lon) * r;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_R * Math.asin(Math.min(1, Math.sqrt(h)));
}

function fail(msg) {
  throw new CourseError(msg);
}

/** Cumulative distance (m) along points, and elevation with gaps filled. */
export function profileOf(points) {
  if (!Array.isArray(points) || points.length < 2) fail('a course needs at least 2 points');
  const dist = [0];
  for (let i = 1; i < points.length; i++) dist.push(dist[i - 1] + haversine(points[i - 1], points[i]));
  const known = points.map((p) => (Number.isFinite(p.ele) ? p.ele : null));
  const hasEle = known.some((e) => e != null);
  let ele = null;
  if (hasEle) {
    ele = known.slice();
    // Fill gaps by linear interpolation along distance; ends take the nearest value.
    let last = -1;
    for (let i = 0; i < ele.length; i++) {
      if (ele[i] == null) continue;
      if (last === -1) for (let j = 0; j < i; j++) ele[j] = ele[i];
      else for (let j = last + 1; j < i; j++) ele[j] = ele[last] + ((dist[j] - dist[last]) / (dist[i] - dist[last] || 1)) * (ele[i] - ele[last]);
      last = i;
    }
    for (let j = last + 1; j < ele.length; j++) ele[j] = ele[last];
  }
  return { dist, ele, filledElevation: hasEle ? known.filter((e) => e == null).length : 0 };
}

/** Climb totals with a hysteresis so GPS noise is not counted as climbing. */
export function ascentDescent(ele, threshold = 3) {
  if (!ele) return { ascent: null, descent: null };
  let ascent = 0;
  let descent = 0;
  let ref = ele[0];
  for (const e of ele) {
    if (e - ref >= threshold) {
      ascent += e - ref;
      ref = e;
    } else if (ref - e >= threshold) {
      descent += ref - e;
      ref = e;
    }
  }
  return { ascent: Math.round(ascent), descent: Math.round(descent) };
}

function locateAt(points, dist, d) {
  let i = dist.findIndex((x) => x >= d);
  if (i <= 0) return { ...points[Math.max(0, i)], distance: Math.max(0, d) };
  const t = (d - dist[i - 1]) / (dist[i] - dist[i - 1] || 1);
  return {
    lat: points[i - 1].lat + t * (points[i].lat - points[i - 1].lat),
    lon: points[i - 1].lon + t * (points[i].lon - points[i - 1].lon),
    distance: d,
  };
}

function nearest(points, dist, wpt) {
  let best = { off: Infinity, i: 0 };
  for (let i = 0; i < points.length; i++) {
    const off = haversine(points[i], wpt);
    if (off < best.off) best = { off, i };
  }
  return { ...points[best.i], distance: dist[best.i], off: best.off };
}

function altitudeRaw(m) {
  // enhanced_altitude: uint32, scale 5, offset 500. Refuse what no course needs.
  if (!(m >= -500 && m <= 9000)) fail(`elevation ${m} m is outside -500 to 9000 m`);
  return Math.round((m + 500) * 5);
}

/**
 * Build a course.
 * @param route {name, points: [{lat, lon, ele}], waypoints?: [{lat?, lon?, distance_m?, name, type?, sym?}]}
 * @param opts {timeCreated?: Date, timeAt?: (m) => s, paceSecPerKm = 420,
 *              subSport = 'generic', maxRecords = 10000, extraPoints?: [...]}
 * @returns {bytes, summary}
 */
export function encodeCourse(route, opts = {}) {
  const name = route?.name;
  if (typeof name !== 'string' || name.trim() === '') fail('course name is required');
  if (new TextEncoder().encode(name).length > MAX_NAME_BYTES) fail(`course name is longer than ${MAX_NAME_BYTES} bytes`);
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f]/.test(name)) fail('course name contains control characters');
  const points = route.points;
  const { dist, ele, filledElevation } = profileOf(points);
  const total = dist[dist.length - 1];
  if (total < 10) fail('course is shorter than 10 m');
  const subSport = opts.subSport ?? 'generic';
  if (!(subSport in SUB_SPORT)) fail(`sub sport must be one of ${Object.keys(SUB_SPORT).join(', ')}`);

  const pace = opts.paceSecPerKm ?? 420;
  const timeAt = opts.timeAt ?? ((d) => (d / 1000) * pace);
  const start = toFitTime(opts.timeCreated ?? new Date());
  const at = (d) => start + Math.round(timeAt(d));

  // Thin to at most maxRecords points, keeping the first and last; distances
  // stay the true along-route values of the full GPX.
  const maxRecords = opts.maxRecords ?? DEFAULT_MAX_RECORDS;
  const spacing = Math.max(0, total / (maxRecords - 1));
  const keep = [0];
  for (let i = 1; i < points.length - 1; i++) if (dist[i] - dist[keep[keep.length - 1]] >= spacing) keep.push(i);
  keep.push(points.length - 1);
  if (keep.length > maxRecords) fail(`course still has ${keep.length} points after thinning (max ${maxRecords})`);

  const records = keep.map((i) => ({
    timestamp: at(dist[i]),
    position_lat: toSemicircles(points[i].lat),
    position_long: toSemicircles(points[i].lon),
    enhanced_altitude: ele ? altitudeRaw(ele[i]) : null,
    distance: Math.round(dist[i] * 100),
  }));
  for (let k = 1; k < records.length; k++) {
    if (records[k].timestamp < records[k - 1].timestamp) fail('planned times go backwards along the course');
  }

  const warnings = [];
  if (filledElevation) warnings.push(`${filledElevation} points had no elevation; filled by interpolation`);
  if (!ele) warnings.push('the GPX has no elevation: no elevation plot or ClimbPro on the watch');

  const cps = [];
  for (const [n, w] of [...(route.waypoints ?? []), ...(opts.extraPoints ?? [])].entries()) {
    const label = w.name ?? `Point ${n + 1}`;
    let pos;
    if (w.distance_m != null) {
      if (!Number.isFinite(w.distance_m) || w.distance_m < 0 || w.distance_m > total + 1) {
        fail(`course point "${label}" is at ${w.distance_m} m, outside the course (0 to ${Math.round(total)} m)`);
      }
      pos = locateAt(points, dist, Math.min(w.distance_m, total));
    } else {
      if (!Number.isFinite(w.lat) || !Number.isFinite(w.lon)) fail(`course point "${label}" needs lat/lon or distance_m`);
      pos = nearest(points, dist, w);
      if (pos.off > WAYPOINT_MAX_OFF_ROUTE_M) {
        fail(`course point "${label}" is ${Math.round(pos.off)} m from the route (max ${WAYPOINT_MAX_OFF_ROUTE_M}); give distance_m instead`);
      }
    }
    let cpName = label.replace(/[\u0000-\u001f\u007f]/g, ' ').trim() || 'Point';
    if ([...cpName].length > MAX_COURSE_POINT_NAME) {
      const short = [...cpName].slice(0, MAX_COURSE_POINT_NAME).join('').trim();
      warnings.push(`course point "${cpName}" shortened to "${short}"`);
      cpName = short;
    }
    cps.push({
      distance: Math.round(pos.distance * 100),
      position_lat: toSemicircles(pos.lat),
      position_long: toSemicircles(pos.lon),
      type: COURSE_POINT[courseTypeFor(w)],
      name: cpName,
    });
  }
  cps.sort((a, b) => a.distance - b.distance);
  cps.forEach((c, i) => {
    c.message_index = i;
    c.timestamp = at(c.distance / 100);
  });

  const { ascent, descent } = ascentDescent(ele);
  const first = records[0];
  const last = records[records.length - 1];
  const lap = {
    timestamp: last.timestamp,
    start_time: first.timestamp,
    start_position_lat: first.position_lat,
    start_position_long: first.position_long,
    end_position_lat: last.position_lat,
    end_position_long: last.position_long,
    total_elapsed_time: (last.timestamp - first.timestamp) * 1000,
    total_timer_time: (last.timestamp - first.timestamp) * 1000,
    total_distance: last.distance,
    total_ascent: ascent,
    total_descent: descent,
  };

  const w = new Writer();
  w.message(FILE_ID, {
    type: FILE_TYPE_COURSE, manufacturer: MANUFACTURER_DEVELOPMENT, product: 0,
    serial_number: serialFor(name, start), time_created: start,
  });
  w.message(COURSE, { name, sport: SPORT_RUNNING, sub_sport: SUB_SPORT[subSport], capabilities: CAPABILITIES });
  w.message(LAP, lap);
  w.message(EVENT, { timestamp: first.timestamp, event: EVENT_TIMER, event_type: EVENT_TYPE_START, event_group: 0 });
  for (const c of cps) w.message(COURSE_POINT_MSG, c);
  for (const r of records) w.message(RECORD, r);
  w.message(EVENT, { timestamp: last.timestamp, event: EVENT_TIMER, event_type: EVENT_TYPE_STOP_DISABLE_ALL, event_group: 0 });

  return {
    bytes: w.bytes(),
    summary: {
      name,
      sub_sport: subSport,
      distance_m: total,
      ascent_m: ascent,
      descent_m: descent,
      gpx_points: points.length,
      records,
      course_points: cps,
      lap,
      warnings,
    },
  };
}

const FILE_ID = [0, [
  [0, 'type', 'enum'], [1, 'manufacturer', 'uint16'], [2, 'product', 'uint16'],
  [3, 'serial_number', 'uint32z'], [4, 'time_created', 'uint32'],
]];
const COURSE = [31, [[5, 'name', 'string'], [4, 'sport', 'enum'], [7, 'sub_sport', 'enum'], [6, 'capabilities', 'uint32z']]];
const LAP = [19, [
  [253, 'timestamp', 'uint32'], [2, 'start_time', 'uint32'],
  [3, 'start_position_lat', 'sint32'], [4, 'start_position_long', 'sint32'],
  [5, 'end_position_lat', 'sint32'], [6, 'end_position_long', 'sint32'],
  [7, 'total_elapsed_time', 'uint32'], [8, 'total_timer_time', 'uint32'],
  [9, 'total_distance', 'uint32'], [21, 'total_ascent', 'uint16'], [22, 'total_descent', 'uint16'],
]];
const EVENT = [21, [[253, 'timestamp', 'uint32'], [0, 'event', 'enum'], [1, 'event_type', 'enum'], [4, 'event_group', 'uint8']]];
const RECORD = [20, [
  [253, 'timestamp', 'uint32'], [0, 'position_lat', 'sint32'], [1, 'position_long', 'sint32'],
  [5, 'distance', 'uint32'], [78, 'enhanced_altitude', 'uint32'],
]];
const COURSE_POINT_MSG = [32, [
  [254, 'message_index', 'uint16'], [1, 'timestamp', 'uint32'],
  [2, 'position_lat', 'sint32'], [3, 'position_long', 'sint32'],
  [4, 'distance', 'uint32'], [5, 'type', 'enum'], [6, 'name', 'string'],
]];

/** A safe device filename for a course name. */
export function courseFileName(name) {
  const slug = name.normalize('NFKD').replace(/[^\w\- ]+/g, '').trim().replace(/\s+/g, '_').slice(0, 40);
  const base = slug.replace(/^ST_/, '');
  return `ST_${base || 'course'}.fit`;
}
