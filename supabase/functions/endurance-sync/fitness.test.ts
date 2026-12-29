// VO2 max and the watch's threshold heart rate: the /mac routes' checks, what a
// backfill reaches, and `run.sh fields`. The run itself, request by request, is
// held by phone_vectors.ts, which records it for the iPhone.
import { fieldReport, names } from "../../../scripts/garmin-mac/fields.ts";
import { parseArgs } from "../../../scripts/garmin-mac/pull.ts";
import { GarminClient } from "./garmin.ts";
import { runGarmin, storeTarget } from "./ingest.ts";
import { validateStatusPatch, validateVo2MaxRows } from "./mac.ts";
import { assert, assertEquals, FAKE_KEY, FakeStore, mockGarmin, type MockGarminOptions } from "./test_helpers.ts";

const NOW = new Date("2026-01-16T12:00:00Z");
const threw = (f: () => unknown) => {
  try {
    f();
  } catch {
    return true;
  }
  return false;
};

function setup(o: MockGarminOptions = {}) {
  const store = new FakeStore(), garmin = mockGarmin(o);
  store.knowsFitness = true;
  store.connections.set("u", { vaultSecret: "k", enabled: true, keyExpiresAt: null });
  store.vault.set("k", FAKE_KEY);
  const run = (opts = {}) => runGarmin(storeTarget(store, "u"), { fetchFn: garmin.fetchFn, now: () => NOW }, opts);
  const asked = () => garmin.calls.filter((c) => /metrics-service|biometric-service/.test(c.url)).map((c) => c.url);
  return { store, garmin, run, asked };
}

Deno.test("vo2max rows: bounded, one a day, nothing else let through", () => {
  assertEquals(validateVo2MaxRows([{ day: "2026-01-15", vo2max_running: 51.24, user_id: "x", origin: "manual" }], NOW), [{ day: "2026-01-15", vo2max_running: 51.2 }]);
  for (const r of [{ day: "2026-01-15", vo2max_running: 0 }, { day: "2026-01-15", vo2max_running: 99.96 }, { day: "2026-01-15" }, { day: "2027-01-15", vo2max_running: 50 }]) {
    assert(threw(() => validateVo2MaxRows([r], NOW)), JSON.stringify(r));
  }
  assert(threw(() => validateVo2MaxRows([1, 2].map(() => ({ day: "2026-01-15", vo2max_running: 50 })), NOW)), "one day twice");
  assertEquals(validateStatusPatch({ vo2max_through: "2026-01-15", threshold_ask_after: null }).vo2max_through, "2026-01-15");
});

Deno.test("fitness: Garmin refusing it leaves the run ok, and the next run does not ask", async () => {
  const { run, asked, store } = setup();
  const r = await run();
  assertEquals([r.status, r.fitness], ["ok", { vo2max: "refused", threshold: "refused" }]);
  assertEquals(asked().length, 2);
  assertEquals((await run()).fitness, undefined);
  assertEquals(asked().length, 2);
  assertEquals(store.status.get("u")?.last_error, null);
});

Deno.test("fitness: an answer that is only a gap in the names stores nothing and says so", async () => {
  const { run, store } = setup({ vo2max: [{ generic: { calendarDate: "2026-01-15", vo2Max: 51 } }], zones: [{ sport: "RUNNING" }] });
  assertEquals((await run()).fitness, { vo2max: "unreadable", threshold: "read" });
  assertEquals([store.vo2max.size, store.thresholds.length], [0, 0]);
});

Deno.test("fitness: a backfill reads years in requests Garmin accepts, and one that stops goes on from there", async () => {
  const { run, asked, store, garmin } = setup({ vo2max: [{ generic: { calendarDate: "2023-05-01", vo2MaxValue: 47 } }], zones: [] });
  const fetchFn = garmin.fetchFn;
  let n = 0;
  garmin.fetchFn = (i, init) => (i.includes("maxmet") && ++n === 2 ? Promise.resolve(new Response("", { status: 503 })) : fetchFn(i, init));
  const back = { since: new Date("2023-01-01T00:00:00Z"), limits: { floorDays: 1200 } };
  // run() holds the first fetchFn; go through the target by hand.
  const go = (now: Date, opts = {}) => runGarmin(storeTarget(store, "u"), { fetchFn: garmin.fetchFn, now: () => now }, opts);
  const r = await go(NOW, back);
  assertEquals([r.status, r.fitness?.vo2max], ["ok", "later"]);
  assertEquals(store.vo2max.get("u|2023-05-01"), 47);
  assertEquals(store.status.get("u")?.vo2max_through, "2024-01-01");
  await go(new Date("2026-01-17T13:00:00Z"), { limits: { floorDays: 1200 } });
  const ranges = asked().filter((u) => u.includes("maxmet")).map((u) => u.split("/").slice(-2).join(" ").replace("?sport=RUNNING", ""));
  assertEquals(ranges, ["2023-01-01 2024-01-01", "2023-12-30 2024-12-29", "2024-12-30 2025-12-30", "2025-12-31 2026-01-17"]);
  assertEquals(store.status.get("u")?.vo2max_through, "2026-01-17");
  void run;
});

Deno.test("run.sh fields: names and presence, never a value, for every answer Garmin can give", async () => {
  assertEquals(parseArgs(["fields"]).mode, "fields");
  assertEquals([...names([{ a: { b: 1, "2026-01-15": 2 }, c: null }])], ["[].a", "[].a.b"]);
  const report = async (o: MockGarminOptions) => {
    const g = mockGarmin(o);
    const r = await fieldReport(new GarminClient("t", g.fetchFn), NOW);
    assertEquals(g.calls.length, 3);
    assert(g.calls.every((c) => c.method === "GET"), "read only");
    return r;
  };
  const good = await report({
    vo2max: [{ userId: 987654, generic: { calendarDate: "2026-01-15", vo2MaxPreciseValue: 51.7, vo2MaxValue: 52 }, heatAltitudeAcclimation: { heatAcclimationPercentage: 37 } }],
    zones: [{ sport: "RUNNING", lactateThresholdHeartRateUsed: 168, maxHeartRateUsed: 187 }],
    activities: [{ activityId: 4455, startTimeGMT: "2026-01-15 07:00:00", vO2MaxValue: 52 }],
  });
  assertEquals(good.map((r) => r.answer), ["ok", "ok", "ok"]);
  assertEquals(good[0].expected, { "[].generic.calendarDate": true, "[].generic.vo2MaxPreciseValue": true, "[].generic.vo2MaxValue": true });
  assert(good[0].means.startsWith("Works as built") && good[1].means.startsWith("Works as built"), "both as built");
  assert(good[0].other_names.includes("[].heatAltitudeAcclimation.heatAcclimationPercentage"), "names it does not read are listed");
  for (const v of ["987654", "2026", "51.7", "168", "187", "4455", "37"]) assert(!JSON.stringify(good).includes(v), `a value was printed: ${v}`);

  const none = await report({});
  assertEquals(none.map((r) => r.answer), ["HTTP 404", "HTTP 404", "ok"]);
  assert(none[0].means.includes("does not give this"), "a refusal is said");
  const other = await report({ vo2max: [{ generic: { calendarDate: "2026-01-15", vo2Max: 51 } }], zones: { a: 1 }, activities: [] });
  assert(other[0].means.startsWith("The names are not") && other[1].means.startsWith("The names are not"), "other names are said");
  assert((await report({ vo2max: [], zones: [] }))[0].means.includes("no running VO2 max"), "nothing held is said");
});
