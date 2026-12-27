// The iPhone as the pulling device (decisions.md 2026-12-28): /phone, and what
// /mac does differently for it. The pull itself is Swift; its transcript
// against these routes is phone_vectors.ts.
import { sha256Hex } from "./garmin.ts";
import { handle, type HandlerDeps } from "./handler.ts";
import { INGEST_TOKEN_HEADER } from "./mac.ts";
import { assert, assertEquals, FakeStore, FIXTURE, makeZip, testBudget } from "./test_helpers.ts";

const U = "owner";
const BASE = "https://example.test/functions/v1/endurance-sync";
const MAC = `stgd_${"a".repeat(64)}`;
const PHONE = `stgd_${"b".repeat(64)}`;

async function setup(o: { connected?: boolean; signedIn?: string | null } = {}) {
  const store = new FakeStore();
  if (o.connected !== false) store.connections.set(U, { vaultSecret: null, enabled: true, keyExpiresAt: null, pullMode: "mac" });
  store.devices.set(await sha256Hex(MAC), { deviceId: "mac-1", userId: U });
  const logs: Record<string, unknown>[] = [];
  const deps: HandlerDeps = {
    store,
    garmin: { fetchFn: () => Promise.reject(new Error("the server must not call Garmin")), now: () => new Date() },
    resolveUser: () => Promise.resolve(o.signedIn === undefined ? U : o.signedIn),
    sweepSecret: "sweep",
    budget: testBudget(),
    log: (f) => logs.push(f),
  };
  const post = (path: string, body: BodyInit, token?: string) =>
    handle(new Request(`${BASE}${path}`, { method: "POST", body, headers: token ? { [INGEST_TOKEN_HEADER]: token } : {} }), deps);
  const op = (token: string, name: string, extra: Record<string, unknown> = {}) =>
    post("/mac", JSON.stringify({ op: name, ...extra }), token);
  const register = async (body?: unknown) =>
    await post("/phone", JSON.stringify(body ?? { label: "iPhone", token_sha256: await sha256Hex(PHONE) }));
  return { store, deps, logs, post, op, register };
}

Deno.test("phone: registering takes a session, takes the pull over from the Mac, and stamps its own kind", async () => {
  const s = await setup();
  assertEquals((await s.op(MAC, "progress")).status, 200);
  assertEquals((await s.op(PHONE, "progress")).status, 401, "nothing before it registers");
  assertEquals((await s.register()).status, 200);
  assertEquals((await s.op(MAC, "connection")).status, 401, "the Mac is stopped before it could call Garmin");
  assertEquals((await s.op(PHONE, "status", { patch: { last_error: null } })).status, 200);
  assertEquals(s.store.status.get(U)!.pulled_by, "phone");
  assertEquals((await s.op(PHONE, "status", { patch: { pulled_by: "server" } })).status, 400, "and cannot say otherwise");
  const poll = await (await s.post("/poll", "")).json();
  assertEquals(poll.result.status, "phone_pull", "the server leaves the connection to it");
  assertEquals((await s.post("/sweep", "")).status, 403);
  assertEquals(await s.store.garminUsers(), []);
  assert(!JSON.stringify(s.logs).includes(PHONE), "token never logged");
  assert(!JSON.stringify(s.logs).includes(await sha256Hex(PHONE)), "nor its hash");
});

Deno.test("phone: only for the signed-in user, only a hash and a plain label, and only with a connection", async () => {
  const out = await setup({ signedIn: null });
  assertEquals((await out.register()).status, 401);
  const s = await setup();
  const hash = await sha256Hex(PHONE);
  for (
    const bad of [
      {}, { label: "iPhone" }, { label: "iPhone", token_sha256: PHONE }, { label: "a\nb", token_sha256: hash },
      { label: "iPhone", token_sha256: hash, user_id: "someone-else" }, { label: "iPhone", token_sha256: hash, kind: "mac" },
    ]
  ) assertEquals((await s.register(bad)).status, 400, JSON.stringify(bad));
  assertEquals((await s.op(MAC, "progress")).status, 200, "a refused registration changes nothing");
  const none = await setup({ connected: false });
  assertEquals((await none.register()).status, 409, "it connects nobody new");
  const budget = testBudget({ limits: { requests: 1 } });
  s.deps.budget = budget;
  assertEquals([(await s.register()).status, (await s.register()).status], [200, 429], "charged like the athlete's other requests");
});

Deno.test("phone: a device writes only while pull_mode names its kind", async () => {
  const s = await setup();
  await s.register();
  s.store.connections.get(U)!.pullMode = "mac";
  assertEquals((await s.op(PHONE, "progress")).status, 409);
  assertEquals((await s.op(PHONE, "connection")).status, 200, "it may still ask");
});

Deno.test("phone: a device ends its own token, also when paused, and nothing else", async () => {
  const s = await setup();
  await s.register();
  s.store.devices.set("other", { deviceId: "other", userId: "someone-else", kind: "phone" });
  s.store.connections.get(U)!.enabled = false;
  assertEquals((await s.op(PHONE, "revoke")).status, 200);
  assertEquals((await s.op(PHONE, "revoke")).status, 401, "already over");
  assertEquals(s.store.devices.get("other")!.revoked, undefined);
  assertEquals(s.store.connections.get(U)!.pullMode, "phone", "health then says the phone needs setting up");
});

Deno.test("phone: Garmin's download is opened here, stored as the FIT inside it, and a GPX original says what it is", async () => {
  const s = await setup();
  await s.register();
  const zip = await makeZip([{ name: "101_ACTIVITY.fit", bytes: FIXTURE, deflate: true }]);
  const sent = await s.post("/mac/file?id=101&name=Run", new Uint8Array(zip), PHONE);
  assertEquals([sent.status, (await sent.json()).result.status], [200, "inserted"]);
  const a = s.store.activities[0];
  assertEquals([a.origin, a.fidelity, a.raw_sha256], ["garmin_api", 30, await sha256Hex(FIXTURE)], "the same row and file as the Mac's");
  assertEquals([...s.store.files.values()][0].length, FIXTURE.length);
  const again = await s.post("/mac/file?id=101", new Uint8Array(FIXTURE), PHONE);
  assertEquals((await again.json()).result.status, "already_held", "the plain FIT is the same activity");

  const gpx = await makeZip([{ name: "Lunch.gpx", bytes: new TextEncoder().encode("<gpx/>"), deflate: true }]);
  const other = await s.post("/mac/file?id=102", new Uint8Array(gpx), PHONE);
  const body = await other.json();
  assertEquals([other.status, body.parse_error, body.non_fit], [422, true, ["gpx"]]);
  assertEquals((await s.post("/mac/file?id=103", new Uint8Array(zip.slice(0, 200)), PHONE)).status, 422, "a cut-off ZIP");
});
