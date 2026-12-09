// ST-141 (audit D-5): the athlete's daily request and byte budget for
// /upload, /poll and /backfill, through handle() over in-memory stores and a
// mocked Garmin. The SQL charge itself (atomic, refuses without adding,
// service role only) is proven in validate-db "ST-141".
import { sha256Hex } from "./garmin.ts";
import { handle, type HandlerDeps } from "./handler.ts";
import {
  budgetLimitsFromEnv,
  DEFAULT_DAILY_BYTES,
  DEFAULT_DAILY_REQUESTS,
  localDay,
  secondsUntilNextDay,
  type SyncBudget,
} from "./budget.ts";
import { ingestUpload } from "./ingest.ts";
import { INGEST_TOKEN_HEADER } from "./mac.ts";
import { supabaseBudgetStore } from "./store.ts";
import {
  assert,
  assertEquals,
  FakeBudgetStore,
  FakeStore,
  FIXTURE,
  mockGarmin,
  testBudget,
  untouchableBudget,
} from "./test_helpers.ts";

const U = "athlete";
const BASE = "https://example.test/functions/v1/endurance-sync";
const NOW = new Date("2026-12-08T18:00:00Z");

/** Counts what reaches the upload pipeline, the only path to a file parser. */
function parserSpy() {
  const calls: string[] = [];
  const fn: typeof ingestUpload = (store, userId, name, bytes) => {
    calls.push(name);
    return ingestUpload(store, userId, name, bytes);
  };
  return { calls, fn };
}

function deps(budget: SyncBudget, store = new FakeStore(), user: string | null = U) {
  const g = mockGarmin({ activities: [] });
  const spy = parserSpy();
  const logs: Record<string, unknown>[] = [];
  const d: HandlerDeps = {
    store,
    garmin: { fetchFn: g.fetchFn, now: () => NOW },
    resolveUser: () => Promise.resolve(user),
    sweepSecret: "s3cret",
    budget,
    log: (f) => logs.push(f),
    ingestUpload: spy.fn,
  };
  return { d, store, garmin: g, spy, logs };
}

const upload = (body: BodyInit, headers: Record<string, string> = {}, name = "run.fit") =>
  new Request(`${BASE}/upload?name=${name}`, { method: "POST", body, headers });
const poll = () => new Request(`${BASE}/poll`, { method: "POST" });
const backfill = () => new Request(`${BASE}/backfill`, { method: "POST", body: JSON.stringify({ since: "2026-11-01" }) });

// ------------------------------------------------------------ over budget

Deno.test("budget: an upload over the day's requests is 429 with Retry-After, before any parser runs", async () => {
  const budget = testBudget({ limits: { requests: 1 }, now: () => NOW });
  const t = deps(budget);
  assertEquals((await handle(poll(), t.d)).status, 200, "the day's one request");
  const res = await handle(upload(FIXTURE), t.d);
  assertEquals(res.status, 429);
  const body = await res.json();
  // 18:00 UTC; the athlete's zone is UTC (app_tz's fallback): six hours to midnight.
  assertEquals(res.headers.get("retry-after"), String(6 * 3600));
  assertEquals(body.retry_after_seconds, 6 * 3600);
  assertEquals([body.budget.day, body.budget.time_zone, body.budget.used.requests], ["2026-12-08", "UTC", 1]);
  assert(/Daily limit reached: 1 endurance sync requests/.test(body.error), body.error);
  assertEquals(t.spy.calls, [], "the parser was never called");
  assertEquals([t.store.activities.length, t.store.files.size], [0, 0], "nothing stored");
  assertEquals(budget.store.usage.get(`${U}|2026-12-08`), { requests: 1, bytes: 0 }, "a refused request adds nothing");
  assertEquals(t.logs.at(-1)?.budget, "refused", "the refusal is logged for the operator");
});

Deno.test("budget: an upload over the day's bytes is 429 before the parser; the request still counts", async () => {
  const budget = testBudget({ limits: { bytes: FIXTURE.length + 100 }, now: () => NOW });
  const t = deps(budget);
  assertEquals((await handle(upload(FIXTURE), t.d)).status, 200, "the first upload fits");
  const res = await handle(upload(FIXTURE, {}, "again.fit"), t.d);
  assertEquals(res.status, 429);
  assert(res.headers.get("retry-after") !== null, "Retry-After set");
  assert(/Daily upload limit reached/.test((await res.json()).error), "says which limit");
  assertEquals(t.spy.calls, ["run.fit"], "only the upload within the budget was parsed");
  assertEquals(budget.store.usage.get(`${U}|2026-12-08`), { requests: 2, bytes: FIXTURE.length });
});

/** A budget with `used` bytes already spent today by U. */
function spent(limitBytes: number, used: number) {
  const budget = testBudget({ limits: { bytes: limitBytes }, now: () => NOW });
  budget.store.usage.set(`${U}|2026-12-08`, { requests: 0, bytes: used });
  return budget;
}

Deno.test("budget: a declared size over the day's bytes is refused before a byte is read", async () => {
  const budget = spent(3000, 2000);
  const t = deps(budget);
  let pulled = 0;
  const body = new ReadableStream<Uint8Array>({
    pull(c) {
      pulled++;
      c.enqueue(new Uint8Array(512));
      if (pulled >= 4) c.close();
    },
  });
  const res = await handle(upload(body, { "content-length": "2048" }), t.d);
  assertEquals(res.status, 429);
  assertEquals(pulled <= 1, true, `the body was not read (${pulled} pulls; a stream may prefetch one)`);
  assertEquals(t.spy.calls, []);
  assertEquals(budget.store.charges.map((c) => [c.requests, c.bytes, c.ok]), [[1, 0, true]], "no byte charge was attempted");
});

Deno.test("budget: a chunked upload with no declared size is charged on what arrived, before the parser", async () => {
  const budget = spent(2000, 1000);
  const t = deps(budget);
  const body = new ReadableStream<Uint8Array>({
    start(c) {
      c.enqueue(new Uint8Array(800));
      c.enqueue(new Uint8Array(800));
      c.close();
    },
  });
  const res = await handle(upload(body), t.d);
  assertEquals(res.status, 429);
  assertEquals(t.spy.calls, []);
  assertEquals(budget.store.charges.map((c) => [c.requests, c.bytes, c.ok]), [[1, 0, true], [0, 1600, false]]);
});

Deno.test("budget: a malformed multipart body over budget is 429, not the multipart parser's 400", async () => {
  const budget = spent(100, 90);
  const t = deps(budget);
  const res = await handle(
    new Request(`${BASE}/upload`, {
      method: "POST",
      headers: { "content-type": "multipart/form-data; boundary=x" },
      body: "this is not a multipart body at all",
    }),
    t.d,
  );
  assertEquals(res.status, 429, "refused before the multipart parser could reject it");
  assertEquals(t.spy.calls, []);
});

Deno.test("budget: one upload larger than a whole day's bytes is 413 with no Retry-After", async () => {
  const budget = testBudget({ limits: { bytes: 100 }, now: () => NOW });
  const t = deps(budget);
  const res = await handle(upload(FIXTURE), t.d);
  assertEquals(res.status, 413);
  assertEquals(res.headers.get("retry-after"), null, "no day would take it");
  assert(/Split it into smaller files/.test((await res.json()).error), "says what to do");
  assertEquals(t.spy.calls, []);
});

Deno.test("budget: /poll and /backfill over the day's requests are 429 and Garmin is never called", async () => {
  const store = new FakeStore();
  store.connections.set(U, { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: null });
  const budget = testBudget({ limits: { requests: 0 }, now: () => NOW });
  const t = deps(budget, store);
  for (const req of [poll(), backfill()]) {
    const res = await handle(req, t.d);
    assertEquals(res.status, 429);
    assert(res.headers.get("retry-after") !== null, "Retry-After set");
  }
  assertEquals(t.garmin.calls.length, 0, "no Garmin call, no token minted");
  assertEquals(store.statusWrites.length, 0, "no run recorded");
});

Deno.test("budget: a budget store that cannot answer closes the routes (503), never opens them", async () => {
  const store = new FakeBudgetStore();
  store.fail = true;
  const t = deps(testBudget({ store, now: () => NOW }));
  const captured: Record<string, string | undefined>[] = [];
  t.d.capture = (_e, tags) => {
    captured.push(tags);
    return Promise.resolve();
  };
  for (const req of [upload(FIXTURE), poll()]) assertEquals((await handle(req, t.d)).status, 503);
  assertEquals(t.spy.calls, []);
  assertEquals(t.garmin.calls.length, 0);
  assertEquals(captured.map((c) => c.stage), ["budget", "budget"], "reported as ours");
});

// ----------------------------------------------------------- under budget

Deno.test("budget: under the budget, upload, poll and backfill pass and are counted", async () => {
  const budget = testBudget({ limits: { requests: 3, bytes: 10 * FIXTURE.length }, now: () => NOW });
  const t = deps(budget);
  const up = await handle(upload(FIXTURE), t.d);
  assertEquals(up.status, 200);
  assertEquals((await up.json()).results[0].status, "inserted");
  assertEquals(t.spy.calls, ["run.fit"]);
  assertEquals((await handle(poll(), t.d)).status, 200);
  assertEquals((await handle(backfill(), t.d)).status, 200);
  assertEquals(budget.store.usage.get(`${U}|2026-12-08`), { requests: 3, bytes: FIXTURE.length });
  assertEquals((await handle(poll(), t.d)).status, 429, "the fourth is over");
  // Another athlete's day is their own.
  const other = deps(budget, new FakeStore(), "someone-else");
  assertEquals((await handle(poll(), other.d)).status, 200);
});

Deno.test("budget: multipart is charged on the body received and parsed after", async () => {
  const budget = testBudget({ now: () => NOW });
  const t = deps(budget);
  const form = new FormData();
  form.set("file", new File([FIXTURE], "run.fit"));
  const req = new Request(`${BASE}/upload`, { method: "POST", body: form });
  const res = await handle(req, t.d);
  assertEquals(res.status, 200);
  const byteCharge = budget.store.charges.find((c) => c.bytes > 0)!;
  assert(byteCharge.bytes > FIXTURE.length, `the framing counts too (${byteCharge.bytes} > ${FIXTURE.length})`);
  assertEquals(t.spy.calls, ["run.fit"]);
});

// ----------------------------------------------------------- day boundary

Deno.test("budget: the day resets at the athlete's midnight (app_tz), not UTC's", async () => {
  const store = new FakeBudgetStore();
  store.tz.set(U, "America/Los_Angeles"); // UTC-8 in December
  let now = new Date("2026-12-08T23:30:00Z"); // 15:30 on the 8th in Los Angeles
  const budget = testBudget({ store, limits: { requests: 1 }, now: () => now });
  const t = deps(budget);

  assertEquals((await handle(poll(), t.d)).status, 200, "the day's one request");
  assertEquals((await handle(poll(), t.d)).status, 429);

  now = new Date("2026-12-09T00:30:00Z"); // UTC's new day; still 16:30 on the 8th in Los Angeles
  const stillOver = await handle(poll(), t.d);
  assertEquals(stillOver.status, 429, "UTC midnight resets nothing");
  const body = await stillOver.json();
  assertEquals([body.budget.day, body.budget.time_zone], ["2026-12-08", "America/Los_Angeles"]);
  assertEquals(stillOver.headers.get("retry-after"), String(7.5 * 3600), "until 00:00 in Los Angeles (08:00 UTC)");

  now = new Date("2026-12-09T07:59:59Z"); // 23:59:59 on the 8th
  assertEquals((await handle(poll(), t.d)).status, 429, "one second before local midnight");
  assertEquals(
    (await handle(poll(), t.d)).headers.get("retry-after"),
    "1",
    "one second to go",
  );

  now = new Date("2026-12-09T08:00:00Z"); // 00:00 on the 9th in Los Angeles
  assertEquals((await handle(poll(), t.d)).status, 200, "a fresh day");
  assertEquals((await handle(upload(FIXTURE), t.d)).status, 429, "and its one request is used");
  assertEquals([...store.usage.keys()].sort(), [`${U}|2026-12-08`, `${U}|2026-12-09`]);
});

Deno.test("budget: localDay and secondsUntilNextDay follow DST, half-hour zones and fall back to UTC", () => {
  // America/New_York: 2026-03-08 has 23 hours, 2026-11-01 has 25.
  assertEquals(localDay(new Date("2026-03-08T05:00:00Z"), "America/New_York"), "2026-03-08");
  assertEquals(secondsUntilNextDay(new Date("2026-03-08T05:00:00Z"), "America/New_York"), 23 * 3600);
  assertEquals(secondsUntilNextDay(new Date("2026-11-01T04:00:00Z"), "America/New_York"), 25 * 3600);
  // Asia/Kolkata is UTC+5:30: 18:00 UTC is 23:30 local.
  assertEquals(localDay(NOW, "Asia/Kolkata"), "2026-12-08");
  assertEquals(secondsUntilNextDay(NOW, "Asia/Kolkata"), 1800);
  // Ahead of UTC: 18:00 UTC on the 8th is already the 9th in Auckland (UTC+13 in December).
  assertEquals(localDay(NOW, "Pacific/Auckland"), "2026-12-09");
  // A zone ICU does not know is bucketed as UTC rather than refusing the athlete.
  assertEquals(localDay(NOW, "Not/AZone"), "2026-12-08");
  assertEquals(secondsUntilNextDay(NOW, "Not/AZone"), 6 * 3600);
});

// ---------------------------------------------------- /sweep and /mac

Deno.test("budget: /sweep and /mac are never charged and never consult the budget", async () => {
  const store = new FakeStore();
  const TOKEN = `stgd_${"c".repeat(64)}`;
  store.connections.set(U, { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: null, pullMode: "mac" });
  store.devices.set(await sha256Hex(TOKEN), { deviceId: "dev-1", userId: U });
  const budget = untouchableBudget(); // limits 0/0: an athlete's request here is refused outright
  const t = deps(budget, store, null);

  const sweep = await handle(new Request(`${BASE}/sweep`, { method: "POST", headers: { "x-sweep-secret": "s3cret" } }), t.d);
  assertEquals(sweep.status, 200);
  // Its own auth, exactly as before: no secret is still 403.
  assertEquals((await handle(new Request(`${BASE}/sweep`, { method: "POST" }), t.d)).status, 403);

  const mac = (path: string, body: BodyInit, token: string | null = TOKEN) =>
    handle(new Request(`${BASE}${path}`, { method: "POST", headers: token ? { [INGEST_TOKEN_HEADER]: token } : {}, body }), t.d);
  assertEquals((await mac("/mac", JSON.stringify({ op: "progress" }))).status, 200);
  // The Mac's FIT upload is the byte-heavy route, and the budget's limit is 0 bytes.
  const file = await mac("/mac/file?id=101&name=Run", FIXTURE);
  assertEquals(file.status, 200);
  assertEquals((await file.json()).result.status, "inserted");
  // Its own auth, exactly as before: no token is still 401.
  assertEquals((await mac("/mac", JSON.stringify({ op: "progress" }), null)).status, 401);

  assertEquals(budget.touched, [], "the budget was never consulted");
  assertEquals(t.spy.calls, [], "the athlete upload pipeline was not used either");

  // The same budget refuses an athlete's own request: the routes above were exempt, not the budget open.
  const athlete = deps(budget, store, U);
  assertEquals((await handle(poll(), athlete.d)).status, 503, "an untouchable budget fails closed");
});

// ---------------------------------------------------------- the real store

Deno.test("budget: the Supabase store reads app_tz and charges through the one RPC, failing on an odd answer", async () => {
  const calls: [string, unknown][] = [];
  let answer: { data: unknown; error: { message: string } | null } = { data: { ok: true, bytes: 5, requests: 1 }, error: null };
  const db = {
    rpc: (name: string, args: unknown) => {
      calls.push([name, args]);
      return Promise.resolve(name === "app_tz" ? { data: "Europe/Paris", error: null } : answer);
    },
  };
  const s = supabaseBudgetStore(db as unknown as Parameters<typeof supabaseBudgetStore>[0]);
  assertEquals(await s.userTz(U), "Europe/Paris");
  assertEquals(await s.charge(U, "2026-12-08", { requests: 1, bytes: 0 }, { requests: 200, bytes: 300 }), {
    ok: true,
    requests: 1,
    bytes: 5,
  });
  assertEquals(calls, [
    ["app_tz", { p_user_id: U }],
    ["charge_endurance_sync_budget", {
      p_user_id: U, p_day: "2026-12-08", p_requests: 1, p_bytes: 0, p_max_requests: 200, p_max_bytes: 300,
    }],
  ]);
  answer = { data: null, error: { message: "permission denied for function charge_endurance_sync_budget" } };
  let threw = false;
  try {
    await s.charge(U, "2026-12-08", { requests: 1, bytes: 0 }, { requests: 1, bytes: 1 });
  } catch {
    threw = true;
  }
  assert(threw, "a database error is thrown (the handler answers 503), never read as ok");
  answer = { data: { something: "else" }, error: null };
  threw = false;
  try {
    await s.charge(U, "2026-12-08", { requests: 1, bytes: 0 }, { requests: 1, bytes: 1 });
  } catch {
    threw = true;
  }
  assert(threw, "an answer without ok is not an approval");
});

// ------------------------------------------------------------------ env

Deno.test("budget: limits come from the environment with safe defaults", () => {
  const env = (o: Record<string, string>) => (name: string) => o[name];
  assertEquals(budgetLimitsFromEnv(env({})), { requests: DEFAULT_DAILY_REQUESTS, bytes: DEFAULT_DAILY_BYTES });
  assertEquals(DEFAULT_DAILY_REQUESTS, 200);
  assertEquals(DEFAULT_DAILY_BYTES, 256 * 1024 * 1024);
  assertEquals(
    budgetLimitsFromEnv(env({ ENDURANCE_SYNC_DAILY_REQUESTS: "50", ENDURANCE_SYNC_DAILY_BYTES: " 1048576 " })),
    { requests: 50, bytes: 1048576 },
  );
  // Malformed is ignored (the default), never read as zero or as unlimited.
  for (const bad of ["", "-1", "1e9", "ten", "12.5", "0x10"]) {
    assertEquals(
      budgetLimitsFromEnv(env({ ENDURANCE_SYNC_DAILY_REQUESTS: bad, ENDURANCE_SYNC_DAILY_BYTES: bad })),
      { requests: DEFAULT_DAILY_REQUESTS, bytes: DEFAULT_DAILY_BYTES },
      `"${bad}"`,
    );
  }
  // Zero is honoured: it closes the routes. Huge is clamped to what the columns hold.
  assertEquals(budgetLimitsFromEnv(env({ ENDURANCE_SYNC_DAILY_REQUESTS: "0", ENDURANCE_SYNC_DAILY_BYTES: "0" })), {
    requests: 0,
    bytes: 0,
  });
  assertEquals(budgetLimitsFromEnv(env({ ENDURANCE_SYNC_DAILY_REQUESTS: "99999999999" })).requests, 2_147_483_647);
});
