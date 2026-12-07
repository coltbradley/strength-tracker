// Tests for the GPX reader, FIT course encoder and pace plan (ST-115).
//   node --test scripts/garmin-workouts/fit-course.test.mjs
// The fitdecode round-trip of the same files runs in check_fit_course.py.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { buildCourse } from './course.mjs';
import {
  COURSE_POINT, CourseError, MAX_COURSE_POINT_NAME, ascentDescent, courseFileName, courseTypeFor,
  encodeCourse, profileOf,
} from './fit-course.mjs';
import { fitCrc, toFitTime, toSemicircles } from './fit-writer.mjs';
import { GpxError, decodeXmlText, parseGpx } from './gpx.mjs';
import { PlanError, buildPacePlan, formatPace, minettiCost, parseDuration } from './pace-plan.mjs';

const T0 = new Date('2026-12-07T08:00:00Z');
const loop = readFileSync(new URL('./examples/synthetic-hill-loop.gpx', import.meta.url), 'utf8');

// A straight line due north: 0.001 deg latitude is about 111.2 m.
function line(n, eleAt = () => 100) {
  return Array.from({ length: n }, (_, i) => ({ lat: 45 + i * 0.001, lon: 6, ele: eleAt(i) }));
}

test('GPX: track points, elevation, waypoints, entities, comments', () => {
  const r = parseGpx(loop);
  assert.equal(r.name, 'ST Synthetic Hill Loop 12k');
  assert.equal(r.points.length, 481);
  assert.ok(Number.isFinite(r.points[0].ele));
  assert.deepEqual(r.waypoints.map((w) => w.name), ['Summit 1', 'Aid 1 & water', 'Summit 2', 'Water']);
  const xml = `<gpx><!-- <trkpt lat="1" lon="1"/> --><rte><name>R &lt;1&gt;</name>
    <rtept lon="6.1" lat="45.0"/><rtept lat='45.1' lon='6.1'><ele>12.5</ele></rtept></rte></gpx>`;
  const r2 = parseGpx(xml);
  assert.equal(r2.name, 'R <1>');
  assert.deepEqual(r2.points, [{ lat: 45, lon: 6.1, ele: null }, { lat: 45.1, lon: 6.1, ele: 12.5 }]);
  assert.equal(decodeXmlText('<![CDATA[A & B]]> &#x41;&#66;'), 'A & B AB');
});

test('GPX: rejects what it cannot read', () => {
  assert.throws(() => parseGpx('<kml/>'), GpxError);
  assert.throws(() => parseGpx('<gpx><trk><trkseg><trkpt lat="1" lon="1"/></trkseg></trk></gpx>'), /fewer than 2/);
  assert.throws(() => parseGpx('<gpx><trkpt lat="91" lon="1"/><trkpt lat="1" lon="1"/></gpx>'), /invalid lat/);
  assert.throws(() => parseGpx('<gpx><trkpt lat="1" lon="1"><ele>x</ele></trkpt><trkpt lat="1" lon="1"/></gpx>'), /invalid <ele>/);
});

test('records: semicircles, enhanced_altitude (x5 +500), distance in cm, time from pace', () => {
  assert.equal(toSemicircles(180), 2 ** 31);
  assert.equal(toSemicircles(-90), -(2 ** 30));
  const { summary } = encodeCourse({ name: 'L', points: line(3, (i) => [100, 110.3, -20][i]) }, { timeCreated: T0, paceSecPerKm: 360 });
  const [a, b, c] = summary.records;
  assert.equal(a.position_lat, toSemicircles(45));
  assert.equal(a.enhanced_altitude, 3000); // (100 + 500) * 5
  assert.equal(b.enhanced_altitude, 3052); // 110.3 m -> 3051.5 -> 3052
  assert.equal(c.enhanced_altitude, 2400); // -20 m
  assert.equal(a.distance, 0);
  assert.ok(Math.abs(b.distance - 11119) <= 1, String(b.distance)); // ~111.19 m
  assert.equal(a.timestamp, toFitTime(T0));
  assert.equal(b.timestamp - a.timestamp, Math.round((b.distance / 100 / 1000) * 360));
});

test('course file: header, CRC, lap totals', () => {
  const { bytes, summary } = encodeCourse({ name: 'L', points: line(50, (i) => (i < 25 ? 100 + i * 4 : 196 - (i - 25) * 4)) }, { timeCreated: T0 });
  assert.equal(new TextDecoder().decode(bytes.subarray(8, 12)), '.FIT');
  assert.equal(fitCrc(bytes), 0);
  assert.equal(summary.lap.total_distance, summary.records.at(-1).distance);
  assert.equal(summary.lap.total_ascent, 96);
  assert.equal(summary.lap.total_descent, 96);
});

test('ascent ignores noise under the hysteresis threshold', () => {
  const noisy = Array.from({ length: 200 }, (_, i) => 100 + (i % 2 ? 2 : 0));
  assert.deepEqual(ascentDescent(noisy), { ascent: 0, descent: 0 });
  assert.deepEqual(ascentDescent(null), { ascent: null, descent: null });
});

test('thinning keeps first, last and true distances; caps record count', () => {
  const pts = line(2000);
  const { summary } = encodeCourse({ name: 'L', points: pts }, { timeCreated: T0, maxRecords: 100 });
  assert.ok(summary.records.length <= 100);
  assert.equal(summary.records[0].position_lat, toSemicircles(45));
  assert.equal(summary.records.at(-1).position_lat, toSemicircles(pts.at(-1).lat));
  const { dist } = profileOf(pts);
  assert.equal(summary.records.at(-1).distance, Math.round(dist.at(-1) * 100));
});

test('missing elevation: filled between known points; none at all is allowed with a warning', () => {
  const pts = line(3);
  pts[1].ele = null;
  assert.equal(encodeCourse({ name: 'L', points: pts }, { timeCreated: T0 }).summary.records[1].enhanced_altitude, 3000);
  const none = line(3).map((p) => ({ ...p, ele: null }));
  const r = encodeCourse({ name: 'L', points: none }, { timeCreated: T0 });
  assert.equal(r.summary.records[0].enhanced_altitude, null);
  assert.match(r.summary.warnings.join(), /no elevation/);
});

test('course points: projected onto the route, typed, sorted, refused when far off', () => {
  const pts = line(20);
  const { summary } = encodeCourse({
    name: 'L', points: pts,
    waypoints: [
      { lat: 45.0101, lon: 6.0003, name: 'Aid 2', type: 'Aid Station' },
      { distance_m: 500, name: 'Top', type: 'summit' },
      { lat: 45.002, lon: 6, name: 'Spring', sym: 'Drinking Water' },
    ],
  }, { timeCreated: T0 });
  assert.deepEqual(summary.course_points.map((c) => [c.message_index, c.name, c.type]), [
    [0, 'Spring', COURSE_POINT.water], [1, 'Top', COURSE_POINT.summit], [2, 'Aid 2', COURSE_POINT.aid_station],
  ]);
  assert.equal(summary.course_points[1].distance, 50000);
  assert.ok(Math.abs(summary.course_points[2].distance - summary.records[10].distance) < 2);
  assert.throws(() => encodeCourse({ name: 'L', points: pts, waypoints: [{ lat: 45.01, lon: 6.01, name: 'Far' }] }), /m from the route/);
  assert.throws(() => encodeCourse({ name: 'L', points: pts, waypoints: [{ distance_m: 99999, name: 'X' }] }), /outside the course/);
});

test('course point names longer than the limit are shortened and reported', () => {
  const { summary } = encodeCourse({ name: 'L', points: line(5), waypoints: [{ distance_m: 10, name: 'Aid station at the old mill' }] }, { timeCreated: T0 });
  assert.equal(summary.course_points[0].name, 'Aid station at'); // cut at 15, trailing space trimmed
  assert.ok([...summary.course_points[0].name].length <= MAX_COURSE_POINT_NAME);
  assert.match(summary.warnings.join(), /shortened/);
});

test('course point type words', () => {
  assert.equal(courseTypeFor({ type: 'aid_station' }), 'aid_station');
  assert.equal(courseTypeFor({ name: 'Feed zone 3' }), 'aid_station');
  assert.equal(courseTypeFor({ sym: 'Summit' }), 'summit');
  assert.equal(courseTypeFor({ name: 'CP4 timing mat' }), 'checkpoint');
  assert.equal(courseTypeFor({ name: 'Bench' }), 'generic');
});

test('course input validation', () => {
  assert.throws(() => encodeCourse({ name: '', points: line(3) }), CourseError);
  assert.throws(() => encodeCourse({ name: 'x'.repeat(51), points: line(3) }), /50 bytes/);
  assert.throws(() => encodeCourse({ name: 'L', points: [{ lat: 45, lon: 6, ele: 1 }] }), /at least 2/);
  assert.throws(() => encodeCourse({ name: 'L', points: [{ lat: 45, lon: 6 }, { lat: 45.00001, lon: 6 }] }), /shorter than 10 m/);
  assert.throws(() => encodeCourse({ name: 'L', points: line(3, () => 9500) }), /outside -500 to 9000 m/);
  assert.throws(() => encodeCourse({ name: 'L', points: line(3) }, { subSport: 'road' }), /sub sport/);
  assert.equal(courseFileName('UTMB 2027 / CCC'), 'ST_UTMB_2027_CCC.fit');
});

test('pace plan: sums to the goal, flat is even, climbs slower, descents floored', () => {
  const flat = profileOf(line(91));
  const p = buildPacePlan(flat, { goalTimeS: 3600 });
  assert.ok(Math.abs(p.splits.reduce((s, x) => s + x.time_s, 0) - 3600) < 1e-6);
  const paces = p.splits.map((s) => s.pace_s_per_km);
  assert.ok(Math.max(...paces) - Math.min(...paces) < 0.5, paces.join());

  // 5 km up at 10%, 5 km down at 10% (0.001 deg ~ 111 m)
  const hill = profileOf(line(91, (i) => (i <= 45 ? i * 11.1 : (90 - i) * 11.1)));
  const h = buildPacePlan(hill, { goalTimeS: 3600, splitM: 1000 });
  assert.ok(Math.abs(h.splits.reduce((s, x) => s + x.time_s, 0) - 3600) < 1e-6);
  assert.ok(h.splits[1].pace_s_per_km > h.splits.at(-2).pace_s_per_km * 1.8, 'uphill much slower than downhill');
  // Downhill cost floored at 0.8 x flat: the descent splits are equal.
  assert.ok(Math.abs(h.splits.at(-2).pace_s_per_km - h.splits.at(-3).pace_s_per_km) < 0.5);
  assert.ok(minettiCost(-0.15) < 0.8 * 3.6, 'Minetti alone would go below the floor');
  assert.equal(minettiCost(0), 3.6);
  assert.throws(() => buildPacePlan(hill, { goalTimeS: 0 }), PlanError);
  assert.throws(() => buildPacePlan({ dist: [0, 100], ele: [1, NaN] }, { goalTimeS: 60 }), /elevation/);
});

test('durations and pace formatting', () => {
  assert.equal(parseDuration('1:15:00'), 4500);
  assert.equal(parseDuration('7:00'), 420);
  assert.equal(parseDuration(90), 90);
  assert.throws(() => parseDuration('1:x'), PlanError);
  assert.equal(formatPace(372.4), '6:12');
  assert.equal(formatPace(59.6), '1:00');
});

test('buildCourse: the plan drives record times and split points carry the target pace', () => {
  const { summary, plan } = buildCourse(loop, { goal: 4500, splitKm: 1, splitPoints: true, subSport: 'trail', timeCreated: T0 });
  const recs = summary.records;
  assert.equal(recs.at(-1).timestamp - recs[0].timestamp, 4500);
  const splitCps = summary.course_points.filter((c) => c.type === COURSE_POINT.general_distance);
  assert.equal(splitCps.length, plan.splits.length - 1);
  assert.equal(splitCps[0].name, `K2 ${formatPace(plan.splits[1].pace_s_per_km)}`);
  assert.equal(splitCps[0].distance, 100000);
  assert.equal(summary.course_points.filter((c) => c.type === COURSE_POINT.aid_station).length, 1);
});
