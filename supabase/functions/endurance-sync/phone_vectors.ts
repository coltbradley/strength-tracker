// What the iPhone's Garmin pull (native/StrengthUI/Sources/GarminPull) is held
// to, recorded from the TypeScript that the Mac runs:
//
//   parse  garmin.ts's readers: wellness, weight, Retry-After, a JWT's exp, the
//          rejected-key tag and the bearer's key fingerprint
//   runs   every request runGarmin makes to Garmin and to /mac, in order, with
//          the answer it got. The Swift run replays them: the same request next,
//          every time, or its test fails. Error text is not compared: a phone
//          says "paste the key again" where the Mac says "check Vault".
//
// native/fixtures/garmin-pull.json is this file's output. phone_vectors.test.ts
// fails when it is out of date; write it again with:
//   deno run --allow-env --allow-read --allow-write=../../../native/fixtures phone_vectors.ts
//
// A download is recorded as sizes only. The Mac opens Garmin's ZIP itself and
// the phone sends it on as it came, so the body of /mac/file is not part of the
// comparison (phone.test.ts holds the server to both).
import { jwtExp, keyFingerprint, parseHrv, parseRestingHr, parseSleepSeconds, parseThreshold, parseVo2Max, parseWeights, rejectedKeyTag, retryAfterSeconds, sha256Hex } from "./garmin.ts";
import { handle, type HandlerDeps } from "./handler.ts";
import { runGarmin, type RunLimits, type StatusPatch } from "./ingest.ts";
import { remoteTarget } from "./remote_target.ts";
import type { CachedToken } from "./garmin.ts";
import { FAKE_KEY, FakeStore, fakeJwt, FIXTURE, gpsFit, loop, makeZip, mockGarmin, type MockGarminOptions, untouchableBudget } from "./test_helpers.ts";

export const FILE = new URL("../../../native/fixtures/garmin-pull.json", import.meta.url);
const NOW = new Date("2026-01-16T12:00:00Z");
const EXP = NOW.getTime() / 1000 + 86_400;
const TOKEN = `stgd_${"a".repeat(64)}`;
const U = "owner";

interface Call {
  to: "garmin" | "server";
  method: string;
  path: string;
  body?: unknown;
  status: number;
  retry_after?: string;
  answer?: unknown;
}

const summary = (id: number, start: string) => ({
  activityId: id, activityName: `Run ${id}`, startTimeGMT: start,
  activityType: { typeKey: "trail_running" }, duration: 1200, distance: 3570, elevationGain: 60, elevationLoss: 65,
});

interface Scenario {
  name: string;
  garmin: MockGarminOptions;
  limits?: RunLimits;
  status?: StatusPatch;
  since?: string;
  /** Answers the server gives instead of its own, by call. */
  server?: (path: string, body: Record<string, unknown>) => Response | null;
  /** Garmin's answer to the activity list instead of the mock's. */
  list?: string;
  cached?: boolean;
  /** The server stores VO2 max. The scenarios without it are a phone newer than its server: it asks for neither. */
  fitness?: boolean;
  before?: (s: FakeStore) => Promise<void> | void;
}

async function scenarios(): Promise<Scenario[]> {
  const zip = async (id: string, fit: Uint8Array = FIXTURE) => await makeZip([{ name: `${id}_ACTIVITY.fit`, bytes: fit, deflate: true }]);
  const weights = { dailyWeightSummaries: [{ allWeightMetrics: [{ samplePk: 9, timestampGMT: Date.parse("2026-01-15T06:30:00Z"), weight: 72345, sourceType: "INDEX_SCALE" }] }] };
  const other = async (id: string, serial: number) => await zip(id, gpsFit(loop(300, 60), { serial }));
  const one: MockGarminOptions = {
    activities: [summary(101, "2026-01-15 07:00:00")], downloads: { "101": await zip("101") },
    hrv: { hrvSummaries: [{ calendarDate: "2026-01-15", lastNightAvg: 52.34 }] }, restingHr: 48, sleepS: 27000, weights,
  };
  const three: MockGarminOptions = {
    activities: [summary(103, "2026-01-15 07:00:00"), summary(102, "2026-01-14 07:00:00"), summary(101, "2026-01-13 07:00:00")],
    downloads: { "101": await zip("101"), "102": await other("102", 2), "103": await other("103", 3) },
  };
  const generic = (calendarDate: string, vo2MaxPreciseValue: number) => ({ generic: { calendarDate, vo2MaxPreciseValue, vo2MaxValue: Math.round(vo2MaxPreciseValue) }, cycling: null });
  const fit: MockGarminOptions = {
    ...one, vo2max: [generic("2025-08-03", 49.7), generic("2026-01-15", 51.24)],
    zones: [{ sport: "DEFAULT", lactateThresholdHeartRateUsed: 160 }, { sport: "RUNNING", lactateThresholdHeartRateUsed: 168 }],
  };
  const read = { vo2max_through: "2026-01-16", threshold_ask_after: "2026-01-20T00:00:00.000Z" };
  const caughtUp: StatusPatch = { wellness_through: "2026-01-15", weight_through: "2026-01-15" };
  return [
    { name: "first run", garmin: one, limits: { wellnessDaysPerRun: 8 } },
    { name: "routine run, cached bearer", garmin: one, status: caughtUp, cached: true },
    { name: "download cap leaves the rest pending", garmin: three, status: caughtUp, limits: { maxDownloads: 1 } },
    { name: "an old backfill resumes a window at a time and is capped", garmin: three, limits: { maxListPages: 1, floorDays: 400 },
      status: { ...caughtUp, activities_pending_from: "2025-06-01T00:00:00.000Z" } },
    { name: "wellness backfill in flight", garmin: one, limits: { wellnessDaysPerRun: 12 },
      status: { ...caughtUp, wellness_backfill_next: "2025-12-01", wellness_backfill_from: "2025-11-01", weight_pending_from: "2025-12-20" } },
    { name: "weight in chunks", garmin: one, limits: { weightChunkDays: 10 }, status: { ...caughtUp, weight_pending_from: "2025-12-20" } },
    { name: "Garmin asks to be left alone", garmin: { ...one, failPaths: { "/download-service": 429 }, retryAfter: "3600" }, status: caughtUp },
    { name: "an expired bearer is renewed once", garmin: { ...one, unauthorizedFirst: 1 }, status: caughtUp, cached: true },
    { name: "the key is refused", garmin: { ...one, tokenStatus: 401 }, status: caughtUp },
    { name: "Garmin turns the token request away", garmin: { ...one, tokenStatus: 500 }, status: caughtUp },
    { name: "Garmin refuses the bearer everywhere", garmin: { ...one, unauthorizedFirst: 99 }, status: caughtUp },
    { name: "no original file", garmin: { ...one, downloads: {} }, status: caughtUp },
    { name: "wellness down, the rest lands", garmin: { ...one, failPaths: { "/wellness-service": 503 } }, status: caughtUp },
    { name: "our server down for the file", garmin: one, status: caughtUp,
      server: (p) => (p.includes("/mac/file") ? new Response("bad gateway", { status: 502 }) : null) },
    { name: "our server refuses one file", garmin: { ...three, downloads: { ...three.downloads, "101": await zip("101") } }, status: caughtUp,
      server: (p) => (p.includes("id=101") ? new Response(JSON.stringify({ error: "too big" }), { status: 413 }) : null) },
    { name: "a gap closes when its activity lands", garmin: one, status: { ...caughtUp, activity_gaps: { "101": "2026-01-15T07:00:00.000Z", "55": "2025-11-01T07:00:00.000Z" } } },
    { name: "a checkpoint write fails and the outcome repairs it", garmin: one, status: caughtUp,
      server: (_p, b) => (b.op === "status" && (b.patch as StatusPatch).wellness_through !== undefined && (b.patch as StatusPatch).last_result === undefined
        ? new Response(JSON.stringify({ error: "Endurance sync failed" }), { status: 500 }) : null) },
    { name: "the activity list is not a list", garmin: one, status: caughtUp, list: `{"message":"maintenance"}` },
    { name: "fitness: never asked, so a year of it", garmin: fit, status: caughtUp, fitness: true },
    { name: "fitness: a new run asks again the same day, the threshold waits", garmin: fit, status: { ...caughtUp, ...read }, fitness: true },
    { name: "fitness: nothing new, so nothing is asked", garmin: { ...fit, activities: [] }, status: { ...caughtUp, ...read }, fitness: true },
    { name: "fitness: a long gap takes two requests", garmin: fit, limits: { floorDays: 800 }, status: { ...caughtUp, ...read, vo2max_through: "2024-06-01" }, fitness: true },
    { name: "fitness: refused is remembered and fails nothing", garmin: { ...one, failPaths: { "/metrics-service": 403, "/biometric-service": 404 } }, status: caughtUp, fitness: true },
    { name: "fitness: no answer now is asked tomorrow", garmin: { ...one, failPaths: { "/metrics-service": 503, "/biometric-service": 429 }, retryAfter: "60" }, status: caughtUp, fitness: true },
    { name: "fitness: another shape is not read as nothing", garmin: { ...one, vo2max: { items: [] }, zones: { zones: [] } }, status: caughtUp, fitness: true },
    { name: "fitness: a refusal still stands", garmin: fit, fitness: true,
      status: { ...caughtUp, vo2max_ask_after: "2026-01-18T00:00:00.000Z", threshold_ask_after: "2026-01-18T00:00:00.000Z" } },
    { name: "fitness: a run Garmin did not answer asks for nothing more", garmin: { ...fit, failPaths: { "/wellness-service": 503 } }, status: caughtUp, fitness: true },
    { name: "fitness: our server cannot store it", garmin: fit, status: caughtUp, fitness: true,
      server: (_p, b) => (b.op === "vo2max" || b.op === "threshold" ? new Response(JSON.stringify({ error: "Endurance sync failed" }), { status: 500 }) : null) },
    { name: "already held", garmin: one, status: caughtUp,
      before: (s) => {
        s.findActivity = () => Promise.resolve({ id: "00000000-0000-4000-8000-000000000001", duplicate_of: null, details_pending: false, raw_sha256: null, raw_file_path: null, needs_file: false });
        s.newestStartedAt = () => Promise.resolve("2026-01-15T07:00:00+00:00");
      } },
  ];
}

async function record(s: Scenario) {
  const store = new FakeStore();
  store.connections.set(U, { vaultSecret: null, enabled: true, keyExpiresAt: "2026-12-01T00:00:00Z", pullMode: "phone" });
  store.devices.set(await sha256Hex(TOKEN), { deviceId: "phone", userId: U, kind: "phone" });
  if (s.status) store.status.set(U, s.status);
  store.knowsFitness = s.fitness === true;
  await s.before?.(store);
  const deps: HandlerDeps = {
    store, garmin: { fetchFn: () => Promise.reject(new Error("no")), now: () => NOW },
    resolveUser: () => Promise.resolve(null), sweepSecret: null, budget: untouchableBudget(), log: () => {},
  };
  const calls: Call[] = [];
  const mock = mockGarmin({ tokenExp: EXP, ...s.garmin });
  const seen = async (to: Call["to"], input: string, init: RequestInit | undefined, res: Response): Promise<Response> => {
    const url = new URL(input);
    const path = (to === "server" ? url.pathname.replace(/^.*\/endurance-sync/, "") : url.pathname) + url.search;
    const bytes = new Uint8Array(await res.clone().arrayBuffer());
    const file = path.startsWith("/download-service");
    const text = new TextDecoder().decode(bytes);
    let answer: unknown;
    if (file) answer = undefined;
    else {
      try {
        answer = JSON.parse(text);
      } catch {
        answer = text;
      }
    }
    // Of a stored file's answer, only what the run reads: ids, laps and streams are the server's business.
    if (path.startsWith("/mac/file") && res.ok) answer = { result: { status: (answer as { result: { status: string } }).result.status } };
    calls.push({
      to, method: init?.method ?? "GET", path,
      ...(typeof init?.body === "string" ? { body: JSON.parse(init.body) } : {}),
      status: res.status,
      ...(res.headers.get("retry-after") ? { retry_after: res.headers.get("retry-after")! } : {}),
      ...(answer === undefined ? {} : { answer }),
    });
    return res;
  };
  let bearer: CachedToken | null = s.cached
    ? { token: fakeJwt(EXP), expiresAt: EXP, keyFingerprint: await keyFingerprint(FAKE_KEY) }
    : null;
  const target = remoteTarget({
    functionUrl: "https://example.test/functions/v1/endurance-sync",
    ingestToken: TOKEN,
    fetchFn: async (input, init) => {
      const u = new URL(input);
      const body = typeof init?.body === "string" ? JSON.parse(init.body) : {};
      const res = s.server?.(u.pathname + u.search, body) ?? await handle(new Request(input, init), deps);
      return await seen("server", input, init, res);
    },
    secrets: {
      garminKey: () => Promise.resolve(FAKE_KEY),
      readBearer: () => Promise.resolve(bearer),
      saveBearer: (t) => Promise.resolve(void (bearer = t)),
      dropBearer: () => Promise.resolve(void (bearer = null)),
    },
  });
  const result = await runGarmin(target, {
    now: () => NOW,
    fetchFn: async (input, init) => {
      const res = s.list !== undefined && input.includes("/activitylist-service") ? new Response(s.list) : await mock.fetchFn(input, init);
      return await seen("garmin", input, init, res);
    },
  }, { limits: s.limits });
  return {
    name: s.name, limits: s.limits ?? {}, cached_bearer: s.cached ? fakeJwt(EXP) : null,
    expect: {
      status: result.status, retryable: result.retryable ?? null, activities: result.activities ?? null,
      fitness: result.fitness ?? null, wellness_days: result.wellness_days ?? null, weights_inserted: result.weights_inserted ?? null,
    },
    calls,
  };
}

async function parsers() {
  const day = (hrv: unknown) => ({ calendarDate: "2026-01-15", lastNightAvg: hrv });
  const w = (o: Record<string, unknown>) => ({ dailyWeightSummaries: [{ allWeightMetrics: [o] }] });
  const at = Date.parse("2026-01-15T06:30:00.250Z");
  const each = (inputs: unknown[], f: (v: unknown) => unknown) => inputs.map((input) => ({ input, output: f(input) }));
  return {
    hrv: each([
      null, {}, { hrvSummaries: null }, { hrvSummaries: [day(52.34), day(null)] }, { hrvSummaries: [day(0)] }, { hrvSummaries: [day(999.96)] },
      { hrvSummaries: [day(52.25), { calendarDate: 5, lastNightAvg: 40 }, 3] }, { hrvSummaries: [day("52")] }, { hrvSummaries: [day(true)] },
    ], (v) => Object.fromEntries(parseHrv(v))),
    resting_hr: each([
      null, [], { restingHeartRate: 48 }, { restingHeartRate: 48.5 }, { restingHeartRate: null }, { restingHeartRate: 19 }, { restingHeartRate: 251 },
      { restingHeartRate: "48" }, { heartRateDTO: { restingHeartRate: 51 } }, { restingHeartRate: null, heartRateDTO: { restingHeartRate: 51 } }, { restingHeartRate: true },
    ], parseRestingHr),
    sleep_s: each([
      null, { dailySleepDTO: { sleepTimeSeconds: 27000 } }, { sleepTimeSeconds: 100.5 }, { dailySleepDTO: { sleepTimeSeconds: null } },
      { dailySleepDTO: { sleepTimeSeconds: 86401 } }, { dailySleepDTO: { sleepTimeSeconds: 0 } }, { dailySleepDTO: null, sleepTimeSeconds: 5 },
    ], parseSleepSeconds),
    weights: each([
      null, {}, w({ samplePk: 9, timestampGMT: at, weight: 72345, sourceType: "INDEX_SCALE" }), w({ samplePK: "a1", timestampGMT: at, weight: 72344.9 }),
      w({ samplePk: 9, date: at, weight: 72345 }), w({ samplePk: 9, timestampGMT: at }), w({ samplePk: 9, timestampGMT: at, weight: 0 }),
      { dateWeightList: [{ samplePk: 1, timestampGMT: at, weight: 70000 }, { samplePk: 1, timestampGMT: at, weight: 71000 }, { samplePk: 2, date: at, weight: 70000 }, { samplePk: 2, timestampGMT: at, weight: 70000 }] },
      w({ samplePk: 1768458600123, timestampGMT: at, weight: 70005 }),
    ], parseWeights),
    vo2max: each([
      null, [], {}, "x", [1], [{ generic: null, cycling: {} }], [{ generic: { calendarDate: "2026-01-15", vo2MaxPreciseValue: 51.25, vo2MaxValue: 51 } }],
      [{ generic: { calendarDate: "2026-01-15", vo2MaxValue: 51 } }], [{ generic: { calendarDate: "2026-01-15", vo2MaxPreciseValue: null, vo2MaxValue: 50 } }],
      [{ generic: { calendarDate: "2026-01-15", vo2Max: 51 } }], [{ generic: { calendarDate: "2026-01-15", vo2MaxValue: 0 } }],
      [{ generic: { calendarDate: "2026-01-15", vo2MaxValue: 99.96 } }], [{ generic: { calendarDate: "15 Jan", vo2MaxValue: 51 } }],
      [{ generic: { calendarDate: "2026-01-16", vo2MaxValue: 52 } }, { generic: { calendarDate: "2026-01-14", vo2MaxValue: 50 } }, { generic: { calendarDate: "2026-01-16", vo2MaxValue: 53 } }],
    ], parseVo2Max),
    threshold: each([
      null, {}, [], [{}], [{ sport: "RUNNING" }], [{ sport: "RUNNING", lactateThresholdHeartRateUsed: 168 }], [{ sport: "DEFAULT", lactateThresholdHeartRateUsed: 161 }],
      [{ sport: "RUNNING", lactateThresholdHeartRateUsed: null }, { sport: "DEFAULT", lactateThresholdHeartRateUsed: 161 }], [{ sport: "RUNNING", lactateThresholdHeartRateUsed: 40 }],
      [{ sport: "CYCLING", lactateThresholdHeartRateUsed: 161 }],
    ], parseThreshold),
    retry_after: each([null, "", "0", "120", "999999", "soon", "Fri, 16 Jan 2026 12:30:00 GMT", "Fri, 16 Jan 2026 11:00:00 GMT"],
      (v) => retryAfterSeconds(v as string | null, NOW.getTime())),
    jwt_exp: each([fakeJwt(EXP), "nonsense", "a.b.c", "", "x.eyJzdWIiOiJ0ZXN0In0.y"], (v) => jwtExp(v as string)),
    key: [{ input: FAKE_KEY, tag: await rejectedKeyTag(FAKE_KEY), fingerprint: await keyFingerprint(FAKE_KEY) }],
  };
}

export async function build(): Promise<string> {
  const runs = [];
  for (const s of await scenarios()) runs.push(await record(s));
  return JSON.stringify({ format: 1, now: NOW.toISOString(), key: FAKE_KEY, parse: await parsers(), runs }, null, 1) + "\n";
}

if (import.meta.main) await Deno.writeTextFile(FILE, await build());
