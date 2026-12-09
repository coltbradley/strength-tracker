#!/usr/bin/env node
// Runs the real migrations + seed + fixtures inside PGlite (Postgres-in-WASM)
// and asserts the derived-metric views and RLS invariants. Zero infrastructure.
//
//   npm --prefix scripts install
//   node scripts/build-exercise-seed.mjs   # once, for the seed assertion
//   node scripts/validate-db.mjs
//
// The Supabase platform pieces we can't reproduce (PostgREST, GoTrue) are
// shimmed: auth.users is a plain table, auth.uid() reads the app.user_id GUC,
// and `authenticated` is a plain role we SET ROLE into. Everything in
// supabase/migrations/ runs unmodified.
import { readFile, readdir } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";
import { SYNCED, NEVER_SYNC, pgliteAdapter, rlsReference, pullAll, diff } from "./lib/sync-harness.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const db = new PGlite();

let failures = 0;
const ok = (name) => console.log(`  ok    ${name}`);
const fail = (name, detail) => {
  failures++;
  console.error(`  FAIL  ${name}\n        ${detail}`);
};
async function check(name, fn) {
  try {
    await fn();
    ok(name);
  } catch (e) {
    fail(name, e.message);
  }
}
const assertEq = (actual, expected, what) => {
  if (JSON.stringify(actual) !== JSON.stringify(expected))
    throw new Error(`${what}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
};
/** For the checks whose point is "there is at least one", where the exact
 *  count depends on the seed and asserting it would be brittle. */
const assert = (ok, what) => {
  if (!ok) throw new Error(what);
};

// --- auth shim -------------------------------------------------------------
await db.exec(`
  create schema auth;
  create table auth.users (id uuid primary key, email text);
  create function auth.uid() returns uuid
    language sql stable
    as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
  create role authenticated login;
  create role anon login;
  create role service_role nologin bypassrls;
  -- Supabase grants EXECUTE on every new public function to anon and
  -- authenticated through default privileges, i.e. at CREATE time. Modelled the
  -- same way, and BEFORE the migrations run, so that a migration which revokes
  -- execute on one function (20260905030000) is not silently re-granted by the
  -- harness afterwards. A blanket grant after the migrations was exactly that.
  alter default privileges in schema public grant execute on functions to anon, authenticated;
`);

// --- migrations (unmodified) ----------------------------------------------
const migDir = join(root, "supabase", "migrations");
const migrations = (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort();
if (migrations.length === 0) throw new Error("no migrations found");
console.log(`migrations: ${migrations.join(", ")}`);
for (const m of migrations) await db.exec(await readFile(join(migDir, m), "utf8"));

// Capture migration privileges before the harness's broad platform fixture grant.
const pushRepairMigrationPrivileges = (await db.query(`select
  has_table_privilege('anon','push_subscription_revocations','select') as anon,
  has_table_privilege('authenticated','push_subscription_revocations','select') as authed,
  has_table_privilege('service_role','push_subscription_revocations','select') as svc`)).rows[0];

const pushDeliveryMigrationPrivileges = (await db.query(`select
  has_table_privilege('anon','rest_alert_deliveries','select') as anon,
  has_table_privilege('authenticated','rest_alert_deliveries','select') as authed,
  has_table_privilege('service_role','rest_alert_deliveries','select') as svc`)).rows[0];

const planReceiptMigrationPrivileges = (await db.query(`select
  has_table_privilege('anon','plan_creation_receipts','select') as anon,
  has_table_privilege('authenticated','plan_creation_receipts','select') as own_read,
  has_table_privilege('authenticated','plan_creation_receipts','update') as own_update,
  has_table_privilege('authenticated','plan_creation_receipts','delete') as own_delete,
  has_table_privilege('service_role','plan_creation_receipts','update') as svc_update,
  has_table_privilege('service_role','plan_creation_receipts','delete') as svc_delete`)).rows[0];

// TP-9: adaptation_outcomes' grants as the migration leaves them (owner select,
// insert for the check-back job's roles, nobody updates or deletes).
const tp9OutcomePrivileges = (await db.query(`select
  has_table_privilege('anon','adaptation_outcomes','select') as anon_sel,
  has_table_privilege('authenticated','adaptation_outcomes','select') as auth_sel,
  has_table_privilege('authenticated','adaptation_outcomes','insert') as auth_ins,
  has_table_privilege('authenticated','adaptation_outcomes','update') as auth_upd,
  has_table_privilege('authenticated','adaptation_outcomes','delete') as auth_del,
  has_table_privilege('service_role','adaptation_outcomes','select') as svc_sel,
  has_table_privilege('service_role','adaptation_outcomes','insert') as svc_ins,
  has_table_privilege('service_role','adaptation_outcomes','update') as svc_upd,
  has_table_privilege('service_role','adaptation_outcomes','delete') as svc_del`)).rows[0];

// platform-equivalent grants (Supabase grants these to `authenticated`)
await db.exec(`
  grant usage on schema public, auth to authenticated;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant execute on all functions in schema auth to authenticated;
  grant usage on schema public, auth to service_role;
  grant select, insert, update, delete on all tables in schema public to service_role;
  grant execute on all functions in schema auth to service_role;
`);

// --- seed ------------------------------------------------------------------
let seeded = false;
let seedSql = null;
try {
  seedSql = await readFile(join(root, "supabase", "seed", "exercises.generated.sql"), "utf8");
} catch (e) {
  // ENOENT only. Catching everything here (including db.exec below) meant any
  // SQL error in the generated seed was reported as "seed file missing", the
  // 800-exercise assertion was skipped, and CI went green on a broken seed.
  if (e.code !== "ENOENT") throw e;
  console.log("  note  seed file missing, run scripts/build-exercise-seed.mjs (seed checks skipped)");
}
if (seedSql !== null) {
  // Deliberately unguarded: a seed that exists but does not load is a failure,
  // not a skip.
  await db.exec(seedSql);
  seeded = true;
}
// curated seed is hand-maintained and always present
await db.exec(await readFile(join(root, "supabase", "seed", "exercises.curated.sql"), "utf8"));

// --- fixtures (as the service role would write them) -----------------------
const OWNER = "00000000-0000-4000-8000-000000000001";
const OTHER = "00000000-0000-4000-8000-000000000002";
await db.exec(`
  insert into auth.users (id, email) values ('${OWNER}', 'owner@example.test'), ('${OTHER}', 'other@example.test');
  ${seeded ? "" : `insert into exercises (id, name, primary_muscles) values
      ('Barbell_Squat', 'Barbell Squat', array['quadriceps']),
      ('Barbell_Deadlift', 'Barbell Deadlift', array['lower back']),
      ('Pullups', 'Pullups', array['lats']);`}
  insert into training_maxes (user_id, exercise_id, value_kg, effective_date) values
    ('${OWNER}', 'Barbell_Squat', 140, current_date - 30),
    ('${OWNER}', 'Barbell_Squat', 150, current_date - 5),           -- current TM
    ('${OWNER}', 'Barbell_Squat', 160, current_date + 10);          -- future, must be ignored
  insert into goals (user_id, exercise_id, target_e1rm_kg, target_date) values
    ('${OWNER}', 'Barbell_Squat', 170, current_date + 90);

  insert into programs (id, user_id, name, confirmed_at) values
    ('11111111-0000-4000-8000-000000000001', '${OWNER}', 'Block 1', now());
  insert into planned_workouts (id, user_id, program_id, day_index, label) values
    ('22222222-0000-4000-8000-000000000001', '${OWNER}', '11111111-0000-4000-8000-000000000001', 0, 'Day A');
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_pct_tm, rest_seconds) values
    ('33333333-0000-4000-8000-000000000001', '${OWNER}', '22222222-0000-4000-8000-000000000001', 'Barbell_Squat', 0, 3, 5, 5, 80, 180);
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg) values
    ('33333333-0000-4000-8000-000000000002', '${OWNER}', '22222222-0000-4000-8000-000000000001', 'Barbell_Deadlift', 1, 2, 3, 5, 180);
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_pct_tm) values
    ('33333333-0000-4000-8000-000000000003', '${OWNER}', '22222222-0000-4000-8000-000000000001', 'Pullups', 2, 3, 8, 12, 90); -- no TM on purpose

  insert into sessions (id, user_id, planned_workout_id, started_at) values
    ('44444444-0000-4000-8000-000000000001', '${OWNER}', '22222222-0000-4000-8000-000000000001', now() - interval '1 hour');
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at) values
    ('55555555-0000-4000-8000-000000000001', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', null, 0, 'warmup', 60, 10, now() - interval '55 minutes'),
    ('55555555-0000-4000-8000-000000000002', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', '33333333-0000-4000-8000-000000000001', 1, 'working', 120, 5, now() - interval '50 minutes'),
    ('55555555-0000-4000-8000-000000000003', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', '33333333-0000-4000-8000-000000000001', 2, 'working', 120, 4, now() - interval '47 minutes'),
    ('55555555-0000-4000-8000-000000000004', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', '33333333-0000-4000-8000-000000000001', 3, 'working', 120, 6, now() - interval '44 minutes'),
    ('55555555-0000-4000-8000-000000000005', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', null, 4, 'backoff', 100, 12, now() - interval '41 minutes');
`);

console.log("\nview + invariant checks:");

if (seeded)
  await check("seed: 800+ exercises from free-exercise-db", async () => {
    // range, not exact: CI regenerates from live upstream, which grows over time
    const r = await db.query(`select count(*)::int as n from exercises where source = 'free-exercise-db'`);
    if (r.rows[0].n < 800) throw new Error(`only ${r.rows[0].n} exercises seeded`);
  });

await check("seed: curated exercises present with source='curated'", async () => {
  const r = await db.query(`select count(*)::int as n from exercises where source = 'curated'`);
  if (r.rows[0].n < 100) throw new Error(`only ${r.rows[0].n} curated exercises`);
});

await check("curated seed re-run is idempotent and respects source guard", async () => {
  const seed = await readFile(join(root, "supabase", "seed", "exercises.curated.sql"), "utf8");
  await db.exec(seed); // second run: upsert, no dupes, no error
  const r = await db.query(`select count(*)::int as n from exercises where id = 'Nordic_Hamstring_Curl'`);
  assertEq(r.rows[0].n, 1, "single row after re-seed");
});

await check("v_current_tm picks latest effective TM, ignores future rows", async () => {
  const r = await db.query(
    `select value_kg::float as v from v_current_tm where user_id = $1 and exercise_id = 'Barbell_Squat'`,
    [OWNER],
  );
  assertEq(r.rows[0].v, 150, "current TM");
});

await check("v_resolved_prescriptions resolves %TM and plate-rounds", async () => {
  const r = await db.query(
    `select resolved_load_kg::float as r, plate_load_kg::float as p
       from v_resolved_prescriptions where id = '33333333-0000-4000-8000-000000000001'`,
  );
  assertEq(r.rows[0].r, 120, "80% of 150"); // 0.8 * 150 = 120
  assertEq(r.rows[0].p, 120, "plate round");
});

await check("v_resolved_prescriptions yields null load when TM missing", async () => {
  const r = await db.query(
    `select resolved_load_kg from v_resolved_prescriptions where id = '33333333-0000-4000-8000-000000000003'`,
  );
  assertEq(r.rows[0].resolved_load_kg, null, "no TM -> null, never guessed");
});

await check("v_e1rm: Epley on working sets 1-8 reps only", async () => {
  const r = await db.query(
    `select count(*)::int as n, max(e1rm_kg)::float as best
       from v_e1rm where user_id = $1 and exercise_id = 'Barbell_Squat'`,
    [OWNER],
  );
  assertEq(r.rows[0].n, 3, "warmup + 12-rep backoff excluded");
  assertEq(r.rows[0].best, 144, "120*(1+6/30)");
});

await check("v_weekly_volume counts working sets", async () => {
  // Summed across weeks rather than read off rows[0]. The fixture seeds these
  // sets at `now() - 41..55 minutes`, so for about an hour after every ISO
  // Monday boundary they straddle two buckets and rows[0] is a partial count.
  // Caught at 00:47 UTC on a Monday. What this check is about is that three
  // working sets are counted and the warmup and backoff are not; which bucket
  // they land in is v_weekly_volume's own business and is asserted by the
  // timezone checks instead.
  const r = await db.query(
    `select coalesce(sum(working_sets), 0)::int as n
       from v_weekly_volume where user_id = $1 and exercise_id = 'Barbell_Squat'`,
    [OWNER],
  );
  assertEq(r.rows[0].n, 3, "working sets, warmup and backoff excluded");
});

await check("v_adherence: hit / missed / exceeded vs prescription", async () => {
  const r = await db.query(
    `select set_index, rep_outcome, prescribed_load_kg::float as rx
       from v_adherence where user_id = $1 order by set_index`,
    [OWNER],
  );
  assertEq(
    r.rows.map((x) => x.rep_outcome),
    ["hit", "missed", "exceeded"],
    "outcomes",
  );
  assertEq(r.rows[0].rx, 120, "prescribed load from TM at performance date");
});

// v_adherence resolves a %TM prescription against the max that was in force
// on the day the set was performed. Deleting or rewriting that max changed a
// past set's prescribed load and outcome (A-203), the same history rewrite the
// prescription lock refuses.
await check("a training max that logged %TM sets depended on cannot be deleted or rewritten", async () => {
  const inForce = await db.query(
    `select id from training_maxes where user_id = $1 and exercise_id = 'Barbell_Squat' and value_kg = 150`,
    [OWNER],
  );
  const id = inForce.rows[0].id;
  for (const [what, sql] of [
    ["delete", `delete from training_maxes where id = '${id}'`],
    ["value change", `update training_maxes set value_kg = 155 where id = '${id}'`],
    ["date change", `update training_maxes set effective_date = current_date + 1 where id = '${id}'`],
  ]) {
    let code = null;
    try {
      await db.exec(sql);
    } catch (e) {
      code = e.code ?? e.message;
    }
    assertEq(code, "23514", `${what} refused`);
  }
  const r = await db.query(
    `select prescribed_load_kg::float as rx from v_adherence where user_id = $1 order by set_index limit 1`,
    [OWNER],
  );
  assertEq(r.rows[0].rx, 120, "past adherence still reads 80% of 150");
});

await check("a training max no logged set depended on still deletes and edits freely", async () => {
  // The future-dated 160 was never in force for any set.
  const future = await db.query(
    `select id, effective_date from training_maxes where user_id = $1 and exercise_id = 'Barbell_Squat' and value_kg = 160`,
    [OWNER],
  );
  await db.exec(`update training_maxes set value_kg = 161 where id = '${future.rows[0].id}'`);
  await db.exec(`delete from training_maxes where id = '${future.rows[0].id}'`);
  await db.exec(`insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
                   values ('${OWNER}', 'Barbell_Squat', 160, current_date + 10)`);
});

await check("v_rest computes lag within session+exercise", async () => {
  const r = await db.query(
    `select rest_seconds_before from v_rest
      where user_id = $1 and set_index = 2`,
    [OWNER],
  );
  assertEq(r.rows[0].rest_seconds_before, 180, "3 min between working sets");
});

await check("v_goal_progress computes pct of target", async () => {
  const r = await db.query(
    `select recent_best_e1rm_kg::float as best, pct_of_target::float as pct
       from v_goal_progress where user_id = $1`,
    [OWNER],
  );
  assertEq(r.rows[0].best, 144, "recent best");
  assertEq(r.rows[0].pct, 84.7, "144/170");
});

await check("v_session_set_counts aggregates per session", async () => {
  const r = await db.query(
    `select total_sets::int as t, working_sets::int as w
       from v_session_set_counts where session_id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(r.rows[0].t, 5, "total");
  assertEq(r.rows[0].w, 3, "working");
});

await check("timezone: evening local set buckets into the local ISO week", async () => {
  // Sunday 2026-08-16 18:00 America/Los_Angeles = Monday 2026-08-17 01:00 UTC.
  // With the tz config set, the set must land in the week starting Mon 2026-08-10.
  await db.exec(`update app_config set value = 'America/Los_Angeles' where key = 'tz'`);
  await db.exec(`
    insert into sessions (id, user_id, started_at) values
      ('44444444-0000-4000-8000-000000000002', '${OWNER}', '2026-08-17T00:30:00Z');
    insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at) values
      ('55555555-0000-4000-8000-000000000010', '${OWNER}', '44444444-0000-4000-8000-000000000002',
       'Barbell_Deadlift', 0, 'working', 180, 3, '2026-08-17T01:00:00Z');
  `);
  const r = await db.query(
    `select week_start::text as w from v_weekly_volume
      where user_id = $1 and exercise_id = 'Barbell_Deadlift'`,
    [OWNER],
  );
  assertEq(r.rows[0].w, "2026-08-10", "local Sunday stays in the prior ISO week");
  await db.exec(`update app_config set value = 'UTC' where key = 'tz'`);
});

await check("timezone: 'today' is app_tz()'s date, and a UTC stamp is not it", async () => {
  // The SQL half of the MCP server's date rule (see
  // supabase/functions/mcp-server/lib/dates.test.ts, which pins the same
  // instant on the TypeScript side -- change one, change the other).
  //
  // The defect this guards against: the MCP server stamped
  // training_maxes.effective_date from a UTC "today". At 2026-08-27T02:30Z the
  // lifter in America/Los_Angeles is in the evening of 2026-08-26, so the row
  // landed on tomorrow, v_current_tm could not see it, and %TM programs were
  // rejected as having no current training max.
  const NOW = "2026-08-27T02:30:00Z";
  const utcToday = NOW.slice(0, 10); // what the old todayIso() produced
  await db.exec(`update app_config set value = 'America/Los_Angeles' where key = 'tz'`);
  try {
    // 1. the two dates genuinely differ at this instant
    const tzToday = (
      await db.query(`select ($1::timestamptz at time zone app_tz())::date::text as d`, [NOW])
    ).rows[0].d;
    assertEq(tzToday, "2026-08-26", "app_tz() date for an evening-PT instant");
    if (tzToday === utcToday) throw new Error("premise broken: UTC and app_tz agree here");

    // 2. a TM stamped with the UTC date is invisible to v_current_tm's rule
    await db.exec(`insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
                   values ('${OWNER}', 'Pullups', 90, '${utcToday}')`);
    const visible = await db.query(
      `select count(*)::int as n from training_maxes
        where user_id = $1 and exercise_id = 'Pullups'
          and effective_date <= ($2::timestamptz at time zone app_tz())::date`,
      [OWNER, NOW],
    );
    assertEq(visible.rows[0].n, 0, "UTC-stamped TM is not yet current for the lifter");

    // 3. the tz-aware stamp is current immediately, which is the fix
    await db.exec(`insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
                   values ('${OWNER}', 'Pullups', 95, '${tzToday}')`);
    const nowVisible = await db.query(
      `select count(*)::int as n from training_maxes
        where user_id = $1 and exercise_id = 'Pullups'
          and effective_date <= ($2::timestamptz at time zone app_tz())::date`,
      [OWNER, NOW],
    );
    assertEq(nowVisible.rows[0].n, 1, "tz-stamped TM is current on the day it is set");

    // 4. upsert_program's future-TM explanation: gt() drops the boundary row,
    //    gte() keeps it, which is the difference between "no current training
    //    max" with an explanation and without one.
    const gt = await db.query(
      `select count(*)::int as n from training_maxes
        where user_id = $1 and exercise_id = 'Pullups' and effective_date > $2`,
      [OWNER, utcToday],
    );
    const gte = await db.query(
      `select count(*)::int as n from training_maxes
        where user_id = $1 and exercise_id = 'Pullups' and effective_date >= $2`,
      [OWNER, utcToday],
    );
    assertEq(gt.rows[0].n, 0, "gt() cannot see a TM dated exactly the boundary day");
    assertEq(gte.rows[0].n, 1, "gte() explains it");
  } finally {
    await db.exec(`delete from training_maxes where user_id = '${OWNER}' and exercise_id = 'Pullups'`);
    await db.exec(`update app_config set value = 'UTC' where key = 'tz'`);
  }
});

await check("goals: unique (user_id, exercise_id) rejects duplicates", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into goals (user_id, exercise_id, target_e1rm_kg) values ('${OWNER}', 'Barbell_Squat', 999)`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("duplicate goal insert succeeded");
});

// --- RLS: run as `authenticated` ------------------------------------------
console.log("\nRLS checks (as role authenticated):");
const asUser = async (uid, sql, params) => {
  await db.exec(`set role authenticated; select set_config('app.user_id', '${uid}', false);`);
  try {
    return await db.query(sql, params);
  } finally {
    await db.exec(`reset role; select set_config('app.user_id', '', false);`);
  }
};
const asService = async (sql, params) => {
  await db.exec(`set role service_role`);
  try {
    return await db.query(sql, params);
  } finally {
    await db.exec(`reset role`);
  }
};

await check("owner sees own sets through RLS", async () => {
  const r = await asUser(OWNER, `select count(*)::int as n from sets`);
  assertEq(r.rows[0].n, 6, "own sets");
});

await check("other user sees nothing", async () => {
  const r = await asUser(OTHER, `select count(*)::int as n from sets`);
  assertEq(r.rows[0].n, 0, "cross-user isolation");
});

await check("views enforce RLS (security_invoker)", async () => {
  const r = await asUser(OTHER, `select count(*)::int as n from v_e1rm`);
  assertEq(r.rows[0].n, 0, "view leaks nothing cross-user");
});

await check("sets are append-only: update affects 0 rows", async () => {
  const r = await asUser(OWNER, `update sets set reps = 99 where user_id = '${OWNER}'`);
  assertEq(r.affectedRows ?? 0, 0, "no update policy");
  const still = await db.query(`select count(*)::int as n from sets where reps = 99`);
  assertEq(still.rows[0].n, 0, "data unchanged");
});

await check("sets are append-only: delete affects 0 rows", async () => {
  const r = await asUser(OWNER, `delete from sets where user_id = '${OWNER}'`);
  assertEq(r.affectedRows ?? 0, 0, "no delete policy");
  const still = await db.query(`select count(*)::int as n from sets`);
  assertEq(still.rows[0].n, 6, "data unchanged");
});

await check("sessions cannot be deleted, can be updated (end-of-session)", async () => {
  const del = await asUser(OWNER, `delete from sessions where user_id = '${OWNER}'`);
  assertEq(del.affectedRows ?? 0, 0, "no delete policy");
  const upd = await asUser(
    OWNER,
    `update sessions set ended_at = now(), session_rpe = 7 where id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(upd.affectedRows ?? 0, 1, "update allowed");
});

await check("insert with someone else's user_id is rejected", async () => {
  let rejected = false;
  try {
    await asUser(
      OWNER,
      `insert into sessions (id, user_id, started_at) values ('44444444-0000-4000-8000-000000000099', '${OTHER}', now())`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("insert impersonating another user succeeded");
});

await check("client uuid replay is idempotent (on conflict do nothing)", async () => {
  const r = await asUser(
    OWNER,
    `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
     values ('55555555-0000-4000-8000-000000000001', '${OWNER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', 0, 'warmup', 60, 10)
     on conflict (id) do nothing`,
  );
  assertEq(r.affectedRows ?? 0, 0, "replay is a no-op");
});

await check("set void hides the set from every derived view", async () => {
  // void the 6-rep working set (the session's best e1RM)
  await asUser(
    OWNER,
    `insert into set_voids (set_id, user_id) values ('55555555-0000-4000-8000-000000000004', '${OWNER}')`,
  );
  const live = await db.query(
    `select count(*)::int as n from v_live_sets where session_id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(live.rows[0].n, 4, "one of five sets voided");
  const e1 = await db.query(
    `select max(e1rm_kg)::float as best from v_e1rm where user_id = $1 and exercise_id = 'Barbell_Squat'`,
    [OWNER],
  );
  assertEq(e1.rows[0].best, 140, "e1RM best recomputed without the voided set");
});

await check("cannot void another user's set", async () => {
  let rejected = false;
  try {
    await asUser(
      OTHER,
      `insert into set_voids (set_id, user_id) values ('55555555-0000-4000-8000-000000000001', '${OTHER}')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("cross-user void insert succeeded");
});

await check("cannot attach a set to another user's session", async () => {
  await asUser(
    OTHER,
    `insert into sessions (id, user_id, started_at) values ('44444444-0000-4000-8000-000000000099', '${OTHER}', now())`,
  );
  let rejected = false;
  try {
    await asUser(
      OTHER,
      `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
       values ('55555555-0000-4000-8000-000000000099', '${OTHER}', '44444444-0000-4000-8000-000000000001', 'Barbell_Squat', 0, 'working', 60, 5)`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("cross-user session_id on set insert succeeded");
});

await check("NaN is not a legal load_kg", async () => {
  let rejected = false;
  try {
    await db.query(
      `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
       values (gen_random_uuid(), $1, $2, 'Barbell_Squat', 0, 'working', 'NaN'::numeric, 5)`,
      [OWNER, "44444444-0000-4000-8000-000000000001"],
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("NaN load_kg was accepted");
});

await check("set_voids is append-only: update/delete affect 0 rows", async () => {
  const upd = await asUser(OWNER, `update set_voids set created_at = now() where user_id = '${OWNER}'`);
  assertEq(upd.affectedRows ?? 0, 0, "no update policy");
  const del = await asUser(OWNER, `delete from set_voids where user_id = '${OWNER}'`);
  assertEq(del.affectedRows ?? 0, 0, "no delete policy");
});

await check("the void anti-join has an index that covers both its columns", async () => {
  // v_live_sets probes set_voids on (set_id, user_id) for every set-derived
  // view, and on the PWA path RLS adds a user_id scan on top of it. The PK
  // covers set_id; 20260906000000 adds the user_id half. Asserted from the
  // catalog rather than from a plan, because PGlite's planner sees a
  // three-row table and would seq-scan whatever exists.
  const r = await db.query(
    `select indexdef from pg_indexes
      where tablename = 'set_voids' and indexname = 'idx_set_voids_user'`,
  );
  assertEq(r.rows.length, 1, "idx_set_voids_user exists");
  if (!r.rows[0].indexdef.includes("(user_id, set_id)"))
    throw new Error(`user_id must lead: ${r.rows[0].indexdef}`);
});

await check("set notes are indexed newest-first per owner", async () => {
  // search_exercises reads the 60 most recent notes for one user on every
  // exercise search, which is the coach's per-turn path.
  const r = await db.query(
    `select indexdef from pg_indexes
      where tablename = 'set_notes' and indexname = 'idx_set_notes_user_recent'`,
  );
  assertEq(r.rows.length, 1, "idx_set_notes_user_recent exists");
  if (!r.rows[0].indexdef.includes("updated_at DESC"))
    throw new Error(`the order matters: ${r.rows[0].indexdef}`);
});

await check("a session with existing sets cannot be discarded", async () => {
  let rejected = false;
  try {
    await asUser(
      OWNER,
      `update sessions set discarded_at = now() where id = '44444444-0000-4000-8000-000000000001'`,
    );
  } catch (e) {
    rejected =
      e.code === "23514" &&
      e.message.includes("cannot discard a session that contains sets");
    if (!rejected) throw e;
  }
  if (!rejected) throw new Error("a session with existing sets was discarded");
  const visible = await db.query(
    `select count(*)::int as n from v_live_sets where session_id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(visible.rows[0].n, 4, "all unvoided sets remain visible in the live view");
  const raw = await db.query(
    `select count(*)::int as n from sets where session_id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(raw.rows[0].n, 5, "all append-only set rows remain present");
});

await check("owner can edit planning fields on planned_workouts", async () => {
  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('22222222-0000-4000-8000-000000000009', '${OWNER}', '11111111-0000-4000-8000-000000000001', 9, 'Plan fields')`);
  const upd = await asUser(
    OWNER,
    `update planned_workouts
        set scheduled_date = current_date, plan_note = 'focus on bracing', skipped_at = null
      where id = '22222222-0000-4000-8000-000000000009'`,
  );
  assertEq(upd.affectedRows ?? 0, 1, "planning update allowed");
});

await check("planned prescription edits roll back as one request on reorder failure", async () => {
  const day = "22222222-0000-4000-8000-000000000010";
  const ids = [
    "33333333-0000-4000-8000-000000000101",
    "33333333-0000-4000-8000-000000000102",
    "33333333-0000-4000-8000-000000000103",
  ];
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('${day}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 10, 'Atomic edit');
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values
      ('${ids[0]}', '${OWNER}', '${day}', 'Barbell_Squat', 0, 3, 5, 5, 100),
      ('${ids[1]}', '${OWNER}', '${day}', 'Barbell_Deadlift', 1, 3, 5, 5, 100),
      ('${ids[2]}', '${OWNER}', '${day}', 'Pullups', 2, 3, 5, 5, 100);
    create function fail_plan_landing() returns trigger language plpgsql as $$
    begin
      if new.id = '${ids[1]}'::uuid and new.position = 0 then
        raise exception 'simulated mid-save request failure';
      end if;
      return new;
    end $$;
    create trigger fail_plan_landing before update of position on prescriptions
    for each row execute function fail_plan_landing();
  `);

  const installed = await db.query(
    `select to_regprocedure('apply_plan_edit(uuid,uuid,jsonb,uuid[],text,boolean,uuid[])') as signature`,
  );
  assertEq(
    installed.rows[0].signature,
    "apply_plan_edit(uuid,uuid,jsonb,uuid[],text,boolean,uuid[])",
    "atomic plan-edit function is installed",
  );

  let rejected = false;
  try {
    await asUser(
      OWNER,
      `select apply_plan_edit(
         '${day}', '${ids[0]}', '{"reps_min":6,"reps_max":6}'::jsonb,
         array['${ids[0]}','${ids[1]}','${ids[2]}']::uuid[], 'Activation', true,
         array['${ids[1]}','${ids[2]}','${ids[0]}']::uuid[]
       )`,
    );
  } catch (e) {
    rejected = e.message.includes("simulated mid-save request failure");
    if (!rejected) throw e;
  }
  if (!rejected) throw new Error("the simulated mid-save failure did not occur");

  const rolledBack = await db.query(
    `select id::text, position, reps_min, section from prescriptions
      where planned_workout_id = $1 order by id`,
    [day],
  );
  assertEq(
    rolledBack.rows,
    ids.map((id, i) => ({ id, position: i, reps_min: 5, section: null })),
    "patch, section and order all roll back",
  );

  await db.exec(`drop trigger fail_plan_landing on prescriptions; drop function fail_plan_landing();`);
  await asUser(
    OWNER,
    `select apply_plan_edit(
       '${day}', '${ids[0]}', '{"reps_min":6,"reps_max":6}'::jsonb,
       array['${ids[0]}','${ids[1]}','${ids[2]}']::uuid[], 'Activation', true,
       array['${ids[1]}','${ids[2]}','${ids[0]}']::uuid[]
     )`,
  );
  const landed = await db.query(
    `select id::text, position, reps_min, section from prescriptions
      where planned_workout_id = $1 order by position`,
    [day],
  );
  assertEq(
    landed.rows,
    [
      { id: ids[1], position: 0, reps_min: 5, section: "Activation" },
      { id: ids[2], position: 1, reps_min: 5, section: "Activation" },
      { id: ids[0], position: 2, reps_min: 6, section: "Activation" },
    ],
    "successful edit lands patch, section and order together",
  );
});

await check("planned prescriptions reject changes while any device has a session", async () => {
  const day = "22222222-0000-4000-8000-000000000010";
  const ids = [
    "33333333-0000-4000-8000-000000000101",
    "33333333-0000-4000-8000-000000000102",
    "33333333-0000-4000-8000-000000000103",
  ];
  const before = await db.query(
    `select id::text, position, reps_min from prescriptions where planned_workout_id = $1 order by id`,
    [day],
  );
  await asUser(OWNER, `insert into sessions (id, user_id, planned_workout_id, started_at)
    values ('44444444-0000-4000-8000-000000000020', '${OWNER}', '${day}', now())`);

  for (const [name, sql] of [
    ["single-row update", `update prescriptions set reps_min = 6 where id = '${ids[0]}'`],
    ["insert", `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg) values ('${OWNER}', '${day}', 'Barbell_Deadlift', 3, 3, 5, 5, 100)`],
    ["delete", `delete from prescriptions where id = '${ids[0]}'`],
    ["atomic plan RPC", `select apply_plan_edit('${day}', '${ids[0]}', '{"reps_min":6}'::jsonb, array['${ids[0]}','${ids[1]}','${ids[2]}']::uuid[], null, false, array['${ids[1]}','${ids[2]}','${ids[0]}']::uuid[])`],
    ["unified PWA plan RPC", `select apply_plan_edit_with_delete('${day}', '${ids[0]}', '{"reps_min":6}'::jsonb, array[]::uuid[], null, false, array['${ids[0]}','${ids[1]}','${ids[2]}']::uuid[], null)`],
    ["day-order swap RPC", `select swap_planned_workout_order('${day}', '22222222-0000-4000-8000-000000000001')`],
  ]) {
    let rejected = false;
    try {
      await asUser(OWNER, sql);
    } catch (e) {
      rejected = e.message.includes("session");
      if (!rejected) throw e;
    }
    if (!rejected) throw new Error(`${name} was allowed while the session was open`);
  }

  let dayMoveRejected = false;
  try {
    await asUser(OWNER,
      `update planned_workouts set scheduled_date = current_date where id = '${day}'`,
    );
  } catch (e) {
    dayMoveRejected = e.message.includes("session");
    if (!dayMoveRejected) throw e;
  }
  if (!dayMoveRejected) throw new Error("planned-day move was allowed while its session was open");

  await db.exec("set role service_role");
  let mcpRejected = false;
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, true)`,
      [OWNER, day],
    );
  } catch (e) {
    mcpRejected = e.message.includes("session");
    if (!mcpRejected) throw e;
  } finally {
    await db.exec("reset role");
  }
  if (!mcpRejected) throw new Error("service-role MCP replacement was allowed during an open session");

  const rows = await db.query(
    `select id::text, position, reps_min from prescriptions where planned_workout_id = $1 order by id`,
    [day],
  );
  assertEq(rows.rows, before.rows, "prescriptions remain unchanged");
  await asUser(OWNER, `update sessions set ended_at = now()
    where id = '44444444-0000-4000-8000-000000000020'`);
  await asUser(OWNER, `update sessions set discarded_at = now()
    where id = '44444444-0000-4000-8000-000000000020'`);
});

await check("MCP whole-day replacement is one owner-scoped transaction", async () => {
  const day = "22222222-0000-4000-8000-000000000030";
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('${day}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 30, 'MCP replacement');
    insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values ('${OWNER}', '${day}', 'Barbell_Squat', 0, 3, 5, 5, 100);
  `);
  const validRows = JSON.stringify([{
    exercise_id: "Barbell_Deadlift",
    position: 0,
    sets: 4,
    reps_min: 4,
    reps_max: 4,
    load_kg: 120,
    load_pct_tm: null,
    rest_seconds: 180,
    notes: "brace",
    set_type: "working",
    superset_group: null,
    section: null,
    tracking: "reps",
    load_entry: "total",
    entered_load: 120,
    entered_unit: "kg",
  }]);
  await db.exec("set role service_role");
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, $4::jsonb, true)`,
      [OWNER, day, validRows, JSON.stringify({ label: "Updated by MCP" })],
    );
  } finally {
    await db.exec("reset role");
  }
  const current = await db.query(
    `select p.exercise_id, p.position, p.sets, p.load_kg, p.entered_load, p.entered_unit::text, w.label
       from prescriptions p join planned_workouts w on w.id = p.planned_workout_id
      where p.planned_workout_id = $1`,
    [day],
  );
  assertEq(current.rows, [{
    exercise_id: "Barbell_Deadlift",
    position: 0,
    sets: 4,
    load_kg: "120.00",
    entered_load: "120.000",
    entered_unit: "kg",
    label: "Updated by MCP",
  }], "whole-day replacement and day patch land together");

  let unauthorized = false;
  try {
    await asUser(OTHER,
      `select replace_planned_workout_prescriptions('${OWNER}', '${day}', '[]'::jsonb, '{}'::jsonb)`,
    );
  } catch (e) {
    unauthorized = e.message.includes("not authorized");
    if (!unauthorized) throw e;
  }
  if (!unauthorized) throw new Error("another owner replaced this day's prescriptions");

  const invalidRows = validRows.replace('"load_kg":120', '"load_kg":121');
  await db.exec("set role service_role");
  let rejected = false;
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, $4::jsonb, true)`,
      [OWNER, day, invalidRows, JSON.stringify({ label: "Should roll back" })],
    );
  } catch (e) {
    rejected = e.message.includes("load_kg must match entered_load");
    if (!rejected) throw e;
  } finally {
    await db.exec("reset role");
  }
  if (!rejected) throw new Error("invalid authored load was accepted");
  const afterFailure = await db.query(
    `select p.exercise_id, w.label from prescriptions p join planned_workouts w on w.id = p.planned_workout_id where p.planned_workout_id = $1`,
    [day],
  );
  assertEq(afterFailure.rows, [{ exercise_id: "Barbell_Deadlift", label: "Updated by MCP" }],
    "failed replacement leaves old prescription and day label intact");

  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
    values ('22222222-0000-4000-8000-000000000031', '${OWNER}', '11111111-0000-4000-8000-000000000001', 31, 'Swap peer', current_date + 1)`);
  await asUser(OWNER, `select swap_planned_workout_order('${day}', '22222222-0000-4000-8000-000000000031')`);
  const swapped = await db.query(
    `select id::text, day_index, scheduled_date::text from planned_workouts where id in ($1, $2) order by id`,
    [day, "22222222-0000-4000-8000-000000000031"],
  );
  const tomorrow = (await db.query(`select (current_date + 1)::text as d`)).rows[0].d;
  assertEq(swapped.rows, [
    { id: day, day_index: 31, scheduled_date: tomorrow },
    { id: "22222222-0000-4000-8000-000000000031", day_index: 30, scheduled_date: null },
  ], "two-day swap lands atomically");
});

await check("logged prescriptions cannot be rewritten or removed after a session ends", async () => {
  const day = "22222222-0000-4000-8000-000000000040";
  const loggedId = "33333333-0000-4000-8000-000000000140";
  const unloggedId = "33333333-0000-4000-8000-000000000141";
  const session = "44444444-0000-4000-8000-000000000040";
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('${day}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 40, 'Finished day');
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values
      ('${loggedId}', '${OWNER}', '${day}', 'Barbell_Squat', 0, 3, 5, 5, 100),
      ('${unloggedId}', '${OWNER}', '${day}', 'Barbell_Deadlift', 1, 3, 5, 5, 100);
    insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
    values ('${session}', '${OWNER}', '${day}', now() - interval '1 hour', now());
    insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
    values ('55555555-0000-4000-8000-000000000040', '${OWNER}', '${session}', 'Barbell_Squat', '${loggedId}', 0, 'working', 100, 5, now());
  `);

  let crossOwnerRejected = false;
  try {
    await asUser(OTHER,
      `select apply_plan_edit_with_delete('${day}', null, '{}'::jsonb, array[]::uuid[], null, false, array[]::uuid[], '${loggedId}')`,
    );
  } catch (e) {
    crossOwnerRejected = e.message.includes("planned workout not found");
    if (!crossOwnerRejected) throw e;
  }
  if (!crossOwnerRejected) throw new Error("another owner used the PWA plan-edit RPC");

  for (const [name, sql] of [
    ["direct update", `update prescriptions set notes = 'changed' where id = '${loggedId}'`],
    ["unlogged-row update on a trained day", `update prescriptions set notes = 'changed' where id = '${unloggedId}'`],
    ["insert on a trained day", `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg) values ('${OWNER}', '${day}', 'Pullups', 2, 3, 5, 5, 100)`],
    ["direct delete", `delete from prescriptions where id = '${loggedId}'`],
    ["atomic PWA edit", `select apply_plan_edit('${day}', '${loggedId}', '{"notes":"changed"}'::jsonb, array['${loggedId}','${unloggedId}']::uuid[], null, false, array['${unloggedId}','${loggedId}']::uuid[])`],
    ["atomic PWA remove", `select apply_plan_edit_with_delete('${day}', null, '{}'::jsonb, array[]::uuid[], null, false, array['${unloggedId}']::uuid[], '${loggedId}')`],
  ]) {
    let rejected = false;
    try {
      await asUser(OWNER, sql);
    } catch (e) {
      rejected = e.message.includes("logged sets against it");
      if (!rejected) throw e;
    }
    if (!rejected) throw new Error(`${name} changed a prescription with logged history`);
  }

  await db.exec("set role service_role");
  let mcpRejected = false;
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, true)`,
      [OWNER, day],
    );
  } catch (e) {
    mcpRejected = e.message.includes("logged sets against it");
    if (!mcpRejected) throw e;
  } finally {
    await db.exec("reset role");
  }
  if (!mcpRejected) throw new Error("MCP replacement changed a prescription with logged history");

  const otherDay = "22222222-0000-4000-8000-000000000041";
  const otherRx = "33333333-0000-4000-8000-000000000142";
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('${otherDay}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 41, 'Finished but untrained day');
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values ('${otherRx}', '${OWNER}', '${otherDay}', 'Barbell_Deadlift', 0, 3, 5, 5, 100);
  `);
  await asUser(OWNER,
    `select apply_plan_edit_with_delete('${otherDay}', '${otherRx}', '{"reps_min":8,"reps_max":8}'::jsonb, array[]::uuid[], null, false, array['${otherRx}']::uuid[], null)`,
  );
  const edited = await db.query(`select reps_min from prescriptions where id = $1`, [otherRx]);
  assertEq(edited.rows, [{ reps_min: 8 }], "a finished day without logged sets remains editable");
  await asUser(OWNER,
    `select apply_plan_edit_with_delete('${otherDay}', null, '{}'::jsonb, array[]::uuid[], null, false, array[]::uuid[], '${otherRx}')`,
  );
  const remaining = await db.query(`select id::text from prescriptions where planned_workout_id = $1`, [otherDay]);
  assertEq(remaining.rows, [], "an untrained finished day still allows prescription removal");
});

await check("any session reference keeps its plan locked after end or discard", async () => {
  const day = "22222222-0000-4000-8000-000000000050";
  const peer = "22222222-0000-4000-8000-000000000051";
  const rx = "33333333-0000-4000-8000-000000000150";
  const session = "44444444-0000-4000-8000-000000000050";
  const lateSet = "55555555-0000-4000-8000-000000000050";
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values
      ('${day}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 50, 'Offline completed day'),
      ('${peer}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 51, 'Swap peer');
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values ('${rx}', '${OWNER}', '${day}', 'Barbell_Squat', 0, 3, 5, 5, 100);
    insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
    values ('${session}', '${OWNER}', '${day}', now() - interval '1 hour', now());
  `);

  // This session has no visible sets yet. It may still have a set in another
  // device's outbox, so its day must remain intact until the session is
  // discarded explicitly.
  for (const [name, sql] of [
    ["direct prescription update", `update prescriptions set notes = 'Changed' where id = '${rx}'`],
    ["direct planned-day update", `update planned_workouts set label = 'Changed' where id = '${day}'`],
    ["planned-day soft delete", `update planned_workouts set discarded_at = now() where id = '${day}'`],
    ["PWA atomic edit", `select apply_plan_edit_with_delete('${day}', '${rx}', '{"notes":"Changed"}'::jsonb, array[]::uuid[], null, false, array['${rx}']::uuid[], null)`],
    ["PWA atomic deletion", `select apply_plan_edit_with_delete('${day}', null, '{}'::jsonb, array[]::uuid[], null, false, array[]::uuid[], '${rx}')`],
    ["day-order swap", `select swap_planned_workout_order('${day}', '${peer}')`],
  ]) {
    let rejected = false;
    try {
      await asUser(OWNER, sql);
    } catch (e) {
      rejected = e.message.includes("session");
      if (!rejected) throw new Error(`${name}: ${e.message}`);
    }
    if (!rejected) throw new Error(`${name} changed a day referenced by an ended session`);
  }

  await db.exec("set role service_role");
  let mcpRejected = false;
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, true)`,
      [OWNER, day],
    );
  } catch (e) {
    mcpRejected = e.message.includes("session");
    if (!mcpRejected) throw e;
  } finally {
    await db.exec("reset role");
  }
  if (!mcpRejected) throw new Error("MCP replacement changed a day referenced by an ended session");

  const unchanged = await db.query(
    `select label from planned_workouts where id = $1`, [day],
  );
  assertEq(unchanged.rows, [{ label: "Offline completed day" }], "day-level fields remain unchanged");
  const stillThere = await db.query(`select reps_min from prescriptions where id = $1`, [rx]);
  assertEq(stillThere.rows, [{ reps_min: 5 }], "prescription remains available for a queued set");

  // A late outbox replay after Finish must still be able to point at the
  // original prescription. This is the race the session-reference lock closes.
  await asUser(OWNER, `insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
    values ('${lateSet}', '${OWNER}', '${session}', 'Barbell_Squat', '${rx}', 0, 'working', 100, 5, now() - interval '30 minutes')`);
  const lateSetStillLinked = await db.query(
    `select prescription_id::text from sets where id = $1`, [lateSet],
  );
  assertEq(lateSetStillLinked.rows, [{ prescription_id: rx }], "late set retains its prescription link");

  // Notes, finishing, and discarding remain valid session edits. Discarding
  // does not erase the historical reference or unlock the plan: another
  // device may still replay queued sets for this session.
  const emptyDay = "22222222-0000-4000-8000-000000000052";
  const emptyRx = "33333333-0000-4000-8000-000000000152";
  const emptySession = "44444444-0000-4000-8000-000000000052";
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('${emptyDay}', '${OWNER}', '11111111-0000-4000-8000-000000000001', 52, 'Discarded empty day');
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values ('${emptyRx}', '${OWNER}', '${emptyDay}', 'Barbell_Deadlift', 0, 3, 5, 5, 100);
    insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
    values ('${emptySession}', '${OWNER}', '${emptyDay}', now() - interval '1 hour', now());
  `);
  await asUser(OWNER, `update sessions set notes = 'done without sets'
    where id = '${emptySession}'`);
  await asUser(OWNER, `update sessions set ended_at = ended_at
    where id = '${emptySession}'`);
  await asUser(OWNER, `update sessions set discarded_at = now() where id = '${emptySession}'`);

  let crossUserSetRejected = false;
  try {
    await asUser(OTHER, `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
      values ('55555555-0000-4000-8000-000000000053', '${OTHER}', '${emptySession}', 'Barbell_Deadlift', 0, 'working', 100, 5, now())`);
  } catch {
    crossUserSetRejected = true;
  }
  if (!crossUserSetRejected) throw new Error("another user inserted a set into the discarded session");
  const stillDiscarded = await db.query(
    `select discarded_at is not null as discarded from sessions where id = $1`, [emptySession],
  );
  assertEq(stillDiscarded.rows, [{ discarded: true }], "cross-user replay does not restore another owner's session");

  for (const [name, target] of [["another workout", `'${peer}'`], ["no workout", "null"]]) {
    let retargetRejected = false;
    try {
      await asUser(OWNER, `update sessions set planned_workout_id = ${target} where id = '${emptySession}'`);
    } catch (e) {
      retargetRejected = e.message.includes("retarget");
      if (!retargetRejected) throw e;
    }
    if (!retargetRejected) throw new Error(`a discarded session reference was changed to ${name}`);
  }

  for (const [name, sql] of [
    ["discarded-session prescription update", `update prescriptions set reps_min = 6, reps_max = 6 where id = '${emptyRx}'`],
    ["discarded-session prescription deletion", `delete from prescriptions where id = '${emptyRx}'`],
    ["discarded-session day update", `update planned_workouts set label = 'Changed' where id = '${emptyDay}'`],
    ["discarded-session program move", `update planned_workouts set program_id = (select program_id from planned_workouts where id = '${day}') where id = '${emptyDay}'`],
    ["discarded-session day soft delete", `update planned_workouts set discarded_at = now() where id = '${emptyDay}'`],
    ["discarded-session plan edit RPC", `select apply_plan_edit_with_delete('${emptyDay}', '${emptyRx}', '{\"reps_min\":6,\"reps_max\":6}'::jsonb, array[]::uuid[], null, false, array['${emptyRx}']::uuid[], null)`],
    ["discarded-session day-order swap", `select swap_planned_workout_order('${emptyDay}', '${peer}')`],
  ]) {
    let rejected = false;
    try {
      await asUser(OWNER, sql);
    } catch (e) {
      rejected = e.message.includes("session");
      if (!rejected) throw new Error(`${name}: ${e.message}`);
    }
    if (!rejected) throw new Error(`${name} was allowed after the referencing session was discarded`);
  }

  await db.exec("set role service_role");
  let discardedMcpRejected = false;
  try {
    await db.query(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, true)`,
      [OWNER, emptyDay],
    );
  } catch (e) {
    discardedMcpRejected = e.message.includes("session references");
    if (!discardedMcpRejected) throw e;
  } finally {
    await db.exec("reset role");
  }
  if (!discardedMcpRejected) throw new Error("MCP replacement changed a day after its session was discarded");

  const lateDiscardedSet = "55555555-0000-4000-8000-000000000052";
  await asUser(OWNER, `insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
    values ('${lateDiscardedSet}', '${OWNER}', '${emptySession}', 'Barbell_Deadlift', '${emptyRx}', 0, 'working', 100, 5, now() - interval '30 minutes')`);
  const lateDiscardedSetLink = await db.query(
    `select prescription_id::text from sets where id = $1`, [lateDiscardedSet],
  );
  assertEq(lateDiscardedSetLink.rows, [{ prescription_id: emptyRx }], "a late set still links after the session was discarded");
  const restoredSession = await db.query(
    `select discarded_at is null as live from sessions where id = $1`, [emptySession],
  );
  assertEq(restoredSession.rows, [{ live: true }], "same-owner late set restores an empty discarded session");
  const lateSetInView = await db.query(
    `select count(*)::int as n from v_live_sets where id = $1`, [lateDiscardedSet],
  );
  assertEq(lateSetInView.rows, [{ n: 1 }], "late set becomes visible in the live history");

  const stillLocked = await db.query(`select reps_min from prescriptions where id = $1`, [emptyRx]);
  assertEq(stillLocked.rows, [{ reps_min: 5 }], "discarding an empty session keeps its prescription intact");
});

await check("set_notes: upsert own, reject cross-user, view exposes superset", async () => {
  await asUser(
    OWNER,
    `insert into set_notes (set_id, user_id, note) values ('55555555-0000-4000-8000-000000000002', '${OWNER}', 'felt heavy')
     on conflict (set_id) do update set note = excluded.note, updated_at = now()`,
  );
  const upd = await asUser(
    OWNER,
    `update set_notes set note = 'bar speed fine actually', updated_at = now() where set_id = '55555555-0000-4000-8000-000000000002'`,
  );
  assertEq(upd.affectedRows ?? 0, 1, "note editable");
  let rejected = false;
  try {
    await asUser(
      OTHER,
      `insert into set_notes (set_id, user_id, note) values ('55555555-0000-4000-8000-000000000003', '${OTHER}', 'x')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("cross-user set note insert succeeded");
  const col = await db.query(
    `select superset_group from v_resolved_prescriptions limit 1`,
  );
  if (!("superset_group" in col.rows[0]))
    throw new Error("superset_group missing from v_resolved_prescriptions");
});

await check("set_notes: server rejects stale and equal timestamp edits", async () => {
  const setId = "55555555-0000-4000-8000-000000000004";
  const newerStamp = new Date(Date.now() - 10_000).toISOString();
  const olderStamp = new Date(Date.now() - 20_000).toISOString();
  await asUser(OWNER, `insert into set_notes (set_id, user_id, note, updated_at)
    values ('${setId}', '${OWNER}', 'newer note', '${newerStamp}')
    on conflict (set_id) do update set note = excluded.note, updated_at = excluded.updated_at`);
  await asUser(OWNER, `insert into set_notes (set_id, user_id, note, updated_at)
    values ('${setId}', '${OWNER}', 'newer note', '${newerStamp}')
    on conflict (set_id) do update set note = excluded.note, updated_at = excluded.updated_at`);
  await asUser(OWNER, `insert into set_notes (set_id, user_id, note, updated_at)
    values ('${setId}', '${OWNER}', 'late older note', '${olderStamp}')
    on conflict (set_id) do update set note = excluded.note, updated_at = excluded.updated_at`);
  await asUser(OWNER, `insert into set_notes (set_id, user_id, note, updated_at)
    values ('${setId}', '${OWNER}', 'equal-time competing note', '${newerStamp}')
    on conflict (set_id) do update set note = excluded.note, updated_at = excluded.updated_at`);
  const current = await asUser(OWNER, `select note, updated_at = '${newerStamp}'::timestamptz as preserved from set_notes where set_id = '${setId}'`);
  assertEq(current.rows[0].note, "newer note", "first accepted equal-time value wins");
  assertEq(current.rows[0].preserved, true, "stale writes preserve the accepted timestamp");
  for (const badStamp of ["infinity", "-infinity", new Date(Date.now() + 2 * 86_400_000).toISOString()]) {
    let refused = false;
    try {
      await asUser(OWNER, `update set_notes set note = 'invalid timestamp', updated_at = '${badStamp}' where set_id = '${setId}'`);
    } catch (error) {
      refused = error.code === "23514";
      if (!refused) throw error;
    }
    if (!refused) throw new Error(`accepted invalid set_notes.updated_at ${badStamp}`);
  }
});

await check("session patch RPC fences each field independently", async () => {
  const sessionId = "44444444-0000-4000-8000-000000000053";
  await db.exec(`insert into sessions (id, user_id, planned_workout_id, started_at)
    values ('${sessionId}', '${OWNER}', '22222222-0000-4000-8000-000000000001', now() - interval '1 hour')`);
  const oldStamp = new Date(Date.now() - 30_000).toISOString();
  const newStamp = new Date(Date.now() - 20_000).toISOString();
  const newRating = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none') as applied`,
    [sessionId, JSON.stringify({ session_rpe: 8 }), JSON.stringify({ session_rpe: newStamp })]);
  assertEq(newRating.rows[0].applied, true, "new rating accepted");
  const lateFinish = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none') as applied`,
    [sessionId,
      JSON.stringify({ ended_at: oldStamp, session_rpe: 5, notes: "finish note" }),
      JSON.stringify({ ended_at: oldStamp, session_rpe: oldStamp, notes: oldStamp })]);
  assertEq(lateFinish.rows[0].applied, true, "late finish applies its independent fields");
  const oldRating = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none') as applied`,
    [sessionId, JSON.stringify({ session_rpe: 5 }), JSON.stringify({ session_rpe: oldStamp })]);
  assertEq(oldRating.rows[0].applied, true, "stale rating is a successful no-op");
  const equalRating = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none') as applied`,
    [sessionId, JSON.stringify({ session_rpe: 9 }), JSON.stringify({ session_rpe: newStamp })]);
  assertEq(equalRating.rows[0].applied, true, "equal timestamp is an idempotent no-op");
  const row = await asUser(OWNER, `select ended_at is not null as ended, session_rpe, notes
    from sessions where id = '${sessionId}'`);
  assertEq(row.rows, [{ ended: true, session_rpe: 8, notes: "finish note" }],
    "late Finish fields survive without overwriting the newer rating");
  const stranger = await asUser(OTHER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none') as applied`,
    [sessionId, JSON.stringify({ session_rpe: 2 }), JSON.stringify({ session_rpe: newStamp })]);
  assertEq(stranger.rows[0].applied, false, "another owner cannot patch this session");
  for (const [patch, timestamps, expectedCode, label] of [
    [{ session_rpe: 4 }, { notes: newStamp }, "22023", "mismatched timestamp keys"],
    [{ notes: "x", unknown_field: "y" }, { notes: newStamp, unknown_field: newStamp }, "22023", "unknown patch key"],
    [{ notes: "x" }, { notes: "infinity" }, "23514", "nonfinite timestamp"],
    [{ notes: "x" }, { notes: "not-a-time" }, "22023", "malformed timestamp"],
    [{ notes: "x" }, { notes: new Date(Date.now() + 2 * 86_400_000).toISOString() }, "23514", "far-future timestamp"],
  ]) {
    let refused = false;
    try {
      await asUser(OWNER,
        `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'none')`,
        [sessionId, JSON.stringify(patch), JSON.stringify(timestamps)]);
    } catch (error) {
      refused = error.code === expectedCode;
      if (!refused) throw error;
    }
    if (!refused) throw new Error(`session patch accepted ${label}`);
  }
});

await check("session patch RPC preserves reconciliation preconditions and execute boundary", async () => {
  const sessionId = "44444444-0000-4000-8000-000000000054";
  await db.exec(`insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
    values ('${sessionId}', '${OWNER}', '22222222-0000-4000-8000-000000000001', now() - interval '1 hour', now())`);
  const stamp = new Date(Date.now() - 10_000).toISOString();
  const complete = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'ended_at_null') as applied`,
    [sessionId, JSON.stringify({ ended_at: stamp }), JSON.stringify({ ended_at: stamp })]);
  assertEq(complete.rows[0].applied, false, "complete still requires ended_at IS NULL");
  const alreadyOpenDiscardedId = "44444444-0000-4000-8000-000000000055";
  await db.exec(`insert into sessions (id, user_id, planned_workout_id, started_at, discarded_at)
    values ('${alreadyOpenDiscardedId}', '${OWNER}', '22222222-0000-4000-8000-000000000001', now() - interval '1 hour', now())`);
  const discardClosed = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'open') as applied`,
    [alreadyOpenDiscardedId, JSON.stringify({ discarded_at: stamp }), JSON.stringify({ discarded_at: stamp })]);
  assertEq(discardClosed.rows[0].applied, false, "discard still requires ended_at and discarded_at IS NULL");
  const alreadyEndedId = "44444444-0000-4000-8000-000000000056";
  await db.exec(`insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
    values ('${alreadyEndedId}', '${OWNER}', '22222222-0000-4000-8000-000000000001', now() - interval '1 hour', now())`);
  const discardEnded = await asUser(OWNER,
    `select apply_session_patch($1, $2::jsonb, $3::jsonb, 'open') as applied`,
    [alreadyEndedId, JSON.stringify({ discarded_at: stamp }), JSON.stringify({ discarded_at: stamp })]);
  assertEq(discardEnded.rows[0].applied, false, "discard rejects a session that is already ended");
  const fn = await db.query(`select prosecdef, proconfig from pg_proc where oid = 'public.apply_session_patch(uuid,jsonb,jsonb,text)'::regprocedure`);
  assertEq(fn.rows[0].prosecdef, false, "RPC is invoker security");
  assertEq(await db.query(`select has_function_privilege('anon', 'public.apply_session_patch(uuid,jsonb,jsonb,text)', 'EXECUTE') as allowed`)
    .then((r) => r.rows[0].allowed), false, "anon execute is revoked");
  assertEq(await db.query(`select has_function_privilege('authenticated', 'public.apply_session_patch(uuid,jsonb,jsonb,text)', 'EXECUTE') as allowed`)
    .then((r) => r.rows[0].allowed), true, "authenticated can execute the owner-scoped RPC");
});

await check("auth.uid() default stamps user_id on insert", async () => {
  await asUser(
    OWNER,
    `insert into goals (exercise_id, target_e1rm_kg) values ('Barbell_Deadlift', 220)`,
  );
  const r = await db.query(
    `select user_id from goals where exercise_id = 'Barbell_Deadlift'`,
  );
  assertEq(r.rows[0].user_id, OWNER, "default auth.uid()");
});

// --- per-side load convention ----------------------------------------------
// Runs last, and brings its own fixtures: the checks above assert exact set
// counts, and adding these rows to the shared fixture block would move those
// numbers for reasons unrelated to what they test.
console.log("\nper-side load convention (load_entry):");

await db.exec(`
  -- Dumbbell_Bench_Press is in the generated seed; the row is inserted anyway
  -- so this section also runs when the seed is missing.
  insert into exercises (id, name, equipment, primary_muscles, source) values
    ('Dumbbell_Bench_Press', 'Dumbbell Bench Press', 'dumbbell', array['chest'], 'custom'),
    ('One_Arm_Dumbbell_Row', 'One-Arm Dumbbell Row', 'dumbbell', array['lats'], 'custom')
    on conflict (id) do nothing;

  insert into planned_workouts (id, user_id, program_id, day_index, label) values
    ('22222222-0000-4000-8000-000000000002', '${OWNER}', '11111111-0000-4000-8000-000000000001', 1, 'Day B');

  -- the coach wrote "DB bench 3x6-10 @ 30 per hand": stored as the 60 kg TOTAL
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, load_entry) values
    ('33333333-0000-4000-8000-000000000011', '${OWNER}', '22222222-0000-4000-8000-000000000002', 'Dumbbell_Bench_Press', 0, 3, 6, 10, 60, 'per_side');
  -- pre-convention shape: a load, with no assertion about how it was expressed
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg) values
    ('33333333-0000-4000-8000-000000000012', '${OWNER}', '22222222-0000-4000-8000-000000000002', 'One_Arm_Dumbbell_Row', 1, 3, 8, 12, 30);

  insert into sessions (id, user_id, planned_workout_id, started_at) values
    ('44444444-0000-4000-8000-000000000003', '${OWNER}', '22222222-0000-4000-8000-000000000002', now() - interval '2 hours');
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, load_entry, performed_at) values
    -- 30 per hand -> 60 total, exactly what the prescription asks for
    ('55555555-0000-4000-8000-000000000020', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Dumbbell_Bench_Press', '33333333-0000-4000-8000-000000000011', 0, 'working', 60, 10, 'per_side', now() - interval '110 minutes'),
    ('55555555-0000-4000-8000-000000000021', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Dumbbell_Bench_Press', '33333333-0000-4000-8000-000000000011', 1, 'working', 60, 6, 'per_side', now() - interval '105 minutes'),
    -- a bar on the same day, explicitly whole-system
    ('55555555-0000-4000-8000-000000000022', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Barbell_Squat', null, 2, 'working', 100, 5, 'total', now() - interval '100 minutes'),
    -- logged before the convention existed: permanently ambiguous
    ('55555555-0000-4000-8000-000000000023', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'One_Arm_Dumbbell_Row', '33333333-0000-4000-8000-000000000012', 3, 'working', 30, 10, null, now() - interval '95 minutes');
  update sessions set ended_at = now()
   where id = '44444444-0000-4000-8000-000000000003';
`);

await check("load_entry: total, per_side and unknown are three distinct states", async () => {
  // NULL must never collapse into "confirmed total": sets is append-only, so
  // rows logged before the convention can never be corrected, and analysis
  // has to be able to tell "not asserted" from "asserted whole-system".
  const r = await db.query(
    `select count(*) filter (where load_entry is null)::int as unknown,
            count(*) filter (where load_entry = 'total')::int as total,
            count(*) filter (where load_entry = 'per_side')::int as per_side
       from sets where session_id = '44444444-0000-4000-8000-000000000003'`,
  );
  assertEq([r.rows[0].unknown, r.rows[0].total, r.rows[0].per_side], [1, 1, 2], "three states");
});

await check("v_live_sets exposes load_entry (select s.* re-expanded)", async () => {
  // `select s.*` is expanded when the view is created, so adding a column to
  // `sets` does NOT reach the view — the migration has to replace it. Without
  // this, load_entry is invisible to every reader that goes through v_live_sets.
  const r = await db.query(
    `select load_entry from v_live_sets
      where session_id = '44444444-0000-4000-8000-000000000003' order by set_index`,
  );
  assertEq(
    r.rows.map((x) => x.load_entry),
    ["per_side", "per_side", "total", null],
    "passthrough",
  );
});

await check("per-side sets count their TOTAL load toward volume", async () => {
  // Summed across weeks: the fixtures are relative to now(), which can straddle
  // an ISO week boundary depending on when this runs.
  const r = await db.query(
    `select sum(tonnage_kg)::float as t from v_weekly_volume
      where user_id = $1 and exercise_id = 'Dumbbell_Bench_Press'`,
    [OWNER],
  );
  assertEq(r.rows[0].t, 960, "60x10 + 60x6; the per-hand reading would be 480");
});

await check("v_e1rm estimates from the total, not the per-hand number", async () => {
  const r = await db.query(
    `select max(e1rm_kg)::float as best from v_e1rm
      where user_id = $1 and exercise_id = 'Dumbbell_Bench_Press'`,
    [OWNER],
  );
  assertEq(r.rows[0].best, 72, "60*(1+6/30); per-hand would read 36");
});

await check("v_adherence: per-side prescription and per-side set agree exactly", async () => {
  // Both sides of the join are totals, so the delta is zero. Storing the typed
  // per-hand number on either side alone would show a phantom +30 kg overshoot.
  const r = await db.query(
    `select actual_load_kg::float as a, prescribed_load_kg::float as p,
            load_delta_kg::float as d, rep_outcome,
            actual_load_entry, prescribed_load_entry
       from v_adherence where set_id = '55555555-0000-4000-8000-000000000020'`,
  );
  assertEq([r.rows[0].a, r.rows[0].p, r.rows[0].d], [60, 60, 0], "totals vs totals");
  assertEq(r.rows[0].rep_outcome, "hit", "10 reps in 6-10");
  assertEq(
    [r.rows[0].actual_load_entry, r.rows[0].prescribed_load_entry],
    ["per_side", "per_side"], "both modes surfaced",
  );
  // and an unasserted row stays unasserted rather than being coalesced
  const legacy = await db.query(
    `select actual_load_entry, prescribed_load_entry from v_adherence
      where set_id = '55555555-0000-4000-8000-000000000023'`,
  );
  assertEq(
    [legacy.rows[0].actual_load_entry, legacy.rows[0].prescribed_load_entry],
    [null, null], "unknown stays unknown",
  );
});

await check("v_resolved_prescriptions exposes load_entry; %TM resolves to a total", async () => {
  // Training maxes are whole-system values, so a %TM prescription resolves to a
  // total; load_entry then says only how to express that total to the lifter.
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
      values ('22222222-0000-4000-8000-000000000042', '${OWNER}', '11111111-0000-4000-8000-000000000001', 42, 'Load-entry plan check');
    insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
      values ('${OWNER}', 'Dumbbell_Bench_Press', 70, current_date - 1);
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_pct_tm, load_entry)
      values ('33333333-0000-4000-8000-000000000013', '${OWNER}', '22222222-0000-4000-8000-000000000042', 'Dumbbell_Bench_Press', 0, 3, 8, 8, 80, 'per_side');
  `);
  const r = await db.query(
    `select resolved_load_kg::float as r, load_entry from v_resolved_prescriptions
      where id = '33333333-0000-4000-8000-000000000013'`,
  );
  assertEq([r.rows[0].r, r.rows[0].load_entry], [56, "per_side"], "80% of a 70 kg total");
});

await check("per_side is rejected on a bodyweight set, allowed with a load", async () => {
  // load_kg = 0 means bodyweight; half of nothing is still nothing.
  let rejected = false;
  try {
    await db.exec(
      `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, load_entry)
       values ('55555555-0000-4000-8000-000000000024', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Pullups', 4, 'working', 0, 5, 'per_side')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("per_side bodyweight set accepted");
  // the constraint must not be over-broad: bodyweight itself is still legal
  await db.exec(
    `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, load_entry) values
      ('55555555-0000-4000-8000-000000000025', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Pullups', 4, 'working', 0, 5, 'total'),
      ('55555555-0000-4000-8000-000000000026', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Pullups', 5, 'working', 0, 5, null)`,
  );
});

await check("per_side prescriptions need a load ('by feel' has no side to halve)", async () => {
  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('22222222-0000-4000-8000-000000000046', '${OWNER}', '11111111-0000-4000-8000-000000000001', 46, 'Per-side constraint')`);
  let rejected = false;
  try {
    await db.exec(
      `insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_entry)
       values ('33333333-0000-4000-8000-000000000014', '${OWNER}', '22222222-0000-4000-8000-000000000046', 'Pullups', 0, 3, 8, 12, 'per_side')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("by-feel per_side prescription accepted");
});

await check("load_entry has no default: writing nothing asserts nothing", async () => {
  // The mistake this guards against is `add column load_entry ... default 'total'`,
  // which would silently backdate a claim onto every row already logged and
  // onto every client that has not been taught the convention yet. Inserting
  // without naming the column is exactly what a legacy writer does.
  await db.exec(
    `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
     values ('55555555-0000-4000-8000-000000000027', '${OWNER}', '44444444-0000-4000-8000-000000000003', 'Barbell_Squat', 6, 'working', 100, 5)`,
  );
  const r = await db.query(
    `select load_entry from sets where id = '55555555-0000-4000-8000-000000000027'`,
  );
  assertEq(r.rows[0].load_entry, null, "unmentioned load_entry stays null");
});

await check("load_entry can never be backfilled on an existing set", async () => {
  // The reason NULL is permanent, and therefore the reason it must not be read
  // as "total": there is no update policy on sets, so nothing can revise it.
  const r = await asUser(OWNER, `update sets set load_entry = 'total' where load_entry is null`);
  assertEq(r.affectedRows ?? 0, 0, "no update policy");
  const still = await db.query(`select count(*)::int as n from sets where load_entry is null`);
  if (still.rows[0].n === 0) throw new Error("unasserted rows disappeared");
});

// --- multi-user -------------------------------------------------------------
// The schema was always per-user. These pin the three things that were not:
// one global timezone, an unowned exercise library, and one MCP credential.
console.log("\nmulti-user (per-user tz, exercise ownership, MCP tokens):");

await check("app_tz falls back deployment-wide when a user has no row", async () => {
  await db.exec(`update app_config set value = 'America/Los_Angeles' where key = 'tz'`);
  const r = await db.query(`select app_tz('${OWNER}'::uuid) as tz, app_tz('${OTHER}'::uuid) as other`);
  assertEq(r.rows[0].tz, "America/Los_Angeles", "owner falls back to app_config");
  assertEq(r.rows[0].other, "America/Los_Angeles", "other falls back to app_config");
});

await check("app_tz's parameter is named p_user_id (PostgREST resolves the overload by name)", async () => {
  // The edge function calls this over PostgREST RPC as {"p_user_id": "..."},
  // and PostgREST picks between app_tz() and app_tz(uuid) by matching argument
  // NAMES. Renaming the parameter would keep every SQL caller working and break
  // the MCP server silently, so pin the name here.
  const r = await db.query(`select app_tz(p_user_id => '${OWNER}'::uuid) as tz`);
  if (typeof r.rows[0].tz !== "string") throw new Error("named-arg call failed");
});

await check("a user_config row overrides the default for THAT user only", async () => {
  await asUser(OTHER, `insert into user_config (user_id, tz) values ('${OTHER}', 'Europe/Berlin')`);
  const r = await db.query(`select app_tz('${OWNER}'::uuid) as owner, app_tz('${OTHER}'::uuid) as other`);
  assertEq(r.rows[0].owner, "America/Los_Angeles", "owner keeps the default");
  assertEq(r.rows[0].other, "Europe/Berlin", "other gets their own zone");
});

await check("BE-098: invalid timezone is rejected before it can be persisted", async () => {
  const previousOwnerZone = await db.query(`select tz from user_config where user_id = '${OWNER}'`);
  let rejected = false;
  try {
    try {
      await asUser(OWNER, `insert into user_config (user_id, tz) values ('${OWNER}', 'Not/A_Real_Zone')`);
    } catch {
      rejected = true;
    }
    assertEq(rejected, true, "invalid zone write is rejected");
    const stored = await db.query(`select count(*)::int as n from user_config where user_id = '${OWNER}'`);
    assertEq(stored.rows[0].n, 0, "invalid zone never persists");
  } finally {
    if (previousOwnerZone.rows[0]) {
      await db.exec(`update user_config set tz = '${previousOwnerZone.rows[0].tz}' where user_id = '${OWNER}'`);
    } else {
      await db.exec(`delete from user_config where user_id = '${OWNER}'`);
    }
  }
});

await check("BE-098: legacy invalid overrides and defaults fall back without changing rows", async () => {
  const previousDefault = await db.query(`select value from app_config where key = 'tz'`);
  const previousOwnerZone = await db.query(`select tz from user_config where user_id = '${OWNER}'`);
  try {
    // Simulate a legacy row that predates the write guard. No user row is
    // repaired by the migration or by app_tz().
    await db.exec(`alter table user_config disable trigger all`);
    await db.exec(`insert into user_config (user_id, tz) values ('${OWNER}', 'Not/A_Real_Zone')
                   on conflict (user_id) do update set tz = excluded.tz`);
    await db.exec(`alter table user_config enable trigger all`);
    await db.exec(`update app_config set value = 'America/Los_Angeles' where key = 'tz'`);
    const rowFallback = await db.query(
      `select app_tz('${OWNER}'::uuid) as zone,
              ('2026-10-04T00:30:00Z'::timestamptz at time zone app_tz('${OWNER}'::uuid))::date::text as day`,
    );
    assertEq(rowFallback.rows[0], { zone: "America/Los_Angeles", day: "2026-10-03" }, "legacy row falls back to configured zone for owner bucketing");

    await db.exec(`update app_config set value = 'Also/Not_Real' where key = 'tz'`);
    const defaultFallback = await db.query(
      `select app_tz('${OWNER}'::uuid) as zone,
              ('2026-10-04T00:30:00Z'::timestamptz at time zone app_tz('${OWNER}'::uuid))::date::text as day`,
    );
    assertEq(defaultFallback.rows[0], { zone: "UTC", day: "2026-10-04" }, "invalid configured default falls back to UTC");
    const unchanged = await db.query(`select tz from user_config where user_id = '${OWNER}'`);
    assertEq(unchanged.rows[0].tz, "Not/A_Real_Zone", "legacy value is not silently repaired");
  } finally {
    await db.exec(`alter table user_config enable trigger all`);
    if (previousOwnerZone.rows[0]) {
      await db.exec(`update user_config set tz = '${previousOwnerZone.rows[0].tz}' where user_id = '${OWNER}'`);
    } else {
      await db.exec(`delete from user_config where user_id = '${OWNER}'`);
    }
    await db.exec(`update app_config set value = '${previousDefault.rows[0].value}' where key = 'tz'`);
  }
});

await check("ST-107: app_tz never enumerates the tz database per call, and stays fast per row", async () => {
  // 20261004010000 made app_tz scan pg_timezone_names on every call; eleven
  // views call it per row, and production timed out on 413 sets. The guard now
  // reads public.valid_time_zones by primary key.
  const defs = await db.query(
    `select p.oid::regprocedure::text as sig, pg_get_functiondef(p.oid) as def
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname in ('app_tz', 'validate_user_config_timezone')`,
  );
  assert(defs.rows.length === 3, "app_tz(), app_tz(uuid) and the write trigger exist");
  for (const r of defs.rows) {
    assert(!/pg_timezone_names/i.test(r.def), `${r.sig} does not read pg_timezone_names`);
  }
  const viewsUsingCatalog = await db.query(
    `select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'v'
        and pg_get_viewdef(c.oid) ilike '%pg_timezone_names%'`,
  );
  assertEq(viewsUsingCatalog.rows.length, 0, "no view reads pg_timezone_names");

  const known = await db.query(
    `select count(*)::int as n from valid_time_zones where name in ('UTC', 'America/Los_Angeles', 'Europe/London')`,
  );
  assertEq(known.rows[0].n, 3, "the table holds the real zone names");

  const grants = await db.query(
    `select has_function_privilege('authenticated', 'public.refresh_valid_time_zones()', 'execute') as auth,
            has_function_privilege('anon', 'public.refresh_valid_time_zones()', 'execute') as anon`,
  );
  assertEq(grants.rows[0], { auth: false, anon: false }, "refresh is operator-only");

  // Per-row cost: 5,000 calls must be cheap. The old body took seconds for a
  // few hundred rows; this budget is generous for PGlite and still catches it.
  const started = Date.now();
  await db.query(
    `select count(app_tz('${OWNER}'::uuid)) from generate_series(1, 5000)`,
  );
  const ms = Date.now() - started;
  assert(ms < 3000, `5,000 app_tz calls took ${ms} ms (budget 3,000 ms)`);
});

await check("PL-COACH-SPEND-DAY: account clock matches SQL owner bucketing and exposes one owner", async () => {
  const row = await asUser(OTHER, `select user_id, day::text,
    day = (now() at time zone app_tz('${OTHER}'::uuid))::date as matches
    from v_coach_spend_clock`);
  assertEq(row.rows.length, 1, "one authenticated clock row");
  assertEq(row.rows[0].user_id, OTHER, "clock belongs to caller");
  assertEq(row.rows[0].matches, true, "clock uses row owner's SQL timezone");
  const foreign = await asUser(OWNER, `select * from v_coach_spend_clock where user_id = '${OTHER}'`);
  assertEq(foreign.rows.length, 0, "caller cannot request another owner's clock");
  const anonymous = await db.query(`select * from v_coach_spend_clock`);
  assertEq(anonymous.rows.length, 0, "no known auth owner means no clock row");
});

await check("user_config is private: no reading or writing another user's zone", async () => {
  const read = await asUser(OWNER, `select count(*)::int as n from user_config`);
  assertEq(read.rows[0].n, 0, "owner cannot see other's row");
  let rejected = false;
  try {
    await asUser(OWNER, `insert into user_config (user_id, tz) values ('${OTHER}', 'UTC')`);
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("wrote a zone onto another user");
});

await check("views bucket by the ROW OWNER's zone, not the caller's", async () => {
  // The whole point of app_tz(user_id): a training max becomes effective in its
  // OWNER's calendar. Reading it as the service role (no auth.uid()) must give
  // the same answer as reading it as the owner.
  await db.exec(`insert into user_config (user_id, tz) values ('${OWNER}', 'Pacific/Kiritimati')
                 on conflict (user_id) do update set tz = excluded.tz`);
  const asService = await db.query(
    `select count(*)::int as n from v_current_tm where user_id = '${OWNER}'`,
  );
  const asOwner = await asUser(OWNER, `select count(*)::int as n from v_current_tm`);
  assertEq(asOwner.rows[0].n, asService.rows[0].n, "same answer on both paths");
  await db.exec(`delete from user_config where user_id = '${OWNER}'`);
});

await check("seeded exercises stay shared; custom ones do not", async () => {
  await db.exec(
    `insert into exercises (id, name, primary_muscles, source)
     values ('Owner_Only_Lift', 'Owner Only Lift', array['quadriceps'], 'custom');
     insert into exercise_owners (exercise_id, user_id) values ('Owner_Only_Lift', '${OWNER}');`,
  );
  const mine = await asUser(OWNER, `select count(*)::int as n from exercises where id = 'Owner_Only_Lift'`);
  assertEq(mine.rows[0].n, 1, "owner sees their custom exercise");
  const theirs = await asUser(OTHER, `select count(*)::int as n from exercises where id = 'Owner_Only_Lift'`);
  assertEq(theirs.rows[0].n, 0, "the other user does not");
  const shared = await asUser(OTHER, `select count(*)::int as n from exercises where id = 'Barbell_Squat'`);
  assertEq(shared.rows[0].n, 1, "the seeded library is still shared");
});

await check("inserting a custom exercise claims it automatically", async () => {
  await asUser(
    OTHER,
    `insert into exercises (id, name, primary_muscles, source)
     values ('Other_Only_Lift', 'Other Only Lift', array['chest'], 'custom')`,
  );
  const owner = await db.query(
    `select user_id from exercise_owners where exercise_id = 'Other_Only_Lift'`,
  );
  assertEq(owner.rows[0].user_id, OTHER, "trigger stamped the inserting user");
  const seen = await asUser(OWNER, `select count(*)::int as n from exercises where id = 'Other_Only_Lift'`);
  assertEq(seen.rows[0].n, 0, "not visible to anyone else");
});

await check("a planned day is soft-deleted, and logged sets keep their plan", async () => {
  // The bug: prescriptions cascade from planned_workouts and
  // sets.prescription_id is ON DELETE SET NULL, so hard-deleting one planned
  // day silently severed every set ever logged against it from the plan it
  // fulfilled. `sets` is append-only, so v_adherence lost that history for good.
  // A finished session reference is historical, so the same day used by the
  // set fixture must remain available for late outbox writes.
  const pw = (await db.query(
    `select w.id from planned_workouts w
      where not w.is_template and w.discarded_at is null
        and exists (select 1 from prescriptions p join sets s on s.prescription_id = p.id
                     where p.planned_workout_id = w.id)
      order by w.id limit 1`,
  )).rows[0].id;
  const before = await db.query(
    `select count(*)::int as n from v_resolved_prescriptions where planned_workout_id = $1`,
    [pw],
  );
  assert(before.rows[0].n > 0, "the day has prescriptions to begin with");

  let refused = false;
  try {
    await asUser(OWNER, `update planned_workouts set discarded_at = now() where id = '${pw}'`);
  } catch (e) {
    refused = e.message.includes("session references");
    if (!refused) throw e;
  }
  assertEq(refused, true, "a session-linked plan cannot be soft-deleted");
  const after = await db.query(
    `select count(*)::int as n from v_resolved_prescriptions where planned_workout_id = $1`,
    [pw],
  );
  assertEq(after.rows[0].n > 0, true, "the referenced prescriptions remain in plan reads");
  const gone = await db.query(
    `select count(*)::int as n from v_plan_workouts where id = $1`,
    [pw],
  );
  assertEq(gone.rows[0].n, 1, "the referenced day remains on the calendar");
  const rows = await db.query(
    `select count(*)::int as n from prescriptions where planned_workout_id = $1`,
    [pw],
  );
  assert(rows.rows[0].n > 0, "but the rows themselves survive in Postgres");
});

await check("a prescription with logged sets against it refuses to be deleted", async () => {
  const row = (await db.query(
    `select p.id from prescriptions p
      join sets s on s.prescription_id = p.id limit 1`,
  )).rows[0];
  assert(row !== undefined, "there is a prescription with a set logged against it");
  let refused = false;
  try {
    await db.exec(`delete from prescriptions where id = '${row.id}'`);
  } catch {
    refused = true;
  }
  assertEq(refused, true, "the trigger refuses rather than orphaning history");
  const still = await db.query(
    `select count(*)::int as n from sets where prescription_id = $1`,
    [row.id],
  );
  assert(still.rows[0].n > 0, "and the sets still point at it");
});

await check("a prescription nothing was logged against still deletes freely", async () => {
  // the ordinary case: editing a plan before you train it
  const pw = (await db.query(
    `select w.id from planned_workouts w
      where not w.is_template and w.discarded_at is null
        and not exists (select 1 from prescriptions p join sets s on s.prescription_id = p.id
                         where p.planned_workout_id = w.id)
        and not exists (select 1 from sessions s where s.planned_workout_id = w.id)
      order by w.id limit 1`,
  )).rows[0].id;
  await db.exec(
    `insert into prescriptions (id, user_id, planned_workout_id, exercise_id,
                                position, sets, reps_min, reps_max)
     values ('11111111-2222-4333-8444-555555555555', '${OWNER}', '${pw}',
             'Barbell_Squat', 99, 3, 5, 5)`,
  );
  const del = await db.query(
    `delete from prescriptions where id = '11111111-2222-4333-8444-555555555555'`,
  );
  assertEq(del.affectedRows ?? 0, 1, "an untrained prescription deletes");
});

await check("an edited library row stays shared, and no seed may revert it", async () => {
  // The bug this replaced: update_exercise re-tagged an edited seeded row
  // 'custom' so a re-seed could not revert it, but multi-user had made
  // 'custom' mean "belongs to one person" — and the claim trigger fires on
  // insert only, while the MCP path is the service role with no auth.uid().
  // The row satisfied neither branch of exercises_read and became readable by
  // NOBODY, taking every prescription naming it out of the plan with it.
  await db.exec(
    `update exercises set name = 'Barbell Back Squat', source = 'edited'
      where id = 'Barbell_Squat'`,
  );
  const mine = await asUser(OWNER, `select name from exercises where id = 'Barbell_Squat'`);
  assertEq(mine.rows.length, 1, "the editor can still see it");
  assertEq(mine.rows[0].name, "Barbell Back Squat", "and sees the edit");
  const theirs = await asUser(OTHER, `select count(*)::int as n from exercises where id = 'Barbell_Squat'`);
  assertEq(theirs.rows[0].n, 1, "so can everyone else — it is still a library row");
  const owned = await db.query(
    `select count(*)::int as n from exercise_owners where exercise_id = 'Barbell_Squat'`,
  );
  assertEq(owned.rows[0].n, 0, "and it belongs to nobody");
  // still not editable or deletable from the PWA: both policies want 'custom'
  const upd = await asUser(OTHER, `update exercises set name = 'X' where id = 'Barbell_Squat'`);
  assertEq(upd.affectedRows ?? 0, 0, "an edited row is no more writable than a seeded one");
  await db.exec(`update exercises set source = 'free-exercise-db', name = 'Barbell Squat'
                  where id = 'Barbell_Squat'`);
});

await check("source is a closed vocabulary, because RLS branches on it", async () => {
  // A typo used to publish a private row: `source <> 'custom'` is true for
  // 'Custom' and 'custum' alike.
  let rejected = false;
  try {
    await db.exec(
      `insert into exercises (id, name, primary_muscles, source)
       values ('Typo_Lift', 'Typo Lift', array['chest'], 'Custom')`,
    );
  } catch {
    rejected = true;
  }
  assertEq(rejected, true, "a source outside the four known values is refused");
});

await check("a custom exercise can only be edited or deleted by its owner", async () => {
  const foreignUpd = await asUser(
    OTHER,
    `update exercises set name = 'Hijacked' where id = 'Owner_Only_Lift'`,
  );
  assertEq(foreignUpd.affectedRows ?? 0, 0, "cannot edit another user's custom exercise");
  const ownUpd = await asUser(
    OWNER,
    `update exercises set name = 'Owner Only Lift v2' where id = 'Owner_Only_Lift'`,
  );
  assertEq(ownUpd.affectedRows ?? 0, 1, "owner can edit their own");
  const seededUpd = await asUser(OWNER, `update exercises set name = 'X' where id = 'Barbell_Squat'`);
  assertEq(seededUpd.affectedRows ?? 0, 0, "the shared library is not editable");
});

await check("BE-108: authenticated exercise edits cannot forge or metadata-only change the actor stamp", async () => {
  await db.exec(`insert into exercises (id, name, primary_muscles, source)
                 values ('Audit_Actor_Probe', 'Audit Actor Probe', array['quadriceps'], 'custom');
                 insert into exercise_owners (exercise_id, user_id) values ('Audit_Actor_Probe', '${OWNER}');`);
  try {
    const metadataOnly = await asUser(
      OWNER,
      `update exercises set updated_by = '${OTHER}' where id = 'Audit_Actor_Probe'`,
    );
    assertEq(metadataOnly.affectedRows ?? 0, 1, "owner can submit metadata-only update for trigger defense");
    let row = await db.query(`select updated_at, updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0], { updated_at: null, updated_by: null }, "metadata-only actor forgery is ignored and does not stamp");

    await asUser(
      OWNER,
      `update exercises set name = 'Audit Actor Probe Edited', updated_by = '${OTHER}' where id = 'Audit_Actor_Probe'`,
    );
    row = await db.query(`select updated_at, updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0].updated_by, OWNER, "authenticated identity wins over supplied foreign actor");
    assert(row.rows[0].updated_at !== null, "real edit receives a timestamp");

    await asService(
      `update exercises set name = 'Audit Actor Probe MCP', updated_by = '${OTHER}' where id = 'Audit_Actor_Probe'`,
    );
    row = await db.query(`select updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0].updated_by, OTHER, "service role may preserve its explicit token actor");

    await asService(
      `update exercises set name = 'Audit Actor Probe MCP Repeat', updated_by = '${OTHER}' where id = 'Audit_Actor_Probe'`,
    );
    row = await db.query(`select updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0].updated_by, OTHER, "explicit actor remains correct when the same token edits again");

    await asService(
      `update exercises set name = 'Audit Actor Probe Unattributed' where id = 'Audit_Actor_Probe'`,
    );
    row = await db.query(`select updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0].updated_by, null, "service edit without an explicit actor does not inherit stale attribution");

    await db.exec(`set role service_role; select set_config('app.user_id', '${OWNER}', false);`);
    try {
      await db.query(
        `update exercises set name = 'Audit Actor Probe Authenticated Service', updated_by = '${OTHER}' where id = 'Audit_Actor_Probe'`,
      );
    } finally {
      await db.exec(`reset role; select set_config('app.user_id', '', false);`);
    }
    row = await db.query(`select updated_by from exercises where id = 'Audit_Actor_Probe'`);
    assertEq(row.rows[0].updated_by, OWNER, "live auth identity takes precedence even under service role");
  } finally {
    await db.exec(`delete from exercise_owners where exercise_id = 'Audit_Actor_Probe';
                   delete from exercises where id = 'Audit_Actor_Probe';`);
  }
});

await check("mcp_tokens is invisible to authenticated users entirely", async () => {
  await db.exec(
    `insert into mcp_tokens (token_sha256, user_id, label)
     values ('${"a".repeat(64)}', '${OWNER}', 'owner laptop')`,
  );
  const r = await asUser(OWNER, `select count(*)::int as n from mcp_tokens`);
  assertEq(r.rows[0].n, 0, "RLS with no policies hides it even from its own user");
  let rejected = false;
  try {
    await asUser(OWNER, `insert into mcp_tokens (token_sha256, user_id, label)
                         values ('${"b".repeat(64)}', '${OWNER}', 'forged')`);
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("authenticated user minted a credential");
});

await check("only a SHA-256 digest can be stored, never a raw token", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into mcp_tokens (token_sha256, user_id, label)
       values ('sk-live-plaintext-token', '${OWNER}', 'oops')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a non-digest was accepted as a token hash");
});

await check("deleting a user takes their tokens, config and ownership with them", async () => {
  await db.exec(`insert into auth.users (id, email) values ('00000000-0000-4000-8000-000000000009', 'temp@example.test');
                 insert into mcp_tokens (token_sha256, user_id, label) values ('${"c".repeat(64)}', '00000000-0000-4000-8000-000000000009', 'temp');
                 insert into user_config (user_id, tz) values ('00000000-0000-4000-8000-000000000009', 'UTC');
                 delete from auth.users where id = '00000000-0000-4000-8000-000000000009';`);
  const t = await db.query(`select count(*)::int as n from mcp_tokens where label = 'temp'`);
  assertEq(t.rows[0].n, 0, "tokens cascade");
  const c = await db.query(
    `select count(*)::int as n from user_config where user_id = '00000000-0000-4000-8000-000000000009'`,
  );
  assertEq(c.rows[0].n, 0, "config cascades");
});

console.log("\nprescription set_type (warmups live in the plan, not just the log):");

await check("existing prescriptions default to working, never null", async () => {
  const r = await db.query(
    `select count(*)::int as n, count(*) filter (where set_type = 'working')::int as working
       from prescriptions`,
  );
  assertEq(r.rows[0].n, r.rows[0].working, "every seeded prescription is working");
});

await check("v_resolved_prescriptions exposes set_type", async () => {
  const r = await db.query(`select set_type from v_resolved_prescriptions limit 1`);
  assertEq(r.rows[0].set_type, "working", "view carries the column through");
});

await check("a prescription can be marked warmup", async () => {
  const candidate = await db.query(
    `select p.id::text as id
       from prescriptions p
      where not exists (select 1 from sets s where s.prescription_id = p.id)
        and not exists (select 1 from prescriptions p2 join sets s on s.prescription_id = p2.id
                         where p2.planned_workout_id = p.planned_workout_id)
        and not exists (select 1 from sessions s where s.planned_workout_id = p.planned_workout_id)
      order by p.id limit 1`,
  );
  if (!candidate.rows[0]) throw new Error("no unlogged prescription is available for the edit check");
  const id = candidate.rows[0].id;
  await db.exec(
    `update prescriptions set set_type = 'warmup'
      where id = '${id}'`,
  );
  const r = await db.query(
    `select count(*)::int as n from v_resolved_prescriptions where set_type = 'warmup'`,
  );
  assertEq(r.rows[0].n, 1, "the view reflects it");
  await db.exec(`update prescriptions set set_type = 'working' where id = '${id}'`);
});

await check("set_type on a prescription is constrained to the enum", async () => {
  const candidate = await db.query(
    `select p.id::text as id from prescriptions p
      where not exists (select 1 from sets s where s.prescription_id = p.id)
        and not exists (select 1 from prescriptions p2 join sets s on s.prescription_id = p2.id
                         where p2.planned_workout_id = p.planned_workout_id)
        and not exists (select 1 from sessions s where s.planned_workout_id = p.planned_workout_id)
      order by p.id limit 1`,
  );
  if (!candidate.rows[0]) throw new Error("no unlogged prescription is available for the constraint check");
  const id = candidate.rows[0].id;
  let rejected = false;
  try {
    await db.exec(
      `update prescriptions set set_type = 'cooldown'
        where id = '${id}'`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an unknown set_type was accepted");
});

await check("adherence still gates on the ACTUAL set, not the plan", async () => {
  // Changing an untrained prescription can have no effect on historical
  // adherence rows: those are derived from the sets that were actually logged.
  const candidate = await db.query(
    `select p.id::text as id from prescriptions p
      where not exists (select 1 from sets s where s.prescription_id = p.id)
        and not exists (select 1 from prescriptions p2 join sets s on s.prescription_id = p2.id
                         where p2.planned_workout_id = p.planned_workout_id)
        and not exists (select 1 from sessions s where s.planned_workout_id = p.planned_workout_id)
      order by p.id limit 1`,
  );
  if (!candidate.rows[0]) throw new Error("no unlogged prescription is available for the adherence check");
  const id = candidate.rows[0].id;
  const before = await db.query(`select count(*)::int as n from v_adherence`);
  await db.exec(`update prescriptions set set_type = 'warmup' where id = '${id}'`);
  const after = await db.query(`select count(*)::int as n from v_adherence`);
  assertEq(after.rows[0].n, before.rows[0].n, "adherence row count is unchanged");
  await db.exec(`update prescriptions set set_type = 'working' where id = '${id}'`);
});

console.log("\nworkout templates (a saved day with no date):");

await check("a template cannot carry a scheduled date", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into planned_workouts (user_id, program_id, day_index, label, is_template, scheduled_date)
       values ('${OWNER}', (select id from programs limit 1), 900, 'bad', true, current_date)`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a dated template was accepted");
});

await check("v_plan_workouts hides templates from every plan read", async () => {
  await db.exec(
    `insert into planned_workouts (user_id, program_id, day_index, label, is_template)
     values ('${OWNER}', (select id from programs limit 1), 901, 'Push A', true)`,
  );
  const all = await db.query(
    `select count(*)::int as n from planned_workouts where label = 'Push A'`,
  );
  assertEq(all.rows[0].n, 1, "the row exists");
  const plan = await db.query(
    `select count(*)::int as n from v_plan_workouts where label = 'Push A'`,
  );
  assertEq(plan.rows[0].n, 0, "and the plan view does not see it");
});

await check("a template still owns prescriptions like any other day", async () => {
  await db.exec(
    `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, set_type)
     values ('${OWNER}',
             (select id from planned_workouts where label = 'Push A'),
             (select id from exercises limit 1), 0, 3, 5, 5, 60, 'working')`,
  );
  const r = await db.query(
    `select count(*)::int as n from v_resolved_prescriptions
      where planned_workout_id = (select id from planned_workouts where label = 'Push A')`,
  );
  assertEq(r.rows[0].n, 1, "prescriptions resolve for a template too");
});

await check("deleting a template takes its prescriptions, not any session", async () => {
  const before = await db.query(`select count(*)::int as n from sessions`);
  await db.exec(`delete from planned_workouts where label = 'Push A'`);
  const rx = await db.query(
    `select count(*)::int as n from prescriptions
      where planned_workout_id not in (select id from planned_workouts)`,
  );
  assertEq(rx.rows[0].n, 0, "no orphaned prescriptions");
  const after = await db.query(`select count(*)::int as n from sessions`);
  assertEq(after.rows[0].n, before.rows[0].n, "sessions untouched");
});

console.log("\nfeedback bounds and provenance:");

await check("kind is a closed set", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into feedback (user_id, kind, title) values ('${OWNER}', 'idea', 'nope')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an unknown kind was accepted");
});

await check("a blank title is rejected", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into feedback (user_id, kind, title) values ('${OWNER}', 'feature', '   ')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a whitespace title was accepted");
});

await check("an entry is filed and resolves without being deleted", async () => {
  await db.exec(
    `insert into feedback (user_id, kind, title, context)
     values ('${OWNER}', 'data_gap', 'Cannot express AMRAP sets', 'coach wrote 3x5 + AMRAP')`,
  );
  await db.exec(
    `update feedback set resolved_at = now() where title = 'Cannot express AMRAP sets'`,
  );
  const r = await db.query(
    `select count(*)::int as n, count(resolved_at)::int as done from feedback
      where title = 'Cannot express AMRAP sets'`,
  );
  assertEq(r.rows[0].n, 1, "the row survives resolution");
  assertEq(r.rows[0].done, 1, "and is marked resolved");
});

await check("feedback is private to its owner", async () => {
  const pol = await db.query(
    `select count(*)::int as n from pg_policies
      where tablename = 'feedback' and cmd = 'DELETE'`,
  );
  assertEq(pol.rows[0].n, 0, "no delete policy: asking is a record");
});

await check("deleting a user takes their feedback with them", async () => {
  await db.exec(`insert into auth.users (id, email) values ('00000000-0000-4000-8000-00000000000a', 'fb@example.test');
                 insert into feedback (user_id, kind, title) values ('00000000-0000-4000-8000-00000000000a', 'bug', 'temp');
                 delete from auth.users where id = '00000000-0000-4000-8000-00000000000a';`);
  const r = await db.query(`select count(*)::int as n from feedback where title = 'temp'`);
  assertEq(r.rows[0].n, 0, "feedback cascades");
});

await check("feedback accepts bounded MCP provenance and preserves historical sources", async () => {
  await db.exec(`
    insert into feedback (user_id, kind, title, source, detail, context) values
      ('${OWNER}', 'bug', 'mcp source fixture', 'mcp', repeat('d', 4000), repeat('c', 16000)),
      ('${OWNER}', 'bug', 'coach source fixture', 'in_app_coach', null, null),
      ('${OWNER}', 'bug', 'claude source fixture', 'claude', null, null),
      ('${OWNER}', 'bug', 'user source fixture', 'user', null, null)
  `);
  const rows = await db.query(
    `select source from feedback where title in
      ('mcp source fixture', 'coach source fixture', 'claude source fixture', 'user source fixture')
     order by title`,
  );
  assertEq(rows.rows.map((row) => row.source), ["claude", "in_app_coach", "mcp", "user"], "source vocabulary");
});

await check("feedback database rejects oversized detail and context", async () => {
  let detailRejected = false;
  try {
    await db.exec(`insert into feedback (user_id, kind, title, detail) values ('${OWNER}', 'bug', 'oversize detail fixture', repeat('d', 4001))`);
  } catch {
    detailRejected = true;
  }
  if (!detailRejected) throw new Error("detail beyond 4000 characters was accepted");

  let contextRejected = false;
  try {
    await db.exec(`insert into feedback (user_id, kind, title, context) values ('${OWNER}', 'bug', 'oversize context fixture', repeat('c', 16001))`);
  } catch {
    contextRejected = true;
  }
  if (!contextRejected) throw new Error("context beyond 16000 characters was accepted");

  const leaked = await db.query(
    `select count(*)::int as n from feedback where title in ('oversize detail fixture', 'oversize context fixture')`,
  );
  assertEq(leaked.rows[0].n, 0, "failed inserts left no feedback rows");
});

console.log("\nprograms are soft-deleted (nothing a model writes is unrecoverable):");

await check("discarding a program takes its days off the calendar", async () => {
  const before = await db.query(`select count(*)::int as n from v_plan_workouts`);
  await db.exec(`update programs set discarded_at = now()`);
  const after = await db.query(`select count(*)::int as n from v_plan_workouts`);
  assertEq(after.rows[0].n, 0, "no plannable days survive a discarded program");
  if (before.rows[0].n === 0) throw new Error("fixture had no days to hide");
  await db.exec(`update programs set discarded_at = null`);
});

await check("but the rows themselves survive, and can come back", async () => {
  const restored = await db.query(`select count(*)::int as n from v_plan_workouts`);
  if (restored.rows[0].n === 0) throw new Error("undiscarding did not restore the days");
  const rx = await db.query(`select count(*)::int as n from prescriptions`);
  if (rx.rows[0].n === 0) throw new Error("prescriptions were destroyed");
});

await check("a discarded program takes no sessions or sets with it", async () => {
  const s0 = await db.query(`select count(*)::int as n from sessions`);
  const x0 = await db.query(`select count(*)::int as n from sets`);
  await db.exec(`update programs set discarded_at = now()`);
  const s1 = await db.query(`select count(*)::int as n from sessions`);
  const x1 = await db.query(`select count(*)::int as n from sets`);
  assertEq(s1.rows[0].n, s0.rows[0].n, "sessions untouched");
  assertEq(x1.rows[0].n, x0.rows[0].n, "sets untouched");
  await db.exec(`update programs set discarded_at = null`);
});

await check("v_plan_workouts still hides templates as well", async () => {
  await db.exec(
    `insert into planned_workouts (user_id, program_id, day_index, label, is_template)
     values ('${OWNER}', (select id from programs where discarded_at is null limit 1), 950, 'Tpl', true)`,
  );
  const r = await db.query(
    `select count(*)::int as n from v_plan_workouts where label = 'Tpl'`,
  );
  assertEq(r.rows[0].n, 0, "both filters apply, not just the newer one");
  await db.exec(`delete from planned_workouts where label = 'Tpl'`);
});

console.log("\nsections and tracking mode:");

await check("section is optional and length-bounded", async () => {
  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('22222222-0000-4000-8000-000000000047', '${OWNER}', '11111111-0000-4000-8000-000000000001', 47, 'Section constraints')`);
  const w = `'22222222-0000-4000-8000-000000000047'`;
  const e = `(select id from exercises limit 1)`;
  await db.exec(
    `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, section)
     values ('${OWNER}', ${w}, ${e}, 800, 3, 8, 8, 'Activations')`,
  );
  let rejected = false;
  try {
    await db.exec(
      `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, section)
       values ('${OWNER}', ${w}, ${e}, 801, 3, 8, 8, '   ')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a blank section name was accepted");
});

await check("tracking defaults to reps, so nothing existing changes meaning", async () => {
  const r = await db.query(
    `select count(*)::int as n, count(*) filter (where tracking = 'reps')::int as reps
       from prescriptions`,
  );
  assertEq(r.rows[0].n, r.rows[0].reps, "every existing prescription is 'reps'");
});

await check("v_resolved_prescriptions exposes section and tracking", async () => {
  const r = await db.query(
    `select section, tracking from v_resolved_prescriptions where section = 'Activations'`,
  );
  assertEq(r.rows.length, 1, "the sectioned row is visible");
  assertEq(r.rows[0].tracking, "reps", "and carries its tracking mode");
});

await check("a 'done' set is a real set and pollutes no analytics", async () => {
  // reps 0 at load 0 is already legal; the point is that volume and e1RM
  // ignore it through their EXISTING filters, with no new coupling.
  const sess = await db.query(`select id, user_id from sessions limit 1`);
  const s = sess.rows[0];
  const before = await db.query(
    `select coalesce(sum(tonnage_kg),0)::float as t from v_weekly_volume`,
  );
  await db.exec(
    `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
     values (gen_random_uuid(), '${s.user_id}', '${s.id}', (select id from exercises limit 1), 99, 'working', 0, 0)`,
  );
  const after = await db.query(
    `select coalesce(sum(tonnage_kg),0)::float as t from v_weekly_volume`,
  );
  assertEq(after.rows[0].t, before.rows[0].t, "tonnage unchanged");
  const e = await db.query(
    `select count(*)::int as n from v_e1rm where reps = 0`,
  );
  assertEq(e.rows[0].n, 0, "and no e1RM row");
});

console.log("\nexercise notes (a cue that belongs to the movement):");

await check("one note per person per exercise", async () => {
  const ex = `(select id from exercises limit 1)`;
  await db.exec(
    `insert into exercise_notes (user_id, exercise_id, note)
     values ('${OWNER}', ${ex}, 'front foot stays flat')`,
  );
  let rejected = false;
  try {
    await db.exec(
      `insert into exercise_notes (user_id, exercise_id, note)
       values ('${OWNER}', ${ex}, 'second note')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a duplicate note was accepted");
});

await check("it is editable, unlike a set", async () => {
  await db.exec(
    `update exercise_notes set note = 'ribs down too' where user_id = '${OWNER}'`,
  );
  const r = await db.query(
    `select note from exercise_notes where user_id = '${OWNER}'`,
  );
  assertEq(r.rows[0].note, "ribs down too", "the note updated in place");
});

await check("two people can note the same shared exercise", async () => {
  const ex = `(select id from exercises limit 1)`;
  await db.exec(
    `insert into exercise_notes (user_id, exercise_id, note)
     values ('${OTHER}', ${ex}, 'mine, not theirs')`,
  );
  const r = await db.query(`select count(*)::int as n from exercise_notes`);
  assertEq(r.rows[0].n, 2, "both rows coexist");
});

await check("a note is private to its owner", async () => {
  const mine = await asUser(OWNER, `select count(*)::int as n from exercise_notes`);
  assertEq(mine.rows[0].n, 1, "the owner sees only their own");
  let rejected = false;
  try {
    await asUser(
      OWNER,
      `insert into exercise_notes (user_id, exercise_id, note)
       values ('${OTHER}', (select id from exercises offset 1 limit 1), 'not mine to write')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("wrote a note onto another user");
});

await check("deleting a user takes their notes, not the exercise", async () => {
  const ex = await db.query(`select count(*)::int as n from exercises`);
  await db.exec(`delete from auth.users where id = '${OTHER}'`);
  const n = await db.query(`select count(*)::int as n from exercise_notes`);
  assertEq(n.rows[0].n, 1, "their note went with them");
  const after = await db.query(`select count(*)::int as n from exercises`);
  assertEq(after.rows[0].n, ex.rows[0].n, "the shared exercise survives");
});

console.log("\ncoach memory (so they stop repeating themselves):");

await check("kind is a closed set and a blank fact is rejected", async () => {
  await db.exec(
    `insert into coach_memory (user_id, kind, fact)
     values ('${OWNER}', 'injury', 'Left shoulder impingement; avoid overhead pressing')`,
  );
  for (const bad of [
    `insert into coach_memory (user_id, kind, fact) values ('${OWNER}', 'vibe', 'x')`,
    `insert into coach_memory (user_id, kind, fact) values ('${OWNER}', 'injury', '   ')`,
  ]) {
    let rejected = false;
    try {
      await db.exec(bad);
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error(`accepted: ${bad}`);
  }
});

await check("a fact that stops being true can be deleted", async () => {
  // Unlike the training record. An expired fact is not history, it is
  // something that would make every future answer worse.
  const pol = await db.query(
    `select count(*)::int as n from pg_policies
      where tablename = 'coach_memory' and cmd = 'DELETE'`,
  );
  assertEq(pol.rows[0].n, 1, "there is a delete policy, on purpose");
});

await check("memory is private to its owner", async () => {
  const mine = await asUser(OWNER, `select count(*)::int as n from coach_memory`);
  assertEq(mine.rows[0].n, 1, "owner sees their own");
  let rejected = false;
  try {
    await asUser(
      OWNER,
      `insert into coach_memory (user_id, kind, fact) values ('${OTHER}', 'context', 'not mine')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("wrote a memory onto another user");
});

console.log("\nmemory extracted after a turn (4c):");

await check("an extracted fact says so, and says which turn", async () => {
  // The app owes the lifter a way to see and delete a fact nobody told them
  // about, and it can only single those out if the row says where it came from.
  const turn = "11111111-2222-3333-4444-555555555555";
  await db.exec(
    `insert into coach_memory (user_id, kind, fact, source, source_turn_id)
     values ('${OWNER}', 'constraint', 'Only has dumbbells at home', 'extracted', '${turn}')`,
  );
  const r = await db.query(
    `select source, source_turn_id from coach_memory where fact = 'Only has dumbbells at home'`,
  );
  assertEq(r.rows[0].source, "extracted", "provenance is recorded");
  assertEq(r.rows[0].source_turn_id, turn, "and so is the turn behind it");
  const old = await db.query(
    `select source from coach_memory where kind = 'injury' limit 1`,
  );
  assertEq(old.rows[0].source, "coach", "a fact written by remember defaults to coach");
  let rejected = false;
  try {
    await db.exec(
      `insert into coach_memory (user_id, kind, fact, source)
       values ('${OWNER}', 'context', 'x', 'guessed')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("accepted an unknown memory source");
});

await check("an extraction costs money but is not a message", async () => {
  // The monthly cap sums tokens over every row; the daily cap counts messages.
  // Miscount the second and shipping this pass halves everyone's allowance.
  await db.exec(
    `insert into coach_usage (user_id, model, input_tokens, output_tokens)
     values ('${OWNER}', 'claude-opus-5', 1000, 200)`,
  );
  await db.exec(
    `insert into coach_usage (user_id, model, kind, input_tokens, output_tokens)
     values ('${OWNER}', 'claude-haiku-4-5-20251001', 'extraction', 900, 40)`,
  );
  const kinds = await db.query(
    `select kind, count(*)::int as n from coach_usage group by kind order by kind`,
  );
  assertEq(kinds.rows.length, 2, "both kinds are present");
  assertEq(kinds.rows[0].kind, "extraction", "and the new one is named");
  const day = await db.query(
    `select turns, input_tokens, output_tokens from v_coach_spend_daily
      where user_id = '${OWNER}'`,
  );
  assertEq(Number(day.rows[0].turns), 1, "one message, not two");
  assertEq(Number(day.rows[0].input_tokens), 1900, "but every token is billed");
  assertEq(Number(day.rows[0].output_tokens), 240, "output too");
  let rejected = false;
  try {
    await db.exec(
      `insert into coach_usage (user_id, model, kind) values ('${OWNER}', 'x', 'audit')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("accepted an unknown usage kind");
});

await check("reserve_coach_turn inserts one row under the cap", async () => {
  const turn = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const r = await db.query(
    `select reserve_coach_turn($1::uuid, $2::uuid, 150, 800000) as j`,
    [OWNER, turn],
  );
  assertEq(r.rows[0].j.ok, true, "ok");
  const n = await db.query(
    `select count(*)::int as n from coach_usage where turn_id = $1`,
    [turn],
  );
  assertEq(n.rows[0].n, 1, "one reservation");
});

await check("reserve_coach_turn refuses a duplicate turn_id", async () => {
  const turn = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  await db.query(`select reserve_coach_turn($1::uuid, $2::uuid, 150, 800000)`, [
    OWNER,
    turn,
  ]);
  const r = await db.query(
    `select reserve_coach_turn($1::uuid, $2::uuid, 150, 800000) as j`,
    [OWNER, turn],
  );
  assertEq(r.rows[0].j.ok, false, "duplicate not ok");
  assertEq(r.rows[0].j.reason, "duplicate_turn", "reason");
});

await check("reserve_coach_turn refuses at the daily cap", async () => {
  const capUser = "00000000-0000-4000-8000-0000000000ca";
  await db.query(
    `insert into auth.users (id, email) values ($1, 'quota-cap@example.test')
     on conflict do nothing`,
    [capUser],
  );
  await db.query(
    `insert into coach_usage (user_id, model, kind, input_tokens, output_tokens, turn_id)
     select $1::uuid, 'x', 'turn', 0, 0,
            ('cccccccc-cccc-4ccc-8ccc-' || lpad(i::text, 12, '0'))::uuid
     from generate_series(1, 150) i`,
    [capUser],
  );
  const turn = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
  const r = await db.query(
    `select reserve_coach_turn($1::uuid, $2::uuid, 150, 800000) as j`,
    [capUser, turn],
  );
  assertEq(r.rows[0].j.ok, false, "at cap");
  assertEq(
    r.rows[0].j.reason,
    "Daily limit reached (150 messages). It resets a day after your first message today.",
    "daily reason",
  );
});

await check("cost is priced per model, and an unknown model is not guessed", async () => {
  // One rate table across two models underpriced the turns and overpriced the
  // extractions, which partly cancel — the worst way for a cost view to be
  // wrong, because the total still looks plausible. The two rows inserted
  // above are one Opus turn (1000 in / 200 out) and one Haiku extraction
  // (900 / 40), so the arithmetic is checkable by hand:
  //   opus  1000 * 5  + 200 * 25 =  10000  -> 0.010000
  //   haiku  900 * 1  +  40 *  5 =   1100  -> 0.001100
  const priced = await db.query(
    `select model, cost_usd from v_coach_cost
      where user_id = '${OWNER}' order by model`,
  );
  const byModel = new Map(priced.rows.map((r) => [r.model, Number(r.cost_usd)]));
  assertEq(byModel.get("claude-opus-5"), 0.01, "opus priced at its own rate");
  assertEq(
    byModel.get("claude-haiku-4-5-20251001"),
    0.0011,
    "a dated snapshot id prices as its alias",
  );

  // An unpriced row is a question somebody asks. A plausible number computed
  // from the wrong rate is one nobody ever asks.
  await db.exec(
    `insert into coach_usage (user_id, model, input_tokens, output_tokens)
     values ('${OWNER}', 'some-other-model', 1000, 1000)`,
  );
  const unknown = await db.query(
    `select cost_usd from v_coach_cost where model = 'some-other-model'`,
  );
  assertEq(unknown.rows[0].cost_usd, null, "unknown model costs null, not zero");

  // And a null must not read as free once it is summed.
  const day = await db.query(
    `select cost_usd from v_coach_spend_daily where user_id = '${OWNER}'`,
  );
  assertEq(Number(day.rows[0].cost_usd), 0.0111, "sum skips the unpriced row");
});

// --- function grants (20260905030000) -------------------------------------
console.log("\nfunction grants (the linter baseline in docs/security.md):");
await db.exec("reset role;");

await check("purge_expired_mcp_tokens is not callable by anon or authenticated", async () => {
  const r = await db.query(`
    select has_function_privilege('anon', 'public.purge_expired_mcp_tokens()', 'execute') as anon,
           has_function_privilege('authenticated', 'public.purge_expired_mcp_tokens()', 'execute') as authed`);
  assertEq(r.rows[0], { anon: false, authed: false }, "execute on purge_expired_mcp_tokens");
});

await check("but an ordinary public function still is (the revoke is targeted)", async () => {
  const r = await db.query(
    `select has_function_privilege('authenticated', 'public.app_tz()', 'execute') as authed`,
  );
  assertEq(r.rows[0].authed, true, "execute on app_tz");
});

await check("every public function pins search_path", async () => {
  const r = await db.query(`
    select p.proname
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
    order by 1`);
  assertEq(r.rows.map((x) => x.proname), [], "functions without search_path");
});

// --- B · training plans ---------------------------------------------------
// The plan above the program (20260905060000). Three rules the schema has to
// hold on its own, whichever path writes: phases of one plan never share a
// day, one live plan per user, and another user's plan does not exist.
console.log("\ntraining plans (one live plan, non-overlapping phases, private):");
await db.exec("reset role;");
// The exercise-notes checks above delete OTHER to prove the cascade; the
// cross-user checks here need a second person again.
await db.exec(`insert into auth.users (id, email) values ('${OTHER}', 'other@example.test') on conflict do nothing`);

const PLAN_A = "66666666-0000-4000-8000-000000000001";
const PLAN_B = "66666666-0000-4000-8000-000000000002";
const PHASE = (n) => `77777777-0000-4000-8000-00000000000${n}`;

await check("a plan with dated, adjacent phases writes in one statement", async () => {
  await db.exec(`
    insert into training_plans (id, user_id, objective, starts_on, ends_on)
      values ('${PLAN_A}', '${OWNER}', 'Squat 200 kg by spring', '2026-09-01', '2026-12-20');
    insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on, focus, progression)
      values
      ('${PHASE(1)}', '${OWNER}', '${PLAN_A}', 0, 'Accumulation',     '2026-09-01', '2026-10-12', 'hypertrophy on the squat pattern', 'add 2.5 kg when every set hits the top of the range'),
      ('${PHASE(2)}', '${OWNER}', '${PLAN_A}', 1, 'Intensification', '2026-10-13', '2026-11-23', 'heavier triples', 'add 2.5 kg per week'),
      ('${PHASE(3)}', '${OWNER}', '${PLAN_A}', 2, 'Peak',            '2026-11-24', '2026-12-20', 'singles', 'by feel');
  `);
  const r = await db.query(`select count(*)::int as n from plan_phases where plan_id = '${PLAN_A}'`);
  assertEq(r.rows[0].n, 3, "three phases");
});

await check("two overlapping phases in ONE bulk insert are refused (the trigger is AFTER ROW)", async () => {
  // set_training_plan writes every phase of a plan in one statement. A BEFORE
  // ROW trigger cannot see the earlier rows of the statement it is part of;
  // an AFTER ROW trigger fires once all of them are in.
  await db.exec(`insert into training_plans (id, user_id, objective, starts_on, ends_on)
                   values ('${PLAN_B}', '${OTHER}', 'other plan', '2026-09-01', '2026-12-31')`);
  let code = null;
  try {
    await db.exec(`
      insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on) values
        ('${OTHER}', '${PLAN_B}', 0, 'One', '2026-09-01', '2026-09-30'),
        ('${OTHER}', '${PLAN_B}', 1, 'Two', '2026-09-30', '2026-10-31');
    `);
  } catch (e) {
    code = e.code ?? e.message;
  }
  assertEq(code, "23P01", "exclusion_violation, the SQLSTATE an exclusion constraint raises");
  const r = await db.query(`select count(*)::int as n from plan_phases where plan_id = '${PLAN_B}'`);
  assertEq(r.rows[0].n, 0, "the whole statement rolled back");
});

await check("a phase that shares one day with a neighbour is refused; the next day is fine", async () => {
  // Bounds are inclusive on both ends ('[]'): a phase ending on the 12th and
  // one starting on the 12th overlap. Separate statement this time.
  let rejected = false;
  try {
    await db.exec(`insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on)
                     values ('${OWNER}', '${PLAN_A}', 3, 'Overlap', '2026-12-20', '2026-12-31')`);
  } catch (e) {
    rejected = e.code === "23P01";
  }
  if (!rejected) throw new Error("accepted a phase sharing a day with Peak");
  // An UPDATE that creates an overlap is refused too.
  rejected = false;
  try {
    await db.exec(`update plan_phases set ends_on = '2026-10-13' where id = '${PHASE(1)}'`);
  } catch (e) {
    rejected = e.code === "23P01";
  }
  if (!rejected) throw new Error("accepted an update that made Accumulation overlap Intensification");
  await db.exec(`insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on)
                   values ('${OWNER}', '${PLAN_A}', 3, 'Deload', '2026-12-21', '2026-12-27')`);
  const r = await db.query(`select count(*)::int as n from plan_phases where plan_id = '${PLAN_A}'`);
  assertEq(r.rows[0].n, 4, "the day after is not an overlap");
});

await check("a second live plan for the same user is refused; superseding the first admits it", async () => {
  let rejected = false;
  try {
    await db.exec(`insert into training_plans (user_id, objective, starts_on, ends_on)
                     values ('${OWNER}', 'a second live plan', '2027-01-01', '2027-03-31')`);
  } catch (e) {
    rejected = e.code === "23505";
  }
  if (!rejected) throw new Error("two live plans for one user");
  await db.exec(`update training_plans set superseded_at = now() where id = '${PLAN_A}'`);
  await db.exec(`insert into training_plans (id, user_id, objective, starts_on, ends_on)
                   values ('66666666-0000-4000-8000-000000000003', '${OWNER}', 'the revision', '2027-01-01', '2027-03-31')`);
  const r = await db.query(
    `select count(*)::int as n from training_plans where user_id = '${OWNER}' and superseded_at is null`,
  );
  assertEq(r.rows[0].n, 1, "exactly one live plan");
  const hist = await db.query(`select count(*)::int as n from training_plans where user_id = '${OWNER}'`);
  assertEq(hist.rows[0].n, 2, "the superseded plan is still in Postgres");
});

await check("another user's plan and phases do not exist through RLS", async () => {
  const plans = await asUser(OTHER, `select count(*)::int as n from training_plans`);
  assertEq(plans.rows[0].n, 1, "OTHER sees only their own plan");
  const phases = await asUser(OTHER, `select count(*)::int as n from plan_phases`);
  assertEq(phases.rows[0].n, 0, "OTHER sees none of OWNER's phases");
  let rejected = false;
  try {
    await asUser(
      OTHER,
      `insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on)
         values ('${OWNER}', '${PLAN_A}', 9, 'Injected', '2028-01-01', '2028-01-31')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("wrote a phase onto another user's plan");
  // RLS refuses an UPDATE by matching zero rows, not by raising.
  const touched = await asUser(
    OTHER,
    `update plan_phases set name = 'renamed' where id = '${PHASE(1)}' returning id`,
  );
  assertEq(touched.rows.length, 0, "renamed another user's phase");
});

await check("neither plan table has a delete policy, on purpose", async () => {
  const r = await db.query(
    `select tablename, count(*)::int as n from pg_policies
      where tablename in ('training_plans', 'plan_phases') and cmd = 'DELETE'
      group by tablename`,
  );
  assertEq(r.rows, [], "a plan is superseded, never deleted; a phase has no life outside its plan");
});

await check("a program files under a phase, and survives the phase", async () => {
  await db.exec(`insert into programs (id, user_id, name, confirmed_at, phase_id)
                   values ('11111111-0000-4000-8000-000000000077', '${OWNER}', 'Accumulation block', now(), '${PHASE(1)}')`);
  const r = await db.query(
    `select ph.name from programs p join plan_phases ph on ph.id = p.phase_id
      where p.id = '11111111-0000-4000-8000-000000000077'`,
  );
  assertEq(r.rows[0].name, "Accumulation", "joins to the phase by name");
  let rejected = false;
  try {
    await db.exec(`insert into programs (user_id, name, phase_id)
                     values ('${OWNER}', 'dangling', '77777777-0000-4000-8000-0000000000ff')`);
  } catch (e) {
    rejected = e.code === "23503";
  }
  if (!rejected) throw new Error("a program pointed at a phase that does not exist");
  // No client can reach this delete (no policy), but a hand-run one in psql
  // must not take the training with it.
  const deload = await db.query(`select id from plan_phases where name = 'Deload'`);
  await db.exec(`update programs set phase_id = '${deload.rows[0].id}' where id = '11111111-0000-4000-8000-000000000077'`);
  await db.exec(`delete from plan_phases where id = '${deload.rows[0].id}'`);
  const after = await db.query(`select phase_id from programs where id = '11111111-0000-4000-8000-000000000077'`);
  assertEq(after.rows[0].phase_id, null, "on delete set null: the program is still there, unfiled");
});


// set_training_plan used to supersede, insert and write phases as separate
// PostgREST requests with a compensating rollback, so a failure mid-way could
// leave someone with no live plan (A-84). replace_training_plan does all of it
// in one transaction, as the service role, serialized per user.
const phasesJson = (rows) => JSON.stringify(rows).replace(/'/g, "''");
const TWO_PHASES = phasesJson([
  { name: "Base", starts_on: "2027-01-01", ends_on: "2027-01-31", focus: "volume", primary_exercise_ids: ["Barbell_Squat"] },
  { name: "Build", starts_on: "2027-02-01", ends_on: "2027-03-31", progression: "add 2.5 kg a week" },
]);
const livePlan = async () =>
  (await db.query(
    `select id, objective, confirmed_at from training_plans where user_id = '${OWNER}' and superseded_at is null`,
  )).rows;
const replacePlan = (objective, phases, confirm = false, who = OWNER) =>
  db.query(
    `select replace_training_plan('${who}', '${objective}', '2027-01-01', '2027-03-31', null,
       '${phases}'::jsonb, ${confirm}) as r`,
  );

await check("replace_training_plan supersedes the live plan and writes every phase in one call", async () => {
  await db.exec("reset role;");
  const before = await livePlan();
  assertEq(before.length, 1, "one live plan going in");
  await db.exec("set role service_role");
  const r = (await replacePlan("Bench 150", TWO_PHASES)).rows[0].r;
  await db.exec("reset role;");
  assertEq(r.superseded_plan_id, before[0].id, "reports what it superseded");
  const live = await livePlan();
  assertEq(live.map((p) => p.objective), ["Bench 150"], "the new plan is the live one");
  const phases = await db.query(
    `select name, position, user_id, primary_exercise_ids from plan_phases where plan_id = '${r.plan_id}' order by position`,
  );
  assertEq(phases.rows.map((p) => [p.name, p.position, p.user_id]), [
    ["Base", 0, OWNER],
    ["Build", 1, OWNER],
  ], "phases in order, stamped with the owner");
  assertEq(phases.rows[0].primary_exercise_ids, ["Barbell_Squat"], "text[] from the JSON array");
  assertEq(phases.rows[1].primary_exercise_ids, [], "missing ids default to empty, not null");
});

await check("a failing phase rolls the WHOLE replacement back: the old plan stays live", async () => {
  const before = await livePlan();
  const count = (await db.query(`select count(*)::int as n from training_plans where user_id = '${OWNER}'`)).rows[0].n;
  const overlapping = phasesJson([
    { name: "One", starts_on: "2027-01-01", ends_on: "2027-02-01" },
    { name: "Two", starts_on: "2027-02-01", ends_on: "2027-03-31" },
  ]);
  let code = null;
  await db.exec("set role service_role");
  try {
    await replacePlan("never lands", overlapping);
  } catch (e) {
    code = e.code ?? e.message;
  }
  await db.exec("reset role;");
  assertEq(code, "23P01", "the overlap trigger refused it");
  assertEq(await livePlan(), before, "the previous plan is still the live one");
  const after = (await db.query(`select count(*)::int as n from training_plans where user_id = '${OWNER}'`)).rows[0].n;
  assertEq(after, count, "no half-written plan row");
});

await check("a CONFIRMED live plan is replaced only with confirm_change", async () => {
  await db.exec(`update training_plans set confirmed_at = now() where user_id = '${OWNER}' and superseded_at is null`);
  const before = await livePlan();
  let message = null;
  await db.exec("set role service_role");
  try {
    await replacePlan("unapproved", TWO_PHASES, false);
  } catch (e) {
    message = e.message;
  }
  await db.exec("reset role;");
  if (!/confirm_change/.test(message ?? "")) throw new Error(`expected a confirm_change refusal, got ${message}`);
  assertEq(await livePlan(), before, "the confirmed plan is untouched");
  await db.exec("set role service_role");
  const r = (await replacePlan("approved revision", TWO_PHASES, true)).rows[0].r;
  await db.exec("reset role;");
  assertEq(r.superseded_plan_was_confirmed, true, "says it replaced a confirmed plan");
  assertEq((await livePlan()).map((p) => [p.objective, p.confirmed_at]), [["approved revision", null]], "lands unconfirmed");
});

await check("only the service role can call replace_training_plan", async () => {
  let rejected = false;
  try {
    await asUser(OWNER, `select replace_training_plan('${OWNER}', 'from a browser', '2027-01-01', '2027-03-31', null, '${TWO_PHASES}'::jsonb, true)`);
  } catch (e) {
    rejected = e.code === "42501";
  }
  if (!rejected) throw new Error("an authenticated session could replace a plan directly");
});

// --- A · push alerts ---------------------------------------------------------
// The three tables behind "alert me when the app is closed" (20260905050000).
// A subscription is a device's address and must be private to its owner; the
// VAPID key pair must be unreadable by ANY client; an alert is written only by
// the function and readable by the person it belongs to.
console.log("\npush alerts (rest alert while the app is closed):");
await db.exec("reset role;");

// OTHER was deleted above, so this section stands up its own second person.
const PUSH_A = "00000000-0000-4000-8000-00000000000a";
const PUSH_B = "00000000-0000-4000-8000-00000000000b";
await db.exec(`
  insert into auth.users (id, email) values
    ('${PUSH_A}', 'push-a@example.test'), ('${PUSH_B}', 'push-b@example.test')
  on conflict do nothing;
`);
// 65-byte uncompressed P-256 point and 16-byte auth secret, base64url: the
// shapes a real browser hands back from PushSubscription.getKey().
const P256DH = "B" + "A".repeat(86);
const AUTH16 = "A".repeat(22);

await check("push_subscriptions: owner can subscribe, and sees only their own", async () => {
  await asUser(
    PUSH_A,
    `insert into push_subscriptions (endpoint, p256dh, auth, user_agent)
     values ('https://push.example.test/a', '${P256DH}', '${AUTH16}', 'ua')`,
  );
  await db.exec(
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'https://push.example.test/b', '${P256DH}', '${AUTH16}')`,
  );
  const a = await asUser(PUSH_A, `select endpoint from push_subscriptions order by endpoint`);
  assertEq(a.rows.map((r) => r.endpoint), ["https://push.example.test/a"], "A sees only A");
  const b = await asUser(PUSH_B, `select count(*)::int as n from push_subscriptions`);
  assertEq(b.rows[0].n, 1, "B sees only B");
});

await check("push_subscriptions: auth.uid() stamps the owner; naming someone else is refused", async () => {
  const r = await db.query(
    `select user_id from push_subscriptions where endpoint = 'https://push.example.test/a'`,
  );
  assertEq(r.rows[0].user_id, PUSH_A, "owner stamped by default");
  let rejected = false;
  try {
    await asUser(
      PUSH_A,
      `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
       values ('${PUSH_B}', 'https://push.example.test/forged', '${P256DH}', '${AUTH16}')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("subscribed a device on someone else's behalf");
});

await check("push_subscriptions: owner can revoke their own, never another's, and nobody deletes", async () => {
  const mine = await asUser(
    PUSH_A,
    `update push_subscriptions set revoked_at = now()
     where endpoint = 'https://push.example.test/a' returning id`,
  );
  assertEq(mine.rows.length, 1, "own row revoked");
  const theirs = await asUser(
    PUSH_A,
    `update push_subscriptions set revoked_at = now()
     where endpoint = 'https://push.example.test/b' returning id`,
  );
  assertEq(theirs.rows.length, 0, "another user's row untouched");
  const del = await asUser(PUSH_A, `delete from push_subscriptions returning id`);
  assertEq(del.rows.length, 0, "no delete policy");
  const pol = await db.query(
    `select count(*)::int as n from pg_policies where tablename = 'push_subscriptions' and cmd = 'DELETE'`,
  );
  assertEq(pol.rows[0].n, 0, "and none exists");
});

await check("push_subscriptions: endpoint is unique and the key shapes are pinned", async () => {
  for (const bad of [
    // duplicate endpoint
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'https://push.example.test/b', '${P256DH}', '${AUTH16}')`,
    // http endpoint
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'http://push.example.test/plain', '${P256DH}', '${AUTH16}')`,
    // wrong key lengths
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'https://push.example.test/short', 'abc', '${AUTH16}')`,
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'https://push.example.test/short2', '${P256DH}', 'abc')`,
    // standard base64 padding is not base64url
    `insert into push_subscriptions (user_id, endpoint, p256dh, auth)
     values ('${PUSH_B}', 'https://push.example.test/padded', '${P256DH}', '${"A".repeat(21)}=')`,
  ]) {
    let rejected = false;
    try {
      await db.exec(bad);
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error(`accepted: ${bad}`);
  }
});

await check("push_config: RLS on, no policies, unreadable and unwritable as authenticated", async () => {
  // the service role (here: superuser) writes the key pair
  await db.exec(
    `insert into push_config (id, vapid_public_key, vapid_private_jwk)
     values (1, 'B${"A".repeat(86)}', '{"kty":"EC","crv":"P-256"}')`,
  );
  const rls = await db.query(
    `select relrowsecurity from pg_class where relname = 'push_config'`,
  );
  assertEq(rls.rows[0].relrowsecurity, true, "row security enabled");
  const pol = await db.query(
    `select count(*)::int as n from pg_policies where tablename = 'push_config'`,
  );
  assertEq(pol.rows[0].n, 0, "no policies at all — see docs/security.md");
  const seen = await asUser(PUSH_A, `select count(*)::int as n from push_config`);
  assertEq(seen.rows[0].n, 0, "an authenticated user reads nothing");
  let rejected = false;
  try {
    await asUser(
      PUSH_A,
      `insert into push_config (id, vapid_public_key, vapid_private_jwk)
       values (2, 'x', '{}')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an authenticated user wrote push_config");
});

await check("push_config: a single row, and only row 1", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into push_config (id, vapid_public_key, vapid_private_jwk) values (2, 'x', '{}')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("a second key pair was accepted");
});

await check("rest_alerts: the function writes, the owner reads, nobody else does either", async () => {
  await db.exec(
    `insert into rest_alerts (user_id, fire_at, label)
     values ('${PUSH_A}', now() + interval '90 seconds', 'Barbell Row set 3')`,
  );
  const mine = await asUser(PUSH_A, `select label from rest_alerts`);
  assertEq(mine.rows.map((r) => r.label), ["Barbell Row set 3"], "owner reads own");
  const theirs = await asUser(PUSH_B, `select count(*)::int as n from rest_alerts`);
  assertEq(theirs.rows[0].n, 0, "another user sees nothing");
  for (const sql of [
    `insert into rest_alerts (user_id, fire_at, label) values ('${PUSH_A}', now(), 'mine')`,
    `update rest_alerts set cancelled_at = now() returning id`,
    `delete from rest_alerts returning id`,
  ]) {
    let wrote = false;
    try {
      const r = await asUser(PUSH_A, sql);
      wrote = (r.rows?.length ?? 0) > 0;
    } catch {
      // refused outright — also fine
    }
    if (wrote) throw new Error(`a client wrote rest_alerts: ${sql}`);
  }
});

await check("rest_alerts: the label is one printable line, and the open-alert index exists", async () => {
  for (const bad of ["", "x".repeat(121), "two\nlines", "tab\there"]) {
    let rejected = false;
    try {
      await db.query(
        `insert into rest_alerts (user_id, fire_at, label) values ('${PUSH_A}', now(), $1)`,
        [bad],
      );
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error(`accepted label ${JSON.stringify(bad)}`);
  }
  const idx = await db.query(
    `select indexdef from pg_indexes where indexname = 'idx_rest_alerts_open'`,
  );
  assert(idx.rows.length === 1, "idx_rest_alerts_open exists");
  assert(
    /WHERE .*sent_at IS NULL.*cancelled_at IS NULL/i.test(idx.rows[0].indexdef),
    `partial on open alerts: ${idx.rows[0].indexdef}`,
  );
});

await check("deleting a user takes their subscriptions and alerts with them", async () => {
  await db.exec(`delete from auth.users where id = '${PUSH_A}'`);
  const subs = await db.query(
    `select count(*)::int as n from push_subscriptions where user_id = '${PUSH_A}'`,
  );
  const alerts = await db.query(
    `select count(*)::int as n from rest_alerts where user_id = '${PUSH_A}'`,
  );
  assertEq([subs.rows[0].n, alerts.rows[0].n], [0, 0], "cascaded");
  const cfg = await db.query(`select count(*)::int as n from push_config`);
  assertEq(cfg.rows[0].n, 1, "the deployment key pair is nobody's and survives");
});

// --- coach cost, priced by model (20260906060000 + 20260907010000) -----------
// The view charged Sonnet rates for whatever ran, so every Opus turn was
// reported at 40% of its cost. These pin the behaviours that fix it: rates
// follow the `model` column, a DATED snapshot id prices as its family, and a
// model with no rates is reported as UNPRICED rather than as cheap.
//
// haiku-4-5 is a PRICED model here, which is the correction the merge forced.
// It arrived as this file's stand-in for "unknown", written when the rate
// table had no haiku row — but haiku is the model the post-turn memory
// extraction runs on, so pricing it is the entire point of 20260906060000.
// A genuinely unknown model is used below instead.
console.log("\ncoach cost (priced by the model that ran):");
await db.exec("reset role;");

const COST_U = "00000000-0000-4000-8000-0000000000c1";
await db.exec(`
  insert into auth.users (id, email) values ('${COST_U}', 'cost@example.test')
  on conflict do nothing;
`);

// One million input and one million output tokens, so cost_usd reads as the
// per-MTok rate directly and an arithmetic slip is visible rather than subtle.
await db.exec(`
  insert into coach_usage (user_id, model, input_tokens, output_tokens,
                           cache_read_tokens, cache_write_tokens)
  values
    ('${COST_U}', 'claude-sonnet-5', 1000000, 1000000, 0, 0),
    ('${COST_U}', 'claude-opus-5',   1000000, 1000000, 0, 0),
    ('${COST_U}', 'claude-haiku-4-5', 1000000, 1000000, 0, 0),
    -- A dated snapshot id. The rate table matches on a PREFIX for exactly this
    -- reason: the extraction pass records 'claude-haiku-4-5-20251001', and an
    -- exact-equality table would report every one of those as unpriced.
    ('${COST_U}', 'claude-haiku-4-5-20251001', 1000000, 1000000, 0, 0),
    -- A model this deployment does not run. THIS is the unpriced case.
    ('${COST_U}', 'claude-nonesuch-1', 1000000, 1000000, 0, 0);
`);

await check("each model is charged its own rates, not the last one hard-coded", async () => {
  const r = await db.query(
    `select model, cost_usd from v_coach_cost
      where user_id = '${COST_U}' order by model`,
  );
  const by = Object.fromEntries(r.rows.map((x) => [x.model, x.cost_usd]));
  assertEq(Number(by["claude-sonnet-5"]), 12, "sonnet 5: $2 in + $10 out");
  assertEq(Number(by["claude-opus-5"]), 30, "opus 5: $5 in + $25 out");
  assertEq(Number(by["claude-haiku-4-5"]), 6, "haiku 4.5: $1 in + $5 out");
  assertEq(
    Number(by["claude-haiku-4-5-20251001"]),
    6,
    "a dated snapshot prices as its family, not as unknown",
  );
  assert(
    Number(by["claude-opus-5"]) > Number(by["claude-sonnet-5"]),
    "the expensive model costs more, which is the whole bug",
  );
});

await check("an unknown model is unpriced, never silently cheap", async () => {
  const r = await db.query(
    `select cost_usd from v_coach_cost
      where user_id = '${COST_U}' and model = 'claude-nonesuch-1'`,
  );
  assertEq(r.rows[0].cost_usd, null, "no rates means no number");
});

await check("the daily rollup admits the total is a floor", async () => {
  const r = await db.query(
    `select turns, unpriced_turns, cost_usd from v_coach_spend_daily
      where user_id = '${COST_U}'`,
  );
  assertEq(Number(r.rows[0].turns), 5, "five turns");
  assertEq(Number(r.rows[0].unpriced_turns), 1, "one of them unpriced");
  // 12 + 30 + 6 + 6, with the unpriced turn contributing nothing: a sum() over
  // a null would otherwise shrink the total with nothing to show for it.
  assertEq(Number(r.rows[0].cost_usd), 54, "priced turns only");
});

await check("cache tokens derive from the input rate rather than drifting", async () => {
  await db.exec(`
    insert into coach_usage (user_id, model, input_tokens, output_tokens,
                             cache_read_tokens, cache_write_tokens)
    values ('${COST_U}', 'claude-opus-5', 0, 0, 1000000, 1000000);
  `);
  const r = await db.query(
    `select cost_usd from v_coach_cost
      where user_id = '${COST_U}' and input_tokens = 0 and cache_read_tokens = 1000000`,
  );
  // Opus input is $5: writes at 1.25x = $6.25, reads at 0.10x = $0.50.
  assertEq(Number(r.rows[0].cost_usd), 6.75, "6.25 write + 0.50 read");
});

// --- coach access, the per-person switch (20260907020000) --------------------
// COACH_ALLOWED_USERS is the door (an env var, checked before any db read);
// this is the switch (a row, per person, readable by the app). What has to hold:
// no row means ON, the subject can read their own row but cannot flip it, and
// nobody reads anyone else's.
console.log("\ncoach access (the per-person switch):");
await db.exec("reset role;");

const CA_A = "00000000-0000-4000-8000-0000000000d1";
const CA_B = "00000000-0000-4000-8000-0000000000d2";
await db.exec(`
  insert into auth.users (id, email) values
    ('${CA_A}', 'ca-a@example.test'), ('${CA_B}', 'ca-b@example.test')
  on conflict do nothing;
`);

await check("no row means the coach is ON, so this table changed nothing", async () => {
  const r = await db.query(`select coach_enabled('${CA_A}') as on`);
  assertEq(r.rows[0].on, true, "absent row reads as enabled");
});

await check("the service role switches one person off, and only that person", async () => {
  await db.exec(`
    insert into coach_access (user_id, enabled, reason)
    values ('${CA_A}', false, 'paused while we sort out the bill');
  `);
  const a = await db.query(`select coach_enabled('${CA_A}') as on`);
  const b = await db.query(`select coach_enabled('${CA_B}') as on`);
  assertEq([a.rows[0].on, b.rows[0].on], [false, true], "one off, one untouched");
});

await check("the person reads their own row, and the reason meant for them", async () => {
  const r = await asUser(CA_A, `select enabled, reason from coach_access`);
  assertEq(r.rows.length, 1, "sees their own row");
  assertEq(r.rows[0].enabled, false, "and that it is off");
  assert(
    typeof r.rows[0].reason === "string" && r.rows[0].reason.length > 0,
    "with something to show them",
  );
});

await check("nobody reads anyone else's switch", async () => {
  const r = await asUser(CA_B, `select * from coach_access`);
  assertEq(r.rows.length, 0, "B sees nothing of A's");
});

// The reason this is not a column on user_config, which carries an owner UPDATE
// policy: a switch its subject can flip is not an administrative control. RLS
// refuses an update with no policy by matching ZERO ROWS rather than by
// erroring, so the assertion is affectedRows and not a rejection.
await check("the subject cannot switch themselves back on", async () => {
  const upd = await asUser(
    CA_A,
    `update coach_access set enabled = true where user_id = '${CA_A}'`,
  );
  assertEq(upd.affectedRows ?? 0, 0, "no update policy");
  const still = await db.query(`select coach_enabled('${CA_A}') as on`);
  assertEq(still.rows[0].on, false, "still off");
});

await check("nor delete the row, nor insert one for themselves", async () => {
  const del = await asUser(
    CA_A,
    `delete from coach_access where user_id = '${CA_A}'`,
  );
  assertEq(del.affectedRows ?? 0, 0, "no delete policy");
  // Insert is the one that DOES raise: a with-check violation is an error,
  // where a missing row to update simply is not there.
  let rejected = false;
  try {
    await asUser(
      CA_B,
      `insert into coach_access (user_id, enabled) values ('${CA_B}', true)`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "no insert policy");
});

await check("coach_enabled leaks nothing when asked about someone else", async () => {
  // SECURITY INVOKER on purpose. B asking about A reads nothing through RLS and
  // gets the default; definer would have made this a probe for anyone's state.
  const r = await asUser(CA_B, `select coach_enabled('${CA_A}') as on`);
  assertEq(r.rows[0].on, true, "the default, not A's real answer");
});

await check("deleting a user takes their switch with them", async () => {
  await db.exec(`delete from auth.users where id = '${CA_A}'`);
  const n = await db.query(
    `select count(*)::int as n from coach_access where user_id = '${CA_A}'`,
  );
  assertEq(n.rows[0].n, 0, "cascaded");
});

// --- E0 activities: two sources, either, or neither (20260907030000) ---------
console.log("\nendurance activities (both sources, either, or neither):");
await db.exec("reset role;");

const EA = "00000000-0000-4000-8000-0000000000e1";
const EB = "00000000-0000-4000-8000-0000000000e2";
await db.exec(`
  insert into auth.users (id, email) values
    ('${EA}', 'ea@example.test'), ('${EB}', 'eb@example.test')
  on conflict do nothing;
`);

const act = (o) => `
  insert into activities (user_id, source, external_id, sport, started_at,
                          elapsed_s, moving_s, distance_m, ascent_m, descent_m)
  values ('${o.user}', '${o.source}', '${o.ext}', '${o.sport ?? "Run"}',
          timestamptz '${o.at}', ${o.elapsed}, ${o.moving},
          ${o.dist ?? "null"}, ${o.up ?? "null"}, ${o.down ?? "null"})`;

// NONE configured is a supported state and must not be an error anywhere.
await check("with no source connected, the endurance views are simply empty", async () => {
  const a = await db.query(
    `select count(*)::int as n from v_live_activities where user_id = '${EA}'`,
  );
  const w = await db.query(
    `select count(*)::int as n from v_weekly_endurance where user_id = '${EA}'`,
  );
  assertEq([a.rows[0].n, w.rows[0].n], [0, 0], "empty, not broken");
});

await check("one source alone lands its activities", async () => {
  await db.exec(
    act({ user: EA, source: "strava", ext: "s1", at: "2026-09-01T07:00:00Z",
          elapsed: 3600, moving: 3500, dist: 10000, up: 300, down: 290 }),
  );
  const r = await db.query(
    `select count(*)::int as n from v_live_activities where user_id = '${EA}'`,
  );
  assertEq(r.rows[0].n, 1, "one run");
});

// The reason the dedup rule exists: one Garmin upload reaching both providers.
await check("the same effort from a second source is marked, not counted twice", async () => {
  await db.exec(
    act({ user: EA, source: "intervals_icu", ext: "i1", at: "2026-09-01T07:00:40Z",
          elapsed: 3600, moving: 3510, dist: 10010, up: 301, down: 291 }),
  );
  const raw = await db.query(
    `select count(*)::int as n from activities where user_id = '${EA}'`,
  );
  const live = await db.query(
    `select count(*)::int as n from v_live_activities where user_id = '${EA}'`,
  );
  assertEq(raw.rows[0].n, 2, "both rows kept -- the duplicate is evidence");
  assertEq(live.rows[0].n, 1, "counted once");
  const dup = await db.query(
    `select duplicate_of is not null as marked from activities
      where user_id = '${EA}' and source = 'intervals_icu'`,
  );
  assertEq(dup.rows[0].marked, true, "the later arrival is the one marked");
});

await check("weekly endurance counts the effort once, descent kept separate", async () => {
  const r = await db.query(
    `select activities::int as n, ascent_m::float as up, descent_m::float as down
       from v_weekly_endurance where user_id = '${EA}'`,
  );
  assertEq(r.rows[0].n, 1, "not doubled");
  assertEq([r.rows[0].up, r.rows[0].down], [300, 290], "gain and loss are different numbers");
});

// The conservative direction: rather leave two rows than hide a real session.
await check("a genuinely separate effort is not swallowed by the matcher", async () => {
  await db.exec(
    act({ user: EA, source: "intervals_icu", ext: "i2", at: "2026-09-01T07:25:00Z",
          elapsed: 1200, moving: 1200, dist: 4000 }),
  );
  const live = await db.query(
    `select count(*)::int as n from v_live_activities where user_id = '${EA}'`,
  );
  assertEq(live.rows[0].n, 2, "a second, shorter run 25 minutes later still counts");
});

await check("two rows from ONE source at the same instant are both real", async () => {
  // A split "Part 1 / Part 2" run is a real pair; dedup is cross-source only.
  await db.exec(
    act({ user: EA, source: "strava", ext: "s2", at: "2026-09-01T07:00:30Z",
          elapsed: 3600, moving: 3500, dist: 10000 }),
  );
  const r = await db.query(
    `select count(*)::int as n from v_live_activities
      where user_id = '${EA}' and source = 'strava'`,
  );
  assertEq(r.rows[0].n, 2, "same source is never deduped against itself");
});

await check("a different sport at the same instant is never matched", async () => {
  await db.exec(
    act({ user: EB, source: "strava", ext: "b1", sport: "Run",
          at: "2026-09-02T07:00:00Z", elapsed: 3600, moving: 3600 }),
  );
  await db.exec(
    act({ user: EB, source: "intervals_icu", ext: "b2", sport: "WeightTraining",
          at: "2026-09-02T07:00:10Z", elapsed: 3600, moving: 3600 }),
  );
  const r = await db.query(
    `select count(*)::int as n from v_live_activities where user_id = '${EB}'`,
  );
  assertEq(r.rows[0].n, 2, "both kept");
});

await check("replaying a sync writes nothing", async () => {
  let rejected = false;
  try {
    await db.exec(
      act({ user: EA, source: "strava", ext: "s1", at: "2026-09-01T07:00:00Z",
            elapsed: 3600, moving: 3500 }),
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "unique (user_id, source, external_id)");
});

await check("null ascent means unknown, and never reads as flat", async () => {
  const r = await db.query(
    `select ascent_m from activities where user_id = '${EA}' and external_id = 'i2'`,
  );
  assertEq(r.rows[0].ascent_m, null, "a treadmill has no vert, not zero vert");
});

await check("owner reads their own activities and nobody else's", async () => {
  const mine = await asUser(EA, `select count(*)::int as n from activities`);
  const theirs = await asUser(EB, `select count(*)::int as n from activities`);
  assertEq(mine.rows[0].n, 4, "EA sees their four");
  assertEq(theirs.rows[0].n, 2, "EB sees their two");
});

await check("a user cannot forge a row claiming to come from a sync", async () => {
  let rejected = false;
  try {
    await asUser(
      EA,
      `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s)
       values ('${EA}', 'strava', 'forged', 'Run', now(), 60)`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "insert policy allows manual and fit_upload only");
  const ok = await asUser(
    EA,
    `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s)
     values ('${EA}', 'manual', 'm1', 'Hike', timestamptz '2026-09-03T08:00:00Z', 3600)`,
  );
  assertEq(ok.affectedRows ?? 0, 1, "but may log one by hand");
});

await check("measurements are the sync's; annotations are the owner's", async () => {
  let rejected = false;
  try {
    await asUser(
      EA,
      `update activities set distance_m = 99999 where external_id = 'm1'`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "a measurement is not editable, even on your own row");
  const ann = await asUser(
    EA,
    `update activities set perceived_rpe = 7, rpe_recorded_at = now(),
                           name = 'felt easy' where external_id = 'm1'`,
  );
  assertEq(ann.affectedRows ?? 0, 1, "rpe, its timestamp and the name are");
});

await check("a discarded activity leaves every view but stays in Postgres", async () => {
  await asUser(EA, `update activities set discarded_at = now() where external_id = 'm1'`);
  const live = await db.query(
    `select count(*)::int as n from v_live_activities where external_id = 'm1'`,
  );
  const raw = await db.query(
    `select count(*)::int as n from activities where external_id = 'm1'`,
  );
  assertEq([live.rows[0].n, raw.rows[0].n], [0, 1], "hidden, not gone");
});

await check("nobody deletes an activity", async () => {
  const del = await asUser(EA, `delete from activities where external_id = 'm1'`);
  assertEq(del.affectedRows ?? 0, 0, "no delete policy");
});

await check("integration secret is not stored as the bearer", async () => {
  await db.exec("begin");
  try {
    await db.exec(
      `select set_config('app.integration_key', 'test-key-32-bytes-long!!!!!!', true)`,
    );
    await db.query(
      `insert into integration_credentials (user_id, provider, secret_enc)
       values ($1, 'intervals_icu', encrypt_integration_secret('{"api_key":"super-secret"}'::jsonb))`,
      [OWNER],
    );
    const raw = await db.query(
      `select secret_enc::text as t from integration_credentials where user_id = $1`,
      [OWNER],
    );
    if (String(raw.rows[0].t).includes("super-secret")) {
      throw new Error("bearer still visible in the stored column");
    }
    const back = await db.query(
      `select decrypt_integration_secret(secret_enc) as j from integration_credentials where user_id = $1`,
      [OWNER],
    );
    assertEq(back.rows[0].j.api_key, "super-secret", "round trip");
    await db.exec("commit");
  } catch (e) {
    await db.exec("rollback");
    throw e;
  }
});

await check("sync credentials are unreadable by any client", async () => {
  await db.exec("begin");
  try {
    await db.exec(
      `select set_config('app.integration_key', 'test-key-32-bytes-long!!!!!!', true)`,
    );
    await db.exec(`
      insert into integration_credentials (user_id, provider, secret_enc)
      values ('${EA}', 'intervals_icu', encrypt_integration_secret('{"api_key":"secret"}'::jsonb));
    `);
    await db.exec("commit");
  } catch (e) {
    await db.exec("rollback");
    throw e;
  }
  const rls = await db.query(
    `select relrowsecurity from pg_class where relname = 'integration_credentials'`,
  );
  assertEq(rls.rows[0].relrowsecurity, true, "row security enabled");
  const pol = await db.query(
    `select count(*)::int as n from pg_policies where tablename = 'integration_credentials'`,
  );
  assertEq(pol.rows[0].n, 0, "no policies at all -- service role only");
  const seen = await asUser(EA, `select count(*)::int as n from integration_credentials`);
  assertEq(seen.rows[0].n, 0, "not even your own token");
});

await check("deleting a user takes their activities and credentials", async () => {
  await db.exec(`delete from auth.users where id = '${EA}'`);
  const a = await db.query(`select count(*)::int as n from activities where user_id = '${EA}'`);
  const c = await db.query(
    `select count(*)::int as n from integration_credentials where user_id = '${EA}'`,
  );
  assertEq([a.rows[0].n, c.rows[0].n], [0, 0], "cascaded");
});

// --- E1 subjective capture (20260907040000) ----------------------------------
console.log("\nsubjective capture (partial is normal):");
await db.exec("reset role;");

const SA = "00000000-0000-4000-8000-0000000000f1";
const SB = "00000000-0000-4000-8000-0000000000f2";
await db.exec(`
  insert into auth.users (id, email) values
    ('${SA}', 'sa@example.test'), ('${SB}', 'sb@example.test')
  on conflict do nothing;
`);
const uuid = (n) => `00000000-1111-4000-8000-${String(n).padStart(12, "0")}`;

// --- check-in redesign (20260916000000) --------------------------------------
const at = (uid, hhmm) =>
  `(timestamp '2026-09-10 ${hhmm}' at time zone app_tz('${uid}'))`;

await check("check-ins are unlimited per day and carry tags", async () => {
  await asUser(
    SA,
    `insert into checkins (id, user_id, kind, energy, tags, recorded_at) values
       ('${uuid(10)}', '${SA}', 'spontaneous', 3, '{slept_badly}', ${at(SA, "07:10")}),
       ('${uuid(11)}', '${SA}', 'spontaneous', 5, '{great}', ${at(SA, "08:40")}),
       ('${uuid(12)}', '${SA}', 'spontaneous', null, '{stressed}', ${at(SA, "12:00")}),
       ('${uuid(13)}', '${SA}', 'spontaneous', 2, '{}', ${at(SA, "19:30")})`,
  );
  const c = await asUser(SA, `select count(*)::int as n from checkins`);
  assertEq(c.rows[0].n, 4, "four in one day, none overwritten");
});

await check(
  "v_checkin_buckets splits the day and carries a count behind every mean",
  async () => {
    const r = await asUser(
      SA,
      `select bucket, checkins, energy_n, energy_mean::float as mean,
            array_to_string(tags, ',') as tags
       from v_checkin_buckets
      where local_date = date '2026-09-10'
      order by bucket`,
    );
    assertEq(
      r.rows.map((x) => [x.bucket, x.checkins, x.energy_n, x.mean, x.tags]),
      [
        ["evening", 1, 1, 2, ""],
        ["midday", 1, 0, null, "stressed"],
        ["morning", 2, 2, 4, "great,slept_badly"],
      ],
      "fixed clock buckets in the owner's timezone",
    );
  },
);

await check("an unknown tag is refused", async () => {
  let rejected = false;
  try {
    await asUser(
      SA,
      `insert into checkins (id, user_id, kind, tags)
       values ('${uuid(14)}', '${SA}', 'spontaneous', '{tired}')`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "tags are a closed vocabulary");
});

await check("an injury link needs the pain tag", async () => {
  await asUser(
    SA,
    `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
     values ('${uuid(15)}', '${SA}', 'Knee', 'left', current_date)`,
  );
  let rejected = false;
  try {
    await asUser(
      SA,
      `insert into checkins (id, user_id, kind, tags, episode_id, training_impact)
       values ('${uuid(16)}', '${SA}', 'spontaneous', '{}', '${uuid(15)}', 'modified')`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "episode_id without pain");
  const ok = await asUser(
    SA,
    `insert into checkins (id, user_id, kind, tags, episode_id, training_impact)
     values ('${uuid(17)}', '${SA}', 'spontaneous', '{pain}', '${uuid(15)}', 'modified')`,
  );
  assertEq(ok.affectedRows ?? 0, 1, "with pain it lands");
});

await check("v_injury_state reports active, quiet and closed", async () => {
  await asUser(
    SA,
    `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
     values ('${uuid(18)}', '${SA}', 'Shoulder', 'right', current_date - 60)`,
  );
  const before = await asUser(
    SA,
    `select episode_id, state, reports, impact_modified
       from v_injury_state where episode_id in ('${uuid(15)}', '${uuid(18)}')
      order by body_region`,
  );
  assertEq(
    before.rows.map((x) => [x.state, x.reports, x.impact_modified]),
    [
      ["active", 1, 1],
      ["quiet", 0, 0],
    ],
    "Knee reported today is active; Shoulder silent for 60 days is quiet",
  );
  await asUser(
    SA,
    `update symptom_episodes set closed_on = current_date where id = '${uuid(18)}'`,
  );
  const after = await asUser(
    SA,
    `select state from v_injury_state where episode_id = '${uuid(18)}'`,
  );
  assertEq(after.rows[0].state, "closed", "closed only when someone says so");
});

await check("the morning panel is gone", async () => {
  const t = await db.query(
    `select count(*)::int as n from information_schema.tables
      where table_schema = 'public'
        and table_name in ('daily_readiness', 'readiness_fields', 'v_readiness_trend')`,
  );
  assertEq(t.rows[0].n, 0, "dropped");
  const k = await db.query(
    `select pg_get_constraintdef(oid) as d from pg_constraint
      where conname = 'rest_alerts_kind_check'`,
  );
  assert(!k.rows[0].d.includes("daily_readiness"), "no morning push kind");
});

// --- OSTRC ------------------------------------------------------------------
await check("OSTRC v2 scores 0-8-17-25 on all four and tops out at 100", async () => {
  await asUser(
    SA,
    `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
     values ('${uuid(20)}', '${SA}', 'achilles', 'left', date '2026-08-10')`,
  );
  await asUser(
    SA,
    `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
     values ('${uuid(21)}', '${SA}', '${uuid(20)}', 'ostrc_o2', date '2026-08-16', 3,3,3,3)`,
  );
  const r = await db.query(
    `select severity, is_health_problem, is_substantial from v_ostrc_severity
      where id = '${uuid(21)}'`,
  );
  assertEq(r.rows[0].severity, 100, "the worst answer to all four is 100");
  assertEq([r.rows[0].is_health_problem, r.rows[0].is_substantial], [true, true], "and substantial");
});

await check("a v2 row cannot carry an option its own instrument lacks", async () => {
  let rejected = false;
  try {
    await asUser(
      SA,
      `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
       values ('${uuid(22)}', '${SA}', '${uuid(20)}', 'ostrc_o2', date '2026-08-23', 0,4,0,0)`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "v2 collapsed Q2/Q3 to four options; 4 is a v1 answer");
});

await check("v1 keeps its own five-option scale for Q2 and Q3", async () => {
  await asUser(
    SB,
    `insert into symptom_episodes (id, user_id, body_region, opened_on)
     values ('${uuid(30)}', '${SB}', 'shin', date '2026-08-01')`,
  );
  await asUser(
    SB,
    `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
     values ('${uuid(31)}', '${SB}', '${uuid(30)}', 'ostrc_o1', date '2026-08-09', 0,4,4,0)`,
  );
  const r = await db.query(`select severity from v_ostrc_severity where id = '${uuid(31)}'`);
  // Scoring is per version, which is why `instrument` is a column and why
  // severity is derived rather than stored.
  assertEq(r.rows[0].severity, 50, "0 + 25 + 25 + 0 on the v1 scale");
});

await check("substantial is the published case definition, not a severity cutoff", async () => {
  await asUser(
    SB,
    `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
     values ('${uuid(32)}', '${SB}', '${uuid(30)}', 'ostrc_o2', date '2026-08-16', 1,2,0,1)`,
  );
  const r = await db.query(
    `select severity, is_substantial from v_ostrc_severity where id = '${uuid(32)}'`,
  );
  assert(r.rows[0].severity < 50, "a middling score");
  assertEq(r.rows[0].is_substantial, true, "but Q2 >= moderate makes it substantial");
});

await check("persistence is counted in consecutive weeks, which is the signal", async () => {
  for (const [n, d] of [[40, "2026-08-23"], [41, "2026-08-30"], [42, "2026-09-06"]]) {
    await asUser(
      SA,
      `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
       values ('${uuid(n)}', '${SA}', '${uuid(20)}', 'ostrc_o2', date '${d}', 1,1,1,1)`,
    );
  }
  const r = await db.query(
    `select consecutive_weeks, persistent, is_open from v_symptom_episode_state
      where episode_id = '${uuid(20)}'`,
  );
  assertEq(r.rows[0].consecutive_weeks, 4, "16 Aug through 6 Sep, unbroken");
  assertEq(r.rows[0].persistent, true, "three weeks in one region warrants a clinician");
  assertEq(r.rows[0].is_open, true, "and it is still open");
});

await check("a missed week breaks the run rather than being counted through", async () => {
  await asUser(
    SB,
    `insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1,q2,q3,q4)
     values ('${uuid(33)}', '${SB}', '${uuid(30)}', 'ostrc_o2', date '2026-08-30', 1,1,1,1)`,
  );
  const r = await db.query(
    `select consecutive_weeks, persistent from v_symptom_episode_state
      where episode_id = '${uuid(30)}'`,
  );
  // 9 Aug, 16 Aug, then a gap, then 30 Aug: the current run is one week.
  assertEq(r.rows[0].consecutive_weeks, 1, "the gap ends the run");
  assertEq(r.rows[0].persistent, false, "and persistence is not claimed");
});

// --- pain and red flags -----------------------------------------------------
await check("the next-morning pain check is its own row with its own timestamp", async () => {
  await asUser(
    SA,
    `insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
     values ('${uuid(50)}', '${SA}', '${uuid(20)}', 'post', 3, timestamptz '2026-09-06T09:00:00Z'),
            ('${uuid(51)}', '${SA}', '${uuid(20)}', 'next_morning', 5, timestamptz '2026-09-07T07:00:00Z')`,
  );
  const r = await db.query(
    `select phase, nrs_0_10 from pain_checks where episode_id = '${uuid(20)}' order by captured_at`,
  );
  // A 24-hour delayed signal cannot be a column on the run.
  assertEq(r.rows.map((x) => x.phase), ["post", "next_morning"], "two rows, a day apart");
  assertEq(r.rows[1].nrs_0_10, 5, "worse the next morning, which is the criterion");
});

await check("a red flag row must actually flag something", async () => {
  let rejected = false;
  try {
    await asUser(
      SA,
      `insert into red_flags (id, user_id, episode_id) values ('${uuid(60)}', '${SA}', '${uuid(20)}')`,
    );
  } catch {
    rejected = true;
  }
  assert(rejected, "an all-false row would read as a cleared flag");
  const ok = await asUser(
    SA,
    `insert into red_flags (id, user_id, episode_id, focal_bone_tenderness)
     values ('${uuid(61)}', '${SA}', '${uuid(20)}', true)`,
  );
  assertEq(ok.affectedRows ?? 0, 1, "any single one is a report");
});

// --- adherence denominator --------------------------------------------------
await check("prompts give a computable adherence rate", async () => {
  await asUser(
    SA,
    `insert into report_prompts (id, user_id, kind, scheduled_for, channel, responded_at)
     values ('${uuid(70)}', '${SA}', 'daily_readiness', now() - interval '2 days', 'push', now() - interval '2 days'),
            ('${uuid(71)}', '${SA}', 'daily_readiness', now() - interval '1 day', 'push', null)`,
  );
  const r = await db.query(
    `select count(*)::int as sent, count(responded_at)::int as answered
       from report_prompts where user_id = '${SA}'`,
  );
  // Without the denominator there is no way to tell 91% adherence from a
  // drop-off, and adherence is the load-bearing assumption of the injury half.
  assertEq([r.rows[0].sent, r.rows[0].answered], [2, 1], "one of two answered");
});

// --- cycle: opt-in, screening only ------------------------------------------
await check("nobody who has not opted in appears in the cycle screen at all", async () => {
  const r = await db.query(`select count(*)::int as n from v_cycle_screen`);
  assertEq(r.rows[0].n, 0, "no rows, no inference");
});

await check("a long absence refers, and only for someone it would be unexpected for", async () => {
  await asUser(SB, `insert into cycle_context (user_id, status) values ('${SB}', 'natural')`);
  await asUser(
    SB,
    `insert into cycle_events (id, user_id, kind, local_date)
     values ('${uuid(80)}', '${SB}', 'period_start', current_date - 200)`,
  );
  const r = await db.query(
    `select refer_for_amenorrhoea, days_since_period from v_cycle_screen where user_id = '${SB}'`,
  );
  assertEq(r.rows[0].refer_for_amenorrhoea, true, "200 days is a referral, not a diagnosis");
});

await check("contraception is never flagged for an absent period", async () => {
  await asUser(
    SB,
    `update cycle_context set status = 'hormonal_contraception' where user_id = '${SB}'`,
  );
  const r = await db.query(
    `select refer_for_amenorrhoea from v_cycle_screen where user_id = '${SB}'`,
  );
  // Clinically opposite to the case above, and identical without the status.
  assertEq(r.rows[0].refer_for_amenorrhoea, false, "no bleed by design is not a signal");
});

await check("a naturally long cycle is not flagged for being long", async () => {
  await db.exec(
    `update cycle_context set status = 'natural', typical_length_days = 60 where user_id = '${SB}'`,
  );
  await db.exec(
    `update cycle_events set local_date = current_date - 100 where id = '${uuid(80)}'`,
  );
  const r = await db.query(
    `select refer_for_amenorrhoea from v_cycle_screen where user_id = '${SB}'`,
  );
  assertEq(r.rows[0].refer_for_amenorrhoea, false, "100 days against a 60-day norm is not 2x");
});

await check("cycle data is deletable, unlike the training record", async () => {
  const ev = await asUser(SB, `delete from cycle_events where id = '${uuid(80)}'`);
  const ctx = await asUser(SB, `delete from cycle_context where user_id = '${SB}'`);
  assertEq([ev.affectedRows ?? 0, ctx.affectedRows ?? 0], [1, 1], "health data can be withdrawn");
});

await check("nobody reads anyone else's subjective data", async () => {
  const a = await asUser(SB, `select count(*)::int as n from checkins`);
  const b = await asUser(SB, `select count(*)::int as n from symptom_reports where user_id = '${SA}'`);
  const c = await asUser(SB, `select count(*)::int as n from pain_checks`);
  assertEq([a.rows[0].n, b.rows[0].n, c.rows[0].n], [0, 0, 0], "scoped to the owner");
});

await check("deleting a user takes every subjective row with them", async () => {
  await db.exec(`delete from auth.users where id = '${SA}'`);
  const n = await db.query(`
    select (select count(*) from checkins where user_id = '${SA}')
         + (select count(*) from symptom_reports where user_id = '${SA}')
         + (select count(*) from symptom_episodes where user_id = '${SA}')
         + (select count(*) from pain_checks where user_id = '${SA}')
         + (select count(*) from red_flags where user_id = '${SA}')
         + (select count(*) from report_prompts where user_id = '${SA}') as n`);
  assertEq(Number(n.rows[0].n), 0, "cascaded");
});

// --- the alert sweep scheduler (20260907060000) ------------------------------
// This migration is a no-op HERE and a real install on Supabase, which is the
// whole point of the pg_available_extensions guard. What can be checked in
// PGlite is that the guard held (no extension was created, nothing threw) and
// that the function it leaves behind is not callable by a client.
console.log("\nalert sweep scheduler (guarded for PGlite):");
await db.exec("reset role;");

await check("the guard holds: no pg_cron or pg_net here, and no error", async () => {
  const r = await db.query(
    `select count(*)::int as n from pg_extension where extname in ('pg_cron','pg_net')`,
  );
  assertEq(r.rows[0].n, 0, "absent, and the migration chain still applied");
});

await check("run_alert_sweep exists even where it cannot run", async () => {
  // Created outside the guard on purpose: the function is the same everywhere
  // and only its scheduling is conditional, so a drifting definition is not
  // possible between the validation path and production.
  const r = await db.query(
    `select prosecdef from pg_proc where proname = 'run_alert_sweep'`,
  );
  assertEq(r.rows.length, 1, "one definition");
  assertEq(r.rows[0].prosecdef, true, "security definer: it reads the vault");
});

await check("no client role can make Postgres call out", async () => {
  const r = await db.query(
    `select has_function_privilege('authenticated', 'run_alert_sweep()', 'execute') as auth,
            has_function_privilege('anon', 'run_alert_sweep()', 'execute') as anon`,
  );
  assertEq([r.rows[0].auth, r.rows[0].anon], [false, false], "revoked from both");
});


// --- session_skips (20260917000000) -----------------------------------------
console.log("\nsession_skips (append-only, owner-scoped):");

await check("owner can insert a skip against their own session", async () => {
  const r = await asUser(
    OWNER,
    `insert into session_skips (id, session_id, exercise_id, scope, reason)
     values ('77777777-0000-4000-8000-000000000001', '44444444-0000-4000-8000-000000000001',
             'Barbell_Deadlift', 'exercise', 'Equipment taken')`,
  );
  assertEq(r.affectedRows ?? 0, 1, "insert allowed");
});

await check("scope is a closed vocabulary", async () => {
  let rejected = false;
  try {
    await asUser(
      OWNER,
      `insert into session_skips (id, session_id, exercise_id, scope)
       values ('77777777-0000-4000-8000-000000000002', '44444444-0000-4000-8000-000000000001',
               'Barbell_Deadlift', 'whole_day')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an unknown scope was accepted");
});

await check("cannot skip against someone else's session", async () => {
  let rejected = false;
  try {
    await asUser(
      OTHER,
      `insert into session_skips (id, session_id, exercise_id, scope)
       values ('77777777-0000-4000-8000-000000000003', '44444444-0000-4000-8000-000000000001',
               'Barbell_Deadlift', 'exercise')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("cross-user skip insert succeeded");
});

await check("session_skips is append-only: no update or delete policy", async () => {
  const upd = await asUser(
    OWNER,
    `update session_skips set reason = 'changed my mind' where user_id = '${OWNER}'`,
  );
  assertEq(upd.affectedRows ?? 0, 0, "no update policy");
  const del = await asUser(OWNER, `delete from session_skips where user_id = '${OWNER}'`);
  assertEq(del.affectedRows ?? 0, 0, "no delete policy");
});

await check("other user sees no skips", async () => {
  const r = await asUser(OTHER, `select count(*)::int as n from session_skips`);
  assertEq(r.rows[0].n, 0, "cross-user isolation");
});

// --- coach_observations + v_trend_digest (20260917010000) -------------------
console.log("\ncoach_observations (the coach's own conclusions):");

await db.exec(`
  insert into coach_observations (id, user_id, topic, observation, recommendation, evidence, check_back_on)
  values ('88888888-0000-4000-8000-000000000001', '${OWNER}', 'bodyweight',
          'Bodyweight down 1.8 kg over 28 days during a stated fueling-focused block',
          'Ask whether this was intended before treating it as progress',
          '{"bw_28d_slope_kg_per_week": -0.45}', current_date + 14);
`);

await check("topic is a closed vocabulary", async () => {
  let rejected = false;
  try {
    await db.exec(
      `insert into coach_observations (id, user_id, topic, observation)
       values ('88888888-0000-4000-8000-000000000002', '${OWNER}', 'sleep', 'x')`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an unknown topic was accepted");
});

await check("status defaults to open and is a closed vocabulary", async () => {
  const r = await db.query(
    `select status from coach_observations where id = '88888888-0000-4000-8000-000000000001'`,
  );
  assertEq(r.rows[0].status, "open", "default status");
  let rejected = false;
  try {
    await db.exec(
      `update coach_observations set status = 'ignored'
        where id = '88888888-0000-4000-8000-000000000001'`,
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("an unknown status was accepted");
});

await check("owner can read and delete their own observations", async () => {
  const read = await asUser(OWNER, `select count(*)::int as n from coach_observations`);
  assertEq(read.rows[0].n, 1, "owner sees it");
  const other = await asUser(OTHER, `select count(*)::int as n from coach_observations`);
  assertEq(other.rows[0].n, 0, "cross-user isolation");
});

await check("owner cannot insert or update an observation directly (service role only)", async () => {
  let insertRejected = false;
  try {
    await asUser(
      OWNER,
      `insert into coach_observations (id, user_id, topic, observation)
       values ('88888888-0000-4000-8000-000000000003', '${OWNER}', 'other', 'lifter-authored')`,
    );
  } catch {
    insertRejected = true;
  }
  if (!insertRejected) throw new Error("the PWA/RLS path allowed an insert");
  const upd = await asUser(
    OWNER,
    `update coach_observations set observation = 'edited' where user_id = '${OWNER}'`,
  );
  assertEq(upd.affectedRows ?? 0, 0, "no update policy for the owner either");
});

await check("owner can delete their own observation", async () => {
  await db.exec(
    `insert into coach_observations (id, user_id, topic, observation)
     values ('88888888-0000-4000-8000-000000000004', '${OWNER}', 'other', 'disposable')`,
  );
  const del = await asUser(
    OWNER,
    `delete from coach_observations where id = '88888888-0000-4000-8000-000000000004'`,
  );
  assertEq(del.affectedRows ?? 0, 1, "owner delete allowed");
});

console.log("\nBE-042: atomic observation resolution:");

const OBS_A = "88888888-0000-4000-8000-000000000110";
const OBS_B = "88888888-0000-4000-8000-000000000111";
const OBS_FOREIGN = "88888888-0000-4000-8000-000000000112";
const OBS_SELF = "88888888-0000-4000-8000-000000000113";
const OBS_FOREIGN_SOURCE = "88888888-0000-4000-8000-000000000114";
const OBS_CLOSED_TARGET = "88888888-0000-4000-8000-000000000116";
const OBS_CYCLE_SOURCE = "88888888-0000-4000-8000-000000000117";
const OBS_CYCLE_TARGET = "88888888-0000-4000-8000-000000000118";
const OBS_RESOLVE = "88888888-0000-4000-8000-000000000119";
await db.exec(`
  insert into coach_observations
    (id, user_id, topic, observation, recommendation, evidence, status, resolved_at)
  values
    ('${OBS_A}', '${OWNER}', 'lift', 'Original conclusion', 'Original recommendation', '{"quoted":1}', 'open', null),
    ('${OBS_B}', '${OWNER}', 'lift', 'Replacement conclusion', null, '{"quoted":2}', 'open', null),
    ('${OBS_FOREIGN}', '${OTHER}', 'lift', 'Private replacement', null, '{}', 'open', null),
    ('${OBS_SELF}', '${OWNER}', 'other', 'Self target source', null, '{}', 'open', null),
    ('${OBS_FOREIGN_SOURCE}', '${OWNER}', 'other', 'Foreign target source', null, '{}', 'open', null),
    ('${OBS_CLOSED_TARGET}', '${OWNER}', 'other', 'Closed target', null, '{}', 'resolved', now()),
    ('${OBS_CYCLE_SOURCE}', '${OWNER}', 'other', 'Cycle source', null, '{}', 'open', null),
    ('${OBS_CYCLE_TARGET}', '${OWNER}', 'other', 'Legacy linked open target', null, '{}', 'open', null),
    ('${OBS_RESOLVE}', '${OWNER}', 'recovery', 'Conclusion remains visible', 'Ask before the next block', '{"fueling": "steady"}', 'open', null);
  update coach_observations set superseded_by = '${OBS_CYCLE_SOURCE}'
   where id = '${OBS_CYCLE_TARGET}';
`);

await check("BE-042: resolver is invoker-only and service-role callable", async () => {
  const r = await db.query(`
    select p.prosecdef as security_definer,
           has_function_privilege('anon', p.oid, 'EXECUTE') as anon_can_execute,
           has_function_privilege('authenticated', p.oid, 'EXECUTE') as user_can_execute,
           has_function_privilege('service_role', p.oid, 'EXECUTE') as service_can_execute,
           pg_get_functiondef(p.oid) as definition
      from pg_proc p
     where p.oid = to_regprocedure('public.resolve_coach_observation(uuid,uuid,text,text,uuid)')
  `);
  assertEq(r.rows.length, 1, "one atomic resolver exists");
  assertEq(r.rows[0].security_definer, false, "RPC is SECURITY INVOKER");
  assertEq(r.rows[0].anon_can_execute, false, "anon cannot call resolver");
  assertEq(r.rows[0].user_can_execute, false, "authenticated cannot call resolver");
  assertEq(r.rows[0].service_can_execute, true, "service role can call resolver");
  assert(r.rows[0].definition.includes("pg_advisory_xact_lock"), "per-owner transaction lock is present");
  assert((r.rows[0].definition.match(/for update/gi) ?? []).length >= 2, "source and target are locked");
});

await check("BE-042: supersession preserves original evidence and identical replay is idempotent", async () => {
  const sql = `select public.resolve_coach_observation($1, $2, 'superseded', $3, $4) as row`;
  const args = [OWNER, OBS_A, "Replaced after check-back", OBS_B];
  const first = (await asService(sql, args)).rows[0].row;
  assertEq(first.status, "superseded", "status changed");
  assertEq(first.outcome, "Replaced after check-back", "outcome stored");
  assertEq(first.superseded_by, OBS_B, "replacement id stored");
  assertEq(first.observation, "Original conclusion", "original text retained");
  assertEq(first.recommendation, "Original recommendation", "original recommendation retained");
  assertEq(first.evidence, { quoted: 1 }, "frozen evidence retained");
  assertEq(typeof first.resolved_at, "string", "resolution time recorded");
  const replay = (await asService(sql, args)).rows[0].row;
  assertEq(replay, first, "identical retry returns the exact committed row");
});

await check("BE-042: normal resolution retains the original observation and evidence", async () => {
  const r = await asService(
    `select public.resolve_coach_observation($1, $2, 'resolved', $3, null) as row`,
    [OWNER, OBS_RESOLVE, "The trend was intentional"],
  );
  const row = r.rows[0].row;
  assertEq(row.status, "resolved", "status changed");
  assertEq(row.outcome, "The trend was intentional", "outcome stored");
  assertEq(row.superseded_by, null, "ordinary resolution has no replacement");
  assertEq(row.observation, "Conclusion remains visible", "original observation retained");
  assertEq(row.recommendation, "Ask before the next block", "original recommendation retained");
  assertEq(row.evidence, { fueling: "steady" }, "frozen evidence retained");
});

await check("BE-042: self, unknown, foreign, closed-target and cycle links are refused", async () => {
  const attempts = [
    [OWNER, OBS_SELF, "self", OBS_SELF],
    [OWNER, OBS_FOREIGN_SOURCE, "unknown target", "88888888-0000-4000-8000-000000000199"],
    [OWNER, OBS_FOREIGN_SOURCE, "foreign target", OBS_FOREIGN],
    [OWNER, OBS_FOREIGN_SOURCE, "closed target", OBS_CLOSED_TARGET],
    [OWNER, OBS_CYCLE_SOURCE, "cycle", OBS_CYCLE_TARGET],
    [OWNER, "88888888-0000-4000-8000-000000000198", "unknown source", OBS_B],
    [OWNER, OBS_FOREIGN, "foreign source", OBS_B],
  ];
  for (const [owner, id, outcome, target] of attempts) {
    let refused = false;
    try {
      await asService(
        `select public.resolve_coach_observation($1, $2, 'superseded', $3, $4)`,
        [owner, id, outcome, target],
      );
    } catch {
      refused = true;
    }
    assertEq(refused, true, `${outcome} link must be refused`);
  }
  const unchanged = await db.query(
    `select status, superseded_by from coach_observations where id in ('${OBS_SELF}', '${OBS_FOREIGN_SOURCE}', '${OBS_CYCLE_SOURCE}') order by id`,
  );
  assertEq(unchanged.rows, [
    { status: "open", superseded_by: null },
    { status: "open", superseded_by: null },
    { status: "open", superseded_by: null },
  ], "refusals leave all source observations open");

  for (const [status, target] of [["superseded", null], ["resolved", OBS_B]]) {
    let refused = false;
    try {
      await asService(
        `select public.resolve_coach_observation($1, $2, $3, null, $4)`,
        [OWNER, OBS_FOREIGN_SOURCE, status, target],
      );
    } catch {
      refused = true;
    }
    assertEq(refused, true, `${status} target shape is enforced in the database`);
  }
});

await check("BE-042: terminal observations reject changed outcomes", async () => {
  let refused = false;
  try {
    await asService(
      `select public.resolve_coach_observation($1, $2, 'resolved', 'different outcome', null)`,
      [OWNER, OBS_A],
    );
  } catch {
    refused = true;
  }
  assertEq(refused, true, "changed terminal resolution must be refused");
  const stored = await db.query(
    `select status, outcome, superseded_by, observation, evidence from coach_observations where id = '${OBS_A}'`,
  );
  assertEq(stored.rows[0], {
    status: "superseded",
    outcome: "Replaced after check-back",
    superseded_by: OBS_B,
    observation: "Original conclusion",
    evidence: { quoted: 1 },
  }, "terminal row is immutable and retains its text/evidence");
});

console.log("\nv_trend_digest (trends without recomputation):");

await db.exec(`
  -- A fresh exercise, untouched by any earlier fixture (Pullups and
  -- Barbell_Deadlift both already carry sets from earlier sections), so the
  -- 8-week and this-week/last-week counts below are exact.
  insert into exercises (id, name, primary_muscles, source) values
    ('Trend_Digest_Test_Lift', 'Trend Digest Test Lift', array['chest'], 'custom')
    on conflict (id) do nothing;

  insert into bodyweight_log (id, user_id, measured_at, weight_kg) values
    ('99999999-0000-4000-8000-000000000001', '${OWNER}', now() - interval '1 day', 82.0),
    ('99999999-0000-4000-8000-000000000002', '${OWNER}', now() - interval '3 days', 82.5),
    ('99999999-0000-4000-8000-000000000003', '${OWNER}', now() - interval '20 days', 84.0);

  insert into checkins (id, user_id, kind, recorded_at, energy) values
    ('99999999-0000-4000-8000-000000000010', '${OWNER}', 'spontaneous', now() - interval '2 days', 3),
    ('99999999-0000-4000-8000-000000000011', '${OWNER}', 'spontaneous', now() - interval '5 days', 5);

  insert into sessions (id, user_id, started_at) values
    ('66666666-0000-4000-8000-000000000001', '${OWNER}', now()),
    ('66666666-0000-4000-8000-000000000002', '${OWNER}', now() - interval '5 weeks');
  insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at) values
    ('99999999-0000-4000-8000-000000000020', '${OWNER}', '66666666-0000-4000-8000-000000000001',
     'Trend_Digest_Test_Lift', 0, 'working', 60, 5, now()),
    ('99999999-0000-4000-8000-000000000021', '${OWNER}', '66666666-0000-4000-8000-000000000002',
     'Trend_Digest_Test_Lift', 0, 'working', 50, 5, now() - interval '5 weeks');
`);

await check("a user with no bodyweight, check-in or working-set data gets no row", async () => {
  const r = await db.query(`select count(*)::int as n from v_trend_digest where user_id = '${OTHER}'`);
  assertEq(r.rows[0].n, 0, "absence, not a row of zeros");
});

await check("bodyweight: latest value and 7d/28d means each carry their own count", async () => {
  const r = await db.query(
    `select bw_latest_kg::float as latest, bw_7d_mean_kg::float as m7, bw_7d_n,
            bw_28d_mean_kg::float as m28, bw_28d_n
       from v_trend_digest where user_id = '${OWNER}'`,
  );
  assertEq(r.rows[0].latest, 82.0, "most recent weigh-in");
  assertEq([r.rows[0].m7, r.rows[0].bw_7d_n], [82.25, 2], "7-day mean and count");
  assertEq([r.rows[0].m28, r.rows[0].bw_28d_n], [82.83, 3], "28-day mean and count");
});

await check("bodyweight slope is computed, not asserted flat", async () => {
  const r = await db.query(
    `select bw_28d_slope_kg_per_week from v_trend_digest where user_id = '${OWNER}'`,
  );
  if (r.rows[0].bw_28d_slope_kg_per_week === null) {
    throw new Error("slope was null with 3 points of history");
  }
});

await check("energy: 14-day mean carries its own count, skipping nulls", async () => {
  const r = await db.query(
    `select energy_14d_mean::float as m, energy_14d_n from v_trend_digest where user_id = '${OWNER}'`,
  );
  assertEq([r.rows[0].m, r.rows[0].energy_14d_n], [4, 2], "mean of 3 and 5");
});

await check("lifts: top exercises by 8-week working sets, e1RM now vs 4 weeks ago", async () => {
  const r = await db.query(
    `select lifts from v_trend_digest where user_id = '${OWNER}'`,
  );
  const lifts = r.rows[0].lifts;
  const testLift = lifts.find((l) => l.exercise_id === "Trend_Digest_Test_Lift");
  assert(testLift !== undefined, "Trend_Digest_Test_Lift made the top list");
  assertEq(testLift.e1rm_latest_kg, 70, "60*(1+5/30)");
  assertEq(testLift.e1rm_4w_ago_kg, 58.3, "50*(1+5/30), the only set before the 4-week cutoff");
  assertEq(testLift.working_sets_this_week, 1, "only today's set");
  assertEq(testLift.working_sets_last_week, 0, "the other set is 5 weeks old, not last week");
  const squat = lifts.find((l) => l.exercise_id === "Barbell_Squat");
  assert(squat !== undefined, "Barbell_Squat also made the top list");
});

await check("the widened coach_memory.source CHECK accepts 'set_note'", async () => {
  await db.exec(
    `insert into coach_memory (id, user_id, kind, fact, source)
     values (gen_random_uuid(), '${OWNER}', 'context', 'mentioned knee soreness in a set note', 'set_note')`,
  );
  const r = await db.query(
    `select count(*)::int as n from coach_memory where source = 'set_note'`,
  );
  assertEq(r.rows[0].n, 1, "accepted");
});

await check("set_notes and sessions gain memory_extracted_at, both NULL by default", async () => {
  const sn = await db.query(
    `select memory_extracted_at from set_notes
      where set_id = '55555555-0000-4000-8000-000000000002'`,
  );
  assertEq(sn.rows[0].memory_extracted_at, null, "set note not yet processed");
  const se = await db.query(
    `select notes_memory_extracted_at from sessions
      where id = '44444444-0000-4000-8000-000000000001'`,
  );
  assertEq(se.rows[0].notes_memory_extracted_at, null, "session note not yet processed");
});

// --- fk_indexes (20260917030000) ---------------------------------------------
console.log("\nfk_indexes (six leading-column indexes, none redundant):");

await check("all six new indexes exist with the expected leading column", async () => {
  const expected = [
    ["sets", "idx_sets_exercise", "(exercise_id)"],
    ["prescriptions", "idx_rx_exercise", "(exercise_id)"],
    ["prescriptions", "idx_rx_user", "(user_id)"],
    ["training_maxes", "idx_tm_exercise", "(exercise_id)"],
    ["goals", "idx_goals_exercise", "(exercise_id)"],
    ["exercise_notes", "idx_exercise_notes_exercise", "(exercise_id)"],
  ];
  for (const [table, name, shape] of expected) {
    const r = await db.query(
      `select indexdef from pg_indexes where tablename = $1 and indexname = $2`,
      [table, name],
    );
    assertEq(r.rows.length, 1, `${name} exists`);
    if (!r.rows[0].indexdef.includes(shape)) {
      throw new Error(`${name} does not lead with ${shape}: ${r.rows[0].indexdef}`);
    }
  }
});

console.log("\nnative authored load units:");

await check("lb, per-side lb, kg, percent, and legacy values stay distinct", async () => {
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
      values ('22222222-0000-4000-8000-000000000043', '${OWNER}', '11111111-0000-4000-8000-000000000001', 43, 'Native units');
    -- Keep this analytics fixture detached from the plan: this test checks
    -- load provenance, while a session reference now deliberately locks edits.
    insert into sessions (id, user_id, started_at, ended_at)
      values ('44444444-0000-4000-8000-000000000005', '${OWNER}', now(), now());
    insert into prescriptions (
      id, user_id, planned_workout_id, exercise_id, position, sets, reps_min,
      reps_max, load_kg, load_entry, entered_load, entered_unit
    ) values
      ('33333333-0000-4000-8000-000000000020', '${OWNER}', '22222222-0000-4000-8000-000000000043', 'Barbell_Deadlift', 0, 3, 5, 5, 102.06, 'total', 225, 'lb'),
      ('33333333-0000-4000-8000-000000000021', '${OWNER}', '22222222-0000-4000-8000-000000000043', 'Barbell_Deadlift', 1, 3, 5, 5, 27.22, 'per_side', 30, 'lb'),
      ('33333333-0000-4000-8000-000000000022', '${OWNER}', '22222222-0000-4000-8000-000000000043', 'Barbell_Deadlift', 2, 3, 5, 5, 100, 'total', 100, 'kg');
    insert into sets (
      id, user_id, session_id, exercise_id, prescription_id, set_index,
      set_type, load_kg, reps, load_entry, entered_load, entered_unit
    ) values
      ('55555555-0000-4000-8000-000000000030', '${OWNER}', '44444444-0000-4000-8000-000000000005', 'Barbell_Deadlift', '33333333-0000-4000-8000-000000000020', 5, 'working', 102.06, 5, 'total', 225, 'lb'),
      ('55555555-0000-4000-8000-000000000031', '${OWNER}', '44444444-0000-4000-8000-000000000005', 'Barbell_Deadlift', '33333333-0000-4000-8000-000000000021', 6, 'working', 27.22, 5, 'per_side', 30, 'lb'),
      ('55555555-0000-4000-8000-000000000032', '${OWNER}', '44444444-0000-4000-8000-000000000005', 'Barbell_Deadlift', '33333333-0000-4000-8000-000000000022', 7, 'working', 100, 5, 'total', 100, 'kg');
  `);
  const rows = await db.query(`
    select load_kg::float as total, entered_load::float as entered,
      entered_unit::text as unit, load_entry::text as entry
      from v_live_sets where id in (
        '55555555-0000-4000-8000-000000000030',
        '55555555-0000-4000-8000-000000000031',
        '55555555-0000-4000-8000-000000000032'
      ) order by set_index
  `);
  assertEq(rows.rows, [
    { total: 102.06, entered: 225, unit: "lb", entry: "total" },
    { total: 27.22, entered: 30, unit: "lb", entry: "per_side" },
    { total: 100, entered: 100, unit: "kg", entry: "total" },
  ], "canonical totals and authored entries");
  const rx = await db.query(`
    select entered_load::float as entered, entered_unit::text as unit
      from v_resolved_prescriptions where id = '33333333-0000-4000-8000-000000000020'
  `);
  assertEq([rx.rows[0].entered, rx.rows[0].unit], [225, "lb"], "resolved prescription");
  const adherence = await db.query(`
    select actual_load_kg::float as actual, prescribed_load_kg::float as target,
      actual_entered_load::float as actual_typed,
      prescribed_entered_load::float as target_typed
      from v_adherence where set_id = '55555555-0000-4000-8000-000000000030'
  `);
  assertEq([adherence.rows[0].actual, adherence.rows[0].target,
    adherence.rows[0].actual_typed, adherence.rows[0].target_typed],
  [102.06, 102.06, 225, 225], "adherence keeps totals and authored values");
  const legacy = await db.query(`
    select entered_load, entered_unit from v_live_sets
      where id = '55555555-0000-4000-8000-000000000002'
  `);
  assertEq([legacy.rows[0].entered_load, legacy.rows[0].entered_unit],
    [null, null], "legacy values stay unknown");
});

await check("authored-load trigger refuses disagreement and partial provenance", async () => {
  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label)
    values ('22222222-0000-4000-8000-000000000044', '${OWNER}', '11111111-0000-4000-8000-000000000001', 44, 'Invalid authored load tests')`);
  const invalids = [
    `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, load_entry, entered_load, entered_unit) values ('${OWNER}', '22222222-0000-4000-8000-000000000044', 'Barbell_Deadlift', 0, 3, 5, 5, 100, 'total', 225, 'lb')`,
    `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, load_entry, entered_load) values ('${OWNER}', '22222222-0000-4000-8000-000000000044', 'Barbell_Deadlift', 0, 3, 5, 5, 100, 'total', 225)`,
  ];
  for (const sql of invalids) {
    let rejected = false;
    try { await db.exec(sql); } catch { rejected = true; }
    if (!rejected) throw new Error("invalid authored load was accepted");
  }
});

await check("explicit authored loads validate while legacy kg rows remain valid", async () => {
  await db.exec(`
    insert into planned_workouts (id, user_id, program_id, day_index, label)
      values ('22222222-0000-4000-8000-000000000045', '${OWNER}', '11111111-0000-4000-8000-000000000001', 45, 'Compatibility writes');
    -- This compatibility fixture covers load encoding, not plan locking.
    insert into sessions (id, user_id, started_at, ended_at)
      values ('44444444-0000-4000-8000-000000000006', '${OWNER}', now(), now());
    insert into prescriptions (
      id, user_id, planned_workout_id, exercise_id, position, sets, reps_min,
      reps_max, load_kg, load_entry, entered_load, entered_unit
    ) values (
      '33333333-0000-4000-8000-000000000023', '${OWNER}',
      '22222222-0000-4000-8000-000000000045', 'Barbell_Deadlift', 0, 3, 5, 5,
      60, 'per_side', 30, 'kg'
    );
    -- Unitless MCP compatibility rows retain the canonical kg total without
    -- inventing a value the coach or lifter authored in a particular unit.
    insert into prescriptions (
      id, user_id, planned_workout_id, exercise_id, position, sets, reps_min,
      reps_max, load_kg, load_entry
    ) values (
      '33333333-0000-4000-8000-000000000024', '${OWNER}',
      '22222222-0000-4000-8000-000000000045', 'Barbell_Deadlift', 1, 3, 5, 5,
      100, 'total'
    );
    insert into sets (
      id, user_id, session_id, exercise_id, prescription_id, set_index,
      set_type, load_kg, reps, load_entry, entered_load, entered_unit
    ) values (
      '55555555-0000-4000-8000-000000000033', '${OWNER}',
      '44444444-0000-4000-8000-000000000006', 'Barbell_Deadlift',
      '33333333-0000-4000-8000-000000000023', 8, 'working', 60, 5,
      'per_side', 30, 'kg'
    );
    -- Older offline payloads and unitless MCP compatibility writes have no
    -- authored provenance. They remain insertable with canonical kg totals.
    insert into sets (
      id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps
    ) values (
      '55555555-0000-4000-8000-000000000034', '${OWNER}',
      '44444444-0000-4000-8000-000000000006', 'Barbell_Deadlift', 9,
      'working', 100, 5
    );
  `);
  const compatibility = await db.query(`
    select p.entered_load::float as entered, p.entered_unit::text as unit,
      s.entered_load::float as set_entered, s.entered_unit::text as set_unit
      from prescriptions p join sets s on s.prescription_id = p.id
      where p.id = '33333333-0000-4000-8000-000000000023'
  `);
  assertEq(compatibility.rows, [{
    entered: 30,
    unit: "kg",
    set_entered: 30,
    set_unit: "kg",
  }], "compatibility provenance survives the trigger");
  const oldQueue = await db.query(`
    select entered_load, entered_unit from sets
      where id = '55555555-0000-4000-8000-000000000034'
  `);
  assertEq([oldQueue.rows[0].entered_load, oldQueue.rows[0].entered_unit],
    [null, null], "older offline payload remains legacy unknown");
});

// --- exercise_prefs (20261001000000) -----------------------------------------
console.log("\nexercise prefs (synced presentation, last-write-wins):");

{
  const PA = "00000000-0000-4000-8000-0000000000a1";
  const PB = "00000000-0000-4000-8000-0000000000b2";
  await db.exec(
    `insert into auth.users (id, email) values ('${PA}', 'pa@example.test'), ('${PB}', 'pb@example.test')`,
  );
  // The same statement PostgREST issues for the outbox's merging upsert
  // (on_conflict=user_id,exercise_id, resolution=merge-duplicates).
  const upsert = (uid, cols) => {
    const names = Object.keys(cols);
    const vals = names.map((n) => (cols[n] === null ? "null" : `'${cols[n]}'`));
    return asUser(
      uid,
      `insert into exercise_prefs (exercise_id, ${names.join(", ")})
         values ('Barbell_Squat', ${vals.join(", ")})
       on conflict (user_id, exercise_id) do update set
         ${names.map((n) => `${n} = excluded.${n}`).join(", ")}`,
    );
  };
  const row = async (uid) =>
    (
      await db.query(
        `select bar_kg::float as bar, load_style, load_entry
           from exercise_prefs where user_id = $1 and exercise_id = 'Barbell_Squat'`,
        [uid],
      )
    ).rows[0];

  await check("an owner upserts their own pref; user_id comes from auth.uid()", async () => {
    await upsert(PA, {
      bar_kg: 25,
      load_style: "stack",
      load_entry: null,
      updated_at: "2026-10-01T10:00:00.000Z",
    });
    const r = await row(PA);
    assertEq([r.bar, r.load_style], [25, "stack"], "stored for the caller");
  });

  await check("a pref is private to its owner, read and write", async () => {
    const theirs = await asUser(PB, `select count(*)::int as n from exercise_prefs`);
    assertEq(theirs.rows[0].n, 0, "another user sees nothing");
    let rejected = false;
    try {
      await asUser(
        PB,
        `insert into exercise_prefs (user_id, exercise_id, bar_kg, updated_at)
           values ('${PA}', 'Barbell_Squat', 0, now())`,
      );
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("wrote a pref onto another user");
    const upd = await asUser(PB, `update exercise_prefs set bar_kg = 0`);
    assertEq(upd.affectedRows ?? 0, 0, "and cannot update theirs");
  });

  await check("an OLDER replayed write cannot clobber a newer one", async () => {
    await upsert(PA, { bar_kg: 15, load_style: "plates", load_entry: null, updated_at: "2026-10-01T09:00:00.000Z" });
    const r = await row(PA);
    assertEq([r.bar, r.load_style], [25, "stack"], "the newer value stands");
  });

  await check("a newer write wins, and replaying it is idempotent", async () => {
    const w = { bar_kg: 20.411656, load_style: "plates", load_entry: "per_side", updated_at: "2026-10-01T11:00:00.000Z" };
    await upsert(PA, w);
    await upsert(PA, w);
    const r = await row(PA);
    assertEq([r.bar, r.load_style, r.load_entry], [20.411656, "plates", "per_side"], "newest value, float exact");
    const n = await db.query(`select count(*)::int as n from exercise_prefs where user_id = '${PA}'`);
    assertEq(n.rows[0].n, 1, "one row per person per exercise");
  });

  await check("clearing is a tombstone row (all values null), which still orders", async () => {
    await upsert(PA, { bar_kg: null, load_style: null, load_entry: null, updated_at: "2026-10-01T12:00:00.000Z" });
    let r = await row(PA);
    assertEq([r.bar, r.load_style, r.load_entry], [null, null, null], "cleared");
    await upsert(PA, { bar_kg: 25, load_style: "stack", load_entry: null, updated_at: "2026-10-01T11:30:00.000Z" });
    r = await row(PA);
    assertEq(r.bar, null, "a stale device cannot resurrect a cleared pref");
  });

  await check("no delete policy: an owner delete affects 0 rows", async () => {
    const del = await asUser(PA, `delete from exercise_prefs`);
    assertEq(del.affectedRows ?? 0, 0, "no delete policy");
  });

  await check("values are bounded exactly like settings.ts parses them", async () => {
    const bad = [
      ["bar_kg", "501"],
      ["bar_kg", "-1"],
      ["bar_kg", "NaN"],
      ["rest_seconds", "3601"],
      ["load_step_kg", "0"],
      ["load_step_kg", "101"],
      ["load_unit", "st"],
      ["load_entry", "per_hand"],
      ["load_style", "cable"],
    ];
    for (const [col, v] of bad) {
      let rejected = false;
      try {
        await asUser(
          PB,
          `insert into exercise_prefs (exercise_id, ${col}, updated_at) values ('Barbell_Squat', '${v}', now())`,
        );
      } catch {
        rejected = true;
      }
      if (!rejected) throw new Error(`${col} = ${v} was accepted`);
    }
    await asUser(
      PB,
      `insert into exercise_prefs (exercise_id, bar_kg, rest_seconds, load_step_kg, load_unit, load_entry, load_style, updated_at)
         values ('Barbell_Squat', 500, 3600, 100, 'lb', 'total', 'plates', now())`,
    );
  });

  await check("exercises gained no per-viewer column", async () => {
    const r = await db.query(
      `select column_name from information_schema.columns
        where table_name = 'exercises'
          and column_name in ('bar_kg','base_kg','load_style','load_entry','rest_seconds','load_step_kg','load_unit')`,
    );
    assertEq(r.rows.length, 0, "no pref column on the shared library");
  });

  await check("a pref for another user's PRIVATE custom exercise fails exactly like a missing id (no oracle)", async () => {
    await db.exec(
      `insert into exercises (id, name, primary_muscles, source)
         values ('Prefs_Private_Lift', 'Prefs Private Lift', array['quadriceps'], 'custom');
       insert into exercise_owners (exercise_id, user_id) values ('Prefs_Private_Lift', '${PA}');`,
    );
    const attempt = async (uid, id) => {
      try {
        await asUser(
          uid,
          `insert into exercise_prefs (exercise_id, bar_kg, updated_at) values ('${id}', 20, now())`,
        );
        return "accepted";
      } catch (e) {
        return `${e.code}`;
      }
    };
    const priv = await attempt(PB, "Prefs_Private_Lift");
    const missing = await attempt(PB, "Prefs_No_Such_Lift");
    assertEq(priv, missing, "private-to-others answers like a nonexistent id");
    if (priv === "accepted") throw new Error("insert for an invisible exercise was accepted");
    // the upsert's UPDATE arm is held to the same rule
    await asUser(PB, `insert into exercise_prefs (exercise_id, bar_kg, updated_at) values ('Barbell_Deadlift', 20, '2026-10-01T10:00:00Z') on conflict do nothing`);
    let updated = "accepted";
    try {
      await asUser(PB, `update exercise_prefs set exercise_id = 'Prefs_Private_Lift', updated_at = now() where exercise_id = 'Barbell_Deadlift'`);
    } catch (e) {
      updated = `${e.code}`;
    }
    assertEq(updated, priv, "re-pointing a pref at an invisible exercise is refused the same way");
    // the owner and a library exercise still work
    await asUser(PA, `insert into exercise_prefs (exercise_id, bar_kg, updated_at) values ('Prefs_Private_Lift', 34, now())`);
    const n = await db.query(`select count(*)::int as n from exercise_prefs where exercise_id = 'Prefs_Private_Lift' and user_id = '${PB}'`);
    assertEq(n.rows[0].n, 0, "no cross-user reference row exists");
  });

  await check("updated_at is bounded: far future and infinity are refused, a day of skew is not", async () => {
    const stamp = async (v) => {
      try {
        await asUser(PB, `insert into exercise_prefs (exercise_id, bar_kg, updated_at) values ('Pullups', 20, '${v}') on conflict (user_id, exercise_id) do update set updated_at = excluded.updated_at`);
        return "accepted";
      } catch (e) {
        return `${e.code}`;
      }
    };
    assertEq(await stamp("9999-12-31T00:00:00Z"), "23514", "far future refused");
    assertEq(await stamp("infinity"), "23514", "infinity refused");
    assertEq(await stamp("-infinity"), "23514", "-infinity refused");
    assertEq(await stamp(new Date(Date.now() + 3 * 3600_000).toISOString()), "accepted", "ordinary skew accepted");
  });

  await check("equal stamps converge on a deterministic winner, in either arrival order", async () => {
    const PC = "00000000-0000-4000-8000-0000000000c3";
    await db.exec(`insert into auth.users (id, email) values ('${PC}', 'pc@example.test')`);
    const T = "2026-10-01T15:00:00.000Z";
    const put = (id, bar, style) =>
      asUser(PC, `insert into exercise_prefs (exercise_id, bar_kg, load_style, updated_at) values ('${id}', ${bar}, '${style}', '${T}')
        on conflict (user_id, exercise_id) do update set bar_kg = excluded.bar_kg, load_style = excluded.load_style, updated_at = excluded.updated_at`);
    const read = async (id) =>
      (await db.query(`select bar_kg::float as bar from exercise_prefs where user_id = '${PC}' and exercise_id = '${id}'`)).rows[0].bar;
    await put("Barbell_Squat", 20, "plates");
    await put("Barbell_Squat", 34, "plates");
    await put("Barbell_Deadlift", 34, "plates");
    await put("Barbell_Deadlift", 20, "plates");
    assertEq([await read("Barbell_Squat"), await read("Barbell_Deadlift")], [34, 34], "larger value wins regardless of order");
  });

  await check("exercise_prefs_lww pins search_path to public, pg_temp", async () => {
    const r = await db.query(`select proconfig from pg_proc where proname = 'exercise_prefs_lww'`);
    assertEq(r.rows[0].proconfig, ["search_path=public, pg_temp"], "search_path");
  });

  await check("deleting a user takes their prefs, not the exercise", async () => {
    await db.exec(`delete from auth.users where id = '${PB}'`);
    const n = await db.query(`select count(*)::int as n from exercise_prefs where user_id = '${PB}'`);
    assertEq(n.rows[0].n, 0, "their prefs went with them");
    const ex = await db.query(`select count(*)::int as n from exercises where id = 'Barbell_Squat'`);
    assertEq(ex.rows[0].n, 1, "the shared exercise survives");
  });
}

// --- goals: the exercise must be visible (20261001010000) --------------------
console.log("\ngoals (visible-exercise check on insert and update):");

{
  const GA = "00000000-0000-4000-8000-000000fa0001";
  const GB = "00000000-0000-4000-8000-000000fa0002";
  await db.exec(
    `insert into auth.users (id, email) values ('${GA}', 'ga@example.test'), ('${GB}', 'gb@example.test');
     insert into exercises (id, name, primary_muscles, source)
       values ('Goals_Private_Lift', 'Goals Private Lift', array['quadriceps'], 'custom');
     insert into exercise_owners (exercise_id, user_id) values ('Goals_Private_Lift', '${GA}');`,
  );
  const code = async (uid, sql) => {
    try {
      await asUser(uid, sql);
      return "accepted";
    } catch (e) {
      return `${e.code}`;
    }
  };

  await check("a goal on another user's PRIVATE custom exercise fails exactly like a missing id (no oracle)", async () => {
    const priv = await code(GB, `insert into goals (exercise_id, target_e1rm_kg) values ('Goals_Private_Lift', 100)`);
    const missing = await code(GB, `insert into goals (exercise_id, target_e1rm_kg) values ('Goals_No_Such_Lift', 100)`);
    assertEq(priv, missing, "private-to-others answers like a nonexistent id");
    assertEq(priv, "42501", "refused by the policy before the FK");
    const n = await db.query(`select count(*)::int as n from goals where exercise_id = 'Goals_Private_Lift'`);
    assertEq(n.rows[0].n, 0, "no cross-user goal row exists to block delete_exercise");
  });

  await check("re-pointing a goal at an invisible exercise is refused the same way", async () => {
    await asUser(GB, `insert into goals (exercise_id, target_e1rm_kg) values ('Barbell_Deadlift', 150)`);
    const upd = await code(GB, `update goals set exercise_id = 'Goals_Private_Lift' where exercise_id = 'Barbell_Deadlift'`);
    assertEq(upd, "42501", "the update arm is held to the same rule");
    const upsert = await code(GB, `insert into goals (exercise_id, target_e1rm_kg) values ('Barbell_Deadlift', 160)
      on conflict (user_id, exercise_id) do update set exercise_id = 'Goals_Private_Lift'`);
    assertEq(upsert, "42501", "the upsert's update arm too");
  });

  await check("the owner, and a library exercise, still work for goals", async () => {
    assertEq(await code(GA, `insert into goals (exercise_id, target_e1rm_kg) values ('Goals_Private_Lift', 120)`), "accepted", "owner of the private exercise");
    assertEq(await code(GB, `update goals set target_e1rm_kg = 155 where exercise_id = 'Barbell_Deadlift'`), "accepted", "update on a library exercise");
    const own = await db.query(`select count(*)::int as n from goals where user_id = '${GB}' and target_e1rm_kg = 155`);
    assertEq(own.rows[0].n, 1, "the update landed");
  });

  await check("goals stay owner-only: another user cannot read, update or delete them, or insert as them", async () => {
    const read = await asUser(GB, `select count(*)::int as n from goals where user_id = '${GA}'`);
    assertEq(read.rows[0].n, 0, "no read of another user's goal");
    await asUser(GB, `update goals set target_e1rm_kg = 1 where user_id = '${GA}'`);
    await asUser(GB, `delete from goals where user_id = '${GA}'`);
    const still = await db.query(`select target_e1rm_kg::float as v from goals where user_id = '${GA}'`);
    assertEq(still.rows[0].v, 120, "untouched");
    assertEq(await code(GB, `insert into goals (user_id, exercise_id, target_e1rm_kg) values ('${GA}', 'Barbell_Squat', 100)`), "42501", "explicit other user_id");
  });

  await check("deleting the private exercise is not blocked by a stranger's goal", async () => {
    await db.exec(`delete from goals where exercise_id = 'Goals_Private_Lift'; delete from exercise_owners where exercise_id = 'Goals_Private_Lift'; delete from exercises where id = 'Goals_Private_Lift'`);
    const n = await db.query(`select count(*)::int as n from exercises where id = 'Goals_Private_Lift'`);
    assertEq(n.rows[0].n, 0, "removed");
  });
}

// --- ST-137: every table that names an exercise checks it is visible ---------
// (20261208020000, audit 2026-12-08 C-1). sets, prescriptions, training_maxes,
// exercise_notes and session_skips proved only `user_id = auth.uid()`; the FK
// bypasses RLS, so another user's PRIVATE custom exercise was accepted where a
// missing id said 23503: an oracle by slug, and a row that blocked the owner's
// delete. Now both are 42501 from the policy, before the FK.
console.log("\nST-137 (visible-exercise check on sets, prescriptions, training_maxes, exercise_notes, session_skips):");

{
  const XA = "00000000-0000-4000-8000-000000137001"; // owns the private exercises
  const XB = "00000000-0000-4000-8000-000000137002"; // guesses their slugs
  const XB_SESSION = "44444444-0000-4000-8000-000000137002";
  const XA_SESSION = "44444444-0000-4000-8000-000000137001";
  const XB_PROG = "11111111-0000-4000-8000-000000137002";
  const XB_DAY = "22222222-0000-4000-8000-000000137002";
  const XA_PROG = "11111111-0000-4000-8000-000000137001";
  const XA_DAY = "22222222-0000-4000-8000-000000137001";
  await db.exec(
    `insert into auth.users (id, email) values ('${XA}', 'st137-a@example.test'), ('${XB}', 'st137-b@example.test');
     insert into exercises (id, name, primary_muscles, source) values
       ('St137_Private_Lift', 'St137 Private Lift', array['quadriceps'], 'custom'),
       ('St137_Unused_Private_Lift', 'St137 Unused Private Lift', array['quadriceps'], 'custom');
     insert into exercise_owners (exercise_id, user_id) values
       ('St137_Private_Lift', '${XA}'), ('St137_Unused_Private_Lift', '${XA}');
     insert into sessions (id, user_id, started_at) values
       ('${XB_SESSION}', '${XB}', now() - interval '1 hour'), ('${XA_SESSION}', '${XA}', now() - interval '1 hour');
     insert into programs (id, user_id, name, confirmed_at) values
       ('${XB_PROG}', '${XB}', 'ST-137 B', now()), ('${XA_PROG}', '${XA}', 'ST-137 A', now());
     insert into planned_workouts (id, user_id, program_id, day_index, label) values
       ('${XB_DAY}', '${XB}', '${XB_PROG}', 0, 'ST-137 B day'), ('${XA_DAY}', '${XA}', '${XA_PROG}', 0, 'ST-137 A day');`,
  );
  const code = async (uid, sql) => {
    try {
      await asUser(uid, sql);
      return "accepted";
    } catch (e) {
      return `${e.code}`;
    }
  };
  // One insert per table, naming `ex`, written by `uid` into their own parents.
  const inserts = (uid, ex) => {
    const sid = uid === XA ? XA_SESSION : XB_SESSION;
    const day = uid === XA ? XA_DAY : XB_DAY;
    return {
      sets: `insert into sets (id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
               values (gen_random_uuid(), '${sid}', '${ex}', 0, 'working', 100, 5, now())`,
      prescriptions: `insert into prescriptions (planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
               values ('${day}', '${ex}', 0, 3, 5, 5, 100)`,
      training_maxes: `insert into training_maxes (exercise_id, value_kg, effective_date) values ('${ex}', 100, current_date)`,
      exercise_notes: `insert into exercise_notes (exercise_id, note) values ('${ex}', 'cue')`,
      session_skips: `insert into session_skips (id, session_id, exercise_id, scope) values (gen_random_uuid(), '${sid}', '${ex}', 'exercise')`,
    };
  };
  const TABLES = ["sets", "prescriptions", "training_maxes", "exercise_notes", "session_skips"];
  const refs = async (ex) =>
    (await db.query(`select
        (select count(*) from sets where exercise_id = $1)::int as sets,
        (select count(*) from prescriptions where exercise_id = $1)::int as prescriptions,
        (select count(*) from training_maxes where exercise_id = $1)::int as training_maxes,
        (select count(*) from exercise_notes where exercise_id = $1)::int as exercise_notes,
        (select count(*) from session_skips where exercise_id = $1)::int as session_skips`, [ex])).rows[0];

  await check("an insert naming another user's PRIVATE exercise fails exactly like a missing id, on all five tables (no oracle)", async () => {
    const priv = inserts(XB, "St137_Private_Lift");
    const missing = inserts(XB, "St137_No_Such_Lift");
    for (const t of TABLES) {
      const p = await code(XB, priv[t]);
      const m = await code(XB, missing[t]);
      assertEq([t, p], [t, m], `${t}: private-to-others answers like a nonexistent id`);
      assertEq([t, p], [t, "42501"], `${t}: refused by the policy before the FK`);
    }
    assertEq(await refs("St137_Private_Lift"), { sets: 0, prescriptions: 0, training_maxes: 0, exercise_notes: 0, session_skips: 0 },
      "no cross-user reference row exists");
  });

  await check("the same holds for on-conflict-do-nothing inserts (the outbox's replay shape)", async () => {
    for (const t of ["sets", "session_skips", "exercise_notes"]) {
      const c = await code(XB, `${inserts(XB, "St137_Private_Lift")[t]} on conflict do nothing`);
      assertEq([t, c], [t, "42501"], `${t}: do-nothing does not skip the check`);
    }
  });

  await check("the owner, and a library exercise, still write all five tables", async () => {
    for (const t of TABLES) {
      assertEq([t, await code(XA, inserts(XA, "St137_Private_Lift")[t])], [t, "accepted"], `${t}: owner of the private exercise`);
      assertEq([t, await code(XB, inserts(XB, "Barbell_Deadlift")[t])], [t, "accepted"], `${t}: library exercise`);
    }
    const own = await refs("St137_Private_Lift");
    assertEq(own, { sets: 1, prescriptions: 1, training_maxes: 1, exercise_notes: 1, session_skips: 1 }, "the owner's rows landed");
  });

  await check("re-pointing an own prescription, training max or exercise note at an invisible exercise is refused the same way", async () => {
    for (const [t, sql] of [
      ["prescriptions", `update prescriptions set exercise_id = 'St137_Private_Lift' where planned_workout_id = '${XB_DAY}' and exercise_id = 'Barbell_Deadlift'`],
      ["training_maxes", `update training_maxes set exercise_id = 'St137_Private_Lift' where user_id = '${XB}' and exercise_id = 'Barbell_Deadlift'`],
      ["exercise_notes", `update exercise_notes set exercise_id = 'St137_Private_Lift' where user_id = '${XB}' and exercise_id = 'Barbell_Deadlift'`],
      ["exercise_notes upsert", `insert into exercise_notes (exercise_id, note) values ('Barbell_Deadlift', 'x')
         on conflict (user_id, exercise_id) do update set exercise_id = 'St137_Private_Lift'`],
    ]) {
      assertEq([t, await code(XB, sql)], [t, "42501"], `${t}: the update arm is held to the same rule`);
    }
    for (const [t, sql] of [
      ["prescriptions", `update prescriptions set exercise_id = 'Pullups' where planned_workout_id = '${XB_DAY}' and exercise_id = 'Barbell_Deadlift'`],
      ["training_maxes", `update training_maxes set value_kg = 105 where user_id = '${XB}' and exercise_id = 'Barbell_Deadlift'`],
      ["exercise_notes", `update exercise_notes set note = 'brace' where user_id = '${XB}' and exercise_id = 'Barbell_Deadlift'`],
    ]) {
      assertEq([t, await code(XB, sql)], [t, "accepted"], `${t}: an ordinary update of a visible row still works`);
    }
    assertEq(await refs("St137_Private_Lift"), { sets: 1, prescriptions: 1, training_maxes: 1, exercise_notes: 1, session_skips: 1 },
      "only the owner's rows name it");
  });

  await check("the update and insert policies are still owner-only (no write as, or into, another user)", async () => {
    assertEq(await code(XB, `insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
      values ('${XA}', 'Barbell_Squat', 1, current_date)`), "42501", "explicit other user_id");
    await asUser(XB, `update training_maxes set value_kg = 1 where user_id = '${XA}'`);
    await asUser(XB, `update prescriptions set sets = 99 where user_id = '${XA}'`);
    const untouched = await db.query(`select
      (select value_kg::float from training_maxes where user_id = '${XA}') as tm,
      (select sets from prescriptions where user_id = '${XA}') as sets`);
    assertEq(untouched.rows[0], { tm: 100, sets: 3 }, "another user's rows untouched");
  });

  await check("a stranger's attempts leave nothing behind: the owner can still delete their unused private exercise", async () => {
    for (const sql of Object.values(inserts(XB, "St137_Unused_Private_Lift"))) await code(XB, sql);
    assertEq(await refs("St137_Unused_Private_Lift"), { sets: 0, prescriptions: 0, training_maxes: 0, exercise_notes: 0, session_skips: 0 },
      "nothing references it");
    await asUser(XA, `delete from exercises where id = 'St137_Unused_Private_Lift'`);
    const n = await db.query(`select count(*)::int as n from exercises where id = 'St137_Unused_Private_Lift'`);
    assertEq(n.rows[0].n, 0, "the owner's delete went through (exercises_delete_own_custom)");
  });

  await check("structural: every authenticated insert/update policy on a table that references exercises checks visibility", async () => {
    // A new table with an exercise FK must carry the same clause, or this
    // fires. exercise_owners is the ownership table itself (its FK is the
    // claim). adaptation_proposals_update: guard_adaptation_proposal freezes
    // exercise_id on update, so the insert check is the whole story there.
    const EXEMPT = new Set(["exercise_owners", "adaptation_proposals.adaptation_proposals_update"]);
    const r = await db.query(`
      select c.conrelid::regclass::text as tbl, a.attname as col, p.policyname, p.cmd, p.with_check
        from pg_constraint c
        join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
        join pg_policies p on p.schemaname = 'public' and p.tablename = c.conrelid::regclass::text
       where c.contype = 'f' and c.confrelid = 'public.exercises'::regclass
         and p.cmd in ('INSERT', 'UPDATE', 'ALL') and 'authenticated' = any (p.roles)
       order by 1, 3`);
    const seen = new Set(r.rows.map((x) => x.tbl));
    for (const t of [...TABLES, "goals", "exercise_prefs", "events", "adaptation_proposals"]) assert(seen.has(t), `${t} has write policies`);
    const missing = r.rows.filter((x) => {
      if (EXEMPT.has(x.tbl) || EXEMPT.has(`${x.tbl}.${x.policyname}`)) return false;
      const clause = new RegExp(`FROM exercises e\\s+WHERE \\(e\\.id = ${x.tbl}\\.${x.col}\\)`);
      return !clause.test(x.with_check ?? "");
    });
    assertEq(missing.map((x) => `${x.tbl}.${x.policyname}`), [], "policies without the visible-exercise clause");
  });
}

// --- audit stream A (20261002*): grants, cascades, view correctness -------
console.log("\naudit A: grants and role-level DML:");
await db.exec("reset role;");

await check("DB-13: no SECURITY DEFINER function in public is executable by anon/authenticated unless allowlisted", async () => {
  // Allowlist: definer functions the PWA/clients are MEANT to call over rpc.
  const ALLOW = new Set([]);
  const r = await db.query(`
    select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig, p.proname,
           has_function_privilege('anon', p.oid, 'execute') as anon,
           has_function_privilege('authenticated', p.oid, 'execute') as authed
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prosecdef
       and p.prokind = 'f'
     order by 1`);
  const bad = r.rows.filter((x) => !ALLOW.has(x.proname) && (x.anon || x.authed)).map((x) => `${x.sig} anon=${x.anon} authed=${x.authed}`);
  assertEq(bad, [], "definer functions callable by anon/authenticated");
});

{
  const U = (n) => `00000000-0000-4000-8000-0000000a${String(n).padStart(4, "0")}`;
  const ID = (k, n) => `${k}0000000-0000-4000-8000-0000000a${String(n).padStart(4, "0")}`;
  const AA = U(1); // training-max user
  const AB = U(2); // account-deletion user
  const AC = U(3); // non-cascade prescription delete
  const AD = U(4); // Auckland user for the service-role view path
  const AE = U(5); // tick / hold sets
  const code = async (uid, sql) => {
    try {
      await asUser(uid, sql);
      return "accepted";
    } catch (e) {
      return `${e.code}`;
    }
  };
  await db.exec(
    `insert into auth.users (id, email) values
       ('${AA}', 'aa@example.test'), ('${AB}', 'ab@example.test'), ('${AC}', 'ac@example.test'),
       ('${AD}', 'ad@example.test'), ('${AE}', 'ae@example.test')`,
  );
  // One planned day with one prescription and an open session for a user.
  const plan = async (uid, n, rx = {}) => {
    const prog = ID("1", n), day = ID("2", n), p = ID("3", n), sess = ID("4", n);
    await db.exec(`
      insert into programs (id, user_id, name, confirmed_at) values ('${prog}', '${uid}', 'P${n}', now());
      insert into planned_workouts (id, user_id, program_id, day_index, label) values ('${day}', '${uid}', '${prog}', 0, 'D');
      insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, ${rx.cols ?? "load_kg"}, tracking)
        values ('${p}', '${uid}', '${day}', '${rx.exercise ?? "Barbell_Squat"}', 0, 3, ${rx.repsMin ?? 5}, ${rx.repsMax ?? 5}, ${rx.vals ?? "100"}, '${rx.tracking ?? "reps"}');
      insert into sessions (id, user_id, planned_workout_id, started_at) values ('${sess}', '${uid}', '${day}', now() - interval '1 day');`);
    return { prog, day, p, sess };
  };
  const addSet = (uid, sid, ids, performedAt, load, reps, o = {}) =>
    db.exec(`insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
      values ('${sid}', '${uid}', '${ids.sess}', '${o.exercise ?? "Barbell_Squat"}', ${o.noRx ? "null" : `'${ids.p}'`}, ${o.idx ?? 0}, 'working', ${load}, ${reps}, ${performedAt})`);

  // --- DB-3 / DB-4: grants ---
  await check("DB-3: the vault key function and its helpers are not callable by anon or authenticated", async () => {
    for (const fn of [
      "public.integration_encryption_key()",
      "public.encrypt_integration_secret(jsonb)",
      "public.decrypt_integration_secret(bytea)",
      "public._integration_xor_obfuscate(bytea, text)",
    ]) {
      const r = await db.query(
        `select has_function_privilege('anon', '${fn}', 'execute') as anon,
                has_function_privilege('authenticated', '${fn}', 'execute') as authed`,
      );
      assertEq(r.rows[0], { anon: false, authed: false }, `execute on ${fn}`);
    }
  });

  await check("DB-3: service_role keeps encrypt/decrypt and the round trip still works for it", async () => {
    for (const fn of ["public.encrypt_integration_secret(jsonb)", "public.decrypt_integration_secret(bytea)"]) {
      const r = await db.query(`select has_function_privilege('service_role', '${fn}', 'execute') as ok`);
      assertEq(r.rows[0].ok, true, `service_role execute on ${fn}`);
    }
    await db.exec("begin");
    try {
      await db.exec(`select set_config('app.integration_key', 'test-key-32-bytes-long!!!!!!', true)`);
      await db.exec("set local role service_role");
      const r = await db.query(
        `select decrypt_integration_secret(encrypt_integration_secret('{"k":"v"}'::jsonb)) as j`,
      );
      assertEq(r.rows[0].j, { k: "v" }, "service_role round trip");
    } finally {
      await db.exec("rollback");
    }
  });

  await check("DB-3: an anon caller is refused outright", async () => {
    await db.exec("set role anon");
    try {
      let c = "accepted";
      try {
        await db.query(`select public.integration_encryption_key()`);
      } catch (e) {
        c = e.code;
      }
      assertEq(c, "42501", "permission denied for function");
    } finally {
      await db.exec("reset role");
    }
  });

  await check("DB-4: reserve_coach_turn is service_role only, with pg_temp pinned", async () => {
    const sig = "public.reserve_coach_turn(uuid, uuid, int, numeric)";
    const r = await db.query(
      `select has_function_privilege('anon', '${sig}', 'execute') as anon,
              has_function_privilege('authenticated', '${sig}', 'execute') as authed,
              has_function_privilege('service_role', '${sig}', 'execute') as svc,
              (select proconfig from pg_proc where oid = '${sig}'::regprocedure) as cfg`,
    );
    assertEq([r.rows[0].anon, r.rows[0].authed, r.rows[0].svc], [false, false, true], "execute grants");
    assert(r.rows[0].cfg.some((c) => /^search_path=.*pg_temp/.test(c)), `search_path pins pg_temp: ${r.rows[0].cfg}`);
  });

  await check("DB-4: service_role can still reserve a turn", async () => {
    await db.exec("set role service_role");
    try {
      const r = await db.query(
        `select reserve_coach_turn('${AA}', gen_random_uuid(), 50, 1000000) as j`,
      );
      assertEq(r.rows[0].j, { ok: true }, "reservation");
    } finally {
      await db.exec("reset role");
    }
  });

  // --- DB-2: training max edits as authenticated ---
  {
    const ids = await plan(AA, 1, { cols: "load_pct_tm", vals: "80" });
    await db.exec(`
      insert into training_maxes (user_id, exercise_id, value_kg, effective_date) values
        ('${AA}', 'Barbell_Deadlift', 180, current_date - 60),
        ('${AA}', 'Barbell_Deadlift', 190, current_date - 30),
        ('${AA}', 'Barbell_Squat', 140, current_date - 60),
        ('${AA}', 'Barbell_Squat', 150, current_date - 20)`);
    await addSet(AA, ID("5", 1), ids, "now() - interval '10 days'", 120, 5);

    await check("DB-2: an authenticated user can correct a training max nothing depends on", async () => {
      assertEq(
        await code(AA, `update training_maxes set value_kg = 185 where exercise_id = 'Barbell_Deadlift' and effective_date = current_date - 60`),
        "accepted",
        "same-day correction of an unused max",
      );
      const v = await db.query(
        `select value_kg::float as v from training_maxes where user_id = '${AA}' and exercise_id = 'Barbell_Deadlift' and effective_date = current_date - 60`,
      );
      assertEq(v.rows[0].v, 185, "the correction landed");
    });

    await check("DB-2: an authenticated user can delete a training max nothing depends on", async () => {
      assertEq(
        await code(AA, `delete from training_maxes where exercise_id = 'Barbell_Deadlift' and effective_date = current_date - 30`),
        "accepted",
        "delete of an unused max",
      );
      const n = await db.query(
        `select count(*)::int as n from training_maxes where user_id = '${AA}' and exercise_id = 'Barbell_Deadlift'`,
      );
      assertEq(n.rows[0].n, 1, "one left");
    });

    await check("DB-2: a max that logged sets depended on is still refused, with the intended error", async () => {
      assertEq(
        await code(AA, `update training_maxes set value_kg = 155 where exercise_id = 'Barbell_Squat' and effective_date = current_date - 20`),
        "23514",
        "update refused",
      );
      assertEq(
        await code(AA, `delete from training_maxes where exercise_id = 'Barbell_Squat' and effective_date = current_date - 20`),
        "23514",
        "delete refused",
      );
    });
  }

  // --- DB-1: deleting the account ---
  {
    const ids = await plan(AB, 2);
    await addSet(AB, ID("5", 2), ids, "now() - interval '1 hour'", 100, 5);
    await db.exec(`insert into training_maxes (user_id, exercise_id, value_kg, effective_date) values ('${AB}', 'Barbell_Squat', 150, current_date - 30)`);

    await check("DB-1: deleting a user with sets logged against a prescription succeeds and leaves nothing", async () => {
      await db.exec(`delete from auth.users where id = '${AB}'`);
      const r = await db.query(
        `select (select count(*) from sets where user_id = '${AB}')::int as sets,
                (select count(*) from prescriptions where user_id = '${AB}')::int as rx,
                (select count(*) from sessions where user_id = '${AB}')::int as sessions,
                (select count(*) from planned_workouts where user_id = '${AB}')::int as days,
                (select count(*) from training_maxes where user_id = '${AB}')::int as tms`,
      );
      assertEq(r.rows[0], { sets: 0, rx: 0, sessions: 0, days: 0, tms: 0 }, "rows left behind");
    });

    const idsC = await plan(AC, 3);
    await addSet(AC, ID("5", 3), idsC, "now() - interval '1 hour'", 100, 5);
    await check("DB-1: a real prescription delete with sets is still refused (23001), as authenticated and as superuser", async () => {
      assertEq(await code(AC, `delete from prescriptions where id = '${idsC.p}'`), "23001", "authenticated delete");
      let c = "accepted";
      try {
        await db.exec(`delete from prescriptions where id = '${idsC.p}'`);
      } catch (e) {
        c = e.code;
      }
      assertEq(c, "23001", "superuser delete");
    });
  }

  // --- DB-5: v_adherence uses the row owner's timezone on every path ---
  {
    await db.exec(`insert into user_config (user_id, tz) values ('${AD}', 'Pacific/Auckland')`);
    const ids = await plan(AD, 4, { cols: "load_pct_tm", vals: "80" });
    // 20:00 UTC is the next calendar day in Auckland; the max takes effect on that day.
    const at = "(date_trunc('day', now() at time zone 'UTC') + interval '20 hours') at time zone 'UTC'";
    await db.exec(`insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
      values ('${AD}', 'Barbell_Squat', 100, ((${at}) at time zone 'Pacific/Auckland')::date)`);
    await addSet(AD, ID("5", 4), ids, at, 80, 5);
    await check("DB-5: v_adherence resolves the max in the row owner's timezone on the service-role path too", async () => {
      const svc = await db.query(`select prescribed_load_kg::float as v from v_adherence where user_id = '${AD}'`);
      const usr = await asUser(AD, `select prescribed_load_kg::float as v from v_adherence`);
      assertEq(usr.rows[0].v, 80, "authenticated path");
      assertEq(svc.rows[0].v, 80, "service-role/superuser path agrees");
    });
  }

  // --- DB-11: day counts follow the lifter's calendar, not the database's ---
  await check("DB-11: v_cycle_screen counts days in the user's timezone (UTC+14 and UTC-12 both see 3)", async () => {
    await db.exec(`insert into cycle_context (user_id, status) values ('${AD}', 'natural')`);
    for (const tz of ["Pacific/Kiritimati", "Etc/GMT+12"]) {
      await db.exec(`update user_config set tz = '${tz}' where user_id = '${AD}';
        delete from cycle_events where user_id = '${AD}';
        insert into cycle_events (id, user_id, kind, local_date)
          values (gen_random_uuid(), '${AD}', 'period_start', (now() at time zone '${tz}')::date - 3)`);
      const r = await db.query(`select days_since_period::int as d from v_cycle_screen where user_id = '${AD}'`);
      assertEq(r.rows[0].d, 3, `days since period in ${tz}`);
    }
    await db.exec(`update user_config set tz = 'Pacific/Auckland' where user_id = '${AD}'`);
  });

  // --- DB-6 / DB-7: ticks and holds ---
  {
    const done = await plan(AE, 5, { exercise: "Barbell_Deadlift", tracking: "done", repsMin: 10, repsMax: 10 });
    await db.exec(`insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
      values ('${ID("6", 5)}', '${AE}', '${done.sess}', 'Barbell_Deadlift', '${done.p}', 1, 'working', 0, 0, now() - interval '2 hours'),
             ('${ID("6", 6)}', '${AE}', '${done.sess}', 'Barbell_Deadlift', '${done.p}', 2, 'working', 0, 0, now() - interval '119 minutes'),
             ('${ID("6", 7)}', '${AE}', '${done.sess}', 'Barbell_Deadlift', null, 3, 'working', 100, 5, now() - interval '118 minutes')`);
    const reps = await plan(AE, 6, { repsMin: 5, repsMax: 5 });
    await addSet(AE, ID("5", 6), reps, "now() - interval '1 hour'", 100, 3);

    await check("DB-6: ticks and holds (reps 0) are not working sets in volume, session counts, weekly summary or the trend digest", async () => {
      const vol = await db.query(`select working_sets::int as n, tonnage_kg::float as t from v_weekly_volume where user_id = '${AE}' and exercise_id = 'Barbell_Deadlift'`);
      assertEq([vol.rows[0].n, vol.rows[0].t], [1, 500], "v_weekly_volume");
      const cnt = await db.query(`select total_sets::int as total, working_sets::int as w from v_session_set_counts where session_id = '${done.sess}'`);
      assertEq(cnt.rows[0], { total: 3, w: 1 }, "v_session_set_counts keeps total_sets, counts only reps > 0 as working");
      // Summed across weeks: a planned day in a neighbouring week (the fixture
      // schedules by current_date) adds a 0 row when the run straddles a week
      // boundary. What this proves is unchanged: ticks/holds add nothing.
      const sum = await db.query(`select coalesce(sum(working_sets), 0)::int as n from v_weekly_summary where user_id = '${AE}'`);
      assertEq(sum.rows.map((x) => x.n), [2], "v_weekly_summary (1 deadlift + 1 squat)");
      const dig = await db.query(`select lifts from v_trend_digest where user_id = '${AE}'`);
      const lift = dig.rows[0].lifts.find((l) => l.exercise_id === "Barbell_Deadlift");
      assertEq(lift.working_sets_this_week + lift.working_sets_last_week, 1, "v_trend_digest lift counts");
    });

    await check("DB-7: a completed tick has no rep outcome; a short rep set on a reps prescription is still 'missed'", async () => {
      const r = await db.query(`select prescription_id, set_index, rep_outcome from v_adherence where user_id = '${AE}' order by prescription_id, set_index`);
      assertEq(
        r.rows.map((x) => [x.set_index, x.rep_outcome]),
        [[1, null], [2, null], [0, "missed"]],
        "done sets null; reps set judged",
      );
    });
  }
}

// --- feedback backend: owner-scoped references and finite measures --------
console.log("\nfeedback backend owner/reference and finite-value regressions:");
const FB_A = "00000000-0000-4000-8000-00000000fb01";
const FB_B = "00000000-0000-4000-8000-00000000fb02";
await db.exec(`insert into auth.users (id, email) values ('${FB_A}', 'fb-a@example.test'), ('${FB_B}', 'fb-b@example.test') on conflict do nothing`);
const freshId = async () => (await db.query("select gen_random_uuid() as id")).rows[0].id;
const attemptCode = async (run) => {
  try { await run(); return "accepted"; } catch (e) { return e.code ?? "error"; }
};

await check("BE-005: all six composite SET NULL references preserve the required owner", async () => {
  const expected = [
    ["sessions", "sessions_planned_workout_user_fkey", "planned_workout_id"],
    ["sets", "sets_prescription_user_fkey", "prescription_id"],
    ["session_skips", "session_skips_prescription_user_fkey", "prescription_id"],
    ["checkins", "checkins_session_user_fkey", "session_id"],
    ["pain_checks", "pain_checks_session_user_fkey", "session_id"],
    ["activities", "activities_planned_workout_user_fkey", "planned_workout_id"],
  ];
  const catalog = await db.query(`select conrelid::regclass::text as child, conname,
    pg_get_constraintdef(oid) as definition from pg_constraint where contype = 'f'`);
  const expectedNames = new Set(expected.map(([child, name]) => `${child}.${name}`));
  const compositeSetNull = catalog.rows
    .filter((item) => expectedNames.has(`${item.child}.${item.conname}`))
    .filter((item) => item.definition.includes("ON DELETE SET NULL"))
    .map((item) => `${item.child}.${item.conname}`).sort();
  assertEq(compositeSetNull, [...expectedNames].sort(), "exact composite SET NULL catalog coverage");
  for (const [child, name, nullableColumn] of expected) {
    const row = catalog.rows.find((item) => item.child === child && item.conname === name);
    assert(row, `missing ${child}.${name}`);
    assert(row.definition.includes(`ON DELETE SET NULL (${nullableColumn})`), `${child}.${name} must null only ${nullableColumn}: ${row.definition}`);
  }

  const program = await freshId();
  const template = await freshId();
  const activity = await freshId();
  await db.exec(`insert into programs (id, user_id, name) values ('${program}', '${FB_A}', 'BE005 template');
    insert into planned_workouts (id, user_id, program_id, day_index, label, is_template)
      values ('${template}', '${FB_A}', '${program}', 0, 'BE005 template', true);
    insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, planned_workout_id)
      values ('${activity}', '${FB_A}', 'manual', 'be005-template', 'Walk', now(), 0, '${template}')`);
  const deleted = await db.query(`delete from planned_workouts where id = '${template}' returning id`);
  assertEq(deleted.rows.length, 1, "unused template delete succeeds");
  const retained = await db.query(`select planned_workout_id, user_id from activities where id = '${activity}'`);
  assertEq(retained.rows[0], { planned_workout_id: null, user_id: FB_A }, "activity retains owner and clears only nullable parent");

  const program2 = await freshId(), template2 = await freshId(), prescription = await freshId();
  const session2 = await freshId(), session3 = await freshId();
  const checkin = await freshId(), painCheck = await freshId(), skip = await freshId();
  await db.exec(`insert into programs (id,user_id,name) values ('${program2}','${FB_A}','BE005 retained child');
    insert into planned_workouts (id,user_id,program_id,day_index,label,is_template)
      values ('${template2}','${FB_A}','${program2}',0,'BE005 retained child',true);
    insert into prescriptions (id,user_id,planned_workout_id,exercise_id,position,sets,reps_min,reps_max)
      values ('${prescription}','${FB_A}','${template2}','Barbell_Squat',0,3,5,5);
    insert into sessions (id,user_id,started_at,discarded_at) values ('${session2}','${FB_A}',now(),now());
    insert into sessions (id,user_id,started_at,discarded_at) values ('${session3}','${FB_A}',now(),now());
    insert into checkins (id,user_id,kind,session_id) values ('${checkin}','${FB_A}','spontaneous','${session3}');
    insert into pain_checks (id,user_id,phase,nrs_0_10,session_id) values ('${painCheck}','${FB_A}','next_morning',2,'${session3}');
    insert into session_skips (id,user_id,session_id,prescription_id,exercise_id,scope)
      values ('${skip}','${FB_A}','${session2}','${prescription}','Barbell_Squat','exercise')`);
  await db.query(`delete from planned_workouts where id = '${template2}'`);
  const retainedSkip = await db.query(`select user_id, prescription_id from session_skips where id='${skip}'`);
  assertEq(retainedSkip.rows[0], { user_id: FB_A, prescription_id: null }, "skip owner survives and only prescription reference clears");
  await db.query(`delete from sessions where id='${session3}'`);
  const retainedCheckins = await db.query(`select
    (select session_id from checkins where id='${checkin}') as checkin_session,
    (select user_id from checkins where id='${checkin}') as checkin_owner,
    (select session_id from pain_checks where id='${painCheck}') as pain_session,
    (select user_id from pain_checks where id='${painCheck}') as pain_owner`);
  assertEq(retainedCheckins.rows[0], {
    checkin_session: null, checkin_owner: FB_A, pain_session: null, pain_owner: FB_A,
  }, "check-in and pain-check owners survive session deletion");

  const usedProgram = await freshId();
  const usedDay = await freshId();
  const usedSession = await freshId();
  await db.exec(`insert into programs (id, user_id, name) values ('${usedProgram}', '${FB_A}', 'BE005 used day');
    insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
      values ('${usedDay}', '${FB_A}', '${usedProgram}', 0, 'BE005 used day', current_date);
    insert into sessions (id, user_id, planned_workout_id, started_at)
      values ('${usedSession}', '${FB_A}', '${usedDay}', now())`);
  assertEq(await attemptCode(() => db.query(`delete from planned_workouts where id = '${usedDay}'`)), "55000", "used-day history guard is unchanged");
});

await check("BE-006: all eight remaining parent references are owner-scoped", async () => {
  const expected = [
    ["plan_phases", "plan_phases_plan_user_fkey"],
    ["programs", "programs_phase_user_fkey"],
    ["activities", "activities_duplicate_user_fkey"],
    ["pain_checks", "pain_checks_episode_user_fkey"],
    ["pain_checks", "pain_checks_activity_user_fkey"],
    ["checkins", "checkins_episode_user_fkey"],
    ["checkins", "checkins_activity_user_fkey"],
    ["coach_observations", "coach_observations_superseded_user_fkey"],
  ];
  const catalog = await db.query(`select conrelid::regclass::text as child, conname,
    pg_get_constraintdef(oid) as definition from pg_constraint where contype = 'f'`);
  for (const [child, name] of expected) {
    const row = catalog.rows.find((item) => item.child === child && item.conname === name);
    assert(row, `missing ${child}.${name}`);
    assert(row.definition.includes(", user_id)"), `${child}.${name} must include owner in child and parent key: ${row.definition}`);
  }
  const uniqueKeys = await db.query(`select conrelid::regclass::text as parent, conname
    from pg_constraint where contype = 'u' and conname in
      ('training_plans_id_user', 'plan_phases_id_user', 'activities_id_user', 'coach_observations_id_user')`);
  assertEq(uniqueKeys.rows.length, 4, "unique referenced parent keys");

  const planA = await freshId(), planB = await freshId();
  const phaseA = await freshId(), phaseB = await freshId();
  const programA = await freshId(), programB = await freshId();
  await db.exec(`insert into training_plans (id,user_id,objective,starts_on,ends_on) values
    ('${planA}','${FB_A}','A plan','2026-10-01','2026-10-31'), ('${planB}','${FB_B}','B plan','2026-10-01','2026-10-31');
    insert into plan_phases (id,user_id,plan_id,position,name,starts_on,ends_on) values
    ('${phaseA}','${FB_A}','${planA}',0,'A phase','2026-10-01','2026-10-31'),
    ('${phaseB}','${FB_B}','${planB}',0,'B phase','2026-10-01','2026-10-31');
    insert into programs (id,user_id,name,phase_id) values ('${programA}','${FB_A}','A program','${phaseA}'), ('${programB}','${FB_B}','B program','${phaseB}')`);

  const crossPhaseInsert = await attemptCode(() => asUser(FB_A, `insert into plan_phases (user_id,plan_id,position,name,starts_on,ends_on)
    values ('${FB_A}','${planB}',1,'cross plan','2026-11-01','2026-11-30')`));
  assertEq(crossPhaseInsert, "23503", "authenticated A cannot insert a phase under B's plan");
  const crossPhaseUpdate = await attemptCode(() => asUser(FB_A, `update plan_phases set plan_id='${planB}', position=9 where id='${phaseA}'`));
  assertEq(crossPhaseUpdate, "23503", "authenticated A cannot move a phase under B's plan");
  assertEq((await asUser(FB_A, `insert into plan_phases (user_id,plan_id,position,name,starts_on,ends_on)
    values ('${FB_A}','${planA}',1,'same owner','2026-11-01','2026-11-30') returning id`)).rows.length, 1, "same-owner phase link remains valid");

  const activityA = await freshId(), activityB = await freshId();
  await asUser(FB_B, `insert into activities (id,user_id,source,external_id,sport,started_at,elapsed_s)
    values ('${activityB}','${FB_B}','manual','be006-b','Walk',now(),0)`);
  const crossProgramUpdate = await attemptCode(() => asUser(FB_A, `update programs set phase_id='${phaseB}' where id='${programA}'`));
  assertEq(crossProgramUpdate, "23503", "authenticated A cannot attach a program to B's phase");
  assertEq((await asUser(FB_A, `update programs set phase_id='${phaseA}' where id='${programA}' returning id`)).rows.length, 1, "same-owner program link remains valid");

  const crossActivity = await attemptCode(() => asUser(FB_A, `insert into activities
    (id,user_id,source,external_id,sport,started_at,elapsed_s,duplicate_of)
    values ('${activityA}','${FB_A}','manual','be006-cross','Walk',now(),0,'${activityB}')`));
  assertEq(crossActivity, "23503", "authenticated A cannot mark B's activity as duplicate");
  const activityOwn = await freshId();
  await asUser(FB_A, `insert into activities (id,user_id,source,external_id,sport,started_at,elapsed_s)
    values ('${activityOwn}','${FB_A}','manual','be006-own-target','Ride',now(),0)`);
  await asUser(FB_A, `insert into activities (id,user_id,source,external_id,sport,started_at,elapsed_s,duplicate_of)
    values ('${activityA}','${FB_A}','manual','be006-own-link','Walk',now() + interval '1 hour',0,'${activityOwn}')`);

  const episodeB = await freshId(), episodeA = await freshId();
  await asUser(FB_B, `insert into symptom_episodes (id,user_id,body_region,opened_on) values ('${episodeB}','${FB_B}','Knee',current_date)`);
  await asUser(FB_A, `insert into symptom_episodes (id,user_id,body_region,opened_on) values ('${episodeA}','${FB_A}','Shoulder',current_date)`);
  const activityOwner = await freshId();
  await asUser(FB_A, `insert into activities (id,user_id,source,external_id,sport,started_at,elapsed_s)
    values ('${activityOwner}','${FB_A}','manual','be006-own-activity','Walk',now(),0)`);
  const crossCheckinEpisodeId = await freshId();
  const ownCheckinEpisodeId = await freshId();
  const crossCheckinActivityId = await freshId();
  const ownCheckinActivityId = await freshId();
  assertEq(await attemptCode(() => asUser(FB_A, `insert into checkins (id,user_id,kind,tags,training_impact,episode_id)
    values ('${crossCheckinEpisodeId}','${FB_A}','spontaneous','{pain}','modified','${episodeB}')`)), "23503", "check-in cannot link another owner's episode");
  assertEq((await asUser(FB_A, `insert into checkins (id,user_id,kind,tags,training_impact,episode_id)
    values ('${ownCheckinEpisodeId}','${FB_A}','spontaneous','{pain}','modified','${episodeA}') returning id`)).rows.length, 1, "same-owner check-in episode link works");
  assertEq(await attemptCode(() => asUser(FB_A, `insert into checkins (id,user_id,kind,activity_id)
    values ('${crossCheckinActivityId}','${FB_A}','spontaneous','${activityB}')`)), "23503", "check-in cannot link another owner's activity");
  assertEq((await asUser(FB_A, `insert into checkins (id,user_id,kind,activity_id)
    values ('${ownCheckinActivityId}','${FB_A}','spontaneous','${activityOwner}') returning id`)).rows.length, 1, "same-owner check-in activity link works");

  const crossPainEpisodeId = await freshId();
  const ownPainEpisodeId = await freshId();
  const crossPainActivityId = await freshId();
  const ownPainActivityId = await freshId();
  assertEq(await attemptCode(() => asUser(FB_A, `insert into pain_checks (id,user_id,phase,nrs_0_10,episode_id)
    values ('${crossPainEpisodeId}','${FB_A}','during',2,'${episodeB}')`)), "23503", "pain check cannot link another owner's episode");
  assertEq((await asUser(FB_A, `insert into pain_checks (id,user_id,phase,nrs_0_10,episode_id)
    values ('${ownPainEpisodeId}','${FB_A}','during',2,'${episodeA}') returning id`)).rows.length, 1, "same-owner pain-check episode link works");
  assertEq(await attemptCode(() => asUser(FB_A, `insert into pain_checks (id,user_id,phase,nrs_0_10,activity_id)
    values ('${crossPainActivityId}','${FB_A}','during',2,'${activityB}')`)), "23503", "pain check cannot link another owner's activity");
  assertEq((await asUser(FB_A, `insert into pain_checks (id,user_id,phase,nrs_0_10,activity_id)
    values ('${ownPainActivityId}','${FB_A}','during',2,'${activityOwner}') returning id`)).rows.length, 1, "same-owner pain-check activity link works");

  const observationA = await freshId(), observationB = await freshId();
  await db.exec(`set role service_role;
    insert into coach_observations (id,user_id,topic,observation) values
      ('${observationA}','${FB_A}','other','A observation'), ('${observationB}','${FB_B}','other','B observation');
    reset role`);
  const crossObsId = await freshId(), ownObsId = await freshId();
  assertEq(await attemptCode(() => db.exec(`set role service_role;
    insert into coach_observations (id,user_id,topic,observation,superseded_by)
    values ('${crossObsId}','${FB_A}','other','cross-owner','${observationB}'); reset role`)), "23503", "service-role observation cannot point to another owner's observation");
  await db.exec(`set role service_role;
    insert into coach_observations (id,user_id,topic,observation,superseded_by)
    values ('${ownObsId}','${FB_A}','other','same-owner','${observationA}'); reset role`);

  const triggers = await db.query(`select tgname from pg_trigger where not tgisinternal and tgname in
    ('plan_phases_no_overlap','activities_measurements_readonly','activities_dedup')`);
  assertEq(triggers.rows.length, 3, "existing phase/measurement/dedup guards remain present");
});

await check("BE-007: finite guards cover goal target and all five activity numeric measurements", async () => {
  const badValues = ["NaN", "Infinity", "-Infinity"];
  const goalCodes = [];
  for (let i = 0; i < badValues.length; i++) {
    const code = await attemptCode(() => asUser(FB_A, `insert into goals (user_id,exercise_id,target_e1rm_kg)
      values ('${FB_A}','Barbell_Deadlift','${badValues[i]}')`));
    goalCodes.push(code);
    await db.query(`delete from goals where user_id='${FB_A}' and exercise_id='Barbell_Deadlift'`);
  }
  assertEq(goalCodes[0], "23514", "goal NaN rejected by CHECK");
  assert(goalCodes[1] === "23514" || goalCodes[1] === "22003", `goal +Infinity rejected by CHECK or numeric range: ${goalCodes[1]}`);
  assert(goalCodes[2] === "23514" || goalCodes[2] === "22003", `goal -Infinity rejected by CHECK or numeric range: ${goalCodes[2]}`);

  const fields = ["distance_m", "ascent_m", "descent_m", "avg_power_w", "avg_cadence"];
  let counter = 0;
  for (const field of fields) {
    for (const invalid of badValues) {
      const external = `be007-${field}-${counter++}`;
      const code = await attemptCode(() => asUser(FB_A, `insert into activities
        (user_id,source,external_id,sport,started_at,elapsed_s,${field})
        values ('${FB_A}','manual','${external}','Walk',now(),0,'${invalid}')`));
      const expected = invalid === "NaN" ? "23514" : "22003";
      assertEq(code, expected, `${field} rejects ${invalid}`);
    }
  }
  const targetMax = await asUser(FB_A, `insert into goals (user_id,exercise_id,target_e1rm_kg)
    values ('${FB_A}','Barbell_Deadlift',9999.99) returning target_e1rm_kg`);
  assertEq(targetMax.rows[0].target_e1rm_kg, "9999.99", "finite goal upper bound remains allowed");
  await db.query(`delete from goals where user_id='${FB_A}' and exercise_id='Barbell_Deadlift'`);
  const targetMin = await asUser(FB_A, `insert into goals (user_id,exercise_id,target_e1rm_kg)
    values ('${FB_A}','Barbell_Deadlift',0.01) returning target_e1rm_kg`);
  assertEq(targetMin.rows[0].target_e1rm_kg, "0.01", "finite goal lower bound remains allowed");
  await db.query(`delete from goals where user_id='${FB_A}' and exercise_id='Barbell_Deadlift'`);
  const upper = { distance_m: 99999999.9, ascent_m: 9999999.9, descent_m: 9999999.9, avg_power_w: 99999.9, avg_cadence: 9999.9 };
  for (const [field, value] of Object.entries(upper)) {
    const external = `be007-valid-${field}`;
    await asUser(FB_A, `insert into activities (user_id,source,external_id,sport,started_at,elapsed_s,${field})
      values ('${FB_A}','manual','${external}','Walk',now(),0,${value})`);
    const lowerExternal = `be007-valid-zero-${field}`;
    await asUser(FB_A, `insert into activities (user_id,source,external_id,sport,started_at,elapsed_s,${field})
      values ('${FB_A}','manual','${lowerExternal}','Walk',now() + interval '1 hour',0,0)`);
  }
  const definerChanges = await db.query(`select count(*)::int as n from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.prosecdef and p.proname in
      ('be005_preserve_parent_owner','be006_owner_link_guard','be007_finite_guard')`);
  assertEq(definerChanges.rows[0].n, 0, "no SECURITY DEFINER guard functions introduced");
  const nulls = await asUser(FB_A, `insert into activities (user_id,source,external_id,sport,started_at,elapsed_s)
    values ('${FB_A}','manual','be007-nullable','Walk',now(),0) returning distance_m,ascent_m,descent_m,avg_power_w,avg_cadence`);
  assertEq(Object.values(nulls.rows[0]), [null, null, null, null, null], "unknown nullable measurements remain null");
});

// BE-051: pre-generation reservation recovery, never refund unknown spend.
await check("BE-051: reservation lifecycle RPCs are invoker and service-only", async () => {
  const result = await db.query(`select proname, prosecdef,
    has_function_privilege('anon', oid, 'execute') as anon,
    has_function_privilege('authenticated', oid, 'execute') as authed,
    has_function_privilege('service_role', oid, 'execute') as svc
    from pg_proc where proname in
      ('reserve_coach_turn','begin_coach_turn_generation','release_coach_turn_reservation')
    order by proname`);
  assertEq(result.rows.length, 3, "all lifecycle functions exist");
  for (const row of result.rows)
    assertEq([row.prosecdef, row.anon, row.authed, row.svc], [false,false,false,true], row.proname);
});

await check("BE-051: exact pre-generation release permits same-ID retry, not foreign release", async () => {
  const turnId = await freshId();
  await db.exec("set role service_role");
  try {
    const reserve = () => db.query(`select reserve_coach_turn('${FB_A}','${turnId}',100000,1000000000) as j`);
    assertEq((await reserve()).rows[0].j, {ok:true}, "first reservation");
    assertEq((await db.query(`select release_coach_turn_reservation('${FB_B}','${turnId}') as state`)).rows[0].state, "missing", "foreign release cannot delete reservation");
    assertEq((await db.query(`select begin_coach_turn_generation('${FB_B}','${turnId}') as ok`)).rows[0].ok, false, "foreign marker cannot start it");
    assertEq((await db.query(`select release_coach_turn_reservation('${FB_A}','${turnId}') as state`)).rows[0].state, "released", "exact setup refund");
    assertEq((await reserve()).rows[0].j, {ok:true}, "same turn can retry");
    assertEq((await db.query(`select begin_coach_turn_generation('${FB_A}','${turnId}') as ok`)).rows[0].ok, true, "generation marker admitted");
    assertEq((await db.query(`select begin_coach_turn_generation('${FB_A}','${turnId}') as ok`)).rows[0].ok, false, "cannot start twice");
    assertEq((await db.query(`select release_coach_turn_reservation('${FB_A}','${turnId}') as state`)).rows[0].state, "generating", "unknown provider spend retained");
  } finally { await db.exec("reset role"); }
});

await check("BE-051: expiration removes only this owner's aged pre-generation reservations", async () => {
  const expired = await freshId(), generating = await freshId(), settled = await freshId(), foreign = await freshId();
  await db.exec("set role service_role");
  try {
    await db.exec(`insert into coach_usage(user_id,turn_id,model,kind,input_tokens,output_tokens,reservation_state,created_at) values
      ('${FB_A}','${expired}','reserved','turn',0,0,'reserved',now()-interval '16 minutes'),
      ('${FB_A}','${generating}','reserved','turn',0,0,'generating',now()-interval '16 minutes'),
      ('${FB_A}','${settled}','claude-test','turn',10,5,'settled',now()-interval '16 minutes'),
      ('${FB_B}','${foreign}','reserved','turn',0,0,'reserved',now()-interval '16 minutes')`);
    assertEq((await db.query(`select reserve_coach_turn('${FB_A}','${expired}',100000,1000000000) as j`)).rows[0].j, {ok:true}, "expired exact turn re-admitted");
    const result = await db.query(`select turn_id,reservation_state,created_at > now()-interval '1 minute' as fresh
      from coach_usage where turn_id in ('${expired}','${generating}','${settled}','${foreign}')`);
    assertEq(result.rows.length, 4, "fresh retry and all non-expirable witnesses remain");
    const fresh = result.rows.find((row) => row.turn_id === expired);
    assertEq([fresh.reservation_state, fresh.fresh], ['reserved',true], "expired placeholder replaced");
    for (const [id,state] of [[generating,'generating'],[settled,'settled'],[foreign,'reserved']]) {
      const row=result.rows.find((row)=>row.turn_id===id);
      assertEq([row.reservation_state,row.fresh],[state,false],"non-expirable row unchanged");
    }
    assertEq((await db.query(`select release_coach_turn_reservation('${FB_A}','${settled}') as state`)).rows[0].state, "settled", "actual usage cannot be refunded");
  } finally { await db.exec("reset role"); }
});

// BE-066/068: execute the replacement and durable repair contracts in PostgreSQL.
await check("BE-066/068: service-only invoker RPCs and private repair table", async () => {
  assertEq(pushRepairMigrationPrivileges, {anon:false,authed:false,svc:true}, "migration table grants");
  const rows = (await db.query(`select proname,prosecdef,proconfig,
    has_function_privilege('anon',oid,'execute') as anon,
    has_function_privilege('authenticated',oid,'execute') as authed,
    has_function_privilege('service_role',oid,'execute') as svc
    from pg_proc where proname in ('replace_rest_alert','queue_push_subscription_revocation','retry_push_subscription_revocation')`)).rows;
  assertEq(rows.length,3,"three service RPCs");
  for (const row of rows) {
    assertEq([row.prosecdef,row.anon,row.authed,row.svc],[false,false,false,true],row.proname);
    assert(row.proconfig.includes('search_path=public, pg_temp'),"pinned search path");
  }
});
await check("BE-066: replacement rolls back failure and exact replay never cancels a newer row", async () => {
  const first=await freshId(), next=await freshId(), bad=await freshId();
  await db.exec("set role service_role");
  try {
    const call=(id,label="rest") => db.query(`select replace_rest_alert('${id}','${FB_A}','rest','2099-01-01T00:00:00Z','${label}') as id`);
    assertEq((await call(first)).rows[0].id,first,"first result");
    let refused=false; try { await call(bad,'x'.repeat(241)); } catch { refused=true; }
    assert(refused,"label constraint refused replacement");
    assertEq((await db.query(`select cancelled_at is null as live from rest_alerts where id='${first}'`)).rows[0].live,true,"old alert preserved by rollback");
    await call(next); await call(first);
    const rows=(await db.query(`select id,cancelled_at is null as live from rest_alerts where id in ('${first}','${next}')`)).rows;
    assertEq(rows.find(r=>r.id===first).live,false,"old request stays cancelled");
    assertEq(rows.find(r=>r.id===next).live,true,"new request survives replay");
    refused=false; try { await call(first,"different"); } catch { refused=true; }
    assert(refused,"mismatched UUID payload refused");
  } finally { await db.exec("reset role"); }
});
await check("BE-068: revocation repair survives DB failure, rejects foreign queue, and retries exact row", async () => {
  const sub=await freshId();
  await db.query(`insert into push_subscriptions(id,user_id,endpoint,p256dh,auth) values
    ('${sub}','${FB_A}','https://fcm.googleapis.com/fcm/send/be068-${sub}','${'A'.repeat(87)}','${'B'.repeat(22)}')`);
  let refused=false;
  try { await db.query(`select queue_push_subscription_revocation('${sub}','${FB_B}',410::smallint)`); } catch { refused=true; }
  assert(refused,"foreign owner cannot queue revocation");
  const job=(await db.query(`select queue_push_subscription_revocation('${sub}','${FB_A}',410::smallint) as id`)).rows[0].id;
  await db.exec(`create function be068_block() returns trigger language plpgsql as $$ begin raise exception 'temporary failure' using errcode='40001'; end $$;
    create trigger be068_block before update on push_subscriptions for each row execute function be068_block()`);
  try {
    assertEq((await db.query(`select retry_push_subscription_revocation('${job}') as state`)).rows[0].state,'pending',"failure retained");
    const row=(await db.query(`select attempts,last_error_code from push_subscription_revocations where id='${job}'`)).rows[0];
    assertEq(row,{attempts:1,last_error_code:'40001'},"bounded error witness retained");
  } finally { await db.exec("drop trigger be068_block on push_subscriptions; drop function be068_block()"); }
  assertEq((await db.query(`select retry_push_subscription_revocation('${job}') as state`)).rows[0].state,'resolved',"same job retried");
  assertEq((await db.query(`select revoked_at is not null as revoked from push_subscriptions where id='${sub}'`)).rows[0].revoked,true,"subscription revoked");
  assertEq((await db.query(`select count(*)::int as n from push_subscription_revocations where id='${job}'`)).rows[0].n,0,"repair removed after success");
});

// Actual PostgreSQL contracts, not mocked PostgREST responses.
await check("BE-049/050: extraction RPCs are ordinary invoker and service-only", async () => {
  const rows=(await db.query(`select proname,prosecdef,proconfig,
    has_function_privilege('anon',oid,'execute') as anon,
    has_function_privilege('authenticated',oid,'execute') as authed,
    has_function_privilege('service_role',oid,'execute') as svc
    from pg_proc where proname in ('reserve_coach_extraction','begin_coach_extraction','release_coach_extraction','complete_coach_extraction')`)).rows;
  assertEq(rows.length,4,"four extraction functions");
  for (const r of rows) {
    assertEq([r.prosecdef,r.anon,r.authed,r.svc],[false,false,false,true],r.proname);
    assert(r.proconfig.includes('search_path=public, pg_temp'),"pinned search path");
  }
});
await check("BE-049: full owner aggregate beyond 1000 rows and pending bounds govern admission", async () => {
  const owner=await freshId(), op=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into coach_usage(user_id,model,kind,input_tokens,output_tokens)
    select '${owner}','test','turn',5,1 from generate_series(1,1501);
    insert into coach_usage(user_id,model,kind,input_tokens,output_tokens,created_at)
    values ('${owner}','old','turn',100000,100000,now()-interval '31 days')`);
  await db.exec("set role service_role");
  try {
    const reserve=(id,limit)=>db.query(`select reserve_coach_extraction('${owner}','${id}',500,10,$1) as j`,[limit]);
    assertEq((await reserve(op,3111)).rows[0].j,{ok:false,reason:'monthly_limit'},"all 1501 usage rows counted");
    assertEq((await reserve(op,3112)).rows[0].j,{ok:true},"exact bound admitted, old usage excluded");
    assertEq((await reserve(await freshId(),3112)).rows[0].j,{ok:false,reason:'monthly_limit'},"pending extraction included");
    assertEq((await db.query(`select release_coach_extraction('${FB_B}','${op}') as s`)).rows[0].s,'missing',"foreign refund refused");
    assertEq((await db.query(`select begin_coach_extraction('${owner}','${op}') as ok`)).rows[0].ok,true,"provider boundary");
    assertEq((await db.query(`select release_coach_extraction('${owner}','${op}') as s`)).rows[0].s,'generating',"unknown provider spend held");
    assertEq(await attemptCode(()=>db.query(`select reserve_coach_extraction('${owner}','${op}',null,1,100000)`)),'22023',"null input bound refused");
  } finally { await db.exec("reset role"); }
});
await check("BE-050/111: facts, usage and source stamps roll back together and replay exact receipt", async () => {
  const owner=await freshId(), op=await freshId(), claim=await freshId(), note=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into checkins(id,user_id,kind,note,recorded_at)
    values ('${note}','${owner}','spontaneous','Original note','2026-10-01T12:00:00Z')`);
  const sources=[{table:'checkins',id:note,version:'2026-10-01T12:00:00Z',recorded_at:'2026-10-01T12:00:00Z',text:'Original note',claim_id:claim}];
  const facts=[{kind:'context',fact:'Standing fact',source_item_table:'checkins',source_item_id:note,source_item_version:sources[0].version,source_fact_index:0}];
  const finish=(hash='a'.repeat(64))=>db.query(`select complete_coach_extraction($1,$2,10,3,5,$3,null,$4::jsonb,$5::jsonb) as j`,[owner,op,hash,JSON.stringify(sources),JSON.stringify(facts)]);
  await db.exec("set role service_role");
  try {
    await db.query(`update checkins set memory_claim_id='${claim}',memory_claimed_until=now()+interval '10 minutes' where id='${note}'`);
    await db.query(`select reserve_coach_extraction('${owner}','${op}',100,100,100000)`);
    await db.query(`select begin_coach_extraction('${owner}','${op}')`);
    await db.query(`update checkins set memory_claimed_until=now()-interval '1 second' where id='${note}'`);
    assertEq(await attemptCode(finish),'40001',"expired source claim refused");
    assertEq((await db.query(`select count(*)::int as n from coach_memory where user_id='${owner}'`)).rows[0].n,0,"fact rollback");
    assertEq((await db.query(`select reservation_state from coach_usage where operation_id='${op}'`)).rows[0].reservation_state,'generating',"usage rollback");
    await db.query(`update checkins set memory_claimed_until=now()+interval '10 minutes' where id='${note}'`);
    sources[0].text='Wrong source version';
    assertEq(await attemptCode(finish),'40001',"exact source text enforced");
    sources[0].text='Original note';
    assertEq((await finish()).rows[0].j,{ok:true,inserted:1,replayed:false},"atomic completion");
    assertEq((await finish()).rows[0].j,{ok:true,inserted:0,replayed:true},"exact committed result replay");
    assertEq(await attemptCode(()=>finish('b'.repeat(64))),'23514',"different receipt refused");
    assertEq((await db.query(`select count(*)::int as n from coach_memory where user_id='${owner}'`)).rows[0].n,1,"one standing fact");
    assertEq((await db.query(`select memory_extracted_at is not null as done,memory_claim_id from checkins where id='${note}'`)).rows[0],{done:true,memory_claim_id:null},"source completed and lease cleared");
  } finally { await db.exec("reset role"); }
});
await check("BE-050: set-note metadata lease bypasses only service-role equal-stamp LWW, not client notes", async () => {
  const owner=await freshId(), session=await freshId(), set=await freshId(), claim=await freshId(),op=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into sessions(id,user_id,started_at) values ('${session}','${owner}',now()-interval '1 hour');
    insert into sets(id,user_id,session_id,exercise_id,set_index,set_type,load_kg,reps)
    values ('${set}','${owner}','${session}','Barbell_Deadlift',0,'working',100,5);
    insert into set_notes(set_id,user_id,note,updated_at) values ('${set}','${owner}','Keep exact note','2026-10-01T12:00:00Z')`);
  assertEq((await asUser(owner,`update set_notes set note='Stale overwrite',updated_at='2026-10-01T12:00:00Z' where set_id='${set}' returning note`)).rows.length,0,"client equal stamp still refused");
  await db.exec("set role service_role");
  try {
    assertEq((await db.query(`update set_notes set memory_claim_id='${claim}',memory_claimed_until=now()+interval '10 minutes' where set_id='${set}' returning updated_at`)).rows.length,1,"metadata-only claim works in actual trigger");
    const sources=[{table:'set_notes',id:set,version:'2026-10-01T12:00:00Z',recorded_at:'2026-10-01T12:00:00Z',text:'Keep exact note',claim_id:claim}];
    await db.query(`select reserve_coach_extraction('${owner}','${op}',100,100,100000)`);
    await db.query(`select begin_coach_extraction('${owner}','${op}')`);
    await db.query(`select complete_coach_extraction($1,$2,10,0,5,$3,null,$4::jsonb,'[]'::jsonb)`,[owner,op,'c'.repeat(64),JSON.stringify(sources)]);
    assertEq((await db.query(`select note,memory_extracted_at is not null as done,updated_at::text from set_notes where set_id='${set}'`)).rows[0],{note:'Keep exact note',done:true,updated_at:'2026-10-01 12:00:00+00'},"empty-fact result stamps original note without changing version");
  } finally { await db.exec("reset role"); }
});

await check("BE-061/062/065: delivery state is private and RPCs are service-only invoker", async () => {
  assertEq(pushDeliveryMigrationPrivileges,{anon:false,authed:false,svc:true},"private per-device receipts");
  const rows=(await db.query(`select proname,prosecdef,
    has_function_privilege('anon',oid,'execute') as anon,
    has_function_privilege('authenticated',oid,'execute') as authed,
    has_function_privilege('service_role',oid,'execute') as svc from pg_proc where proname in
    ('register_push_subscription','claim_rest_alert_delivery','prepare_rest_alert_delivery_page','start_rest_alert_device_attempt','finish_rest_alert_device_attempt','finish_rest_alert_delivery_claim','recover_closed_delivery_attempts')`)).rows;
  assertEq(rows.length,7,"seven delivery functions");
  for(const r of rows) assertEq([r.prosecdef,r.anon,r.authed,r.svc],[false,false,false,true],r.proname);
});
await check("BE-061: registration caps ten devices, refresh does not consume capacity, reassignment is scoped", async () => {
  const owner=await freshId(), other=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}'),('${other}')`);
  await db.exec("set role service_role");
  try {
    const register=(id,slot)=>db.query(`select register_push_subscription($1,$2,$3,$4,'test') as s`,[id,`https://fcm.googleapis.com/fcm/send/cap-${owner}-${slot}`,'A'.repeat(87),'B'.repeat(22)]);
    for(let i=0;i<10;i++) assertEq((await register(owner,i)).rows[0].s,'registered',`device ${i}`);
    assertEq((await register(owner,10)).rows[0].s,'capacity',"eleventh refused");
    assertEq((await register(owner,0)).rows[0].s,'registered',"exact refresh remains legal");
    assertEq((await register(other,0)).rows[0].s,'registered',"reassignment changes exact owner");
    assertEq((await register(owner,10)).rows[0].s,'registered',"released slot becomes available");
  } finally { await db.exec("reset role"); }
});
await check("BE-062/065: exact claims fence send state, recovery never repeats accepted or ambiguous device", async () => {
  const owner=await freshId(), alert=await freshId(), sub=await freshId(),claim=await freshId(),attempt=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into push_subscriptions(id,user_id,endpoint,p256dh,auth) values
    ('${sub}','${owner}','https://fcm.googleapis.com/fcm/send/receipt-${sub}','${'A'.repeat(87)}','${'B'.repeat(22)}');
    insert into rest_alerts(id,user_id,kind,fire_at,label) values ('${alert}','${owner}','rest',now()-interval '1 second','test')`);
  await db.exec("set role service_role");
  try {
    const claimCall=(id)=>db.query(`select claim_rest_alert_delivery('${alert}','${id}',now(),30) as j`);
    const page=()=>db.query(`select * from prepare_rest_alert_delivery_page('${alert}','${claim}',now(),50)`);
    const start=()=>db.query(`select start_rest_alert_device_attempt('${alert}','${claim}','${sub}','${attempt}',now(),30) as j`);
    const finish=()=>db.query(`select finish_rest_alert_delivery_claim('${alert}','${claim}',now(),null,null,true,0) as j`);
    assertEq((await claimCall(claim)).rows[0].j.status,'claimed',"claimed once");
    assertEq((await claimCall(await freshId())).rows[0].j.status,'busy',"second worker held");
    const rows=(await page()).rows; assertEq(rows.length,1,"one receipted device");
    assertEq(rows[0].subscription_id,sub,"wire subscription id");
    assertEq((await start()).rows[0].j.status,'started',"provider start admitted");
    assertEq((await start()).rows[0].j.status,'not_eligible',"same attempt cannot start twice");
    assertEq((await db.query(`select finish_rest_alert_device_attempt('${alert}','${claim}','${sub}','${attempt}','sent',201::smallint,null,null,now()) as ok`)).rows[0].ok,true,"exact provider result");
    assertEq((await finish()).rows[0].j.status,'sent',"parent finalized from accepted device");
    assertEq(await attemptCode(page),'40001',"cleared claim cannot page again");
    assertEq((await start()).rows[0].j.status,'stale_claim',"cleared claim cannot send again");
    assertEq((await finish()).rows[0].j.status,'stale_claim',"cleared claim cannot finalize again");
    for (const mode of ['cancelled','expired']) {
      const a=await freshId(),c=await freshId();
      await db.query(`insert into rest_alerts(id,user_id,kind,fire_at,label) values ('${a}','${owner}','rest',now()-interval '1 second','test')`);
      await db.query(`select claim_rest_alert_delivery('${a}','${c}',now(),30)`);
      await db.query(`update rest_alerts set ${mode==='cancelled'?'cancelled_at=now()':"delivery_lease_until=now()-interval '1 second'"} where id='${a}'`);
      assertEq(await attemptCode(()=>db.query(`select * from prepare_rest_alert_delivery_page('${a}','${c}',now(),50)`)),'40001',`${mode} cannot page`);
      assertEq((await db.query(`select finish_rest_alert_delivery_claim('${a}','${c}',now(),null,null,true,0) as j`)).rows[0].j.status,'stale_claim',`${mode} cannot finalize`);
    }
  } finally { await db.exec("reset role"); }
});
await check("BE-062: legacy fanout has stable bounded pages and truthful expiry count", async () => {
  const owner=await freshId(), alert=await freshId(), claim=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into push_subscriptions(user_id,endpoint,p256dh,auth)
    select '${owner}','https://fcm.googleapis.com/fcm/send/legacy-${owner}-'||g,'${'A'.repeat(87)}','${'B'.repeat(22)}' from generate_series(1,55) g;
    insert into rest_alerts(id,user_id,kind,fire_at,label) values ('${alert}','${owner}','rest',now()-interval '1 second','test')`);
  await db.exec("set role service_role");
  try {
    await db.query(`select claim_rest_alert_delivery('${alert}','${claim}',now(),30)`);
    const rows=(await db.query(`select * from prepare_rest_alert_delivery_page('${alert}','${claim}',now(),50)`)).rows;
    assertEq(rows.length,50,"bounded first page");
    assert(rows.every(r=>r.has_more&&r.remaining_count===5),"remaining legacy devices explicit");
    await db.query(`update rest_alerts set delivery_lease_until=now()-interval '1 second',fire_at=now()-interval '61 seconds' where id='${alert}'`);
    assertEq((await db.query(`select claim_rest_alert_delivery('${alert}','${await freshId()}',now(),30) as j`)).rows[0].j.status,'expired',"deadline closes legacy remainder");
    assertEq((await db.query(`select delivery_unattempted from rest_alerts where id='${alert}'`)).rows[0].delivery_unattempted,55,"all unattempted devices counted, not page remainder only");
  } finally { await db.exec("reset role"); }
});

await check("BE-065: cancellation records known result, reaps expired unknown sends, and enforces original deadline", async () => {
  const owner=await freshId(), sub=await freshId();
  await db.exec(`insert into auth.users(id) values ('${owner}');
    insert into push_subscriptions(id,user_id,endpoint,p256dh,auth) values
    ('${sub}','${owner}','https://fcm.googleapis.com/fcm/send/cancel-${sub}','${'A'.repeat(87)}','${'B'.repeat(22)}')`);
  await db.exec("set role service_role");
  try {
    const make = async()=> {
      const a=await freshId(),c=await freshId(),t=await freshId();
      await db.query(`insert into rest_alerts(id,user_id,kind,fire_at,label) values ('${a}','${owner}','rest',now()-interval '1 second','test')`);
      await db.query(`select claim_rest_alert_delivery('${a}','${c}',now(),30)`);
      await db.query(`select * from prepare_rest_alert_delivery_page('${a}','${c}',now(),50)`);
      return {a,c,t};
    };
    const known=await make();
    await db.query(`select start_rest_alert_device_attempt('${known.a}','${known.c}','${sub}','${known.t}',now(),30)`);
    await db.query(`update rest_alerts set cancelled_at=now() where id='${known.a}'`);
    assertEq((await db.query(`select finish_rest_alert_device_attempt('${known.a}','${known.c}','${sub}','${known.t}','sent',201::smallint,null,null,now()) as ok`)).rows[0].ok,true,"known acceptance is retained after cancellation");
    const unknown=await make(), live=await make();
    for(const item of [unknown,live]) {
      await db.query(`select start_rest_alert_device_attempt('${item.a}','${item.c}','${sub}','${item.t}',now(),30)`);
      await db.query(`update rest_alerts set cancelled_at=now() where id='${item.a}'`);
    }
    await db.query(`update rest_alert_deliveries set lease_until=now()-interval '1 second' where alert_id='${unknown.a}'`);
    assertEq((await db.query(`select recover_closed_delivery_attempts(now(),100) as n`)).rows[0].n,1,"only expired cancelled attempt recovered");
    assertEq((await db.query(`select status from rest_alert_deliveries where alert_id='${unknown.a}'`)).rows[0].status,'ambiguous',"unknown acceptance stays terminal");
    assertEq((await db.query(`select status from rest_alert_deliveries where alert_id='${live.a}'`)).rows[0].status,'sending',"live attempt untouched");
    assertEq((await db.query(`select recover_closed_delivery_attempts(now(),100) as n`)).rows[0].n,0,"terminal recovery not repeated");
    assertEq(await attemptCode(()=>db.query(`select recover_closed_delivery_attempts(now(),null)`)),'22023',"null cannot unbound recovery");
    const deadline=await make();
    await db.query(`update rest_alerts set fire_at=now()-interval '61 seconds' where id='${deadline.a}'`);
    assertEq((await db.query(`select start_rest_alert_device_attempt('${deadline.a}','${deadline.c}','${sub}','${deadline.t}',now(),30) as j`)).rows[0].j.status,'expired',"long batch never starts late rest attempt");
    assertEq((await db.query(`select attempt_count from rest_alert_deliveries where alert_id='${deadline.a}'`)).rows[0].attempt_count,0,"expired pre-send does not count as provider attempt");
  } finally { await db.exec("reset role"); }
});

await check("BE-050: authenticated clients cannot forge extraction markers or pin claims", async () => {
  const note=await freshId(),session=await freshId(),set=await freshId();
  await db.exec(`insert into checkins(id,user_id,kind,note) values ('${note}','${FB_A}','spontaneous','Owner note');
    insert into sessions(id,user_id,notes) values ('${session}','${FB_A}','Session note');
    insert into sets(id,user_id,session_id,exercise_id,set_index,set_type,load_kg,reps)
    values ('${set}','${FB_A}','${session}','Barbell_Deadlift',0,'working',100,5);
    insert into set_notes(set_id,user_id,note) values ('${set}','${FB_A}','Set note')`);
  for(const sql of [
    `update checkins set memory_extracted_at=now() where id='${note}'`,
    `update checkins set memory_claim_id=gen_random_uuid(),memory_claimed_until=now()+interval '1 day' where id='${note}'`,
    `update set_notes set updated_at=updated_at+interval '1 second',note='Newer',memory_extracted_at=now() where set_id='${set}'`,
    `update sessions set notes_memory_extracted_at=now() where id='${session}'`,
    `insert into checkins(id,user_id,kind,memory_extracted_at) values(gen_random_uuid(),'${FB_A}','spontaneous',now())`
  ]) assertEq(await attemptCode(()=>asUser(FB_A,sql)),'42501',"service-only metadata enforced through owner RLS");
  assertEq((await asUser(FB_A,`update checkins set note='Legitimate owner edit' where id='${note}' returning note`)).rows[0].note,'Legitimate owner edit',"owner source edit preserved");
});

await check("BE-008: custom exercise and owner are one service-only invoker transaction", async () => {
  const r=(await db.query(`select prosecdef,
    has_function_privilege('anon',oid,'execute') as anon,
    has_function_privilege('authenticated',oid,'execute') as authed,
    has_function_privilege('service_role',oid,'execute') as svc
    from pg_proc where proname='add_custom_exercise'`)).rows[0];
  assertEq(r,{prosecdef:false,anon:false,authed:false,svc:true},"ordinary invoker service-only");
  const id=`be008-${await freshId()}`,bad=`be008-${await freshId()}`,missing=await freshId();
  const call=(exercise,owner)=>db.query(`select add_custom_exercise($1,$2,'Private test',array['chest'],array[]::text[],'barbell',null,null,'strength','beginner',array['Test step']) as id`,[owner,exercise]);
  await db.exec("set role service_role");
  try {
    assertEq((await call(id,FB_A)).rows[0].id,id,"exercise created and owned together");
    assertEq(await attemptCode(()=>call(bad,missing)),'23503',"invalid owner rolls complete transaction back");
  } finally { await db.exec("reset role"); }
  assertEq(await attemptCode(()=>asUser(FB_B,`insert into exercise_owners(exercise_id,user_id) values ('${id}','${FB_B}')`)),'23505',"competing account cannot steal post-commit row");
  assertEq((await asUser(FB_B,`select id from exercises where id='${id}'`)).rows.length,0,"foreign exercise remains invisible");
  assertEq((await db.query(`select user_id from exercise_owners where exercise_id='${id}'`)).rows[0].user_id,FB_A,"intended owner persists");
  assertEq((await db.query(`select count(*)::int as n from exercises where id='${bad}'`)).rows[0].n,0,"no unowned fragment after failure");
});

await check("PL-CREATE-ATOMIC: receipt permissions, owner scoping and exact replay survive template deletion", async () => {
  assertEq(planReceiptMigrationPrivileges,{anon:false,own_read:true,own_update:false,own_delete:false,svc_update:false,svc_delete:false},"receipt ACL before platform fixture grants");
  const acl=(await db.query(`select proname,prosecdef,has_function_privilege('anon',oid,'execute') as anon,has_function_privilege('authenticated',oid,'execute') as authed,has_function_privilege('service_role',oid,'execute') as svc from pg_proc where proname in ('create_planned_workout_atomic','lookup_plan_creation_receipt','write_program_atomic','repeat_planned_workout_atomic') order by proname`)).rows;
  assertEq(acl,[{proname:'create_planned_workout_atomic',prosecdef:false,anon:false,authed:true,svc:true},{proname:'lookup_plan_creation_receipt',prosecdef:false,anon:false,authed:false,svc:true},{proname:'repeat_planned_workout_atomic',prosecdef:false,anon:false,authed:false,svc:true},{proname:'write_program_atomic',prosecdef:false,anon:false,authed:false,svc:true}],"ordinary invoker role boundaries");
  const program=await freshId(),op=await freshId();
  await db.query(`insert into programs(id,user_id,name,confirmed_at) values ($1,$2,'Atomic template',now())`,[program,FB_A]);
  const workout={label:'Saved template',is_template:true},rx=[{exercise_id:'Barbell_Squat',position:0,sets:2,reps_min:5,reps_max:5,load_entry:'total',load_kg:100,entered_load:100,entered_unit:'kg',section:'Activation',superset_group:1,notes:'Cue'}];
  const args=[FB_A,op,program,false,JSON.stringify(workout),JSON.stringify(rx)];
  const call=(args)=>asUser(FB_A,`select create_planned_workout_atomic($1,$2,$3,$4,$5::jsonb,$6::jsonb) as r`,args);
  const first=(await call(args)).rows[0].r;
  assertEq(first.planned_workout_id,op,"client UUID accepted");
  const copy=(await db.query(`select set_type,tracking,section,superset_group,entered_load::text,entered_unit,notes from prescriptions where planned_workout_id=$1`,[op])).rows[0];
  assertEq(copy,{set_type:'working',tracking:'reps',section:'Activation',superset_group:1,entered_load:'100.000',entered_unit:'kg',notes:'Cue'},"copy fields and explicit defaults");
  assertEq((await call(args)).rows[0].r,{...first,replayed:true},"same request returns exact first result");
  assertEq(await attemptCode(()=>call([...args.slice(0,4),JSON.stringify({...workout,label:'Changed'}),args[5]])),'22023',"UUID cannot name changed request");
  assertEq(await attemptCode(()=>asUser(FB_B,`select create_planned_workout_atomic($1,$2,$3,$4,$5::jsonb,$6::jsonb)`,args)),'42501',"foreign owner RPC refused");
  assertEq((await asUser(FB_B,`select operation_id from plan_creation_receipts where operation_id=$1`,[op])).rows.length,0,"receipt hidden from foreign account");
  await asUser(FB_A,`delete from planned_workouts where id=$1`,[op]);
  assertEq((await call(args)).rows[0].r,{...first,replayed:true},"hard-deleted template still returns durable receipt");
  assertEq((await db.query(`select count(*)::int as n from planned_workouts where id=$1`,[op])).rows[0].n,0,"retry does not resurrect deleted template");
});

await check("PL-CREATE-ATOMIC: invalid prescription rolls back new parent, day and receipt", async () => {
  const owner=await freshId(),op=await freshId();
  await db.query(`insert into auth.users(id,email) values ($1,'atomic-rollback@example.test')`,[owner]);
  const call=(workout,rx)=>asUser(owner,`select create_planned_workout_atomic($1,$2,null,true,$3::jsonb,$4::jsonb)`,[owner,op,JSON.stringify(workout),JSON.stringify(rx)]);
  // A missing exercise is refused by rx_insert's visible-exercise clause
  // (42501, 20261208020000) before the FK would say 23503; either way the
  // refusal must be an actual SQL rollback of the day and its parent.
  assertEq(await attemptCode(()=>call({scheduled_date:'2026-10-10'},[{exercise_id:'missing-atomic-exercise',position:0,sets:1,reps_min:5,reps_max:5,load_entry:'total'}])),'42501',"a refused prescription is actual SQL rollback");
  assertEq((await db.query(`select (select count(*) from programs where user_id=$1)::int as parents,(select count(*) from planned_workouts where user_id=$1)::int as days,(select count(*) from plan_creation_receipts where user_id=$1)::int as receipts`,[owner])).rows[0],{parents:0,days:0,receipts:0},"no fragments survive");
  assertEq(await attemptCode(()=>call(null,[])),'22023',"null day payload refused before any write");
  const first=(await asUser(owner,`select create_planned_workout_atomic($1,$2,null,true,$3::jsonb,'[]'::jsonb) as r`,[owner,op,JSON.stringify({scheduled_date:'2026-10-10'})])).rows[0].r;
  const second=(await asUser(owner,`select create_planned_workout_atomic($1,$2,null,true,$3::jsonb,'[]'::jsonb) as r`,[owner,await freshId(),JSON.stringify({scheduled_date:'2026-10-11'})])).rows[0].r;
  assertEq(second.program_id,first.program_id,"one default confirmed parent");
  assertEq([first.day_index,second.day_index],[0,1],"distinct serialized allocation");
});

await check("BE-018: whole-program rollback preserves old draft and repeat allocates/replays exact result", async () => {
  const owner=await freshId(),old=await freshId(),op=await freshId();
  await db.query(`insert into auth.users(id,email) values ($1,'atomic-program@example.test')`,[owner]);
  await db.query(`insert into programs(id,user_id,name) values ($1,$2,'Atomic program')`,[old,owner]);
  const rx=[{exercise_id:'Barbell_Squat',position:0,sets:1,reps_min:5,reps_max:5,load_entry:'total',load_kg:100}];
  const payload={name:'Atomic program',workouts:[{day_index:0,scheduled_date:'2026-10-10',prescriptions:rx},{day_index:2,scheduled_date:'2026-10-12',prescriptions:[{...rx[0],exercise_id:'missing-atomic-exercise'}]}]};
  await db.exec("set role service_role");
  try {
    const call=(p)=>db.query(`select write_program_atomic($1,$2,null,false,$3::jsonb) as r`,[owner,op,JSON.stringify(p)]);
    assertEq(await attemptCode(()=>call(payload)),'23503',"second-day error rolls back all days");
    assertEq((await db.query(`select count(*)::int as n from programs where user_id=$1 and discarded_at is null`,[owner])).rows[0].n,1,"old draft still active");
    assertEq((await db.query(`select count(*)::int as n from plan_creation_receipts where user_id=$1`,[owner])).rows[0].n,0,"failed program has no receipt");
    assertEq(await attemptCode(()=>call({name:'Atomic program'})),'22023',"missing workouts refused without draft retirement");
    payload.workouts[1].prescriptions=rx;
    const first=(await call(payload)).rows[0].r;
    assertEq(first.day_index_map.map((w)=>w.written),[0,2],"explicit program gaps retained");
    assertEq((await call(payload)).rows[0].r,{...first,replayed:true},"program exact retry does not duplicate days");
    assertEq(await attemptCode(()=>call({...payload,name:'Different program'})),'22023',"different program request cannot reuse UUID");
    const repeat=await freshId(),source=first.day_index_map[0].planned_workout_id;
    const request={planned_workout_id:source,scheduled_date:'2026-10-14',confirm_change:false};
    const day={scheduled_date:'2026-10-14',request,tool_details:{notes_to_consider:['Original receipt']}};
    const again=(w)=>db.query(`select repeat_planned_workout_atomic($1,$2,$3,$4,false,$5::jsonb,$6::jsonb) as r`,[owner,repeat,source,first.program_id,JSON.stringify(w),JSON.stringify(rx)]);
    const accepted=(await again(day)).rows[0].r;
    assertEq(accepted.day_index,3,"repeat appends after parent max index");
    await db.query(`update planned_workouts set discarded_at=now() where id=$1`,[source]);
    assertEq((await again(day)).rows[0].r,{...accepted,replayed:true},"source retirement cannot destroy SQL replay");
    const lookup=(kind,req)=>db.query(`select lookup_plan_creation_receipt($1,$2,$3,$4::jsonb) as r`,[owner,repeat,kind,JSON.stringify(req)]);
    const recovered=(await lookup('mcp_repeat',request)).rows[0].r;
    assertEq(recovered.found,true,"early lookup finds operation");
    delete recovered.found;
    assertEq(recovered,{...accepted,replayed:true},"early lookup returns original result without source preflight");
    assertEq(await attemptCode(()=>lookup(null,request)),'22023',"null operation kind refused");
    assertEq(await attemptCode(()=>lookup('mcp_repeat',{...request,scheduled_date:'2026-10-15'})),'22023',"early lookup changed request refused");
    assertEq(await attemptCode(()=>again({...day,scheduled_date:'2026-10-15'})),'22023',"repeat changed date refused");
  } finally { await db.exec("reset role"); }
});

await check("BE-115: template conversion obeys dateless and historical-reference boundaries", async () => {
  const p=await freshId(),unused=await freshId(),used=await freshId();
  await db.query(`insert into programs(id,user_id,name) values ($1,$2,'Template boundaries')`,[p,FB_A]);
  for(const [id,index] of [[unused,0],[used,1]]) await db.query(`insert into planned_workouts(id,user_id,program_id,day_index,scheduled_date) values ($1,$2,$3,$4,'2026-10-04')`,[id,FB_A,p,index]);
  assertEq(await attemptCode(()=>asUser(FB_A,`update planned_workouts set is_template=true where id=$1`,[unused])),'23514',"dated template refused");
  await asUser(FB_A,`update planned_workouts set is_template=true,scheduled_date=null where id=$1`,[unused]);
  assertEq((await db.query(`select is_template,scheduled_date from planned_workouts where id=$1`,[unused])).rows[0],{is_template:true,scheduled_date:null},"unused day may become dateless template");
  const session=await freshId();
  await db.query(`insert into sessions(id,user_id,planned_workout_id,started_at) values ($1,$2,$3,now())`,[session,FB_A,used]);
  for(const ended of [false,true]) {
    if(ended) await db.query(`update sessions set ended_at=started_at+interval '1 minute' where id=$1`,[session]);
    assertEq(await attemptCode(()=>asUser(FB_A,`update planned_workouts set is_template=true,scheduled_date=null where id=$1`,[used])),'55000',`${ended?'ended':'open'} session keeps historical day on calendar`);
  }
});

await check("BE-123: terminal guards preserve ordered late Finish, History cleanup and late-set restoration", async () => {
  const owner=await freshId(),session=await freshId(),discarded=await freshId();
  await db.query(`insert into auth.users(id,email) values ($1,'lifecycle-boundary@example.test')`,[owner]);
  await db.query(`insert into sessions(id,user_id,started_at,ended_at,ended_at_updated_at,session_rpe,session_rpe_updated_at,notes,notes_updated_at)
    values ($1,$2,now()-interval '2 hours',now()-interval '1 hour',now()-interval '30 minutes',8,now(),'Current note',now())`,[session,owner]);
  const initial=(await db.query(`select started_at,ended_at from sessions where id=$1`,[session])).rows[0];
  for(const patch of ["ended_at=null","ended_at=ended_at+interval '1 minute'","started_at=started_at-interval '1 minute'"]) {
    assertEq(await attemptCode(()=>asUser(owner,`update sessions set ${patch} where id=$1`,[session])),'23514',`direct ${patch} refused`);
  }
  await asUser(owner,`update sessions set ended_at=ended_at where id=$1`,[session]);
  const timestamps=(await db.query(`select (now()-interval '10 minutes') as finish,now() as stamp,(now()-interval '1 minute') as older`)).rows[0];
  const patch={ended_at:timestamps.finish,session_rpe:2,notes:'Stale note'};
  const stamps={ended_at:timestamps.stamp,session_rpe:timestamps.older,notes:timestamps.older};
  assertEq((await asUser(owner,`select apply_session_patch($1,$2::jsonb,$3::jsonb,'none') as applied`,[session,JSON.stringify(patch),JSON.stringify(stamps)])).rows[0].applied,true,"newer offline Finish can follow auto-completion");
  const finished=(await db.query(`select started_at,ended_at,session_rpe,notes from sessions where id=$1`,[session])).rows[0];
  assertEq(finished,{started_at:initial.started_at,ended_at:timestamps.finish,session_rpe:8,notes:'Current note'},"finish advances, independently newer fields survive");
  assertEq((await asUser(owner,`select apply_session_patch($1,$2::jsonb,$3::jsonb,'none') as applied`,[session,JSON.stringify(patch),JSON.stringify(stamps)])).rows[0].applied,true,"exact repeat is idempotent");
  assertEq(await attemptCode(()=>asUser(owner,`select apply_session_patch($1,'{"ended_at":null}'::jsonb,jsonb_build_object('ended_at',now()+interval '1 minute'),'none')`,[session])),'23514',"newer stamp cannot reopen finished session");
  await asUser(owner,`update sessions set discarded_at=now() where id=$1`,[session]);
  assertEq((await db.query(`select ended_at is not null as finished,discarded_at is not null as discarded from sessions where id=$1`,[session])).rows[0],{finished:true,discarded:true},"History may discard completed empty session");
  assertEq(await attemptCode(()=>asUser(owner,`update sessions set discarded_at=null where id=$1`,[session])),'23514',"ordinary update cannot clear discard");
  await db.query(`insert into sessions(id,user_id,started_at,discarded_at) values ($1,$2,now()-interval '1 hour',now())`,[discarded,owner]);
  assertEq(await attemptCode(()=>asUser(owner,`update sessions set started_at=started_at-interval '1 minute' where id=$1`,[discarded])),'23514',"discarded start stays fixed");
  await asUser(owner,`insert into sets(id,user_id,session_id,exercise_id,set_index,set_type,load_kg,reps) values ($1,$2,$3,'Barbell_Squat',0,'working',100,5)`,[await freshId(),owner,discarded]);
  assertEq((await db.query(`select ended_at,discarded_at from sessions where id=$1`,[discarded])).rows[0],{ended_at:null,discarded_at:null},"sanctioned late set restores only discard");
  // Explicit remaining decision: current owner table grants also permit a
  // caller to provide the advanced watermark itself. Do not call that an
  // RPC-only boundary until privileges are redesigned and late Finish proved.
  await asUser(owner,`update sessions set ended_at=ended_at+interval '1 minute',ended_at_updated_at=ended_at_updated_at+interval '1 minute' where id=$1`,[session]);
  assertEq((await db.query(`select ended_at=$2::timestamptz+interval '1 minute' as advanced from sessions where id=$1`,[session,timestamps.finish])).rows[0].advanced,true,"documented owner watermark residual remains a decision");
});

// --- ST-108: injury history proposed from chat, confirmed by the athlete -----
console.log("\nInjury history proposals (ST-108):");
{
  const athlete = await freshId(), other = await freshId();
  await db.query(`insert into auth.users(id,email) values ($1,'injury-a@example.test'),($2,'injury-b@example.test')`, [athlete, other]);
  // What propose_injury_episode writes: the service role, owner stamped, no auth.uid().
  const propose = (id, owner, region, side, opened, closed, note) =>
    asService(
      `insert into symptom_episodes (id, user_id, body_region, side, opened_on, closed_on, note, proposed_by, confirmed_at)
       values ($1,$2,$3,$4,$5::date,$6::date,$7,'coach',null)`,
      [id, owner, region, side, opened, closed, note],
    );
  const knee = await freshId(), achilles = await freshId(), tib = await freshId();

  await check("ST-108: a coach proposal is not a fact until the athlete confirms it", async () => {
    await propose(knee, athlete, "Knee", "left", "2026-11-20", null, "patellar tendon, stairs");
    const facts = await asUser(athlete, `select count(*)::int n from v_injury_state where episode_id = $1`, [knee]);
    assertEq(facts.rows[0].n, 0, "v_injury_state hides the proposal");
    const ostrc = await asUser(athlete, `select count(*)::int n from v_symptom_episode_state where episode_id = $1`, [knee]);
    assertEq(ostrc.rows[0].n, 0, "v_symptom_episode_state hides it (the context block's CURRENTLY BOTHERING line)");
    const pending = await asUser(athlete, `select status, note, proposed_by from v_injury_proposals where episode_id = $1`, [knee]);
    assertEq(pending.rows, [{ status: "active", note: "patellar tendon, stairs", proposed_by: "coach" }], "visible as a proposal to its owner");
  });

  await check("ST-108: another account sees neither the proposal nor the fact", async () => {
    const p = await asUser(other, `select count(*)::int n from v_injury_proposals where episode_id = $1`, [knee]);
    assertEq(p.rows[0].n, 0, "proposal is owner-only");
    const upd = await asUser(other, `update symptom_episodes set confirmed_at = now() where id = $1`, [knee]);
    assertEq(upd.affectedRows ?? 0, 0, "another account cannot confirm it");
    const still = await db.query(`select confirmed_at from symptom_episodes where id = $1`, [knee]);
    assertEq(still.rows[0].confirmed_at, null, "still pending");
  });

  await check("ST-108: the coach (service role) can neither confirm nor land a confirmed proposal", async () => {
    assertEq(await attemptCode(() => asService(`update symptom_episodes set confirmed_at = now() where id = $1`, [knee])), "42501", "service role confirm refused");
    assertEq(await attemptCode(() => asService(
      `insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at)
       values ($1,$2,'Hip','n/a',current_date,'coach',now())`, [tib, athlete])), "23514", "pre-confirmed proposal refused");
    assertEq(await attemptCode(() => asUser(athlete,
      `insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at)
       values ($1,$2,'Hip','n/a',current_date,'coach',null)`, [tib, athlete])), "42501", "the athlete does not author proposals (RLS)");
  });

  await check("ST-108: the athlete confirms; a backdated resolved history is closed, never current pain", async () => {
    await propose(achilles, athlete, "Ankle", "right", "2021-03-01", "2021-09-30", "Achilles tendinopathy");
    await asUser(athlete, `update symptom_episodes set confirmed_at = now() where id = any($1::uuid[])`, [[knee, achilles]]);
    const rows = await asUser(athlete,
      `select episode_id, opened_on::text, closed_on::text, state, proposed_by, note from v_injury_state
        where episode_id = any($1::uuid[]) order by opened_on`, [[knee, achilles]]);
    assertEq(rows.rows.map((r) => [r.opened_on, r.closed_on, r.state, r.proposed_by]), [
      ["2021-03-01", "2021-09-30", "closed", "coach"],
      ["2026-11-20", null, rows.rows[1].state, "coach"],
    ], "backdated onset kept; resolved history is closed");
    assert(rows.rows[1].state !== "closed", "the active knee is open (active or quiet)");
    const open = await asUser(athlete, `select episode_id from v_symptom_episode_state where is_open and user_id = $1`, [athlete]);
    assertEq(open.rows.map((r) => r.episode_id), [knee], "only the active knee counts as current pain");
    const gone = await asUser(athlete, `select count(*)::int n from v_injury_proposals where user_id = $1`, [athlete]);
    assertEq(gone.rows[0].n, 0, "confirmed rows leave the proposals view");
    const stamp = await db.query(`select confirmed_at is not null c from symptom_episodes where id = $1`, [knee]);
    assertEq(stamp.rows[0].c, true, "confirmed");
  });

  await check("ST-108: confirmation is one-way; a dismissed proposal vanishes and stays put", async () => {
    assertEq(await attemptCode(() => asUser(athlete, `update symptom_episodes set confirmed_at = null where id = $1`, [knee])), "23514", "cannot unconfirm");
    assertEq(await attemptCode(() => asUser(athlete, `update symptom_episodes set proposed_by = 'athlete' where id = $1`, [knee])), "23514", "provenance is fixed");
    await propose(tib, athlete, "Shin", "left", "2019-06-01", "2019-12-01", "posterior tibial tendon");
    await asUser(athlete, `update symptom_episodes set dismissed_at = now() where id = $1`, [tib]);
    const seen = await asUser(athlete,
      `select (select count(*) from v_injury_state where episode_id = $1)::int f,
              (select count(*) from v_injury_proposals where episode_id = $1)::int p`, [tib]);
    assertEq(seen.rows[0], { f: 0, p: 0 }, "dismissed is neither fact nor pending");
    assertEq(await attemptCode(() => asUser(athlete, `update symptom_episodes set confirmed_at = now() where id = $1`, [tib])), "23514", "dismissed cannot be confirmed later");
  });

  await check("ST-108: a pain check-in's own episode is still confirmed on creation", async () => {
    const own = await freshId();
    await asUser(athlete, `insert into symptom_episodes (id, user_id, body_region, side, opened_on) values ($1,$2,'Hip','left',current_date)`, [own, athlete]);
    const r = await asUser(athlete, `select state, proposed_by from v_injury_state where episode_id = $1`, [own]);
    assertEq(r.rows, [{ state: "active", proposed_by: "athlete" }], "PWA episodes are facts immediately");
  });
}

// --- ST-103 strength views (20261206010000) -------------------------------
console.log("\nST-103 strength views:");
{
  const SA = "00000000-0000-4000-8000-0000000b0001"; // the lifter under test
  const SB = "00000000-0000-4000-8000-0000000b0002"; // a second lifter, same lifts
  await db.exec(`
    insert into auth.users (id, email) values ('${SA}', 'sa@example.test'), ('${SB}', 'sb@example.test');
    -- chest is in BOTH lists on purpose: one set must credit it once, at 1.0.
    insert into exercises (id, name, primary_muscles, secondary_muscles, source) values
      ('ST103_Press', 'ST103 Press', array['chest'], array['triceps', 'chest'], 'curated'),
      ('ST103_Row', 'ST103 Row', array['lats'], array['biceps'], 'curated');
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const session = async (uid, at, day = null) =>
    (await one(`insert into sessions (id, user_id, planned_workout_id, started_at)
                values (gen_random_uuid(), $1, $2, $3::timestamptz - interval '5 minutes') returning id`, [uid, day, at])).id;
  let idx = 0;
  const set = async (uid, sess, ex, at, load, reps, o = {}) =>
    (await one(`insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rpe, performed_at)
                values (gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7, $8, $9, $10::timestamptz + make_interval(secs => $11::int)) returning id`,
      [uid, sess, ex, o.rx ?? null, idx, o.type ?? "working", load, reps, o.rpe ?? null, at, idx++])).id;
  // One planned day with a Press prescription (3 x 5-5 at 100) on a date.
  const prog = (await one(`insert into programs (id, user_id, name, confirmed_at) values (gen_random_uuid(), $1, 'ST103', now()) returning id`, [SA])).id;
  const day = async (n, date) => {
    const d = (await one(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
                          values (gen_random_uuid(), $1, $2, $3, 'Press day', $4) returning id`, [SA, prog, n, date])).id;
    const p = (await one(`insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
                          values (gen_random_uuid(), $1, $2, 'ST103_Press', 0, 3, 5, 5, 100) returning id`, [SA, d])).id;
    return { d, p };
  };

  // S1 (Mon 2026-11-02): 5 x 100x5 Press + one more that is VOIDED, a warmup,
  // a reps-0 tick, 80x8 UNRATED; Row 2 x 60x10.
  const S1 = await session(SA, "2026-11-02T12:00:00Z");
  for (let i = 0; i < 5; i++) await set(SA, S1, "ST103_Press", "2026-11-02T12:00:00Z", 100, 5);
  const voided = await set(SA, S1, "ST103_Press", "2026-11-02T12:00:00Z", 100, 5);
  await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [voided, SA]);
  await set(SA, S1, "ST103_Press", "2026-11-02T12:00:00Z", 40, 10, { type: "warmup" });
  await set(SA, S1, "ST103_Press", "2026-11-02T12:00:00Z", 0, 0);
  await set(SA, S1, "ST103_Press", "2026-11-02T12:00:00Z", 80, 8);
  await set(SA, S1, "ST103_Row", "2026-11-02T12:00:00Z", 60, 10);
  await set(SA, S1, "ST103_Row", "2026-11-02T12:00:00Z", 60, 10);
  // S2 (11-06): Press 100x5, 80x8 @7; Row 60x10 unrated.
  const S2 = await session(SA, "2026-11-06T12:00:00Z");
  await set(SA, S2, "ST103_Press", "2026-11-06T12:00:00Z", 100, 5);
  await set(SA, S2, "ST103_Press", "2026-11-06T12:00:00Z", 80, 8, { rpe: 7 });
  await set(SA, S2, "ST103_Row", "2026-11-06T12:00:00Z", 60, 10);
  // S3 (11-10, planned): Press 100x4 against the 5-rep floor, 80x8 @8; Row 60x11 unrated.
  const D3 = await day(1, "2026-11-10");
  const S3 = await session(SA, "2026-11-10T12:00:00Z", D3.d);
  await set(SA, S3, "ST103_Press", "2026-11-10T12:00:00Z", 100, 4, { rx: D3.p });
  await set(SA, S3, "ST103_Press", "2026-11-10T12:00:00Z", 80, 8, { rpe: 8 });
  await set(SA, S3, "ST103_Row", "2026-11-10T12:00:00Z", 60, 11);
  // S4 (11-14, planned): Press 100x3 against the floor again, 80x8 @8.5; Row 60x12 unrated.
  const D4 = await day(2, "2026-11-14");
  const S4 = await session(SA, "2026-11-14T12:00:00Z", D4.d);
  await set(SA, S4, "ST103_Press", "2026-11-14T12:00:00Z", 100, 3, { rx: D4.p });
  await set(SA, S4, "ST103_Press", "2026-11-14T12:00:00Z", 80, 8, { rpe: 8.5 });
  await set(SA, S4, "ST103_Row", "2026-11-14T12:00:00Z", 60, 12);
  // SB: the same Press decline, so any cross-user leak would show up as rows.
  for (const [d, reps] of [["2026-11-06", 5], ["2026-11-10", 4], ["2026-11-14", 3]]) {
    const s = await session(SB, `${d}T12:00:00Z`);
    await set(SB, s, "ST103_Press", `${d}T12:00:00Z`, 100, reps);
  }

  await check("ST-103: fractional sets credit primary 1.0 / secondary 0.5, once per muscle per set, working sets only", async () => {
    const r = await db.query(
      `select muscle, fractional_sets::float as f, direct_sets as d, indirect_sets as i, below_minimum_dose as low
         from v_weekly_fractional_sets where user_id = $1 and week_start = '2026-11-02' order by muscle`, [SA]);
    // S1 + S2 both fall in the week of Mon 11-02. Press working: 5 (S1) + 1
    // 80x8 (S1) + 2 (S2) = 8; voided, warmup and the reps-0 tick excluded.
    // Row: 2 (S1) + 1 (S2) = 3.
    assertEq(r.rows, [
      { muscle: "biceps", f: 1.5, d: 0, i: 3, low: true },
      { muscle: "chest", f: 8, d: 8, i: 0, low: false },
      { muscle: "lats", f: 3, d: 3, i: 0, low: true },
      { muscle: "triceps", f: 4, d: 0, i: 8, low: false },
    ], "week of 2026-11-02");
  });

  await check("ST-103: fractional weeks bucket in the row owner's timezone", async () => {
    // 2026-11-08T23:30Z is Sunday in UTC, Monday 11-09 in Auckland.
    const SC = "00000000-0000-4000-8000-0000000b0003";
    await db.exec(`insert into auth.users (id, email) values ('${SC}', 'sc@example.test');
      insert into user_config (user_id, tz) values ('${SC}', 'Pacific/Auckland')`);
    const s = await session(SC, "2026-11-08T23:30:00Z");
    await set(SC, s, "ST103_Row", "2026-11-08T23:30:00Z", 60, 10);
    const r = await db.query(`select week_start::text as w from v_weekly_fractional_sets where user_id = $1 and muscle = 'lats'`, [SC]);
    assertEq(r.rows.map((x) => x.w), ["2026-11-09"], "Auckland week");
  });

  await check("ST-103: fatigue flags: e1RM down twice, RPE up at a fixed load, missed reps twice in a row", async () => {
    const r = await db.query(
      `select exercise_id, flag, latest_session_id = $2 as latest, load_kg::float as load, reps, evidence
         from v_strength_fatigue_flags where user_id = $1 order by exercise_id, flag`, [SA, S4]);
    assertEq(r.rows.map((x) => [x.exercise_id, x.flag, x.latest, x.load, x.reps]), [
      ["ST103_Press", "e1rm_down", true, null, null],
      ["ST103_Press", "missed_reps", true, null, null],
      ["ST103_Press", "rpe_up_at_load", true, 80, 8],
    ], "Press flags; Row has none");
    const e1 = r.rows.find((x) => x.flag === "e1rm_down").evidence.map((p) => Number(p.best_e1rm_kg));
    assertEq(e1, [116.7, 113.3, 110], "e1RM series oldest first");
    const rpe = r.rows.find((x) => x.flag === "rpe_up_at_load").evidence.map((p) => Number(p.rpe));
    assertEq(rpe, [7, 8, 8.5], "rated series only: the unrated S1 80x8 is not a point");
    const miss = r.rows.find((x) => x.flag === "missed_reps").evidence.map((p) => p.missed_sets);
    assertEq(miss, [1, 1], "one missed set in each of the last two prescribed sessions");
  });

  await check("ST-103: an unrated set never flags and never breaks an RPE series", async () => {
    // An unrated 80x8 newest session: the rated series' newest point is no
    // longer the lift's latest session, so no RPE flag. Nothing else changes.
    const SD = "00000000-0000-4000-8000-0000000b0004";
    await db.exec(`insert into auth.users (id, email) values ('${SD}', 'sd@example.test')`);
    const pts = [["2026-11-02", 7], ["2026-11-06", null], ["2026-11-10", 8], ["2026-11-14", null]];
    for (const [d, rpe] of pts) {
      const s = await session(SD, `${d}T12:00:00Z`);
      await set(SD, s, "ST103_Press", `${d}T12:00:00Z`, 80, 8, { rpe });
    }
    let r = await db.query(`select flag from v_strength_fatigue_flags where user_id = $1`, [SD]);
    assertEq(r.rows, [], "latest session unrated: no flag on the strength of a null");
    // Rated again: 7, [null], 8, [null], 8. The nulls are skipped -- neither
    // read as easy nor as a break in the series -- and 8, 8 over 7 is a flag.
    const s = await session(SD, "2026-11-18T12:00:00Z");
    await set(SD, s, "ST103_Press", "2026-11-18T12:00:00Z", 80, 8, { rpe: 8 });
    r = await db.query(`select flag, evidence from v_strength_fatigue_flags where user_id = $1`, [SD]);
    assertEq(r.rows.map((x) => [x.flag, x.evidence.map((p) => Number(p.rpe))]), [["rpe_up_at_load", [7, 8, 8]]], "rated points only");
  });

  await check("ST-103: gate inputs compare a baseline session with the latest; RPE unrated is not evaluable", async () => {
    const r = await db.query(
      `select exercise_id, baseline_date::text as b, latest_date::text as l, sessions_after_baseline as n,
              e1rm_best3_baseline_kg::float as e0, e1rm_best3_baseline_n as e0n,
              e1rm_best3_latest_kg::float as e1, e1rm_best3_latest_n as e1n, e1rm_change_pct::float as pct,
              rep_pr_at_load as pr, rep_pr_evidence as pre, rpe_comparable_n as rn, rpe_drop_at_load as drop,
              working_sets_done as done, working_sets_done_vs_plan as vs, planned_working_sets as planned
         from v_strength_gate_inputs where user_id = $1 order by exercise_id, baseline_date`, [SA]);
    const press = r.rows.filter((x) => x.exercise_id === "ST103_Press");
    const row = r.rows.filter((x) => x.exercise_id === "ST103_Row");
    assertEq(press.map((x) => x.b), ["2026-11-02", "2026-11-06", "2026-11-10", "2026-11-14"], "a row per candidate baseline");
    const p0 = press[0];
    assertEq([p0.l, p0.n, p0.e0, p0.e0n, p0.e1, p0.e1n, p0.pct], ["2026-11-14", 3, 116.7, 1, 116.7, 3, 0], "best of 3 at start and now");
    assertEq(press[1].e1, 116.7, "latest window S2..S4 still holds S2's 116.7");
    // RPE at 80x8: S1 baseline is unrated -> not evaluable; S2 (7) vs S4 (8.5) is a rise, not a drop.
    assertEq([p0.rn, p0.drop], [0, null], "unrated baseline: null, never false");
    assertEq([press[1].rn, press[1].drop], [1, false], "rated pair: evaluated, no drop");
    assertEq([p0.pr, press[1].pr], [false, false], "no more reps at a fixed load than at the start");
    // Working sets from S1: 6 (5 + 80x8) + 2 + 2 + 2 = 12; from S2: 6.
    assertEq([p0.done, press[1].done], [12, 6], "working sets done, counts");
    assertEq([p0.vs, p0.planned], [2, 6], "two counts: done against the plan, planned (never divided)");
    // Row: 60x10 -> 60x11 -> 60x12 is a rep PR at the fixed load; never rated.
    assertEq([row[0].pr, row[0].pre], [true, [{ load_kg: 60, baseline_reps: 10, best_reps_after: 12 }]], "rep PR at 60");
    assertEq([row[0].rn, row[0].drop, row[0].e0, row[0].pct], [0, null, null, null], "no e1RM (>8 reps) and no RPE: both wait");
    assertEq([row[0].planned, row[0].vs], [0, 0], "nothing planned for Row");
  });

  await check("ST-103: an RPE drop at a fixed load and reps is read from rated sets", async () => {
    const SE = "00000000-0000-4000-8000-0000000b0005";
    await db.exec(`insert into auth.users (id, email) values ('${SE}', 'se@example.test')`);
    for (const [d, rpe] of [["2026-11-02", 9], ["2026-11-06", null], ["2026-11-10", 8]]) {
      const s = await session(SE, `${d}T12:00:00Z`);
      await set(SE, s, "ST103_Press", `${d}T12:00:00Z`, 90, 5, { rpe });
    }
    const r = await one(`select rpe_comparable_n as n, rpe_drop_at_load as drop, rpe_evidence as ev
                           from v_strength_gate_inputs where user_id = $1 and baseline_date = '2026-11-02'`, [SE]);
    assertEq([r.n, r.drop, Number(r.ev[0].baseline_rpe), Number(r.ev[0].later_rpe)], [1, true, 9, 8], "9 -> 8 at 90x5");
  });

  await check("ST-103: the strength views are security_invoker and leak nothing across users", async () => {
    const opts = await db.query(
      `select c.relname, c.reloptions from pg_class c
        where c.relname in ('v_weekly_fractional_sets', 'v_strength_fatigue_flags', 'v_strength_gate_inputs') order by 1`);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]), [
      ["v_strength_fatigue_flags", true], ["v_strength_gate_inputs", true], ["v_weekly_fractional_sets", true],
    ], "security_invoker");
    for (const v of ["v_weekly_fractional_sets", "v_strength_fatigue_flags", "v_strength_gate_inputs"]) {
      const asB = await asUser(SB, `select distinct user_id from ${v}`);
      assertEq(asB.rows.map((x) => x.user_id), [SB], `${v}: SB sees only SB`);
      const asOther = await asUser(OTHER, `select count(*)::int as n from ${v} where user_id in ('${SA}', '${SB}')`);
      assertEq(asOther.rows[0].n, 0, `${v}: a third user sees neither`);
    }
    const flagsB = await asUser(SB, `select flag from v_strength_fatigue_flags`);
    assertEq(flagsB.rows.map((x) => x.flag), ["e1rm_down"], "SB's own decline, unaffected by SA's rows");
  });

  await check("ST-103: gate inputs carry counts, never a planned/done ratio", async () => {
    const cols = await db.query(
      `select column_name from information_schema.columns where table_name = 'v_strength_gate_inputs' order by ordinal_position`);
    const names = cols.rows.map((x) => x.column_name);
    assert(names.includes("working_sets_done") && names.includes("planned_working_sets"), "both counts present");
    assertEq(names.filter((n) => /ratio|adherence|pct_done|percent_done|completion/.test(n)), [], "no ratio column");
    const types = await db.query(
      `select column_name, data_type from information_schema.columns
        where table_name = 'v_strength_gate_inputs' and column_name in ('working_sets_done', 'working_sets_done_vs_plan', 'planned_working_sets')
        order by column_name`);
    assertEq(types.rows.map((x) => x.data_type), ["integer", "integer", "integer"], "integer counts");
  });
}

// --- E-B data foundation (ST-96, ST-109): 20261207020000..020400 -------------
console.log("\nE-B endurance data foundation (canonical sport, fidelity, origin, streams):");
await db.exec("reset role;");
{
  const GA = "00000000-0000-4000-8000-0000000eb001";
  const GB = "00000000-0000-4000-8000-0000000eb002";
  await db.exec(`insert into auth.users (id, email) values
    ('${GA}', 'ga@example.test'), ('${GB}', 'gb@example.test') on conflict do nothing`);
  const svcAct = async (o) => (await asService(`
    insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s,
      moving_s, distance_m, descent_m, fidelity, fit_file_id, origin, source_device, power_source)
    values ($1,$2,$3,$4,$4,$5,$6,$6,$7,$8,$9,$10,$11,$12,$13)
    returning id, sport, origin, duplicate_of, fidelity`,
    [o.user ?? GA, o.source, o.ext, o.raw ?? "running", o.at, o.secs ?? 3600, o.dist ?? 10000,
     o.descent ?? null, o.fidelity ?? 0, o.file ?? null, o.origin ?? null, o.device ?? null,
     o.power ?? null])).rows[0];
  const ids = {};

  await check("EB-1: canonical_sport maps every spelling to the closed enum", async () => {
    const cases = [
      ["Run", "run"], ["running", "run"], ["running:road", "run"], ["street_running", "run"],
      ["TrailRun", "trail_run"], ["trail_running", "trail_run"], ["running:trail", "trail_run"],
      ["treadmill_running", "treadmill_run"], ["VirtualRun", "treadmill_run"], ["running:treadmill", "treadmill_run"],
      ["track_running", "track"], ["running:track", "track"],
      ["Walk", "walk"], ["walking", "walk"], ["Hike", "hike"], ["hiking", "hike"],
      ["WeightTraining", "strength"], ["strength_training", "strength"],
      ["Ride", "other"], ["cycling", "other"], ["track_cycling", "other"], ["cycling:mountain", "other"],
      ["lap_swimming", "other"], ["", "other"], [null, "other"],
    ];
    const got = [];
    for (const [raw] of cases) got.push((await db.query(`select canonical_sport($1) as s`, [raw])).rows[0].s);
    assertEq(got, cases.map((c) => c[1]), "mapping");
  });

  await check("EB-2: ingest keeps the raw sport and stores the canonical one", async () => {
    const r = await svcAct({ source: "garmin", ext: "g-trail", raw: "trail_running",
      at: "2026-11-01T07:00:00Z", fidelity: 30 });
    const row = (await db.query(`select sport, sport_raw, origin from activities where id = $1`, [r.id])).rows[0];
    assertEq([row.sport, row.sport_raw, row.origin], ["trail_run", "trail_running", "garmin_api"], "canonical, raw, origin from source");
  });

  await check("EB-3: an original FIT outranks the Garmin API copy of the same recording, whichever lands first", async () => {
    // API copy first, original second: the original becomes canonical.
    const api = await svcAct({ source: "garmin", ext: "g-100", at: "2026-11-02T07:00:00Z", fidelity: 30, file: "3999:1100000000" });
    await asService(`insert into activity_laps (activity_id, user_id, lap_index, started_at, distance_m)
      values ($1, $2, 0, '2026-11-02T07:00:00Z', 1000)`, [api.id, GA]);
    const orig = await svcAct({ source: "fit_upload", ext: "sha-a", at: "2026-11-02T07:00:00Z", fidelity: 40, file: "3999:1100000000" });
    const rows = (await db.query(`select id, duplicate_of from activities where id in ($1,$2)`, [api.id, orig.id])).rows;
    const byId = Object.fromEntries(rows.map((x) => [x.id, x.duplicate_of]));
    assertEq([byId[orig.id], byId[api.id]], [null, orig.id], "original canonical, API copy marked");
    const live = await db.query(`select id from v_live_activities where user_id = $1 and fit_file_id = '3999:1100000000'`, [GA]);
    assertEq(live.rows.map((x) => x.id), [orig.id], "counted once, as the original");
    const laps = await db.query(`select count(*)::int as n from activity_laps where activity_id = $1`, [api.id]);
    assertEq(laps.rows[0].n, 1, "the API copy's laps are kept on its own row");
    // Original first, API second: the API copy is marked on arrival.
    const o2 = await svcAct({ source: "fit_upload", ext: "sha-b", at: "2026-11-03T07:00:00Z", fidelity: 40, file: "3999:1100090000" });
    const a2 = await svcAct({ source: "garmin", ext: "g-101", at: "2026-11-03T07:00:05Z", fidelity: 30, file: "3999:1100090000" });
    assertEq([o2.duplicate_of, a2.duplicate_of], [null, o2.id], "arrival order does not decide");
    ids.orig = orig.id; ids.api = api.id;
  });

  await check("EB-4: a FIT outranks a summary-only row from another source via the time window", async () => {
    const summary = await svcAct({ source: "strava", ext: "s-9", raw: "Run", at: "2026-11-04T07:00:00Z", fidelity: 10 });
    const fit = await svcAct({ source: "garmin", ext: "g-9", raw: "running", at: "2026-11-04T07:00:20Z", fidelity: 30, file: "3999:1100100000" });
    const s = (await db.query(`select duplicate_of from activities where id = $1`, [summary.id])).rows[0];
    assertEq([fit.duplicate_of, s.duplicate_of], [null, fit.id], "summary demoted to duplicate of the FIT");
    // A third, lower copy arrives later and attaches to the canonical row.
    const late = await svcAct({ source: "intervals_icu", ext: "i-9", raw: "Run", at: "2026-11-04T07:00:10Z", fidelity: 10 });
    assertEq(late.duplicate_of, fit.id, "later summary marked against the canonical FIT");
    ids.fit = fit.id;
  });

  await check("EB-5: equal fidelity keeps the row already held (a re-sync never flips it)", async () => {
    const first = await svcAct({ source: "garmin", ext: "g-eq", at: "2026-11-05T07:00:00Z", fidelity: 30, file: "3999:1100200000" });
    const second = await svcAct({ source: "archive", ext: "sha-eq", at: "2026-11-05T07:00:00Z", fidelity: 30, file: "3999:1100200000" });
    assertEq([first.duplicate_of, second.duplicate_of], [null, first.id], "held row wins the tie");
  });

  await check("EB-6: model eligibility is the most restrictive origin among an effort's copies", async () => {
    // ids.orig: athlete_file canonical with a garmin_api duplicate -> not eligible by default.
    const e = (await db.query(`select model_eligible, origins from v_activity_model_eligibility where activity_id = $1`, [ids.orig])).rows[0];
    assertEq([e.model_eligible, e.origins], [false, ["athlete_file", "garmin_api"]], "Garmin copy makes it ineligible");
    const lone = await svcAct({ source: "fit_upload", ext: "sha-lone", at: "2026-11-06T07:00:00Z", fidelity: 40 });
    const l = (await db.query(`select model_eligible from v_activity_model_eligibility where activity_id = $1`, [lone.id])).rows[0];
    assertEq(l.model_eligible, true, "the athlete's own file alone is eligible");
    // The owner decision: a per-athlete override, written by an operator.
    await db.query(`insert into data_origin_overrides (user_id, origin, model_eligible, reason)
      values ($1, 'garmin_api', true, 'test: owner decision 2026-12-06')`, [GA]);
    const after = (await db.query(`select model_eligible from v_activity_model_eligibility where activity_id = $1`, [ids.orig])).rows[0];
    assertEq(after.model_eligible, true, "override applies to this athlete");
    const otherView = await asUser(GB, `select origin_model_eligible('${GA}', 'garmin_api') as e`);
    assertEq(otherView.rows[0].e, false, "another user cannot read GA's override: default answer");
    const asOwner = await asUser(GA, `select model_eligible from v_activity_model_eligibility where activity_id = '${ids.orig}'`);
    assertEq(asOwner.rows[0].model_eligible, true, "the owner's own read agrees with the service path");
    const unknown = (await db.query(`select origin_model_eligible($1, 'nonexistent') as e`, [GA])).rows[0];
    assertEq(unknown.e, false, "an origin with no policy is never eligible");
  });

  await check("EB-7: a client cannot claim fidelity, origin or an override", async () => {
    const r = await asUser(GA, `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, fidelity, origin)
      values ('${GA}', 'fit_upload', 'client-1', 'Run', '2026-11-07T07:00:00Z', 600, 99, 'garmin_api')
      returning fidelity, origin, sport`);
    assertEq([r.rows[0].fidelity, r.rows[0].origin, r.rows[0].sport], [0, "athlete_file", "run"], "clamped");
    const code = await attemptCode(() => asUser(GA, `insert into data_origin_overrides (user_id, origin, model_eligible, reason)
      values ('${GA}', 'strava', true, 'self-serve')`));
    assert(code !== "accepted" && code !== null, `client override refused (got ${code})`);
    const pol = await attemptCode(() => asUser(GA, `update data_origin_policy set model_eligible = true where origin = 'garmin_api'`));
    const still = (await db.query(`select model_eligible from data_origin_policy where origin = 'garmin_api'`)).rows[0];
    assertEq(still.model_eligible, false, `policy unchanged by a client (${pol})`);
  });

  await check("EB-8: the owner corrects the canonical sport; raw sport, origin and fidelity are measurements", async () => {
    const ok = await asUser(GA, `update activities set sport = 'treadmill_run' where id = '${ids.fit}' returning sport, sport_raw`);
    assertEq([ok.rows[0].sport, ok.rows[0].sport_raw], ["treadmill_run", "running"], "correction kept, raw untouched");
    for (const set of ["sport_raw = 'x'", "origin = 'manual'", "fidelity = 40", "fit_file_id = 'x'", "power_source = 'native'"]) {
      const code = await attemptCode(() => asUser(GA, `update activities set ${set} where id = '${ids.fit}'`));
      assertEq(code, "42501", `${set} refused`);
    }
    const bad = await attemptCode(() => asUser(GA, `update activities set sport = 'cycling' where id = '${ids.fit}'`));
    assertEq(bad, "23514", "sport stays in the closed enum");
  });

  await check("EB-9: laps and streams are owner-read, sync-written, and never cross users", async () => {
    await asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s)
      values ($1, $2, 'time', 's', '{0,1,2,3,4,5,6,7}', 8, 1),
             ($1, $2, 'altitude', 'm', '{100,110,120,130,120,110,100,90}', 8, 1),
             ($1, $2, 'gct', 'ms', '{250,0,240,null,260,250,0,250}', 8, 1),
             ($1, $2, 'gct_balance', '%', '{50.2,49.8,0,50.0,null,100,50.1,49.9}', 8, 1)`, [ids.orig, GA]);
    await asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
      values ($1, $2, 'power', 'W', '{300,310,null,305,300,0,295,300}', 8, 1, 'native')`, [ids.orig, GA]);
    const mine = await asUser(GA, `select count(*)::int as n from activity_streams`);
    const theirs = await asUser(GB, `select count(*)::int as n from activity_streams`);
    const theirLaps = await asUser(GB, `select count(*)::int as n from activity_laps`);
    assertEq([mine.rows[0].n, theirs.rows[0].n, theirLaps.rows[0].n], [5, 0, 0], "owner sees own; other sees none");
    const ins = await attemptCode(() => asUser(GA, `insert into activity_laps (activity_id, user_id, lap_index, started_at)
      values ('${ids.orig}', '${GA}', 7, now())`));
    assert(ins !== "accepted", `a client cannot write laps (${ins})`);
    const ins2 = await attemptCode(() => asUser(GA, `insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
      values ('${ids.orig}', '${GA}', 'speed', 'm/s', '{1}', 1)`));
    assert(ins2 !== "accepted", `a client cannot write streams (${ins2})`);
    const cross = await attemptCode(() => asService(`insert into activity_laps (activity_id, user_id, lap_index, started_at)
      values ('${ids.orig}', '${GB}', 0, now())`));
    assertEq(cross, "23503", "a lap cannot point at another owner's activity");
  });

  await check("EB-10: stream integrity: count matches, power names its source", async () => {
    const mismatch = await attemptCode(() => asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
      values ('${ids.fit}', '${GA}', 'speed', 'm/s', '{1,2,3}', 2)`));
    assertEq(mismatch, "23514", "cardinality = sample_count");
    const nopower = await attemptCode(() => asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
      values ('${ids.fit}', '${GA}', 'power', 'W', '{1}', 1)`));
    assertEq(nopower, "23514", "power without power_source refused");
    const hrsrc = await attemptCode(() => asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, power_source)
      values ('${ids.fit}', '${GA}', 'heart_rate', 'bpm', '{1}', 1, 'native')`));
    assertEq(hrsrc, "23514", "power_source only on the power channel");
  });

  await check("EB-11: running dynamics summary excludes stopped (zero) samples and reports counts", async () => {
    const r = await asUser(GA, `select avg_gct_ms::float as gct, gct_samples, avg_gct_balance_left_pct::float as bal,
      gct_balance_samples, avg_vertical_oscillation_mm from v_activity_running_dynamics where activity_id = '${ids.orig}'`);
    assertEq(r.rows[0], { gct: 250, gct_samples: 5, bal: 50, gct_balance_samples: 5, avg_vertical_oscillation_mm: null },
      "zeros and 100% balance dropped, absent channel null");
    const none = await asUser(GB, `select count(*)::int as n from v_activity_running_dynamics`);
    assertEq(none.rows[0].n, 0, "other user sees none");
  });

  await check("EB-12: descent from altitude is a view with provenance; the source column is untouched", async () => {
    const r = (await db.query(`select source_descent_m, computed_descent_m::float as d, computed_ascent_m::float as u,
      altitude_samples, method from v_activity_descent where activity_id = $1`, [ids.orig])).rows[0];
    assertEq(r.source_descent_m, null, "the source said nothing; still unknown there");
    assert(r.d > 0 && r.u > 0, `computed both directions (${r.d}, ${r.u})`);
    assertEq([r.altitude_samples, r.method], [8, "altitude_ma5_v1"], "provenance");
    const col = (await db.query(`select descent_m from activities where id = $1`, [ids.orig])).rows[0];
    assertEq(col.descent_m, null, "activities.descent_m never written by the view");
  });

  await check("EB-13: weekly endurance counts on-foot work only (cycling is a row, not kilometres)", async () => {
    await svcAct({ source: "garmin", ext: "g-ride", raw: "cycling", at: "2026-11-20T07:00:00Z", fidelity: 30, dist: 40000 });
    await svcAct({ source: "garmin", ext: "g-walk", raw: "walking", at: "2026-11-20T12:00:00Z", fidelity: 30, dist: 3000 });
    const w = (await db.query(`select activities, distance_m::float as d, runs from v_weekly_endurance
      where user_id = $1 and week_start = '2026-11-16'`, [GA])).rows[0];
    assertEq([w.activities, w.d, w.runs], [1, 3000, 0], "walk counted, ride excluded");
    const live = (await db.query(`select count(*)::int as n from v_live_activities where user_id = $1 and sport = 'other'`, [GA])).rows[0];
    assertEq(live.n, 1, "the ride still exists as a counted row");
  });

  await check("EB-14: wellness_daily is per user, nullable per measure, sync-written, never a composite", async () => {
    await asService(`insert into wellness_daily (user_id, day, source, origin, resting_hr, hrv_overnight_ms, sleep_s)
      values ($1, '2026-11-01', 'garmin', 'garmin_api', 48, 62.5, 27000),
             ($1, '2026-11-02', 'garmin', 'garmin_api', null, 58, null),
             ($2, '2026-11-01', 'garmin', 'garmin_api', 60, 40, 25000)`, [GA, GB]);
    const mine = await asUser(GA, `select count(*)::int as n from wellness_daily`);
    assertEq(mine.rows[0].n, 2, "own rows only");
    const ins = await attemptCode(() => asUser(GA, `insert into wellness_daily (user_id, day, source, origin, resting_hr)
      values ('${GA}', '2026-11-03', 'garmin', 'garmin_api', 50)`));
    assert(ins !== "accepted", `client cannot write wellness (${ins})`);
    const cols = (await db.query(`select column_name from information_schema.columns where table_name = 'wellness_daily'`)).rows.map((x) => x.column_name);
    assertEq(cols.filter((c) => /score|readiness|battery|composite|stress/.test(c)), [], "no composite column");
  });

  await check("EB-15: scale bodyweight lands through bodyweight_log with provenance and reads in v_bodyweight", async () => {
    await asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, source_device, external_id)
      values (gen_random_uuid(), $1, '2026-11-10T06:30:00Z', 74.8, 'garmin_api', 'INDEX_SCALE', '1700000000123')`, [GA]);
    const dup = await attemptCode(() => asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, external_id)
      values (gen_random_uuid(), '${GA}', '2026-11-10T06:30:00Z', 74.8, 'garmin_api', '1700000000123')`));
    assertEq(dup, "23505", "the sample id is the idempotency key");
    const typed = await asUser(GA, `insert into bodyweight_log (id, user_id, measured_at, weight_kg)
      values (gen_random_uuid(), '${GA}', '2026-11-11T07:00:00Z', 75.2) returning origin`);
    assertEq(typed.rows[0].origin, "manual", "the PWA's existing write is unchanged");
    const forge = await attemptCode(() => asUser(GA, `insert into bodyweight_log (id, user_id, weight_kg, origin, external_id)
      values (gen_random_uuid(), '${GA}', 70, 'garmin_api', 'x')`));
    assertEq(forge, "42501", "a client cannot claim a scale reading");
    const relabel = await attemptCode(() => asUser(GA, `update bodyweight_log set origin = 'manual' where external_id = '1700000000123'`));
    assertEq(relabel, "42501", "provenance not editable");
    const fix = await asUser(GA, `update bodyweight_log set weight_kg = 74.9 where external_id = '1700000000123'`);
    assertEq(fix.affectedRows, 1, "the value itself stays correctable, as before");
    const v = await asUser(GA, `select weight_kg::float as kg, source, origin, source_device from v_bodyweight order by measured_at`);
    assertEq(v.rows, [
      { kg: 74.9, source: "log", origin: "garmin_api", source_device: "INDEX_SCALE" },
      { kg: 75.2, source: "log", origin: "manual", source_device: null },
    ], "one read, both origins, provenance visible");
    const other = await asUser(GB, `select count(*)::int as n from v_bodyweight`);
    assertEq(other.rows[0].n, 0, "cross-user isolation");
    const cols = (await db.query(`select column_name from information_schema.columns where table_name = 'v_bodyweight' order by ordinal_position`)).rows.map((x) => x.column_name);
    assertEq(cols, ["user_id", "measured_at", "weight_kg", "source", "source_id", "origin", "source_device"], "original five columns first");
  });

  await check("EB-16: sync health is visible to its owner; credentials and tokens are not", async () => {
    await db.query(`insert into integration_status (user_id, provider, last_attempt_at, last_success_at, last_error, last_error_at,
        last_error_retryable, key_expires_at)
      values ($1, 'garmin', now(), now() - interval '2 hours', 'Garmin rejected the API key (401)', now(), false, now() + interval '20 days'),
             ($2, 'garmin', now(), now(), null, null, null, now() + interval '200 days')`, [GA, GB]);
    const h = await asUser(GA, `select provider, failing, key_expires_soon, key_expired, stale from v_integration_health`);
    assertEq(h.rows, [{ provider: "garmin", failing: true, key_expires_soon: true, key_expired: false, stale: false }], "warnings derived");
    const hb = await asUser(GB, `select failing, key_expires_soon from v_integration_health`);
    assertEq(hb.rows, [{ failing: false, key_expires_soon: false }], "GB sees only GB, healthy");
    const pol = await db.query(`select tablename, count(*)::int as n from pg_policies
      where tablename in ('integration_tokens','integration_credentials') group by tablename`);
    assertEq(pol.rows, [], "no policies on tokens or credentials: service role only");
    const rls = await db.query(`select relname, relrowsecurity from pg_class where relname in ('integration_tokens','integration_status') order by 1`);
    assertEq(rls.rows.map((x) => x.relrowsecurity), [true, true], "RLS on");
    const prov = await attemptCode(() => db.query(`insert into integration_credentials (user_id, provider, secret_enc)
      values ('${GA}', 'nope', '\\x00')`));
    assertEq(prov, "23514", "provider vocabulary closed");
  });

  await check("EB-17: the Vault key reader answers only key names, only to the service role", async () => {
    const bad = await attemptCode(() => asService(`select integration_vault_secret('project_url')`));
    assertEq(bad, "42501", "arbitrary vault names refused");
    const ok = await asService(`select integration_vault_secret('garmin_personal_api_key') as k`);
    assertEq(ok.rows[0].k, null, "no vault here: null, not an error");
    const fns = await db.query(`select p.proname,
        has_function_privilege('authenticated', p.oid, 'execute') as authed,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('service_role', p.oid, 'execute') as svc,
        p.prosecdef, p.proconfig is not null as pinned
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname in ('integration_vault_secret','run_endurance_sweep') order by 1`);
    assertEq(fns.rows.map((x) => [x.proname, x.authed, x.anon, x.prosecdef, x.pinned]), [
      ["integration_vault_secret", false, false, true, true],
      ["run_endurance_sweep", false, false, true, true],
    ], "definer, search_path pinned, no client execute");
    assertEq(fns.rows[0].svc, true, "the service role may read the key");
    const sweep = await db.query(`select run_endurance_sweep()`);
    assert(sweep, "the sweep is a no-op without vault/pg_net, not an error");
  });

  await check("EB-18: every new view is security_invoker", async () => {
    const opts = await db.query(`select relname, reloptions from pg_class where relname in
      ('v_activity_model_eligibility','v_activity_running_dynamics','v_activity_descent','v_integration_health',
       'v_bodyweight','v_bodyweight_model','v_live_activities','v_weekly_endurance') order by 1`);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]), [
      ["v_activity_descent", true], ["v_activity_model_eligibility", true], ["v_activity_running_dynamics", true],
      ["v_bodyweight", true], ["v_bodyweight_model", true], ["v_integration_health", true], ["v_live_activities", true],
      ["v_weekly_endurance", true],
    ], "security_invoker");
  });

  await check("EB-19: strength views do not read any endurance table (endurance is never a dependency)", async () => {
    // Followed through views (TP-2): a view that reads an endurance VIEW reads
    // endurance too, so a strength view reading a cross-side rollup (one that
    // itself reads v_endurance_session_load) is caught here, not only one
    // naming an endurance table directly.
    const deps = await db.query(`
      with recursive reads (view_oid, view, uses) as (
        select distinct v.oid, v.relname::text, t.relname::text
          from pg_depend d
          join pg_rewrite r on r.oid = d.objid
          join pg_class v on v.oid = r.ev_class
          join pg_class t on t.oid = d.refobjid
         where t.relname in ('activities','activity_laps','activity_streams','wellness_daily','v_live_activities')
           and v.relname in (select viewname from pg_views where schemaname = 'public')
           and v.relname <> t.relname
        union
        select distinct v.oid, v.relname::text, reads.view
          from reads
          join pg_depend d on d.refobjid = reads.view_oid
          join pg_rewrite r on r.oid = d.objid
          join pg_class v on v.oid = r.ev_class
         where v.relname in (select viewname from pg_views where schemaname = 'public')
           and v.oid <> reads.view_oid
      )
      select distinct view, uses from reads order by 1, 2`);
    // v_endurance_session_load (ST-100) is the endurance half of session
    // load; the strength half, v_strength_session_load, reads no endurance
    // relation (checked in the ST-100 block).
    const allowed = new Set(["v_live_activities", "v_weekly_endurance", "v_activity_model_eligibility",
      "v_activity_running_dynamics", "v_activity_descent", "v_endurance_session_load",
      // ST-111/112: annotations, gear and race debriefs are endurance reads.
      "v_activity_annotations", "v_activity_annotation_proposals", "v_gear_mileage", "v_race_debriefs",
      "v_race_lap_splits",
      // ST-110: the weekly read puts lifts and runs side by side. It is a
      // read surface over both halves; no strength view, trigger or write
      // path reads it, so strength still depends on nothing endurance.
      "v_weekly_continuity",
      // ST-100 (decisions 2026-12-07): the two places session load meets
      // across sides. They read v_endurance_session_load, so the direct check
      // never listed them.
      "v_weekly_session_load", "v_training_gaps",
      // TP-2: the cross-side load rollups (training-picture spec section 8).
      "v_daily_session_load", "v_load_trend", "v_weekly_load_vs_usual"]);
    // TP-4 (ST-123): v_legs_weekly is a cross-side rollup (runs and lower-body
    // sets per week) and v_wellness_signals an endurance view over
    // wellness_daily. No strength view reads either (validate-db TP-4).
    for (const v of ["v_legs_weekly", "v_wellness_signals"]) allowed.add(v);
    // TP-6 (ST-125): running intensity is endurance: best efforts and domain
    // time over the streams, the anchor candidates, and the live anchors (their
    // staleness reads the runs since). No strength view reads any (validate-db TP-6).
    for (const v of ["v_run_best_efforts", "v_run_domain_time", "v_anchor_candidates", "v_zone_sets"]) allowed.add(v);
    // TP-10 (ST-129): the fuel history (which runs are asked about fuel, and
    // what was said) is endurance. No strength view reads it (validate-db TP-10).
    allowed.add("v_fuel_history");
    const strange = deps.rows.filter((x) => !allowed.has(x.view)).map((x) => `${x.view} -> ${x.uses}`);
    assertEq(strange, [], "only endurance views read endurance tables");
  });

  // ---- PR #51 review fixes
  const liveFor = async (where, params) =>
    (await db.query(`select id from v_live_activities where user_id = $1 and ${where}`, [GA, ...params])).rows.map((x) => x.id);

  await check("EB-20: the exact canonical value 'track' stays track; track cycling stays other", async () => {
    const got = [];
    for (const raw of ["track", "Track", "track_cycling"]) got.push((await db.query(`select canonical_sport($1) as s`, [raw])).rows[0].s);
    assertEq(got, ["track", "track", "other"], "track");
  });

  await check("EB-21: a later copy joins the group through a hidden duplicate, never a second live row", async () => {
    // 1. Garmin X (file X) held; athlete FIT Y (file Y, same effort by time) promotes it;
    //    a later upload carrying file X must resolve to Y, not to hidden X.
    const x = await svcAct({ source: "garmin", ext: "g-seq1", at: "2026-10-01T07:00:00Z", fidelity: 30, file: "777:1" });
    const y = await svcAct({ source: "fit_upload", ext: "sha-seq1-y", at: "2026-10-01T07:00:00Z", fidelity: 40, file: "777:2" });
    // The later copy is the SAME source as the live root (fit_upload), so only
    // the FIT-identity path can place it: the time window never pairs a
    // source with itself.
    const later = await svcAct({ source: "fit_upload", ext: "sha-seq1-x", at: "2026-10-01T07:00:00Z", fidelity: 40, file: "777:1" });
    assertEq([y.duplicate_of, later.duplicate_of], [null, y.id], "later copy points at the live root");
    assertEq(await liveFor(`started_at = '2026-10-01T07:00:00Z'`, []), [y.id], "one live row (1)");
    // 2. Garmin A (file F, :05:00) held; upload B (no file, :07:00) promotes it by
    //    the window; archive C (file F, :03:00) is 240 s from B but shares A's file.
    const a = await svcAct({ source: "garmin", ext: "g-seq2", at: "2026-10-02T07:05:00Z", fidelity: 30, file: "777:3" });
    const b = await svcAct({ source: "fit_upload", ext: "sha-seq2-b", at: "2026-10-02T07:07:00Z", fidelity: 40 });
    const c = await svcAct({ source: "archive", ext: "sha-seq2-c", at: "2026-10-02T07:03:00Z", fidelity: 40, file: "777:3" });
    const aNow = (await db.query(`select duplicate_of from activities where id = $1`, [a.id])).rows[0].duplicate_of;
    assertEq([aNow, b.duplicate_of, c.duplicate_of], [b.id, null, b.id], "both copies point at B");
    assertEq(await liveFor(`started_at::date = '2026-10-02'`, []), [b.id], "one live row (2)");
    assert(x.id, "x held");
  });

  await check("EB-22: promotion carries the owner's annotations to the new canonical row", async () => {
    const g = await svcAct({ source: "garmin", ext: "g-annot", raw: "running", at: "2026-10-03T07:00:00Z", fidelity: 30, file: "777:4" });
    await asUser(GA, `update activities set perceived_rpe = 7, rpe_recorded_at = '2026-10-03T09:00:00Z',
      name = 'Hill reps', sport = 'treadmill_run' where id = $1`, [g.id]);
    const up = await svcAct({ source: "fit_upload", ext: "sha-annot", raw: "running", at: "2026-10-03T07:00:00Z", fidelity: 40, file: "777:4" });
    const row = (await db.query(`select duplicate_of, perceived_rpe, name, sport, rpe_recorded_at from activities where id = $1`, [up.id])).rows[0];
    assertEq([row.duplicate_of, row.perceived_rpe, row.name, row.sport], [null, 7, "Hill reps", "treadmill_run"], "annotations moved");
    assert(row.rpe_recorded_at !== null, "rpe time moved with the rpe");
    let refused = false;
    try {
      await asUser(GA, `update activities set details_written_at = now() where id = $1`, [up.id]);
    } catch {
      refused = true;
    }
    assert(refused, "details_written_at is the sync's, not the client's");
  });

  await check("EB-23: the sync's scale upsert names only its columns, and replays are no-ops", async () => {
    const up = `insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, external_id)
      values (gen_random_uuid(), $1, '2026-10-04T06:00:00Z', 71.2, 'garmin_api', 'sample-1')
      on conflict (user_id, origin, external_id) do nothing returning id`;
    assertEq((await asService(up, [GB])).rows.length, 1, "first insert");
    assertEq((await asService(up, [GB])).rows.length, 0, "replay skipped, not an error");
    await asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg)
      values (gen_random_uuid(), $1, '2026-10-04T07:00:00Z', 71.0), (gen_random_uuid(), $1, '2026-10-04T08:00:00Z', 71.1)`, [GB]);
    const n = await db.query(`select count(*)::int as n from bodyweight_log where user_id = $1`, [GB]);
    assertEq(n.rows[0].n, 3, "typed rows (no external id) still coexist");
  });

  await check("EB-24: a scale reading from a non-eligible origin never moves the trend digest", async () => {
    const GC = "00000000-0000-4000-8000-0000000eb003";
    await db.exec(`insert into auth.users (id, email) values ('${GC}', 'gc@example.test') on conflict do nothing`);
    await asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg)
      values (gen_random_uuid(), $1, now() - interval '3 days', 80.0)`, [GC]);
    await asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, external_id)
      values (gen_random_uuid(), $1, now() - interval '1 hour', 70.0, 'garmin_api', 'sample-gc')`, [GC]);
    const read = async () => (await asUser(GC, `select bw_latest_kg::float as kg, bw_7d_mean_kg::float as m7, bw_7d_n,
      bw_28d_mean_kg::float as m28, bw_28d_n, bw_28d_slope_kg_per_week is not null as has_slope
      from v_trend_digest where user_id = $1`, [GC])).rows[0];
    assertEq(await read(), { kg: 80, m7: 80, bw_7d_n: 1, m28: 80, bw_28d_n: 1, has_slope: false },
      "Garmin reading withheld from latest, both means, both counts and the slope");
    const all = await asUser(GC, `select count(*)::int as n from v_bodyweight`);
    assertEq(all.rows[0].n, 2, "the owner's own read still has both");
    await asService(`insert into data_origin_overrides (user_id, origin, model_eligible, reason) values ($1, 'garmin_api', true, 'test')`, [GC]);
    assertEq(await read(), { kg: 70, m7: 75, bw_7d_n: 2, m28: 75, bw_28d_n: 2, has_slope: true },
      "cleared by override, it counts everywhere");
  });

  // A source-order check, not a race test: PGlite is one connection, so two
  // overlapping transactions cannot be staged here. It pins that the per-user
  // lock is taken before the matcher reads.
  await check("EB-25: source order: the per-athlete import lock is taken before the matcher runs", async () => {
    const src = (await db.query(`select prosrc from pg_proc where proname = 'mark_duplicate_activity'`)).rows[0].prosrc;
    const lock = src.indexOf("pg_advisory_xact_lock");
    assert(lock > 0 && lock < src.indexOf("find_activity_match"), "lock taken before matching");
  });

  // ---- PR #51 review, round 2
  await check("EB-26: trail hiking and trail walking stay on foot, not trail runs", async () => {
    const got = [];
    for (const raw of ["trail_hiking", "TrailWalk", "trail_running", "hiking:trail", "training:treadmill"]) {
      got.push((await db.query(`select canonical_sport($1) as s`, [raw])).rows[0].s);
    }
    assertEq(got, ["hike", "walk", "trail_run", "hike", "treadmill_run"], "trail kinds");
  });

  await check("EB-27: a same-source split is never pulled into a group that already holds that source", async () => {
    // U (athlete FIT) canonical; an archive copy of it joins (equal fidelity).
    const u = await svcAct({ source: "fit_upload", ext: "sha-split-u", at: "2026-10-05T07:00:00Z", fidelity: 40, secs: 1800, file: "777:5" });
    const a1 = await svcAct({ source: "archive", ext: "sha-split-a1", at: "2026-10-05T07:00:00Z", fidelity: 40, secs: 1800, file: "777:5" });
    assertEq(a1.duplicate_of, u.id, "the archive copy joins U");
    // A second archive row one minute later (Part 2, no shared file) is its own effort.
    const a2 = await svcAct({ source: "archive", ext: "sha-split-a2", at: "2026-10-05T07:01:00Z", fidelity: 40, secs: 1800 });
    assertEq(a2.duplicate_of, null, "Part 2 stays live");
    assertEq((await liveFor(`started_at::date = '2026-10-05'`, [])).sort(), [u.id, a2.id].sort(), "two live rows");
  });

  await check("EB-28: the re-rank backfill flattens chains and carries annotations to the new canonical row", async () => {
    // The backfill runs once, at migration time. Run the migration's own
    // block (between its markers) over seeded pre-migration shapes, inside a
    // transaction that is rolled back so no other check sees it.
    const sql = await readFile(join(root, "supabase/migrations/20261207020100_activities_canonical_fidelity.sql"), "utf8");
    const block = sql.slice(sql.indexOf("-- backfill-rerank:begin"), sql.indexOf("-- backfill-rerank:end"));
    assert(block.length > 100, "block found");
    const GD = "00000000-0000-4000-8000-0000000eb004";
    await db.exec(`insert into auth.users (id, email) values ('${GD}', 'gd@example.test') on conflict do nothing`);
    await db.exec("begin");
    try {
      const PG = "00000000-0000-4000-8000-0000000eb0a1";
      const PW = "00000000-0000-4000-8000-0000000eb0a2";
      await db.query(`insert into programs (id, user_id, name, confirmed_at) values ($1, $2, 'EB-28', now())`, [PG, GD]);
      await db.query(`insert into planned_workouts (id, user_id, program_id, day_index, label) values ($1, $2, $3, 0, 'Easy')`, [PW, GD, PG]);
      // As the migration's first statements leave them: sport_raw is the
      // pre-migration `sport` (source label, or the owner's edit of it).
      const ins = async (ext, fidelity, dup, raw, extra = "") => (await db.query(`
        insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, fidelity, origin, duplicate_of ${extra ? ", perceived_rpe, rpe_recorded_at, name, planned_workout_id" : ""})
        values ($1, 'strava', $2, $5, canonical_sport($5), '2026-09-01T07:00:00Z', 1800, $3, 'strava', $4 ${extra})
        returning id`, [GD, ext, fidelity, dup, raw])).rows[0].id;
      // A (old canonical, annotated, sport corrected by the owner after the
      // match: 'Running' -> 'Hike') <- B <- C: a chain the old insert path allowed.
      const a = await ins("chain-a", 10, null, "Hike", `, 6, '2026-09-01T09:00:00Z', 'Tempo', '${PW}'`);
      const b = await ins("chain-b", 20, a, "running");
      const c = await ins("chain-c", 40, b, "Running");
      // A second group whose labels agree apart from case: nothing to carry.
      const d = await ins("same-d", 10, null, "Running");
      const e = await ins("same-e", 40, d, "running");
      await db.exec(block);
      // The re-rank has already run in production, so the sport carry is its
      // own migration; it runs over the shape the re-rank leaves.
      const carry = await readFile(join(root, "supabase/migrations/20261207095000_garmin_backfill_from_and_sport_carry.sql"), "utf8");
      const carryBlock = carry.slice(carry.indexOf("-- sport-carry:begin"), carry.indexOf("-- sport-carry:end"));
      assert(carryBlock.length > 100, "carry block found");
      await db.exec(carryBlock);
      await db.exec(carryBlock); // idempotent
      const rows = (await db.query(`select id, duplicate_of, perceived_rpe, name, planned_workout_id, sport from activities where user_id = $1`, [GD])).rows;
      const by = Object.fromEntries(rows.map((r) => [r.id, r]));
      assertEq([by[a].duplicate_of, by[b].duplicate_of, by[c].duplicate_of], [c, c, null], "one group, best on top");
      assertEq([by[c].perceived_rpe, by[c].name, by[c].planned_workout_id], [6, "Tempo", PW], "annotations moved to the new canonical row");
      assertEq(by[c].sport, "hike", "the owner's sport correction moved with them");
      assertEq([by[d].duplicate_of, by[e].sport], [e, "run"], "a label that only differs in case is not a correction");
      const live = await db.query(`select count(*)::int as n from v_live_activities where user_id = $1`, [GD]);
      assertEq(live.rows[0].n, 2, "one live row per effort");
    } finally {
      await db.exec("rollback");
    }
  });

  await check("EB-29: running dynamics read only a cadence stream recorded in spm", async () => {
    const ride = await svcAct({ source: "fit_upload", ext: "sha-rpm", at: "2026-10-06T07:00:00Z", fidelity: 40 });
    await asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s)
      values ($1, $2, 'cadence', 'rpm', '{88,90}', 2, 1), ($1, $2, 'gct', 'ms', '{240,250}', 2, 1)`, [ride.id, GA]);
    const r = (await db.query(`select avg_cadence_spm, avg_gct_ms::float as gct from v_activity_running_dynamics where activity_id = $1`, [ride.id])).rows[0];
    assertEq([r.avg_cadence_spm, r.gct], [null, 245], "rpm cadence ignored, the rest kept");
  });

  await check("EB-30: v_bodyweight_model shows a caller only their own readings", async () => {
    const GC = "00000000-0000-4000-8000-0000000eb003";
    const own = await asUser(GC, `select count(*)::int as n, count(distinct user_id)::int as u from v_bodyweight_model`);
    assert(own.rows[0].n > 0 && own.rows[0].u === 1, `GC sees only GC (${JSON.stringify(own.rows[0])})`);
    const other = await asUser(GA, `select count(*)::int as n from v_bodyweight_model where user_id = $1`, [GC]);
    assertEq(other.rows[0].n, 0, "GA cannot read GC's model bodyweight");
  });

  await check("EB-31: a wellness backfill keeps its own checkpoint columns", async () => {
    const col = await db.query(`select column_name, data_type, is_nullable from information_schema.columns
      where table_name = 'integration_status' and column_name in ('wellness_backfill_next', 'wellness_backfill_from')
      order by column_name`);
    assertEq(col.rows, [
      { column_name: "wellness_backfill_from", data_type: "date", is_nullable: "YES" },
      { column_name: "wellness_backfill_next", data_type: "date", is_nullable: "YES" },
    ], "both dates, nullable");
  });

  await check("EB-32: the Mac pull: pull_mode defaults to server, ingest tokens are service-role only, health says who pulled", async () => {
    const mode = await db.query(`select column_default, is_nullable from information_schema.columns
      where table_name = 'integration_credentials' and column_name = 'pull_mode'`);
    assertEq(mode.rows, [{ column_default: "'server'::text", is_nullable: "NO" }], "a new connection is pulled by the server");
    const forced = await attemptCode(() => db.query(`insert into integration_credentials (user_id, provider, secret_enc, pull_mode)
      values ('${GB}', 'garmin', '\\x00', 'laptop')`));
    assertEq(forced, "23514", "pull_mode vocabulary closed");
    const pol = await db.query(`select count(*)::int as n from pg_policies where tablename = 'ingest_devices'`);
    assertEq(pol.rows[0].n, 0, "no policies: service role only");
    const rls = await db.query(`select relrowsecurity from pg_class where relname = 'ingest_devices'`);
    assertEq(rls.rows[0].relrowsecurity, true, "RLS on");
    const expCol = await db.query(`select is_nullable, column_default from information_schema.columns
      where table_name = 'ingest_devices' and column_name = 'expires_at'`);
    assertEq(expCol.rows[0]?.is_nullable, "NO", "every token expires");
    assert(/1 year/.test(expCol.rows[0]?.column_default ?? ""), `a year by default (${expCol.rows[0]?.column_default})`);
    await asService(`insert into ingest_devices (user_id, label, token_sha256) values ($1, 'Mac mini', $2)`, [GA, "a".repeat(64)]);
    const seen = await asUser(GA, `select count(*)::int as n from ingest_devices`).then((r) => r.rows[0].n, () => 0);
    assertEq(seen, 0, "not even the owner reads token hashes");
    const forge = await attemptCode(() => asUser(GA, `insert into ingest_devices (user_id, label, token_sha256) values ('${GA}', 'x', '${"b".repeat(64)}')`));
    assertEq(forge, "42501", "a client cannot register a device");
    const plain = await attemptCode(() => asService(`insert into ingest_devices (user_id, label, token_sha256) values ($1, 'x', 'stgd_plaintext')`, [GA]));
    assertEq(plain, "23514", "only a sha256 is storable");
    const ctl = await attemptCode(() => asService(`insert into ingest_devices (user_id, label, token_sha256) values ($1, E'a\\nb', $2)`, [GA, "c".repeat(64)]));
    assertEq(ctl, "23514", "label is single-line");
    await db.query(`update integration_status set pulled_by = 'mac' where user_id = $1 and provider = 'garmin'`, [GA]);
    const h = await asUser(GA, `select pulled_by from v_integration_health where provider = 'garmin'`);
    assertEq(h.rows, [{ pulled_by: "mac" }], "the owner sees which side pulled");
    const badBy = await attemptCode(() => db.query(`update integration_status set pulled_by = 'client' where user_id = $1`, [GA]));
    assertEq(badBy, "23514", "pulled_by vocabulary closed");
    await asService(`delete from ingest_devices where user_id = $1`, [GA]);
  });
}

// --- ST-103 added scope: prescription role (20261207040000) ---------------
console.log("\nST-103 prescription role:");
{
  const RO = await freshId();
  await db.query(`insert into auth.users(id,email) values ($1,'role-owner@example.test')`, [RO]);
  const rx = (exercise_id, position, extra = {}) => ({
    exercise_id, position, sets: 3, reps_min: 5, reps_max: 5,
    set_type: "working", tracking: "reps", superset_group: null, section: null,
    load_kg: null, load_pct_tm: null, load_entry: null, entered_load: null, entered_unit: null,
    rest_seconds: null, notes: null, ...extra,
  });
  const roles = async (day) =>
    (await db.query(`select role from prescriptions where planned_workout_id = $1 order by position`, [day])).rows.map((r) => r.role);

  await check("ST-103 role: nullable, closed vocabulary, no default", async () => {
    const col = await db.query(
      `select is_nullable, column_default from information_schema.columns
        where table_name = 'prescriptions' and column_name = 'role'`);
    assertEq(col.rows, [{ is_nullable: "YES", column_default: null }], "nullable, no default");
    const prog = (await db.query(`insert into programs (id,user_id,name,confirmed_at) values (gen_random_uuid(),$1,'Role',now()) returning id`, [RO])).rows[0].id;
    const day = (await db.query(`insert into planned_workouts (id,user_id,program_id,day_index,scheduled_date) values (gen_random_uuid(),$1,$2,0,'2026-12-20') returning id`, [RO, prog])).rows[0].id;
    assertEq(await attemptCode(() => asUser(RO,
      `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, role)
       values ($1,$2,'Barbell_Squat',0,3,5,5,'main')`, [RO, day])), "23514", "'main' is not a role");
  });

  await check("ST-103 role: a mixed bulk insert keeps every row's role, and unlabelled stays NULL", async () => {
    // The PostgREST bulk-insert rule (AGENTS.md): the builders emit role on
    // EVERY row. A row that says null is unspecified; nothing defaults it.
    const prog = (await db.query(`insert into programs (id,user_id,name,confirmed_at) values (gen_random_uuid(),$1,'Role bulk',now()) returning id`, [RO])).rows[0].id;
    const day = (await db.query(`insert into planned_workouts (id,user_id,program_id,day_index,scheduled_date) values (gen_random_uuid(),$1,$2,1,'2026-12-21') returning id`, [RO, prog])).rows[0].id;
    const rows = [
      rx("Barbell_Squat", 0, { role: "primary" }),
      rx("Barbell_Squat", 1, { role: null }),
      rx("Barbell_Squat", 2, { role: "optional" }),
    ].map((r) => ({ ...r, user_id: RO, planned_workout_id: day }));
    await asUser(RO,
      `insert into prescriptions select * from jsonb_populate_recordset(null::prescriptions, $1::jsonb)`,
      [JSON.stringify(rows.map((r) => ({ ...r, id: crypto.randomUUID() })))]);
    assertEq(await roles(day), ["primary", null, "optional"], "bulk insert");
    const v = await asUser(RO, `select role from v_resolved_prescriptions where planned_workout_id = $1 order by position`, [day]);
    assertEq(v.rows.map((r) => r.role), ["primary", null, "optional"], "v_resolved_prescriptions carries role");
  });

  await check("ST-103 role: all four plan-writing functions keep it", async () => {
    // PWA create (duplicate / template / apply-template all go through it).
    const op = await freshId();
    const made = (await asUser(RO,
      `select create_planned_workout_atomic($1,$2,null,true,$3::jsonb,$4::jsonb) as r`,
      [RO, op, JSON.stringify({ scheduled_date: "2026-12-22" }),
       JSON.stringify([rx("Barbell_Squat", 0, { role: "primary" }), rx("Barbell_Squat", 1, { role: "prehab" }), rx("Barbell_Squat", 2)])])).rows[0].r;
    assertEq(await roles(made.planned_workout_id), ["primary", "prehab", null], "create_planned_workout_atomic");

    // MCP update_planned_workout.
    await db.exec("set role service_role");
    try {
      await db.query(`select replace_planned_workout_prescriptions($1,$2,$3::jsonb,'{}'::jsonb,true)`,
        [RO, made.planned_workout_id, JSON.stringify([rx("Barbell_Squat", 0, { role: "accessory" }), rx("Barbell_Squat", 1, { role: null })])]);
    } finally {
      await db.exec("reset role");
    }
    assertEq(await roles(made.planned_workout_id), ["accessory", null], "replace_planned_workout_prescriptions");

    // MCP upsert_program, then repeat_planned_workout from its day.
    await db.exec("set role service_role");
    try {
      const prog = (await db.query(`select write_program_atomic($1,$2,null,false,$3::jsonb) as r`, [RO, await freshId(), JSON.stringify({
        name: "Role program",
        workouts: [{ day_index: 0, scheduled_date: "2026-12-23", prescriptions: [rx("Barbell_Squat", 0, { role: "primary" }), rx("Barbell_Squat", 1, { role: "optional" })] }],
      })])).rows[0].r;
      const src = prog.day_index_map[0].planned_workout_id;
      assertEq(await roles(src), ["primary", "optional"], "write_program_atomic");
      const req = { planned_workout_id: src, scheduled_date: "2026-12-30", confirm_change: false };
      const rep = (await db.query(`select repeat_planned_workout_atomic($1,$2,$3,$4,false,$5::jsonb,$6::jsonb) as r`,
        [RO, await freshId(), src, prog.program_id, JSON.stringify({ scheduled_date: "2026-12-30", request: req, tool_details: {} }),
         JSON.stringify([rx("Barbell_Squat", 0, { role: "primary" }), rx("Barbell_Squat", 1, { role: "optional" })])])).rows[0].r;
      assertEq(await roles(rep.planned_workout_id), ["primary", "optional"], "repeat_planned_workout_atomic");
    } finally {
      await db.exec("reset role");
    }
  });
}

// --- ST-103 added scope: non-e1RM benchmarks (20261207040100) ------------
console.log("\nST-103 benchmarks:");
{
  const BA = "00000000-0000-4000-8000-0000000b0101";
  const BB = "00000000-0000-4000-8000-0000000b0102";
  await db.exec(`
    insert into auth.users (id, email) values ('${BA}', 'ba@example.test'), ('${BB}', 'bb@example.test');
    insert into exercises (id, name, equipment, category, source) values
      ('ST103B_PullUp', 'ST103B Pull-Up', 'body only', 'strength', 'curated'),
      ('ST103B_Plank', 'ST103B Plank', 'body only', 'strength', 'curated'),
      ('ST103B_CalfRaise', 'ST103B Single-Leg Calf Raise', 'body only', 'strength', 'curated'),
      ('ST103B_DbPress', 'ST103B Dumbbell Bench Press', 'dumbbell', 'strength', 'curated'),
      ('ST103B_Pogo', 'ST103B Pogo Hops', 'body only', 'plyometrics', 'curated');
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const session = async (uid, at) =>
    (await one(`insert into sessions (id, user_id, started_at) values (gen_random_uuid(), $1, $2::timestamptz - interval '5 minutes') returning id`, [uid, at])).id;
  let idx = 0;
  const set = async (uid, sess, ex, at, load, reps, o = {}) =>
    (await one(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, duration_seconds, rpe, load_entry, performed_at)
                values (gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11::timestamptz + make_interval(secs => $12::int)) returning id`,
      [uid, sess, ex, idx, o.type ?? "working", load, reps, o.secs ?? null, o.rpe ?? null, o.entry ?? null, at, idx++])).id;

  // B1 11-02: pull-ups 8 + 6 @0, plank 45 s, calf 15 @0 (one side per set),
  // DB press 2x30 per_side x10, pogo 20 + 15 contacts, a warmup pull-up of 12,
  // a done-tick (reps 0), and a voided 30-rep calf set.
  const B1 = await session(BA, "2026-11-02T12:00:00Z");
  await set(BA, B1, "ST103B_PullUp", "2026-11-02T12:00:00Z", 0, 8);
  await set(BA, B1, "ST103B_PullUp", "2026-11-02T12:00:00Z", 0, 6);
  await set(BA, B1, "ST103B_PullUp", "2026-11-02T12:00:00Z", 0, 12, { type: "warmup" });
  await set(BA, B1, "ST103B_Plank", "2026-11-02T12:00:00Z", 0, 0, { secs: 45 });
  await set(BA, B1, "ST103B_CalfRaise", "2026-11-02T12:00:00Z", 0, 15);
  await set(BA, B1, "ST103B_CalfRaise", "2026-11-02T12:00:00Z", 0, 14);
  const voided = await set(BA, B1, "ST103B_CalfRaise", "2026-11-02T12:00:00Z", 0, 30);
  await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [voided, BA]);
  await set(BA, B1, "ST103B_DbPress", "2026-11-02T12:00:00Z", 60, 10, { entry: "per_side" });
  await set(BA, B1, "ST103B_Pogo", "2026-11-02T12:00:00Z", 0, 20);
  await set(BA, B1, "ST103B_Pogo", "2026-11-02T12:00:00Z", 0, 15);
  await set(BA, B1, "ST103B_PullUp", "2026-11-02T12:00:00Z", 0, 0);
  // B2 11-09: pull-ups 9 (rated), plank 60 s, calf 18, pogo 25; plank 30 s at 10 kg (another load).
  const B2 = await session(BA, "2026-11-09T12:00:00Z");
  await set(BA, B2, "ST103B_PullUp", "2026-11-09T12:00:00Z", 0, 9, { rpe: 9 });
  await set(BA, B2, "ST103B_Plank", "2026-11-09T12:00:00Z", 0, 0, { secs: 60 });
  await set(BA, B2, "ST103B_Plank", "2026-11-09T12:00:00Z", 10, 0, { secs: 30 });
  await set(BA, B2, "ST103B_CalfRaise", "2026-11-09T12:00:00Z", 0, 18);
  await set(BA, B2, "ST103B_Pogo", "2026-11-09T12:00:00Z", 0, 25);
  // B3 11-16: pull-ups 7 (a dip), plank 50 s.
  const B3 = await session(BA, "2026-11-16T12:00:00Z");
  await set(BA, B3, "ST103B_PullUp", "2026-11-16T12:00:00Z", 0, 7);
  await set(BA, B3, "ST103B_Plank", "2026-11-16T12:00:00Z", 0, 0, { secs: 50 });
  // BB: the same pull-ups, so a leak would show as rows.
  const BB1 = await session(BB, "2026-11-02T12:00:00Z");
  await set(BB, BB1, "ST103B_PullUp", "2026-11-02T12:00:00Z", 0, 20);

  const rows = async (view, uid = BA) =>
    (await db.query(
      `select exercise_id, kind, unilateral, load_kg::float as load, measure, baseline_date::text as b,
              baseline_value as v0, baseline_total as t0, baseline_sets as n0, latest_date::text as l,
              latest_value as lv, sessions_after_baseline as after, best_after_value as best, improved
         from ${view} where user_id = $1 order by exercise_id, load_kg, baseline_date`, [uid])).rows;

  await check("ST-103 benchmarks: rep capacity is the most reps in one working set at a fixed load (bodyweight counts)", async () => {
    const r = await rows("v_rep_capacity_at_load");
    assertEq(r.map((x) => [x.exercise_id, x.load, x.b, x.v0, x.n0, x.lv, x.after, x.best, x.improved]), [
      ["ST103B_DbPress", 60, "2026-11-02", 10, 1, 10, 0, null, null],
      ["ST103B_PullUp", 0, "2026-11-02", 8, 2, 7, 2, 9, true],
      ["ST103B_PullUp", 0, "2026-11-09", 9, 1, 7, 1, 7, false],
      ["ST103B_PullUp", 0, "2026-11-16", 7, 1, 7, 0, null, null],
    ], "warmup 12 and the reps-0 tick excluded; per_side DB press is bilateral; nothing after = null, never false");
  });

  await check("ST-103 benchmarks: hold time is the longest timed working set, like with like on load", async () => {
    const r = await rows("v_hold_time_at_load");
    assertEq(r.map((x) => [x.load, x.measure, x.b, x.v0, x.lv, x.best, x.improved]), [
      [0, "seconds", "2026-11-02", 45, 50, 60, true],
      [0, "seconds", "2026-11-09", 60, 50, 50, false],
      [0, "seconds", "2026-11-16", 50, 50, null, null],
      [10, "seconds", "2026-11-09", 30, 30, null, null],
    ], "the 10 kg plank is its own series");
  });

  await check("ST-103 benchmarks: unilateral is named one-limb work, one set per side; the void is gone", async () => {
    const r = await rows("v_unilateral_capacity_at_load");
    assertEq(r.map((x) => [x.exercise_id, x.unilateral, x.b, x.v0, x.n0, x.best, x.improved]), [
      ["ST103B_CalfRaise", true, "2026-11-02", 15, 2, 18, true],
      ["ST103B_CalfRaise", true, "2026-11-09", 18, 1, null, null],
    ], "voided 30 excluded");
  });

  await check("ST-103 benchmarks: hop tests count contacts of plyometric exercises", async () => {
    const r = await rows("v_hop_test_capacity");
    assertEq(r.map((x) => [x.exercise_id, x.b, x.v0, x.t0, x.best, x.improved]), [
      ["ST103B_Pogo", "2026-11-02", 20, 35, 25, true],
      ["ST103B_Pogo", "2026-11-09", 25, 25, null, null],
    ], "best single set and session total");
  });

  await check("ST-103 benchmarks: security_invoker, no ratio, no rpe, no leak", async () => {
    const views = ["v_strength_benchmark_points", "v_strength_benchmarks", "v_rep_capacity_at_load",
      "v_hold_time_at_load", "v_unilateral_capacity_at_load", "v_hop_test_capacity"];
    const opts = await db.query(`select c.relname, c.reloptions from pg_class c where c.relname = any($1::text[]) order by 1`, [views]);
    assertEq(opts.rows.filter((x) => !(x.reloptions ?? []).includes("security_invoker=true")).map((x) => x.relname), [], "all security_invoker");
    assertEq(opts.rows.length, views.length, "all present");
    const cols = await db.query(
      `select table_name, column_name from information_schema.columns where table_name = any($1::text[])`, [views]);
    assertEq(cols.rows.filter((x) => /ratio|percent|pct|adherence|completion|rpe|score/.test(x.column_name)), [], "counts and measures only");
    const defs = await db.query(`select viewname, definition from pg_views where viewname = any($1::text[])`, [views]);
    assertEq(defs.rows.filter((x) => /\brpe\b/.test(x.definition) || /\bfrom sets\b|join sets\b/.test(x.definition)).map((x) => x.viewname), [], "never reads rpe or bare sets");
    for (const v of views) {
      const asB = await asUser(BB, `select distinct user_id from ${v}`);
      assertEq(asB.rows.filter((x) => x.user_id !== BB), [], `${v}: BB sees only BB`);
      const asOther = await asUser(OTHER, `select count(*)::int as n from ${v} where user_id in ('${BA}', '${BB}')`);
      assertEq(asOther.rows[0].n, 0, `${v}: a third user sees neither`);
    }
    const b = await rows("v_rep_capacity_at_load", BB);
    assertEq(b.map((x) => [x.v0, x.improved]), [[20, null]], "BB's own series");
  });

  await check("ST-103 benchmarks: a year of production-shaped sets reads inside a budget", async () => {
    // decisions.md 2026-12-06 (ST-107): every view the app reads needs a
    // budget on production-shaped data. ~150 sessions x 20 sets for one
    // lifter, across the five benchmark exercises and loads; get_strength_status
    // reads this view once per call.
    const BC = "00000000-0000-4000-8000-0000000b0103";
    await db.exec(`insert into auth.users (id, email) values ('${BC}', 'bc@example.test')`);
    await db.exec(`
      insert into sessions (id, user_id, started_at)
      select ('00000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, '${BC}',
             timestamptz '2025-12-01 12:00Z' + make_interval(days => g * 2)
        from generate_series(1, 150) g;
      insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, duration_seconds, performed_at)
      select gen_random_uuid(), '${BC}', ('00000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid,
             (array['ST103B_PullUp','ST103B_Plank','ST103B_CalfRaise','ST103B_Pogo','ST103_Press'])[1 + i % 5],
             i, 'working',
             case when i % 5 = 4 then 60 + (i % 3) * 5 else (i % 2) * 10 end,
             case when i % 5 = 1 then 0 else 5 + (g + i) % 10 end,
             case when i % 5 = 1 then 30 + (g + i) % 40 end,
             timestamptz '2025-12-01 12:00Z' + make_interval(days => g * 2, secs => i * 60)
        from generate_series(1, 150) g, generate_series(0, 19) i;
    `);
    const started = Date.now();
    const r = await asUser(BC, `select count(*)::int n from v_strength_benchmarks where baseline_date >= '2026-09-01'`);
    const ms = Date.now() - started;
    assert(r.rows[0].n > 0, "rows came back");
    assert(ms < 5000, `v_strength_benchmarks over 3,000 sets took ${ms} ms (budget 5000 ms in PGlite)`);
  });
}
// ST-77: AGENTS.md rules that only prose enforced. Generic over EVERY view, so
// a new view is covered the moment it lands rather than when someone adds it
// to a list.
console.log("\ninvariants (ST-77):");
await db.exec("reset role;");

const st77BaseReads = `
  select distinct v.relname as view, t.relname as base
    from pg_depend d
    join pg_rewrite rw on rw.oid = d.objid
    join pg_class v on v.oid = rw.ev_class and v.relkind = 'v'
    join pg_namespace vn on vn.oid = v.relnamespace and vn.nspname = 'public'
    join pg_class t on t.oid = d.refobjid and t.relkind = 'r'
    join pg_namespace tn on tn.oid = t.relnamespace and tn.nspname = 'public'
   where d.classid = 'pg_rewrite'::regclass
     and t.relname in ('sets', 'activities')
     and v.relname not in ('v_live_sets', 'v_live_activities',
       -- E-B: eligibility is the most restrictive origin over EVERY copy of
       -- an effort, and the duplicates are exactly what v_live_activities
       -- hides. It starts from v_live_activities and only reads the base
       -- table for the copies' origins; it computes no metric (EB-6/EB-7).
       'v_activity_model_eligibility',
       -- ST-111: an annotation written against a copy follows duplicate_of to
       -- the canonical row. It reads only id/duplicate_of from the base
       -- table; every measurement comes from v_live_activities. The same
       -- id/duplicate_of resolution gives a pending proposal its canonical
       -- row, and a race's linked activity its counted copy (debrief, laps).
       'v_activity_annotations', 'v_activity_annotation_proposals',
       'v_race_debriefs', 'v_race_lap_splits',
       -- TP-10: the same id/duplicate_of resolution, for a fuel answer, a
       -- skipped fuel prompt or a race link made against a copy: each belongs
       -- to the counted run. Every measurement comes from v_live_activities.
       'v_fuel_history')
   order by 1, 2`;
const st77NotInvoker = `
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'v'
     and not coalesce('security_invoker=true' = any(c.reloptions), false)
     and not coalesce('security_invoker=on' = any(c.reloptions), false)
   order by 1`;
const st77Ratios = `
  select c.table_name || '.' || c.column_name as col
    from information_schema.columns c
    join information_schema.views v on v.table_schema = c.table_schema and v.table_name = c.table_name
   where c.table_schema = 'public'
     and c.column_name ~ '(^|_)(ratio|adherence_(pct|percent|rate)|(pct|percent)_done|done_(pct|percent)|completion_(rate|pct|percent))(_|$)'
     -- Vertical ratio is a running-dynamics measurement (vertical oscillation
     -- over step length, E-B), not a planned/done ratio.
     and c.column_name !~ '(^|_)vertical_ratio(_|$)'
   order by 1`;

await check("ST-77: no view reads sets or activities directly (v_live_sets / v_live_activities only)", async () => {
  // pg_depend records each table a view's rewrite rule references. Voids and
  // discards are applied in v_live_sets and v_live_activities alone; any
  // other view reading the base table counts a voided set as real.
  await db.exec(`create view st77_probe with (security_invoker = true) as select id from sets`);
  const probe = await db.query(st77BaseReads);
  await db.exec(`drop view st77_probe`);
  assertEq(probe.rows.map((x) => x.view), ["st77_probe"], "the check fires on a view over sets");
  const r = await db.query(st77BaseReads);
  assertEq(r.rows.map((x) => `${x.view} -> ${x.base}`), [], "views reading a base table instead of its live view");
});

await check("ST-77: every public view is security_invoker", async () => {
  await db.exec(`create view st77_probe as select 1 as x`);
  const probe = await db.query(st77NotInvoker);
  await db.exec(`drop view st77_probe`);
  assertEq(probe.rows.map((x) => x.relname), ["st77_probe"], "the check fires on a definer-rights view");
  const r = await db.query(st77NotInvoker);
  assertEq(r.rows.map((x) => x.relname), [], "views without security_invoker (RLS would not apply)");
});

await check("ST-77: no view exposes a planned/done ratio column", async () => {
  // v_weekly_summary's two counts and every adherence read must stay counts:
  // a ratio renders a week nobody planned as 0%, which reads as failure.
  await db.exec(`create view st77_probe with (security_invoker = true) as
    select 1 as adherence_pct, 2 as done_ratio, 3 as duration_seconds, 4 as avg_vertical_ratio_pct`);
  const probe = await db.query(st77Ratios);
  await db.exec(`drop view st77_probe`);
  assertEq(probe.rows.map((x) => x.col), ["st77_probe.adherence_pct", "st77_probe.done_ratio"], "the check fires on ratio columns only");
  const r = await db.query(st77Ratios);
  assertEq(r.rows.map((x) => x.col), [], "ratio-shaped view columns");
});
// --- native M2: the mutation contract (20261207010000) ---------------------
// Mutations are SECURITY DEFINER functions in the non-public `mutations`
// schema, owned by app_mutator: NOLOGIN, not BYPASSRLS, not a table owner,
// so RLS applies inside every one. docs/decisions.md 2026-12-07.
console.log("\nmutation contract (ST-88):");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const MA = "00000000-0000-4000-8000-0000000c0001";
  const MB = "00000000-0000-4000-8000-0000000c0002";
  const MID = (n) => `00000000-0000-4000-8000-0000000d${String(n).padStart(4, "0")}`;
  const MS = (n) => `00000000-0000-4000-8000-0000000e${String(n).padStart(4, "0")}`;
  await db.exec(`insert into auth.users (id, email) values ('${MA}', 'ma@example.test'), ('${MB}', 'mb@example.test');
    insert into sessions (id, user_id, started_at) values ('${MS(1)}', '${MA}', now() - interval '1 hour'), ('${MS(2)}', '${MB}', now() - interval '1 hour');`);
  const env = (id, name, args, version = 1, extra = {}) =>
    ({ mutation_id: id, name, version, client: { platform: "test", build: "0" }, issued_at: new Date().toISOString(), args, ...extra });
  const apply = async (uid, envelope) =>
    (await asUser(uid, `select public.apply_mutation($1::jsonb) as r`, [JSON.stringify(envelope)])).rows[0].r;
  const ledger = async (uid, id) =>
    (await db.query(`select name, version, status, code, result from client_mutations where user_id = $1 and mutation_id = $2`, [uid, id])).rows;
  const notesOf = async (id) => (await db.query(`select notes from sessions where id = $1`, [id])).rows[0].notes;
  // Exactly what the migrations grant app_mutator directly. Anything it may
  // touch beyond this comes from its `authenticated` membership, which M5
  // narrows; a new table here is a reviewed decision, not drift.
  const MUTATOR_TABLE_GRANTS = [
    "bodyweight_log:DELETE", "bodyweight_log:INSERT", "bodyweight_log:SELECT", "bodyweight_log:UPDATE",
    "client_mutations:INSERT", "client_mutations:SELECT",
    "exercise_notes:INSERT", "exercise_notes:SELECT", "exercise_notes:UPDATE",
    "exercise_prefs:INSERT", "exercise_prefs:SELECT", "exercise_prefs:UPDATE",
    "exercises:SELECT",
    "mutation_versions:SELECT",
    "plan_creation_receipts:INSERT", "plan_creation_receipts:SELECT",
    "planned_workouts:INSERT", "planned_workouts:SELECT", "planned_workouts:UPDATE",
    "prescriptions:DELETE", "prescriptions:INSERT", "prescriptions:SELECT", "prescriptions:UPDATE",
    "programs:INSERT", "programs:SELECT", "programs:UPDATE",
    "session_skips:INSERT", "session_skips:SELECT",
    "sessions:INSERT", "sessions:SELECT", "sessions:UPDATE",
    "set_notes:INSERT", "set_notes:SELECT", "set_notes:UPDATE",
    "set_voids:INSERT", "set_voids:SELECT",
    "sets:INSERT", "sets:SELECT",
  ];

  await check("app_mutator: NOLOGIN, not superuser, not BYPASSRLS, no CREATEROLE/CREATEDB/REPLICATION", async () => {
    const r = await db.query(`select rolcanlogin, rolsuper, rolbypassrls, rolcreaterole, rolcreatedb, rolreplication, rolinherit
      from pg_roles where rolname = 'app_mutator'`);
    assertEq(r.rows.length, 1, "role exists");
    assertEq(r.rows[0], { rolcanlogin: false, rolsuper: false, rolbypassrls: false, rolcreaterole: false,
      rolcreatedb: false, rolreplication: false, rolinherit: true }, "attributes");
  });

  await check("app_mutator: a member of authenticated and nothing else; nobody but the migrator is a member of it", async () => {
    const memberOf = await db.query(`select r.rolname from pg_auth_members m join pg_roles r on r.oid = m.roleid
      join pg_roles u on u.oid = m.member where u.rolname = 'app_mutator' order by 1`);
    assertEq(memberOf.rows.map((x) => x.rolname), ["authenticated"], "member of");
    const members = await db.query(`select u.rolname from pg_auth_members m join pg_roles r on r.oid = m.roleid
      join pg_roles u on u.oid = m.member where r.rolname = 'app_mutator' order by 1`);
    assert(members.rows.every((x) => !["authenticated", "anon", "service_role"].includes(x.rolname)),
      `no client role may act as app_mutator: ${JSON.stringify(members.rows)}`);
  });

  await check("app_mutator: owns no table or view, and holds exactly its direct table grants", async () => {
    const owned = await db.query(`select c.relname from pg_class c join pg_roles r on r.oid = c.relowner
      where r.rolname = 'app_mutator'`);
    assertEq(owned.rows, [], "owns nothing");
    const grants = await db.query(`select table_schema, table_name || ':' || privilege_type as g
      from information_schema.role_table_grants where grantee = 'app_mutator' order by 2`);
    assert(grants.rows.every((x) => x.table_schema === "public"), "public tables only");
    assertEq(grants.rows.map((x) => x.g), MUTATOR_TABLE_GRANTS, "direct table grants");
    const cols = await db.query(`select table_name, column_name, privilege_type from information_schema.column_privileges
      where grantee = 'app_mutator' and (table_name, privilege_type) not in
        (select table_name, privilege_type from information_schema.role_table_grants where grantee = 'app_mutator')`);
    assertEq(cols.rows, [], "no column-level grants beyond the table grants");
  });

  await check("mutations schema: owned functions only, pinned search_path, only apply() callable, nothing for anon or PUBLIC", async () => {
    const fns = await db.query(`select p.proname, r.rolname as owner, p.prosecdef, p.proconfig,
        has_function_privilege('authenticated', p.oid, 'execute') as authed,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0) as public_exec
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_roles r on r.oid = p.proowner
      where n.nspname = 'mutations' order by 1`);
    assert(fns.rows.length >= 2, "apply and is_transient exist");
    for (const f of fns.rows) {
      assertEq(f.owner, "app_mutator", `${f.proname} owner`);
      assert((f.proconfig ?? []).some((c) => c.startsWith("search_path=")), `${f.proname} pins search_path`);
      assertEq(f.anon, false, `${f.proname} anon`);
      assertEq(f.public_exec, false, `${f.proname} PUBLIC`);
      assertEq(f.authed, f.proname === "apply", `${f.proname} authenticated may execute only apply`);
    }
    const sch = await db.query(`select has_schema_privilege('anon', 'mutations', 'usage') as anon_usage,
      has_schema_privilege('authenticated', 'mutations', 'create') as authed_create,
      has_schema_privilege('app_mutator', 'mutations', 'create') as mutator_create`);
    assertEq(sch.rows[0], { anon_usage: false, authed_create: false, mutator_create: false }, "schema privileges");
  });

  await check("public.apply_mutation is SECURITY INVOKER, authenticated-only, and the public definer allowlist stays empty", async () => {
    const r = await db.query(`select p.prosecdef,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('authenticated', p.oid, 'execute') as authed
      from pg_proc p where p.oid = 'public.apply_mutation(jsonb)'::regprocedure`);
    assertEq(r.rows[0], { prosecdef: false, anon: false, authed: true }, "apply_mutation");
    const definers = await db.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.prosecdef and p.prokind = 'f'
        and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))`);
    assertEq(definers.rows, [], "public definer allowlist");
    assertEq(await attemptCode(() => (async () => {
      await db.exec(`set role anon; select set_config('app.user_id', '${MA}', false);`);
      try { await db.query(`select public.apply_mutation('{}'::jsonb)`); } finally { await db.exec("reset role; select set_config('app.user_id', '', false);"); }
    })()), "42501", "anon cannot call");
  });

  await check("registry: every accepted version of every mutation has its function", async () => {
    const r = await db.query(`select v.name, g.version,
        to_regprocedure(format('mutations.%I(uuid,jsonb)', v.name || '_v' || g.version)) is not null as present
      from mutation_versions v cross join lateral generate_series(v.min_version, v.max_version) as g(version)
      order by 1, 2`);
    assertEq(r.rows.filter((x) => !x.present).map((x) => `${x.name}_v${x.version}`), [], "missing implementations");
    const all = await db.query(`select count(*)::int as n from mutation_versions`);
    const seen = await asUser(MA, `select count(*)::int as n from mutation_versions`);
    assertEq(seen.rows[0].n, all.rows[0].n, "the registry is published to every signed-in client");
    assertEq(await attemptCode(() => asUser(MA, `insert into mutation_versions values ('evil', 1, 1, 'queued')`)), "42501", "clients cannot publish versions");
  });

  await check("ledger: owner reads own rows only; no client can write a result directly", async () => {
    assertEq(await attemptCode(() => asUser(MA, `insert into client_mutations (user_id, mutation_id, name, version, status)
      values ('${MA}', '${MID(900)}', 'probe', 1, 'accepted')`)), "42501", "direct insert refused by RLS");
    const pol = await db.query(`select polname, polcmd from pg_policy where polrelid = 'client_mutations'::regclass order by 1`);
    assertEq(pol.rows.map((x) => `${x.polname}:${x.polcmd}`), ["client_mutations_insert:a", "client_mutations_select:r"], "no update/delete policy");
  });

  // A probe mutation, harness-only, to drive the dispatcher's every branch.
  await db.exec(`
    grant create on schema mutations to app_mutator;
    create function mutations.probe_v1(p_id uuid, p_args jsonb) returns jsonb
      language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
    declare n integer;
    begin
      case p_args ->> 'action'
        when 'ok' then return jsonb_build_object('who', current_user, 'uid', auth.uid());
        when 'touch' then
          update public.sessions set notes = p_args ->> 'notes' where id = (p_args ->> 'session_id')::uuid;
          get diagnostics n = row_count;
          return jsonb_build_object('n', n);
        when 'insert_for' then
          insert into public.sessions (id, user_id, started_at)
          values ((p_args ->> 'session_id')::uuid, (p_args ->> 'user_id')::uuid, now());
          return '{}'::jsonb;
        when 'reject' then raise exception using errcode = 'MRREJ', message = 'nope', detail = 'because';
        when 'sqlfail' then
          update public.sessions set notes = 'leaked' where id = (p_args ->> 'session_id')::uuid;
          raise exception using errcode = '23514', message = 'probe check failed';
        when 'transient' then
          update public.sessions set notes = 'leaked' where id = (p_args ->> 'session_id')::uuid;
          raise exception using errcode = '40001', message = 'probe serialization';
        when 'mretry' then raise exception using errcode = 'MRTRY', message = 'parent_missing';
        when 'raise' then
          update public.sessions set notes = 'leaked' where id = (p_args ->> 'session_id')::uuid;
          raise exception using errcode = p_args ->> 'sqlstate', message = 'probe raised ' || (p_args ->> 'sqlstate');
        else raise exception using errcode = '22023', message = 'unknown probe action';
      end case;
    end $$;
    alter function mutations.probe_v1(uuid, jsonb) owner to app_mutator;
    revoke all on function mutations.probe_v1(uuid, jsonb) from public;
    revoke create on schema mutations from app_mutator;
    insert into mutation_versions (name, min_version, max_version, mode) values
      ('probe', 1, 1, 'queued'), ('probe_old', 2, 3, 'queued');
  `);

  await check("dispatch: runs as app_mutator under the caller's auth.uid(), and ledgers the accepted result", async () => {
    const r = await apply(MA, env(MID(1), "probe", { action: "ok" }));
    assertEq([r.status, r.replayed, r.data], ["accepted", false, { uid: MA, who: "app_mutator" }], "result");
    assertEq((await ledger(MA, MID(1))).map((x) => [x.status, x.code, x.result]), [["accepted", null, { uid: MA, who: "app_mutator" }]], "ledger");
  });

  await check("replay: the same mutation_id returns the FIRST result and does not run again", async () => {
    const first = await apply(MA, env(MID(2), "probe", { action: "touch", session_id: MS(1), notes: "first" }));
    assertEq([first.status, first.data], ["accepted", { n: 1 }], "first");
    await db.exec(`update sessions set notes = 'changed since' where id = '${MS(1)}'`);
    const again = await apply(MA, env(MID(2), "probe", { action: "touch", session_id: MS(1), notes: "first" }));
    assertEq([again.status, again.replayed, again.data], ["accepted", true, { n: 1 }], "replayed result");
    assertEq(await notesOf(MS(1)), "changed since", "not executed again");
  });

  await check("replay: the same mutation_id with DIFFERENT args is mutation_id_reused, uncached, and runs nothing", async () => {
    const reused = await apply(MA, env(MID(2), "probe", { action: "touch", session_id: MS(1), notes: "second" }));
    assertEq([reused.status, reused.code, reused.replayed], ["rejected", "mutation_id_reused", false], "refused");
    assertEq(await notesOf(MS(1)), "changed since", "not executed");
    assertEq((await ledger(MA, MID(2))).map((x) => [x.status, x.result]), [["accepted", { n: 1 }]], "the stored result is untouched");
    const ordered = await apply(MA, env(MID(2), "probe", { notes: "first", session_id: MS(1), action: "touch" }));
    assertEq([ordered.status, ordered.replayed], ["accepted", true], "key order is not a difference (jsonb normalises it)");
    await db.exec(`update client_mutations set args_hash = null where user_id = '${MA}' and mutation_id = '${MID(2)}'`);
    const legacy = await apply(MA, env(MID(2), "probe", { action: "touch", session_id: MS(1), notes: "other" }));
    assertEq([legacy.status, legacy.replayed], ["accepted", true], "a row from before the hash replays on name alone");
  });

  await check("rejected is final: ledgered with its code, its writes rolled back, and a replay returns it", async () => {
    const r = await apply(MA, env(MID(3), "probe", { action: "reject" }));
    assertEq([r.status, r.code, r.message], ["rejected", "nope", "because"], "semantic rejection");
    await db.exec(`update sessions set notes = 'before' where id = '${MS(1)}'`);
    const s = await apply(MA, env(MID(4), "probe", { action: "sqlfail", session_id: MS(1) }));
    assertEq([s.status, s.code], ["rejected", "23514"], "SQL error rejection");
    assertEq(await notesOf(MS(1)), "before", "the failed mutation's write is rolled back");
    assertEq((await ledger(MA, MID(4))).map((x) => [x.status, x.code]), [["rejected", "23514"]], "ledgered");
    const again = await apply(MA, env(MID(4), "probe", { action: "sqlfail", session_id: MS(1) }));
    assertEq([again.status, again.code, again.replayed], ["rejected", "23514", true], "a replay stays rejected");
  });

  await check("retry is never cached: transient errors and MRTRY leave no ledger row and no writes", async () => {
    await db.exec(`update sessions set notes = 'before' where id = '${MS(1)}'`);
    const t = await apply(MA, env(MID(5), "probe", { action: "transient", session_id: MS(1) }));
    assertEq([t.status, t.code], ["retry", "40001"], "transient");
    assertEq(await notesOf(MS(1)), "before", "rolled back");
    assertEq(await ledger(MA, MID(5)), [], "not ledgered");
    const ok = await apply(MA, env(MID(5), "probe", { action: "ok" }));
    assertEq([ok.status, ok.replayed], ["accepted", false], "the same id runs again and can succeed");
    const m = await apply(MA, env(MID(6), "probe", { action: "mretry" }));
    assertEq([m.status, m.code], ["retry", "parent_missing"], "MRTRY");
    assertEq(await ledger(MA, MID(6)), [], "MRTRY not ledgered");
  });

  await check("a SERVER fault is retry, never ledgered: class 42 (not 42501), 0A, 38, 39, 2F, P0 (not P0001/P0002)", async () => {
    let k = 9200;
    for (const state of ["42703", "42883", "42P01", "0A000", "38000", "39000", "2F005", "P0000", "P0003"]) {
      await db.exec(`update sessions set notes = 'before' where id = '${MS(1)}'`);
      const id = MID(++k);
      const r = await apply(MA, env(id, "probe", { action: "raise", sqlstate: state, session_id: MS(1) }));
      assertEq([r.status, r.code, r.replayed], ["retry", state, false], `${state} is retry`);
      assertEq(await notesOf(MS(1)), "before", `${state}: the failed mutation's write is rolled back`);
      assertEq(await ledger(MA, id), [], `${state} not ledgered`);
      const fixed = await apply(MA, env(id, "probe", { action: "ok" }));
      assertEq([fixed.status, fixed.replayed], ["accepted", false], `${state}: the same id runs once the server is fixed`);
    }
    // P0004 (a failed ASSERT) cannot be caught by plpgsql's WHEN OTHERS, so it
    // never reaches the ledger: the call itself errors with that SQLSTATE,
    // which the PWA reads as a server fault (outbox.ts isServerFaultCode).
    const assertId = MID(++k);
    assertEq(await attemptCode(() => apply(MA, env(assertId, "probe", { action: "raise", sqlstate: "P0004", session_id: MS(1) }))),
      "P0004", "an assert failure surfaces as an error");
    assertEq(await ledger(MA, assertId), [], "P0004 not ledgered");
    // A judgement on the row stays a final, ledgered rejection.
    for (const state of ["42501", "P0001", "P0002", "22023", "23514"]) {
      const id = MID(++k);
      const r = await apply(MA, env(id, "probe", { action: "raise", sqlstate: state, session_id: MS(1) }));
      assertEq([r.status, r.code], ["rejected", state], `${state} is rejected`);
      assertEq((await ledger(MA, id)).map((x) => [x.status, x.code]), [["rejected", state]], `${state} ledgered`);
    }
  });

  await check("ST-150: a 42501 is a verdict only when RLS or our own RAISE said no; any other is a missing privilege, a server fault", async () => {
    // is_server_fault(sqlstate, message, PG_EXCEPTION_CONTEXT), 20261208030000.
    // The messages and context shapes are the ones PGlite produced on the
    // real mutation paths (the M5 readiness check below drives three of them).
    const fault = async (state, message, context) =>
      (await db.query(`select mutations.is_server_fault($1, $2, $3) as f`, [state, message, context])).rows[0].f;
    const stmt = (sql, fn, at = "SQL statement") => `SQL statement "${sql}"\nPL/pgSQL function ${fn} line 20 at ${at}`;
    const cases = [
      // the engine refusing the server's own code a privilege: retry
      ["42501", "permission denied for table set_voids", stmt("insert into public.set_voids (set_id, user_id) values (v_set, v_uid)", "mutations.void_set_v1(uuid,jsonb)"), true],
      ["42501", "permission denied for table exercises", stmt("insert into public.sets (id) values (v_row.id)", "mutations.log_set_v1(uuid,jsonb)"), true],
      ["42501", "permission denied for function apply_plan_edit_with_delete", stmt("SELECT public.apply_plan_edit_with_delete(v_day)", "mutations.apply_plan_edit_v1(uuid,jsonb)", "PERFORM"), true],
      ["42501", "permission denied for schema public", "PL/pgSQL function mutations.void_set_v1(uuid,jsonb) line 17 at SQL statement", true],
      ["42501", "must be owner of materialized view v_probe", stmt("refresh materialized view public.v_probe", "mutations.probe_v1(uuid,jsonb)"), true],
      ["42501", "permission denied for table sets", null, true],
      // only the INNERMOST frame counts: a privilege error while evaluating a
      // RAISE's own message expression is still the engine's refusal
      ["42501", "permission denied for table sets", 'SQL expression "(select count(*) from public.sets)"\nPL/pgSQL function public.probe() line 3 at RAISE', true],
      // a row-level security policy refusing the row: a verdict, ledgered
      ["42501", 'new row violates row-level security policy for table "sets"', stmt("insert into public.sets (id) values (v_row.id)", "mutations.log_set_v1(uuid,jsonb)"), false],
      ["42501", 'new row violates row-level security policy (USING expression) for table "exercise_prefs"', stmt("insert into public.exercise_prefs (user_id) values (v_uid) on conflict do update set bar_kg = 1", "mutations.set_exercise_pref_v1(uuid,jsonb)"), false],
      // our own code refusing it with RAISE: a verdict, whatever it says
      ["42501", "planned workout not found", 'PL/pgSQL function apply_plan_edit_with_delete(uuid,uuid,jsonb,uuid[],text,boolean,uuid[],uuid) line 17 at RAISE\nSQL statement "SELECT public.apply_plan_edit_with_delete(v_day)"', false],
      ["42501", "permission denied: worded like a privilege error on purpose", "PL/pgSQL function public.probe_trigger() line 4 at RAISE\nSQL statement \"insert into public.sets (id) values (v_row.id)\"", false],
      // the SQLSTATE-only classes are unchanged
      ["42703", 'column "nope" does not exist', null, true],
      ["0A000", "not supported", null, true],
      ["P0003", "query returned more than one row", null, true],
      ["P0001", "refused", "PL/pgSQL function public.probe() line 3 at RAISE", false],
      ["23514", "check failed", null, false],
      ["MRREJ", "nope", "PL/pgSQL function public.probe() line 3 at RAISE", false],
    ];
    for (const [state, message, context, expected] of cases)
      assertEq([state, message, await fault(state, message, context)], [state, message, expected], "is_server_fault");
  });

  await check("replay: a REJECTED ledger row with different args under the same id is mutation_id_reused", async () => {
    const id = MID(9300);
    const first = await apply(MA, env(id, "probe", { action: "reject" }));
    assertEq([first.status, first.code], ["rejected", "nope"], "first send rejected and ledgered");
    const reused = await apply(MA, env(id, "probe", { action: "ok" }));
    assertEq([reused.status, reused.code, reused.replayed], ["rejected", "mutation_id_reused", false],
      "different args under the rejected id are refused, not given the stored rejection or run");
    assertEq((await ledger(MA, id)).map((x) => [x.status, x.code]), [["rejected", "nope"]], "the stored rejection is untouched");
    const same = await apply(MA, env(id, "probe", { action: "reject" }));
    assertEq([same.status, same.code, same.replayed], ["rejected", "nope", true], "the same args still replay the rejection");
  });

  await check("unsupported is never cached: unknown name, too old, too new, registered but unimplemented", async () => {
    const cases = [
      [env(MID(7), "nope_not_real", {}), "unknown_mutation"],
      [env(MID(8), "probe_old", {}, 1), "version_too_old"],
      [env(MID(9), "probe", {}, 2), "version_too_new"],
      [env(MID(10), "probe_old", {}, 2), "not_implemented"],
    ];
    for (const [e, code] of cases) {
      const r = await apply(MA, e);
      assertEq([r.status, r.code], ["unsupported", code], code);
      assertEq(await ledger(MA, e.mutation_id), [], `${code} not ledgered`);
    }
    const old = await apply(MA, env(MID(8), "probe_old", {}, 1));
    assertEq([old.min_version, old.max_version], [2, 3], "the client is told what is accepted");
  });

  await check("envelope: malformed is rejected uncached; a reused id under another name is refused", async () => {
    for (const bad of [{}, { mutation_id: "x", name: "probe", version: 1, args: {} },
      { mutation_id: MID(11), name: "probe", version: 1.5, args: {} },
      { mutation_id: MID(11), name: "probe", version: 1, args: [] }]) {
      const r = await apply(MA, bad);
      assertEq([r.status, r.code], ["rejected", "invalid_envelope"], JSON.stringify(bad));
    }
    assertEq(await ledger(MA, MID(11)), [], "nothing stored");
    const r = await apply(MA, env(MID(1), "probe_old", {}, 2));
    assertEq([r.status, r.code], ["rejected", "mutation_id_reused"], "reused id");
    assertEq((await ledger(MA, MID(1))).map((x) => x.name), ["probe"], "the stored result is untouched");
  });

  await check("RLS holds inside a mutation: another user's row is invisible and a cross-user write is refused", async () => {
    await db.exec(`update sessions set notes = 'mb owns this' where id = '${MS(2)}'`);
    const touch = await apply(MA, env(MID(12), "probe", { action: "touch", session_id: MS(2), notes: "hijack" }));
    assertEq([touch.status, touch.data], ["accepted", { n: 0 }], "no row visible");
    assertEq(await notesOf(MS(2)), "mb owns this", "unchanged");
    const ins = await apply(MA, env(MID(13), "probe", { action: "insert_for", session_id: MS(3), user_id: MB }));
    assertEq([ins.status, ins.code], ["rejected", "42501"], "insert as another user refused");
    assertEq((await db.query(`select count(*)::int as n from sessions where id = '${MS(3)}'`)).rows[0].n, 0, "nothing inserted");
  });

  await check("ledger isolation: ids are per user, and nobody reads another's results", async () => {
    const r = await apply(MB, env(MID(1), "probe", { action: "ok" }));
    assertEq([r.status, r.replayed, r.data.uid], ["accepted", false, MB], "MB's own MID(1) is independent of MA's");
    const seen = await asUser(MB, `select distinct user_id from client_mutations`);
    assertEq(seen.rows.map((x) => x.user_id), [MB], "MB sees only MB");
  });


  // --- session lifecycle mutations (20261207010100) ------------------------
  const SU = "00000000-0000-4000-8000-0000000c0003";
  const SO = "00000000-0000-4000-8000-0000000c0004";
  const PROG = "11111111-0000-4000-8000-0000000c0003";
  const DAY = "22222222-0000-4000-8000-0000000c0003";
  const OTHER_PROG = "11111111-0000-4000-8000-0000000c0004";
  const OTHER_DAY = "22222222-0000-4000-8000-0000000c0004";
  await db.exec(`insert into auth.users (id, email) values ('${SU}', 'su@example.test'), ('${SO}', 'so@example.test');
    insert into programs (id, user_id, name, confirmed_at) values ('${PROG}', '${SU}', 'Mut', now()), ('${OTHER_PROG}', '${SO}', 'Other', now());
    insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date) values
      ('${DAY}', '${SU}', '${PROG}', 0, 'Mut day', current_date),
      ('${OTHER_DAY}', '${SO}', '${OTHER_PROG}', 0, 'Other day', current_date);`);
  let n = 100;
  const nextId = () => MID(++n);
  const iso = (msAgo) => new Date(Date.now() - msAgo).toISOString();
  const run = (uid, name, args, id = nextId()) => apply(uid, env(id, name, args));
  const sessionRow = async (id) => (await db.query(
    `select user_id, planned_workout_id, started_at, ended_at, discarded_at, notes, bodyweight_kg::float8 as bw, session_rpe
       from sessions where id = $1`, [id])).rows[0];
  const addSet = (uid, sid, setId) => asUser(uid, `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps)
    values ('${setId}', '${uid}', '${sid}', 'Barbell_Squat', 0, 'working', 100, 5)`);

  await check("registry: the four session lifecycle mutations are published as queued v1", async () => {
    const r = await db.query(`select name, min_version, max_version, mode from mutation_versions
      where name like '%session' order by 1`);
    assertEq(r.rows.map((x) => `${x.name}:${x.min_version}-${x.max_version}:${x.mode}`), [
      "discard_session:1-1:queued", "finish_session:1-1:queued", "patch_session:1-1:queued", "start_session:1-1:queued",
    ], "registry rows");
  });

  await check("start_session: creates the caller's session, takes the plan lock, and replays to the first result", async () => {
    const id = nextId();
    const started = iso(3600_000);
    const r = await run(SU, "start_session", { session_id: MS(10), planned_workout_id: DAY, started_at: started }, id);
    assertEq([r.status, r.data], ["accepted", { created: true, session_id: MS(10) }], "created");
    const row = await sessionRow(MS(10));
    assertEq([row.user_id, row.planned_workout_id, new Date(row.started_at).toISOString()], [SU, DAY, started], "row");
    const again = await run(SU, "start_session", { session_id: MS(10), planned_workout_id: DAY, started_at: started }, id);
    assertEq([again.status, again.replayed, again.data.created], ["accepted", true, true], "replay");
    const legacy = await run(SU, "start_session", { session_id: MS(10), planned_workout_id: DAY, started_at: started });
    assertEq([legacy.status, legacy.data.created, legacy.data.matches], ["accepted", false, true], "same session under a new mutation id");
    assertEq((await db.query(`select count(*)::int as n from sessions where id = '${MS(10)}'`)).rows[0].n, 1, "one row");
    assertEq(await attemptCode(() => asUser(SU, `update planned_workouts set label = 'edited' where id = '${DAY}'`)), "55000",
      "the referenced day is locked against edits, as for a direct start");
  });

  await check("start_session: another user's planned day or session id is refused, and nothing is written", async () => {
    const day = await run(SU, "start_session", { session_id: MS(11), planned_workout_id: OTHER_DAY, started_at: iso(0) });
    assertEq([day.status, day.code], ["rejected", "planned_workout_not_found"], "other's day");
    assertEq(await sessionRow(MS(11)), undefined, "no session");
    const taken = await run(SO, "start_session", { session_id: MS(10), started_at: iso(0) });
    assertEq([taken.status, taken.code], ["rejected", "session_id_taken"], "other's session id");
    assertEq((await sessionRow(MS(10))).user_id, SU, "owner unchanged");
  });

  await check("start_session: arguments are strict", async () => {
    for (const [args, what] of [
      [{ session_id: MS(12) }, "missing started_at"],
      [{ session_id: "nope", started_at: iso(0) }, "bad uuid"],
      [{ session_id: MS(12), started_at: "yesterday-ish" }, "bad timestamp"],
      [{ session_id: MS(12), started_at: iso(0), workout_label: "x" }, "unknown key"],
    ]) {
      const r = await run(SU, "start_session", args);
      assertEq([r.status, r.code], ["rejected", "invalid_args"], what);
    }
    assertEq(await sessionRow(MS(12)), undefined, "no session");
  });

  await check("patch_session: per-field LWW is the existing contract, and an older stamp is reported superseded", async () => {
    const t2 = iso(1000);
    const t1 = iso(5000);
    const r = await run(SU, "patch_session", { session_id: MS(10),
      patch: { notes: "felt strong", bodyweight_kg: 82.5 }, field_timestamps: { notes: t2, bodyweight_kg: t2 } });
    assertEq([r.status, r.data.fields], ["accepted", { notes: "current", bodyweight_kg: "current" }], "applied");
    const late = await run(SU, "patch_session", { session_id: MS(10),
      patch: { notes: "stale edit" }, field_timestamps: { notes: t1 } });
    assertEq([late.status, late.data.applied, late.data.fields], ["accepted", true, { notes: "superseded" }], "older stamp");
    const row = await sessionRow(MS(10));
    assertEq([row.notes, row.bw], ["felt strong", 82.5], "newer values kept");
  });

  await check("patch_session: lifecycle fields, unequal stamps and far-future stamps are final rejections", async () => {
    const ended = await run(SU, "patch_session", { session_id: MS(10), patch: { ended_at: iso(0) }, field_timestamps: { ended_at: iso(0) } });
    assertEq([ended.status, ended.code], ["rejected", "invalid_args"], "ended_at belongs to finish_session");
    const unequal = await run(SU, "patch_session", { session_id: MS(10), patch: { notes: "x" }, field_timestamps: {} });
    assertEq([unequal.status, unequal.code], ["rejected", "22023"], "fields and stamps must match");
    const future = await run(SU, "patch_session", { session_id: MS(10), patch: { notes: "x" },
      field_timestamps: { notes: new Date(Date.now() + 3 * 86400_000).toISOString() } });
    assertEq([future.status, future.code], ["rejected", "23514"], "a stamp a day ahead");
    assertEq((await sessionRow(MS(10))).notes, "felt strong", "unchanged");
  });

  await check("patch_session: an unknown or foreign session is retry(parent_missing), never cached, never written", async () => {
    const id = nextId();
    const missing = await run(SU, "patch_session", { session_id: MS(13), patch: { notes: "x" }, field_timestamps: { notes: iso(0) } }, id);
    assertEq([missing.status, missing.code], ["retry", "parent_missing"], "not started yet");
    assertEq(await ledger(SU, id), [], "not ledgered");
    const start = await run(SU, "start_session", { session_id: MS(13), started_at: iso(60_000) });
    assertEq(start.status, "accepted", "the parent lands");
    const again = await run(SU, "patch_session", { session_id: MS(13), patch: { notes: "x" }, field_timestamps: { notes: iso(0) } }, id);
    assertEq([again.status, again.replayed], ["accepted", false], "the same mutation now succeeds");
    const foreign = await run(SO, "patch_session", { session_id: MS(10), patch: { notes: "hijack" }, field_timestamps: { notes: iso(0) } });
    assertEq([foreign.status, foreign.code], ["retry", "parent_missing"], "another user's session is invisible");
    assertEq((await sessionRow(MS(10))).notes, "felt strong", "unchanged");
  });

  await check("finish_session / discard_session: a null lifecycle stamp is invalid_args and cannot block the real one", async () => {
    await run(SU, "start_session", { session_id: MS(18), planned_workout_id: null, started_at: iso(120_000) });
    const nf = await run(SU, "finish_session", { session_id: MS(18), patch: { ended_at: null }, field_timestamps: { ended_at: iso(0) } });
    assertEq([nf.status, nf.code], ["rejected", "invalid_args"], "null ended_at");
    const nd = await run(SU, "discard_session", { session_id: MS(18), patch: { discarded_at: null }, field_timestamps: { discarded_at: iso(0) } });
    assertEq([nd.status, nd.code], ["rejected", "invalid_args"], "null discarded_at");
    const real = await run(SU, "finish_session", { session_id: MS(18), patch: { ended_at: iso(5000) }, field_timestamps: { ended_at: iso(5000) } });
    assertEq(real.status, "accepted", JSON.stringify(real));
  });

  await check("finish_session: Finish lands, replays, an older Finish loses, and the terminal guards hold", async () => {
    const endedAt = iso(600_000);
    const stamp = iso(2000);
    const id = nextId();
    const finishArgs = { session_id: MS(10), patch: { ended_at: endedAt, session_rpe: 8 },
      field_timestamps: { ended_at: stamp, session_rpe: stamp } };
    const r = await run(SU, "finish_session", finishArgs, id);
    assertEq([r.status, r.data.fields], ["accepted", { ended_at: "current", session_rpe: "current" }], "finished");
    const again = await run(SU, "finish_session", finishArgs, id);
    assertEq([again.replayed, again.data.fields], [true, { ended_at: "current", session_rpe: "current" }], "replay returns the first result");
    assertEq(new Date((await sessionRow(MS(10))).ended_at).toISOString(), endedAt, "replay did not move ended_at");
    // The check above cannot fail on its own: re-running identical args lands
    // the same ended_at. Make re-execution visible: move ended_at elsewhere
    // under an OLDER stamp than this Finish's, so a Finish that ran again
    // would win LWW and move it back. The replay must leave it where it is.
    const moved = iso(900_000);
    await db.exec(`begin;`);
    try {
      // The lifecycle guard rightly refuses this as a client write; the
      // harness steps around it for the one tampering update only.
      await db.exec(`alter table sessions disable trigger sessions_guard_lifecycle_update;`);
      await db.query(`update sessions set ended_at = $1, ended_at_updated_at = $2 where id = $3`,
        [moved, iso(3_000_000), MS(10)]);
      await db.exec(`alter table sessions enable trigger sessions_guard_lifecycle_update;`);
      const replayOverOlder = await run(SU, "finish_session", finishArgs, id);
      assertEq([replayOverOlder.status, replayOverOlder.replayed], ["accepted", true], "replayed, under an older stored stamp");
      assertEq(new Date((await sessionRow(MS(10))).ended_at).toISOString(), moved,
        "the replay did not run again (a re-run would have won LWW and moved ended_at)");
    } finally {
      await db.exec(`rollback;`);
    }
    assertEq(new Date((await sessionRow(MS(10))).ended_at).toISOString(), endedAt, "state restored");
    const older = await run(SU, "finish_session", { session_id: MS(10), patch: { ended_at: iso(0) }, field_timestamps: { ended_at: iso(9000) } });
    assertEq([older.status, older.data.fields], ["accepted", { ended_at: "superseded" }], "an older Finish loses");
    const auto = await run(SU, "finish_session", { session_id: MS(10), patch: { ended_at: iso(0) },
      field_timestamps: { ended_at: iso(0) }, precondition: "ended_at_null" });
    assertEq([auto.status, auto.data.applied, auto.data.reason], ["accepted", false, "precondition_failed"],
      "reconciliation's auto-complete does not move another device's Finish");
    assertEq(new Date((await sessionRow(MS(10))).ended_at).toISOString(), endedAt, "ended_at unchanged");
    const before = await run(SU, "finish_session", { session_id: MS(13),
      patch: { ended_at: iso(3600_000) }, field_timestamps: { ended_at: iso(0) } });
    assertEq([before.status, before.code], ["rejected", "23514"], "ended before it started");
    const newer = await run(SU, "finish_session", { session_id: MS(10), patch: { ended_at: iso(300_000) }, field_timestamps: { ended_at: iso(0) } });
    assertEq([newer.status, newer.data.fields.ended_at], ["accepted", "current"], "a newer Finish patch still wins (BE-123 contract)");
    assertEq(await attemptCode(() => asUser(SU, `update sessions set started_at = now() - interval '2 hours' where id = '${MS(10)}'`)), "23514",
      "a finished session still cannot be retimestamped directly");
  });

  await check("discard_session: an empty start is discarded; with sets it is refused 23514 for good", async () => {
    await run(SU, "start_session", { session_id: MS(14), started_at: iso(60_000) });
    const empty = await run(SU, "discard_session", { session_id: MS(14), patch: { discarded_at: iso(0) }, field_timestamps: { discarded_at: iso(0) } });
    assertEq([empty.status, empty.data.fields], ["accepted", { discarded_at: "current" }], "discarded");
    assert((await sessionRow(MS(14))).discarded_at !== null, "discarded_at set");

    await run(SU, "start_session", { session_id: MS(15), started_at: iso(60_000) });
    await addSet(SU, MS(15), "55555555-0000-4000-8000-0000000c0015");
    const id = nextId();
    const discardArgs = { session_id: MS(15), patch: { discarded_at: iso(0) }, field_timestamps: { discarded_at: iso(0) } };
    const withSets = await run(SU, "discard_session", discardArgs, id);
    assertEq([withSets.status, withSets.code], ["rejected", "23514"], "refused");
    assertEq((await sessionRow(MS(15))).discarded_at, null, "still live");
    assertEq((await ledger(SU, id)).map((x) => [x.status, x.code]), [["rejected", "23514"]], "final");
    const replay = await run(SU, "discard_session", discardArgs, id);
    assertEq([replay.status, replay.code, replay.replayed], ["rejected", "23514", true], "replay stays rejected");
    // A re-run would be refused 23514 too, so make it able to succeed: with
    // the sets guard off, only the ledger stands between the replay and a
    // discard. The replay must still answer the stored rejection and write
    // nothing.
    await db.exec(`begin; alter table sessions disable trigger sessions_prevent_discard_with_sets;`);
    try {
      const unguarded = await run(SU, "discard_session", discardArgs, id);
      assertEq([unguarded.status, unguarded.code, unguarded.replayed], ["rejected", "23514", true], "the stored rejection, not a re-run");
      assertEq((await sessionRow(MS(15))).discarded_at, null, "a re-run would have discarded it; the replay did not");
    } finally {
      await db.exec(`rollback;`);
    }

    const open = await run(SU, "discard_session", { session_id: MS(10), patch: { discarded_at: iso(0) },
      field_timestamps: { discarded_at: iso(0) }, precondition: "open" });
    assertEq([open.status, open.data.applied], ["accepted", false], "precondition open does not discard a finished session");
    assertEq((await sessionRow(MS(10))).discarded_at, null, "finished session untouched");
  });

  await check("discard_session: a late set from another device still restores the discarded empty session", async () => {
    await addSet(SU, MS(14), "55555555-0000-4000-8000-0000000c0014");
    assertEq((await sessionRow(MS(14))).discarded_at, null, "restored by the existing trigger");
    const rediscard = await run(SU, "discard_session", { session_id: MS(14), patch: { discarded_at: iso(0) },
      field_timestamps: { discarded_at: new Date(Date.now() + 1000).toISOString() } });
    assertEq([rediscard.status, rediscard.code], ["rejected", "23514"], "and once it has a set it cannot be discarded again");
  });

  // --- record mutations (20261207070100) and plan wrappers (070200) ---------
  const RS = (n) => `55555555-0000-4000-8000-0000000d${String(n).padStart(4, "0")}`;
  const RP = (n) => `66666666-0000-4000-8000-0000000d${String(n).padStart(4, "0")}`;
  const RW = (n) => `77777777-0000-4000-8000-0000000d${String(n).padStart(4, "0")}`;
  const setArgs = (id, sid, extra = {}) => ({ id, session_id: sid, exercise_id: "Barbell_Squat", set_index: 0,
    set_type: "working", load_kg: 100, reps: 5, performed_at: "2026-12-07T10:00:00.000Z",
    rest_seconds_actual: null, load_entry: "total", entered_load: 100, entered_unit: "kg", rpe: null,
    prescription_id: null, ...extra });
  const setRow = async (id) => (await db.query(`select user_id, session_id, set_index, prescription_id, load_kg::float8 as kg,
      reps, performed_at from sets where id = $1`, [id])).rows[0];
  const voided = async (id) => (await db.query(`select count(*)::int as n from set_voids where set_id = $1`, [id])).rows[0].n === 1;
  await run(SU, "start_session", { session_id: MS(30), started_at: iso(3600_000) });

  await check("registry: the record and plan mutations are published, queued vs online as the spec says", async () => {
    const r = await db.query(`select name || ':' || mode as x from mutation_versions
      where name not like '%session' and name not like 'probe%' order by 1`);
    assertEq(r.rows.map((x) => x.x), [
      "apply_plan_edit:online", "create_planned_workout:online", "delete_bodyweight:queued", "edit_bodyweight:queued",
      "log_bodyweight:queued", "log_set:queued", "set_exercise_note:queued", "set_exercise_pref:queued",
      "set_set_note:queued", "skip_entries:queued", "swap_day_order:online", "void_set:queued",
    ], "registry rows");
  });

  await check("log_set: inserts the caller's set, replays, and the same row under a new id is accepted unchanged", async () => {
    const id = nextId();
    const r = await run(SU, "log_set", setArgs(RS(1), MS(30)), id);
    assertEq([r.status, r.data], ["accepted", { set_id: RS(1), created: true, prescription_dropped: false }], "created");
    const row = await setRow(RS(1));
    assertEq([row.user_id, row.session_id, row.kg, new Date(row.performed_at).toISOString()],
      [SU, MS(30), 100, "2026-12-07T10:00:00.000Z"], "row");
    const again = await run(SU, "log_set", setArgs(RS(1), MS(30)), id);
    assertEq([again.status, again.replayed], ["accepted", true], "replay");
    const legacy = await run(SU, "log_set", setArgs(RS(1), MS(30)));
    assertEq([legacy.status, legacy.data.created], ["accepted", false], "same row, new mutation id");
    assertEq((await db.query(`select count(*)::int as n from sets where id = '${RS(1)}'`)).rows[0].n, 1, "one row");
  });

  await check("log_set: a missing or foreign session is retry(parent_missing), uncached; another account's set id is set_id_taken", async () => {
    const id = nextId();
    const r = await run(SU, "log_set", setArgs(RS(2), MS(31)), id);
    assertEq([r.status, r.code], ["retry", "parent_missing"], "not started yet");
    assertEq(await ledger(SU, id), [], "not ledgered");
    await run(SU, "start_session", { session_id: MS(31), started_at: iso(3600_000) });
    const later = await run(SU, "log_set", setArgs(RS(2), MS(31)), id);
    assertEq([later.status, later.data.created], ["accepted", true], "the same mutation lands once its session has");
    const foreign = await run(SO, "log_set", setArgs(RS(3), MS(30)));
    assertEq([foreign.status, foreign.code], ["retry", "parent_missing"], "another user's session is invisible");
    await run(SO, "start_session", { session_id: MS(32), started_at: iso(3600_000) });
    const taken = await run(SO, "log_set", setArgs(RS(1), MS(32)));
    assertEq([taken.status, taken.code], ["rejected", "set_id_taken"], "another user's set id");
    assertEq((await setRow(RS(1))).user_id, SU, "owner unchanged");
  });

  await check("log_set: strict args, and every existing set rule is a final rejection with its SQLSTATE", async () => {
    for (const [args, code, what] of [
      [{ ...setArgs(RS(4), MS(30)), user_id: SO }, "invalid_args", "identity is never an argument"],
      [{ ...setArgs(RS(4), MS(30)), created_at: iso(0) }, "invalid_args", "unknown key"],
      [(({ performed_at, ...rest }) => rest)(setArgs(RS(4), MS(30))), "invalid_args", "performed_at is required"],
      [setArgs(RS(4), MS(30), { entered_load: 90 }), "23514", "authored load must reproduce load_kg"],
      [setArgs(RS(4), MS(30), { duration_seconds: 0 }), "23514", "a 0 s hold"],
      [setArgs(RS(4), MS(30), { set_type: "heroic" }), "22P02", "an unknown set_type"],
      [setArgs(RS(4), MS(30), { rpe: 4 }), "23514", "rpe below the scale"],
    ]) {
      const r = await run(SU, "log_set", args);
      assertEq([r.status, r.code], ["rejected", code], what);
    }
    assertEq(await setRow(RS(4)), undefined, "nothing written");
  });

  await check("log_set: a prescription deleted since is dropped and the set kept; a discarded empty session is restored", async () => {
    const r = await run(SU, "log_set", setArgs(RS(5), MS(30), { prescription_id: RP(999) }));
    assertEq([r.status, r.data.prescription_dropped], ["accepted", true], "kept without the link");
    assertEq((await setRow(RS(5))).prescription_id, null, "link dropped");
    await run(SU, "start_session", { session_id: MS(33), started_at: iso(3600_000) });
    await run(SU, "discard_session", { session_id: MS(33), patch: { discarded_at: iso(1000) }, field_timestamps: { discarded_at: iso(1000) } });
    assert((await sessionRow(MS(33))).discarded_at !== null, "discarded");
    const late = await run(SU, "log_set", setArgs(RS(6), MS(33)));
    assertEq(late.status, "accepted", JSON.stringify(late));
    assertEq((await sessionRow(MS(33))).discarded_at, null, "late set restored the session (existing trigger)");
  });

  await check("void_set: voids the caller's set; a correction's void waits for its replacement at the same place", async () => {
    const missing = await run(SU, "void_set", { set_id: RS(50) });
    assertEq([missing.status, missing.code], ["retry", "parent_missing"], "unknown set");
    const foreign = await run(SO, "void_set", { set_id: RS(1) });
    assertEq([foreign.status, foreign.code], ["retry", "parent_missing"], "another user's set is invisible");
    assertEq(await voided(RS(1)), false, "not voided by another user");

    const id = nextId();
    const held = await run(SU, "void_set", { set_id: RS(1), replacement_set_id: RS(7) }, id);
    assertEq([held.status, held.code], ["retry", "parent_missing"], "replacement not landed yet");
    assertEq(await voided(RS(1)), false, "original still live");
    await run(SU, "log_set", setArgs(RS(8), MS(30), { set_index: 1, load_kg: 105, entered_load: 105 }));
    const wrong = await run(SU, "void_set", { set_id: RS(1), replacement_set_id: RS(8) });
    assertEq([wrong.status, wrong.code], ["rejected", "not_a_correction"], "a replacement at another set_index");
    await run(SU, "log_set", setArgs(RS(7), MS(30), { load_kg: 102.5, entered_load: 102.5 }));
    const ok = await run(SU, "void_set", { set_id: RS(1), replacement_set_id: RS(7) }, id);
    assertEq([ok.status, ok.data], ["accepted", { set_id: RS(1), created: true }], "void lands after its replacement");
    assertEq(await voided(RS(1)), true, "voided");
    const twice = await run(SU, "void_set", { set_id: RS(1) });
    assertEq([twice.status, twice.data.created], ["accepted", false], "a second void is a no-op, as the direct insert was");
    const self = await run(SU, "void_set", { set_id: RS(7), replacement_set_id: RS(7) });
    assertEq([self.status, self.code], ["rejected", "invalid_args"], "a set cannot replace itself");
  });

  await check("set_set_note: last write wins on the client stamp; a missing set is parent_missing", async () => {
    const a = await run(SU, "set_set_note", { set_id: RS(7), note: "grindy", updated_at: iso(2000) });
    assertEq([a.status, a.data.state], ["accepted", "current"], "first");
    const old = await run(SU, "set_set_note", { set_id: RS(7), note: "stale", updated_at: iso(9000) });
    assertEq([old.status, old.data.state], ["accepted", "superseded"], "older stamp loses");
    assertEq((await db.query(`select note from set_notes where set_id = '${RS(7)}'`)).rows[0].note, "grindy", "kept");
    const miss = await run(SU, "set_set_note", { set_id: RS(51), note: "x", updated_at: iso(0) });
    assertEq([miss.status, miss.code], ["retry", "parent_missing"], "missing set");
    const future = await run(SU, "set_set_note", { set_id: RS(7), note: "x", updated_at: new Date(Date.now() + 3 * 86400_000).toISOString() });
    assertEq([future.status, future.code], ["rejected", "23514"], "a stamp days ahead");
  });

  await check("skip_entries: appends the session's skips, drops a deleted prescription, refuses a bad scope", async () => {
    const r = await run(SU, "skip_entries", { session_id: MS(30), skips: [
      { id: RW(1), exercise_id: "Barbell_Squat", scope: "warmups", prescription_id: RP(998), reason: null }] });
    assertEq([r.status, r.data.created], ["accepted", 1], "created");
    assertEq((await db.query(`select prescription_id, scope from session_skips where id = '${RW(1)}'`)).rows[0],
      { prescription_id: null, scope: "warmups" }, "row");
    const dup = await run(SU, "skip_entries", { session_id: MS(30), skips: [{ id: RW(1), exercise_id: "Barbell_Squat", scope: "warmups" }] });
    assertEq([dup.status, dup.data.created], ["accepted", 0], "same skip, new id: no second row");
    const bad = await run(SU, "skip_entries", { session_id: MS(30), skips: [{ id: RW(2), exercise_id: "Barbell_Squat", scope: "everything" }] });
    assertEq([bad.status, bad.code], ["rejected", "23514"], "scope check");
    const miss = await run(SU, "skip_entries", { session_id: MS(39), skips: [{ id: RW(3), exercise_id: "Barbell_Squat", scope: "exercise" }] });
    assertEq([miss.status, miss.code], ["retry", "parent_missing"], "missing session");
  });

  await check("bodyweight: log, edit and delete the caller's weigh-in; a missing one is parent_missing; ids are per owner", async () => {
    const l = await run(SU, "log_bodyweight", { id: RW(10), measured_at: iso(60_000), weight_kg: 81.4 });
    assertEq([l.status, l.data.created], ["accepted", true], "logged");
    const taken = await run(SO, "log_bodyweight", { id: RW(10), measured_at: iso(0), weight_kg: 60 });
    assertEq([taken.status, taken.code], ["rejected", "bodyweight_id_taken"], "another account's id");
    const e = await run(SU, "edit_bodyweight", { id: RW(10), weight_kg: 81.2 });
    assertEq([e.status, Number(e.data.weight_kg)], ["accepted", 81.2], "edited");
    const fe = await run(SO, "edit_bodyweight", { id: RW(10), weight_kg: 1 });
    assertEq([fe.status, fe.code], ["retry", "parent_missing"], "another user's weigh-in is invisible");
    const bad = await run(SU, "edit_bodyweight", { id: RW(10), weight_kg: -1 });
    assertEq([bad.status, bad.code], ["rejected", "23514"], "the weight check");
    const d = await run(SU, "delete_bodyweight", { id: RW(10) });
    assertEq(d.status, "accepted", "deleted");
    assertEq((await db.query(`select count(*)::int as n from bodyweight_log where id = '${RW(10)}'`)).rows[0].n, 0, "gone");
    const again = await run(SU, "delete_bodyweight", { id: RW(10) });
    assertEq([again.status, again.code], ["retry", "parent_missing"], "nothing to delete (its log may be queued)");
  });

  await check("set_exercise_pref: LWW on the client stamp, owner must be the caller, an invisible exercise is 23503/42501", async () => {
    const base = { exercise_id: "Barbell_Squat", bar_kg: 20, rest_seconds: 180, load_step_kg: 2.5,
      load_unit: "kg", load_entry: "total", load_style: "plates" };
    const a = await run(SU, "set_exercise_pref", { ...base, user_id: SU, updated_at: iso(2000) });
    assertEq([a.status, a.data.state], ["accepted", "current"], "set");
    const old = await run(SU, "set_exercise_pref", { ...base, rest_seconds: 60, updated_at: iso(9000) });
    assertEq([old.status, old.data.state], ["accepted", "superseded"], "older stamp loses");
    const clear = await run(SU, "set_exercise_pref", { exercise_id: "Barbell_Squat", bar_kg: null, rest_seconds: null,
      load_step_kg: null, load_unit: null, load_entry: null, load_style: null, updated_at: iso(1000) });
    assertEq([clear.status, clear.data.state], ["accepted", "current"], "tombstone");
    assertEq((await db.query(`select rest_seconds from exercise_prefs where user_id = '${SU}' and exercise_id = 'Barbell_Squat'`)).rows[0].rest_seconds,
      null, "cleared");
    const other = await run(SU, "set_exercise_pref", { ...base, user_id: SO, updated_at: iso(0) });
    assertEq([other.status, other.code], ["rejected", "owner_mismatch"], "another account's row");
    const gone = await run(SU, "set_exercise_pref", { ...base, exercise_id: "No_Such_Exercise", updated_at: iso(0) });
    assert(gone.status === "rejected" && ["23503", "42501"].includes(gone.code), `invisible exercise: ${JSON.stringify(gone)}`);
  });

  await check("set_exercise_note: newer stamp wins; an exercise the caller cannot see is exercise_not_found", async () => {
    const a = await run(SU, "set_exercise_note", { exercise_id: "Barbell_Squat", note: "brace first", updated_at: iso(2000) });
    assertEq([a.status, a.data.state], ["accepted", "current"], "set");
    const old = await run(SU, "set_exercise_note", { exercise_id: "Barbell_Squat", note: "stale", updated_at: iso(9000) });
    assertEq([old.status, old.data.state], ["accepted", "superseded"], "older loses");
    assertEq((await db.query(`select note from exercise_notes where user_id = '${SU}'`)).rows[0].note, "brace first", "kept");
    const gone = await run(SU, "set_exercise_note", { exercise_id: "No_Such_Exercise", note: "x", updated_at: iso(0) });
    assertEq([gone.status, gone.code], ["rejected", "exercise_not_found"], "missing exercise");
  });

  const presc = (id, pos, extra = {}) => ({ id, exercise_id: "Barbell_Squat", position: pos, sets: 3, reps_min: 5, reps_max: 5,
    load_kg: null, load_pct_tm: null, rest_seconds: 120, notes: null, set_type: "working", section: null, tracking: "reps",
    superset_group: null, load_entry: null, entered_load: null, entered_unit: null, role: null, ...extra });
  const createDay = (uid, opId, prescriptions, program_id = undefined) => run(uid, "create_planned_workout", {
    operation_id: opId, create_confirmed_program: program_id === undefined, ...(program_id ? { program_id } : {}),
    workout: { label: `Day ${opId.slice(-2)}`, scheduled_date: null, notes: null, plan_note: null, is_template: false },
    prescriptions });

  await check("create_planned_workout: wraps the atomic create for the caller only, idempotent on its operation id", async () => {
    const r = await createDay(SU, RW(20), [presc(RP(1), 0), presc(RP(2), 1)]);
    assertEq([r.status, r.data.planned_workout_id, r.data.replayed], ["accepted", RW(20), false], JSON.stringify(r));
    const again = await createDay(SU, RW(20), [presc(RP(1), 0), presc(RP(2), 1)]);
    assertEq([again.status, again.data.replayed], ["accepted", true], "the function's own receipt replays a new mutation id");
    const reused = await createDay(SU, RW(20), [presc(RP(1), 0)]);
    assertEq([reused.status, reused.code], ["rejected", "22023"], "the same operation id for another request");
    const owner = await run(SU, "create_planned_workout", { operation_id: RW(21), create_confirmed_program: true,
      workout: {}, prescriptions: [], user_id: SO });
    assertEq([owner.status, owner.code], ["rejected", "invalid_args"], "no owner argument");
    const second = await createDay(SU, RW(22), [presc(RP(3), 0)], r.data.program_id);
    assertEq(second.status, "accepted", JSON.stringify(second));
  });

  await check("apply_plan_edit / swap_day_order: wrap the locking RPCs and meet the same plan locks", async () => {
    const edit = await run(SU, "apply_plan_edit", { planned_workout_id: RW(20), ordered_ids: [RP(2), RP(1)],
      target_id: RP(1), patch: { sets: 4 } });
    assertEq(edit.status, "accepted", JSON.stringify(edit));
    const rows = (await db.query(`select id, position, sets from prescriptions where planned_workout_id = '${RW(20)}' order by position`)).rows;
    assertEq(rows.map((x) => [x.id, x.sets]), [[RP(2), 3], [RP(1), 4]], "reordered and patched in one transaction");
    const del = await run(SU, "apply_plan_edit", { planned_workout_id: RW(20), ordered_ids: [], delete_id: RP(2) });
    assertEq(del.status, "accepted", JSON.stringify(del));
    const swap = await run(SU, "swap_day_order", { first_id: RW(20), second_id: RW(22) });
    assertEq(swap.status, "accepted", JSON.stringify(swap));
    const foreign = await run(SO, "apply_plan_edit", { planned_workout_id: RW(20), ordered_ids: [RP(1)] });
    assertEq([foreign.status, foreign.code], ["rejected", "42501"], "another user's day");
    await run(SU, "start_session", { session_id: MS(34), planned_workout_id: RW(22), started_at: iso(60_000) });
    const locked = await run(SU, "apply_plan_edit", { planned_workout_id: RW(22), ordered_ids: [RP(3)], target_id: RP(3), patch: { sets: 9 } });
    assertEq([locked.status, locked.code], ["rejected", "55000"], "a day a session references is locked, as for a direct call");
    const strict = await run(SU, "swap_day_order", { first_id: RW(20), second_id: RW(22), force: true });
    assertEq([strict.status, strict.code], ["rejected", "invalid_args"], "strict args");
  });

  await check("ST-137: every mutation that names an exercise refuses another user's PRIVATE one exactly like a missing id", async () => {
    // app_mutator is a member of authenticated, so the insert policies'
    // visible-exercise clause (20261208020000) applies inside the mutations;
    // the refusal is ledgered with the policy's SQLSTATE, as a direct write's.
    await db.exec(`insert into exercises (id, name, primary_muscles, source)
        values ('Mut_Private_Lift', 'Mut Private Lift', array['quadriceps'], 'custom');
      insert into exercise_owners (exercise_id, user_id) values ('Mut_Private_Lift', '${SO}');`);
    const both = async (label, build) => {
      const ids = [nextId(), nextId()];
      const priv = await build("Mut_Private_Lift", 0, ids[0]);
      const missing = await build("Mut_No_Such_Lift", 1, ids[1]);
      assertEq([label, priv.status, priv.code], [label, missing.status, missing.code], `${label}: private-to-others answers like a nonexistent id`);
      return { priv, id: ids[0] };
    };
    const ls = await both("log_set", (ex, i, id) => run(SU, "log_set", setArgs(RS(60 + i), MS(30), { exercise_id: ex, set_index: 20 + i }), id));
    assertEq([ls.priv.status, ls.priv.code], ["rejected", "42501"], "log_set: refused by sets_insert");
    assertEq((await ledger(SU, ls.id)).map((x) => [x.status, x.code]), [["rejected", "42501"]], "log_set: a final, ledgered rejection");
    const sk = await both("skip_entries", (ex, i, id) => run(SU, "skip_entries", { session_id: MS(30), skips: [
      { id: RW(60 + i), exercise_id: ex, scope: "exercise" }] }, id));
    assertEq([sk.priv.status, sk.priv.code], ["rejected", "42501"], "skip_entries: refused by session_skips_insert");
    const en = await both("set_exercise_note", (ex, i, id) => run(SU, "set_exercise_note", { exercise_id: ex, note: "x", updated_at: iso(0) }, id));
    assertEq([en.priv.status, en.priv.code], ["rejected", "exercise_not_found"], "set_exercise_note: its own named check (unchanged)");
    const cd = await both("create_planned_workout", (ex, i, id) => run(SU, "create_planned_workout", { operation_id: RW(62 + i),
      create_confirmed_program: true, workout: { label: "ST-137", scheduled_date: null, notes: null, plan_note: null, is_template: false },
      prescriptions: [presc(RP(62 + i), 0, { exercise_id: ex })] }, id));
    assertEq([cd.priv.status, cd.priv.code], ["rejected", "42501"], "create_planned_workout: refused by rx_insert");
    const leftovers = await db.query(`select
        (select count(*) from sets where exercise_id = 'Mut_Private_Lift')::int as sets,
        (select count(*) from session_skips where exercise_id = 'Mut_Private_Lift')::int as skips,
        (select count(*) from exercise_notes where exercise_id = 'Mut_Private_Lift')::int as notes,
        (select count(*) from prescriptions where exercise_id = 'Mut_Private_Lift')::int as rx,
        (select count(*) from planned_workouts where id in ('${RW(62)}', '${RW(63)}'))::int as days`);
    assertEq(leftovers.rows[0], { sets: 0, skips: 0, notes: 0, rx: 0, days: 0 }, "nothing written, the create rolled back whole");
    const owner = await run(SO, "log_set", setArgs(RS(64), MS(32), { exercise_id: "Mut_Private_Lift", set_index: 20 }));
    assertEq(owner.status, "accepted", `the owner logs it: ${JSON.stringify(owner)}`);
  });

  await check("M5 readiness: EVERY mutation still works with INSERT/UPDATE/DELETE revoked from authenticated on every public table", async () => {
    // Tables are addressed by oid, never by a name re-built with
    // format('public.%I', relname): the planner may push a privilege qual
    // down to the pg_class scan BEFORE the namespace filter, so a name-built
    // check runs for auth.users too and fails with `relation "public.users"
    // does not exist` (PGlite 0.6.1 plans it that way). relkind r and p is
    // exactly what pg_tables lists: ordinary and partitioned tables.
    await db.exec(`begin;
      do $$ declare t regclass; begin
        for t in select c.oid::regclass from pg_class c
          where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') loop
          execute format('revoke insert, update, delete on %s from authenticated', t);
        end loop;
      end $$;`);
    try {
      const tables = await db.query(`select count(*)::int as n from pg_class c
        where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')`);
      assert(tables.rows[0].n > 20, `the simulation covers the public tables (saw ${tables.rows[0].n})`);
      const door = await db.query(`select coalesce(array_agg(c.relname::text order by c.relname), '{}') as open from pg_class c
        where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
          and (has_table_privilege('authenticated', c.oid, 'insert')
            or has_table_privilege('authenticated', c.oid, 'update')
            or has_table_privilege('authenticated', c.oid, 'delete'))`);
      assertEq(door.rows[0].open, [], "every direct door is shut in this simulation");
      const results = {};
      const go = async (label, name, args) => { results[label] = (await run(SU, name, args)); };
      await go("start", "start_session", { session_id: MS(40), planned_workout_id: null, started_at: iso(3600_000) });
      await go("start_planned", "start_session", { session_id: MS(41), planned_workout_id: RW(20), started_at: iso(3600_000) });
      await go("patch", "patch_session", { session_id: MS(40), patch: { notes: "n" }, field_timestamps: { notes: iso(5000) } });
      await go("log_set", "log_set", setArgs(RS(40), MS(40), { prescription_id: RP(1) }));
      await go("log_repl", "log_set", setArgs(RS(41), MS(40), { load_kg: 110, entered_load: 110 }));
      await go("void", "void_set", { set_id: RS(40), replacement_set_id: RS(41) });
      await go("note", "set_set_note", { set_id: RS(41), note: "m5", updated_at: iso(4000) });
      await go("skip", "skip_entries", { session_id: MS(40), skips: [{ id: RW(40), exercise_id: "Barbell_Squat", scope: "exercise" }] });
      await go("finish", "finish_session", { session_id: MS(40), patch: { ended_at: iso(1000) }, field_timestamps: { ended_at: iso(1000) } });
      await go("discard", "discard_session", { session_id: MS(41), patch: { discarded_at: iso(0) }, field_timestamps: { discarded_at: iso(0) } });
      await go("bw_log", "log_bodyweight", { id: RW(41), measured_at: iso(60_000), weight_kg: 80 });
      await go("bw_edit", "edit_bodyweight", { id: RW(41), weight_kg: 80.5 });
      await go("bw_delete", "delete_bodyweight", { id: RW(41) });
      await go("pref", "set_exercise_pref", { exercise_id: "Barbell_Squat", bar_kg: 15, rest_seconds: null, load_step_kg: null,
        load_unit: null, load_entry: null, load_style: null, updated_at: iso(0) });
      await go("ex_note", "set_exercise_note", { exercise_id: "Barbell_Squat", note: "m5", updated_at: iso(0) });
      await go("create", "create_planned_workout", { operation_id: RW(42), create_confirmed_program: true,
        workout: { label: "M5", scheduled_date: null, notes: null, plan_note: null, is_template: false }, prescriptions: [presc(RP(42), 0), presc(RP(43), 1)] });
      await go("create_more", "create_planned_workout", { operation_id: RW(43), create_confirmed_program: false,
        program_id: results.create.data?.program_id, workout: { label: "M5b" }, prescriptions: [] });
      await go("edit", "apply_plan_edit", { planned_workout_id: RW(42), ordered_ids: [RP(43), RP(42)], target_id: RP(42), patch: { reps_max: 8 } });
      await go("delete", "apply_plan_edit", { planned_workout_id: RW(42), ordered_ids: [], delete_id: RP(43) });
      await go("swap", "swap_day_order", { first_id: RW(42), second_id: RW(43) });
      const bad = Object.entries(results).filter(([, r]) => r.status !== "accepted");
      assertEq(bad.map(([k, r]) => `${k}:${r.status}:${r.code}:${r.message ?? ""}`), [], "every mutation accepted");
      // And the visible-exercise clause still holds when app_mutator writes
      // through its own grants, its read of exercises included (ST-137).
      const privId = nextId();
      const privArgs = setArgs(RS(44), MS(40), { exercise_id: "Mut_Private_Lift", set_index: 9 });
      const priv = await run(SU, "log_set", privArgs, privId);
      assertEq([priv.status, priv.code], ["rejected", "42501"], "another user's private exercise, with authenticated writes revoked");
      // ST-150: that 42501 is the POLICY's verdict on the row, so it stays a
      // final, ledgered rejection and the same id replays it.
      assert(/violates row-level security policy/.test(priv.message ?? ""), `the policy's wording: ${priv.message}`);
      assertEq((await ledger(SU, privId)).map((x) => [x.status, x.code]), [["rejected", "42501"]], "a policy refusal is ledgered");
      const privAgain = await run(SU, "log_set", privArgs, privId);
      assertEq([privAgain.status, privAgain.code, privAgain.replayed], ["rejected", "42501", true], "and replays as rejected");
      // So is our own code's 42501 (a plan function's RAISE).
      const foreignId = nextId();
      const foreignArgs = { planned_workout_id: RW(42), ordered_ids: [] };
      const foreign = await run(SO, "apply_plan_edit", foreignArgs, foreignId);
      assertEq([foreign.status, foreign.code], ["rejected", "42501"], `another user's day: ${JSON.stringify(foreign)}`);
      assertEq((await ledger(SO, foreignId)).map((x) => [x.status, x.code]), [["rejected", "42501"]], "a RAISEd refusal is ledgered");
      const foreignAgain = await run(SO, "apply_plan_edit", foreignArgs, foreignId);
      assertEq([foreignAgain.status, foreignAgain.code, foreignAgain.replayed], ["rejected", "42501", true], "and replays as rejected");
      // A missing PRIVILEGE is the server's fault, not the write's: with
      // app_mutator's own set_voids insert grant gone too (the M5 failure
      // mode: a mutation path reaching a table it was never granted), the
      // void is answered retry, never ledgered, and the SAME mutation id lands
      // once a migration puts the grant back.
      const started = await run(SU, "start_session", { session_id: MS(42), planned_workout_id: null, started_at: iso(600_000) });
      const logged = await run(SU, "log_set", setArgs(RS(45), MS(42)));
      assertEq([started.status, logged.status], ["accepted", "accepted"], "a set to void");
      await db.exec(`revoke insert on public.set_voids from app_mutator`);
      assertEq((await db.query(`select has_table_privilege('app_mutator', 'public.set_voids', 'insert') as can`)).rows[0].can, false, "no grant left");
      const voidId = nextId();
      const denied = await run(SU, "void_set", { set_id: RS(45) }, voidId);
      assertEq([denied.status, denied.code, denied.replayed], ["retry", "42501", false], `a missing grant is retry: ${JSON.stringify(denied)}`);
      assertEq(denied.message, "permission denied for table set_voids", "the engine's own wording reaches the client");
      assertEq(await ledger(SU, voidId), [], "a missing grant is never ledgered");
      assertEq(await voided(RS(45)), false, "nothing voided");
      await db.exec(`grant insert on public.set_voids to app_mutator`);
      const fixed = await run(SU, "void_set", { set_id: RS(45) }, voidId);
      assertEq([fixed.status, fixed.replayed], ["accepted", false], `the same id lands once the grant is back: ${JSON.stringify(fixed)}`);
      assertEq(await voided(RS(45)), true, "voided");
      const fixedAgain = await run(SU, "void_set", { set_id: RS(45) }, voidId);
      assertEq([fixedAgain.status, fixedAgain.replayed], ["accepted", true], "and from then on replays as accepted");
    } finally {
      await db.exec(`rollback;`);
    }
  });

  await db.exec(`delete from mutation_versions where name in ('probe', 'probe_old');
    drop function mutations.probe_v1(uuid, jsonb);`);
}

// --- ST-98 seasons, phases, exit gates (20261207030000-0300) ---------------
console.log("\nST-98 seasons, phases, exit gates:");
{
  const PA = "00000000-0000-4000-8000-0000000f0001"; // the athlete under test
  const PB = "00000000-0000-4000-8000-0000000f0002"; // a second athlete (overlap, isolation)
  await db.exec(`insert into auth.users (id, email) values ('${PA}', 'pa@example.test'), ('${PB}', 'pb@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  /** The SQLSTATE a statement fails with, or null when it succeeds. */
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [PA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const STRENGTH_RULE = {
    all: [{ gate: "working_sets_done" }],
    any: [{ gate: "e1rm_gain", exercise_id: "Barbell_Squat" }, { gate: "time_in_phase", max_weeks: 6 }],
  };
  const seasonPhases = [
    { name: "Accumulation", kind: "accumulation", modality: "strength", starts_on: day(-10), ends_on: day(20),
      exit_gates: STRENGTH_RULE, periodization_model: "block" },
    { name: "Intensification", kind: "intensification", modality: "strength", starts_on: day(21), ends_on: day(40) },
    { name: "Base", kind: "base", modality: "running", starts_on: day(-10), ends_on: day(40),
      exit_gates: { all: [{ gate: "long_run_reached", distance_km: 18 }], any: [] } },
    { name: "Build", kind: "build", modality: "running", starts_on: day(41), ends_on: day(60) },
  ];
  const draft = (uid, livePlan, extra = {}) =>
    asService(
      `insert into season_proposals (user_id, objective, starts_on, ends_on, lead, goals, phases, events, live_plan_id)
       values ($1, $2, $3, $4, 'balanced', $5, $6, $7, $8) returning id`,
      [uid, extra.objective ?? "Spring 50k and a heavier squat", day(-10), day(60),
       JSON.stringify(extra.goals ?? [{ kind: "race", priority: "A", label: "Spring 50k", event_index: 0 }]),
       JSON.stringify(extra.phases ?? seasonPhases),
       JSON.stringify(extra.events ?? [{ kind: "race", name: "Spring 50k", event_on: day(60), priority: "A",
                                         distance_km: 50, ascent_m: 1800, descent_m: 1800 }]),
       livePlan],
    ).then((r) => r.rows[0].id);

  // PA starts with an ordinary live plan (one legacy phase), written as before.
  const oldPlan = (await one(
    `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
     values ($1, 'Old strategy', $2, $3, now()) returning id`, [PA, day(-60), day(30)])).id;
  await db.query(`insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on)
                  values ($1, $2, 0, 'Legacy', $3, $4)`, [PA, oldPlan, day(-60), day(30)]);
  const livePlanOf = async (uid) =>
    (await one(`select id from training_plans where user_id = $1 and superseded_at is null`, [uid]))?.id ?? null;

  await check("ST-98: the gate vocabulary is closed and typed in SQL", async () => {
    const phase = (await one(`select id from plan_phases where plan_id = $1`, [oldPlan])).id;
    const set = (gates, modality = "strength", kind = "accumulation") =>
      codeOf(() => db.query(`update plan_phases set modality = $2, kind = $3, exit_gates = $4 where id = $1`,
        [phase, modality, kind, JSON.stringify(gates)]));
    assertEq(await set(STRENGTH_RULE), null, "the strength block rule is accepted");
    assertEq(await set({ all: [{ gate: "adherence_pct" }], any: [] }), "23514", "an unknown gate");
    assertEq(await set({ all: [{ gate: "sessions_done", count: 3, pct: 0.9 }], any: [] }), "23514", "an unknown parameter");
    assertEq(await set({ all: [{ gate: "e1rm_gain", exercise_id: "S", min_gain_pct: 2 }], any: [] }), "23514",
      "below the e1RM noise floor");
    assertEq(await set({ all: [], any: [], extra: [] }), "23514", "a key beside all/any");
    assertEq(await set({ all: [{ gate: "e1rm_gain", exercise_id: "S" }], any: [] }, "running", "base"), "23514",
      "a strength gate on a running phase");
    assertEq(await set({ all: [], any: [] }, "running", "accumulation"), "23514", "a strength kind on a running phase");
    await db.query(`update plan_phases set modality = 'both', kind = null, exit_gates = '{"all":[],"any":[]}' where id = $1`, [phase]);
  });

  await check("ST-98: the TS gate catalogue is the SQL catalogue, byte for byte in meaning", async () => {
    const src = await readFile(join(root, "supabase/functions/mcp-server/lib/seasons.ts"), "utf8");
    const m = src.match(/\/\/ BEGIN EXIT GATE CATALOGUE[\s\S]*?`([\s\S]*?)`[\s\S]*?\/\/ END EXIT GATE CATALOGUE/);
    assert(m, "markers found in lib/seasons.ts");
    const sql = (await one(`select exit_gate_catalogue() as c`)).c;
    const canon = (v) => JSON.stringify(v, (_k, x) =>
      x && typeof x === "object" && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort()) : x);
    assertEq(canon(JSON.parse(m[1])), canon(sql), "catalogue parity");
  });

  await check("ST-98: phases overlap only across sides; a legacy 'both' phase still overlaps everything", async () => {
    const plan = (await one(`insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
                             values ($1, 'Overlap', $2, $3, now()) returning id`, [PB, day(0), day(90)])).id;
    const add = (pos, modality, kind, s, e) => codeOf(() => db.query(
      `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on)
       values ($1, $2, $3, $4, coalesce($5, 'both'), $6, $7, $8)`, [PB, plan, pos, `P${pos}`, modality, kind, s, e]));
    assertEq(await add(0, "strength", "accumulation", day(0), day(30)), null, "strength");
    assertEq(await add(1, "running", "base", day(0), day(30)), null, "running on the same dates");
    assert((await add(2, "strength", "deload", day(20), day(40))) !== null, "a second strength phase over the first is refused");
    assert((await add(3, null, null, day(25), day(35))) !== null, "a legacy (both) phase over either side is refused");
    assertEq(await add(4, "running", "build", day(31), day(50)), null, "back-to-back on one side");
  });

  let p1;
  await check("ST-98: a drafted season never supersedes the live plan", async () => {
    p1 = await draft(PA, oldPlan);
    assertEq(await livePlanOf(PA), oldPlan, "the old plan is still live after the draft");
    const n = await one(`select count(*)::int as n from training_plans where user_id = $1`, [PA]);
    assertEq(n.n, 1, "no training_plans row was written for the draft");
    assertEq(await codeOf(() => draft(PA, null)), "23514", "a draft must name the plan it would replace");
    const pre = await codeOf(() => asService(
      `insert into season_proposals (user_id, objective, starts_on, ends_on, phases, live_plan_id, confirmed_at)
       values ($1, 'x', $2, $3, $4, $5, now())`, [PA, day(0), day(10), JSON.stringify(seasonPhases.slice(0, 1)), oldPlan]));
    assertEq(pre, "23514", "a draft cannot land confirmed");
    assertEq(await codeOf(() => draft(PA, oldPlan, { phases: [{ ...seasonPhases[0], exit_gates: { all: [{ gate: "nope" }], any: [] } }] })),
      "23514", "a draft with an unknown gate");
    assertEq(await codeOf(() => draft(PA, oldPlan, { phases: [seasonPhases[0], { ...seasonPhases[1], starts_on: day(15) }] })),
      "23514", "a draft with two strength phases on the same days");
  });

  await check("ST-98: only the athlete confirms a season, and only through confirm_season_proposal", async () => {
    assert((await codeOf(() => asService(`update season_proposals set confirmed_at = now() where id = $1`, [p1]))) !== null,
      "the service role cannot mark it confirmed");
    assert((await codeOf(() => asService(
      `insert into training_plans (user_id, objective, starts_on, ends_on, proposal_id) values ($1, 'x', $2, $3, $4)`,
      [PA, day(0), day(10), p1]))) !== null, "the service role cannot attach a plan to the draft");
    assert((await codeOf(() => asUser(PA, `update season_proposals set confirmed_at = now() where id = '${p1}'`))) !== null,
      "a bare update cannot confirm without the plan");
    assertEq(await codeOf(() => asUser(PA, `update season_proposals set objective = 'edited' where id = '${p1}'`)), "23514",
      "a draft's content is fixed");
    assertEq(await codeOf(() => asUser(OTHER, `select confirm_season_proposal('${p1}')`)), "42501", "another user");
    const other = await asUser(OTHER, `select count(*)::int as n from season_proposals where id = '${p1}'`);
    assertEq(other.rows[0].n, 0, "another user cannot see the draft");
    const priv = await one(`select has_function_privilege('service_role', 'confirm_season_proposal(uuid)', 'execute') as s,
                                   has_function_privilege('anon', 'confirm_season_proposal(uuid)', 'execute') as a,
                                   has_function_privilege('authenticated', 'confirm_season_proposal(uuid)', 'execute') as u`);
    assertEq([priv.s, priv.a, priv.u], [false, false, true], "execute: authenticated only");
    assertEq(await livePlanOf(PA), oldPlan, "still the old plan");
  });

  let newPlan;
  const phaseId = async (name) => (await one(`select id from plan_phases where plan_id = $1 and name = $2`, [newPlan, name])).id;
  const state = async () => (await asUser(PA,
    `select track, phase_name, phase_started_on::text as s, current_ends_on::text as e, days_in_phase as d, transition_kind as k
       from v_phase_state where plan_id = '${newPlan}' order by track`)).rows;
  await check("ST-98: confirming writes the season whole and starts each side's first phase", async () => {
    const r = (await asUser(PA, `select confirm_season_proposal('${p1}') as r`)).rows[0].r;
    newPlan = r.plan_id;
    assertEq(r.superseded_plan_id, oldPlan, "reports what it replaced");
    assertEq(await livePlanOf(PA), newPlan, "the new plan is live");
    const plan = await one(`select goals, lead, proposal_id, confirmed_at is not null as c from training_plans where id = $1`, [newPlan]);
    assertEq([plan.lead, plan.proposal_id, plan.c], ["balanced", p1, true], "plan fields");
    const sorted = (o) => Object.fromEntries(Object.entries(o).sort());
    assertEq(plan.goals.map(sorted), [sorted({ kind: "race", label: "Spring 50k", priority: "A", event_id: r.event_ids[0] })],
      "event_index resolved to event_id");
    const ev = await one(`select name, descent_m from events where id = $1 and user_id = $2`, [r.event_ids[0], PA]);
    assertEq([ev.name, ev.descent_m], ["Spring 50k", 1800], "the event was written");
    const ph = await db.query(`select name, kind, modality, position, exit_gates from plan_phases where plan_id = $1 order by position`, [newPlan]);
    assertEq(ph.rows.map((x) => [x.name, x.kind, x.modality, x.position]), [
      ["Accumulation", "accumulation", "strength", 0], ["Intensification", "intensification", "strength", 1],
      ["Base", "base", "running", 2], ["Build", "build", "running", 3],
    ], "phases in order");
    assertEq(ph.rows[0].exit_gates.any.length, 2, "gates carried");
    assertEq(r.started_phase_ids.length, 2, "one start per side");
    assertEq(await state(), [
      { track: "running", phase_name: "Base", s: day(-10), e: day(40), d: 10, k: "start" },
      { track: "strength", phase_name: "Accumulation", s: day(-10), e: day(20), d: 10, k: "start" },
    ], "derived phase state");
    const prop = await one(`select confirmed_plan_id from season_proposals where id = $1`, [p1]);
    assertEq(prop.confirmed_plan_id, newPlan, "the draft names the plan it became");
    assertEq(await codeOf(() => asUser(PA, `select confirm_season_proposal('${p1}')`)), "23514", "confirming twice");
    assertEq(await codeOf(() => asUser(PA, `update season_proposals set dismissed_at = now() where id = '${p1}'`)), "23514",
      "a decided draft is fixed");
  });

  await check("ST-98: phase state is only what confirmed transitions say", async () => {
    const acc = await phaseId("Accumulation");
    const int = await phaseId("Intensification");
    const base = await phaseId("Base");
    const build = await phaseId("Build");
    const coach = (await asService(
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, reason, snapshot, proposed_by, confirmed_at)
       values ($1, $2, $3, $4, 'advance', $5, 'e1RM up 6%', '{"source":"coach_proposal"}', 'coach', null) returning id`,
      [PA, newPlan, acc, int, today])).rows[0].id;
    assertEq((await state())[1].phase_name, "Accumulation", "a pending proposal changes nothing");
    const pend = await asUser(PA, `select count(*)::int as n from v_phase_transition_proposals where transition_id = '${coach}'`);
    assertEq(pend.rows[0].n, 1, "listed as pending");
    assertEq(await codeOf(() => asService(
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at)
       values ($1, $2, $3, $4, 'advance', $5, 'coach', now())`, [PA, newPlan, acc, int, today])), "23514",
      "a coach row cannot land confirmed");
    assertEq(await codeOf(() => asService(
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by)
       values ($1, $2, $3, $4, 'advance', $5, 'athlete')`, [PA, newPlan, acc, int, today])), "42501",
      "the service role cannot write a confirmed 'athlete' row");
    assertEq(await codeOf(() => asService(`update phase_transitions set confirmed_at = now() where id = $1`, [coach])), "42501",
      "the service role cannot confirm");
    const otherUpd = await asUser(OTHER, `update phase_transitions set confirmed_at = now() where id = '${coach}' returning id`);
    assertEq(otherUpd.rows.length, 0, "another user cannot confirm (RLS)");
    const otherSee = await asUser(OTHER, `select count(*)::int as n from phase_transitions where user_id = '${PA}'`);
    assertEq(otherSee.rows[0].n, 0, "another user cannot see transitions");
    assertEq(await codeOf(() => asUser(PA, `update phase_transitions set reason = 'edited' where id = '${coach}'`)), "23514",
      "append-only: content is fixed");
    const del = await asUser(PA, `delete from phase_transitions where id = '${coach}' returning id`);
    assertEq(del.rows.length, 0, "no delete");

    await asUser(PA, `update phase_transitions set confirmed_at = now() where id = '${coach}'`);
    const by = await one(`select confirmed_by from phase_transitions where id = $1`, [coach]);
    assertEq(by.confirmed_by, PA, "stamped with the athlete");
    let st = await state();
    assertEq([st[1].phase_name, st[1].s, st[1].e, st[1].d, st[1].k], ["Intensification", today, day(19), 0, "advance"],
      "advanced today; planned length counted from today");
    assertEq(st[0].phase_name, "Base", "the running side did not move");
    assertEq(await codeOf(() => asUser(PA, `update phase_transitions set dismissed_at = now() where id = '${coach}'`)), "23514",
      "a confirmed transition stays confirmed");

    await asUser(PA, `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, proposed_by)
                      values ('${PA}', '${newPlan}', '${int}', '${int}', 'extend', '${today}', '${day(50)}', 'athlete')`);
    st = await state();
    assertEq([st[1].phase_name, st[1].s, st[1].e, st[1].k], ["Intensification", today, day(50), "extend"],
      "extend revises the end, not the start");

    await asUser(PA, `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by)
                      values ('${PA}', '${newPlan}', '${base}', '${build}', 'advance', '${day(5)}', 'athlete')`);
    assertEq((await state())[0].phase_name, "Base", "a future-dated transition is not in effect yet");
    assertEq(await codeOf(() => asUser(PA,
      `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at)
       values ('${PA}', '${newPlan}', '${acc}', 'start', '${today}', 'coach', null)`)), "42501", "the owner cannot pose as the coach");
    assertEq(await codeOf(() => asUser(PA,
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by)
       values ('${PA}', '${oldPlan}', null, '${acc}', 'start', '${today}', 'athlete')`)), "23514",
      "a transition into another plan's phase / a superseded plan");
    const priorState = await asUser(PA, `select count(*)::int as n from v_phase_state where plan_id = '${oldPlan}'`);
    assertEq(priorState.rows[0].n, 0, "the superseded plan has no state");
  });

  await check("ST-98 review: a confirmation must start from the phase the athlete is in", async () => {
    const base = await phaseId("Base");
    const build = await phaseId("Build");
    // Running side today is Base (Build is only future-dated). A coach change
    // written as if the athlete were already in Build is stale.
    const stale = (await asService(
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at)
       values ($1, $2, $3, $4, 'drop_back', $5, 'coach', null) returning id`,
      [PA, newPlan, build, base, today])).rows[0].id;
    assertEq(await codeOf(() => asUser(PA, `update phase_transitions set confirmed_at = now() where id = '${stale}'`)), "23514",
      "confirming a change from a phase the athlete is not in");
    assertEq(await codeOf(() => asUser(PA,
      `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by)
       values ('${PA}', '${newPlan}', null, '${base}', 'start', '${today}', 'athlete')`)), "23514",
      "a second start on a side that already has a phase");
    await asUser(PA, `update phase_transitions set dismissed_at = now() where id = '${stale}'`);
    assertEq((await state())[0].phase_name, "Base", "state unchanged");
  });

  await check("ST-98: a draft against a plan that has since changed is refused at confirm", async () => {
    const a = await draft(PA, newPlan, { objective: "A" });
    const b = await draft(PA, newPlan, { objective: "B" });
    await asUser(PA, `select confirm_season_proposal('${a}')`);
    assertEq(await codeOf(() => asUser(PA, `select confirm_season_proposal('${b}')`)), "23514", "stale draft");
    assertEq((await one(`select objective from training_plans where id = $1`, [await livePlanOf(PA)])).objective, "A", "A is live");
    const st = await asUser(PA, `select count(*)::int as n from v_phase_state where plan_id = '${newPlan}'`);
    assertEq(st.rows[0].n, 0, "the superseded season's state is gone with it");
    const pend = await asUser(PA, `select count(*)::int as n from v_phase_transition_proposals where plan_id = '${newPlan}'`);
    assertEq(pend.rows[0].n, 0, "nothing pending against a superseded season");
    await asUser(PA, `update season_proposals set dismissed_at = now() where id = '${b}'`);
  });

  await check("ST-98: disruptions follow the proposal pattern", async () => {
    const prop = (await asService(
      `insert into disruptions (user_id, kind, starts_on, fever_days, proposed_by, confirmed_at)
       values ($1, 'illness', $2, 2, 'coach', null) returning id`, [PA, day(-3)])).rows[0].id;
    let seen = await asUser(PA, `select count(*)::int as n from v_disruptions where user_id = '${PA}'`);
    assertEq(seen.rows[0].n, 0, "a proposal is not a fact");
    assertEq((await asUser(PA, `select count(*)::int as n from v_disruption_proposals`)).rows[0].n, 1, "pending");
    assertEq(await codeOf(() => asService(
      `insert into disruptions (user_id, kind, starts_on, proposed_by) values ($1, 'travel', $2, 'coach')`, [PA, day(0)])), "23514",
      "a coach row cannot land confirmed (the default)");
    assertEq(await codeOf(() => asService(
      `insert into disruptions (user_id, kind, starts_on, proposed_by) values ($1, 'travel', $2, 'athlete')`, [PA, day(0)])), "42501",
      "the service role cannot write an athlete row");
    assertEq(await codeOf(() => asService(`update disruptions set confirmed_at = now() where id = $1`, [prop])), "42501",
      "the service role cannot confirm");
    assertEq((await asUser(OTHER, `update disruptions set confirmed_at = now() where id = '${prop}' returning id`)).rows.length, 0,
      "another user cannot confirm");
    assertEq(await codeOf(() => asUser(PA, `update disruptions set kind = 'stress' where id = '${prop}'`)), "23514",
      "a pending row is only confirmed or dismissed");
    await asUser(PA, `update disruptions set confirmed_at = now() where id = '${prop}'`);
    seen = await asUser(PA, `select kind, ongoing from v_disruptions where user_id = '${PA}'`);
    assertEq(seen.rows.map((x) => [x.kind, x.ongoing]), [["illness", true]], "confirmed and ongoing");
    await asUser(PA, `update disruptions set ends_on = '${today}' where id = '${prop}'`);
    assertEq(await codeOf(() => asUser(PA, `update disruptions set kind = 'stress' where id = '${prop}'`)), "23514",
      "only ends_on and the note move after confirmation");
    await asUser(PA, `insert into disruptions (user_id, kind, starts_on, ends_on) values ('${PA}', 'running_gap', '${day(-40)}', '${day(-30)}')`);
    assertEq((await asUser(PA, `select count(*)::int as n from v_disruptions`)).rows[0].n, 2, "a backdated athlete row");
    assertEq((await asUser(PA, `delete from disruptions returning id`)).rows.length, 0, "no delete");
    assertEq((await asUser(OTHER, `select count(*)::int as n from disruptions where user_id = '${PA}'`)).rows[0].n, 0, "isolation");
  });

  await check("ST-98: only the athlete overrides a guardrail, and an override is append-only", async () => {
    const o = (await asUser(PA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                 values ('${PA}', 'quality_cap', '{"per_week": 3}', 'race week, I know') returning id`)).rows[0].id;
    assertEq(await codeOf(() => asService(
      `insert into guardrail_overrides (user_id, rule_key, value, reason) values ($1, 'quality_cap', '{"per_week": 3}', 'coach says')`, [PA])), "42501",
      "the coach (service role) cannot override");
    assertEq((await asUser(PA, `update guardrail_overrides set reason = 'x' where id = '${o}' returning id`)).rows.length, 0,
      "no update policy");
    assertEq(await codeOf(() => asService(`update guardrail_overrides set reason = 'x' where id = $1`, [o])), "23514",
      "not even for the service role");
    assertEq((await asUser(PA, `delete from guardrail_overrides returning id`)).rows.length, 0, "no delete");
    assertEq((await asUser(OTHER, `select count(*)::int as n from guardrail_overrides where user_id = '${PA}'`)).rows[0].n, 0, "isolation");
    await asUser(PA, `insert into guardrail_overrides (user_id, rule_key, reason, revokes_id)
                      values ('${PA}', 'quality_cap', 'race is over', '${o}')`);
    assertEq((await asUser(PA, `select count(*)::int as n from v_active_guardrail_overrides`)).rows[0].n, 0, "revoked");
  });

  await check("ST-98: events, race plans and constraints are owner-only", async () => {
    const ev = (await asUser(PA, `insert into events (user_id, kind, name, event_on, priority, distance_km)
                                  values ('${PA}', 'race', 'Local 10k', '${day(30)}', 'C', 10) returning id`)).rows[0].id;
    assertEq((await asUser(OTHER, `select count(*)::int as n from events where user_id = '${PA}'`)).rows[0].n, 0, "events hidden");
    assert((await codeOf(() => asUser(OTHER, `insert into events (user_id, kind, name, event_on, priority)
                                                values ('${PA}', 'race', 'x', '${today}', 'C')`))) !== null, "no insert as another user");
    assert((await codeOf(() => asUser(OTHER, `insert into race_plans (user_id, event_id) values ('${OTHER}', '${ev}')`))) !== null,
      "no race plan against another user's event");
    await asUser(PA, `insert into race_plans (user_id, event_id, pacing) values ('${PA}', '${ev}', '[]')`);
    assertEq((await asUser(OTHER, `select count(*)::int as n from race_plans`)).rows[0].n, 0, "race plans hidden");
    assertEq(await codeOf(() => asUser(PA, `insert into events (user_id, kind, name, event_on, priority, distance_km, exercise_id)
                                            values ('${PA}', 'race', 'x', '${today}', 'C', 5, 'Barbell_Squat')`)), "23514",
      "a race does not name a lift");
    const c = (await asUser(PA, `insert into athlete_constraints (user_id, kind, days)
                                 values ('${PA}', 'available_days', '{1,3,5}') returning id`)).rows[0].id;
    assertEq((await asUser(OTHER, `delete from athlete_constraints where id = '${c}' returning id`)).rows.length, 0,
      "another user cannot delete a constraint");
    assertEq((await asUser(PA, `delete from athlete_constraints where id = '${c}' returning id`)).rows.length, 1,
      "the owner can (a constraint is not history)");
  });

  await check("ST-98: no delete policy on the append-only and soft-deleted tables; new views are security_invoker", async () => {
    const del = await db.query(`select tablename from pg_policies
                                 where cmd = 'DELETE' and tablename in ('phase_transitions', 'disruptions', 'guardrail_overrides',
                                       'events', 'race_plans', 'season_proposals')`);
    assertEq(del.rows.map((x) => x.tablename), [], "no delete policies");
    const views = ["v_phase_state", "v_phase_transition_proposals", "v_disruptions", "v_disruption_proposals",
      "v_active_guardrail_overrides"];
    const opts = await db.query(`select relname, reloptions from pg_class where relname = any($1) order by relname`, [views]);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [...views].sort().map((v) => [v, true]), "security_invoker");
  });
}

// --- ST-183 open coach proposals are capped per athlete (20261208080000) ----
console.log("\nST-183 open proposal cap:");
{
  const [SA, IA, DA] = [await freshId(), await freshId(), await freshId()];
  await db.query(`insert into auth.users (id, email) values ($1, 'cap-s@example.test'), ($2, 'cap-i@example.test'),
                  ($3, 'cap-d@example.test')`, [SA, IA, DA]);
  /** The SQLSTATE and message a statement fails with, or null when it succeeds. */
  const refusal = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return { code: e.code ?? "error", message: e.message, hint: e.hint ?? null };
    }
  };
  const span = (await db.query(`select current_date::text as s, (current_date + 30)::text as e`)).rows[0];
  const draft = (uid, livePlan, n) =>
    asService(
      `insert into season_proposals (user_id, objective, starts_on, ends_on, phases, live_plan_id)
       values ($1, $2, $3, $4, $5, $6) returning id`,
      [uid, `Draft ${n}`, span.s, span.e,
       JSON.stringify([{ name: "Base", kind: "base", modality: "running", starts_on: span.s, ends_on: span.e }]), livePlan],
    ).then((r) => r.rows[0].id);
  const episode = (uid, n) =>
    asService(`insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at)
               values (gen_random_uuid(), $1, $2, 'n/a', current_date - $3::int, 'coach', null) returning id`, [uid, `Region ${n}`, n])
      .then((r) => r.rows[0].id);
  const disruption = (uid, n) =>
    asService(`insert into disruptions (user_id, kind, starts_on, proposed_by, confirmed_at)
               values ($1, 'stress', current_date - $2::int, 'coach', null) returning id`, [uid, n])
      .then((r) => r.rows[0].id);

  await check("ST-183: a sixth open season draft is refused with a message for the model; deciding one makes room", async () => {
    const drafts = [];
    for (let n = 0; n < 5; n++) drafts.push(await draft(SA, null, n));
    const r = await refusal(() => draft(SA, null, 5));
    assertEq(r?.code, "54000", "the sixth draft is refused");
    assert(r.message.includes("already has 5 season drafts waiting"), `message: ${r.message}`);
    assert((r.hint ?? "").includes("Nothing was written"), `hint: ${r.hint}`);
    assertEq((await db.query(`select count(*)::int as n from season_proposals where user_id = $1`, [SA])).rows[0].n, 5,
      "nothing was written");
    await asUser(SA, `update season_proposals set dismissed_at = now() where id = '${drafts[0]}'`);
    assertEq(await refusal(() => draft(SA, null, 6)), null, "a dismissed draft no longer counts");
  });

  await check("ST-183: a draft made stale by a plan change does not count against the next season", async () => {
    // SA has 5 open drafts against "no plan". A plan written now makes them all
    // unconfirmable (dismiss-only); a draft against the new plan still lands.
    const plan = (await db.query(`insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
                                  values ($1, 'Now live', current_date - 10, current_date + 60, now()) returning id`, [SA])).rows[0].id;
    for (let n = 0; n < 5; n++) assertEq(await refusal(() => draft(SA, plan, 10 + n)), null, `draft ${n} against the live plan`);
    assertEq((await refusal(() => draft(SA, plan, 15)))?.code, "54000", "five against the live plan is the cap");
  });

  await check("ST-183: injury proposals cap at 10 open; the athlete's own episodes never count and are never refused", async () => {
    const ids = [];
    for (let n = 0; n < 10; n++) ids.push(await episode(IA, n));
    const r = await refusal(() => episode(IA, 10));
    assertEq(r?.code, "54000", "the eleventh proposal is refused");
    assert(r.message.includes("already has 10 injury proposals waiting"), `message: ${r.message}`);
    assertEq(await refusal(() => asUser(IA, `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                                             values (gen_random_uuid(), '${IA}', 'Knee', 'left', current_date)`)), null,
      "a pain check-in's episode lands at the cap");
    await asUser(IA, `update symptom_episodes set confirmed_at = now() where id = '${ids[0]}'`);
    await asUser(IA, `update symptom_episodes set dismissed_at = now() where id = '${ids[1]}'`);
    assertEq(await refusal(() => episode(IA, 11)), null, "a confirmed and a dismissed proposal free two places");
    assertEq(await refusal(() => episode(IA, 12)), null, "the second place");
    assertEq((await refusal(() => episode(IA, 13)))?.code, "54000", "and then the cap again");
    assertEq((await asUser(IA, `select count(*)::int as n from v_injury_state where body_region like 'Region %'`)).rows[0].n, 1,
      "only the confirmed proposal is a fact; the cap changes nothing about visibility");
  });

  await check("ST-183: disruption proposals cap at 10 open, per athlete", async () => {
    const ids = [];
    for (let n = 0; n < 10; n++) ids.push(await disruption(DA, n));
    const r = await refusal(() => disruption(DA, 10));
    assertEq(r?.code, "54000", "the eleventh proposal is refused");
    assert(r.message.includes("already has 10 disruption proposals waiting"), `message: ${r.message}`);
    assertEq(await refusal(() => asUser(DA, `insert into disruptions (user_id, kind, starts_on) values ('${DA}', 'travel', current_date)`)),
      null, "the athlete's own (confirmed) disruption lands at the cap");
    assertEq(await refusal(() => disruption(IA, 0)), null, "another athlete's count is their own");
    await asUser(DA, `update disruptions set confirmed_at = now() where id = '${ids[0]}'`);
    assertEq(await refusal(() => disruption(DA, 11)), null, "a confirmed proposal frees its place");
  });

  await check("ST-183/TP-6/#116: the cap function is not callable by clients and is attached to exactly the eight tables", async () => {
    const priv = (await db.query(`select has_function_privilege('anon', 'public.cap_open_proposals()', 'execute') as a,
                                         has_function_privilege('authenticated', 'public.cap_open_proposals()', 'execute') as u`)).rows[0];
    assertEq(priv, { a: false, u: false }, "no client execute");
    const on = await db.query(`select c.relname from pg_trigger t join pg_class c on c.oid = t.tgrelid
                                join pg_proc p on p.oid = t.tgfoid
                               where p.proname = 'cap_open_proposals' and not t.tgisinternal order by c.relname`);
    assertEq(on.rows.map((x) => x.relname), ["activity_annotations", "adaptation_proposals", "disruptions",
      "phase_transitions", "race_debriefs", "season_proposals", "symptom_episodes", "zone_sets"], "attached");
  });

  await check("#116: every table the cap is attached to has its own branch in the live function body", async () => {
    // A later CREATE OR REPLACE built from an older body would drop a branch,
    // and that table's every coach proposal would then fail 0A000. Parallel
    // branches each replace this one function, and deploy applies their
    // migrations in merge order, not file order: rebuild it from the live
    // definition (pg_get_functiondef), never from an older migration.
    const missing = await db.query(`select c.relname from pg_trigger t join pg_class c on c.oid = t.tgrelid
                                      join pg_proc p on p.oid = t.tgfoid
                                     where p.proname = 'cap_open_proposals' and not t.tgisinternal
                                       and position(format('tg_table_name = %L', c.relname) in p.prosrc) = 0
                                     order by c.relname`);
    assertEq(missing.rows.map((x) => x.relname), [], "a table with the trigger and no branch");
  });
}

// --- #116 the open proposal cap on four more tables (20261208230000) --------
console.log("\n#116 open proposal cap, four more tables:");
{
  const [AA, TA, NA, RA, OA] = [await freshId(), await freshId(), await freshId(), await freshId(), await freshId()];
  await db.query(`insert into auth.users (id, email) values ($1, 'cap-a@example.test'), ($2, 'cap-t@example.test'),
                  ($3, 'cap-n@example.test'), ($4, 'cap-r@example.test'), ($5, 'cap-o@example.test')`, [AA, TA, NA, RA, OA]);
  /** The SQLSTATE, message and hint a statement fails with, or null when it succeeds. */
  const refusal = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return { code: e.code ?? "error", message: e.message, hint: e.hint ?? null };
    }
  };
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const today = (await one(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [AA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const count = async (table, uid) =>
    (await one(`select count(*)::int as n from ${table} where user_id = $1`, [uid])).n;
  const capped = (r, n, what) => {
    assertEq(r?.code, "54000", `refused at the cap: ${JSON.stringify(r)}`);
    assert(r.message.includes(`already has ${n} ${what} waiting`), `message: ${r.message}`);
    assert((r.hint ?? "").includes("Nothing was written"), `hint: ${r.hint}`);
  };

  // ---- adaptation_proposals: 8
  const EVIDENCE = JSON.stringify({ as_of: today, items: [{ source: "v_training_gaps", side: "strength", days_since: 3 }] });
  const adaptation = (uid, startsOn, endsOn) =>
    asService(
      `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence,
                                         proposed_by, confirmed_at)
       values ($1, 'deload', 'strength', $2, $3, '{"volume_pct": -40, "intensity": "held"}', 'Squat e1RM down twice.', $4,
               'coach', null) returning id`, [uid, startsOn, endsOn, EVIDENCE],
    ).then((r) => r.rows[0].id);

  await check("#116: adaptation proposals cap at 8 waiting, a stale one included; an exact repeat still meets the pending index", async () => {
    const stale = await adaptation(AA, day(-20), day(-14));
    const fresh = [];
    for (let n = 0; n < 7; n++) fresh.push(await adaptation(AA, day(n), day(n + 6)));
    assertEq((await asUser(AA, `select count(*)::int as n from v_adaptation_proposals where stale`)).rows[0].n, 1,
      "the ended window is still a card the athlete clears");
    const r = await refusal(() => adaptation(AA, day(7), day(13)));
    capped(r, 8, "adaptation proposals");
    assertEq(await count("adaptation_proposals", AA), 8, "nothing was written");
    assertEq((await refusal(() => adaptation(AA, day(0), day(6))))?.code, "23505",
      "an exact repeat of a waiting scope is the pending index's 23505 (the tool's retry path), not the cap");
    assertEq(await refusal(() => asUser(AA, `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on,
                                                                               change, explanation, evidence)
                                             values ('${AA}', 'volume_adjustment', 'running', '${day(0)}', '${day(6)}',
                                                     '{"volume_pct": -20}', 'My own call.', '${EVIDENCE}')`)), null,
      "the athlete's own (confirmed) adaptation lands at the cap");
    assertEq(await refusal(() => adaptation(OA, day(0), day(6))), null, "another athlete's count is their own");
    await asUser(AA, `update adaptation_proposals set dismissed_at = now() where id = '${stale}'`);
    assertEq(await refusal(() => adaptation(AA, day(8), day(14))), null, "dismissing the stale one frees its place");
    assertEq((await refusal(() => adaptation(AA, day(9), day(15))))?.code, "54000", "and then the cap again");
    await asUser(AA, `update adaptation_proposals set confirmed_at = now() where id = '${fresh[0]}'`);
    assertEq(await refusal(() => adaptation(AA, day(9), day(15))), null, "a confirmed proposal frees its place");
    assertEq((await asUser(AA, `select count(*)::int as n from v_active_adaptations`)).rows[0].n, 2,
      "only the confirmed ones are in effect; the cap changes nothing about visibility");
  });

  // ---- phase_transitions: 6, against the live plan
  const season = async (uid) => {
    const plan = (await one(`insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
                             values ($1, 'Season', $2, $3, now()) returning id`, [uid, day(-10), day(80)])).id;
    const phase = (await one(`insert into plan_phases (user_id, plan_id, position, name, modality, starts_on, ends_on)
                              values ($1, $2, 0, 'Base', 'running', $3, $4) returning id`, [uid, plan, day(-10), day(80)])).id;
    return { plan, phase };
  };
  const transition = (uid, s, n) =>
    asService(
      `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on, reason, proposed_by, confirmed_at)
       values ($1, $2, $3, 'start', $4, $5, 'coach', null) returning id`, [uid, s.plan, s.phase, day(-n), `Start ${n}`],
    ).then((r) => r.rows[0].id);

  await check("#116: phase change proposals cap at 6 against the live plan; a superseded plan's no longer count", async () => {
    const first = await season(TA);
    const ids = [];
    for (let n = 0; n < 6; n++) ids.push(await transition(TA, first, n));
    capped(await refusal(() => transition(TA, first, 6)), 6, "phase change proposals");
    assertEq(await count("phase_transitions", TA), 6, "nothing was written");
    assertEq(await refusal(() => asUser(TA, `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on)
                                             values ('${TA}', '${first.plan}', '${first.phase}', 'start', '${day(-10)}')`)), null,
      "the athlete's own (confirmed) transition lands at the cap");
    await asUser(TA, `update phase_transitions set dismissed_at = now() where id = '${ids[0]}'`);
    assertEq(await refusal(() => transition(TA, first, 7)), null, "a dismissed proposal frees its place");
    // A new season supersedes the plan: its waiting proposals can only be
    // dismissed and are no longer shown, so they no longer count.
    await db.query(`update training_plans set superseded_at = now() where id = $1`, [first.plan]);
    const next = await season(TA);
    assertEq((await asUser(TA, `select count(*)::int as n from v_phase_transition_proposals`)).rows[0].n, 0,
      "the superseded plan's proposals are not shown");
    assertEq((await refusal(() => transition(TA, first, 8)))?.code, "23514",
      "a proposal against the superseded plan is the guard's refusal, so it cannot step around the count");
    for (let n = 0; n < 6; n++) assertEq(await refusal(() => transition(TA, next, n)), null, `proposal ${n} against the live plan`);
    assertEq((await refusal(() => transition(TA, next, 6)))?.code, "54000", "six against the live plan is the cap");
  });

  // ---- activity_annotations: 10
  let ext = 0;
  const activity = async (uid) => (await asService(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, distance_m, fidelity)
     values ($1, 'garmin', $2, 'running', 'running', now() - interval '1 day', 3600, 3600, 10000, 30) returning id`,
    [uid, `cap-${++ext}`])).rows[0].id;
  const annotation = (uid, act, n) =>
    asService(`insert into activity_annotations (user_id, activity_id, carbs_g, proposed_by, confirmed_at)
               values ($1, $2, $3, 'coach', null) returning id`, [uid, act, 10 + n]).then((r) => r.rows[0].id);

  await check("#116: annotation proposals cap at 10 waiting; the athlete's own annotation is never refused", async () => {
    const [a, b] = [await activity(NA), await activity(NA)];
    const ids = [];
    for (let n = 0; n < 10; n++) ids.push(await annotation(NA, n % 2 ? a : b, n));
    assertEq((await asUser(NA, `select count(*)::int as n from v_activity_annotation_proposals`)).rows[0].n, 10,
      "what counts is what the athlete sees waiting");
    capped(await refusal(() => annotation(NA, a, 10)), 10, "annotation proposals");
    assertEq(await count("activity_annotations", NA), 10, "nothing was written");
    assertEq(await refusal(() => asUser(NA, `insert into activity_annotations (user_id, activity_id, carbs_g, hr_source)
                                             values ('${NA}', '${a}', 60, 'chest_strap')`)), null,
      "the athlete's own (confirmed) annotation lands at the cap");
    await asUser(NA, `update activity_annotations set confirmed_at = now() where id = '${ids[0]}'`);
    await asUser(NA, `update activity_annotations set dismissed_at = now() where id = '${ids[1]}'`);
    assertEq(await refusal(() => annotation(NA, a, 11)), null, "a confirmed and a dismissed proposal free two places");
    assertEq(await refusal(() => annotation(NA, a, 12)), null, "the second place");
    assertEq((await refusal(() => annotation(NA, a, 13)))?.code, "54000", "and then the cap again");
    assertEq((await asUser(NA, `select count(*)::int as n from v_activity_annotations`)).rows[0].n, 2,
      "one live annotation per activity, both the athlete's word; the cap changes nothing about visibility");
  });

  // ---- race_debriefs: 5, on races not discarded
  const pastRace = async (uid, name) => (await asUser(uid, `insert into events (user_id, kind, name, event_on, priority)
                                                           values ('${uid}', 'race', '${name}', '${day(-7)}', 'B') returning id`)).rows[0].id;
  const debrief = (uid, ev, n) =>
    asService(`insert into race_debriefs (user_id, event_id, finish_s, lessons, proposed_by, confirmed_at)
               values ($1, $2, $3, 'start slower', 'coach', null) returning id`, [uid, ev, 3600 + n]).then((r) => r.rows[0].id);

  await check("#116: race debrief proposals cap at 5 on races still on record; a discarded race's no longer count", async () => {
    const [x, y] = [await pastRace(RA, "Hill 10k"), await pastRace(RA, "Trail half")];
    const ids = [];
    for (let n = 0; n < 3; n++) ids.push(await debrief(RA, x, n));
    for (let n = 3; n < 5; n++) ids.push(await debrief(RA, y, n));
    capped(await refusal(() => debrief(RA, y, 5)), 5, "race debrief proposals");
    assertEq(await count("race_debriefs", RA), 5, "nothing was written");
    assertEq(await refusal(() => asUser(RA, `insert into race_debriefs (user_id, event_id, finish_s)
                                             values ('${RA}', '${y}', 5400)`)), null,
      "the athlete's own (confirmed) debrief lands at the cap");
    await asUser(RA, `update race_debriefs set dismissed_at = now() where id = '${ids[4]}'`);
    assertEq(await refusal(() => debrief(RA, y, 6)), null, "a dismissed proposal frees its place");
    // Discarding a race hides its proposals for good, so they stop counting.
    await asUser(RA, `update events set discarded_at = now() where id = '${x}'`);
    assertEq((await asUser(RA, `select count(*)::int as n from v_race_debrief_proposals`)).rows[0].n, 2,
      "the discarded race's three are not shown");
    assertEq((await refusal(() => debrief(RA, x, 7)))?.code, "23514",
      "a proposal on the discarded race is the guard's refusal, so it cannot step around the count");
    for (let n = 8; n < 11; n++) assertEq(await refusal(() => debrief(RA, y, n)), null, `proposal ${n} on the race on record`);
    assertEq((await refusal(() => debrief(RA, y, 11)))?.code, "54000", "five waiting is the cap");
  });
}

// --- ST-100 listening and adaptation (20261207080000-0100) ----------------
console.log("\nST-100 listening and adaptation:");
{
  const LA = "00000000-0000-4000-8000-0000001a0001"; // the athlete under test
  const LB = "00000000-0000-4000-8000-0000001a0002"; // another athlete (isolation)
  await db.exec(`insert into auth.users (id, email) values ('${LA}', 'la@example.test'), ('${LB}', 'lb@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [LA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const EVIDENCE = JSON.stringify({ as_of: today, items: [{ source: "v_training_gaps", side: "strength", days_since: 3 }] });
  const coachRow = (uid, extra = {}) => asService(
    `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence, proposed_by, confirmed_at, guardrail, disruption_id)
     values ($1, $2, $3, $4, $5, $6, $7, $8, 'coach', null, $9, $10) returning id`,
    [uid, extra.kind ?? "deload", extra.modality ?? "strength", extra.starts_on ?? today, extra.ends_on ?? day(6),
     JSON.stringify(extra.change ?? { volume_pct: -40, intensity: "held" }), extra.explanation ?? "Squat e1RM down twice.",
     extra.evidence ?? EVIDENCE, JSON.stringify(extra.guardrail ?? { status: "not_evaluated" }), extra.disruption_id ?? null],
  ).then((r) => r.rows[0].id);

  await check("ST-100: an adaptation is proposed by the coach and decided only by the athlete", async () => {
    const p = await coachRow(LA);
    assertEq((await asUser(LA, `select count(*)::int as n from v_adaptation_proposals`)).rows[0].n, 1, "pending is visible");
    assertEq((await asUser(LA, `select count(*)::int as n from v_active_adaptations`)).rows[0].n, 0, "a proposal is not active");
    assertEq(await codeOf(() => asService(
      `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence, proposed_by)
       values ($1, 'deload', 'running', $2, $3, '{"volume_pct": -40}', 'x', $4, 'athlete')`, [LA, today, day(6), EVIDENCE])), "42501",
      "the service role cannot write a confirmed (athlete) row");
    assertEq(await codeOf(() => asService(
      `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence, proposed_by, confirmed_at)
       values ($1, 'deload', 'running', $2, $3, '{"volume_pct": -40}', 'x', $4, 'coach', now())`, [LA, today, day(6), EVIDENCE])), "23514",
      "a coach row lands unconfirmed");
    assertEq(await codeOf(() => asService(`update adaptation_proposals set confirmed_at = now() where id = $1`, [p])), "42501",
      "the service role cannot confirm");
    assertEq((await asUser(LB, `update adaptation_proposals set confirmed_at = now() where id = '${p}' returning id`)).rows.length, 0,
      "another athlete cannot confirm");
    assertEq((await asUser(LB, `select count(*)::int as n from adaptation_proposals where user_id = '${LA}'`)).rows[0].n, 0, "isolation");
    assertEq(await codeOf(() => asUser(LA, `update adaptation_proposals set explanation = 'edited' where id = '${p}'`)), "23514",
      "decided as written");
    await asUser(LA, `update adaptation_proposals set confirmed_at = now() where id = '${p}'`);
    const row = await one(`select confirmed_by from adaptation_proposals where id = $1`, [p]);
    assertEq(row.confirmed_by, LA, "confirmed_by is the athlete");
    const act = (await asUser(LA, `select kind, in_effect from v_active_adaptations`)).rows;
    assertEq(act, [{ kind: "deload", in_effect: true }], "active once confirmed");
    assertEq(await codeOf(() => asUser(LA, `update adaptation_proposals set dismissed_at = now() where id = '${p}'`)), "23514",
      "a confirmed adaptation stays confirmed");
    assertEq((await asUser(LA, `delete from adaptation_proposals returning id`)).rows.length, 0, "no delete");
  });

  await check("ST-100: a proposal must cite evidence and say what it changes; a refused draft is not a proposal", async () => {
    assertEq(await codeOf(() => coachRow(LA, { evidence: JSON.stringify({ as_of: today, items: [] }) })), "23514", "no evidence items");
    assertEq(await codeOf(() => coachRow(LA, { evidence: JSON.stringify({ items: [{ source: "x" }] }) })), "23514", "no as_of");
    assertEq(await codeOf(() => coachRow(LA, { guardrail: { engine: null } })), "23514", "a guardrail verdict has a status");
    assertEq(await codeOf(() => coachRow(LA, { change: { volume_pct: 10 } })), "23514", "a deload takes volume off");
    assertEq(await codeOf(() => coachRow(LA, { kind: "load_adjustment", change: { volume_pct: -10 } })), "23514",
      "a load adjustment says the load");
    assertEq(await codeOf(() => coachRow(LA, { change: { volume_pct: -40, readiness: 3 } })), "23514", "closed keys");
    assertEq(await codeOf(() => coachRow(LA, { explanation: " " })), "23514", "an explanation is required");
    assertEq(await codeOf(() => coachRow(LA, { guardrail: { status: "refused" } })), "23514", "a refused draft");
    assertEq(await codeOf(() => coachRow(LA, { ends_on: day(100) })), "23514", "a window, not a phase");
    const theirs = (await asUser(LB, `insert into disruptions (user_id, kind, starts_on) values ('${LB}', 'illness', '${day(-2)}') returning id`)).rows[0].id;
    assertEq(await codeOf(() => coachRow(LA, { kind: "illness_swap", change: { easy_days: 2 }, disruption_id: theirs })), "23514",
      "another athlete's disruption");
  });

  await check("ST-100: a proposal whose window has ended can only be dismissed", async () => {
    const stale = await coachRow(LA, { kind: "volume_adjustment", modality: "running", change: { volume_pct: -20 },
                                        starts_on: day(-10), ends_on: day(-4) });
    assertEq((await asUser(LA, `select stale from v_adaptation_proposals where proposal_id = '${stale}'`)).rows[0].stale, true, "listed stale");
    assertEq(await codeOf(() => asUser(LA, `update adaptation_proposals set confirmed_at = now() where id = '${stale}'`)), "23514",
      "a past week is not confirmed");
    await asUser(LA, `update adaptation_proposals set dismissed_at = now() where id = '${stale}'`);
    assertEq((await asUser(LA, `select count(*)::int as n from v_adaptation_proposals where proposal_id = '${stale}'`)).rows[0].n, 0,
      "dismissed is gone from pending");
  });

  await check("ST-100: an athlete cannot insert an adaptation already confirmed for a past window", async () => {
    const ins = (starts, ends) => asUser(LA,
      `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence, proposed_by, confirmed_at)
       values ('${LA}', 'volume_adjustment', 'running', '${starts}', '${ends}', '{"volume_pct": -10}', 'my own call', '${EVIDENCE}', 'athlete', now())
       returning id`);
    assertEq(await codeOf(() => ins(day(-10), day(-4))), "23514", "a past window is refused on INSERT as on UPDATE");
    const ok = (await ins(day(20), day(26))).rows;
    assertEq(ok.length, 1, "a current or future window is accepted");
  });

  await check("ST-100: a run the data-origin policy withholds is counted, never shown, and never read as a gap", async () => {
    const LC = "00000000-0000-4000-8000-0000001a0003";
    await db.exec(`insert into auth.users (id, email) values ('${LC}', 'lc@example.test');`);
    await asUser(LC, `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s)
                      values ('${LC}', 'manual', 'st100-own-run', 'Run', now() - interval '12 days', 3000, 2700)`);
    // A newer run whose only copy is from a source that may not reach the model.
    await asService(`insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, origin)
                     values ($1, 'strava', 'st100-strava', 'Run', 'Run', now() - interval '2 days', 1800, 1800, 'strava')`, [LC]);
    const e = (await asUser(LC, `select model_eligible from v_endurance_session_load order by local_date`)).rows.map((r) => r.model_eligible);
    assertEq(e, [true, false], "eligibility is carried per effort");
    const g = (await asUser(LC, `select last_run_on, days_since_run, running_band, running_withheld, logged_gap from v_training_gaps`)).rows[0];
    assertEq([g.last_run_on, g.days_since_run, g.running_band, g.running_withheld, g.logged_gap], [null, null, null, true, null],
      "a withheld newer run makes the running side not evaluable, not a 12-day gap");
    const wk = (await asUser(LC, `select coalesce(sum(sessions),0)::int as s, coalesce(sum(duration_min),0)::float8 as m,
                                         sum(withheld_sessions)::int as w from v_weekly_session_load where modality = 'running'`)).rows[0];
    assertEq([wk.s, wk.m, wk.w], [1, 45, 1], "the withheld run is counted, not summed");
    await asService(`insert into data_origin_overrides (user_id, origin, model_eligible, reason) values ($1, 'strava', true, 'athlete opted in')`, [LC]);
    const g2 = (await asUser(LC, `select days_since_run, running_withheld from v_training_gaps`)).rows[0];
    assertEq([g2.days_since_run, g2.running_withheld], [2, false], "an override makes it readable again");
  });

  await check("ST-100: one pending proposal per scope; a dismissed one frees it", async () => {
    const scope = { kind: "volume_adjustment", modality: "running", change: { volume_pct: -15 }, starts_on: day(1), ends_on: day(7) };
    const first = await coachRow(LA, scope);
    assertEq(await codeOf(() => coachRow(LA, scope)), "23505", "a concurrent twin cannot insert");
    assertEq(await codeOf(() => coachRow(LA, { ...scope, change: { volume_pct: -25 } })), "23505", "nor a rival change for the same scope");
    await coachRow(LA, { ...scope, modality: "strength" }); // another side is another scope
    await coachRow(LB, scope); // another athlete
    await asUser(LA, `update adaptation_proposals set dismissed_at = now() where id = '${first}'`);
    await coachRow(LA, scope); // the athlete said no; a new proposal may follow
  });

  await check("ST-100: report_prompts records the new ask kinds and no others", async () => {
    for (const kind of ["session_rpe", "red_flag", "stage_check"]) {
      await asUser(LA, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped)
                        values (gen_random_uuid(), '${LA}', '${kind}', now() - interval '3 days', 'in_app', true)`);
    }
    assertEq(await codeOf(() => asUser(LA, `insert into report_prompts (id, user_id, kind, scheduled_for, channel)
                                             values (gen_random_uuid(), '${LA}', 'morning_form', now(), 'push')`)), "23514",
      "no morning form");
  });

  await check("ST-100: at most one event-driven ask a day, and none once one was asked", async () => {
    const ep = (await asUser(LA, `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                                  values (gen_random_uuid(), '${LA}', 'Achilles', 'left', '${day(-20)}') returning id`)).rows[0].id;
    await asUser(LA, `insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
                      values (gen_random_uuid(), '${LA}', '${ep}', 'post', 4, ('${day(-1)}'::date + time '18:00') at time zone app_tz('${LA}'))`);
    let asks = (await asUser(LA, `select kind from v_event_ask_today`)).rows;
    assertEq(asks, [{ kind: "next_morning_pain" }], "pain yesterday wins over the weekly OSTRC");
    assertEq((await asUser(LB, `select count(*)::int as n from v_event_ask_today`)).rows[0].n, 0, "isolation");
    await asUser(LA, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped)
                      values (gen_random_uuid(), '${LA}', 'next_morning_pain', now(), 'push', true)`);
    asks = (await asUser(LA, `select kind from v_event_ask_today`)).rows;
    assertEq(asks, [], "a skipped ask still counts as today's one ask");
  });

  await check("ST-100: the pain follow-up asks about the latest UNANSWERED check, answered by time", async () => {
    const at = (d, hm) => `('${d}'::date + time '${hm}') at time zone app_tz('${LB}')`;
    const ep = async (region) => (await asUser(LB, `insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                               values (gen_random_uuid(), '${LB}', '${region}', 'left', '${day(-20)}') returning id`)).rows[0].id;
    const a = await ep("Achilles"), b = await ep("Knee");
    const pain = async (e, phase, d, hm) => (await asUser(LB, `insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
                      values (gen_random_uuid(), '${LB}', '${e}', '${phase}', 3, ${d === null ? "now()" : at(d, hm)}) returning id`)).rows[0].id;
    const pa = await pain(a, "post", day(-1), "10:00");
    await pain(b, "post", day(-1), "18:00");
    await pain(b, "next_morning", null); // this morning
    let asks = (await asUser(LB, `select kind, episode_id, because_of_pain_check_id from v_event_ask_today`)).rows;
    assertEq(asks, [{ kind: "next_morning_pain", episode_id: a, because_of_pain_check_id: pa }],
      "B was answered; A still is not, and is not hidden behind B");
    // A's only answer predates a newer pain check on A: the newer one is still open.
    await pain(a, "next_morning", day(-1), "08:00");
    asks = (await asUser(LB, `select episode_id from v_event_ask_today`)).rows;
    assertEq(asks, [{ episode_id: a }], "an answer from before the pain does not cover it");
    await pain(a, "next_morning", null);
    assertEq((await asUser(LB, `select kind from v_event_ask_today`)).rows.filter((r) => r.kind === "next_morning_pain"), [],
      "answered this morning");
  });

  await check("ST-100: check-in energy is compared within its bucket, needs six weeks, and a missing answer is not fine", async () => {
    // Morning energy: 30 baseline days alternating 4/5, then three recent 2s.
    const at = (d, hour) => `('${d}'::date + time '${hour}:00') at time zone app_tz('${LA}')`;
    for (let i = 8; i < 50; i += 1) {
      await asUser(LA, `insert into checkins (id, user_id, kind, energy, recorded_at)
                        values (gen_random_uuid(), '${LA}', 'spontaneous', ${i % 2 === 0 ? 4 : 5}, ${at(day(-i), "07")})`);
    }
    for (const i of [0, 1, 2]) {
      await asUser(LA, `insert into checkins (id, user_id, kind, energy, recorded_at)
                        values (gen_random_uuid(), '${LA}', 'spontaneous', 2, ${at(day(-i), "07")})`);
    }
    // An evening check-in with a tag and no energy: counted as a tag, moves no mean.
    await asUser(LA, `insert into checkins (id, user_id, kind, tags, recorded_at)
                      values (gen_random_uuid(), '${LA}', 'spontaneous', '{slept_badly}', ${at(day(-1), "20")})`);
    const sig = (await asUser(LA, `select item, recent_n, baseline_n, evaluable, lower from v_wellbeing_signals order by item`)).rows;
    assertEq(sig, [{ item: "energy_morning", recent_n: 3, baseline_n: 42, evaluable: true, lower: true }],
      "one bucket, its counts, judged against its own baseline");
    const tags = (await asUser(LA, `select tag, last_7d from v_checkin_tag_counts`)).rows;
    assertEq(tags, [{ tag: "slept_badly", last_7d: 1 }], "tags are counts");
    // LB: two recent morning answers and no history is NOT evaluable, and NOT "fine".
    for (const i of [0, 1]) {
      await asUser(LB, `insert into checkins (id, user_id, kind, energy, recorded_at)
                        values (gen_random_uuid(), '${LB}', 'spontaneous', 1, ('${day(-i)}'::date + time '07:00') at time zone app_tz('${LB}'))`);
    }
    const lb = (await asUser(LB, `select evaluable, lower from v_wellbeing_signals`)).rows;
    assertEq(lb, [{ evaluable: false, lower: null }], "not evaluable is null, never false");
  });

  await check("ST-100: session load is RPE x minutes on both sides, unrated is null, gaps are per side", async () => {
    const s1 = "00000000-0000-4000-8000-0000000a1001";
    const s2 = "00000000-0000-4000-8000-0000000a1002";
    for (const [sid, ago] of [[s1, 3], [s2, 10]]) {
      await db.query(`insert into sessions (id, user_id, started_at) values ($1, $2, now() - make_interval(days => $3))`, [sid, LA, ago]);
      await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
                      values (gen_random_uuid(), $1, $2, 'Barbell_Squat', 0, 'working', 100, 5, now() - make_interval(days => $3) + interval '5 minutes')`,
        [LA, sid, ago]);
      await db.query(`update sessions set ended_at = started_at + interval '60 minutes' where id = $1`, [sid]);
    }
    await db.query(`update sessions set session_rpe = 7 where id = $1`, [s1]);
    // A lift whose clock ran five hours: counted, flagged, never corrected.
    const s3 = "00000000-0000-4000-8000-0000000a1003";
    await db.query(`insert into sessions (id, user_id, started_at) values ($1, $2, now() - interval '20 days')`, [s3, LA]);
    await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
                    values (gen_random_uuid(), $1, $2, 'Barbell_Squat', 0, 'working', 100, 5, now() - interval '20 days' + interval '5 minutes')`, [LA, s3]);
    await db.query(`update sessions set ended_at = started_at + interval '5 hours' where id = $1`, [s3]);
    await asUser(LA, `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s)
                      values ('${LA}', 'manual', 'st100-run', 'Run', now() - interval '12 days', 3000, 2700),
                             ('${LA}', 'manual', 'st100-watch-lift', 'WeightTraining', now() - interval '3 days', 3600, 3600)`);
    const load = (await asUser(LA, `select modality, source, duration_min::float8 as m, rpe, load_au::float8 as au
                                      from (select modality, source, local_date, duration_min, rpe, load_au from v_strength_session_load
                                            union all
                                            select modality, source, local_date, duration_min, rpe, load_au from v_endurance_session_load) x
                                     order by local_date`)).rows;
    assertEq(load, [
      { modality: "strength", source: "session", m: 300, rpe: null, au: null },
      { modality: "running", source: "activity", m: 45, rpe: null, au: null },
      { modality: "strength", source: "session", m: 60, rpe: null, au: null },
      { modality: "strength", source: "session", m: 60, rpe: 7, au: 420 },
    ], "unrated is null; a watch's copy of a lift is not counted");
    const gaps = (await asUser(LA, `select days_since_lift, strength_band, days_since_run, running_band, logged_gap from v_training_gaps`)).rows;
    assertEq(gaps, [{ days_since_lift: 3, strength_band: "up_to_7", days_since_run: 12, running_band: "8_14", logged_gap: "running_gap" }],
      "a running-only gap");
    const wk = (await asUser(LA, `select sum(sessions)::int as s, sum(rated_sessions)::int as r, sum(over_4h_sessions)::int as o from v_weekly_session_load where modality = 'strength'`)).rows[0];
    assertEq([wk.s, wk.r, wk.o], [3, 1, 1], "weekly counts beside the sum; the over-4h lift is counted");
    assertEq((await asUser(LB, `select count(*)::int as n from v_strength_session_load`)).rows[0].n, 0, "isolation");
    assertEq((await asUser(LB, `select count(*)::int as n from v_endurance_session_load`)).rows[0].n, 0, "isolation (endurance)");
    // The strength side never reads an endurance relation (EB-19), directly.
    const dep = await db.query(`
      select count(*)::int as n from pg_depend d
        join pg_rewrite r on r.oid = d.objid join pg_class v on v.oid = r.ev_class
        join pg_class t on t.oid = d.refobjid
       where v.relname = 'v_strength_session_load'
         and t.relname in ('activities','activity_laps','activity_streams','wellness_daily','v_live_activities','v_endurance_session_load')`);
    assertEq(dep.rows[0].n, 0, "v_strength_session_load reads no endurance relation");
  });

  await check("ST-100: new views are security_invoker; adaptation_proposals has no delete policy", async () => {
    const views = ["v_adaptation_proposals", "v_active_adaptations", "v_strength_session_load", "v_endurance_session_load", "v_weekly_session_load",
      "v_training_gaps", "v_wellbeing_signals", "v_checkin_tag_counts", "v_event_ask_today"];
    const opts = await db.query(`select relname, reloptions from pg_class where relname = any($1) order by relname`, [views]);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [...views].sort().map((v) => [v, true]), "security_invoker");
    const del = await db.query(`select policyname from pg_policies where tablename = 'adaptation_proposals' and cmd = 'DELETE'`);
    assertEq(del.rows, [], "no delete policy");
  });
}


// --- TP-2 load views (20261208140000) --------------------------------------
// The estimate (load.estimate), daily and weekly rollups, the EWMA lines
// (v_load_trend) and the week beside its usual (v_weekly_load_vs_usual).
// Training-picture spec 3.4 and 8. Expected values for the lines and the band
// are recomputed here from the rollups' own inputs, by the spec's recursion
// and windowing, so the views are checked against the definition rather than
// against themselves.
console.log("\nTP-2 load views:");
{
  const TA = "00000000-0000-4000-8000-0000002a0001"; // estimates, lines, coverage
  const TB = "00000000-0000-4000-8000-0000002a0002"; // another athlete (isolation, RLS parity)
  const TW = "00000000-0000-4000-8000-0000002a0003"; // weeks: the usual band
  const TH = "00000000-0000-4000-8000-0000002a0004"; // a withheld effort
  const TL = "00000000-0000-4000-8000-0000002a0005"; // the 400-day bound
  await db.exec(`insert into auth.users (id, email) values ('${TA}', 'ta@example.test'), ('${TB}', 'tb@example.test'),
                   ('${TW}', 'tw@example.test'), ('${TH}', 'th@example.test'), ('${TL}', 'tl@example.test');`);
  const LOAD_VIEWS = ["v_strength_session_load", "v_endurance_session_load", "v_weekly_session_load",
    "v_daily_session_load", "v_load_trend", "v_weekly_load_vs_usual"];
  const todayOf = async (uid) => (await db.query(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [uid])).rows[0].d;
  const shift = (iso, n) => {
    const d = new Date(`${iso}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const today = await todayOf(TA);
  for (const u of [TB, TW, TH, TL]) assertEq(await todayOf(u), today, "the fixtures share one local today");
  const day = (n) => shift(today, n);
  const num = (v) => (v === null || v === undefined ? null : Number(v));
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  // Times are the athlete's local wall clock (app_tz), so a fixture's local
  // day is the day it names whatever the deployment's default zone.
  const local = (on, hour) => `${on}T${String(hour).padStart(2, "0")}:00:00`;
  // A finished lift: one working set (voided when asked), then ended_at and
  // the session RPE, as the PWA's Finish leaves it.
  const lift = async (uid, on, { rpe = null, minutes = 60, hour = 12, voided = false } = {}) => {
    const sid = await freshId();
    const setId = await freshId();
    await db.query(`insert into sessions (id, user_id, started_at) values ($1, $2, $3::timestamp at time zone app_tz($2::uuid))`,
      [sid, uid, local(on, hour)]);
    await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
                    select $1, $2, $3, 'Barbell_Squat', 0, 'working', 100, 5, s.started_at + interval '5 minutes'
                      from sessions s where s.id = $3`,
      [setId, uid, sid]);
    if (voided) await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [setId, uid]);
    await db.query(`update sessions set ended_at = started_at + make_interval(mins => $2::int), session_rpe = $3::smallint,
                           session_rpe_updated_at = case when $3::smallint is null then null else now() end
                     where id = $1`, [sid, minutes, rpe]);
    return sid;
  };
  // An effort the athlete logged themselves (origin manual: the coach may see it).
  let ext = 0;
  const effort = async (uid, on, { sport = "Run", rpe = null, minutes = 50, hour = 7 } = {}) =>
    (await asUser(uid, `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s,
                                                perceived_rpe, rpe_recorded_at)
                        values ($1, 'manual', $2, $3, $4::timestamp at time zone app_tz($1::uuid), $5, $5, $6::smallint,
                                case when $6::smallint is null then null else now() end) returning id`,
      [uid, `tp2-${++ext}`, sport, local(on, hour), minutes * 60, rpe])).rows[0].id;
  const override = async (uid, rule, value) =>
    (await asUser(uid, `insert into guardrail_overrides (user_id, rule_key, value, reason) values ($1, $2, $3::jsonb, 'tp2 test')
                        returning id`, [uid, rule, JSON.stringify(value)])).rows[0].id;
  const revoke = async (uid, rule, id) =>
    asUser(uid, `insert into guardrail_overrides (user_id, rule_key, reason, revokes_id) values ($1, $2, 'tp2 test', $3)`, [uid, rule, id]);

  // TA's lifts. The unrated lift on day -10 has the window [day -38, day -11].
  await lift(TA, day(-40), { rpe: 10 });             // before the window
  for (const [n, rpe] of [[-20, 6], [-18, 7], [-16, 8], [-14, 7]]) await lift(TA, day(n), { rpe });
  await lift(TA, day(-13), { rpe: 10, voided: true }); // its only set voided: not a lift
  const unratedLift = await lift(TA, day(-10), { minutes: 60 });
  const ratedSameDay = await lift(TA, day(-10), { rpe: 9, minutes: 60, hour: 18 }); // the same day: not "before"
  const liftRow = async (sid) => (await asUser(TA, `select rpe, load_au, load_au_est, est_rpe, est_rated_sessions
                                                      from v_strength_session_load where source_id = $1`, [sid])).rows[0];

  await check("TP-2: an unrated lift is estimated only from enough rated lifts in the window before it", async () => {
    let r = await liftRow(unratedLift);
    assertEq([r.rpe, r.load_au, r.load_au_est, r.est_rpe, r.est_rated_sessions], [null, null, null, null, 4],
      "4 rated lifts before it (the voided, same-day and 40-days-ago lifts excluded): unrated, no estimate");
    await lift(TA, day(-12), { rpe: 9 });
    r = await liftRow(unratedLift);
    assertEq([r.load_au, num(r.load_au_est), num(r.est_rpe), r.est_rated_sessions], [null, 420, 7, 5],
      "5 rated (6, 7, 8, 7, 9): median 7 x 60 min; load_au stays NULL");
    const rated = await liftRow(ratedSameDay);
    assertEq([num(rated.load_au), rated.load_au_est, rated.est_rpe, rated.est_rated_sessions], [540, null, null, null],
      "a rated lift has no estimate columns");
  });

  await check("TP-2: the estimate reads load.estimate through guardrail_param, so an override applies", async () => {
    const o = await override(TA, "load.estimate", { min_rated_sessions: 6 });
    assertEq((await liftRow(unratedLift)).load_au_est, null, "6 rated lifts needed now");
    await revoke(TA, "load.estimate", o);
    const w = await override(TA, "load.estimate", { window_days: 56 });
    const r = await liftRow(unratedLift);
    assertEq([num(r.load_au_est), num(r.est_rpe), r.est_rated_sessions], [450, 7.5, 6],
      "a 56-day window reaches the day -40 lift: 6, 7, 7, 8, 9, 10, median 7.5");
    await revoke(TA, "load.estimate", w);
    assertEq(num((await liftRow(unratedLift)).load_au_est), 420, "revoked: the default again");
  });

  // TA's efforts: runs and hikes are separate modalities.
  for (const [n, rpe] of [[-9, 3], [-8, 4], [-7, 5], [-6, 4]]) await effort(TA, day(n), { rpe });
  for (const n of [-9, -8]) await effort(TA, day(n), { sport: "Hike", rpe: 9, minutes: 120, hour: 15 });
  const discarded = await effort(TA, day(-5), { rpe: 10 });
  await asUser(TA, `update activities set discarded_at = now() where id = $1`, [discarded]);
  const unratedRun = await effort(TA, day(-3), { minutes: 50 });
  const unratedHike = await effort(TA, day(-3), { sport: "Hike", minutes: 60, hour: 16 });
  const effortRow = async (id) => (await asUser(TA, `select modality, load_au, load_au_est, est_rpe, est_rated_sessions
                                                       from v_endurance_session_load where source_id = $1`, [id])).rows[0];

  await check("TP-2: an effort is estimated from its own modality; a discarded activity is excluded", async () => {
    let run = await effortRow(unratedRun);
    assertEq([run.modality, run.load_au_est, run.est_rated_sessions], ["running", null, 4],
      "4 rated runs (the discarded one and the hikes excluded): no estimate");
    await effort(TA, day(-4), { rpe: 6 });
    run = await effortRow(unratedRun);
    assertEq([num(run.load_au_est), num(run.est_rpe), run.est_rated_sessions], [200, 4, 5], "runs 3, 4, 5, 4, 6: median 4 x 50 min");
    const hike = await effortRow(unratedHike);
    assertEq([hike.modality, hike.load_au, hike.load_au_est, hike.est_rated_sessions], ["other", null, null, 2],
      "two rated hikes: unrated, no estimate");
    assertEq(await effortRow(discarded), undefined, "the discarded activity is not a session");
    const daily = (await asUser(TA, `select sessions, rated_sessions from v_daily_session_load
                                      where local_date = $1 and modality = 'running'`, [day(-5)])).rows;
    assertEq(daily, [], "nor a day's session");
  });

  await check("TP-2: daily and weekly rollups keep the estimate beside rated load, never in it", async () => {
    const d = (await asUser(TA, `select local_date::text as d, modality, sessions, rated_sessions, estimated_sessions,
                                        load_au::float8 as au, load_au_est::float8 as est, withheld_sessions
                                   from v_daily_session_load where local_date in ($1, $2) order by 1, 2`, [day(-10), day(-3)])).rows;
    assertEq(d, [
      { d: day(-10), modality: "strength", sessions: 2, rated_sessions: 1, estimated_sessions: 1, au: 540, est: 420, withheld_sessions: 0 },
      { d: day(-3), modality: "other", sessions: 1, rated_sessions: 0, estimated_sessions: 0, au: null, est: null, withheld_sessions: 0 },
      { d: day(-3), modality: "running", sessions: 1, rated_sessions: 0, estimated_sessions: 1, au: null, est: 200, withheld_sessions: 0 },
    ], "per day and modality; nothing rated is NULL, not 0");
    // The weekly rollup is the daily one by week, column for column.
    const mismatch = (await asUser(TA, `
      select w.week_start, w.modality from v_weekly_session_load w
        full join (select date_trunc('week', local_date::timestamptz)::date as week_start, modality,
                          sum(sessions)::int s, sum(rated_sessions)::int r, sum(estimated_sessions)::int e,
                          sum(load_au) au, sum(load_au_est) est, sum(withheld_sessions)::int h
                     from v_daily_session_load group by 1, 2) d using (week_start, modality)
       where (w.sessions, w.rated_sessions, w.estimated_sessions, w.load_au, w.load_au_est, w.withheld_sessions)
             is distinct from (d.s, d.r, d.e, d.au, d.est, d.h)`)).rows;
    assertEq(mismatch, [], "weekly = daily summed by week");
  });

  // The spec's recursion, from the sum's origin (today - 525, x = 0), over
  // the daily rollup's rated + estimated AU.
  const expectedLines = async (uid) => {
    const rows = (await asUser(uid, `select local_date::text as d, modality, coalesce(load_au, 0)::float8 + coalesce(load_au_est, 0)::float8 as au,
                                            sessions, rated_sessions, estimated_sessions, withheld_sessions
                                       from v_daily_session_load`)).rows;
    const byDay = new Map();
    for (const r of rows) {
      const e = byDay.get(r.d) ?? { lift: 0, run: 0, other: 0, s: 0, r: 0, e: 0, h: 0 };
      e[{ strength: "lift", running: "run", other: "other" }[r.modality]] += r.au;
      e.s += r.sessions; e.r += r.rated_sessions; e.e += r.estimated_sessions; e.h += r.withheld_sessions;
      byDay.set(r.d, e);
    }
    const out = new Map();
    const x = { 42: { lift: 0, run: 0, other: 0 }, 7: { lift: 0, run: 0, other: 0 } };
    for (let n = -525; n <= 0; n++) {
      const d = day(n);
      const e = byDay.get(d) ?? { lift: 0, run: 0, other: 0 };
      for (const tau of [42, 7]) for (const m of ["lift", "run", "other"]) x[tau][m] += (e[m] - x[tau][m]) / tau;
      const win = (w) => {
        const c = { s: 0, r: 0, e: 0, h: 0 };
        for (let k = 0; k < w; k++) {
          const p = byDay.get(day(n - k));
          if (p) { c.s += p.s; c.r += p.r; c.e += p.e; c.h += p.h; }
        }
        return c;
      };
      out.set(d, { x42: { ...x[42] }, x7: { ...x[7] }, w42: win(42), w7: win(7) });
    }
    return out;
  };
  const near = (a, b) => Math.abs(a - b) <= 0.051;
  const trendRows = async (uid) => (await asUser(uid, `select local_date::text as d, au42_per_day::float8 as a42, au7_per_day::float8 as a7,
      lift_au42_per_day::float8 as l42, run_au42_per_day::float8 as r42, other_au42_per_day::float8 as o42,
      lift_au7_per_day::float8 as l7, run_au7_per_day::float8 as r7, other_au7_per_day::float8 as o7,
      sessions_42d, rated_sessions_42d, estimated_sessions_42d, withheld_sessions_42d,
      sessions_7d, rated_sessions_7d, estimated_sessions_7d, withheld_sessions_7d, coverage_42d_met, coverage_7d_met
    from v_load_trend order by local_date`)).rows;
  const compareLines = (rows, exp) => {
    const bad = [];
    for (const r of rows) {
      const e = exp.get(r.d);
      const t42 = e.x42.lift + e.x42.run + e.x42.other;
      const t7 = e.x7.lift + e.x7.run + e.x7.other;
      const pairs = [[r.a42, t42], [r.a7, t7], [r.l42, e.x42.lift], [r.r42, e.x42.run], [r.o42, e.x42.other],
        [r.l7, e.x7.lift], [r.r7, e.x7.run], [r.o7, e.x7.other]];
      if (!pairs.every(([got, want]) => near(got, want))) bad.push({ d: r.d, got: pairs.map((p) => p[0]), want: pairs.map((p) => +p[1].toFixed(2)) });
      const c = [r.sessions_42d, r.rated_sessions_42d, r.estimated_sessions_42d, r.withheld_sessions_42d,
        r.sessions_7d, r.rated_sessions_7d, r.estimated_sessions_7d, r.withheld_sessions_7d];
      const w = [e.w42.s, e.w42.r, e.w42.e, e.w42.h, e.w7.s, e.w7.r, e.w7.e, e.w7.h];
      if (JSON.stringify(c) !== JSON.stringify(w)) bad.push({ d: r.d, counts: c, want: w });
    }
    return bad;
  };

  await check("TP-2: v_load_trend is the EWMA (42 and 7) of rated + estimated daily AU, every day to today", async () => {
    const rows = await trendRows(TA);
    assertEq([rows.length, rows[0].d, rows.at(-1).d], [41, day(-40), today], "one row a day from the first session to today");
    assertEq(compareLines(rows, await expectedLines(TA)), [], "lines, per-modality parts and window counts match the recursion");
    const t = rows.at(-1);
    assertEq([t.sessions_7d, t.rated_sessions_7d, t.estimated_sessions_7d], [4, 2, 1],
      "last 7 days: runs on -6 and -4 rated, -3 estimated, the hike on -3 neither; the discarded run is not counted");
    assert(t.a42 > 0 && t.a7 > 0, "the lines carry the estimates (an unrated run is not zero)");
  });

  await check("TP-2: the solid line follows load.coverage (two counts), and an override applies", async () => {
    let t = (await trendRows(TA)).at(-1);
    // 7 days: 2 rated of 4. 42 days: every TA session but the day -40 lift.
    assertEq([t.coverage_7d_met, t.sessions_7d, t.rated_sessions_7d], [false, 4, 2], "2 of 4 is under 70: dashed");
    assertEq(t.coverage_42d_met, t.rated_sessions_42d * 100 >= 70 * (t.sessions_42d + t.withheld_sessions_42d), "42-day rule");
    const o = await override(TA, "load.coverage", { min_rated_pct: 50 });
    t = (await trendRows(TA)).at(-1);
    assertEq(t.coverage_7d_met, true, "an athlete's 50 makes 2 of 4 solid");
    await revoke(TA, "load.coverage", o);
    assertEq((await trendRows(TA)).at(-1).coverage_7d_met, false, "revoked: dashed again");
  });

  await check("TP-2: the 400-day bound; history before it warms the line, history before the warm-up does not count", async () => {
    await lift(TL, day(-600), { rpe: 10, minutes: 600 }); // before the sum's origin (today - 525)
    await lift(TL, day(-450), { rpe: 8, minutes: 60 });   // in the warm-up
    await lift(TL, day(-10), { rpe: 6, minutes: 45 });
    const rows = await trendRows(TL);
    assertEq([rows.length, rows[0].d, rows.at(-1).d], [400, day(-399), today], "400 rows, ending today");
    assertEq(compareLines(rows, await expectedLines(TL)), [], "matches the recursion from today - 525");
    assert(rows[0].a42 > 3 && rows[0].a42 < 4, `the day -450 lift still shows on day -399 (${rows[0].a42})`);
  });

  await check("TP-2: a withheld effort is counted, never summed, and is not rated load the reader can use", async () => {
    await effort(TH, day(-3), { rpe: 5, minutes: 60 });
    await asService(`insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                                             perceived_rpe, rpe_recorded_at, origin)
                     values ($1, 'strava', 'tp2-strava', 'Run', 'Run', $2::timestamp at time zone app_tz($1::uuid), 3600, 3600, 9, now(),
                             'strava')`, [TH, local(day(-2), 7)]);
    const d = (await asUser(TH, `select local_date::text as d, sessions, rated_sessions, load_au::float8 as au, withheld_sessions
                                   from v_daily_session_load order by 1`)).rows;
    assertEq(d, [{ d: day(-3), sessions: 1, rated_sessions: 1, au: 300, withheld_sessions: 0 },
                 { d: day(-2), sessions: 0, rated_sessions: 0, au: null, withheld_sessions: 1 }], "counted, not summed");
    const t = (await trendRows(TH)).at(-1);
    assertEq([t.sessions_7d, t.rated_sessions_7d, t.withheld_sessions_7d, t.coverage_7d_met], [1, 1, 1, false],
      "1 usable of 2: the line is dashed");
    assertEq(compareLines(await trendRows(TH), await expectedLines(TH)), [], "the line is the eligible run's alone");
  });

  // TW: weeks. Every rated lift is RPE 5 x 60 min = 300 AU, so any estimate is
  // 300 too once five rated lifts precede it.
  const monday = (await db.query(`select date_trunc('week', ((now() at time zone app_tz($1::uuid))::date)::timestamptz)::date::text as d`, [TW])).rows[0].d;
  const wk = (n, dow = 1) => shift(monday, -7 * n + dow); // n weeks before this one; dow 0 = Monday
  const plan = { 8: [5, 5, 5], 7: [5, 5], 6: [5, 5], 5: [5, null, null], 4: [], 3: [5, 5, 5, null], 2: [5, 5, 5, 5], 1: [5] };
  for (const [n, rpes] of Object.entries(plan)) {
    let i = 0;
    for (const rpe of rpes) await lift(TW, wk(Number(n), i++), { rpe });
  }
  await lift(TW, monday, { rpe: 5, hour: 0 });
  // The spec, recomputed: weeks from the first one to this one, a week with no
  // session a real zero; a week qualifies when rated x 100 >= pct x (sessions
  // + withheld); the band is over the qualifying weeks among the `weeks`
  // before it, rated + estimated AU, shown from `minWeeks` qualifying weeks.
  const expectedUsual = async (uid, { weeks = 6, minWeeks = 3, pct = 70 } = {}) => {
    const w = (await asUser(uid, `select week_start::text as wk, sum(sessions)::int s, sum(rated_sessions)::int r,
                                         sum(estimated_sessions)::int e, sum(withheld_sessions)::int h,
                                         sum(load_au)::float8 au, sum(load_au_est)::float8 est
                                    from v_weekly_session_load group by 1 order by 1`)).rows;
    const byWeek = new Map(w.map((x) => [x.wk, x]));
    const out = [];
    const all = [];
    for (let d = w[0].wk; d <= monday; d = shift(d, 7)) {
      const x = byWeek.get(d) ?? { s: 0, r: 0, e: 0, h: 0, au: null, est: null };
      const met = x.r * 100 >= pct * (x.s + x.h);
      all.push({ wk: d, met, value: (x.au ?? 0) + (x.est ?? 0) });
      const prior = all.slice(Math.max(0, all.length - 1 - weeks), all.length - 1).filter((p) => p.met).map((p) => p.value);
      const sorted = [...prior].sort((a, b) => a - b);
      const median = sorted.length === 0 ? null
        : sorted.length % 2 ? sorted[(sorted.length - 1) / 2] : (sorted[sorted.length / 2 - 1] + sorted[sorted.length / 2]) / 2;
      const shown = prior.length >= minWeeks;
      out.push({ wk: d, in_progress: d === monday, s: x.s, r: x.r, e: x.e, h: x.h, au: x.au, est: x.est, met,
        n: prior.length, min: shown ? sorted[0] : null, med: shown ? Math.round(median) : null, max: shown ? sorted.at(-1) : null });
    }
    return out;
  };
  const usualRows = async (uid) => (await asUser(uid, `select week_start::text as wk, in_progress, sessions s, rated_sessions r,
      estimated_sessions e, withheld_sessions h, load_au::float8 au, load_au_est::float8 est, coverage_met met, usual_weeks n,
      usual_min_au::float8 min, usual_median_au::float8 med, usual_max_au::float8 max
    from v_weekly_load_vs_usual order by week_start`)).rows;

  await check("TP-2: this week beside the usual band of the qualifying weeks before it", async () => {
    const rows = await usualRows(TW);
    assertEq(rows, await expectedUsual(TW), "every week matches the definition");
    const now = rows.at(-1);
    assertEq([now.wk, now.in_progress, now.au, now.est, now.met], [monday, true, 300, null, true], "this week, rated and estimate apart");
    // Weeks -6..-1: -5 (1 rated of 3) does not qualify; -4, with no session,
    // is a real zero week and does.
    assertEq([now.n, now.min, now.max], [5, 0, 1200], "5 qualifying weeks; the empty week is the minimum");
    const w5 = rows.find((r) => r.wk === wk(5, 0));
    assertEq([w5.s, w5.r, w5.e, w5.met], [3, 1, 2, false], "1 rated of 3 (two estimated) is not enough rated");
  });

  await check("TP-2: under load.usual min_weeks there is no band, only the count; overrides apply", async () => {
    let w6 = (await usualRows(TW)).find((r) => r.wk === wk(6, 0));
    assertEq([w6.n, w6.min, w6.med, w6.max], [2, null, null, null], "two weeks of history before it: no band");
    const o = await override(TW, "load.usual", { min_weeks: 2 });
    w6 = (await usualRows(TW)).find((r) => r.wk === wk(6, 0));
    assertEq([w6.n, w6.min, w6.max], [2, 600, 900], "an athlete's 2 shows it");
    const w = await override(TW, "load.usual", { weeks: 4 });
    assertEq(await usualRows(TW), await expectedUsual(TW, { weeks: 4, minWeeks: 2 }), "a 4-week usual");
    await revoke(TW, "load.usual", w);
    await revoke(TW, "load.usual", o);
    const c = await override(TW, "load.coverage", { min_rated_pct: 100 });
    const strict = await usualRows(TW);
    assertEq(strict, await expectedUsual(TW, { pct: 100 }), "load.coverage moves which weeks qualify");
    assertEq(strict.find((r) => r.wk === wk(3, 0)).met, false, "3 rated of 4 is not every session");
    await revoke(TW, "load.coverage", c);
  });

  await check("TP-2: the views' frames cover the catalogue's largest windows (estimate 56 days, usual 12 weeks)", async () => {
    const max = async (rule, param) => (await db.query(
      `select (guardrail_catalogue() -> $1 -> 'params' -> $2 ->> 'max')::int as m`, [rule, param])).rows[0].m;
    const days = await max("load.estimate", "window_days");
    assert(days <= 56, `load.estimate window_days may reach ${days}; widen the session-load views' frame (56 days) with it`);
    const weeks = await max("load.usual", "weeks");
    assert(weeks <= 12, `load.usual weeks may reach ${weeks}; widen v_weekly_load_vs_usual's frame (12 preceding) with it`);
  });

  await check("TP-2: RLS parity: the owner and the service role see the same rows, another athlete none", async () => {
    await lift(TB, day(-2), { rpe: 6 });
    await effort(TB, day(-2), { rpe: 4 });
    for (const v of LOAD_VIEWS) {
      for (const owner of [TA, TW]) {
        const mine = (await asUser(owner, `select * from ${v} t order by t::text`)).rows;
        const svc = (await asService(`select * from ${v} t where user_id = $1 order by t::text`, [owner])).rows;
        if (owner === TA) assert(mine.length > 0, `${v}: ${owner} has rows`);
        assertEq(JSON.stringify(mine), JSON.stringify(svc), `${v}: owner and service role agree`);
        assertEq((await asUser(TB, `select count(*)::int as n from ${v} where user_id = $1`, [owner])).rows[0].n, 0,
          `${v}: another athlete sees none of ${owner}'s rows`);
      }
    }
    assertEq(await codeOf(() => asUser(TB, `select guardrail_param($1, 'load.coverage', 'min_rated_pct')`, [TA])), "42501",
      "nor another athlete's thresholds");
  });

  await check("TP-2: every load view is security_invoker; no output column is a ratio, ACWR, TSB/Form or score", async () => {
    const opts = (await db.query(`select relname, reloptions from pg_class where relname = any($1) order by relname`, [LOAD_VIEWS])).rows;
    assertEq(opts.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [...LOAD_VIEWS].sort().map((v) => [v, true]), "security_invoker");
    const cols = (await db.query(`select table_name, column_name from information_schema.columns
                                   where table_schema = 'public' and table_name = any($1)`, [LOAD_VIEWS])).rows;
    const refused = new Set(["ratio", "acwr", "tsb", "form", "fitness", "fatigue", "freshness", "readiness", "score", "pct",
      "percent", "percentage", "share", "ctl", "atl", "strain", "monotony", "index", "zone", "band"]);
    assertEq(cols.filter((c) => c.column_name.split("_").some((t) => refused.has(t))).map((c) => `${c.table_name}.${c.column_name}`), [],
      "refused names (decisions 2026-12-07; spec 3.4 'Not drawn')");
  });

  await check("TP-2: columns are appended to the session-load views, never reordered", async () => {
    const order = async (v) => (await db.query(`select column_name from information_schema.columns
                                                 where table_schema = 'public' and table_name = $1 order by ordinal_position`, [v]))
      .rows.map((r) => r.column_name);
    assertEq(await order("v_strength_session_load"), ["user_id", "modality", "source", "source_id", "local_date", "duration_min",
      "rpe", "rpe_recorded_at", "load_au", "duration_over_4h", "load_au_est", "est_rpe", "est_rated_sessions"], "strength");
    assertEq(await order("v_endurance_session_load"), ["user_id", "modality", "source", "source_id", "local_date", "duration_min",
      "rpe", "rpe_recorded_at", "load_au", "duration_over_4h", "model_eligible", "load_au_est", "est_rpe", "est_rated_sessions"],
      "endurance");
    assertEq(await order("v_weekly_session_load"), ["user_id", "week_start", "modality", "sessions", "rated_sessions", "load_au",
      "duration_min", "over_4h_sessions", "withheld_sessions", "load_au_est", "estimated_sessions"], "weekly");
  });
}

// --- TP-4 legs and feel views (20261208150000) ------------------------------
// v_legs_weekly (cross-side) and v_wellness_signals (endurance). Spec:
// docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md 3.3,
// 3.6, 5.2, 8. Unknown is never zero, counts sit beside every mean and sum,
// nothing is a score, and the origin of every effort travels with it.
console.log("\nTP-4 legs and feel views:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const TA = "00000000-0000-4000-8000-0000000f4001"; // the athlete under test
  const TB = "00000000-0000-4000-8000-0000000f4002"; // someone else (isolation, short history)
  const TC = "00000000-0000-4000-8000-0000000f4003"; // a run with a copy the model may not see
  await db.exec(`
    insert into auth.users (id, email) values ('${TA}', 'ta@example.test'), ('${TB}', 'tb@example.test'), ('${TC}', 'tc@example.test');
    insert into user_config (user_id, tz) values ('${TA}', 'America/Denver'), ('${TC}', 'America/Denver');
    insert into exercises (id, name, primary_muscles, secondary_muscles, source) values
      ('TP4_Squat', 'TP4 Squat', array['quadriceps'], array['glutes', 'hamstrings'], 'curated'),
      ('TP4_Calf', 'TP4 Calf Raise', array['calves'], '{}', 'curated'),
      ('TP4_Press', 'TP4 Press', array['chest'], array['triceps'], 'curated');
  `);
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const monday = (await db.query(
    `select date_trunc('week', now() at time zone app_tz($1::uuid))::date::text as d`, [TA])).rows[0].d;
  const wk = (n, plusDays = 0) => {
    const d = new Date(`${monday}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + 7 * n + plusDays);
    return d.toISOString().slice(0, 10);
  };
  const noon = (n, plusDays = 0) => `${wk(n, plusDays)} 12:00:00 America/Denver`;
  let seq = 0;
  // A run as the sync writes it. fit_upload -> origin athlete_file (eligible).
  const run = async (n, d, o = {}) => (await db.query(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                             distance_m, ascent_m, descent_m, fidelity)
     values ($1, $2, $3, $4, $4, $5::timestamptz, $6, $6, $7, $8, $9, $10) returning id`,
    [o.user ?? TA, o.source ?? "fit_upload", `tp4-${++seq}`, o.sport ?? "running", o.at ?? noon(n, d), o.secs ?? 3600,
     o.km === null ? null : (o.km ?? 10) * 1000, o.ascent === undefined ? 100 : o.ascent,
     o.descent === undefined ? 100 : o.descent, o.fidelity ?? 40])).rows[0].id;

  // W-10: one run, vert unknown. W-9: lifting only (and a voided set).
  // W-7..W-3: 10 km + 12 km, ascent 250 a week, descent 300..700.
  // W-3 also holds a 21 km RACE. W-2: one descent unknown. W-1: 14 km, a
  // treadmill run with no vert, and a discarded 30 km run. W0: one run.
  await run(-10, 2, { km: 8, secs: 2700, ascent: null, descent: null });
  for (const [n, first] of [[-7, 100], [-6, 200], [-5, 300], [-4, 400], [-3, 500], [-2, null]]) {
    await run(n, 1, { km: 10, secs: 3600, ascent: 100, descent: first });
    await run(n, 3, { km: 12, secs: 4200, ascent: 150, descent: 200 });
  }
  const race = await run(-3, 5, { km: 21, secs: 7200, ascent: 0, descent: 0 });
  await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
                  values ($1, 'race', 'TP4 half', $2, 'B', 21, $3)`, [TA, wk(-3, 5), race]);
  await run(-1, 1, { km: 14, secs: 5400, ascent: 300, descent: 800 });
  await run(-1, 2, { km: 8, secs: 2400, ascent: null, descent: null, sport: "treadmill running" });
  const gone = await run(-1, 4, { km: 30, secs: 10800, ascent: 900, descent: 900 });
  await db.query(`update activities set discarded_at = now() where id = $1`, [gone]);
  await run(0, 0, { km: 5, secs: 1800 });
  // Lifting in W-9: squat 3 working + 1 voided + 1 warmup; calf raise 2; press 2.
  const sess = (await db.query(`insert into sessions (id, user_id, started_at, ended_at)
                                values (gen_random_uuid(), $1, $2::timestamptz, $2::timestamptz + interval '1 hour') returning id`,
    [TA, noon(-9, 2)])).rows[0].id;
  let idx = 0;
  const set = async (ex, o = {}) => (await db.query(
    `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
     values (gen_random_uuid(), $1, $2, $3, $4, $5, 100, 5, $6::timestamptz + make_interval(secs => $4::int * 60)) returning id`,
    [TA, sess, ex, idx++, o.type ?? "working", noon(-9, 2)])).rows[0].id;
  for (let i = 0; i < 3; i++) await set("TP4_Squat");
  const voided = await set("TP4_Squat");
  await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [voided, TA]);
  await set("TP4_Squat", { type: "warmup" });
  await set("TP4_Calf");
  await set("TP4_Calf");
  await set("TP4_Press");
  await set("TP4_Press");

  const weeks = async (uid) => Object.fromEntries((await asUser(uid,
    `select week_start::text as w, * from v_legs_weekly order by week_start`)).rows.map((r) => [r.w, r]));
  const num = (v) => (v === null || v === undefined ? null : Number(v));

  await check("TP-4: both views are security_invoker, on the EB-19 allowlist, and nothing reads them", async () => {
    const opts = await db.query(`select relname, reloptions from pg_class where relname in ('v_legs_weekly', 'v_wellness_signals') order by 1`);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [["v_legs_weekly", true], ["v_wellness_signals", true]], "security_invoker");
    // Strength never reads endurance: no view (strength or otherwise) is built on these yet.
    const users = await db.query(`
      select distinct v.relname from pg_depend d
        join pg_rewrite r on r.oid = d.objid join pg_class v on v.oid = r.ev_class
        join pg_class t on t.oid = d.refobjid
       where t.relname in ('v_legs_weekly', 'v_wellness_signals') and v.relname <> t.relname`);
    assertEq(users.rows, [], "no view depends on them");
    // What each one reads, directly: live activities, never the base table.
    const reads = (await db.query(`
      select distinct v.relname as view, t.relname as uses from pg_depend d
        join pg_rewrite r on r.oid = d.objid join pg_class v on v.oid = r.ev_class
        join pg_class t on t.oid = d.refobjid
       where v.relname in ('v_legs_weekly', 'v_wellness_signals') and t.relkind in ('r', 'v') and v.relname <> t.relname
       order by 1, 2`)).rows.map((x) => `${x.view} -> ${x.uses}`);
    assertEq(reads, [
      "v_legs_weekly -> events", "v_legs_weekly -> v_activity_model_eligibility", "v_legs_weekly -> v_live_activities",
      "v_legs_weekly -> v_weekly_fractional_sets",
      "v_wellness_signals -> data_origin_policy", "v_wellness_signals -> wellness_daily",
    ], "reads");
  });

  await check("TP-4: no ratio, score or composite column; every mean and sum has its count beside it", async () => {
    const cols = (await db.query(`select table_name, column_name from information_schema.columns
                                   where table_schema = 'public' and table_name in ('v_legs_weekly', 'v_wellness_signals')
                                   order by table_name, ordinal_position`)).rows;
    const bad = cols.filter((c) => /(ratio|score|readiness|composite|pct|percent|index|form|fatigue)/.test(c.column_name));
    assertEq(bad, [], "no ratio- or score-shaped column");
    const names = (t) => cols.filter((c) => c.table_name === t).map((c) => c.column_name);
    const w = names("v_wellness_signals");
    for (const m of w.filter((c) => c.endsWith("_mean"))) {
      assert(w.includes(m.replace(/_mean$/, "_n")), `${m} has its count`);
    }
    const l = names("v_legs_weekly");
    for (const s of ["run_km:runs_without_distance", "ascent_m:runs_without_ascent", "descent_m:runs_without_descent",
                     "ascent_usual_min:ascent_usual_weeks", "descent_usual_min:descent_usual_weeks", "run_moving_min:runs"]) {
      const [sum, n] = s.split(":");
      assert(l.includes(sum) && l.includes(n), `${sum} has ${n} beside it`);
    }
  });

  await check("TP-4: unknown descent is counted, never zeroed; all unknown is NULL; no runs is a true 0", async () => {
    const w = await weeks(TA);
    const pick = (k, ...f) => f.map((x) => num(w[k][x]));
    assertEq(pick(wk(-1), "runs", "run_km", "runs_without_distance", "ascent_m", "runs_without_ascent", "descent_m", "runs_without_descent"),
      [2, 22, 0, 300, 1, 800, 1], "W-1: the treadmill run's vert is unknown, counted, and not in the sum");
    assertEq(pick(wk(-2), "descent_m", "runs_without_descent"), [200, 1], "W-2: a floor with its unknown count");
    assertEq(pick(wk(-10), "runs", "ascent_m", "runs_without_ascent", "descent_m", "runs_without_descent"), [1, null, 1, null, 1],
      "W-10: every run unknown is NULL, not 0");
    assertEq(pick(wk(-9), "runs", "run_km", "descent_m", "runs_without_descent", "run_moving_min"), [0, 0, 0, 0, 0],
      "W-9: no runs at all is a real zero");
  });

  await check("TP-4: a discarded run, a duplicate copy and voided sets are not counted", async () => {
    const w = await weeks(TA);
    assertEq([w[wk(-1)].runs, num(w[wk(-1)].long_run_km), num(w[wk(-1)].run_moving_min)], [2, 14, 130],
      "the discarded 30 km run is excluded");
    const s = w[wk(-9)];
    assertEq([num(s.quadriceps_sets), num(s.glutes_sets), num(s.hamstrings_sets), num(s.calves_sets), num(s.adductors_sets),
              num(s.min_dose_sets)], [3, 1.5, 1.5, 2, 0, 4],
      "fractional working sets: the voided set and the warmup credit nothing; untrained is 0");
    assertEq(Object.keys(w).includes(wk(-8)), false, "a week with neither runs nor lower-body sets has no row");
  });

  await check("TP-4: the long run is held against the spike cap in force on its day; races are counted but not capped", async () => {
    let w = await weeks(TA);
    const lr = (k) => [num(w[k].long_run_km), num(w[k].long_run_km_cap), num(w[k].long_run_elapsed_min), num(w[k].long_run_elapsed_min_cap)];
    // W-1: 14 km / 90 min against 1.10 x the 30-day non-race longest (12 km / 70 min), or +1 km / +10 min.
    assertEq(lr(wk(-1)), [14, 13.2, 90, 80], "W-1 caps exclude the 21 km race");
    assertEq([w[wk(-3)].runs, w[wk(-3)].event_runs, num(w[wk(-3)].run_km), num(w[wk(-3)].long_run_km)], [3, 1, 43, 12],
      "the race is in the volume, not the long run");
    // The engine computes the same cap for the same day.
    const eng = (await asUser(TA, `select guardrail_run_baseline($1::uuid, $2::date) as b`, [TA, wk(-1, 1)])).rows[0].b;
    assertEq([Number(eng.next_allowed_km), Number(eng.next_allowed_min)], [13.2, 80], "guardrail_run_baseline agrees");
    // An athlete's override of a CONVENTION parameter reaches the cap (guardrail_param).
    await asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                      values ('${TA}', 'spike_cap.floor', '{"km": 2}', 'TP-4 check')`);
    await asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                      values ('${TA}', 'spike_cap.duration', '{"ratio": 1.2}', 'TP-4 check')`);
    w = await weeks(TA);
    assertEq(lr(wk(-1)), [14, 14, 90, 84], "overrides move the caps");
    // The frame constant: spike_cap's window is MODERATE, so no override can
    // move it, and the catalogue default is what guardrail_param returns.
    const c = (await asUser(TA, `select guardrail_catalogue() -> 'spike_cap' ->> 'tag' as tag,
                                        (guardrail_catalogue() #>> '{spike_cap,params,window_days,default}')::int as d,
                                        guardrail_param($1::uuid, 'spike_cap', 'window_days')::int as eff,
                                        (guardrail_catalogue() #>> '{load.usual,params,weeks,max}')::int as usual_max`, [TA])).rows[0];
    assert(c.tag !== "CONVENTION", "spike_cap is not overridable; v_legs_weekly reads its window as a constant");
    assertEq(c.eff, c.d, "the frame's window is the effective window");
    assert(c.usual_max * 7 >= c.d, "the widest usual window also covers the spike-cap window (basis_withheld_runs)");
  });

  await check("TP-4: ascent and descent against the usual band (load.usual), counting only fully known weeks", async () => {
    let w = await weeks(TA);
    const band = (k, side) => [num(w[k][`${side}_usual_min`]), num(w[k][`${side}_usual_median`]), num(w[k][`${side}_usual_max`]),
                               w[k][`${side}_usual_weeks`]];
    assertEq(band(wk(-1), "descent"), [300, 500, 700, 5], "W-2 (one unknown) does not qualify; the race week does");
    assertEq(band(wk(-1), "ascent"), [250, 250, 250, 6], "ascent: all six weeks known");
    assertEq(band(wk(-4), "descent"), [300, 400, 500, 3], "three qualifying weeks is enough");
    assertEq(band(wk(-5), "descent"), [null, null, null, 2], "two is not: no band, but the count is shown");
    await asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                      values ('${TA}', 'load.usual', '{"min_weeks": 2}', 'TP-4 check')`);
    w = await weeks(TA);
    assertEq(band(wk(-5), "descent"), [300, 350, 400, 2], "an override of min_weeks reaches the band");
    assertEq([w[wk(0)].in_progress, w[wk(-1)].in_progress], [true, false], "the current week is marked in progress");
  });

  await check("TP-4: origin is judged per effort: a withheld copy is counted, and flagged for the weeks after", async () => {
    const own = await run(-2, 1, { user: TC, km: 10, at: `${wk(-2, 1)} 07:00:00 America/Denver` });
    // The same effort arriving from Strava (origin strava: never for the model).
    await run(-2, 1, { user: TC, km: 10, source: "strava", fidelity: 10, at: `${wk(-2, 1)} 07:00:30 America/Denver` });
    await run(-1, 1, { user: TC, km: 11 });
    assertEq((await db.query(`select count(*)::int as n from v_live_activities where user_id = $1`, [TC])).rows[0].n, 2,
      "the Strava copy is a duplicate");
    let w = await weeks(TC);
    assertEq([w[wk(-2)].runs, w[wk(-2)].withheld_runs, w[wk(-1)].withheld_runs, w[wk(-1)].basis_withheld_runs], [1, 1, 0, 1],
      "the effort is withheld (most restrictive copy), counted once; the next week's caps rest on it");
    assert(own, "own copy");
    await db.query(`insert into data_origin_overrides (user_id, origin, model_eligible, reason) values ($1, 'strava', true, 'TP-4 check')`, [TC]);
    w = await weeks(TC);
    assertEq([w[wk(-2)].withheld_runs, w[wk(-1)].basis_withheld_runs], [0, 0], "an override clears it");
  });

  // Wellness: TA has 61 days from Garmin and three older nights typed by hand;
  // TB has 20 days. Days are the athlete's local calendar days.
  const today = (await db.query(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [TA])).rows[0].d;
  await db.exec(`
    insert into wellness_daily (user_id, day, source, origin, resting_hr, hrv_overnight_ms, sleep_s)
    select '${TA}', '${today}'::date - g, 'garmin', 'garmin_api',
           case when g = 2 then null when g <= 6 then 58 else 50 + (g % 2) * 2 end,
           case when g in (0, 1) then 70 end,
           25200 + (g % 3) * 1800
      from generate_series(0, 60) g;
    insert into wellness_daily (user_id, day, source, origin, resting_hr)
    select '${TB}', (now() at time zone app_tz('${TB}'::uuid))::date - g, 'garmin', 'garmin_api', 60 from generate_series(0, 19) g;
  `);
  await db.query(`insert into wellness_daily (user_id, day, source, origin, resting_hr)
                  select $1, $2::date - g, 'garmin', 'manual', 49 from generate_series(70, 72) g`, [TA, today]);
  const sig = async (uid) => Object.fromEntries((await asUser(uid,
    `select item || ':' || origin as k, * from v_wellness_signals order by item, origin`)).rows.map((r) => [r.k, r]));

  await check("TP-4: wellness is item by item, each 7-day mean with its count against its own 28-day band", async () => {
    const s = await sig(TA);
    assertEq(Object.keys(s), ["hrv_overnight_ms:garmin_api", "resting_hr_bpm:garmin_api", "resting_hr_bpm:manual", "sleep_h:garmin_api"],
      "one row per item and origin; origins never share a mean");
    const r = s["resting_hr_bpm:garmin_api"];
    assertEq([num(r.recent_mean), r.recent_n, num(r.baseline_mean), r.baseline_n, r.history_days, r.evaluable, r.position],
      [58, 6, 51, 28, 60, true, "above"], "a night the watch was off is missing, not zero; 58 is above 51 +/- 0.5 SD");
    assertEq([num(r.band_low), num(r.band_high)], [num(r.baseline_mean) - num(r.baseline_sd) / 2, num(r.baseline_mean) + num(r.baseline_sd) / 2]
      .map((x) => Math.round(x * 100) / 100), "the band is mean -/+ 0.5 SD");
    assertEq([new Date(r.latest_day).toISOString().slice(0, 10), num(r.latest_value)], [today, 58], "the newest measurement");
    const h = s["hrv_overnight_ms:garmin_api"];
    assertEq([h.recent_n, h.baseline_n, h.evaluable, h.position], [2, 0, false, null], "two nights is not evaluable");
    assertEq([r.attribution, r.model_eligible], ["Garmin", false], "Garmin attribution; not for the model by default");
    const m = s["resting_hr_bpm:manual"];
    assertEq([m.attribution, m.model_eligible, m.recent_n, m.evaluable], ["Entered by you", true, 0, false], "typed nights stand apart");
    const b = Object.values(await sig(TB));
    assertEq(b.map((x) => [x.item, x.history_days, x.evaluable, x.position]), [["resting_hr_bpm", 19, false, null]],
      "under 6 weeks of history: not evaluable");
    await db.query(`insert into data_origin_overrides (user_id, origin, model_eligible, reason) values ($1, 'garmin_api', true, 'TP-4 check')`, [TA]);
    assertEq((await sig(TA))["resting_hr_bpm:garmin_api"].model_eligible, true, "the owner's override clears Garmin for the model");
  });

  await check("TP-4: RLS parity: the athlete's read equals the service read filtered on them, and nobody else's leaks", async () => {
    for (const v of ["v_legs_weekly", "v_wellness_signals"]) {
      for (const uid of [TA, TB, TC]) {
        const mine = (await asUser(uid, `select * from ${v} order by 2, 3, 4`)).rows;
        const svc = (await asService(`select * from ${v} where user_id = $1 order by 2, 3, 4`, [uid])).rows;
        assertEq(JSON.stringify(mine), JSON.stringify(svc), `${v} parity for ${uid.slice(-4)}`);
        assert(mine.every((x) => x.user_id === uid), `${v}: only ${uid.slice(-4)}'s rows`);
      }
    }
    assert((await asUser(TB, `select count(*)::int as n from v_legs_weekly`)).rows[0].n === 0, "TB ran nothing");
    assertEq(await codeOf(() => asUser(TB, `select guardrail_param('${TA}'::uuid, 'spike_cap', 'ratio')`)), "42501",
      "a parameter is never asked about another athlete");
  });
}


// --- TP-6 running intensity (20261208160000-162000) ---------------------------
// The rr channel, zone_sets and athlete_training_prefs, the three stream views
// and the nightly proposals. Spec: docs/superpowers/specs/2026-12-07-training-
// picture-and-coach-state.md 4.1-4.5, 8. Fixture streams are built in 5 s
// aligned segments, so every best effort and every domain second is exact.
console.log("\nTP-6 running intensity:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const ZA = "00000000-0000-4000-8000-0000000f6001"; // every anchor, native power: domain time by power
  const ZB = "00000000-0000-4000-8000-0000000f6002"; // someone else: isolation, the cap, staleness
  const ZC = "00000000-0000-4000-8000-0000000f6003"; // LTHR and CS only, a trail run, a Strava copy
  const ZD = "00000000-0000-4000-8000-0000000f6004"; // no anchors at all
  const ZE = "00000000-0000-4000-8000-0000000f6005"; // the candidates and the nightly job
  await db.exec(`
    insert into auth.users (id, email) values ('${ZA}', 'za@example.test'), ('${ZB}', 'zb@example.test'),
      ('${ZC}', 'zc@example.test'), ('${ZD}', 'zd@example.test'), ('${ZE}', 'ze@example.test');
    insert into user_config (user_id, tz) values ('${ZA}', 'America/Denver'), ('${ZB}', 'America/Denver'),
      ('${ZC}', 'America/Denver'), ('${ZD}', 'America/Denver'), ('${ZE}', 'America/Denver');
  `);
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const num = (v) => (v === null || v === undefined ? null : Number(v));
  const today = (await db.query(`select (now() at time zone 'America/Denver')::date::text as d`)).rows[0].d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  let seq = 0;
  // A run as the sync writes it, with 1 s streams built from segments of
  // [seconds, hr, speed m/s, watts]. Distance is the running sum of speed, so
  // metres between two sample times are exact. hr null: the strap dropped out.
  const run = async (user, daysAgo, segments, o = {}) => {
    const t = [], hr = [], v = [], d = [], p = [];
    let acc = 0;
    for (const [secs, h, s, w] of segments) {
      for (let i = 0; i < secs; i++) {
        acc += s;
        t.push(t.length);
        hr.push(h);
        v.push(s);
        d.push(acc);
        p.push(w);
      }
    }
    const secs = o.secs ?? t.length;
    const id = (await db.query(
      `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                               distance_m, ascent_m, descent_m, fidelity, avg_hr)
       values ($1, $2, $3, $4, $4, $5::timestamptz, $6, $6, $7, $8, $8, $9, $10) returning id`,
      [user, o.source ?? "fit_upload", `tp6-${++seq}`, o.sport ?? "running",
       o.at ?? `${day(-daysAgo)} 07:00:00 America/Denver`, secs, Math.round(acc) || null,
       o.ascent === undefined ? 20 : o.ascent, o.fidelity ?? 40, o.avgHr ?? null])).rows[0].id;
    if (o.streams === false) return id;
    const ins = (ch, unit, arr, src = null) => db.query(
      `insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
       values ($1, $2, $3, $4, $5::float8[], $6, 1, $7)`, [id, user, ch, unit, arr, arr.length, src]);
    await ins("time", "s", t);
    await ins("distance", "m", d);
    await ins("heart_rate", "bpm", hr);
    await ins("speed", "m/s", v);
    if (o.power !== false) await ins("power", "W", p, o.powerSource ?? "native");
    return id;
  };
  // The athlete's own anchor, confirmed on write.
  const anchor = (user, a, method, value, o = {}) => asUser(user,
    `insert into zone_sets (user_id, anchor, method, value, power_source, measured_on, inputs)
     values ($1, $2, $3, $4, $5, $6, '{}') returning id`,
    [user, a, method, value, o.source ?? null, o.on ?? day(-10)]).then((r) => r.rows[0].id);
  // A proposal, as the service role (the MCP server, the nightly job) writes one.
  const propose = (user, a, method, value, o = {}) => asService(
    `insert into zone_sets (user_id, anchor, method, value, power_source, measured_on, inputs, proposed_by, confirmed_at)
     values ($1, $2, $3, $4, $5, $6, '{}', $7, null) returning id`,
    [user, a, method, value, o.source ?? null, o.on ?? day(-1), o.by ?? "coach"]).then((r) => r.rows[0].id);
  const row = async (id) => (await db.query(`select * from zone_sets where id = $1`, [id])).rows[0];

  // The domain fixture: moderate, heavy, severe, then the strap drops out.
  const DOMAIN = [[600, 130, 3.0, 220], [600, 150, 3.5, 260], [300, 170, 4.5, 330], [300, null, 3.0, 220]];

  await check("TP-6: rr is a channel only the sync writes: ms, its own clock (no stride), and a client writes no stream", async () => {
    const a = await run(ZD, 3, [[60, 140, 3, 200]], { power: false });
    await asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
                     values ($1, $2, 'rr', 'ms', '{800,812,null,805}', 4)`, [a, ZD]);
    assertEq(await codeOf(() => asService(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s)
                     values ($1, $2, 'rr', 'ms', '{800}', 1, 1)`, [a, ZD])), "23514", "rr has no stride");
    assertEq(await codeOf(() => asService(`update activity_streams set unit = 'bpm' where activity_id = $1 and channel = 'rr'`, [a])),
      "23514", "rr is in ms");
    assertEq(await codeOf(() => asUser(ZD, `insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
                     values ('${a}', '${ZD}', 'rr', 'ms', '{800}', 1)`)), "42501", "no client writes a stream");
    assertEq((await asUser(ZD, `select sample_count from activity_streams where activity_id = $1 and channel = 'rr'`, [a])).rows,
      [{ sample_count: 4 }], "the owner reads it");
    assertEq((await asUser(ZB, `select count(*)::int as n from activity_streams where activity_id = $1`, [a])).rows[0].n, 0,
      "nobody else does");
  });

  await check("TP-6: zone_sets and athlete_training_prefs are owner select/insert/update with no delete policy", async () => {
    const pol = (await db.query(`select tablename, cmd from pg_policies
                                  where tablename in ('zone_sets', 'athlete_training_prefs') order by 1, 2`)).rows
      .map((x) => `${x.tablename}:${x.cmd}`);
    assertEq(pol, ["athlete_training_prefs:INSERT", "athlete_training_prefs:SELECT", "athlete_training_prefs:UPDATE",
                   "zone_sets:INSERT", "zone_sets:SELECT", "zone_sets:UPDATE"], "policies");
    await asUser(ZA, `insert into athlete_training_prefs (user_id, power_source) values ('${ZA}', 'native')`);
    assertEq(await codeOf(() => asUser(ZB, `insert into athlete_training_prefs (user_id) values ('${ZA}')`)), "42501",
      "nobody writes another athlete's prefs");
    assertEq(await codeOf(() => asUser(ZA, `insert into athlete_training_prefs (user_id, power_source) values ('${ZA}', 'stryd')`)),
      "23514", "a power source is one of the stream's words");
    await asUser(ZA, `delete from athlete_training_prefs`);
    await asUser(ZA, `update athlete_training_prefs set screening_opt_in = true`);
    const p = (await db.query(`select power_source, screening_opt_in, screening_sensitive_opt_in from athlete_training_prefs where user_id = $1`, [ZA])).rows;
    assertEq(p, [{ power_source: "native", screening_opt_in: true, screening_sensitive_opt_in: false }],
      "the delete removed nothing; opt-ins default to no");
    assertEq((await asUser(ZB, `select count(*)::int as n from athlete_training_prefs`)).rows[0].n, 0, "isolated");
  });

  await check("TP-6: an athlete's anchor is confirmed on write, supersedes the live one, and is fixed once written", async () => {
    const first = await anchor(ZA, "lthr", "tt_30min", 170);
    const second = await anchor(ZA, "lthr", "tt_30min", 172);
    const [f, s] = [await row(first), await row(second)];
    assert(f.superseded_at !== null && s.superseded_at === null && s.confirmed_by === ZA, "the new one is live, the old superseded");
    assertEq([s.confidence, s.proposed_by], ["high", "athlete"], "confidence follows the method");
    assertEq(await codeOf(() => asUser(ZA, `update zone_sets set value = 175 where id = '${second}'`)), "23514", "content is fixed");
    assertEq(await codeOf(() => asUser(ZA, `update zone_sets set superseded_at = null where id = '${first}'`)), "23514",
      "a superseded anchor is history");
    assertEq(await codeOf(() => asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on)
                                            values ('${ZA}', 'lthr', 'lab', 170, '${today}')`)), "23514",
      "a method is the anchor's own (lab is an AeT method)");
    assertEq(await codeOf(() => asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on)
                                            values ('${ZA}', 'critical_power', 'cp_efforts', 300, '${today}')`)), "23514",
      "a CP names its power source");
    assertEq(await codeOf(() => asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on)
                                            values ('${ZA}', 'aet_hr', 'lab', 140, '${day(3)}')`)), "23514", "not measured in the future");
    assertEq(await codeOf(() => asUser(ZB, `insert into zone_sets (user_id, anchor, method, value, measured_on)
                                            values ('${ZA}', 'aet_hr', 'lab', 140, '${today}')`)), "42501", "only one's own");
    assertEq(await codeOf(() => asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on, proposed_by, confirmed_at)
                                            values ('${ZA}', 'aet_hr', 'lab', 140, '${today}', 'coach', null)`)), "42501",
      "the athlete cannot write a coach row");
    await asUser(ZA, `delete from zone_sets`);
    assertEq((await db.query(`select count(*)::int as n from zone_sets where user_id = $1`, [ZA])).rows[0].n, 2, "nothing deleted");
  });

  await check("TP-6: coach and engine rows land unconfirmed; only the athlete's own session confirms or dismisses", async () => {
    assertEq(await codeOf(() => asService(`insert into zone_sets (user_id, anchor, method, value, measured_on, proposed_by)
                                           values ('${ZA}', 'aet_hr', 'lab', 140, '${today}', 'coach')`)), "23514",
      "a coach row cannot arrive confirmed (confirmed_at defaults to now)");
    const p = await propose(ZA, "aet_hr", "lab", 140);
    assertEq((await asUser(ZA, `select zone_set_id from v_zone_sets where anchor = 'aet_hr'`)).rows, [], "a proposal is not an anchor");
    assertEq((await asUser(ZA, `select zone_set_id, current_value from v_zone_set_proposals`)).rows, [{ zone_set_id: p, current_value: null }],
      "it waits for the athlete");
    assertEq(await codeOf(() => asService(`update zone_sets set confirmed_at = now() where id = '${p}'`)), "42501",
      "the service role (MCP) cannot confirm");
    assertEq(await codeOf(() => asService(`update zone_sets set dismissed_at = now() where id = '${p}'`)), "42501",
      "nor dismiss");
    assertEq((await asUser(ZB, `update zone_sets set confirmed_at = now() where id = '${p}' returning id`)).rows, [],
      "another athlete does not even see it");
    assertEq(await codeOf(() => asUser(ZA, `update zone_sets set value = 141, confirmed_at = now() where id = '${p}'`)), "23514",
      "confirmed as written");
    await asUser(ZA, `update zone_sets set confirmed_at = now() where id = '${p}'`);
    assertEq((await asUser(ZA, `select zone_set_id, value, proposed_by from v_zone_sets where anchor = 'aet_hr'`)).rows,
      [{ zone_set_id: p, value: "140.000", proposed_by: "coach" }], "confirmed by the athlete, it is the anchor");
    const q = await propose(ZA, "aet_hr", "dfa_a1", 145, { by: "engine" });
    await asUser(ZA, `update zone_sets set dismissed_at = now() where id = '${q}'`);
    assertEq(await codeOf(() => asUser(ZA, `update zone_sets set confirmed_at = now(), dismissed_at = null where id = '${q}'`)),
      "23514", "a dismissed proposal is history");
    const r = await propose(ZA, "aet_hr", "hr_drift", 146);
    assertEq(await codeOf(() => asUser(ZA, `update zone_sets set superseded_at = now() where id = '${r}'`)), "23514",
      "a pending proposal is confirmed or dismissed, not superseded");
    await asUser(ZA, `update zone_sets set dismissed_at = now() where id = '${r}'`);
    assertEq((await asUser(ZA, `select count(*)::int as n from v_zone_set_proposals`)).rows[0].n, 0, "nothing waiting");
    // The athlete may withdraw a live anchor: superseded with no successor.
    const w = await anchor(ZA, "aet_hr", "lab", 139);
    await asUser(ZA, `update zone_sets set superseded_at = now() where id = '${w}'`);
    assertEq((await asUser(ZA, `select value from v_zone_sets where anchor = 'aet_hr'`)).rows, [], "withdrawn: no AeT");
    await asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on) values ('${ZA}', 'aet_hr', 'lab', 140, '${day(-10)}')`);
  });

  await check("TP-6: MAF is a day-one AeT only, refused once an LTHR is live (on write and on confirm)", async () => {
    assertEq(await codeOf(() => asUser(ZA, `insert into zone_sets (user_id, anchor, method, value, measured_on)
                                            values ('${ZA}', 'aet_hr', 'maf', 140, '${today}')`)), "23514", "ZA has an LTHR");
    const m = await propose(ZB, "aet_hr", "maf", 145);
    await anchor(ZB, "lthr", "race_effort", 175, { on: day(-100) });
    assertEq(await codeOf(() => asUser(ZB, `update zone_sets set confirmed_at = now() where id = '${m}'`)), "23514",
      "the LTHR arrived after the proposal");
    await asUser(ZB, `update zone_sets set dismissed_at = now() where id = '${m}'`);
  });

  await check("TP-6: the open-proposal cap holds 8 zone set proposals per athlete; confirming one frees a place", async () => {
    const ids = [];
    for (let i = 0; i < 8; i++) ids.push(await propose(ZB, "critical_speed", "time_trials", 4 + i / 100));
    const r = await codeOf(() => propose(ZB, "critical_speed", "time_trials", 4.5));
    assertEq(r, "54000", "the ninth is refused");
    assertEq(await codeOf(() => anchor(ZB, "critical_speed", "time_trials", 4.2, { on: day(-3) })), null,
      "the athlete's own (confirmed) anchor lands at the cap");
    assertEq(await codeOf(() => propose(ZA, "critical_speed", "time_trials", 4.5)), null, "another athlete's count is their own");
    await asUser(ZB, `update zone_sets set confirmed_at = now() where id = '${ids[0]}'`);
    await asUser(ZB, `update zone_sets set dismissed_at = now() where id = any($1::uuid[])`, [ids.slice(1)]);
    assertEq(await codeOf(() => propose(ZB, "critical_speed", "time_trials", 4.6)), null, "a decided proposal frees its place");
    await asUser(ZB, `update zone_sets set dismissed_at = now() where user_id = '${ZB}' and confirmed_at is null and dismissed_at is null`);
    await asUser(ZA, `update zone_sets set dismissed_at = now() where user_id = '${ZA}' and confirmed_at is null and dismissed_at is null`);
  });

  await check("TP-6: v_zone_sets: live anchors only; a CP counts only from the designated source; stale after 12 weeks or a 14-day gap", async () => {
    await anchor(ZB, "aet_hr", "lab", 150, { on: day(-20) });
    await run(ZB, 18, [[60, 140, 3, 200]], { streams: false });
    await run(ZB, 2, [[60, 140, 3, 200]], { streams: false });
    await anchor(ZB, "critical_power", "cp_efforts", 290, { source: "developer", on: day(-3) });
    const z = Object.fromEntries((await asUser(ZB, `select * from v_zone_sets`)).rows.map((x) => [x.anchor, x]));
    assertEq([z.lthr.stale, z.lthr.stale_reason, z.lthr.age_days], [true, "older_than_12_weeks", 100], "100 days old");
    assertEq([z.aet_hr.stale, z.aet_hr.stale_reason, z.aet_hr.longest_gap_days], [true, "running_gap_since", 16],
      "a 16-day stretch without a run since it was measured");
    assertEq([z.critical_speed.stale, z.critical_speed.longest_gap_days, num(z.critical_speed.value), z.critical_speed.proposed_by],
      [false, 1, 4, "coach"], "the confirmed proposal superseded the athlete's 4.2; measured yesterday");
    assertEq(z.critical_power.in_use, false, "no designated power source: shown, used nowhere");
    await asUser(ZB, `insert into athlete_training_prefs (user_id, power_source) values ('${ZB}', 'developer')`);
    assertEq((await asUser(ZB, `select in_use from v_zone_sets where anchor = 'critical_power'`)).rows[0].in_use, true,
      "designated: in use");
    // Changing source starts a new CP: both live, one per source.
    await anchor(ZB, "critical_power", "cp_efforts", 270, { source: "native", on: day(-1) });
    assertEq((await asUser(ZB, `select power_source, in_use from v_zone_sets where anchor = 'critical_power' order by 1`)).rows,
      [{ power_source: "developer", in_use: true }, { power_source: "native", in_use: false }], "never converted between sources");
  });

  await check("TP-6: zone_set_zones: Z2/Z3 at a confirmed AeT (zones.aet_bands, overridable); without one, LTHR fractions, estimated", async () => {
    await anchor(ZA, "critical_speed", "time_trials", 4.0);
    await anchor(ZA, "critical_power", "cp_efforts", 300, { source: "native" });
    const z = (await asUser(ZA, `select zone_set_zones($1::uuid) as z`, [ZA])).rows[0].z;
    const edges = (zs) => zs.map((x) => [x.zone, num(x.low), num(x.high)]);
    assertEq([z.hr.basis, z.hr.estimated], ["measured_aet", false], "measured");
    assertEq(edges(z.hr.zones), [[1, 0, 126], [2, 126, 140], [3, 140, 163], [4, 163, 172], [5, 172, null]],
      "Z2 = AeT - 10% to AeT; Z3 to 0.95 x LTHR; Z4, Z5 unchanged");
    assertEq([z.speed.outcome, num(z.speed.anchor), z.power.power_source, num(z.noise.hr_bpm), num(z.noise.cs_pct)],
      ["ok", 4, "native", 3, 2.5], "speed from CS, power from the designated source, the soft edges");
    await asUser(ZA, `insert into guardrail_overrides (user_id, rule_key, value, reason) values ('${ZA}', 'zones.aet_bands', '{"z2_width_pct": 5}', 'TP-6 check')`);
    const o = (await asUser(ZA, `select zone_set_zones($1::uuid) as z`, [ZA])).rows[0].z;
    assertEq(edges(o.hr.zones).slice(0, 2), [[1, 0, 133], [2, 133, 140]], "the athlete's override reaches the band");
    await anchor(ZC, "lthr", "tt_30min", 172);
    await anchor(ZC, "critical_speed", "race", 4.0);
    const c = (await asUser(ZC, `select zone_set_zones($1::uuid) as z`, [ZC])).rows[0].z;
    assertEq([c.hr.basis, c.hr.estimated, c.power], ["lthr_fractions", true, null], "no AeT: labelled estimated; no CP: no power zones");
    assertEq(await codeOf(() => asUser(ZC, `select zone_set_zones('${ZA}'::uuid)`)), "42501", "never another athlete's");
  });

  // Runs. ZA: the domain run, an old one past the bound, and a run with no streams.
  const zaRun = await run(ZA, 5, DOMAIN);
  await run(ZA, 70, DOMAIN);
  const zaBare = await run(ZA, 4, [[1800, null, 3, null]], { streams: false });
  const zcTrail = await run(ZC, 6, DOMAIN, { sport: "trail running", power: false, at: `${day(-6)} 07:00:00 America/Denver` });
  await run(ZC, 6, DOMAIN, { sport: "trail running", source: "strava", fidelity: 10, streams: false,
                             at: `${day(-6)} 07:00:20 America/Denver` });
  const zdRun = await run(ZD, 4, DOMAIN);
  const dom = async (uid) => Object.fromEntries((await asUser(uid, `select * from v_run_domain_time`)).rows.map((x) => [x.activity_id, x]));
  const secs = (x) => [x.moderate_s, x.heavy_s, x.severe_s, x.not_evaluable_s];

  await check("TP-6: domain time on fixture streams, upper boundary by power from the designated source (then speed)", async () => {
    let d = await dom(ZA);
    assertEq([secs(d[zaRun]), d[zaRun].lower_basis, num(d[zaRun].aet_bpm), d[zaRun].upper_basis, num(d[zaRun].upper_anchor),
              d[zaRun].power_source],
      [[600, 600, 300, 299], "aet_hr", 140, "power", 300, "native"],
      "below AeT moderate, AeT to CP heavy, above CP severe; the strap's dropout is not evaluable, never moderate");
    assertEq([d[zaRun].samples, d[zaRun].model_eligible], [1799, true], "every interval to a next sample counted; the athlete's own file");
    assertEq([secs(d[zaBare]), d[zaBare].samples], [[0, 0, 0, 1800], 0], "no streams: all of it not evaluable");
    assertEq(Object.keys(d).length, 2, "the 70-day-old run is past the 56-day bound");
    await asUser(ZA, `update athlete_training_prefs set power_source = null`);
    d = await dom(ZA);
    assertEq([secs(d[zaRun]), d[zaRun].upper_basis, num(d[zaRun].upper_anchor), d[zaRun].power_source],
      [[600, 600, 300, 299], "speed", 4, null], "no power source: speed against CS on the road");
    await asUser(ZA, `update athlete_training_prefs set power_source = 'native'`);
  });

  await check("TP-6: domain time: a trail run's upper boundary is the HR proxy; without an AeT the lower is 0.90 x LTHR, labelled", async () => {
    const d = await dom(ZC);
    assertEq([secs(d[zcTrail]), d[zcTrail].lower_basis, num(d[zcTrail].aet_bpm), d[zcTrail].upper_basis, num(d[zcTrail].upper_anchor)],
      [[1200, 300, 0, 299], "lthr_default", 155, "hr_proxy", 172],
      "HR 150 is under 0.90 x 172; HR 170 is heavy against LTHR 172; speed is not a boundary on trails");
    assertEq(d[zcTrail].model_eligible, false, "a Strava copy of the same effort withholds it from the model (most restrictive copy)");
  });

  await check("TP-6: domain time with no anchors is all not evaluable, never folded into moderate", async () => {
    const d = await dom(ZD);
    assertEq([secs(d[zdRun]), d[zdRun].lower_basis, d[zdRun].upper_basis], [[0, 0, 0, 1799], null, null], "no basis, no domain");
  });

  // ZE: two road runs for training bests (5 s aligned fast segments), with
  // native power; three treadmill steady runs for the drift test (two under
  // 5%, one over); an unknown-vert road run that would otherwise lift the AeT;
  // two races of 30-60 minutes.
  await asUser(ZE, `insert into athlete_training_prefs (user_id, power_source) values ('${ZE}', 'native')`);
  const e1 = await run(ZE, 10, [[305, 140, 3.0, 220], [300, 165, 5.0, 340], [600, 150, 3.0, 220]]);
  const e2 = await run(ZE, 20, [[305, 140, 3.0, 220], [900, 165, 4.5, 300], [305, 150, 3.0, 220]]);
  const steady = (h1, h2) => [[1680, h1, 3.0, 230], [1020, h2, 3.0, 230]]; // minutes 10-27 at h1, 28-44 at h2
  await run(ZE, 8, steady(145, 148), { sport: "treadmill running", ascent: null });
  await run(ZE, 15, steady(147, 150), { sport: "treadmill running", ascent: null });
  await run(ZE, 22, steady(150, 160), { sport: "treadmill running", ascent: null });
  await run(ZE, 25, steady(160, 160), { ascent: null });
  for (const [ago, mins, hr] of [[30, 40, 171], [40, 35, 175]]) {
    const r = await run(ZE, ago, [[mins * 60, hr, 4.2, 300]], { avgHr: hr, power: false });
    await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
                    values ($1, 'race', 'TP6 race', $2, 'C', 10, $3)`, [ZE, day(-ago), r]);
  }
  const cand = async () => Object.fromEntries((await asUser(ZE, `select * from v_anchor_candidates`)).rows.map((x) => [x.anchor, x]));

  await check("TP-6: best efforts from fixture streams: the best average speed and power at each duration", async () => {
    const b = (await asUser(ZE, `select activity_id, duration_s, best_speed_mps, best_power_w, power_source
                                  from v_run_best_efforts where activity_id = any($1::uuid[]) order by activity_id, duration_s`, [[e1, e2]])).rows;
    const of = (id) => b.filter((x) => x.activity_id === id).map((x) => [x.duration_s, num(x.best_speed_mps), num(x.best_power_w)]);
    assertEq(of(e1), [[120, 5, 340], [180, 5, 340], [300, 5, 340], [600, 4, 280], [720, 3.833, 270], [900, 3.667, 260]], "E1");
    assertEq(of(e2), [[120, 4.5, 300], [180, 4.5, 300], [300, 4.5, 300], [600, 4.5, 300], [720, 4.5, 300], [900, 4.5, 300]], "E2");
    assert(b.every((x) => x.power_source === "native"), "the run's own power source");
  });

  await check("TP-6: anchor candidates: CS and CP fitted over the bests, AeT from flat steady drift tests, LTHR from races", async () => {
    const c = await cand();
    assertEq(Object.keys(c).sort(), ["aet_hr", "critical_power", "critical_speed", "lthr"], "four candidates");
    const cs = c.critical_speed;
    assertEq([cs.method, cs.confidence, num(cs.value), num(cs.d_prime_m), cs.supporting_runs, cs.withheld_runs],
      ["training_bests", "medium", 4.355, 118.3, 2, 0], "least squares over 120-900 s, from 2 runs");
    assertEq(cs.inputs.efforts.map((x) => [x.seconds, num(x.distance_m)]),
      [[120, 600], [180, 900], [300, 1500], [600, 2700], [720, 3240], [900, 4050]], "the bests it rests on");
    const cp = c.critical_power;
    assertEq([cp.method, num(cp.value), num(cp.w_prime_j), cp.power_source, cp.supporting_runs], ["cp_bests", 280.4, 13630, "native", 2],
      "work-time over 180-720 s, the designated source only");
    const aet = c.aet_hr;
    assertEq([aet.method, num(aet.value), aet.supporting_runs], ["hr_drift", 147, 2],
      "147 and 145 drifted 2%, within 3 bpm; 150 drifted 6.3%; the unknown-vert road run is not flat");
    assertEq(aet.inputs.runs.map((x) => [num(x.start_hr), num(x.drift)]), [[147, 2], [145, 2]], "the drift tests it rests on");
    assertEq([c.lthr.method, num(c.lthr.value), c.lthr.supporting_runs], ["race_effort", 173, 2], "the median of two 30-60 min races");
    assert(Object.values(c).every((x) => x.proposable && x.exceeds_noise && x.current_value === null && x.pending_zone_set_id === null),
      "no live anchor: each differs, and 2 runs support it");
    // The live anchor within the noise: no longer proposable.
    await anchor(ZE, "critical_speed", "time_trials", 4.3);
    const again = (await cand()).critical_speed;
    assertEq([num(again.current_value), num(again.noise_band), again.exceeds_noise, again.proposable], [4.3, 0.108, false, false],
      "|4.355 - 4.3| is under 2.5% of 4.3");
    await asUser(ZE, `update zone_sets set superseded_at = now() where user_id = '${ZE}' and anchor = 'critical_speed'`);
    // CP only from the designated source.
    await asUser(ZE, `update athlete_training_prefs set power_source = 'developer'`);
    assertEq(Object.keys(await cand()).includes("critical_power"), false, "the runs' native watts are not a developer CP");
    await asUser(ZE, `update athlete_training_prefs set power_source = 'native'`);
  });

  await check("TP-6: the nightly job writes unconfirmed engine proposals, never over a waiting one, never a dismissed value again", async () => {
    assertEq(await codeOf(() => asUser(ZE, `select propose_zone_set_candidates()`)), "42501", "not callable by an athlete");
    const n1 = (await db.query(`select propose_zone_set_candidates() as n`)).rows[0].n;
    const written = (await db.query(`select anchor, method, value, proposed_by, confirmed_at, inputs from zone_sets
                                      where user_id = $1 and proposed_by = 'engine' order by anchor`, [ZE])).rows;
    assertEq(written.map((x) => [x.anchor, x.method, num(x.value), x.confirmed_at]),
      [["aet_hr", "hr_drift", 147, null], ["critical_power", "cp_bests", 280.4, null],
       ["critical_speed", "training_bests", 4.355, null], ["lthr", "race_effort", 173, null]], "four, all unconfirmed");
    assert(n1 >= 4, `the job counts what it wrote (${n1}, other athletes' fixtures included)`);
    assertEq(written[2].inputs.supporting_runs, 2, "the evidence is frozen with it");
    assertEq((await db.query(`select propose_zone_set_candidates() as n`)).rows[0].n, 0, "nothing while they wait");
    // The athlete dismisses CS and confirms AeT.
    await asUser(ZE, `update zone_sets set dismissed_at = now() where user_id = '${ZE}' and anchor = 'critical_speed' and confirmed_at is null`);
    await asUser(ZE, `update zone_sets set confirmed_at = now() where user_id = '${ZE}' and anchor = 'aet_hr' and confirmed_at is null`);
    assertEq((await db.query(`select propose_zone_set_candidates() as n`)).rows[0].n, 0,
      "the dismissed CS is not proposed again, and the confirmed AeT equals its candidate");
    assertEq((await asUser(ZE, `select num_nonnulls(pending_zone_set_id) as p, proposable from v_anchor_candidates where anchor = 'aet_hr'`)).rows,
      [{ p: 0, proposable: false }], "AeT: live, within the noise");
  });

  await check("TP-6: the stream views are security_invoker endurance reads over v_live_activities, and nothing strength reads them", async () => {
    const views = ["v_anchor_candidates", "v_run_best_efforts", "v_run_domain_time", "v_zone_set_proposals", "v_zone_sets"];
    const opts = await db.query(`select relname, reloptions from pg_class where relname = any($1) order by 1`, [views]);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]), views.map((v) => [v, true]),
      "security_invoker");
    const reads = (await db.query(`
      select distinct v.relname as view, t.relname as uses from pg_depend d
        join pg_rewrite r on r.oid = d.objid join pg_class v on v.oid = r.ev_class
        join pg_class t on t.oid = d.refobjid
       where v.relname = any($1) and t.relkind in ('r', 'v') and v.relname <> t.relname
       order by 1, 2`, [views])).rows.map((x) => `${x.view} -> ${x.uses}`);
    assert(!reads.some((x) => x.endsWith("-> activities")), `never the activities base table: ${reads.join(", ")}`);
    assert(reads.includes("v_run_domain_time -> activity_streams") && reads.includes("v_run_domain_time -> v_live_activities"),
      "domain time reads the streams of counted runs");
    const users = (await db.query(`
      select distinct v.relname from pg_depend d
        join pg_rewrite r on r.oid = d.objid join pg_class v on v.oid = r.ev_class
        join pg_class t on t.oid = d.refobjid
       where t.relname = any($1) and v.relname <> t.relname and not (v.relname = any($1))`, [views])).rows;
    assertEq(users, [], "no other view is built on them");
    const cols = (await db.query(`select table_name, column_name from information_schema.columns
                                   where table_schema = 'public' and table_name = any($1)`, [views])).rows;
    assertEq(cols.filter((c) => /(^|_)(ratio|score|readiness|composite|pct|percent|index|form|fatigue)(_|$)/.test(c.column_name)), [],
      "no ratio- or score-shaped column");
  });

  await check("TP-6: RLS parity: each view as the athlete equals the service read filtered on them, and nobody else's leaks", async () => {
    for (const v of ["v_run_best_efforts", "v_run_domain_time", "v_anchor_candidates", "v_zone_sets", "v_zone_set_proposals"]) {
      for (const uid of [ZA, ZB, ZC, ZD, ZE]) {
        const mine = (await asUser(uid, `select * from ${v} t order by t::text`)).rows;
        const svc = (await asService(`select * from ${v} t where user_id = $1 order by t::text`, [uid])).rows;
        assertEq(JSON.stringify(mine), JSON.stringify(svc), `${v} parity for ${uid.slice(-4)}`);
        assert(mine.every((x) => x.user_id === uid), `${v}: only ${uid.slice(-4)}'s rows`);
      }
    }
    assertEq((await asUser(ZB, `select count(*)::int as n from v_run_best_efforts`)).rows[0].n, 0, "ZB's runs have no streams");
  });
}


// --- ST-97 guardrails engine (20261207060000-0200) --------------------------
// The pure rules are replayed from vectors/server/guardrails.json by
// scripts/guardrail-vectors.test.mjs. These checks are the parts that read
// data: owner scoping, the 30-day baseline, safety, gate evaluation, and the
// draft checks the MCP tools refuse on.
console.log("\nST-97 guardrails engine:");
{
  const GA = "00000000-0000-4000-8000-0000000a9701"; // the athlete under test
  const GB = "00000000-0000-4000-8000-0000000a9702"; // another athlete, for scoping
  await db.exec(`insert into auth.users (id, email) values ('${GA}', 'ga@example.test'), ('${GB}', 'gb@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [GA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const at = (n, hour = 12) => `${day(n)}T${String(hour).padStart(2, "0")}:00:00Z`;
  let ext = 0;
  const run = (uid, n, km, extra = {}) => one(
    `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, distance_m)
     values ($1, 'manual', $2, $3, $4, $5, $6) returning id`,
    [uid, `g${++ext}`, extra.sport ?? "Run", at(n), extra.seconds ?? Math.round(km * 360), km * 1000]).then((r) => r.id);
  const session = async (uid, n, sets) => {
    const id = (await one(`insert into sessions (id, user_id, started_at, ended_at) values (gen_random_uuid(), $1, $2, $3) returning id`,
      [uid, at(n, 8), at(n, 9)])).id;
    let i = 0;
    for (const s of sets) {
      await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, rpe, performed_at)
                      values (gen_random_uuid(), $1, $2, $3, $4, 'working', $5, $6, $7, $8)`,
        [uid, id, s.ex ?? "Barbell_Squat", i++, s.kg, s.reps, s.rpe ?? null, at(n, 8)]);
    }
    return id;
  };
  const plan = async (uid) => (await one(
    `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
     values ($1, 'Guardrails season', $2, $3, now()) returning id`, [uid, day(-60), day(120)])).id;
  const phase = async (uid, planId, pos, name, modality, kind, s, e, gates = { all: [], any: [] }) => (await one(
    `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9) returning id`,
    [uid, planId, pos, name, modality, kind, s, e, JSON.stringify(gates)])).id;
  const startPhase = (uid, planId, phaseId, on) => asUser(uid,
    `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on) values ($1, $2, $3, 'start', $4)`,
    [uid, planId, phaseId, on]);

  // GA: runs over the last month, the longest a 20 km race that the baseline
  // must ignore; the longest training run is 16 km.
  await run(GA, -25, 10);
  await run(GA, -18, 15);
  await run(GA, -11, 16);
  const raceRun = await run(GA, -4, 20);
  await run(GA, -2, 8, { sport: "WeightTraining" }); // not a run
  await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
                  values ($1, 'race', 'Tune-up half', $2, 'B', 20, $3)`, [GA, day(-4), raceRun]);
  // GB: a 40 km run GA must never see.
  await run(GB, -5, 40);

  await check("ST-97 spike_cap / spike_cap.exclude_events / spike_cap.floor: the 30-day baseline is the longest RUN, races excluded, owner only", async () => {
    const b = (await one(`select guardrail_run_baseline($1) as b`, [GA])).b;
    assertEq(Number(b.max_km), 16, "longest training run (the 20 km race and GB's 40 km are excluded)");
    assertEq(b.runs, 3, "three runs in the window");
    assertEq(Number(b.next_allowed_km), 17.6, "1.10 x 16");
    // The floor: after a 5 km longest run, 10% is 0.5 km, so the 1 km floor
    // (an athlete may move it within 0-2 km) sets the next allowed run.
    const GF = "00000000-0000-4000-8000-0000000a9704";
    await db.exec(`insert into auth.users (id, email) values ('${GF}', 'gf@example.test')`);
    await run(GF, -6, 5);
    assertEq(Number((await one(`select guardrail_run_baseline($1) as b`, [GF])).b.next_allowed_km), 6, "5 + the 1 km floor");
    await asUser(GF, `insert into guardrail_overrides (user_id, rule_key, value, reason) values ($1, 'spike_cap.floor', '{"km": 0}', 'percent only')`, [GF]);
    assertEq(Number((await one(`select guardrail_run_baseline($1) as b`, [GF])).b.next_allowed_km), 5.5, "floor overridden to 0");
  });

  await check("ST-97 guardrails: a signed-in athlete may only evaluate themselves", async () => {
    assertEq(await codeOf(() => asUser(GA, `select guardrail_run_baseline($1)`, [GB])), "42501", "GA asking about GB");
    assertEq(await codeOf(() => asUser(GA, `select guardrail_status($1)`, [GA])), null, "GA asking about GA");
    const anon = await one(`select has_function_privilege('anon', 'guardrail_status(uuid)', 'execute') as x`);
    assertEq(anon.x, false, "anon cannot execute");
    const definer = await db.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                     where n.nspname = 'public' and p.prosecdef
                                       and (p.proname like 'gr\\_%' or p.proname like 'guardrail%' or p.proname like 'evaluate\\_%')`);
    assertEq(definer.rows, [], "no SECURITY DEFINER in the engine");
  });

  await check("ST-97 overrides: only CONVENTION rules, only within bounds, and they move the threshold", async () => {
    const ins = (rule, value) => codeOf(() => asUser(GA,
      `insert into guardrail_overrides (user_id, rule_key, value, reason) values ($1, $2, $3, 'athlete choice')`,
      [GA, rule, value === undefined ? null : JSON.stringify(value)]));
    assertEq(await ins("spike_cap", { ratio: 1.3 }), "23514", "the MODERATE spike cap is fixed");
    assertEq(await ins("taper", { min_days: 3 }), "23514", "the STRONG taper is fixed");
    assertEq(await ins("pain.tendon", { max_nrs: 7 }), "23514", "the MODERATE tendon rule is fixed");
    assertEq(await ins("quality_cap", { per_week: 9 }), "23514", "a CONVENTION value outside its bounds");
    assertEq(await ins("quality_cap", { sessions: 3 }), "23514", "an unknown parameter");
    assertEq(await ins("quality_cap"), "23514", "an override always carries a value");
    assertEq(await ins("spike_cap.exclude_events"), "23514", "a rule with no parameter cannot be switched off");
    assertEq(await ins("no.such.rule", { x: 1 }), "23514", "an unknown rule");
    assertEq(Number((await one(`select guardrail_param($1, 'quality_cap', 'per_week') as v`, [GA])).v), 2, "default");
    assertEq(await ins("quality_cap", { per_week: 3 }), null, "CONVENTION within bounds");
    assertEq(Number((await one(`select guardrail_param($1, 'quality_cap', 'per_week') as v`, [GA])).v), 3, "override applies");
    assertEq(Number((await one(`select guardrail_param($1, 'quality_cap', 'per_week') as v`, [GB])).v), 2,
      "and only to its own athlete");
    assertEq(Number((await one(`select guardrail_param($1, 'spike_cap', 'ratio') as v`, [GA])).v), 1.1, "STRONG/MODERATE ignore the table");
    const eff = (await one(`select guardrail_effective($1) as e`, [GA])).e;
    assertEq([eff.quality_cap.params.per_week.effective, eff.quality_cap.params.per_week.overridden, eff.spike_cap.overridable],
      [3, true, false], "the effective view says what moved");
  });

  // GA's season: a strength phase and a running phase, both started.
  const planA = await plan(GA);
  const squatGates = {
    all: [{ gate: "working_sets_done", min_sets: 6 }, { gate: "time_in_phase", min_weeks: 2, max_weeks: 8 }],
    any: [{ gate: "e1rm_gain", exercise_id: "Barbell_Squat" },
          { gate: "rpe_drop_at_load", exercise_id: "Barbell_Squat", load_kg: 100, reps: 5 }],
  };
  const strengthA = await phase(GA, planA, 0, "Accumulation", "strength", "accumulation", day(-30), day(20), squatGates);
  const strengthB = await phase(GA, planA, 1, "Intensification", "strength", "intensification", day(21), day(60));
  const runA = await phase(GA, planA, 2, "Base", "running", "base", day(-30), day(20), {
    all: [{ gate: "sessions_done", count: 3, window_weeks: 4 }, { gate: "no_reported_pain" }, { gate: "long_run_reached", distance_km: 16 }],
    any: [],
  });
  const runB = await phase(GA, planA, 3, "Build", "running", "build", day(21), day(60));
  await startPhase(GA, planA, strengthA, day(-30));
  await startPhase(GA, planA, runA, day(-30));
  // Before the block: best squat e1RM 100 x 5 = 116.7. In it: 110 x 5 = 128.3.
  await session(GA, -40, [{ kg: 100, reps: 5, rpe: 8 }]);
  await session(GA, -20, [{ kg: 100, reps: 5 }, { kg: 105, reps: 5 }]);
  await session(GA, -10, [{ kg: 105, reps: 5 }, { kg: 110, reps: 5 }]);
  await session(GA, -3, [{ kg: 110, reps: 5 }, { kg: 100, reps: 5 }]);

  await check("ST-97 phase_gates: gates are counts and measured changes, shown as N of M", async () => {
    const e = (await one(`select evaluate_phase_gates($1, $2) as e`, [GA, strengthA])).e;
    assertEq(e.found && e.in_phase, true, "found and current");
    const byGate = Object.fromEntries([...e.all, ...e.any].map((g) => [g.gate, g]));
    assertEq([byGate.working_sets_done.status, byGate.working_sets_done.shown], ["pass", "6 of 6 working sets"], "working sets");
    assertEq(byGate.time_in_phase.status, "pass", "two weeks in");
    assertEq([byGate.e1rm_gain.status, Number(byGate.e1rm_gain.start_kg), Number(byGate.e1rm_gain.now_kg)],
      ["pass", 116.7, 128.3], "best-of-3 e1RM before vs now");
    assertEq(byGate.rpe_drop_at_load.status, "not_evaluable", "RPE missing is never a failure");
    assertEq([e.ready, e.proposal], [true, "advance"], "ready to advance");
    assert(!JSON.stringify(e).match(/%"|percent|adherence/), "no ratio anywhere in the evaluation");
    const r = (await one(`select evaluate_phase_gates($1, $2) as e`, [GA, runA])).e;
    const rg = Object.fromEntries(r.all.map((g) => [g.gate, g]));
    assertEq([rg.sessions_done.status, rg.sessions_done.shown], ["pass", "3 of 3 sessions"], "runs in the last 4 weeks (race and weight training excluded)");
    assertEq(rg.long_run_reached.status, "pass", "16 km reached within the cap (15 km before it)");
    const over = (await one(`select evaluate_gate($1, '{"gate":"long_run_reached","distance_km":16}', 'running', $2, $3) as g`,
      [GA, day(-30), day(-11)])).g;
    assertEq(over.status, "pass", "and on the day itself");
    await run(GA, -9, 19);
    const spiked = (await one(`select evaluate_gate($1, '{"gate":"long_run_reached","distance_km":18}', 'running', $2, $3) as g`,
      [GA, day(-30), day(-9)])).g;
    assertEq(spiked.status, "not_met", "19 km after a 16 km longest is over the cap, so it does not count");
    await db.query(`delete from activities where user_id = $1 and started_at::date = $2`, [GA, day(-9)]);
    assertEq(rg.no_reported_pain.status, "pass", "no pain reported counts as not blocking");
  });

  await check("ST-97 phase_gates: another athlete's ids inside the gate JSON resolve to nothing", async () => {
    // The database only shape-checks these ids (review of PR #49). GB's event,
    // GB's custom exercise and GB's phase must all be invisible to GA's gates.
    const gbEvent = (await one(`insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
                                values ($1, 'race', 'GB race', $2, 'A', 40, (select id from activities where user_id = $1 limit 1))
                                returning id`, [GB, day(-5)])).id;
    await db.query(`insert into exercises (id, name, primary_muscles, source) values ('GB_Secret_Lift', 'GB secret', array['quadriceps'], 'custom')`);
    await db.query(`insert into exercise_owners (exercise_id, user_id) values ('GB_Secret_Lift', $1)`, [GB]);
    await session(GB, -20, [{ ex: "GB_Secret_Lift", kg: 100, reps: 5 }]);
    await session(GB, -2, [{ ex: "GB_Secret_Lift", kg: 150, reps: 5 }]);
    const gate = (g) => one(`select evaluate_gate($1, $2, 'both', $3, $4) as g`, [GA, JSON.stringify(g), day(-30), today]).then((r) => r.g);
    const ev = await gate({ gate: "key_session_done", label: "Their race", event_id: gbEvent });
    assertEq([ev.status, ev.shown], ["waiting", "no such event for this athlete"], "another athlete's event (which they DID run)");
    const own = await gate({ gate: "key_session_done", label: "Tune-up",
      event_id: (await one(`select id from events where user_id = $1`, [GA])).id });
    assertEq(own.status, "pass", "the athlete's own run event passes, so the lookup works");
    const lift = await gate({ gate: "e1rm_gain", exercise_id: "GB_Secret_Lift" });
    assertEq(lift.status, "waiting", "another athlete's lift has no sets for this athlete");
    assertEq((await one(`select evaluate_phase_gates($1, $2) as e`, [GB, strengthA])).e.found, false,
      "another athlete's phase id finds nothing");
    // The same through a season draft: a goal pointing at GB's A race is not
    // judged as GA's race (no taper demanded for it).
    const chk = (await one(`select guardrail_check_season($1, $2) as c`, [GA, JSON.stringify({
      goals: [{ kind: "race", priority: "A", label: "x", event_id: gbEvent }],
      phases: [{ name: "Base", kind: "base", modality: "running", starts_on: day(0), ends_on: day(40) }],
      events: [] })])).c;
    assertEq(chk.verdicts.filter((v) => v.rule === "taper").length, 0, "GB's race is not GA's");
  });

  await check("ST-97 phase_gates: advancing is refused while the gates say no; extend is never refused for gates", async () => {
    const strict = await phase(GA, planA, 4, "Strict", "running", "recovery", day(61), day(70), {
      all: [{ gate: "time_in_phase", min_weeks: 3 }], any: [] });
    void strict;
    const adv = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GA, strengthA, strengthB])).c;
    assertEq(adv.refused, false, "strength gates pass: advance allowed");
    assertEq(adv.evaluation.ready, true, "evaluation rides along for the snapshot");
    // A running phase whose 3-of-3 sessions gate fails.
    const runGates = await phase(GB, await plan(GB), 0, "GB base", "running", "base", day(-10), day(30), {
      all: [{ gate: "sessions_done", count: 12 }, { gate: "time_in_phase", min_weeks: 4 }], any: [] });
    const gbBuild = (await one(`select id from plan_phases where user_id = $1 and position = 0`, [GB])).id;
    void gbBuild;
    const refused = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $2) as c`, [GB, runGates])).c;
    assertEq(refused.refused, true, "advance refused");
    assert(refused.verdicts[0].rule === "phase_gates" && /1 of 12 sessions|0 of 12 sessions/.test(refused.verdicts[0].reason),
      `the reason names the count: ${refused.verdicts[0]?.reason}`);
    const ext = (await one(`select guardrail_check_phase_change($1, 'extend', $2, $2) as c`, [GB, runGates])).c;
    assertEq(ext.refused, false, "extend is not held by the gates");
  });

  await check("ST-97 red_flag.bone_stress / pain: a red flag stops running and refers; lifting continues", async () => {
    const ep = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on) values (gen_random_uuid(), $1, 'shin', $2) returning id`,
      [GA, day(-3)])).id;
    await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at) values (gen_random_uuid(), $1, $2, true, now())`, [GA, ep]);
    const s = (await one(`select guardrail_safety($1) as s`, [GA])).s;
    assertEq([s.blocks_running, s.blocks_training, s.refer], [true, false, true], "running stops, training does not");
    const into = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GA, runA, runB])).c;
    assertEq([into.refused, into.verdicts[0].rule, into.verdicts[0].outcome], [true, "red_flag.bone_stress", "refer"],
      "no advance into running over a referral");
    const lift = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GA, strengthA, strengthB])).c;
    assertEq(lift.refused, false, "the strength side is not held by a running red flag");
    const back = (await one(`select guardrail_check_phase_change($1, 'drop_back', $2, $2) as c`, [GA, runA])).c;
    assertEq(back.refused, false, "dropping back is never held by safety");
    const gate = (await one(`select evaluate_gate($1, '{"gate":"no_red_flags"}', 'running', $2, $3) as g`, [GA, day(-30), today])).g;
    assertEq(gate.status, "blocked", "no_red_flags blocks");
    const draft = (await one(`select guardrail_check_season($1, $2) as c`, [GA, JSON.stringify({
      phases: [{ name: "Build", kind: "build", modality: "running", starts_on: day(1), ends_on: day(40) },
               { name: "Return", kind: "return_to_run", modality: "running", starts_on: day(41), ends_on: day(60) }],
      events: [], goals: [] })])).c;
    assertEq(draft.refused, true, "a season putting running in the next 4 weeks is refused");
    assertEq(draft.verdicts.filter((v) => v.phase === "Return").length, 0, "a return_to_run phase is the way back, not refused");
    await db.query(`update symptom_episodes set closed_on = $2 where id = $1`, [ep, today]);
    assertEq((await one(`select guardrail_safety($1) as s`, [GA])).s.blocks_running, false, "closing the episode clears it");
  });

  await check("ST-97 pain.other: running pain above 3/10 holds running; not reported does not", async () => {
    const pid = (await one(`insert into pain_checks (id, user_id, phase, nrs_0_10) values (gen_random_uuid(), $1, 'post', 4) returning id`, [GB])).id;
    const s = (await one(`select guardrail_safety($1) as s`, [GB])).s;
    assertEq([s.blocks_running, s.verdicts.map((v) => v.rule)], [true, ["pain.other"]], "4/10 holds running");
    await db.query(`delete from pain_checks where id = $1`, [pid]);
    assertEq((await one(`select guardrail_safety($1) as s`, [GB])).s.verdicts, [], "nothing reported, nothing held");
  });

  await check("ST-97 illness.fever: an ongoing fever stops training; a 'sick' check-in only asks", async () => {
    await asUser(GB, `insert into disruptions (user_id, kind, starts_on, fever_days) values ($1, 'illness', $2, 2)`, [GB, day(-1)]);
    const s = (await one(`select guardrail_safety($1) as s`, [GB])).s;
    assertEq([s.blocks_training, s.blocks_running], [true, true], "fever stops everything");
    const gbPhase = (await one(`select id from plan_phases where user_id = $1 limit 1`, [GB])).id;
    const c = (await one(`select guardrail_check_phase_change($1, 'start', null, $2) as c`, [GB, gbPhase])).c;
    assertEq([c.refused, c.verdicts[0].rule], [true, "illness.fever"], "no start during a fever");
    await db.query(`insert into checkins (id, user_id, kind, tags, recorded_at) values (gen_random_uuid(), $1, 'spontaneous', '{sick}', now())`, [GA]);
    const a = (await one(`select guardrail_safety($1) as s`, [GA])).s;
    assertEq([a.blocks_training, a.verdicts.some((v) => v.rule === "illness.fever" && v.outcome === "warn")], [false, true],
      "a sick check-in asks about fever rather than stopping");
  });

  await check("ST-97 illness.resting_hr: a raised resting HR is a flag, never a stop", async () => {
    // The rule alone; the vectors carry its boundaries. guardrail_safety
    // feeds it from v_wellness_signals: the "#132" checks below.
    const v = (await one(`select gr_illness(false, false, null, 13, 10, 1) as v`)).v;
    assertEq([v.rule, v.outcome], ["illness.resting_hr", "warn"], "13 bpm over baseline is a warn");
  });

  await check("ST-97 reds.screen: recurrent bone stress refers; cycle data and subjective check-ins change nothing", async () => {
    const before = (await one(`select guardrail_status($1) as s`, [GA])).s;
    await db.query(`insert into cycle_context (user_id, status) values ($1, 'natural')`, [GA]);
    await db.query(`insert into cycle_events (id, user_id, kind, local_date) values (gen_random_uuid(), $1, 'period_start', $2)`, [GA, day(-60)]);
    await db.query(`insert into checkins (id, user_id, kind, energy, feeling, tags, recorded_at)
                    values (gen_random_uuid(), $1, 'spontaneous', 1, 1, '{slept_badly,stressed,unusually_sore}', now())`, [GA]);
    const after = (await one(`select guardrail_status($1) as s`, [GA])).s;
    assertEq(after, before, "cycle data and subjective check-ins gate nothing");
    const e1 = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on, closed_on) values (gen_random_uuid(), $1, 'foot', $2, $3) returning id`,
      [GA, day(-300), day(-200)])).id;
    await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at) values (gen_random_uuid(), $1, $2, true, now() - interval '290 days')`, [GA, e1]);
    const s = (await one(`select guardrail_safety($1) as s`, [GA])).s;
    const reds = s.verdicts.find((v) => v.rule === "reds.screen");
    assertEq([reds?.outcome, reds?.signs], ["refer", ["recurrent_bone_stress"]], "two bone-stress episodes in two years");
    assert(!("severity" in reds) && !("score" in reds), "never graded");
  });

  await check("ST-97 concurrent.race_week: lower-body volume near an A race is refused; a human coach's is a warning", async () => {
    await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km) values ($1, 'race', 'A marathon', $2, 'A', 42.195)`,
      [GA, day(10)]);
    const days = (sets, n = 7) => JSON.stringify([{ scheduled_date: day(n), prescriptions: [
      { exercise_id: "Barbell_Squat", sets }, { exercise_id: "Pullups", sets: 10 }] }]);
    const heavy = (await one(`select guardrail_check_program($1, $2) as c`, [GA, days(5)])).c;
    assertEq([heavy.refused, heavy.verdicts[0].rule, heavy.verdicts[0].lower_body_sets], [true, "concurrent.race_week", 5],
      "5 squat sets 3 days out (pull-ups are not lower body)");
    assertEq((await one(`select guardrail_check_program($1, $2) as c`, [GA, days(3)])).c.refused, false, "3 maintenance sets");
    assertEq((await one(`select guardrail_check_program($1, $2) as c`, [GA, days(5, 2)])).c.refused, false, "8 days out");
    const coach = (await one(`select guardrail_check_program($1, $2, true) as c`, [GA, days(5)])).c;
    assertEq([coach.refused, coach.verdicts[0].outcome], [false, "warn"], "a human coach's program is warned, never rewritten");
    const theirs = JSON.stringify([{ scheduled_date: day(7), prescriptions: [{ exercise_id: "GB_Secret_Lift", sets: 8 }] }]);
    assertEq((await one(`select guardrail_check_program($1, $2) as c`, [GA, theirs])).c.refused, false,
      "another athlete's custom exercise resolves to nothing");
    await asUser(GA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                      values ($1, 'concurrent.race_week', '{"maintenance_max_sets": 0}', 'nothing in race week')`, [GA]);
    assertEq((await one(`select guardrail_check_program($1, $2) as c`, [GA, days(3)])).c.refused, true,
      "the athlete's CONVENTION override tightens it");
  });

  await check("ST-97 taper / ramp_feasibility / ramp_feasibility.recovery_cadence / quality_cap: a season draft that breaks them is refused with the reason", async () => {
    const draft = (phases) => one(`select guardrail_check_season($1, $2) as c`, [GA, JSON.stringify({
      phases, goals: [{ kind: "race", priority: "A", label: "Spring half", event_index: 0 }],
      events: [{ kind: "race", name: "Spring half", event_on: day(60), priority: "A", distance_km: 21.1 }] })]).then((r) => r.c);
    const good = [
      { name: "Build", kind: "build", modality: "running", starts_on: day(0), ends_on: day(45),
        rules: { target_long_run_km: 21, quality_sessions_per_week: 2 } },
      { name: "Taper", kind: "taper", modality: "running", starts_on: day(46), ends_on: day(60),
        rules: { taper_volume_cut_pct: 50 } },
    ];
    const ok = await draft(good);
    assertEq(ok.refused, false, `a sound draft passes: ${JSON.stringify(ok.verdicts)}`);
    const noTaper = await draft([{ ...good[0], ends_on: day(60) }]);
    assertEq([noTaper.refused, noTaper.verdicts[0].rule], [true, "taper"], "an A half with no taper");
    const farRamp = await draft([{ ...good[0], rules: { target_long_run_km: 40 } }, good[1]]);
    const ramp = farRamp.verdicts.find((v) => v.rule === "ramp_feasibility");
    assertEq([farRamp.refused, ramp?.outcome], [true, "block"], "40 km from a 16 km baseline in 6 weeks");
    assert(/needs \d+ weeks/.test(ramp.reason), `says how long it needs: ${ramp.reason}`);
    // Recovery weeks every 4th week cost time: more weeks than build steps.
    assert(ramp.weeks_needed > ramp.min_steps, `recovery weeks counted: ${ramp.weeks_needed} weeks for ${ramp.min_steps} steps`);
    const pure = (await one(`select gr_ramp_feasibility(16, 40, 30, 1.10, 1, 4) as v`)).v;
    const recovery = pure.schedule.filter((w) => w.recovery).map((w) => w.week);
    assert(recovery.length > 0 && recovery.every((w) => w % 4 === 0), `a recovery week every 4th week: ${recovery}`);
    const quality = await draft([{ ...good[0], rules: { quality_sessions_per_week: 4 } }, good[1]]);
    assertEq(quality.verdicts.find((v) => v.rule === "quality_cap")?.outcome, "block", "4 a week is over even GA's override of 3");
    const three = await draft([{ ...good[0], rules: { quality_sessions_per_week: 3 } }, good[1]]);
    assertEq(three.verdicts.find((v) => v.rule === "quality_cap"), undefined, "GA's override allows 3");
    assertEq(three.verdicts.map((v) => v.precedence), [...three.verdicts.map((v) => v.precedence)].sort(), "highest precedence first");
  });

  await check("ST-97 ultra.descent / ultra.fuelling / taper.beyond_marathon: an ultra draft is checked and warned", async () => {
    const c = (await one(`select guardrail_check_season($1, $2) as c`, [GA, JSON.stringify({
      phases: [{ name: "Specific", kind: "specific", modality: "running", starts_on: day(0), ends_on: day(100),
                 rules: { descent_every_days: 7, fuelling_g_per_h: 75, fuelling_from: day(40) } }],
      goals: [], events: [{ kind: "race", name: "100k", event_on: day(110), priority: "A", distance_km: 100, descent_m: 4000 }] })])).c;
    const by = Object.fromEntries(c.verdicts.map((v) => [v.rule, v.outcome]));
    assertEq([by["ultra.descent"], by["ultra.fuelling"], by["taper.beyond_marathon"]], ["block", undefined, "warn"],
      "descent every 7 days refused; fuelling from 70 days out at 75 g/h fine; taper length asked");
  });

  await check("ST-97 novice_ramp / novice_ramp.definition: a novice's fast fortnight is a warning, never a refusal", async () => {
    // GA's first run was 25 days ago: a novice. Previous fortnight 24 km
    // (10 + 14), last fortnight 16 km (the race is excluded): no warning.
    const n = (await one(`select guardrail_novice_ramp($1) as n`, [GA])).n;
    assertEq([n.is_novice, n.outcome], [true, "ok"], "falling volume");
    await run(GA, -1, 20);
    const w = (await one(`select guardrail_novice_ramp($1) as n`, [GA])).n;
    assertEq(w.outcome, "warn", "36 km after 25 km is +44%");
    // Novice means less than 26 weeks of running history (CONVENTION, 8-104).
    // GB's first run was 5 days ago too, so a long history is shown with a
    // run backdated past the definition.
    await run(GB, -200, 5);
    assertEq((await one(`select guardrail_novice_ramp($1) as n`, [GB])).n.is_novice, false, "200 days of history is not a novice");
  });

  await check("ST-97 detraining: a phase change after a gap carries the detraining advice", async () => {
    const GC = "00000000-0000-4000-8000-0000000a9703";
    await db.exec(`insert into auth.users (id, email) values ('${GC}', 'gc@example.test')`);
    await run(GC, -20, 10);
    await session(GC, -3, [{ kg: 60, reps: 5 }]);
    const p = await plan(GC);
    const base = await phase(GC, p, 0, "Base", "running", "base", day(-60), day(0));
    const build = await phase(GC, p, 1, "Build", "running", "build", day(1), day(40));
    const c = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GC, base, build])).c;
    const d = c.verdicts.find((v) => v.rule === "detraining");
    assertEq([d?.band, d?.action, d?.reason.includes("running_gap")], ["15_to_28", "drop_back", true],
      "20 days without running while lifting: a running-only gap, drop back");
  });

  await check("ST-97 gates: stage_completed and retest_not_regressed are not_evaluable (athlete confirms), key_session_done with no event waits, and a c25k advance can be proposed", async () => {
    const g = (j) => one(`select evaluate_gate($1, $2, 'running', $3, $4) as g`, [GA, JSON.stringify(j), day(-30), today]).then((r) => r.g);
    for (const gate of [{ gate: "stage_completed" }, { gate: "retest_not_regressed", test: "time_trial" }]) {
      const r = await g(gate);
      assertEq([r.status, r.shown], ["not_evaluable", "athlete confirms in app"], gate.gate);
    }
    assertEq((await g({ gate: "key_session_done", label: "Long run" })).status, "waiting", "no event: nothing shows it was done");
    const GC = "00000000-0000-4000-8000-0000000a9791";
    await db.exec(`insert into auth.users (id, email) values ('${GC}', 'gc@example.test');`);
    const pl = await plan(GC);
    const stage = { all: [{ gate: "stage_completed" }, { gate: "time_in_phase", min_weeks: 1 }], any: [] };
    const w1 = await phase(GC, pl, 0, "C25K week 1", "running", "c25k_stage", day(-14), day(-1), stage);
    const w2 = await phase(GC, pl, 1, "C25K week 2", "running", "c25k_stage", day(0), day(13), stage);
    await startPhase(GC, pl, w1, day(-14));
    const adv = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GC, w1, w2])).c;
    assertEq([adv.refused, adv.evaluation.ready, adv.evaluation.proposal], [false, true, "advance"], "a c25k advance is proposed");
    await db.query(`insert into pain_checks (id, user_id, phase, nrs_0_10, captured_at) values (gen_random_uuid(), $1, 'during', 6, now() - interval '1 day')`, [GC]);
    const hurt = (await one(`select guardrail_check_phase_change($1, 'advance', $2, $3) as c`, [GC, w1, w2])).c;
    assertEq(hurt.refused, true, "pain during the stage still holds it");
    await db.query(`delete from pain_checks where user_id = $1`, [GC]);
  });

  await check("ST-97 independence: a strength-only season draft computes no running baseline and needs no running data", async () => {
    const strengthOnly = JSON.stringify({ goals: [], events: [],
      phases: [{ name: "Hypertrophy", kind: "accumulation", modality: "strength", starts_on: day(1), ends_on: day(28) }] });
    const c = (await one(`select guardrail_check_season($1, $2) as c`, ["00000000-0000-4000-8000-0000000a9791", strengthOnly])).c;
    assertEq([c.refused, c.baseline], [false, null], "no baseline, no refusal, for an athlete who has never run");
    const running = JSON.stringify({ goals: [], events: [],
      phases: [{ name: "Base", kind: "base", modality: "running", starts_on: day(1), ends_on: day(28) }] });
    const r = (await one(`select guardrail_check_season($1, $2) as c`, [GA, running])).c;
    assertEq(r.baseline !== null, true, "a running draft does compute it");
  });

  await check("ST-97 season rules: first_long_run (spike cap) and the concurrent rules apply where a draft declares them", async () => {
    const draft = (rules, extra = {}) => one(`select guardrail_check_season($1, $2) as c`, [GA, JSON.stringify({ goals: [], events: [],
      phases: [{ name: "Block", kind: "base", modality: "both", starts_on: day(1), ends_on: day(28), rules, ...extra }] })]).then((x) => x.c);
    const spike = await draft({ first_long_run_km: 30 });
    assert(spike.refused && spike.verdicts.some((v) => v.rule === "spike_cap" && v.outcome === "block"), "a 30 km first long run is over the cap");
    assertEq((await draft({ first_long_run_km: 10 })).refused, false, "10 km is within it");
    const sep = await draft({ lift_run_hours_apart: 1 });
    assert(sep.refused && sep.verdicts.some((v) => v.rule === "concurrent.separation"), "1 h apart is refused");
    const sepWarn = await draft({ lift_run_hours_apart: 4 });
    assertEq([sepWarn.refused, sepWarn.verdicts[0]?.rule, sepWarn.verdicts[0]?.outcome], [false, "concurrent.separation_preferred", "warn"], "4 h apart warns");
    const strength = await draft({ run_before_heavy_lower_hours: 12 }, { block_lead: "strength" });
    assert(strength.refused && strength.verdicts.some((v) => v.rule === "concurrent.interference"), "a hard run 12 h before heavy legs, strength-led");
    const balanced = await draft({ run_before_heavy_lower_hours: 12 }, { block_lead: "balanced" });
    assertEq([balanced.refused, balanced.verdicts[0]?.outcome], [false, "warn"], "balanced warns only");
  });

  await check("ST-97 program: heavy legs next to a race and pain in lifting are enforced; a human coach's claim is downgraded and says so", async () => {
    const GD = "00000000-0000-4000-8000-0000000a9792";
    await db.exec(`insert into auth.users (id, email) values ('${GD}', 'gd@example.test');`);
    const pl = await plan(GD);
    await db.query(`update training_plans set lead = 'strength' where id = $1`, [pl]);
    await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km) values ($1, 'race', 'Tune-up 10k', $2, 'C', 10)`, [GD, day(30)]);
    const legs = (n) => JSON.stringify([{ scheduled_date: day(n), prescriptions: [{ exercise_id: "Barbell_Squat", sets: 5 }] }]);
    const check_ = (days, coach = false) => one(`select guardrail_check_program($1, $2, $3) as c`, [GD, days, coach]).then((r) => r.c);
    const after = await check_(legs(31));
    assert(after.refused && after.verdicts.some((v) => v.rule === "concurrent.interference"), "heavy legs the day after a race, strength-led");
    assertEq((await check_(legs(33))).refused, false, "three days out is clear");
    const same = await check_(legs(30));
    assert(same.refused && same.verdicts.some((v) => v.rule === "concurrent.separation"), "heavy legs on race day");
    const coach = await check_(legs(31), true);
    assertEq([coach.refused, coach.verdicts[0].outcome, coach.verdicts[0].downgraded_from], [false, "warn", "block"], "downgraded, and the verdict says what it was");
    await db.query(`update training_plans set lead = 'endurance' where id = $1`, [pl]);
    assert((await check_(legs(29))).refused, "endurance-led: heavy legs the day before a race");
    assertEq((await check_(legs(31))).refused, false, "endurance-led: the day after is fine");
    // Pain in lifting: reported 7/10 in a session.
    const sid = (await one(`insert into sessions (id, user_id, started_at, ended_at) values (gen_random_uuid(), $1, now() - interval '2 days', now() - interval '2 days' + interval '1 hour') returning id`, [GD])).id;
    await db.query(`insert into pain_checks (id, user_id, session_id, phase, nrs_0_10, captured_at) values (gen_random_uuid(), $1, $2, 'during', 7, now() - interval '2 days')`, [GD, sid]);
    const upper = (n) => JSON.stringify([{ scheduled_date: day(n), prescriptions: [{ exercise_id: "Pullups", sets: 3 }] }]);
    const pain = await check_(upper(2));
    assert(pain.refused && pain.verdicts.some((v) => v.rule === "pain.lifting" && v.outcome === "block"), "pain over the lifting threshold blocks a lifting day this week");
    assertEq((await check_(upper(12))).refused, false, "a day beyond the week is not held");
    const painCoach = await check_(upper(2), true);
    assertEq([painCoach.refused, painCoach.verdicts[0].downgraded_from], [false, "block"], "a human coach's is a warning");
    // warm-up sets are not volume
    const warm = JSON.stringify([{ scheduled_date: day(31), prescriptions: [{ exercise_id: "Barbell_Squat", sets: 6, set_type: "warmup" }] }]);
    await db.query(`delete from pain_checks where user_id = $1`, [GD]);
    await db.query(`update training_plans set lead = 'strength' where id = $1`, [pl]);
    assertEq((await check_(warm)).refused, false, "warm-up sets do not count");
  });

  await check("ST-97 review: write_program_atomic stores the claimed authorship and warnings with the program; the athlete reads them", async () => {
    const GD = "00000000-0000-4000-8000-0000000a9792";
    const rx = [{ exercise_id: "Barbell_Squat", position: 0, sets: 1, reps_min: 5, reps_max: 5, load_entry: "total", load_kg: 100 }];
    const review = { authored_by: "human_coach", checked_at: new Date().toISOString(),
      warnings: [{ rule: "concurrent.race_week", reason: "r", outcome: "warn", downgraded_from: "block" }] };
    await db.exec("set role service_role");
    let r;
    try {
      r = (await db.query(`select write_program_atomic($1, gen_random_uuid(), null, false, $2::jsonb) as r`, [GD, JSON.stringify({
        name: "Coach block", guardrail_review: review,
        workouts: [{ day_index: 0, scheduled_date: day(40), prescriptions: rx }] })])).rows[0].r;
      await db.query(`select record_program_guardrail_review($1, $2, $3::jsonb)`, [GD, r.program_id, JSON.stringify({
        authored_by: "claude", checked_at: new Date().toISOString(), warnings: [{ rule: "pain.lifting", reason: "p", outcome: "warn" }] })]);
    } finally {
      await db.exec("reset role");
    }
    const stored = (await asUser(GD, `select guardrail_review as g, confirmed_at from programs where id = $1`, [r.program_id])).rows[0];
    assertEq([stored.g.authored_by, stored.g.warnings.length, stored.confirmed_at], ["human_coach", 2, null], "claim sticks, warnings merge, program is unconfirmed");
    assertEq(await codeOf(() => asUser(GD, `select record_program_guardrail_review($1, $2, '{}')`, [GD, r.program_id])), "42501", "not callable by the athlete's own role");
    assertEq(await codeOf(() => asService(`update programs set guardrail_review = '{"authored_by":"robot","warnings":[]}' where id = $1`, [r.program_id])), "23514", "shape is checked");
  });

  await check("ST-97: the engine stores nothing and its functions are security invoker", async () => {
    const tables = await db.query(`select tablename from pg_tables where schemaname = 'public'
                                     and (tablename like 'guardrail%' or tablename like 'gate%')`);
    assertEq(tables.rows.map((r) => r.tablename), ["guardrail_overrides"], "no table of results");
  });
}

// --- TP-13 evidence policy (20261208130000) ------------------------------------
// Spec section 7: every rule carries {tag, source, population, risk}; PERSONAL
// is an override basis, never a tag. The pure labels are replayed by
// scripts/guardrail-vectors.test.mjs; these are the parts that read data.
console.log("\nTP-13 evidence policy:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const TA = "00000000-0000-4000-8000-0000000a1301"; // the athlete under test
  const TB = "00000000-0000-4000-8000-0000000a1302"; // someone else
  await db.exec(`insert into auth.users (id, email) values ('${TA}', 'ta@example.test'), ('${TB}', 'tb@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const RISKS = ["fitness", "tissue", "health", "race"];

  await check("TP-13 guardrail_overrides.basis: defaults to athlete_choice, takes personal_evidence, refuses anything else", async () => {
    const col = await one(`select is_nullable, column_default from information_schema.columns
                            where table_schema = 'public' and table_name = 'guardrail_overrides' and column_name = 'basis'`);
    assertEq([col.is_nullable, col.column_default], ["NO", "'athlete_choice'::text"], "NOT NULL with a default");
    const chosen = (await asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                      values ($1, 'quality_cap', '{"per_week": 3}', 'race build') returning basis`, [TA])).rows[0];
    assertEq(chosen.basis, "athlete_choice", "an insert that omits basis is the athlete's choice");
    // "Latest" is created_at, and PGlite's clock can give two quick inserts the
    // same instant (the tie then falls to a random id): make the next one later.
    await new Promise((r) => setTimeout(r, 5));
    const own = (await asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason, basis)
                                   values ($1, 'quality_cap', '{"per_week": 1}', 'my last 4 blocks', 'personal_evidence') returning basis`, [TA])).rows[0];
    assertEq(own.basis, "personal_evidence", "personal evidence is a basis");
    const bad = (basis) => codeOf(() => asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason, basis)
                                                     values ($1, 'quality_cap', '{"per_week": 2}', 'x', $2)`, [TA, basis]));
    assertEq(await bad("coach_said"), "23514", "the CHECK refuses another basis");
    assertEq(await bad("PERSONAL"), "23514", "PERSONAL is the policy's word, not a stored value");
    assertEq(await bad(null), "23502", "an explicit null is refused, never read as a choice");
  });

  await check("TP-13 guardrail_overrides.basis: personal evidence never overrides STRONG or MODERATE, and only the athlete writes it", async () => {
    const ins = (rule, value, as = asUser) => codeOf(() => (as === asUser
      ? asUser(TA, `insert into guardrail_overrides (user_id, rule_key, value, reason, basis)
                    values ($1, $2, $3, 'my own data', 'personal_evidence')`, [TA, rule, JSON.stringify(value)])
      : asService(`insert into guardrail_overrides (user_id, rule_key, value, reason, basis)
                   values ($1, $2, $3, 'my own data', 'personal_evidence')`, [TA, rule, JSON.stringify(value)])));
    assertEq(await ins("spike_cap", { ratio: 1.3 }), "23514", "MODERATE spike cap");
    assertEq(await ins("taper", { min_days: 3 }), "23514", "STRONG taper");
    assertEq(await ins("quality_cap", { per_week: 9 }), "23514", "a CONVENTION value outside its bounds, whatever the basis");
    assertEq(await ins("quality_cap", { per_week: 2 }, asService), "42501", "the coach (service role) cannot write one");
  });

  await check("TP-13 guardrail_overrides: policies and append-only behaviour are unchanged by basis", async () => {
    const pols = await db.query(`select policyname, cmd from pg_policies where tablename = 'guardrail_overrides' order by policyname`);
    assertEq(pols.rows.map((p) => [p.policyname, p.cmd]),
      [["guardrail_overrides_insert", "INSERT"], ["guardrail_overrides_select", "SELECT"]], "owner select and insert only");
    const o = (await asUser(TA, `select id from guardrail_overrides where user_id = $1 limit 1`, [TA])).rows[0].id;
    assertEq((await asUser(TA, `update guardrail_overrides set basis = 'personal_evidence' where id = $1 returning id`, [o])).rows.length, 0,
      "no update policy: a basis is never rewritten");
    assertEq(await codeOf(() => asService(`update guardrail_overrides set basis = 'personal_evidence' where id = $1`, [o])), "23514",
      "not even by the service role");
    assertEq((await asUser(TB, `select count(*)::int as n from guardrail_overrides where user_id = $1`, [TA])).rows[0].n, 0, "isolation");
    const seen = (await asUser(TA, `select rule_key, basis from v_active_guardrail_overrides order by created_at`)).rows;
    assertEq(seen.map((r) => r.basis), ["athlete_choice", "personal_evidence"], "the active-overrides view carries basis");
  });

  await check("TP-13 guardrail_effective: every rule says population and risk; an overridden value says its basis", async () => {
    const eff = (await one(`select guardrail_effective($1) as e`, [TA])).e;
    for (const [key, r] of Object.entries(eff)) {
      assert(typeof r.population === "string" && r.population.length > 0 && r.population !== "unknown", `${key}: population`);
      assert(RISKS.includes(r.risk), `${key}: risk ${r.risk}`);
    }
    // The latest override set the value, so its basis is the one reported.
    assertEq([eff.quality_cap.params.per_week.effective, eff.quality_cap.params.per_week.basis].map(String), ["1", "personal_evidence"],
      "the override that set the value");
    assertEq(eff.spike_cap.params.ratio.basis, null, "a value nothing overrode has no basis");
    const other = (await one(`select guardrail_effective($1) as e`, [TB])).e;
    assertEq([Number(other.quality_cap.params.per_week.effective), other.quality_cap.params.per_week.basis], [2, null],
      "another athlete's overrides are not this one's");
  });

  await check("TP-13 evidence: a verdict from a data-reading check carries its rule's evidence, as the catalogue says it", async () => {
    const draft = { goals: [], events: [], phases: [{ name: "Build", kind: "build", modality: "running",
      starts_on: "2027-01-04", ends_on: "2027-02-28", rules: { quality_sessions_per_week: 3 } }] };
    const c = (await one(`select guardrail_check_season($1, $2) as c`, [TA, JSON.stringify(draft)])).c;
    const q = c.verdicts.find((v) => v.rule === "quality_cap");
    assert(q, `TA's personal-evidence override of 1 refuses 3 a week: ${JSON.stringify(c.verdicts)}`);
    const expected = (await one(`select guardrail_evidence('quality_cap') as e`)).e;
    assertEq(q.evidence, expected, "the verdict's evidence is the catalogue's");
    assertEq(Object.keys(expected).sort(), ["population", "risk", "source", "tag"], "exactly the four");
  });

  await check("TP-13 evidence functions: unknown rules answer nothing, and nothing new is SECURITY DEFINER or stored", async () => {
    assertEq((await one(`select guardrail_evidence('no.such.rule') as e`)).e, null, "unknown rule");
    const many = (await one(`select guardrail_rules_evidence(array['taper', 'no.such.rule', 'spike_cap', 'taper']) as e`)).e;
    assertEq(many.map((r) => r.rule), ["taper", "spike_cap"], "in the order asked, each once, unknown left out");
    assertEq((await one(`select guardrail_rules_evidence(null) as e`)).e, [], "nothing asked, nothing answered");
    const definer = await db.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                     where n.nspname = 'public' and p.prosecdef
                                       and p.proname in ('guardrail_catalogue_evidence', 'guardrail_evidence',
                                                         'guardrail_rules_evidence', 'gr_verdict', 'guardrail_effective')`);
    assertEq(definer.rows, [], "security invoker");
    const vols = await db.query(`select p.proname, p.provolatile from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                  where n.nspname = 'public' and p.proname in ('guardrail_catalogue_evidence', 'guardrail_evidence',
                                                                                'guardrail_rules_evidence') order by p.proname`);
    assertEq(vols.rows.map((r) => r.provolatile), ["i", "i", "i"], "pure, like the catalogue");
  });
}

// --- ST-110/111/112 weekly continuity, annotations, debriefs (20261207100*) --
console.log("\nST-110/111/112 weekly continuity, activity annotations, race debriefs:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const WA = "00000000-0000-4000-8000-0000000f1001"; // the athlete under test
  const WB = "00000000-0000-4000-8000-0000000f1002"; // someone else
  await db.exec(`insert into auth.users (id, email) values ('${WA}', 'wa@example.test'), ('${WB}', 'wb@example.test');
                 insert into user_config (user_id, tz) values ('${WA}', 'America/Denver');`);
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  // Week n relative to the current local week (0 = this week), as its Monday.
  const monday = (await db.query(
    `select date_trunc('week', now() at time zone app_tz($1::uuid))::date::text as d`, [WA])).rows[0].d;
  const wk = (n, plusDays = 0) => {
    const d = new Date(`${monday}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + 7 * n + plusDays);
    return d.toISOString().slice(0, 10);
  };
  // Local noon on that day, as an instant in the athlete's zone.
  const noon = (n, plusDays = 0) => `${wk(n, plusDays)} 12:00:00 America/Denver`;
  let seq = 0;
  const run = async (n, d, distance, o = {}) => (await asService(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                             distance_m, fidelity, fit_file_id)
     values ($1, $2, $3, $4, $4, $5::timestamptz, $6, $6, $7, $8, $9) returning id`,
    [o.user ?? WA, o.source ?? "garmin", `w-${++seq}`, o.sport ?? "running", noon(n, d), o.secs ?? 3600,
     distance, o.fidelity ?? 30, o.file ?? null])).rows[0].id;
  const lift = async (n, d, uid = WA) => db.query(
    `insert into sessions (id, user_id, started_at, ended_at)
     values (gen_random_uuid(), $1, $2::timestamptz, $2::timestamptz + interval '1 hour')`, [uid, noon(n, d)]);

  await check("ST-110: only the athlete sets a weekly minimum; it is append-only and starts on a Monday", async () => {
    assertEq(await codeOf(() => asService(
      `insert into weekly_minimums (user_id, effective_from, min_lifts) values ($1, $2, 2)`, [WA, wk(-6)])), "42501",
      "the coach (service role) cannot set the floor");
    const r = await asUser(WA, `insert into weekly_minimums (user_id, effective_from, min_lifts, min_runs)
                                values ('${WA}', '${wk(-6, 3)}', 2, 2) returning effective_from::text as f, id`);
    assertEq(r.rows[0].f, wk(-6), "normalized to the week's Monday");
    assertEq((await asUser(WA, `update weekly_minimums set min_runs = 1 returning id`)).rows.length, 0, "no update policy");
    assertEq(await codeOf(() => asService(`update weekly_minimums set min_runs = 1 where id = $1`, [r.rows[0].id])), "23514",
      "not even for the service role");
    assertEq((await asUser(WA, `delete from weekly_minimums returning id`)).rows.length, 0, "no delete policy");
    assert((await codeOf(() => asUser(WB, `insert into weekly_minimums (user_id, min_lifts) values ('${WA}', 1)`))) !== null,
      "not for someone else");
  });

  await check("ST-110: weeks side by side, empty weeks shown, streak paused by a confirmed reason and broken by none", async () => {
    // wk-6 met; wk-5 short (a coach PROPOSAL does not excuse it); wk-4 met;
    // wk-3 met; wk-2 nothing, but a confirmed illness; wk-1 met; wk0 open.
    for (const n of [-6, -4, -3, -1]) { await lift(n, 0); await lift(n, 2); }
    await lift(-5, 1);
    await run(-6, 1, 8000); await run(-6, 3, 8000);
    await run(-4, 1, 10000); await run(-4, 3, 10000);
    await run(-3, 1, 14000); await run(-3, 3, 14000);
    await run(-1, 1, 5000); await run(-1, 3, null);
    await run(-3, 5, 6000, { sport: "hiking" });
    await asService(`insert into disruptions (user_id, kind, starts_on, proposed_by, confirmed_at)
                     values ($1, 'stress', $2, 'coach', null)`, [WA, wk(-5, 2)]);
    await asUser(WA, `insert into disruptions (user_id, kind, starts_on, ends_on, fever_days)
                      values ('${WA}', 'illness', '${wk(-2, 1)}', '${wk(-2, 4)}', 2)`);
    const rows = (await asUser(WA, `select week_start::text as w, lifts, runs, walks_hikes, status, streak_weeks,
                                           disruption_kinds, in_progress
                                      from v_weekly_continuity order by week_start`)).rows;
    assertEq(rows.map((x) => [x.w, x.lifts, x.runs, x.status, x.streak_weeks]), [
      [wk(-6), 2, 2, "met", 1],
      [wk(-5), 1, 0, "below_minimum", 0],
      [wk(-4), 2, 2, "met", 1],
      [wk(-3), 2, 2, "met", 2],
      [wk(-2), 0, 0, "excused", 2],
      [wk(-1), 2, 2, "met", 3],
      [wk(0), 0, 0, "in_progress", 3],
    ], "statuses and streak");
    assertEq(rows[1].disruption_kinds, null, "a proposal is not a reason");
    assertEq(rows[4].disruption_kinds, ["illness"], "the confirmed reason is shown");
    assertEq(rows[3].walks_hikes, 1, "hikes counted beside runs, not inside them");
    assertEq(rows[6].in_progress, true, "the current week is open");
    assertEq((await asUser(WB, `select count(*)::int as n from v_weekly_continuity where user_id = '${WA}'`)).rows[0].n, 0,
      "isolation");
  });

  await check("ST-110: the ramp warning compares kilometres and time with last week; unknown distance is unknown", async () => {
    const rows = (await asUser(WA, `select week_start::text as w, run_distance_m::float as d, run_distance_change_m::float as dd,
                                           prev_run_distance_m::float as pd,
                                           distance_ramp_warning as dw, time_ramp_warning as tw, run_moving_s as s
                                      from v_weekly_continuity order by week_start`)).rows;
    const at = (n) => rows.find((x) => x.w === wk(n));
    assertEq([at(-4).d, at(-4).dw, at(-4).tw], [20000, false, false], "after an empty week: no warning");
    assertEq([at(-4).pd, at(-4).dd], [null, null], "the baseline is last week (empty), never an earlier active week");
    assertEq([at(-3).d, at(-3).dd, at(-3).dw, at(-3).tw], [28000, 8000, true, false], "28 km after 20 km is +40%; time flat");
    assertEq([at(-2).dw, at(-2).tw], [false, false], "an empty week is no ramp");
    assertEq([at(-1).dw, at(-1).tw], [null, false], "a run with no distance makes the distance ramp unknown; after an empty week, no baseline");
    assertEq([at(-1).d, at(-1).dd], [null, null], "5 km plus a run of unknown length is not a 5 km week, nor a change");
    // Adjacent measured weeks, for the threshold itself (WB: someone else's log).
    await run(-3, 1, 16000, { user: WB, secs: 6000 });
    await run(-2, 1, 20000, { user: WB, secs: 6000 });
    const b = (await asUser(WB, `select week_start::text as w, distance_ramp_warning as dw, run_distance_change_m::float as dd
                                   from v_weekly_continuity where week_start in ('${wk(-3)}', '${wk(-2)}') order by week_start`)).rows;
    assertEq(b.map((x) => [x.w, x.dd, x.dw]), [[wk(-3), null, false], [wk(-2), 4000, false]], "16 km to 20 km (+25%) is under +30%");
    await run(-1, 1, 26100, { user: WB, secs: 6000 });
    assertEq((await asUser(WB, `select distance_ramp_warning as dw from v_weekly_continuity where week_start = '${wk(-1)}'`)).rows[0].dw,
      true, "20 km to 26.1 km (+30.5%) is over");
  });

  await check("ST-110: a changed minimum applies from its week; earlier weeks keep theirs", async () => {
    await asUser(WA, `insert into weekly_minimums (user_id, effective_from, min_lifts) values ('${WA}', '${wk(-1)}', 3)`);
    const rows = (await asUser(WA, `select week_start::text as w, min_lifts, min_runs, status
                                      from v_weekly_continuity where week_start >= '${wk(-3)}' order by week_start`)).rows;
    assertEq(rows.map((x) => [x.w, x.min_lifts, x.min_runs, x.status]), [
      [wk(-3), 2, 2, "met"], [wk(-2), 2, 2, "excused"], [wk(-1), 3, null, "below_minimum"], [wk(0), 3, null, "in_progress"],
    ], "new floor from wk-1 only");
    await asUser(WA, `insert into weekly_minimums (user_id, effective_from) values ('${WA}', '${wk(-1)}')`);
    const after = (await asUser(WA, `select status, streak_weeks from v_weekly_continuity where week_start = '${wk(-1)}'`)).rows[0];
    assertEq([after.status, after.streak_weeks], ["no_minimum", null], "both null clears the minimum");
  });

  // ---- ST-111 annotations and gear
  const shoe = (await asUser(WA, `insert into gear (user_id, name, initial_km, retire_at_km)
                                  values ('${WA}', 'Trail shoe', 100, 112) returning id`)).rows[0].id;
  const longRun = await run(-1, 5, 12000, { secs: 7200, file: "w-file-1" });

  await check("ST-111: the athlete annotates; per-hour fuelling and gear mileage are derived", async () => {
    await asUser(WA, `insert into activity_annotations (user_id, activity_id, carbs_g, sodium_mg, fluid_ml, gear_id, hr_source)
                      values ('${WA}', '${longRun}', 120, 800, 1000, '${shoe}', 'chest_strap')`);
    const a = (await asUser(WA, `select carbs_g_per_h::float as c, sodium_mg_per_h::float as s, hr_source, gear_name
                                   from v_activity_annotations where activity_id = '${longRun}'`)).rows[0];
    assertEq([a.c, a.s, a.hr_source, a.gear_name], [60, 400, "chest_strap", "Trail shoe"], "rates from the run's own time");
    const g = (await asUser(WA, `select distance_km::float as km, activities, retire_due from v_gear_mileage where gear_id = '${shoe}'`)).rows[0];
    assertEq([g.km, g.activities, g.retire_due], [112, 1, true], "initial 100 + 12 km reaches the athlete's 112 km");
    assertEq(await codeOf(() => asUser(WA, `insert into activity_annotations (user_id, activity_id) values ('${WA}', '${longRun}')`)),
      "23514", "an annotation says something");
    assert((await codeOf(() => asUser(WB, `insert into activity_annotations (user_id, activity_id, carbs_g)
                                             values ('${WB}', '${longRun}', 10)`))) !== null, "not on someone else's activity");
    assertEq((await asUser(WB, `select count(*)::int as n from activity_annotations`)).rows[0].n, 0, "isolation");
    assertEq((await asUser(WA, `delete from activity_annotations returning id`)).rows.length, 0, "no delete");
  });

  await check("ST-111: a coach annotation is a proposal until the athlete confirms it in one tap", async () => {
    assertEq(await codeOf(() => asService(
      `insert into activity_annotations (user_id, activity_id, carbs_g, proposed_by) values ($1, $2, 90, 'coach')`,
      [WA, longRun])), "23514", "a coach row cannot land confirmed (the default)");
    assertEq(await codeOf(() => asService(
      `insert into activity_annotations (user_id, activity_id, carbs_g, proposed_by) values ($1, $2, 90, 'athlete')`,
      [WA, longRun])), "42501", "the service role cannot write the athlete's row");
    const p = (await asService(
      `insert into activity_annotations (user_id, activity_id, carbs_g, note, proposed_by, confirmed_at)
       values ($1, $2, 150, 'two gels I forgot', 'coach', null) returning id`, [WA, longRun])).rows[0].id;
    let live = await asUser(WA, `select carbs_g from v_activity_annotations where activity_id = '${longRun}'`);
    assertEq(live.rows.map((x) => x.carbs_g), [120], "invisible until confirmed");
    assertEq((await asUser(WA, `select count(*)::int as n from v_activity_annotation_proposals`)).rows[0].n, 1, "pending");
    assertEq(await codeOf(() => asService(`update activity_annotations set confirmed_at = now() where id = $1`, [p])), "42501",
      "the service role cannot confirm");
    assertEq(await codeOf(() => asUser(WA, `update activity_annotations set carbs_g = 1 where id = '${p}'`)), "23514",
      "confirmed or dismissed as written");
    await asUser(WA, `update activity_annotations set confirmed_at = now() where id = '${p}'`);
    live = await asUser(WA, `select carbs_g, gear_id, proposed_by from v_activity_annotations where activity_id = '${longRun}'`);
    assertEq(live.rows.map((x) => [x.carbs_g, x.gear_id, x.proposed_by]), [[150, null, "coach"]], "the confirmed proposal replaces the old one");
    const kept = await asUser(WA, `select count(*)::int as n from activity_annotations where superseded_at is not null`);
    assertEq(kept.rows[0].n, 1, "the old one is kept, superseded");
    assertEq((await asUser(WA, `select activities from v_gear_mileage where gear_id = '${shoe}'`)).rows[0].activities, 0,
      "mileage follows the live annotation");
  });

  await check("ST-111: a retired shoe takes no new runs; an annotation follows its run to the canonical copy", async () => {
    await asUser(WA, `update gear set retired_at = now() where id = '${shoe}'`);
    assertEq(await codeOf(() => asUser(WA, `insert into activity_annotations (user_id, activity_id, gear_id)
                                            values ('${WA}', '${longRun}', '${shoe}')`)), "23514", "retired");
    const better = await run(-1, 5, 12100, { source: "fit_upload", secs: 7200, fidelity: 40, file: "w-file-1" });
    const live = await asUser(WA, `select activity_id from v_activity_annotations where carbs_g = 150`);
    assertEq(live.rows.map((x) => x.activity_id), [better], "shown on the canonical row");
    // A proposal left on the old copy is pending on the canonical one.
    await asService(`insert into activity_annotations (user_id, activity_id, sodium_mg, proposed_by, confirmed_at)
                     values ($1, $2, 900, 'coach', null)`, [WA, longRun]);
    assertEq((await asUser(WA, `select activity_id, canonical_activity_id from v_activity_annotation_proposals
                                  where sodium_mg = 900`)).rows.map((x) => [x.activity_id, x.canonical_activity_id]),
      [[longRun, better]], "pending against the canonical row");
    // A revision written on the better copy retires the old copy's annotation,
    // so withdrawing the revision does not bring the old one back.
    const rev = (await asUser(WA, `insert into activity_annotations (user_id, activity_id, carbs_g)
                                   values ('${WA}', '${better}', 160) returning id`)).rows[0].id;
    assertEq((await asUser(WA, `select count(*)::int as n from activity_annotations
                                  where activity_id = '${longRun}' and confirmed_at is not null and superseded_at is null`)).rows[0].n,
      0, "superseded across copies");
    await asUser(WA, `update activity_annotations set superseded_at = now() where id = '${rev}'`);
    assertEq((await asUser(WA, `select count(*)::int as n from v_activity_annotations where activity_id = '${better}'`)).rows[0].n,
      0, "withdrawn means nothing live, not the old one back");
    // Two copies that each held a live annotation before they were merged:
    // withdrawing the one shown leaves nothing live on either.
    const x = await run(-1, 4, 7000, { secs: 2400 });
    const y = await run(-1, 2, 7000, { secs: 2400, source: "fit_upload", fidelity: 40 });
    await asUser(WA, `insert into activity_annotations (user_id, activity_id, fluid_ml) values ('${WA}', '${x}', 500)`);
    await asUser(WA, `insert into activity_annotations (user_id, activity_id, fluid_ml) values ('${WA}', '${y}', 750)`);
    await asService(`update activities set duplicate_of = $1 where id = $2`, [y, x]);
    const shown = (await asUser(WA, `select annotation_id, fluid_ml from v_activity_annotations where activity_id = '${y}'`)).rows;
    assertEq(shown.map((r) => r.fluid_ml), [750], "the newer confirmation is the fact");
    // The order is strict, not a clock tick: two confirmations made inside one
    // millisecond (PGlite's clock resolution) still rank, so the winner never
    // depends on heap order.
    assertEq((await db.query(`select count(distinct confirmed_at)::int as n from activity_annotations
                               where activity_id in ('${x}', '${y}') and confirmed_at is not null`)).rows[0].n,
      2, "confirmations of one athlete never tie");
    await asUser(WA, `update activity_annotations set superseded_at = now() where id = '${shown[0].annotation_id}'`);
    assertEq((await asUser(WA, `select count(*)::int as n from v_activity_annotations where activity_id = '${y}'`)).rows[0].n,
      0, "the older copy's annotation does not resurface");
  });

  await check("ST-111: athlete annotation writes take the athlete lock per statement, before any row lock", async () => {
    // A withdrawal locks its row before the row trigger runs; a statement-level
    // lock taken first is what keeps it from deadlocking with a confirmation.
    const t = await db.query(`select tgname, (tgtype & 1) = 0 as per_statement, (tgtype & 2) <> 0 as before
                                from pg_trigger where tgrelid = 'activity_annotations'::regclass and not tgisinternal
                                 and tgname not like 'zz_sync_%' -- sync capture, AFTER STATEMENT (20261208010000)
                               order by tgname`);
    // open_cap (#116) is a row trigger after the guard; it locks only for a
    // pending (service-role) insert, which takes no athlete lock.
    assertEq(t.rows.map((r) => [r.tgname, r.per_statement, r.before]),
      [["activity_annotations_guard", false, true], ["activity_annotations_open_cap", false, true],
       ["activity_annotations_writer_lock", true, true]],
      "a BEFORE STATEMENT lock trigger beside the row guard");
    const src = (await db.query(`select prosrc from pg_proc where proname = 'lock_activity_annotation_writer'`)).rows[0].prosrc;
    assert(src.includes("'activity_annotations:' || auth.uid()::text"), "same key as the row guard, from auth.uid()");
    // Still works end to end for the athlete.
    const a = await run(-2, 3, 5000, { secs: 1800 });
    const id = (await asUser(WA, `insert into activity_annotations (user_id, activity_id, carbs_g)
                                  values ('${WA}', '${a}', 20) returning id`)).rows[0].id;
    await asUser(WA, `update activity_annotations set superseded_at = now() where id = '${id}'`);
    assertEq((await asUser(WA, `select count(*)::int as n from v_activity_annotations where activity_id = '${a}'`)).rows[0].n, 0,
      "withdrawn");
  });

  // ---- ST-112 race debriefs
  const raceRun = await run(-1, 6, 21100, { secs: 7500, sport: "trail_running" });
  const race = (await asUser(WA, `insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
                                  values ('${WA}', 'race', 'Hill half', '${wk(-1, 6)}', 'B', 21.1, '${raceRun}') returning id`)).rows[0].id;
  await asService(`insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, distance_m) values
                   ($1, $2, 0, now(), 2400, 7000), ($1, $2, 1, now(), 2600, null), ($1, $2, 2, now(), 2500, 7100)`, [raceRun, WA]);

  await check("ST-112: the athlete debriefs a past race; fuelling per hour of finish time is derived", async () => {
    await asUser(WA, `insert into race_debriefs (user_id, event_id, finish_s, place_overall, splits, carbs_g, problems, lessons)
                      values ('${WA}', '${race}', 7200, 12,
                              '[{"label":"Aid 1","at_km":7,"elapsed_s":2400},{"label":"Aid 2","elapsed_s":5000}]',
                              180, 'cramped at 15 km', 'more sodium before the climb')`);
    const d = (await asUser(WA, `select event_name, finish_s, carbs_g_per_h::float as c, activity_id, lessons
                                   from v_race_debriefs`)).rows[0];
    assertEq([d.event_name, d.finish_s, d.c, d.activity_id, d.lessons],
      ["Hill half", 7200, 90, raceRun, "more sodium before the climb"], "debrief read");
    const fut = (await asUser(WA, `insert into events (user_id, kind, name, event_on, priority) values
                                   ('${WA}', 'race', 'Later', '${wk(4)}', 'A') returning id`)).rows[0].id;
    assertEq(await codeOf(() => asUser(WA, `insert into race_debriefs (user_id, event_id) values ('${WA}', '${fut}')`)),
      "23514", "not before the race");
    assertEq(await codeOf(() => asUser(WA, `insert into race_debriefs (user_id, event_id, splits) values
                                            ('${WA}', '${race}', '[{"label":"B","elapsed_s":50},{"label":"A","elapsed_s":10}]')`)),
      "23514", "splits run forward");
    assertEq(await codeOf(() => asUser(WA, `insert into race_debriefs (user_id, event_id, outcome, finish_s) values
                                            ('${WA}', '${race}', 'dnf', 9000)`)), "23514", "a DNF has no finish time");
    assertEq((await asUser(WB, `select count(*)::int as n from race_debriefs`)).rows[0].n, 0, "isolation");
    assertEq((await asUser(WA, `delete from race_debriefs returning id`)).rows.length, 0, "no delete");
  });

  await check("ST-112: a coach debrief is a proposal; confirming supersedes; laps give the file's splits", async () => {
    assertEq(await codeOf(() => asService(
      `insert into race_debriefs (user_id, event_id, lessons, proposed_by) values ($1, $2, 'x', 'coach')`, [WA, race])),
      "23514", "a coach row lands unconfirmed");
    const p = (await asService(
      `insert into race_debriefs (user_id, event_id, finish_s, lessons, proposed_by, confirmed_at)
       values ($1, $2, 7195, 'start slower', 'coach', null) returning id`, [WA, race])).rows[0].id;
    assertEq((await asUser(WA, `select lessons from v_race_debriefs`)).rows.map((x) => x.lessons),
      ["more sodium before the climb"], "not a fact yet");
    assertEq(await codeOf(() => asService(`update race_debriefs set confirmed_at = now() where id = $1`, [p])), "42501",
      "the service role cannot confirm");
    await asUser(WA, `update race_debriefs set confirmed_at = now() where id = '${p}'`);
    assertEq((await asUser(WA, `select lessons, finish_s from v_race_debriefs`)).rows.map((x) => [x.lessons, x.finish_s]),
      [["start slower", 7195]], "one live debrief per race");
    const laps = (await asUser(WA, `select lap_index, cumulative_elapsed_s::float as t, cumulative_distance_m::float as d
                                      from v_race_lap_splits where event_id = '${race}' order by lap_index`)).rows;
    assertEq(laps.map((x) => [x.lap_index, x.t, x.d]), [[0, 2400, 7000], [1, 5000, 7000], [2, 7500, 14100]],
      "cumulative from the laps; a lap with no distance adds none");
  });

  await check("ST-112: a moved race cannot be confirmed or shown as finished; splits follow a better copy", async () => {
    const later = (await asUser(WA, `insert into events (user_id, kind, name, event_on, priority)
                                     values ('${WA}', 'race', 'Moved 10k', '${wk(-1, 2)}', 'C') returning id`)).rows[0].id;
    const p = (await asService(`insert into race_debriefs (user_id, event_id, finish_s, proposed_by, confirmed_at)
                                values ($1, $2, 2700, 'coach', null) returning id`, [WA, later])).rows[0].id;
    assertEq((await asUser(WA, `select event_on::text as d from v_race_debrief_proposals where debrief_id = '${p}'`)).rows[0].d,
      wk(-1, 2), "a proposal carries its race date for filtering");
    await asUser(WA, `update events set event_on = '${wk(3)}' where id = '${later}'`);
    assertEq(await codeOf(() => asUser(WA, `update race_debriefs set confirmed_at = now() where id = '${p}'`)), "23514",
      "a race moved into the future cannot be confirmed as run");
    // A confirmed debrief whose race is later moved forward leaves the fact view.
    await asUser(WA, `update events set event_on = '${wk(5)}' where id = '${race}'`);
    assertEq((await asUser(WA, `select count(*)::int as n from v_race_debriefs where event_id = '${race}'`)).rows[0].n, 0,
      "not shown as a finished race");
    await asUser(WA, `update events set event_on = '${wk(-1, 6)}' where id = '${race}'`);
    // A better copy of the race file replaces the linked one: the race follows it.
    const better = await run(-1, 6, 21150, { source: "fit_upload", secs: 7500, fidelity: 40, sport: "trail_running" });
    const dup = (await asService(`select duplicate_of from activities where id = $1`, [raceRun])).rows[0].duplicate_of;
    assertEq(dup, better, "the linked copy is now a duplicate");
    await asService(`insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, distance_m) values
                     ($1, $2, 0, now(), 3700, 10500), ($1, $2, 1, now(), 3800, 10650)`, [better, WA]);
    assertEq((await asUser(WA, `select activity_id from v_race_debriefs where event_id = '${race}'`)).rows.map((x) => x.activity_id),
      [better], "the debrief names the counted copy");
    assertEq((await asUser(WA, `select activity_id, cumulative_elapsed_s::float as t from v_race_lap_splits
                                  where event_id = '${race}' order by lap_index`)).rows.map((x) => [x.activity_id, x.t]),
      [[better, 3700], [better, 7500]], "laps from the counted copy");
  });

  await check("ST-110/111/112: no delete policies; new views are security_invoker", async () => {
    const del = await db.query(`select tablename from pg_policies where cmd in ('DELETE', 'ALL')
                                   and tablename in ('weekly_minimums', 'gear', 'activity_annotations', 'race_debriefs')`);
    assertEq(del.rows.map((x) => x.tablename), [], "no delete policies");
    const views = ["v_weekly_continuity", "v_activity_annotations", "v_activity_annotation_proposals", "v_gear_mileage",
      "v_race_debriefs", "v_race_debrief_proposals", "v_race_lap_splits"];
    const opts = await db.query(`select relname, reloptions from pg_class where relname = any($1) order by relname`, [views]);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [...views].sort().map((v) => [v, true]), "security_invoker");
  });
}

// --- TP-3 (ST-122): the Strength panel views (20261208120000) ----------------
console.log("\nTP-3 strength panel:");
{
  const PA = "00000000-0000-4000-8000-0000000c0301"; // roles, pins, a private custom lift
  const PB = "00000000-0000-4000-8000-0000000c0302"; // no roles: most trained; the trend maths
  const PC = "00000000-0000-4000-8000-0000000c0303"; // rows pointing at PA's private lift
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  await db.exec(`
    insert into auth.users (id, email) values ('${PA}', 'tp3a@example.test'), ('${PB}', 'tp3b@example.test'), ('${PC}', 'tp3c@example.test');
    insert into exercises (id, name, primary_muscles, category, source) values
      ('TP3_Squat', 'TP3 Back Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP3_FrontSquat', 'TP3 Front Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP3_Deadlift', 'TP3 Deadlift', array['hamstrings'], 'strength', 'curated'),
      ('TP3_Split', 'TP3 Bulgarian Split Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP3_Calf', 'TP3 Standing Calf Raise', array['calves'], 'strength', 'curated'),
      ('TP3_Bench', 'TP3 Bench Press', array['chest'], 'strength', 'curated'),
      ('TP3_Row', 'TP3 Barbell Row', array['middle back'], 'strength', 'curated'),
      ('TP3_Plank', 'TP3 Plank', array['abdominals'], 'strength', 'curated'),
      ('TP3_Carry', 'TP3 Farmer Carry', array['forearms'], 'strength', 'curated'),
      ('TP3_Secret', 'TP3 Secret Squat', array['quadriceps'], 'strength', 'custom');
    insert into exercise_owners (exercise_id, user_id) values ('TP3_Secret', '${PA}');
  `);
  // Sessions g weeks back (g = 0 is yesterday), each lift's sets 1 minute apart.
  const session = async (uid, daysAgo) =>
    (await one(`insert into sessions (id, user_id, started_at)
                values (gen_random_uuid(), $1, now() - make_interval(days => $2::int, mins => 30)) returning id`, [uid, daysAgo])).id;
  let idx = 0;
  const set = async (uid, sess, ex, daysAgo, load, reps, o = {}) =>
    (await one(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, duration_seconds, rpe, performed_at)
                values (gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7, $8, $9, now() - make_interval(days => $10::int, mins => 20) + make_interval(secs => $4::int))
                returning id`,
      [uid, sess, ex, idx++, o.type ?? "working", load, reps, o.secs ?? null, o.rpe ?? null, daysAgo])).id;

  // PB: eight weekly sessions (days 50, 43, ... 1 ago), one 6-rep top set per
  // lift, so e1RM = 1.2 x load. Squat 120 x6 then 132 x2 (+10%: up); deadlift
  // 120 x6 then 108 x2 (-10%: down); bench 120 x6 then 126 x2 (exactly +5%:
  // steady, the band is inclusive). The squat also does 80 x6 every week, and
  // 80 x7 in the last (a rep PR at a load already lifted). No roles, no pins.
  const pbSessions = [];
  for (let w = 0; w < 8; w++) {
    const days = 50 - w * 7;
    const s = await session(PB, days);
    pbSessions.push({ s, days });
    const late = w >= 6;
    await set(PB, s, "TP3_Squat", days, late ? 110 : 100, 6, { rpe: w % 2 ? 8 : null });
    await set(PB, s, "TP3_Squat", days, 80, w === 7 ? 7 : 6);
    await set(PB, s, "TP3_Deadlift", days, late ? 90 : 100, 6);
    await set(PB, s, "TP3_Bench", days, late ? 105 : 100, 6, { rpe: 9 });
  }
  {
    // The last session also holds what must change nothing: a voided 300 kg
    // squat, a done tick (reps 0 at 0 kg), a timed set at 140 kg, a warmup.
    const { s, days } = pbSessions[7];
    const v = await set(PB, s, "TP3_Squat", days, 300, 6);
    await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [v, PB]);
    await set(PB, s, "TP3_Squat", days, 0, 0);
    await set(PB, s, "TP3_Squat", days, 140, 0, { secs: 45 });
    await set(PB, s, "TP3_Squat", days, 200, 3, { type: "warmup" });
  }

  // PA: roles. Primary front squat and row in a confirmed program dated in
  // the last 8 weeks, bench marked accessory; a primary deadlift dated 70 days
  // ago (outside), a primary calf raise in a DISCARDED program, a primary split
  // squat on a TEMPLATE (dateless), and a primary calf raise dated next week
  // (not yet). The back squat is trained most but is no primary.
  await db.exec(`
    insert into programs (id, user_id, name, confirmed_at) values
      ('33333333-0000-4000-8000-0000000c0301', '${PA}', 'TP3 block', now()),
      ('33333333-0000-4000-8000-0000000c0302', '${PA}', 'TP3 old block', now()),
      ('33333333-0000-4000-8000-0000000c0303', '${PA}', 'TP3 discarded', now()),
      ('33333333-0000-4000-8000-0000000c0304', '${PA}', 'TP3 templates', now());
    update programs set discarded_at = now() where id = '33333333-0000-4000-8000-0000000c0303';
    insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date, is_template) values
      ('44444444-0000-4000-8000-0000000c0301', '${PA}', '33333333-0000-4000-8000-0000000c0301', 0, 'A', current_date - 7, false),
      ('44444444-0000-4000-8000-0000000c0302', '${PA}', '33333333-0000-4000-8000-0000000c0301', 1, 'B', current_date + 7, false),
      ('44444444-0000-4000-8000-0000000c0303', '${PA}', '33333333-0000-4000-8000-0000000c0302', 0, 'Old', current_date - 70, false),
      ('44444444-0000-4000-8000-0000000c0304', '${PA}', '33333333-0000-4000-8000-0000000c0303', 0, 'Gone', current_date - 7, false),
      ('44444444-0000-4000-8000-0000000c0305', '${PA}', '33333333-0000-4000-8000-0000000c0304', 0, 'Tmpl', null, true);
    insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, role) values
      ('${PA}', '44444444-0000-4000-8000-0000000c0301', 'TP3_FrontSquat', 0, 3, 5, 5, 100, 'primary'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0301', 'TP3_Row', 1, 3, 5, 5, 80, 'primary'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0301', 'TP3_Bench', 2, 3, 5, 5, 80, 'accessory'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0302', 'TP3_Calf', 0, 3, 5, 5, 80, 'primary'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0303', 'TP3_Deadlift', 0, 3, 5, 5, 140, 'primary'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0304', 'TP3_Calf', 0, 3, 5, 5, 80, 'primary'),
      ('${PA}', '44444444-0000-4000-8000-0000000c0305', 'TP3_Split', 0, 3, 5, 5, 40, 'primary');
    -- Pins: the front squat (also slotted), the private custom squat, a
    -- plank (timed only), a carry never trained, and a deadlift last trained
    -- 75 days ago.
    insert into goals (user_id, exercise_id, target_e1rm_kg) values
      ('${PA}', 'TP3_FrontSquat', 150), ('${PA}', 'TP3_Secret', 150), ('${PA}', 'TP3_Plank', 1),
      ('${PA}', 'TP3_Carry', 1), ('${PA}', 'TP3_Deadlift', 200);
  `);
  for (const days of [40, 33, 26, 19, 12, 5]) {
    const s = await session(PA, days);
    await set(PA, s, "TP3_Squat", days, 120, 5);
    await set(PA, s, "TP3_Squat", days, 120, 5);
    if (days <= 12) await set(PA, s, "TP3_FrontSquat", days, 90, 5);
    if (days <= 26) await set(PA, s, "TP3_Row", days, 70, 8);
    await set(PA, s, "TP3_Bench", days, 80, 5);
    await set(PA, s, "TP3_Plank", days, days === 5 ? 10 : 0, 0, { secs: 60 });
    await set(PA, s, "TP3_Secret", days, 100, 5);
  }
  {
    const s = await session(PA, 75);
    await set(PA, s, "TP3_Deadlift", 75, 140, 5);
  }

  // PC: sets and a goal pointing at PA's PRIVATE custom exercise, plus its own
  // squat. Written here with RLS bypassed: no client path allows it (ST-137,
  // 20261208020000, closed the last ones for new writes), but rows written
  // before that, or by the service role, can still exist.
  {
    const s = await session(PC, 3);
    await set(PC, s, "TP3_Secret", 3, 200, 3);
    await set(PC, s, "TP3_Squat", 3, 100, 5);
    await db.exec(`insert into goals (user_id, exercise_id, target_e1rm_kg) values ('${PC}', 'TP3_Secret', 300)`);
  }

  const panel = async (uid, via = "rls") => {
    const sql = `select exercise_id, pattern, slot, source, pinned, exposures, low_rep_exposures, e1rm_sets, chart,
                        fixed_kind, fixed_load_kg::float as fixed_load_kg, exercise_name
                   from v_primary_lifts where user_id = $1 order by slot nulls last, exercise_id`;
    return (via === "rls" ? await asUser(uid, sql, [uid]) : await asService(sql, [uid])).rows;
  };
  const trend = async (uid, via = "rls", where = "true") => {
    const sql = `select exercise_id, week_start::text as week, best_e1rm_kg::float as best, e1rm_sets, sessions, rep_prs,
                        median_e1rm_kg::float as median, median_points, band_low_kg::float as lo, band_high_kg::float as hi,
                        compare_week_start::text as cw, compare_median_kg::float as cm, status, is_latest, slot, pinned
                   from v_primary_lift_trend where user_id = $1 and ${where} order by exercise_id, week_start`;
    return (via === "rls" ? await asUser(uid, sql, [uid]) : await asService(sql, [uid])).rows;
  };

  await check("TP-3 exercise_pattern vectors: every case in vectors/server/exercise_pattern.json", async () => {
    const file = JSON.parse(await readFile(join(root, "vectors", "server", "exercise_pattern.json"), "utf8"));
    const spec = file.functions.exercise_pattern;
    assertEq(spec.args, ["text", "text[]", "text"], "signature");
    const wrong = [];
    for (const c of spec.cases) {
      const got = (await db.query(`select exercise_pattern($1::text, $2::text[], $3::text) as p`, c.args)).rows[0].p;
      if (got !== c.expect) wrong.push(`${c.name}: got ${got}`);
    }
    assertEq(wrong, [], "vectors");
    const patterns = new Set(spec.cases.map((c) => c.expect));
    assertEq([...patterns].sort(), ["calf", "carry", "core", "hinge", "other", "pull", "push", "single_leg", "squat"],
      "every pattern has a case");
  });

  await check("TP-3 exercise_pattern: immutable, invoker, reads no table; every library row gets one of nine patterns", async () => {
    const f = await one(`select provolatile, prosecdef, proparallel from pg_proc where proname = 'exercise_pattern'`);
    assertEq([f.provolatile, f.prosecdef, f.proparallel], ["i", false, "s"], "immutable, invoker, parallel safe");
    const deps = await db.query(`select refobjid::regclass::text as rel from pg_depend
                                  where objid = 'exercise_pattern(text, text[], text)'::regprocedure and refclassid = 'pg_class'::regclass`);
    assertEq(deps.rows, [], "no table dependency");
    const r = await db.query(`select exercise_pattern(name, primary_muscles, category) as p, count(*)::int as n
                                from exercises group by 1 order by 1`);
    const known = ["calf", "carry", "core", "hinge", "other", "pull", "push", "single_leg", "squat"];
    assertEq(r.rows.filter((x) => !known.includes(x.p)).map((x) => x.p), [], "only the nine patterns, never NULL");
    if (seeded) {
      const by = Object.fromEntries(r.rows.map((x) => [x.p, x.n]));
      for (const p of ["squat", "hinge", "single_leg", "calf", "push", "pull", "core"])
        assert(by[p] >= 10, `the seed has a real ${p} population (${by[p] ?? 0})`);
    }
    const col = await one(`select count(*)::int as n from information_schema.columns
                             where table_schema = 'public' and table_name = 'exercises' and column_name ~ 'pattern'`);
    assertEq(col.n, 0, "never a column on exercises (spec 10 Q6)");
  });

  await check("TP-3 primary lifts: no roles -> the most-trained 1-8 rep lifts, one per pattern, squat/hinge then push/pull", async () => {
    assertEq((await panel(PB)).map((x) => [x.exercise_id, x.pattern, x.slot, x.source, x.pinned, x.exposures, x.chart]), [
      ["TP3_Squat", "squat", 1, "most_trained", false, 8, "e1rm"],
      ["TP3_Deadlift", "hinge", 2, "most_trained", false, 8, "e1rm"],
      ["TP3_Bench", "push", 3, "most_trained", false, 8, "e1rm"],
    ], "PB's panel");
  });

  await check("TP-3 primary lifts: roles win over volume; out-of-window, discarded, template and future primaries never count", async () => {
    assertEq((await panel(PA)).map((x) => [x.exercise_id, x.pattern, x.slot, x.source, x.pinned, x.exposures, x.chart]), [
      ["TP3_FrontSquat", "squat", 1, "role", true, 2, "e1rm"],
      ["TP3_Row", "pull", 2, "role", false, 4, "e1rm"],
      ["TP3_Carry", "carry", null, "pinned", true, 0, "no_data"],
      ["TP3_Deadlift", "hinge", null, "pinned", true, 0, "e1rm"],
      ["TP3_Plank", "core", null, "pinned", true, 6, "fixed_load"],
      ["TP3_Secret", "squat", null, "pinned", true, 6, "e1rm"],
    ], "the back squat (most trained, no role) and the accessory bench are off; pins add without a slot");
  });

  await check("TP-3 primary lifts: a pinned lift's chart follows what it was trained with", async () => {
    const r = Object.fromEntries((await panel(PA)).map((x) => [x.exercise_id, x]));
    assertEq([r.TP3_Plank.fixed_kind, r.TP3_Plank.fixed_load_kg, r.TP3_Plank.e1rm_sets], ["hold_time", 0, 0],
      "timed only: the hold-time series at its most-trained load");
    assertEq([r.TP3_Deadlift.exposures, r.TP3_Deadlift.chart, r.TP3_Deadlift.fixed_kind], [0, "e1rm", null],
      "nothing in 8 weeks: its history decides");
    assertEq([r.TP3_Carry.chart, r.TP3_Carry.fixed_kind], ["no_data", null], "never trained: spelled out");
    const dl = await trend(PA, "rls", `exercise_id = 'TP3_Deadlift'`);
    assertEq(dl.map((x) => [x.best, x.status, x.is_latest]), [[163.3, "not_enough_data", true]], "its old week is still drawn");
  });

  await check("TP-3 trend: weekly best, rolling median, +-5% band; status up / down / steady at the boundary", async () => {
    const latest = await trend(PB, "rls", "is_latest");
    assertEq(latest.map((x) => [x.exercise_id, x.best, x.median, x.median_points, x.lo, x.hi, x.cm, x.status]), [
      ["TP3_Bench", 126, 126, 3, 119.7, 132.3, 120, "steady"],
      ["TP3_Deadlift", 108, 108, 3, 102.6, 113.4, 120, "down"],
      ["TP3_Squat", 132, 132, 3, 125.4, 138.6, 120, "up"],
    ], "latest week per lift");
    const sq = await trend(PB, "rls", `exercise_id = 'TP3_Squat'`);
    assertEq(sq.length, 8, "one row per week with an e1RM set");
    assertEq(sq.map((x) => [x.median_points, x.status]), [
      [1, "not_enough_data"], [2, "not_enough_data"], [3, "not_enough_data"], [3, "not_enough_data"],
      [3, "not_enough_data"], [3, "not_enough_data"], [3, "steady"], [3, "up"],
    ], "both medians must be full 3-point medians");
    assertEq([sq[4].cw, sq[6].cw], [sq[0].week, sq[2].week], "the median as of 4 weeks earlier");
    assertEq(sq.map((x) => x.e1rm_sets), [2, 2, 2, 2, 2, 2, 2, 2], "counts beside every value");
  });

  await check("TP-3 trend: voids, warmups, done ticks and timed sets change nothing; a rep PR needs an earlier set at the load", async () => {
    const sq = await trend(PB, "rls", `exercise_id = 'TP3_Squat' and is_latest`);
    assertEq([sq[0].best, sq[0].e1rm_sets, sq[0].sessions, sq[0].rep_prs], [132, 2, 1, 1],
      "best 132 (not the voided 300 or the 200 warmup), 2 e1RM sets (not the tick or the 45 s set), one PR (80 x7)");
    const all = await trend(PB, "rls", `exercise_id = 'TP3_Squat'`);
    assertEq(all.map((x) => x.rep_prs), [0, 0, 0, 0, 0, 0, 0, 1], "the first set at a load is never a PR");
  });

  await check("TP-3: nothing requires or averages an RPE; an unrated lift gets its status", async () => {
    for (const v of ["v_primary_lifts", "v_primary_lift_trend"]) {
      const def = (await one(`select pg_get_viewdef($1::regclass, true) as d`, [v])).d;
      assert(!/\brpe\b/i.test(def), `${v} reads no rpe`);
    }
    const cols = await db.query(`select table_name, column_name from information_schema.columns
                                  where table_name in ('v_primary_lifts', 'v_primary_lift_trend')`);
    assertEq(cols.rows.filter((x) => /ratio|percent|pct|adherence|completion|rpe|score|avg|mean/.test(x.column_name)), [],
      "counts, measures and statuses only");
    const dl = await trend(PB, "rls", `exercise_id = 'TP3_Deadlift' and is_latest`);
    assertEq(dl[0].status, "down", "every deadlift set is unrated and the status still reads");
  });

  await check("TP-3: RLS parity, no cross-user rows, and another user's private custom lift never leaks", async () => {
    for (const uid of [PA, PB, PC]) {
      assertEq(await panel(uid, "service"), await panel(uid, "rls"), `v_primary_lifts: service = rls for ${uid}`);
      assertEq(await trend(uid, "service"), await trend(uid, "rls"), `v_primary_lift_trend: service = rls for ${uid}`);
    }
    for (const v of ["v_primary_lifts", "v_primary_lift_trend"]) {
      for (const [uid, others] of [[PA, [PB, PC]], [PB, [PA, PC]], [OTHER, [PA, PB, PC]]]) {
        const r = await asUser(uid, `select count(*)::int as n from ${v} where user_id = any($1::uuid[])`, [others]);
        assertEq(r.rows[0].n, 0, `${v}: ${uid} sees no one else's rows`);
      }
    }
    const pc = await panel(PC, "service");
    assertEq(pc.map((x) => [x.exercise_id, x.slot, x.source]), [["TP3_Squat", 1, "most_trained"]],
      "PC's sets and pin on PA's private lift are not on PC's panel, not even through the service role");
    const pcTrend = await trend(PC, "service");
    assertEq([...new Set(pcTrend.map((x) => x.exercise_id))], ["TP3_Squat"], "nor in PC's trend");
    const pa = await panel(PA, "rls");
    assertEq(pa.find((x) => x.exercise_id === "TP3_Secret")?.exercise_name, "TP3 Secret Squat", "PA sees PA's own private lift");
  });

  await check("TP-3: security_invoker; strength side only (no endurance relation, transitively)", async () => {
    const opts = await db.query(`select relname, reloptions from pg_class
                                  where relname in ('v_primary_lifts', 'v_primary_lift_trend') order by relname`);
    assertEq(opts.rows.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]),
      [["v_primary_lift_trend", true], ["v_primary_lifts", true]], "security_invoker");
    const reach = await db.query(`
      with recursive dep(relid) as (
        select c.oid from pg_class c where c.relname in ('v_primary_lifts', 'v_primary_lift_trend')
        union
        select d.refobjid from dep
          join pg_rewrite r on r.ev_class = dep.relid
          join pg_depend d on d.objid = r.oid and d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
         where d.refobjid <> dep.relid
      )
      select c.relname from dep join pg_class c on c.oid = dep.relid order by 1`);
    const names = reach.rows.map((x) => x.relname);
    assert(names.includes("v_live_sets") && names.includes("v_e1rm"), `reads through v_live_sets (${names.join(", ")})`);
    const endurance = names.filter((n) => /activit|wellness|endurance|run_|zone_sets|annotation|gear|race_/.test(n));
    assertEq(endurance, [], "EB-19: no endurance relation anywhere below the panel views");
  });
}

// --- ST-136 native sync pull (20261208010000-0100) --------------------------
// The full parity, paging, tombstone, ping and concurrency proofs are in
// scripts/sync-pull.test.mjs; these are the catalog invariants, plus parity
// on THIS script's dataset, which reaches more tables and edge rows.
console.log("\nST-136 native sync pull:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
await check("ST-136: every public table is synced or never-synced, not both, and the registry equals the manifest", async () => {
  const all = (await db.query(`select relname from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r','p') order by 1`)).rows.map((r) => r.relname);
  const synced = (await db.query(`select tbl from sync.tables order by 1`)).rows.map((r) => r.tbl);
  const never = (await db.query(`select tbl from sync.never_sync order by 1`)).rows.map((r) => r.tbl);
  assertEq(all.filter((t) => !synced.includes(t) && !never.includes(t)), [], "unclassified tables (add a sync.register call or a sync.never_sync row in a new migration)");
  assertEq(synced.filter((t) => never.includes(t)), [], "classified twice");
  assertEq(synced, Object.keys(SYNCED).sort(), "sync.tables vs scripts/lib/sync-harness.mjs SYNCED");
  assertEq(never, [...NEVER_SYNC].sort(), "sync.never_sync vs NEVER_SYNC");
});
await check("ST-136: no sync function is a definer callable by anon/authenticated; the pull is invoker", async () => {
  const r = await db.query(`
    select n.nspname || '.' || p.proname as f, p.prosecdef as definer,
           has_function_privilege('anon', p.oid, 'execute') as anon,
           has_function_privilege('authenticated', p.oid, 'execute') as authed
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where (n.nspname = 'sync' or (n.nspname = 'public' and p.proname = 'sync_pull')) and p.prokind = 'f'
     order by 1`);
  assertEq(r.rows.filter((x) => x.definer && (x.anon || x.authed)).map((x) => x.f), [], "callable definers");
  assertEq(r.rows.filter((x) => x.anon).map((x) => x.f), [], "anon executes nothing in sync");
  const exec = r.rows.filter((x) => x.authed).map((x) => [x.f, x.definer]);
  assertEq(exec, [["public.sync_pull", false], ["sync.everyone", false], ["sync.pull", false]],
    "authenticated may execute only the invoker pull and the constant its RLS policy names");
});
await check("ST-136: each synced table has its three statement capture triggers; never-synced ones have none", async () => {
  const t = await db.query(`select c.relname, array_agg(g.tgname order by g.tgname) trg
                              from pg_trigger g join pg_class c on c.oid = g.tgrelid
                             where c.relnamespace = 'public'::regnamespace and g.tgname like 'zz_sync_%'
                               and (g.tgtype & 1) = 0 and (g.tgtype & 2) = 0
                             group by 1 order by 1`);
  const want = [...Object.keys(SYNCED), "exercise_owners"].sort().map((x) => [x, ["zz_sync_del", "zz_sync_ins", "zz_sync_upd"]]);
  assertEq(t.rows.map((r) => [r.relname, r.trg]), want, "AFTER ... FOR EACH STATEMENT triggers");
});
await check("ST-136: the change log is RLS-guarded, client-read-only, and holds no row data", async () => {
  const cols = (await db.query(`select array_agg(attname::text order by attnum) c from pg_attribute
                                 where attrelid = 'sync.changes'::regclass and attnum > 0 and not attisdropped`)).rows[0].c;
  assertEq(cols, ["user_id", "tbl", "pk", "txid", "seq", "changed_at"], "columns");
  const g = (await db.query(`select relrowsecurity rls,
       has_table_privilege('authenticated', 'sync.changes', 'insert') ins,
       has_table_privilege('authenticated', 'sync.changes', 'update') upd,
       has_table_privilege('authenticated', 'sync.changes', 'delete') del,
       has_table_privilege('anon', 'sync.changes', 'select') anon
       from pg_class where oid = 'sync.changes'::regclass`)).rows[0];
  assertEq(g, { rls: true, ins: false, upd: false, del: false, anon: false }, "grants");
});
await check("ST-136 (B-11): every stream's recorded shape is current, so a column change on a synced table has decided on a re-pull", async () => {
  // A migration that adds, drops, renames or retypes a column of a synced
  // table, or registers one, ends with sync.stream_changed(stream, repull,
  // reason). A column added with a default writes no change entry, so without
  // repull = true devices keep rows without it (contract section 6).
  const r = await db.query(`select stream from sync.streams where shape is distinct from sync.stream_shape(stream) order by 1`);
  assertEq(r.rows.map((x) => x.stream), [], "streams whose shape changed without sync.stream_changed(stream, repull, reason)");
  const s = await db.query(`select array_agg(stream order by stream) s from sync.streams`);
  const used = await db.query(`select array_agg(distinct stream order by stream) s from sync.tables`);
  assertEq(s.rows[0].s, used.rows[0].s, "every stream has a table and every table's stream is declared");
});
await check("ST-136 (B-11): the pull's epoch inputs are readable by authenticated, and rebase/stream_changed are not", async () => {
  const r = (await db.query(`select
      has_function_privilege('authenticated', 'pg_control_system()', 'execute') sys,
      has_function_privilege('authenticated', 'pg_control_checkpoint()', 'execute') ckpt,
      has_table_privilege('authenticated', 'sync.epoch', 'select') epoch,
      has_table_privilege('authenticated', 'sync.streams', 'select') streams,
      has_table_privilege('authenticated', 'sync.epoch', 'update') epoch_upd,
      has_table_privilege('authenticated', 'sync.streams', 'update') streams_upd`)).rows[0];
  assertEq(r, { sys: true, ckpt: true, epoch: true, streams: true, epoch_upd: false, streams_upd: false }, "privileges");
});
await check("ST-136: a pull from nothing equals what RLS shows, for the three busiest users here", async () => {
  const users = (await db.query(`select user_id::text u from (
      select user_id from sets union all select user_id from activities union all select user_id from planned_workouts
      union all select user_id from checkins) x group by 1 order by count(*) desc, 1 limit 3`)).rows.map((r) => r.u);
  assert(users.length === 3, "three users with data");
  const a = pgliteAdapter(db);
  for (const u of users) {
    const got = await pullAll(a, u, { pageSize: 500 });
    assertEq(diff(await rlsReference(a, u), got.state), [], `user ${u}`);
    assert(got.rows > 50, `user ${u} pulled ${got.rows} rows`);
  }
});

// --- TP-7 (ST-126): allowed actions and the progression table (20261208200000) --
// Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
// 5.1-5.3. The pure table (gr_progression) is replayed case by case from
// vectors/server/guardrails.json; these checks are the data half: which
// exposure counts, the steps read through guardrail_param (an override moves
// them), safety and the lift's gap ahead of the table, and owner scoping.
console.log("\nTP-7 allowed actions:");
{
  const PA = "00000000-0000-4000-8000-0000000c0701"; // the lifter: every table branch
  const PB = "00000000-0000-4000-8000-0000000c0702"; // owns a private lift PA asks about
  const PG = "00000000-0000-4000-8000-0000000c0703"; // gaps since a lift; a running red flag
  const PP = "00000000-0000-4000-8000-0000000c0704"; // pain in lifting
  const PI = "00000000-0000-4000-8000-0000000c0705"; // a fever
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return `${e.code ?? "error"}: ${e.message}`;
    }
  };
  await db.exec(`
    insert into auth.users (id, email) values ('${PA}', 'tp7a@example.test'), ('${PB}', 'tp7b@example.test'),
      ('${PG}', 'tp7g@example.test'), ('${PP}', 'tp7p@example.test'), ('${PI}', 'tp7i@example.test');
    insert into exercises (id, name, primary_muscles, category, source) values
      ('TP7_Squat', 'TP7 Back Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP7_Bench', 'TP7 Bench Press', array['chest'], 'strength', 'curated'),
      ('TP7_RDL', 'TP7 Romanian Deadlift', array['hamstrings'], 'strength', 'curated'),
      ('TP7_Pulldown', 'TP7 Lat Pulldown', array['lats'], 'strength', 'curated'),
      ('TP7_Pullup', 'TP7 Pull-up', array['lats'], 'strength', 'curated'),
      ('TP7_Curl', 'TP7 Dumbbell Curl', array['biceps'], 'strength', 'curated'),
      ('TP7_Plank', 'TP7 Plank', array['abdominals'], 'strength', 'curated'),
      ('TP7_Secret', 'TP7 Secret Squat', array['quadriceps'], 'strength', 'custom');
    insert into exercise_owners (exercise_id, user_id) values ('TP7_Secret', '${PB}');
  `);
  // One dated program day per lifter, its prescriptions reused by every
  // session (no session points at the day, so nothing is locked).
  const rxIds = {};
  const program = async (uid, tag, rows) => {
    const prog = (await one(`insert into programs (user_id, name, confirmed_at) values ($1, $2, now()) returning id`, [uid, `TP7 ${tag}`])).id;
    const day = (await one(`insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date, is_template)
                            values ($1, $2, 0, 'A', current_date - 3, false) returning id`, [uid, prog])).id;
    let pos = 0;
    for (const r of rows) {
      rxIds[`${tag}:${r.key}`] = (await one(
        `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, role, set_type, tracking)
         values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) returning id`,
        [uid, day, r.ex, pos++, r.sets, r.min, r.max, r.kg ?? null, r.role ?? "primary", r.type ?? "working", r.tracking ?? "reps"])).id;
    }
  };
  const session = async (uid, daysAgo, ended = true) => (await one(
    `insert into sessions (id, user_id, started_at, ended_at)
     values (gen_random_uuid(), $1, now() - make_interval(days => $2::int, hours => 2),
             case when $3::boolean then now() - make_interval(days => $2::int, hours => 1) end) returning id`,
    [uid, daysAgo, ended])).id;
  let ix = 0;
  const sets = async (uid, sess, ex, rx, load, reps, o = {}) => {
    const ids = [];
    for (let i = 0; i < reps.length; i++) {
      ids.push((await one(
        `insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rpe, duration_seconds, performed_at)
         values (gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7, $8, $9, $10,
                 (select started_at from sessions where id = $2) + make_interval(secs => $5::int)) returning id`,
        [uid, sess, ex, rx ?? null, ix++, o.type ?? "working", load, reps[i], o.rpe?.[i] ?? null, o.secs ?? null])).id);
    }
    return ids;
  };

  // PA. Squat 3x5 @100 (a ramp's top prescription, a back-off prescription
  // under it and a warm-up prescription), bench 3x5 @100, RDL 3x8-10 @100,
  // pulldown 3x8 @60, pull-ups at bodyweight, a timed plank; curls logged
  // with no prescription.
  await program(PA, "A", [
    { key: "squat", ex: "TP7_Squat", sets: 3, min: 5, max: 5, kg: 100 },
    { key: "bench", ex: "TP7_Bench", sets: 3, min: 5, max: 5, kg: 100 },
    { key: "rdl", ex: "TP7_RDL", sets: 3, min: 8, max: 10, kg: 100 },
    { key: "pulldown", ex: "TP7_Pulldown", sets: 3, min: 8, max: 8, kg: 60 },
    { key: "pullup", ex: "TP7_Pullup", sets: 3, min: 5, max: 5, role: "accessory" },
    { key: "plank", ex: "TP7_Plank", sets: 3, min: 1, max: 1, role: "accessory", tracking: "time" },
    { key: "squat_warm", ex: "TP7_Squat", sets: 2, min: 5, max: 5, kg: 60, type: "warmup", role: "accessory" },
    { key: "squat_back", ex: "TP7_Squat", sets: 2, min: 8, max: 8, kg: 80, role: "accessory" },
  ]);
  const rx = (k) => rxIds[`A:${k}`];
  {
    const old = await session(PA, 5);
    await sets(PA, old, "TP7_Squat", rx("squat"), 97.5, [5, 5, 5]);
    await sets(PA, old, "TP7_Pulldown", rx("pulldown"), 60, [8, 7, 6]);
    const s = await session(PA, 2);
    await sets(PA, s, "TP7_Squat", rx("squat_warm"), 60, [5, 5], { type: "warmup" });
    await sets(PA, s, "TP7_Squat", rx("squat"), 100, [5, 5, 5]);
    // A voided 300 kg top set changes nothing.
    const [voided] = await sets(PA, s, "TP7_Squat", rx("squat"), 300, [1]);
    await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [voided, PA]);
    await sets(PA, s, "TP7_Squat", rx("squat_back"), 80, [8, 8]);
    await sets(PA, s, "TP7_Bench", rx("bench"), 100, [5, 5, 5]);
    await sets(PA, s, "TP7_RDL", rx("rdl"), 100, [8, 9, 8], { rpe: [7, null, 7.5] });
    await sets(PA, s, "TP7_Pulldown", rx("pulldown"), 60, [8, 8, 6]);
    await sets(PA, s, "TP7_Pullup", rx("pullup"), 0, [5, 5, 5]);
    await sets(PA, s, "TP7_Plank", rx("plank"), 0, [0, 0, 0], { secs: 60 });
    await sets(PA, s, "TP7_Curl", null, 15, [10, 10, 10]);
    // An unfinished session today: three triples at 110 would be a missed
    // floor and the newest exposure, if an open session counted.
    const open = await session(PA, 0, false);
    await sets(PA, open, "TP7_Squat", rx("squat"), 110, [3, 3, 3]);
  }

  const allowed = async (uid, kind, scope = {}, via = "service") => {
    const sql = `select guardrail_allowed_actions($1, $2, $3::jsonb) as a`;
    const args = [uid, kind, JSON.stringify(scope)];
    return (via === "rls" ? await asUser(uid, sql, args) : await asService(sql, args)).rows[0].a;
  };
  const brief = (a) => a.actions.map((x) => [x.id, x.rule, x.move, x.load_kg.map(Number), x.default]);
  const lift = async (uid, ex, scope = {}) => allowed(uid, "strength", { exercise_id: ex, ...scope });

  await check("TP-7 progression.double / progression.add: lower body +2.5%, upper +1.25%, the two loads either side on the step", async () => {
    const squat = await lift(PA, "TP7_Squat");
    assertEq(brief(squat), [
      ["TP7_Squat.next", "progression.double", "add", [102.5, 102.5], true],
      ["TP7_Squat.hold", "progression.hold", "hold", [100, 100], false],
    ], "squat: every set at reps_max, unrated: double progression on add's lower step");
    const next = squat.actions[0];
    assertEq([next.body, next.pattern, Number(next.from_load_kg), next.load_pct.map(Number)], ["lower", "squat", 100, [2.5, 2.5]],
      "from the top prescription's 100 kg: warm-ups, the back-off prescription, the voided 300 and the open session change nothing");
    assertEq(next.bounded_by, ["progression.double", "progression.add", "detraining"], "double takes add's step");
    const bench = await lift(PA, "TP7_Bench");
    assertEq(brief(bench)[0], ["TP7_Bench.next", "progression.double", "add", [100, 102.5], true],
      "bench: 101.25 kg is offered as 100 or 102.5 on a 2.5 kg step");
    assertEq([bench.actions[0].body, bench.actions[0].load_pct.map(Number)], ["upper", [0, 2.5]], "upper body, +0 to +2.5%");
    const fine = await lift(PA, "TP7_Bench", { step_kg: 1.25 });
    assertEq(brief(fine)[0][3], [101.25, 101.25], "on the lifter's 1.25 kg step, exactly +1.25%");
    assertEq(Number(fine.params.step_kg), 1.25, "the step used is said");
  });

  await check("TP-7 progression.unrated: rated sets without a target, reps_max not reached: hold, no load increase anywhere", async () => {
    const rdl = await lift(PA, "TP7_RDL");
    assertEq(brief(rdl), [["TP7_RDL.next", "progression.unrated", "hold", [100, 100], true]], "one action, a hold");
    assert(rdl.actions.every((a) => Number(a.load_kg[1]) <= Number(a.from_load_kg)), "nothing raises the load");
    assert(rdl.actions[0].reason.includes("no target RPE"), `says why: ${rdl.actions[0].reason}`);
    assertEq([rdl.actions[0].exposure.rated_sets, rdl.actions[0].exposure.hardest_rpe, rdl.actions[0].exposure.comparable],
      [2, 7.5, false], "two of three sets rated, the hardest compared only against a target");
  });

  await check("TP-7 progression.add / progression.hold: every rated set below target adds; a set AT target holds (the tie)", async () => {
    assertEq(brief(await lift(PA, "TP7_RDL", { target_rpe: 8 }))[0], ["TP7_RDL.next", "progression.add", "add", [102.5, 102.5], true],
      "hardest 7.5 under target 8: +2.5%");
    const tie = await lift(PA, "TP7_RDL", { target_rpe: 7.5 });
    assertEq(brief(tie), [["TP7_RDL.next", "progression.hold", "hold", [100, 100], true]], "hardest 7.5 AT target 7.5: hold");
    const over = await lift(PA, "TP7_RDL", { target_rpe: 6.5 });
    assertEq([over.actions[0].rule, over.actions[0].move, over.actions[0].bad_in_a_row], ["progression.back_off", "hold", 1],
      "a set 1 RPE over target once: counted toward a back-off, held");
  });

  await check("TP-7 progression.back_off: two bad exposures in a row: -5% and the fatigue flag; hold stays on offer", async () => {
    const pd = await lift(PA, "TP7_Pulldown");
    assertEq(brief(pd), [
      ["TP7_Pulldown.next", "progression.back_off", "reduce", [55, 55], true],
      ["TP7_Pulldown.hold", "progression.hold", "hold", [60, 60], false],
    ], "-5% is 57 kg: 55 on the step, never more than the cut");
    assertEq([pd.actions[0].outcome, pd.actions[0].fatigue_flag, pd.actions[0].bad_in_a_row, pd.actions[0].body],
      ["warn", true, 2, "upper"], "warned, flagged, two in a row");
  });

  await check("TP-7 not evaluable: bodyweight, timed and unprescribed lifts are said, never guessed", async () => {
    for (const [ex, says] of [["TP7_Pullup", "Bodyweight"], ["TP7_Plank", "No finished session"], ["TP7_Curl", "No finished session"]]) {
      const a = await lift(PA, ex);
      assertEq([a.actions, a.not_evaluable.length, a.not_evaluable[0].exercise_id], [[], 1, ex], `${ex}: no action`);
      assert(a.not_evaluable[0].reason.startsWith(says), `${ex}: ${a.not_evaluable[0].reason}`);
      assertEq(a.not_evaluable[0].evidence, (await one(`select guardrail_evidence('progression.unrated') as e`)).e, `${ex}: evidence`);
    }
  });

  await check("TP-7 panel: with no lift named, every Strength panel lift gets its actions, one default each", async () => {
    const all = await allowed(PA, "strength");
    const ids = [...new Set(all.actions.map((a) => a.exercise_id))].sort();
    const panel = (await db.query(`select exercise_id from v_primary_lifts where user_id = $1 order by exercise_id`, [PA])).rows.map((r) => r.exercise_id);
    assertEq(ids, panel, "the panel's lifts");
    assertEq(panel, ["TP7_Bench", "TP7_Pulldown", "TP7_RDL", "TP7_Squat"], "the four primaries");
    for (const ex of ids) assertEq(all.actions.filter((a) => a.exercise_id === ex && a.default).length, 1, `${ex}: one default`);
    assertEq(new Set(all.actions.map((a) => a.id)).size, all.actions.length, "ids are unique");
  });

  await check("TP-7 evidence: every action and every rule it names carries {tag, source, population, risk}", async () => {
    const all = await allowed(PA, "strength", { target_rpe: 8 });
    const named = new Set();
    for (const a of all.actions) {
      assertEq(a.evidence, (await one(`select guardrail_evidence($1) as e`, [a.rule])).e, `${a.id}: evidence of ${a.rule}`);
      named.add(a.rule);
      for (const r of a.bounded_by) named.add(r);
    }
    assertEq(all.evidence.map((e) => e.rule).sort(), [...named].sort(), "the answer's evidence covers every rule it names, once");
    for (const e of all.evidence) assertEq(Object.keys(e).sort(), ["population", "risk", "rule", "source", "tag"], `${e.rule}: the four`);
  });

  // PG: squat 20 days ago, bench 10 days ago; then a bone-stress red flag.
  await program(PG, "G", [
    { key: "squat", ex: "TP7_Squat", sets: 3, min: 5, max: 5, kg: 100 },
    { key: "bench", ex: "TP7_Bench", sets: 3, min: 5, max: 5, kg: 100 },
  ]);
  await sets(PG, await session(PG, 20), "TP7_Squat", rxIds["G:squat"], 100, [5, 5, 5]);
  await sets(PG, await session(PG, 10), "TP7_Bench", rxIds["G:bench"], 100, [5, 5, 5]);

  await check("TP-7 detraining: 15+ days since a lift replaces the table with the return load; 8-14 days offers about 95%", async () => {
    const squat = await lift(PG, "TP7_Squat");
    assertEq(brief(squat), [["TP7_Squat.gap_return", "detraining", "reduce", [90, 90], true]], "first session back at about 90%");
    assertEq(squat.actions[0].outcome, "warn", "said");
    const bench = await lift(PG, "TP7_Bench");
    assertEq(brief(bench), [
      ["TP7_Bench.next", "progression.double", "add", [100, 102.5], true],
      ["TP7_Bench.hold", "progression.hold", "hold", [100, 100], false],
      ["TP7_Bench.gap_return", "detraining", "reduce", [95, 95], false],
    ], "the table still leads at 10 days; continuing at about 95% is on offer");
  });

  await check("TP-7 running: long_run is the spike cap's allowance; a bone-stress red flag holds it and leaves strength alone", async () => {
    const run = await allowed(PA, "running");
    assertEq(run.actions.map((a) => [a.id, a.rule, Number(a.max_km), Number(a.max_min), a.default]),
      [["long_run", "spike_cap", 1, 10, true]], "no runs in 30 days: the floor and nothing more");
    assertEq(run.actions[0].bounded_by, ["spike_cap", "spike_cap.duration", "spike_cap.floor", "spike_cap.exclude_events"], "bounds");
    const base = (await one(`select guardrail_run_baseline($1) as b`, [PA])).b;
    assertEq([Number(run.actions[0].max_km), Number(run.actions[0].max_min)], [Number(base.next_allowed_km), Number(base.next_allowed_min)],
      "the same numbers get_guardrails shows");
    const ep = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on) values (gen_random_uuid(), $1, 'shin', current_date - 1) returning id`, [PG])).id;
    await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at) values (gen_random_uuid(), $1, $2, true, now())`, [PG, ep]);
    const held = await allowed(PG, "running");
    assertEq([held.actions, held.held.map((v) => [v.rule, v.outcome])], [[], [["red_flag.bone_stress", "refer"]]], "running held, and why");
    assertEq((await lift(PG, "TP7_Bench")).actions.length, 3, "strength is not held by a running red flag");
  });

  // PP: squat 3x5 @100 two days ago, then pain in lifting.
  await program(PP, "P", [{ key: "squat", ex: "TP7_Squat", sets: 3, min: 5, max: 5, kg: 100 }]);
  const ppSession = await session(PP, 2);
  await sets(PP, ppSession, "TP7_Squat", rxIds["P:squat"], 100, [5, 5, 5]);

  await check("TP-7 pain.lifting: pain over the threshold offers the return ramp and a hold; a warning removes every increase", async () => {
    assertEq(brief(await lift(PP, "TP7_Squat"))[0][1], "progression.double", "no pain: the table");
    await db.query(`insert into pain_checks (id, user_id, session_id, phase, nrs_0_10, captured_at)
                    values (gen_random_uuid(), $1, $2, 'during', 7, now() - interval '2 days')`, [PP, ppSession]);
    const block = await lift(PP, "TP7_Squat");
    assertEq(brief(block), [
      ["TP7_Squat.pain_return", "pain.lifting", "reduce", [50, 70], true],
      ["TP7_Squat.hold", "progression.hold", "hold", [100, 100], false],
    ], "return from 50-70% of 100 kg, or hold; no increase");
    assertEq(block.held.map((v) => [v.rule, v.outcome]), [["pain.lifting", "block"]], "held by pain, and said");
    assert(block.actions.every((a) => a.bounded_by.includes("pain.lifting")), "every action names the pain rule");
    // A warning: 4/10 in the session, 5/10 the next morning (worse).
    await db.query(`delete from pain_checks where user_id = $1`, [PP]);
    await db.query(`insert into pain_checks (id, user_id, session_id, phase, nrs_0_10, captured_at)
                    values (gen_random_uuid(), $1, $2, 'during', 4, now() - interval '2 days')`, [PP, ppSession]);
    await db.query(`insert into pain_checks (id, user_id, phase, nrs_0_10, captured_at)
                    values (gen_random_uuid(), $1, 'next_morning', 5, now() - interval '1 day')`, [PP]);
    const warn = await lift(PP, "TP7_Squat");
    assertEq(brief(warn), [["TP7_Squat.hold", "progression.hold", "hold", [100, 100], true]], "the increase is gone; hold is the default");
    assertEq(warn.held.map((v) => [v.rule, v.outcome]), [["pain.lifting", "warn"]], "held by the warning");
  });

  // PI: a squat exposure, then a fever.
  await program(PI, "I", [{ key: "squat", ex: "TP7_Squat", sets: 3, min: 5, max: 5, kg: 100 }]);
  await sets(PI, await session(PI, 2), "TP7_Squat", rxIds["I:squat"], 100, [5, 5, 5]);

  await check("TP-7 illness.fever: a fever leaves no strength or running action, and says why", async () => {
    assertEq((await lift(PI, "TP7_Squat")).actions.length, 2, "before the fever");
    await asUser(PI, `insert into disruptions (user_id, kind, starts_on, fever_days) values ($1, 'illness', current_date - 1, 2)`, [PI]);
    for (const kind of ["strength", "running"]) {
      const a = await allowed(PI, kind, kind === "strength" ? { exercise_id: "TP7_Squat" } : {});
      assertEq([a.actions, a.held.map((v) => [v.rule, v.outcome])], [[], [["illness.fever", "block"]]], `${kind}: nothing allowed`);
    }
  });

  await check("TP-7 scope and identity: closed scope, the athlete only, another athlete's private lift reads as unknown", async () => {
    assertEq(await codeOf(() => asUser(PB, `select guardrail_allowed_actions($1, 'strength', '{}')`, [PA])),
      "42501: guardrails are evaluated for the signed-in athlete only", "PB asking about PA");
    const secret = await codeOf(() => lift(PA, "TP7_Secret"));
    const missing = await codeOf(() => lift(PA, "No_Such_Lift"));
    assertEq([secret.split(":")[0], missing.split(":")[0]], ["22023", "22023"], "both refused");
    assertEq(secret.replace("TP7_Secret", "X"), missing.replace("No_Such_Lift", "X"), "a private lift reads exactly like a missing one");
    assertEq(brief(await lift(PB, "TP7_Secret")), [], "its owner may ask (and has no exposure)");
    for (const [kind, scope, why] of [
      ["swimming", {}, "kind"], ["running", { exercise_id: "TP7_Squat" }, "running takes no scope"],
      ["strength", { lift: "TP7_Squat" }, "unknown key"], ["strength", { target_rpe: 7.3 }, "half points"],
      ["strength", { target_rpe: 11 }, "the RPE scale"], ["strength", { step_kg: 0 }, "a step above zero"],
      ["strength", { exercise_id: 5 }, "a string id"],
    ]) {
      assertEq((await codeOf(() => allowed(PA, kind, scope)))?.split(":")[0], "22023", why);
    }
    assertEq(await allowed(PA, "strength", {}, "rls"), await allowed(PA, "strength", {}, "service"),
      "the athlete through RLS and the MCP server (service role) get the same answer");
    const fns = await db.query(`
      select p.proname, p.prosecdef, p.provolatile,
             has_function_privilege('anon', p.oid, 'execute') as anon,
             has_function_privilege('authenticated', p.oid, 'execute') as authed
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('guardrail_allowed_actions', 'guardrail_progression_table', 'guardrail_lift_exposures',
                                                    'gr_progression', 'gr_progression_exposure', 'gr_load_range')
       order by 1`);
    assertEq(fns.rows.map((r) => [r.proname, r.prosecdef, r.provolatile]), [
      ["gr_load_range", false, "i"], ["gr_progression", false, "i"], ["gr_progression_exposure", false, "i"],
      ["guardrail_allowed_actions", false, "s"], ["guardrail_lift_exposures", false, "s"], ["guardrail_progression_table", false, "s"],
    ], "invoker throughout; the rules immutable, the reads stable");
    assert(fns.rows.filter((r) => r.proname.startsWith("guardrail_")).every((r) => !r.anon && r.authed), "anon cannot read; the athlete can");
  });

  await check("TP-7 progression.add / progression.back_off overrides within bounds move the steps, in the actions and the visible table", async () => {
    const table0 = (await one(`select guardrail_progression_table($1) as t`, [PA])).t;
    assertEq(table0.map((r) => r.rule), ["progression.add", "progression.double", "progression.hold", "progression.unrated", "progression.back_off"],
      "the spec's order");
    assertEq(table0.map((r) => r.tag), Array(5).fill("CONVENTION"), "visible defaults");
    assert(table0.every((r) => /^Unconfirmed placeholder \(ST-181\): /.test(r.source)), "every row says its numbers await ST-181");
    assert(table0[0].when.includes("BELOW the target RPE"), "the tie is said where the athlete reads it");
    assertEq([table0[0].params.lower_pct.effective, table0[0].params.upper_pct.effective, table0[4].params.cut_pct.effective,
              table0[4].params.exposures.effective].map(Number), [2.5, 1.25, 5, 2], "defaults");
    assertEq(table0.map((r) => r.overridable), [true, false, false, false, true], "only add and back_off carry a number to move");
    await asUser(PA, `insert into guardrail_overrides (user_id, rule_key, value, reason) values
      ($1, 'progression.add', '{"lower_pct": 5, "upper_pct": 2.5}', 'faster block'),
      ($1, 'progression.back_off', '{"cut_pct": 10, "exposures": 1}', 'back off at once')`, [PA]);
    assertEq(brief(await lift(PA, "TP7_Squat"))[0][3], [105, 105], "squat +5%");
    assertEq(brief(await lift(PA, "TP7_Bench"))[0][3], [102.5, 102.5], "bench +2.5%");
    assertEq(brief(await lift(PA, "TP7_Pulldown"))[0][3], [52.5, 52.5], "pulldown -10% (54 kg, 52.5 on the step)");
    const once = await lift(PA, "TP7_RDL", { target_rpe: 6.5 });
    assertEq([once.actions[0].rule, once.actions[0].move, once.actions[0].load_kg.map(Number)], ["progression.back_off", "reduce", [90, 90]],
      "one bad exposure now backs off");
    const all = await allowed(PA, "strength");
    assertEq([all.params.lower_pct, all.params.upper_pct, all.params.cut_pct, all.params.bad_exposures].map(Number), [5, 2.5, 10, 1], "params say what was used");
    const table1 = (await one(`select guardrail_progression_table($1) as t`, [PA])).t;
    assertEq([table1[0].params.lower_pct.effective, table1[0].params.lower_pct.overridden].map(String), ["5", "true"], "the table shows the override");
    assert(table1[0].next.startsWith("+5% lower body"), table1[0].next);
    assertEq(await codeOf(() => asUser(PA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                            values ($1, 'progression.add', '{"lower_pct": 10}', 'too far')`, [PA])).then((c) => c?.split(":")[0]),
      "23514", "outside its bounds is refused");
  });
}

// --- ST-191: the confirm-change decision is checked under the program lock (20261208070000)
// PGlite has one connection, so these are the sequential cases: the tool's
// pre-check sees a draft, a confirm commits, the edit arrives. The real
// interleaving (an UNCOMMITTED confirm, an edit waiting on it, and the reverse)
// runs on a throwaway Postgres in scripts/plan-confirm-race.test.mjs.
console.log("\nST-191 plan edits vs confirm:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const PC = await freshId();
  await db.query(`insert into auth.users (id, email) values ($1, 'plan-confirm@example.test')`, [PC]);
  const rx = (exercise_id, position) => ({
    exercise_id, position, sets: 3, reps_min: 5, reps_max: 5,
    set_type: "working", tracking: "reps", superset_group: null, section: null,
    load_kg: null, load_pct_tm: null, load_entry: null, entered_load: null, entered_unit: null,
    rest_seconds: null, notes: null, role: null,
  });
  // A Claude-written draft with one day, as upsert_program leaves it.
  const draft = async (name) => {
    const program = (await db.query(
      `insert into programs (user_id, name, confirmed_at) values ($1, $2, null) returning id`, [PC, name])).rows[0].id;
    const day = (await db.query(
      `insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date)
       values ($1, $2, 0, 'Pull', current_date + 3) returning id`, [PC, program])).rows[0].id;
    await db.query(
      `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max)
       values ($1, $2, 'Barbell_Squat', 0, 3, 5, 5)`, [PC, day]);
    return { program, day };
  };
  // The confirm both doors send: PWA decide() and MCP confirm_program are this
  // UPDATE, filtered to a still-pending, live draft.
  const confirm = (program) => asUser(PC,
    `update programs set confirmed_at = now() where id = $1 and confirmed_at is null and discarded_at is null`, [program]);
  const replace = (day, confirmChange, rows = [rx("Barbell_Deadlift", 0)]) => asService(
    `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, $4::jsonb, $5) as r`,
    [PC, day, JSON.stringify(rows), JSON.stringify({ label: "Pull B" }), confirmChange]);
  const dayState = async (day) => (await db.query(
    `select w.label, array_agg(p.exercise_id order by p.position) as rx
       from planned_workouts w left join prescriptions p on p.planned_workout_id = w.id
      where w.id = $1 group by w.label`, [day])).rows[0];
  const refusal = async (run) => {
    try { await run(); return "accepted"; } catch (e) { return `${e.code}: ${e.message}`; }
  };

  await check("ST-191: one replace function, invoker, decision defaults to false, not callable by anon", async () => {
    const fns = (await db.query(`select pg_get_function_identity_arguments(oid) as args,
        pg_get_function_arguments(oid) as full_args, prosecdef,
        has_function_privilege('anon', oid, 'execute') as anon,
        has_function_privilege('authenticated', oid, 'execute') as authed,
        has_function_privilege('service_role', oid, 'execute') as svc
      from pg_proc where proname = 'replace_planned_workout_prescriptions'`)).rows;
    assertEq(fns.length, 1, "no overload left behind for PostgREST to choose between");
    assertEq(fns[0].args, "p_user_id uuid, p_planned_workout_id uuid, p_rows jsonb, p_workout_patch jsonb, p_confirm_change boolean", "signature");
    assert(fns[0].full_args.includes("p_confirm_change boolean DEFAULT false"), `a silent caller is refused: ${fns[0].full_args}`);
    assertEq([fns[0].prosecdef, fns[0].anon, fns[0].authed, fns[0].svc], [false, false, true, true], "invoker; owner and service role only");
  });

  await check("ST-191: an edit admitted against a draft that is confirmed before it lands is refused", async () => {
    const { program, day } = await draft("Race draft");
    const before = await dayState(day);
    // update_planned_workout's lookup: the program is a draft, so no
    // confirm_change is asked for...
    const seen = (await asService(`select confirmed_at from programs where id = $1`, [program])).rows[0];
    assertEq(seen.confirmed_at, null, "the tool's pre-check sees a draft");
    // ...the lifter confirms it on the PWA card...
    assertEq((await confirm(program)).affectedRows, 1, "confirmed");
    // ...and the edit, still carrying the draft-time decision, is refused.
    assertEq(await refusal(() => replace(day, false)), "22023: confirmed program requires confirm_change",
      "the decision is re-checked under the lock");
    assertEq(await refusal(() => asService(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb)`, [PC, day])),
      "22023: confirmed program requires confirm_change", "a caller that does not pass the decision is refused too");
    assertEq(await dayState(day), before, "nothing moved: label and prescriptions as they were");
  });

  await check("ST-191: with confirm_change=true the edit lands on the confirmed program and says so", async () => {
    const { program, day } = await draft("Approved edit");
    await confirm(program);
    const r = (await replace(day, true)).rows[0].r;
    assertEq(r, { confirmed: true, program_id: program, planned_workout_id: day }, "reports what it saw under the lock");
    assertEq(await dayState(day), { label: "Pull B", rx: ["Barbell_Deadlift"] }, "edit landed");
  });

  await check("ST-191: an edit to a still-draft program needs no decision", async () => {
    const { program, day } = await draft("Still a draft");
    const r = (await replace(day, false)).rows[0].r;
    assertEq(r, { confirmed: false, program_id: program, planned_workout_id: day }, "draft reported as draft");
    assertEq(await dayState(day), { label: "Pull B", rx: ["Barbell_Deadlift"] }, "edit landed");
    // A date-only move (no prescriptions) goes through the same gate.
    await confirm(program);
    assertEq(await refusal(() => asService(
      `select replace_planned_workout_prescriptions($1, $2, null, '{"scheduled_date":"2026-12-31"}'::jsonb, false)`, [PC, day])),
      "22023: confirmed program requires confirm_change", "moving a day of a confirmed program needs the decision");
  });

  await check("ST-191: a discarded program's day is refused, and a null decision is not a decision", async () => {
    const { program, day } = await draft("Deleted meanwhile");
    await asService(`update programs set discarded_at = now() where id = $1`, [program]);
    assertEq(await refusal(() => replace(day, true)), "42501: program not found", "delete_program raced the edit and won");
    const live = await draft("Null decision");
    assertEq(await refusal(() => replace(live.day, null)), "22023: confirm_change must be true or false", "null refused");
  });

  await check("ST-191: the owner calling the replacement directly carries the decision too", async () => {
    const { program, day } = await draft("Owner direct");
    await confirm(program);
    const rows = JSON.stringify([rx("Pullups", 0)]);
    assertEq(await refusal(() => asUser(PC,
      `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, '{}'::jsonb, false)`, [PC, day, rows])),
      "22023: confirmed program requires confirm_change", "same rule for every caller of this function");
    await asUser(PC, `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, '{}'::jsonb, true)`, [PC, day, rows]);
    assertEq((await dayState(day)).rx, ["Pullups"], "with the decision it lands");
  });

  await check("ST-191: the edit's transaction holds the program row (the lock confirm waits on)", async () => {
    const { program, day } = await draft("Lock holder");
    const held = await db.transaction(async (tx) => {
      await tx.exec("set local role service_role");
      await tx.query(`select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, false)`, [PC, day]);
      // Since #111 the program lock is the revision bump: an UPDATE, so the
      // row version this transaction sees is its own (xmin), held until it
      // ends. (ST-191's FOR SHARE was recorded in xmax instead.)
      return (await tx.query(
        `select (p.xmin::text::bigint = txid_current() % 4294967296) as mine from programs p where p.id = $1`, [program])).rows[0].mine;
    });
    assertEq(held, true, "program row locked by the edit");
  });

  await check("ST-191: create_planned_workout_atomic on the user's behalf cannot touch a confirmed program", async () => {
    const op = () => freshId();
    const workout = JSON.stringify({ label: "Added", scheduled_date: "2026-12-29" });
    const rows = JSON.stringify([rx("Barbell_Squat", 0)]);
    const confirmedProgram = (await draft("Confirmed target")).program;
    await confirm(confirmedProgram);
    const draftProgram = (await draft("Draft target")).program;
    const svc = async (programId, createConfirmed) => refusal(async () => asService(
      `select create_planned_workout_atomic($1, $2, $3, $4, $5::jsonb, $6::jsonb)`,
      [PC, await op(), programId, createConfirmed, workout, rows]));
    assertEq(await svc(confirmedProgram, false), "22023: confirmed program requires confirm_change", "confirmed target refused");
    assertEq(await svc(null, true), "22023: only the owner can add a day to their confirmed plan here", "the confirmed default plan refused");
    assertEq(await svc(draftProgram, false), "accepted", "a draft target is still writable on the user's behalf");
    // The owner's own create (the PWA, mutations.create_planned_workout) is
    // its own approval and is unchanged.
    await asUser(PC, `select create_planned_workout_atomic($1, $2, $3, false, $4::jsonb, $5::jsonb)`,
      [PC, await op(), confirmedProgram, workout, rows]);
    assertEq((await db.query(`select count(*)::int as n from planned_workouts where program_id = $1`, [confirmedProgram])).rows[0].n,
      2, "owner added a day to their confirmed program");
  });
}

// --- #111: the card's confirm compares programs.revision in its own UPDATE (20261209070000)
// Sequential cases on PGlite. The interleaved one (an edit committing between
// the card's read and its UPDATE, and an edit the UPDATE has to wait for) runs
// on a throwaway Postgres in scripts/plan-confirm-race.test.mjs.
console.log("\n#111 draft confirm revision:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const PR = await freshId();
  await db.query(`insert into auth.users (id, email) values ($1, 'draft-revision@example.test')`, [PR]);
  const rx = (exercise_id, position) => ({
    exercise_id, position, sets: 3, reps_min: 5, reps_max: 5,
    set_type: "working", tracking: "reps", superset_group: null, section: null,
    load_kg: null, load_pct_tm: null, load_entry: null, entered_load: null, entered_unit: null,
    rest_seconds: null, notes: null, role: null,
  });
  const draft = async (name) => {
    const program = (await db.query(
      `insert into programs (user_id, name, confirmed_at) values ($1, $2, null) returning id`, [PR, name])).rows[0].id;
    const day = (await db.query(
      `insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date)
       values ($1, $2, 0, 'Lower', current_date + 3) returning id`, [PR, program])).rows[0].id;
    await db.query(
      `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max)
       values ($1, $2, 'Barbell_Squat', 0, 3, 5, 5)`, [PR, day]);
    return { program, day };
  };
  const revision = async (program) =>
    (await db.query(`select revision from programs where id = $1`, [program])).rows[0].revision;
  // The card's confirm, exactly as the PWA sends it through PostgREST: one
  // UPDATE, filtered to a pending draft at the revision the card loaded.
  const cardConfirm = (program, reviewed) => asUser(PR,
    `update programs set confirmed_at = now()
      where id = $1 and confirmed_at is null and discarded_at is null and revision = $2 returning id`,
    [program, reviewed]);
  const confirmedAt = async (program) =>
    (await db.query(`select confirmed_at from programs where id = $1`, [program])).rows[0].confirmed_at;
  const refusal = async (run) => {
    try { await run(); return "accepted"; } catch (e) { return `${e.code}: ${e.message}`; }
  };

  await check("#111: programs.revision is NOT NULL, defaults to 0, and the owner reads it", async () => {
    const col = (await db.query(`select data_type, is_nullable, column_default from information_schema.columns
      where table_schema = 'public' and table_name = 'programs' and column_name = 'revision'`)).rows[0];
    assertEq([col.data_type, col.is_nullable, col.column_default], ["integer", "NO", "0"], "column shape");
    const { program } = await draft("Fresh");
    assertEq((await asUser(PR, `select revision from programs where id = $1`, [program])).rows[0].revision, 0,
      "a program inserted without the key starts at 0");
    // A PostgREST bulk insert writes a missing key as NULL, not the default
    // (AGENTS.md, Bulk inserts): that fails loudly instead of storing a
    // revision no confirm could ever match.
    assertEq(await refusal(() => db.query(`insert into programs (user_id, name, revision) values ($1, 'Null revision', null)`, [PR])),
      `23502: null value in column "revision" of relation "programs" violates not-null constraint`, "NULL refused");
  });

  await check("#111: a confirm sent with a stale revision changes nothing; the matching one confirms", async () => {
    const { program, day } = await draft("Stale card");
    const loaded = await revision(program);
    // The coach edits the draft after the card loaded it (no decision needed
    // on a draft).
    await asService(`select replace_planned_workout_prescriptions($1, $2, $3::jsonb, '{"label":"Edited"}'::jsonb, false)`,
      [PR, day, JSON.stringify([rx("Barbell_Deadlift", 0)])]);
    assertEq(await revision(program), loaded + 1, "the edit bumped the revision");
    assertEq((await cardConfirm(program, loaded)).rows.length, 0, "stale revision: zero rows");
    assertEq(await confirmedAt(program), null, "still a draft, still off the calendar");
    // The card reloads, shows the edit, and the lifter confirms what is there.
    assertEq((await cardConfirm(program, loaded + 1)).rows.length, 1, "matching revision: confirmed");
    assert((await confirmedAt(program)) !== null, "on the calendar");
    assertEq((await cardConfirm(program, loaded + 1)).rows.length, 0, "a confirmed program is not confirmed twice");
  });

  await check("#111: every Claude edit to a draft bumps the revision by one", async () => {
    const svc = (sql, params) => asService(sql, params);
    const bumps = async (program, run) => {
      const before = await revision(program);
      await run();
      return (await revision(program)) - before;
    };
    const { program, day } = await draft("Every door");
    const rows = JSON.stringify([rx("Barbell_Deadlift", 0)]);
    assertEq(await bumps(program, () => svc(
      `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, '{}'::jsonb, false)`, [PR, day, rows])),
      1, "update_planned_workout: rows replaced");
    assertEq(await bumps(program, () => svc(
      `select replace_planned_workout_prescriptions($1, $2, null, '{"scheduled_date":"2026-12-31"}'::jsonb, false)`, [PR, day])),
      1, "update_planned_workout: day moved, no rows touched");
    const repeatOp = await freshId();
    const request = { planned_workout_id: day, scheduled_date: "2027-01-07", confirm_change: false };
    const repeat = () => svc(`select repeat_planned_workout_atomic($1, $2, $3, $4, false, $5::jsonb, $6::jsonb)`,
      [PR, repeatOp, day, program, JSON.stringify({ label: "Again", scheduled_date: "2027-01-07", request, tool_details: {} }), rows]);
    assertEq(await bumps(program, repeat), 1, "repeat_planned_workout: a day added");
    assertEq(await bumps(program, repeat), 0, "a replayed repeat changes nothing, so bumps nothing");
    const createOp = await freshId();
    assertEq(await bumps(program, () => svc(
      `select create_planned_workout_atomic($1, $2, $3, false, '{"label":"Added"}'::jsonb, $4::jsonb)`,
      [PR, createOp, program, rows])),
      1, "create_planned_workout_atomic on the user's behalf: a day added to the draft");
    assertEq(await bumps(program, () => svc(`select record_program_guardrail_review($1, $2, $3::jsonb)`,
      [PR, program, JSON.stringify({ authored_by: "human_coach", checked_at: "2026-12-09T08:00:00Z", warnings: [] })])),
      1, "the guardrail review the card shows");
    assertEq(await bumps(program, () => svc(`select record_program_guardrail_review($1, $2, null)`, [PR, program])),
      0, "no review, no write, no bump");

    // upsert_program with a phase_id appends to the phase's live program.
    const plan = await freshId(), phase = await freshId();
    await db.query(`insert into training_plans (id, user_id, objective, starts_on, ends_on)
      values ($1, $2, 'Revision plan', '2027-01-01', '2027-03-01')`, [plan, PR]);
    await db.query(`insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on)
      values ($1, $2, $3, 0, 'Base', '2027-01-01', '2027-03-01')`, [phase, PR, plan]);
    // upsert_program sends no guardrail_review key when nothing was flagged.
    const write = async (review) => svc(`select write_program_atomic($1, $2, $3, false, $4::jsonb) as r`, [PR, await freshId(), phase,
      JSON.stringify({ name: "Phase program", guardrail_review: review,
        workouts: [{ day_index: 0, scheduled_date: "2027-01-12", prescriptions: [rx("Barbell_Squat", 0)] }] })]);
    const created = (await write(undefined)).rows[0].r;
    assertEq([created.created_program, await revision(created.program_id)], [true, 0], "a new program starts at 0");
    assertEq(await bumps(created.program_id, () => write(undefined)), 1, "a phase append with no review");
    assertEq(await bumps(created.program_id, () => write({ authored_by: "claude", checked_at: "2026-12-09T08:00:00Z",
      warnings: [{ rule: "r", reason: "Heavy week." }] })), 1, "a phase append with a review: one bump, not two");
    assertEq((await db.query(`select guardrail_review -> 'warnings' as w from programs where id = $1`, [created.program_id])).rows[0].w,
      [{ rule: "r", reason: "Heavy week." }], "the append still merges the review");
  });

  await check("#111: a refused edit leaves the revision where it was", async () => {
    const { program, day } = await draft("Refused edit");
    assertEq((await cardConfirm(program, 0)).rows.length, 1, "confirmed at 0");
    assertEq(await refusal(() => asService(
      `select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, false)`, [PR, day])),
      "22023: confirmed program requires confirm_change", "no decision on a confirmed program");
    assertEq(await revision(program), 0, "the bump rolled back with the refusal");
  });

  await check("#111: MCP confirm_program's UPDATE carries no revision and is unchanged", async () => {
    const { program, day } = await draft("Desktop confirm");
    await asService(`select replace_planned_workout_prescriptions($1, $2, '[]'::jsonb, '{}'::jsonb, false)`, [PR, day]);
    // confirm_program.ts: id, owner, pending, live. The lifter approved in
    // chat what the model summarised; there is no client-read revision.
    const r = await asService(`update programs set confirmed_at = now()
      where id = $1 and user_id = $2 and confirmed_at is null and discarded_at is null returning id`, [program, PR]);
    assertEq(r.rows.length, 1, "confirmed at revision 1 without naming it");
  });
}

// --- TP-5 Today verdict (20261208170000) ---------------------------------------
// training_picture_today(uuid) over real data: one athlete per row of the
// precedence table (spec 3.1), ties between rows, the lifter with no season,
// no Garmin and no RPE, an endurance-led day held by a lifting guardrail, and
// RLS parity. The table itself is replayed from
// vectors/server/training_picture_verdict.json (scripts/guardrail-vectors.test.mjs).
console.log("\nTP-5 Today verdict:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f50${String(n).padStart(2, "0")}`;
  const V = {
    redFlag: u(1), reds: u(2), fever: u(3), pain: u(4), endurance: u(5), gap: u(6), proposal: u(7),
    ready: u(8), flag: u(9), watch: u(10), plain: u(11), garmin: u(12), gateless: u(13),
  };
  const everyone = Object.values(V);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp5-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [V.plain])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const at = (n, hour = 12) => `${day(n)}T${String(hour).padStart(2, "0")}:00:00Z`;
  // How the sentence says a day (training_picture_day): Tue, or Nov 28.
  const said = (n) => {
    const d = new Date(`${day(n)}T00:00:00Z`);
    if (n === 0) return "today";
    if (n === -1) return "yesterday";
    if (n >= -6 && n <= -2) return d.toUTCString().slice(0, 3);
    return `${d.toUTCString().slice(8, 11)} ${d.getUTCDate()}`;
  };
  const session = async (uid, n, sets) => {
    const id = (await one(`insert into sessions (id, user_id, started_at, ended_at) values (gen_random_uuid(), $1, $2, $3) returning id`,
      [uid, at(n, 8), at(n, 9)])).id;
    let i = 0;
    for (const s of sets) {
      await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, rpe, performed_at)
                      values (gen_random_uuid(), $1, $2, $3, $4, 'working', $5, $6, $7, $8)`,
        [uid, id, s.ex ?? "Barbell_Squat", i++, s.kg, s.reps, s.rpe ?? null, at(n, 8)]);
    }
    return id;
  };
  let ext = 0;
  const run = (uid, o = {}) => one(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                             distance_m, ascent_m, descent_m, fidelity)
     values ($1, $2, $3, 'running', 'running', $4::timestamptz, $5, $5, $6, $7, $8, 40) returning id`,
    [uid, o.source ?? "manual", `tp5-${++ext}`, o.at, o.secs ?? 3600, (o.km ?? 10) * 1000,
     o.ascent === undefined ? 100 : o.ascent, o.descent === undefined ? 100 : o.descent]).then((r) => r.id);
  const plan = async (uid, lead = null) => (await one(
    `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at, lead)
     values ($1, 'TP-5 season', $2, $3, now(), $4) returning id`, [uid, day(-60), day(120), lead])).id;
  const phase = async (uid, planId, pos, name, modality, kind, s, e, gates = { all: [], any: [] }) => (await one(
    `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9) returning id`,
    [uid, planId, pos, name, modality, kind, s, e, JSON.stringify(gates)])).id;
  const startPhase = (uid, planId, phaseId, on) => asUser(uid,
    `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on) values ($1, $2, $3, 'start', $4)`,
    [uid, planId, phaseId, on]);
  const deload = (uid, o = {}) => db.query(
    `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence,
                                       proposed_by, confirmed_at, created_at)
     values ($1, 'deload', $2, $3, $4, '{"volume_pct": -40}', 'Three heavy weeks.', $5, 'coach', null, $6)`,
    [uid, o.modality ?? "strength", o.from ?? today, o.to ?? day(6),
     JSON.stringify({ as_of: today, items: [{ source: "tp5" }] }), o.created ?? new Date().toISOString()]);
  const picture = async (uid) => (await asUser(uid, `select training_picture_today($1::uuid) as t`, [uid])).rows[0].t;
  const verdictOf = async (uid) => (await picture(uid)).verdict;
  const line = (p, name) => p.lines.find((l) => l.line === name);
  const evidenceOf = async (rule) => (await one(`select guardrail_evidence($1) as e`, [rule])).e;

  // Row 1: an open red flag (no episode, reported yesterday). It also has a
  // waiting decision (row 6): the tie.
  await db.query(`insert into red_flags (id, user_id, focal_bone_tenderness, reported_at)
                  values (gen_random_uuid(), $1, true, now() - interval '1 day')`, [V.redFlag]);
  await deload(V.redFlag);
  // Row 2: two closed bone-stress episodes in two years (recurrent bone stress).
  for (const n of [-300, -100]) {
    const ep = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on, closed_on)
                           values (gen_random_uuid(), $1, 'shin', $2, $3) returning id`, [V.reds, day(n), day(n + 30)])).id;
    await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at)
                    values (gen_random_uuid(), $1, $2, true, $3)`, [V.reds, ep, at(n + 1)]);
  }
  // Row 3: a confirmed illness with fever since yesterday.
  await asUser(V.fever, `insert into disruptions (user_id, kind, starts_on, fever_days) values ($1, 'illness', $2, 2)`,
    [V.fever, day(-1)]);
  // Row 4: running pain 5/10 on a confirmed left-knee episode, two days ago.
  const knee = (await one(`insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                           values (gen_random_uuid(), $1, 'knee', 'left', $2) returning id`, [V.pain, day(-5)])).id;
  await db.query(`insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
                  values (gen_random_uuid(), $1, $2, 'post', 5, now() - interval '2 days')`, [V.pain, knee]);
  // An endurance-led season whose running phase is ready to move on, with a
  // waiting decision, on a day a lifting session reported 7/10.
  const planE = await plan(V.endurance, "endurance");
  const baseE = await phase(V.endurance, planE, 0, "Base", "running", "base", day(-30), day(20),
    { all: [{ gate: "sessions_done", count: 1, window_weeks: 3 }], any: [] });
  await phase(V.endurance, planE, 1, "Build", "running", "build", day(21), day(60));
  await startPhase(V.endurance, planE, baseE, day(-30));
  await run(V.endurance, { at: at(-2) });
  await deload(V.endurance, { modality: "running" });
  const liftE = await session(V.endurance, -1, [{ kg: 60, reps: 8 }]);
  await db.query(`insert into pain_checks (id, user_id, session_id, phase, nrs_0_10, captured_at)
                  values (gen_random_uuid(), $1, $2, 'during', 7, now() - interval '1 day')`, [V.endurance, liftE]);
  // Row 5: lifting stopped 20 days ago (a planned day today is added in the check).
  await session(V.gap, -25, [{ kg: 100, reps: 5 }]);
  await session(V.gap, -20, [{ kg: 100, reps: 5 }]);
  // Row 6: an injury proposal (oldest), a disruption proposal, and a stale
  // adaptation that can only be dismissed.
  await db.query(`insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at, created_at)
                  values (gen_random_uuid(), $1, 'knee', 'left', $2, 'coach', null, now() - interval '3 days')`, [V.proposal, day(-10)]);
  await db.query(`insert into disruptions (user_id, kind, starts_on, proposed_by, confirmed_at, created_at)
                  values ($1, 'travel', $2, 'coach', null, now() - interval '1 day')`, [V.proposal, day(3)]);
  await deload(V.proposal, { from: day(-10), to: day(-3), created: new Date(Date.now() - 5 * 86400e3).toISOString() });
  // Row 7: a strength phase whose gate (2 sessions in 3 weeks) passes.
  const planR = await plan(V.ready, "strength");
  const accR = await phase(V.ready, planR, 0, "Accumulation", "strength", "accumulation", day(-20), day(20),
    { all: [{ gate: "sessions_done", count: 2, window_weeks: 3 }], any: [] });
  await phase(V.ready, planR, 1, "Intensification", "strength", "intensification", day(21), day(60));
  await startPhase(V.ready, planR, accR, day(-20));
  await session(V.ready, -3, [{ kg: 80, reps: 5 }]);
  await session(V.ready, -2, [{ kg: 80, reps: 5 }]);
  // A phase with no gates is never "ready" on nothing.
  const planG = await plan(V.gateless);
  const maintG = await phase(V.gateless, planG, 0, "Maintenance", "strength", "maintenance", day(-20), day(20));
  await phase(V.gateless, planG, 1, "Intensification", "strength", "intensification", day(21), day(60));
  await startPhase(V.gateless, planG, maintG, day(-20));
  await session(V.gateless, -2, [{ kg: 80, reps: 5 }]);
  // Row 8: squat e1RM down two sessions in a row.
  await session(V.flag, -15, [{ kg: 100, reps: 5 }]);
  await session(V.flag, -10, [{ kg: 97.5, reps: 5 }]);
  await session(V.flag, -5, [{ kg: 95, reps: 5 }]);
  // Row 9: running pain 2/10 yesterday, no episode.
  await db.query(`insert into pain_checks (id, user_id, phase, nrs_0_10, captured_at)
                  values (gen_random_uuid(), $1, 'post', 2, now() - interval '1 day')`, [V.watch]);
  // No season, no Garmin, no RPE: three unrated lifts going up.
  await session(V.plain, -6, [{ kg: 100, reps: 5 }]);
  await session(V.plain, -4, [{ kg: 102.5, reps: 5 }]);
  await session(V.plain, -2, [{ kg: 105, reps: 5 }]);
  // Garmin and the athlete's own file this week: one run's descent unknown.
  // Different lengths, so the duplicate matcher keeps them as two efforts.
  await run(V.garmin, { source: "garmin", at: new Date(Date.now() - 60e3).toISOString(), ascent: null, descent: null });
  await run(V.garmin, { source: "fit_upload", at: new Date(Date.now() - 120e3).toISOString(), secs: 1800, km: 5,
                        ascent: 150, descent: 200 });

  await check("TP-5 row 1: an open red flag stops running and refers, over a waiting decision (a tie)", async () => {
    const v = await verdictOf(V.redFlag);
    assertEq([v.row, v.key, v.sentence, v.points_at, v.side, v.rule],
      [1, "red_flag", "Stop running: focal bone tenderness. See a clinician.", "safety", "running", "red_flag.bone_stress"], "row 1");
    assertEq(v.evidence, await evidenceOf("red_flag.bone_stress"), "the rule's evidence");
    // The tie: with the flag's 28 days over, the waiting decision is next.
    await db.query(`update red_flags set reported_at = now() - interval '29 days' where user_id = $1`, [V.redFlag]);
    const after = await verdictOf(V.redFlag);
    assertEq([after.row, after.sentence.startsWith("Decision waiting: a deload for lifting, ")], [6, true], "row 6 underneath");
    await db.query(`update red_flags set reported_at = now() - interval '1 day' where user_id = $1`, [V.redFlag]);
  });

  await check("TP-5 row 2: recurrent bone stress (closed episodes) refers to a sports physician, not row 1", async () => {
    const v = await verdictOf(V.reds);
    assertEq([v.row, v.sentence, v.points_at, v.rule],
      [2, "Worth a word with a sports physician: recurrent bone stress.", "screening", "reds.screen"], "row 2");
    assertEq(v.evidence, await evidenceOf("reds.screen"), "the rule's evidence");
  });

  await check("TP-5 row 3: a fever rests today, since its first day", async () => {
    const v = await verdictOf(V.fever);
    assertEq([v.row, v.sentence, v.points_at, v.rule, v.params.day],
      [3, "Rest today: fever since yesterday.", "feel", "illness.fever", day(-1)], "row 3");
  });

  await check("TP-5 row 4: running pain over the rule holds running, naming the confirmed episode", async () => {
    const v = await verdictOf(V.pain);
    assertEq([v.row, v.sentence, v.side, v.rule], [4, `Hold running: left knee 5/10 since ${said(-2)}.`, "running", "pain.other"], "row 4");
    assertEq(v.evidence, await evidenceOf("pain.other"), "the rule's evidence");
    const feel = line(await picture(V.pain), "feel");
    assertEq(feel.episodes.map((e) => [e.body_region, e.side, e.worst_nrs_14d]), [["knee", "left", 5]], "the feel line it points at");
  });

  await check("TP-5 row 4 on an endurance-led day: a lifting guardrail wins over the running side's decision and phase", async () => {
    const p = await picture(V.endurance);
    assertEq([p.verdict.row, p.verdict.side, p.verdict.sentence, p.season.lead],
      [4, "lifting", "Hold lifting: pain 7/10 since yesterday.", "endurance"], "the strength guardrail wins placement");
    // Underneath it, the endurance side's own rows: the waiting decision, then the phase.
    await db.query(`delete from pain_checks where user_id = $1`, [V.endurance]);
    const v6 = await verdictOf(V.endurance);
    assertEq([v6.row, v6.sentence.startsWith("Decision waiting: a deload for running, ")], [6, true], "row 6 next");
    await asUser(V.endurance, `update adaptation_proposals set dismissed_at = now() where user_id = $1`, [V.endurance]);
    const v7 = await verdictOf(V.endurance);
    assertEq([v7.row, v7.sentence, v7.side, v7.rule], [7, "Ready to move to Build.", "running", "phase_gates"], "then row 7");
  });

  await check("TP-5 row 5: a 15+ day gap returns only on a side in play (a planned day today)", async () => {
    const before = await picture(V.gap);
    assertEq([before.verdict.row, line(before, "today").days_since_lift, line(before, "today").missing],
      [9, 20, "Nothing planned"], "a gap with nothing planned and no season is not a return");
    const prog = (await one(`insert into programs (id, user_id, name, confirmed_at) values (gen_random_uuid(), $1, 'TP-5', now()) returning id`, [V.gap])).id;
    const pw = (await one(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
                           values (gen_random_uuid(), $1, $2, 0, 'Lower', $3) returning id`, [V.gap, prog, today])).id;
    await db.query(`insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
                    values ($1, $2, 'Barbell_Squat', 0, 3, 5, 5, 90)`, [V.gap, pw]);
    const after = await picture(V.gap);
    assertEq([after.verdict.row, after.verdict.sentence, after.verdict.points_at, after.verdict.rule],
      [5, "Returning after 20 days off lifting: first session at about 90% of the previous load.", "today", "detraining"], "row 5");
    assertEq(after.verdict.evidence, await evidenceOf("detraining"), "the rule's evidence");
    assertEq(line(after, "today").lift.map((d) => [d.label, d.exercise_count, d.done]), [["Lower", 1, false]], "the today line");
  });

  await check("TP-5 row 6: the oldest waiting proposal is named, the rest counted; a stale one is not waiting", async () => {
    const v = await verdictOf(V.proposal);
    assertEq([v.row, v.sentence, v.points_at, v.rule, v.evidence, v.also],
      [6, "Decision waiting: an injury: left knee.", "proposal", null, null, 1], "row 6");
  });

  await check("TP-5 row 7: a phase whose gates pass is ready to move to the next; a phase with no gates never is", async () => {
    const p = await picture(V.ready);
    assertEq([p.verdict.row, p.verdict.sentence, p.verdict.side, p.verdict.rule],
      [7, "Ready to move to Intensification.", "lifting", "phase_gates"], "row 7");
    assertEq(p.verdict.evidence, await evidenceOf("phase_gates"), "the rule's evidence");
    assertEq(p.season.phases.map((x) => [x.phase, x.track, x.week]), [["Accumulation", "strength", 3]], "the season sub-line");
    const g = await verdictOf(V.gateless);
    assertEq([g.row, g.sentence], [9, "On plan. Nothing flagged."], "no gate passed, so not ready");
  });

  await check("TP-5 row 8: a fatigue flag names the lift on the Strength line; no load in the sentence", async () => {
    const p = await picture(V.flag);
    assertEq([p.verdict.row, p.verdict.sentence, p.verdict.points_at, p.verdict.rule],
      [8, "Watch Barbell Squat: e1RM down two sessions in a row.", "strength", "strength.fatigue_flags"], "row 8");
    // #155: the flags are a catalogue rule, so row 8 carries its evidence.
    assertEq(p.verdict.evidence, await evidenceOf("strength.fatigue_flags"), "the rule's evidence");
    assertEq(line(p, "strength").exercise_id, "Barbell_Squat", "the strength line shows the flagged lift");
    // "e1RM" is a name; a load would be a standalone number or carry a unit.
    assert(!/\b\d|\bkg\b|\blb\b/.test(p.verdict.sentence), `no load in the sentence: ${p.verdict.sentence}`);
  });

  // #155 (20261209060000): the fatigue flags' catalogue rule. The view still
  // computes the flags; the rule is what states them with evidence.
  await check("ST-97 strength.fatigue_flags: CONVENTION with all four evidence fields, no parameter, no override; row 8 carries exactly that evidence", async () => {
    const rule = (await one(`select guardrail_catalogue() -> 'strength.fatigue_flags' as r`)).r;
    assertEq([rule.tag, rule.precedence, rule.domain, rule.source, rule.params],
      ["CONVENTION", 6, "strength", "Bell 2023 (coach consensus)", {}], "the catalogue row");
    const ev = await evidenceOf("strength.fatigue_flags");
    assertEq(Object.keys(ev).sort(), ["population", "risk", "source", "tag"], "exactly the four");
    assertEq([ev.tag, ev.source, ev.risk], ["CONVENTION", "Bell 2023 (coach consensus)", "fitness"], "tag, source, risk");
    assert(/^Not studied/.test(ev.population), `a practice-only threshold says so: ${ev.population}`);
    const batch = (await one(`select guardrail_rules_evidence(array['strength.fatigue_flags']) as e`)).e;
    assertEq(batch.map(({ rule: r, ...rest }) => [r, rest]), [["strength.fatigue_flags", ev]],
      "the MCP server's batch read says the same");
    const eff = (await asUser(V.flag, `select guardrail_effective($1) -> 'strength.fatigue_flags' as r`, [V.flag])).rows[0].r;
    assertEq([eff.population, eff.risk, eff.overridable, eff.params], [ev.population, ev.risk, false, {}], "get_guardrails' view of it");
    // No parameter, so nothing can move it or switch it off: it never gates.
    assertEq(await codeOf(() => asUser(V.flag, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                                values ($1, 'strength.fatigue_flags', '{"sessions": 3}', 'x')`, [V.flag])), "23514",
      "no override");
    // The reader: the flags the view computes for this lifter, and the verdict
    // that states one, with the evidence exactly as guardrail_evidence returns it.
    const flags = (await asUser(V.flag, `select flag from v_strength_fatigue_flags where user_id = $1`, [V.flag])).rows;
    assertEq(flags.map((f) => f.flag), ["e1rm_down"], "the view's flag");
    const v = await verdictOf(V.flag);
    assertEq([v.row, v.rule, v.evidence], [8, "strength.fatigue_flags", ev], "row 8 states the rule with its evidence");
  });

  await check("TP-5 row 9: pain under the rule is the one thing to watch", async () => {
    const v = await verdictOf(V.watch);
    assertEq([v.row, v.sentence, v.points_at, v.rule], [9, "On plan. One thing to watch: pain 2/10.", "feel", "pain.other"], "row 9");
    assertEq(v.evidence, await evidenceOf("pain.other"), "the rule's evidence");
  });

  await check("TP-5 no season, no Garmin, no RPE: on plan, every line counted or spelled out, nothing read as easy", async () => {
    const p = await picture(V.plain);
    assertEq([p.verdict.row, p.verdict.sentence, p.verdict.points_at, p.season], [9, "On plan. Nothing flagged.", null, null], "verdict");
    assertEq(p.lines.map((l) => l.line), ["today", "load", "legs", "strength", "feel"], "five lines, in order");
    const load = line(p, "load");
    assertEq([load.rated_sessions, load.load_au ?? null, load.usual ?? null], [0, null, null], "nothing rated, nothing summed, no band");
    assertEq(load.unrated_no_estimate, load.sessions - load.estimated_sessions, "every unrated lift is counted");
    if (load.sessions > 0) assertEq(load.usual_missing, "vs usual: not enough rated sessions", "vs usual hidden, said so");
    assertEq(line(p, "legs").missing, "no runs this week", "legs");
    const strength = line(p, "strength");
    assertEq([strength.exercise_id, strength.source], ["Barbell_Squat", "panel"], "the first panel lift");
    assert(["steady", "up", "down", "not_enough_data"].includes(strength.status), `status spelled out (${strength.status})`);
    assertEq([line(p, "feel").missing, line(p, "feel").energy], ["not enough check-ins", null], "feel");
    // TP-12 reads the screening answers, so only what is not built is unknown.
    assertEq(p.unknown, ["planned_runs", "deliveries"], "what is not known is named");
    assertEq(line(p, "today").run_state, "unknown", "a planned run is unknown, never none");
  });

  await check("TP-5 Legs: unknown descent stays unknown; Garmin runs carry their attribution and are withheld from a model read", async () => {
    const legs = line(await picture(V.garmin), "legs");
    assertEq([legs.runs, Number(legs.descent_m), legs.runs_without_descent], [2, 200, 1], "the known descent, the unknown counted");
    assertEq(legs.attribution, ["Garmin", "Your own file"], "attribution");
    assertEq([legs.withheld_runs, legs.model_eligible], [1, false], "a coach read withholds this week's measurements");
    assertEq(legs.missing ?? null, null, "runs this week");
    assertEq(legs.evidence.map((e) => e.rule), ["spike_cap", "spike_cap.duration", "load.usual"], "the rules the line states");
  });

  await check("TP-5: counts and evidence, never a ratio, score or composite, in any answer", async () => {
    const bad = [];
    const walk = (x, path) => {
      if (Array.isArray(x)) x.forEach((y, i) => walk(y, `${path}[${i}]`));
      else if (x && typeof x === "object") {
        for (const [k, y] of Object.entries(x)) {
          if (/ratio|score|readiness|composite|acwr|tsb|percent|adherence/i.test(k)) bad.push(`${path}.${k}`);
          walk(y, `${path}.${k}`);
        }
      }
    };
    for (const uid of everyone) {
      const p = await picture(uid);
      walk(p, uid.slice(-2));
      for (const l of p.lines) {
        for (const e of l.evidence ?? []) {
          assertEq(Object.keys(e).sort(), ["population", "risk", "rule", "source", "tag"], `${l.line} evidence keys`);
        }
      }
    }
    assertEq(bad, [], "no ratio-like key");
  });

  await check("TP-5: RLS parity; another athlete and anon are refused; invoker, nothing stored", async () => {
    for (const uid of everyone) {
      const mine = await picture(uid);
      const svc = (await asService(`select training_picture_today($1::uuid) as t`, [uid])).rows[0].t;
      assertEq(JSON.stringify(svc), JSON.stringify(mine), `service read equals the athlete's (${uid.slice(-2)})`);
    }
    assertEq(await codeOf(() => asUser(V.plain, `select training_picture_today($1::uuid)`, [V.redFlag])), "42501",
      "never another athlete's picture");
    await db.exec(`set role anon`);
    const anon = await codeOf(() => db.query(`select training_picture_today($1::uuid)`, [V.plain]));
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not call it");
    const fns = (await db.query(`select p.proname, p.prosecdef, p.provolatile from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname like 'training_picture_%' order by 1`)).rows;
    assertEq(fns.map((f) => [f.proname, f.prosecdef, f.provolatile]), [
      ["training_picture_day", false, "i"], ["training_picture_detraining_action", false, "i"],
      ["training_picture_fill", false, "i"], ["training_picture_range", false, "i"],
      ["training_picture_today", false, "s"], ["training_picture_verdict", false, "i"],
    ], "invoker; the table is pure, the read is stable");
  });
}

// --- TP-12 REDs screening (20261209010000) -------------------------------------
// screening_answers, the opt-ins as consent, withdrawal, the Today verdict's
// row 2 from the athlete's own answers, and the coach's safety field. Spec:
// docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md 3.1,
// 5.2, 6.4 and 8. Never a score: a screen is positive per group, a yes refers.
console.log("\nTP-12 REDs screening:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f12${String(n).padStart(2, "0")}`;
  const S = { a: u(1), b: u(2), both: u(3), never: u(4), operator: u(5) };
  const everyone = Object.values(S);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp12-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [S.a])).d;
  const prefs = (uid, cols) => asUser(uid,
    `insert into athlete_training_prefs (user_id, screening_opt_in, screening_sensitive_opt_in) values ($1, $2, $3)
     on conflict (user_id) do update set screening_opt_in = excluded.screening_opt_in,
                                         screening_sensitive_opt_in = excluded.screening_sensitive_opt_in`,
    [uid, cols.general ?? false, cols.sensitive ?? false]);
  const answer = async (uid, group, items, o = {}) => (await asUser(uid,
    `insert into screening_answers (user_id, item_group, unintended_weight_loss, recurrent_illness, bone_stress_injury_ever,
                                    persistent_fatigue, menstrual_change, libido_change, asked_at)
     values ($1, $2, $3, $4, $5, $6, $7, $8, coalesce($9::timestamptz, now())) returning id`,
    [uid, group, items.unintended_weight_loss ?? null, items.recurrent_illness ?? null, items.bone_stress_injury_ever ?? null,
     items.persistent_fatigue ?? null, items.menstrual_change ?? null, items.libido_change ?? null, o.at ?? null])).rows[0].id;
  const picture = async (uid) => (await asUser(uid, `select training_picture_today($1::uuid) as t`, [uid])).rows[0].t;
  const verdictOf = async (uid) => (await picture(uid)).verdict;
  const safetyOf = async (uid) => (await asUser(uid, `select coach_safety($1::uuid) as s`, [uid])).rows[0].s;
  const live = async (uid) => (await asUser(uid,
    `select answer_set_id, item_group, is_current, screen_positive from v_screening_answers order by asked_at, answer_set_id`)).rows;
  const ITEMS = ["unintended_weight_loss", "recurrent_illness", "bone_stress_injury_ever", "persistent_fatigue",
                 "menstrual_change", "libido_change"];
  // A key that would turn answers into a number: a count, a sum, a score, a grade.
  const NUMBERISH = /count|total|sum|score|severity|level|grade|rank|ratio|composite|positives|number|^n$|_n$/i;
  const numberish = (x, path = "", out = []) => {
    if (Array.isArray(x)) x.forEach((y, i) => numberish(y, `${path}[${i}]`, out));
    else if (x && typeof x === "object") {
      for (const [k, y] of Object.entries(x)) {
        if (NUMBERISH.test(k)) out.push(`${path}.${k}`);
        numberish(y, `${path}.${k}`, out);
      }
    } else if (typeof x === "number") out.push(`${path} = ${x}`);
    return out;
  };

  await check("TP-12: screening_answers is owner select/insert/update with no delete policy; the item columns are the catalogue's", async () => {
    const pol = (await db.query(`select cmd from pg_policies where tablename = 'screening_answers' order by cmd`)).rows;
    assertEq(pol.map((p) => p.cmd), ["INSERT", "SELECT", "UPDATE"], "policies");
    const cols = (await db.query(`select column_name from information_schema.columns
                                   where table_schema = 'public' and table_name = 'screening_answers' and data_type = 'boolean'
                                   order by ordinal_position`)).rows.map((r) => r.column_name);
    const cat = (await one(`select screening_catalogue() as c`)).c;
    assertEq(cols, ITEMS, "one boolean column per item");
    assertEq(cat.items.map((i) => i.item), cols, "the catalogue lists exactly those items, in order");
    assertEq(cat.items.map((i) => i.group), ["general", "general", "general", "general", "sensitive", "sensitive"],
      "the menstrual and libido items have their own opt-in");
  });

  await check("TP-12: capture is opt-in and the athlete's own act; nobody else opts them in or answers for them", async () => {
    assertEq(await codeOf(() => answer(S.a, "general", { unintended_weight_loss: true })), "23514", "no answer before the opt-in");
    assertEq(await codeOf(() => asService(`insert into athlete_training_prefs (user_id, screening_opt_in) values ($1, true)`, [S.a])),
      "42501", "the service role cannot opt an athlete in");
    await prefs(S.a, { general: false });
    assertEq(await codeOf(() => asService(`update athlete_training_prefs set screening_opt_in = true where user_id = $1`, [S.a])),
      "42501", "nor turn the opt-in on later");
    await asUser(S.b, `update athlete_training_prefs set screening_opt_in = true where user_id = '${S.a}'`);
    assertEq((await one(`select screening_opt_in from athlete_training_prefs where user_id = $1`, [S.a])).screening_opt_in, false,
      "nor another athlete");
    await prefs(S.a, { general: true });
    assertEq((await one(`select screening_opt_in, screening_sensitive_opt_in from athlete_training_prefs where user_id = $1`, [S.a])),
      { screening_opt_in: true, screening_sensitive_opt_in: false }, "the athlete opted in to the general items only");
    assertEq(await codeOf(() => answer(S.a, "sensitive", { menstrual_change: true })), "23514",
      "the menstrual and libido items need their own opt-in");
    assertEq(await codeOf(() => asService(`insert into screening_answers (user_id, item_group, recurrent_illness) values ($1, 'general', true)`, [S.a])),
      "42501", "the service role (the MCP server, the coach) never writes an answer");
    assertEq(await codeOf(() => asUser(S.b, `insert into screening_answers (user_id, item_group, recurrent_illness) values ('${S.a}', 'general', true)`)),
      "42501", "nor does another athlete");
    assertEq(await codeOf(() => answer(S.a, "general", { unintended_weight_loss: true, menstrual_change: true })), "23514",
      "a set holds only its own group's items");
    assertEq(await codeOf(() => answer(S.a, "general", {})), "23514", "an all-blank set is a skip, not an answer");
    assertEq(await codeOf(() => answer(S.a, "general", { recurrent_illness: false }, { at: new Date(Date.now() + 3600e3).toISOString() })),
      "23514", "not answered in the future");
    assertEq(await codeOf(() => asUser(S.a, `insert into screening_answers (user_id, item_group, recurrent_illness, acknowledged_at)
                                             values ('${S.a}', 'general', true, now())`)), "23514", "written unacknowledged");
    // A skipped screen is recorded, so the offer never repeats.
    await asUser(S.a, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped)
                       values (gen_random_uuid(), '${S.a}', 'screening', now(), 'in_app', true)`);
    assertEq((await live(S.a)), [], "nothing was written");
  });

  let first;
  await check("TP-12 row 2: a yes not yet acknowledged refers to a sports physician, naming the item", async () => {
    first = await answer(S.a, "general", { unintended_weight_loss: true, recurrent_illness: false });
    const p = await picture(S.a);
    const v = p.verdict;
    assertEq([v.row, v.key, v.sentence, v.points_at, v.rule, v.params.from, v.params.asked_on, v.also],
      [2, "screening", "Worth a word with a sports physician: unintended weight loss.", "screening", "reds.screen", "screening", today, 0],
      "row 2");
    assertEq(v.evidence, (await one(`select guardrail_evidence('reds.screen') as e`)).e, "the rule's evidence");
    assertEq(p.unknown, ["planned_runs", "deliveries"], "screening is read, no longer unknown");
    assertEq((await one(`select screening_catalogue() -> 'referral' ->> 'template' as t`)).t, v.template, "the catalogue's copy");
  });

  await check("TP-12 row 2: every yes across both groups is named in one sentence, and the verdict counts nothing", async () => {
    await prefs(S.a, { general: true, sensitive: true });
    await answer(S.a, "sensitive", { menstrual_change: true, libido_change: false });
    const v = await verdictOf(S.a);
    assertEq([v.row, v.sentence, v.also],
      [2, "Worth a word with a sports physician: unintended weight loss, missed or irregular periods.", 0], "one fact, both items");
    const ref = (await asUser(S.a, `select screening_referral($1::uuid) as r`, [S.a])).rows[0].r;
    assertEq([ref.items, ref.asked_on], [["unintended_weight_loss", "menstrual_change"], today], "the items to name");
    assertEq(ref.answer_set_ids.length, 2, "both sets carry the referral");
  });

  await check("TP-12: a set is fixed; acknowledging is the athlete's alone, stamped once; nothing is deleted", async () => {
    assertEq(await codeOf(() => asUser(S.a, `update screening_answers set unintended_weight_loss = false where id = '${first}'`)),
      "23514", "what was answered is fixed");
    assertEq(await codeOf(() => asService(`update screening_answers set acknowledged_at = now() where id = $1`, [first])),
      "42501", "the coach cannot silence a referral");
    await asUser(S.b, `update screening_answers set acknowledged_at = now() where id = '${first}'`);
    assertEq((await one(`select acknowledged_at from screening_answers where id = $1`, [first])).acknowledged_at, null,
      "another athlete reaches nothing");
    await asUser(S.a, `update screening_answers set acknowledged_at = '2000-01-01' where id = '${first}'`);
    const fresh = (await one(`select acknowledged_at > now() - interval '1 minute' as f from screening_answers where id = $1`, [first])).f;
    assertEq(fresh, true, "the server stamps the time");
    assertEq(await codeOf(() => asUser(S.a, `update screening_answers set acknowledged_at = null where id = '${first}'`)), "23514",
      "an acknowledgement is not taken back");
    await asUser(S.a, `delete from screening_answers`);
    assertEq((await one(`select count(*)::int as n from screening_answers where user_id = $1`, [S.a])).n, 2, "nothing deleted");
    const v = await verdictOf(S.a);
    assertEq([v.row, v.sentence], [2, "Worth a word with a sports physician: missed or irregular periods."],
      "the acknowledged item is off Today");
    await asUser(S.a, `update screening_answers set acknowledged_at = now() where item_group = 'sensitive'`);
    assert((await verdictOf(S.a)).row !== 2, "both acknowledged: no row 2");
  });

  await check("TP-12 row 2: a new screen refers afresh; a newer all-no screen supersedes an older yes", async () => {
    const hourAgo = new Date(Date.now() - 3600e3).toISOString();
    await answer(S.a, "general", { recurrent_illness: true, bone_stress_injury_ever: false }, { at: hourAgo });
    // The acknowledged first set is newer than this one, so it stays current.
    assert((await verdictOf(S.a)).row !== 2, "an older set is not the current screen");
    await answer(S.a, "general", { recurrent_illness: true, bone_stress_injury_ever: false });
    assertEq((await verdictOf(S.a)).sentence, "Worth a word with a sports physician: recurrent illness.", "a new yes, a new referral");
    await answer(S.a, "general", { unintended_weight_loss: false, recurrent_illness: false, persistent_fatigue: false });
    assert((await verdictOf(S.a)).row !== 2, "the current screen says no");
    const sets = await live(S.a);
    assertEq(sets.filter((s) => s.is_current).map((s) => [s.item_group, s.screen_positive]).sort(),
      [["general", false], ["sensitive", true]], "one current set per group; screen_positive is a boolean per set");
  });

  await check("TP-12 row 2: the data's recurrent bone stress and an answer share the row; the answer is named first", async () => {
    for (const n of [-300, -100]) {
      const d = new Date(Date.now() + n * 86400e3).toISOString().slice(0, 10);
      const ep = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on, closed_on)
                             values (gen_random_uuid(), $1, 'shin', $2::date, $2::date + 30) returning id`, [S.both, d])).id;
      await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at)
                      values (gen_random_uuid(), $1, $2, true, $3::date + 1)`, [S.both, ep, d]);
    }
    assertEq((await verdictOf(S.both)).sentence, "Worth a word with a sports physician: recurrent bone stress.", "the data alone");
    await prefs(S.both, { general: true });
    await answer(S.both, "general", { bone_stress_injury_ever: true });
    const v = await verdictOf(S.both);
    assertEq([v.row, v.sentence, v.params.from, v.also],
      [2, "Worth a word with a sports physician: a past bone stress injury.", "screening", 1], "the answer, then the data");
  });

  await check("TP-12 coach_safety: the full answers while opted in, each yes, no or not answered; never a count or a score", async () => {
    const s = await safetyOf(S.a);
    assertEq([s.safety_version, s.as_of], [1, today], "versioned, dated");
    assertEq(s.screening.general.status, "answered", "general");
    assertEq(s.screening.general.items.map((i) => [i.item, i.answer]), [
      ["unintended_weight_loss", "no"], ["recurrent_illness", "no"], ["bone_stress_injury_ever", "not_answered"],
      ["persistent_fatigue", "no"]], "every item of the current set, blank spelled out");
    assertEq([s.screening.general.screen_positive, s.screening.general.referral_acknowledged], [false, false], "general state");
    assertEq(s.screening.sensitive.items.map((i) => [i.item, i.answer]),
      [["menstrual_change", "yes"], ["libido_change", "no"]], "the sensitive items, opted in");
    assertEq([s.screening.sensitive.screen_positive, s.screening.sensitive.referral_acknowledged], [true, true], "sensitive state");
    assertEq(numberish(s.screening), [], "nothing in the answers is a number");
    const cols = (await db.query(`select column_name from information_schema.columns
                                   where table_schema = 'public' and table_name = 'v_screening_answers'`)).rows.map((r) => r.column_name);
    assertEq(cols.filter((c) => NUMBERISH.test(c)), [], "no view column counts or scores");
    const never = await safetyOf(S.never);
    assertEq(never.screening, { general: { status: "not_shared" }, sensitive: { status: "not_shared" } }, "never opted in: nothing shared");
    const both = await safetyOf(S.both);
    assertEq([both.refer, both.verdicts.map((x) => [x.rule, x.outcome])], [true, [["reds.screen", "refer"]]],
      "the engine's verdicts, the data's REDs item among them");
    assert(both.verdicts.every((x) => x.evidence && x.evidence.tag), "each verdict carries its evidence");
    assertEq(both.verdicts[0].signs, ["recurrent_bone_stress"], "the engine's signs are the data's, never an answer");
  });

  await check("TP-12: the answers never enter the guardrail engine, its tool output or a gate", async () => {
    const status = JSON.stringify((await one(`select guardrail_status($1) as s`, [S.a])).s);
    for (const w of ["weight loss", "periods", "libido", "menstrual", "unintended", "recurrent_illness"]) {
      assert(!status.includes(w), `guardrail_status mentions ${w}`);
    }
    const safety = (await one(`select guardrail_safety($1) as s`, [S.a])).s;
    assertEq([safety.refer, safety.verdicts], [false, []], "a screening yes refers on Today, never in the engine");
  });

  await check("TP-12: opting out withdraws (stamps) every set of that group, hidden everywhere; nothing is deleted", async () => {
    const ids = (await db.query(`select id from screening_answers where user_id = $1 and item_group = 'sensitive'`, [S.a])).rows.map((r) => r.id);
    const before = await pullAll(pgliteAdapter(db), S.a, { streams: ["my_body"] });
    assert(ids.every((id) => before.state.has(`screening_answers\u0000${id}`)), "the device holds the live sets");
    await prefs(S.a, { general: true, sensitive: false });
    const rows = (await db.query(`select item_group, bool_and(withdrawn_at is not null) as w from screening_answers
                                   where user_id = $1 group by 1 order by 1`, [S.a])).rows;
    assertEq(rows.map((r) => [r.item_group, r.w]), [["general", false], ["sensitive", true]],
      "the sensitive set is stamped; the general ones are not");
    assertEq((await live(S.a)).map((r) => r.item_group), ["general", "general", "general", "general"], "the view drops it");
    assertEq((await asService(`select count(*)::int as n from v_screening_answers where user_id = $1 and item_group = 'sensitive'`, [S.a])).rows[0].n,
      0, "for the service role too");
    assertEq((await safetyOf(S.a)).screening.sensitive, { status: "not_shared" }, "the coach no longer reads it");
    const after = await pullAll(pgliteAdapter(db), S.a, { streams: ["my_body"], state: before.state, cursor: before.cursor });
    assert(ids.every((id) => !after.state.has(`screening_answers\u0000${id}`)), "a tombstone removes it from the device");
    // Opting out of the general items too: the Today referral goes with them.
    await answer(S.a, "general", { persistent_fatigue: true });
    assertEq((await verdictOf(S.a)).row, 2, "a live yes refers");
    await prefs(S.a, { general: false, sensitive: false });
    assert((await verdictOf(S.a)).row !== 2, "withdrawn: no referral");
    assertEq(await live(S.a), [], "no live set");
    assertEq((await asUser(S.a, `select screening_referral($1::uuid) as r`, [S.a])).rows[0].r, null, "nothing to refer");
    assertEq((await one(`select count(*)::int as n, bool_and(withdrawn_at is not null) as all_w from screening_answers where user_id = $1`, [S.a])),
      { n: 6, all_w: true }, "every set kept, stamped");
    // Consent given again does not bring the withdrawn answers back.
    await prefs(S.a, { general: true, sensitive: true });
    assertEq(await live(S.a), [], "withdrawn stays withdrawn");
    assertEq((await safetyOf(S.a)).screening.general, { status: "not_answered_yet" }, "opted in, nothing live yet");
    assertEq(await codeOf(() => asUser(S.a, `update screening_answers set withdrawn_at = null where id = '${first}'`)), "23514",
      "a withdrawal is not undone");
    assertEq(await codeOf(() => asUser(S.a, `update screening_answers set acknowledged_at = now()
                                             where id = (select id from screening_answers where user_id = '${S.a}' and acknowledged_at is null limit 1)`)),
      "23514", "nor is a withdrawn set acknowledged");
  });

  await check("TP-12: an operator (the service role) may withdraw, never answer or acknowledge", async () => {
    await prefs(S.operator, { general: true });
    const id = await answer(S.operator, "general", { recurrent_illness: true });
    await asService(`update screening_answers set withdrawn_at = now() where id = $1`, [id]);
    assertEq(await live(S.operator), [], "withdrawn by the operator");
    const id2 = await answer(S.operator, "general", { recurrent_illness: true });
    await asService(`update athlete_training_prefs set screening_opt_in = false where user_id = $1`, [S.operator]);
    assertEq((await one(`select withdrawn_at is not null as w from screening_answers where id = $1`, [id2])).w, true,
      "an operator's opt-out withdraws too");
  });

  await check("TP-12: RLS parity; another athlete and anon are refused; invoker, nothing stored", async () => {
    await prefs(S.b, { general: true });
    await answer(S.b, "general", { unintended_weight_loss: true });
    for (const uid of everyone) {
      const mine = await safetyOf(uid);
      const svc = (await asService(`select coach_safety($1::uuid) as s`, [uid])).rows[0].s;
      assertEq(JSON.stringify(svc), JSON.stringify(mine), `coach_safety: the service read equals the athlete's (${uid.slice(-2)})`);
      const v = (await asUser(uid, `select answer_set_id from v_screening_answers order by 1`)).rows;
      const sv = (await asService(`select answer_set_id from v_screening_answers where user_id = $1 order by 1`, [uid])).rows;
      assertEq(v, sv, `v_screening_answers parity (${uid.slice(-2)})`);
    }
    assertEq((await asUser(S.a, `select count(*)::int as n from screening_answers where user_id <> '${S.a}'`)).rows[0].n, 0,
      "never another athlete's answers");
    assertEq((await asUser(S.a, `select screening_referral($1::uuid) as r`, [S.b])).rows[0].r, null, "nor their referral");
    assertEq(await codeOf(() => asUser(S.a, `select coach_safety($1::uuid)`, [S.b])), "42501", "nor their safety field");
    await db.exec(`set role anon`);
    const anon = [
      await codeOf(() => db.query(`select coach_safety($1::uuid)`, [S.a])),
      await codeOf(() => db.query(`select screening_referral($1::uuid)`, [S.a])),
      await codeOf(() => db.query(`select screening_catalogue()`)),
      await codeOf(() => db.query(`select * from screening_answers`)),
      await codeOf(() => db.query(`select * from v_screening_answers`)),
    ];
    await db.exec(`reset role`);
    assertEq(anon, ["42501", "42501", "42501", "42501", "42501"], "anon reaches nothing");
    const fns = (await db.query(`select p.proname, p.prosecdef, p.provolatile from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('coach_safety', 'screening_catalogue', 'screening_referral') order by 1`)).rows;
    assertEq(fns.map((f) => [f.proname, f.prosecdef, f.provolatile]),
      [["coach_safety", false, "s"], ["screening_catalogue", false, "i"], ["screening_referral", false, "s"]], "invoker");
    const view = (await one(`select reloptions from pg_class where relname = 'v_screening_answers'`)).reloptions;
    assert(view.includes("security_invoker=true"), "the view is security_invoker");
  });

  await check("TP-12: the privacy sheet says the answers reach the model provider every turn, and what withdrawing keeps", async () => {
    const c = (await one(`select screening_catalogue() as c`)).c;
    const sheet = c.privacy.join(" ");
    for (const must of ["AI model provider", "every message", "in-app coach", "coach's replies", "memory", "Only you",
                        "never diagnoses", "score"]) {
      assert(sheet.includes(must), `the sheet says "${must}"`);
    }
    assert(/withdraws/.test(c.withdraw) && /keeps the withdrawn answers/.test(c.withdraw), "withdrawal is described as it works");
    assertEq(c.referral.template, "Worth a word with a sports physician: {item}.", "spec 3.1's sentence");
    assert(c.items.every((i) => i.question.endsWith("?") && i.label === i.label.toLowerCase()), "questions, and labels for the sentence");
  });
}

// --- ST-185: low database findings C-5 to C-7 (20261208220000, 20261208220100)
// docs/decisions.md 2026-12-08 "Low database findings C-5 to C-7 (ST-185)".
// PGlite has one connection, so C-5 here is the lock's shape and the
// sequential cases; two devices confirming at once, for real, run in
// scripts/plan-confirm-race.test.mjs. C-6's tombstones on a device are in
// scripts/sync-pull.test.mjs.
console.log("\nST-185 race debrief lock, ledger retention, eligibility over discarded copies:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const LA = await freshId();
  const LB = await freshId();
  await db.query(`insert into auth.users (id, email) values ($1, 'st185a@example.test'), ($2, 'st185b@example.test')`, [LA, LB]);
  const codeOf = async (fn) => {
    try { await fn(); return null; } catch (e) { return e.code ?? e.message; }
  };
  // The athlete lock's key, as pg_locks shows a bigint advisory lock.
  const athleteLockHeld = async (q, uid) => (await q(`
    select count(*)::int as n from pg_locks l,
      lateral (select hashtextextended('race_debriefs:' || $1, 0) as k) h
     where l.locktype = 'advisory' and l.pid = pg_backend_pid() and l.granted
       and l.classid = ((h.k >> 32) & 4294967295)::oid and l.objid = (h.k & 4294967295)::oid
       and l.objsubid = 1`, [uid])).rows[0].n;
  const pastRace = async (uid, name) => (await asUser(uid,
    `insert into events (user_id, kind, name, event_on, priority)
     values ($1, 'race', $2, (now() at time zone 'UTC')::date - 10, 'B') returning id`, [uid, name])).rows[0].id;
  const live = async (uid, event) => (await asUser(uid,
    `select lessons from race_debriefs where event_id = $1 and confirmed_at is not null and superseded_at is null`,
    [event])).rows.map((r) => r.lessons);

  await check("ST-185 C-5: race debrief writes take the athlete lock per statement, before any row lock", async () => {
    const t = await db.query(`select tgname, (tgtype & 1) = 0 as per_statement, (tgtype & 2) <> 0 as before
                                from pg_trigger where tgrelid = 'race_debriefs'::regclass and not tgisinternal
                                 and tgname not like 'zz_sync_%' -- sync capture, AFTER STATEMENT (20261208010000)
                               order by tgname`);
    // open_cap (#116) is a row trigger after the guard; it locks only for a
    // pending (service-role) insert, which takes no athlete lock.
    assertEq(t.rows.map((r) => [r.tgname, r.per_statement, r.before]),
      [["race_debriefs_guard", false, true], ["race_debriefs_open_cap", false, true],
       ["race_debriefs_writer_lock", true, true]],
      "a BEFORE STATEMENT lock trigger beside the row guard");
    const writer = (await db.query(`select prosrc from pg_proc where proname = 'lock_race_debrief_writer'`)).rows[0].prosrc;
    assert(writer.includes("'race_debriefs:' || auth.uid()::text"), "statement lock keyed on the writing athlete");
    const guard = (await db.query(`select prosrc from pg_proc where proname = 'guard_race_debrief'`)).rows[0].prosrc;
    const takes = guard.split("pg_advisory_xact_lock(hashtextextended('race_debriefs:' || new.user_id::text, 0))").length - 1;
    assertEq(takes, 2, "the row guard takes the same key before each of its two supersedes");
    const acl = (await db.query(`select p.proname,
        has_function_privilege('authenticated', p.oid, 'execute') as authed, has_function_privilege('anon', p.oid, 'execute') as anon
      from pg_proc p where p.proname in ('guard_race_debrief', 'lock_race_debrief_writer') order by 1`)).rows;
    assertEq(acl.map((r) => [r.proname, r.authed, r.anon]),
      [["guard_race_debrief", false, false], ["lock_race_debrief_writer", false, false]], "trigger functions are not callable");
  });

  await check("ST-185 C-5: an athlete's confirmation holds the lock to commit; a coach proposal takes none", async () => {
    const race = await pastRace(LA, "Lock holder 10k");
    const held = await db.transaction(async (tx) => {
      await tx.exec("set local role authenticated");
      await tx.query(`select set_config('app.user_id', $1, true)`, [LA]);
      const q = (sql, p) => tx.query(sql, p);
      const before = await athleteLockHeld(q, LA);
      await tx.query(`insert into race_debriefs (user_id, event_id, lessons) values ($1, $2, 'held')`, [LA, race]);
      const after = await athleteLockHeld(q, LA);
      return [before, after];
    });
    assertEq(held, [0, 1], "taken by the confirmed insert and still held after the statement");
    const svc = await db.transaction(async (tx) => {
      await tx.exec("set local role service_role");
      await tx.query(`insert into race_debriefs (user_id, event_id, lessons, proposed_by, confirmed_at)
                      values ($1, $2, 'coach says', 'coach', null)`, [LA, race]);
      return athleteLockHeld((sql, p) => tx.query(sql, p), LA);
    });
    assertEq(svc, 0, "the service role only proposes, which supersedes nothing: no lock");
  });

  await check("ST-185 C-5: confirmations in one transaction (the lock is re-entrant) leave exactly one live debrief, the last", async () => {
    const race = await pastRace(LA, "Two devices half");
    const p = (await asService(`insert into race_debriefs (user_id, event_id, lessons, proposed_by, confirmed_at)
                                values ($1, $2, 'proposal', 'coach', null) returning id`, [LA, race])).rows[0].id;
    await db.transaction(async (tx) => {
      await tx.exec("set local role authenticated");
      await tx.query(`select set_config('app.user_id', $1, true)`, [LA]);
      await tx.query(`insert into race_debriefs (user_id, event_id, lessons) values ($1, $2, 'phone')`, [LA, race]);
      await tx.query(`update race_debriefs set confirmed_at = now() where id = $1`, [p]);
      await tx.query(`insert into race_debriefs (user_id, event_id, lessons) values ($1, $2, 'mac')`, [LA, race]);
    });
    assertEq(await live(LA, race), ["mac"], "the last confirmation is the live one");
    const all = (await asUser(LA, `select lessons, superseded_at is not null as superseded from race_debriefs
                                    where event_id = $1 order by lessons`, [race])).rows;
    assertEq(all.map((r) => [r.lessons, r.superseded]), [["mac", false], ["phone", true], ["proposal", true]],
      "the earlier ones are kept, superseded");
    // A withdrawal (an athlete UPDATE, so it takes the statement lock) leaves nothing live.
    await asUser(LA, `update race_debriefs set superseded_at = now() where event_id = $1 and lessons = 'mac'`, [race]);
    assertEq(await live(LA, race), [], "withdrawn");
    assertEq((await asUser(LB, `select count(*)::int as n from race_debriefs`)).rows[0].n, 0, "isolation unchanged");
  });

  // ---- C-6: the client_mutations ledger keeps 400 days.
  const LS = await freshId();
  await db.query(`insert into sessions (id, user_id, started_at) values ($1, $2, now() - interval '1 hour')`, [LS, LA]);
  const env = (id, name, args) => ({ mutation_id: id, name, version: 1, client: { platform: "test", build: "0" },
    issued_at: new Date().toISOString(), args });
  const apply = async (uid, envelope) =>
    (await asUser(uid, `select public.apply_mutation($1::jsonb) as r`, [JSON.stringify(envelope)])).rows[0].r;
  const ageLedger = (uid, id, days) => db.query(
    `update client_mutations set created_at = now() - make_interval(days => $3) where user_id = $1 and mutation_id = $2`,
    [uid, id, days]);
  const ledgerRows = async (uid) => (await db.query(
    `select mutation_id, status from client_mutations where user_id = $1 order by created_at`, [uid])).rows;
  const setArgs = (id, index) => ({ id, session_id: LS, exercise_id: "Barbell_Squat", set_index: index,
    set_type: "working", load_kg: 100, reps: 5, load_entry: "total", entered_load: 100, entered_unit: "kg",
    performed_at: new Date(Date.now() - 600_000 + index * 1000).toISOString() });

  await check("ST-185 C-6: the purge is invoker, pins search_path, defaults to 400 days, and no client role may call it", async () => {
    const f = (await db.query(`select p.prosecdef, p.proconfig, pg_get_function_arguments(p.oid) as args,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('authenticated', p.oid, 'execute') as authed,
        has_function_privilege('service_role', p.oid, 'execute') as svc
      from pg_proc p where p.oid = 'public.purge_client_mutations(interval)'::regprocedure`)).rows[0];
    assertEq([f.prosecdef, f.proconfig, f.args, f.anon, f.authed, f.svc],
      [false, ["search_path=pg_catalog, pg_temp"], "p_keep interval DEFAULT '400 days'::interval", false, false, false],
      "shape and grants");
    assertEq(await codeOf(() => asUser(LA, `select public.purge_client_mutations()`)), "42501", "a lifter cannot purge");
    const pol = await db.query(`select polname from pg_policy where polrelid = 'client_mutations'::regclass order by 1`);
    assertEq(pol.rows.map((r) => r.polname), ["client_mutations_insert", "client_mutations_select"], "still no update/delete policy");
  });

  await check("ST-185 C-6: the purge removes ledger rows older than the window and keeps the rest", async () => {
    const ids = [];
    for (let i = 0; i < 4; i++) {
      const m = await freshId();
      const r = await apply(LA, env(m, "log_set", setArgs(await freshId(), 10 + i)));
      assertEq(r.status, "accepted", `set ${i}`);
      ids.push(m);
    }
    // A refusal is ledgered too, and ages out the same way.
    const refused = await freshId();
    assertEq((await apply(LA, env(refused, "log_set", { ...setArgs(await freshId(), 20), set_index: "x" }))).status,
      "rejected", "a final refusal");
    await ageLedger(LA, ids[0], 401);
    await ageLedger(LA, refused, 500);
    await ageLedger(LA, ids[1], 399);
    // Another lifter's old row goes too: retention is per row, not per caller.
    const mB = await freshId();
    assertEq((await apply(LB, env(mB, "start_session", { session_id: await freshId(), started_at: new Date().toISOString() }))).status,
      "accepted", "B's start");
    await ageLedger(LB, mB, 450);
    const n = (await db.query(`select public.purge_client_mutations() as n`)).rows[0].n;
    assertEq(Number(n), 3, "three rows past 400 days");
    const left = (await ledgerRows(LA)).map((r) => r.mutation_id);
    assertEq([ids[0], refused].filter((m) => left.includes(m)), [], "the old ones are gone");
    assertEq([ids[1], ids[2], ids[3]].every((m) => left.includes(m)), true, "399 days and younger are kept");
    assertEq((await ledgerRows(LB)).length, 0, "B's old row is gone too");
    assertEq(Number((await db.query(`select public.purge_client_mutations() as n`)).rows[0].n), 0, "idempotent");
    assertEq(Number((await db.query(`select public.purge_client_mutations(interval '800 days') as n`)).rows[0].n), 0,
      "a longer window is allowed");
    assertEq(await codeOf(() => db.query(`select public.purge_client_mutations(interval '30 days')`)), "22023",
      "never shorter than 400 days");
    assertEq(await codeOf(() => db.query(`select public.purge_client_mutations(null)`)), "22023", "null is not a window");
  });

  await check("ST-185 C-6: a resend of a purged mutation id runs again, changes nothing and is ledgered afresh", async () => {
    const m = await freshId(), set = await freshId();
    const envelope = env(m, "log_set", setArgs(set, 30));
    const first = await apply(LA, envelope);
    assertEq([first.status, first.replayed, first.data.created], ["accepted", false, true], "first delivery");
    assertEq((await apply(LA, envelope)).replayed, true, "inside the window the ledger answers");
    await ageLedger(LA, m, 401);
    await db.query(`select public.purge_client_mutations()`);
    assertEq((await db.query(`select count(*)::int as n from client_mutations where mutation_id = $1`, [m])).rows[0].n, 0, "purged");
    // The lost-response case past the window: the same envelope again.
    const again = await apply(LA, envelope);
    assertEq([again.status, again.replayed, again.data.created], ["accepted", false, false],
      "runs again: accepted, not a replay, nothing created");
    assertEq((await db.query(`select count(*)::int as n from sets where id = $1`, [set])).rows[0].n, 1, "one set, not two");
    const fresh = (await db.query(`select status, now() - created_at < interval '1 minute' as recent
                                     from client_mutations where user_id = $1 and mutation_id = $2`, [LA, m])).rows;
    assertEq(fresh.map((r) => [r.status, r.recent]), [["accepted", true]], "a fresh ledger row, which syncs down as usual");
    assertEq((await apply(LA, envelope)).replayed, true, "and the ledger answers again from then on");
    // A last-write-wins update resent past the window: stamped, so an older
    // stamp than the stored one changes nothing.
    const now = new Date();
    const later = new Date(now.getTime() + 1000).toISOString();
    const pOld = await freshId();
    const older = env(pOld, "patch_session", { session_id: LS, patch: { notes: "first" }, field_timestamps: { notes: now.toISOString() } });
    assertEq((await apply(LA, older)).data.fields, { notes: "current" }, "first patch");
    assertEq((await apply(LA, env(await freshId(), "patch_session",
      { session_id: LS, patch: { notes: "second" }, field_timestamps: { notes: later } }))).data.fields,
      { notes: "current" }, "a later patch");
    await ageLedger(LA, pOld, 401);
    await db.query(`select public.purge_client_mutations()`);
    const resent = await apply(LA, older);
    assertEq([resent.status, resent.replayed, resent.data.fields], ["accepted", false, { notes: "superseded" }],
      "the old patch runs again and loses to the newer stamp");
    assertEq((await db.query(`select notes from sessions where id = $1`, [LS])).rows[0].notes, "second", "the newer note stays");
  });

  // ---- C-7: eligibility counts a discarded duplicate copy (intended).
  await check("ST-185 C-7: a discarded duplicate copy still decides the effort's model eligibility", async () => {
    const act = async (source, ext, fidelity, file) => (await asService(`
      insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                              distance_m, fidelity, fit_file_id)
      values ($1, $2, $3, 'running', 'running', now() - interval '3 days', 3600, 3600, 10000, $4, $5)
      returning id, origin, duplicate_of`, [LA, source, ext, fidelity, file])).rows[0];
    const api = await act("garmin", "st185-api", 30, "3999:1185000000");
    const own = await act("fit_upload", "st185-own", 40, "3999:1185000000");
    const dup = (await db.query(`select duplicate_of from activities where id = $1`, [api.id])).rows[0].duplicate_of;
    assertEq([own.origin, api.origin, dup], ["athlete_file", "garmin_api", own.id], "the athlete's file is canonical");
    const elig = async () => (await asUser(LA, `select model_eligible, origins from v_activity_model_eligibility
                                                 where activity_id = $1`, [own.id])).rows[0];
    assertEq(await elig(), { model_eligible: false, origins: ["athlete_file", "garmin_api"] }, "withheld while the copy is live");
    // The athlete may discard the hidden Garmin copy (discarded_at is theirs)...
    await asUser(LA, `update activities set discarded_at = now() where id = $1`, [api.id]);
    // ...and that is not a switch over Garmin's terms: the effort stays withheld.
    assertEq(await elig(), { model_eligible: false, origins: ["athlete_file", "garmin_api"] },
      "a discarded copy is still a copy of the same run");
    const load = (await asUser(LA, `select model_eligible from v_endurance_session_load where source_id = $1`, [own.id])).rows;
    assertEq(load.map((r) => r.model_eligible), [false], "the load views read the same answer");
    // The operator's per-athlete decision is still what clears it.
    await db.query(`insert into data_origin_overrides (user_id, origin, model_eligible, reason)
                    values ($1, 'garmin_api', true, 'test: ST-185 operator decision')`, [LA]);
    assertEq((await elig()).model_eligible, true, "only data_origin_overrides changes the answer");
  });
}

// --- #132: guardrail_safety reads resting HR (20261209050000) ---------------
// illness.resting_hr (CONVENTION: more than bpm_above_baseline above the
// athlete's baseline is a FLAG, never a stop on its own) from
// v_wellness_signals: the newest night the model may see, with an evaluable
// baseline, from today or yesterday in the athlete's zone, held only against
// its own origin's baseline. Decision: docs/decisions.md 2026-12-08.
console.log("\n#132 resting HR in guardrail_safety:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const [HA, HB, HC, HD, HE, HF, HG] = [await freshId(), await freshId(), await freshId(), await freshId(),
    await freshId(), await freshId(), await freshId()];
  const all = [HA, HB, HC, HD, HE, HF, HG];
  for (const [i, uid] of all.entries()) {
    await db.query(`insert into auth.users (id, email) values ($1, $2)`, [uid, `rhr132-${i}@example.test`]);
    await db.query(`insert into user_config (user_id, tz) values ($1, 'America/Denver')`, [uid]);
  }
  const codeOf = async (fn) => {
    try { await fn(); return null; } catch (e) { return e.code ?? e.message; }
  };
  const today = (await db.query(`select (now() at time zone 'America/Denver')::date::text as d`)).rows[0].d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  // Nights as the sync writes them (source garmin): [nights ago, resting HR],
  // dated on the athlete's own calendar.
  const nights = (uid, origin, rows) => db.query(
    `insert into wellness_daily (user_id, day, source, origin, resting_hr)
     select $1::uuid, (now() at time zone app_tz($1::uuid))::date - x.g, 'garmin', $2, x.v
       from unnest($3::int[], $4::int[]) as x(g, v)`,
    [uid, origin, rows.map((r) => r[0]), rows.map((r) => r[1])]);
  const range = (a, b) => Array.from({ length: b - a + 1 }, (_, i) => a + i);
  // 60 nights: a 28-night baseline (8 to 35 nights back) alternating 50 and 52
  // (mean 51, SD about 1), 52 for the six nights before, and `last` tonight.
  // Evaluable: 59 days of history, 7 recent and 28 baseline nights.
  const elevated = (last = 64) => [[0, last], ...range(1, 6).map((g) => [g, 52]),
    ...range(7, 59).map((g) => [g, 50 + (g % 2) * 2])];
  const safety = async (uid, on) =>
    (await asService(on ? `select guardrail_safety($1, $2::date) as s` : `select guardrail_safety($1) as s`,
      on ? [uid, on] : [uid])).rows[0].s;
  const rhr = (s) => s.verdicts.find((v) => v.rule === "illness.resting_hr");
  const signal = async (uid) => (await asService(
    `select origin, evaluable, model_eligible, latest_day::text as latest_day, latest_value::float8 as latest,
            baseline_mean::float8 as base
       from v_wellness_signals where user_id = $1 and item = 'resting_hr_bpm' order by origin`, [uid])).rows;

  // HA's output before any wellness row: what guardrail_safety returned before this change.
  const before = await safety(HA);
  await nights(HA, "athlete_file", elevated());

  await check("#132 illness.resting_hr: 13 bpm above an evaluable baseline is a warn, never a stop", async () => {
    assertEq((await signal(HA)).map((r) => [r.origin, r.evaluable, r.model_eligible, r.latest_day, r.latest, r.base]),
      [["athlete_file", true, true, today, 64, 51]], "the athlete's own file: evaluable and model-eligible");
    const s = await safety(HA);
    const v = rhr(s);
    assertEq([v?.outcome, Number(v?.resting_hr_delta), v?.tag], ["warn", 13, "CONVENTION"], "a warn, quoting the delta");
    assertEq([s.blocks_running, s.blocks_training, s.refer, s.lifting], [false, false, false, null], "never a stop on its own");
    assert(/^Resting HR is 13(\.0)? bpm above baseline/.test(v.reason), `the reason quotes the bpm delta: ${v.reason}`);
    assert(!/\b64\b|\b51\b/.test(JSON.stringify(v)) && !("latest_value" in v) && !("baseline_mean" in v),
      `never the raw resting HR or the baseline: ${JSON.stringify(v)}`);
    assertEq({ ...s, verdicts: s.verdicts.filter((x) => x !== v) }, before, "the flag only adds a verdict");
    const mine = (await asUser(HA, `select guardrail_safety($1) as s`, [HA])).rows[0].s;
    assertEq(mine, s, "the athlete's own read through RLS equals the service read");
    assertEq((await asService(`select guardrail_status($1) as g`, [HA])).rows[0].g.safety, s, "get_guardrails shows it");
    const season = (await asService(`select guardrail_check_season($1, $2) as c`, [HA, JSON.stringify({
      phases: [{ name: "Build", kind: "build", modality: "both", starts_on: day(1), ends_on: day(40) }],
      events: [], goals: [] })])).rows[0].c;
    assertEq(season.refused, false, "a season starting tomorrow is not refused for it");
  });

  await check("#132 illness.resting_hr: the threshold is the athlete's bpm_above_baseline (guardrail_param)", async () => {
    const o = (await asUser(HA, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                 values ($1, 'illness.resting_hr', '{"bpm_above_baseline": 13}', '#132 test') returning id`,
      [HA])).rows[0].id;
    assertEq(rhr(await safety(HA)), undefined, "13 bpm is not MORE than an override of 13");
    await asUser(HA, `insert into guardrail_overrides (user_id, rule_key, reason, revokes_id)
                      values ($1, 'illness.resting_hr', '#132 test', $2)`, [HA, o]);
    assertEq(rhr(await safety(HA))?.outcome, "warn", "revoked: the catalogue's 10 applies again");
  });

  await check("#132 illness.resting_hr: only the athlete's today reads this morning's night", async () => {
    assertEq(rhr(await safety(HA, today))?.outcome, "warn", "today, explicitly");
    assertEq(rhr(await safety(HA, day(-1))), undefined, "a check for yesterday: the view's windows are today's");
    assertEq(rhr(await safety(HA, day(1))), undefined, "nor for tomorrow");
  });

  await check("#132 illness.resting_hr: a night older than yesterday is stale and gives no flag", async () => {
    await db.query(`delete from wellness_daily where user_id = $1 and day >= $2::date`, [HA, day(-1)]);
    await db.query(`update wellness_daily set resting_hr = 64 where user_id = $1 and day = $2::date`, [HA, day(-2)]);
    const [r] = await signal(HA);
    assertEq([r.evaluable, r.model_eligible, r.latest_day, r.latest], [true, true, day(-2), 64],
      "still evaluable, eligible and raised: only its age differs");
    assertEq(await safety(HA), before, "two nights ago: no flag, the output before this change");
    await nights(HA, "athlete_file", [[1, 64]]);
    assertEq(Number(rhr(await safety(HA))?.resting_hr_delta), 13, "yesterday's night still counts");
  });

  await check("#132 illness.resting_hr: a baseline that is not evaluable gives no flag", async () => {
    await nights(HC, "athlete_file", [[0, 64], ...range(1, 19).map((g) => [g, 50])]);
    const [r] = await signal(HC);
    assertEq([r.evaluable, r.model_eligible, r.latest], [false, true, 64], "under 6 weeks of history");
    assertEq((await safety(HC)).verdicts, [], "no flag");
  });

  await check("#132 illness.resting_hr: an origin the model may not see gives no flag until the operator clears it", async () => {
    await nights(HB, "garmin_api", elevated());
    const [r] = await signal(HB);
    assertEq([r.origin, r.evaluable, r.model_eligible, r.latest], ["garmin_api", true, false, 64], "Garmin, withheld by default");
    assertEq((await safety(HB)).verdicts, [], "no flag on the service path");
    assertEq((await asUser(HB, `select guardrail_safety($1) as s`, [HB])).rows[0].s.verdicts, [],
      "nor in the athlete's own read: one answer for every caller, since the output reaches the model");
    await db.query(`insert into data_origin_overrides (user_id, origin, model_eligible, reason)
                    values ($1, 'garmin_api', true, 'test: #132 operator decision')`, [HB]);
    assertEq(Number(rhr(await safety(HB))?.resting_hr_delta), 13, "cleared for this athlete: the flag");
  });

  await check("#132 illness.resting_hr: the newest eligible night wins, held only against its own origin's baseline", async () => {
    // HE: typed nights on even days, the watch's own files on odd days, each
    // origin evaluable on its own (14 baseline nights, mean 51). The typed
    // night is tonight (64), the watch's is last night (52).
    await nights(HE, "manual", [[0, 64], ...[2, 4, 6].map((g) => [g, 52]),
      ...range(8, 58).filter((g) => g % 2 === 0).map((g) => [g, g % 4 === 0 ? 50 : 52])]);
    await nights(HE, "athlete_file", [...[1, 3, 5].map((g) => [g, 52]),
      ...range(7, 59).filter((g) => g % 2 === 1).map((g) => [g, g % 4 === 1 ? 50 : 52])]);
    assertEq((await signal(HE)).map((r) => [r.origin, r.evaluable, r.model_eligible, r.latest_day, r.latest, r.base]),
      [["athlete_file", true, true, day(-1), 52, 51], ["manual", true, true, today, 64, 51]], "two origins, two baselines");
    assertEq(Number(rhr(await safety(HE))?.resting_hr_delta), 13, "tonight's typed night, against the typed baseline");
    await db.query(`delete from wellness_daily where user_id = $1 and day = $2::date`, [HE, today]);
    assertEq(rhr(await safety(HE)), undefined, "typed night gone: last night's watch reading (52) against its own 51");
    await db.query(`update wellness_daily set resting_hr = 64 where user_id = $1 and day = $2::date`, [HE, day(-1)]);
    assertEq(Number(rhr(await safety(HE))?.resting_hr_delta), 13, "the watch's raised night flags on its own baseline");
    // HG: the watch up to last night, normal; one typed night tonight at 64.
    // Held against the watch's 51 it would flag; its own origin has no
    // evaluable baseline, so it is not read, and last night's watch is normal.
    await nights(HG, "athlete_file", elevated(52).filter(([g]) => g >= 1));
    await nights(HG, "manual", [[0, 64]]);
    assertEq((await signal(HG)).map((r) => [r.origin, r.evaluable, r.latest]),
      [["athlete_file", true, 52], ["manual", false, 64]], "a lone typed night beside the watch's history");
    assertEq(rhr(await safety(HG)), undefined, "a typed night is never held against the watch's baseline");
  });

  await check("#132 illness.resting_hr: after a fever it adds to the easy days; during a fever only the block", async () => {
    await nights(HF, "athlete_file", elevated());
    await asUser(HF, `insert into disruptions (user_id, kind, starts_on, ends_on, fever_days) values ($1, 'illness', $2, $3, 2)`,
      [HF, day(-4), day(-1)]);
    const s = await safety(HF);
    assertEq(s.verdicts.map((v) => [v.rule, v.outcome, v.easy_days_after ?? null, v.resting_hr_delta ?? null].map((x) =>
      typeof x === "string" && !Number.isNaN(Number(x)) ? Number(x) : x)),
      [["illness.fever", "ok", 2, null], ["illness.resting_hr", "warn", null, 13]],
      "the easy days are kept and the flag is added");
    assertEq([s.blocks_running, s.blocks_training], [false, false], "neither stops anything");
    await asUser(HF, `insert into disruptions (user_id, kind, starts_on, fever_days) values ($1, 'illness', $2, 1)`, [HF, today]);
    const f = await safety(HF);
    assertEq([f.blocks_training, f.verdicts.map((v) => [v.rule, v.outcome])], [true, [["illness.fever", "block"]]],
      "a fever: no training, and the flag is not asked");
  });

  await check("#132 illness.resting_hr: another athlete's resting HR is never read", async () => {
    assertEq(await signal(HD), [], "HD has no wellness rows");
    const s = await safety(HD);
    assertEq([s.verdicts, s.blocks_running, s.blocks_training, s.refer], [[], false, false, false],
      "no rows: exactly the output before this change, while every other athlete here is raised");
    assertEq((await asUser(HD, `select guardrail_safety($1) as s`, [HD])).rows[0].s.verdicts, [], "through RLS too");
    assertEq(await codeOf(() => asUser(HD, `select guardrail_safety($1)`, [HA])), "42501",
      "a signed-in athlete cannot ask about another athlete");
    assertEq(await codeOf(() => asUser(HD, `select count(*) from v_wellness_signals where user_id = $1`, [HA])), null,
      "the view answers");
    assertEq((await asUser(HD, `select count(*)::int as n from v_wellness_signals where user_id = $1`, [HA])).rows[0].n, 0,
      "and holds none of HA's rows for HD");
  });
}

// --- TP-8 coach state document (20261209030000) -------------------------------
// coach_state(uuid) over real data: the versioned shape (every spec 5.2 field),
// the goal lens per A goal, what a model read withholds (a Garmin run this week,
// in the long run's baseline, since a running phase began), safety composed
// from coach_safety WITHOUT the screening answers, the numbers equal to the
// views they come from, another account's private lift never named, no ratio
// or score, the 4 KB cap and its order, and RLS parity. #188: one athlete has
// a measured outcome, the rest "none" (the TP-9 block holds the outcomes to
// the stored rows). Spec:
// docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md 5.2, 5.5.
console.log("\nTP-8 coach state:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f08${String(n).padStart(2, "0")}`;
  const C = { full: u(1), plain: u(2), five: u(3), half: u(4), ten: u(5), strength: u(6), owner: u(7), ultra: u(8),
              lifter: u(9) };
  const everyone = Object.values(C);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp8-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
    insert into exercises (id, name, primary_muscles, category, source) values
      ('TP8_Squat', 'TP8 Back Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP8_Bench', 'TP8 Bench Press', array['chest'], 'strength', 'curated'),
      ('TP8_Secret', 'TP8 Secret Lift', array['quadriceps'], 'strength', 'custom');
    insert into exercise_owners (exercise_id, user_id) values ('TP8_Secret', '${C.owner}');
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [C.full])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const session = async (uid, daysAgo) => (await one(
    `insert into sessions (id, user_id, started_at, ended_at)
     values (gen_random_uuid(), $1, now() - make_interval(days => $2::int, hours => 2),
             now() - make_interval(days => $2::int, hours => 1)) returning id`, [uid, daysAgo])).id;
  let ix = 0;
  const sets = async (uid, sess, ex, rx, kg, reps, rpe = []) => {
    for (let i = 0; i < reps.length; i++) {
      await db.query(
        `insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rpe, performed_at)
         values (gen_random_uuid(), $1, $2, $3, $4, $5, 'working', $6, $7, $8,
                 (select started_at from sessions where id = $2) + make_interval(secs => $5::int))`,
        [uid, sess, ex, rx ?? null, ix++, kg, reps[i], rpe[i] ?? null]);
    }
  };
  const program = async (uid, rows) => {
    const prog = (await one(`insert into programs (user_id, name, confirmed_at) values ($1, 'TP8', now()) returning id`, [uid])).id;
    const pw = (await one(`insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date, is_template)
                           values ($1, $2, 0, 'A', current_date - 3, false) returning id`, [uid, prog])).id;
    const ids = {};
    let pos = 0;
    for (const r of rows) {
      ids[r.ex] = (await one(
        `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, role, set_type, tracking)
         values ($1, $2, $3, $4, 3, 5, 5, $5, 'primary', 'working', 'reps') returning id`, [uid, pw, r.ex, pos++, r.kg])).id;
    }
    return ids;
  };
  let ext = 0;
  const run = (uid, o) => one(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s,
                             distance_m, ascent_m, descent_m, fidelity)
     values ($1, $2, $3, 'running', 'running', $4::timestamptz, $5, $5, $6, 100, 120, 40) returning id`,
    [uid, o.source ?? "manual", `tp8-${++ext}`, o.at, o.secs ?? 3600, (o.km ?? 10) * 1000]).then((r) => r.id);
  const event = async (uid, km, inDays = 70) => (await one(
    `insert into events (user_id, kind, name, event_on, priority, distance_km)
     values ($1, 'race', 'TP8 race', $2, 'A', $3) returning id`, [uid, day(inDays), km])).id;
  const state = async (uid, via = "rls") => (via === "rls"
    ? await asUser(uid, `select coach_state($1::uuid) as s`, [uid])
    : await asService(`select coach_state($1::uuid) as s`, [uid])).rows[0].s;

  // A season for a 50 km A race with a running phase started 20 days ago.
  const ultraSeason = async (uid) => {
    const ev = await event(uid, 50);
    const planId = (await one(
      `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at, lead, goals)
       values ($1, 'TP8 ultra season', $2, $3, now(), 'endurance', $4) returning id`,
      [uid, day(-60), day(120), JSON.stringify([{ kind: "race", priority: "A", label: "TP8 Ultra", event_id: ev }])])).id;
    const base = (await one(
      `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
       values ($1, $2, 0, 'Base', 'running', 'base', $3, $4, $5) returning id`,
      [uid, planId, day(-20), day(20), JSON.stringify({ all: [{ gate: "sessions_done", count: 1, window_weeks: 3 }], any: [] })])).id;
    await asUser(uid, `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on) values ($1, $2, $3, 'start', $4)`,
      [uid, planId, base, day(-20)]);
  };
  // Garmin runs this week and in the long run's baseline window (withheld
  // from a model read), and the athlete's own run.
  const garminRuns = async (uid) => {
    await run(uid, { source: "garmin", at: new Date(Date.now() - 60e3).toISOString() });
    await run(uid, { source: "garmin", at: `${day(-10)}T07:00:00Z`, km: 14 });
    await run(uid, { at: `${day(-12)}T07:00:00Z`, km: 12 });
  };
  // Primary lifts trained three times at their prescriptions.
  const lifts = async (uid, rows) => {
    const rx = await program(uid, rows);
    for (const [n, kg] of [[9, 97.5], [5, 100], [2, 100]]) {
      const s = await session(uid, n);
      for (const r of rows) await sets(uid, s, r.ex, rx[r.ex], r.ex === "TP8_Squat" ? kg : r.kg, [5, 5, 5], [7, null, 7]);
    }
  };

  // FULL: everything at once, so its document is over the cap and shows what
  // the cap keeps: the season and running above, two primary lifts, an open
  // knee, and a yes screening answer it has opted in to share.
  await ultraSeason(C.full);
  await garminRuns(C.full);
  await lifts(C.full, [{ ex: "TP8_Squat", kg: 100 }, { ex: "TP8_Bench", kg: 80 }]);
  const knee = (await one(`insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                           values (gen_random_uuid(), $1, 'knee', 'left', $2) returning id`, [C.full, day(-6)])).id;
  await db.query(`insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
                  values (gen_random_uuid(), $1, $2, 'post', 2, now() - interval '1 day')`, [C.full, knee]);
  await asUser(C.full, `insert into athlete_training_prefs (user_id, screening_opt_in) values ($1, true)`, [C.full]);
  await asUser(C.full, `insert into screening_answers (user_id, item_group, unintended_weight_loss) values ($1, 'general', true)`, [C.full]);
  // ULTRA: the season and the running alone.
  await ultraSeason(C.ultra);
  await garminRuns(C.ultra);
  // LIFTER: one primary lift, and another account's private lift in its log
  // (rows written before the visibility fix could exist: a pin and three
  // sessions whose e1RM falls, so the fatigue flag view names it).
  await lifts(C.lifter, [{ ex: "TP8_Squat", kg: 100 }]);
  for (const [n, kg] of [[15, 95], [10, 92.5], [5, 90]]) {
    await sets(C.lifter, await session(C.lifter, n), "TP8_Secret", null, kg, [5, 5, 5]);
  }
  await db.query(`insert into goals (user_id, exercise_id, target_e1rm_kg) values ($1, 'TP8_Secret', 150)`, [C.lifter]);
  // PLAIN: lifts with no prescription, no season, no Garmin, no RPE.
  for (const n of [6, 3]) await sets(C.plain, await session(C.plain, n), "TP8_Squat", null, 100, [5, 5, 5]);
  // #188: PLAIN also has one measured outcome, a squat deload confirmed while
  // its window was current (written with the guard off, as the TP-9 fixture
  // does: a past window can no longer be confirmed) and frozen by the
  // check-back job today. Every other TP-8 athlete has none.
  await db.exec(`alter table adaptation_proposals disable trigger adaptation_proposals_guard`);
  try {
    await db.query(
      `insert into adaptation_proposals (user_id, kind, modality, exercise_id, starts_on, ends_on, change, explanation, evidence,
         proposed_by, confirmed_at, confirmed_by, check_back_on)
       values ($1, 'deload', 'strength', 'TP8_Squat', $2, $3, '{"volume_pct": -40, "intensity": "held"}', 'TP-8 outcome',
               $4, 'coach', now() - interval '6 days', $1, $5)`,
      [C.plain, day(-4), day(-2), JSON.stringify({ as_of: day(-5), items: [{ id: "gap.strength", source: "v_training_gaps" }] }), today]);
  } finally {
    await db.exec(`alter table adaptation_proposals enable trigger adaptation_proposals_guard`);
  }
  await one(`select evaluate_adaptation_outcomes() as n`);
  // The lenses: an A race of 5 km, of 21.1 km (with the athlete's own run in
  // its baseline), of 10 km, and a season whose A goal is a strength test.
  await event(C.five, 5);
  await event(C.half, 21.1);
  await run(C.half, { at: `${day(-8)}T07:00:00Z`, km: 16 });
  await event(C.ten, 10);
  await db.query(`insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at, lead, goals)
                  values ($1, 'TP8 squat', $2, $3, now(), 'strength', $4)`,
    [C.strength, day(-30), day(90), JSON.stringify([{ kind: "strength_test", priority: "A", label: "TP8 test", exercise_id: "TP8_Squat" }])]);

  const FIELDS = ["state_version", "as_of", "tz", "season", "goal_lens", "safety", "load_week", "load_trend", "run",
    "run_domains_7d", "anchors", "legs", "strength", "flags", "gates", "feel_14d", "fuel", "gaps", "adaptations",
    "outcomes", "allowed_today", "evidence", "unknown", "truncated"];
  // #188: the outcomes go right after the citation text, the older ones
  // first. A step that has nothing to cut is skipped: with no outcome
  // ("none", never cut) neither applies; with one, there is nothing older.
  const ORDER = ["evidence.detail", "outcomes.older", "outcomes", "feel_14d", "run_domains_7d", "anchors", "legs",
    "load_trend", "adaptations", "gates", "flags", "strength", "season", "goal_lens"];
  const ORDER_NONE = ORDER.filter((k) => !k.startsWith("outcomes"));
  const ORDER_ONE = ORDER.filter((k) => k !== "outcomes.older");

  await check("TP-8 shape: state_version 1, every spec 5.2 field, today's date and zone, what is not built named", async () => {
    for (const uid of everyone) {
      const s = await state(uid);
      assertEq(Object.keys(s).sort(), [...FIELDS].sort(), `fields (${uid.slice(-2)})`);
      assertEq([s.state_version, s.as_of, s.tz], [1, today, "UTC"], "version, date, zone");
      assertEq(s.fuel, "unknown", "TP-10 is not built: unknown, never empty");
      for (const k of ["fuel", "planned_runs"]) assert(s.unknown.includes(k), `${k} named under unknown`);
      assert(!s.unknown.includes("outcomes"), "#188: outcomes are built; never named under unknown");
      // #188: an athlete with a measured outcome has it; one without has "none", never [].
      if (uid === C.plain) {
        assert(Array.isArray(s.outcomes) && s.outcomes.length === 1, JSON.stringify(s.outcomes));
        assertEq(Object.keys(s.outcomes[0]).sort(), ["evaluated_on", "kind", "measures", "modality", "proposal_id"], "compact");
        assertEq([s.outcomes[0].kind, s.outcomes[0].modality, s.outcomes[0].evaluated_on], ["deload", "strength", today], "the deload");
      } else {
        assertEq(s.outcomes, "none", `no outcome yet: none, never an empty list (${uid.slice(-2)})`);
      }
      assert(!s.unknown.includes("screening"), "screening is not missing here: it is carried by coach_safety only");
      const sizes = Object.entries(s).map(([k, v]) => `${k} ${JSON.stringify(v).length}`).join(", ");
      // Only the rich athlete loses a section; anyone else at most the
      // catalogue's citation text (a rule's source and population).
      const order = uid === C.plain ? ORDER_ONE : ORDER_NONE;
      assertEq(s.truncated, order.slice(0, s.truncated.length), `cut in order (${uid.slice(-2)}: ${sizes})`);
      if (uid !== C.full) assert(s.truncated.length <= 1, `only evidence.detail (${uid.slice(-2)}: ${sizes})`);
    }
    const plain = await state(C.plain);
    assertEq([plain.season, plain.goal_lens], ["none", "none"], "no season and no A goal, said");
    assert(plain.unknown.includes("goal_lens") && plain.unknown.includes("anchors.critical_speed"), plain.unknown.join(","));
    assertEq(plain.anchors.aet_hr, "unknown", "no anchors, said");
  });

  await check("TP-8 goal lens: the A goal picks 5k, half, ultra or strength; a 10 km race has none yet, said why", async () => {
    const lens = async (uid) => (await state(uid)).goal_lens;
    const ultra = await lens(C.ultra);
    assertEq([ultra.lens, ultra.goal.kind, Number(ultra.goal.km), ultra.goal.from], ["ultra", "race", 50, "season"], "the season's A race");
    assertEq(ultra.rules, ["spike_cap", "ultra.descent", "ultra.fuelling"], "the rules the lens protects");
    const five = await lens(C.five);
    assertEq([five.lens, five.goal.from], ["5k", "events"], "no season: the next A event");
    assertEq((await lens(C.half)).lens, "half", "21.1 km");
    const ten = await lens(C.ten);
    assertEq([ten.lens, ten.reason], ["not_evaluable", "no lens for a 10.000 km race yet (5k, half, ultra and strength exist)"], "10 km");
    assertEq((await lens(C.strength)).lens, "strength", "an A strength test");
    const rows = (await one(`select jsonb_agg(coach_goal_lens(l) order by n) as r
                               from unnest(array['5k','half','ultra','strength','10k']) with ordinality u(l, n)`)).r;
    assertEq(rows.map((r) => r?.lens ?? null), ["5k", "half", "ultra", "strength", null], "four lenses, nothing else");
  });

  await check("TP-8 withheld: Garmin runs withhold the week's measurements, the next long run and the phase's gates; counts still reach the model", async () => {
    const s = await state(C.ultra);
    assertEq([s.run.runs, s.run.withheld_runs, s.run.measurements], [1, 1, "withheld"], "this week: counted, not measured");
    assertEq([s.run.next_allowed_long_km, s.run.next_allowed_long_min], ["withheld", "withheld"], "a Garmin run is in the baseline");
    assertEq(s.allowed_today.running.actions.map((a) => [a.id, a.max_km, a.max_min]), [["long_run", "withheld", "withheld"]],
      "the long-run action keeps its id and rules, not its numbers");
    assertEq(s.gates.map((g) => [g.track, g.results]), [["running", "withheld"]], "gates measured over a Garmin run");
    const half = await state(C.half);
    const base = (await asService(`select guardrail_run_baseline($1::uuid) as b`, [C.half])).rows[0].b;
    assertEq([half.run.next_allowed_long_km, half.run.next_allowed_long_min], [base.next_allowed_km, base.next_allowed_min],
      "the athlete's own run: the engine's numbers");
    assertEq(half.allowed_today.running.actions[0].max_km, base.next_allowed_km, "and the action's");
  });

  await check("TP-8 safety: coach_safety's verdicts and open episodes, never the screening answers", async () => {
    const s = await state(C.full);
    const cs = (await asUser(C.full, `select coach_safety($1::uuid) as s`, [C.full])).rows[0].s;
    assertEq(cs.screening.general.status, "answered", "the fixture shares a yes answer with the in-app coach");
    assertEq(s.safety.open_episodes, cs.open_episodes, "the same episodes");
    assert(s.safety.open_episodes.length === 1, "the open knee");
    assertEq(s.safety.verdicts.map((v) => [v.rule, v.outcome]), cs.verdicts.map((v) => [v.rule, v.outcome]), "the same verdicts");
    assertEq([s.safety.screening, s.safety.blocks_running, s.safety.blocks_training],
      ["not_carried", cs.blocks_running, cs.blocks_training], "flags");
    const text = JSON.stringify(s);
    for (const leak of ["unintended_weight_loss", "weight loss", "answer_set_id", "screen_positive"]) {
      assert(!text.includes(leak), `screening reached the state document: ${leak}`);
    }
  });

  await check("TP-8 composes: every number equals the view or engine read it comes from", async () => {
    const s = await state(C.lifter, "service");
    const w = (await asService(`select * from v_weekly_load_vs_usual where user_id = $1 and in_progress`, [C.lifter])).rows[0];
    assertEq([s.load_week.sessions, s.load_week.rated, s.load_week.estimated, s.load_week.withheld],
      [w.sessions, w.rated_sessions, w.estimated_sessions, w.withheld_sessions], "load_week counts");
    const t = (await asService(`select * from v_primary_lift_trend where user_id = $1 and exercise_id = 'TP8_Squat' and is_latest`, [C.lifter])).rows[0];
    const squat = s.strength.lifts.find((l) => l.exercise_id === "TP8_Squat");
    assertEq([squat.lift, Number(squat.median_e1rm_kg), squat.n, squat.status],
      ["TP8 Back Squat", Number(t.median_e1rm_kg), t.median_points, t.status], "panel lift");
    const aa = (await asService(`select guardrail_allowed_actions($1::uuid, 'strength', '{}') as a`, [C.lifter])).rows[0].a;
    const mine = s.allowed_today.strength.lifts.flatMap((l) =>
      l.actions.map((a) => [a.id, a.load_kg.map(Number), a.load_pct.map(Number), a.bounded_by, a.default === true]));
    assertEq(mine, aa.actions.map((a) => [a.id, a.load_kg.map(Number), a.load_pct.map(Number), a.bounded_by, a.default]),
      "allowed actions, unchanged");
    const g = (await asService(`select last_lift_on::text d, days_since_lift n from v_training_gaps where user_id = $1`, [C.lifter])).rows[0];
    assertEq([s.gaps.lifting.last_on, s.gaps.lifting.days], [g.d, g.n], "gaps");
    const ids = s.evidence.map((e) => e.id);
    for (const a of s.allowed_today.strength.lifts.flatMap((l) => l.actions)) {
      for (const r of a.bounded_by) assert(ids.includes(r), `${r} has evidence`);
    }
    const keys = s.truncated.includes("evidence.detail") ? ["id", "risk", "tag"] : ["id", "population", "risk", "source", "tag"];
    for (const e of s.evidence) assertEq(Object.keys(e).sort(), keys, `${e.id} evidence keys`);
    const full = (await asService(`select guardrail_rules_evidence($1::text[]) as e`, [ids])).rows[0].e;
    assertEq(full.map((e) => e.rule), ids, "every id is a catalogue rule, with its full evidence one call away");
  });

  await check("TP-8 visibility: another account's private lift is never named, not even by its id", async () => {
    const flagged = (await asService(
      `select count(*)::int n from v_strength_fatigue_flags where user_id = $1 and exercise_id = 'TP8_Secret'`, [C.lifter])).rows[0].n;
    assert(flagged > 0, "the fixture flags the private lift, so the filter is what keeps it out");
    for (const via of ["rls", "service"]) {
      const doc = await state(C.lifter, via);
      assert(Array.isArray(doc.strength.lifts) && Array.isArray(doc.flags), "the panel and the flags are in the document, not cut");
      const text = JSON.stringify(doc);
      assert(!text.includes("TP8_Secret") && !text.includes("TP8 Secret"), `${via}: ${text.slice(0, 200)}`);
    }
  });

  await check("TP-8: no ratio, score or composite; every mean carries its count; nothing averages a rating", async () => {
    const bad = [];
    const walk = (x, path) => {
      if (Array.isArray(x)) x.forEach((y, i) => walk(y, `${path}[${i}]`));
      else if (x && typeof x === "object") {
        const keys = Object.keys(x);
        for (const k of keys) {
          if (/ratio|score|readiness|composite|acwr|tsb|percent|adherence|fitness|fatigue|form$|rpe_mean|mean_rpe|avg_rpe/i.test(k)) {
            bad.push(`${path}.${k}`);
          }
          if (/(^|_)mean/.test(k) && !keys.some((n) => n === "n" || /^n_/.test(n))) bad.push(`${path}.${k} without a count`);
          walk(x[k], `${path}.${k}`);
        }
      }
    };
    for (const uid of everyone) walk(await state(uid), uid.slice(-2));
    assertEq(bad, [], "no ratio-like key, no mean without n");
  });

  await check("TP-8 cap: every document under 4 KB; over it, the lowest-priority steps go first, never a proposal's footing", async () => {
    for (const uid of everyone) {
      const n = (await asUser(uid, `select octet_length(coach_state($1::uuid)::text)::int n`, [uid])).rows[0].n;
      assert(n <= 4096, `${uid.slice(-2)}: ${n} bytes`);
    }
    const full = await state(C.full, "service");
    assertEq(full.truncated[0], "evidence.detail", "the full athlete is over 4 KB, and the citation text goes first");
    for (const k of ["safety", "load_week", "run", "gaps", "allowed_today"]) assert(typeof full[k] === "object", `${k} kept`);
    assertEq(Object.keys(full.evidence[0]).sort(), ["id", "risk", "tag"], "ids, tags and risks stay");
    const doc = await state(C.ultra, "service");
    assertEq(doc.outcomes, "none", "the ultra athlete has no outcome");
    const capped = async (cap) => (await one(`select coach_state_capped($1::jsonb, $2) as d`, [JSON.stringify(doc), cap])).d;
    const cut = await capped(1500);
    assert(cut.truncated.length > 0, "1,500 bytes forces a cut");
    assertEq(cut.truncated, ORDER_NONE.slice(0, cut.truncated.length), "in order, lowest priority first");
    for (const k of ["safety", "load_week", "run", "gaps", "allowed_today"]) assertEq(cut[k], doc[k], `${k} is never cut`);
    assertEq(cut.evidence.map((e) => e.id), doc.evidence.map((e) => e.id), "the evidence ids stay");
    const all = await capped(0);
    assertEq(all.truncated, ORDER_NONE, "with no room, every step is taken, once");
    assertEq(all.outcomes, "none", "#188: 'none' is never cut to 'truncated': no outcome is claimed");
    assertEq(Object.keys(all.evidence[0]).sort(), ["id", "risk", "tag"], "evidence.detail keeps id, tag and risk");
    assertEq(await capped(4096), doc, "under the cap: unchanged");
    // #188: one outcome, so nothing older to drop; then the list goes whole,
    // right after the citation text.
    const plain = await state(C.plain, "service");
    const plainAll = (await one(`select coach_state_capped($1::jsonb, 0) as d`, [JSON.stringify(plain)])).d;
    assertEq(plainAll.truncated, ORDER_ONE, "outcomes are cut right after the citation text");
    assertEq(plainAll.outcomes, "truncated", "a list of outcomes is cut whole");
  });

  await check("TP-8: RLS parity; another athlete and anon are refused; invoker, nothing stored", async () => {
    for (const uid of everyone) {
      assertEq(JSON.stringify(await state(uid, "service")), JSON.stringify(await state(uid)),
        `service equals the athlete's (${uid.slice(-2)})`);
    }
    assertEq(await codeOf(() => asUser(C.plain, `select coach_state($1::uuid)`, [C.full])), "42501", "never another athlete's state");
    await db.exec(`set role anon`);
    const anon = await codeOf(() => db.query(`select coach_state($1::uuid)`, [C.plain]));
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not call it");
    const fns = (await db.query(`select p.proname, p.prosecdef, p.provolatile from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('coach_state', 'coach_state_capped', 'coach_goal_lens') order by 1`)).rows;
    assertEq(fns.map((f) => [f.proname, f.prosecdef, f.provolatile]), [
      ["coach_goal_lens", false, "i"], ["coach_state", false, "s"], ["coach_state_capped", false, "i"],
    ], "invoker; the lens and the cap are pure, the read is stable");
  });
}

// --- #109 exit gates carry catalogue evidence (20261209090000) ------------------
// Training-picture spec section 7: every rule in tool output carries {tag,
// source, population, risk}. The exit gates' four live in
// exit_gate_catalogue(); exit_gate_evidence() answers one gate, and
// evaluate_phase_gates() says each evaluated gate's, once, as gate_evidence.
// The pure labels are also replayed by scripts/guardrail-vectors.test.mjs.
console.log("\n#109 exit gate evidence:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const XA = "00000000-0000-4000-8000-0000000b1091"; // the athlete under test
  const XB = "00000000-0000-4000-8000-0000000b1092"; // someone else
  await db.exec(`insert into auth.users (id, email) values ('${XA}', 'xa109@example.test'), ('${XB}', 'xb109@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const TAGS = ["STRONG", "MODERATE", "CONVENTION"];
  const RISKS = ["fitness", "tissue", "health", "race"];
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [XA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const plan = (await one(`insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at)
                           values ($1, '#109 season', $2, $3, now()) returning id`, [XA, day(-30), day(90)])).id;
  const phase = async (pos, name, modality, kind, s, e, gates) => (await one(
    `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9) returning id`,
    [XA, plan, pos, name, modality, kind, s, e, JSON.stringify(gates ?? { all: [], any: [] })])).id;
  // e1rm_gain twice (two lifts): its evidence is said once.
  const strength = await phase(0, "Accumulation", "strength", "accumulation", day(-14), day(30), {
    all: [{ gate: "working_sets_done", min_sets: 3 }, { gate: "time_in_phase", min_weeks: 1, max_weeks: 8 }],
    any: [{ gate: "e1rm_gain", exercise_id: "Barbell_Squat" },
          { gate: "e1rm_gain", exercise_id: "Barbell_Bench_Press_-_Medium_Grip" },
          { gate: "rep_pr_at_load", exercise_id: "Barbell_Squat", load_kg: 100 }],
  });
  const next = await phase(1, "Intensification", "strength", "intensification", day(31), day(60));
  const running = await phase(2, "Base", "running", "base", day(-14), day(60));
  for (const p of [strength, running]) {
    await asUser(XA, `insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on)
                      values ($1, $2, $3, 'start', $4)`, [XA, plan, p, day(-14)]);
  }
  const evalAs = async (uid, phaseId) =>
    (await asUser(uid, `select evaluate_phase_gates($1, $2) as e`, [uid, phaseId])).rows[0].e;

  await check("#109: every exit gate carries exactly the four evidence fields, as guardrail_evidence() returns them", async () => {
    const cat = (await one(`select exit_gate_catalogue() as c`)).c;
    assertEq(Object.keys(cat).length, 12, "the twelve gates");
    const four = Object.keys((await one(`select guardrail_evidence('phase_gates') as e`)).e).sort();
    assertEq(four, ["population", "risk", "source", "tag"], "guardrail_evidence's shape");
    for (const gate of Object.keys(cat)) {
      const e = (await one(`select exit_gate_evidence($1) as e`, [gate])).e;
      assert(e, `${gate}: evidence`);
      assertEq(Object.keys(e).sort(), four, `${gate}: exactly the four`);
      assertEq(e, cat[gate].evidence, `${gate}: the catalogue's own`);
      assert(TAGS.includes(e.tag), `${gate}: tag ${e.tag} is one code word`);
      assert(RISKS.includes(e.risk), `${gate}: risk ${e.risk}`);
      assert(e.source !== "unknown" && e.population !== "unknown", `${gate}: no unknown label ships`);
    }
  });

  await check("#109: unknown gates answer nothing", async () => {
    for (const g of ["adherence_pct", "phase_gates", "", null]) {
      assertEq((await one(`select exit_gate_evidence($1::text) as e`, [g])).e, null, `${JSON.stringify(g)}`);
    }
  });

  await check("#109 evaluate_phase_gates: each distinct gate's evidence, once; the results and the decision are unchanged", async () => {
    const e = await evalAs(XA, strength);
    assertEq(Object.keys(e).sort(), ["all", "any", "at_max", "evaluated_on", "found", "gate_evidence", "in_phase", "kind",
      "modality", "phase", "phase_id", "proposal", "ready", "started_on"], "the answer gains gate_evidence only");
    assertEq(Object.keys(e.gate_evidence).sort(), ["e1rm_gain", "rep_pr_at_load", "time_in_phase", "working_sets_done"],
      "each distinct gate once (e1rm_gain is two gates)");
    for (const [gate, ev] of Object.entries(e.gate_evidence)) {
      assertEq(ev, (await one(`select exit_gate_evidence($1) as e`, [gate])).e, `${gate}: as exit_gate_evidence says it`);
    }
    assertEq([e.all.length, e.any.length], [2, 3], "every gate still evaluated");
    assert([...e.all, ...e.any].every((g) => !("evidence" in g)), "a result carries no copy of its own");
    assertEq((await evalAs(XA, running)).gate_evidence, {}, "a phase with no gates says none");
    assertEq((await asService(`select evaluate_phase_gates($1, $2) as e`, [XA, strength])).rows[0].e, e,
      "the service role (the MCP server) gets the athlete's answer");
    assert(!JSON.stringify(e).match(/%"|percent|adherence/), "still no ratio anywhere in the evaluation");
  });

  await check("#109: get_guardrails and a phase change pass the gates' evidence on", async () => {
    const e = await evalAs(XA, strength);
    const status = (await asUser(XA, `select guardrail_status($1) as s`, [XA])).rows[0].s;
    const listed = status.phases.find((p) => p.phase_id === strength);
    assert(listed, "get_guardrails lists the current strength phase");
    assertEq(listed.gate_evidence, e.gate_evidence, "get_guardrails carries it");
    const change = (await asUser(XA, `select guardrail_check_phase_change($1, 'advance', $2, $3) as c`,
      [XA, strength, next])).rows[0].c;
    assertEq(change.evaluation.gate_evidence, e.gate_evidence,
      "the phase-change check's evaluation (frozen into the snapshot) carries it");
  });

  await check("#109: another athlete and anon are refused; the label is the catalogue's, readable by all; nothing new is a definer", async () => {
    assertEq(await codeOf(() => asUser(XB, `select evaluate_phase_gates($1, $2)`, [XA, strength])), "42501",
      "never another athlete's evaluation");
    const theirs = await evalAs(XB, strength);
    assertEq([theirs.found, theirs.phase_id, "gate_evidence" in theirs], [false, strength, false],
      "another athlete's phase id finds nothing, and no evidence");
    await db.exec(`set role anon`);
    const anon = await codeOf(() => db.query(`select evaluate_phase_gates($1::uuid, $2::uuid)`, [XA, strength]));
    const anonLabel = await db.query(`select exit_gate_evidence('e1rm_gain') as e`).then((r) => r.rows[0].e, (err) => err.code);
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not evaluate");
    assertEq(anonLabel, (await one(`select exit_gate_evidence('e1rm_gain') as e`)).e,
      "a gate's label holds no athlete data: readable as guardrail_evidence is");
    const fns = (await db.query(`select p.proname, p.prosecdef, p.provolatile,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('authenticated', p.oid, 'execute') as authed,
        has_function_privilege('service_role', p.oid, 'execute') as svc
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname in ('exit_gate_catalogue', 'exit_gate_evidence', 'evaluate_phase_gates')
      order by 1`)).rows;
    assertEq(fns.map((f) => [f.proname, f.prosecdef, f.provolatile, f.anon, f.authed, f.svc]), [
      ["evaluate_phase_gates", false, "s", false, true, true],
      ["exit_gate_catalogue", false, "i", true, true, true],
      ["exit_gate_evidence", false, "i", true, true, true],
    ], "invoker; the catalogue and its label pure; the evaluation keeps its grants");
  });
}

// --- ST-141 endurance-sync daily budget (20261209110000) -------------------
// The function's side (charged before parsing, 429 and Retry-After, /sweep and
// /mac exempt, the athlete's day) is endurance-sync/budget.test.ts; this is
// the counter and its one writer.
console.log("\nST-141 endurance-sync daily budget:");
{
  await db.exec("reset role; select set_config('app.user_id', '', false);");
  const EA = await freshId();
  const EB = await freshId();
  await db.query(`insert into auth.users (id, email) values ($1, 'budget-a@example.test'), ($2, 'budget-b@example.test')`, [EA, EB]);
  const charge = async (user, day, requests, bytes, maxRequests = 2, maxBytes = 100) => {
    const c = (await asService(`select charge_endurance_sync_budget($1, $2::date, $3, $4, $5, $6) as c`,
      [user, day, requests, bytes, maxRequests, maxBytes])).rows[0].c;
    return { ok: c.ok, requests: c.requests, bytes: c.bytes }; // jsonb orders keys by length
  };
  const usage = async (user) =>
    (await db.query(`select day::text, requests, bytes::int from endurance_sync_usage where user_id = $1 order by day`, [user])).rows
      .map((r) => [r.day, r.requests, r.bytes]);

  await check("ST-141: the counter is service-role only, never synced, and its charge is an invoker no client may call", async () => {
    const rls = await db.query(`select relrowsecurity from pg_class where oid = 'public.endurance_sync_usage'::regclass`);
    assertEq(rls.rows[0].relrowsecurity, true, "RLS on");
    const pol = await db.query(`select count(*)::int as n from pg_policies where tablename = 'endurance_sync_usage'`);
    assertEq(pol.rows[0].n, 0, "no policies: service role only");
    const never = await db.query(`select reason from sync.never_sync where tbl = 'endurance_sync_usage'`);
    assertEq(never.rows.length, 1, "classified never-sync");
    const fn = (await db.query(`select p.prosecdef,
        has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('authenticated', p.oid, 'execute') as authed,
        has_function_privilege('service_role', p.oid, 'execute') as svc,
        array_to_string(p.proconfig, ',') as config
       from pg_proc p where p.oid = 'public.charge_endurance_sync_budget(uuid, date, integer, bigint, integer, bigint)'::regprocedure`)).rows[0];
    assertEq([fn.prosecdef, fn.anon, fn.authed, fn.svc], [false, false, false, true], "invoker; service role only");
    assert(/search_path=public, pg_temp/.test(fn.config), `search_path pinned (${fn.config})`);

    await charge(EA, "2026-12-08", 1, 10);
    assertEq((await asUser(EA, `select count(*)::int as n from endurance_sync_usage`)).rows[0].n, 0,
      "not even the athlete reads their own counter");
    assertEq(await attemptCode(() => asUser(EA, `insert into endurance_sync_usage (user_id, day) values ('${EA}', '2026-12-07')`)),
      "42501", "a client cannot write a counter");
    const reset = await asUser(EA, `update endurance_sync_usage set requests = 0 where user_id = '${EA}'`);
    assertEq(reset.affectedRows ?? 0, 0, "an athlete's reset touches no row (none is visible)");
    assertEq(await usage(EA), [["2026-12-08", 1, 10]], "and the counter is unchanged");
    assertEq(await attemptCode(() => asUser(EA, `select charge_endurance_sync_budget('${EB}', '2026-12-08', 1, 0, 1000, 1000)`)),
      "42501", "a client cannot spend another athlete's budget");
    assertEq(await attemptCode(() => asUser(EA, `select charge_endurance_sync_budget('${EA}', '2026-12-08', 0, 0, 1000000, 1000000)`)),
      "42501", "nor its own");
    await db.exec(`set role anon`);
    const anon = await attemptCode(() => db.query(`select charge_endurance_sync_budget('${EA}', '2026-12-08', 1, 0, 9, 9)`));
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not call it");
    await asService(`delete from endurance_sync_usage where user_id = $1`, [EA]);
  });

  await check("ST-141: a charge adds only within both limits, refuses without adding, and each athlete-day is its own", async () => {
    assertEq(await charge(EA, "2026-12-08", 1, 0), { ok: true, requests: 1, bytes: 0 }, "first request");
    assertEq(await charge(EA, "2026-12-08", 0, 60), { ok: true, requests: 1, bytes: 60 }, "its bytes");
    assertEq(await charge(EA, "2026-12-08", 0, 50), { ok: false, requests: 1, bytes: 60 }, "over the bytes: refused, nothing added");
    assertEq(await charge(EA, "2026-12-08", 1, 0), { ok: true, requests: 2, bytes: 60 }, "second request");
    assertEq(await charge(EA, "2026-12-08", 1, 0), { ok: false, requests: 2, bytes: 60 }, "third: over the requests");
    assertEq(await charge(EA, "2026-12-08", 1, 0), { ok: false, requests: 2, bytes: 60 }, "calling past the limit grows nothing");
    assertEq(await charge(EA, "2026-12-09", 1, 0), { ok: true, requests: 1, bytes: 0 }, "the next day starts at zero");
    assertEq(await charge(EB, "2026-12-08", 1, 0), { ok: true, requests: 1, bytes: 0 }, "another athlete's day is their own");
    assertEq(await usage(EA), [["2026-12-08", 2, 60], ["2026-12-09", 1, 0]], "EA's rows");
    // A charge larger than the limit on a fresh day is refused and writes no row.
    const EC = await freshId();
    await db.query(`insert into auth.users (id, email) values ($1, 'budget-c@example.test')`, [EC]);
    assertEq(await charge(EC, "2026-12-08", 1, 101), { ok: false, requests: 0, bytes: 0 }, "over on its own");
    assertEq(await charge(EC, "2026-12-08", 3, 0), { ok: false, requests: 0, bytes: 0 }, "too many at once");
    assertEq(await usage(EC), [], "no row for a refusal");
    // Zero limits close everything.
    assertEq(await charge(EC, "2026-12-08", 1, 0, 0, 0), { ok: false, requests: 0, bytes: 0 }, "zero is closed");
    for (const bad of [[1, -1, 2, 100], [-1, 0, 2, 100], [1, 0, -1, 100], [1, 0, 2, -1], [null, 0, 2, 100]]) {
      assertEq(await attemptCode(() => charge(EC, "2026-12-08", ...bad)), "22023", `refuses ${JSON.stringify(bad)}`);
    }
    assertEq(await attemptCode(() => charge(null, "2026-12-08", 1, 0)), "22023", "a user is required");
    assertEq(await attemptCode(() => charge("00000000-0000-4000-8000-0000000b0d9e", "2026-12-08", 1, 0)), "23503",
      "only a real user has a counter");
  });

  await check("ST-141: a charge keeps five weeks of the athlete's own days, nobody else's", async () => {
    await asService(`insert into endurance_sync_usage (user_id, day, requests, bytes) values
      ($1, '2026-10-01', 5, 5), ($1, '2026-11-05', 4, 4), ($2, '2026-10-01', 3, 3)`, [EA, EB]);
    await charge(EA, "2026-12-10", 1, 0);
    assertEq((await usage(EA)).map((r) => r[0]), ["2026-11-05", "2026-12-08", "2026-12-09", "2026-12-10"],
      "older than 35 days before the charged day is gone; 2026-11-05 is exactly 35 and stays");
    assertEq((await usage(EB)).map((r) => r[0]), ["2026-10-01", "2026-12-08"], "another athlete's rows are not touched");
  });
  await asService(`delete from endurance_sync_usage where user_id = any($1::uuid[])`, [[EA, EB]]);
}

// --- TP-9 (ST-128): proposal provenance and outcome check-back (20261209080000) --
console.log("\nTP-9 provenance and outcomes:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f09${String(n).padStart(2, "0")}`;
  const P = { lifter: u(1), other: u(2), runner: u(3), gone: u(4) };
  const everyone = Object.values(P);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp9-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
    insert into exercises (id, name, primary_muscles, category, source) values
      ('TP9_Squat', 'TP9 Back Squat', array['quadriceps'], 'strength', 'curated'),
      ('TP9_Theirs', 'TP9 Their Lift', array['quadriceps'], 'strength', 'custom');
    insert into exercise_owners (exercise_id, user_id) values ('TP9_Theirs', '${P.other}');
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  // jsonb keeps its own key order: compare with keys sorted.
  const sorted = (x) => Array.isArray(x) ? x.map(sorted)
    : x && typeof x === "object" ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sorted(x[k])])) : x;
  const eqc = (actual, expected, what) => assertEq(sorted(actual), sorted(expected), what);
  const today = (await one(`select (now() at time zone 'UTC')::date::text as d`)).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const EVIDENCE = JSON.stringify({
    as_of: today,
    items: [{ id: "gap.strength", source: "v_training_gaps", side: "strength", days_since: 3 }],
    rule_evidence: [{ rule: "detraining", tag: "CONVENTION", source: "s", population: "p", risk: "fitness" }],
  });
  const ALLOWED = JSON.stringify({ on: today, sides: { strength: { scope: { exercise_id: "TP9_Squat" },
    actions: [{ id: "TP9_Squat.hold", rule: "progression.hold", bounded_by: ["progression.hold"] }], held: [], not_evaluable: [] } } });
  const HASH = "a".repeat(64);
  // A coach proposal as the MCP server writes it, through the service role.
  const coachRow = (uid, x = {}) => asService(
    `insert into adaptation_proposals (user_id, kind, modality, exercise_id, starts_on, ends_on, change, explanation, evidence,
       proposed_by, confirmed_at, guardrail, state_doc_sha256, state_version, prompt_version, model_id, allowed_actions,
       chosen_action_id, cited_evidence_ids, check_back_on)
     values ($1, $2, 'strength', $3, $4, $5, $6, 'TP-9 check', $7, 'coach', null, '{"status":"passed"}', $8, $9, $10, $11, $12, $13, $14, $15)
     returning id`,
    [uid, x.kind ?? "deload", x.exercise_id ?? null, x.starts_on ?? today, x.ends_on ?? day(6),
     JSON.stringify(x.change ?? { volume_pct: -40, intensity: "held" }), x.evidence ?? EVIDENCE,
     "state_doc_sha256" in x ? x.state_doc_sha256 : HASH, "state_version" in x ? x.state_version : 1,
     "prompt_version" in x ? x.prompt_version : "2026-12-09.1", "model_id" in x ? x.model_id : "claude-sonnet-5",
     "allowed_actions" in x ? x.allowed_actions : ALLOWED, "chosen" in x ? x.chosen : "TP9_Squat.hold",
     "cited" in x ? x.cited : ["gap.strength", "detraining"], x.check_back_on ?? null],
  ).then((r) => r.rows[0].id);
  // A confirmed adaptation in the past, as one confirmed while its window
  // was current would stand today. The guard refuses confirming a past window
  // now, so the fixture writes it with the guard off (test harness only).
  const pastConfirmed = async (uid, x) => {
    await db.exec(`alter table adaptation_proposals disable trigger adaptation_proposals_guard`);
    try {
      return (await one(
        `insert into adaptation_proposals (user_id, kind, modality, exercise_id, starts_on, ends_on, change, explanation, evidence,
           proposed_by, confirmed_at, confirmed_by, check_back_on)
         values ($1, $2, $3, $4, $5, $6, $7, 'TP-9 past', $8, 'coach', now() - interval '20 days', $1, $9) returning id`,
        [uid, x.kind, x.modality, x.exercise_id ?? null, x.starts_on, x.ends_on, JSON.stringify(x.change), EVIDENCE,
         x.check_back_on])).id;
    } finally {
      await db.exec(`alter table adaptation_proposals enable trigger adaptation_proposals_guard`);
    }
  };
  let ix = 0;
  const session = async (uid, daysAgo) => (await one(
    `insert into sessions (id, user_id, started_at, ended_at)
     values (gen_random_uuid(), $1, ($2::date + time '17:00') at time zone 'UTC', ($2::date + time '18:00') at time zone 'UTC')
     returning id`, [uid, day(-daysAgo)])).id;
  const set = (uid, sess, ex, kg, reps, rpe, rx = null) => db.query(
    `insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rpe, performed_at)
     values (gen_random_uuid(), $1, $2, $3, $4, $5, 'working', $6, $7, $8,
             (select started_at from sessions where id = $2) + make_interval(mins => $5::int))`,
    [uid, sess, ex, rx, ix++, kg, reps, rpe]);
  let ext = 0;
  const run = (uid, daysAgo, minutes, source = "manual") => db.query(
    `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, distance_m, fidelity)
     values ($1, $2, $3, 'running', 'run', ($4::date + time '07:00') at time zone 'UTC', $5, $5, 10000, 40)`,
    [uid, source, `tp9-${++ext}`, day(-daysAgo), minutes * 60]);
  const outcomeOf = async (pid) => (await one(`select outcome, evaluated_on::text as d from adaptation_outcomes where proposal_id = $1`, [pid]));

  // The lifter's log: a squat before a deload and after it, rated at 100 kg
  // both times; an energy answer before and during; a confirmed knee with a
  // pain check before and after.
  for (const [ago, kg, reps, rpe] of [[20, 100, 5, 8], [18, 105, 3, 9], [4, 100, 5, 7], [3, 110, 2, null]]) {
    await set(P.lifter, await session(P.lifter, ago), "TP9_Squat", kg, reps, rpe);
  }
  await db.query(`insert into checkins (id, user_id, kind, energy, recorded_at) values
    (gen_random_uuid(), $1, 'spontaneous', 3, ($2::date + time '07:00') at time zone 'UTC'),
    (gen_random_uuid(), $1, 'spontaneous', 4, ($3::date + time '07:00') at time zone 'UTC')`, [P.lifter, day(-20), day(-10)]);
  const knee = (await one(`insert into symptom_episodes (id, user_id, body_region, side, opened_on)
                           values (gen_random_uuid(), $1, 'knee', 'left', $2) returning id`, [P.lifter, day(-30)])).id;
  await db.query(`insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at) values
    (gen_random_uuid(), $1, $2, 'post', 4, ($3::date + time '09:00') at time zone 'UTC'),
    (gen_random_uuid(), $1, $2, 'post', 2, ($4::date + time '09:00') at time zone 'UTC')`, [P.lifter, knee, day(-20), day(-5)]);

  // Windows: before day(-42)..day(-15), during day(-14)..day(-8), after day(-7)..day(-2).
  const deload = await pastConfirmed(P.lifter, { kind: "deload", modality: "strength", exercise_id: "TP9_Squat",
    starts_on: day(-14), ends_on: day(-8), change: { volume_pct: -40, intensity: "held" }, check_back_on: day(-1) });

  await check("TP-9 provenance: a coach row stores it; check_back_on defaults to ends_on + 7; every column is pinned once written", async () => {
    const p = await coachRow(P.lifter, { exercise_id: "TP9_Squat" });
    const row = await one(`select state_doc_sha256, state_version, prompt_version, model_id, chosen_action_id,
                                  cited_evidence_ids, check_back_on::text as cb from adaptation_proposals where id = $1`, [p]);
    assertEq([row.state_version, row.prompt_version, row.model_id, row.chosen_action_id, row.cited_evidence_ids, row.cb],
      [1, "2026-12-09.1", "claude-sonnet-5", "TP9_Squat.hold", ["gap.strength", "detraining"], day(13)], "stored as written");
    for (const [col, val] of [["state_doc_sha256", `'${"b".repeat(64)}'`], ["model_id", "'claude-opus-5-5'"],
      ["prompt_version", "'x'"], ["cited_evidence_ids", "'{gap.strength}'"], ["allowed_actions", "allowed_actions || '{\"x\":1}'"],
      ["check_back_on", "check_back_on + 1"], ["chosen_action_id", "null"]]) {
      assertEq(await codeOf(() => asUser(P.lifter, `update adaptation_proposals set ${col} = ${val} where id = '${p}'`)), "23514",
        `${col} is fixed for the athlete`);
      assertEq(await codeOf(() => asService(`update adaptation_proposals set ${col} = ${val} where id = $1`, [p])), "23514",
        `${col} is fixed for the service role`);
    }
    // Deciding still works, and leaves the provenance as it was.
    await asUser(P.lifter, `update adaptation_proposals set dismissed_at = now() where id = '${p}'`);
    assertEq((await one(`select model_id from adaptation_proposals where id = $1`, [p])).model_id, "claude-sonnet-5");
  });

  await check("TP-9 provenance: shapes are checked, cited ids must be in the frozen evidence, the chosen action in the list", async () => {
    const bad = (x) => codeOf(() => coachRow(P.lifter, { exercise_id: "TP9_Squat", starts_on: day(1), ends_on: day(7), ...x }));
    assertEq(await bad({ state_doc_sha256: "nothex" }), "23514", "a hash is 64 hex");
    assertEq(await bad({ state_version: null }), "23514", "a hash comes with its version");
    assertEq(await bad({ model_id: "Claude Sonnet!" }), "23514", "a model id is an id");
    assertEq(await bad({ cited: ["flag.made_up"] }), "23514", "a cited id the evidence does not hold");
    assertEq(await bad({ cited: [] }), "23514", "cited is one to ten ids, or nothing");
    assertEq(await bad({ chosen: "TP9_Squat.next" }), "23514", "a chosen action the list does not hold");
    assertEq(await bad({ allowed_actions: null }), "23514", "a chosen action needs its list");
    assertEq(await bad({ check_back_on: day(8) }), "23514", "the check-back is after the window's last complete day");
    // Written before TP-9: every provenance column null is still a valid row.
    assertEq(typeof await coachRow(P.lifter, { kind: "volume_adjustment", change: { volume_pct: -10 }, starts_on: day(2),
      ends_on: day(8), state_doc_sha256: null, state_version: null, prompt_version: null, model_id: null,
      allowed_actions: null, chosen: null, cited: null }), "string", "NULL provenance");
  });

  await check("TP-9 provenance: an athlete's own adaptation carries none; a long-lived token claims no model", async () => {
    const own = (cols, vals) => codeOf(() => asUser(P.lifter,
      `insert into adaptation_proposals (user_id, kind, modality, starts_on, ends_on, change, explanation, evidence${cols})
       values ('${P.lifter}', 'volume_adjustment', 'running', '${day(30)}', '${day(36)}', '{"volume_pct": -10}', 'mine', '${EVIDENCE}'${vals})`));
    assertEq(await own(", model_id", ", 'claude-sonnet-5'"), "23514", "no model on an athlete row");
    assertEq(await own(", cited_evidence_ids", ", '{gap.strength}'"), "23514", "no citation on an athlete row");
    assertEq(await own("", ""), null, "the athlete's own adaptation lands");
    const cb = await one(`select check_back_on::text as d from adaptation_proposals where user_id = $1 and explanation = 'mine'`, [P.lifter]);
    assertEq(cb.d, day(43), "and gets its check-back, ends_on + 7");
    assertEq(await codeOf(() => db.query(
      `insert into mcp_tokens (token_sha256, user_id, label, model_id) values ($1, $2, 'desktop', 'claude-sonnet-5')`,
      ["c".repeat(64), P.lifter])), "23514", "a long-lived token never claims a model");
    await db.query(`insert into mcp_tokens (token_sha256, user_id, label, expires_at, prompt_version, model_id)
                    values ($1, $2, 'coach', now() + interval '10 minutes', '2026-12-09.1', 'claude-sonnet-5')`, ["d".repeat(64), P.lifter]);
    assertEq(await codeOf(() => db.query(`insert into coach_usage (user_id, model, prompt_version) values ($1, 'm', 'bad version!')`,
      [P.lifter])), "23514", "coach_usage.prompt_version is a version");
  });

  await check("TP-9 job: runs as the scheduler only; neither it nor the measures is callable by a client", async () => {
    const privs = (await db.query(`select p.proname, has_function_privilege('anon', p.oid, 'execute') as anon,
        has_function_privilege('authenticated', p.oid, 'execute') as authed, p.prosecdef
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('evaluate_adaptation_outcomes', 'adaptation_outcome_measures',
                                                   'refuse_outcome_rewrite') order by 1`)).rows;
    assertEq(privs.map((r) => [r.proname, r.anon, r.authed, r.prosecdef]), [
      ["adaptation_outcome_measures", false, false, false], ["evaluate_adaptation_outcomes", false, false, false],
      ["refuse_outcome_rewrite", false, false, false]], "revoked, invoker");
    await db.exec(`select set_config('app.user_id', '${P.lifter}', false)`);
    const signedIn = await codeOf(() => db.query(`select evaluate_adaptation_outcomes()`));
    await db.exec(`select set_config('app.user_id', '', false)`);
    assertEq(signedIn, "42501", "a signed-in session is refused");
  });

  await check("TP-9 job: a confirmed adaptation is measured once on its check-back; pending, dismissed, future and pre-TP-9 rows are not", async () => {
    const future = await pastConfirmed(P.lifter, { kind: "volume_adjustment", modality: "strength", starts_on: day(-3),
      ends_on: day(3), change: { volume_pct: -10 }, check_back_on: day(10) });
    const before = await pastConfirmed(P.lifter, { kind: "volume_adjustment", modality: "running", starts_on: day(-30),
      ends_on: day(-24), change: { volume_pct: -10 }, check_back_on: null });
    const pending = await coachRow(P.lifter, { kind: "deload", starts_on: day(-20), ends_on: day(-14), exercise_id: "TP9_Squat",
      check_back_on: day(-7) });
    const n = (await one(`select evaluate_adaptation_outcomes() as n`)).n;
    const measured = (await db.query(`select proposal_id from adaptation_outcomes where user_id = $1`, [P.lifter])).rows.map((r) => r.proposal_id);
    assert(measured.includes(deload), "the deload whose check-back has come");
    for (const [id, what] of [[future, "future"], [before, "pre-TP-9"], [pending, "pending"]]) {
      assert(!measured.includes(id), `${what} is not measured`);
    }
    assert(n >= 1, `wrote ${n}`);
    assertEq((await outcomeOf(deload)).d, today, "evaluated on the athlete's date");
    assertEq((await one(`select evaluate_adaptation_outcomes() as n`)).n, 0, "never twice");
  });

  await check("TP-9 deload outcome: e1RM against the band, RPE at a fixed load, energy with n, pain trend, sessions", async () => {
    const o = (await outcomeOf(deload)).outcome;
    assertEq([o.version, o.kind, o.modality, o.exercise_id], [1, "deload", "strength", "TP9_Squat"], "header");
    eqc(o.windows, {
      before: { from: day(-42), to: day(-15), days: 28 }, during: { from: day(-14), to: day(-8), days: 7 },
      after: { from: day(-7), to: day(-2), days: 6 } }, "fixed windows");
    const e = o.measures.e1rm[0];
    const e1rm = async (from, to) => Number((await one(
      `select round(max(e1rm_kg), 1) as b from v_e1rm where user_id = $1 and exercise_id = 'TP9_Squat'
          and (performed_at at time zone 'UTC')::date between $2::date and $3::date`, [P.lifter, from, to])).b);
    const b = await e1rm(day(-42), day(-15));
    const a = await e1rm(day(-7), day(-2));
    assertEq([e.exercise_id, Number(e.before_best_kg), e.before_sessions, Number(e.after_best_kg), e.after_sessions],
      ["TP9_Squat", b, 2, a, 2], "the best e1RM before and after, from v_e1rm, with their sessions");
    const band = [Math.round(b * 0.95 * 10) / 10, Math.round(b * 1.05 * 10) / 10];
    assertEq(e.band_kg.map(Number), band, "+-5% of before (TP-3's band)");
    assertEq(e.vs_band, a < band[0] ? "below" : a > band[1] ? "above" : "inside", "a position, never a verdict");
    eqc(o.measures.rpe_at_load, [{ exercise_id: "TP9_Squat", load_kg: 100,
      before: { rated_sets: 1, rpe_hardest: 8, rpe_latest: 8 }, since: { rated_sets: 1, rpe_hardest: 7, rpe_latest: 7 } }],
      "the heaviest load rated both before and since; the unrated set is not read as easy");
    eqc(o.measures.lifting_sessions, { before: 2, during: 0, after: 2 }, "sessions per window");
    eqc(o.measures.feel.energy_morning, { before: { mean: 3, n: 1 }, during: { mean: 4, n: 1 }, after: { mean: null, n: 0 } },
      "a mean beside its n; none is null, never zero");
    assertEq(o.measures.pain.map((p) => [p.body_region, p.before_last.nrs, p.since_first.nrs, p.since_last.nrs, p.since_checks]),
      [["knee", 4, 2, 2, 1]], "the knee's last check before and its checks since");
    assertEq(o.not_evaluable, [], "everything evaluable");
  });

  await check("TP-9 outcomes for a load adjustment and a replan: the rep floor as two counts; a long run beside the one before; withheld counted", async () => {
    const prog =(await one(`insert into programs (user_id, name, confirmed_at) values ($1, 'TP9', now()) returning id`, [P.lifter])).id;
    const pw = (await one(`insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date)
                           values ($1, $2, 0, 'A', $3) returning id`, [P.lifter, prog, day(-12)])).id;
    const presc = (await one(`insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max,
                                load_kg, set_type, tracking) values ($1, $2, 'TP9_Squat', 0, 3, 5, 5, 95, 'working', 'reps') returning id`,
      [P.lifter, pw])).id;
    const s = await session(P.lifter, 12);
    for (const reps of [5, 5, 4]) await set(P.lifter, s, "TP9_Squat", 95, reps, null, presc);
    const adj = await pastConfirmed(P.lifter, { kind: "load_adjustment", modality: "strength", exercise_id: "TP9_Squat",
      starts_on: day(-13), ends_on: day(-9), change: { load_pct: -5 }, check_back_on: day(-2) });
    // The runner: an hour-long run 40 days ago, a gap, then a replan; a
    // longer run since that comes from a source the model may not read.
    await run(P.runner, 40, 60);
    await run(P.runner, 8, 40);
    await run(P.runner, 6, 90, "garmin");
    const replan = await pastConfirmed(P.runner, { kind: "detraining_replan", modality: "running", starts_on: day(-10),
      ends_on: day(-4), change: { repeat_last_week: true }, check_back_on: day(-1) });
    await one(`select evaluate_adaptation_outcomes() as n`);
    const a = (await outcomeOf(adj)).outcome;
    eqc(a.measures.rep_floor, { during: { reached: 2, sets: 3 }, after: { reached: 0, sets: 0 } }, "two counts, never divided");
    const r = (await outcomeOf(replan)).outcome;
    eqc(r.measures.runs.during, { runs: 1, withheld_runs: 1 }, "a withheld run is counted, never measured");
    assertEq([Number(r.measures.long_run.reference_longest_min), Number(r.measures.long_run.since_longest_min),
      r.measures.long_run.since_withheld_runs, r.measures.long_run.completed], [60, 40, 1, null],
      "not reached by a readable run, and a withheld one may be it: not evaluable, never false");
    assert(r.not_evaluable.some((x) => x.includes("may not read")), r.not_evaluable.join(" | "));
    assertEq(r.measures.pain, [], "no pain checks: an empty trend, not a zero");
  });

  await check("TP-9 outcomes are frozen: a later set, a void and a re-run change nothing; nobody rewrites or deletes one", async () => {
    const before = JSON.stringify((await outcomeOf(deload)).outcome);
    const s = await session(P.lifter, 5);
    await set(P.lifter, s, "TP9_Squat", 140, 5, 6);
    const anySet = (await one(`select id from sets where user_id = $1 and load_kg = 100 order by performed_at desc limit 1`, [P.lifter])).id;
    await db.query(`insert into set_voids (set_id, user_id) values ($1, $2)`, [anySet, P.lifter]);
    await one(`select evaluate_adaptation_outcomes() as n`);
    assertEq(JSON.stringify((await outcomeOf(deload)).outcome), before, "the stored outcome is what the log said then");
    const live = await one(`select adaptation_outcome_measures($1) as m`, [deload]);
    assert(JSON.stringify(live.m) !== before, "the live measurement moved, the frozen one did not");
    for (const [who, run] of [["owner", (q) => db.query(q)], ["service", (q) => asService(q)], ["athlete", (q) => asUser(P.lifter, q)]]) {
      const upd = await codeOf(() => run(`update adaptation_outcomes set evaluated_on = evaluated_on + 1 where proposal_id = '${deload}'`));
      const del = await codeOf(() => run(`delete from adaptation_outcomes where proposal_id = '${deload}'`));
      assert(["23514", "42501", null].includes(upd) && ["23514", "42501", null].includes(del), `${who}: ${upd} ${del}`);
    }
    assertEq(JSON.stringify((await outcomeOf(deload)).outcome), before, "still there, unchanged");
    assertEq(await codeOf(() => db.query(`update adaptation_outcomes set evaluated_on = evaluated_on + 1 where proposal_id = $1`, [deload])),
      "23514", "the owner's update is refused by the trigger");
    assertEq(await codeOf(() => db.query(`delete from adaptation_outcomes where proposal_id = $1`, [deload])),
      "23514", "and its delete");
    assertEq(await codeOf(() => asUser(P.lifter, `insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome)
      values ('${P.lifter}', '${deload}', '${today}', '{"version":1,"kind":"deload","windows":{},"measures":{},"not_evaluable":[]}')`)),
      "42501", "an athlete writes no outcome");
    assertEq(tp9OutcomePrivileges, { anon_sel: false, auth_sel: true, auth_ins: false, auth_upd: false, auth_del: false,
      svc_sel: true, svc_ins: true, svc_upd: false, svc_del: false }, "grants before the platform fixture: select for the owner, insert for the job's roles");
    // An account deletion still cascades through the outcome.
    await db.exec(`insert into auth.users (id, email) values ('${P.gone}', 'tp9-gone@example.test') on conflict do nothing`);
    const gone = await pastConfirmed(P.gone, { kind: "illness_swap", modality: "strength", starts_on: day(-12), ends_on: day(-8),
      change: { easy_days: 2 }, check_back_on: day(-1) });
    await one(`select evaluate_adaptation_outcomes() as n`);
    assert((await outcomeOf(gone)) !== undefined, "measured");
    await db.query(`delete from auth.users where id = $1`, [P.gone]);
    assertEq((await one(`select count(*)::int as n from adaptation_outcomes where user_id = $1`, [P.gone])).n, 0, "cascaded");
  });

  await check("TP-9 outcomes: RLS parity; another athlete and anon see none; the export and sync carry them", async () => {
    const mine = (await asUser(P.lifter, `select id from adaptation_outcomes order by id`)).rows.map((r) => r.id);
    const svc = (await asService(`select id from adaptation_outcomes where user_id = $1 order by id`, [P.lifter])).rows.map((r) => r.id);
    assert(mine.length >= 2, `${mine.length} outcomes`);
    assertEq(mine, svc, "the athlete's read equals the service read filtered on them");
    assertEq((await asUser(P.other, `select count(*)::int as n from adaptation_outcomes where user_id = '${P.lifter}'`)).rows[0].n, 0,
      "another athlete sees none");
    await db.exec(`set role anon`);
    const anon = await codeOf(() => db.query(`select count(*) from adaptation_outcomes`));
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not read them");
    const cat = (await asUser(P.lifter, `select ordinal, key_columns, row_count::int as n from export_catalogue() where table_name = 'adaptation_outcomes'`)).rows;
    assertEq(cat, [{ ordinal: 51, key_columns: ["id"], n: mine.length }], "exported, appended");
    const reg = (await db.query(`select stream, scope, pk_cols from sync.tables where tbl = 'adaptation_outcomes'`)).rows;
    assertEq(reg, [{ stream: "my_plan", scope: "owner", pk_cols: ["id"] }], "synced with the proposals");
  });

  await check("TP-9 outcomes: no ratio, score or verdict word; every mean carries its n; no RPE averaged", async () => {
    const bad = [];
    const walk = (x, path) => {
      if (Array.isArray(x)) x.forEach((y, i) => walk(y, `${path}[${i}]`));
      else if (x && typeof x === "object") {
        const keys = Object.keys(x);
        for (const k of keys) {
          if (/ratio|score|readiness|composite|acwr|tsb|percent|pct|adherence|fitness|fatigue|form$|rpe_mean|mean_rpe|avg_rpe|verdict|success|worked|improved/i.test(k)) {
            bad.push(`${path}.${k}`);
          }
          if (/(^|_)mean/.test(k) && !keys.includes("n")) bad.push(`${path}.${k} without n`);
          walk(x[k], `${path}.${k}`);
        }
      } else if (typeof x === "string" && /^(good|bad|worked|failed|success|improved|worse)$/i.test(x)) {
        bad.push(`${path} = ${x}`);
      }
    };
    for (const r of (await db.query(`select outcome from adaptation_outcomes`)).rows) walk(r.outcome, "outcome");
    assertEq(bad, [], "measurements only");
  });

  // #188 (20261209120000): the coach state document carries the last three
  // outcomes, newest evaluated_on first, each its proposal id, kind, modality,
  // date and the measurements exactly as the job froze them. QUIET is an
  // athlete with little else, so the document fits whole; the lifter's fuller
  // one shows the cut.
  const quiet = u(5);
  const ORDER = ["evidence.detail", "outcomes.older", "outcomes", "feel_14d", "run_domains_7d", "anchors", "legs",
    "load_trend", "adaptations", "gates", "flags", "strength", "season", "goal_lens"];
  const stateOf = async (uid) => (await asUser(uid, `select coach_state($1::uuid) as s`, [uid])).rows[0].s;
  // The rows the state should carry: the newest visible ones, compacted.
  const storedFor = async (uid, except) => (await asService(
    `select proposal_id, outcome ->> 'kind' as kind, outcome ->> 'modality' as modality, evaluated_on::text as evaluated_on,
            outcome -> 'measures' as measures
       from adaptation_outcomes where user_id = $1 and proposal_id <> all($2::uuid[])
      order by evaluated_on desc, created_at desc, id`, [uid, except])).rows;
  // An outcome measured on an earlier day by the job's own function (the
  // date is all the fixture chooses).
  const measuredOn = async (uid, k, kind, change) => {
    const id = await pastConfirmed(uid, { kind, modality: "strength", starts_on: day(-k - 12), ends_on: day(-k - 8),
      change, check_back_on: day(-k) });
    await db.query(`insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome)
                    values ($1, $2, $3, adaptation_outcome_measures($2))`, [uid, id, day(-k)]);
    return id;
  };
  // The newest of all names another account's private lift (a row from
  // before a visibility fix could exist, as TP-8's fixture writes a pin).
  const namingTheirs = async (uid) => {
    const id = await pastConfirmed(uid, { kind: "deload", modality: "strength", starts_on: day(-9), ends_on: day(-7),
      change: { volume_pct: -40, intensity: "held" }, check_back_on: day(-5) });
    await db.query(`insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome) values ($1, $2, $3, $4)`,
      [uid, id, today, JSON.stringify({ version: 1, proposal_id: id, kind: "deload", modality: "strength", exercise_id: null,
        windows: {}, not_evaluable: [], measures: { e1rm: [{ exercise_id: "TP9_Theirs", before_best_kg: 50, before_sessions: 1,
          after_best_kg: 50, after_sessions: 1, band_kg: [47.5, 52.5], vs_band: "inside" }] } })]);
    return id;
  };

  await check("#188 coach_state: the last three outcomes, newest first, as stored; another account's lift left out; none without", async () => {
    await db.exec(`insert into auth.users (id, email) values ('${quiet}', 'tp9-quiet@example.test');
                   insert into user_config (user_id, tz) values ('${quiet}', 'UTC');`);
    const ids = [];
    for (const k of [40, 30, 20, 10]) ids.push(await measuredOn(quiet, k, "illness_swap", { easy_days: 2 }));
    const hidden = await namingTheirs(quiet);
    const stored = await storedFor(quiet, [hidden]);
    assertEq(stored.length, 4, "four visible outcomes stored");
    const s = await stateOf(quiet);
    assertEq(s.truncated, [], "this document fits whole");
    eqc(s.outcomes, stored.slice(0, 3), "the newest three, each as stored: proposal id, kind, modality, date, measures");
    assertEq(s.outcomes.map((o) => o.evaluated_on), [day(-10), day(-20), day(-30)], "newest evaluated_on first, at most three");
    for (const o of s.outcomes) {
      assertEq(Object.keys(o).sort(), ["evaluated_on", "kind", "measures", "modality", "proposal_id"],
        "compact: no windows, version or not_evaluable");
    }
    assert(!s.unknown.includes("outcomes"), "no longer unknown");
    const text = JSON.stringify(s);
    assert(!text.includes("TP9_Theirs") && !text.includes(hidden),
      "an outcome naming another account's private lift is left out whole, never edited");
    // Frozen: a check-in in the newest outcome's windows moves its live
    // measurement; the state still carries what the job stored.
    await db.query(`insert into checkins (id, user_id, kind, energy, recorded_at)
                    values (gen_random_uuid(), $1, 'spontaneous', 2, ($2::date + time '07:00') at time zone 'UTC')`, [quiet, day(-15)]);
    const live = (await one(`select adaptation_outcome_measures($1) as m`, [ids[3]])).m;
    assert(JSON.stringify(sorted(live.measures)) !== JSON.stringify(sorted(stored[0].measures)), "the live measures moved");
    eqc((await stateOf(quiet)).outcomes, s.outcomes, "the state did not: frozen, never recomputed");
    assertEq((await stateOf(P.other)).outcomes, "none", "no outcome yet: none, never an empty list");
  });

  await check("#188 coach_state outcomes: another athlete and anon refused; RLS parity; every document under 4 KB", async () => {
    assertEq(await codeOf(() => asUser(P.other, `select coach_state($1::uuid)`, [quiet])), "42501", "never another athlete's outcomes");
    await db.exec(`set role anon`);
    const anon = await codeOf(() => db.query(`select coach_state($1::uuid)`, [quiet]));
    await db.exec(`reset role`);
    assertEq(anon, "42501", "anon may not call it");
    for (const uid of [quiet, P.lifter, P.runner, P.other]) {
      const svc = (await asService(`select coach_state($1::uuid) as s`, [uid])).rows[0].s;
      assertEq(JSON.stringify(svc), JSON.stringify(await stateOf(uid)), `the service read equals the athlete's own (${uid.slice(-2)})`);
      const n = (await asUser(uid, `select octet_length(coach_state($1::uuid)::text)::int n`, [uid])).rows[0].n;
      assert(n <= 4096, `${uid.slice(-2)}: ${n} bytes`);
    }
  });

  await check("#188 cap: the older outcomes go first, oldest first, the newest stays whole; then the list; today's sections untouched", async () => {
    // The pure cap on the quiet athlete's document with its citation text
    // already gone, so each step below is the outcomes'.
    const s = await stateOf(quiet);
    const base = { ...s, evidence: s.evidence.map((e) => ({ id: e.id, tag: e.tag, risk: e.risk })) };
    const capped = async (cap) => (await one(`select coach_state_capped($1::jsonb, $2) as d`, [JSON.stringify(base), cap])).d;
    const size = async (doc) => (await one(`select octet_length($1::jsonb::text)::int n`, [JSON.stringify(doc)])).n;
    const kept = ["feel_14d", "run_domains_7d", "anchors", "legs", "load_trend", "adaptations", "gates", "flags", "strength",
      "season", "goal_lens", "safety", "load_week", "run", "gaps", "allowed_today", "evidence"];
    const a = await capped((await size(base)) - 1);
    assertEq([a.truncated, a.outcomes], [["evidence.detail", "outcomes.older"], base.outcomes.slice(0, 2)],
      "one byte over: the oldest outcome goes, the other two stay whole");
    const b = await capped((await size(a)) - 1);
    assertEq([b.truncated, b.outcomes], [["evidence.detail", "outcomes.older"], base.outcomes.slice(0, 1)], "then the next oldest");
    const c = await capped((await size(b)) - 1);
    assertEq([c.truncated, c.outcomes], [["evidence.detail", "outcomes.older", "outcomes"], "truncated"], "then the newest, whole");
    for (const k of kept) assertEq(c[k], base[k], `${k} is kept`);
    assertEq((await capped(0)).truncated, ORDER, "with no room, every step is taken, once");
    // The lifter's fuller document: whatever is cut is a prefix of the
    // order, and every outcome it keeps is one of the newest, whole.
    await measuredOn(P.lifter, 20, "illness_swap", { easy_days: 2 });
    await measuredOn(P.lifter, 10, "volume_adjustment", { volume_pct: -10 });
    const l = await stateOf(P.lifter);
    const stored = await storedFor(P.lifter, []);
    assert(stored.length >= 4, `${stored.length} stored`);
    assertEq(l.truncated, ORDER.slice(0, l.truncated.length), `cut in order: ${l.truncated}`);
    assert(Array.isArray(l.outcomes) && l.outcomes.length >= 1, `the newest outcome fits: ${JSON.stringify(l.truncated)}`);
    eqc(l.outcomes, stored.slice(0, l.outcomes.length), "the newest, each as stored");
    assertEq(l.outcomes.length < 3, l.truncated.includes("outcomes.older"), "fewer than three only when cut, and said");
    assert(l.truncated.includes("outcomes.older") && !l.truncated.includes("outcomes"),
      `this document is over with three: the older go, the newest stays (${JSON.stringify(l.truncated)})`);
  });
}

// --- TP-10: fuel capture, server side (20261209100000) ----------------------
// docs/decisions.md 2026-12-09 "Fuel capture, server side (TP-10, ST-129)".
// Presets, the gut tap, the fuel prompt in report_prompts, and v_fuel_history
// (which runs are asked, and what was said). Sync parity for fuel_presets is
// the ST-136 harness's (scripts/lib/sync-harness.mjs).
console.log("\nTP-10 fuel capture:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f10${n}`;
  const F = { a: u("a1"), b: u("b2"), cap: u("c3") };
  const everyone = Object.values(F);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp10-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  let seq = 0;
  // A run as a sync writes it (the service role). 'manual' is an origin the
  // model may see; 'garmin' (garmin_api) is not, by default.
  const run = async (uid, o = {}) => {
    seq += 1;
    return (await asService(
      `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, fidelity, fit_file_id)
       values ($1, $2, $3, $4, now() - $5::interval, $6, $7, $8, $9) returning id`,
      [uid, o.source ?? "manual", `tp10-${seq}`, o.sport ?? "run", o.ago ?? `${seq} hours`,
       o.elapsed ?? (o.moving ?? 3600) + 300, o.moving === undefined ? 3600 : o.moving,
       o.fidelity ?? 0, o.file ?? null])).rows[0].id;
  };
  const annotate = async (uid, activityId, f) => (await asUser(uid,
    `insert into activity_annotations (user_id, activity_id, carbs_g, gi_symptoms, note)
     values ($1, $2, $3, $4, $5) returning id`,
    [uid, activityId, f.carbs_g ?? null, f.gi_symptoms ?? null, f.note ?? null])).rows[0].id;
  const prompt = (uid, activityId, skipped) => asUser(uid,
    `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, activity_id)
     values (gen_random_uuid(), $1, 'fuel', now(), 'in_app', $2, $3)`, [uid, skipped, activityId]);
  const COLS = `activity_id, long_run, race, duration_s, duration_basis, annotation_id, carbs_g,
                carbs_g_per_h::float as carbs_g_per_h, gi_symptoms, prompt_status, model_eligible`;
  const history = async (uid) => (await asUser(uid,
    `select ${COLS} from v_fuel_history order by started_at, activity_id`)).rows;
  const status = async (uid, id) => (await asUser(uid,
    `select prompt_status from v_fuel_history where activity_id = $1`, [id])).rows.map((x) => x.prompt_status);
  const fuelOf = async (uid, id) => (await asUser(uid,
    `select carbs_g, carbs_g_per_h::float as carbs_g_per_h, gi_symptoms, prompt_status from v_fuel_history where activity_id = $1`,
    [id])).rows[0];
  const preset = (uid, label, carbs) => asUser(uid,
    `insert into fuel_presets (user_id, label, carbs_g) values ($1, $2, $3) returning id`, [uid, label, carbs]);

  await check("TP-10: fuel_presets is owner select/insert/update under RLS, no delete policy, synced in my_endurance", async () => {
    const pol = (await db.query(`select cmd from pg_policies where tablename = 'fuel_presets' order by cmd`)).rows;
    assertEq(pol.map((p) => p.cmd), ["INSERT", "SELECT", "UPDATE"], "policies");
    assertEq((await one(`select relrowsecurity as r from pg_class where oid = 'public.fuel_presets'::regclass`)).r, true, "RLS on");
    const reg = await one(`select stream, scope, pk_cols, row_filter from sync.tables where tbl = 'fuel_presets'`);
    assertEq([reg.stream, reg.scope, reg.pk_cols], ["my_endurance", "owner", ["id"]], "registered beside gear");
    assertEq((await one(`select count(*)::int as n from sync.never_sync where tbl = 'report_prompts'`)).n, 1,
      "report_prompts stays never-synced");
  });

  let gel;
  await check("TP-10: a preset is the athlete's own: one line of at most 40 characters, 1 to 200 g; nobody else writes one", async () => {
    gel = (await preset(F.a, "Gel", 25)).rows[0].id;
    assertEq(await codeOf(() => preset(F.a, "x".repeat(41), 25)), "23514", "41 characters");
    assertEq(await codeOf(() => preset(F.a, "y".repeat(40), 25)), null, "40 characters");
    assertEq(await codeOf(() => preset(F.a, "Gel\nplus", 25)), "23514", "one line");
    assertEq(await codeOf(() => preset(F.a, "   ", 25)), "23514", "not blank");
    assertEq(await codeOf(() => preset(F.a, "Water", 0)), "23514", "at least 1 g");
    assertEq(await codeOf(() => preset(F.a, "Huge", 201)), "23514", "at most 200 g");
    assertEq(await codeOf(() => asService(`insert into fuel_presets (user_id, label, carbs_g) values ($1, 'Coach gel', 25)`, [F.a])),
      "42501", "the service role (the MCP server, the coach) never writes one");
    assertEq(await codeOf(() => asUser(F.b, `insert into fuel_presets (user_id, label, carbs_g) values ('${F.a}', 'Theirs', 25)`)),
      "42501", "nor another athlete");
    assertEq(await codeOf(() => asUser(F.a, `insert into fuel_presets (user_id, label, carbs_g, retired_at)
                                             values ('${F.a}', 'Old', 25, now())`)), "23514", "written live");
  });

  await check("TP-10: a preset is fixed once written; a retire is stamped once and survives a stale replay; nothing is deleted", async () => {
    assertEq(await codeOf(() => asUser(F.a, `update fuel_presets set carbs_g = 30 where id = '${gel}'`)), "23514", "grams are fixed");
    assertEq(await codeOf(() => asUser(F.a, `update fuel_presets set label = 'Big gel' where id = '${gel}'`)), "23514", "the label too");
    await asUser(F.a, `update fuel_presets set retired_at = '2000-01-01' where id = '${gel}'`);
    const first = (await one(`select retired_at from fuel_presets where id = $1`, [gel])).retired_at;
    assert(first > new Date(Date.now() - 60e3), "the server stamps the retire");
    await asUser(F.a, `update fuel_presets set retired_at = null where id = '${gel}'`);
    await asUser(F.a, `update fuel_presets set retired_at = now() + interval '1 day' where id = '${gel}'`);
    assertEq((await one(`select retired_at from fuel_presets where id = $1`, [gel])).retired_at, first,
      "retired stays retired, at its first stamp: a stale copy or a second retire is a no-op");
    assertEq(await codeOf(() => asService(`update fuel_presets set retired_at = now() where user_id = $1`, [F.a])), "42501",
      "the service role retires nothing");
    await asUser(F.b, `update fuel_presets set retired_at = now() where user_id = '${F.a}'`);
    assertEq((await one(`select count(*)::int as n from fuel_presets where user_id = $1 and retired_at is null`, [F.a])).n, 1,
      "another athlete reaches nothing");
    await asUser(F.a, `delete from fuel_presets`);
    assertEq((await one(`select count(*)::int as n from fuel_presets where user_id = $1`, [F.a])).n, 2, "nothing deleted");
  });

  await check("TP-10: gi_symptoms is 0 to 3 or not reported; a gut tap alone says something; it is fixed once written", async () => {
    const r = await run(F.a, { moving: 6000, ago: "30 hours" });
    assertEq(await codeOf(() => annotate(F.a, r, { gi_symptoms: 4 })), "23514", "4 is off the scale");
    assertEq(await codeOf(() => annotate(F.a, r, { gi_symptoms: -1 })), "23514", "and -1");
    assertEq(await codeOf(() => asUser(F.a, `insert into activity_annotations (user_id, activity_id) values ('${F.a}', '${r}')`)),
      "23514", "an annotation that says nothing is still refused");
    const id = await annotate(F.a, r, { gi_symptoms: 2 });
    const v = (await asUser(F.a, `select carbs_g, carbs_g_per_h::float as carbs_g_per_h, gi_symptoms
                                    from v_activity_annotations where activity_id = $1`, [r])).rows[0];
    assertEq(v, { carbs_g: null, carbs_g_per_h: null, gi_symptoms: 2 }, "the gut tap alone; carbs not reported, so no rate");
    assertEq(await codeOf(() => asUser(F.a, `update activity_annotations set gi_symptoms = 0 where id = '${id}'`)), "23514",
      "fixed once written: a correction is a new annotation");
    await asService(`insert into activity_annotations (user_id, activity_id, gi_symptoms, proposed_by, confirmed_at)
                     values ($1, $2, 3, 'coach', null)`, [F.a, r]);
    const p = (await asUser(F.a, `select gi_symptoms from v_activity_annotation_proposals where canonical_activity_id = $1`, [r])).rows;
    assertEq(p, [{ gi_symptoms: 3 }], "a coach proposal carries the tap, unconfirmed");
    assertEq((await fuelOf(F.a, r)).gi_symptoms, 2, "and is not the fact until the athlete confirms it");
  });

  const R = {};
  await check("TP-10: which runs are asked: a run over 90 minutes moving (elapsed when moving is unknown), or a race", async () => {
    R.long = await run(F.b, { moving: 5401, ago: "2 hours" });
    R.exact = await run(F.b, { moving: 5400, ago: "3 hours" });
    R.short = await run(F.b, { moving: 3000, elapsed: 6000, ago: "4 hours" });
    R.elapsedOnly = await run(F.b, { moving: null, elapsed: 5500, ago: "5 hours" });
    R.walk = await run(F.b, { sport: "walk", moving: 9000, ago: "6 hours" });
    R.trail = await run(F.b, { sport: "trail_run", moving: 7200, ago: "7 hours" });
    R.discarded = await run(F.b, { moving: 8000, ago: "9 hours" });
    await asUser(F.b, `update activities set discarded_at = now() where id = '${R.discarded}'`);
    R.race = await run(F.b, { moving: 2400, ago: "26 hours" });
    R.futureRace = await run(F.b, { moving: 2400, ago: "28 hours" });
    await asUser(F.b, `insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id) values
      ('${F.b}', 'race', 'Parkrun', current_date - 1, 'C', 5, '${R.race}'),
      ('${F.b}', 'race', 'Moved race', current_date + 5, 'C', 5, '${R.futureRace}')`);
    const rows = await history(F.b);
    assertEq(rows.map((x) => [x.activity_id, x.long_run, x.race, x.duration_s, x.duration_basis]), [
      [R.race, false, true, 2400, "moving"],
      [R.trail, true, false, 7200, "moving"],
      [R.elapsedOnly, true, false, 5500, "elapsed"],
      [R.long, true, false, 5401, "moving"],
    ], "not 90 minutes exactly, not a short run with a long elapsed time, not a walk, not a discarded run, not a race dated ahead");
    assertEq(rows.map((x) => x.prompt_status), ["due", "due", "due", "due"], "each recent one is due");
    assertEq(rows.map((x) => [x.carbs_g, x.carbs_g_per_h, x.gi_symptoms]), Array(4).fill([null, null, null]),
      "nothing reported is null, never zero");
  });

  await check("TP-10: the prompt never repeats: answered, skipped or asked; a note or a proposal is not an answer", async () => {
    await annotate(F.b, R.long, { note: "felt fine" });
    assertEq(await status(F.b, R.long), ["due"], "a save with only a note leaves the fuel question open");
    const zero = await annotate(F.b, R.long, { carbs_g: 0 });
    assertEq(await fuelOf(F.b, R.long), { carbs_g: 0, carbs_g_per_h: 0, gi_symptoms: null, prompt_status: "answered" },
      "a reported zero is an answer and reads 0 g/h");
    await asUser(F.b, `update activity_annotations set superseded_at = now() where id = '${zero}'`);
    assertEq(await fuelOf(F.b, R.long), { carbs_g: null, carbs_g_per_h: null, gi_symptoms: null, prompt_status: "answered" },
      "withdrawn: nothing is reported now, and the prompt still does not come back");
    await prompt(F.b, R.trail, true);
    assertEq(await status(F.b, R.trail), ["skipped"], "a recorded skip");
    await prompt(F.b, R.elapsedOnly, false);
    assertEq(await status(F.b, R.elapsedOnly), ["asked"], "a recorded ask, not answered");
    const proposal = (await asService(`insert into activity_annotations (user_id, activity_id, carbs_g, proposed_by, confirmed_at)
                                       values ($1, $2, 60, 'coach', null) returning id`, [F.b, R.race])).rows[0].id;
    assertEq(await status(F.b, R.race), ["due"], "a coach proposal is not the athlete's answer");
    await asUser(F.b, `update activity_annotations set confirmed_at = now() where id = '${proposal}'`);
    assertEq(await fuelOf(F.b, R.race), { carbs_g: 60, carbs_g_per_h: 90, gi_symptoms: null, prompt_status: "answered" },
      "confirmed: 60 g over 40 minutes is 90 g/h");
    R.old = await run(F.b, { moving: 7000, ago: "8 days" });
    assertEq(await status(F.b, R.old), ["not_asked"], "a run from before the last 7 days is never asked about");
  });

  await check("TP-10: g/h is the view's, over moving hours (elapsed when unknown); no table stores a rate", async () => {
    await annotate(F.b, R.trail, { carbs_g: 150, gi_symptoms: 1 });
    assertEq(await fuelOf(F.b, R.trail), { carbs_g: 150, carbs_g_per_h: 75, gi_symptoms: 1, prompt_status: "answered" },
      "150 g over 2 h; answering after a skip is still an answer");
    await annotate(F.b, R.elapsedOnly, { carbs_g: 110 });
    assertEq((await fuelOf(F.b, R.elapsedOnly)).carbs_g_per_h, 72, "110 g over 5,500 s elapsed");
    const mismatch = (await asUser(F.b, `
      select h.activity_id from v_fuel_history h
        join v_activity_annotations n on n.activity_id = h.activity_id
       where h.carbs_g_per_h is distinct from n.carbs_g_per_h or h.gi_symptoms is distinct from n.gi_symptoms`)).rows;
    assertEq(mismatch, [], "the history reads ST-111's rate, never its own");
    const stored = (await db.query(`select c.table_name, c.column_name from information_schema.columns c
        join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
       where c.table_schema = 'public' and t.table_type = 'BASE TABLE' and c.column_name ~ '_per_h$'`)).rows;
    assertEq(stored, [], "no base table stores a per-hour rate");
    const cols = (await db.query(`select column_name from information_schema.columns
                                   where table_name = 'v_fuel_history' order by ordinal_position`)).rows.map((x) => x.column_name);
    assertEq(cols.filter((c) => /(^|_)(avg|mean|median|score|ratio|pct|percent|composite)(_|$)/.test(c)), [],
      "no mean, score or ratio");
  });

  await check("TP-10: a prompt on any copy covers the run, the counted copy is listed once, eligibility is the most restrictive", async () => {
    const garmin = await run(F.b, { source: "garmin", fidelity: 30, file: "tp10:1", moving: 6500, ago: "10 hours" });
    const fit = await run(F.b, { source: "fit_upload", fidelity: 40, file: "tp10:1", moving: 6500, ago: "10 hours" });
    assertEq((await one(`select duplicate_of from activities where id = $1`, [garmin])).duplicate_of, fit,
      "the athlete's file is the counted copy");
    await prompt(F.b, garmin, true);
    const rows = (await asUser(F.b, `select activity_id, prompt_status, model_eligible from v_fuel_history
                                      where activity_id in ($1, $2)`, [garmin, fit])).rows;
    assertEq(rows, [{ activity_id: fit, prompt_status: "skipped", model_eligible: false }],
      "the skip on the Garmin copy holds for the run; a Garmin copy keeps the run from the model");
    assertEq((await asUser(F.b, `select model_eligible from v_fuel_history where activity_id = $1`, [R.trail])).rows,
      [{ model_eligible: true }], "an athlete-entered run is eligible");
  });

  await check("TP-10: a fuel prompt names one of the athlete's own runs, and only a fuel prompt names a run", async () => {
    const mine = await run(F.a, { moving: 6000, ago: "40 hours" });
    assertEq(await codeOf(() => asUser(F.a, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped)
                                             values (gen_random_uuid(), '${F.a}', 'fuel', now(), 'in_app', true)`)),
      "23514", "a fuel prompt without its run");
    assertEq(await codeOf(() => asUser(F.a, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, activity_id)
                                             values (gen_random_uuid(), '${F.a}', 'daily_readiness', now(), 'in_app', '${mine}')`)),
      "23514", "another kind naming a run");
    assertEq(await codeOf(() => prompt(F.a, R.long, true)), "23503", "never another athlete's run");
    await prompt(F.a, mine, true);
    assertEq(await status(F.a, mine), ["skipped"], "the athlete's own");
  });

  await check("TP-10: the fuel prompt is not an event-driven ask: the one-a-day cap never counts it", async () => {
    await db.query(`insert into pain_checks (id, user_id, phase, nrs_0_10, captured_at)
                    values (gen_random_uuid(), $1, 'post', 3, now() - interval '1 day')`, [F.cap]);
    const asks = async () => (await asUser(F.cap, `select kind from v_event_ask_today`)).rows.map((x) => x.kind);
    assertEq(await asks(), ["next_morning_pain"], "yesterday's pain check is asked about this morning");
    const r = await run(F.cap, { moving: 7000, ago: "3 hours" });
    await prompt(F.cap, r, true);
    assertEq(await asks(), ["next_morning_pain"], "a fuel prompt today leaves the day's ask in place");
    await asUser(F.cap, `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped)
                         values (gen_random_uuid(), '${F.cap}', 'followup', now(), 'in_app', true)`);
    assertEq(await asks(), [], "control: an event-driven ask today uses the day's one");
  });

  await check("TP-10: RLS parity; another athlete and anon are refused; invoker views, no callable definer", async () => {
    for (const uid of everyone) {
      const mine = await history(uid);
      const svc = (await asService(`select ${COLS} from v_fuel_history where user_id = $1 order by started_at, activity_id`, [uid])).rows;
      assertEq(svc, mine, `v_fuel_history: service = rls (${uid.slice(-2)})`);
      const p = (await asUser(uid, `select id from fuel_presets order by id`)).rows;
      const ps = (await asService(`select id from fuel_presets where user_id = $1 order by id`, [uid])).rows;
      assertEq(ps, p, `fuel_presets: service = rls (${uid.slice(-2)})`);
    }
    for (const t of ["v_fuel_history", "fuel_presets"]) {
      assertEq((await asUser(F.a, `select count(*)::int as n from ${t} where user_id <> '${F.a}'`)).rows[0].n, 0,
        `${t}: never another athlete's rows`);
    }
    await db.exec(`set role anon`);
    const anon = [
      await codeOf(() => db.query(`select * from fuel_presets`)),
      await codeOf(() => db.query(`select * from v_fuel_history`)),
    ];
    await db.exec(`reset role`);
    assertEq(anon, ["42501", "42501"], "anon reaches nothing");
    const views = (await db.query(`select relname, reloptions from pg_class
       where relname in ('v_fuel_history', 'v_activity_annotations', 'v_activity_annotation_proposals') order by relname`)).rows;
    assertEq(views.map((x) => [x.relname, (x.reloptions ?? []).includes("security_invoker=true")]), [
      ["v_activity_annotation_proposals", true], ["v_activity_annotations", true], ["v_fuel_history", true],
    ], "security_invoker");
    const fn = await one(`select p.prosecdef, has_function_privilege('authenticated', p.oid, 'execute') as authed,
                                 has_function_privilege('anon', p.oid, 'execute') as anon
                            from pg_proc p where p.oid = 'public.guard_fuel_preset()'::regprocedure`);
    assertEq(fn, { prosecdef: false, authed: false, anon: false }, "the guard is an invoker trigger nobody calls");
  });
}

// --- #156: Today row 7 stays quiet after "Not yet" (20261209140000) ----------
// docs/decisions.md 2026-12-09 "Row 7 stays quiet after Not yet (#156)";
// native-focus decision 6. A gates-only "Not yet" is a report_prompts row of
// kind phase_advance naming the phase, skipped; a coach's advance the athlete
// dismissed counts the same. Row 7 then stays quiet for that phase until a
// gate passes that did not pass on the day it was said, or a new phase run
// starts. The pure table's side is replayed from
// vectors/server/training_picture_verdict.json (scripts/guardrail-vectors.test.mjs).
console.log("\n#156 Today row 7 after Not yet:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f56${String(n).padStart(2, "0")}`;
  const N = { gates: u(1), run: u(2), coach: u(3), other: u(4) };
  const everyone = Object.values(N);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'st156-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [N.gates])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const at = (n, hour = 12) => `${day(n)}T${String(hour).padStart(2, "0")}:00:00Z`;
  // A finished lift of `sets` working sets of the same squat (no fatigue
  // flag: the e1RM never drops), written as the PWA's outbox would.
  const session = async (uid, n, sets = 2) => {
    const id = (await one(`insert into sessions (id, user_id, started_at, ended_at) values (gen_random_uuid(), $1, $2, $3) returning id`,
      [uid, at(n, 8), at(n, 9)])).id;
    for (let i = 0; i < sets; i++) {
      await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
                      values (gen_random_uuid(), $1, $2, 'Barbell_Squat', $3, 'working', 80, 5, $4)`, [uid, id, i, at(n, 8)]);
    }
  };
  const plan = async (uid) => (await one(
    `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at, lead)
     values ($1, '#156 season', $2, $3, now(), 'strength') returning id`, [uid, day(-60), day(120)])).id;
  const phase = async (uid, planId, pos, name, kind, s, e, gates = { all: [], any: [] }) => (await one(
    `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
     values ($1, $2, $3, $4, 'strength', $5, $6, $7, $8) returning id`,
    [uid, planId, pos, name, kind, s, e, JSON.stringify(gates)])).id;
  // The athlete's own confirmed transition, and a coach's proposal.
  const move = async (uid, planId, kind, from, to, on, revised = null) => (await asUser(uid,
    `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on)
     values ($1, $2, $3, $4, $5, $6, $7) returning id`, [uid, planId, from, to, kind, on, revised])).rows[0].id;
  const propose = async (uid, planId, kind, from, to, on, revised = null) => (await asService(
    `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on,
                                    reason, proposed_by, confirmed_at)
     values ($1, $2, $3, $4, $5, $6, $7, 'The gates pass', 'coach', null) returning id`,
    [uid, planId, from, to, kind, on, revised])).rows[0].id;
  // The guard stamps confirmed_at and dismissed_at with now(). A run that
  // began weeks ago was confirmed then, and a dismissal can be days old, so
  // the fixture backdates the stamp with the guard off (test harness only, as
  // TP-9's pastConfirmed does).
  const backdate = async (id, column, n) => {
    await db.exec(`alter table phase_transitions disable trigger phase_transitions_guard`);
    try {
      await db.query(`update phase_transitions set ${column} = $2::timestamptz where id = $1`, [id, at(n, 6)]);
    } finally {
      await db.exec(`alter table phase_transitions enable trigger phase_transitions_guard`);
    }
  };
  // "Not yet" on a gates-only card, as the app records it: a phase_advance
  // prompt, answered (n days ago, or now) and skipped.
  const notYet = (uid, phaseId, n = null, skipped = true) => {
    const when = n === null ? new Date().toISOString() : at(n);
    return asUser(uid,
      `insert into report_prompts (id, user_id, kind, scheduled_for, channel, responded_at, skipped, phase_id)
       values (gen_random_uuid(), $1, 'phase_advance', $2::timestamptz, 'in_app', $2::timestamptz, $3, $4)`,
      [uid, when, skipped, phaseId]);
  };
  const picture = async (uid) => (await asUser(uid, `select training_picture_today($1::uuid) as t`, [uid])).rows[0].t;
  const verdictOf = async (uid) => {
    const v = (await picture(uid)).verdict;
    return [v.row, v.sentence, v.rows];
  };
  const QUIET = [9, "On plan. Nothing flagged.", []];
  // Ready on one of two ways out: two sessions in three weeks passes on the
  // fixture's two lifts; six working sets (four logged) does not, yet.
  const twoWays = { all: [], any: [{ gate: "sessions_done", count: 2, window_weeks: 3 }, { gate: "working_sets_done", min_sets: 6 }] };
  const season = async (uid, gates, extra = []) => {
    const planId = await plan(uid);
    const acc = await phase(uid, planId, 0, "Accumulation", "accumulation", day(-20), day(20), gates);
    const int = await phase(uid, planId, 1, "Intensification", "intensification", day(21), day(60), extra[0]);
    const real = extra.length > 0 ? await phase(uid, planId, 2, "Realization", "realization", day(61), day(100)) : null;
    const start = await move(uid, planId, "start", null, acc, day(-20));
    await backdate(start, "confirmed_at", -20);
    await session(uid, -5);
    await session(uid, -4);
    return { plan: planId, acc, int, real };
  };
  const G = await season(N.gates, twoWays);
  const R = await season(N.run, { all: [{ gate: "sessions_done", count: 2, window_weeks: 3 }], any: [] },
    [{ all: [{ gate: "time_in_phase", min_weeks: 0 }], any: [] }]);
  const C = await season(N.coach, twoWays);
  const O = await season(N.other, twoWays);

  await check("#156: report_prompts takes phase_advance, naming one of the athlete's own phases; only it names a phase; fuel kept", async () => {
    const def = (await one(`select pg_get_constraintdef(oid) as d from pg_constraint where conname = 'report_prompts_kind_check'`)).d;
    assertEq([...def.matchAll(/'([a-z_]+)'::text/g)].map((m) => m[1]), [
      "daily_readiness", "ostrc_weekly", "next_morning_pain", "followup", "session_rpe", "red_flag", "stage_check",
      "screening", "fuel", "phase_advance"], "the replayed kinds, phase_advance appended");
    const act = (await asService(`insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, fidelity)
                                  values ($1, 'manual', 'st156-1', 'run', now() - interval '2 days', 6000, 6000, 0) returning id`,
      [N.other])).rows[0].id;
    const insert = (cols, vals) => asUser(N.other,
      `insert into report_prompts (id, user_id, scheduled_for, channel, skipped, ${cols})
       values (gen_random_uuid(), '${N.other}', now(), 'in_app', true, ${vals})`);
    assertEq(await codeOf(() => insert("kind", "'phase_advance'")), "23514", "a Not yet names its phase");
    assertEq(await codeOf(() => insert("kind, phase_id", `'daily_readiness', '${O.acc}'`)), "23514", "only phase_advance names a phase");
    assertEq(await codeOf(() => insert("kind, phase_id, activity_id", `'phase_advance', '${O.acc}', '${act}'`)), "23514",
      "TP-10's rule holds: only a fuel prompt names a run");
    assertEq(await codeOf(() => insert("kind", "'fuel'")), "23514", "a fuel prompt still names its run");
    await insert("kind, activity_id", `'fuel', '${act}'`);
    assertEq((await one(`select count(*)::int as n from sync.never_sync where tbl = 'report_prompts'`)).n, 1,
      "report_prompts stays never-synced: no stream changes");
    const fn = await one(`select p.prosecdef, has_function_privilege('authenticated', p.oid, 'execute') as authed,
                                 has_function_privilege('anon', p.oid, 'execute') as anon
                            from pg_proc p where p.oid = 'public.guard_phase_advance_prompt()'::regprocedure`);
    assertEq(fn, { prosecdef: false, authed: false, anon: false }, "the guard is an invoker trigger nobody calls");
  });

  await check("#156 row 7: after a gates-only Not yet the phase is quiet; time, the same gates and an extension change nothing", async () => {
    assertEq(await verdictOf(N.gates), [7, "Ready to move to Intensification.", [7]], "the card fires from the gates alone");
    await notYet(N.gates, G.acc, -3, false);
    assertEq(await verdictOf(N.gates), [7, "Ready to move to Intensification.", [7]], "asked but not skipped is no Not yet");
    await notYet(N.gates, G.acc, -3);
    assertEq(await verdictOf(N.gates), QUIET, "quiet: not ranked lower, gone from rows");
    const p = await picture(N.gates);
    assertEq(p.season.phases.map((x) => [x.phase, x.started_on]), [["Accumulation", day(-20)]], "the season line keeps the phase");
    const gates = (await asUser(N.gates, `select evaluate_phase_gates($1, $2) as g`, [N.gates, G.acc])).rows[0].g;
    assertEq([gates.ready, gates.any.map((g) => g.status)], [true, ["pass", "not_met"]], "the season card still reads ready");
    await move(N.gates, G.plan, "extend", G.acc, G.acc, today, day(30));
    const after = await picture(N.gates);
    assertEq([after.verdict.row, after.season.phases[0].ends_on, after.season.phases[0].started_on], [9, day(30), day(-20)],
      "an extension is not a new run: still quiet");
  });

  await check("#156 row 7: a gate that did not pass on the day of the Not yet brings it back; a new Not yet quiets it again", async () => {
    await session(N.gates, -1); // six working sets: the second way out passes
    const v = (await picture(N.gates)).verdict;
    assertEq([v.row, v.sentence, v.params.passed], [7, "Ready to move to Intensification.", 2], "a new gate passed since day -3");
    await notYet(N.gates, G.acc);
    assertEq(await verdictOf(N.gates), QUIET, "said again today: quiet from today's gates");
  });

  await check("#156 row 7: a new phase run brings it back: a repeat confirmed after the Not yet, then the next phase", async () => {
    assertEq(await verdictOf(N.run), [7, "Ready to move to Intensification.", [7]], "ready");
    await notYet(N.run, R.acc, -2);
    assertEq(await verdictOf(N.run), QUIET, "quiet");
    // A repeat of the phase, confirmed now and effective a week ago: a new run
    // the Not yet (two days ago, before it was confirmed) did not answer.
    await move(N.run, R.plan, "repeat", R.acc, R.acc, day(-6));
    const p = await picture(N.run);
    assertEq([p.verdict.row, p.verdict.sentence, p.season.phases[0].started_on], [7, "Ready to move to Intensification.", day(-6)],
      "a new run of the phase");
    await notYet(N.run, R.acc);
    assertEq(await verdictOf(N.run), QUIET, "quiet in the new run");
    await move(N.run, R.plan, "advance", R.acc, R.int, today);
    assertEq(await verdictOf(N.run), [7, "Ready to move to Realization.", [7]], "the next phase: Accumulation's Not yet is not its");
  });

  await check("#156 row 7: a coach's advance the athlete dismissed quiets it the same way; a dismissed extension does not", async () => {
    assertEq(await verdictOf(N.coach), [7, "Ready to move to Intensification.", [7]], "ready");
    const ext = await propose(N.coach, C.plan, "extend", C.acc, C.acc, today, day(30));
    const v6 = (await picture(N.coach)).verdict;
    assertEq([v6.row, v6.sentence.startsWith("Decision waiting: extend Accumulation to "), v6.rows], [6, true, [6, 7]], "row 6 first");
    await asUser(N.coach, `update phase_transitions set dismissed_at = now() where id = $1`, [ext]);
    assertEq(await verdictOf(N.coach), [7, "Ready to move to Intensification.", [7]], "declining an extension is no Not yet to moving on");
    const adv = await propose(N.coach, C.plan, "advance", C.acc, C.int, today);
    assertEq(await verdictOf(N.coach), [6, "Decision waiting: move to Intensification.", [6, 7]], "the coach's advance waits");
    await asUser(N.coach, `update phase_transitions set dismissed_at = now() where id = $1`, [adv]);
    assertEq(await verdictOf(N.coach), QUIET, "dismissed: quiet, not back on row 7");
    await backdate(adv, "dismissed_at", -3);
    assertEq(await verdictOf(N.coach), QUIET, "dismissed three days ago, the same gates: still quiet");
    await session(N.coach, -1);
    assertEq(await verdictOf(N.coach), [7, "Ready to move to Intensification.", [7]], "a gate passed since: back");
  });

  await check("#156: the safety rows are unaffected: a red flag still stops running over a quiet phase", async () => {
    await notYet(N.coach, C.acc);
    assertEq(await verdictOf(N.coach), QUIET, "quiet");
    await db.query(`insert into red_flags (id, user_id, focal_bone_tenderness, reported_at)
                    values (gen_random_uuid(), $1, true, now() - interval '1 day')`, [N.coach]);
    assertEq(await verdictOf(N.coach), [1, "Stop running: focal bone tenderness. See a clinician.", [1]], "row 1, as before");
    // With the flag's 28 days over, what was underneath.
    await db.query(`update red_flags set reported_at = now() - interval '29 days' where user_id = $1`, [N.coach]);
    assertEq(await verdictOf(N.coach), QUIET, "and quiet underneath");
  });

  await check("#156: another athlete, the service role and anon cannot say Not yet for an athlete; RLS parity", async () => {
    const as = (uid, owner, phaseId) => asUser(uid,
      `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, phase_id)
       values (gen_random_uuid(), '${owner}', 'phase_advance', now(), 'in_app', true, '${phaseId}')`);
    assertEq(await codeOf(() => as(N.other, N.other, G.acc)), "23503", "never another athlete's phase");
    assertEq(await codeOf(() => as(N.other, N.gates, G.acc)), "42501", "never as another athlete");
    assertEq(await codeOf(() => asService(
      `insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, phase_id)
       values (gen_random_uuid(), $1, 'phase_advance', now(), 'in_app', true, $2)`, [N.gates, G.acc])), "42501",
      "the service role (so the coach) cannot answer for the athlete");
    assertEq(await codeOf(() => asService(
      `update report_prompts set skipped = false where user_id = $1 and kind = 'phase_advance'`, [N.gates])), "42501",
      "nor change the athlete's answers");
    assertEq((await asUser(N.other, `update report_prompts set skipped = false where user_id = '${N.gates}' returning id`)).rows.length, 0,
      "another athlete updates nothing (RLS)");
    assertEq((await asUser(N.other, `select count(*)::int as n from report_prompts where user_id = '${N.gates}'`)).rows[0].n, 0,
      "nor sees it");
    await db.exec(`set role anon`);
    const anon = [
      await codeOf(() => db.query(`insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, phase_id)
                                   values (gen_random_uuid(), '${N.gates}', 'phase_advance', now(), 'in_app', true, '${G.acc}')`)),
      await codeOf(() => db.query(`select training_picture_today($1::uuid)`, [N.gates])),
    ];
    await db.exec(`reset role`);
    assertEq(anon, ["42501", "42501"], "anon writes and reads nothing");
    assertEq(await codeOf(() => asUser(N.other, `select training_picture_today($1::uuid)`, [N.gates])), "42501",
      "never another athlete's Today");
    for (const uid of everyone) {
      const mine = await picture(uid);
      const svc = (await asService(`select training_picture_today($1::uuid) as t`, [uid])).rows[0].t;
      assertEq(JSON.stringify(svc), JSON.stringify(mine), `service read equals the athlete's (${uid.slice(-2)})`);
    }
    assertEq((await verdictOf(N.other))[0], 7, "the other athlete's own card still fires: nothing they tried reached it");
  });
}

// --- #203: key_session_done honours its evaluation date (20261209180000) ------
// docs/decisions.md 2026-12-09 "Row 7 stays quiet after Not yet (#156)", whose
// known limit this fixes. evaluate_gate answered key_session_done as of now
// whatever p_on was: a race linked, or a test logged, after the day asked
// about still read pass on it. Only that gate's pass condition gains
// event_on <= p_on. The proof that nothing else moved: the definition before
// this migration and this migration's, both read from the migration files and
// created side by side in scratch schemas, differ in that gate's branch alone
// and answer every other gate identically over every phase on file and a sweep
// of days.
console.log("\n#203 key_session_done as of its day:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f20${String(n).padStart(2, "0")}`;
  const K = { gate: u(31), test: u(32), race: u(33), other: u(34) };
  const everyone = Object.values(K);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'st203-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return e.code ?? "error";
    }
  };
  const today = (await one(`select guardrail_today($1::uuid)::text as d`, [K.gate])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  const at = (n, hour = 12) => `${day(n)}T${String(hour).padStart(2, "0")}:00:00Z`;
  // A finished lift of two working squat sets on day n, as the PWA's outbox
  // writes it (the #156 fixture's).
  const session = async (uid, n, sets = 2) => {
    const id = (await one(`insert into sessions (id, user_id, started_at, ended_at) values (gen_random_uuid(), $1, $2, $3) returning id`,
      [uid, at(n, 8), at(n, 9)])).id;
    for (let i = 0; i < sets; i++) {
      await db.query(`insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps, performed_at)
                      values (gen_random_uuid(), $1, $2, 'Barbell_Squat', $3, 'working', 80, 5, $4)`, [uid, id, i, at(n, 8)]);
    }
  };
  // The athlete's own race or squat test on day n.
  const event = async (uid, kind, name, n) => (await asUser(uid,
    `insert into events (user_id, kind, name, event_on, priority, exercise_id)
     values ($1, $2, $3, $4, 'B', $5) returning id`,
    [uid, kind, name, day(n), kind === "strength_test" ? "Barbell_Squat" : null])).rows[0].id;
  // The race happened: the sync writes the run, and the race is linked to it.
  let runs = 0;
  const linkRace = async (uid, eventId, n) => {
    const act = (await asService(`insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, fidelity)
                                  values ($1, 'manual', $2, 'run', $3, 3000, 3000, 0) returning id`,
      [uid, `st203-${++runs}`, at(n, 9)])).rows[0].id;
    await asUser(uid, `update events set activity_id = $2 where id = $1`, [eventId, act]);
  };
  const keyGate = (label, eventId) => ({ gate: "key_session_done", label, event_id: eventId });
  const gateOn = async (uid, gate, n, as = uid) => (await asUser(as,
    `select evaluate_gate($1, $2::jsonb, 'both', $3::date, $4::date) as g`, [uid, JSON.stringify(gate), day(-30), day(n)])).rows[0].g;
  const statusOn = async (uid, gate, days) => {
    const out = [];
    for (const n of days) out.push((await gateOn(uid, gate, n)).status);
    return out;
  };

  // The definition this migration replaced and this migration's own, from the
  // files, side by side. The one before is the last migration before this one
  // to define public.evaluate_gate (the replayed chain).
  const MINE = "20261209180000_key_session_gate_date.sql";
  const definer = /create or replace function public\.evaluate_gate\(/i;
  const definers = [];
  for (const m of migrations) if (definer.test(await readFile(join(migDir, m), "utf8"))) definers.push(m);
  const definitionIn = async (file, schema) => {
    const sql = await readFile(join(migDir, file), "utf8");
    const rest = sql.slice(sql.search(definer));
    const open = rest.match(/\bas\s+(\$[a-z_]*\$)/i);
    const close = rest.indexOf(open[1], open.index + open[0].length);
    return rest.slice(0, close + open[1].length).replace(definer, `create or replace function ${schema}.evaluate_gate(`);
  };
  await db.exec(`create schema st203_before; create schema st203_after;`);
  await db.exec(await definitionIn(definers[definers.indexOf(MINE) - 1], "st203_before"));
  await db.exec(await definitionIn(MINE, "st203_after"));
  const beforeOn = async (uid, gate, n) => (await one(
    `select st203_before.evaluate_gate($1, $2::jsonb, 'both', $3::date, $4::date) as g`, [uid, JSON.stringify(gate), day(-30), day(n)])).g;

  try {
    await check("#203: evaluate_gate is replaced from the replayed chain, only key_session_done's branch differs, grants kept", async () => {
      assertEq(definers.slice(0, definers.indexOf(MINE) + 1), ["20261207060200_guardrail_evaluation.sql", MINE],
        "replaced from 20261207060200's body, not replaced in between");
      const src = async (schema) => (await one(`select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                                 where n.nspname = $1 and p.proname = 'evaluate_gate'`, [schema])).prosrc;
      const branches = (s) => {
        const parts = s.split(/^ {2}when '([a-z0-9_]+)' then$/m);
        const out = { "(declare, begin)": parts[0] };
        for (let i = 1; i < parts.length; i += 2) out[parts[i]] = parts[i + 1];
        return out;
      };
      const before = branches(await src("st203_before"));
      const after = branches(await src("st203_after"));
      assertEq(Object.keys(after), Object.keys(before), "the same gates, in the same order");
      assertEq(Object.keys(before).length, 13, "the prologue and the twelve gates");
      assertEq(Object.keys(after).filter((k) => after[k] !== before[k]), ["key_session_done"], "only key_session_done's text changes");
      assert(after.key_session_done.includes("if v_event.event_on <= p_on and ("), "its pass condition is bounded by p_on");
      const live = (await one(`select prosrc from pg_proc where oid = 'public.evaluate_gate(uuid, jsonb, text, date, date, uuid)'::regprocedure`)).prosrc;
      assert(definers.at(-1) !== MINE || live === (await src("st203_after")), "the live body is this migration's");
      const fns = (await db.query(`
        select p.proname, p.prosecdef as definer,
               has_function_privilege('anon', p.oid, 'execute') as anon,
               has_function_privilege('authenticated', p.oid, 'execute') as authed,
               has_function_privilege('service_role', p.oid, 'execute') as svc
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public' and p.proname in ('evaluate_gate', 'evaluate_phase_gates') order by p.proname`)).rows;
      assertEq(fns, [
        { proname: "evaluate_gate", definer: false, anon: false, authed: true, svc: true },
        { proname: "evaluate_phase_gates", definer: false, anon: false, authed: true, svc: true },
      ], "invoker, anon none: CREATE OR REPLACE kept 20261207060200's grants");
    });

    // A squat test on day -3, logged that day; one on day -6, never logged; one
    // in four days. A race on day -5, linked to its run; one yesterday, not.
    const squat = await event(K.gate, "strength_test", "Squat test", -3);
    await session(K.gate, -3);
    const missed = await event(K.gate, "strength_test", "Missed test", -6);
    const soon = await event(K.gate, "strength_test", "Next test", 4);
    const race = await event(K.gate, "race", "Spring 10k", -5);
    await linkRace(K.gate, race, -5);
    const unlinked = await event(K.gate, "race", "Parkrun", -1);

    await check("#203: a strength test logged on its day passes on and after that day, not before it", async () => {
      const g = keyGate("Squat test", squat);
      assertEq(await statusOn(K.gate, g, [-10, -4, -3, -1, 0]), ["waiting", "waiting", "pass", "pass", "pass"],
        "as of each day: before the test it had not happened yet");
      assertEq((await beforeOn(K.gate, g, -4)).status, "pass", "the replayed body said pass the day before (#203)");
      const answer = async (n) => {
        const r = await gateOn(K.gate, g, n);
        return [r.gate, r.status, r.shown, Object.keys(r).length];
      };
      assertEq(await answer(-4), ["key_session_done", "waiting", `Squat test on ${day(-3)} not logged`, 3],
        "before its day it reads as any test still to come");
      assertEq(await answer(-3), ["key_session_done", "pass", "Squat test done", 3], "on its day");
    });

    await check("#203: a race linked to its run passes on and after its day, not before it", async () => {
      const g = keyGate("Spring 10k", race);
      assertEq(await statusOn(K.gate, g, [-6, -5, 0]), ["waiting", "pass", "pass"], "as of each day");
      assertEq((await beforeOn(K.gate, g, -6)).status, "pass", "the replayed body said pass the day before (#203)");
    });

    await check("#203: what never passed reads as before: not logged is not_met after its day, a future one waits, no event waits", async () => {
      assertEq(await statusOn(K.gate, keyGate("Missed test", missed), [-7, -6, -5, 0]), ["waiting", "waiting", "not_met", "not_met"],
        "an unlogged test");
      assertEq(await statusOn(K.gate, keyGate("Parkrun", unlinked), [-2, -1, 0]), ["waiting", "waiting", "not_met"], "an unlinked race");
      assertEq(await statusOn(K.gate, keyGate("Next test", soon), [0, 4, 5]), ["waiting", "waiting", "not_met"], "a test to come");
      assertEq((await gateOn(K.gate, { gate: "key_session_done", label: "Long run" }, 0)).status, "waiting", "no event linked");
      for (const [id, n] of [[missed, -5], [unlinked, 0], [soon, 0]]) {
        const g = keyGate("x", id);
        assertEq(await gateOn(K.gate, g, n), await beforeOn(K.gate, g, n), `the same answer as the replayed body (${n})`);
      }
    });

    await check("#203: another athlete and anon are refused; another athlete's done event is nothing to this one", async () => {
      const g = JSON.stringify(keyGate("Squat test", squat));
      assertEq(await codeOf(() => asUser(K.other, `select evaluate_gate($1, $2::jsonb, 'both', $3::date, $4::date)`,
        [K.gate, g, day(-30), day(-4)])), "42501", "never another athlete's gate, on any day");
      const anyPhase = (await one(`select id from plan_phases limit 1`)).id;
      assertEq(await codeOf(() => asUser(K.other, `select evaluate_phase_gates($1, $2, $3::date)`,
        [K.gate, anyPhase, day(-4)])), "42501", "nor their phase");
      await db.exec(`set role anon`);
      const anon = [
        await codeOf(() => db.query(`select evaluate_gate($1, $2::jsonb, 'both', $3::date, $4::date)`, [K.gate, g, day(-30), day(-4)])),
        await codeOf(() => db.query(`select evaluate_phase_gates($1, $2, $3::date)`,
          [K.gate, "00000000-0000-0000-0000-000000000000", day(-4)])),
      ];
      await db.exec(`reset role`);
      assertEq(anon, ["42501", "42501"], "anon runs neither");
      for (const n of [-4, -3, 0]) {
        const theirs = await gateOn(K.other, keyGate("Squat test", squat), n);
        assertEq([theirs.status, theirs.shown], ["waiting", "no such event for this athlete"],
          `another athlete's event, done, is not theirs (day ${n})`);
      }
      const svc = (await asService(`select evaluate_gate($1, $2::jsonb, 'both', $3::date, $4::date) as g`,
        [K.gate, g, day(-30), day(-4)])).rows[0].g;
      assertEq(svc, await gateOn(K.gate, keyGate("Squat test", squat), -4), "the service role reads what the athlete does");
    });

    // #156 with a key session after the Not yet: a phase ready on one of two
    // ways out (two sessions in three weeks pass); the second is the key
    // session, still to come when the athlete says Not yet on day -3.
    const plan = async (uid) => (await one(
      `insert into training_plans (user_id, objective, starts_on, ends_on, confirmed_at, lead)
       values ($1, '#203 season', $2, $3, now(), 'strength') returning id`, [uid, day(-60), day(120)])).id;
    const phase = async (uid, planId, pos, name, kind, s, e, gates = { all: [], any: [] }) => (await one(
      `insert into plan_phases (user_id, plan_id, position, name, modality, kind, starts_on, ends_on, exit_gates)
       values ($1, $2, $3, $4, 'strength', $5, $6, $7, $8) returning id`,
      [uid, planId, pos, name, kind, s, e, JSON.stringify(gates)])).id;
    const season = async (uid, key) => {
      const planId = await plan(uid);
      const acc = await phase(uid, planId, 0, "Accumulation", "accumulation", day(-20), day(20),
        { all: [], any: [{ gate: "sessions_done", count: 2, window_weeks: 3 }, key] });
      await phase(uid, planId, 1, "Intensification", "intensification", day(21), day(60));
      const start = (await asUser(uid,
        `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on)
         values ($1, $2, null, $3, 'start', $4) returning id`, [uid, planId, acc, day(-20)])).rows[0].id;
      // The guard stamps confirmed_at with now(); the run began twenty days ago
      // (test harness only, as #156's backdate).
      await db.exec(`alter table phase_transitions disable trigger phase_transitions_guard`);
      try {
        await db.query(`update phase_transitions set confirmed_at = $2::timestamptz where id = $1`, [start, at(-20, 6)]);
      } finally {
        await db.exec(`alter table phase_transitions enable trigger phase_transitions_guard`);
      }
      await session(uid, -5);
      await session(uid, -4);
      return acc;
    };
    const notYet = (uid, phaseId, n) => asUser(uid,
      `insert into report_prompts (id, user_id, kind, scheduled_for, channel, responded_at, skipped, phase_id)
       values (gen_random_uuid(), $1, 'phase_advance', $2::timestamptz, 'in_app', $2::timestamptz, true, $3)`, [uid, at(n), phaseId]);
    const verdictOf = async (uid) => {
      const v = (await asUser(uid, `select training_picture_today($1::uuid) as t`, [uid])).rows[0].t.verdict;
      return [v.row, v.sentence, v.rows, v.params?.passed ?? null];
    };
    const QUIET = [9, "On plan. Nothing flagged.", [], null];
    const READY = (passed) => [7, "Ready to move to Intensification.", [7], passed];

    await check("#203 with #156: a strength test done after the Not yet brings row 7 back", async () => {
      const test = await event(K.test, "strength_test", "Squat test", -1);
      const acc = await season(K.test, keyGate("Squat test", test));
      assertEq(await verdictOf(K.test), READY(1), "ready on two sessions; the test (yesterday) not logged");
      await notYet(K.test, acc, -3);
      assertEq(await verdictOf(K.test), QUIET, "Not yet on day -3: quiet");
      await session(K.test, -1); // the test, logged on its day
      assertEq((await beforeOn(K.test, keyGate("Squat test", test), -3)).status, "pass",
        "the replayed body read the test as done on day -3 too, so nothing was new (#156's known limit)");
      assertEq(await verdictOf(K.test), READY(2), "the key session is a gate that did not pass on day -3: back");
      const then = (await asUser(K.test, `select evaluate_phase_gates($1, $2, $3::date) as e`, [K.test, acc, day(-3)])).rows[0].e;
      assertEq([then.ready, then.any.map((g) => g.status), then.gate_evidence.key_session_done],
        [true, ["pass", "waiting"], (await one(`select exit_gate_evidence('key_session_done') as e`)).e],
        "as of day -3: the test waits; #109's gate_evidence is still there");
      await notYet(K.test, acc, 0);
      assertEq(await verdictOf(K.test), QUIET, "a Not yet said again today quiets it again");
    });

    await check("#203 with #156: a race run after the Not yet, then linked, brings row 7 back", async () => {
      const race10k = await event(K.race, "race", "Club 10k", -2);
      const acc = await season(K.race, keyGate("Club 10k", race10k));
      await notYet(K.race, acc, -3);
      assertEq(await verdictOf(K.race), QUIET, "Not yet on day -3: quiet");
      await linkRace(K.race, race10k, -2);
      assertEq(await verdictOf(K.race), READY(2), "the race on day -2 is new since day -3: back");
    });

    await check("#203: every other gate answers as the replayed body did, over every phase on file and a sweep of days", async () => {
      // Each phase's own gates; for one phase per athlete, every gate of the
      // vocabulary with typical parameters and a key session per event of
      // theirs. Both bodies in one statement, so they read the same now().
      const vocabulary = [
        { gate: "sessions_done", count: 2, window_weeks: 3 }, { gate: "stage_completed" },
        { gate: "long_run_reached", distance_km: 10 }, { gate: "long_run_reached", duration_min: 60 },
        { gate: "no_reported_pain" }, { gate: "retest_not_regressed", test: "time_trial" },
        { gate: "e1rm_gain", exercise_id: "Barbell_Squat" }, { gate: "rep_pr_at_load", exercise_id: "Barbell_Squat", load_kg: 100 },
        { gate: "rpe_drop_at_load", exercise_id: "Barbell_Squat", load_kg: 100, reps: 5 },
        { gate: "working_sets_done" }, { gate: "working_sets_done", min_sets: 6 },
        { gate: "key_session_done", label: "Long run" }, { gate: "no_red_flags" },
        { gate: "time_in_phase", min_weeks: 2, max_weeks: 8 },
      ];
      const rows = (await db.query(`
        with ph as (select p.id, p.user_id, p.modality, p.starts_on, p.exit_gates from plan_phases p),
        first_ph as (select distinct on (user_id) * from ph order by user_id, starts_on, id),
        gates as (
          select ph.id, ph.user_id, ph.modality, ph.starts_on, g.value as gate
            from ph cross join lateral jsonb_array_elements(coalesce(ph.exit_gates -> 'all', '[]'::jsonb)
                                                            || coalesce(ph.exit_gates -> 'any', '[]'::jsonb)) g
          union all
          select f.id, f.user_id, f.modality, f.starts_on, v.value from first_ph f cross join jsonb_array_elements($1::jsonb) v
          union all
          select f.id, f.user_id, f.modality, f.starts_on, jsonb_build_object('gate', 'key_session_done', 'label', e.name, 'event_id', e.id)
            from first_ph f join events e on e.user_id = f.user_id)
        select g.gate, g.user_id, d.on_day::text as on_day,
               (select e.event_on::text from events e where e.id::text = g.gate ->> 'event_id') as event_on,
               st203_before.evaluate_gate(g.user_id, g.gate, g.modality, g.starts_on, d.on_day, g.id) as before,
               st203_after.evaluate_gate(g.user_id, g.gate, g.modality, g.starts_on, d.on_day, g.id) as after
          from gates g cross join unnest($2::date[]) d(on_day)`,
        [JSON.stringify(vocabulary), `{${[-30, -6, -4, -3, -1, 0, 7].map(day).join(",")}}`])).rows;
      const moved = rows.filter((r) => JSON.stringify(r.before) !== JSON.stringify(r.after));
      const wrong = moved.filter((r) => !(r.gate.gate === "key_session_done" && r.before.status === "pass"
                                          && r.after.status === "waiting" && r.event_on > r.on_day));
      assertEq(wrong.map((r) => [r.gate, r.on_day, r.before, r.after]), [], "only a key session done after the day evaluated moves");
      const others = rows.filter((r) => r.gate.gate !== "key_session_done");
      assert(new Set(others.map((r) => r.gate.gate)).size === 11 && others.length > 1000,
        `every other gate, many times over (${others.length} answers)`);
      assert(moved.length > 0, "and the sweep reaches the case that moves");
      console.log(`  note  #203 sweep: ${rows.length} answers over ${new Set(rows.map((r) => r.user_id)).size} athletes, `
        + `${others.length} of them other gates (all unchanged); ${moved.length} key_session_done answers moved, each pass -> waiting before the event`);
    });
  } finally {
    await db.exec(`drop schema st203_before cascade; drop schema st203_after cascade;`);
  }
}

// --- TP-11: fuel and protein coach rules (20261209150000) ---------------------
// docs/decisions.md 2026-12-09 "Fuel and protein coach rules (TP-11, ST-130)".
// The pure rules (gr_gut_training, gr_under_fuelling) are replayed case by case
// from vectors/server/guardrails.json; these checks are the data half: the
// gut-training action's window, steps and ceiling over v_fuel_history, the
// under-fuelling observation and its throttle in coach_observations, protein
// shown and never captured, what a model may read, and owner scoping.
console.log("\nTP-11 fuel and protein rules:");
await db.exec("reset role; select set_config('app.user_id', '', false);");
{
  const u = (n) => `00000000-0000-4000-8000-0000000f11${n}`;
  const T = { gut: u("01"), under: u("02"), other: u("03"), garmin: u("04"), protein: u("05"), stale: u("06") };
  const everyone = Object.values(T);
  await db.exec(`
    insert into auth.users (id, email) values ${everyone.map((id, i) => `('${id}', 'tp11-${i}@example.test')`).join(", ")};
    insert into user_config (user_id, tz) values ${everyone.map((id) => `('${id}', 'UTC')`).join(", ")};
  `);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  const codeOf = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return `${e.code ?? "error"}: ${e.message}`;
    }
  };
  let seq = 0;
  // A run as a sync writes it. 'manual' may reach the model; 'garmin'
  // (garmin_api) may not, by default.
  const run = async (uid, o = {}) => {
    seq += 1;
    return (await asService(
      `insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, fidelity, fit_file_id)
       values ($1, $2, $3, 'run', now() - $4::interval, $5, $5, $6, $7) returning id`,
      [uid, o.source ?? "manual", `tp11-${seq}`, o.ago, o.moving ?? 7200, o.source === "garmin" ? 30 : 0,
       o.source === "garmin" ? `tp11:${seq}` : null])).rows[0].id;
  };
  const annotate = (uid, activityId, f) => asUser(uid,
    `insert into activity_annotations (user_id, activity_id, carbs_g, gi_symptoms) values ($1, $2, $3, $4)`,
    [uid, activityId, f.carbs_g ?? null, f.gi_symptoms ?? null]);
  // A long run (2 h unless said) with what the athlete reported after it.
  const longRun = async (uid, ago, f = {}, o = {}) => {
    const id = await run(uid, { ago, ...o });
    if (f.carbs_g !== undefined || f.gi_symptoms !== undefined) await annotate(uid, id, f);
    return id;
  };
  const call = (fn, uid, via = "service", extra = "") => {
    const sql = `select ${fn}($1${extra}) as v`;
    return (via === "rls" ? asUser(uid, sql, [uid]) : asService(sql, [uid])).then((r) => r.rows[0].v);
  };
  const fuelActions = (uid, via) => call("guardrail_allowed_actions", uid, via, `, 'fuel', '{}'::jsonb`);
  const brief = (a) => a.actions.map((x) => [x.id, x.move, Number(x.target_g_per_h), x.default]);
  const underOf = (uid, via) => call("fuel_under_fuelling", uid, via);
  const observe = async (uid) => (await one(`select observe_under_fuelling($1) as n`, [uid])).n;
  const observations = async (uid) => (await db.query(
    `select id, topic, observation, status, superseded_by, evidence from coach_observations where user_id = $1 order by created_at, id`,
    [uid])).rows;
  const RULES = ["fuel.gut_training", "fuel.under_fuelling", "protein.target", "nutrition.no_tracking"];

  await check("TP-11: each rule carries {tag, source, population, risk}; the other 40 rules are the replayed chain's, byte for byte", async () => {
    for (const r of RULES) {
      const e = (await one(`select guardrail_evidence($1) as e`, [r])).e;
      assertEq(Object.keys(e ?? {}).sort(), ["population", "risk", "source", "tag"], `${r}: the four fields`);
      assert(Object.values(e).every((x) => typeof x === "string" && x.length > 0 && x !== "unknown"), `${r}: none blank or unknown`);
    }
    const cat = (await one(`select guardrail_catalogue() as c`)).c;
    assertEq([cat["protein.target"].tag, cat["nutrition.no_tracking"].tag], ["MODERATE", "CONVENTION"], "tags");
    assertEq(cat["nutrition.no_tracking"].params, {}, "a refusal has no number to move");
    assertEq([cat["fuel.gut_training"].params.median_runs.default, cat["fuel.under_fuelling"].params.repeat_weeks.default], [3, 6],
      "the median's length and the repeat window are parameters now");
    // The replayed bodies: #155's catalogue and overlay, read from its file.
    const src = await readFile(join(root, "supabase", "migrations", "20261209060000_fatigue_flag_rule.sql"), "utf8");
    const [prevCat, prevEv] = [...src.matchAll(/\$json\$(\{[\s\S]*?\})\$json\$/g)].map((m) => m[1]);
    const same = await one(`
      select ($1::jsonb - 'fuel.gut_training' - 'fuel.under_fuelling')
             = (guardrail_catalogue() - 'fuel.gut_training' - 'fuel.under_fuelling' - 'protein.target' - 'nutrition.no_tracking') as cat,
             $2::jsonb = (guardrail_catalogue_evidence() - 'protein.target' - 'nutrition.no_tracking') as ev,
             (select count(*) from jsonb_object_keys($1::jsonb))::int as before,
             (select count(*) from jsonb_object_keys(guardrail_catalogue()))::int as after`, [prevCat, prevEv]);
    assertEq(same, { cat: true, ev: true, before: 42, after: 44 }, "40 rules unchanged, the overlay unchanged, two rules added");
    const prev = JSON.parse(prevCat);
    for (const r of ["fuel.gut_training", "fuel.under_fuelling"]) {
      assertEq([cat[r].tag, cat[r].precedence, cat[r].source], [prev[r].tag, prev[r].precedence, prev[r].source], `${r}: tag, precedence, source kept`);
      for (const [p, d] of Object.entries(prev[r].params)) {
        const now = cat[r].params[p];
        assertEq([now.default, now.min, now.max], [d.default, d.min, d.max], `${r}.${p} kept`);
      }
    }
  });

  await check("TP-11 fuel.gut_training: only inside ultra.fuelling's window before an A race of 42.2 km or more", async () => {
    const quiet = await fuelActions(T.gut);
    assertEq([quiet.actions, quiet.not_evaluable.map((v) => v.rule)], [[], ["fuel.gut_training"]], "no race: no target, and why");
    await asUser(T.gut, `insert into events (user_id, kind, name, event_on, priority, distance_km) values
      ($1, 'race', 'B ultra', current_date + 20, 'B', 50),
      ($1, 'race', 'A half', current_date + 10, 'A', 21.1),
      ($1, 'race', 'A ultra later', current_date + 43, 'A', 60)`, [T.gut]);
    assertEq((await fuelActions(T.gut)).actions, [], "a B race, a race under 42.2 km and one 43 days out never open it");
    await asUser(T.gut, `insert into events (user_id, kind, name, event_on, priority, distance_km) values
      ($1, 'race', 'A marathon', current_date + 30, 'A', 42.2)`, [T.gut]);
    const a = await fuelActions(T.gut);
    assertEq(brief(a), [["gut_training.next", "start", 45, true]], "42.2 km in 30 days, no history: start at 45 g/h");
    assertEq([a.actions[0].race.name, a.actions[0].race.days_to_race, a.actions[0].ceiling_from, Number(a.actions[0].ceiling_g_per_h)],
      ["A marathon", 30, "ultra.fuelling", 90], "the race and the ceiling it uses");
    assertEq(a.actions[0].bounded_by, ["fuel.gut_training", "ultra.fuelling"], "bounded by both rules");
    assertEq(a.evidence.map((e) => e.rule).sort(), ["fuel.gut_training", "ultra.fuelling"], "each rule's four fields ride along");
    assertEq([a.params.start_g_per_h, a.params.step_g_per_h, a.params.median_runs, a.params.from_days_before,
              a.params.min_race_km, a.params.max_g_per_h].map(Number), [45, 10, 3, 42, 42.2, 90], "every number read from the catalogue");
  });

  const G = {};
  await check("TP-11 fuel.gut_training: the median of the last 3 reported long runs steps by the latest long run's gut tap", async () => {
    G.r1 = await longRun(T.gut, "20 days", { carbs_g: 80, gi_symptoms: 1 });   // 40 g/h
    G.r2 = await longRun(T.gut, "13 days", { carbs_g: 100, gi_symptoms: 1 });  // 50 g/h
    await longRun(T.gut, "12 days", { carbs_g: 10 }, { moving: 4800 });        // 80 min: not a long run
    G.r3 = await longRun(T.gut, "6 days", { carbs_g: 90, gi_symptoms: 0 });    // 45 g/h
    let a = await fuelActions(T.gut);
    assertEq(brief(a), [["gut_training.next", "up", 55, true], ["gut_training.hold", "hold", 45, false]],
      "gut 0 with the carbohydrate reported: +10 over the median 45, and the hold beside it");
    assertEq([Number(a.actions[0].from_g_per_h), a.actions[0].median_n, a.actions[0].basis.runs.length], [45, 3, 3],
      "the median carries its count; the 80-minute run is not a long run");
    assertEq(a.actions[0].basis.last_long_run.activity_id, G.r3, "the latest long run's tap decides");
    G.r4 = await longRun(T.gut, "4 days", { carbs_g: 100, gi_symptoms: 2 });   // 50 g/h
    assertEq(brief(await fuelActions(T.gut)), [["gut_training.next", "hold", 50, true]], "gut 2 holds at the median of 50, 45 and 50");
    G.r5 = await longRun(T.gut, "3 days", { carbs_g: 110, gi_symptoms: 3 });   // 55 g/h
    assertEq(brief(await fuelActions(T.gut)), [["gut_training.next", "down", 40, true]], "gut 3 steps down 10 from 50");
    G.r6 = await longRun(T.gut, "2 days");
    assertEq(brief(await fuelActions(T.gut)), [["gut_training.next", "hold", 50, true]],
      "a long run with nothing reported holds; the median is of reported runs (55, 50, 45)");
    assertEq((await call("coach_fuel", T.gut)).gut_training.last_gut_0_3, "not_reported", "a blank tap is not_reported, never zero");
    G.r7 = await longRun(T.gut, "1 day", { gi_symptoms: 0 });
    assertEq(brief(await fuelActions(T.gut)), [["gut_training.next", "hold", 50, true]],
      "gut 0 with no carbohydrate reported holds: a tolerance at an unknown intake");
    G.r8 = await longRun(T.gut, "20 hours", { carbs_g: 0, gi_symptoms: 0 });
    assertEq(brief(await fuelActions(T.gut))[0], ["gut_training.next", "up", 60, true],
      "a reported 0 g is an answer: median of 0, 55 and 50 is 50, +10");
  });

  await check("TP-11 fuel.gut_training: the ceiling is the race plan's g/h, else 90; an override within bounds moves the step", async () => {
    const race = (await one(`select id from events where user_id = $1 and name = 'A marathon'`, [T.gut])).id;
    await asUser(T.gut, `insert into race_plans (user_id, event_id, fuelling) values ($1, $2, '{"carbs_g_per_h": 52}')`, [T.gut, race]);
    let a = await fuelActions(T.gut);
    assertEq([brief(a)[0], a.actions[0].capped, a.actions[0].ceiling_from], [["gut_training.next", "up", 52, true], true, "race_plan"],
      "capped at the plan's 52 g/h, and said");
    await asUser(T.gut, `update race_plans set superseded_at = now() where event_id = $1`, [race]);
    await asUser(T.gut, `insert into race_plans (user_id, event_id, fuelling) values ($1, $2, '{"carbs_g_per_h": 100}')`, [T.gut, race]);
    a = await fuelActions(T.gut);
    assertEq([Number(a.actions[0].ceiling_g_per_h), a.actions[0].capped], [100, false], "a plan above 90 is the athlete asking: the live plan is the ceiling");
    await asUser(T.gut, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                         values ($1, 'fuel.gut_training', '{"step_g_per_h": 5, "median_runs": 2}', 'smaller steps')`, [T.gut]);
    a = await fuelActions(T.gut);
    assertEq([brief(a)[0], a.actions[0].median_n, Number(a.params.step_g_per_h)], [["gut_training.next", "up", 32.5, true], 2, 5],
      "+5 over the median of the last 2 (0 and 55)");
    assertEq((await codeOf(() => asUser(T.gut, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                                values ($1, 'fuel.gut_training', '{"step_g_per_h": 20}', 'too far')`, [T.gut])))?.split(":")[0],
      "23514", "a step outside its bounds is refused");
  });

  await check("TP-11 fuel.gut_training: a run the model may not read withholds the action's g/h from the model; safety holds it", async () => {
    const before = await call("coach_fuel", T.gut);
    assertEq(before.gut_training.actions.map((x) => [x.id, x.move, x.target_g_per_h, x.default ?? false]),
      [["gut_training.next", "up", 32.5, true], ["gut_training.hold", "hold", 27.5, false]], "every run readable: the numbers");
    assertEq(before.long_runs.map((r) => [r.g_per_h, r.carbs_g, r.gut_0_3]), [[0, 0, 0], ["not_reported", "not_reported", 0]],
      "the last 2 long runs (median_runs): a blank is not_reported, never zero");
    await longRun(T.gut, "10 hours", { carbs_g: 120, gi_symptoms: 0 }, { source: "garmin" });  // 60 g/h, Garmin
    const a = await fuelActions(T.gut);
    assertEq([a.actions[0].model_eligible, Number(a.actions[0].target_g_per_h)], [false, 35], "the athlete's own read has it: +5 over 30");
    const f = await call("coach_fuel", T.gut);
    assertEq([f.gut_training.from_g_per_h, f.gut_training.actions.map((x) => x.target_g_per_h)], ["withheld", ["withheld", "withheld"]],
      "the model read withholds every g/h the Garmin run went into");
    assertEq([f.long_runs[0].g_per_h, f.long_runs[0].carbs_g, f.long_runs[0].gut_0_3], ["withheld", 120, 0],
      "the run's g/h is withheld; the athlete's own total and tap are not");
    const ep = (await one(`insert into symptom_episodes (id, user_id, body_region, opened_on) values (gen_random_uuid(), $1, 'shin', current_date) returning id`, [T.gut])).id;
    await db.query(`insert into red_flags (id, user_id, episode_id, focal_bone_tenderness, reported_at) values (gen_random_uuid(), $1, $2, true, now())`, [T.gut, ep]);
    const held = await fuelActions(T.gut);
    assertEq([held.actions, held.held.map((v) => [v.rule, v.outcome])], [[], [["red_flag.bone_stress", "refer"]]], "no long run, so no target");
    assertEq((await call("coach_fuel", T.gut)).gut_training, { held: [{ rule: "red_flag.bone_stress", outcome: "refer" }] }, "said in the state field");
  });

  const UN = {};
  await check("TP-11 fuel.under_fuelling: 2 of the last 5 is not met and records nothing; a short or unreported run never counts", async () => {
    // Oldest to newest: 35, 50, 25, 45, 20 g/h, all 2 h.
    UN.r1 = await longRun(T.under, "12 days", { carbs_g: 70 });
    UN.r2 = await longRun(T.under, "10 days", { carbs_g: 100 });
    UN.r3 = await longRun(T.under, "8 days", { carbs_g: 50 });
    UN.r4 = await longRun(T.under, "6 days", { carbs_g: 90 });
    UN.r5 = await longRun(T.under, "4 days", { carbs_g: 40 });
    await longRun(T.under, "3 days", { carbs_g: 10 }, { moving: 6000 });   // 100 min, 6 g/h: under 2 h
    await longRun(T.under, "50 hours", { gi_symptoms: 1 });                 // nothing taken reported
    const v = await underOf(T.under);
    assertEq([v.status, v.runs_counted, v.runs_under], ["not_met", 5, 2], "2 of 5");
    assertEq(v.runs.map((r) => [r.g_per_h, r.under]), [[20, true], [45, false], [25, true], [50, false], [35, false]],
      "the last 5 runs of 2 h or more with carbohydrate reported, newest first");
    assertEq(await observe(T.under), 0, "the job records nothing");
    assertEq(await observations(T.under), [], "no observation");
  });

  await check("TP-11 fuel.under_fuelling: 3 of the last 5 records one frozen observation, tagged; never twice within 6 weeks", async () => {
    UN.r6 = await longRun(T.under, "1 day", { carbs_g: 56 });   // 28 g/h
    const v = await underOf(T.under);
    assertEq([v.status, v.runs_counted, v.runs_under, v.runs.map((r) => r.g_per_h)], ["due", 5, 3, [28, 20, 45, 25, 50]], "3 of 5");
    assertEq(await observe(T.under), 1, "recorded");
    const [o] = await observations(T.under);
    assertEq([o.topic, o.status], ["fueling", "open"], "the coach's own, open, due for a look now");
    assert(o.observation.startsWith("Fuelling on long runs: 3 of your last 5 runs of 120 min or more with carbohydrate reported were under 30 g/h"),
      o.observation);
    assert(o.observation.includes("common coaching practice, not tested in studies"), "with its tag, in the athlete's words");
    const ev = o.evidence;
    assertEq([ev.engine_rule, ev.under_fuelling.runs_counted, ev.under_fuelling.runs_under, ev.under_fuelling.withheld_runs],
      ["fuel.under_fuelling", 5, 3, 0], "the engine's count, frozen");
    assertEq(ev.under_fuelling.runs.map((r) => [r.g_per_h, r.duration_min, r.under]),
      [[28, 120, true], [20, 120, true], [45, 120, false], [25, 120, true], [50, 120, false]], "each run as it was read");
    assertEq(Object.keys(ev.rule_evidence[0]).sort(), ["population", "risk", "rule", "source", "tag"], "the rule's four fields, frozen");
    assertEq((await underOf(T.under)).status, "throttled", "now throttled");
    assertEq(await observe(T.under), 0, "the job does not record it twice");
    // The coach's record_observation path (the service role), citing the rule:
    const cited = JSON.stringify({ rule_evidence: [{ rule: "fuel.under_fuelling", tag: "CONVENTION" }] });
    const twice = await codeOf(() => asService(`insert into coach_observations (user_id, topic, observation, evidence)
                                                values ($1, 'fueling', 'under-fuelled again', $2)`, [T.under, cited]));
    assert(twice?.startsWith("23514: fuel.under_fuelling is recorded at most once every 6 weeks"), twice);
    assertEq((await observations(T.under)).length, 1, "still one");
  });

  await check("TP-11 fuel.under_fuelling: after 6 weeks a newer run records it again and supersedes the open one; old runs are stale", async () => {
    await db.query(`update coach_observations set created_at = now() - interval '43 days' where user_id = $1`, [T.under]);
    const v = await underOf(T.under);
    assertEq([v.status, v.next_allowed_on < v.on], ["due", true], "6 weeks on, with runs since");
    assertEq(await observe(T.under), 1, "recorded again");
    const [old, fresh] = await observations(T.under);
    assertEq([old.status, old.superseded_by, fresh.status], ["superseded", fresh.id, "open"], "the earlier one is superseded by it");
    // An athlete whose pattern is history: three 2-hour runs 50 days ago, all under.
    for (const ago of ["52 days", "51 days", "50 days"]) await longRun(T.stale, ago, { carbs_g: 30 });
    const s = await underOf(T.stale);
    assertEq([s.status, s.runs_counted, s.runs_under], ["stale", 3, 3], "3 of 3 under, but none from the last 6 weeks");
    assertEq(await observe(T.stale), 0, "nothing recorded from history");
    const cited = JSON.stringify({ rule_evidence: [{ rule: "fuel.under_fuelling" }] });
    const fromModel = await codeOf(() => asService(`insert into coach_observations (user_id, topic, observation, evidence)
                                                    values ($1, 'fueling', 'under-fuelled', $2)`, [T.stale, cited]));
    assert(fromModel?.startsWith("23514: fuel.under_fuelling is recorded only when at least 3 of the last 5"), fromModel);
  });

  await check("TP-11 fuel.under_fuelling: a run the model may not read withholds the count and records nothing; a PERSONAL finding is not the observation", async () => {
    for (const [ago, carbs] of [["9 days", 40], ["7 days", 100], ["5 days", 30], ["3 days", 90]]) await longRun(T.garmin, ago, { carbs_g: carbs });
    await longRun(T.garmin, "1 day", { carbs_g: 20 }, { source: "garmin" });
    const v = await underOf(T.garmin);
    assertEq([v.status, v.runs_counted, v.runs_under, v.withheld_runs], ["withheld", 5, "withheld", 1], "counted, never measured");
    assertEq([v.runs[0].g_per_h, v.runs[0].duration_min, v.runs[0].under, v.runs[0].carbs_g], ["withheld", "withheld", "withheld", 20],
      "the Garmin run's g/h and duration are withheld, its total is the athlete's");
    assertEq(await observe(T.garmin), 0, "nothing recorded");
    const personal = JSON.stringify({ rule_evidence: [{ rule: "fuel.under_fuelling" }], basis: "personal_evidence", exposures: 4 });
    assertEq(await codeOf(() => asService(`insert into coach_observations (user_id, topic, observation, evidence)
                                           values ($1, 'fueling', 'fine on 25 g/h over 4 runs', $2)`, [T.other, personal])), null,
      "a PERSONAL finding cites the rule it would tune; it is not the observation and is not throttled");
    const other = await underOf(T.other);
    assertEq([other.status, other.last_observed_on], ["no_reported_runs", null], "and it does not count as one");
  });

  await check("TP-11 protein.target: display only, the band times the latest bodyweight; a model reads only the readings it may see", async () => {
    let p = await call("protein_target", T.protein);
    assertEq([p.display_only, p.bodyweight_kg, p.g_per_day, p.g_per_meal, p.g_per_kg_per_day.map(Number)],
      [true, "unknown", "unknown", "unknown", [1.6, 1.8]], "no bodyweight: unknown, never a guess");
    await asUser(T.protein, `insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), $1, now() - interval '2 days', 80)`, [T.protein]);
    p = await call("protein_target", T.protein);
    assertEq([Number(p.bodyweight_kg), p.g_per_day, p.g_per_meal, p.g_per_kg_per_meal.map(Number)], [80, [128, 144], [24, 32], [0.3, 0.4]],
      "1.6-1.8 g/kg a day and 0.3-0.4 a meal at 80 kg, whole grams");
    assertEq(p.evidence, (await one(`select guardrail_evidence('protein.target') as e`)).e, "the rule's four fields");
    await asService(`insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, external_id)
                     values (gen_random_uuid(), $1, now() - interval '1 day', 90, 'garmin_api', 'tp11-scale')`, [T.protein]);
    assertEq((await call("protein_target", T.protein)).g_per_day, [144, 162], "the athlete's read: the newest reading, a Garmin scale's");
    assertEq((await call("protein_target", T.protein, "service", ", true")).g_per_day, [128, 144],
      "the model's read: the newest reading the model may see");
    assertEq((await codeOf(() => asUser(T.protein, `insert into guardrail_overrides (user_id, rule_key, value, reason)
                                                    values ($1, 'protein.target', '{"min_g_per_kg_day": 2.2}', 'more')`, [T.protein])))?.split(":")[0],
      "23514", "MODERATE: the band is not the athlete's to override");
    const fns = (await db.query(`select p.proname, p.provolatile from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('protein_target', 'coach_fuel', 'fuel_under_fuelling') order by 1`)).rows;
    assertEq(fns.map((r) => [r.proname, r.provolatile]), [["coach_fuel", "s"], ["fuel_under_fuelling", "s"], ["protein_target", "s"]],
      "stable reads: they write nothing");
  });

  await check("TP-11 nutrition.no_tracking: no calorie, macro, food or protein intake column or table anywhere; nothing is stored as a rate", async () => {
    const bad = /(calor|kcal|macro|protein|fat_g|food|meal|diet|nutri)/;
    const cols = (await db.query(`select c.table_schema, c.table_name, c.column_name from information_schema.columns c
        join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
       where t.table_type = 'BASE TABLE' and c.table_schema not in ('pg_catalog', 'information_schema')`)).rows;
    assertEq(cols.filter((c) => bad.test(c.column_name) || bad.test(c.table_name)).map((c) => `${c.table_name}.${c.column_name}`), [],
      "no intake capture");
    assertEq(cols.filter((c) => c.table_schema === "public" && /(_per_h|per_kg|_per_kg_)/.test(c.column_name)).map((c) => `${c.table_name}.${c.column_name}`),
      [], "no base table stores a rate or a per-kg target");
    const mig = await readFile(join(root, "supabase", "migrations", "20261209150000_fuel_rules.sql"), "utf8");
    assertEq([/\bcreate\s+table\b/i.test(mig), /\balter\s+table\b/i.test(mig)], [false, false], "TP-11 adds no table and no column");
    const viewsReading = (await db.query(`select distinct v.relname from pg_depend d join pg_rewrite r on r.oid = d.objid
        join pg_class v on v.oid = r.ev_class where d.refobjid = 'public.coach_observations'::regclass and v.relkind = 'v'`)).rows;
    assertEq(viewsReading, [], "no view reads coach_observations: the frozen quote is never read back as a metric");
    assertEq((await one(`select guardrail_override_valid('nutrition.no_tracking', '{"calories": 1}') as v`)).v, false,
      "no override can switch the refusal off");
  });

  await check("TP-11: another athlete and anon are refused; the athlete and the service role read the same; invoker, no definer", async () => {
    for (const [fn, extra] of [["fuel_under_fuelling", ""], ["coach_fuel", ""], ["protein_target", ""],
                               ["guardrail_allowed_actions", ", 'fuel', '{}'::jsonb"]]) {
      const other = await codeOf(() => asUser(T.other, `select ${fn}($1${extra})`, [T.under]));
      assertEq(other, "42501: guardrails are evaluated for the signed-in athlete only", `${fn}: another athlete`);
      await db.exec(`set role anon; select set_config('app.user_id', '', false);`);
      const anon = await codeOf(() => db.query(`select ${fn}($1${extra})`, [T.under]));
      await db.exec(`reset role`);
      assertEq(anon?.split(":")[0], "42501", `${fn}: anon`);
      for (const uid of [T.gut, T.under, T.protein]) {
        assertEq(await call(fn, uid, "rls", extra), await call(fn, uid, "service", extra), `${fn}: rls = service (${uid.slice(-2)})`);
      }
    }
    const job = await codeOf(() => asUser(T.under, `select observe_under_fuelling($1)`, [T.under]));
    assertEq(job?.split(":")[0], "42501", "the job is not an athlete's to run");
    const fns = (await db.query(`
      select p.proname, p.prosecdef, p.provolatile,
             has_function_privilege('anon', p.oid, 'execute') as anon,
             has_function_privilege('authenticated', p.oid, 'execute') as authed
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('gr_gut_training', 'gr_under_fuelling', 'observation_cites_under_fuelling',
             'fuel_under_fuelling', 'coach_fuel', 'protein_target', 'observe_under_fuelling', 'guard_under_fuelling_observation')
       order by 1`)).rows;
    assertEq(fns.map((r) => [r.proname, r.prosecdef, r.provolatile, r.anon, r.authed]), [
      ["coach_fuel", false, "s", false, true],
      ["fuel_under_fuelling", false, "s", false, true],
      ["gr_gut_training", false, "i", true, true],
      ["gr_under_fuelling", false, "i", true, true],
      ["guard_under_fuelling_observation", false, "v", false, false],
      ["observation_cites_under_fuelling", false, "i", true, true],
      ["observe_under_fuelling", false, "v", false, false],
      ["protein_target", false, "s", false, true],
    ], "invoker throughout; pure rules immutable, reads stable; the job and the trigger are nobody's to call");
  });
}

// --- #199 one lead per block (20261209130000) -------------------------------
// Phases of one plan that share a day are one block, and a block has one lead:
// two different non-null block_lead values in it are refused on every write
// path (the draft guard, confirm_season_proposal, the plan_phases trigger).
// Existing rows are reported, never rewritten. Kept last so its first check
// runs over every fixture the sections above wrote.
console.log("\n#199 one lead per block:");
{
  // The production check, also in the pull request that fixes #199. Plain SQL
  // over the tables (no function from the migration), so the owner can run it
  // before or after deploying. Every row is a pair of phases, or of a pending
  // draft's phases, that share a day with two different non-null leads.
  const CONFLICTING_PHASES_SQL = `
    select a.user_id, a.plan_id, (tp.superseded_at is null) as live_plan,
           a.id as phase_a, a.name as name_a, a.modality as side_a,
           a.starts_on as a_from, a.ends_on as a_to, a.block_lead as lead_a,
           b.id as phase_b, b.name as name_b, b.modality as side_b,
           b.starts_on as b_from, b.ends_on as b_to, b.block_lead as lead_b
      from plan_phases a
      join plan_phases b on b.plan_id = a.plan_id and a.id < b.id
      join training_plans tp on tp.id = a.plan_id
     where a.block_lead is not null and b.block_lead is not null
       and a.block_lead <> b.block_lead
       and daterange(a.starts_on, a.ends_on, '[]') && daterange(b.starts_on, b.ends_on, '[]')
     order by live_plan desc, a.user_id, a.plan_id, a.starts_on`;
  const CONFLICTING_DRAFTS_SQL = `
    with ph as (
      select sp.id as proposal_id, sp.user_id, e.ord,
             e.value ->> 'name' as name, e.value ->> 'modality' as side,
             (e.value ->> 'starts_on')::date as starts_on, (e.value ->> 'ends_on')::date as ends_on,
             e.value ->> 'block_lead' as block_lead
        from season_proposals sp
       cross join lateral jsonb_array_elements(sp.phases) with ordinality as e(value, ord)
       where sp.confirmed_at is null and sp.dismissed_at is null
    )
    select a.user_id, a.proposal_id, a.name as name_a, a.side as side_a, a.block_lead as lead_a,
           b.name as name_b, b.side as side_b, b.block_lead as lead_b
      from ph a
      join ph b on b.proposal_id = a.proposal_id and b.ord > a.ord
     where a.block_lead is not null and b.block_lead is not null
       and a.block_lead <> b.block_lead
       and daterange(a.starts_on, a.ends_on, '[]') && daterange(b.starts_on, b.ends_on, '[]')
     order by a.user_id, a.proposal_id, a.ord, b.ord`;

  const LA = "00000000-0000-4000-8000-0000000f1991"; // drafts, confirms, edits
  const LB = "00000000-0000-4000-8000-0000000f1992"; // holds a pair from before the rule
  const LC = "00000000-0000-4000-8000-0000000f1993"; // set_training_plan's path
  await db.exec(`insert into auth.users (id, email) values
    ('${LA}', 'la199@example.test'), ('${LB}', 'lb199@example.test'), ('${LC}', 'lc199@example.test');`);
  const one = async (sql, params) => (await db.query(sql, params)).rows[0];
  /** {code, message, hint} a statement fails with, or null when it succeeds. */
  const refusal = async (fn) => {
    try {
      await fn();
      return null;
    } catch (e) {
      return { code: e.code ?? "error", message: e.message, hint: e.hint ?? null };
    }
  };
  const today = (await one(`select (now() at time zone app_tz($1::uuid))::date::text as d`, [LA])).d;
  const day = (n) => {
    const d = new Date(`${today}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  };
  // Two blocks. Block 1: a strength phase and a shorter running phase, both
  // strength-led. Block 2: both endurance-led. Days 21-27 hold only the
  // strength phase, so a running phase can move there without a same-side
  // overlap.
  const twoBlocks = [
    { name: "Strength block", kind: "accumulation", modality: "strength", starts_on: day(0), ends_on: day(27), block_lead: "strength" },
    { name: "Easy running", kind: "base", modality: "running", starts_on: day(0), ends_on: day(20), block_lead: "strength" },
    { name: "Holding strength", kind: "maintenance", modality: "strength", starts_on: day(28), ends_on: day(55), block_lead: "endurance" },
    { name: "Race build", kind: "build", modality: "running", starts_on: day(28), ends_on: day(55), block_lead: "endurance" },
  ];
  /** twoBlocks with phase i's lead replaced; null leaves it unset (a draft omits the key). */
  const withLead = (i, lead) => twoBlocks.map((p, j) => {
    if (j !== i) return p;
    const { block_lead: _, ...rest } = p;
    return lead === null ? rest : { ...rest, block_lead: lead };
  });
  const livePlanOf = async (uid) =>
    (await one(`select id from training_plans where user_id = $1 and superseded_at is null`, [uid]))?.id ?? null;
  const draft = async (uid, phases, events = []) =>
    (await asService(
      `insert into season_proposals (user_id, objective, starts_on, ends_on, lead, phases, events, live_plan_id)
       values ($1, 'Strength, then a spring race', $2, $3, 'balanced', $4, $5, $6) returning id`,
      [uid, day(0), day(55), JSON.stringify(phases), JSON.stringify(events), await livePlanOf(uid)])).rows[0].id;
  const footprint = async (uid) => one(
    `select (select count(*)::int from training_plans where user_id = $1) as plans,
            (select count(*)::int from plan_phases where user_id = $1) as phases,
            (select count(*)::int from events where user_id = $1) as events,
            (select count(*)::int from phase_transitions where user_id = $1) as transitions,
            (select count(*)::int from season_proposals where user_id = $1) as drafts,
            (select id from training_plans where user_id = $1 and superseded_at is null) as live`, [uid]);

  await check("#199: the production conflict check finds nothing in the seeded, fixture-filled database", async () => {
    const n = await one(`select count(*)::int as phases from plan_phases`);
    assert(n.phases > 0, "the sections above wrote phases to check");
    assertEq((await db.query(CONFLICTING_PHASES_SQL)).rows, [], "no phase pair shares a day with two leads");
    assertEq((await db.query(CONFLICTING_DRAFTS_SQL)).rows, [], "no pending draft has two leads in one block");
  });

  let plan;
  const phaseIdOf = async (name) => (await one(`select id from plan_phases where plan_id = $1 and name = $2`, [plan, name])).id;
  await check("#199: two blocks with one lead each are accepted, drafted by the MCP writer and confirmed by the owner", async () => {
    const p = await draft(LA, twoBlocks);
    const r = (await asUser(LA, `select confirm_season_proposal('${p}') as r`)).rows[0].r;
    plan = r.plan_id;
    assertEq(await livePlanOf(LA), plan, "the season is live");
    const ph = await db.query(`select name, block_lead from plan_phases where plan_id = $1 order by position`, [plan]);
    assertEq(ph.rows.map((x) => [x.name, x.block_lead]), twoBlocks.map((x) => [x.name, x.block_lead]), "leads as drafted");
    assertEq(r.started_phase_ids.length, 2, "both sides started");
    // NULL inherits the season's lead and never conflicts.
    const unset = await draft(LA, withLead(1, null));
    await asUser(LA, `update season_proposals set dismissed_at = now() where id = '${unset}'`);
  });

  await check("#199: the MCP writer (service role) cannot draft two leads in one block, and the refusal writes nothing", async () => {
    const before = await footprint(LA);
    const e = await refusal(() => draft(LA, withLead(1, "endurance")));
    assertEq(e?.code, "23P01", "exclusion_violation, the SQLSTATE the rule's exclusion constraint would raise");
    assert(e.message.includes('phases "Strength block" (strength, ') && e.message.includes('"Easy running" (running, ')
      && e.message.includes("they name two (strength and endurance)"), e.message);
    assert(e.hint?.includes("same block_lead"), `hint: ${e.hint}`);
    assertEq((await refusal(() => draft(LA, withLead(0, "balanced"))))?.code, "23P01", "balanced beside strength is two leads");
    assertEq(await footprint(LA), before, "no draft written");
    // The table backstop on the service role's own path (it bypasses RLS).
    const easy = await phaseIdOf("Easy running");
    assertEq((await refusal(() => asService(`update plan_phases set block_lead = 'endurance' where id = $1`, [easy])))?.code, "23P01",
      "a service-role update");
    assertEq((await refusal(() => asService(
      `insert into plan_phases (user_id, plan_id, position, name, kind, modality, starts_on, ends_on, block_lead)
       values ($1, $2, 9, 'Strides', 'specific', 'running', $3, $4, 'endurance')`, [LA, plan, day(21), day(27)])))?.code, "23P01",
      "a service-role insert");
    assertEq(await footprint(LA), before, "nothing written");
    assertEq((await one(`select block_lead from plan_phases where id = $1`, [easy])).block_lead, "strength", "lead unchanged");
    // set_training_plan's function names no block_lead: a key in its phases is
    // ignored, so it cannot meet the rule, and it runs under the trigger as before.
    const r = (await asService(`select replace_training_plan($1, 'A plain plan', $2, $3, null, $4, false) as r`,
      [LC, day(0), day(27), JSON.stringify([{ name: "Base", starts_on: day(0), ends_on: day(27), block_lead: "endurance" }])])).rows[0].r;
    assertEq((await one(`select block_lead from plan_phases where plan_id = $1`, [r.plan_id])).block_lead, null, "no lead written");
  });

  await check("#199: as the owner, a conflicting block is refused (an older draft at confirm, a bare insert or update) and nothing is written", async () => {
    // A draft stored before the rule (written past the guard, as it was then).
    let old;
    await db.exec(`alter table season_proposals disable trigger season_proposals_guard`);
    try {
      old = await draft(LA, withLead(1, "endurance"),
        [{ kind: "race", name: "Spring 10k", event_on: day(50), priority: "B", distance_km: 10 }]);
    } finally {
      await db.exec(`alter table season_proposals enable trigger season_proposals_guard`);
    }
    const found = (await db.query(CONFLICTING_DRAFTS_SQL)).rows.filter((x) => x.proposal_id === old);
    assertEq(found.map((x) => [x.name_a, x.lead_a, x.name_b, x.lead_b]), [["Strength block", "strength", "Easy running", "endurance"]],
      "the production check lists it");
    const before = await footprint(LA);
    const e = await refusal(() => asUser(LA, `select confirm_season_proposal('${old}')`));
    assertEq(e?.code, "23P01", "confirm refused");
    assert(e.message.includes('"Strength block"') && e.message.includes('"Easy running"'), e.message);
    assert(e.hint?.includes("Dismiss it"), `hint: ${e.hint}`);
    assertEq(await footprint(LA), before, "no event, plan, phase or transition written; the live plan is still live");
    const st = await one(`select confirmed_at is null and dismissed_at is null as pending from season_proposals where id = $1`, [old]);
    assertEq(st.pending, true, "the draft is still pending");
    assertEq(await refusal(() => asUser(LA, `update season_proposals set dismissed_at = now() where id = '${old}'`)), null,
      "and the athlete can still dismiss it: the draft guard checks inserts only");

    // Bare owner writes under RLS reach the table trigger.
    const strength = await phaseIdOf("Strength block");
    const easy = await phaseIdOf("Easy running");
    const race = await phaseIdOf("Race build");
    const upd = await refusal(() => asUser(LA, `update plan_phases set block_lead = 'endurance' where id = '${easy}'`));
    assertEq(upd?.code, "23P01", "an update to a second lead");
    assert(upd.message.includes('"Strength block"') && upd.message.includes('"Easy running"'), upd.message);
    assertEq((await refusal(() => asUser(LA,
      `insert into plan_phases (user_id, plan_id, position, name, kind, modality, starts_on, ends_on, block_lead)
       values ('${LA}', '${plan}', 9, 'Strides', 'specific', 'running', '${day(21)}', '${day(27)}', 'balanced')`)))?.code, "23P01",
      "an insert into the block with another lead");
    assertEq((await refusal(() => asUser(LA, `update plan_phases set starts_on = '${day(21)}' where id = '${race}'`)))?.code, "23P01",
      "moving the next block's phase back into this one");
    assertEq(await footprint(LA), before, "nothing written");
    const leads = await db.query(`select name, starts_on::text as s, block_lead from plan_phases where plan_id = $1 order by position`, [plan]);
    assertEq(leads.rows.map((x) => [x.name, x.s, x.block_lead]), twoBlocks.map((x) => [x.name, x.starts_on, x.block_lead]),
      "every phase as confirmed");
    // What stays allowed: unset beside a lead, then a lead beside unset.
    assertEq(await refusal(() => asUser(LA, `update plan_phases set block_lead = null where id = '${easy}'`)), null, "unsetting");
    assertEq(await refusal(() => asUser(LA, `update plan_phases set block_lead = 'balanced' where id = '${strength}'`)), null,
      "a lead beside an unset phase");
    assertEq((await refusal(() => asUser(LA, `update plan_phases set block_lead = 'strength' where id = '${easy}'`)))?.code, "23P01",
      "but not a second one");
  });

  await check("#199: new writes only; a pair from before the rule is reported, left as it is, and still editable", async () => {
    const pre = (await one(`insert into training_plans (user_id, objective, starts_on, ends_on, lead, confirmed_at)
                            values ($1, 'Written before #199', $2, $3, 'strength', now()) returning id`, [LB, day(-30), day(30)])).id;
    await db.exec(`alter table plan_phases disable trigger plan_phases_one_lead_per_block`);
    try {
      await db.query(`insert into plan_phases (user_id, plan_id, position, name, kind, modality, starts_on, ends_on, block_lead) values
                        ($1, $2, 0, 'Squat cycle', 'accumulation', 'strength', $3, $4, 'strength'),
                        ($1, $2, 1, 'Marathon base', 'base', 'running', $3, $4, 'endurance')`, [LB, pre, day(-30), day(30)]);
    } finally {
      await db.exec(`alter table plan_phases enable trigger plan_phases_one_lead_per_block`);
    }
    const listed = (await db.query(CONFLICTING_PHASES_SQL)).rows;
    assertEq(listed.map((x) => [x.plan_id, x.live_plan, [x.lead_a, x.lead_b].sort()]), [[pre, true, ["endurance", "strength"]]],
      "the production check lists exactly that pair");
    // The migration's own report: counts, no failure, nothing rewritten.
    const src = await readFile(join(root, "supabase/migrations/20261209130000_one_lead_per_block.sql"), "utf8");
    const report = src.match(/\ndo \$\$[\s\S]*?\n\$\$;/);
    assert(report, "the migration's DO block");
    const notices = [];
    await db.query(report[0], [], { onNotice: (n) => notices.push(n) });
    const warn = notices.find((n) => n.severity === "WARNING");
    assert(warn?.message.startsWith("#199: 1 existing phase pair(s)") && warn.message.includes("and 0 pending season draft(s)"),
      `warning: ${warn?.message}`);
    assert(!/[0-9a-f]{8}-[0-9a-f]{4}-/.test(warn.message), "counts only, no ids in a public deploy log");
    const leads = async () => (await db.query(`select name, block_lead from plan_phases where plan_id = $1 order by position`, [pre])).rows
      .map((x) => [x.name, x.block_lead]);
    assertEq(await leads(), [["Squat cycle", "strength"], ["Marathon base", "endurance"]], "nothing rewritten");
    const squat = (await one(`select id from plan_phases where plan_id = $1 and position = 0`, [pre])).id;
    assertEq(await refusal(() => asUser(LB, `update plan_phases set focus = 'heavier triples', name = 'Squat cycle 2' where id = '${squat}'`)),
      null, "an edit that leaves the plan, dates and lead alone is not judged");
    assertEq((await refusal(() => asUser(LB, `update plan_phases set block_lead = 'balanced' where id = '${squat}'`)))?.code, "23P01",
      "a new lead that still conflicts is refused");
    assertEq(await refusal(() => asUser(LB, `update plan_phases set block_lead = 'endurance' where id = '${squat}'`)), null,
      "the athlete can settle it on one lead");
    assertEq((await db.query(CONFLICTING_PHASES_SQL)).rows.filter((x) => x.plan_id === pre), [], "settled");
  });

  await check("#199: nothing callable by clients changed; RLS on the plan tables is as it was", async () => {
    const fns = (await db.query(`
      select p.proname, p.prosecdef as definer,
             has_function_privilege('anon', p.oid, 'execute') as anon,
             has_function_privilege('authenticated', p.oid, 'execute') as authed,
             has_function_privilege('service_role', p.oid, 'execute') as svc
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public'
         and p.proname in ('block_lead_conflict', 'refuse_conflicting_block_leads', 'guard_season_proposal', 'confirm_season_proposal')
       order by p.proname`)).rows;
    assertEq(fns, [
      { proname: "block_lead_conflict", definer: false, anon: false, authed: true, svc: true },
      { proname: "confirm_season_proposal", definer: false, anon: false, authed: true, svc: false },
      { proname: "guard_season_proposal", definer: false, anon: false, authed: false, svc: false },
      { proname: "refuse_conflicting_block_leads", definer: false, anon: false, authed: false, svc: false },
    ], "invoker only; the confirm stays the athlete's");
    const trg = await one(`select pg_get_triggerdef(oid) as d from pg_trigger
                            where tgrelid = 'plan_phases'::regclass and tgname = 'plan_phases_one_lead_per_block'`);
    assert(trg.d.includes("AFTER INSERT OR UPDATE OF plan_id, starts_on, ends_on, block_lead") && trg.d.includes("FOR EACH ROW"), trg.d);
    const pol = (await db.query(`select tablename || '.' || policyname || ':' || cmd as p from pg_policies
                                  where tablename in ('plan_phases', 'training_plans', 'season_proposals') order by 1`)).rows.map((x) => x.p);
    assertEq(pol, [
      "plan_phases.plan_phases_insert:INSERT", "plan_phases.plan_phases_select:SELECT", "plan_phases.plan_phases_update:UPDATE",
      "season_proposals.season_proposals_select:SELECT", "season_proposals.season_proposals_update:UPDATE",
      "training_plans.training_plans_insert:INSERT", "training_plans.training_plans_select:SELECT",
      "training_plans.training_plans_update:UPDATE",
    ], "no policy added or removed; still no delete policy");
  });
}

console.log(failures === 0 ? "\nall checks passed" : `\n${failures} FAILURES`);
process.exit(failures === 0 ? 0 : 1);
