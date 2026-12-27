// The runs and lifts of a ski day (ski.ts) and where they lie on its route
// (route.ts deriveSkiRoute), on made-up days in the open South Atlantic.
import { backfillRoutes, ingestParsed } from "./ingest.ts";
import { canonicalSport, haversine, parseActivityFile } from "./parse.ts";
import { decodePolyline, deriveSkiRoute, MAX_ROUTE_POINTS, MAX_SKI_ROUTE_POINTS, ROUTE_VERSION, SKI_ROUTE_VERSION } from "./route.ts";
import { deriveLegs, skiDayFromFit, skiTrack } from "./ski.ts";
import { assert, assertEquals, FakeStore, skiDay, skiFit, type SkiPhase } from "./test_helpers.ts";

const U = "00000000-0000-4000-8000-000000000001";
const lift = (north: number, up: number, s: number, east = 0): SkiPhase => ({ do: "lift", s, north, east, up });
const ski = (north: number, up: number, s: number, east = 0): SkiPhase => ({ do: "ski", s, north, east, up });
const wait = (s: number): SkiPhase => ({ do: "wait", s });
/** When a phase began and ended, in seconds from the start. */
const when = (phases: SkiPhase[], i: number) => {
  const from = phases.slice(0, i).reduce((n, p) => n + p.s, 0);
  return [from, from + phases[i].s];
};
const near = (a: number, b: number, by: number, what: string) => assert(Math.abs(a - b) <= by, `${what}: ${a}, expected ${b}`);
const START = Date.parse("2026-02-01T17:00:00Z");

/** Up, wait, down twice; a gondola and a chair above it; a run with lunch half way. */
const DAY: SkiPhase[] = [
  wait(300),
  lift(1800, 420, 360), wait(120), ski(-1800, -420, 240), wait(400),
  lift(1800, 420, 360), wait(60), ski(-1700, -400, 200), wait(200),
  lift(1500, 380, 300), { do: "walk", s: 150, north: 90, east: 60, up: -4 }, lift(1200, 300, 320, 500), wait(60),
  ski(-1400, -350, 200), wait(2400), ski(-1390, -326, 200, -560), wait(100),
];

const legsOf = (phases: SkiPhase[], o?: Parameters<typeof skiFit>[1]) => deriveLegs(skiDayFromFit(skiFit(skiDay(phases), o)));

Deno.test("canonicalSport: skiing down is ski; cross-country, water and indoor skiing are not (SQL: validate-db EB-1)", () => {
  for (const raw of ["resort_skiing_snowboarding_ws", "resort_skiing", "resort_snowboarding", "backcountry_skiing", "backcountry_skiing_snowboarding_ws",
    "backcountry_snowboarding", "alpineSkiing:resort", "alpineSkiing:backcountry", "snowboarding:generic", "AlpineSki", "BackcountrySki", "Snowboard",
    "ski_mountaineering", "ski_touring"]) assertEquals(canonicalSport(raw), "ski", raw);
  for (const raw of ["cross_country_skiing_ws", "skate_skiing_ws", "crossCountrySkiing:skateSkiing", "NordicSki", "RollerSki", "waterSkiing:generic", "jet_ski",
    "fitnessEquipment:indoorSkiing", "snowshoeing:generic", "snowmobiling_ws", "jump_rope_skipping"]) assertEquals(canonicalSport(raw), "other", raw);
});

Deno.test("legs: runs and lifts in order, without the waiting, from the height alone", () => {
  const legs = legsOf(DAY);
  assertEquals(legs.map((l) => l.kind), ["lift", "run", "lift", "run", "lift", "lift", "run", "run"]);
  const phases = [1, 3, 5, 7, 9, 11, 13, 15];
  legs.forEach((l, i) => {
    const [from, to] = when(DAY, phases[i]);
    near((l.from - START) / 1000, from, 25, `leg ${i} starts`);
    near((l.to - START) / 1000, to, 25, `leg ${i} ends`);
    near(l.vertical_m, Math.abs((DAY[phases[i]] as { up: number }).up), 8, `leg ${i} height`);
    if (i > 0) assert(l.from >= legs[i - 1].to, "never two at once");
    assert(l.distance_m! >= l.vertical_m && l.max_speed_mps! > 3, `leg ${i} is measured`);
  });
});

Deno.test("legs: a stopped chair is one lift, going up on foot or skins is a climb, and automatic laps cut nothing", () => {
  const stopped = [lift(900, 200, 180), wait(240), lift(900, 200, 180), wait(60), ski(-1800, -400, 200)];
  assertEquals(legsOf(stopped).map((l) => l.kind), ["lift", "run"]);
  const walked: SkiPhase[] = [{ do: "walk", s: 900, north: 500, east: 0, up: 120 }, ski(-500, -120, 80)];
  assertEquals(legsOf(walked).map((l) => l.kind), ["climb", "run"]);
  // However long it stood still, nobody walks as fast as the chair ran.
  assertEquals(legsOf([lift(900, 200, 180), wait(1500), lift(900, 200, 180), ski(-1800, -400, 200)]).map((l) => l.kind), ["lift", "run"]);
  // On skins 0.3 m/s up is a strong climber, not a lift.
  const skins: SkiPhase[] = [{ do: "walk", s: 1400, north: 1500, east: 0, up: 420 }, wait(300), ski(-1500, -420, 240)];
  assertEquals(legsOf(skins, { subSport: "backcountry" }).map((l) => [l.kind, Math.round(l.vertical_m / 10)]), [["climb", 42], ["run", 42]]);
  // Flat ground between two short steep parts, neither of them 30 m: one climb, whole.
  const steps: SkiPhase[] = [{ do: "walk", s: 120, north: 90, east: 0, up: 25 }, { do: "walk", s: 400, north: 420, east: 0, up: 0 },
    { do: "walk", s: 120, north: 90, east: 0, up: 25 }, wait(300), ski(-600, -50, 90)];
  assertEquals(legsOf(steps, { subSport: "backcountry" }).map((l) => [l.kind, Math.round(l.vertical_m / 10)]), [["climb", 5], ["run", 5]]);
  // A lift, then a walk to the next ridge.
  assertEquals(legsOf([lift(1800, 420, 360), { do: "walk", s: 120, north: 90, east: 0, up: 0 }, { do: "walk", s: 600, north: 300, east: 0, up: 90 }, ski(-1800, -500, 300)])
    .map((l) => l.kind), ["lift", "climb", "run"]);
  assertEquals(legsOf(DAY, { lapEvery: 100 }), legsOf(DAY));
});

Deno.test("legs: the watch's own runs win, with its figures; its missing lifts are the climbs between", () => {
  const phases = [wait(60), lift(1800, 420, 360), wait(60), ski(-900, -210, 120), wait(700), ski(-900, -210, 120), wait(60)];
  const run = { type: "skiRunSplit" as const, from: 480, to: 1420, descent: 433, distance: 2100, top: 17.5 };
  const legs = legsOf(phases, { splits: [run] });
  assertEquals(legs.map((l) => [l.kind, l.vertical_m > 400]), [["lift", true], ["run", true]], "one run, as the watch counted it");
  assertEquals([legs[1].from, legs[1].to, legs[1].vertical_m, legs[1].distance_m], [START + 480_000, START + 1_420_000, 433, 2100]);
  // Its top speed is not taken: ours is the middle of three records, or nothing.
  assertEquals(legsOf(phases, { splits: [{ ...run, top: 88 }] })[1].max_speed_mps, legs[1].max_speed_mps);
  assert(legs[1].max_speed_mps! < 17.5, "from the records");
  const both = legsOf(phases, { splits: [{ type: "skiLiftSplit", from: 60, to: 420, ascent: 421 }, run] });
  assertEquals(both.map((l) => [l.kind, l.vertical_m]), [["lift", 421], ["run", 433]]);
  // A backcountry watch marks descents. At a resort that type is not a ski run.
  const down = { ...run, type: "descentSplit" as const };
  assertEquals(legsOf(phases, { splits: [down], subSport: "backcountry" }).filter((l) => l.kind === "run").length, 1);
  assertEquals(legsOf(phases, { splits: [down] }).filter((l) => l.kind === "run").length, 2);
});

Deno.test("legs: a mark the height disagrees with is not believed, and the height says what happened there", () => {
  const phases = [wait(60), lift(1800, 420, 360), wait(60), ski(-1800, -420, 240), wait(60), lift(1800, 420, 360), wait(60), ski(-1800, -420, 240), wait(200)];
  const [up1, down1, up2, down2] = [1, 3, 5, 7].map((i) => when(phases, i));
  const run = (at: number[], descent = 420) => ({ type: "skiRunSplit" as const, from: at[0], to: at[1], descent });
  const kinds = (splits: NonNullable<Parameters<typeof skiFit>[1]>["splits"]) => legsOf(phases, { splits }).map((l) => l.kind);
  // Lifts called runs, each with a little descent of its own.
  assertEquals(kinds([run(up1, 12), run(down1), run(up2, 40), run(down2)]), ["lift", "run", "lift", "run"]);
  // One "run" over a lift and the run after it: both come from the height.
  assertEquals(kinds([run(down1), run([up2[0], down2[1]])]), ["lift", "run", "lift", "run"]);
  // Hardly any drop, by the watch's own count or by the height.
  assertEquals(kinds([run(down1), run(down2), run([down2[1] + 20, down2[1] + 120], 35)]), ["lift", "run", "lift", "run"]);
  assertEquals(kinds([run(down1, 20)]), ["lift", "run", "lift", "run"]);
});

Deno.test("legs: no height, no legs; a day off the mountain has none; one wild reading is not a summit", () => {
  assertEquals(deriveLegs({ samples: [], marks: [], backcountry: false }), []);
  assertEquals(legsOf([wait(600), { do: "walk", s: 600, north: 800, east: 0, up: 5 }]), []);
  const day = skiDayFromFit(skiFit(skiDay([wait(600)])));
  day.samples[300].ele = 5000;
  day.samples[400].speed = 300;
  assertEquals(deriveLegs(day), []);
});

Deno.test("legs: the watch switched off between two heights is neither a lift nor a run", () => {
  const day = skiDayFromFit(skiFit(skiDay([ski(-900, -210, 120), lift(900, 210, 200), ski(-900, -210, 120)])));
  const samples = day.samples.filter((_, i) => i < 120 || i > 318).map((s, i) => (i < 120 ? s : { ...s, t: s.t + 7_200_000 }));
  assertEquals(deriveLegs({ ...day, samples }).map((l) => l.kind), ["run", "run"]);
});

/** Twenty runs over the same slope: about seven hours. */
const BIG: SkiPhase[] = [{ do: "walk", s: 300, north: 260, east: 100, up: 5 }, ...Array.from({ length: 20 }, (_, i): SkiPhase[] => [
  wait(180), lift(1900, 430, 420, i * 3), wait(60), ski(-950, -200, 220, 300), ski(-950, -230, 230, -300 - i * 3),
]).flat(), { do: "walk", s: 300, north: -260, east: -100, up: -5 }];

Deno.test("route: a ski day keeps its turns inside the table's limits, and each leg's stretch of the line is that leg", () => {
  const day = skiDayFromFit(skiFit(skiDay(BIG)));
  const legs = deriveLegs(day);
  assertEquals(legs.length, 40);
  const track = skiTrack(day);
  const { route, placed } = deriveSkiRoute(track, 200, legs.map((l) => [l.from, l.to]));
  const bytes = route!.segments.join("").length;
  console.log(`  ${track.length} records -> ${route!.point_count} points, ${bytes} bytes, ${route!.segments.length} segments`);
  assert(route!.point_count > MAX_ROUTE_POINTS && route!.point_count <= MAX_SKI_ROUTE_POINTS, "points");
  assert(bytes <= 20_000, "bytes");
  assertEquals(route!.derivation_version, SKI_ROUTE_VERSION);
  // The trim is every route's: nothing stored is near the start or the finish.
  const line = route!.segments.map(decodePolyline);
  for (const p of line.flat()) for (const end of [track[0], track[track.length - 1]]) assert(haversine([p.lat, p.lon], [end.lat, end.lon]) >= 200, "trimmed");

  // What the phone does: walk the line by length, then cut it at the fractions.
  const total = line.reduce((n, s) => n + s.slice(1).reduce((m, p, i) => m + haversine([s[i].lat, s[i].lon], [p.lat, p.lon]), 0), 0);
  const vertices = line.flat();
  let walked = 0;
  const at = line.flatMap((s) => s.map((p, i) => {
    if (i > 0) walked += haversine([s[i - 1].lat, s[i - 1].lon], [p.lat, p.lon]);
    return walked / total;
  }));
  legs.forEach((l, i) => {
    const f = placed[i]!;
    const cut = vertices.filter((_, k) => at[k] >= f.start - 2e-6 && at[k] <= f.end + 2e-6);
    const own = track.filter((p) => p.t! >= l.from && p.t! <= l.to);
    // Every vertex of the cut is a point of that leg, and it reaches both of the leg's ends that are drawn.
    for (const p of cut) assert(own.some((q) => haversine([p.lat, p.lon], [q.lat, q.lon]) < 1), `leg ${i}`);
    const top = own.reduce((a, b) => (b.lat > a.lat ? b : a));
    assert(cut.some((p) => haversine([p.lat, p.lon], [top.lat, top.lon]) < 30), `leg ${i} reaches its top`);
    if (i > 0) assert(placed[i - 1]!.end <= f.start, "in order along the line");
  });
});

Deno.test("route: a leg wholly inside the privacy circles is placed nowhere; without GPS there are legs and no route", () => {
  const phases: SkiPhase[] = [lift(120, 40, 60), wait(60), ski(-120, -40, 30), wait(60), lift(1800, 420, 360), ski(-1800, -420, 240)];
  const day = skiDayFromFit(skiFit(skiDay(phases)));
  const legs = deriveLegs(day);
  assertEquals(legs.length, 4);
  const { placed } = deriveSkiRoute(skiTrack(day), 200, legs.map((l) => [l.from, l.to]));
  assertEquals(placed.map((p) => p === null), [true, true, false, false]);
  assertEquals(placed[2]!.start, 0);
  assertEquals(placed[3]!.end, 1);

  const dark = skiDayFromFit(skiFit(skiDay(phases), { gps: false }));
  assertEquals(deriveLegs(dark).length, 4);
  assertEquals(deriveSkiRoute(skiTrack(dark), 200, [[0, 1]]), { route: null, placed: [null] });
});

Deno.test("ingest: a ski file stores its legs and its fuller route; a run stores no legs", async () => {
  const store = new FakeStore();
  const bytes = skiFit(skiDay(BIG), { descent: 8650 });
  const r = await ingestParsed(store, U, "day.fit", bytes, parseActivityFile("day.fit", bytes), { source: "garmin", origin: "garmin_api", fidelity: 30, externalId: "1" });
  assertEquals([r.status, r.route], ["inserted", "stored"]);
  const row = store.activities[0];
  assertEquals([row.sport_raw, row.descent_m, row.avg_cadence], ["alpineSkiing:resort", 8650, null]);
  const legs = store.skiLegs.get(row.id)!;
  assertEquals(legs.map((l) => l.leg_index), legs.map((_, i) => i));
  assert(legs.length === 40 && legs.every((l) => l.start_fraction! < l.end_fraction!), "every leg placed");
  assertEquals(store.routes.get(row.id)!.derivation_version, SKI_ROUTE_VERSION);

  const page = { after: null, limit: 10 };
  assertEquals((await backfillRoutes(store, U, page)).unchanged, 1, "already current");
  // Routed before skiing was a sport: the next backfill derives it again, with its legs.
  store.routes.get(row.id)!.derivation_version = ROUTE_VERSION;
  store.skiLegs.clear();
  assertEquals((await backfillRoutes(store, U, page)).stored, 1);
  assertEquals(store.skiLegs.get(row.id)!.length, 40);
  // Corrected to a hike, it is drawn as one.
  store.corrected.set(row.id, "hike");
  assertEquals((await backfillRoutes(store, U, page)).stored, 1);
  assertEquals(store.routes.get(row.id)!.derivation_version, ROUTE_VERSION);
  assert(store.routes.get(row.id)!.point_count <= MAX_ROUTE_POINTS, "a walk's points");
});

Deno.test("ingest: legs that cannot be stored fail the route, never the import, and the backfill tries again", async () => {
  const store = new FakeStore();
  const keep = store.replaceSkiLegs;
  store.replaceSkiLegs = () => Promise.reject(new Error("store ski legs: down"));
  const bytes = skiFit(skiDay(DAY));
  const r = await ingestParsed(store, U, "day.fit", bytes, parseActivityFile("day.fit", bytes), { source: "garmin", origin: "garmin_api", fidelity: 30, externalId: "1" });
  assertEquals([r.status, r.route, store.routes.size], ["inserted", "failed", 0]);
  store.replaceSkiLegs = keep;
  assertEquals((await backfillRoutes(store, U, { after: null, limit: 10 })).stored, 1);
  assertEquals(store.skiLegs.get(r.activity_id!)!.length, 8);
});
