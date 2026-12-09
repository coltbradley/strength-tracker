#!/usr/bin/env node
// Scripted backend receipts for the acceptance kit (ST-76).
//
// Each check proves one server-side fact a register item depends on and
// prints PASS / FAIL / SKIP per check and per canonical register ID.
//
//   node scripts/acceptance/receipts.mjs                    # PGlite (default; no secrets, no network)
//   node scripts/acceptance/receipts.mjs --target http      # local `supabase start` stack, http://127.0.0.1:54321
//   node scripts/acceptance/receipts.mjs --target http --local-signup   # ...and make a throwaway local user
//     (sign-up is off on every stack, #93: the user is made with the LOCAL admin
//     API, with the key `supabase status` reports for this repo's loopback
//     stack, never a key from the environment, and deleted afterwards)
//   node scripts/acceptance/receipts.mjs --target http --url https://<ref>.supabase.co --remote
//
// HTTP environment (read from env, never from a file, never committed):
//   SUPABASE_URL               default http://127.0.0.1:54321
//   SUPABASE_ANON_KEY          the anon/publishable key (refused if it is a service-role or secret key)
//   ACCEPTANCE_ACCESS_TOKEN    a TEST user's session access token (refused if its role is service_role)
//   ACCEPTANCE_PWA_URL         optional, the deployed PWA base URL, for the served-build check
//   ACCEPTANCE_EXPECT_SHA      optional, the commit the PWA should serve (or --expect-sha)
//
// Over HTTP every request is a read, or a call the server must REFUSE before
// doing anything (an unauthenticated sweep, an unlisted coach caller with an
// empty body, a private table read). No response body is ever printed: a
// regression could make one of those calls return something secret.
// Write-path behaviour (constraints, triggers) is proven on PGlite, where each
// probe runs inside a transaction that is rolled back.
//
// --out <file> writes the receipt JSON that record.mjs --receipts reads. Only
// an HTTP receipt against a remote deployment counts as acceptance; PGlite and
// local-stack receipts prove the code, not the deployment.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { RECEIPT } from "./manifest.mjs";
import { isLoopback } from "../backup/lib.mjs";
import { stackStatus, storageHeaders as serviceKeyHeaders } from "../backup/local-stack.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..", "..");
const OWNER = "00000000-0000-4000-8000-0000000000a1";
const OTHER = "00000000-0000-4000-8000-0000000000b2";
const VIEW_BUDGET_MS = 8000;

// ---------------------------------------------------------------------------
// helpers

class Skip extends Error {}
const skip = (why) => { throw new Skip(why); };
const assert = (ok, what) => { if (!ok) throw new Error(what); };

async function expectSqlError(db, sql, codes, what) {
  await db.exec("savepoint probe");
  try {
    await db.exec(sql);
  } catch (e) {
    await db.exec("rollback to savepoint probe");
    assert(codes.includes(e.code), `${what}: expected SQLSTATE ${codes.join("/")}, got ${e.code} (${e.message})`);
    return;
  }
  await db.exec("rollback to savepoint probe");
  throw new Error(`${what}: statement was accepted`);
}

/** Runs fn inside a transaction that is always rolled back, as `role`. */
async function probe(db, role, uid, fn) {
  await db.exec("begin");
  try {
    if (role) await db.exec(`set local role ${role}`);
    await db.exec(`select set_config('app.user_id', '${uid ?? ""}', true)`);
    return await fn();
  } finally {
    await db.exec("rollback");
  }
}

const rows = async (db, sql, params) => (await db.query(sql, params)).rows;

async function fnPrivileges(db, name) {
  const r = await rows(db, `
    select p.oid::regprocedure::text as sig,
      has_function_privilege('anon', p.oid, 'execute') as anon,
      has_function_privilege('authenticated', p.oid, 'execute') as authed,
      has_function_privilege('service_role', p.oid, 'execute') as svc
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = $1`, [name]);
  assert(r.length > 0, `function ${name} is missing`);
  return r;
}

async function serviceOnly(db, names) {
  for (const name of names) {
    for (const f of await fnPrivileges(db, name)) {
      assert(!f.anon && !f.authed, `${f.sig} is executable by ${f.anon ? "anon" : "authenticated"}`);
      assert(f.svc, `${f.sig} is not executable by service_role`);
    }
  }
}

async function constraintsExist(db, names) {
  const found = new Set((await rows(db,
    `select conname from pg_constraint where conname = any($1) and convalidated`, [names])).map((r) => r.conname));
  const missing = names.filter((n) => !found.has(n));
  assert(missing.length === 0, `missing or unvalidated constraints: ${missing.join(", ")}`);
}

async function seedUsers(db) {
  await db.exec(`insert into auth.users (id, email) values
    ('${OWNER}', 'owner@acceptance.invalid'), ('${OTHER}', 'other@acceptance.invalid')
    on conflict do nothing`);
}

function viewNames() {
  const dir = path.join(root, "supabase/migrations");
  const names = new Set();
  for (const f of fs.readdirSync(dir).filter((f) => f.endsWith(".sql"))) {
    const sql = fs.readFileSync(path.join(dir, f), "utf8");
    for (const m of sql.matchAll(/create\s+(?:or\s+replace\s+)?view\s+(?:public\.)?(v_[a-z0-9_]+)/gi)) names.add(m[1].toLowerCase());
    for (const m of sql.matchAll(/drop\s+view\s+(?:if\s+exists\s+)?(?:public\.)?(v_[a-z0-9_]+)/gi)) names.add(`-${m[1].toLowerCase()}`);
  }
  return [...names].filter((n) => !n.startsWith("-")).sort();
}

// --- HTTP ------------------------------------------------------------------

function jwtRole(token) {
  try {
    return JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString("utf8"))?.role ?? null;
  } catch {
    return null;
  }
}

export function refuseHttpConfig({ url, anonKey, accessToken, remote }) {
  const problems = [];
  let parsed;
  try { parsed = new URL(url); } catch { problems.push(`SUPABASE_URL is not a URL`); }
  const local = parsed && ["127.0.0.1", "localhost", "::1", "[::1]"].includes(parsed.hostname);
  if (parsed && !local && !remote) problems.push(`${parsed.host} is not local; pass --remote to run read-only checks against a deployment`);
  if (parsed && !local && parsed.protocol !== "https:") problems.push("a remote SUPABASE_URL must be https");
  if (!anonKey) problems.push("SUPABASE_ANON_KEY is missing");
  else if (anonKey.startsWith("sb_secret_") || jwtRole(anonKey) === "service_role")
    problems.push("SUPABASE_ANON_KEY is a privileged key; use the anon/publishable key");
  if (accessToken && (accessToken.startsWith("sb_secret_") || jwtRole(accessToken) === "service_role"))
    problems.push("ACCEPTANCE_ACCESS_TOKEN is a service-role key; use a TEST user's session token");
  if (accessToken && jwtRole(accessToken) && jwtRole(accessToken) !== "authenticated")
    problems.push(`ACCEPTANCE_ACCESS_TOKEN has role ${jwtRole(accessToken)}, expected authenticated`);
  return { problems, local: Boolean(local) };
}

function httpClient({ url, anonKey, accessToken }) {
  const base = url.replace(/\/+$/, "");
  async function call(pathname, { method = "GET", headers = {}, body, auth = true, timeoutMs = 15000 } = {}) {
    const started = Date.now();
    const res = await fetch(base + pathname, {
      method,
      headers: {
        apikey: anonKey,
        ...(auth && accessToken ? { authorization: `Bearer ${accessToken}` } : {}),
        ...(body !== undefined ? { "content-type": "application/json" } : {}),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch { /* not JSON */ }
    return { status: res.status, json, ms: Date.now() - started };
  }
  return { call, needToken() { if (!accessToken) skip("needs ACCEPTANCE_ACCESS_TOKEN (or --local-signup)"); } };
}

export const httpClientForTest = httpClient;

/** A read the caller must not be able to make: refused, or zero rows. */
async function httpPrivateTable(client, table) {
  client.needToken();
  const r = await client.call(`/rest/v1/${table}?select=*&limit=1`);
  if ([401, 403, 404].includes(r.status)) return;
  assert(r.status === 200, `${table}: unexpected HTTP ${r.status}`);
  assert(Array.isArray(r.json) && r.json.length === 0, `${table}: a test user could read rows`);
}

// ---------------------------------------------------------------------------
// checks: name -> { describe, pglite?(db), http?(client, opts) }

export const CHECKS = {
  "definer-functions-closed": {
    describe: "No SECURITY DEFINER function in public is executable by anon or authenticated",
    async pglite(db) {
      const open = await rows(db, `
        select p.oid::regprocedure::text as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.prosecdef
          and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))`);
      assert(open.length === 0, `callable definer functions: ${open.map((r) => r.sig).join(", ")}`);
    },
    async http(client) {
      client.needToken();
      const r = await client.call("/rest/v1/rpc/integration_encryption_key", { method: "POST", body: {} });
      // 42501 permission denied, or PGRST202 not exposed. Never print the body.
      const code = r.json?.code;
      assert(r.status !== 200, "integration_encryption_key() executed for a test user");
      assert(["42501", "PGRST202"].includes(code), `integration_encryption_key(): HTTP ${r.status} code ${code ?? "none"}`);
    },
  },

  "integration-credentials-private": {
    describe: "integration_credentials has no plaintext secret column and no client read path",
    async pglite(db) {
      const cols = (await rows(db, `select column_name from information_schema.columns
        where table_schema = 'public' and table_name = 'integration_credentials'`)).map((r) => r.column_name);
      assert(cols.length > 0, "integration_credentials is missing");
      const plain = cols.filter((c) => /token|api_key|password|^secret$/.test(c));
      assert(plain.length === 0, `plaintext-looking columns: ${plain.join(", ")}`);
      const policies = await rows(db, `select policyname from pg_policies where schemaname = 'public' and tablename = 'integration_credentials'`);
      assert(policies.length === 0, `client policies exist: ${policies.map((p) => p.policyname).join(", ")}`);
    },
    http: (client) => httpPrivateTable(client, "integration_credentials"),
  },

  "finite-goal-activity": {
    describe: "NaN and infinity are refused for goals and activity measurements",
    async pglite(db) {
      await constraintsExist(db, ["goals_target_e1rm_finite", "activities_distance_finite", "activities_ascent_finite",
        "activities_descent_finite", "activities_avg_power_finite", "activities_avg_cadence_finite"]);
      await seedUsers(db);
      await probe(db, "service_role", OWNER, async () => {
        const ex = (await rows(db, "select id from exercises limit 1"))[0]?.id;
        if (!ex) {
          await db.exec(`insert into exercises (id, name, source) values ('acceptance_probe_lift', 'Acceptance probe lift', 'curated')`);
        }
        const id = ex ?? "acceptance_probe_lift";
        await expectSqlError(db, `insert into goals (user_id, exercise_id, target_e1rm_kg) values ('${OWNER}', '${id}', 'NaN')`, ["23514"], "goal NaN");
        await db.exec(`insert into goals (user_id, exercise_id, target_e1rm_kg) values ('${OWNER}', '${id}', 100)`);
      });
    },
  },

  "feedback-contract": {
    describe: "Feedback detail/context are bounded and provenance allows mcp",
    async pglite(db) {
      await constraintsExist(db, ["feedback_detail_length_check", "feedback_context_length_check", "feedback_source_check"]);
      await seedUsers(db);
      await probe(db, "authenticated", OWNER, async () => {
        await expectSqlError(db, `insert into feedback (kind, title, detail) values ('bug', 'probe', repeat('x', 4001))`, ["23514"], "4001-char detail");
        await db.exec(`insert into feedback (kind, title, detail) values ('bug', 'probe', repeat('x', 4000))`);
      });
      await probe(db, "service_role", OWNER, async () => {
        await db.exec(`insert into feedback (user_id, kind, title, source) values ('${OWNER}', 'bug', 'probe', 'mcp')`);
      });
    },
  },

  "user-timezone-validated": {
    describe: "An invalid user timezone is refused at write time; a valid IANA zone is accepted",
    async pglite(db) {
      await seedUsers(db);
      await probe(db, "authenticated", OWNER, async () => {
        await expectSqlError(db, `insert into user_config (tz) values ('Mars/Olympus_Mons')`, ["22023"], "invalid tz");
        await db.exec(`insert into user_config (tz) values ('America/Los_Angeles')`);
        const r = await rows(db, `select tz from user_config where user_id = '${OWNER}'`);
        assert(r[0]?.tz === "America/Los_Angeles", "valid tz did not persist");
      });
    },
  },

  "exercise-actor-stamp": {
    describe: "An authenticated exercise edit cannot attribute itself to another user",
    async pglite(db) {
      await seedUsers(db);
      await probe(db, "authenticated", OWNER, async () => {
        // A direct custom insert must carry the server id shape (#99).
        await db.exec(`insert into exercises (id, name, source) values ('acceptance_probe_custom-0123456789abcdef', 'Acceptance probe custom', 'custom')`);
        await db.exec(`update exercises set name = 'Acceptance probe renamed', updated_by = '${OTHER}' where id = 'acceptance_probe_custom-0123456789abcdef'`);
        const r = await rows(db, `select updated_by from exercises where id = 'acceptance_probe_custom-0123456789abcdef'`);
        assert(r.length === 1, "owner cannot see their custom exercise");
        assert(r[0].updated_by === OWNER, `updated_by is ${r[0].updated_by}, expected the caller`);
      });
      // The MCP path (service role, no auth.uid()) stamps the token user it
      // names, and clears attribution when it names nobody.
      await probe(db, "service_role", null, async () => {
        await db.exec(`insert into exercises (id, name, source) values ('acceptance_probe_shared', 'Acceptance probe shared', 'curated')`);
        await db.exec(`update exercises set name = 'Acceptance probe shared 2', updated_by = '${OTHER}' where id = 'acceptance_probe_shared'`);
        let r = await rows(db, `select updated_by from exercises where id = 'acceptance_probe_shared'`);
        assert(r[0].updated_by === OTHER, `service-role explicit actor not kept (${r[0].updated_by})`);
        await db.exec(`update exercises set name = 'Acceptance probe shared 3' where id = 'acceptance_probe_shared'`);
        r = await rows(db, `select updated_by from exercises where id = 'acceptance_probe_shared'`);
        assert(r[0].updated_by === null, `service-role edit without an actor inherited ${r[0].updated_by}`);
      });
    },
  },

  "observation-resolution-guard": {
    describe: "Observation resolution runs only through the service-role function",
    pglite: (db) => serviceOnly(db, ["resolve_coach_observation"]),
  },

  "owner-scoped-parent-fks": {
    describe: "Parent links carry the owner, so no row can attach to another user's parent",
    async pglite(db) {
      await constraintsExist(db, [
        "activities_planned_workout_user_fkey", "checkins_session_user_fkey", "pain_checks_session_user_fkey",
        "session_skips_prescription_user_fkey", "sessions_planned_workout_user_fkey", "sets_prescription_user_fkey",
        "activities_duplicate_user_fkey", "checkins_activity_user_fkey", "checkins_episode_user_fkey",
        "coach_observations_superseded_user_fkey", "pain_checks_activity_user_fkey", "pain_checks_episode_user_fkey",
        "plan_phases_plan_user_fkey", "programs_phase_user_fkey",
      ]);
    },
  },

  "set-notes-lww": {
    describe: "set_notes is last-write-wins with a bounded client clock",
    async pglite(db) {
      const t = await rows(db, `select tgname from pg_trigger where tgrelid = 'public.set_notes'::regclass and tgname = 'set_notes_lww' and tgenabled <> 'D'`);
      assert(t.length === 1, "set_notes_lww trigger is missing or disabled");
    },
    async http(client) {
      client.needToken();
      const r = await client.call("/rest/v1/set_notes?select=set_id,updated_at&limit=0");
      assert(r.status === 200, `set_notes columns: HTTP ${r.status} ${r.json?.code ?? ""}`);
    },
  },

  "session-patch-rpc": {
    describe: "Session field patches go through apply_session_patch, callable by signed-in users only",
    async pglite(db) {
      for (const f of await fnPrivileges(db, "apply_session_patch")) {
        assert(f.authed, `${f.sig} is not executable by authenticated`);
        assert(!f.anon, `${f.sig} is executable by anon`);
      }
    },
  },

  "coach-spend-clock": {
    describe: "v_coach_spend_clock exists, is security_invoker and readable by the owner",
    async pglite(db) {
      const v = await rows(db, `select c.reloptions from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where n.nspname = 'public' and c.relname = 'v_coach_spend_clock'`);
      assert(v.length === 1, "v_coach_spend_clock is missing");
      assert((v[0].reloptions ?? []).some((o) => /^security_invoker=(true|on)$/.test(o)), "v_coach_spend_clock is not security_invoker");
      await seedUsers(db);
      await probe(db, "authenticated", OWNER, () => rows(db, "select * from v_coach_spend_clock limit 1"));
    },
    async http(client) {
      client.needToken();
      const r = await client.call("/rest/v1/v_coach_spend_clock?select=*&limit=1");
      assert(r.status === 200, `HTTP ${r.status} ${r.json?.code ?? ""}`);
    },
  },

  "plan-creation-atomic": {
    describe: "Plan creation RPCs exist and creation receipts are append-only for clients",
    async pglite(db) {
      for (const name of ["create_planned_workout_atomic", "repeat_planned_workout_atomic", "write_program_atomic", "lookup_plan_creation_receipt"]) {
        for (const f of await fnPrivileges(db, name)) assert(!f.anon, `${f.sig} is executable by anon`);
      }
      const p = (await rows(db, `select
        has_table_privilege('authenticated', 'plan_creation_receipts', 'update') as upd,
        has_table_privilege('authenticated', 'plan_creation_receipts', 'delete') as del`))[0];
      assert(!p.upd && !p.del, "authenticated can update or delete plan creation receipts");
    },
    async http(client) {
      client.needToken();
      const r = await client.call("/rest/v1/plan_creation_receipts?select=*&limit=0");
      assert(r.status === 200, `plan_creation_receipts: HTTP ${r.status} ${r.json?.code ?? ""}`);
    },
  },

  "plan-edit-atomic": {
    describe: "Plan section/order edits run through locking RPCs, not bare table writes",
    async pglite(db) {
      for (const name of ["apply_plan_edit", "apply_plan_edit_with_delete", "swap_planned_workout_order"]) {
        for (const f of await fnPrivileges(db, name)) {
          assert(f.authed, `${f.sig} is not executable by authenticated`);
          assert(!f.anon, `${f.sig} is executable by anon`);
        }
      }
    },
  },

  "push-delivery-private": {
    describe: "Push delivery state is service-role only",
    async pglite(db) {
      for (const t of ["rest_alert_deliveries", "push_subscription_revocations"]) {
        const p = (await rows(db, `select has_table_privilege('anon', $1, 'select') as anon,
          has_table_privilege('authenticated', $1, 'select') as authed`, [`public.${t}`]))[0];
        assert(!p.anon && !p.authed, `${t} is readable by ${p.anon ? "anon" : "authenticated"}`);
      }
      await serviceOnly(db, ["replace_rest_alert", "queue_push_subscription_revocation", "retry_push_subscription_revocation",
        "claim_rest_alert_delivery", "finish_rest_alert_delivery_claim"]);
    },
    async http(client) {
      await httpPrivateTable(client, "rest_alert_deliveries");
      await httpPrivateTable(client, "push_subscription_revocations");
    },
  },

  "extraction-functions-service-only": {
    describe: "Memory-extraction budget and lease functions are service-role only",
    async pglite(db) {
      await serviceOnly(db, ["reserve_coach_extraction", "begin_coach_extraction", "release_coach_extraction", "complete_coach_extraction"]);
      await constraintsExist(db, ["checkins_memory_claim_pair", "sessions_memory_claim_pair", "set_notes_memory_claim_pair"]);
    },
  },

  "custom-exercise-atomic": {
    describe: "Custom exercise creation is one invoker function that makes the id and claims the row; no client claims a row by hand",
    async pglite(db) {
      // #99: the function is SECURITY INVOKER, not callable by anon, and the
      // id it returns is the server's. No authenticated insert policy remains
      // on exercise_owners: the claim is the definer trigger's.
      for (const f of await fnPrivileges(db, "add_custom_exercise")) {
        assert(!f.anon, `${f.sig} is executable by anon`);
        assert(f.authed && f.svc, `${f.sig} must be executable by authenticated and service_role`);
      }
      const definer = await rows(db, `select prosecdef from pg_proc where proname = 'add_custom_exercise'`);
      assert(definer.every((r) => !r.prosecdef), "add_custom_exercise must be SECURITY INVOKER");
      const claim = await rows(db, `select policyname from pg_policies where schemaname = 'public'
        and tablename = 'exercise_owners' and cmd in ('INSERT', 'ALL')`);
      assert(claim.length === 0, `exercise_owners accepts direct claims: ${claim.map((r) => r.policyname).join(", ")}`);
      await seedUsers(db);
      await probe(db, "authenticated", OWNER, async () => {
        const [made] = await rows(db, `select add_custom_exercise(null, 'Acceptance probe made', array['chest'], array[]::text[],
          'barbell', null, null, 'strength', 'intermediate', array[]::text[]) as id`);
        assert(/^Acceptance_probe_made-[0-9a-f]{16}$/.test(made.id), `id is not server-made: ${made.id}`);
        const [own] = await rows(db, `select user_id from exercise_owners where exercise_id = $1`, [made.id]);
        assert(own?.user_id === OWNER, "the creator does not own the new row");
        await expectSqlError(db, `insert into exercises (id, name, source) values ('Acceptance_Guess', 'Guess', 'custom')`,
          ["42501"], "a slug id chosen by the client");
      });
      await probe(db, "authenticated", OTHER, async () => {
        await expectSqlError(db, `insert into exercise_owners (exercise_id, user_id) values ('Acceptance_Missing', '${OTHER}')`,
          ["42501"], "a direct ownership claim");
      });
    },
  },

  "history-guards": {
    describe: "Logged history is guarded: no set update/delete, used prescriptions and TMs locked, late sets restore their session",
    async pglite(db) {
      const triggers = (await rows(db, `select tgrelid::regclass::text as tbl, p.proname from pg_trigger t
        join pg_proc p on p.oid = t.tgfoid where not t.tgisinternal and t.tgenabled <> 'D'`));
      const has = (fn) => triggers.some((t) => t.proname === fn);
      for (const fn of ["refuse_orphaning_logged_sets", "refuse_rewriting_used_training_max", "restore_session_for_late_set"])
        assert(has(fn), `trigger function ${fn} is not attached`);
      const loose = await rows(db, `select tablename, policyname, cmd from pg_policies where schemaname = 'public'
        and ((tablename in ('sets', 'set_voids') and cmd in ('UPDATE', 'DELETE', 'ALL'))
          or (tablename in ('sessions', 'programs') and cmd in ('DELETE', 'ALL')))`);
      assert(loose.length === 0, `forbidden policies: ${loose.map((p) => `${p.tablename}.${p.policyname} (${p.cmd})`).join(", ")}`);
    },
  },

  "mcp-health": {
    describe: "The MCP server health route answers 200 (token store reachable)",
    async http(client) {
      const r = await client.call("/functions/v1/mcp-server/health", { auth: false });
      assert(r.status === 200, `health: HTTP ${r.status}`);
    },
  },

  "sweep-requires-secret": {
    describe: "push-alerts /sweep refuses a caller without the sweep secret",
    async http(client) {
      const r = await client.call("/functions/v1/push-alerts/sweep", { method: "POST", auth: false, body: {} });
      assert([401, 403, 503].includes(r.status), `sweep without secret: HTTP ${r.status}`);
    },
  },

  "coach-unlisted-refused": {
    describe: "The coach refuses an unlisted caller before reading the body or spending",
    async http(client) {
      client.needToken();
      // An empty body: even an allowlisted caller is refused (400, no turn id)
      // before any reservation or model call.
      const r = await client.call("/functions/v1/coach", { method: "POST", body: {} });
      if (r.status === 400) skip("this test user is on the coach allowlist; use an unlisted test account to prove the gate");
      assert([403, 503].includes(r.status), `coach with an unlisted user: HTTP ${r.status}`);
    },
  },

  "served-build": {
    describe: "The deployed PWA serves build.json naming the expected commit",
    async http(client, opts) {
      if (!opts.pwaUrl) skip("needs ACCEPTANCE_PWA_URL");
      if (!opts.expectSha) skip("needs ACCEPTANCE_EXPECT_SHA or --expect-sha");
      const res = await fetch(new URL("build.json", opts.pwaUrl.replace(/\/?$/, "/")), { signal: AbortSignal.timeout(15000), cache: "no-store" });
      assert(res.ok, `build.json: HTTP ${res.status}`);
      const sha = (await res.json())?.sha;
      assert(sha === opts.expectSha, `served sha ${sha ?? "null"} != expected ${opts.expectSha}`);
    },
  },

  // Smoke: not tied to a register ID. Catches a view that is missing or slow
  // (the 2026-12-06 app_tz regression timed out 11 views).
  "views-respond": {
    smoke: true,
    describe: `Every v_* view answers a one-row read as a signed-in user within ${VIEW_BUDGET_MS / 1000} s`,
    async pglite(db) {
      await seedUsers(db);
      const slow = [];
      for (const v of viewNames()) {
        const exists = await rows(db, "select to_regclass($1) as r", [`public.${v}`]);
        if (!exists[0].r) continue;
        const started = Date.now();
        await probe(db, "authenticated", OWNER, () => rows(db, `select * from public.${v} limit 1`));
        if (Date.now() - started > VIEW_BUDGET_MS) slow.push(v);
      }
      assert(slow.length === 0, `slow views: ${slow.join(", ")}`);
    },
    async http(client) {
      client.needToken();
      const bad = [];
      for (const v of viewNames()) {
        let r;
        try {
          r = await client.call(`/rest/v1/${v}?select=*&limit=1`, { timeoutMs: VIEW_BUDGET_MS + 2000 });
        } catch (e) {
          bad.push(`${v} (${e.name})`);
          continue;
        }
        if (r.status === 404 && r.json?.code === "PGRST205") continue; // dropped since
        if (r.status !== 200) bad.push(`${v} (HTTP ${r.status} ${r.json?.code ?? ""})`);
        else if (r.ms > VIEW_BUDGET_MS) bad.push(`${v} (${r.ms} ms)`);
      }
      assert(bad.length === 0, bad.join(", "));
    },
  },
};

// ---------------------------------------------------------------------------
// runner

/** Maps register IDs to their checks' results. Pure, for tests. */
export function summarize(results, receiptMap = RECEIPT) {
  const byName = new Map(results.map((r) => [r.check, r]));
  const ids = {};
  for (const [id, checks] of Object.entries(receiptMap)) {
    const own = checks.map((c) => byName.get(c)).filter(Boolean);
    const ran = own.filter((r) => r.status !== "SKIP");
    ids[id] = {
      checks,
      status: own.some((r) => r.status === "FAIL") ? "FAIL"
        : ran.length === checks.length ? "PASS"
          : ran.length ? "PARTIAL" : "SKIP",
    };
  }
  return ids;
}

export async function runChecks({ target, db, client, opts = {}, only }) {
  const results = [];
  for (const [name, check] of Object.entries(CHECKS)) {
    if (only && !only.includes(name)) continue;
    const impl = check[target];
    if (!impl) {
      results.push({ check: name, status: "SKIP", detail: `no ${target} implementation` });
      continue;
    }
    try {
      await impl(target === "pglite" ? db : client, opts);
      results.push({ check: name, status: "PASS" });
    } catch (e) {
      results.push({ check: name, status: e instanceof Skip ? "SKIP" : "FAIL", detail: e.message });
    }
  }
  return results;
}

function parseArgs(argv) {
  const opts = { target: "pglite", remote: false, localSignup: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === "--target") opts.target = next();
    else if (a === "--url") opts.url = next();
    else if (a === "--remote") opts.remote = true;
    else if (a === "--local-signup") opts.localSignup = true;
    else if (a === "--out") opts.out = next();
    else if (a === "--expect-sha") opts.expectSha = next();
    else if (a === "--only") opts.only = next().split(",");
    else throw new Error(`Unknown argument ${a}`);
  }
  if (!["pglite", "http"].includes(opts.target)) throw new Error("--target is pglite or http");
  return opts;
}

/**
 * --local-signup: a throwaway user on the LOCAL stack. Sign-up is off on every
 * stack (`[auth] enable_signup = false`, #93), so the user is made through the
 * local admin API and signed in with a password, as pwa/e2e/phase2.spec.mjs
 * does. The admin key is the one `supabase status` reports for this repo's
 * stack (`stackStatus` refuses a non-loopback stack), never one from the
 * environment: SUPABASE_ANON_KEY and ACCEPTANCE_ACCESS_TOKEN still refuse
 * privileged keys. It is used for these admin calls only and never reaches the
 * checks' client. `remove()` deletes the user again.
 */
export async function localTestUser({ url, anonKey, status, fetchImpl = fetch }) {
  const base = url.replace(/\/+$/, "");
  const target = new URL(base);
  const stack = new URL(status.API_URL);
  if (!isLoopback(target.hostname) || !isLoopback(stack.hostname)
      || target.protocol !== stack.protocol || target.port !== stack.port) {
    throw new Error(`--local-signup: ${target.host} is not the local stack (supabase status reports ${stack.host})`);
  }
  const serviceKey = status.SECRET_KEY ?? status.SERVICE_ROLE_KEY;
  if (!serviceKey) throw new Error("--local-signup: supabase status reported no service key for the local stack");
  const admin = serviceKeyHeaders(serviceKey);
  const json = { "content-type": "application/json" };

  const email = `acceptance-${Date.now()}@example.com`;
  const password = `pw-${crypto.randomUUID()}`;
  const made = await fetchImpl(`${base}/auth/v1/admin/users`, {
    method: "POST",
    headers: { ...admin, ...json },
    body: JSON.stringify({ email, password, email_confirm: true }),
  });
  const user = await made.json().catch(() => ({}));
  if (!made.ok || !user.id) throw new Error(`--local-signup: creating the local user failed: HTTP ${made.status}`);

  async function remove() {
    const res = await fetchImpl(`${base}/auth/v1/admin/users/${user.id}`, { method: "DELETE", headers: admin });
    if (!res.ok) throw new Error(`--local-signup: deleting local user ${user.id} failed: HTTP ${res.status}`);
  }
  const res = await fetchImpl(`${base}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: anonKey, ...json },
    body: JSON.stringify({ email, password }),
  });
  const session = await res.json().catch(() => ({}));
  if (!res.ok || !session.access_token) {
    await remove();
    throw new Error(`--local-signup: password sign-in for the local user failed: HTTP ${res.status}`);
  }
  return { accessToken: session.access_token, remove };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  let results;
  const meta = { target: opts.target, generated_at: new Date().toISOString() };

  if (opts.target === "pglite") {
    const { bootChain } = await import(pathToFileURL(path.join(root, "scripts/lib/pglite-chain.mjs")).href);
    const { db, migrations } = await bootChain({ platformTableGrants: true });
    meta.migrations = migrations.length;
    meta.last_migration = migrations.at(-1);
    meta.remote = false;
    results = await runChecks({ target: "pglite", db, only: opts.only });
  } else {
    const url = opts.url ?? process.env.SUPABASE_URL ?? "http://127.0.0.1:54321";
    const anonKey = process.env.SUPABASE_ANON_KEY;
    let accessToken = process.env.ACCEPTANCE_ACCESS_TOKEN;
    const { problems, local } = refuseHttpConfig({ url, anonKey, accessToken, remote: opts.remote });
    if (opts.localSignup && !local) problems.push("--local-signup only runs against a local stack");
    if (problems.length) {
      console.error(problems.map((p) => `refused: ${p}`).join("\n"));
      process.exit(2);
    }
    const testUser = opts.localSignup ? await localTestUser({ url, anonKey, status: await stackStatus(root) }) : null;
    if (testUser) accessToken = testUser.accessToken;
    meta.url_host = new URL(url).host;
    meta.expect_sha = opts.expectSha ?? process.env.ACCEPTANCE_EXPECT_SHA ?? null;
    meta.remote = !local;
    const client = httpClient({ url, anonKey, accessToken });
    try {
      results = await runChecks({
        target: "http", client, only: opts.only,
        opts: { pwaUrl: process.env.ACCEPTANCE_PWA_URL, expectSha: opts.expectSha ?? process.env.ACCEPTANCE_EXPECT_SHA },
      });
    } finally {
      if (testUser) await testUser.remove().catch((e) => console.error(`warning: ${e.message}`));
    }
  }

  const ids = summarize(results);
  for (const r of results) console.log(`${r.status.padEnd(4)}  ${r.check}${r.detail ? `\n        ${r.detail}` : ""}`);
  console.log("\nby register ID:");
  for (const [id, s] of Object.entries(ids).sort()) console.log(`${s.status.padEnd(7)} ${id}  (${s.checks.join(", ")})`);
  const failed = results.filter((r) => r.status === "FAIL").length;
  console.log(`\n${results.filter((r) => r.status === "PASS").length} pass, ${failed} fail, ${results.filter((r) => r.status === "SKIP").length} skip on ${opts.target}${meta.remote ? " (remote)" : ""}`);

  if (opts.out) {
    fs.mkdirSync(path.dirname(path.resolve(opts.out)), { recursive: true });
    fs.writeFileSync(opts.out, JSON.stringify({ ...meta, results, ids }, null, 2) + "\n");
    console.log(`receipt written to ${opts.out}`);
  }
  process.exit(failed ? 1 : 0);
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  main().catch((e) => { console.error(e.message); process.exit(2); });
}
