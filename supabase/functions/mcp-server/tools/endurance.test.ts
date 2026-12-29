//   deno test --allow-env --allow-net tools/endurance.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { summarizeStream, validSample } from "../lib/streams.ts";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetActivities, registerGetActivity, registerGetWellness } from "./endurance.ts";

const A1 = "00000000-0000-4000-8000-00000000a001";
const A2 = "00000000-0000-4000-8000-00000000a002";
const DUP = "00000000-0000-4000-8000-00000000a0d0";

const eligible = (yes: (origin: string) => boolean = () => true) => ({
  rpc: { origin_model_eligible: (a: unknown) => ({ data: yes((a as { p_origin: string }).p_origin) }) },
});

const activity = (id: string, extra: Record<string, unknown> = {}) => ({
  id, started_at: "2026-01-15T07:00:00Z", sport: "trail_run", sport_raw: "running:trail", name: "Hill run",
  elapsed_s: 1200, distance_m: 3570, ascent_m: 60, descent_m: 65, origin: "athlete_file", source: "fit_upload",
  source_device: "development 1", ...extra,
});

// ------------------------------------------------------------- activities

Deno.test("get_activities: owner-scoped read of the counted view, eligible rows only", async () => {
  const t = toolHarness(registerGetActivities, "get_activities", {
    v_live_activities: [activity(A1), activity(A2, { origin: "garmin_api", source: "garmin" })],
    v_activity_model_eligibility: [
      { activity_id: A1, model_eligible: true, origins: ["athlete_file", "garmin_api"], attribution: "Your own file" },
      { activity_id: A2, model_eligible: false, origins: ["garmin_api"], attribution: "Garmin" },
    ],
  });
  const body = payload(await t.run({}));
  assertEquals(t.calls[0].table, "v_live_activities");
  assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
  assertEquals(t.calls[1].table, "v_activity_model_eligibility");
  assertEquals(t.calls[1].filters[0], `eq:user_id=${TEST_USER}`);
  assertEquals(body.data.activities.map((a: { id: string }) => a.id), [A1]);
  assertEquals(body.data.activities[0].attribution, "Your own file");
  assertEquals(body.metadata.withheld, 1);
  assertStringIncludes(body.metadata.note, "withheld");
});

Deno.test("get_activities: an activity missing from the eligibility view is withheld, not shown", async () => {
  const t = toolHarness(registerGetActivities, "get_activities", {
    v_live_activities: [activity(A1)],
    v_activity_model_eligibility: [],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.activities, []);
  assertEquals(body.metadata.withheld, 1);
});

Deno.test("get_activities: sport and window filters; 28-day default", async () => {
  const t = toolHarness(registerGetActivities, "get_activities", {});
  await t.run({ sport: "trail_run", limit: 5 });
  assertEquals(t.calls[0].filters.includes("eq:sport=trail_run"), true);
  assertEquals(t.calls[0].range, [0, 99], "pages, then applies the limit to eligible rows");
  const gte = t.calls[0].filters.find((f) => f.startsWith("gte:started_at="))!;
  const expected = new Date(Date.now() - 28 * 86_400_000).toISOString().slice(0, 10);
  assertEquals(gte.slice("gte:started_at=".length, "gte:started_at=".length + 10), expected);
  const r = await toolHarness(registerGetActivities, "get_activities", {}).run({ from: "2026-02-10", to: "2026-02-01" });
  assertEquals(r.isError, true);
});

// --------------------------------------------------------------- activity

function detailFixtures(eligibleFlag = true) {
  return {
    activities: [{ id: A1, duplicate_of: null } as Record<string, unknown>],
    v_live_activities: [activity(A1)],
    v_activity_model_eligibility: [{ activity_id: A1, model_eligible: eligibleFlag, origins: ["athlete_file"], attribution: "Your own file" }],
    activity_laps: [{ activity_id: A1, user_id: TEST_USER, lap_index: 0, avg_gct_ms: 245 }],
    v_activity_running_dynamics: [{ avg_gct_ms: 245, gct_samples: 1190, avg_gct_balance_left_pct: 49.6 }],
    v_activity_descent: [{ source_descent_m: 65, computed_descent_m: 64.8, method: "altitude_ma5_v1" }],
    activity_streams: [
      { channel: "time", unit: "s", samples: [0, 1, 2, 3], sample_count: 4, stride_s: 1, power_source: null },
      { channel: "gct", unit: "ms", samples: [240, 0, null, 250], sample_count: 4, stride_s: 1, power_source: null },
      { channel: "power", unit: "W", samples: [280, 280, 280, 280], sample_count: 4, stride_s: 1, power_source: "native" },
    ],
  };
}

// What the app says the run says: coach_run_statuses, one run.
const SAYS = { rpc: { coach_run_statuses: () => ({ data: [{ activity_id: A1, code: "quiet", headline: "Easy run, as expected. 38 min.", support: null, checked: {} }] }) } };

Deno.test("get_activity: laps, dynamics, descent with provenance, summarized streams", async () => {
  const t = toolHarness(registerGetActivity, "get_activity", detailFixtures(), undefined, undefined, SAYS);
  const body = payload(await t.run({ activity_id: A1 }));
  for (const c of t.calls) assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} owner-scoped`);
  assertEquals(t.rpcCalls, [{ name: "coach_run_statuses", args: { p_user: TEST_USER, p_activities: [A1] } }]);
  assertEquals(body.data.status, { headline: "Easy run, as expected. 38 min.", support: null }, "the app's own line, first");
  assertEquals(body.data.laps, [{ lap_index: 0, avg_gct_ms: 245 }], "row keys stripped");
  assertEquals(body.data.running_dynamics.avg_gct_ms, 245);
  assertEquals(body.data.descent.method, "altitude_ma5_v1");
  assertEquals(body.data.descent.source_descent_m, 65);
  const ch = body.data.streams.map((s: { channel: string }) => s.channel);
  assertEquals(ch, ["gct", "power"], "time is the key, not a channel");
  const gct = body.data.streams[0];
  assertEquals([gct.valid, gct.mean, gct.min, gct.max], [2, 245, 240, 250], "0 while stopped is unknown");
  assertEquals(body.data.streams[1].power_source, "native");
});

Deno.test("get_activity: the weather with the run, no place asked for, and nothing resting on a withheld run", async () => {
  const c = { started_at: "2026-01-15T07:00:00Z", temp_c: 24, dew_c: 18, aqi: 40, wbgt_c: 23.8, heat_days: 2, slower: 0.039 };
  const run = async (before: boolean) => {
    const f = detailFixtures();
    const t = toolHarness(registerGetActivity, "get_activity", {
      ...f, v_activity_conditions: [c], v_live_activities: [activity(A1), activity(A2)],
      v_activity_model_eligibility: [...f.v_activity_model_eligibility, { activity_id: A2, model_eligible: before, origins: ["garmin_api"], attribution: "Garmin" }],
    }, undefined, undefined, SAYS);
    return { got: payload(await t.run({ activity_id: A1 })).data.conditions, call: t.calls.find((x) => x.table === "v_activity_conditions")! };
  };
  const { started_at: _, ...all } = c, yes = await run(true);
  assertEquals(yes.got, all);
  assertEquals(yes.call.filters.includes(`eq:user_id=${TEST_USER}`), true);
  assertEquals((await run(false)).got, { temp_c: 24, dew_c: 18, aqi: 40, wbgt_c: 23.8 });
  assertEquals(payload(await toolHarness(registerGetActivity, "get_activity", detailFixtures(), undefined, undefined, SAYS).run({ activity_id: A1 })).data.conditions, null);
});

Deno.test("get_activity: refused when the activity's source is not cleared", async () => {
  const r = await toolHarness(registerGetActivity, "get_activity", detailFixtures(false)).run({ activity_id: A1 });
  assertEquals(r.isError, true);
  assertStringIncludes(r.content[0].text, "not cleared");
});

Deno.test("get_activity: a duplicate's id resolves to the counted row", async () => {
  const f = detailFixtures();
  f.activities = [{ id: DUP, duplicate_of: A1 }];
  const t = toolHarness(registerGetActivity, "get_activity", f, undefined, undefined, SAYS);
  const body = payload(await t.run({ activity_id: DUP }));
  assertEquals([body.metadata.activity_id, body.metadata.resolved_from], [A1, DUP]);
  assertEquals(t.calls[1].filters.includes(`eq:id=${A1}`), true);
});

Deno.test("get_activity: another user's id is unknown, never forbidden", async () => {
  const r = await toolHarness(registerGetActivity, "get_activity", { activities: [] }).run({ activity_id: A1 });
  assertEquals(r.isError, true);
  assertStringIncludes(r.content[0].text, "No activity");
});

// --------------------------------------------------------------- wellness

Deno.test("get_wellness: per-origin policy, 7-day means with counts, no composite", async () => {
  const today = new Date().toISOString().slice(0, 10);
  const t = toolHarness(registerGetWellness, "get_wellness", {
    wellness_daily: [
      { day: today, source: "garmin", origin: "garmin_api", resting_hr: 46, hrv_overnight_ms: null, sleep_s: 27000 },
      { day: today, source: "garmin", origin: "manual", resting_hr: 50, hrv_overnight_ms: 60, sleep_s: null },
    ],
  }, undefined, undefined, eligible((o) => o === "manual"));
  const body = payload(await t.run({}));
  assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
  assertEquals(body.data.days.length, 1);
  assertEquals(body.data.mean_7d.resting_hr, { mean: 50, n: 1 });
  assertEquals(body.data.mean_7d.sleep_s, { mean: null, n: 0 });
  assertEquals(body.metadata.withheld, 1);
  assertEquals(JSON.stringify(body).includes("readiness"), false);
  const policyCalls = t.rpcCalls.filter((c) => c.name === "origin_model_eligible");
  assertEquals(policyCalls.length > 0 && policyCalls.every((c) => (c.args as { p_user: string }).p_user === TEST_USER), true);
});

Deno.test("get_wellness: a day with nothing but the watch's VO2 max is no night, shown or withheld", async () => {
  const none = { source: "garmin", origin: "garmin_api", resting_hr: null, hrv_overnight_ms: null, sleep_s: null };
  const t = toolHarness(registerGetWellness, "get_wellness", { wellness_daily: [{ day: "2026-09-10", ...none }] }, undefined, undefined, eligible((o) => o === "manual"));
  const body = payload(await t.run({ to: "2026-09-10" }));
  assertEquals([body.data.days, body.metadata.withheld], [[], 0]);
  assertEquals(t.calls[0].columns.includes("vo2max"), false, "and it is not read");
});

Deno.test("endurance tools are read-only", () => {
  for (const [reg, name] of [
    [registerGetActivities, "get_activities"],
    [registerGetActivity, "get_activity"],
    [registerGetWellness, "get_wellness"],
  ] as const) {
    assertEquals(toolHarness(reg, name, {}).meta.readOnly, true, name);
  }
});

// ---------------------------------------------------------------- streams

Deno.test("summarizeStream: buckets keyed by elapsed time, invalid samples unknown", () => {
  const s = { channel: "gct_balance", unit: "%", samples: [49, 51, 0, 100, 50, 50], sample_count: 6, stride_s: 1, power_source: null };
  const out = summarizeStream(s, [0, 10, 20, 30, 40, 50], 3);
  assertEquals(out.series, [[0, 50], [20, null], [40, 50]]);
  assertEquals([out.valid, out.mean], [4, 50]);
  assertEquals(validSample("altitude", 0), true, "zero altitude is a real altitude");
  assertEquals(validSample("gct", 0), false);
});

Deno.test("TP-6 summarizeStream: rr keeps its own clock (the running sum of its beats), not the time channel's", () => {
  const s = { channel: "rr", unit: "ms", samples: [1000, 1000, null, 1000, 150, 3500], sample_count: 6, stride_s: null, power_source: null };
  // The time channel says the run lasted 500 s; six beats do not.
  const out = summarizeStream(s, [0, 100, 200, 300, 400, 500], 3);
  assertEquals(out.series, [[0, 1000], [2, 1000], [3, null]], "elapsed from the beats; an invalid beat adds no time");
  assertEquals([out.samples, out.valid, out.mean], [6, 3, 1000]);
  assertEquals([validSample("rr", 199), validSample("rr", 200), validSample("rr", 3000), validSample("rr", 3001)],
    [false, true, true, false]);
});

// ------------------------------------------------ review fixes (PR #51)

Deno.test("get_activities: the limit counts SHOWN activities; a newer withheld one does not crowd out an older eligible one", async () => {
  const t = toolHarness(registerGetActivities, "get_activities", {
    v_live_activities: [
      activity(A2, { origin: "garmin_api", source: "garmin", started_at: "2026-01-16T07:00:00Z" }),
      activity(A1),
    ],
    v_activity_model_eligibility: [
      { activity_id: A1, model_eligible: true, origins: ["athlete_file"], attribution: "Your own file" },
      { activity_id: A2, model_eligible: false, origins: ["garmin_api"], attribution: "Garmin" },
    ],
  });
  const body = payload(await t.run({ limit: 1 }));
  assertEquals(body.data.activities.map((a: { id: string }) => a.id), [A1]);
  assertEquals(body.metadata.withheld, 1);
});

Deno.test("get_wellness: a historical `to` alone reads the 28 days ending there, anchored on it", async () => {
  const t = toolHarness(registerGetWellness, "get_wellness", {
    wellness_daily: [{ day: "2026-09-10", source: "garmin", origin: "manual", resting_hr: 48, hrv_overnight_ms: null, sleep_s: null }],
  }, undefined, undefined, eligible());
  const body = payload(await t.run({ to: "2026-09-10" }));
  assertEquals(t.calls[0].filters.includes("gte:day=2026-08-14"), true, t.calls[0].filters.join(" "));
  assertEquals(body.metadata.from, "2026-08-14");
  assertEquals(body.data.mean_7d.resting_hr, { mean: 48, n: 1 });
});

Deno.test("get_wellness: today is the athlete's local today (app_tz), not UTC's", async () => {
  const t = toolHarness(registerGetWellness, "get_wellness", { wellness_daily: [] }, "00000000-0000-4000-8000-0000000000f1", undefined, {
    rpc: { app_tz: () => ({ data: "Pacific/Kiritimati" }), origin_model_eligible: () => ({ data: true }) },
  });
  const body = payload(await t.run({}));
  const kiritimati = new Intl.DateTimeFormat("en-CA", { timeZone: "Pacific/Kiritimati" }).format(new Date());
  const expected = new Date(Date.parse(`${kiritimati}T00:00:00Z`) - 27 * 86_400_000).toISOString().slice(0, 10);
  assertEquals(body.metadata.from, expected);
});

Deno.test("origin policy: a database error is reported, not silently read as 'withheld'", async () => {
  const r = await toolHarness(registerGetWellness, "get_wellness", {
    wellness_daily: [{ day: "2026-09-10", source: "garmin", origin: "garmin_api", resting_hr: 48, hrv_overnight_ms: null, sleep_s: null }],
  }, undefined, undefined, { rpc: { origin_model_eligible: () => ({ data: null, error: { message: "boom" } }) } }).run({ to: "2026-09-10" });
  assertEquals(r.isError, true);
});

// ------------------------------------------------ review round 3 (PR #51)

Deno.test("get_activity: an import whose details never landed says so, rather than looking unrecorded", async () => {
  const f = detailFixtures();
  f.activities = [{ id: A1, duplicate_of: null, raw_file_path: "u/x.fit", details_written_at: null }];
  const body = payload(await toolHarness(registerGetActivity, "get_activity", f, undefined, undefined, SAYS).run({ activity_id: A1 }));
  assertEquals(body.metadata.details, "pending");
  assertStringIncludes(body.metadata.note, "NOT evidence");
  f.activities = [{ id: A1, duplicate_of: null, raw_file_path: "u/x.fit", details_written_at: "2026-01-16T08:00:00Z" }];
  const done = payload(await toolHarness(registerGetActivity, "get_activity", f, undefined, undefined, SAYS).run({ activity_id: A1 }));
  assertEquals([done.metadata.details, done.metadata.note], ["complete", undefined]);
  f.activities = [{ id: A1, duplicate_of: null, raw_file_path: null, details_written_at: null }];
  const summary = payload(await toolHarness(registerGetActivity, "get_activity", f, undefined, undefined, SAYS).run({ activity_id: A1 }));
  assertEquals(summary.metadata.details, "summary_only", "no file, no details by design");
});

Deno.test("get_wellness: a wide range is read in pages, ordered by its key", async () => {
  const t = toolHarness(registerGetWellness, "get_wellness", {
    wellness_daily: [{ day: "2024-01-01", source: "garmin", origin: "manual", resting_hr: 48, hrv_overnight_ms: null, sleep_s: null }],
  }, undefined, undefined, eligible(() => true));
  const body = payload(await t.run({ from: "2022-01-01", to: "2026-12-07" }));
  assertEquals(t.calls[0].range, [0, 499], "paged, not one capped read");
  assertEquals(body.metadata.count, 1);
});
