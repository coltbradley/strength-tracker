// The owner's Mac pull end to end: runGarmin on "the Mac" with remoteTarget,
// whose requests go straight into handle() over an in-memory store, and a
// mocked Garmin. No network, no Supabase, no real key or token.
import { sha256Hex } from "./garmin.ts";
import { handle, type HandlerDeps } from "./handler.ts";
import { type GarminRunResult, runGarmin } from "./ingest.ts";
// The Mac's backfill loop itself (scripts/garmin-mac/pull.ts), so the pass
// logic is tested here, where CI runs it with endurance-sync's import map.
import { backfill, BACKFILL_LIMITS, hourlyPull, parseArgs, routeBackfill } from "../../../scripts/garmin-mac/pull.ts";
import { parseActivityFile } from "./parse.ts";
import { INGEST_TOKEN_HEADER, validateStatusPatch, validateWeightSamples, validateWellnessRows } from "./mac.ts";
import { MAC_KEY_SOURCE, type MacSecrets, remoteTarget } from "./remote_target.ts";
import type { CachedToken } from "./garmin.ts";
import {
  assert,
  assertEquals,
  assertRejects,
  FAKE_KEY,
  FakeStore,
  FIXTURE,
  gpsFit,
  loop,
  makeZip,
  mockGarmin,
  type MockGarminOptions,
  testBudget,
  untouchableBudget,
} from "./test_helpers.ts";

const U = "owner";
const NOW = new Date("2026-01-16T12:00:00Z");
const TOKEN = `stgd_${"a".repeat(64)}`;
const URL_BASE = "https://example.test/functions/v1/endurance-sync";

async function setup(pullMode: "mac" | "server" = "mac") {
  const store = new FakeStore();
  store.connections.set(U, { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: "2026-12-01T00:00:00Z", pullMode });
  store.devices.set(await sha256Hex(TOKEN), { deviceId: "dev-1", userId: U });
  const logs: Record<string, unknown>[] = [];
  // The Mac pull is not an athlete's request: every test here would fail on a touch (ST-141).
  const budget = untouchableBudget();
  const deps: HandlerDeps = {
    store,
    garmin: { fetchFn: () => Promise.reject(new Error("the server must not call Garmin")), now: () => NOW },
    resolveUser: () => Promise.resolve(null),
    sweepSecret: "sweep",
    budget,
    log: (f) => logs.push(f),
  };
  const server = { calls: [] as string[], fail: null as null | ((path: string) => Response | null) };
  const serverFetch = (input: string, init?: RequestInit) => {
    const path = new URL(input).pathname;
    server.calls.push(path);
    const failed = server.fail?.(path);
    if (failed) return Promise.resolve(failed);
    return handle(new Request(input, init), deps);
  };
  let bearer: CachedToken | null = null;
  const secrets: MacSecrets = {
    garminKey: () => Promise.resolve(FAKE_KEY),
    readBearer: () => Promise.resolve(bearer),
    saveBearer: (t) => {
      bearer = t;
      return Promise.resolve();
    },
    dropBearer: () => {
      bearer = null;
      return Promise.resolve();
    },
  };
  const target = remoteTarget({ functionUrl: URL_BASE, ingestToken: TOKEN, fetchFn: serverFetch, secrets });
  return { store, deps, logs, server, target, secrets, budget, bearer: () => bearer };
}

function summary(id: number, startGmt: string) {
  return {
    activityId: id, activityName: `Run ${id}`, startTimeGMT: startGmt,
    activityType: { typeKey: "trail_running" }, duration: 1200, distance: 3570, elevationGain: 60, elevationLoss: 65,
  };
}

const garminOpts = async (): Promise<MockGarminOptions> => ({
  activities: [summary(101, "2026-01-15 07:00:00")],
  downloads: { "101": await makeZip([{ name: "101_ACTIVITY.fit", bytes: FIXTURE, deflate: true }]) },
  hrv: { hrvSummaries: [{ calendarDate: "2026-01-15", lastNightAvg: 52.34 }] },
  restingHr: 48,
  sleepS: 27000,
  weights: { dailyWeightSummaries: [{ allWeightMetrics: [{ samplePk: 9, timestampGMT: Date.parse("2026-01-15T06:30:00Z"), weight: 72345, sourceType: "INDEX_SCALE" }] }] },
});

Deno.test("mac pull: one run lands the FIT, wellness and weight as a server pull would, parsed server-side", async () => {
  const s = await setup();
  const g = mockGarmin(await garminOpts());
  const r = await runGarmin(s.target, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals(r.status, "ok", JSON.stringify(r.errors));
  assertEquals(r.activities?.inserted, 1);
  const a = s.store.activities[0];
  assertEquals([a.source, a.external_id, a.origin, a.fidelity], ["garmin", "101", "garmin_api", 30]);
  assertEquals(a.name, "Run 101");
  assert((s.store.laps.get(a.id) ?? []).length > 0, "laps written by the server's parse");
  assert(a.details_written_at, "details stamped");
  assert(s.store.files.size === 1, "original stored");
  const w = s.store.wellness.get(`${U}|2026-01-15`);
  assertEquals([w?.resting_hr, w?.hrv_overnight_ms, w?.sleep_s, w?.origin], [48, 52.3, 27000, "garmin_api"]);
  assertEquals(s.store.bodyweight.map((b) => [b.external_id, b.weight_kg]), [["9", 72.35]]);
  const st = s.store.status.get(U)!;
  assertEquals(st.pulled_by, "mac");
  assertEquals(st.last_success_at, NOW.toISOString());
  assertEquals(st.last_error, null);
  // The key went to Garmin only; the cached bearer stays on the Mac.
  assertEquals(g.tokensMinted, 1);
  assert(s.bearer() !== null, "bearer cached in the Mac's secrets");
  assertEquals(s.store.tokens.size, 0);
  assert(!JSON.stringify(s.logs).includes(TOKEN), "token never logged");
  // A second run holds everything already and mints no new token.
  const again = await runGarmin(s.target, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([again.status, again.activities?.already_held, again.activities?.inserted], ["ok", 1, 0]);
  assertEquals(g.tokensMinted, 1);
  // Every /mac and /mac/file call above went past the athlete's budget untouched (ST-141).
  assert(s.server.calls.length > 5, `the Mac made its calls (${s.server.calls.length})`);
  assertEquals(s.budget.touched, [], "the Mac pull never consults the budget");
});

Deno.test("mac pull: a file the server cannot parse comes back as a parse error and the summary is held", async () => {
  const s = await setup();
  const o = await garminOpts();
  o.downloads = { "101": new TextEncoder().encode("not a fit file at all") };
  const g = mockGarmin(o);
  const r = await runGarmin(s.target, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals(r.activities?.summary_only, 1);
  const a = s.store.activities[0];
  assertEquals([a.fidelity, a.raw_file_path, a.ascent_m], [10, null, 60]);
});

Deno.test("mac pull: the function down during a file stops the stage and keeps the start pending", async () => {
  const s = await setup();
  const o = await garminOpts();
  o.activities = [summary(101, "2026-01-15 07:00:00"), summary(102, "2026-01-15 18:00:00")];
  o.downloads = { ...o.downloads, "102": o.downloads!["101"] };
  s.server.fail = (p) => (p.endsWith("/mac/file") ? new Response("bad gateway", { status: 502 }) : null);
  const g = mockGarmin(o);
  const r = await runGarmin(s.target, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([r.status, r.retryable], ["failed", true]);
  assertEquals(s.store.activities.length, 0);
  assertEquals(s.store.status.get(U)!.activities_pending_from, "2026-01-15T07:00:00.000Z");
  // Wellness and weight still ran.
  assert(s.store.wellness.size > 0 && s.store.bodyweight.length === 1, "other stages unaffected");
  // Next run, with the function back, finishes both.
  s.server.fail = null;
  const r2 = await runGarmin(s.target, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([r2.status, r2.activities?.inserted], ["ok", 1]);
  assertEquals(r2.activities?.duplicates, 1); // same fixture twice: the second copy dedupes in SQL's place
});

Deno.test("mac backfill: an activity with no original file (404) does not end it while wellness is still pending (#162)", async () => {
  const s = await setup();
  const o = await garminOpts();
  // 202 is a manual entry, the newest activity: Garmin lists it and has no
  // file for it, so every pass's listing (from the newest held, less the
  // overlap) asks for it again.
  o.activities = [summary(101, "2025-12-01 07:00:00"), summary(202, "2026-01-15 07:00:00")];
  const g = mockGarmin(o);
  const logs: Record<string, unknown>[] = [];
  const waits: number[] = [];
  const code = await backfill(s.target, { fetchFn: g.fetchFn, now: () => NOW, log: (f) => logs.push(f) }, {
    since: "2025-11-17",
    maxPasses: 20,
    lost: () => false,
    // Two weeks of wellness a pass, so its history takes several passes.
    limits: { ...BACKFILL_LIMITS, wellnessDaysPerRun: 14 },
    wait: (ms) => {
      waits.push(ms);
      return Promise.resolve();
    },
  });
  const passes = logs.filter((l) => l.event === "backfill_pass").map((l) => l.result as GarminRunResult);
  assertEquals(code, 0, JSON.stringify(passes.map((r) => [r.status, r.errors])));
  assert(passes.length > 2, `wellness took several passes (${passes.length})`);
  assertEquals(passes.map((r) => r.status), passes.map(() => "ok"), "no pass failed on the file-less activity");
  assertEquals(passes.map((r) => r.activities?.no_file), passes.map(() => 1), "counted on every pass that listed it");
  assertEquals([passes[0].activities?.inserted, passes[0].activities?.summary_only], [1, 1]);
  assertEquals(waits, [], "no failed pass to back off from");
  const progress = await s.target.readProgress();
  assertEquals(
    [progress.activities_pending_from, progress.wellness_backfill_next, progress.weight_pending_from],
    [null, null, null],
    "every stage through",
  );
  assertEquals(s.store.wellness.size, 61, "2025-11-17 through 2026-01-16, every day");
  const manual = s.store.activities.find((a) => a.external_id === "202")!;
  assertEquals([manual.fidelity, manual.raw_file_path], [10, null]);
  assertEquals(s.store.activities.length, 2, "held once, not once a pass");
  assertEquals(s.store.status.get(U)!.last_error, null);
  assertEquals(logs.filter((l) => l.event === "garmin_activity_no_file").length, passes.length);
  assertEquals(logs.at(-1), { event: "backfill_done", since: "2025-11-17", complete: true });
});

Deno.test("mac backfill: an activity imported from a GPX (no .fit in its download) does not end it while wellness is still pending", async () => {
  const s = await setup();
  const o = await garminOpts();
  // 303 was imported into Garmin from a GPX file, the newest activity: its
  // download is a ZIP holding the .gpx and no .fit, and every pass's listing
  // (from the newest held, less the overlap) asks for it again.
  o.activities = [summary(101, "2025-12-01 07:00:00"), summary(303, "2026-01-15 07:00:00")];
  const gpx = new TextEncoder().encode(`<?xml version="1.0"?><gpx version="1.1" creator="x"><trk><trkseg></trkseg></trk></gpx>`);
  o.downloads = { ...o.downloads, "303": await makeZip([{ name: "Lunch_Run.gpx", bytes: gpx, deflate: true }]) };
  const g = mockGarmin(o);
  const logs: Record<string, unknown>[] = [];
  const waits: number[] = [];
  const code = await backfill(s.target, { fetchFn: g.fetchFn, now: () => NOW, log: (f) => logs.push(f) }, {
    since: "2025-11-17",
    maxPasses: 20,
    lost: () => false,
    // Two weeks of wellness a pass, so its history takes several passes.
    limits: { ...BACKFILL_LIMITS, wellnessDaysPerRun: 14 },
    wait: (ms) => {
      waits.push(ms);
      return Promise.resolve();
    },
  });
  const passes = logs.filter((l) => l.event === "backfill_pass").map((l) => l.result as GarminRunResult);
  assertEquals(code, 0, JSON.stringify(passes.map((r) => [r.status, r.errors])));
  assert(passes.length > 2, `wellness took several passes (${passes.length})`);
  assertEquals(passes.map((r) => r.status), passes.map(() => "ok"), "no pass failed on the GPX original");
  assertEquals(passes.map((r) => r.activities?.non_fit_file), passes.map(() => 1), "counted on every pass that listed it");
  assertEquals(passes.map((r) => r.activities?.no_file), passes.map(() => 0), "not a 404");
  assertEquals([passes[0].activities?.inserted, passes[0].activities?.summary_only], [1, 1]);
  assertEquals(waits, [], "no failed pass to back off from");
  const progress = await s.target.readProgress();
  assertEquals(
    [progress.activities_pending_from, progress.wellness_backfill_next, progress.weight_pending_from],
    [null, null, null],
    "every stage through",
  );
  assertEquals(s.store.wellness.size, 61, "2025-11-17 through 2026-01-16, every day");
  const imported = s.store.activities.find((a) => a.external_id === "303")!;
  assertEquals([imported.fidelity, imported.raw_file_path], [10, null]);
  assertEquals(s.store.activities.length, 2, "held once, not once a pass");
  assertEquals(s.store.status.get(U)!.last_error, null);
  const lines = logs.filter((l) => l.event === "garmin_activity_non_fit_file");
  assertEquals(lines.length, passes.length, "one line a pass");
  assertEquals(lines[0].activities, [{ activity_id: "303", extensions: ["gpx"] }]);
  assert(!JSON.stringify(logs).includes("Lunch_Run"), "never the file's name");
  assertEquals(logs.at(-1), { event: "backfill_done", since: "2025-11-17", complete: true });
});

Deno.test("mac routes: unknown and revoked tokens are refused before anything is read", async () => {
  const s = await setup();
  const call = (token: string | null) =>
    handle(
      new Request(`${URL_BASE}/mac`, {
        method: "POST",
        headers: token ? { [INGEST_TOKEN_HEADER]: token } : {},
        body: JSON.stringify({ op: "progress" }),
      }),
      s.deps,
    );
  assertEquals((await call(null)).status, 401);
  assertEquals((await call("Bearer something")).status, 401);
  assertEquals((await call(`stgd_${"b".repeat(64)}`)).status, 401);
  assertEquals((await call(TOKEN)).status, 200);
  s.store.devices.get(await sha256Hex(TOKEN))!.expiresAt = "2020-01-01T00:00:00Z";
  assertEquals((await call(TOKEN)).status, 401, "expired");
  s.store.devices.get(await sha256Hex(TOKEN))!.expiresAt = undefined;
  s.store.devices.get(await sha256Hex(TOKEN))!.revoked = true;
  assertEquals((await call(TOKEN)).status, 401, "revoked");
});

Deno.test("mac routes: a connection the server pulls refuses every write from a device", async () => {
  const s = await setup("server");
  const c = await s.target.connection();
  assertEquals(c?.pullMode, "server");
  assertEquals(c?.vaultSecret, MAC_KEY_SOURCE);
  await assertRejects(() => s.target.writeStatus({ last_attempt_at: NOW.toISOString() }), /HTTP 409/, "status refused");
  await assertRejects(() => s.target.upsertWellness([]), /HTTP 409/, "wellness refused");
  assertEquals(s.store.status.get(U), undefined);
});

Deno.test("mac routes: a device cannot claim to be the server, and writes only known status fields", async () => {
  assertEquals(validateStatusPatch({ last_error: null }).pulled_by, "mac");
  let threw = false;
  try {
    validateStatusPatch({ pulled_by: "server" });
  } catch {
    threw = true;
  }
  assert(threw, "pulled_by is not a writable field");
  for (const bad of [{ user_id: "x" }, { wellness_through: "2026-02-30" }, { last_success_at: "yesterday" }, { last_result: "x" }]) {
    let t = false;
    try {
      validateStatusPatch(bad);
    } catch {
      t = true;
    }
    assert(t, `refused ${JSON.stringify(bad)}`);
  }
});

Deno.test("mac routes: wellness and weight are bounded like the parsers bound them", () => {
  const ok = validateWellnessRows([{ day: "2026-01-01", resting_hr: 50, hrv_overnight_ms: 41.26, sleep_s: null, user_id: "someone-else", source: "x" }], NOW);
  assertEquals(ok, [{ day: "2026-01-01", source: "garmin", origin: "garmin_api", resting_hr: 50, hrv_overnight_ms: 41.3, sleep_s: null }]);
  for (const bad of [
    [{ day: "2026-01-01", resting_hr: 0 }],
    [{ day: "2026-01-01", hrv_overnight_ms: 1000 }],
    [{ day: "2026-01-01", sleep_s: 90000 }],
    [{ day: "2026-01-01" }],
    [{ day: "01/01/2026", resting_hr: 50 }],
    [{ day: "1999-12-31", resting_hr: 50 }],
    [{ day: "2026-01-18", resting_hr: 50 }],
  ]) {
    let t = false;
    try {
      validateWellnessRows(bad, NOW);
    } catch {
      t = true;
    }
    assert(t, `refused ${JSON.stringify(bad)}`);
  }
  assertEquals(
    validateWeightSamples([{ external_id: "1", measured_at: "2026-01-01T06:00:00Z", weight_kg: 70.456, source_device: null }], NOW),
    [{ external_id: "1", measured_at: "2026-01-01T06:00:00.000Z", weight_kg: 70.46, source_device: null }],
  );
  for (const bad of [
    [{ external_id: "", measured_at: "2026-01-01T06:00:00Z", weight_kg: 70 }],
    [{ external_id: "1", measured_at: "2027-01-01T06:00:00Z", weight_kg: 70 }],
    [{ external_id: "1", measured_at: "2026-01-01T06:00:00Z", weight_kg: 0 }],
    [{ external_id: "1", measured_at: "1999-12-31T23:00:00Z", weight_kg: 70 }],
  ]) {
    let t = false;
    try {
      validateWeightSamples(bad, NOW);
    } catch {
      t = true;
    }
    assert(t, `refused ${JSON.stringify(bad)}`);
  }
});

Deno.test("server: the sweep skips a Mac-pulled connection and /poll answers without calling Garmin", async () => {
  const s = await setup("mac");
  s.store.connections.set("other", { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: null });
  const sweep = await handle(new Request(`${URL_BASE}/sweep`, { method: "POST", headers: { "x-sweep-secret": "sweep" } }), {
    ...s.deps,
    garmin: { fetchFn: () => Promise.reject(new Error("offline")), now: () => NOW },
  });
  const body = await sweep.json();
  assertEquals(Object.keys(body.results), ["other"]);
  assertEquals(s.budget.touched, [], "the sweep never consults an athlete's budget");
  // /poll is the athlete's own request, so it is charged (ST-141).
  const budget = testBudget({ now: () => NOW });
  const poll = await handle(new Request(`${URL_BASE}/poll`, { method: "POST" }), {
    ...s.deps,
    resolveUser: () => Promise.resolve(U),
    budget,
  });
  const pb = await poll.json();
  assertEquals([poll.status, pb.result.status], [200, "mac_pull"]);
  assertEquals(s.store.status.get(U), undefined);
  assertEquals(budget.store.charges.map((c) => [c.userId, c.requests, c.ok]), [[U, 1, true]]);
});

// ------------------------------------------------------------ routes (ST-178)

Deno.test("mac: a Garmin file sent through /mac/file gets its route; run.sh routes backfills from the stored files", async () => {
  const s = await setup("mac");
  const fits = [gpsFit(loop(1500, 900), { serial: 501 }), gpsFit(loop(900, 900), { serial: 502 }), FIXTURE];
  const ids: string[] = [];
  for (const [i, fit] of fits.entries()) {
    const r = await s.target.ingestGarminFile(`${700 + i}`, `${700 + i}.fit`, fit, parseActivityFile("x.fit", fit), null);
    ids.push(r.activity_id!);
    assertEquals(r.route, i < 2 ? "stored" : "none", `file ${i}`);
  }
  assertEquals(s.logs.filter((l) => l.op === "file").map((l) => l.route), ["stored", "stored", "none"]);

  // As before ST-178: no routes. The Mac pages /mac routes to the end; the server derives.
  s.store.routes.clear();
  const lines: Record<string, unknown>[] = [];
  assertEquals(await routeBackfill(s.target, (f) => lines.push(f), { after: null, limit: 2 }), 0);
  assertEquals(lines.map((l) => [l.event, l.next ?? null]), [
    ["routes_start", null], ["routes_page", ids[1]], ["routes_page", null], ["routes_done", null],
  ]);
  assertEquals(lines[3], { event: "routes_done", checked: 3, stored: 2, none: 1, unchanged: 0, failed: 0 });
  assertEquals([...s.store.routes.keys()].sort(), ids.slice(0, 2));
  // Resumable from a logged cursor, and a re-run downloads nothing it has.
  s.store.rawFileReads = [];
  assertEquals(await routeBackfill(s.target, () => {}, { after: ids[0] }), 0);
  assertEquals(s.store.rawFileReads.length, 1, "only the treadmill file, which has no route to be current");
});

Deno.test("mac: the routes op takes only an activity id as its cursor, and only for a Mac-pulled connection", async () => {
  const s = await setup("mac");
  const post = (deps: HandlerDeps, body: unknown) =>
    handle(
      new Request(`${URL_BASE}/mac`, { method: "POST", headers: { [INGEST_TOKEN_HEADER]: TOKEN }, body: JSON.stringify(body) }),
      deps,
    );
  assertEquals((await post(s.deps, { op: "routes", after: "not-an-id" })).status, 400);
  assertEquals((await post(s.deps, { op: "routes", after: "00000000-0000-4000-8000-00000000000A" })).status, 400, "lowercase, as Postgres prints it");
  const ok = await post(s.deps, { op: "routes", after: null, limit: 500 });
  assertEquals([ok.status, (await ok.json()).next], [200, null]);
  const server = await setup("server");
  assertEquals((await post(server.deps, { op: "routes" })).status, 409);
});

Deno.test("mac: run.sh routes stops with its cursor when the function cannot be reached, and on a page that does not move", async () => {
  const lines: Record<string, unknown>[] = [];
  const down = { backfillRoutes: () => Promise.reject(new Error("endurance-sync routes failed (HTTP 503)")) };
  assertEquals(await routeBackfill(down, (f) => lines.push(f), { after: "00000000-0000-4000-8000-000000000001" }), 1);
  assertEquals([lines[1].event, lines[1].resume], ["routes_stopped", "00000000-0000-4000-8000-000000000001"]);
  const stuck = {
    backfillRoutes: (after: string | null) =>
      Promise.resolve({ checked: 1, stored: 0, none: 0, unchanged: 1, failed: [], next: after ?? "00000000-0000-4000-8000-000000000001" }),
  };
  const more: Record<string, unknown>[] = [];
  assertEquals(await routeBackfill(stuck, (f) => more.push(f), { after: null }), 1);
  assertEquals(more.at(-1)?.event, "routes_stopped");
  assertEquals(parseArgs(["routes", "--after", "00000000-0000-4000-8000-000000000001"]).after, "00000000-0000-4000-8000-000000000001");
  let refusedArg = false;
  try {
    parseArgs(["routes", "--after", "act-1"]);
  } catch {
    refusedArg = true;
  }
  assert(refusedArg, "a cursor that is not an activity id is refused");
});

Deno.test("ST-48 mac: the hourly pull stops on the sweep's rule, --force does not, and a disconnected device is refused", async () => {
  const m = await setup();
  const refused = mockGarmin({ tokenStatus: 401 });
  const ok = mockGarmin(await garminOpts());
  let g = refused;
  let now = NOW;
  const deps = { fetchFn: (i: string, init?: RequestInit) => g.fetchFn(i, init), now: () => now };
  assertEquals((await hourlyPull(m.target, deps, false)).status, "failed");
  const calls = refused.calls.length;
  const skipped = await hourlyPull(m.target, deps, false);
  assertEquals([skipped.status, skipped.skipped?.reason], ["skipped", "credential_rejected"]);
  assertEquals(refused.calls.length, calls, "the rejected key is not sent again");
  g = ok;
  assertEquals((await hourlyPull(m.target, deps, true)).status, "ok", "--force asks");

  await m.store.writeStatus(U, "garmin", { retry_after: "2026-01-16T13:00:00.000Z" });
  assertEquals((await hourlyPull(m.target, deps, false)).skipped?.reason, "retry_after");
  now = new Date("2026-01-16T13:30:00Z");
  assertEquals((await hourlyPull(m.target, deps, false)).status, "ok", "the wait is over");

  await m.store.disconnectGarmin(U);
  await assertRejects(() => hourlyPull(m.target, deps, false), /HTTP 401/, "its token is revoked");
  assertEquals([parseArgs([]).force, parseArgs(["--force"]).force], [false, true]);
});

Deno.test("ST-48 mac: activity_gaps and retry_after from a device are typed and bounded", () => {
  const good = { activity_gaps: { "123": "2026-01-14T07:00:00Z" }, retry_after: null };
  assertEquals(validateStatusPatch(good), { activity_gaps: { "123": "2026-01-14T07:00:00.000Z" }, retry_after: null, pulled_by: "mac" });
  const many = Object.fromEntries(Array.from({ length: 101 }, (_, i) => [String(i + 1), "2026-01-14T07:00:00Z"]));
  for (const bad of [{ activity_gaps: [] }, { activity_gaps: { x: "2026-01-14T07:00:00Z" } }, { activity_gaps: { "1": "soon" } }, { activity_gaps: many }, { retry_after: "later" }]) {
    let threw = false;
    try {
      validateStatusPatch(bad);
    } catch {
      threw = true;
    }
    assert(threw, JSON.stringify(bad).slice(0, 60));
  }
});
