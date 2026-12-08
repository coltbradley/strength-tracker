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
  MAIN_USERS,
  NOISE_USERS,
} from "./view-perf.mjs";
import { root } from "./lib/pglite-chain.mjs";

let db;
let counts;

before(async () => {
  db = await bootDatabase();
  counts = await seedDataset(db);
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
  const rows = await measure(db);
  t.diagnostic(`slowest 15 (median of runs, PGlite):\n${formatTable(rows, 15)}`);
  const over = rows.filter((r) => r.over);
  assert.deepEqual(
    over.map((r) => `${r.name}: ${r.median_ms} ms > ${r.budget_ms} ms`),
    [],
    "over budget; fix the view, or add a BUDGETS entry with a reason if the cost is inherent",
  );
});

test("the second main user, in another zone, is within budget too", async () => {
  // Same views through RLS only: a zone-dependent plan should not hide here.
  const rows = await measure(db, { userId: MAIN_USERS[1].id, runs: 1, filter: (p) => p.role === "authenticated" });
  const over = rows.filter((r) => r.over);
  assert.deepEqual(over.map((r) => `${r.name}: ${r.median_ms} ms`), []);
});

test("the harness catches ST-107: the pre-fix app_tz breaks the budget", async () => {
  // Put back the app_tz(uuid) that scanned pg_timezone_names per call, time
  // the app_tz probe, then restore the current definition.
  const current = (
    await db.query(`select pg_get_functiondef('public.app_tz(uuid)'::regprocedure) d`)
  ).rows[0].d;
  await db.exec(await st107AppTz());
  try {
    const [row] = await measure(db, { runs: 1, filter: (p) => p.name === "app_tz(uuid) x1000" });
    assert.ok(row.over, `pre-fix app_tz x1000 took ${row.median_ms} ms, budget ${budgetFor(row.name)} ms`);
  } finally {
    await db.exec(current);
  }
  const [again] = await measure(db, { runs: 1, filter: (p) => p.name === "app_tz(uuid) x1000" });
  assert.ok(!again.over, `restored app_tz x1000: ${again.median_ms} ms`);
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

/** Recreate a view as it was before a rewrite, from the migration that wrote it. */
async function oldView(name, migration, pattern) {
  const sql = await readFile(join(root, "supabase", "migrations", migration), "utf8");
  const m = sql.match(pattern);
  assert.ok(m, `old ${name} definition found in ${migration}`);
  await db.exec(`
    set search_path = public;
    create or replace view perf_seed.${name}_old with (security_invoker = true) as ${m[1]};
    reset search_path;
    grant usage on schema perf_seed to authenticated;
    grant select on perf_seed.${name}_old to authenticated;`);
  return `perf_seed.${name}_old`;
}

/** Rows in a and not in b, and in b and not in a, as one user through RLS. */
async function diffAs(userId, a, b, where = "true") {
  await db.exec(`begin; set local role authenticated; select set_config('app.user_id', '${userId}', true);`);
  try {
    const q = (x, y) => `select count(*)::int n from (select * from ${x} where ${where} except all select * from ${y} where ${where}) d`;
    const total = (await db.query(`select count(*)::int n from ${a} where ${where}`)).rows[0].n;
    return { total, onlyNew: (await db.query(q(a, b))).rows[0].n, onlyOld: (await db.query(q(b, a))).rows[0].n };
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
  // The old gate view is the quadratic one: every baseline for the noise
  // users, and the main user through MCP's own four-week window.
  let gates = 0;
  for (const u of NOISE_USERS) {
    const d = await diffAs(u.id, "public.v_strength_gate_inputs", gateOld);
    assert.deepEqual([d.onlyNew, d.onlyOld], [0, 0], `gate inputs, ${u.id}: ${JSON.stringify(d)}`);
    gates += d.total;
  }
  const main = await diffAs(MAIN_USERS[0].id, "public.v_strength_gate_inputs", gateOld, "baseline_date >= current_date - 28");
  assert.deepEqual([main.onlyNew, main.onlyOld], [0, 0], `gate inputs, main user: ${JSON.stringify(main)}`);
  assert.ok(gates > 100 && main.total > 10, `rows compared: ${gates} + ${main.total}`);
  // The comparison means something only if the data reaches every branch.
  const cover = (await db.query(`select count(*) filter (where rep_pr_at_load)::int pr,
      count(*) filter (where rpe_drop_at_load)::int rpe_drop, count(*) filter (where rpe_drop_at_load = false)::int rpe_same,
      count(*) filter (where rpe_comparable_n = 0)::int rpe_none, count(*) filter (where working_sets_done_vs_plan > 0)::int vs_plan,
      count(*) filter (where e1rm_best3_baseline_kg is null)::int no_e1rm
      from public.v_strength_gate_inputs where user_id in (${NOISE_USERS.map((u) => `'${u.id}'`).join(",")})`)).rows[0];
  // A planned day trained after its own date is the one case the date bound
  // on working_sets_done_vs_plan excludes anything.
  cover.late_days = (await db.query(`select count(*)::int n from public.sessions s
      join public.planned_workouts w on w.id = s.planned_workout_id
      where (s.started_at at time zone public.app_tz(s.user_id))::date > w.scheduled_date
        and s.user_id in (${NOISE_USERS.map((u) => `'${u.id}'`).join(",")})`)).rows[0].n;
  for (const [k, v] of Object.entries(cover)) assert.ok(v > 0, `gate branch ${k} not exercised: ${JSON.stringify(cover)}`);
  assert.ok(flags.size >= 2, `fatigue flag kinds exercised: ${[...flags]}`);
});
