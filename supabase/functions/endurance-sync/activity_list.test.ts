// The Garmin activity list: what counts as a page (A-76) and how a run pages
// through it, window by window, and resumes when its pages run out (A-75).
// Mocked Garmin and an in-memory store; no network, no real key.
//
//   deno test --allow-env --allow-read supabase/functions/endurance-sync/activity_list.test.ts
import { GarminClient, GarminError } from "./garmin.ts";
import { type GarminDeps, LIST_PAGE, LIST_WINDOW_DAYS, runGarmin, storeTarget, summaryRow, syncGarmin } from "./ingest.ts";
import { assert, assertEquals, assertRejects, FAKE_KEY, FakeStore, FIXTURE, makeZip, mockGarmin } from "./test_helpers.ts";

const U = "user-a";
const NOW = new Date("2026-01-16T12:00:00Z");
/** A first run's start: 30 days back. */
const FIRST_SINCE = "2025-12-17T12:00:00.000Z";
/** Stands in for whatever an error body might quote about the account. */
const SECRET = "SENTINEL-owner-display-name";

function connected(store = new FakeStore()): FakeStore {
  store.connections.set(U, { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: "2026-12-01T00:00:00Z" });
  store.vault.set("garmin_personal_api_key", FAKE_KEY);
  return store;
}

function summary(id: number, startGmt: string) {
  return {
    activityId: id, activityName: `Run ${id}`, startTimeGMT: startGmt,
    activityType: { typeKey: "trail_running" }, duration: 1200, distance: 3570, elevationGain: 60, elevationLoss: 65,
  };
}

/** `n` activities with distinct starts, spread over `days` days from `first` (YYYY-MM-DD). */
function many(firstId: number, n: number, first: string, days: number) {
  return Array.from({ length: n }, (_, i) => {
    const day = new Date(Date.parse(`${first}T00:00:00Z`) + (i % days) * 86_400_000).toISOString().slice(0, 10);
    const hh = String(Math.floor(i / days)).padStart(2, "0");
    return summary(firstId + i, `${day} ${hh}:00:00`);
  });
}

/** One Garmin download (a ZIP of the fixture FIT) served for every id. */
async function downloadsFor(acts: { activityId: number }[]) {
  const zip = await makeZip([{ name: "x_ACTIVITY.fit", bytes: FIXTURE, deflate: true }]);
  return Object.fromEntries(acts.map((a) => [String(a.activityId), zip]));
}

const isList = (url: string) => url.startsWith("/activitylist-service");
const params = (url: string) => new URL(`http://x${url}`).searchParams;
const garminIds = (s: FakeStore) => s.activities.filter((a) => a.source === "garmin").map((a) => a.external_id);

// ------------------------------------------------------------- A-76: a page

function client(reply: () => Response) {
  return new GarminClient("bearer", () => Promise.resolve(reply()));
}

Deno.test("A-76: an activity list is a JSON array of activities; [] and a 204 are an honest nothing", async () => {
  const list = (reply: () => Response) => client(reply).listActivities(0, 100, "2026-01-01", "2026-01-17");
  assertEquals(await list(() => new Response("[]")), []);
  assertEquals(await list(() => new Response(null, { status: 204 })), []);
  const rows = await list(() => new Response(JSON.stringify([{ activityId: 1 }, { activityId: "2" }])));
  assertEquals(rows.map((r) => r.activityId), [1, "2"]);
});

Deno.test("A-76: a malformed 200 is a retryable error naming the status and the body's shape, never its content", async () => {
  const cases: [string, BodyInit, HeadersInit, RegExp, number?][] = [
    ["error object", JSON.stringify({ errorMessage: SECRET }), {}, /HTTP 200 with an object with 1 key, not a list/],
    ["null", "null", {}, /HTTP 200 with null, not a list/],
    ["empty body", "", {}, /HTTP 200 with an empty body, not a list/],
    ["error page", `<html><body>${SECRET}</body></html>`, { "content-type": "text/html; charset=utf-8" },
      /HTTP 200 with a body that is not JSON \(text\/html\), not a list/],
    ["odd content type", `oops ${SECRET}`, { "content-type": `x-${SECRET}` }, /not JSON \(no readable content type\)/],
    ["a string", JSON.stringify(SECRET), {}, /HTTP 200 with a string, not a list/],
    ["entries without an id", JSON.stringify([{ activityId: 1 }, { name: SECRET }, null, { activityId: "" }]), {},
      /HTTP 200 with an array of 4, 3 of them not an activity \(no activityId\)/],
    ["more rows than asked", JSON.stringify([{ activityId: 1 }, { activityId: 2 }, { activityId: 3 }]), {},
      /an array of 3, more than the 2 asked for/, 2],
  ];
  for (const [label, body, headers, match, limit = 100] of cases) {
    const c = client(() => new Response(body, { status: 200, headers }));
    const err = await assertRejects(() => c.listActivities(0, limit, "2026-01-01", "2026-01-17"), match, label);
    assert(err instanceof GarminError, `${label}: a GarminError`);
    assertEquals([(err as GarminError).status, (err as GarminError).retryable], [200, true], label);
    assert(/2026-01-01 to 2026-01-17, from row 0/.test(err.message), `${label}: names the request: ${err.message}`);
    assert(!err.message.includes(SECRET), `${label}: no body content in the message`);
  }
});

Deno.test("A-76: a malformed list fails the run, keeps a pending backfill's start, and the next run retries it", async () => {
  const store = connected();
  // A backfill from 1 November is in flight.
  store.status.set(U, { activities_pending_from: "2025-11-01T00:00:00.000Z" });
  const o = {
    activities: [summary(501, "2025-11-15 07:00:00")],
    downloads: await downloadsFor([{ activityId: 501 }]),
    weights: { dateWeightList: [{ samplePk: 5, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 70500 }] },
  };
  const g = mockGarmin(o);
  const errorObject: GarminDeps["fetchFn"] = (input, init) =>
    isList(new URL(input).pathname)
      ? Promise.resolve(new Response(JSON.stringify({ message: SECRET, code: 7 }), { status: 200 }))
      : g.fetchFn(input, init);
  const logs: Record<string, unknown>[] = [];
  const r = await syncGarmin(store, U, { fetchFn: errorObject, now: () => NOW, log: (f) => logs.push(f) });
  assertEquals([r.status, r.retryable], ["failed", true], JSON.stringify(r));
  assertEquals([r.activities!.listed, r.activities!.list_pages], [0, 0]);
  assert(/activity list \(2025-11-01 to .*HTTP 200 with an object with 2 keys/.test(r.errors!.join(" ")), `${r.errors}`);
  const st = store.status.get(U)!;
  assertEquals(st.activities_pending_from, "2025-11-01T00:00:00.000Z", "the backfill's start is not cleared");
  assertEquals(st.last_success_at, undefined, "never recorded as a successful empty sync");
  assert(/HTTP 200 with an object with 2 keys/.test(st.last_error ?? ""), "the owner sees it");
  assertEquals(r.weights_inserted, 1, "the other stages still ran");
  for (const text of [JSON.stringify(r), JSON.stringify(store.statusWrites), JSON.stringify(logs)]) {
    assert(!text.includes(SECRET), "the body's content is never stored, returned or logged");
  }
  // Garmin answers properly next time: the same range, the activity lands.
  const r2 = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW });
  assertEquals(r2.status, "ok", JSON.stringify(r2.errors));
  assertEquals(params(g.calls.find((c) => isList(c.url))!.url).get("startDate"), "2025-11-01");
  assertEquals(r2.activities!.inserted, 1);
  assertEquals(store.status.get(U)!.activities_pending_from, null);
});

Deno.test("A-76: a malformed later page claims nothing; the rows of earlier pages wait for a whole window", async () => {
  const store = connected();
  const acts = many(2000, 150, "2026-01-01", 15);
  const g = mockGarmin({ activities: acts, downloads: await downloadsFor(acts) });
  const page2Null: GarminDeps["fetchFn"] = (input, init) => {
    const u = new URL(input);
    return isList(u.pathname) && u.searchParams.get("start") === String(LIST_PAGE)
      ? Promise.resolve(new Response("null", { status: 200 }))
      : g.fetchFn(input, init);
  };
  const limits = { maxDownloads: 200 };
  const r = await runGarmin(storeTarget(store, U), { fetchFn: page2Null, now: () => NOW }, { limits });
  assertEquals([r.status, r.retryable], ["failed", true]);
  assertEquals(store.activities.length, 0, "page 1's 100 rows are not imported as if the window were complete");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 0);
  assertEquals(store.status.get(U)!.activities_pending_from, FIRST_SINCE, "the first run's start stays pending");
  const r2 = await runGarmin(storeTarget(store, U), { fetchFn: g.fetchFn, now: () => NOW }, { limits });
  assertEquals(r2.status, "ok", JSON.stringify(r2.errors));
  assertEquals(r2.activities!.listed, 150);
  assertEquals(new Set(garminIds(store)).size, 150);
  assertEquals(garminIds(store).length, 150, "each exactly once");
  assertEquals(store.status.get(U)!.activities_pending_from, null);
});

// ------------------------------------------------- A-75: paging and the cap

Deno.test("A-75: 250 activities over three pages are each imported exactly once", async () => {
  const store = connected();
  const acts = many(3000, 250, "2026-01-01", 15);
  const g = mockGarmin({ activities: acts, downloads: await downloadsFor(acts) });
  const limits = { maxDownloads: 300 };
  const r = await runGarmin(storeTarget(store, U), { fetchFn: g.fetchFn, now: () => NOW }, { limits });
  assertEquals(r.status, "ok", JSON.stringify(r.errors));
  assertEquals([r.activities!.listed, r.activities!.list_pages, r.activities!.list_capped], [250, 3, false]);
  assertEquals(g.calls.filter((c) => isList(c.url)).map((c) => params(c.url).get("start")), ["0", "100", "200"]);
  assertEquals(r.activities!.inserted + r.activities!.duplicates, 250);
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 250, "one download each");
  assertEquals(new Set(garminIds(store)).size, 250);
  assertEquals(garminIds(store).length, 250);
  // A second run imports nothing twice.
  const r2 = await runGarmin(storeTarget(store, U), { fetchFn: g.fetchFn, now: () => NOW }, { limits });
  assertEquals([r2.status, r2.activities!.inserted, r2.activities!.duplicates], ["ok", 0, 0]);
  assertEquals(garminIds(store).length, 250);
});

Deno.test("A-75: a range longer than one window is listed window by window, oldest first, with no gap", async () => {
  assertEquals(LIST_WINDOW_DAYS, 90);
  const store = connected();
  const acts = [summary(1, "2025-06-02 07:00:00"), summary(2, "2025-10-01 07:00:00"), summary(3, "2026-01-10 07:00:00")];
  const g = mockGarmin({ activities: acts, downloads: await downloadsFor(acts) });
  const r = await syncGarmin(store, U, { fetchFn: g.fetchFn, now: () => NOW }, { since: new Date("2025-06-01T00:00:00Z") });
  assertEquals(r.status, "ok", JSON.stringify(r.errors));
  const windows = g.calls.filter((c) => isList(c.url)).map((c) => [params(c.url).get("startDate"), params(c.url).get("endDate")]);
  assertEquals(windows, [["2025-06-01", "2025-08-29"], ["2025-08-30", "2025-11-27"], ["2025-11-28", "2026-01-17"]]);
  assertEquals([r.activities!.listed, r.activities!.list_pages, r.activities!.list_capped], [3, 3, false]);
  assertEquals(garminIds(store).sort(), ["1", "2", "3"]);
  assertEquals(store.status.get(U)!.activities_pending_from, null);
});

Deno.test("A-75: running out of list pages is flagged and logged, and later runs list on from where it stopped", async () => {
  const store = connected();
  const early = [summary(1, "2025-06-10 07:00:00"), summary(2, "2025-07-10 07:00:00"), summary(3, "2025-08-20 07:00:00")];
  const dense = many(4000, 150, "2025-09-01", 45); // in the second window: two pages
  const late = [summary(9, "2026-01-10 07:00:00")];
  const acts = [...early, ...dense, ...late];
  const g = mockGarmin({ activities: acts, downloads: await downloadsFor(acts) });
  const logs: Record<string, unknown>[] = [];
  const d: GarminDeps = { fetchFn: g.fetchFn, now: () => NOW, log: (f) => logs.push(f) };
  const limits = { maxListPages: 2, maxDownloads: 300 };

  // Run 1: the first window takes one page; the second fills the other, so it
  // is not finished, and its 100 rows wait.
  const r1 = await runGarmin(storeTarget(store, U), d, { since: new Date("2025-06-01T00:00:00Z"), limits, userId: U });
  assertEquals(r1.status, "ok", "a capped run that moved on is not a failure");
  assertEquals([r1.activities!.list_capped, r1.activities!.list_pages, r1.activities!.listed], [true, 2, 3]);
  assertEquals(garminIds(store).sort(), ["1", "2", "3"], "only the finished window is imported");
  assertEquals(store.status.get(U)!.activities_pending_from, "2025-08-30T00:00:00.000Z", "the next run starts at the unfinished window");
  const capped = logs.find((l) => l.event === "garmin_activity_list_capped");
  assertEquals(capped, {
    event: "garmin_activity_list_capped", user_id: U, pages: 2, listed: 3, window: "2025-08-30..2025-11-27",
    resume_from: "2025-08-30T00:00:00.000Z",
  });
  const lastResult = store.status.get(U)!.last_result as { activities: { list_capped: boolean } };
  assertEquals(lastResult.activities.list_capped, true, "visible in integration_status too");

  // Run 2, an ordinary run: it gets through the dense window and stops again.
  const r2 = await runGarmin(storeTarget(store, U), d, { limits, userId: U });
  assertEquals(r2.status, "ok", JSON.stringify(r2.errors));
  assertEquals(r2.activities!.list_capped, true);
  assertEquals(garminIds(store).length, 153);
  const pending2 = store.status.get(U)!.activities_pending_from!;
  assert(pending2 > "2025-08-30T00:00:00.000Z", `moved on: ${pending2}`);

  // Run 3 finishes the range and clears the pending start.
  const r3 = await runGarmin(storeTarget(store, U), d, { limits, userId: U });
  assertEquals(r3.status, "ok", JSON.stringify(r3.errors));
  assertEquals(r3.activities!.list_capped, false);
  assertEquals(store.status.get(U)!.activities_pending_from, null);
  assertEquals(new Set(garminIds(store)).size, acts.length);
  assertEquals(garminIds(store).length, acts.length, "every activity exactly once");
});

Deno.test("A-75: a listing that cannot get past a window says so instead of reporting a cap every hour", async () => {
  // The run's first window alone needs more pages than the run may use.
  const one = connected();
  const acts = many(5000, 150, "2026-01-01", 15);
  const g = mockGarmin({ activities: acts, downloads: await downloadsFor(acts) });
  const r = await runGarmin(storeTarget(one, U), { fetchFn: g.fetchFn, now: () => NOW }, { limits: { maxListPages: 1 } });
  assertEquals([r.status, r.retryable, r.activities!.list_capped], ["failed", false, true]);
  assert(/from 2025-12-17 to 2026-01-17 needs more than the 1 list pages one run may use, so the activity import cannot get past 2025-12-17/
    .test(r.errors!.join(" ")), `${r.errors}`);
  assertEquals(one.activities.length, 0);
  assertEquals(one.status.get(U)!.activities_pending_from, FIRST_SINCE, "nothing is skipped");

  // Or a run stops no further on than the last one did: it started earlier
  // (the newest row held, 2 June, less the overlap) and spent its pages on a
  // window the last run had finished before reaching the dense one.
  const two = connected();
  const held = summaryRow(summary(1, "2025-06-02 07:00:00"))!;
  const row = await two.insertActivity(U, { ...held, fidelity: 30, raw_file_path: `${U}/held.fit`, raw_sha256: "0".repeat(64) });
  await two.markDetailsWritten(U, row!.id);
  two.status.set(U, { activities_pending_from: "2025-08-30T00:00:00.000Z" }); // where the last run's pages ran out
  const dense = many(6000, 250, "2025-10-01", 25);
  const g2 = mockGarmin({ activities: [summary(1, "2025-06-02 07:00:00"), ...dense], downloads: await downloadsFor(dense) });
  const again = await runGarmin(storeTarget(two, U), { fetchFn: g2.fetchFn, now: () => NOW }, { limits: { maxListPages: 2 } });
  const windows = g2.calls.filter((c) => isList(c.url)).map((c) => params(c.url).get("startDate"));
  assertEquals(windows, ["2025-05-31", "2025-08-29"], "from the overlap, so the dense window starts a day earlier");
  assertEquals([again.status, again.retryable, again.activities!.list_capped], ["failed", false, true]);
  assert(/from 2025-05-31 to 2025-11-26 needs more than the 2 list pages .* cannot get past 2025-08-29/.test(again.errors!.join(" ")),
    `${again.errors}`);
  assertEquals(garminIds(two), ["1"], "nothing from the window it cannot finish");
});
