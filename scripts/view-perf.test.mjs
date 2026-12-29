// The performance budget, as CI runs it. See scripts/view-perf.mjs for the
// dataset, what is timed and how the budgets are set.
//
//   npm --prefix scripts ci && node scripts/build-exercise-seed.mjs
//   node --test scripts/view-perf.test.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import {
  bootDatabase,
  seedDataset,
  measure,
  listProbes,
  formatTable,
  st107AppTz,
  budgetFor,
  calibrate,
  runnerScale,
  judge,
  decemberViews,
  powerRunsSql,
  CALIBRATION_REFERENCE_MS,
  MAX_SCALE,
  MIN_SCALE,
  DECEMBER_TABLES,
  MAIN_USERS,
  NOISE_USERS,
} from "./view-perf.mjs";
import { root } from "./lib/pglite-chain.mjs";

let db;
let counts;
/** #140: what the eligibility readers did before ANALYZE (eligibilityWithoutStatistics). */
let noStats;

// #140: without planner statistics on activities (a fresh bulk load, before
// autovacuum's ANALYZE) a view that JOINED v_activity_model_eligibility per
// activity re-aggregated the athlete's whole eligibility view once per
// activity: 7.5 to 44 s here. 20261209020000 reads it in a fenced LATERAL
// subquery instead. Every reader, direct or through another view, is held to
// this budget (scaled by runner speed, as the others are) on the dataset
// without statistics.
const NO_STATS_BUDGET_MS = 1000;
/** The views 20261209020000 rewrote, and the migration of the definition each replaced. */
const ELIGIBILITY_REWRITES = {
  v_endurance_session_load: "20261208140000_tp2_load_views.sql",
  v_legs_weekly: "20261208150000_legs_and_feel_views.sql",
  v_run_best_efforts: "20261208162000_run_intensity_views.sql",
  v_run_domain_time: "20261208162000_run_intensity_views.sql",
  v_anchor_candidates: "20261208162000_run_intensity_views.sql",
};
// 20261229020000 gave the first a column at its end and the second another rule
// for critical power; the rest of each is compared as before.
const LIVE_FOR_PARITY = {
  v_run_best_efforts: `(select user_id, activity_id, started_at, sport, duration_s, best_speed_mps, best_power_w, power_source, model_eligible
                          from public.v_run_best_efforts) x`,
};
const PARITY_WHERE = { v_anchor_candidates: "anchor <> 'critical_power'" };
const parityAs = (user, v, old) => diffAs(user, LIVE_FOR_PARITY[v] ?? `public.${v}`, old, PARITY_WHERE[v]);
// #175: training_picture_today joined the eligibility view per activity in two
// statements (4.7 of its 6.2 s here without statistics). 20261209040000 fences
// both as the views are fenced; without statistics the function is held to its
// with-statistics budget. The migration of the definition it replaced, and the
// two statements, as they read in both definitions.
const TODAY_REWRITE = "20261209010000_reds_screening.sql";
const TODAY_STATEMENTS = {
  ineligible_runs: /select coalesce\(array_agg\(\(a\.started_at at time zone v_tz\)::date\), '\{\}'\) into v_ineligible_runs[^;]*;/,
  origin: /select jsonb_build_object\(\s*'attribution'[^;]*?into v_origin[^;]*;/,
};

// #227: per-athlete values worked out once per row took the function over its
// budget without statistics. The views 20261222100000 rewrote, and the
// migration of the definition each replaced.
const PARAMS_ONCE_REWRITES = {
  v_strength_session_load: "20261208140000_tp2_load_views.sql",
  v_endurance_session_load: "20261209020000_eligibility_probe_per_activity.sql",
  v_legs_weekly: "20261209020000_eligibility_probe_per_activity.sql",
  v_adherence: "20261002010000_audit_view_fixes.sql",
};

before(async () => {
  db = await bootDatabase();
  // Seeded without statistics, as straight after a bulk load such as the
  // first Garmin backfill: the views and functions that read
  // v_activity_model_eligibility are timed and compared then. It ends with
  // ANALYZE, so every other test runs with statistics, as seedDataset's
  // default would have left them.
  counts = await seedDataset(db, { analyze: false });
  noStats = await eligibilityWithoutStatistics();
});
after(async () => {
  await db?.close();
});

test("the dataset is production-shaped", () => {
  // ~3 years for each main user; the bounds are loose on purpose so the
  // generator can be tuned without editing this, but tight enough that a
  // generator that silently produced a toy dataset fails.
  assert.ok(counts.main_sets >= 25_000, `main user sets: ${counts.main_sets}`);
  assert.ok(counts.sets >= 2 * counts.main_sets, `noise users add rows: ${counts.sets}`);
  assert.ok(counts.voids > 0 && counts.sessions > 1000 && counts.prescriptions > 10_000, JSON.stringify(counts));
  assert.ok(counts.checkins > 3000 && counts.coach_usage > 10_000 && counts.activities > 1000, JSON.stringify(counts));
  // ST-139: two years of Garmin detail and three of wellness for the lifter.
  const d = counts.december;
  assert.ok(d.activity_laps > 3000 && d.activity_streams > 3000 && d.wellness_daily > 1000, JSON.stringify(d));
});

test("ST-139: every December table has rows for the main lifter, and every view over one reads some", async () => {
  const U = MAIN_USERS[0].id;
  assert.deepEqual(DECEMBER_TABLES.filter((t) => !(counts.december[t] > 0)), [], JSON.stringify(counts.december));
  const views = await decemberViews(db);
  assert.ok(views.length >= 15, `views over the December tables: ${views}`);
  const empty = [];
  for (const v of views) {
    const [{ n }] = (await db.query(`select count(*)::int n from public.${v} where user_id = '${U}'`)).rows;
    if (n === 0) empty.push(v);
  }
  assert.deepEqual(empty, [], "a view over a December table reads nothing for the lifter: its probe would time an empty table");
});

test("ST-138: a probe fails only when every round is over, each against that round's runner speed", () => {
  // Noise on one round, a clean retry: pass, reported from the clean round.
  const noisy = judge([{ times: [612, 590, 640], budget: 500 }, { times: [471, 488, 495], budget: 500 }]);
  assert.deepEqual([noisy.over, noisy.best_ms, noisy.median_ms, noisy.runs, noisy.rounds], [false, 471, 488, 6, 2]);
  // Over in every round, however the runner's speed moved: a regression.
  const slow = judge([{ times: [900, 950, 940], budget: 500 }, { times: [1210, 1190, 1300], budget: 650 }]);
  assert.deepEqual([slow.over, slow.best_ms, slow.budget_ms], [true, 900, 500]);
  // The fastest run decides, not the median.
  assert.equal(judge([{ times: [499, 900, 950], budget: 500 }]).over, false);
  // Budgets follow the runner's speed both ways, within [MIN_SCALE, MAX_SCALE].
  assert.equal(runnerScale(CALIBRATION_REFERENCE_MS), 1);
  assert.equal(runnerScale(CALIBRATION_REFERENCE_MS * 0.75), 0.75);
  assert.equal(runnerScale(CALIBRATION_REFERENCE_MS * 1.5), 1.5);
  assert.equal(runnerScale(CALIBRATION_REFERENCE_MS / 100), MIN_SCALE);
  assert.equal(runnerScale(CALIBRATION_REFERENCE_MS * 100), MAX_SCALE);
});

test("every public view is probed through RLS and through the service role", async () => {
  const views = (await db.query(`select viewname from pg_views where schemaname = 'public'`)).rows.map((r) => r.viewname);
  const probes = await listProbes(db);
  for (const v of views) {
    assert.ok(probes.some((p) => p.object === v && p.role === "authenticated"), `${v} (rls)`);
    assert.ok(probes.some((p) => p.object === v && p.role === "service_role"), `${v} (service)`);
  }
});

test("every view and read RPC is within its budget", async (t) => {
  const calibration = await calibrate(db);
  const rows = await measure(db);
  t.diagnostic(
    `calibration ${calibration.toFixed(1)} ms (reference ${CALIBRATION_REFERENCE_MS} ms); runner scale per round: ` +
      rows.scales.map((s) => s.toFixed(2)).join(", "),
  );
  const shown = rows.filter((r, i) => i < 15 || r.best_ms > r.budget_ms / 2);
  t.diagnostic(`slowest 15, and any probe over half its budget (fastest of runs, PGlite):\n${formatTable(shown)}`);
  const retried = rows.filter((r) => r.rounds > 1);
  if (retried.length) t.diagnostic(`retried after the sweep: ${retried.map((r) => `${r.name} (${r.over ? "still over" : "within"})`).join(", ")}`);
  const over = rows.filter((r) => r.over);
  assert.deepEqual(
    over.map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms in each of ${r.rounds} rounds`),
    [],
    "over budget; fix the view, or add a BUDGETS entry with a reason if the cost is inherent",
  );
});

test("the second main user, in another zone, is within budget too", async () => {
  // Same views through RLS only: a zone-dependent plan should not hide here.
  const rows = await measure(db, { userId: MAIN_USERS[1].id, runs: 1, filter: (p) => p.role === "authenticated" });
  const over = rows.filter((r) => r.over);
  assert.deepEqual(over.map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms in each of ${r.rounds} rounds`), []);
});

test("the harness catches ST-107: the pre-fix app_tz breaks the budget", async () => {
  // Put back the app_tz(uuid) that scanned pg_timezone_names per call, time
  // the app_tz probe, then restore the current definition.
  const current = (
    await db.query(`select pg_get_functiondef('public.app_tz(uuid)'::regprocedure) d`)
  ).rows[0].d;
  await db.exec(await st107AppTz());
  try {
    // With the retries and the runner scale CI uses: neither may excuse it.
    const [row] = await measure(db, { runs: 1, filter: (p) => p.name === "app_tz(uuid) x1000" });
    assert.ok(row.over, `pre-fix app_tz x1000 took ${row.best_ms} ms, budget ${budgetFor(row.name)} ms (scaled ${row.budget_ms})`);
  } finally {
    await db.exec(current);
  }
  const [again] = await measure(db, { runs: 1, filter: (p) => p.name === "app_tz(uuid) x1000" });
  assert.ok(!again.over, `restored app_tz x1000: ${again.best_ms} ms`);
});

// ST-136: the sync capture triggers must not slow writes noticeably. Each
// hot write path is timed with the three statement triggers enabled and with
// them disabled (in the same rolled-back transaction shape), interleaved so
// drift hits both equally; the difference of medians is the capture's cost.
// PGlite budget, a tripwire like the rest: measured ~0.3-0.6 ms here, so a
// regression to a per-row scan of the log or a full-row compare on every
// insert would show.
const SYNC_CAPTURE_BUDGET_MS = 3;

test("ST-136: sync capture adds under its budget to the hot write paths", async (t) => {
  const probes = (await listProbes(db)).filter((p) => p.name === "insert set (rls)" || p.name === "insert prescription (rls)");
  assert.equal(probes.length, 2);
  const U = MAIN_USERS[0].id;
  const time = async (p, enabled) => {
    const table = p.object;
    await db.exec(`begin; ${enabled ? "" : `alter table public.${table} disable trigger zz_sync_ins;`}
                   set local role ${p.role}; select set_config('app.user_id', '${U}', true);`);
    const t0 = performance.now();
    try {
      await db.query(p.sql);
      return performance.now() - t0;
    } finally {
      await db.exec(`rollback;`);
    }
  };
  const median = (xs) => [...xs].sort((a, b) => a - b)[Math.floor(xs.length / 2)];
  for (const p of probes) {
    const on = [], off = [];
    await time(p, true); await time(p, false);
    for (let i = 0; i < 15; i++) { on.push(await time(p, true)); off.push(await time(p, false)); }
    const overhead = median(on) - median(off);
    t.diagnostic(`${p.name}: ${median(on).toFixed(2)} ms with capture, ${median(off).toFixed(2)} ms without (+${overhead.toFixed(2)} ms)`);
    assert.ok(overhead <= SYNC_CAPTURE_BUDGET_MS, `${p.name}: capture adds ${overhead.toFixed(2)} ms > ${SYNC_CAPTURE_BUDGET_MS} ms`);
  }
});

test("ST-136: an initial sync of a main user (~30k sets) completes, and the change log is bounded by rows", async (t) => {
  const U = MAIN_USERS[0].id;
  const t0 = performance.now();
  let cursor = {}, pages = 0, rows = 0, bytes = 0;
  const setKeys = new Set();
  for (;;) {
    await db.exec(`begin; set local role authenticated; select set_config('app.user_id', '${U}', true);`);
    let res;
    try {
      res = (await db.query(`select public.sync_pull($1::jsonb, 1000) p`, [JSON.stringify(cursor)])).rows[0].p;
    } finally {
      await db.exec(`rollback;`);
    }
    pages++; rows += res.changes.length; bytes += JSON.stringify(res).length;
    for (const ch of res.changes) if (ch.t === "sets" && ch.r !== null) setKeys.add(ch.k);
    cursor = res.cursor;
    if (res.done) break;
  }
  const ms = performance.now() - t0;
  const [{ entries, mine }] = (await db.query(`select count(*)::int entries, count(*) filter (where user_id = '${U}')::int mine from sync.changes`)).rows;
  t.diagnostic(`initial sync: ${rows} rows in ${pages} pages, ${(bytes / 1e6).toFixed(1)} MB JSON, ${(ms / 1000).toFixed(1)} s (PGlite); log ${entries} entries`);
  const want = (await db.query(`select id::text from sets where user_id = '${U}'`)).rows.map((r) => r.id);
  assert.equal(setKeys.size, want.length, `every set arrived (${setKeys.size} of ${want.length})`);
  assert.ok(want.every((k) => setKeys.has(k)), "the pulled set keys are this user's sets");
  assert.ok(ms < 60_000, `initial sync took ${ms.toFixed(0)} ms (PGlite tripwire 60 s)`);
  // Compacted: one entry per row per recipient, never one per write.
  assert.ok(mine <= rows, `${mine} entries for ${rows} rows`);
});

/** A view's query as a migration wrote it. */
async function viewQuery(name, migration, pattern) {
  const sql = await readFile(join(root, "supabase", "migrations", migration), "utf8");
  const m = sql.match(pattern);
  assert.ok(m, `old ${name} definition found in ${migration}`);
  return m[1];
}

/** Recreate a view as it was before a rewrite, from the migration that wrote it. */
async function oldView(name, migration, pattern, copy = `${name}_old`) {
  const query = await viewQuery(name, migration, pattern);
  await db.exec(`
    set search_path = public;
    create or replace view perf_seed.${copy} with (security_invoker = true) as ${query};
    reset search_path;
    grant usage on schema perf_seed to authenticated;
    grant select on perf_seed.${copy} to authenticated;`);
  return `perf_seed.${copy}`;
}

/**
 * Rows in a and not in b, and in b and not in a, as one user through RLS.
 * Each side is read once, into a temp table of this transaction, rather than
 * once per direction: the old definition is often the slow part (#139).
 */
async function diffAs(userId, a, b, where = "true") {
  await db.exec(`begin; set local role authenticated; select set_config('app.user_id', '${userId}', true);`);
  try {
    await db.exec(`create temp table diff_a on commit drop as select * from ${a} where ${where};
                   create temp table diff_b on commit drop as select * from ${b} where ${where};`);
    const q = (x, y) => `select count(*)::int n from (table ${x} except all table ${y}) d`;
    const total = (await db.query(`select count(*)::int n from diff_a`)).rows[0].n;
    return { total, onlyNew: (await db.query(q("diff_a", "diff_b"))).rows[0].n, onlyOld: (await db.query(q("diff_b", "diff_a"))).rows[0].n };
  } finally {
    await db.exec(`rollback;`);
  }
}

test("20261207052000: v_checkin_buckets returns the same rows as before the rewrite", async () => {
  // The old definition is quadratic per user, so compare on the noise users
  // (~165 check-ins each), which cover empty tags, several tags, null energy
  // and every bucket.
  const old = await oldView(
    "v_checkin_buckets",
    "20260916000000_checkin_redesign.sql",
    /create or replace view v_checkin_buckets with \(security_invoker = true\) as([\s\S]*?);/,
  );
  let rows = 0;
  for (const u of NOISE_USERS.slice(0, 4)) {
    const d = await diffAs(u.id, "public.v_checkin_buckets", old);
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `${u.id}: ${JSON.stringify(d)}`);
    rows += d.total;
  }
  const shape = (await db.query(`select count(*) filter (where tags = '{}')::int empty,
       count(*) filter (where cardinality(tags) > 1)::int multi, count(*) filter (where energy_n < checkins)::int null_energy
       from public.v_checkin_buckets`)).rows[0];
  assert.ok(rows > 100 && shape.empty > 0 && shape.multi > 0 && shape.null_energy > 0, JSON.stringify({ rows, ...shape }));
});

test("20261207053000: the strength views return the same rows as before the rewrite", async () => {
  const mig = "20261206010000_strength_views.sql";
  const flagsOld = await oldView("v_strength_fatigue_flags", mig,
    /create view v_strength_fatigue_flags with \(security_invoker = true\) as([\s\S]*?);\n/);
  const gateOld = await oldView("v_strength_gate_inputs", mig,
    /create view v_strength_gate_inputs with \(security_invoker = true\) as([\s\S]*?);\n/);
  const flags = new Set();
  for (const u of [...MAIN_USERS, ...NOISE_USERS]) {
    const d = await diffAs(u.id, "public.v_strength_fatigue_flags", flagsOld);
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `fatigue flags, ${u.id}: ${JSON.stringify(d)}`);
  }
  for (const r of (await db.query(`select distinct flag from public.v_strength_fatigue_flags`)).rows) flags.add(r.flag);
  // The old gate view is the quadratic one: each row runs correlated
  // subqueries over CTEs, 25-40 ms a row here, so every noise-user baseline
  // (~5,000) took about 9 minutes on CI (#139). So compare a sample of each
  // noise user's baselines, and the main user through MCP's own four-week
  // window. The sample is every SAMPLE_EVERY-th day counted back from today,
  // as the dataset is dated (prime to 7, so it cycles through the weekdays),
  // plus every day the user trained a planned day late: the date bound on
  // working_sets_done_vs_plan bites only for a baseline on such a day, and
  // they are ~3% of sessions, so a periodic sample alone can miss them all.
  // A date filter reaches the old view's baseline rows before their
  // subqueries run; each sampled baseline still reads every session after
  // it. The branch checks below count exactly the compared rows.
  const SAMPLE_EVERY = 29;
  const noise = NOISE_USERS.map((u) => `'${u.id}'`).join(",");
  const lateDays = new Map((await db.query(`
      select s.user_id::text, array_agg(distinct to_char((s.started_at at time zone public.app_tz(s.user_id))::date, 'YYYY-MM-DD')) days
        from public.sessions s join public.planned_workouts w on w.id = s.planned_workout_id
       where s.user_id in (${noise}) and (s.started_at at time zone public.app_tz(s.user_id))::date > w.scheduled_date
       group by s.user_id`)).rows.map((r) => [r.user_id, r.days]));
  const sampleOf = (userId) =>
    `((current_date - baseline_date) % ${SAMPLE_EVERY} = 0 or baseline_date = any('{${(lateDays.get(userId) ?? []).join(",")}}'::date[]))`;
  let gates = 0;
  for (const u of NOISE_USERS) {
    const d = await diffAs(u.id, "public.v_strength_gate_inputs", gateOld, sampleOf(u.id));
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `gate inputs, ${u.id}: ${JSON.stringify(d)}`);
    gates += d.total;
  }
  const main = await diffAs(MAIN_USERS[0].id, "public.v_strength_gate_inputs", gateOld, "baseline_date >= current_date - 28");
  assert.deepEqual([main.onlyNew, main.onlyOld], [0, 0], `gate inputs, main user: ${JSON.stringify(main)}`);
  assert.ok(gates > 100 && main.total > 10, `rows compared: ${gates} + ${main.total}`);
  // The comparison means something only if the compared rows reach every branch.
  const compared = NOISE_USERS.map((u) => `(user_id = '${u.id}' and ${sampleOf(u.id)})`).join(" or ");
  const cover = (await db.query(`select count(*) filter (where rep_pr_at_load)::int pr,
      count(*) filter (where rpe_drop_at_load)::int rpe_drop, count(*) filter (where rpe_drop_at_load = false)::int rpe_same,
      count(*) filter (where rpe_comparable_n = 0)::int rpe_none, count(*) filter (where working_sets_done_vs_plan > 0)::int vs_plan,
      count(*) filter (where e1rm_best3_baseline_kg is null)::int no_e1rm
      from public.v_strength_gate_inputs where ${compared}`)).rows[0];
  // The date bound excludes something for a compared baseline that has, in
  // its session or later, a set done for a planned day dated before it.
  cover.date_bound = (await db.query(`
      with lift_sessions as (
        select user_id, exercise_id, session_id, min(performed_at) as performed_at
          from public.v_live_sets where set_type = 'working' and reps > 0
         group by user_id, exercise_id, session_id)
      select count(*)::int n from (select * from public.v_strength_gate_inputs where ${compared}) g
       where exists (
           select 1 from public.v_live_sets v
             join lift_sessions ls on ls.user_id = v.user_id and ls.exercise_id = v.exercise_id and ls.session_id = v.session_id
             join public.prescriptions p on p.id = v.prescription_id
             join public.v_plan_workouts w on w.id = p.planned_workout_id
            where v.user_id = g.user_id and v.exercise_id = g.exercise_id
              and v.set_type = 'working' and v.reps > 0 and p.set_type = 'working' and p.tracking = 'reps'
              and (ls.performed_at, ls.session_id) >= (g.baseline_performed_at, g.baseline_session_id)
              and w.scheduled_date < g.baseline_date)`)).rows[0].n;
  for (const [k, v] of Object.entries(cover)) assert.ok(v > 0, `gate branch ${k} not exercised: ${JSON.stringify(cover)}`);
  assert.ok(flags.size >= 2, `fatigue flag kinds exercised: ${[...flags]}`);
});

test("ST-139: the Garmin data reaches every model-eligibility case", async () => {
  // Cross-source copies after the backfill: efforts with duplicates, copies
  // the athlete discarded (still counted), and efforts whose copies disagree
  // (garmin_api is not model-eligible), so the views that read
  // v_activity_model_eligibility are timed on every branch of it.
  const cover = (await db.query(`
    select (select count(*)::int from public.v_activity_model_eligibility where cardinality(origins) > 1) mixed,
           (select count(*)::int from public.v_activity_model_eligibility where not model_eligible) withheld,
           (select count(*)::int from public.v_activity_model_eligibility where model_eligible) eligible,
           (select count(*)::int from public.activities d join public.v_live_activities c on c.id = d.duplicate_of
             where d.discarded_at is not null) discarded_copies`)).rows[0];
  for (const [k, v] of Object.entries(cover)) assert.ok(v > 0, `case ${k} not in the data: ${JSON.stringify(cover)}`);
});

test("20261208190100: v_activity_descent returns the same rows as before the rewrite", async () => {
  // Its windows partition by (activity_id, user_id) now, so the service
  // role's user_id filter reaches below them; an activity has one owner.
  const old = await oldView(
    "v_activity_descent",
    "20261207020200_activity_laps_streams.sql",
    /create or replace view v_activity_descent with \(security_invoker = true\) as([\s\S]*?);\n/,
  );
  let rows = 0;
  for (const u of [MAIN_USERS[0], ...NOISE_USERS.slice(0, 3)]) {
    const d = await diffAs(u.id, "public.v_activity_descent", old);
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `${u.id}: ${JSON.stringify(d)}`);
    rows += d.total;
  }
  assert.ok(rows > 400, `rows compared: ${rows}`);
});

/** Every public view that reads v_activity_model_eligibility, directly or through another view. */
async function eligibilityReaders() {
  return (await db.query(`
    with recursive readers(oid) as (
      select r.ev_class from pg_depend d join pg_rewrite r on r.oid = d.objid
       where d.refobjid = 'public.v_activity_model_eligibility'::regclass and r.ev_class <> d.refobjid
      union
      select r.ev_class from readers x join pg_depend d on d.refobjid = x.oid join pg_rewrite r on r.oid = d.objid
       where r.ev_class <> x.oid)
    select c.relname from readers x join pg_class c on c.oid = x.oid
     where c.relnamespace = 'public'::regnamespace order by 1`)).rows.map((r) => r.relname);
}

/** The planner's row estimate for the main lifter's live activities, and the real count. */
async function liveActivityEstimate() {
  const U = MAIN_USERS[0].id;
  const [{ "QUERY PLAN": plan }] = (await db.query(`explain (format json) select * from public.v_live_activities where user_id = '${U}'`)).rows;
  const [{ n }] = (await db.query(`select count(*)::int n from public.v_live_activities where user_id = '${U}'`)).rows;
  return { estimated: plan[0].Plan["Plan Rows"], actual: n };
}

/**
 * #140 and #175, run by `before` on the dataset as seeded, without
 * statistics: time every eligibility reader (views and functions), compare the
 * rewritten views and training_picture_today with the definitions they
 * replaced, and keep the main lifter's rows of every reader and their Today.
 * Then ANALYZE and read those again in the same transaction (one now(), which
 * the run views' 56-day bound reads), so only the statistics differ between
 * the reads.
 */
async function eligibilityWithoutStatistics() {
  const [{ n: stats }] = (await db.query(`select count(*)::int n from pg_statistic where starelid = 'public.activities'::regclass`)).rows;
  const before = await liveActivityEstimate();
  const readers = await eligibilityReaders();
  const timed = await measure(db, { runs: 2, filter: (p) => readers.includes(p.object), budgetOf: () => NO_STATS_BUDGET_MS });
  // The old definitions are quadratic per athlete without statistics (seconds
  // for a main lifter), so compare on noise users here, one per time zone;
  // with statistics, the parity test compares every user.
  const old = {};
  for (const [v, migration] of Object.entries(ELIGIBILITY_REWRITES)) {
    old[v] = await oldView(v, migration, new RegExp(`create or replace view ${v} with \\(security_invoker = true\\) as([\\s\\S]*?);\\n`));
  }
  const parity = [];
  for (const [v, o] of Object.entries(old)) {
    for (const u of NOISE_USERS.slice(0, 4)) parity.push({ view: v, user: u.id, ...(await parityAs(u.id, v, o)) });
  }
  // #175: the functions that read the view, each against its own budget (the
  // one it has with statistics), and training_picture_today against TP-12's
  // definition for every user (seconds per main lifter, the old way).
  const functions = await eligibilityFunctions();
  const clientCallable = await clientCallableFunctions(functions);
  const fnTimed = await measure(db, { runs: 2, filter: (p) => functions.includes(p.object) });
  await oldToday();
  const today = [];
  for (const u of [...MAIN_USERS, ...NOISE_USERS]) today.push({ user: u.id, ...(await todayAs(u.id)) });
  const paramsOnce = await todayWithOldViews();
  const U = MAIN_USERS[0].id;
  const analyzed = [];
  let after, todayBefore, todayAfter;
  // The main lifter's Today through RLS, inside the transaction below.
  const todayNow = async () => {
    await db.exec(`set local role authenticated; select set_config('app.user_id', '${U}', true);`);
    try {
      return (await db.query(`select public.training_picture_today('${U}') today, perf_seed.today_statements_new('${U}') statements`)).rows[0];
    } finally {
      await db.exec(`reset role; select set_config('app.user_id', '', true);`);
    }
  };
  await db.exec(`begin;`);
  try {
    for (const v of readers) {
      await db.exec(`create temp table nostats_${v} on commit drop as select * from public.${v} where user_id = '${U}';`);
    }
    todayBefore = await todayNow();
    await db.exec(`analyze;`);
    after = await liveActivityEstimate();
    todayAfter = await todayNow();
    for (const v of readers) {
      const q = (x, y) => `select count(*)::int n from (${x} except all ${y}) d`;
      const now = `select * from public.${v} where user_id = '${U}'`;
      const [{ n: total }] = (await db.query(`select count(*)::int n from nostats_${v}`)).rows;
      const [{ n: onlyBefore }] = (await db.query(q(`table nostats_${v}`, now))).rows;
      const [{ n: onlyAfter }] = (await db.query(q(now, `table nostats_${v}`))).rows;
      analyzed.push({ view: v, total, onlyBefore, onlyAfter });
    }
    await db.exec(`commit;`);
  } catch (e) {
    await db.exec(`rollback;`).catch(() => {});
    throw e;
  }
  return {
    stats, before, after, readers, timed, old, parity, analyzed, functions, clientCallable, fnTimed, today, todayBefore,
    todayAfter, paramsOnce,
  };
}

/**
 * The functions among `names` that anon or authenticated may execute, as the
 * migrations leave the grants. Only those have an RLS path to time; one that
 * no client may call (TP-9's check-back measurements, run by the scheduler or
 * an operator as the service role) is timed as the service role alone.
 */
async function clientCallableFunctions(names) {
  if (names.length === 0) return [];
  return (await db.query(`
    select distinct p.proname from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.proname = any(string_to_array($1, ','))
       and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))
     order by 1`, [names.join(",")])).rows.map((r) => r.proname);
}

/** Every public function whose body reads v_activity_model_eligibility (comments aside). */
async function eligibilityFunctions() {
  return (await db.query(`
    select distinct p.proname from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and regexp_replace(p.prosrc, '--[^\\n]*', '', 'g') ~ 'v_activity_model_eligibility'
     order by 1`)).rows.map((r) => r.proname);
}

/**
 * #175: training_picture_today as TP-12 left it, as
 * perf_seed.training_picture_today_old; and the two statements 20261209040000
 * rewrote, old and new, each pair in a function of its own
 * (perf_seed.today_statements_old/_new) that returns what they compute. The
 * first statement reaches the Today JSON only through a phase that is ready to
 * move (verdict row 7), which the dataset never has, so it is compared here.
 */
async function oldToday() {
  const file = await readFile(join(root, "supabase", "migrations", TODAY_REWRITE), "utf8");
  const m = file.match(/create or replace function public\.training_picture_today\(p_user uuid\)([\s\S]*?\n\$\$);/);
  assert.ok(m, `old training_picture_today found in ${TODAY_REWRITE}`);
  const [{ src }] = (await db.query(`select prosrc src from pg_proc where oid = 'public.training_picture_today(uuid)'::regprocedure`)).rows;
  const statements = (body, version) => {
    const found = Object.entries(TODAY_STATEMENTS).map(([k, re]) => {
      const s = body.match(re);
      assert.ok(s, `${k} statement found in the ${version} training_picture_today`);
      return s[0];
    });
    return `
      create or replace function perf_seed.today_statements_${version}(p_user uuid) returns jsonb
      language plpgsql stable set search_path = public, pg_temp as $f$
      declare v_tz text; v_today date; v_week date; v_base jsonb; v_ineligible_runs date[]; v_origin jsonb;
      begin
        v_tz := public.app_tz(p_user);
        v_today := public.guardrail_today(p_user);
        v_week := date_trunc('week', v_today::timestamp)::date;
        v_base := public.guardrail_run_baseline(p_user, v_today);
        ${found.join("\n")}
        -- array_agg has no order (the function reads it as a set), so sort it.
        return jsonb_build_object('ineligible_runs', (select coalesce(jsonb_agg(d order by d), '[]') from unnest(v_ineligible_runs) d),
                                  'origin', v_origin);
      end $f$;
      grant execute on function perf_seed.today_statements_${version}(uuid) to authenticated;`;
  };
  await db.exec(`
    create or replace function perf_seed.training_picture_today_old(p_user uuid) ${m[1]};
    grant usage on schema perf_seed to authenticated;
    grant execute on function perf_seed.training_picture_today_old(uuid) to authenticated;
    ${statements(m[1], "old")}
    ${statements(src, "new")}`);
}

/** training_picture_today and its two statements, new and old, as one user through RLS, in one statement (one now()). */
async function todayAs(userId) {
  await db.exec(`begin; set local role authenticated; select set_config('app.user_id', '${userId}', true);`);
  try {
    return (await db.query(`select public.training_picture_today('${userId}') new, perf_seed.training_picture_today_old('${userId}') old,
        perf_seed.today_statements_new('${userId}') statements_new, perf_seed.today_statements_old('${userId}') statements_old`)).rows[0];
  } finally {
    await db.exec(`rollback;`);
  }
}

const paramsOncePattern = (v) => new RegExp(`create or replace view (?:public\\.)?${v} with \\(security_invoker = true\\) as([\\s\\S]*?);\\n`);

/**
 * #227: every perf user's Today through RLS, now and with the definitions
 * 20261222100000 replaced put back in public, so each reader below the
 * function takes them too. One transaction (one now()), rolled back.
 */
async function todayWithOldViews() {
  const users = [...MAIN_USERS, ...NOISE_USERS].map((u) => u.id);
  const read = async () => {
    const out = {};
    await db.exec(`set local role authenticated;`);
    for (const id of users) {
      await db.query(`select set_config('app.user_id', $1, true)`, [id]);
      out[id] = (await db.query(`select public.training_picture_today($1) today`, [id])).rows[0].today;
    }
    await db.exec(`reset role;`);
    return out;
  };
  await db.exec(`begin;`);
  try {
    const now = await read();
    await db.exec(`set local search_path = public;`);
    for (const [v, migration] of Object.entries(PARAMS_ONCE_REWRITES)) {
      const before = (await db.query(`select pg_get_viewdef('public.${v}'::regclass) d`)).rows[0].d;
      await db.exec(`create or replace view public.${v} with (security_invoker = true) as ${await viewQuery(v, migration, paramsOncePattern(v))};`);
      assert.notEqual((await db.query(`select pg_get_viewdef('public.${v}'::regclass) d`)).rows[0].d, before, `${v}: the old definition is back`);
    }
    return { now, old: await read() };
  } finally {
    await db.exec(`rollback;`);
  }
}

test("20261222100000: training_picture_today and the rewritten views return the same as before, with and without statistics", async () => {
  for (const [label, r] of [["without statistics", noStats.paramsOnce], ["with statistics", await todayWithOldViews()]]) {
    assert.equal(Object.keys(r.now).length, MAIN_USERS.length + NOISE_USERS.length);
    for (const id of Object.keys(r.now)) assert.deepEqual(r.now[id], r.old[id], `${id}, ${label}: the Today JSON`);
  }
  // The Today JSON shows one week of each view, so compare every row too, all
  // users in one read as the service role: the windows must keep each
  // athlete's values to that athlete.
  for (const [v, migration] of Object.entries(PARAMS_ONCE_REWRITES)) {
    const old = await oldView(v, migration, paramsOncePattern(v), `${v}_before_params_once`);
    await db.exec(`begin;`);
    try {
      await db.exec(`grant select on ${old} to service_role; set local role service_role;
                     create temp table params_new on commit drop as select * from public.${v};
                     create temp table params_old on commit drop as select * from ${old};`);
      const n = async (q) => (await db.query(`select count(*)::int n from (${q}) d`)).rows[0].n;
      const onlyNew = await n(`table params_new except all table params_old`);
      const onlyOld = await n(`table params_old except all table params_new`);
      assert.deepEqual([onlyNew, onlyOld], [0, 0], `${v}: rows only in the new and only in the old definition`);
      assert.equal(await n(`select distinct user_id from params_new`), MAIN_USERS.length + NOISE_USERS.length, `${v}: every user has rows`);
    } finally {
      await db.exec(`rollback;`);
    }
  }
  // The comparison means something only if the rewritten parts produced
  // something: estimated loads on both sides, and planned loads from a
  // training max as well as fixed ones.
  const cover = (await db.query(`select
      (select count(load_au_est)::int from public.v_strength_session_load) strength_estimates,
      (select count(load_au_est)::int from public.v_endurance_session_load) endurance_estimates,
      (select count(a.prescribed_load_kg)::int from public.v_adherence a join public.prescriptions p on p.id = a.prescription_id
        where p.load_kg is null and p.load_pct_tm is not null) tm_loads,
      (select count(*)::int from public.v_adherence a join public.prescriptions p on p.id = a.prescription_id where p.load_kg is not null) fixed_loads`)).rows[0];
  for (const [k, n] of Object.entries(cover)) assert.ok(n > 0, `case ${k} not in the data: ${JSON.stringify(cover)}`);
});

test("#140: without statistics, every view that reads v_activity_model_eligibility is within 1 s", (t) => {
  const { stats, before, after, readers, timed } = noStats;
  // The probe means something only if the planner was blind, as after a bulk
  // load: no statistics on activities, so it expected almost none of the
  // lifter's live activities (the default IS NULL selectivity, twice), and
  // ANALYZE corrected that.
  assert.equal(stats, 0, "activities had statistics before ANALYZE");
  assert.ok(before.estimated <= 10 && before.actual >= 500, `expected ${before.estimated} of ${before.actual} live activities`);
  assert.ok(after.estimated >= before.actual / 2, `after ANALYZE: expected ${after.estimated} of ${after.actual}`);
  // Found from the catalog, so a new reader is timed here with no list to
  // update; these are the ones #140 measured.
  for (const v of ["v_endurance_session_load", "v_training_gaps", "v_weekly_session_load", "v_legs_weekly",
                   "v_run_best_efforts", "v_run_domain_time", "v_anchor_candidates"]) {
    assert.ok(readers.includes(v), `${v} reads v_activity_model_eligibility: ${readers}`);
  }
  for (const v of readers) {
    for (const role of ["rls", "service"]) assert.ok(timed.some((r) => r.name === `${v} (${role})`), `${v} (${role}) timed`);
  }
  t.diagnostic(
    `the lifter's live activities: ${before.actual}; the planner expected ${before.estimated} without statistics, ` +
      `${after.estimated} after ANALYZE. Without statistics, budget ${NO_STATS_BUDGET_MS} ms at runner scale ` +
      `${timed.scales.map((s) => s.toFixed(2)).join(", ")} (fastest of runs, PGlite):\n${formatTable(timed)}`,
  );
  assert.deepEqual(
    timed.filter((r) => r.over).map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms in each of ${r.rounds} rounds`),
    [],
    "over budget without statistics: read v_activity_model_eligibility in a LATERAL subquery with OFFSET 0, never a join (20261209020000)",
  );
});

test("20261209020000: the eligibility readers return the same rows as before the rewrite, with and without statistics", async () => {
  // Without statistics: noise users, old against new; the main lifter's rows
  // of every reader, before ANALYZE against after it.
  for (const d of noStats.parity) {
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `${d.view}, ${d.user}, without statistics: ${JSON.stringify(d)}`);
  }
  for (const d of noStats.analyzed) {
    assert.deepEqual([d.onlyBefore, d.onlyAfter], [0, 0], `${d.view}, main lifter, before and after ANALYZE: ${JSON.stringify(d)}`);
    assert.ok(d.total > 0, `${d.view}: the main lifter has rows`);
  }
  // With statistics: every user, old against new.
  const compared = {};
  for (const [v, old] of Object.entries(noStats.old)) {
    for (const u of [...MAIN_USERS, ...NOISE_USERS]) {
      // 20261229230000 counts each run in the zones of its own day; the body before read today's.
      const now = v === "v_run_domain_time" ? "(select to_jsonb(z) - 'zones_of' as r from public.v_run_domain_time_zones z where z.zones_of = 'now') x" : null;
      const d = now ? await diffAs(u.id, now, `(select to_jsonb(o) as r from ${old} o) x`) : await parityAs(u.id, v, old);
      assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `${v}, ${u.id}: ${JSON.stringify(d)}`);
      compared[v] = (compared[v] ?? 0) + d.total;
    }
  }
  const withoutStats = {};
  for (const d of noStats.parity) withoutStats[d.view] = (withoutStats[d.view] ?? 0) + d.total;
  for (const v of Object.keys(noStats.old)) {
    assert.ok(compared[v] > 0 && withoutStats[v] > 0, `${v}: rows compared ${compared[v]} with statistics, ${withoutStats[v]} without`);
  }
  // The comparison means something only if the rows reach both answers: the
  // main lifter's do (noise users' best efforts are all withheld).
  const U = MAIN_USERS[0].id;
  const cover = (await db.query(`select
      (select count(*) filter (where model_eligible) from public.v_endurance_session_load where user_id = '${U}')::int load_eligible,
      (select count(*) filter (where not model_eligible) from public.v_endurance_session_load where user_id = '${U}')::int load_withheld,
      (select count(*) filter (where model_eligible) from public.v_run_best_efforts where user_id = '${U}')::int bests_eligible,
      (select count(*) filter (where not model_eligible) from public.v_run_best_efforts where user_id = '${U}')::int bests_withheld,
      (select count(*) filter (where model_eligible) from public.v_run_domain_time where user_id = '${U}')::int domains_eligible,
      (select count(*) filter (where not model_eligible) from public.v_run_domain_time where user_id = '${U}')::int domains_withheld,
      (select count(*) filter (where runs > 0 and withheld_runs = 0) from public.v_legs_weekly where user_id = '${U}')::int legs_eligible,
      (select count(*) filter (where withheld_runs > 0) from public.v_legs_weekly where user_id = '${U}')::int legs_withheld,
      (select count(*) filter (where withheld_runs > 0) from public.v_anchor_candidates where user_id = '${U}')::int anchors_withheld`)).rows[0];
  for (const [k, n] of Object.entries(cover)) assert.ok(n > 0, `case ${k} not in the data: ${JSON.stringify(cover)}`);
});

// #132: guardrail_safety reads the athlete's resting HR from
// v_wellness_signals. The lifter's nights are Garmin's (garmin_api), withheld
// from the model by default, so the rule's read finds no row it may use and
// the sweep above times that path. Cleared for this athlete (an operator's
// data_origin_overrides row, as in production), the newest night reaches
// gr_illness: both probes are timed again on that path, against the same
// budget.
test("#132: guardrail_safety reads the lifter's resting HR within its budget, Garmin cleared or not", async (t) => {
  const U = MAIN_USERS[0].id;
  const usable = async () => (await db.query(`
    select count(*)::int n from public.v_wellness_signals
     where user_id = '${U}' and item = 'resting_hr_bpm' and evaluable and model_eligible
       and latest_day >= today - 1`)).rows[0].n;
  assert.equal(await usable(), 0, "Garmin is withheld by default: no night reaches the rule");
  await db.query(`insert into public.data_origin_overrides (user_id, origin, model_eligible, reason)
                  values ('${U}', 'garmin_api', true, 'view-perf #132')`);
  try {
    assert.equal(await usable(), 1, "cleared: an evaluable night from today or yesterday reaches the rule");
    const rows = await measure(db, { filter: (p) => p.object === "guardrail_safety" });
    t.diagnostic(`guardrail_safety, Garmin cleared:\n${formatTable(rows)}`);
    assert.deepEqual(rows.map((r) => r.role).sort(), ["authenticated", "service_role"]);
    assert.deepEqual(
      rows.filter((r) => r.over).map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms in each of ${r.rounds} rounds`),
      [],
    );
  } finally {
    await db.query(`delete from public.data_origin_overrides where user_id = '${U}' and reason = 'view-perf #132'`);
  }
});

test("#175: without statistics, every function that reads v_activity_model_eligibility is within its budget", (t) => {
  const { functions, clientCallable, fnTimed } = noStats;
  // Found from function bodies, so a new reader is timed here with no list to
  // update; it needs a probe (listProbes) to be timed at all. A function a
  // client may execute needs both probes. One no client may execute (its
  // grants say so, checked here) has no RLS path, and is timed as the service
  // role, the role an operator runs it as.
  assert.ok(functions.includes("training_picture_today"), `training_picture_today reads v_activity_model_eligibility: ${functions}`);
  assert.ok(clientCallable.includes("training_picture_today"), "the Today read is a client read: both probes");
  for (const f of functions) {
    const roles = clientCallable.includes(f) ? ["rls", "service"] : ["service"];
    for (const role of roles) assert.ok(fnTimed.some((r) => r.name === `${f} (${role})`), `${f} (${role}) has a probe and was timed`);
  }
  t.diagnostic(
    `without statistics, each against its own budget at runner scale ${fnTimed.scales.map((s) => s.toFixed(2)).join(", ")} ` +
      `(fastest of runs, PGlite):\n${formatTable(fnTimed)}`,
  );
  assert.deepEqual(
    fnTimed.filter((r) => r.over).map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms in each of ${r.rounds} rounds`),
    [],
    "over budget without statistics: read v_activity_model_eligibility in a LATERAL subquery with OFFSET 0, never a join (20261209040000)",
  );
});

const withoutPlannedRun = ({ running_hold: _, ...today }) => ({
  ...today,
  unknown: today.unknown.filter((x) => x !== "planned_runs"),
  lines: today.lines.map((l) => (l.line === "today" ? { ...l, run: null, run_state: null, missing: null } : l)),
});

test("20261209040000: training_picture_today returns the same JSON as before the rewrite, with and without statistics", async () => {
  const same = (r, label) => {
    // ST-53 (20261225080000) fills the Today line's run from the running coach's
    // plan each seeded athlete has, every day; the old body never knew one.
    // Those fields are checked here, and everything else must be the same.
    const line = r.new.lines.find((l) => l.line === "today");
    assert.deepEqual([line.run.length, line.run_state, line.missing, r.new.unknown], [1, "planned", null, ["deliveries"]], `${label}: today's planned run`);
    // running_hold (20261225120000) is newer too; validate-db holds what it says.
    assert.ok("running_hold" in r.new && !("running_hold" in r.old), `${label}: only the new body says whether running is held`);
    assert.deepEqual(withoutPlannedRun(r.new), withoutPlannedRun(r.old), `${label}: the Today JSON`);
    assert.deepEqual(r.statements_new, r.statements_old, `${label}: the two rewritten statements`);
  };
  // Without statistics: every user, old against new.
  for (const r of noStats.today) same(r, `${r.user}, without statistics`);
  // The main lifter, before and after ANALYZE in one transaction (one now()).
  assert.deepEqual(noStats.todayBefore, noStats.todayAfter, "main lifter, before and after ANALYZE");
  // With statistics: every user, old against new.
  for (const u of [...MAIN_USERS, ...NOISE_USERS]) same({ user: u.id, ...(await todayAs(u.id)) }, `${u.id}, with statistics`);
  // The comparison means something only if the rewritten statements found
  // something: withheld runs in the phase gates' window, this week's
  // attribution, and a spike-cap baseline with both withheld and eligible runs.
  const { today, statements } = noStats.todayAfter;
  const legs = today.lines.find((l) => l.line === "legs");
  const cover = {
    ineligible_runs: statements.ineligible_runs.length,
    attribution: statements.origin.attribution.length,
    baseline_withheld: statements.origin.baseline_withheld_runs,
    baseline_eligible: legs.baseline_runs - legs.baseline_withheld_runs,
  };
  for (const [k, n] of Object.entries(cover)) assert.ok(n > 0, `case ${k} not in the data: ${JSON.stringify(cover)}`);
  assert.deepEqual(legs.attribution, statements.origin.attribution, "the legs line shows the statement's attribution");
});

test("20261229020000: three years of runs with 1 s power cost the critical power reads nothing: only 56 days are read", async (t) => {
  const U = `'${MAIN_USERS[0].id}'`;
  // Beside the last weeks' (tp6Sql), one run every three days before them.
  await db.exec(`${powerRunsSql(U, 350, "3 days", "py").replaceAll("interval '30 hours'", "interval '57 days'")} analyze activities; analyze activity_streams;`);
  const [{ n }] = (await db.query(`select count(*)::int n from activity_streams where user_id = ${U} and channel = 'power'`)).rows;
  assert.ok(n >= 350, `${n} runs with power`);
  const rows = await measure(db, { filter: (p) => ["v_run_best_efforts", "v_run_domain_time", "v_anchor_candidates"].includes(p.object) });
  t.diagnostic(`${n} runs with power:\n${formatTable(rows)}`);
  assert.deepEqual(rows.filter((r) => r.over).map((r) => `${r.name}: ${r.best_ms} ms > ${r.budget_ms} ms`), []);
  const cp = (await db.query(`select method, supporting_runs from v_anchor_candidates where user_id = ${U} and anchor = 'critical_power'`)).rows;
  assert.deepEqual(cp, [{ method: "cp_floor", supporting_runs: 2 }], "and there was a critical power to work out");
});
