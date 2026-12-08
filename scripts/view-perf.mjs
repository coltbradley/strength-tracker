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
//   - A view is read in FULL for the user: `sum(length(t::text))` forces
//     every column, so the planner cannot drop a per-row app_tz() call the
//     way it would for count(*). Real callers filter further, so this is an
//     upper bound, which is what a budget should be.
//   - Each probe runs once to warm, then RUNS times; the median is compared
//     with the budget.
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
  ...both("v_strength_gate_inputs", 2500, "one row per lift per session over all history (~3,900 here) from four linear passes over working sets; get_strength_status reads four weeks of it, timed separately"),
  "get_strength_status gate read": { ms: 2000, reason: "the baseline_date filter cannot reach below the windows (each baseline's inputs depend on the sessions after it), so this costs the same as the full service read" },
  ...both("v_adherence", 1200, "every logged set against its prescription and training max"),
  ...both("v_strength_fatigue_flags", 1200, "reads v_adherence in full"),
  // TP-4. Measured 2026-12-08 on the owner's Mac mini under background QoS
  // (nice 19, taskpolicy -b), where v_wellbeing_signals also reads 600-750:
  // rls 550-740, service 430.
  ...both("v_legs_weekly", 1500, "reads v_weekly_fractional_sets (app_tz per set row) for five lower-body muscles; the muscle filter reaches the set scan, so about half that view's cost, plus one row per run"),
  // TP-6. The stream scans spec 8 names as the risk, bounded as it asks: every
  // read is of runs started in the last 56 days (here ~40 runs of 45-75 min,
  // 1 s samples, up to four channels unnested per run), inside a per-run
  // LATERAL after the user filter, so the cost is linear in the athlete's last
  // 8 weeks of samples and never in their history or in other users'.
  // Measured 2026-12-08 on the owner's Mac mini under background QoS while a
  // CPU-heavy app ran (v_legs_weekly read 1,250-2,600 ms in the same runs, 2-4x
  // its TP-4 figure): best efforts 0.6-2.9 s, domain time 1.4-2.2 s,
  // candidates 2.2-4.4 s. Real callers filter further ("run domains 7d" below
  // is the Today and coach-state read) and the candidates are read nightly.
  ...both("v_run_best_efforts", 2500, "per run: time, distance and power unnested into 5 s buckets, then each of six durations' best window; 8 weeks of runs"),
  ...both("v_run_domain_time", 2500, "per run: time (twice, shifted), heart rate and the upper channel unnested and classified sample by sample; 8 weeks of runs"),
  ...both("v_anchor_candidates", 5000, "reads v_run_best_efforts in full, plus the drift test's per-minute HR and speed for every flat run of 40+ minutes; 8 weeks of runs; read by the nightly job"),
};

function both(view, ms, reason) {
  return { [`${view} (rls)`]: { ms, reason }, [`${view} (service)`]: { ms, reason } };
}

export const RUNS = Number(process.env.VIEW_PERF_RUNS ?? 3);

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
 * TP-6 (v_run_best_efforts, v_run_domain_time, v_anchor_candidates,
 * v_zone_sets): the athlete's anchors and power source, 1 s streams (time,
 * distance, heart rate, speed, native power; 5-minute surges every 20
 * minutes) on every intervals.icu run of the last 70 days, so the 56-day
 * bound has runs on both sides of it, and a steady 45-minute treadmill run
 * each week, so the drift test reads streams too. Main users only: the stream
 * views read a run's streams inside a per-run LATERAL after the user filter,
 * so another user's streams are never touched, and seeding them would only
 * cost time.
 */
function tp6Sql(U) {
  const streams = (where) => `
  insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
  select a.id, a.user_id, c.channel, c.unit, c.samples, cardinality(c.samples), 1, c.src
    from activities a
   cross join lateral (
     select array_agg(y.g::float8 order by y.g) t, array_agg(y.cd order by y.g) d, array_agg(y.h order by y.g) h,
            array_agg(y.v order by y.g) v, array_agg(y.p order by y.g) p
       from (select x.*, sum(x.v) over (order by x.g) cd
               from (select g,
                            (2.9 + case when a.sport = 'run' and (g / 300) % 4 = 3 then 1.4 else 0 end)::float8 v,
                            (138 + case when a.sport = 'run' then (g / 120) % 25 else (g / 1500) * 3 end)::float8 h,
                            (230 + case when a.sport = 'run' and (g / 300) % 4 = 3 then 90 else 0 end)::float8 p
                       from generate_series(0, a.elapsed_s - 1) g) x) y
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
  insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m)
  select ${U}, 'manual', 'tm' || i, 'treadmill running', now() - (i * interval '7 days') - interval '50 hours', 2700, 2700, 8100
  from generate_series(0, 9) i;
  ${streams(`a.source = 'intervals_icu' and a.started_at >= now() - interval '70 days'`)}
  ${streams(`a.source = 'manual' and a.external_id like 'tm%'`)}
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
 * Plans for everyone first, then history. The order matters for seeding
 * speed only: each prescription insert's guard trigger asks whether any set
 * was logged against its day, and with 30,000 freshly inserted, never
 * ANALYZEd sets the cached plan for that question scans them all, so a second
 * user's plan seeded after a first user's history took minutes. Production
 * has statistics; the "insert prescription" probe measures the real path
 * after ANALYZE.
 */
export async function seedDataset(db, { users = [...MAIN_USERS, ...NOISE_USERS], log = () => {} } = {}) {
  await db.exec(HELPERS);
  const jobs = users.flatMap((u) => {
    const { plan, history } = userSql(u);
    return [{ u, part: "plan", sql: plan }, { u, part: "history", sql: history }];
  });
  jobs.sort((a, b) => (a.part === b.part ? 0 : a.part === "plan" ? -1 : 1));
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
  await db.exec(`analyze;`);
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
  return counts;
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
  return probes;
}

async function runOnce(db, probe, userId) {
  // PGlite is a single connection: role and GUC are reset around every probe.
  await db.exec(`begin; set local role ${probe.role}; select set_config('app.user_id', '${userId}', true);`);
  const t0 = performance.now();
  try {
    await db.query(probe.sql);
  } finally {
    const ms = performance.now() - t0;
    await db.exec(`rollback;`);
    runOnce.last = ms;
  }
  return runOnce.last;
}

export function budgetFor(name) {
  return BUDGETS[name]?.ms ?? DEFAULT_BUDGET_MS;
}

/** Time every probe; returns rows sorted slowest first. */
export async function measure(db, { userId = MAIN_USERS[0].id, runs = RUNS, filter, log = () => {} } = {}) {
  const probes = (await listProbes(db, userId)).filter((p) => !filter || filter(p));
  const results = [];
  for (const p of probes) {
    const warm = await runOnce(db, p, userId);
    const times = [];
    // Far over budget on the warm-up already: that run is the evidence, and
    // repeating a quadratic view would hold the suite for minutes.
    if (warm > budgetFor(p.name) * 4) times.push(warm);
    else for (let i = 0; i < runs; i++) times.push(await runOnce(db, p, userId));
    times.sort((a, b) => a - b);
    const median = times[Math.floor(times.length / 2)];
    const budget = budgetFor(p.name);
    results.push({ name: p.name, object: p.object, role: p.role, median_ms: +median.toFixed(1), budget_ms: budget, over: median > budget });
    log(`  ${median.toFixed(1).padStart(9)} ms  ${p.name}`);
  }
  return results.sort((a, b) => b.median_ms - a.median_ms);
}

/** The pre-fix app_tz(uuid) of 20261004010000, which scanned pg_timezone_names per call (ST-107). */
export async function st107AppTz() {
  const sql = await readFile(join(root, "supabase", "migrations", "20261004010000_validate_user_timezones.sql"), "utf8");
  const m = sql.match(/create or replace function public\.app_tz\(p_user_id uuid\)[\s\S]*?\n\$\$;/);
  if (!m) throw new Error("could not find the pre-ST-107 app_tz(uuid) in 20261004010000");
  return m[0];
}

export function formatTable(rows, limit = rows.length) {
  const lines = ["| # | object | role | median ms | budget ms |", "| ---: | --- | --- | ---: | ---: |"];
  rows.slice(0, limit).forEach((r, i) =>
    lines.push(`| ${i + 1} | ${r.name}${r.over ? " **OVER**" : ""} | ${r.role} | ${r.median_ms} | ${r.budget_ms} |`),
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
  const rows = await measure(db, { log: process.stderr.isTTY || args.includes("--progress") ? console.error : () => {} });
  console.log(formatTable(rows));
  const over = rows.filter((r) => r.over);
  if (jsonOut) {
    const { writeFile } = await import("node:fs/promises");
    await writeFile(jsonOut, JSON.stringify({ counts, rows }, null, 2));
  }
  await db.close();
  if (over.length) {
    console.error(`\n${over.length} object(s) over budget: ${over.map((r) => r.name).join(", ")}`);
    process.exit(1);
  }
  console.log(`\nall ${rows.length} probes within budget`);
}

if (import.meta.url === `file://${process.argv[1]}`) await main();
