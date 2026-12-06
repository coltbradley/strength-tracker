-- ST-103: strength as a first-class goal, the parts that need only existing
-- tables. Branch feat/strength-views. Spec:
-- docs/superpowers/specs/2026-12-06-adaptive-training-design.md sections 6
-- (exit gates), 7 (Strength guardrails) and 11.
--
-- Three views, all security_invoker, all over v_live_sets (directly or through
-- v_e1rm / v_adherence, which are themselves over v_live_sets), nothing
-- stored. They were written from pg_get_viewdef of the replayed chain, not from
-- an old migration, and reuse the existing definitions rather than restating
-- them:
--   * a WORKING set is set_type = 'working' and reps > 0 (v_weekly_volume,
--     v_weekly_summary; DB-6 -- a tick or timed hold is reps 0, not a set);
--   * e1RM is v_e1rm (Epley, working sets of 1-8 reps, load > 0);
--   * a MISSED rep target is v_adherence.rep_outcome = 'missed' (reps below
--     reps_min, and undefined -- null -- for done/time prescriptions);
--   * weeks and local dates bucket with app_tz(user_id) OF THE ROW.
--
-- Rules these views keep (AGENTS.md):
--   * Nothing requires an RPE. Every RPE comparison reads RATED sets only; an
--     unrated set is neither evidence of easy nor of hard, and a comparison
--     with no rated pair is NOT EVALUABLE (null), never false.
--   * No planned/done ratio. Planned and done working sets are two counts.
--   * Flags propose, never act: nothing here writes anywhere.

-- 1. Weekly fractional sets per muscle -------------------------------------
--
-- Pelland 2025: a working set credits its exercise's primary muscles 1.0 and
-- its secondary muscles 0.5. A muscle named in BOTH lists of one exercise is
-- credited once, at 1.0 -- max per (set, muscle) -- so a library row that
-- repeats a muscle cannot make one set count 1.5. Duplicates inside one array
-- collapse the same way. An exercise with no muscles credits nothing rather
-- than guessing. A muscle trained not at all that week has NO row (absence,
-- not a zero): below_minimum_dose only describes muscles that were trained.
create view v_weekly_fractional_sets with (security_invoker = true) as
with working as (
  select s.id as set_id,
         s.user_id,
         s.exercise_id,
         date_trunc('week', s.performed_at at time zone app_tz(s.user_id))::date as week_start
    from v_live_sets s
   where s.set_type = 'working' and s.reps > 0
), credited as (
  select w.set_id, w.user_id, w.week_start, m.muscle, max(m.credit) as credit
    from working w
    join exercises e on e.id = w.exercise_id
    cross join lateral (
      select p.muscle, 1.0::numeric as credit from unnest(e.primary_muscles) as p(muscle)
      union all
      select q.muscle, 0.5::numeric as credit from unnest(e.secondary_muscles) as q(muscle)
    ) m
   where m.muscle is not null and m.muscle <> ''
   group by w.set_id, w.user_id, w.week_start, m.muscle
)
select user_id,
       week_start,
       muscle,
       sum(credit) as fractional_sets,
       (count(*) filter (where credit = 1.0))::integer as direct_sets,
       (count(*) filter (where credit = 0.5))::integer as indirect_sets,
       sum(credit) < 4 as below_minimum_dose
  from credited
 group by user_id, week_start, muscle;

comment on view v_weekly_fractional_sets is
  'Weekly fractional working sets per muscle (direct 1.0, indirect 0.5, a '
  'muscle credited once per set), bucketed in the row owner''s timezone. '
  'below_minimum_dose is the ~4 sets/week floor (Pelland 2025, a preprint): a '
  'flag, never an action. A muscle with no sets that week has no row.';

-- 2. Fatigue flags ------------------------------------------------------------
--
-- Bell 2023 (coach consensus), compared like with like, about NOW: each flag
-- needs the newest point of its own series to be the lift's most recent
-- session, so a decline from last spring does not stand as a flag after the
-- lift was trained again. Three kinds, one row per flag:
--
--   e1rm_down       the session-best e1RM fell twice in a row: the newest
--                   three e1RM sessions of the lift are strictly decreasing.
--   rpe_up_at_load  at one fixed load and reps, the two newest RATED sessions
--                   are both at least 1 RPE above the rated session before
--                   them (per session, the hardest rated set at that load x
--                   reps). Unrated sets are not points at all, so a null can
--                   neither raise nor break the series.
--   missed_reps     the two newest sessions with prescription-linked sets
--                   each missed the prescribed rep floor on at least one set
--                   (v_adherence.rep_outcome = 'missed').
--
-- evidence is the series the flag was read from, oldest first. It is computed
-- now from the live log -- not a snapshot, so unlike coach_observations it IS
-- current.
create view v_strength_fatigue_flags with (security_invoker = true) as
with lift_sessions as (
  select s.user_id, s.exercise_id, s.session_id, min(s.performed_at) as performed_at
    from v_live_sets s
   where s.set_type = 'working' and s.reps > 0
   group by s.user_id, s.exercise_id, s.session_id
), latest as (
  select distinct on (user_id, exercise_id) user_id, exercise_id, session_id
    from lift_sessions
   order by user_id, exercise_id, performed_at desc, session_id desc
), e1rm_points as (
  select user_id, exercise_id, session_id,
         min(performed_at) as performed_at,
         max(e1rm_kg) as best_e1rm_kg,
         row_number() over (partition by user_id, exercise_id
                            order by min(performed_at) desc, session_id desc) as rn
    from v_e1rm
   group by user_id, exercise_id, session_id
), rpe_points as (
  select user_id, exercise_id, session_id, load_kg, reps,
         min(performed_at) as performed_at,
         max(rpe) as rpe,
         row_number() over (partition by user_id, exercise_id, load_kg, reps
                            order by min(performed_at) desc, session_id desc) as rn
    from v_live_sets
   where set_type = 'working' and reps > 0 and rpe is not null
   group by user_id, exercise_id, session_id, load_kg, reps
), rx_points as (
  select user_id, exercise_id, session_id,
         min(performed_at) as performed_at,
         count(*)::integer as prescribed_sets,
         (count(*) filter (where rep_outcome = 'missed'))::integer as missed_sets,
         row_number() over (partition by user_id, exercise_id
                            order by min(performed_at) desc, session_id desc) as rn
    from v_adherence
   where rep_outcome is not null
   group by user_id, exercise_id, session_id
)
select a.user_id, a.exercise_id, 'e1rm_down'::text as flag,
       a.session_id as latest_session_id, a.performed_at as latest_performed_at,
       null::numeric as load_kg, null::integer as reps,
       jsonb_build_array(
         jsonb_build_object('session_id', c.session_id, 'performed_at', c.performed_at, 'best_e1rm_kg', c.best_e1rm_kg),
         jsonb_build_object('session_id', b.session_id, 'performed_at', b.performed_at, 'best_e1rm_kg', b.best_e1rm_kg),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at, 'best_e1rm_kg', a.best_e1rm_kg)
       ) as evidence
  from e1rm_points a
  join e1rm_points b on b.user_id = a.user_id and b.exercise_id = a.exercise_id and b.rn = 2
  join e1rm_points c on c.user_id = a.user_id and c.exercise_id = a.exercise_id and c.rn = 3
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.best_e1rm_kg < b.best_e1rm_kg
   and b.best_e1rm_kg < c.best_e1rm_kg
union all
select a.user_id, a.exercise_id, 'rpe_up_at_load'::text,
       a.session_id, a.performed_at,
       a.load_kg, a.reps,
       jsonb_build_array(
         jsonb_build_object('session_id', c.session_id, 'performed_at', c.performed_at, 'rpe', c.rpe),
         jsonb_build_object('session_id', b.session_id, 'performed_at', b.performed_at, 'rpe', b.rpe),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at, 'rpe', a.rpe)
       )
  from rpe_points a
  join rpe_points b on b.user_id = a.user_id and b.exercise_id = a.exercise_id
                   and b.load_kg = a.load_kg and b.reps = a.reps and b.rn = 2
  join rpe_points c on c.user_id = a.user_id and c.exercise_id = a.exercise_id
                   and c.load_kg = a.load_kg and c.reps = a.reps and c.rn = 3
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.rpe >= c.rpe + 1
   and b.rpe >= c.rpe + 1
union all
select a.user_id, a.exercise_id, 'missed_reps'::text,
       a.session_id, a.performed_at,
       null::numeric, null::integer,
       jsonb_build_array(
         jsonb_build_object('session_id', b.session_id, 'performed_at', b.performed_at,
                            'missed_sets', b.missed_sets, 'prescribed_sets', b.prescribed_sets),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at,
                            'missed_sets', a.missed_sets, 'prescribed_sets', a.prescribed_sets)
       )
  from rx_points a
  join rx_points b on b.user_id = a.user_id and b.exercise_id = a.exercise_id and b.rn = 2
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.missed_sets > 0
   and b.missed_sets > 0;

comment on view v_strength_fatigue_flags is
  'Current fatigue flags per lift, like with like: e1rm_down (two consecutive '
  'session-best e1RM drops), rpe_up_at_load (two newest rated sessions at one '
  'load x reps both >= 1 RPE above the one before; unrated sets are never '
  'points), missed_reps (two newest prescription-linked sessions each missed '
  'the rep floor). Flags propose a conversation; they never act.';

-- 3. Gate inputs ---------------------------------------------------------------
--
-- The strength exit gates (spec section 6) need a BLOCK START. A view cannot
-- take a parameter, so every session of a lift is offered as a candidate
-- baseline and each row compares that baseline with the lift's latest
-- session. A caller with a block start filters baseline_date >= start and
-- takes the earliest row per exercise; that keeps every comparison in SQL.
--
--   e1rm_best3_*      rolling best-of-3-sessions e1RM: the best session e1RM
--                     over the three newest e1RM sessions at or before the
--                     point (v_e1rm, so <= 8 reps). *_n says how many sessions
--                     the window actually had. e1rm_change_pct is the measured
--                     change (the gate is >= 5%; under 5% is noise).
--   rep_pr_*          for each load lifted in the baseline session, the most
--                     reps at exactly that load in any LATER session against
--                     the baseline's most. Loads not lifted at baseline are not
--                     compared.
--   rpe_*             for each load x reps the baseline RATED, the newest later
--                     rated session at the same load x reps. rpe_comparable_n = 0
--                     means not evaluable: rpe_drop_at_load is NULL then,
--                     never false.
--   working_sets_done          working sets of this lift from the baseline
--                              session through the latest, a COUNT.
--   working_sets_done_vs_plan  of those, sets logged against a working
--                              prescription on a planned day in the window.
--   planned_working_sets       sets prescribed for this lift (working, reps
--                              tracking) on live planned days dated from the
--                              baseline date through today, a COUNT.
--   The two counts are never divided, here or anywhere.
create view v_strength_gate_inputs with (security_invoker = true) as
with lift_sessions as (
  select s.user_id, s.exercise_id, s.session_id,
         min(s.performed_at) as performed_at,
         count(*)::integer as working_sets
    from v_live_sets s
   where s.set_type = 'working' and s.reps > 0
   group by s.user_id, s.exercise_id, s.session_id
), seq as (
  select ls.*,
         (ls.performed_at at time zone app_tz(ls.user_id))::date as local_date,
         row_number() over (partition by ls.user_id, ls.exercise_id
                            order by ls.performed_at, ls.session_id) as n
    from lift_sessions ls
), latest as (
  select distinct on (user_id, exercise_id) *
    from seq
   order by user_id, exercise_id, n desc
), e1rm_sessions as (
  select user_id, exercise_id, session_id,
         min(performed_at) as performed_at,
         max(e1rm_kg) as best_e1rm_kg
    from v_e1rm
   group by user_id, exercise_id, session_id
), e1rm_rolled as (
  select e.*,
         max(best_e1rm_kg) over w as best3_kg,
         count(*) over w as best3_n
    from e1rm_sessions e
  window w as (partition by user_id, exercise_id
               order by performed_at, session_id
               rows between 2 preceding and current row)
), at_load as (
  -- per session: most reps at each load, hardest rated set at each load x reps
  select user_id, exercise_id, session_id, load_kg,
         max(reps) as max_reps
    from v_live_sets
   where set_type = 'working' and reps > 0
   group by user_id, exercise_id, session_id, load_kg
), rated as (
  select user_id, exercise_id, session_id, load_kg, reps,
         min(performed_at) as performed_at,
         max(rpe) as rpe
    from v_live_sets
   where set_type = 'working' and reps > 0 and rpe is not null
   group by user_id, exercise_id, session_id, load_kg, reps
)
select b.user_id,
       b.exercise_id,
       b.session_id as baseline_session_id,
       b.performed_at as baseline_performed_at,
       b.local_date as baseline_date,
       l.session_id as latest_session_id,
       l.performed_at as latest_performed_at,
       l.local_date as latest_date,
       (l.n - b.n)::integer as sessions_after_baseline,
       eb.best3_kg as e1rm_best3_baseline_kg,
       eb.best3_n::integer as e1rm_best3_baseline_n,
       el.best3_kg as e1rm_best3_latest_kg,
       el.best3_n::integer as e1rm_best3_latest_n,
       case when eb.best3_kg > 0 and el.best3_kg is not null
            then round((el.best3_kg - eb.best3_kg) / eb.best3_kg * 100, 1) end as e1rm_change_pct,
       coalesce(rp.n, 0) > 0 as rep_pr_at_load,
       coalesce(rp.evidence, '[]'::jsonb) as rep_pr_evidence,
       coalesce(rr.n, 0)::integer as rpe_comparable_n,
       case when coalesce(rr.n, 0) = 0 then null else rr.any_drop end as rpe_drop_at_load,
       coalesce(rr.evidence, '[]'::jsonb) as rpe_evidence,
       done.working_sets_done,
       done.working_sets_done_vs_plan,
       planned.planned_working_sets
  from seq b
  join latest l on l.user_id = b.user_id and l.exercise_id = b.exercise_id
  left join lateral (
    select r.best3_kg, r.best3_n from e1rm_rolled r
     where r.user_id = b.user_id and r.exercise_id = b.exercise_id
       and (r.performed_at, r.session_id) <= (b.performed_at, b.session_id)
     order by r.performed_at desc, r.session_id desc limit 1
  ) eb on true
  left join lateral (
    select r.best3_kg, r.best3_n from e1rm_rolled r
     where r.user_id = b.user_id and r.exercise_id = b.exercise_id
     order by r.performed_at desc, r.session_id desc limit 1
  ) el on true
  left join lateral (
    select count(*)::integer as n,
           jsonb_agg(jsonb_build_object('load_kg', x.load_kg,
                                        'baseline_reps', x.baseline_reps,
                                        'best_reps_after', x.best_after)
                     order by x.load_kg desc) as evidence
      from (
        select a0.load_kg, a0.max_reps as baseline_reps,
               (select max(a1.max_reps)
                  from at_load a1
                  join seq s1 on s1.user_id = a1.user_id and s1.exercise_id = a1.exercise_id
                             and s1.session_id = a1.session_id
                 where a1.user_id = b.user_id and a1.exercise_id = b.exercise_id
                   and a1.load_kg = a0.load_kg and s1.n > b.n) as best_after
          from at_load a0
         where a0.user_id = b.user_id and a0.exercise_id = b.exercise_id
           and a0.session_id = b.session_id
      ) x
     where x.best_after > x.baseline_reps
  ) rp on true
  left join lateral (
    select count(*)::integer as n,
           bool_or(y.baseline_rpe - y.later_rpe >= 1) as any_drop,
           jsonb_agg(jsonb_build_object('load_kg', y.load_kg, 'reps', y.reps,
                                        'baseline_rpe', y.baseline_rpe,
                                        'later_rpe', y.later_rpe,
                                        'later_session_id', y.later_session_id)
                     order by y.load_kg desc, y.reps) as evidence
      from (
        select r0.load_kg, r0.reps, r0.rpe as baseline_rpe,
               later.rpe as later_rpe, later.session_id as later_session_id
          from rated r0
          join lateral (
            select r1.rpe, r1.session_id
              from rated r1
              join seq s1 on s1.user_id = r1.user_id and s1.exercise_id = r1.exercise_id
                         and s1.session_id = r1.session_id
             where r1.user_id = r0.user_id and r1.exercise_id = r0.exercise_id
               and r1.load_kg = r0.load_kg and r1.reps = r0.reps and s1.n > b.n
             order by s1.n desc limit 1
          ) later on true
         where r0.user_id = b.user_id and r0.exercise_id = b.exercise_id
           and r0.session_id = b.session_id
      ) y
  ) rr on true
  cross join lateral (
    select coalesce(sum(s2.working_sets), 0)::integer as working_sets_done,
           (select count(*)::integer
              from v_live_sets v
              join prescriptions p on p.id = v.prescription_id
              join v_plan_workouts w on w.id = p.planned_workout_id
              join seq s3 on s3.user_id = v.user_id and s3.exercise_id = v.exercise_id
                         and s3.session_id = v.session_id
             where v.user_id = b.user_id and v.exercise_id = b.exercise_id
               and v.set_type = 'working' and v.reps > 0
               and p.set_type = 'working' and p.tracking = 'reps'
               and s3.n >= b.n
               and w.scheduled_date >= b.local_date
               and w.scheduled_date <= (now() at time zone app_tz(b.user_id))::date
           ) as working_sets_done_vs_plan
      from seq s2
     where s2.user_id = b.user_id and s2.exercise_id = b.exercise_id and s2.n >= b.n
  ) done
  cross join lateral (
    select coalesce(sum(p.sets), 0)::integer as planned_working_sets
      from prescriptions p
      join v_plan_workouts w on w.id = p.planned_workout_id
     where w.user_id = b.user_id and p.exercise_id = b.exercise_id
       and p.set_type = 'working' and p.tracking = 'reps'
       and w.scheduled_date >= b.local_date
       and w.scheduled_date <= (now() at time zone app_tz(b.user_id))::date
  ) planned;

comment on view v_strength_gate_inputs is
  'Strength exit-gate inputs per lift, one row per candidate baseline session '
  'compared with the latest: rolling best-of-3-session e1RM (<= 8 reps) and its '
  'change, rep PR at a fixed load, RPE change at a fixed load x reps (null when '
  'no rated pair exists: not evaluable, never failed), and working sets done '
  'and planned as two counts that are never divided.';
