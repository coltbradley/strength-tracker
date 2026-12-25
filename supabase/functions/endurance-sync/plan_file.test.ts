// A running coach's workout files (ST-53 P4). The files are written by the
// repo's own encoder, whose bytes are checked against Garmin Connect's.
import { dateInName, plainLine, readPlanFile, readPlanFiles } from "./plan_file.ts";
import { handle, type HandlerDeps, routeOf } from "./handler.ts";
import { Encoder, Profile } from "@garmin/fitsdk";
import { assert, assertEquals, assertRejects, FakeStore, FIXTURE, makeZip, mockGarmin, testBudget } from "./test_helpers.ts";

// deno-lint-ignore no-explicit-any
type Any = any;
const handlerDeps = (store: FakeStore): HandlerDeps => ({
  store, garmin: { fetchFn: mockGarmin().fetchFn, now: () => new Date("2026-12-25T12:00:00Z") },
  resolveUser: () => Promise.resolve("11111111-1111-4111-8111-111111111111"), sweepSecret: null, budget: testBudget(), log: () => {},
});
const M = (Profile as Any).MesgNum;

/** A workout file from raw messages: field values as the SDK's own encoder takes them. */
function workout(steps: Any[], over: Any = {}, type = "workout"): Uint8Array {
  const e = new (Encoder as Any)();
  e.onMesg(M.FILE_ID, { type, manufacturer: "development", product: 1, serialNumber: 1, timeCreated: new Date("2026-12-01T00:00:00Z") });
  e.onMesg(M.WORKOUT, { sport: "running", wktName: "5 x 1 km", numValidSteps: steps.length, ...over });
  steps.forEach((s, i) => e.onMesg(M.WORKOUT_STEP, { messageIndex: i, ...s }));
  return new Uint8Array(e.close());
}
const time = (s: number) => ({ durationType: "time", durationValue: s * 1000 });
const dist = (m: number) => ({ durationType: "distance", durationValue: m * 100 });
const again = (from: number, n: number) => ({ durationType: "repeatUntilStepsCmplt", durationValue: from, targetValue: n });
const open = { targetType: "open" };

const INTERVALS = [
  { ...time(900), ...open, intensity: "warmup" },
  { ...dist(1000), targetType: "speed", targetValue: 0, customTargetValueLow: 3846, customTargetValueHigh: 4000, intensity: "active", notes: "Relaxed\nshoulders" },
  { ...time(120), ...open, intensity: "recovery" },
  again(1, 5),
  { ...time(600), ...open, intensity: "cooldown" },
];

Deno.test("plan file: steps, repeats, paces and the coach's words; no total it cannot add up", () => {
  const r = readPlanFile("wk1/2026-12-29 intervals.fit", workout(INTERVALS));
  assertEquals(r.session, {
    title: "5 x 1 km",
    description: "Step 2: Relaxed shoulders",
    steps: [
      { kind: "warm_up", duration_s: 900 },
      { kind: "work", repeats: 5, distance_m: 1000, target: "4:10-4:20/km" },
      { kind: "recovery", repeats: 5, duration_s: 120 },
      { kind: "cool_down", duration_s: 600 },
    ],
  });
  assertEquals([r.unreadable, r.date_in_name], [[], "2026-12-29"]);
});

Deno.test("plan file: a total when every step has one, repeats counted", () => {
  const km = readPlanFile("a.fit", workout([{ ...dist(2000), ...open }, { ...dist(400), ...open }, again(1, 10)]));
  assertEquals([km.session.distance_km, km.session.duration_min], [6, undefined]);
  const min = readPlanFile("a.fit", workout([{ ...time(2700), ...open }]));
  assertEquals([min.session.distance_km, min.session.duration_min], [undefined, 45]);
});

Deno.test("plan file: heart rate and power targets as the file gives them", () => {
  const t = (targetType: string, low: number, high: number, zone = 0) =>
    readPlanFile("a.fit", workout([{ ...time(60), targetType, targetValue: zone, customTargetValueLow: low, customTargetValueHigh: high }])).session.steps![0].target;
  assertEquals(t("heartRate", 240, 250), "140-150 bpm");
  assertEquals(t("heartRate", 70, 80), "70-80% of max heart rate");
  assertEquals(t("heartRate", 0, 0, 2), "heart rate zone 2");
  assertEquals(t("power", 1250, 1250), "250 W");
  assertEquals(t("power", 90, 95), "90-95% of FTP");
});

Deno.test("plan file: what it cannot say is listed, never guessed", () => {
  const r = readPlanFile("a.fit", workout([
    { durationType: "open", ...open },
    { durationType: "hrLessThan", durationValue: 220, ...open },
    { ...time(60), targetType: "cadence", targetValue: 0, customTargetValueLow: 85, customTargetValueHigh: 90 },
    { ...time(60), targetType: "speed", targetValue: 0, customTargetValueLow: 0, customTargetValueHigh: 4000 },
    again(9, 3),
  ]));
  assertEquals(r.unreadable, ["a repeat it does not describe", "how long step 2 is", "the target of step 3", "the target of step 4"]);
  assertEquals(r.session.duration_min, undefined, "an open step means no total");
  const nested = readPlanFile("a.fit", workout([{ ...dist(200), ...open }, again(0, 4), { ...dist(400), ...open }, again(0, 2)]));
  assertEquals(nested.session.steps, [{ kind: "other", repeats: 8, distance_m: 200 }, { kind: "other", repeats: 2, distance_m: 400 }]);
  assertEquals([nested.session.distance_km, nested.unreadable], [2.4, ["repeats inside repeats, shown as totals"]]);
});

Deno.test("plan file: another person's text is one bounded line, and a nameless file is named by its file", () => {
  assertEquals(plainLine("a\u202eb\u0000\nc  d", 80), "a b c d");
  assertEquals(plainLine("😀".repeat(90), 80), "😀".repeat(80));
  const r = readPlanFile("dir/Easy 45.fit", workout([{ ...time(60), ...open }], { wktName: undefined }));
  assertEquals(r.session.title, "Easy 45");
  assertEquals([dateInName("run 2026-02-30.fit"), dateInName("120261-01-01"), dateInName("x_2026-02-28_y")], [null, null, "2026-02-28"]);
});

Deno.test("plan file: an activity, another sport, a damaged file: refused with the reason, the others still read", async () => {
  const bad = workout(INTERVALS);
  bad[40] ^= 0xff;
  assertEquals(readPlanFiles([
    { name: "run.fit", bytes: FIXTURE },
    { name: "ride.fit", bytes: workout(INTERVALS, { sport: "cycling" }) },
    { name: "bad.fit", bytes: bad },
    { name: "ok.fit", bytes: workout(INTERVALS) },
  ]).map((r) => r.status === "read" ? r.session.title : r.error), [
    "this is a recorded activity, not a planned workout", "not a running workout", "FIT file failed its integrity check (CRC or size)", "5 x 1 km",
  ]);
  await assertRejects(() => Promise.resolve().then(() => readPlanFile("a.txt", new Uint8Array(20))), /not a FIT file/, "not FIT");
});

Deno.test("plan file: this repo's own workout encoder reads back", async () => {
  const { encodeWorkout } = await import("../../../scripts/garmin-workouts/fit-workout.mjs");
  const spec = JSON.parse(Deno.readTextFileSync(new URL("../../../scripts/garmin-workouts/examples/pace-intervals.json", import.meta.url)));
  const r = readPlanFile("a.fit", new Uint8Array((encodeWorkout as Any)(spec).bytes));
  assertEquals([r.session.title, r.session.steps?.length, r.session.steps?.[1], r.unreadable],
    [spec.name, 4, { kind: "work", repeats: 5, distance_m: 1000, target: "4:10-4:20/km" }, []]);
});

Deno.test("/plan-files: a ZIP is read and nothing is stored; signed out is 401, nothing to read is 422", async () => {
  assertEquals(routeOf("/endurance-sync/plan-files"), "plan-files");
  const store = new FakeStore();
  const zip = await makeZip([{ name: "mon.fit", bytes: workout(INTERVALS) }, { name: "run.fit", bytes: FIXTURE }, { name: "readme.txt", bytes: new TextEncoder().encode("hi") }]);
  const post = (body: BodyInit) => new Request("http://x/endurance-sync/plan-files?name=week.zip", { method: "POST", body });
  const res = await handle(post(new Uint8Array(zip)), handlerDeps(store));
  const body = await res.json();
  assertEquals([res.status, body.results.map((r: Any) => r.status), body.skipped], [200, ["read", "rejected"], 1]);
  assert(/^[0-9a-f]{64}$/.test(body.source_ref), "the upload's hash");
  assertEquals(store.activities.length, 0, "nothing is stored");
  assertEquals((await handle(post(FIXTURE), handlerDeps(store))).status, 422, "only an activity");
  assertEquals((await handle(post("hello"), handlerDeps(store))).status, 422, "no FIT at all");
  assertEquals((await handle(post(FIXTURE), { ...handlerDeps(store), resolveUser: () => Promise.resolve(null) })).status, 401);
});
