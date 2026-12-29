// endurance-sync hardening (docs/superpowers/archive/plans/2026-12-09-endurance-sync-hardening.md):
//   BE-076 provider deadlines, BE-077 checked bookkeeping, BE-078 routes and
//   bounded bodies, BE-079 the backfill window and one run per athlete, and
//   the sweep leaving a rejected key alone until it changes.
// Through handle() and runGarmin over the in-memory store and a mocked Garmin.
// No network, no Supabase, no real key: a "hung" Garmin is a fetch that never
// answers until its request is aborted.
import { keyFingerprint, rejectedKeyTag, retryAfterSeconds } from "./garmin.ts";
import { backfillWindow, handle, type HandlerDeps, OPTIONS_MAX_BYTES, parseSince, routeOf } from "./handler.ts";
import { type GarminRunResult, type GarminTarget, RUN_LEASE_MS, runGarmin, storeTarget, syncGarmin } from "./ingest.ts";
import { backfill, BACKFILL_LIMITS, parseArgs } from "../../../scripts/garmin-mac/pull.ts";
import type { StatusPatch } from "./ingest.ts";
import { supabaseStore } from "./store.ts";
import {
  assert,
  assertEquals,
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

const U = "athlete-h";
const NOW = new Date("2026-01-16T12:00:00Z");
const BASE = "https://example.test/functions/v1/endurance-sync";
const SECRET = "garmin_personal_api_key";

function connected(store = new FakeStore(), user = U, secret = SECRET, key = FAKE_KEY): FakeStore {
  store.connections.set(user, { vaultSecret: secret, enabled: true, keyExpiresAt: "2026-12-01T00:00:00Z" });
  store.vault.set(secret, key);
  return store;
}

function summary(id: number, startGmt: string) {
  return {
    activityId: id, activityName: `Run ${id}`, startTimeGMT: startGmt,
    activityType: { typeKey: "trail_running" }, duration: 1200, distance: 3570, elevationGain: 60, elevationLoss: 65,
  };
}

async function garminZip(id: string) {
  return await makeZip([{ name: `${id}_ACTIVITY.fit`, bytes: FIXTURE, deflate: true }]);
}

const WEIGHTS = { dailyWeightSummaries: [{ allWeightMetrics: [{ samplePk: 77, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 71000 }] }] };

/** One activity, a night of wellness and one weigh-in: something in every stage. */
async function fullDay(): Promise<MockGarminOptions> {
  return {
    activities: [summary(111, "2026-01-15 07:00:00")],
    downloads: { "111": await garminZip("111") },
    restingHr: 50,
    weights: WEIGHTS,
  };
}

/** Garmin hanging: never answers, until the request is aborted (a deadline or the 30 s timeout). */
function hang(init?: RequestInit): Promise<Response> {
  return new Promise((_, reject) => {
    const signal = init?.signal;
    if (!signal) return reject(new Error("a Garmin request must carry a signal"));
    if (signal.aborted) return reject(signal.reason);
    signal.addEventListener("abort", () => reject(signal.reason), { once: true });
  });
}

const pathOf = (input: string) => new URL(input).pathname;
const sleep = (ms: number) => new Promise<void>((res) => setTimeout(res, ms));

/** Handler deps over `store` with a clock the test moves. */
function server(store: FakeStore, fetchFn: HandlerDeps["garmin"]["fetchFn"], o: Partial<HandlerDeps> = {}) {
  const clock = { now: NOW };
  const logs: Record<string, unknown>[] = [];
  const captured: Record<string, string | undefined>[] = [];
  const deps: HandlerDeps = {
    store,
    garmin: { fetchFn, now: () => clock.now },
    resolveUser: () => Promise.resolve(U),
    sweepSecret: "s3cret",
    budget: testBudget({ now: () => clock.now }),
    log: (f) => logs.push(f),
    capture: (_e, tags) => {
      captured.push(tags);
      return Promise.resolve();
    },
    ...o,
  };
  const later = (ms: number) => {
    clock.now = new Date(clock.now.getTime() + ms);
  };
  return { deps, clock, later, logs, captured };
}

const post = (path: string, init: RequestInit = {}) => new Request(`${BASE}${path}`, { method: "POST", ...init });
const sweep = () => post("/sweep", { headers: { "x-sweep-secret": "s3cret" } });

// ---------------------------------------------------------------- BE-076

Deno.test("BE-076: a hanging activity list fails the run retryably within its deadline; wellness and weight still land", async () => {
  const store = connected();
  store.status.set(U, { wellness_through: "2026-01-14", weight_through: "2026-01-15" });
  const g = mockGarmin(await fullDay());
  const fetchFn = (input: string, init?: RequestInit) =>
    pathOf(input).startsWith("/activitylist-service") ? hang(init) : g.fetchFn(input, init);
  const t0 = Date.now();
  const r = await syncGarmin(store, U, { fetchFn, now: () => NOW }, { limits: { activityBudgetMs: 80 } });
  const took = Date.now() - t0;
  assert(took < 5_000, `bounded by the stage deadline, not the 30 s request timeout (${took} ms)`);
  assertEquals([r.status, r.retryable], ["failed", true]);
  assertEquals(r.errors, ["Garmin did not answer the activity list request within the activity stage's 80 ms deadline."]);
  assertEquals(store.activities.length, 0, "nothing held from a listing that never answered");
  assert(store.status.get(U)!.activities_pending_from, "the pending start is kept for the next run");
  assertEquals(store.status.get(U)!.last_error_retryable, true);
  // The hang cost the activity stage only.
  assert(store.wellness.size > 0, "wellness landed after it");
  assertEquals(store.bodyweight.length, 1, "weight landed after it");
});

Deno.test("BE-076: a wellness request in flight is cut off at the stage deadline, and weight still runs", async () => {
  const store = connected();
  store.status.set(U, { wellness_through: "2026-01-10", weight_through: "2026-01-15" });
  const g = mockGarmin({ ...(await fullDay()) });
  const fetchFn = (input: string, init?: RequestInit) =>
    pathOf(input) === "/wellness-service/wellness/dailyHeartRate" ? hang(init) : g.fetchFn(input, init);
  const r = await syncGarmin(store, U, { fetchFn, now: () => NOW }, { limits: { wellnessBudgetMs: 80 } });
  assertEquals([r.status, r.retryable, r.activities?.inserted], ["failed", true, 1]);
  assertEquals(r.errors, ["Garmin did not answer the daily heart rate request within the wellness stage's 80 ms deadline."]);
  assertEquals(store.status.get(U)!.wellness_through, "2026-01-10", "no progress claimed for days not fetched");
  assertEquals(store.bodyweight.length, 1, "the weight stage ran after it");
});

Deno.test("BE-076: a deadline passing between downloads defers the rest without an error", async () => {
  // Our side is slow (each stored file takes 60 ms), Garmin answers at once.
  class SlowStore extends FakeStore {
    override async putRawFile(path: string, bytes: Uint8Array) {
      await sleep(60);
      return await super.putRawFile(path, bytes);
    }
  }
  const store = connected(new SlowStore());
  store.status.set(U, { wellness_through: "2026-01-16", weight_through: "2026-01-16" });
  const ids = [201, 202, 203, 204, 205, 206, 207, 208];
  const zip = await garminZip("x");
  const g = mockGarmin({
    activities: ids.map((id, i) => summary(id, `2026-01-15 0${i}:00:00`)),
    downloads: Object.fromEntries(ids.map((id) => [String(id), zip])),
  });
  const logs: Record<string, unknown>[] = [];
  const r = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW, log: (f) => logs.push(f) }, {
    limits: { activityBudgetMs: 100 },
  });
  const acts = r.activities!;
  // One FIT for all eight, so after the first each lands as a duplicate copy.
  const landed = acts.inserted + acts.duplicates;
  assertEquals(r.status, "ok", JSON.stringify(r.errors));
  assert(landed >= 1 && acts.deferred >= 1, `some landed, the rest deferred (${landed}/${acts.deferred})`);
  assertEquals(landed + acts.deferred, ids.length);
  // The next run resumes at the oldest deferred activity.
  const firstDeferred = `2026-01-15T0${landed}:00:00.000Z`;
  assertEquals(store.status.get(U)!.activities_pending_from, firstDeferred);
  assertEquals(logs.filter((l) => l.event === "garmin_stage_deadline").map((l) => l.deferred), [acts.deferred]);
});

Deno.test("BE-076: the sweep returns a healthy athlete's result while another athlete's Garmin hangs", async () => {
  const HUNG_KEY = "h".repeat(133);
  const store = new FakeStore();
  connected(store, "hung", "key_hung", HUNG_KEY); // first in the sweep's order
  connected(store, "fine", "key_fine", FAKE_KEY);
  const g = mockGarmin({ activities: [] });
  const fetchFn = (input: string, init?: RequestInit) =>
    new Headers(init?.headers).get("authorization") === `ApiKey ${HUNG_KEY}` ? hang(init) : g.fetchFn(input, init);
  let fineDone = 0;
  const write = store.writeStatus.bind(store);
  store.writeStatus = (u: string, p: "garmin", patch: StatusPatch) => {
    if (u === "fine" && patch.last_success_at) fineDone = Date.now();
    return write(u, p, patch);
  };
  const s = server(store, fetchFn, { budget: untouchableBudget(), runLimits: { runBudgetMs: 1_000 } });
  const t0 = Date.now();
  const res = await handle(sweep(), s.deps);
  const took = Date.now() - t0;
  const body = await res.json();
  assertEquals(res.status, 200);
  assertEquals(Object.keys(body.results), ["hung", "fine"], "results keyed in the sweep's order");
  assertEquals(body.results.fine.status, "ok");
  assertEquals([body.results.hung.status, body.results.hung.retryable], ["failed", true]);
  assertEquals(body.results.hung.errors, ["Garmin did not answer the API key exchange request within the run's 1 s deadline."]);
  assert(fineDone > 0 && fineDone - t0 < 900, `the healthy run finished before the hung run's deadline (${fineDone - t0} ms)`);
  assert(took >= 900 && took < 5_000, `the sweep is bounded by the run deadline (${took} ms)`);
});

// ---------------------------------------------------------------- BE-077

Deno.test("BE-077: a failed attempt write does not stop the run, is repaired in the outcome write, and is partial", async () => {
  const store = connected();
  let attempts = 0;
  store.failStatus = (p) => "last_attempt_at" in p && attempts++ === 0;
  const g = mockGarmin(await fullDay());
  const r = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([r.status, r.retryable, r.status_saved], ["partial", true, true]);
  assertEquals(r.bookkeeping_errors, ["status (attempt): status: connection reset"]);
  assertEquals([r.activities?.inserted, r.weights_inserted], [1, 1], "the data stages ran");
  const st = store.status.get(U)!;
  assertEquals(st.last_attempt_at, NOW.toISOString(), "repaired by the outcome write");
  assertEquals(st.last_success_at, undefined, "a partial run is never stamped a success");
  assert(/^Status bookkeeping failed \(status \(attempt\)/.test(st.last_error ?? ""), st.last_error ?? "");
  assertEquals(st.last_error_retryable, true);
  assertEquals((st.last_result as { bookkeeping_errors?: string[] }).bookkeeping_errors?.length, 1);
});

Deno.test("BE-077: every status write failing is a 503 partial with the counts saved; the retry imports nothing twice", async () => {
  const store = connected();
  store.failStatus = () => true;
  const g = mockGarmin(await fullDay());
  const s = server(store, g.fetchFn);
  const res = await handle(post("/poll"), s.deps);
  assertEquals(res.status, 503, "never a 200 a client could read as success");
  const r = (await res.json()).result as GarminRunResult;
  assertEquals([r.status, r.retryable, r.status_saved], ["partial", true, false]);
  assertEquals([r.activities?.inserted, r.weights_inserted], [1, 1], "what was saved is reported");
  assert((r.wellness_days ?? 0) > 0, "wellness saved");
  assert(r.bookkeeping_errors!.some((e) => e.startsWith("status (run outcome)")), JSON.stringify(r.bookkeeping_errors));
  assertEquals(store.statusWrites.length, 0, "nothing reached the status row");
  const wellnessRows = store.wellness.size;

  // The retry (after the run's lease) repeats the bookkeeping and nothing else.
  store.failStatus = null;
  s.later(10 * 60_000);
  const again = await handle(post("/poll"), s.deps);
  assertEquals(again.status, 200);
  const r2 = (await again.json()).result as GarminRunResult;
  assertEquals([r2.status, r2.activities?.inserted, r2.activities?.already_held, r2.weights_inserted], ["ok", 0, 1, 0]);
  assertEquals(store.activities.length, 1, "one activity row");
  assertEquals(store.bodyweight.length, 1, "one weigh-in");
  assertEquals(store.wellness.size, wellnessRows, "the same wellness rows, upserted");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 1, "no second download");
  assert(store.status.get(U)!.last_success_at, "the clean run is stamped");
  assertEquals(store.status.get(U)!.last_error, null);
});

Deno.test("BE-077: a failed outcome write never stamps success", async () => {
  const store = connected();
  store.failStatus = (p) => "last_result" in p;
  const g = mockGarmin(await fullDay());
  const r = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([r.status, r.status_saved], ["partial", false]);
  assertEquals(r.bookkeeping_errors, ["status (run outcome): status: connection reset"]);
  assertEquals(store.status.get(U)!.last_success_at, undefined);
  assertEquals(r.activities?.inserted, 1);
});

Deno.test("BE-077: a token cache that cannot be saved is partial, says nothing of the token, and the next run mints again", async () => {
  const store = connected();
  store.failTokenSave = true;
  const g = mockGarmin({ activities: [] });
  const r = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals([r.status, r.status_saved], ["partial", true]);
  assertEquals(r.bookkeeping_errors, ["token cache save failed"], "no error text: a failed encrypt can quote the bearer");
  assert(/token cache save failed/.test(store.status.get(U)!.last_error ?? ""), "visible in the status row");
  store.failTokenSave = false;
  assertEquals((await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW })).status, "ok");
  assertEquals(g.tokensMinted, 2, "nothing was cached, so the next run minted again");
  await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals(g.tokensMinted, 2, "and then reused it");
});

Deno.test("BE-077: the sweep's own failure record is checked, never swallowed", async () => {
  class Broken extends FakeStore {
    override garminConnection(u: string) {
      return u === "bad" ? Promise.reject(new Error("credentials: connection reset")) : super.garminConnection(u);
    }
    override writeStatus(u: string, p: "garmin", patch: StatusPatch) {
      return u === "bad" ? Promise.reject(new Error("status: connection reset")) : super.writeStatus(u, p, patch);
    }
  }
  const store = connected(new Broken(), "bad");
  connected(store, "good");
  const g = mockGarmin({ activities: [] });
  const s = server(store, g.fetchFn, { budget: untouchableBudget() });
  const body = await (await handle(sweep(), s.deps)).json();
  assertEquals(body.results.good.status, "ok", "the other athlete is untouched");
  const bad = body.results.bad as GarminRunResult;
  assertEquals([bad.status, bad.errors, bad.status_saved], ["failed", ["credentials: connection reset"], false]);
  assertEquals(bad.bookkeeping_errors, ["status (run outcome): status: connection reset"]);
  assertEquals(s.captured.map((c) => [c.stage, c.user_id]), [["sweep_user", "bad"], ["sweep_status", "bad"]]);
});

Deno.test("BE-077: the Mac backfill backs off after a partial pass and carries on to the end", async () => {
  const store = connected();
  const g = mockGarmin({ activities: [], restingHr: 50, weights: WEIGHTS });
  const inner = storeTarget(store, U);
  // Every status write of the first pass fails: the server's /mac status
  // route answered 503 (the Mac's RemoteError is a retryable GarminError).
  let blip = true;
  const target: GarminTarget = {
    ...inner,
    writeStatus: (p) => (blip ? Promise.reject(new Error("endurance-sync status failed (HTTP 503)")) : inner.writeStatus(p)),
  };
  const passes: GarminRunResult[] = [];
  const waits: number[] = [];
  const code = await backfill(target, {
    fetchFn: g.fetchFn,
    now: () => NOW,
    log: (f) => {
      if (f.event !== "backfill_pass") return;
      passes.push(f.result as GarminRunResult);
      blip = false;
    },
  }, {
    since: "2026-01-10", maxPasses: 5, lost: () => false, limits: BACKFILL_LIMITS,
    wait: (ms) => {
      waits.push(ms);
      return Promise.resolve();
    },
  });
  assertEquals(passes.map((p) => [p.status, p.status_saved ?? null]), [["partial", false], ["ok", null]]);
  assertEquals(waits, [60_000], "one back-off, as after an outage");
  assertEquals(code, 0, "every stage through");
  assertEquals(store.bodyweight.length, 1, "the weigh-in is held once across both passes");
  assert(store.status.get(U)!.last_success_at, "the second pass recorded its success");
});

// ---------------------------------------------------------------- BE-078

Deno.test("BE-078: only known routes exist; anything else is 404 before sign-in, budget or Garmin", async () => {
  const store = connected();
  const g = mockGarmin({ activities: [] });
  const resolved: string[] = [];
  const s = server(store, g.fetchFn, {
    resolveUser: (req) => {
      resolved.push(new URL(req.url).pathname);
      return Promise.resolve(U);
    },
  });
  for (const path of ["", "/", "/pol", "/poll/extra", "/sync", "/mac/files", "/health"]) {
    assertEquals((await handle(post(path), s.deps)).status, 404, `POST ${path || "(root)"}`);
  }
  assertEquals((await handle(new Request(`${BASE}/nowhere`), s.deps)).status, 404, "GET of an unknown path");
  assertEquals((await handle(new Request(`${BASE}/poll`), s.deps)).status, 405, "a known route, wrong method");
  assertEquals(resolved, [], "no user resolved");
  assertEquals((s.deps.budget as ReturnType<typeof testBudget>).store.charges, [], "nothing charged");
  assertEquals([g.calls.length, store.statusWrites.length, store.claims.length], [0, 0, 0]);
  assertEquals(
    ["/endurance-sync/sweep", "/x/poll/", "/backfill", "/upload", "/mac", "/endurance-sync/mac/file", "/endurance-sync"].map(routeOf),
    ["sweep", "poll", "backfill", "upload", "mac", "mac/file", null],
  );
});

Deno.test("BE-078: oversized or malformed /poll and /backfill bodies are 413 or 400 before any Garmin call", async () => {
  const big = "x".repeat(OPTIONS_MAX_BYTES + 1);
  const streamed = () =>
    new ReadableStream<Uint8Array>({
      start(c) {
        for (let i = 0; i < 5; i++) c.enqueue(new Uint8Array(1024));
        c.close();
      },
    });
  const cases: [string, RequestInit, number][] = [
    ["/backfill", { body: "1", headers: { "content-length": String(OPTIONS_MAX_BYTES + 1) } }, 413],
    ["/backfill", { body: streamed() }, 413],
    ["/poll", { body: big }, 413],
    ["/backfill", { body: '{"since": "2026-01-01"' }, 400],
    ["/backfill", { body: "[1, 2]" }, 400],
    ["/backfill", { body: '"2026-01-01"' }, 400],
    ["/backfill", { body: "null" }, 400],
    ["/backfill", { body: new Uint8Array([0x7b, 0xff, 0x7d]) }, 400],
    ["/backfill", { body: '{"since": "2026-01-01", "until": "2026-01-02"}' }, 400],
    ["/poll", { body: '{"since": "2026-01-01"}' }, 400],
  ];
  for (const [path, init, status] of cases) {
    const store = connected();
    const g = mockGarmin({ activities: [] });
    const res = await handle(post(path, init), server(store, g.fetchFn).deps);
    const what = `${path} ${typeof init.body === "string" ? init.body.slice(0, 40) : "(bytes)"}`;
    assertEquals(res.status, status, what);
    assert(typeof (await res.json()).error === "string", `${what}: says why`);
    assertEquals([g.calls.length, store.statusWrites.length, store.claims.length], [0, 0, 0], `${what}: before any work`);
  }
});

Deno.test("BE-078: a bodyless poll and curl's -d '{}' backfill (form content type) both run", async () => {
  for (const req of [
    post("/poll"),
    post("/poll", { body: "{}", headers: { "content-type": "application/json" } }),
    post("/backfill", { body: "{}", headers: { "content-type": "application/x-www-form-urlencoded" } }),
  ]) {
    const store = connected();
    const g = mockGarmin({ activities: [] });
    const res = await handle(req, server(store, g.fetchFn).deps);
    assertEquals(res.status, 200, new URL(req.url).pathname);
    assertEquals((await res.json()).result.status, "ok");
  }
});

// ---------------------------------------------------------------- BE-079

Deno.test("BE-079: since is a real day or zoned instant within 400 days back through tomorrow", () => {
  assertEquals(backfillWindow(NOW), { earliest: "2024-12-12", latest: "2026-01-17" });
  const ok = (v: unknown) => {
    const d = parseSince(v, NOW);
    if (typeof d === "string") throw new Error(`${JSON.stringify(v)} refused: ${d}`);
    return d.toISOString();
  };
  const refused = (v: unknown, re: RegExp) => {
    const d = parseSince(v, NOW);
    assert(typeof d === "string" && re.test(d), `${JSON.stringify(v)} -> ${String(d)}`);
  };
  assertEquals(ok("2025-12-01"), "2025-12-01T00:00:00.000Z");
  assertEquals(ok("2025-06-01T06:00:00+02:00"), "2025-06-01T04:00:00.000Z");
  assertEquals(ok("2026-01-17"), "2026-01-17T00:00:00.000Z", "tomorrow: a local day ahead of UTC");
  assertEquals(ok("2024-12-12"), "2024-12-12T12:00:00.000Z", "the earliest day, clamped to the instant 400 days back");
  refused("2024-12-11", /between 2024-12-12 and 2026-01-17/);
  refused("2026-01-18", /between 2024-12-12 and 2026-01-17/);
  refused("2026-02-30", /not a calendar day/);
  refused("2025-06-01T06:00:00", /ISO 8601/); // no zone
  refused("yesterday", /ISO 8601/);
  refused(20250601, /ISO 8601/);
  refused(null, /ISO 8601/);
  refused(`2025-06-01T06:00:00.${"0".repeat(30)}Z`, /ISO 8601/);
});

Deno.test("BE-079: ten polls at once start one run; the rest are 429 busy and call no one", async () => {
  const store = connected();
  const g = mockGarmin(await fullDay());
  const s = server(store, g.fetchFn);
  const all = await Promise.all(Array.from({ length: 10 }, () => handle(post("/poll"), s.deps)));
  const statuses = all.map((r) => r.status).sort();
  assertEquals(statuses, [200, 429, 429, 429, 429, 429, 429, 429, 429, 429]);
  const busy = all.find((r) => r.status === 429)!;
  assertEquals(busy.headers.get("retry-after"), String(RUN_LEASE_MS / 1000));
  const body = await busy.json();
  assertEquals([body.result.status, body.result.busy.since], ["busy", NOW.toISOString()]);
  assertEquals(g.tokensMinted, 1, "one token");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/activitylist-service")).length, 1, "one listing");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 1, "one download");
  assertEquals(store.activities.length, 1);
  // Until the lease ends another run waits; then it starts.
  s.later(RUN_LEASE_MS - 1_000);
  const early = await handle(post("/poll"), s.deps);
  assertEquals([early.status, early.headers.get("retry-after")], [429, "1"]);
  s.later(2_000);
  assertEquals((await handle(post("/poll"), s.deps)).status, 200);
  assertEquals(g.calls.filter((c) => c.url.startsWith("/activitylist-service")).length, 2);
});

Deno.test("BE-079: supabaseStore.claimRun is one conditional update after an insert-if-missing, and an error never claims", async () => {
  const calls: unknown[][] = [];
  const db = (o: { claimed: boolean; fail?: boolean }) => ({
    from: (table: string) => {
      const c: Record<string, unknown> = {};
      for (const m of ["update", "eq", "or", "select"]) {
        c[m] = (...args: unknown[]) => {
          calls.push([table, m, ...args]);
          return c;
        };
      }
      c.upsert = (...args: unknown[]) => {
        calls.push([table, "upsert", ...args]);
        return Promise.resolve({ error: null });
      };
      c.maybeSingle = () => Promise.resolve({ data: { last_attempt_at: "2026-01-16T11:59:00.000Z" }, error: null });
      c.then = (res: (v: unknown) => void) =>
        res(o.fail ? { data: null, error: { message: "boom" } } : { data: o.claimed ? [{ last_attempt_at: "t" }] : [], error: null });
      return c;
    },
  });
  const store = (o: { claimed: boolean; fail?: boolean }) => supabaseStore(db(o) as unknown as Parameters<typeof supabaseStore>[0]);
  const at = NOW.toISOString();
  const stale = new Date(NOW.getTime() - RUN_LEASE_MS).toISOString();
  assertEquals(await store({ claimed: true }).claimRun(U, "garmin", at, stale), { claimed: true });
  assertEquals(calls.slice(0, 6), [
    ["integration_status", "upsert", { user_id: U, provider: "garmin" }, { onConflict: "user_id,provider", ignoreDuplicates: true }],
    ["integration_status", "update", { last_attempt_at: at }],
    ["integration_status", "eq", "user_id", U],
    ["integration_status", "eq", "provider", "garmin"],
    ["integration_status", "or", `last_attempt_at.is.null,last_attempt_at.lt.${stale}`],
    ["integration_status", "select", "last_attempt_at"],
  ]);
  assertEquals(await store({ claimed: false }).claimRun(U, "garmin", at, stale), {
    claimed: false, lastAttemptAt: "2026-01-16T11:59:00.000Z",
  });
  let threw = false;
  try {
    await store({ claimed: true, fail: true }).claimRun(U, "garmin", at, stale);
  } catch (e) {
    threw = /claim run: boom/.test((e as Error).message);
  }
  assert(threw, "a database error is thrown, never read as claimed");
});

Deno.test("BE-079: the sweep skips an athlete whose run is in flight", async () => {
  const store = connected();
  connected(store, "other");
  const g = mockGarmin({ activities: [] });
  const s = server(store, g.fetchFn, { budget: testBudget({ now: () => NOW }) });
  assertEquals((await handle(post("/poll"), s.deps)).status, 200);
  s.later(60_000);
  const body = await (await handle(sweep(), s.deps)).json();
  assertEquals([body.results[U].status, body.results.other.status], ["busy", "ok"]);
  assertEquals(store.claims.map((c) => [c.userId, c.claimed]), [[U, true], [U, false], ["other", true]]);
});

Deno.test("BE-079: the Mac backfill refuses a --since outside 2000-01-01..tomorrow, and takes one inside", () => {
  const refuses = (argv: string[], re: RegExp) => {
    try {
      parseArgs(argv, NOW);
    } catch (e) {
      assert(re.test((e as Error).message), (e as Error).message);
      return;
    }
    throw new Error(`${argv.join(" ")} was accepted`);
  };
  refuses(["backfill", "--since", "1999-12-31"], /between 2000-01-01 and 2026-01-17/);
  refuses(["backfill", "--since", "2026-01-18"], /between 2000-01-01 and 2026-01-17/);
  refuses(["backfill", "--since", "2026-02-30"], /not a calendar day/);
  refuses(["backfill", "--since", "2026-1-1"], /YYYY-MM-DD/);
  assertEquals(parseArgs(["backfill", "--since", "2019-01-01"], NOW).since, "2019-01-01");
  assertEquals(parseArgs(["backfill", "--since", "2026-01-17"], NOW).since, "2026-01-17");
});

// ------------------------------------------- a key Garmin rejected (ST-48)

Deno.test("sweep: a key Garmin rejected is not asked about again until it changes; the skip is recorded", async () => {
  const store = connected();
  let keyRefused = true;
  const g = mockGarmin({ activities: [] });
  const tokenCalls = () => g.calls.filter((c) => c.url.endsWith("/personal-api-key/token")).length;
  const fetchFn = (input: string, init?: RequestInit) => {
    if (keyRefused && pathOf(input).endsWith("/personal-api-key/token")) {
      g.calls.push({ url: pathOf(input), auth: null, method: "POST" });
      return Promise.resolve(new Response("no", { status: 401 }));
    }
    return g.fetchFn(input, init);
  };
  const s = server(store, fetchFn, { budget: testBudget({ now: () => NOW }) });

  // 1. The sweep is refused at the key exchange: a non-retryable failure, marked.
  let body = await (await handle(sweep(), s.deps)).json();
  assertEquals([body.results[U].status, body.results[U].retryable], ["failed", false]);
  const marked = store.status.get(U)!.last_result as { credential_rejected: Record<string, unknown> };
  assertEquals(marked.credential_rejected.at, NOW.toISOString());
  assertEquals(marked.credential_rejected.http_status, 401);
  assertEquals(marked.credential_rejected.key_tag, await rejectedKeyTag(FAKE_KEY));
  assert(!(await keyFingerprint(FAKE_KEY)).startsWith(String(marked.credential_rejected.key_tag)), "not the token cache's fingerprint");
  assert(!JSON.stringify(store.status.get(U)).includes(FAKE_KEY), "never the key");
  assertEquals(tokenCalls(), 1);

  // 2. An hour later the sweep leaves it alone: no Garmin call, and it says so.
  s.later(3_600_000);
  body = await (await handle(sweep(), s.deps)).json();
  assertEquals(body.results[U].status, "skipped");
  assertEquals(body.results[U].skipped.reason, "credential_rejected");
  assertEquals(body.results[U].skipped.rejected_at, NOW.toISOString());
  assertEquals(tokenCalls(), 1, "Garmin was not asked again");
  const st = store.status.get(U)!;
  const skipped = (st.last_result as { credential_rejected: Record<string, unknown> }).credential_rejected;
  assertEquals(skipped.sweep_skipped_at, s.clock.now.toISOString(), "the skip is recorded where the owner reads it");
  assert(/sweep skips this connection/.test(String(skipped.note)), String(skipped.note));
  assert(/rejected the Personal API key/.test(st.last_error ?? ""), "the reason stays in last_error");

  // 3. A manual /poll still asks (and is still refused, so the mark stands).
  s.later(3_600_000);
  assertEquals((await handle(post("/poll"), s.deps)).status, 502);
  assertEquals(tokenCalls(), 2, "the athlete's own pull tries the key");

  // 4. Garmin takes the key again: the manual pull succeeds and clears the mark,
  //    and the sweep after it runs as normal.
  keyRefused = false;
  s.later(3_600_000);
  assertEquals((await handle(post("/poll"), s.deps)).status, 200);
  assertEquals((store.status.get(U)!.last_result as Record<string, unknown>).credential_rejected, undefined);
  s.later(3_600_000);
  body = await (await handle(sweep(), s.deps)).json();
  assertEquals(body.results[U].status, "ok");
});

Deno.test("sweep: a changed key runs at once; a transient key-exchange failure is never marked", async () => {
  // Rejected with one key, then the Vault value is replaced.
  const store = connected(new FakeStore(), U, SECRET, "r".repeat(133)); // the mock accepts only FAKE_KEY
  const g = mockGarmin({ activities: [] });
  const s = server(store, g.fetchFn, { budget: untouchableBudget() });
  assertEquals((await (await handle(sweep(), s.deps)).json()).results[U].status, "failed");
  assert(store.status.get(U)!.last_result, "marked");
  store.vault.set(SECRET, FAKE_KEY);
  s.later(3_600_000);
  assertEquals((await (await handle(sweep(), s.deps)).json()).results[U].status, "ok", "a new key is tried");
  assertEquals((store.status.get(U)!.last_result as Record<string, unknown>).credential_rejected, undefined);

  // Garmin down at the key exchange (503) is retryable and unmarked: the next sweep asks again.
  const down = connected(new FakeStore());
  const g503 = mockGarmin({ tokenStatus: 503 });
  const s2 = server(down, g503.fetchFn, { budget: untouchableBudget() });
  const r1 = (await (await handle(sweep(), s2.deps)).json()).results[U];
  assertEquals([r1.status, r1.retryable], ["failed", true]);
  assertEquals(down.status.get(U)!.last_result, undefined);
  s2.later(3_600_000);
  assertEquals((await (await handle(sweep(), s2.deps)).json()).results[U].status, "failed");
  assertEquals(g503.calls.length, 2, "asked again");
});

Deno.test("sweep: runGarmin itself, which a pull a person asks for reaches, keeps trying a rejected key", async () => {
  const store = connected(new FakeStore(), U, SECRET, "r".repeat(133));
  const g = mockGarmin({ activities: [] });
  for (let i = 0; i < 2; i++) {
    const r = await runGarmin(storeTarget(store, U), { fetchFn: g.fetchFn, now: () => NOW });
    assertEquals([r.status, r.retryable], ["failed", false]);
  }
  assertEquals(g.calls.filter((c) => c.url.endsWith("/personal-api-key/token")).length, 2, "never skipped");
  assert(store.status.get(U)!.last_result, "and the owner can see why");
});

// ------------------------------------------------ the lifecycle (ST-48 P1)

Deno.test("ST-48 Retry-After: seconds or a date, bounded, and nothing invented", () => {
  const at = Date.parse("2026-01-16T12:00:00Z");
  assertEquals(retryAfterSeconds("120", at), 120);
  assertEquals(retryAfterSeconds("Fri, 16 Jan 2026 12:05:00 GMT", at), 300);
  assertEquals(retryAfterSeconds("999999999", at), 86_400, "a day at most");
  for (const v of [null, "", "0", "-5", "soon", "Fri, 16 Jan 2026 11:00:00 GMT"]) assertEquals(retryAfterSeconds(v, at), null, String(v));
});

Deno.test("ST-48 sweep: a 429's Retry-After is waited out, then the pull runs and clears it; /poll does not wait", async () => {
  const store = connected();
  const limited = mockGarmin({ failPaths: { "/activitylist-service": 429 }, retryAfter: "7200" });
  const well = mockGarmin({ activities: [] });
  let g = limited;
  const s = server(store, (i, init) => g.fetchFn(i, init), { budget: testBudget({ now: () => NOW }) });
  const run = async () => (await (await handle(sweep(), s.deps)).json()).results[U];
  assertEquals((await run()).status, "failed");
  assertEquals(store.status.get(U)!.retry_after, "2026-01-16T14:00:00.000Z");
  const calls = limited.calls.length;
  s.later(3_600_000);
  const held = await run();
  assertEquals([held.status, held.skipped.reason, held.skipped.until], ["skipped", "retry_after", "2026-01-16T14:00:00.000Z"]);
  assertEquals(limited.calls.length, calls, "Garmin was not called");
  g = well;
  assertEquals((await handle(post("/poll"), s.deps)).status, 200, "a pull a person asks for tries");
  assertEquals(store.status.get(U)!.retry_after, null, "and a clean run clears it");
  s.later(3_600_000);
  assertEquals((await run()).status, "ok");
});

Deno.test("ST-48 gaps: a failed activity held in no form is remembered past newer ones, until it is stored or gone from Garmin", async () => {
  const store = connected();
  const zip = await garminZip("1");
  const o: MockGarminOptions = {
    // No duration: its summary cannot stand in, and it has no file.
    activities: [{ ...summary(501, "2026-01-14 07:00:00"), duration: undefined }, summary(502, "2026-01-15 07:00:00")],
    downloads: { "502": zip },
  };
  const go = (since?: Date) => syncGarmin(store, U, { fetchFn: mockGarmin(o).fetchFn, now: () => NOW }, { since });
  assertEquals((await go()).status, "failed");
  assertEquals(store.status.get(U)!.activity_gaps, { "501": "2026-01-14T07:00:00.000Z" });
  assertEquals(store.status.get(U)!.activities_pending_from ?? null, null, "nothing is pending: only the gap says it");

  // Its file turns up.
  o.downloads!["501"] = await makeZip([{ name: "501_ACTIVITY.fit", bytes: gpsFit(loop(100, 30)), deflate: true }]);
  await go(new Date("2026-01-10T00:00:00Z"));
  assertEquals(store.status.get(U)!.activity_gaps, {}, "stored: no gap");

  // Or it is deleted at Garmin: a listing that covers it says so.
  await store.writeStatus(U, "garmin", { activity_gaps: { "777": "2026-01-13T07:00:00.000Z", "778": "2025-11-01T07:00:00.000Z" } });
  await go(new Date("2026-01-10T00:00:00Z"));
  assertEquals(store.status.get(U)!.activity_gaps, { "778": "2025-11-01T07:00:00.000Z" }, "one outside the listing stays");
});

Deno.test("ST-48 /connection and /disconnect: signed in, exact bodies, never budgeted, and a disconnect ends every pull", async () => {
  const store = connected();
  store.tokens.set(U, { token: "t", expiresAt: 1, keyFingerprint: "f" });
  const g = mockGarmin(await fullDay());
  const s = server(store, g.fetchFn, { budget: untouchableBudget() });
  const send = async (path: string, body?: unknown, deps = s.deps) => {
    const r = await handle(post(path, body === undefined ? {} : { body: JSON.stringify(body) }), deps);
    return [r.status, await r.json()] as [number, Record<string, unknown>];
  };
  for (const path of ["/connection", "/disconnect"]) {
    assertEquals((await send(path, undefined, { ...s.deps, resolveUser: () => Promise.resolve(null) }))[0], 401, path);
    assertEquals((await send(path, {}, { ...s.deps, resolveUser: () => Promise.resolve("nobody") }))[0], path === "/connection" ? 400 : 409, path);
  }
  for (const bad of [undefined, {}, { enabled: "yes" }, { enabled: true, user_id: "other" }]) {
    assertEquals((await send("/connection", bad))[0], 400, JSON.stringify(bad));
  }
  assertEquals((await send("/connection", { enabled: false }))[0], 200);
  assertEquals((await (await handle(sweep(), s.deps)).json()).users, 0, "paused: not swept");
  assertEquals((await send("/connection", { enabled: true }))[0], 200);
  assertEquals((await send("/disconnect", { user_id: "other" }))[0], 400, "no body names another athlete");
  assertEquals((await send("/disconnect"))[0], 200);
  assertEquals(store.tokens.has(U), false, "the bearer is gone");
  assertEquals((await (await handle(sweep(), s.deps)).json()).users, 0, "not swept");
  assertEquals((await send("/connection", { enabled: true }))[0], 409, "not resumed, connected again");
  assertEquals(g.calls.length, 0, "Garmin was never called");
});
