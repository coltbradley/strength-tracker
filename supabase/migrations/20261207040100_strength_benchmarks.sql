-- ST-103 added scope: progress measures beyond e1RM. Branch
-- feat/strength-roles-benchmarks. Spec:
-- docs/superpowers/specs/2026-12-06-adaptive-training-design.md sections 6, 7
-- and 11 ("unilateral strength and power for runners"). Real feedback asked
-- for isometric holds, single-leg calf reps and hop tests, none of which an
-- e1RM can see: v_e1rm needs load > 0 and 1-8 reps, so a 25-rep bodyweight
-- calf raise, a 45 s wall sit and 20 pogo hops are all invisible to it.
--
-- Four benchmark kinds, one shape. Each is a MEASURED VALUE per session at one
-- fixed load (like with like, the rule the fatigue flags already keep), and
-- each session is offered as a candidate baseline compared with every later
-- session at the same load, exactly like v_strength_gate_inputs: a view takes
-- no parameter, so the caller filters baseline_date >= block start and takes
-- the earliest row.
--
--   rep_capacity  most reps in one working set at exactly this load (a
--                 bodyweight pull-up max at load 0 counts). Rep sets only:
--                 reps > 0, no duration. Plyometric exercises are hop_test.
--   hold_time     longest timed working set (duration_seconds) at this load:
--                 planks, wall sits, isometric holds, and carries, which are
--                 timed the same way. A hold IS its seconds.
--   unilateral    rep_capacity for one-limb movements. The name decides, with
--                 the same pattern the PWA uses (pwa/src/lib/loadEntry.ts,
--                 UNILATERAL_NAME). load_entry does NOT: 'per_side' means a
--                 PAIR of implements, two hands, which is bilateral. One limb
--                 is logged as its own set (loadEntry.ts), so the most reps in
--                 a set IS the per-side number; sides are not modelled, so
--                 left and right are not told apart.
--   hop_test      reactive hops: exercises whose library category is
--                 'plyometrics'. Most ground contacts in one set at this load,
--                 plus the session's total contacts.
--
-- Rules kept (AGENTS.md):
--   * security_invoker, over v_live_sets (voids and discards excluded), never
--     sets; nothing stored.
--   * Counts and measured values only. No ratio, no percentage, no score.
--   * Nothing reads rpe. A benchmark never needs a rating.
--   * improved is NULL when nothing came after the baseline (the gate waits),
--     never false.
--   * A tick (reps 0, no duration) is no benchmark of anything.

create view v_strength_benchmark_points with (security_invoker = true) as
with tagged as (
  select s.user_id, s.exercise_id, s.session_id, s.performed_at, s.load_kg,
         s.reps, s.duration_seconds,
         lower(coalesce(e.category, '')) = 'plyometrics' as plyometric,
         e.name ~* ('\y(single|one|1)[- ]?(arm|armed|leg|legged|side|sided|hand|handed)\y'
                    '|\yalternat(e|es|ed|ing)\y|\yunilateral\y|\ysplit squats?\y'
                    '|\ylunges?\y|\ystep[- ]?ups?\y') as unilateral
    from v_live_sets s
    join exercises e on e.id = s.exercise_id
   where s.set_type = 'working'
), classified as (
  select t.*,
         case
           when t.duration_seconds is not null then 'hold_time'
           when t.reps > 0 and t.plyometric then 'hop_test'
           when t.reps > 0 and t.unilateral then 'unilateral'
           when t.reps > 0 then 'rep_capacity'
         end as kind
    from tagged t
)
select c.user_id,
       c.exercise_id,
       c.kind,
       c.unilateral,
       c.load_kg,
       case when c.kind = 'hold_time' then 'seconds' else 'reps' end as measure,
       c.session_id,
       min(c.performed_at) as performed_at,
       (min(c.performed_at) at time zone app_tz(c.user_id))::date as local_date,
       max(case when c.kind = 'hold_time' then c.duration_seconds else c.reps end) as best_value,
       sum(case when c.kind = 'hold_time' then c.duration_seconds else c.reps end)::integer as total_value,
       count(*)::integer as sets
  from classified c
 where c.kind is not null
 group by c.user_id, c.exercise_id, c.kind, c.unilateral, c.load_kg, c.session_id;

comment on view v_strength_benchmark_points is
  'Non-e1RM benchmark points: per lift, kind, load and session, the best '
  'single-set value (reps, or seconds for hold_time), the session total and '
  'the set count. Kinds: rep_capacity, hold_time, unilateral, hop_test. '
  'Working sets only; nothing reads rpe.';

create view v_strength_benchmarks with (security_invoker = true) as
with seq as (
  select p.*,
         count(*) over later as sessions_after_baseline,
         max(p.best_value) over later as best_after_value,
         first_value(p.session_id) over whole as latest_session_id,
         first_value(p.local_date) over whole as latest_date,
         first_value(p.best_value) over whole as latest_value
    from v_strength_benchmark_points p
  window later as (partition by p.user_id, p.exercise_id, p.kind, p.load_kg
                   order by p.performed_at, p.session_id
                   rows between 1 following and unbounded following),
         whole as (partition by p.user_id, p.exercise_id, p.kind, p.load_kg
                   order by p.performed_at desc, p.session_id desc
                   rows between unbounded preceding and unbounded following)
)
select s.user_id,
       s.exercise_id,
       s.kind,
       s.unilateral,
       s.load_kg,
       s.measure,
       s.session_id as baseline_session_id,
       s.performed_at as baseline_performed_at,
       s.local_date as baseline_date,
       s.best_value as baseline_value,
       s.total_value as baseline_total,
       s.sets as baseline_sets,
       s.latest_session_id,
       s.latest_date,
       s.latest_value,
       s.sessions_after_baseline::integer as sessions_after_baseline,
       s.best_after_value,
       case when s.sessions_after_baseline = 0 then null
            else s.best_after_value > s.best_value end as improved
  from seq s;

comment on view v_strength_benchmarks is
  'Non-e1RM gate inputs, one row per candidate baseline session per lift, kind '
  'and fixed load, compared with every later session at that load: '
  'baseline_value, best_after_value and latest_value are measured reps or '
  'seconds (see measure). improved is NULL when nothing came after (the gate '
  'waits), never false. No ratio; no RPE.';

-- The four named views the gate vocabulary reads, each a filter on the one
-- comparison so the four cannot disagree about what "later" or "best" means.
create view v_rep_capacity_at_load with (security_invoker = true) as
select * from v_strength_benchmarks where kind = 'rep_capacity';
comment on view v_rep_capacity_at_load is
  'Most reps in one working set at a fixed load (bilateral, non-plyometric), '
  'baseline vs later sessions. Measured values only.';

create view v_hold_time_at_load with (security_invoker = true) as
select * from v_strength_benchmarks where kind = 'hold_time';
comment on view v_hold_time_at_load is
  'Longest timed working set (duration_seconds) at a fixed load: isometric '
  'holds and carries, baseline vs later sessions. Measured seconds only.';

create view v_unilateral_capacity_at_load with (security_invoker = true) as
select * from v_strength_benchmarks where kind = 'unilateral';
comment on view v_unilateral_capacity_at_load is
  'Most reps in one working set of a one-limb movement (named so; one set is '
  'one side) at a fixed load, baseline vs later. Sides are not told apart.';

create view v_hop_test_capacity with (security_invoker = true) as
select * from v_strength_benchmarks where kind = 'hop_test';
comment on view v_hop_test_capacity is
  'Reactive hop tests: most ground contacts in one working set of a '
  'plyometric exercise (library category) at a fixed load, and the session '
  'total, baseline vs later. Counts only.';
