// node --test scripts/acceptance/receipts.test.mjs
//
// A receipt check that cannot fail proves nothing, so besides "the real chain
// passes", each PGlite check is run against a chain with its fact broken on
// purpose and must FAIL. The HTTP checks run against a local fake PostgREST.
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { bootChain } from "../lib/pglite-chain.mjs";
import { CHECKS, localTestUser, refuseHttpConfig, runChecks, summarize } from "./receipts.mjs";
import { RECEIPT } from "./manifest.mjs";

const fakeJwt = (role) => `x.${Buffer.from(JSON.stringify({ role })).toString("base64url")}.y`;

async function runOn(sql, only) {
  const { db } = await bootChain({ platformTableGrants: true });
  if (sql) await db.exec(sql);
  const [result] = await runChecks({ target: "pglite", db, only: [only] });
  await db.close();
  return result;
}

test("every receipt named in the manifest exists", () => {
  for (const [id, checks] of Object.entries(RECEIPT))
    for (const c of checks) assert.ok(CHECKS[c], `${id} names unknown check ${c}`);
});

test("the real migration chain passes every PGlite check", async () => {
  const { db } = await bootChain({ platformTableGrants: true });
  const results = await runChecks({ target: "pglite", db });
  await db.close();
  const failed = results.filter((r) => r.status === "FAIL");
  assert.deepEqual(failed, []);
  assert.ok(results.filter((r) => r.status === "PASS").length >= 15);
});

const regressions = {
  "definer-functions-closed": "grant execute on function public.integration_encryption_key() to authenticated",
  "integration-credentials-private": "create policy leak on integration_credentials for select to authenticated using (true)",
  "finite-goal-activity": "alter table goals drop constraint goals_target_e1rm_finite",
  "feedback-contract": "alter table feedback drop constraint feedback_detail_length_check",
  "user-timezone-validated": "drop trigger user_config_validate_timezone on user_config",
  "exercise-actor-stamp": "drop trigger exercises_stamp_edit on exercises",
  "exercise-actor-stamp (service-role half)": "drop trigger exercises_mark_actor_explicit on exercises",
  "observation-resolution-guard": "grant execute on function public.resolve_coach_observation(uuid, uuid, text, text, uuid) to authenticated",
  "owner-scoped-parent-fks": "alter table sets drop constraint sets_prescription_user_fkey",
  "set-notes-lww": "drop trigger set_notes_lww on set_notes",
  "coach-spend-clock": "alter view v_coach_spend_clock set (security_invoker = false)",
  "plan-creation-atomic": "grant update on plan_creation_receipts to authenticated",
  "push-delivery-private": "grant select on rest_alert_deliveries to authenticated",
  "extraction-functions-service-only": "grant execute on function public.release_coach_extraction to anon",
  "custom-exercise-atomic": "create policy exercise_owners_insert on exercise_owners for insert to authenticated with check (user_id = auth.uid())",
  "history-guards": "create policy sets_rewrite on sets for update to authenticated using (true)",
};

for (const [check, sql] of Object.entries(regressions)) {
  test(`${check} fails when its fact is broken`, async () => {
    const result = await runOn(sql, check.split(" ")[0]);
    assert.equal(result.status, "FAIL", `${check} did not notice: ${sql}`);
  });
}

test("summarize: an ID passes only when all of its checks pass", () => {
  const map = { A: ["x", "y"], B: ["x"], C: ["z"], D: ["y"] };
  const ids = summarize([
    { check: "x", status: "PASS" }, { check: "y", status: "SKIP" }, { check: "z", status: "FAIL" },
  ], map);
  assert.equal(ids.A.status, "PARTIAL");
  assert.equal(ids.B.status, "PASS");
  assert.equal(ids.C.status, "FAIL");
  assert.equal(ids.D.status, "SKIP");
});

test("HTTP config refuses privileged keys and unflagged remote targets", () => {
  const ok = { url: "http://127.0.0.1:54321", anonKey: fakeJwt("anon"), accessToken: fakeJwt("authenticated") };
  assert.deepEqual(refuseHttpConfig(ok).problems, []);
  assert.equal(refuseHttpConfig(ok).local, true);
  assert.match(refuseHttpConfig({ ...ok, anonKey: fakeJwt("service_role") }).problems.join(), /privileged/);
  assert.match(refuseHttpConfig({ ...ok, anonKey: "sb_secret_abc" }).problems.join(), /privileged/);
  assert.match(refuseHttpConfig({ ...ok, accessToken: fakeJwt("service_role") }).problems.join(), /service-role/);
  assert.match(refuseHttpConfig({ ...ok, url: "https://abc.supabase.co" }).problems.join(), /--remote/);
  assert.deepEqual(refuseHttpConfig({ ...ok, url: "https://abc.supabase.co", remote: true }).problems, []);
  assert.match(refuseHttpConfig({ ...ok, url: "http://abc.supabase.co", remote: true }).problems.join(), /https/);
});

// --local-signup (#93): sign-up is off on every stack, so the throwaway user is
// made with the LOCAL admin API. These pin where the admin key may go.

/** A fake auth API: records each call, answers from `routes` ("METHOD path" -> [status, body]). */
function fakeAuth(routes) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const key = `${init.method ?? "GET"} ${new URL(url).pathname}`;
    calls.push({ key, headers: init.headers ?? {}, body: init.body ? JSON.parse(init.body) : undefined });
    const [status, body] = routes[key] ?? [404, {}];
    return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
  };
  return { calls, fetchImpl };
}

const LOCAL = "http://127.0.0.1:54321";
const AUTH_OK = {
  "POST /auth/v1/admin/users": [200, { id: "u-1" }],
  "POST /auth/v1/token": [200, { access_token: fakeJwt("authenticated") }],
  "DELETE /auth/v1/admin/users/u-1": [200, {}],
};

test("--local-signup: admin API makes the user, the anon key signs it in, remove() deletes it", async () => {
  const service = fakeJwt("service_role");
  const { calls, fetchImpl } = fakeAuth(AUTH_OK);
  const user = await localTestUser({ url: LOCAL, anonKey: fakeJwt("anon"), status: { API_URL: LOCAL, SERVICE_ROLE_KEY: service }, fetchImpl });
  assert.equal(user.accessToken, fakeJwt("authenticated"));
  assert.deepEqual(calls.map((c) => c.key), ["POST /auth/v1/admin/users", "POST /auth/v1/token"]);
  assert.equal(calls[0].headers.apikey, service);
  assert.equal(calls[0].headers.Authorization, `Bearer ${service}`);
  assert.equal(calls[0].body.email_confirm, true);
  // The sign-in carries the anon key and nothing privileged.
  assert.equal(calls[1].headers.apikey, fakeJwt("anon"));
  assert.ok(!JSON.stringify(calls[1].headers).includes(service));
  await user.remove();
  assert.equal(calls.at(-1).key, "DELETE /auth/v1/admin/users/u-1");
  assert.equal(calls.at(-1).headers.apikey, service);
});

test("--local-signup: an sb_secret_ key goes in apikey only", async () => {
  const { calls, fetchImpl } = fakeAuth(AUTH_OK);
  await localTestUser({
    url: "http://localhost:54321/", anonKey: "sb_publishable_local",
    status: { API_URL: LOCAL, SECRET_KEY: "sb_secret_local", SERVICE_ROLE_KEY: fakeJwt("service_role") }, fetchImpl,
  });
  assert.equal(calls[0].headers.apikey, "sb_secret_local");
  assert.equal(calls[0].headers.Authorization, undefined);
});

test("--local-signup refuses anything but this repo's loopback stack, before any call", async () => {
  const service = fakeJwt("service_role");
  const cases = [
    [{ url: "http://127.0.0.1:54399", status: { API_URL: LOCAL, SERVICE_ROLE_KEY: service } }, /not the local stack/],
    [{ url: "https://abc.supabase.co", status: { API_URL: LOCAL, SERVICE_ROLE_KEY: service } }, /not the local stack/],
    [{ url: LOCAL, status: { API_URL: "https://abc.supabase.co", SERVICE_ROLE_KEY: service } }, /not the local stack/],
    [{ url: LOCAL, status: { API_URL: LOCAL } }, /no service key/],
  ];
  for (const [input, error] of cases) {
    const { calls, fetchImpl } = fakeAuth(AUTH_OK);
    await assert.rejects(localTestUser({ ...input, anonKey: fakeJwt("anon"), fetchImpl }), error);
    assert.deepEqual(calls, [], JSON.stringify(input));
  }
});

test("--local-signup deletes the user again when its sign-in fails", async () => {
  const { calls, fetchImpl } = fakeAuth({ ...AUTH_OK, "POST /auth/v1/token": [400, { error: "invalid_grant" }] });
  await assert.rejects(
    localTestUser({ url: LOCAL, anonKey: fakeJwt("anon"), status: { API_URL: LOCAL, SERVICE_ROLE_KEY: fakeJwt("service_role") }, fetchImpl }),
    /password sign-in/,
  );
  assert.equal(calls.at(-1).key, "DELETE /auth/v1/admin/users/u-1");
});

/** A fake PostgREST + functions host. `routes` maps "METHOD path" to [status, body]. */
async function fakeServer(routes) {
  const seen = [];
  const server = http.createServer((req, res) => {
    const key = `${req.method} ${req.url.split("?")[0]}`;
    seen.push({ key, auth: req.headers.authorization ?? null });
    const [status, body] = routes[key] ?? [404, { code: "PGRST205" }];
    res.writeHead(status, { "content-type": "application/json" });
    res.end(JSON.stringify(body));
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return { url: `http://127.0.0.1:${server.address().port}`, seen, close: () => new Promise((r) => server.close(r)) };
}

async function httpRun(routes, only, opts = {}) {
  const srv = await fakeServer(routes);
  const { httpClientForTest } = await import("./receipts.mjs");
  const client = httpClientForTest({ url: srv.url, anonKey: fakeJwt("anon"), accessToken: fakeJwt("authenticated") });
  const results = await runChecks({ target: "http", client, only, opts });
  await srv.close();
  return { results: Object.fromEntries(results.map((r) => [r.check, r.status])), seen: srv.seen };
}

test("HTTP checks pass on refusals and fail when the server answers", async () => {
  const good = await httpRun({
    "POST /rest/v1/rpc/integration_encryption_key": [403, { code: "42501" }],
    "GET /rest/v1/integration_credentials": [200, []],
    "GET /rest/v1/rest_alert_deliveries": [401, { code: "42501" }],
    "GET /rest/v1/push_subscription_revocations": [401, { code: "42501" }],
    "POST /functions/v1/push-alerts/sweep": [401, { error: "no" }],
    "POST /functions/v1/coach": [403, { error: "not allowed" }],
    "GET /functions/v1/mcp-server/health": [200, { ok: true }],
  }, ["definer-functions-closed", "integration-credentials-private", "push-delivery-private", "sweep-requires-secret", "coach-unlisted-refused", "mcp-health"]);
  assert.deepEqual(Object.values(good.results), Array(6).fill("PASS"));
  // The sweep and health probes carry no user token.
  assert.ok(good.seen.filter((s) => s.key.includes("sweep") || s.key.includes("health")).every((s) => s.auth === null));

  const bad = await httpRun({
    "POST /rest/v1/rpc/integration_encryption_key": [200, "c2VjcmV0"],
    "GET /rest/v1/integration_credentials": [200, [{ user_id: "x" }]],
    "GET /rest/v1/rest_alert_deliveries": [200, [{ id: 1 }]],
    "POST /functions/v1/push-alerts/sweep": [200, { sent: 3 }],
    "GET /functions/v1/mcp-server/health": [503, {}],
  }, ["definer-functions-closed", "integration-credentials-private", "push-delivery-private", "sweep-requires-secret", "mcp-health"]);
  assert.deepEqual(Object.values(bad.results), Array(5).fill("FAIL"));
});

test("HTTP: an allowlisted coach user is a SKIP, and served-build needs its inputs", async () => {
  const r = await httpRun({ "POST /functions/v1/coach": [400, { error: "missing turn id" }] }, ["coach-unlisted-refused", "served-build"]);
  assert.equal(r.results["coach-unlisted-refused"], "SKIP");
  assert.equal(r.results["served-build"], "SKIP");
});
