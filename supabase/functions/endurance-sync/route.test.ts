// Route geometry (ST-178): the pure derivation in route.ts, and its wiring into
// ingest (writeRoute) and the route backfill (backfillRoutes), over the
// in-memory store. Every track here is synthetic: generated around a point in
// the open South Atlantic, nobody's route.
import { sha256Hex } from "./garmin.ts";
import { backfillRoutes, ingestParsed, ingestUpload } from "./ingest.ts";
import { FIDELITY } from "./normalize.ts";
import { haversine, ParseError, parseActivityFile } from "./parse.ts";
import {
  decodePolyline,
  DEFAULT_PRIVACY_RADIUS_M,
  deriveRoute,
  encodePolyline,
  gpxTrack,
  LIGHT_TOLERANCE_M,
  MAX_LIGHT_POINTS,
  MAX_ROUTE_POINTS,
  ROUNDING_SLACK_M,
  ROUTE_VERSION,
  tcxTrack,
  TOLERANCE_M,
  type TrackPoint,
  trackFromFile,
} from "./route.ts";
import { assert, assertEquals, at, EARTH_R as R, FakeStore, FIXTURE, gpsFit, legs, loop, ORIGIN } from "./test_helpers.ts";

const U = "athlete";

const m = (a: { lat: number; lon: number }, b: { lat: number; lon: number }) => haversine([a.lat, a.lon], [b.lat, b.lon]);
const decoded = (segments: string[]) => segments.flatMap(decodePolyline);

/** Metres from p to the polyline `line`, on a local projection. */
function toLine(p: { lat: number; lon: number }, line: { lat: number; lon: number }[]): number {
  const k = Math.cos((ORIGIN.lat * Math.PI) / 180);
  const xy = (q: { lat: number; lon: number }) => [R * q.lon * (Math.PI / 180) * k, R * q.lat * (Math.PI / 180)];
  const [px, py] = xy(p);
  let best = Infinity;
  for (let i = 1; i < line.length; i++) {
    const [ax, ay] = xy(line[i - 1]);
    const [bx, by] = xy(line[i]);
    const dx = bx - ax, dy = by - ay;
    const len2 = dx * dx + dy * dy;
    const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2));
    best = Math.min(best, Math.hypot(px - (ax + t * dx), py - (ay + t * dy)));
  }
  return best;
}

// ----------------------------------------------------------------- pure

Deno.test("route: polyline encoding matches Google's published example and round-trips", () => {
  const pts = [{ lat: 38.5, lon: -120.2 }, { lat: 40.7, lon: -120.95 }, { lat: 43.252, lon: -126.453 }];
  assertEquals(encodePolyline(pts), "_p~iF~ps|U_ulLnnqC_mqNvxq`@");
  assertEquals(decodePolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@"), pts);
});

Deno.test("route: no stored point is within the privacy radius of the track's start or end", () => {
  const track = loop(1500, 4000);
  const r = deriveRoute(track, DEFAULT_PRIVACY_RADIUS_M)!;
  assert(r !== null, "a 1.5 km loop has a route");
  assertEquals(r.segments.length, 1, "one stretch between the start and end circles (the same circle on a loop)");
  const pts = decoded(r.segments);
  assertEquals(pts.length, r.point_count);
  const start = track[0];
  const nearest = Math.min(...pts.map((p) => m(p, start)));
  assert(nearest > DEFAULT_PRIVACY_RADIUS_M, `nearest stored point ${nearest.toFixed(1)} m from the start`);
  assert(nearest < DEFAULT_PRIVACY_RADIUS_M + 15, `the line resumes at the circle's edge (${nearest.toFixed(1)} m)`);
  assertEquals([r.trim_radius_m, r.derivation_version, r.source_points], [200, ROUTE_VERSION, track.length]);
});

Deno.test("route: a pass by the start mid-activity is hidden too, and the line breaks there instead of crossing it", () => {
  // Out 2 km east and back, on past the start 2 km west, then 1 km north to finish.
  const track = legs([[0, 0], [0, 2000], [0, -2000], [1000, -2000]]);
  const r = deriveRoute(track, 200)!;
  assertEquals(r.segments.length, 2, "east out-and-back, then west and north, with the mid pass by the start hidden");
  const start = track[0];
  const end = track[track.length - 1];
  for (const p of decoded(r.segments)) {
    assert(m(p, start) > 200, `a stored point ${m(p, start).toFixed(1)} m from the start`);
    assert(m(p, end) > 200, `a stored point ${m(p, end).toFixed(1)} m from the end`);
  }
  // Neither segment's ends sit across the start circle from each other.
  const [a, b] = r.segments.map(decodePolyline);
  assert(m(a[a.length - 1], b[0]) > 400, "the line is broken across the circle, never drawn through it");
});

Deno.test("route: a track entirely inside the radius stores nothing (null: no row, never an empty route)", () => {
  assertEquals(deriveRoute(loop(60, 400), 200), null);
  // A fragment shorter than 50 m outside the circles is dropped too: out to
  // 220 m and back leaves 2 x 19 m beyond a 201 m circle.
  assertEquals(deriveRoute(legs([[0, 0], [0, 220], [0, 0]], 2), 200), null);
  assert(deriveRoute(legs([[0, 0], [0, 240], [0, 0]], 2), 200) !== null, "2 x 39 m is a stretch worth drawing");
});

Deno.test("route: a file with no GPS gives no track and no route", () => {
  const track = trackFromFile("run.fit", FIXTURE);
  assertEquals(track, [], "the synthetic trail run has no positions");
  assertEquals(deriveRoute(track, 200), null);
});

Deno.test("route: a GPX with no timestamps still gives a route (a drawn course has no <time>)", () => {
  const track = legs([[0, 0], [0, 3000]], 10);
  const gpx = `<?xml version="1.0"?><gpx version="1.1" creator="synthetic"><trk><name>Drawn</name><trkseg>` +
    track.map((p) => `<trkpt lat="${p.lat.toFixed(7)}" lon="${p.lon.toFixed(7)}"><ele>12</ele></trkpt>`).join("") +
    `</trkseg></trk></gpx>`;
  const bytes = new TextEncoder().encode(gpx);
  const read = trackFromFile("drawn.gpx", bytes);
  assertEquals(read.length, track.length, "every point, none needing a time");
  assert(Math.abs(read[5].lat - track[5].lat) < 1e-6 && Math.abs(read[5].lon - track[5].lon) < 1e-6, "positions as written");
  const r = deriveRoute(read, 200)!;
  assert(r !== null && r.point_count === 2, "a straight drawn line is its two ends");
  let refused = false;
  try {
    parseActivityFile("drawn.gpx", bytes);
  } catch (e) {
    refused = e instanceof ParseError;
  }
  assert(refused, "the activity parser still refuses it (no timed points); only the route reads it");
  assertEquals(gpxTrack(`<gpx><trk><trkseg><trkpt lat="" lon="-30"/><trkpt lat="0" lon="0"/></trkseg></trk></gpx>`), [],
    "an empty coordinate is absent, not 0, and 0,0 is a watch with no fix");
});

/** A made-up trail run at one point a second, as a watch records it: a metre or two off, slowly wandering. */
function watch(seconds: number): TrackPoint[] {
  let s = 42;
  const rnd = () => (s = (s * 1103515245 + 12345) % 2 ** 31) / 2 ** 31;
  const track: TrackPoint[] = [];
  let n = 0, e = 0, heading = 0, bend = 0, offN = 0, offE = 0;
  for (let i = 0; i < seconds; i++) {
    // A trail: bends of 20 to 200 m, one running into the next.
    if (i % 25 === 0) bend = (rnd() - 0.5) * 0.12;
    heading += bend;
    n += 2.6 * Math.cos(heading) + 0.5;
    e += 2.6 * Math.sin(heading);
    offN = offN * 0.97 + (rnd() - 0.5) * 1.2;
    offE = offE * 0.97 + (rnd() - 0.5) * 1.2;
    track.push(at(n + offN, e + offE));
  }
  return track;
}

Deno.test("route: every point that carries shape is kept, and only points of the track", () => {
  // A 30 km zigzag: every vertex is 30 m off its neighbours' line, so all matter.
  const corners: [number, number][] = [];
  for (let i = 0; i <= 3000; i++) corners.push([i % 2 === 0 ? 0 : 30, i * 10]);
  const track = legs([[0, 0], ...corners.slice(1)], 5);
  const r = deriveRoute(track, 200)!;
  assert(r.point_count >= 2_950 && r.point_count <= 3_010, `every corner outside the circles (${r.point_count})`);
  const pts = decoded(r.segments);
  for (const p of pts.filter((_, i) => i % 10 === 0)) {
    const near = Math.min(...track.map((q) => m(p, q)));
    assert(near <= ROUNDING_SLACK_M, `stored point ${near.toFixed(2)} m from any track point`);
  }
  // The segment's last point is the last track point outside the end circle.
  const end = track[track.length - 1];
  const lastOutside = [...track].reverse().find((q) => m(q, end) > 200 + ROUNDING_SLACK_M)!;
  assert(m(pts[pts.length - 1], lastOutside) <= ROUNDING_SLACK_M, "the segment's end is kept");
});

Deno.test("route: a straight line simplifies to its ends, and a curve stays within a metre of the track", () => {
  assertEquals(deriveRoute(legs([[0, 0], [0, 4000]], 5), 200)!.point_count, 2);
  const track = loop(1500, 8000);
  const r = deriveRoute(track, 200)!;
  const line = decodePolyline(r.segments[0]);
  const reach = 200 + ROUNDING_SLACK_M;
  let worst = 0;
  for (const p of track.filter((_, i) => i % 7 === 0)) {
    if (m(p, track[0]) > reach) worst = Math.max(worst, toLine(p, line));
  }
  assert(worst <= TOLERANCE_M + 0.8, `worst deviation ${worst.toFixed(2)} m`);
});

Deno.test("route: a whole long run is kept to a metre, and its light line to a phone's width", () => {
  // Seven hours at a point a second.
  const track = watch(25_000);
  const began = performance.now();
  const r = deriveRoute(track, 200)!;
  const took = performance.now() - began;
  const bytes = r.segments.join("").length, light = r.light_segments.join("").length;
  console.log(`  25,000 points -> ${r.point_count} points, ${bytes} bytes, light ${decoded(r.light_segments).length} points, ${light} bytes, ${took.toFixed(0)} ms`);
  assert(r.point_count > 2_000 && r.point_count < 10_000, `${r.point_count} points`);
  const line = decoded(r.segments);
  for (let i = 500; i < 24_500; i += 499) assert(toLine(track[i], line) <= TOLERANCE_M + 0.8, `point ${i}`);
  const few = r.light_segments.map(decodePolyline);
  assertEquals(few.length, r.segments.length, "a light line for each");
  assert(few.flat().length <= MAX_LIGHT_POINTS && light <= 3_000, "light");
  const stored = new Set(line.map((p) => `${p.lat} ${p.lon}`));
  assert(few.flat().every((p) => stored.has(`${p.lat} ${p.lon}`)), "of the stored points only, so nothing hidden is in it");
  assertEquals([few[0][0], few.at(-1)!.at(-1)], [line[0], line.at(-1)], "with their ends");
});

Deno.test("route: a line with little shape is the same in both", () => {
  const r = deriveRoute(legs([[0, 0], [2000, 0], [2000, 3000]], 5), 200)!;
  assertEquals(r.light_segments, r.segments);
  assert(LIGHT_TOLERANCE_M > TOLERANCE_M, "the light line is the coarser one");
});

Deno.test("route: a 30-hour track is kept whole; the worst file is bounded in points, bytes and time", () => {
  const day = deriveRoute(watch(108_000), 200)!;
  assert(day.point_count > 8_000 && day.point_count < MAX_ROUTE_POINTS / 2, `${day.point_count} points`);
  assertEquals(day.source_points, 108_000);

  // Noise that never repeats itself, a second for each of five days: every point matters.
  let s = 7;
  const rnd = () => (s = (s * 1103515245 + 12345) % 2 ** 31) / 2 ** 31;
  const track = Array.from({ length: 432_000 }, (_, i) => at(i * 3, rnd() * 400));
  const began = performance.now();
  const r = deriveRoute(track, 200)!;
  const took = performance.now() - began;
  console.log(`  432,000 points of noise -> ${r.point_count} points, ${r.segments.join("").length} bytes, ${took.toFixed(0)} ms`);
  assertEquals(r.point_count, MAX_ROUTE_POINTS);
  assert(r.segments.join("").length <= 300_000 && r.light_segments.join("").length <= 20_000, "bytes");
});

Deno.test("route: a zigzag, the worst for the simplifier, costs a bounded number of steps", () => {
  // Growing teeth: each split takes one point off the end.
  const n = 200_000;
  const track = Array.from({ length: n }, (_, i) => at(i * 3, (i % 2 ? 1 : -1) * (5 + i * 0.002)));
  const began = performance.now();
  deriveRoute(track, 200);
  const took = performance.now() - began;
  console.log(`  ${n} teeth in ${took.toFixed(0)} ms`);
  // An edge worker has 2 s of CPU; a slow machine here is not a failure, a quadratic simplifier (minutes) is.
  assert(took < 20_000, `${took} ms`);
});

Deno.test("route: kilometre markers count from the true start and sit only on drawn stretches", () => {
  const line = legs([[0, 0], [0, 5000]], 5);
  const r = deriveRoute(line, 200)!;
  assertEquals(r.km_markers.map((k) => k[0]), [1, 2, 3, 4], "km 5 is the finish, inside its circle");
  for (const [km, lat, lon] of r.km_markers) {
    assert(m({ lat, lon }, at(0, km * 1000)) < 1.5, `km ${km} where it is`);
  }
  assertEquals(deriveRoute(line, 1500)!.km_markers.map((k) => k[0]), [2, 3], "km 1 and km 4 are inside the circles");
  // The file's own distance wins when every point has one: here twice the geometry.
  const fit = gpsFit(legs([[0, 0], [0, 5000]], 5), { distance: (i) => i * 10 });
  const own = deriveRoute(trackFromFile("run.fit", fit), 200)!;
  assertEquals(own.km_markers.map((k) => k[0]), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
  assert(m({ lat: own.km_markers[0][1], lon: own.km_markers[0][2] }, at(0, 500)) < 1.5, "km 1 by the file is 500 m out");
});

Deno.test("route: a GPX signal gap breaks the line and adds no distance", () => {
  // Two straight 2 km segments with 3 km of nothing between them.
  const pt = (x: number) => {
    const p = at(x, 0);
    return `<trkpt lat="${p.lat}" lon="${p.lon}"></trkpt>`;
  };
  const seg = (from: number) => `<trkseg>${Array.from({ length: 41 }, (_, i) => pt(from + i * 50)).join("")}</trkseg>`;
  const track = gpxTrack(`<gpx><trk>${seg(0)}${seg(5000)}</trk></gpx>`);
  assertEquals(track.length, 82);
  const r = deriveRoute(track, 200)!;
  assertEquals(r.segments.length, 2, "one line per segment, none across the gap");
  for (const s of r.segments) {
    const line = decodePolyline(s);
    assert(m(line[0], line[line.length - 1]) < 2000, "no line reaches across the gap");
  }
  // 4 km were recorded: kilometre 3 is 1 km into the second segment.
  assertEquals(r.km_markers.map((k) => k[0]), [1, 2, 3].filter((k) => r.km_markers.some((x) => x[0] === k)));
  assert(r.km_markers.every((k) => k[0] <= 3), `no marker counts the gap: ${JSON.stringify(r.km_markers)}`);
  const k3 = r.km_markers.find((k) => k[0] === 3)!;
  assert(m({ lat: k3[1], lon: k3[2] }, at(6000, 0)) < 5, `km 3 is at 6,000 m along the line: ${k3}`);
});

Deno.test("route: a file distance no activity can cover is measured from the track instead, in bounded time", () => {
  const track: TrackPoint[] = Array.from({ length: 61 }, (_, i) => ({ ...at(i * 50, 0), dist: 1e30 }));
  const t0 = performance.now();
  const r = deriveRoute(track, 200)!;
  assert(performance.now() - t0 < 1000, "the marker search is bounded");
  assertEquals(r.km_markers.map((k) => k[0]), [1, 2]);
});

Deno.test("route: the privacy radius is never below 100 m or above 2,000 m", () => {
  const track = loop(1500, 2000);
  for (const bad of [0, 99, 2001, 150.5, NaN]) {
    let threw = false;
    try {
      deriveRoute(track, bad);
    } catch (e) {
      threw = e instanceof RangeError;
    }
    assert(threw, `radius ${bad} refused`);
  }
  assert(deriveRoute(track, 100) !== null && deriveRoute(track, 2000) !== null, "both bounds are legal");
  assertEquals(deriveRoute(loop(900, 2000), 2000), null, "a 900 m loop never leaves a 2 km circle");
});

Deno.test("route: FIT positions are read in degrees; a record without a fix, or at 0,0, is skipped", () => {
  const track = legs([[0, 0], [0, 1000]], 10);
  const fit = gpsFit(track, { noFix: [3, 4] });
  const read = trackFromFile("run.fit", fit);
  assertEquals(read.length, track.length - 2);
  assert(Math.abs(read[0].lat - track[0].lat) < 1e-6 && Math.abs(read[0].lon - track[0].lon) < 1e-6, "semicircles to degrees");
  assert(read.every((p) => p.dist !== null), "with the file's distance");
});

Deno.test("route: TCX positions and DistanceMeters are read; a trackpoint without a position is skipped", () => {
  const tcx = `<TrainingCenterDatabase><Activities><Activity Sport="Running"><Lap StartTime="2026-03-01T07:00:00Z">
    <Track>
      <Trackpoint><Time>2026-03-01T07:00:00Z</Time><Position><LatitudeDegrees>-40.0</LatitudeDegrees><LongitudeDegrees>-30.0</LongitudeDegrees></Position><DistanceMeters>0</DistanceMeters></Trackpoint>
      <Trackpoint><Time>2026-03-01T07:00:01Z</Time><DistanceMeters>3</DistanceMeters></Trackpoint>
      <Trackpoint><Time>2026-03-01T07:00:02Z</Time><Position><LatitudeDegrees>-40.0001</LatitudeDegrees><LongitudeDegrees>-30.0</LongitudeDegrees></Position><DistanceMeters>11.1</DistanceMeters></Trackpoint>
    </Track></Lap></Activity></Activities></TrainingCenterDatabase>`;
  assertEquals(tcxTrack(tcx), [{ lat: -40, lon: -30, dist: 0 }, { lat: -40.0001, lon: -30, dist: 11.1 }]);
});

// --------------------------------------------------------------- ingest

const loopFit = (serial = 77, radius = 1500) => gpsFit(loop(radius, 1200), { serial });

Deno.test("route ingest: an uploaded FIT with GPS gets its route, from that file, trimmed by the athlete's radius", async () => {
  const store = new FakeStore();
  const fit = loopFit();
  const [res] = await ingestUpload(store, U, "run.fit", fit);
  assertEquals([res.status, res.route], ["inserted", "stored"]);
  const row = store.routes.get(res.activity_id!)!;
  assertEquals([row.user_id, row.source_sha256, row.trim_radius_m, row.derivation_version],
    [U, await sha256Hex(fit), DEFAULT_PRIVACY_RADIUS_M, ROUTE_VERSION]);
  const start = loop(1500, 1200)[0];
  assert(decoded(row.segments).every((p) => m(p, start) > DEFAULT_PRIVACY_RADIUS_M), "trimmed");

  const wide = new FakeStore();
  wide.radius.set(U, 500);
  const [r2] = await ingestUpload(wide, U, "run.fit", fit);
  const row2 = wide.routes.get(r2.activity_id!)!;
  assertEquals(row2.trim_radius_m, 500, "the athlete's own radius");
  assert(decoded(row2.segments).every((p) => m(p, start) > 500), "trimmed by it");
});

Deno.test("route ingest: an activity with no GPS is imported with no route row", async () => {
  const store = new FakeStore();
  const [res] = await ingestUpload(store, U, "run.fit", FIXTURE);
  assertEquals([res.status, res.route], ["inserted", "none"]);
  assertEquals(store.routes.size, 0);
  assertEquals(store.laps.get(res.activity_id!)?.length, 2, "laps and streams as ever");
});

Deno.test("route ingest: a route failure never fails the import; it is reported and recorded", async () => {
  const store = new FakeStore();
  store.failRoutes = "connection reset";
  const captured: Record<string, string | undefined>[] = [];
  const [res] = await ingestUpload(store, U, "run.fit", loopFit(), (_e, tags) => {
    captured.push(tags);
  });
  assertEquals([res.status, res.route], ["inserted", "failed"]);
  assert(res.route_error?.includes("connection reset"), `route_error: ${res.route_error}`);
  assertEquals(store.activities.length, 1, "the activity is in");
  assert(store.activities[0].details_written_at, "with its laps and streams");
  assertEquals(captured, [{ stage: "route", user_id: U }]);

  // An unreadable file is the file's, not ours: recorded, not captured.
  const again = new FakeStore();
  const caught: unknown[] = [];
  const bad = await ingestParsed(again, U, "x.fit", new Uint8Array([1, 2, 3]), parseActivityFile("run.fit", FIXTURE), {
    source: "fit_upload", origin: "athlete_file", fidelity: FIDELITY.athleteFit, capture: (e) => {
      caught.push(e);
    },
  });
  assertEquals([bad.status, bad.route], ["inserted", "failed"]);
  assertEquals(caught.length, 0);
});

Deno.test("route ingest: a lower-fidelity duplicate gets no second route", async () => {
  const store = new FakeStore();
  const fit = loopFit(88);
  const parsed = parseActivityFile("run.fit", fit);
  // The athlete's own FIT (fidelity 40) first, then Garmin's copy of it (30).
  const [first] = await ingestUpload(store, U, "run.fit", fit);
  const dup = await ingestParsed(store, U, "1.fit", fit, parsed, {
    source: "garmin", origin: "garmin_api", fidelity: FIDELITY.garminApiFit, externalId: "1",
  });
  assertEquals([first.route, dup.status, dup.route], ["stored", "duplicate", undefined]);
  assertEquals([...store.routes.keys()], [first.activity_id]);
});

Deno.test("route ingest: a request that lost the file attach rebuilds from the file the row now has", async () => {
  // Two requests for one Garmin summary, each with a different export of it.
  const store = new FakeStore();
  const mineFit = loopFit(21, 500), theirsFit = loopFit(22, 900);
  const theirs = parseActivityFile("9.fit", theirsFit);
  const theirsSha = await sha256Hex(theirsFit);
  const theirsPath = `${U}/${theirsSha}.fit`;
  await store.insertActivity(U, {
    ...theirs.activity, name: null, source: "garmin", external_id: "9", origin: "garmin_api",
    fidelity: FIDELITY.apiSummary, raw_sha256: null, raw_file_path: null,
  });
  await store.putRawFile(theirsPath, theirsFit);
  // The other request attaches between this one's read and its attach.
  const attach = store.attachFile.bind(store);
  store.attachFile = async (user, id, row) => {
    await attach(user, id, { ...row, fidelity: FIDELITY.garminApiFit, raw_sha256: theirsSha, raw_file_path: theirsPath });
    return false;
  };
  const r = await ingestParsed(store, U, "9.fit", mineFit, parseActivityFile("9.fit", mineFit), {
    source: "garmin", origin: "garmin_api", fidelity: FIDELITY.garminApiFit, externalId: "9",
  });
  assertEquals([r.status, r.route], ["repaired", "stored"]);
  assertEquals(store.routes.get(r.activity_id!)!.source_sha256, theirsSha, "the route is the attached file's");
});

// ------------------------------------------------------------- backfill

/** Three GPS loops (400 m, 500 m and 1.5 km in radius) and one treadmill run, plus another athlete's. */
async function heldActivities() {
  const store = new FakeStore();
  const ids: string[] = [];
  for (const [serial, radius] of [[1, 400], [2, 500], [3, 1500]]) {
    ids.push((await ingestUpload(store, U, `r${serial}.fit`, loopFit(serial, radius)))[0].activity_id!);
  }
  ids.push((await ingestUpload(store, U, "treadmill.fit", FIXTURE))[0].activity_id!);
  // Another athlete's activity is never in this athlete's pages.
  await ingestUpload(store, "someone-else", "theirs.fit", loopFit(9));
  return { store, ids };
}

const mine = (store: FakeStore) => [...store.routes.values()].filter((r) => r.user_id === U);

Deno.test("route backfill: pages by id, skips current routes without reading the file, re-derives stale ones, removes emptied ones", async () => {
  const { store, ids } = await heldActivities();
  for (const id of ids) store.routes.delete(id); // as before ST-178
  const pages = [];
  let after: string | null = null;
  do {
    const p = await backfillRoutes(store, U, { after, limit: 3 });
    pages.push(p);
    after = p.next;
  } while (after !== null);
  assertEquals(pages.map((p) => [p.checked, p.stored, p.none, p.unchanged, p.failed.length, p.next]), [
    [3, 3, 0, 0, 0, ids[2]],
    [1, 0, 1, 0, 0, null],
  ]);
  assertEquals(mine(store).map((r) => r.activity_id).sort(), ids.slice(0, 3));

  // Again: the three current routes are skipped without a download; the no-GPS one is re-read.
  store.rawFileReads = [];
  const again = await backfillRoutes(store, U, { after: null, limit: 10 });
  assertEquals([again.checked, again.stored, again.none, again.unchanged, again.next], [4, 0, 1, 3, null]);
  assertEquals(store.rawFileReads.length, 1);

  // A wider radius makes every route stale. The two small loops now sit wholly
  // inside it: their old routes show more than the athlete allows, so they go.
  store.radius.set(U, 1000);
  const wider = await backfillRoutes(store, U, { after: null, limit: 10 });
  assertEquals([wider.stored, wider.none, wider.unchanged], [1, 3, 0]);
  assertEquals(mine(store).map((r) => [r.activity_id, r.trim_radius_m]), [[ids[2], 1000]]);
  assertEquals(store.routes.size, 2, "the other athlete's route is untouched");

  // A new derivation version would re-derive the same way: a row is current
  // only for its file, ROUTE_VERSION and radius.
  store.routes.get(ids[2])!.derivation_version = ROUTE_VERSION - 1;
  const bumped = await backfillRoutes(store, U, { after: null, limit: 10 });
  assertEquals([bumped.stored, bumped.unchanged], [1, 0]);
});

Deno.test("route backfill: a page out of time stops after at least one activity and resumes from its cursor", async () => {
  const { store, ids } = await heldActivities();
  for (const id of ids) store.routes.delete(id);
  let clock = 0;
  const slow = () => (clock += 70_000);
  const first = await backfillRoutes(store, U, { after: null, limit: 10, budgetMs: 60_000, elapsedMs: slow });
  assertEquals([first.checked, first.stored, first.next], [1, 1, ids[0]]);
  const rest = await backfillRoutes(store, U, { after: first.next, limit: 10 });
  assertEquals([rest.checked, rest.stored, rest.none, rest.next], [3, 2, 1, null]);
  assertEquals(mine(store).length, 3);
});

Deno.test("route backfill: a missing file or a failed write is that activity's alone", async () => {
  const { store, ids } = await heldActivities();
  for (const id of ids) store.routes.delete(id);
  const gone = store.activities.find((a) => a.id === ids[0])!.raw_file_path!;
  store.files.delete(gone);
  const p = await backfillRoutes(store, U, { after: null, limit: 10 });
  assertEquals([p.checked, p.stored, p.none], [4, 2, 1]);
  assertEquals(p.failed, [{ activity_id: ids[0], error: `stored file ${gone} is missing` }]);
  store.failRoutes = "deadlock detected";
  for (const id of ids) store.routes.delete(id);
  const q = await backfillRoutes(store, U, { after: null, limit: 10 });
  assertEquals(q.failed.length, 3, "two refused writes and the missing file");
  assert(q.failed.some((f) => f.error.includes("deadlock detected")), JSON.stringify(q.failed));
});
