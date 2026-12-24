// The Garmin client, the ingest pipeline and the request handler, against a
// mocked Garmin and an in-memory store. No network, no Supabase, no real key.
//
//   deno test --allow-read supabase/functions/endurance-sync/sync.test.ts
import {
  GarminClient,
  jwtExp,
  keyFingerprint,
  mintToken,
  parseHrv,
  parseRestingHr,
  parseSleepSeconds,
  parseWeights,
  tokenUsable,
} from "./garmin.ts";
import { handle, type HandlerDeps, secretsEqual } from "./handler.ts";
import {
  fitFromDownload,
  ingestParsed,
  ingestUpload,
  MAX_DOWNLOADS_PER_RUN,
  NonFitOriginal,
  syncGarmin,
  UPLOAD_MAX_ENTRY_BYTES,
} from "./ingest.ts";
import { buildStreams, fitLap, MAX_LAPS, ParseError, parseActivityFile, parseFit } from "./parse.ts";
import { safeErrorCode, supabaseStore, vaultSecretName } from "./store.ts";
import { ZipError } from "./zip.ts";
import {
  assert,
  assertEquals,
  assertRejects,
  FAKE_KEY,
  FakeStore,
  fakeJwt,
  FIXTURE,
  makeZip,
  mockGarmin,
  type MockGarminOptions,
  testBudget,
  untouchableBudget,
} from "./test_helpers.ts";

const U = "user-a";
const NOW = new Date("2026-01-16T12:00:00Z");

function connected(store = new FakeStore()): FakeStore {
  store.connections.set(U, { vaultSecret: "garmin_personal_api_key", enabled: true, keyExpiresAt: "2026-12-01T00:00:00Z" });
  store.vault.set("garmin_personal_api_key", FAKE_KEY);
  return store;
}

function summary(id: number, startGmt: string, extra: Record<string, unknown> = {}) {
  return {
    activityId: id, activityName: `Run ${id}`, startTimeGMT: startGmt,
    activityType: { typeKey: "trail_running" }, duration: 1200, distance: 3570, elevationGain: 60, elevationLoss: 65,
    ...extra,
  };
}

async function garminZip(id: string) {
  return await makeZip([{ name: `${id}_ACTIVITY.fit`, bytes: FIXTURE, deflate: true }]);
}

// ----------------------------------------------------------------- client

Deno.test("mintToken: ApiKey header, no body, exp read from the JWT", async () => {
  const g = mockGarmin({ tokenExp: 2_000_000_000 });
  const t = await mintToken(FAKE_KEY, g.fetchFn);
  assertEquals(t.expiresAt, 2_000_000_000);
  assertEquals(g.calls[0].method, "POST");
  assertEquals(g.calls[0].auth, `ApiKey ${FAKE_KEY}`);
  assertEquals(t.keyFingerprint, await keyFingerprint(FAKE_KEY));
});

Deno.test("mintToken: a rejected key is non-retryable and the message never holds the key", async () => {
  const g = mockGarmin({ tokenStatus: 401 });
  const err = await assertRejects(() => mintToken(FAKE_KEY, g.fetchFn), /133 characters/, "rejected key");
  assert(!err.message.includes(FAKE_KEY), "key not in message");
  assertEquals((err as unknown as { retryable: boolean }).retryable, false);
});

Deno.test("mintToken: Garmin down is retryable", async () => {
  const err = await assertRejects(() => mintToken(FAKE_KEY, mockGarmin({ tokenStatus: 503 }).fetchFn), /HTTP 503/, "503");
  assertEquals((err as unknown as { retryable: boolean }).retryable, true);
});

Deno.test("jwtExp and tokenUsable: same key, more than an hour left", async () => {
  assertEquals(jwtExp(fakeJwt(123)), 123);
  assertEquals(jwtExp("not-a-jwt"), null);
  const fp = await keyFingerprint(FAKE_KEY);
  const t = { token: "x", expiresAt: 10_000, keyFingerprint: fp };
  assert(tokenUsable(t, fp, 10_000 - 3_601), "usable with 1h+ left");
  assert(!tokenUsable(t, fp, 10_000 - 3_599), "renewed inside the last hour");
  assert(!tokenUsable(t, await keyFingerprint("other"), 0), "a rotated key never reuses the old token");
  assert(!tokenUsable(null, fp, 0), "no cache");
});

Deno.test("GarminClient: one 401 renews the token once and retries", async () => {
  const g = mockGarmin({ unauthorizedFirst: 1, activities: [summary(1, "2026-01-15 07:00:00")] });
  let renewed = 0;
  const c = new GarminClient("old", g.fetchFn, undefined, () => {
    renewed++;
    return Promise.resolve("new");
  });
  const rows = await c.listActivities(0, 10, "2026-01-01", "2026-01-17");
  assertEquals(rows.length, 1);
  assertEquals(renewed, 1);
  assertEquals(g.calls.map((x) => x.auth), ["Bearer old", "Bearer new"]);
});

Deno.test("response parsers: unknown is null, never zero", () => {
  assertEquals([...parseHrv({ hrvSummaries: [{ calendarDate: "2026-01-15", lastNightAvg: 48 }, { calendarDate: "2026-01-16" }] })],
    [["2026-01-15", 48]]);
  assertEquals(parseHrv(null).size, 0);
  assertEquals(parseRestingHr({ restingHeartRate: 47 }), 47);
  assertEquals(parseRestingHr({ restingHeartRate: 0 }), null);
  assertEquals(parseRestingHr("garbage"), null);
  assertEquals(parseSleepSeconds({ dailySleepDTO: { sleepTimeSeconds: 27000 } }), 27000);
  assertEquals(parseSleepSeconds({ dailySleepDTO: {} }), null);
  const w = parseWeights({
    dailyWeightSummaries: [{ allWeightMetrics: [
      { samplePk: 9, timestampGMT: Date.parse("2026-01-15T06:30:00Z"), weight: 72345.6, sourceType: "INDEX_SCALE" },
      { samplePk: 9, timestampGMT: 0, weight: 1 },
      { samplePk: 10, timestampGMT: 0 },
    ] }],
  });
  assertEquals(w.skippedNoUtcTime, 0);
  assertEquals(w.samples, [{ external_id: "9", measured_at: "2026-01-15T06:30:00.000Z", weight_kg: 72.35, source_device: "INDEX_SCALE" }]);
});

// ----------------------------------------------------------------- pull

function deps(o: MockGarminOptions) {
  const g = mockGarmin(o);
  return { g, d: { fetchFn: g.fetchFn, now: () => NOW } };
}

Deno.test("syncGarmin: stores the original FIT, parses laps and streams, records success", async () => {
  const store = connected();
  const { g, d } = deps({
    activities: [summary(111, "2026-01-15 07:00:00")],
    downloads: { "111": await garminZip("111") },
    hrv: { hrvSummaries: [{ calendarDate: "2026-01-16", lastNightAvg: 51 }] },
    restingHr: 46,
    sleepS: 26000,
    weights: { dailyWeightSummaries: [{ allWeightMetrics: [{ samplePk: 77, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 71000 }] }] },
  });
  const r = await syncGarmin(store, U, d);
  assertEquals(r.status, "ok", JSON.stringify(r));
  assertEquals(r.activities!.inserted, 1);
  const a = store.activities[0];
  assertEquals([a.source, a.external_id, a.origin, a.fidelity], ["garmin", "111", "garmin_api", 30]);
  assertEquals(a.name, "Run 111", "Garmin's activity name, not the file's");
  assert(a.raw_file_path?.startsWith(`${U}/`) && a.raw_file_path.endsWith(".fit"), "raw path under the owner's folder");
  assert(store.files.get(a.raw_file_path!)!.length === FIXTURE.length, "the FIT itself, not the ZIP");
  assertEquals(store.laps.get(a.id)!.length, 2);
  assertEquals(store.streams.get(a.id)!.length, 13);
  assertEquals(store.wellness.size >= 1, true);
  assertEquals(r.weights_inserted, 1);
  assertEquals(store.bodyweight[0].weight_kg, 71);
  assertEquals(store.status.get(U)!.last_error, null);
  assertEquals(store.status.get(U)!.key_expires_at, "2026-12-01T00:00:00Z");
  assertEquals(g.tokensMinted, 1);
});

Deno.test("syncGarmin: a second run reuses the cached token and inserts nothing twice", async () => {
  const store = connected();
  const o = { activities: [summary(111, "2026-01-15 07:00:00")], downloads: { "111": await garminZip("111") } };
  const { g, d } = deps(o);
  await syncGarmin(store, U, d);
  const r2 = await syncGarmin(store, U, d);
  assertEquals(r2.activities!.already_held, 1);
  assertEquals(r2.activities!.inserted, 0);
  assertEquals(store.activities.length, 1);
  assertEquals(g.tokensMinted, 1, "one token for two runs");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 1, "no second download");
});

Deno.test("syncGarmin: no original file (404) keeps the summary at the lowest fidelity and counts it, without failing the run", async () => {
  const store = connected();
  const logs: Record<string, unknown>[] = [];
  const { d } = deps({ activities: [summary(222, "2026-01-15 09:00:00")], downloads: {} });
  const r = await syncGarmin(store, U, { ...d, log: (f) => logs.push(f) });
  assertEquals(r.status, "ok", JSON.stringify(r));
  assertEquals([r.activities!.summary_only, r.activities!.no_file], [1, 1]);
  const a = store.activities[0];
  assertEquals([a.fidelity, a.sport_raw, a.descent_m, a.raw_file_path], [10, "trail_running", 65, null]);
  const st = store.status.get(U)!;
  assertEquals([st.last_error, st.last_success_at], [null, NOW.toISOString()]);
  // Visible to the owner: a count in last_result, the ids in one log line.
  assertEquals((st.last_result as { activities: { no_file: number } }).activities.no_file, 1);
  assertEquals(logs.filter((l) => l.event === "garmin_activity_no_file"), [
    { event: "garmin_activity_no_file", user_id: U, count: 1, activity_ids: ["222"] },
  ]);
});

Deno.test("syncGarmin: a held file-less activity listed again is counted again, never a failure (#162)", async () => {
  const store = connected();
  const o = {
    activities: [summary(222, "2026-01-15 09:00:00"), summary(111, "2026-01-15 07:00:00")],
    downloads: { "111": await garminZip("111") } as Record<string, Uint8Array>,
  };
  const one = deps(o);
  assertEquals((await syncGarmin(store, U, one.d)).status, "ok");
  const logs: Record<string, unknown>[] = [];
  const two = deps(o);
  const r = await syncGarmin(store, U, { ...two.d, log: (f) => logs.push(f) });
  assertEquals([r.status, r.errors, r.retryable], ["ok", undefined, undefined], JSON.stringify(r));
  assertEquals([r.activities!.no_file, r.activities!.summary_only, r.activities!.already_held], [1, 0, 1]);
  assertEquals(store.activities.length, 2, "no second row");
  assertEquals((await store.findActivity(U, "garmin", "222"))!.needs_file, true, "still upgradable in place");
  assertEquals(two.g.calls.filter((c) => c.url.startsWith("/download-service")).length, 1, "only the file-less one is asked for again");
  assertEquals(store.status.get(U)!.last_error, null);
  assertEquals((await store.readProgress(U)).activities_pending_from, null, "nothing left pending for it");
  assertEquals(logs.filter((l) => l.event === "garmin_activity_no_file").map((l) => l.activity_ids), [["222"]]);
});

Deno.test("syncGarmin: a 404 whose summary cannot be held is still an error, since nothing stands in for it", async () => {
  const store = connected();
  // Garmin lists it with no duration, so there is no summary row to hold.
  const { d } = deps({ activities: [summary(555, "2026-01-15 09:00:00", { duration: undefined })], downloads: {} });
  const r = await syncGarmin(store, U, d);
  assertEquals([r.status, r.retryable, r.activities!.no_file, r.activities!.summary_only], ["failed", false, 0, 0]);
  assertEquals(store.activities.length, 0);
  assert(/activity 555: .*HTTP 404/.test(store.status.get(U)!.last_error ?? ""), "visible in status");
});

const text = (s: string) => new TextEncoder().encode(s);
const GPX = text(`<?xml version="1.0"?><gpx version="1.1" creator="x"><trk><trkseg></trkseg></trk></gpx>`);
const TCX = text(`<?xml version="1.0"?><TrainingCenterDatabase><Activities></Activities></TrainingCenterDatabase>`);

Deno.test("fitFromDownload: a ZIP with no .fit is a NonFitOriginal carrying only extensions; no files or a corrupt archive is not", async () => {
  const nonFit = async (entries: Parameters<typeof makeZip>[0]) => {
    const e = await assertRejects(async () => fitFromDownload(await makeZip(entries), "9"), /held no \.fit file/, "no .fit");
    assert(e instanceof NonFitOriginal, `a NonFitOriginal, not ${e.constructor.name}`);
    assert(!(e instanceof ParseError), "never mistaken for a FIT that will not parse");
    return e;
  };
  const one = await nonFit([{ name: "Imported Trail Run.GPX", bytes: GPX, deflate: true }]);
  assertEquals([one.garminId, one.extensions], ["9", ["gpx"]]);
  assert(!one.message.includes("Imported"), "the file's name stays out of the message");
  assertEquals(
    (await nonFit([{ name: "a/b.tcx", bytes: TCX }, { name: "notes.txt", bytes: text("x") }, { name: "c.tcx", bytes: TCX }, { name: "README", bytes: text("x") }]))
      .extensions,
    ["(none)", "tcx", "txt"],
  );
  // A ZIP holding no file at all is not a GPX or TCX original: still a ParseError.
  const empty = await assertRejects(async () => fitFromDownload(await makeZip([{ name: "dir/", bytes: new Uint8Array(0) }]), "9"), /held no files/, "no files");
  assert(empty instanceof ParseError && !(empty instanceof NonFitOriginal), "no files is a ParseError");
  // A corrupt archive is a ZipError, as before.
  const zip = await makeZip([{ name: "9.gpx", bytes: GPX }]);
  const corrupt = await assertRejects(() => fitFromDownload(zip.slice(0, zip.length - 10), "9"), /not a zip/, "corrupt");
  assert(corrupt instanceof ZipError, "a corrupt archive stays a ZipError");
  // A .fit beside a .gpx is the FIT.
  const both = await makeZip([{ name: "9.gpx", bytes: GPX }, { name: "9_ACTIVITY.fit", bytes: FIXTURE, deflate: true }]);
  assertEquals((await fitFromDownload(both, "9")).length, FIXTURE.length);
});

Deno.test("syncGarmin: a GPX or TCX original (no .fit in the download) holds the summary and counts it, without failing the run", async () => {
  for (const [ext, bytes] of [["gpx", GPX], ["tcx", TCX]] as const) {
    const store = connected();
    const logs: Record<string, unknown>[] = [];
    const o = { activities: [summary(666, "2026-01-15 09:00:00")], downloads: { "666": await makeZip([{ name: `Imported_Trail_Run.${ext}`, bytes, deflate: true }]) } };
    const r = await syncGarmin(store, U, { ...deps(o).d, log: (f) => logs.push(f) });
    assertEquals([r.status, r.errors, r.retryable], ["ok", undefined, undefined], `${ext}: ${JSON.stringify(r)}`);
    assertEquals([r.activities!.summary_only, r.activities!.non_fit_file, r.activities!.no_file], [1, 1, 0], ext);
    assertEquals(store.activities.length, 1, ext);
    const a = store.activities[0];
    assertEquals([a.fidelity, a.origin, a.raw_file_path], [10, "garmin_api", null], ext);
    assertEquals((await store.findActivity(U, "garmin", "666"))!.needs_file, true, `${ext}: upgradable in place if a FIT appears`);
    const st = store.status.get(U)!;
    assertEquals([st.last_error, st.last_success_at], [null, NOW.toISOString()], ext);
    assertEquals((st.last_result as { activities: { non_fit_file: number } }).activities.non_fit_file, 1, ext);
    // Visible to the owner: one line a run, the Garmin id and the extension only.
    assertEquals(logs.filter((l) => l.event === "garmin_activity_non_fit_file"), [
      { event: "garmin_activity_non_fit_file", user_id: U, count: 1, activities: [{ activity_id: "666", extensions: [ext] }] },
    ], ext);
    assert(!JSON.stringify(logs).includes("Imported_Trail_Run"), `${ext}: never the file's name`);
    assert(!logs.some((l) => l.event === "garmin_activity_no_file"), `${ext}: not a 404`);
    // Listed again (the next poll's overlap): counted again, never a failure, no second row.
    const again = await syncGarmin(store, U, deps(o).d);
    assertEquals([again.status, again.activities!.non_fit_file, again.activities!.summary_only], ["ok", 1, 0], `${ext} again`);
    assertEquals(store.activities.length, 1, `${ext}: held once`);
    assertEquals(store.status.get(U)!.last_error, null, `${ext} again`);
  }
});

Deno.test("syncGarmin: a .fit that will not parse, or a corrupt archive, still holds the summary and records an error", async () => {
  const fit = await garminZip("x");
  for (
    const [what, bytes] of [
      ["a broken .fit", await makeZip([{ name: "777_ACTIVITY.fit", bytes: FIXTURE.slice(0, 100), deflate: true }])],
      ["a broken .fit beside a .gpx", await makeZip([{ name: "777.gpx", bytes: GPX }, { name: "777_ACTIVITY.fit", bytes: FIXTURE.slice(0, 100) }])],
      ["a corrupt archive", fit.slice(0, fit.length - 10)],
    ] as const
  ) {
    const store = connected();
    const logs: Record<string, unknown>[] = [];
    const { d } = deps({ activities: [summary(777, "2026-01-15 09:00:00")], downloads: { "777": bytes } });
    const r = await syncGarmin(store, U, { ...d, log: (f) => logs.push(f) });
    assertEquals([r.status, r.activities!.summary_only, r.activities!.non_fit_file, r.activities!.no_file], ["failed", 1, 0, 0], what);
    assert(/activity 777: /.test(store.status.get(U)!.last_error ?? ""), `${what}: visible in status`);
    assertEquals(logs.filter((l) => l.event === "garmin_activity_non_fit_file"), [], what);
  }
});

Deno.test("syncGarmin: a retryable download failure stops the activity part and holds nothing newer", async () => {
  const store = connected();
  const { d } = deps({
    activities: [summary(2, "2026-01-15 10:00:00"), summary(1, "2026-01-15 08:00:00")],
    downloads: { "1": 503, "2": await garminZip("2") },
  });
  const r = await syncGarmin(store, U, d);
  assertEquals(r.status, "failed");
  assertEquals(r.retryable, true);
  assertEquals(store.activities.length, 0, "the newer activity waits for the older one");
});

Deno.test("syncGarmin: downloads are capped per run, oldest first", async () => {
  const store = connected();
  const n = MAX_DOWNLOADS_PER_RUN + 3;
  const acts = Array.from({ length: n }, (_, i) => summary(1000 + i, `2026-01-${String(1 + (i % 15)).padStart(2, "0")} ${String(i % 24).padStart(2, "0")}:00:00`));
  const zip = await garminZip("x");
  const downloads: Record<string, Uint8Array> = {};
  for (let i = 0; i < n; i++) downloads[String(1000 + i)] = zip;
  const { d } = deps({ activities: acts, downloads });
  const r = await syncGarmin(store, U, d);
  // One FIT fixture for all of them: the first is canonical, the rest are its
  // duplicates by fit_file_id. What matters here is the count and the cap.
  assertEquals(r.activities!.inserted + r.activities!.duplicates, MAX_DOWNLOADS_PER_RUN);
  assertEquals(r.activities!.deferred, 3);
});

Deno.test("syncGarmin: wellness failing does not stop activities or weight", async () => {
  const store = connected();
  const { d } = deps({
    activities: [summary(111, "2026-01-15 07:00:00")],
    downloads: { "111": await garminZip("111") },
    failPaths: { "/hrv-service": 500 },
    weights: { dateWeightList: [{ samplePk: 5, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 70500 }] },
  });
  const r = await syncGarmin(store, U, d);
  assertEquals(r.status, "failed");
  assertEquals(r.retryable, true);
  assertEquals(r.activities!.inserted, 1);
  assertEquals(r.weights_inserted, 1);
  assert(/HRV/.test(store.status.get(U)!.last_error ?? ""), "the failing part is named");
});

Deno.test("syncGarmin: no key in Vault is a visible, non-retryable failure", async () => {
  const store = connected();
  store.vault.clear();
  const { g, d } = deps({});
  const r = await syncGarmin(store, U, d);
  assertEquals([r.status, r.retryable], ["failed", false]);
  assert(/Vault/.test(store.status.get(U)!.last_error ?? ""), "says where the key should be");
  assertEquals(g.calls.length, 0, "nothing sent to Garmin");
});

Deno.test("syncGarmin: not connected and disabled are states, not failures", async () => {
  const { d } = deps({});
  assertEquals((await syncGarmin(new FakeStore(), U, d)).status, "not_connected");
  const s = connected();
  s.connections.get(U)!.enabled = false;
  assertEquals((await syncGarmin(s, U, d)).status, "disabled");
  assertEquals(s.statusWrites.length, 0);
});

Deno.test("the key never reaches a stored status, a data call or a log", async () => {
  const store = connected();
  const logs: string[] = [];
  const { g, d } = deps({ tokenStatus: 401 });
  const res = await handle(new Request("http://x/endurance-sync/sweep", { method: "POST", headers: { "x-sweep-secret": "s3cret" } }), {
    store, garmin: d, resolveUser: () => Promise.resolve(null), sweepSecret: "s3cret", budget: untouchableBudget(),
    log: (f) => logs.push(JSON.stringify(f)),
  });
  const body = await res.text();
  for (const text of [body, ...logs, JSON.stringify(store.statusWrites)]) {
    assert(!text.includes(FAKE_KEY), "key absent");
  }
  assert(g.calls.slice(1).every((c) => !c.auth?.includes(FAKE_KEY)), "key only on the token call");
});

// ----------------------------------------------------------------- upload

Deno.test("upload: an athlete FIT outranks the Garmin API copy of the same recording", async () => {
  const store = connected();
  const { d } = deps({ activities: [summary(111, "2026-01-15 07:00:00")], downloads: { "111": await garminZip("111") } });
  await syncGarmin(store, U, d);
  const [r] = await ingestUpload(store, U, "watch.fit", FIXTURE);
  assertEquals(r.status, "inserted");
  const up = store.activities.find((a) => a.source === "fit_upload")!;
  assertEquals([up.origin, up.fidelity, up.duplicate_of], ["athlete_file", 40, null]);
  assertEquals(store.activities.find((a) => a.source === "garmin")!.duplicate_of, up.id);
  assertEquals(store.laps.get(up.id)!.length, 2, "the canonical row carries laps");
});

Deno.test("upload: the same file twice is already held; external id is the content hash", async () => {
  const store = new FakeStore();
  const [a] = await ingestUpload(store, U, "a.fit", FIXTURE);
  const [b] = await ingestUpload(store, U, "renamed.fit", FIXTURE);
  assertEquals([a.status, b.status], ["inserted", "already_held"]);
  assert(/^[0-9a-f]{64}$/.test(store.activities[0].external_id), "sha256 external id");
});

Deno.test("upload: a ZIP of several files is an archive; junk inside is skipped, bad files rejected", async () => {
  const store = new FakeStore();
  const tcx = new TextEncoder().encode(`<TrainingCenterDatabase><Activities><Activity Sport="Running"><Lap StartTime="2026-02-02T06:00:00Z"><Track><Trackpoint><Time>2026-02-02T06:00:00Z</Time><DistanceMeters>0</DistanceMeters></Trackpoint><Trackpoint><Time>2026-02-02T06:01:00Z</Time><DistanceMeters>200</DistanceMeters></Trackpoint></Track></Lap></Activity></Activities></TrainingCenterDatabase>`);
  const zip = await makeZip([
    { name: "readme.txt", bytes: new TextEncoder().encode("hi") },
    { name: "a.fit", bytes: FIXTURE, deflate: true },
    { name: "b.tcx", bytes: tcx },
    { name: "broken.fit", bytes: FIXTURE.slice(0, 100) },
  ]);
  const r = await ingestUpload(store, U, "export.zip", zip);
  assertEquals(r.map((x) => x.status), ["inserted", "inserted", "rejected"]);
  assertEquals(store.activities.map((a) => [a.source, a.fidelity]), [["archive", 40], ["archive", 20]]);
});

Deno.test("upload: nothing recognisable is rejected with a reason", async () => {
  const r = await ingestUpload(new FakeStore(), U, "notes.txt", new TextEncoder().encode("hello"));
  assertEquals(r[0].status, "rejected");
});

// ----------------------------------------------------------------- handler

function handlerDeps(store: FakeStore, o: MockGarminOptions = {}, user: string | null = U): HandlerDeps {
  const g = mockGarmin(o);
  return {
    store, garmin: { fetchFn: g.fetchFn, now: () => NOW }, resolveUser: () => Promise.resolve(user), sweepSecret: "s3cret",
    budget: testBudget({ now: () => NOW }), log: () => {},
  };
}

Deno.test("handler: sweep needs the secret, and an unset secret is closed", async () => {
  const store = connected();
  const post = (h: Record<string, string>) => new Request("http://x/endurance-sync/sweep", { method: "POST", headers: h });
  assertEquals((await handle(post({}), handlerDeps(store))).status, 403);
  assertEquals((await handle(post({ "x-sweep-secret": "wrong" }), handlerDeps(store))).status, 403);
  assertEquals((await handle(post({ "x-sweep-secret": "s3cret" }), { ...handlerDeps(store), sweepSecret: null })).status, 503);
  const ok = await handle(post({ "x-sweep-secret": "s3cret" }), handlerDeps(store, { activities: [] }));
  assertEquals(ok.status, 200);
  assertEquals((await ok.json()).users, 1);
  assert(secretsEqual("abc", "abc") && !secretsEqual("abc", "abcd") && !secretsEqual("", "x"), "secretsEqual");
});

Deno.test("handler: user routes need a signed-in user; nothing connected is 200", async () => {
  const anon = await handle(new Request("http://x/endurance-sync/poll", { method: "POST" }), handlerDeps(new FakeStore(), {}, null));
  assertEquals(anon.status, 401);
  const none = await handle(new Request("http://x/endurance-sync/poll", { method: "POST" }), handlerDeps(new FakeStore()));
  assertEquals(none.status, 200);
  assertEquals((await none.json()).result.status, "not_connected");
  assertEquals((await handle(new Request("http://x/endurance-sync/poll"), handlerDeps(new FakeStore()))).status, 405);
});

Deno.test("handler: upload as a raw body and as multipart", async () => {
  const store = new FakeStore();
  const raw = await handle(new Request("http://x/endurance-sync/upload?name=run.fit", { method: "POST", body: FIXTURE }), handlerDeps(store));
  assertEquals(raw.status, 200);
  assertEquals((await raw.json()).results[0].status, "inserted");
  const form = new FormData();
  form.set("file", new File([FIXTURE], "run.fit"));
  const multi = await handle(new Request("http://x/endurance-sync/upload", { method: "POST", body: form }), handlerDeps(store));
  assertEquals((await multi.json()).results[0].status, "already_held");
  const junk = await handle(new Request("http://x/endurance-sync/upload?name=a.txt", { method: "POST", body: "hello" }), handlerDeps(store));
  assertEquals(junk.status, 422);
});

Deno.test("handler: backfill reaches 400 days; an older since is refused, not clamped (BE-079)", async () => {
  const backfill = async (body: string) => {
    const store = connected();
    const g = mockGarmin({ activities: [] });
    const res = await handle(
      new Request("http://x/endurance-sync/backfill", { method: "POST", body }),
      { ...handlerDeps(store), garmin: { fetchFn: g.fetchFn, now: () => NOW } },
    );
    const list = g.calls.find((c) => c.url.startsWith("/activitylist-service"));
    return { res, store, g, start: list ? new URL("http://x" + list.url).searchParams.get("startDate") : null };
  };
  // Older than 400 days: 400 before any Garmin call, with the window it may use.
  const old = await backfill(JSON.stringify({ since: "2000-01-01" }));
  assertEquals(old.res.status, 400);
  const body = await old.res.json();
  assertEquals(body.window, { earliest: "2024-12-12", latest: "2026-01-17" });
  assert(/2024-12-12/.test(body.error), body.error);
  assertEquals(old.g.calls.length, 0, "no Garmin call, no token minted");
  assertEquals(old.store.statusWrites.length, 0, "no run recorded");
  // The earliest day is accepted and clamped to the instant 400 days back,
  // as runGarmin's floor is: one clock (NOW) for the handler and the pull.
  const edge = await backfill(JSON.stringify({ since: "2024-12-12" }));
  assertEquals([edge.res.status, edge.start], [200, "2024-12-12"]);
  // No since is the whole reach, as docs/setup.md documents (curl -d '{}').
  assertEquals((await backfill("{}")).start, "2024-12-12");
  assertEquals((await backfill("")).start, "2024-12-12", "an empty body too");
  // A recent `since` is used as given.
  assertEquals((await backfill(JSON.stringify({ since: "2025-12-01" }))).start, "2025-12-01");
});

// ------------------------------------------------ review fixes (PR #51)

Deno.test("syncGarmin: a download cut off mid-body is retryable and wellness and weight still run", async () => {
  const store = connected();
  const { d, g } = deps({
    activities: [summary(111, "2026-01-15 07:00:00")],
    downloads: { "111": await garminZip("111") },
    weights: { dateWeightList: [{ samplePk: 5, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 70500 }] },
  });
  const broken = (input: string, init?: RequestInit) => {
    if (new URL(input).pathname.startsWith("/download-service")) {
      const body = new ReadableStream({ pull: (c) => c.error(new TypeError("connection reset")) });
      return Promise.resolve(new Response(body, { status: 200 }));
    }
    return g.fetchFn(input, init);
  };
  const r = await syncGarmin(store, U, { ...d, fetchFn: broken });
  assertEquals(r.status, "failed");
  assertEquals(r.retryable, true);
  assertEquals(r.activities!.inserted, 0);
  assertEquals(store.activities.length, 0, "nothing held ahead of the failed download");
  assertEquals(r.weights_inserted, 1, "weight ran");
  assert(/cut off/.test(r.errors!.join(" ")), `sanitized message: ${r.errors}`);
});

Deno.test("ingest: an import interrupted before its streams is repaired by the next import of the same file", async () => {
  const store = new FakeStore();
  store.failNextStreams = true;
  await assertRejects(() => ingestUpload(store, U, "run.fit", FIXTURE), /connection reset/, "first import dies");
  assertEquals(store.activities.length, 1, "the row committed");
  assertEquals(store.streams.size, 0);
  const again = await ingestUpload(store, U, "run.fit", FIXTURE);
  assertEquals(again[0].status, "repaired");
  assertEquals(store.streams.get(store.activities[0].id)!.length, 13);
  assert(store.activities[0].details_written_at, "stamped");
  assertEquals((await ingestUpload(store, U, "run.fit", FIXTURE))[0].status, "already_held", "then complete");
});

Deno.test("syncGarmin: Garmin polling re-downloads a held activity whose details never landed", async () => {
  const store = connected();
  const { d } = deps({ activities: [summary(111, "2026-01-15 07:00:00")], downloads: { "111": await garminZip("111") } });
  store.failNextStreams = true;
  const first = await syncGarmin(store, U, d);
  assertEquals([first.status, first.retryable], ["failed", true], "the store error is recorded, not thrown");
  assert(/activity 111: insert stream: connection reset/.test(first.errors!.join(" ")), `named: ${first.errors}`);
  const r = await syncGarmin(store, U, d);
  assertEquals(r.activities!.repaired, 1);
  assertEquals(store.streams.get(store.activities[0].id)!.length, 13);
});

Deno.test("syncGarmin: wellness and weight keep their own progress; a failed stage retries its range", async () => {
  const store = connected();
  // Day 1: wellness fails, weight succeeds.
  const one = deps({ failPaths: { "/hrv-service": 500 } });
  await syncGarmin(store, U, one.d);
  assertEquals(store.status.get(U)!.wellness_through ?? null, null, "wellness did not advance");
  assertEquals(store.status.get(U)!.weight_through, "2026-01-16");
  // Day 2: the wellness range still starts 30 days back, not from the activity part.
  const two = deps({});
  await syncGarmin(store, U, { ...two.d, now: () => new Date("2026-01-17T12:00:00Z") });
  const hrv = two.g.calls.filter((c) => c.url.startsWith("/hrv-service")).map((c) => c.url);
  assert(hrv[0].endsWith("/2026-01-17/2026-01-17"), `today first: ${hrv[0]}`);
  assert(hrv.some((u) => u.includes("/2025-12-18/")), `the failed first run's start is kept, not shifted a day: ${hrv}`);
  assertEquals(store.status.get(U)!.wellness_through, "2026-01-17");
  assertEquals(store.status.get(U)!.wellness_backfill_next, "2026-01-16", "30 days a run; the last pending day waits");
  const weight = two.g.calls.find((c) => c.url.startsWith("/weight-service"))!.url;
  assert(weight.includes("/2026-01-14/2026-01-17"), `weight from its own progress less overlap: ${weight}`);
});

Deno.test("handler: a chunked upload over the limit is refused before parsing", async () => {
  const store = new FakeStore();
  let sent = 0;
  const body = new ReadableStream<Uint8Array>({
    pull(c) {
      if (sent > 30 * 1024 * 1024) return c.close();
      sent += 1024 * 1024;
      c.enqueue(new Uint8Array(1024 * 1024));
    },
  });
  const res = await handle(new Request("http://x/endurance-sync/upload?name=big.fit", { method: "POST", body }), handlerDeps(store));
  assertEquals(res.status, 413);
  assert(sent < 30 * 1024 * 1024, `stopped reading at ${sent}`);
  assertEquals(store.activities.length, 0);
});

// ------------------------------------------- review fixes, round 2 (PR #51)

Deno.test("parse: a lap value outside its column is null, never a refused insert", () => {
  const base = { startTime: new Date("2026-01-15T07:00:00Z") };
  const bad = fitLap({
    ...base,
    avgTemperature: 120, // a FIT sint8 allows it; numeric(4,1) between -60 and 70 does not
    totalElapsedTime: 1e8, // numeric(9,2)
    totalDistance: 2e9, // numeric(10,1)
    totalAscent: 1e7, // numeric(8,1)
    enhancedAvgSpeed: 5000, // numeric(6,3)
    avgStanceTime: 0.01, // rounds to 0.0, and the column is > 0
    avgStepLength: 1e7, // numeric(7,1)
    avgVerticalRatio: 2000, // numeric(5,2)
  }, 0, true, null);
  assertEquals(
    [bad.avg_temperature_c, bad.elapsed_s, bad.distance_m, bad.ascent_m, bad.avg_speed_mps, bad.avg_gct_ms,
      bad.avg_step_length_mm, bad.avg_vertical_ratio_pct],
    [null, null, null, null, null, null, null, null],
  );
  assertEquals(fitLap({ ...base, avgTemperature: -70 }, 0, true, null).avg_temperature_c, null, "below -60");
  const ok = fitLap({ ...base, avgTemperature: 21.46, totalElapsedTime: 300.004, enhancedAvgSpeed: 3.2 }, 0, true, null);
  assertEquals([ok.avg_temperature_c, ok.elapsed_s, ok.avg_speed_mps], [21.5, 300, 3.2], "in range kept, rounded as stored");
  // stride_s is numeric(6,2): a gap that overflows it is an unknown stride.
  assertEquals(buildStreams([0, 20_000], { heart_rate: [100, 101] }, null)[0].stride_s, null);
});

Deno.test("parse: laps past lap_index 9999 are not kept", () => {
  const lap = (i: number) => {
    const t = new Date(Date.parse("2026-02-02T06:00:00Z") + i * 1000).toISOString();
    return `<Lap StartTime="${t}"><TotalTimeSeconds>1</TotalTimeSeconds><Track><Trackpoint><Time>${t}</Time></Trackpoint></Track></Lap>`;
  };
  const laps = Array.from({ length: MAX_LAPS + 2 }, (_, i) => lap(i)).join("");
  const tcx = new TextEncoder().encode(
    `<TrainingCenterDatabase><Activities><Activity Sport="Running">${laps}</Activity></Activities></TrainingCenterDatabase>`,
  );
  const parsed = parseActivityFile("many.tcx", tcx);
  assertEquals(parsed.laps.length, MAX_LAPS);
  assertEquals(parsed.laps[parsed.laps.length - 1].lap_index, 9999);
});

Deno.test("parse: a FIT inside a larger buffer parses without a byte-array copy", () => {
  const padded = new Uint8Array(FIXTURE.length + 8);
  padded.set(FIXTURE, 4);
  const p = parseFit(padded.subarray(4, 4 + FIXTURE.length));
  assertEquals(p.laps.length, 2);
});

Deno.test("syncGarmin: the database refusing one activity's laps does not stop the next activity, wellness or weight", async () => {
  const store = connected();
  store.failNextLaps = 'new row for relation "activity_laps" violates check constraint';
  const zip = await garminZip("x");
  const { d } = deps({
    activities: [summary(1, "2026-01-15 07:00:00"), summary(2, "2026-01-15 09:00:00")],
    downloads: { "1": zip, "2": zip },
    hrv: { hrvSummaries: [{ calendarDate: "2026-01-16", lastNightAvg: 51 }] },
    weights: { dateWeightList: [{ samplePk: 5, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 70500 }] },
  });
  const r = await syncGarmin(store, U, d);
  assertEquals([r.status, r.retryable], ["failed", true], JSON.stringify(r));
  assert(/activity 1: insert laps: .*check constraint/.test(r.errors!.join(" ")), `named: ${r.errors}`);
  assertEquals(r.activities!.duplicates, 1, "the next activity was still read (same recording, so a duplicate)");
  assert(r.wellness_days! >= 1, "wellness ran");
  assertEquals(r.weights_inserted, 1, "weight ran");
  const one = store.activities.find((a) => a.external_id === "1")!;
  assert(!one.details_written_at, "the refused row is left for a later run to finish");
  assert(/check constraint/.test(store.status.get(U)!.last_error ?? ""), "visible in status");
});

Deno.test("syncGarmin: a 403 on download holds no summary, stops the activity stage and is retried next run", async () => {
  const store = connected();
  const zip = await garminZip("333");
  const o = {
    activities: [summary(333, "2026-01-15 07:00:00"), summary(334, "2026-01-15 09:00:00")],
    downloads: { "333": 403, "334": zip } as Record<string, Uint8Array | number>,
    weights: { dateWeightList: [{ samplePk: 5, timestampGMT: Date.parse("2026-01-16T06:00:00Z"), weight: 70500 }] },
  };
  const one = deps(o);
  const r = await syncGarmin(store, U, one.d);
  assertEquals(r.status, "failed");
  assertEquals(store.activities.length, 0, "no permanent summary row, and nothing newer held ahead of it");
  assertEquals(one.g.calls.filter((c) => c.url.startsWith("/download-service")).length, 1, "stage stopped at the 403");
  assertEquals(r.weights_inserted, 1, "weight still ran");
  assert(/HTTP 403/.test(store.status.get(U)!.last_error ?? ""), "recorded");
  // Next run, access restored: the original FIT lands at full fidelity.
  o.downloads["333"] = zip;
  const two = await syncGarmin(store, U, deps(o).d);
  assertEquals(two.activities!.inserted, 1);
  const a = store.activities.find((x) => x.external_id === "333")!;
  assertEquals([a.fidelity, a.raw_file_path !== null], [30, true]);
});

Deno.test("syncGarmin: a late file that is an upload already held becomes its duplicate, with no laps, streams or route of its own (ST-56)", async () => {
  const store = connected();
  const o = { activities: [summary(445, "2026-01-15 07:00:00")], downloads: {} as Record<string, Uint8Array> };
  await syncGarmin(store, U, deps(o).d);
  const held = store.activities[0];
  o.downloads["445"] = await garminZip("445");
  // The athlete uploaded the watch's own copy of the same recording.
  const [up] = await ingestUpload(store, U, "watch.zip", o.downloads["445"]);
  assertEquals(up.status, "inserted", "nothing linked them while only the summary was held");
  const before = [store.laps.size, store.streams.size, store.routes.size];
  const r = await syncGarmin(store, U, deps(o).d);
  assertEquals([r.activities!.duplicates, r.activities!.upgraded], [1, 0], JSON.stringify(r));
  assertEquals([held.duplicate_of, held.fidelity], [up.activity_id, 30], "one live row, both kept");
  assertEquals([store.laps.size, store.streams.size, store.routes.size], before, "nothing written for the hidden row");
});

Deno.test("syncGarmin: a summary held for a 404 is upgraded in place when the file later arrives", async () => {
  const store = connected();
  const o = { activities: [summary(444, "2026-01-15 07:00:00")], downloads: {} as Record<string, Uint8Array> };
  await syncGarmin(store, U, deps(o).d);
  const held = store.activities[0];
  assertEquals([held.fidelity, held.raw_file_path], [10, null]);
  assertEquals((await store.findActivity(U, "garmin", "444"))!.details_pending, true, "eligible for a later download");
  held.name = "Renamed by the owner";
  o.downloads["444"] = await garminZip("444");
  const r = await syncGarmin(store, U, deps(o).d);
  assertEquals(r.activities!.upgraded, 1, JSON.stringify(r));
  assertEquals(store.activities.length, 1, "the same row, not a second one");
  const a = store.activities[0];
  assertEquals([a.fidelity, a.origin, a.name], [30, "garmin_api", "Renamed by the owner"]);
  assert(a.raw_file_path && store.files.has(a.raw_file_path), "points at the stored file");
  assertEquals(store.laps.get(a.id)!.length, 2);
  assertEquals((await store.findActivity(U, "garmin", "444"))!.details_pending, false, "complete");
});

Deno.test("store: credentials without a vault_secret fail closed, with no default name", async () => {
  assertEquals(vaultSecretName({ vault_secret: "garmin_key_user_b" }), "garmin_key_user_b");
  assertEquals(vaultSecretName({}), null);
  assertEquals(vaultSecretName({ vault_secret: "  " }), null);
  assertEquals(vaultSecretName(null), null);
  const chain = {
    select: () => chain,
    eq: () => chain,
    maybeSingle: () => Promise.resolve({ data: { secret_enc: "enc", enabled: true, key_expires_at: null }, error: null }),
  };
  const db = { from: () => chain, rpc: () => Promise.resolve({ data: { something_else: 1 }, error: null }) };
  const conn = await supabaseStore(db as unknown as Parameters<typeof supabaseStore>[0]).garminConnection(U);
  assertEquals(conn!.vaultSecret, null);
});

Deno.test("syncGarmin: a connection naming no Vault secret is not connected, says so, and reads no key", async () => {
  const store = connected();
  store.connections.get(U)!.vaultSecret = null;
  let vaultReads = 0;
  const read = store.readVaultSecret.bind(store);
  store.readVaultSecret = (n: string) => {
    vaultReads++;
    return read(n);
  };
  const { g, d } = deps({});
  const r = await syncGarmin(store, U, d);
  assertEquals([r.status, r.retryable], ["not_connected", false]);
  assertEquals([vaultReads, g.calls.length], [0, 0], "the owner's default key is never read or sent");
  assert(/no Vault secret/.test(store.status.get(U)!.last_error ?? ""), "reported in integration_status");
});

Deno.test("weight: a reading with only Garmin's local `date` is skipped and counted, never read as UTC", async () => {
  const local = { samplePk: 8, date: Date.parse("2026-01-16T07:00:00Z"), weight: 70000 };
  const p = parseWeights({ dateWeightList: [local, { samplePk: 9, timestampGMT: Date.parse("2026-01-16T14:00:00Z"), weight: 70100 }] });
  assertEquals(p.samples.map((s) => [s.external_id, s.measured_at]), [["9", "2026-01-16T14:00:00.000Z"]]);
  assertEquals(p.skippedNoUtcTime, 1);
  const store = connected();
  const r = await syncGarmin(store, U, deps({ weights: { dateWeightList: [local] } }).d);
  assertEquals([r.status, r.weights_inserted, r.weights_skipped?.count], ["ok", 0, 1]);
  assertEquals(store.bodyweight.length, 0);
  const last = store.status.get(U)!.last_result as { weights_skipped?: { reason: string } };
  assert(/timestampGMT/.test(last.weights_skipped?.reason ?? ""), "the reason is in integration_status");
});

Deno.test("upload: one ZIP entry over 16 MB is refused while inflating", async () => {
  const big = new Uint8Array(UPLOAD_MAX_ENTRY_BYTES + 1);
  big.set(FIXTURE.subarray(0, 12));
  const zip = await makeZip([{ name: "huge.fit", bytes: big, deflate: true }]);
  await assertRejects(() => ingestUpload(new FakeStore(), U, "export.zip", zip), /16777216/, "per-entry cap");
});

// ------------------------------------------------ review round 2 (PR #51)

Deno.test("syncGarmin: wellness is saved chunk by chunk, so a failure mid-range keeps what landed", async () => {
  const store = connected();
  const { g, d } = deps({ restingHr: 50 });
  let hrvCalls = 0;
  const failSecond = (input: string, init?: RequestInit) => {
    if (new URL(input).pathname.startsWith("/hrv-service") && ++hrvCalls === 3) {
      return Promise.resolve(new Response("fail", { status: 503 }));
    }
    return g.fetchFn(input, init);
  };
  const r = await syncGarmin(store, U, { ...d, fetchFn: failSecond });
  assertEquals(r.status, "failed");
  // Today, then the first 7 days of the first-run range, landed and were saved.
  assertEquals(store.status.get(U)!.wellness_through, "2026-01-16");
  assertEquals(store.status.get(U)!.wellness_backfill_next, "2025-12-25", "resumes after the saved chunk");
  assertEquals(store.wellness.size, 8);
  const next = deps({ restingHr: 50 });
  await syncGarmin(store, U, next.d);
  const hrv = next.g.calls.filter((c) => c.url.startsWith("/hrv-service")).map((c) => c.url);
  assert(hrv.some((u) => u.includes("/2025-12-25/")), `resumed: ${hrv}`);
  assertEquals(store.status.get(U)!.wellness_backfill_next, null, "first-run range complete");
  assertEquals(store.wellness.size, 30);
});

Deno.test("syncGarmin: a backfill's older wellness range continues run by run on its own checkpoint", async () => {
  const store = connected();
  store.status.set(U, { wellness_through: "2026-01-15" });
  const { g, d } = deps({ restingHr: 50 });
  await syncGarmin(store, U, d, { since: new Date("2025-11-01T00:00:00Z") });
  // Forward 2026-01-13..16 (4 days), then 26 backfill days from 2025-11-01.
  assertEquals(store.status.get(U)!.wellness_through, "2026-01-16");
  assertEquals(store.status.get(U)!.wellness_backfill_next, "2025-11-27");
  assertEquals(g.calls.filter((c) => c.url.startsWith("/wellness-service")).length, 30, "30 days a run");
  // Plain hourly runs keep going until the gap is closed, then clear the checkpoint.
  for (let i = 0; i < 3; i++) await syncGarmin(store, U, deps({ restingHr: 50 }).d);
  assertEquals(store.status.get(U)!.wellness_backfill_next, null);
  assert(store.wellness.has(`${U}|2025-11-01`) && store.wellness.has(`${U}|2026-01-12`), "whole range");
});

Deno.test("ingest: a repair rebuilds details from the row's stored file, not a newer version", async () => {
  const store = new FakeStore();
  store.failNextStreams = true;
  const parsed = parseActivityFile("run.fit", FIXTURE);
  const opts = { source: "garmin" as const, origin: "garmin_api" as const, fidelity: 30, externalId: "111" };
  await assertRejects(() => ingestParsed(store, U, "run.fit", FIXTURE, parsed, opts), /connection reset/, "first import dies");
  // Garmin now serves an edited export under the same id: different bytes, no streams.
  const edited = new Uint8Array([...FIXTURE, 0]);
  const r = await ingestParsed(store, U, "run.fit", edited, { ...parsed, streams: [], laps: [] }, opts);
  assertEquals(r.status, "repaired");
  assertEquals(store.streams.get(store.activities[0].id)!.length, 13, "from the stored original");
  assertEquals(store.laps.get(store.activities[0].id)!.length, parsed.laps.length);
});

// ------------------------------------------------ review round 3 (PR #51)

Deno.test("syncGarmin: a capped backfill resumes its older range even when a newer activity is held", async () => {
  const store = connected();
  // A newer activity is already held (the normal cursor starts near it).
  const newest = deps({ activities: [summary(999, "2026-01-15 07:00:00")], downloads: { "999": await garminZip("999") } });
  await syncGarmin(store, U, newest.d);
  // A backfill finds 30 older activities: 25 download, 5 are deferred.
  const older = Array.from({ length: 30 }, (_, i) => summary(100 + i, `2025-11-${String(i + 1).padStart(2, "0")} 07:00:00`));
  const downloads: Record<string, Uint8Array> = {};
  for (const a of older) downloads[String(a.activityId)] = await garminZip(String(a.activityId));
  const all = [...older, summary(999, "2026-01-15 07:00:00")];
  const b = deps({ activities: all, downloads });
  const r1 = await syncGarmin(store, U, b.d, { since: new Date("2025-11-01T00:00:00Z") });
  assertEquals(r1.activities!.deferred, 5);
  assertEquals(store.status.get(U)!.activities_pending_from, "2025-11-26T07:00:00.000Z", "oldest deferred start saved");
  // The next plain poll lists from the pending start, not from the newest row.
  const next = deps({ activities: all, downloads });
  const r2 = await syncGarmin(store, U, next.d);
  const list = next.g.calls.find((c) => c.url.startsWith("/activitylist-service"))!;
  assertEquals(new URL("http://x" + list.url).searchParams.get("startDate"), "2025-11-26");
  assertEquals(r2.activities!.deferred, 0);
  assertEquals(store.status.get(U)!.activities_pending_from, null, "cleared once complete");
  assertEquals(store.activities.filter((a) => a.source === "garmin").length, 31);
});

Deno.test("syncGarmin: a row whose details never landed is repaired from its stored file, outside the poll window", async () => {
  const store = connected();
  // An older backfill dies after the row commits, before its streams.
  const old = deps({ activities: [summary(111, "2025-10-01 07:00:00")], downloads: { "111": await garminZip("111") } });
  store.failNextStreams = true;
  await syncGarmin(store, U, old.d, { since: new Date("2025-09-30T00:00:00Z") }).catch(() => null);
  assertEquals(store.streams.size, 0);
  // A plain poll whose window does not reach October.
  const { g, d } = deps({ activities: [] });
  const r = await syncGarmin(store, U, d);
  assertEquals(r.activities!.repaired, 1);
  assertEquals(store.streams.get(store.activities[0].id)!.length, 13);
  assertEquals(g.calls.filter((c) => c.url.startsWith("/download-service")).length, 0, "no re-download");
});

Deno.test("syncGarmin: a failed weight backfill keeps its start for the next run", async () => {
  const store = connected();
  store.status.set(U, { weight_through: "2026-01-15" });
  const one = deps({ failPaths: { "/weight-service": 503 } });
  await syncGarmin(store, U, one.d, { since: new Date("2025-06-01T00:00:00Z") });
  assertEquals(store.status.get(U)!.weight_pending_from, "2025-06-01");
  const two = deps({});
  await syncGarmin(store, U, two.d);
  const w = two.g.calls.find((c) => c.url.startsWith("/weight-service"))!.url;
  assert(w.includes("/2025-06-01/"), `retried from the backfill start: ${w}`);
  assertEquals(store.status.get(U)!.weight_pending_from, null);
});

// ------------------------------------------------ review round 4 (PR #51)

Deno.test("syncGarmin: repeating a wellness backfill while it is in flight keeps its checkpoint", async () => {
  const store = connected();
  store.status.set(U, { wellness_through: "2026-01-15" });
  const since = new Date("2025-11-01T00:00:00Z");
  await syncGarmin(store, U, deps({ restingHr: 50 }).d, { since });
  assertEquals(store.status.get(U)!.wellness_backfill_next, "2025-11-27");
  assertEquals(store.status.get(U)!.wellness_backfill_from, "2025-11-01");
  // The same request again: it resumes at 2025-11-27, it does not refetch November.
  const again = deps({ restingHr: 50 });
  await syncGarmin(store, U, again.d, { since });
  const days = again.g.calls.filter((c) => c.url.startsWith("/wellness-service")).map((c) => c.url.match(/\d{4}-\d{2}-\d{2}/)![0]);
  assert(!days.some((d) => d < "2025-11-27"), `no refetch: ${days.slice(0, 5)}`);
  assert(days.includes("2025-11-27"), "resumed where it stopped");
  // A later start inside the range changes nothing; an earlier one widens it.
  await syncGarmin(store, U, deps({ restingHr: 50 }).d, { since: new Date("2025-11-10T00:00:00Z") });
  const mid = store.status.get(U)!.wellness_backfill_next;
  assert(mid == null || mid > "2025-11-27", `kept advancing (${mid})`);
  await syncGarmin(store, U, deps({ restingHr: 50 }).d, { since: new Date("2025-10-20T00:00:00Z") });
  assertEquals(store.status.get(U)!.wellness_backfill_from, "2025-10-20", "an earlier start widens the range");
});

Deno.test("syncGarmin: a slow Garmin stops the wellness stage within one request of its budget, and saves what it did", async () => {
  const store = connected();
  store.status.set(U, { wellness_through: "2026-01-02", weight_through: "2026-01-16" });
  const { g, d } = deps({ restingHr: 50 });
  // Every wellness request "takes" 6 s on the injected clock.
  let t = 0;
  const slowPaths = ["/wellness-service", "/hrv-service", "/sleep-service"];
  const slow = (input: string, init?: RequestInit) => {
    if (slowPaths.some((p) => new URL(input).pathname.startsWith(p))) t += 6_000;
    return g.fetchFn(input, init);
  };
  const r = await syncGarmin(store, U, { ...d, fetchFn: slow, elapsedMs: () => t });
  // Budget 60 s, forward start 2025-12-31 (two days' overlap). HRV ends at
  // 6 s, days 1-4 at 54 s; day 5's first call ends at 60 s, the budget, so
  // day 5 is not counted and nothing more is asked. A check only between
  // chunks would have run all 7 days (90 s).
  assertEquals(t, 60_000, "stopped within one request of the budget");
  assertEquals(store.status.get(U)!.wellness_through, "2026-01-03", "the four finished days are saved");
  assertEquals(r.status, "ok", "a budget stop is not a failure");
  assertEquals(r.wellness_days, 4);
  // The weight stage still ran after it.
  assert(g.calls.some((c) => c.url.startsWith("/weight-service")), "later stages still run");
});

Deno.test("store: an unreadable token cache logs a code, never the error's text", async () => {
  const SENTINEL = "SECRET-SENTINEL-c1pher";
  assertEquals(safeErrorCode({ code: "22023", message: SENTINEL }), "22023");
  assertEquals(safeErrorCode({ code: "PGRST116" }), "PGRST116");
  assertEquals(safeErrorCode({ code: SENTINEL }), "unknown");
  assertEquals(safeErrorCode(new Error(SENTINEL)), "unknown");
  const chain = {
    select: () => chain,
    eq: () => chain,
    maybeSingle: () => Promise.resolve({ data: { token_enc: SENTINEL, expires_at: "2026-01-17T00:00:00Z", key_fingerprint: "fp" }, error: null }),
  };
  const db = { from: () => chain, rpc: () => Promise.resolve({ data: null, error: { code: "39000", message: `decrypt failed for ${SENTINEL}` } }) };
  const logged: string[] = [];
  const warn = console.warn;
  console.warn = (...a: unknown[]) => logged.push(a.map(String).join(" "));
  try {
    const tok = await supabaseStore(db as unknown as Parameters<typeof supabaseStore>[0]).readToken(U);
    assertEquals(tok, null, "a miss: the caller mints");
  } finally {
    console.warn = warn;
  }
  assertEquals(logged.length, 1);
  assert(!logged[0].includes(SENTINEL), "no ciphertext or message in the log");
  assert(logged[0].includes('"code":"39000"'), "the code is logged");
});
