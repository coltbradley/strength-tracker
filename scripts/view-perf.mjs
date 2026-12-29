#!/usr/bin/env node
// Performance budget for every view and read RPC, on production-shaped data.
//
//   npm --prefix scripts ci
//   node scripts/build-exercise-seed.mjs     # the dataset draws from the seed
//   node scripts/view-perf.mjs               # table of every object, exit 1 on a breach
//   node scripts/view-perf.mjs --json out.json
//   node --test scripts/view-perf.test.mjs   # the same budgets, as CI runs them
//
// Why this exists: ST-107 (docs/decisions.md, 2026-12-06). One migration made
// app_tz() scan pg_timezone_names per call; eleven views call app_tz per row,
// and on 413 real sets two of them hit the statement timeout in production.
// validate-db replays the same chain on a handful of fixture rows and could
// not see it. Every SQL view and RPC the app reads now has a budget, asserted
// here on a dataset shaped like three years of real use.
//
// The dataset (deterministic; no randomness outside SQL hashes of row keys):
//   - two main users, ~3 years each, 4 sessions a week, ~49 sets a session
//     (~30,000 sets each), in two different time zones, with planned days,
//     prescriptions (warmup ramps, supersets, sections, %TM rows), voids,
//     set notes, skips, training maxes, goals, bodyweight, check-ins,
//     symptom episodes and reports, activities (with cross-source
//     duplicates), coach_usage turns and extractions, and a training plan;
//   - the December tables (ST-139, decemberSql): two years of Garmin
//     activities with laps and streams, gear and post-run annotations, races
//     and debriefs, disruptions, adaptations, weekly minimums, phase
//     transitions, guardrail overrides and season drafts (daily wellness and
//     weekly trail runs come with the history, from TP-4);
//   - eight noise users at a tenth of that volume, so every view has other
//     people's rows to filter out, as it does in production.
//
// What is timed, and how:
//   - every view in pg_views for schema public, twice: as `authenticated`
//     with the main user's id (the PWA path, through RLS), and as
//     `service_role` filtered on user_id (the MCP path, RLS bypassed);
//   - the read RPCs (app_tz, coach_enabled, lookup_plan_creation_receipt) and
//     the quota RPCs that aggregate coach_usage (reserve_coach_turn,
//     reserve_coach_extraction), plus the two hottest write paths whose
//     triggers read history (a set insert, a prescription insert into a
//     future day). Anything that writes runs inside a transaction that is
//     rolled back.
//   - the native sync pull (ST-136): an initial page and a caught-up round;
//     the write paths above include its capture triggers, and
//     view-perf.test.mjs separately bounds what those triggers add.
//   - ST-139: one activity's detail as the MCP endurance tool reads it (the
//     stream views), the guardrail checks the MCP runs before writing a
//     program, a season or a phase change, and a post-run annotation insert.
//   - A view is read in FULL for the user: `sum(length(t::text))` forces
//     every column, so the planner cannot drop a per-row app_tz() call the
//     way it would for count(*). Real callers filter further, so this is an
//     upper bound, which is what a budget should be.
//
// How a probe is judged (ST-138). Wall-clock budgets on a shared runner were
// most of CI's red: the same commit failed and then passed on a rerun, because
// other test files (node --test runs them in parallel) or a noisy neighbour
// slowed some runs by up to about 1.6x. Noise only ever ADDS time; a
// regression raises every run, the fastest included. So:
//   - each probe runs once to warm, then RUNS times, and the FASTEST run is
//     compared with the budget (the median is reported beside it);
//   - a probe over budget is timed again after the sweep, up to RETRIES more
//     rounds, and fails only if it is over in every round. A probe more than
//     ABORT_FACTOR times its budget on its warm-up and its first timed run is
//     not timed further nor retried: that is a regression, not a busy
//     runner, and a quadratic view would hold the suite for minutes;
//   - budgets are in milliseconds on the reference runner (GitHub's
//     ubuntu-latest), and scaled by this runner's speed: a calibration query
//     that touches no migration (builtins only, so no schema change can move
//     it) is timed before each round, and a runner slower than the reference
//     gets proportionally more time, a faster one less (MIN_SCALE to
//     MAX_SCALE), so a regression is as visible on a fast laptop as in CI.
//     Measured 2026-12-08, it tracks CPU speed: four GitHub CPUs
//     (calibration 0.76x, 0.88x, 1x, 1.30x; views 0.65x, 0.77x, 1x,
//     1.42-1.59x) and an M-series Mac's performance cores (0.61-0.66x;
//     views 0.54-0.61x). It does not see everything: views are memory-bound
//     and on GitHub's shared VMs ran up to 1.2 times slower than their
//     calibration predicted (two runs at 88 and 90 ms differed 1.4x). That
//     is what the budgets' twofold headroom is for; CI's run-to-run noise
//     within one runner is about 1%. Not a starved
//     process: under macOS background QoS (taskpolicy -b) beside a busy app
//     views slowed 3 to 7 times while it slowed 3, so time budgets at
//     normal priority.
// A deliberately slowed view still fails: the ST-107 test in view-perf.test.mjs
// puts back the pre-fix app_tz and asserts it is caught.
//
// Budgets: PGlite (WASM, single connection, no parallelism) is several times
// slower than the hosted Postgres, so a PGlite budget is not a production
// latency. It is a tripwire: a view that is linear in the user's rows reads
// in tens to a few hundred ms here, and the ST-107 shape (a per-row scan of
// something large) takes seconds. DEFAULT_BUDGET_MS is 500; BUDGETS below
// lists every object allowed more, each with its reason. Raise one only with
// a reason, never to make a regression pass.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { bootChain, root } from "./lib/pglite-chain.mjs";

export const DEFAULT_BUDGET_MS = 500;

/** Objects allowed more than the default. Keyed by probe name. */
export const BUDGETS = {
  // Measured 2026-12-07 on this dataset (median, PGlite on a 4-core cloud
  // container); each budget is about twice the slower role's median. All of
  // these are linear in the lifter's rows. What makes them heavy is
  // app_tz() once per SET row to find its local week (~13 us a call here,
  // so ~0.4 s per 30,000 sets) and, on the service path, CTEs that Postgres
  // materializes before the caller's user_id filter can reach them, so every
  // user's rows are bucketed. Bucketing once per user instead of once per row
  // is the follow-up that would bring them under the default.
  ...both("v_trend_digest", 4000, "every live series over all history: v_weekly_volume, v_bodyweight and check-ins, app_tz per row"),
  ...both("v_weekly_summary", 3500, "app_tz per set row; service path materializes every user's weeks before the user_id filter"),
  ...both("v_weekly_fractional_sets", 2500, "one row per set per muscle (~43,000 rows here), app_tz per row"),
  ...both("v_weekly_volume", 1000, "app_tz per set row"),
  ...both("v_weekly_pattern_sets", 1500, "v_weekly_volume with a movement per lift and week"),
  ...both("v_strength_gate_inputs", 2500, "one row per lift per session over all history (~3,900 here) from four linear passes over working sets; get_strength_status reads four weeks of it, timed separately"),
  "get_strength_status gate read": { ms: 2000, reason: "the baseline_date filter cannot reach below the windows (each baseline's inputs depend on the sessions after it), so this costs the same as the full service read" },
  // ST-138 / #85: re-measured 2026-12-08 against this table's own rule
  // (about twice the slower role, on the reference runner), from five CI runs
  // on four GitHub CPUs, each run's times divided by its median speed against
  // the reference run, worst case kept: v_adherence 851 ms,
  // v_strength_fatigue_flags 904, v_rep_capacity_at_load 448,
  // v_strength_benchmarks 392, v_strength_benchmark_points 353 (all through
  // RLS). Set on a faster container (the two at 1200) or left on the default,
  // they had 1.27-1.42 times that, and at one calibration GitHub's VMs ran
  // views up to 1.2 times apart: these were the probes failing CI.
  ...both("v_adherence", 1700, "every logged set against its prescription and training max"),
  ...both("v_strength_fatigue_flags", 1800, "reads v_adherence in full"),
  ...both("v_rep_capacity_at_load", 900, "v_strength_benchmarks for one kind: every working set through the exercise-name regex, grouped per session, then the baseline-vs-later windows over every (lift, load) series"),
  ...both("v_strength_benchmarks", 800, "v_strength_benchmark_points, then the baseline-vs-later windows over every (lift, kind, load) series"),
  ...both("v_strength_benchmark_points", 750, "every working set through the exercise-name regex, grouped per session and load, app_tz per point"),
  // ST-139, measured 2026-12-08 with the December data: 696 ms through RLS on
  // GitHub's runner, 411-422 ms on an M-series Mac. Callers read one activity
  // ("activity detail: descent", about 1 ms), held to the default.
  ...both("v_activity_descent", 1500, "every altitude sample of the athlete's two years of Garmin runs, walks and hikes (~370,000 at a 5 s stride) through a 5-point moving average and a lag"),
  // TP-4. Measured 2026-12-08 on the owner's Mac mini under background QoS
  // (nice 19, taskpolicy -b), where v_wellbeing_signals also reads 600-750:
  // rls 550-740, service 430.
  ...both("v_legs_weekly", 1500, "reads v_weekly_fractional_sets (app_tz per set row) for five lower-body muscles; the muscle filter reaches the set scan, so about half that view's cost, plus one row per run"),
  // TP-6. The stream scans spec 8 names as the risk, bounded as it asks: every
  // read is of runs started in the last 56 days (here ~40 runs of 45-75 min,
  // 1 s samples, up to four channels unnested per run), inside a per-run
  // LATERAL after the user filter, so the cost is linear in the athlete's last
  // 8 weeks of samples and never in their history or in other users'.
  // Measured 2026-12-08 with this harness on the owner's Mac mini under
  // background QoS, beside a CPU-heavy app and other suites (runner scale
  // 1.37-2.76, which understates QoS's slowdown of views): v_run_best_efforts
  // fastest 1.75-1.84 s at scale 1.37; v_run_domain_time and
  // v_anchor_candidates under half their scaled budgets in the same runs.
  // Real callers filter further ("run domains 7d" below is the Today and
  // coach-state read) and the candidates are read nightly.
  ...both("v_run_best_efforts", 2500, "per run: time, distance, power and heart rate unnested into 5 s buckets, then each of six durations' best window; 8 weeks of runs"),
  ...both("v_run_domain_time", 2500, "per run: time (twice, shifted), heart rate and the upper channel unnested and classified sample by sample; 8 weeks of runs"),
  // Zones over time: the same twice, by the zones of the run's day and by today's.
  ...both("v_run_domain_time_zones", 5000, "v_run_domain_time twice over: every sample classified by the zones of its day and by today's; 8 weeks of runs"),
  ...both("v_anchor_candidates", 5000, "reads v_run_best_efforts in full, plus the drift test's per-minute HR and speed for every flat run of 40+ minutes; 8 weeks of runs; read by the nightly job"),
  // TP-5. Measured 2026-12-08 on the owner's Mac mini at nice 5, beside other
  // suites, runner scale 0.70: rls 913-935 ms, service 631-693 (about 1,330
  // and 990 on the reference; more, since this Mac's views run faster than
  // its calibration says). Every row's facts are read every time, so this is
  // the whole read whatever the verdict.
  ...both("training_picture_today", 3000, "one athlete's Today: v_strength_fatigue_flags (v_adherence in full, about half the cost), v_legs_weekly, v_wellbeing_signals, the load band, the Strength panel, and the guardrail engine (safety, phase gates, the spike-cap baseline)"),
  // TP-8. Read on every in-app coach turn, in parallel with the other context
  // sections (under CONTEXT_TIMEOUT_MS) and by get_training_state. Measured
  // 2026-12-09 on the owner's Mac at nice 5, runner scale 0.60: rls 1,562 ms,
  // service 1,157 (about 2,600 and 1,930 on the reference). The probes for
  // guardrail_allowed_actions, which it calls for both kinds, are 91 and 48 ms
  // (rls, service; running 23) and keep the default. #188 added the last
  // three outcomes: that read alone is 0.3 ms over the main athlete's eight;
  // the probes measured rls 1,828 ms, service 1,263 at runner scale 0.61 on a
  // loaded Mac (2026-12-09), inside the scaled budget. #205 added coach_fuel
  // (the last long runs and guardrail_allowed_actions for kind fuel).
  ...both("coach_state", 5000, "the whole state document: v_strength_fatigue_flags (v_adherence in full), v_legs_weekly, v_strength_benchmarks, v_wellbeing_signals, v_training_gaps, the load rollups and lines, the Strength panel, coach_safety, phase gates, guardrail_allowed_actions for strength and running, coach_fuel (v_fuel_history and the fuel kind) and the last three adaptation_outcomes, every one read in full for the athlete"),
  // feat/run-status, measured 2026-12-28 in the cloud container, runner scale
  // 0.76-0.81.
  ...both("run_facts", 1000, "210 days of runs, each with its eligibility, annotation and strap evidence; 410 ms with no statistics, straight after a bulk load"),
  ...both("coach_run_statuses, 7 h run and A race", 1200, "the last two runs' statuses: 210 days of run_facts, the like runs' samples in 30 s pieces, the plan matches and the spike baseline"),
  // ST-52. On request, once per review.
  ...both("block_review_evidence", 5000, "one athlete's 16-week window: v_strength_fatigue_flags (v_adherence in full), v_weekly_fractional_sets, v_strength_benchmark_points, v_run_domain_time and v_integration_health"),
  // #205: the same document with an A race inside ultra.fuelling's window,
  // so coach_fuel takes its active path (the race, its plan and both
  // long-run reads) inside it.
  "coach_state, A race ahead (rls)": { ms: 5000, reason: "coach_state (above) with coach_fuel's active gut-training path: the A race, its plan and both v_fuel_history reads" },
};

function both(view, ms, reason) {
  return { [`${view} (rls)`]: { ms, reason }, [`${view} (service)`]: { ms, reason } };
}

export const RUNS = Number(process.env.VIEW_PERF_RUNS ?? 3);
/** Extra rounds for a probe over budget, after the sweep (ST-138). */
export const RETRIES = Number(process.env.VIEW_PERF_RETRIES ?? 2);
/** A probe this many times over its budget is a regression, not noise: no retry. */
export const ABORT_FACTOR = 4;
/** The most a slow runner's budgets are stretched, and a fast one's shrunk. */
export const MAX_SCALE = 3;
export const MIN_SCALE = 0.5;

/**
 * The runner-speed yardstick: PGlite's executor on builtins only (a series,
 * md5, a time-zone conversion, a sort for the distinct), so no migration can
 * change its cost. About as much work per row as the views do.
 */
export const CALIBRATION_SQL = `
  select count(distinct (t at time zone 'America/Denver')::date)::int days, sum(length(md5(i::text)))::bigint chars
    from (select i, timestamptz '2026-01-01 00:00+00' - i * interval '17 minutes' t
            from generate_series(1, 100000) i) x`;
/**
 * CALIBRATION_SQL's fastest run on the reference runner: GitHub's
 * ubuntu-latest, where CI holds the budgets, on the slower of the two CPUs it
 * handed out on 2026-12-08 that budgets were set against (115.9 to 117 ms
 * over three rounds, run 48140467970; the others 88, 101.6 and 151 ms, runs
 * 48153847960, 48140444416 and 48144234760). An M-series Mac's performance
 * cores run it in about 71-87 ms.
 * Re-measure it whenever the budgets are re-measured on another machine:
 * `node scripts/view-perf.mjs` and the test both print it.
 */
export const CALIBRATION_REFERENCE_MS = 116;

// `roles`: the user's coach labels each day's first two working lifts
// primary and the accessory block accessory (prescriptions.role); the others
// leave role NULL, so both v_primary_lifts paths (role candidates, and the
// most-trained fallback) are timed, the second through MAIN_USERS[1].
export const MAIN_USERS = [
  { id: "00000000-0000-4000-8000-00000000a001", tz: "America/Denver", scale: 1, roles: true },
  { id: "00000000-0000-4000-8000-00000000b001", tz: "Europe/London", scale: 1, roles: false },
];
export const NOISE_USERS = Array.from({ length: 8 }, (_, i) => ({
  id: `00000000-0000-4000-8000-00000000c${String(i).padStart(3, "0")}`,
  tz: ["Australia/Sydney", "America/New_York", "UTC", "Asia/Tokyo"][i % 4],
  scale: 0.1,
  roles: i % 2 === 0,
}));
const DAYS = 1095; // three years

/** Boot the real chain with the same platform grants validate-db uses. */
export async function bootDatabase() {
  const { db } = await bootChain();
  await db.exec(`
    grant usage on schema public, auth to authenticated;
    grant select, insert, update, delete on all tables in schema public to authenticated;
    grant execute on all functions in schema auth to authenticated;
    grant usage on schema public, auth to service_role;
    grant select, insert, update, delete on all tables in schema public to service_role;
    grant execute on all functions in schema auth to service_role;
  `);
  const seed = join(root, "supabase", "seed");
  try {
    await db.exec(await readFile(join(seed, "exercises.generated.sql"), "utf8"));
  } catch (e) {
    if (e.code === "ENOENT")
      throw new Error("run `node scripts/build-exercise-seed.mjs` first: the dataset draws exercises from the seed");
    throw e;
  }
  await db.exec(await readFile(join(seed, "exercises.curated.sql"), "utf8"));
  return db;
}

/** Helpers live in their own schema so they never show up as public objects. */
const HELPERS = `
  create schema perf_seed;
  -- A deterministic [0,1) draw from a row key.
  create function perf_seed.r(k text) returns double precision
    language sql immutable as $$ select (abs(hashtext(k)) % 1000000) / 1000000.0 $$;
  -- A deterministic uuid from a row key.
  create function perf_seed.u(k text) returns uuid
    language sql immutable as $$ select md5(k)::uuid $$;
  create table perf_seed.ex as
    select (row_number() over (order by md5(id)) - 1)::int as n, id
    from public.exercises
    where source = 'free-exercise-db' and cardinality(primary_muscles) > 0
      and category = 'strength'
    order by md5(id) limit 24;
  -- The write probes pick an exercise from here as the probing role.
  grant usage on schema perf_seed to authenticated, service_role;
  grant select on perf_seed.ex to authenticated, service_role;
`;

/**
 * Outdoor runs with 1 s watch power, `n` of them `every` apart: a hilly hour
 * with one firm quarter of an hour, so that critical power (20261229020000)
 * has something to work on. view-perf.test.mjs asks for three years of them.
 */
export function powerRunsSql(U, n, every, tag = "pw") {
  return `
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m,
                          avg_hr, max_hr, avg_power_w, power_source)
  select ${U}, 'manual', '${tag}' || i, 'trail running', now() - (i * interval '${every}') - interval '30 hours', 3600, 3600, 10440, 300, 300,
         145, 170, 235, 'native' from generate_series(0, ${n - 1}) i;
  insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
  select a.id, a.user_id, c.channel, c.unit, c.samples, cardinality(c.samples), 1, c.src
    from activities a
   cross join lateral (
     select array_agg(g::float8 order by g) t, array_agg((g + 1) * 2.9::float8 order by g) d,
            array_agg((case when g between 1200 and 2099 then 160 else 138 + g % 7 end)::float8 order by g) h,
            array_agg((case when g between 1200 and 2099 then 300 else 205 + g % 23 end)::float8 order by g) p
       from generate_series(0, a.elapsed_s - 1) g
   ) s
   cross join lateral (values ('time', 's', s.t, null::text), ('distance', 'm', s.d, null), ('heart_rate', 'bpm', s.h, null),
                              ('power', 'W', s.p, 'native')) c(channel, unit, samples, src)
   where a.user_id = ${U} and a.source = 'manual' and a.external_id like '${tag}%';`;
}

/**
 * TP-6 (v_run_best_efforts, v_run_domain_time, v_anchor_candidates,
 * v_zone_sets): the athlete's anchors and native power source, and a steady
 * 45-minute treadmill run each week for 10 weeks (so the 56-day bound has
 * runs on both sides of it) with 1 s streams: time, distance, heart rate,
 * speed and native power. Those runs take the power boundary and the drift
 * test; the road runs of the last 56 days are the December data's canonical
 * Garmin copies (decemberSql: 5 s streams, no power), which take the speed
 * boundary and feed the best efforts. Main users only: the stream views read
 * a run's streams inside a per-run LATERAL after the user filter, so another
 * user's streams are never touched, and seeding them would only cost time.
 */
function tp6Sql(U) {
  // Steady 2.9 m/s and 230 W; HR 138 rising 3 bpm every 25 minutes (a drift
  // of about 2%, so each run is a drift test).
  const streams = (where) => `
  insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
  select a.id, a.user_id, c.channel, c.unit, c.samples, cardinality(c.samples), 1, c.src
    from activities a
   cross join lateral (
     select array_agg(g::float8 order by g) t, array_agg((g + 1) * 2.9::float8 order by g) d,
            array_agg((138 + (g / 1500) * 3)::float8 order by g) h, array_agg(2.9::float8 order by g) v,
            array_agg(230::float8 order by g) p
       from generate_series(0, a.elapsed_s - 1) g
   ) s
   cross join lateral (values ('time', 's', s.t, null::text), ('distance', 'm', s.d, null), ('heart_rate', 'bpm', s.h, null),
                              ('speed', 'm/s', s.v, null), ('power', 'W', s.p, 'native')) c(channel, unit, samples, src)
   where a.user_id = ${U} and ${where};`;
  return `
  insert into athlete_training_prefs (user_id, power_source) values (${U}, 'native');
  insert into zone_sets (user_id, anchor, method, value, power_source, measured_on, inputs) values
    (${U}, 'aet_hr', 'lab', 145, null, current_date - 20, '{}'),
    (${U}, 'lthr', 'tt_30min', 172, null, current_date - 20, '{}'),
    (${U}, 'critical_speed', 'time_trials', 4.0, null, current_date - 20, '{}'),
    (${U}, 'critical_power', 'cp_efforts', 300, 'native', current_date - 20, '{}');
  -- Zones over time: a revision a month for three years, which every run's day is looked up in.
  insert into zone_sets (user_id, anchor, method, value, measured_on, starts_on, inputs, confirmed_at, created_at)
  select ${U}, a.anchor, 'by_hand', a.value + i % 3, current_date - 1 - 30 * i, current_date - 1 - 30 * i, '{}', now(), now()
    from generate_series(36, 0, -1) i, (values ('aet_hr', 143), ('lthr', 170)) a(anchor, value);
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m)
  select ${U}, 'manual', 'tm' || i, 'treadmill running', now() - (i * interval '7 days') - interval '50 hours', 2700, 2700, 8100
  from generate_series(0, 9) i;
  ${streams(`a.source = 'manual' and a.external_id like 'tm%'`)}
  ${powerRunsSql(U, 16, "3.5 days")}
  `;
}

/**
 * TP-12 (v_screening_answers, coach_safety, training_picture_today's row 2):
 * both opt-ins on and two years of screens, one per season start, each group
 * answered, a yes in the newest general set (the referral), the oldest
 * sensitive set withdrawn. Seeded as the athlete: answers and opt-ins are
 * accepted only from their own session.
 */
function tp12Sql(U) {
  return `
  update athlete_training_prefs set screening_opt_in = true, screening_sensitive_opt_in = true where user_id = ${U};
  insert into screening_answers (user_id, item_group, unintended_weight_loss, recurrent_illness, bone_stress_injury_ever,
                                 persistent_fatigue, asked_at)
  select ${U}, 'general', i = 0, false, null, i % 2 = 0, now() - (i * interval '91 days')
  from generate_series(0, 7) i;
  insert into screening_answers (user_id, item_group, menstrual_change, libido_change, asked_at)
  select ${U}, 'sensitive', false, null, now() - (i * interval '91 days')
  from generate_series(0, 7) i;
  update screening_answers set withdrawn_at = now()
   where user_id = ${U} and item_group = 'sensitive' and asked_at < now() - interval '600 days';
  `;
}

/** One user's three years, all set-based SQL. `scale` thins the schedule. */
function userSql({ id, tz, scale, roles = false }) {
  const U = `'${id}'::uuid`;
  const T = `perf_seed.t${id.slice(-4)}`; // this user's scratch tables
  const K = id; // key prefix for hashes
  // Train on Mon/Tue/Thu/Fri; a noise user (scale < 1) trains a tenth as often.
  const keep = scale >= 1 ? "true" : `perf_seed.r('${K}d' || d) < ${scale * 1.6}`;
  const plan = `
  insert into auth.users (id, email) values (${U}, '${id}@perf.test');
  insert into user_config (user_id, tz) values (${U}, '${tz}');

  create table ${T}_days as
    select d, (current_date - ${DAYS} + d) as day
    from generate_series(0, ${DAYS} + 13) d
    where extract(isodow from current_date - ${DAYS} + d) in (1, 2, 4, 5) and ${keep};
  alter table ${T}_days add column prog int, add column ord int;
  update ${T}_days set prog = d / 42;
  update ${T}_days x set ord = y.ord from (
    select d, (row_number() over (partition by prog order by d) - 1)::int ord from ${T}_days) y
  where x.d = y.d;

  -- A training plan in four phases, plus the superseded draft before it.
  insert into training_plans (id, user_id, objective, starts_on, ends_on, created_at, confirmed_at, superseded_at)
  values (perf_seed.u('${K}tp0'), ${U}, 'Earlier draft', current_date - ${DAYS}, current_date + 60, now() - interval '${DAYS} days', null, now() - interval '${DAYS - 1} days'),
         (perf_seed.u('${K}tp1'), ${U}, 'Get strong for the season', current_date - ${DAYS}, current_date + 60, now() - interval '${DAYS - 1} days', now() - interval '${DAYS - 1} days', null);
  insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on, focus, progression, sessions_per_week, primary_exercise_ids)
  select perf_seed.u('${K}ph' || p), ${U}, perf_seed.u('${K}tp1'), p, 'Phase ' || p,
         current_date - ${DAYS} + p * 289, case when p = 3 then current_date + 60 else current_date - ${DAYS} + p * 289 + 288 end,
         'Focus ' || p, 'Add load weekly', 4, array(select id from perf_seed.ex where n < 4)
  from generate_series(0, 3) p;

  insert into programs (id, user_id, name, created_at, confirmed_at, phase_id)
  select perf_seed.u('${K}prog' || prog), ${U}, 'Block ' || prog, min(day)::timestamptz, min(day)::timestamptz,
         perf_seed.u('${K}ph' || least(3, (min(d) / 289)))
  from ${T}_days group by prog;
  -- One more program for templates, and a discarded one.
  insert into programs (id, user_id, name, confirmed_at) values (perf_seed.u('${K}tmpl'), ${U}, 'Templates', now());
  insert into programs (id, user_id, name, confirmed_at, discarded_at) values (perf_seed.u('${K}gone'), ${U}, 'Discarded', now(), now());

  insert into planned_workouts (id, user_id, program_id, day_index, label, notes, scheduled_date, plan_note, skipped_at)
  select perf_seed.u('${K}pw' || d), ${U}, perf_seed.u('${K}prog' || prog), ord, 'Day ' || (ord % 4 + 1),
         case when ord % 5 = 0 then 'Coach: keep it smooth' end, day,
         case when ord % 7 = 0 then 'felt good' end,
         case when day < current_date and perf_seed.r('${K}skip' || d) < 0.04 then day::timestamptz end
  from ${T}_days;
  insert into planned_workouts (id, user_id, program_id, day_index, label, is_template)
  select perf_seed.u('${K}tw' || i), ${U}, perf_seed.u('${K}tmpl'), i, 'Template ' || i, true from generate_series(0, 4) i;
  insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
  select perf_seed.u('${K}gw' || i), ${U}, perf_seed.u('${K}gone'), i, 'Gone ' || i, current_date + i from generate_series(0, 3) i;

  -- Seven exercises a day, each a warmup row and a working row (a ramp).
  -- Exercise slots rotate by day so all 24 exercises accumulate history.
  create table ${T}_rx as
    select dd.d, dd.day, dd.ord, slot, kind,
           (select id from perf_seed.ex where n = ((dd.ord % 4) * 5 + slot) % 24) as exercise_id,
           ((dd.ord % 4) * 5 + slot) % 24 as exn
    from ${T}_days dd, generate_series(0, 6) slot, (values (0), (1)) k(kind);
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max,
                             load_kg, load_pct_tm, rest_seconds, notes, superset_group, set_type, section, tracking, role)
  select perf_seed.u('${K}rx' || d || '.' || slot || '.' || kind), ${U}, perf_seed.u('${K}pw' || d), exercise_id,
         slot * 2 + kind,
         case when kind = 0 then 2 else 5 end,
         case when kind = 0 then 8 else 3 + exn % 4 end,
         case when kind = 0 then 10 else 6 + exn % 4 end,
         case when kind = 1 and exn < 4 then null else round((40 + exn * 5 + ord) * case when kind = 0 then 0.5 else 1 end, 1) end,
         case when kind = 1 and exn < 4 then 75 + ord % 3 * 5 end,
         case when kind = 0 then 60 else 150 end,
         case when slot = 3 and kind = 1 then 'brace' end,
         case when slot in (4, 5) and kind = 1 then 1 end,
         case when kind = 0 then 'warmup' else 'working' end::set_type,
         case when slot = 6 then 'Accessories' end,
         'reps'::tracking_mode,
         case when not ${roles} or kind = 0 then null when slot < 2 then 'primary' when slot = 6 then 'accessory' end
  from ${T}_rx;
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
  select perf_seed.u('${K}trx' || i || '.' || p), ${U}, perf_seed.u('${K}tw' || i), (select id from perf_seed.ex where n = p),
         p, 3, 5, 8, 60
  from generate_series(0, 4) i, generate_series(0, 5) p;

  insert into training_maxes (user_id, exercise_id, value_kg, effective_date)
  select ${U}, e.id, 80 + e.n * 10 + p * 2.5, current_date - ${DAYS} + p * 42
  from perf_seed.ex e, generate_series(0, ${Math.floor(DAYS / 42)}) p where e.n < 4;
  -- Pins: five main lifts, and one high-rep accessory (n = 20, always 15+
  -- reps), which v_primary_lifts charts as a fixed-load lift.
  insert into goals (user_id, exercise_id, target_e1rm_kg, target_date)
  select ${U}, id, 150 + n * 10, current_date + 90 from perf_seed.ex where n < 5 or n = 20;
  insert into exercise_prefs (user_id, exercise_id, bar_kg, rest_seconds, load_step_kg, load_style, updated_at)
  select ${U}, id, 20, 120, 2.5, 'plates', now() from perf_seed.ex where n < 10;
  insert into exercise_notes (user_id, exercise_id, note) select ${U}, id, 'cue ' || n from perf_seed.ex where n < 8;

  `;
  const history = `
  -- Sessions: every past day not skipped, about 5% never trained. Evening,
  -- local to the user's zone, and about 3% trained a day late (a planned day
  -- done on the next date). A handful of discarded empty starts.
  insert into sessions (id, user_id, planned_workout_id, started_at, ended_at, session_rpe, bodyweight_kg, notes)
  select perf_seed.u('${K}s' || d), ${U}, perf_seed.u('${K}pw' || d),
         (day + late + time '17:30') at time zone '${tz}',
         (day + late + time '18:45') at time zone '${tz}',
         case when perf_seed.r('${K}srpe' || d) < 0.6 then 6 + (d % 4) end,
         case when perf_seed.r('${K}sbw' || d) < 0.3 then 80 + (d % 30) / 10.0 end,
         case when d % 11 = 0 then 'good session' end
  from ${T}_days
  cross join lateral (select case when perf_seed.r('${K}late' || d) < 0.03 then 1 else 0 end as late) l
  where day < current_date - 1 and perf_seed.r('${K}skip' || d) >= 0.04 and perf_seed.r('${K}miss' || d) >= 0.05;
  insert into sessions (id, user_id, started_at, ended_at, discarded_at)
  select perf_seed.u('${K}ds' || i), ${U}, now() - (i * 37 || ' days')::interval, null, now() - (i * 37 || ' days')::interval
  from generate_series(1, 10) i;
  -- Today's open session, as during a workout.
  insert into sessions (id, user_id, started_at) values (perf_seed.u('${K}open'), ${U}, now() - interval '20 minutes');

  -- Sets: each prescription row's sets, in order, two minutes apart.
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps,
                    rest_seconds_actual, performed_at, rpe)
  select perf_seed.u('${K}set' || x.d || '.' || x.slot || '.' || x.kind || '.' || g), ${U},
         perf_seed.u('${K}s' || x.d), x.exercise_id,
         perf_seed.u('${K}rx' || x.d || '.' || x.slot || '.' || x.kind),
         x.kind * 2 + g,
         case when x.kind = 0 then 'warmup' else 'working' end::set_type,
         round((40 + x.exn * 5 + x.ord * 0.5) * case when x.kind = 0 then 0.5 else 1 end, 1),
         -- Two lifts are high-rep accessories, outside the e1RM window.
         case when x.kind = 0 then 10 when x.exn >= 20 then 15 + g else 3 + (x.exn + g) % 6 end,
         case when g = 0 and x.kind = 0 then null else 60 + (abs(hashtext('${K}rest' || x.d || g)) % 180) end,
         s.started_at + ((x.slot * 7 + x.kind * 2 + g) * interval '2 minutes'),
         case when x.kind = 1 and perf_seed.r('${K}rpe' || x.d || x.slot || g) < 0.3
              then 7 + floor(perf_seed.r('${K}rpev' || x.d || x.slot || g) * 5) * 0.5 end
  from ${T}_rx x
  join sessions s on s.id = perf_seed.u('${K}s' || x.d)
  cross join lateral generate_series(0, case when x.kind = 0 then 1 else 4 end) g;

  -- Corrections: a void and its replacement at the same set_index; notes.
  insert into set_voids (set_id, user_id)
  select id, ${U} from sets where user_id = ${U} and perf_seed.r(id::text) < 0.02;
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
  select perf_seed.u('fix' || s.id), ${U}, s.session_id, s.exercise_id, s.prescription_id, s.set_index, s.set_type,
         s.load_kg + 2.5, s.reps, s.performed_at
  from sets s join set_voids v on v.set_id = s.id where s.user_id = ${U};
  insert into set_notes (set_id, user_id, note)
  select id, ${U}, 'felt ' || (case when reps > 5 then 'heavy' else 'fine' end)
  from sets where user_id = ${U} and perf_seed.r('note' || id) < 0.03;
  insert into session_skips (id, user_id, session_id, prescription_id, exercise_id, scope, reason)
  select perf_seed.u('${K}skip' || s.id), ${U}, s.id, p.id, p.exercise_id, 'exercise', 'tight hip'
  from sessions s join prescriptions p on p.planned_workout_id = s.planned_workout_id and p.position = 13
  where s.user_id = ${U} and perf_seed.r('sk' || s.id) < 0.03;

  -- Bodyweight on 70% of days, check-ins about one and a half a day.
  insert into bodyweight_log (id, user_id, measured_at, weight_kg)
  select perf_seed.u('${K}bw' || d), ${U}, (current_date - d + time '07:00') at time zone '${tz}', 80 + (d % 50) / 10.0
  from generate_series(0, ${Math.round(DAYS * scale)}) d where perf_seed.r('${K}bwk' || d) < 0.7;
  insert into checkins (id, user_id, kind, energy, feeling, note, recorded_at, tags)
  select perf_seed.u('${K}ci' || i), ${U},
         (array['pre_session','post_session','spontaneous','prompted'])[1 + i % 4],
         case when i % 7 = 0 then null else 1 + i % 5 end, 1 + (i / 3) % 5,
         case when i % 3 = 0 then 'slept ok' end,
         now() - (i * interval '16 hours'),
         case when i % 9 = 0 then array['slept_badly'] when i % 13 = 0 then array['great','stressed'] else '{}' end
  from generate_series(0, ${Math.round(DAYS * 1.5 * scale)}) i;

  -- Injuries: episodes, weekly OSTRC reports, pain checks, red flags, one coach proposal.
  insert into symptom_episodes (id, user_id, body_region, side, opened_on, closed_on, confirmed_at)
  select perf_seed.u('${K}ep' || e), ${U}, (array['knee','achilles','low back','shoulder','hip','wrist'])[1 + e], 'left',
         current_date - 900 + e * 150, case when e < 5 then current_date - 900 + e * 150 + 60 end, now()
  from generate_series(0, 5) e;
  insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at)
  values (perf_seed.u('${K}epc'), ${U}, 'calf', 'right', current_date - 3, 'coach', null);
  insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1, q2, q3, q4)
  select perf_seed.u('${K}sr' || e || '.' || w), ${U}, perf_seed.u('${K}ep' || e), 'ostrc_o2',
         current_date - 900 + e * 150 + w * 7, (w + e) % 4, w % 4, (w + 1) % 4, e % 4
  from generate_series(0, 5) e, generate_series(0, 8) w;
  insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10, captured_at)
  select perf_seed.u('${K}pc' || i), ${U}, perf_seed.u('${K}ep' || (i % 6)), (array['during','post','next_morning'])[1 + i % 3], i % 8,
         now() - (i * interval '5 days')
  from generate_series(0, 120) i;
  insert into red_flags (id, user_id, episode_id, night_or_rest_pain)
  select perf_seed.u('${K}rf' || i), ${U}, perf_seed.u('${K}ep' || i), true from generate_series(0, 2) i;
  insert into report_prompts (id, user_id, kind, scheduled_for, channel, responded_at, skipped)
  select perf_seed.u('${K}rp' || i), ${U}, (array['daily_readiness','ostrc_weekly','next_morning_pain','followup'])[1 + i % 4],
         now() - (i * interval '1 day'), 'push', case when i % 3 = 0 then now() - (i * interval '1 day') end, i % 3 = 1
  from generate_series(0, ${Math.round(DAYS * scale)}) i;

  -- Endurance: three runs a week from intervals.icu; one in ten also arrives
  -- from Strava (the dedup trigger marks it).
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m, avg_hr)
  select ${U}, 'intervals_icu', 'i' || i, 'Run', now() - (i * interval '56 hours'), 3600 + i % 900, 3400 + i % 800,
         10000 + (i % 50) * 100, 100 + i % 300, 100 + i % 280, 140 + i % 20
  from generate_series(0, ${Math.round((DAYS / 7) * 3 * scale)}) i;
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m)
  select ${U}, 'strava', 's' || i, 'run', now() - (i * interval '56 hours') + interval '30 seconds', 3600 + i % 900, 3400 + i % 800,
         10000 + (i % 50) * 100, 100 + i % 300
  from generate_series(0, ${Math.round((DAYS / 7) * 3 * scale)}) i where i % 10 = 0;
  -- TP-2: efforts the coach may see (the athlete's own files: origin
  -- athlete_file), runs and every third a hike, about two in three with an
  -- RPE tap, so the load views' estimate path (an unrated effort's median RPE
  -- over the window before it) is timed on both modalities. Offset by 3 h 17 m
  -- from the intervals.icu runs so the dedup matcher never pairs them.
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m,
                          descent_m, perceived_rpe, rpe_recorded_at)
  select ${U}, 'fit_upload', 'tp2-' || i, case when i % 3 = 2 then 'hike' else 'run' end,
         now() - (i * interval '61 hours') - interval '3 hours 17 minutes', 2400 + i % 1200, 2300 + i % 1100,
         8000 + (i % 40) * 100, 50 + i % 200, 50 + i % 190,
         case when perf_seed.r('${K}arpe' || i) < 0.65 then 3 + i % 5 end,
         case when perf_seed.r('${K}arpe' || i) < 0.65 then now() - (i * interval '61 hours') end
  from generate_series(0, ${Math.round((DAYS / 7) * 3 * scale)}) i;

  -- TP-4 (v_legs_weekly, v_wellness_signals): a weekly trail run, a third of
  -- them with vert unknown, one in twenty a race linked to an event; and a
  -- night of watch wellness every day, some measurements missing.
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m)
  select ${U}, 'manual', 't' || i, 'TrailRun', now() - (i * interval '7 days') - interval '30 hours', 5400 + i % 1800,
         5000 + i % 1500, 14000 + (i % 30) * 200,
         case when i % 3 = 0 then null else 400 + i % 500 end, case when i % 3 = 0 then null else 420 + i % 480 end
  from generate_series(0, ${Math.round((DAYS / 7) * scale)}) i;
  insert into events (user_id, kind, name, event_on, priority, distance_km, activity_id)
  select ${U}, 'race', 'Race ' || a.i, a.started_at::date, 'B', 21, a.id
  from (select id, started_at, row_number() over (order by started_at) as i
          from activities where user_id = ${U} and external_id like 't%') a
  where a.i % 20 = 0;
  insert into wellness_daily (user_id, day, source, origin, resting_hr, hrv_overnight_ms, sleep_s)
  select ${U}, current_date - d, 'garmin', 'garmin_api',
         case when perf_seed.r('${K}rhr' || d) < 0.92 then 48 + d % 7 end,
         case when perf_seed.r('${K}hrv' || d) < 0.9 then 55 + d % 11 end,
         case when perf_seed.r('${K}slp' || d) < 0.95 then 23400 + (d % 9) * 600 end
  from generate_series(0, ${Math.round(DAYS * scale)}) d;
${scale >= 1 ? tp6Sql(U) : ""}
${scale >= 1 ? tp12Sql(U) : ""}
  -- The coach: several turns on most days, each followed by an extraction.
  insert into coach_usage (user_id, created_at, model, input_tokens, output_tokens, cache_read_tokens, latency_ms,
                           tools_used, stop_reason, prompt, response, turn_id, kind)
  select ${U}, now() - (i * interval '7 hours'), 'claude-sonnet-5', 4000 + i % 3000, 300 + i % 500, 2000, 4000,
         array['get_recent_sessions'], 'end_turn', 'how did I do', 'Solid week.', perf_seed.u('${K}turn' || i), 'turn'
  from generate_series(0, ${Math.round(DAYS * 3 * scale)}) i;
  insert into coach_usage (user_id, created_at, model, input_tokens, output_tokens, kind)
  select ${U}, now() - (i * interval '7 hours') + interval '5 seconds', 'claude-haiku-4-5-20251001', 800, 40, 'extraction'
  from generate_series(0, ${Math.round(DAYS * 3 * scale)}) i;
  insert into coach_memory (user_id, kind, fact, source)
  select ${U}, 'context', 'fact ' || i, 'coach' from generate_series(0, 19) i;
  insert into coach_observations (user_id, topic, observation, evidence, check_back_on)
  select ${U}, 'lift', 'observation ' || i, jsonb_build_object('e1rm', 100 + i), current_date + i from generate_series(0, 29) i;
  `;
  return { plan, history };
}

/**
 * ST-139: the December tables. Until these were seeded, every view and
 * guardrail function over them was timed on empty tables, so an ST-107-style
 * regression there could not show. `decemberViews` lists the views over them;
 * view-perf.test.mjs asserts each December table has rows for the main lifter
 * and each of those views reads some.
 */
export const DECEMBER_TABLES = [
  "activity_laps", "activity_streams", "wellness_daily", "events", "disruptions", "adaptation_proposals",
  "activity_annotations", "gear", "race_debriefs", "weekly_minimums", "phase_transitions", "guardrail_overrides",
  "season_proposals", "adaptation_outcomes", "external_plans", "planned_efforts", "effort_matches",
];

/** Public views that read a December table, directly or through another view. */
export async function decemberViews(db) {
  const tables = DECEMBER_TABLES.map((t) => `'${t}'`).join(", ");
  return (
    await db.query(`
      with recursive uses(view_name, table_name) as (
        select view_name::text, table_name::text from information_schema.view_table_usage where view_schema = 'public'
        union
        select u.view_name, v.table_name::text
          from uses u join information_schema.view_table_usage v on v.view_schema = 'public' and v.view_name = u.table_name)
      select distinct view_name from uses where table_name in (${tables}) order by 1`)
  ).rows.map((r) => r.view_name);
}

/** Samples per stream: one every STREAM_STRIDE_S seconds (a watch's smart recording is 1 to 7 s). */
const STREAM_STRIDE_S = 5;

/**
 * One user's December rows, written the way each arrives in production: the
 * Garmin pull (endurance-sync /mac) as the service role, everything else as
 * the athlete in the app or as a coach proposal the athlete then decides.
 * Every guard trigger runs; nothing is inserted past one. Volumes, for a main
 * lifter: two years of Garmin (about 600 activities, 5,000 laps, 5,000
 * streams), a dozen more races with debriefs, and
 * the season's transitions, disruptions, adaptations and overrides.
 */
function decemberSql({ id, tz, scale }) {
  const U = `'${id}'::uuid`;
  const K = id;
  const T = `perf_seed.t${id.slice(-4)}`;
  const n = (x) => Math.max(1, Math.round(x * scale)); // a count, thinned for a noise user
  const main = scale >= 1;
  const shoes = n(7); // the newest shoe's index; one every 140 days
  const evidence = `jsonb_build_object('as_of', (current_date - 1)::text, 'items',
    jsonb_build_array(jsonb_build_object('source', 'v_weekly_session_load', 'sessions', 3)))`;
  return `
  -- Garmin, as the Mac pull writes it: the service role, so no auth.uid() and
  -- the ingest trigger keeps source garmin, origin garmin_api and the FIT
  -- fidelity (30). Two years of it. Every intervals.icu run in that time
  -- arrives again from Garmin: the dedup matcher pairs them and the
  -- higher-fidelity copy becomes canonical, with the intervals.icu row (and
  -- its Strava copy) now duplicates of it. Then the walks and hikes and the
  -- strength sessions the watch recorded, which intervals.icu never had.
  -- raw_file_path stays null: no view reads it, and the backup drill
  -- (scripts/backup/seed-drill-source.mjs) uploads an object per row naming one.
  select set_config('app.user_id', '', true), set_config('request.jwt.claims', '', true);
  insert into activities (user_id, source, external_id, sport, sport_raw, started_at, elapsed_s, moving_s, distance_m,
                          ascent_m, descent_m, avg_hr, max_hr, avg_cadence, name, origin, source_device, fit_file_id,
                          fidelity, details_written_at)
  select ${U}, 'garmin', 'g' || i.external_id, 'run', 'running', i.started_at + interval '4 seconds', i.elapsed_s, i.moving_s,
         i.distance_m + 12, i.ascent_m, i.descent_m, i.avg_hr, i.avg_hr + 18, 164 + i.elapsed_s % 9, 'Run', 'garmin_api',
         'Forerunner 965', 'fit-' || left(md5('${K}fit' || i.external_id), 24), 30, i.started_at + interval '2 hours'
    from activities i
   where i.user_id = ${U} and i.source = 'intervals_icu' and i.started_at > now() - interval '730 days'
   order by i.started_at;
  insert into activities (user_id, source, external_id, sport, sport_raw, started_at, elapsed_s, moving_s, distance_m,
                          ascent_m, descent_m, avg_hr, max_hr, avg_cadence, name, origin, source_device, fit_file_id,
                          fidelity, details_written_at)
  select ${U}, 'garmin', 'gw' || j, w.sport, w.raw, now() - j * interval '103 hours' - interval '9 hours 41 minutes',
         2400 + (j % 7) * 400, 2300 + (j % 7) * 380, 3000 + (j % 7) * 900,
         case when w.sport = 'hike' then 280 + j % 400 else 15 + j % 40 end,
         case when w.sport = 'hike' then 270 + j % 380 else 14 + j % 40 end,
         104 + j % 15, 128 + j % 15, 108 + j % 10, initcap(w.sport), 'garmin_api',
         'Forerunner 965', 'fit-' || left(md5('${K}fitw' || j), 24), 30, now() - j * interval '103 hours'
    from generate_series(0, ${n(170)}) j
   cross join lateral (select case when j % 3 = 0 then 'hike' else 'walk' end as sport,
                              case when j % 3 = 0 then 'hiking' else 'walking' end as raw) w;
  insert into activities (user_id, source, external_id, sport, sport_raw, started_at, elapsed_s, avg_hr, max_hr, name,
                          origin, source_device, fit_file_id, fidelity, details_written_at)
  select ${U}, 'garmin', 'gs' || s.id, 'strength', 'strength_training', s.started_at + interval '2 minutes',
         extract(epoch from s.ended_at - s.started_at)::int - 240, 108, 151, 'Strength', 'garmin_api', 'Forerunner 965',
         'fit-' || left(md5('${K}fits' || s.id), 24), 30, s.ended_at + interval '1 hour'
    from sessions s
   where s.user_id = ${U} and s.ended_at is not null and s.started_at > now() - interval '730 days'
     and perf_seed.r('${K}gs' || s.id) < 0.3;

  -- Each Garmin activity's laps (one a kilometre, a strength session one) and
  -- streams (running dynamics on runs only; a strength session has time and
  -- heart rate), with the gaps a watch leaves: heart-rate dropouts (null) and
  -- zero ground contact when stopped, which the views filter out.
  create table ${T}_g as
    select id, started_at, sport, coalesce(moving_s, elapsed_s) as dur, distance_m as dist,
           coalesce(ascent_m, 0) as up, coalesce(descent_m, 0) as down,
           greatest(1, ceil(coalesce(distance_m, 0) / 1000.0))::int as laps
      from activities where user_id = ${U} and source = 'garmin';
  insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, moving_s, distance_m, ascent_m,
                             descent_m, avg_hr, max_hr, avg_speed_mps, avg_power_w, avg_cadence_spm, avg_gct_ms,
                             avg_gct_balance_left_pct, avg_vertical_oscillation_mm, avg_vertical_ratio_pct,
                             avg_step_length_mm, avg_temperature_c, intensity, lap_trigger)
  select g.id, ${U}, k, g.started_at + (k * g.dur / g.laps) * interval '1 second',
         round(g.dur::numeric / g.laps, 2), round(g.dur::numeric / g.laps * 0.97, 2),
         case when g.dist is not null then round(least(1000, g.dist - k * 1000), 1) end,
         round(g.up / g.laps, 1), round(g.down / g.laps, 1), 132 + (k * 3) % 25, 148 + (k * 3) % 25,
         case when g.dist is not null then round(g.dist / g.dur, 3) end, null,
         case when g.sport <> 'strength' then 160 + k % 12 end,
         case when g.sport = 'run' then 236 + k % 20 end, case when g.sport = 'run' then 49.6 + (k % 9) / 10.0 end,
         case when g.sport = 'run' then 84 + k % 9 end, case when g.sport = 'run' then 7.2 + (k % 8) / 10.0 end,
         case when g.sport = 'run' then 1120 + (k * 7) % 90 end, 16 + k % 6,
         'active', case when g.sport = 'strength' then 'manual' else 'distance' end
    from ${T}_g g cross join lateral generate_series(0, g.laps - 1) k;
  insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
  select g.id, ${U}, c.channel, c.unit, x.samples, cardinality(x.samples), ${STREAM_STRIDE_S}, null
    from ${T}_g g
    join (values ('time', 's', 0), ('heart_rate', 'bpm', 0), ('distance', 'm', 1), ('speed', 'm/s', 1),
                 ('cadence', 'spm', 1), ('altitude', 'm', 1), ('temperature', 'C', 1), ('gct', 'ms', 2),
                 ('gct_balance', '%', 2), ('vertical_oscillation', 'mm', 2), ('vertical_ratio', '%', 2),
                 ('step_length', 'mm', 2)) c(channel, unit, tier)
      on c.tier <= case g.sport when 'run' then 2 when 'strength' then 0 else 1 end
   cross join lateral (
     select array_agg((case c.channel
              when 'time' then k * ${STREAM_STRIDE_S}
              when 'heart_rate' then case when k % 211 = 17 then null else 126 + 22 * sin(k / 37.0) + k % 7 end
              when 'distance' then k * ${STREAM_STRIDE_S} * g.dist / g.dur
              when 'speed' then g.dist / g.dur + 0.25 * sin(k / 7.0)
              when 'cadence' then case when g.sport = 'run' then 166 else 112 end + 4 * sin(k / 11.0)
              when 'altitude' then 1580 + 35 * sin(k / 53.0) + 6 * sin(k / 5.0)
              when 'temperature' then 14 + 4 * sin(k / 300.0)
              when 'gct' then case when k % 149 = 0 then 0 else 240 + 14 * sin(k / 13.0) end
              when 'gct_balance' then 49.8 + 1.2 * sin(k / 17.0)
              when 'vertical_oscillation' then 86 + 5 * sin(k / 19.0)
              when 'vertical_ratio' then 7.4 + 0.4 * sin(k / 23.0)
              when 'step_length' then 1130 + 60 * sin(k / 29.0)
            end)::float8 order by k) as samples
       from generate_series(0, least(20000, g.dur / ${STREAM_STRIDE_S}) - 1) k) x;

  -- (Wellness, a night a day for three years, is written with the history:
  -- TP-4's block in userSql.)
  select set_config('app.user_id', '${id}', true);

  -- From here on, the athlete in the app. They discard a few copies: some
  -- Strava duplicates (a discarded copy still counts toward its run's model
  -- eligibility) and a few old runs.
  update activities set discarded_at = now() - interval '30 days'
   where user_id = ${U}
     and ((source = 'strava' and perf_seed.r('${K}dis' || external_id) < 0.3)
       or (source = 'intervals_icu' and started_at < now() - interval '800 days' and perf_seed.r('${K}dis' || external_id) < 0.03));

  -- Shoes, one every 140 days (the old ones retired below, after the runs
  -- they wore are annotated: a retired shoe takes no new annotation), and a vest.
  insert into gear (id, user_id, kind, name, initial_km, retire_at_km, created_at)
  select perf_seed.u('${K}gear' || g), ${U}, 'shoe', 'Road shoe ' || (g + 1), case when g % 3 = 0 then 40 else 0 end, 700,
         now() - (${DAYS} - g * 140) * interval '1 day'
    from generate_series(0, ${shoes}) g;
  insert into gear (id, user_id, kind, name, initial_km, created_at)
  values (perf_seed.u('${K}gearv'), ${U}, 'other', 'Trail vest', 0, now() - interval '400 days');

  -- The athlete's post-run log on about half the runs and walks: the shoe,
  -- the HR source, fuel on long runs. Some revised later (the revision
  -- supersedes), some written on the intervals.icu copy before the Garmin one
  -- arrived; coach proposals waiting, and some dismissed.
  insert into activity_annotations (user_id, activity_id, carbs_g, sodium_mg, fluid_ml, gear_id, hr_source, note, proposed_by)
  select ${U}, a.id,
         case when a.distance_m > 13500 then 40 + (a.distance_m::int / 100) % 30 end,
         case when a.distance_m > 13500 then 300 + (a.distance_m::int / 10) % 400 end,
         case when a.distance_m > 13500 then 500 + (a.distance_m::int / 10) % 500 end,
         case when a.sport = 'run' then perf_seed.u('${K}gear' ||
           least(${shoes}, greatest(0, floor((${DAYS} - extract(epoch from now() - a.started_at) / 86400) / 140)::int))) end,
         case when perf_seed.r('${K}hrs' || a.id) < 0.7 then 'wrist' else 'chest_strap' end,
         case when perf_seed.r('${K}ann' || a.id) < 0.05 then 'legs heavy' end, 'athlete'
    from activities a
   where a.user_id = ${U} and a.discarded_at is null and a.duplicate_of is null and a.sport in ('run', 'walk', 'hike')
     and perf_seed.r('${K}ann' || a.id) < 0.5
   order by a.started_at;
  insert into activity_annotations (user_id, activity_id, carbs_g, fluid_ml, gear_id, hr_source, note, proposed_by)
  select ${U}, n.activity_id, n.carbs_g, n.fluid_ml, n.gear_id, n.hr_source, 'corrected: ' || coalesce(n.note, 'fuel'), 'athlete'
    from activity_annotations n
   where n.user_id = ${U} and n.superseded_at is null and perf_seed.r('${K}rev' || n.id) < 0.06;
  insert into activity_annotations (user_id, activity_id, hr_source, note, proposed_by)
  select ${U}, d.id, 'chest_strap', 'logged before the watch synced', 'athlete'
    from activities d
   where d.user_id = ${U} and d.source = 'intervals_icu' and d.duplicate_of is not null
     and perf_seed.r('${K}dup' || d.id) < 0.05;
  -- The coach's proposals on the latest runs, oldest first, each answered
  -- before the next is written the way the open cap (10 waiting, #116)
  -- requires: all but the latest ten dismissed, and some of those too.
  do $anp$
  declare
    v record;
  begin
    for v in select a.id, row_number() over (order by a.started_at) as k, count(*) over () as total
               from (select id, started_at from activities
                      where user_id = ${U} and duplicate_of is null and discarded_at is null and sport = 'run'
                      order by started_at desc limit ${n(20)}) a
              order by a.started_at
    loop
      insert into activity_annotations (id, user_id, activity_id, carbs_g, fluid_ml, note, proposed_by, confirmed_at)
      values (perf_seed.u('${K}anp' || v.id), ${U}, v.id, 60, 750, 'You mentioned two gels and a bottle', 'coach', null);
      if v.k <= v.total - 10 or perf_seed.r('${K}dsm' || perf_seed.u('${K}anp' || v.id)) < 0.4 then
        update activity_annotations set dismissed_at = now() where id = perf_seed.u('${K}anp' || v.id);
      end if;
    end loop;
  end
  $anp$;
  update gear set retired_at = now() - interval '10 days'
   where user_id = ${U} and kind = 'shoe' and created_at < now() - interval '500 days';

  -- Races, about one a quarter, each linked to the run it was: after the
  -- backfill that is the Garmin copy, except where the link was made before
  -- (the intervals.icu copy, now a duplicate, which v_race_lap_splits follows
  -- to the canonical run). One discarded; two ahead; strength test days.
  insert into events (id, user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m, terrain, activity_id,
                      created_at, discarded_at)
  select perf_seed.u('${K}race' || i.external_id), ${U}, 'race', 'Race ' || i.external_id,
         (i.started_at at time zone '${tz}')::date, (array['A', 'B', 'C'])[1 + (x.i / 26) % 3],
         round(i.distance_m / 1000.0, 2), round(i.ascent_m)::int, round(i.descent_m)::int,
         case when (x.i / 26) % 2 = 0 then 'road' else 'trail' end,
         case when x.i % 52 = 13 or g.id is null then i.id else g.id end,
         i.started_at - interval '60 days', case when x.i % 260 = 169 then now() end
    from activities i
   cross join lateral (select substr(i.external_id, 2)::int as i) x
    left join activities g on g.user_id = i.user_id and g.source = 'garmin' and g.external_id = 'g' || i.external_id
   where i.user_id = ${U} and i.source = 'intervals_icu' and x.i % 26 = 13;
  insert into events (id, user_id, kind, name, event_on, priority, distance_km, terrain, created_at)
  values (perf_seed.u('${K}raceB'), ${U}, 'race', 'Spring half', current_date + 45, 'B', 21.1, 'road', now() - interval '90 days'),
         (perf_seed.u('${K}raceA'), ${U}, 'race', 'Autumn marathon', current_date + 160, 'A', 42.195, 'road', now() - interval '120 days');
  insert into events (id, user_id, kind, name, event_on, priority, exercise_id, attempts, created_at)
  select perf_seed.u('${K}test' || t), ${U}, 'strength_test', 'Test day ' || (t + 1), current_date - 1050 + t * 180, 'B',
         (select id from perf_seed.ex where n = t % 4), 3, now() - interval '1100 days'
    from generate_series(0, 6) t;

  -- A debrief for each past race (a DNF among them), a third revised later;
  -- the coach's drafts for the two latest, one of them dismissed.
  insert into race_debriefs (user_id, event_id, outcome, finish_s, place_overall, place_category, category, stopped_at_km,
                             splits, conditions, temperature_c, carbs_g, sodium_mg, fluid_ml, fuelling_notes, problems,
                             lessons, proposed_by)
  select ${U}, e.id, case when e.k % 7 = 3 then 'dnf' else 'finished' end,
         case when e.k % 7 <> 3 then a.elapsed_s end, case when e.k % 7 <> 3 then 40 + e.k * 3 end,
         case when e.k % 7 <> 3 then 5 + e.k end, 'M35-39', case when e.k % 7 = 3 then round(e.distance_km * 0.6, 1) end,
         jsonb_build_array(
           jsonb_build_object('label', 'First third', 'at_km', round(e.distance_km / 3, 1), 'elapsed_s', a.elapsed_s / 3),
           jsonb_build_object('label', 'Second third', 'at_km', round(e.distance_km * 2 / 3, 1), 'elapsed_s', a.elapsed_s * 2 / 3),
           jsonb_build_object('label', 'Finish', 'at_km', e.distance_km, 'elapsed_s', a.elapsed_s)),
         'cool and dry', 12, 60, 900, 1000, 'two gels', case when e.k % 4 = 0 then 'side stitch' end, 'start slower', 'athlete'
    from (select e.*, row_number() over (order by e.event_on)::int as k
            from events e
           where e.user_id = ${U} and e.kind = 'race' and e.discarded_at is null and e.event_on < current_date) e
    join activities a on a.id = e.activity_id and a.user_id = e.user_id;
  insert into race_debriefs (user_id, event_id, outcome, finish_s, splits, lessons, proposed_by)
  select d.user_id, d.event_id, d.outcome, d.finish_s, d.splits, 'on reflection: ' || d.lessons, 'athlete'
    from race_debriefs d
   where d.user_id = ${U} and perf_seed.r('${K}drev' || d.event_id) < 0.35;
  insert into race_debriefs (id, user_id, event_id, outcome, finish_s, splits, problems, proposed_by, confirmed_at)
  select perf_seed.u('${K}rdp' || e.id), ${U}, e.id, 'finished', a.elapsed_s, '[]', 'You said the hills hurt', 'coach', null
    from (select * from events
           where user_id = ${U} and kind = 'race' and discarded_at is null and event_on < current_date
           order by event_on desc limit 2) e
    join activities a on a.id = e.activity_id and a.user_id = e.user_id;
  update race_debriefs set dismissed_at = now()
   where id = (select id from race_debriefs where user_id = ${U} and proposed_by = 'coach' order by event_id limit 1);

  -- TP-10 (v_fuel_history): the fuel prompt after each run it asks about (in
  -- this dataset the races: no other run is over 90 minutes). About half
  -- answered with a total and a gut tap, a fifth skipped (report_prompts,
  -- kind fuel), the rest never asked.
  insert into activity_annotations (user_id, activity_id, carbs_g, gi_symptoms, proposed_by)
  select ${U}, h.activity_id, 30 + h.duration_s % 70, (h.duration_s % 4)::smallint, 'athlete'
    from v_fuel_history h
   where h.user_id = ${U} and perf_seed.r('${K}fuel' || h.activity_id) < 0.5
   order by h.started_at;
  insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, activity_id)
  select perf_seed.u('${K}fp' || h.activity_id), ${U}, 'fuel', h.started_at + interval '3 hours', 'in_app', true, h.activity_id
    from v_fuel_history h
   where h.user_id = ${U} and perf_seed.r('${K}fuel' || h.activity_id) between 0.5 and 0.7;

  -- Disruptions: illness, travel, stress and gaps over three years, injuries
  -- tied to their symptom episodes, one ongoing; coach proposals waiting and
  -- dismissed (under the cap of ten open).
  insert into disruptions (user_id, kind, starts_on, ends_on, fever_days, note, proposed_by, created_at)
  select ${U}, x.kind, current_date - 1080 + k * 37, current_date - 1080 + k * 37 + 3 + k % 6,
         case when x.kind = 'illness' then k % 4 end, case when k % 5 = 0 then 'noted in the app' end, 'athlete',
         now() - (1080 - k * 37) * interval '1 day'
    from generate_series(0, ${n(27)}) k
   cross join lateral (select (array['illness', 'travel', 'travel', 'stress', 'illness', 'travel', 'total_inactivity',
                                     'running_gap', 'travel'])[1 + k % 9] as kind) x;
  insert into disruptions (user_id, kind, starts_on, ends_on, episode_id, proposed_by)
  select ${U}, 'injury', current_date - 900 + e * 150, current_date - 900 + e * 150 + 21, perf_seed.u('${K}ep' || e), 'athlete'
    from generate_series(0, 2) e;
  insert into disruptions (user_id, kind, starts_on, note, proposed_by)
  values (${U}, 'travel', current_date - 2, 'work trip', 'athlete');
  insert into disruptions (id, user_id, kind, starts_on, ends_on, note, proposed_by, confirmed_at)
  select perf_seed.u('${K}drp' || k), ${U}, (array['illness', 'stress', 'running_gap'])[1 + k % 3],
         current_date - 20 - k * 30, current_date - 15 - k * 30, 'From chat ' || k, 'coach', null
    from generate_series(0, 6) k;
  update disruptions set dismissed_at = now()
   where user_id = ${U} and id in (select perf_seed.u('${K}drp' || k) from generate_series(3, 6) k);

  -- Adaptations: the coach's proposals every six weeks, the old ones
  -- dismissed or left to go stale (a window that has ended can no longer be
  -- confirmed), and three in force now, confirmed by the athlete. Each old one
  -- is answered before the next is written, newest first, and at most four
  -- are left stale: with the four current ones that stays inside the open
  -- cap (8 waiting, #116), which counts a stale proposal until it is dismissed.
  do $ad$
  declare
    waiting int := 0;
  begin
    for i in reverse ${n(24)}..0 loop
      insert into adaptation_proposals (id, user_id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on,
                                        change, explanation, evidence, proposed_by, confirmed_at, created_at)
      select perf_seed.u('${K}ad' || k), ${U}, x.kind, x.modality,
             case when x.kind = 'load_adjustment' then (select id from perf_seed.ex where n = k % 4) end,
             perf_seed.u('${K}ph' || least(3, (k * 42) / 289)),
             case when x.kind = 'illness_swap' then (select id from disruptions where user_id = ${U} and kind = 'illness' order by starts_on limit 1) end,
             current_date - 1050 + k * 42, current_date - 1044 + k * 42, x.change, 'Proposal ' || k, ${evidence}, 'coach', null,
             now() - (1051 - k * 42) * interval '1 day'
        from generate_series(i, i) k
       cross join lateral (select (array['deload', 'load_adjustment', 'volume_adjustment', 'stress_swap', 'detraining_replan',
                                         'illness_swap'])[1 + k % 6] as kind) y
       cross join lateral (select y.kind,
                                  case when y.kind in ('deload', 'load_adjustment') then 'strength'
                                       when y.kind in ('volume_adjustment', 'illness_swap') then 'running' else 'both' end as modality,
                                  case y.kind when 'deload' then '{"volume_pct": -40}'
                                              when 'load_adjustment' then '{"load_pct": -5}'
                                              when 'volume_adjustment' then '{"volume_pct": 10}'
                                              when 'stress_swap' then '{"swap": "easy_for_quality"}'
                                              when 'detraining_replan' then '{"repeat_last_week": true}'
                                              else '{"swap": "rest_for_session", "easy_days": 2}' end::jsonb as change) x;
      if waiting >= 4 or perf_seed.r('${K}add' || perf_seed.u('${K}ad' || i)) < 0.85 then
        update adaptation_proposals set dismissed_at = now() where id = perf_seed.u('${K}ad' || i);
      else
        waiting := waiting + 1;
      end if;
    end loop;
  end
  $ad$;
  insert into adaptation_proposals (id, user_id, kind, modality, exercise_id, starts_on, ends_on, change, explanation, evidence,
                                    proposed_by, confirmed_at)
  values (perf_seed.u('${K}adc1'), ${U}, 'deload', 'strength', null, current_date - 3, current_date + 4,
          '{"volume_pct": -40}', 'Deload week', ${evidence}, 'coach', null),
         (perf_seed.u('${K}adc2'), ${U}, 'load_adjustment', 'strength', (select id from perf_seed.ex where n = 1),
          current_date - 1, current_date + 13, '{"load_pct": -5}', 'Ease the bench back', ${evidence}, 'coach', null),
         (perf_seed.u('${K}adc3'), ${U}, 'volume_adjustment', 'running', null, current_date + 7, current_date + 20,
          '{"volume_pct": 10}', 'Build the mileage', ${evidence}, 'coach', null),
         (perf_seed.u('${K}adp1'), ${U}, 'stress_swap', 'both', null, current_date, current_date + 6,
          '{"swap": "shorter_session"}', 'A busy week', ${evidence}, 'coach', null);
  update adaptation_proposals set confirmed_at = now()
   where id in (perf_seed.u('${K}adc1'), perf_seed.u('${K}adc2'), perf_seed.u('${K}adc3'));

  -- TP-9's frozen outcomes, so coach_state's last-three read (#188) is timed
  -- over real rows: the newest old proposals, each measured by the job's own
  -- function on its check-back date. The job measures only confirmed
  -- adaptations, and a window that has ended can no longer be confirmed, so
  -- the seed writes the job's rows itself; the rows read are the same shape.
  insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome)
  select a.user_id, a.id, a.check_back_on, public.adaptation_outcome_measures(a.id)
    from adaptation_proposals a
   where a.user_id = ${U} and a.check_back_on < current_date
   order by a.check_back_on desc, a.id
   limit ${n(8)};

  -- The weekly minimum, reset a few times.
  insert into weekly_minimums (user_id, effective_from, min_lifts, min_runs, created_at)
  select ${U}, current_date - 1090 + w * 300, (array[3, 3, 4, 3])[w + 1], (array[2, 3, 3, null])[w + 1],
         now() - (1090 - w * 300) * interval '1 day'
    from generate_series(0, ${main ? 3 : 0}) w;

  -- The season's phase history on the live plan, confirmed one step at a
  -- time (each confirmation must start from the phase the athlete is in), an
  -- extension the coach proposed waiting, and a drop back dismissed.
  ${[
    ["start", null, 0, 0, null],
    ["advance", 0, 1, 289, null],
    ["extend", 1, 1, 489, 591],
    ["advance", 1, 2, 578, null],
    ["repeat", 2, 2, 728, null],
    ["advance", 2, 3, 867, null],
  ]
    .map(
      ([kind, from, to, on, revised]) => `insert into phase_transitions (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on,
                               revised_ends_on, reason, proposed_by, created_at)
  values (${U}, perf_seed.u('${K}tp1'), ${from === null ? "null" : `perf_seed.u('${K}ph${from}')`}, perf_seed.u('${K}ph${to}'),
          '${kind}', current_date - ${DAYS} + ${on}, ${revised === null ? "null" : `current_date - ${DAYS} + ${revised}`},
          'Phase ${kind}', 'athlete', now() - (${DAYS} - ${on}) * interval '1 day');`,
    )
    .join("\n  ")}
  insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on,
                                 reason, snapshot, proposed_by, confirmed_at)
  values (perf_seed.u('${K}pte'), ${U}, perf_seed.u('${K}tp1'), perf_seed.u('${K}ph3'), perf_seed.u('${K}ph3'), 'extend',
          current_date, current_date + 74, 'Two more weeks before the race', '{"ready": false}', 'coach', null),
         (perf_seed.u('${K}ptd'), ${U}, perf_seed.u('${K}tp1'), perf_seed.u('${K}ph3'), perf_seed.u('${K}ph2'), 'drop_back',
          current_date - 30, null, 'Missed a week', '{"ready": false}', 'coach', null);
  update phase_transitions set dismissed_at = now() where id = perf_seed.u('${K}ptd');

  -- The athlete's own thresholds on CONVENTION rules (read from the
  -- catalogue, so this follows it), one scoped to the current phase, one
  -- withdrawn later.
  insert into guardrail_overrides (id, user_id, rule_key, phase_id, value, reason, basis, created_at)
  select perf_seed.u('${K}go' || r.n), ${U}, r.key, case when r.n = 2 then perf_seed.u('${K}ph3') end,
         jsonb_build_object(r.param, ((r.bounds ->> 'min')::numeric + (r.bounds ->> 'max')::numeric) / 2),
         'My own call ' || r.n, case when r.n % 2 = 0 then 'personal_evidence' else 'athlete_choice' end,
         now() - (400 - r.n * 50) * interval '1 day'
    from (select c.key, p.key as param, p.value as bounds, row_number() over (order by c.key)::int as n
            from jsonb_each(public.guardrail_catalogue()) c
           cross join lateral (select key, value from jsonb_each(c.value -> 'params')
                                where value ? 'min' order by key limit 1) p
           where c.value ->> 'tag' = 'CONVENTION') r
   where r.n <= ${main ? 5 : 1};
  insert into guardrail_overrides (user_id, rule_key, value, reason, revokes_id, created_at)
  select ${U}, rule_key, null, 'Back to the default', id, now() - interval '20 days'
    from guardrail_overrides where id = perf_seed.u('${K}go1');

  -- The coach's drafts of next season against the live plan, under the cap
  -- of five open: some dismissed, two waiting.
  insert into season_proposals (id, user_id, objective, starts_on, ends_on, lead, goals, phases, events, rationale,
                                source_note, live_plan_id, created_at)
  select perf_seed.u('${K}sp' || k), ${U}, 'Next season, draft ' || (k + 1), current_date + 61, current_date + 300, 'balanced',
         jsonb_build_array(jsonb_build_object('kind', 'race', 'priority', 'A', 'label', 'Autumn marathon', 'event_index', 0)),
         jsonb_build_array(
           jsonb_build_object('name', 'Base', 'kind', 'base', 'modality', 'running', 'sessions_per_week', 4,
                              'starts_on', (current_date + 61)::text, 'ends_on', (current_date + 160)::text),
           jsonb_build_object('name', 'Build', 'kind', 'build', 'modality', 'running',
                              'starts_on', (current_date + 161)::text, 'ends_on', (current_date + 280)::text),
           jsonb_build_object('name', 'Taper', 'kind', 'taper', 'modality', 'running',
                              'starts_on', (current_date + 281)::text, 'ends_on', (current_date + 300)::text),
           jsonb_build_object('name', 'Keep strength', 'kind', 'maintenance', 'modality', 'strength',
                              'starts_on', (current_date + 61)::text, 'ends_on', (current_date + 300)::text)),
         jsonb_build_array(jsonb_build_object('kind', 'race', 'name', 'Autumn marathon', 'priority', 'A',
                                              'event_on', (current_date + 300)::text, 'distance_km', 42.195)),
         'Draft ' || (k + 1), 'coach chat', perf_seed.u('${K}tp1'), now() - k * interval '30 days'
    from generate_series(0, ${main ? 4 : 1}) k;
  update season_proposals set dismissed_at = now()
   where id in (select perf_seed.u('${K}sp' || k) from generate_series(2, 4) k);

  -- ST-53: a running coach's plan for most of a year, five runs a week, revised
  -- several times since, and the athlete's word on some. Every zone's today has a run.
  ${Array.from({ length: main ? 6 : 1 }, (_, i) => `
  insert into external_plans (id, user_id, source_kind, source_label, covers_from, covers_to, proposed_by)
  values (perf_seed.u('${K}ep${i}'), ${U}, 'coach_text', 'Coach Kim', current_date - 330 + ${i}, current_date + 35, 'coach');
  insert into planned_efforts (user_id, external_plan_id, planned_on, position, title, distance_km, source_labels)
  select ${U}, perf_seed.u('${K}ep${i}'), d::date, 0, 'Run', 8 + extract(isodow from d)::int,
         case extract(isodow from d)::int when 2 then array['key'] when 7 then array['long'] else array['easy'] end
    from generate_series(current_date - 330 + ${i}, current_date + 35, interval '1 day') d
   where extract(isodow from d)::int in (2, 3, 5, 6, 7) or abs(d::date - current_date) <= 1;
  update external_plans set confirmed_at = now(), effective_from = covers_from where id = perf_seed.u('${K}ep${i}');`).join("")}
  insert into effort_matches (user_id, planned_effort_id, activity_id, decided_at)
  select ${U}, e.id, case when e.planned_on::text like '%1' then null else a.id end, now() - interval '1 day'
    from planned_efforts e
    left join lateral (select x.id from v_live_activities x where x.user_id = e.user_id and is_run_sport(x.sport)
                        and (x.started_at at time zone '${tz}')::date = e.planned_on order by x.started_at limit 1) a on true
   where e.user_id = ${U} and e.external_plan_id = perf_seed.u('${K}ep${main ? 5 : 0}') and extract(day from e.planned_on)::int % 10 = 1
     and e.planned_on < current_date;
  `;
}

/**
 * Plans for everyone first, then history. The order matters for seeding
 * speed only: each prescription insert's guard trigger asks whether any set
 * was logged against its day, and with 30,000 freshly inserted, never
 * ANALYZEd sets the cached plan for that question scans them all, so a second
 * user's plan seeded after a first user's history took minutes. Production
 * has statistics; the "insert prescription" probe measures the real path
 * after ANALYZE. The December tables come last (they build on the history).
 * `analyze: false` leaves the tables without statistics, as right after a
 * bulk load (the C-3 case: scripts/garmin-mac/README.md, step 4); everything
 * timed for a budget runs after ANALYZE, except view-perf.test.mjs's #140
 * probes, which time the eligibility readers before it.
 */
export async function seedDataset(db, { users = [...MAIN_USERS, ...NOISE_USERS], log = () => {}, analyze = true } = {}) {
  await db.exec(HELPERS);
  const PARTS = ["plan", "history", "december"];
  const jobs = users.flatMap((u) => {
    const { plan, history } = userSql(u);
    return [{ u, part: "plan", sql: plan }, { u, part: "history", sql: history }, { u, part: "december", sql: decemberSql(u) }];
  });
  jobs.sort((a, b) => PARTS.indexOf(a.part) - PARTS.indexOf(b.part));
  for (const { u, part, sql } of jobs) {
    const t0 = performance.now();
    // auth.uid() is the owner while seeding: some triggers (an athlete's own
    // injury confirmation) accept only the owner's session.
    try {
      await db.exec(`begin;\nselect set_config('app.user_id', '${u.id}', true);\n${sql}\ncommit;`);
    } catch (e) {
      await db.exec(`rollback;`).catch(() => {});
      throw new Error(`seeding ${u.id} ${part}: ${e.message}${e.where ? ` (${e.where})` : ""}`);
    }
    log(`  seeded ${u.id} ${part} in ${((performance.now() - t0) / 1000).toFixed(1)} s`);
  }
  if (analyze) await db.exec(`analyze;`);
  const counts = (
    await db.query(`
      select (select count(*) from sets)::int sets,
             (select count(*) from sets where user_id = '${MAIN_USERS[0].id}')::int main_sets,
             (select count(*) from set_voids)::int voids,
             (select count(*) from sessions)::int sessions,
             (select count(*) from prescriptions)::int prescriptions,
             (select count(*) from planned_workouts)::int planned_workouts,
             (select count(*) from checkins)::int checkins,
             (select count(*) from coach_usage)::int coach_usage,
             (select count(*) from activities)::int activities`)
  ).rows[0];
  // The main lifter's rows in each December table (ST-139).
  counts.december = (
    await db.query(`select ${DECEMBER_TABLES.map(
      (t) => `(select count(*) from public.${t} where user_id = '${MAIN_USERS[0].id}')::int ${t}`,
    ).join(", ")}`)
  ).rows[0];
  return counts;
}

/**
 * ST-139: the reads and checks over the December tables, the way their
 * callers make them (the full-view reads are in listProbes with every view).
 */
async function decemberProbes(db, userId) {
  const U = `'${userId}'::uuid`;
  const read = (view, where) =>
    `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.${view} t where t.user_id = ${U} and ${where}`;
  // The newest Garmin run: what the MCP endurance tool opens (tools/endurance.ts).
  const [run] = (
    await db.query(`select id from public.activities where user_id = ${U} and source = 'garmin' and sport = 'run'
                       and duplicate_of is null and discarded_at is null order by started_at desc limit 1`)
  ).rows;
  const probes = [];
  if (run) {
    probes.push(
      { name: "activity detail: running dynamics (service)", object: "v_activity_running_dynamics", role: "service_role",
        sql: read("v_activity_running_dynamics", `t.activity_id = '${run.id}'`) },
      { name: "activity detail: descent (service)", object: "v_activity_descent", role: "service_role",
        sql: read("v_activity_descent", `t.activity_id = '${run.id}'`) },
      // The native activity screen's zones (ST-101); no service-role grant.
      { name: "activity detail: HR zone time (rls)", object: "activity_hr_zone_time", role: "authenticated",
        sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes
                from public.activity_hr_zone_time('${run.id}') t` },
      { name: "zones page: every change of zones (rls)", object: "zone_set_timeline", role: "authenticated",
        sql: `select length(public.zone_set_timeline(${U})::text)` },
      { name: "zones page: threshold two ways (rls)", object: "threshold_opinions", role: "authenticated",
        sql: `select length(public.threshold_opinions(${U})::text)` },
      // The post-run log: the guard stamps a confirmation time from the
      // athlete's history and supersedes the live note on every copy.
      { name: "insert annotation (rls)", object: "activity_annotations", role: "authenticated", writes: true,
        sql: `insert into public.activity_annotations (user_id, activity_id, carbs_g, fluid_ml, hr_source, proposed_by)
              values (${U}, '${run.id}', 45, 600, 'wrist', 'athlete')` },
    );
  }
  // The guardrail checks the MCP server runs before it writes (lib/guardrails.ts).
  probes.push(
    { name: "guardrail_check_program (service)", object: "guardrail_check_program", role: "service_role",
      sql: `select length(public.guardrail_check_program(${U}, (
              select jsonb_agg(jsonb_build_object('scheduled_date', (current_date + d)::text, 'prescriptions',
                       (select jsonb_agg(jsonb_build_object('exercise_id', id, 'sets', 4)) from perf_seed.ex where n < 6)))
                from generate_series(8, 14) d))::text)` },
    { name: "guardrail_check_season (service)", object: "guardrail_check_season", role: "service_role",
      sql: `select length(public.guardrail_check_season(${U}, jsonb_build_object(
              'goals', jsonb_build_array(jsonb_build_object('kind', 'race', 'priority', 'A', 'label', 'Autumn marathon',
                                                            'event_id', perf_seed.u('${userId}raceA')::text)),
              'events', '[]'::jsonb,
              'phases', jsonb_build_array(
                jsonb_build_object('name', 'Base', 'kind', 'base', 'modality', 'running',
                                   'starts_on', (current_date + 7)::text, 'ends_on', (current_date + 120)::text),
                jsonb_build_object('name', 'Lift', 'kind', 'accumulation', 'modality', 'strength',
                                   'starts_on', (current_date + 7)::text, 'ends_on', (current_date + 120)::text))))::text)` },
    { name: "guardrail_check_phase_change (service)", object: "guardrail_check_phase_change", role: "service_role",
      sql: `select length(public.guardrail_check_phase_change(${U}, 'extend', perf_seed.u('${userId}ph3'),
              perf_seed.u('${userId}ph3'))::text)` },
    { name: "guardrail_safety (service)", object: "guardrail_safety", role: "service_role",
      sql: `select length(public.guardrail_safety(${U})::text)` },
    // #132: it reads v_wellness_signals for resting HR. The athlete's own
    // reads (Today, allowed actions) call it through RLS.
    { name: "guardrail_safety (rls)", object: "guardrail_safety", role: "authenticated",
      sql: `select length(public.guardrail_safety(${U})::text)` },
  );
  return probes;
}

/** Every probe: a name, the SQL to time, the role to run it as, and whether it writes. */
export async function listProbes(db, userId = MAIN_USERS[0].id) {
  const views = (await db.query(`select viewname from pg_views where schemaname = 'public' order by 1`)).rows.map(
    (r) => r.viewname,
  );
  const probes = [];
  for (const v of views) {
    const read = `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.${v} t`;
    probes.push({ name: `${v} (rls)`, object: v, role: "authenticated", sql: read });
    probes.push({ name: `${v} (service)`, object: v, role: "service_role", sql: `${read} where t.user_id = '${userId}'` });
  }
  probes.push(...(await decemberProbes(db, userId)));
  const U = `'${userId}'::uuid`;
  probes.push(
    // MCP get_strength_status, as the tool asks: one user, baselines from the
    // last four weeks, ordered (supabase/functions/mcp-server/tools/get_strength_status.ts).
    { name: "get_strength_status gate read", object: "v_strength_gate_inputs", role: "service_role",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from (
              select * from public.v_strength_gate_inputs
               where user_id = ${U} and baseline_date >= current_date - 28
               order by exercise_id, baseline_date, baseline_session_id) t` },
  );
  probes.push(
    // The Strength panel's newest week per lift, as the Today line and the
    // coach state read it (TP-3): one user, is_latest. is_latest is a window
    // result, so this costs the full service read; it is here to say so.
    { name: "strength panel latest", object: "v_primary_lift_trend", role: "service_role",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.v_primary_lift_trend t
             where t.user_id = ${U} and t.is_latest` },
  );
  probes.push(
    // TP-6: this week's domain minutes, as the Today line and the coach state
    // (run_domains_7d) read them: the started_at filter reaches the runs before
    // any stream is unnested, so this stays well under the full read.
    { name: "run domains 7d", object: "v_run_domain_time", role: "service_role",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.v_run_domain_time t
             where t.user_id = ${U} and t.started_at >= now() - interval '7 days'` },
  );
  probes.push(
    { name: "app_tz(uuid) x1000", object: "app_tz", role: "service_role",
      sql: `select count(public.app_tz(${U})) from generate_series(1, 1000)` },
    { name: "app_tz() (rls)", object: "app_tz", role: "authenticated", sql: `select public.app_tz()` },
    { name: "coach_enabled", object: "coach_enabled", role: "authenticated", sql: `select public.coach_enabled(${U})` },
    { name: "lookup_plan_creation_receipt", object: "lookup_plan_creation_receipt", role: "service_role",
      sql: `select public.lookup_plan_creation_receipt(${U}, gen_random_uuid(), 'mcp_repeat',
              '{"planned_workout_id":"x","scheduled_date":"2026-01-01","confirm_change":false}'::jsonb)` },
    { name: "reserve_coach_turn", object: "reserve_coach_turn", role: "service_role", writes: true,
      sql: `select public.reserve_coach_turn(${U}, gen_random_uuid(), 1000000, 1e12)` },
    { name: "reserve_coach_extraction", object: "reserve_coach_extraction", role: "service_role", writes: true,
      sql: `select public.reserve_coach_extraction(${U}, gen_random_uuid(), 1000, 100, 1e12)` },
    // The live-workout write: one set into the open session, through every
    // insert trigger (load consistency, late-set restore).
    { name: "insert set (rls)", object: "sets", role: "authenticated", writes: true,
      sql: `insert into public.sets (id, user_id, session_id, exercise_id, set_index, load_kg, reps)
            select gen_random_uuid(), ${U}, md5('${userId}open')::uuid, (select id from perf_seed.ex where n = 0), 0, 100, 5` },
    // Native sync (ST-136). The first page of an initial sync (from nothing,
    // 1000 entries, each row read back through RLS), and the round a device
    // that is caught up runs after every ping: it must stay cheap however
    // long the user's history is.
    { name: "sync_pull initial page (rls)", object: "sync_pull", role: "authenticated",
      sql: `select length(public.sync_pull('{}'::jsonb, 1000)::text)` },
    // The caught-up cursor is built the way the pull stamps one (epoch,
    // schema version of every stream, watermark now). A reset would time the
    // wrong path, so it fails instead, naming the reason. Not `1 / 0`: the
    // planner folds that constant and raises it whether or not the branch runs.
    { name: "sync_pull caught-up round (rls)", object: "sync_pull", role: "authenticated",
      sql: `select case when (p->>'reset')::boolean
                    then ('sync_pull reset: ' || coalesce(p->>'reset_reason', '?'))::int
                    else length(p::text) end
              from (select public.sync_pull(jsonb_build_object(
                'e', (select md5(concat_ws(':', s.system_identifier, c.timeline_id, e.epoch))
                        from pg_control_system() s, pg_control_checkpoint() c, sync.epoch e),
                'v', (select sum(version)::int from sync.streams),
                'w', pg_snapshot_xmin(pg_current_snapshot())::text), 1000) p) x` },
    // A plan edit: one prescription into a future day. The guard trigger asks
    // whether any set was ever logged against the day's prescriptions.
    { name: "insert prescription (rls)", object: "prescriptions", role: "authenticated", writes: true,
      sql: `insert into public.prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
            select ${U}, w.id, (select id from perf_seed.ex where n = 0), 99, 3, 5, 5, 100
            from public.planned_workouts w where w.user_id = ${U} and w.scheduled_date > current_date
            order by w.scheduled_date limit 1` },
  );
  probes.push(
    // TP-2: the load chart and the Today line, as they read. The Trends card
    // reads 26 weeks of the lines (the Mac 52); the Today line and the coach
    // state read this week beside its usual.
    { name: "load trend 26 weeks (rls)", object: "v_load_trend", role: "authenticated",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.v_load_trend t
             where t.local_date >= current_date - 182` },
    { name: "load trend 26 weeks (service)", object: "v_load_trend", role: "service_role",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.v_load_trend t
             where t.user_id = ${U} and t.local_date >= current_date - 182` },
    { name: "this week vs usual (service)", object: "v_weekly_load_vs_usual", role: "service_role",
      sql: `select count(*)::int n, coalesce(sum(length(t::text)), 0)::bigint bytes from public.v_weekly_load_vs_usual t
             where t.user_id = ${U} and t.in_progress` },
  );
  probes.push(
    // TP-5: the Today glance, as the native Today asks for it (the athlete,
    // through RLS) and as a service read does (the coach state, TP-8, builds
    // on it). The whole answer is serialized, so nothing is skipped.
    { name: "training_picture_today (rls)", object: "training_picture_today", role: "authenticated",
      sql: `select length(public.training_picture_today(${U})::text)` },
    { name: "training_picture_today (service)", object: "training_picture_today", role: "service_role",
      sql: `select length(public.training_picture_today(${U})::text)` },
    // TP-12: the coach's safety field, read on every coach turn by the service
    // role (coach/context.ts); the athlete may read their own.
    { name: "coach_safety (rls)", object: "coach_safety", role: "authenticated",
      sql: `select length(public.coach_safety(${U})::text)` },
    { name: "coach_safety (service)", object: "coach_safety", role: "service_role",
      sql: `select length(public.coach_safety(${U})::text)` },
  );
  probes.push(
    // TP-7 and TP-8: read on EVERY in-app coach turn (the per-turn block reads
    // coach_state, which calls guardrail_allowed_actions for both kinds) and by
    // MCP get_training_state and propose_adjustment's check. The whole answer
    // is serialized, so nothing is skipped.
    { name: "guardrail_allowed_actions strength (rls)", object: "guardrail_allowed_actions", role: "authenticated",
      sql: `select length(public.guardrail_allowed_actions(${U}, 'strength', '{}'::jsonb)::text)` },
    { name: "guardrail_allowed_actions strength (service)", object: "guardrail_allowed_actions", role: "service_role",
      sql: `select length(public.guardrail_allowed_actions(${U}, 'strength', '{}'::jsonb)::text)` },
    { name: "guardrail_allowed_actions running (service)", object: "guardrail_allowed_actions", role: "service_role",
      sql: `select length(public.guardrail_allowed_actions(${U}, 'running', '{}'::jsonb)::text)` },
    { name: "coach_state (rls)", object: "coach_state", role: "authenticated",
      sql: `select length(public.coach_state(${U})::text)` },
    { name: "coach_state (service)", object: "coach_state", role: "service_role",
      sql: `select length(public.coach_state(${U})::text)` },
  );
  probes.push(
    // TP-9: the check-back job measures one confirmed adaptation a call, once,
    // daily (evaluate_adaptation_outcomes). Timed on the athlete's latest
    // replan, which spans both sides: lifting sessions, every running read
    // (each run's eligibility through the LATERAL OFFSET 0 probe), the long
    // run against the 8 weeks before, and the pain trend. Execute is revoked
    // from clients, so there is no RLS path: the service role is the role an
    // operator runs it as, and the scheduler bypasses RLS like it.
    { name: "adaptation_outcome_measures (service)", object: "adaptation_outcome_measures", role: "service_role",
      sql: `select length(public.adaptation_outcome_measures(
              (select id from public.adaptation_proposals
                where user_id = ${U} and kind = 'detraining_replan' order by starts_on desc, id limit 1))::text)` },
  );
  probes.push(
    // TP-11: the fuel rules. coach_fuel is the state document's fuel field: MCP
    // get_fuelling reads it, and every coach turn does through coach_state
    // (#205). It reads the last long runs (v_fuel_history) and calls
    // guardrail_allowed_actions for kind fuel. fuel_under_fuelling runs in the
    // daily job and in the coach_observations trigger; protein_target on
    // request. This dataset has no A race inside ultra.fuelling's window, so
    // the "A race ahead" probe adds one for its own transaction (a DO block,
    // rolled back like every probe) and times the whole active path: the race,
    // its plan and both long-run reads.
    { name: "guardrail_allowed_actions fuel (rls)", object: "guardrail_allowed_actions", role: "authenticated",
      sql: `select length(public.guardrail_allowed_actions(${U}, 'fuel', '{}'::jsonb)::text)` },
    { name: "guardrail_allowed_actions fuel (service)", object: "guardrail_allowed_actions", role: "service_role",
      sql: `select length(public.guardrail_allowed_actions(${U}, 'fuel', '{}'::jsonb)::text)` },
    { name: "guardrail_allowed_actions fuel, A race ahead (rls)", object: "guardrail_allowed_actions", role: "authenticated",
      sql: `do $$ begin
              insert into public.events (user_id, kind, name, event_on, priority, distance_km)
              values (${U}, 'race', 'view-perf ultra', current_date + 30, 'A', 50);
              perform length(public.guardrail_allowed_actions(${U}, 'fuel', '{}'::jsonb)::text);
            end $$` },
    { name: "coach_state, A race ahead (rls)", object: "coach_state", role: "authenticated",
      sql: `do $$ begin
              insert into public.events (user_id, kind, name, event_on, priority, distance_km)
              values (${U}, 'race', 'view-perf ultra', current_date + 30, 'A', 50);
              perform length(public.coach_state(${U})::text);
            end $$` },
    { name: "coach_fuel (rls)", object: "coach_fuel", role: "authenticated",
      sql: `select length(public.coach_fuel(${U})::text)` },
    { name: "coach_fuel (service)", object: "coach_fuel", role: "service_role",
      sql: `select length(public.coach_fuel(${U})::text)` },
    { name: "fuel_under_fuelling (rls)", object: "fuel_under_fuelling", role: "authenticated",
      sql: `select length(public.fuel_under_fuelling(${U})::text)` },
    { name: "fuel_under_fuelling (service)", object: "fuel_under_fuelling", role: "service_role",
      sql: `select length(public.fuel_under_fuelling(${U})::text)` },
    { name: "protein_target (rls)", object: "protein_target", role: "authenticated",
      sql: `select length(public.protein_target(${U})::text)` },
    { name: "protein_target (service)", object: "protein_target", role: "service_role",
      sql: `select length(public.protein_target(${U}, true)::text)` },
  );
  // feat/run-status. run_status is a run's page and the phone's Today (a read of
  // its own, so neither waits for it); coach_state calls both coach reads on
  // every turn, timed inside it above. The A race makes every finding apply,
  // and the run added is 7 h at a 2 s stride: the longest anyone has.
  const raceAhead = (work) => `do $$ declare v uuid; who text := current_user; begin
              -- Written as a sync writes it; read as the probe's role.
              perform set_config('role', 'none', true);
              insert into public.events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m)
              values (${U}, 'race', 'view-perf ultra', current_date + 30, 'A', 50, 2000, 2000);
              insert into public.activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m, avg_hr)
              values (${U}, 'manual', 'view-perf-7h', 'run', now() - interval '1 minute', 25200, 25200, 63000, 1500, 1500, 140) returning id into v;
              insert into public.activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s)
              select v, ${U}, c.channel, c.unit, array(select case c.channel when 'time' then g * 2 when 'distance' then g * 5
                       when 'altitude' then 300 + 60 * sin(g / 120.0) else 140 end::float8 from generate_series(0, 12599) g), 12600, 2
                from (values ('time', 's'), ('distance', 'm'), ('altitude', 'm'), ('heart_rate', 'bpm'), ('gct_balance', 'pct')) c(channel, unit);
              perform set_config('role', who, true);
              ${work}
            end $$`;
  probes.push(...["rls", "service"].flatMap((as) => [
    ["run_status", `perform public.run_status(${U}, v);`],
    ["coach_run_statuses", `perform public.coach_run_statuses(${U});`],
    ["race_readiness", `perform public.race_readiness(${U});`],
    ["coach_race_readiness", `perform public.coach_race_readiness(${U});`],
  ].map(([f, work]) => ({
    name: `${f}, 7 h run and A race (${as})`, object: f, role: as === "rls" ? "authenticated" : "service_role", sql: raceAhead(work),
  }))));
  // On track, once the card is up: the long runs of two stretches of 42 days, 24 at most.
  probes.push({ name: "runs_held, 24 long runs (rls)", object: "runs_held", role: "authenticated",
    sql: `select * from public.runs_held(array(select id from public.v_live_activities a where user_id = ${U} and exists (select 1 from public.activity_streams s where s.activity_id = a.id and s.channel = 'time') order by moving_s desc nulls last limit 24))` });
  probes.push(...["rls", "service"].map((as) => ({
    name: `run_facts (${as})`, object: "run_facts", role: as === "rls" ? "authenticated" : "service_role",
    // The widest any reader asks for: a run's status, 210 days back.
    sql: `select * from public.run_facts(${U}, current_date - 210, current_date)`,
  })));
  // ST-52: read when a review is asked for, never per turn. The longest custom
  // window; a phase run adds its gates (evaluate_gate, timed in coach_state).
  probes.push(...["rls", "service"].map((as) => ({
    name: `block_review_evidence (${as})`, object: "block_review_evidence", role: as === "rls" ? "authenticated" : "service_role",
    sql: `select length(public.block_review_evidence(${U}, null, public.guardrail_today(${U}) - 111, public.guardrail_today(${U}))::text)`,
  })));
  return probes;
}

/** One timed run, rolled back. `rows` is the probe's `n` column when it has one. */
async function runOnce(db, probe, userId) {
  // PGlite is a single connection: role and GUC are reset around every probe.
  await db.exec(`begin; set local role ${probe.role}; select set_config('app.user_id', '${userId}', true);`);
  const t0 = performance.now();
  try {
    const res = await db.query(probe.sql);
    const n = res.rows[0]?.n;
    return { ms: performance.now() - t0, rows: typeof n === "number" ? n : null };
  } finally {
    await db.exec(`rollback;`);
  }
}

export function budgetFor(name) {
  return BUDGETS[name]?.ms ?? DEFAULT_BUDGET_MS;
}

/** CALIBRATION_SQL's fastest of `runs` runs, after one to warm. */
export async function calibrate(db, runs = 5) {
  let best = Infinity;
  for (let i = 0; i <= runs; i++) {
    const t0 = performance.now();
    await db.query(CALIBRATION_SQL);
    if (i > 0) best = Math.min(best, performance.now() - t0);
  }
  return best;
}

/** This runner's speed against the reference, clamped to [MIN_SCALE, MAX_SCALE]. */
export function runnerScale(calibrationMs) {
  return Math.min(MAX_SCALE, Math.max(MIN_SCALE, calibrationMs / CALIBRATION_REFERENCE_MS));
}

const median = (xs) => [...xs].sort((a, b) => a - b)[Math.floor(xs.length / 2)];

/**
 * The verdict on one probe from its attempts ({ times, budget } per round, the
 * budget already scaled for that round): over only if EVERY round's fastest
 * run is over that round's budget. Reports the round that came closest.
 */
export function judge(attempts) {
  const scored = attempts.map((a) => ({ ...a, best: Math.min(...a.times) }));
  const closest = scored.reduce((x, y) => (y.best / y.budget < x.best / x.budget ? y : x));
  return {
    best_ms: +closest.best.toFixed(1),
    median_ms: +median(closest.times).toFixed(1),
    budget_ms: Math.round(closest.budget),
    runs: scored.reduce((n, a) => n + a.times.length, 0),
    rounds: scored.length,
    over: scored.every((a) => a.best > a.budget),
  };
}

/**
 * Time every probe; returns rows sorted slowest first. `scale` overrides the
 * runner calibration (tests); `retries` rounds re-time what came out over;
 * `budgetOf` maps a probe name to its unscaled budget (default: BUDGETS).
 */
export async function measure(db, { userId = MAIN_USERS[0].id, runs = RUNS, retries = RETRIES, scale, filter, budgetOf = budgetFor, log = () => {} } = {}) {
  const probes = (await listProbes(db, userId)).filter((p) => !filter || filter(p));
  const roundScale = async () => scale ?? runnerScale(await calibrate(db));
  const timed = async (p, budget) => {
    const warm = await runOnce(db, p, userId);
    const times = [];
    for (let i = 0; i < runs; i++) {
      times.push((await runOnce(db, p, userId)).ms);
      // Far over budget on the warm-up AND on a timed run: that is the
      // evidence, and more runs of a quadratic view would hold the suite.
      // One slow warm-up alone is not (a busy runner can stall one run).
      if (warm.ms > budget * ABORT_FACTOR && times[0] > budget * ABORT_FACTOR) {
        return { times, budget, rows: warm.rows, aborted: true };
      }
    }
    return { times, budget, rows: warm.rows, aborted: false };
  };
  let s = await roundScale();
  const scales = [s];
  const state = [];
  for (const p of probes) {
    const a = await timed(p, budgetOf(p.name) * s);
    state.push({ p, attempts: [a], rows: a.rows });
    log(`  ${Math.min(...a.times).toFixed(1).padStart(9)} ms  ${p.name}`);
  }
  for (let round = 1; round <= retries; round++) {
    const suspects = state.filter(({ attempts }) => {
      const last = attempts.at(-1);
      return !last.aborted && attempts.every((a) => Math.min(...a.times) > a.budget);
    });
    if (suspects.length === 0) break;
    s = await roundScale();
    scales.push(s);
    log(`  retry ${round} (runner scale ${s.toFixed(2)}): ${suspects.map((x) => x.p.name).join(", ")}`);
    for (const x of suspects) x.attempts.push(await timed(x.p, budgetOf(x.p.name) * s));
  }
  const rows = state
    .map(({ p, attempts, rows }) => ({ name: p.name, object: p.object, role: p.role, rows, ...judge(attempts) }))
    .sort((a, b) => b.best_ms - a.best_ms);
  // The runner scale of each round, for the report.
  return Object.defineProperty(rows, "scales", { value: scales });
}

/** The pre-fix app_tz(uuid) of 20261004010000, which scanned pg_timezone_names per call (ST-107). */
export async function st107AppTz() {
  const sql = await readFile(join(root, "supabase", "migrations", "20261004010000_validate_user_timezones.sql"), "utf8");
  const m = sql.match(/create or replace function public\.app_tz\(p_user_id uuid\)[\s\S]*?\n\$\$;/);
  if (!m) throw new Error("could not find the pre-ST-107 app_tz(uuid) in 20261004010000");
  return m[0];
}

export function formatTable(rows, limit = rows.length) {
  const lines = [
    "| # | object | role | rows | best ms | median ms | budget ms | runs |",
    "| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |",
  ];
  rows.slice(0, limit).forEach((r, i) =>
    lines.push(
      `| ${i + 1} | ${r.name}${r.over ? " **OVER**" : ""} | ${r.role} | ${r.rows ?? ""} | ${r.best_ms} | ${r.median_ms} | ${r.budget_ms} | ${r.runs}${r.rounds > 1 ? ` (${r.rounds} rounds)` : ""} |`,
    ),
  );
  return lines.join("\n");
}

async function main() {
  const args = process.argv.slice(2);
  const jsonOut = args.includes("--json") ? args[args.indexOf("--json") + 1] : null;
  const t0 = performance.now();
  const db = await bootDatabase();
  const counts = await seedDataset(db, { log: console.log });
  const seededMs = performance.now() - t0;
  console.log(`dataset (${(seededMs / 1000).toFixed(1)} s): ${JSON.stringify(counts)}`);
  const calibration = await calibrate(db);
  console.log(
    `calibration: ${calibration.toFixed(1)} ms (reference ${CALIBRATION_REFERENCE_MS} ms; runner scale ${runnerScale(calibration).toFixed(2)})`,
  );
  const rows = await measure(db, { log: process.stderr.isTTY || args.includes("--progress") ? console.error : () => {} });
  console.log(`runner scale per round: ${rows.scales.map((s) => s.toFixed(2)).join(", ")}`);
  console.log(formatTable(rows));
  const december = await decemberViews(db);
  const empty = rows.filter((r) => december.includes(r.object) && r.rows === 0).map((r) => r.name);
  console.log(`\nviews over the December tables (${december.length}): ${empty.length ? `EMPTY: ${empty.join(", ")}` : "every probe read rows"}`);
  const over = rows.filter((r) => r.over);
  if (jsonOut) {
    const { writeFile } = await import("node:fs/promises");
    await writeFile(jsonOut, JSON.stringify({ counts, calibration, scales: rows.scales, rows }, null, 2));
  }
  await db.close();
  if (over.length) {
    console.error(`\n${over.length} object(s) over budget: ${over.map((r) => r.name).join(", ")}`);
    process.exit(1);
  }
  console.log(`\nall ${rows.length} probes within budget`);
}

if (import.meta.url === `file://${process.argv[1]}`) await main();
