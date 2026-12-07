-- The two ST-103 strength views (20261206010000) were quadratic per lift, and
-- the performance budget (scripts/view-perf.mjs) caught both on three years of
-- production-shaped data (~28,000 sets for one lifter, PGlite):
--
--   v_strength_gate_inputs    full read through RLS 1,033 s. MCP
--                             get_strength_status's own read (service role,
--                             one user, baselines in the last four weeks)
--                             6.4 s, because the user_id filter could not
--                             reach the CTEs and every user was computed.
--   v_strength_fatigue_flags  0.8 s through RLS, 4.5 s as the service role.
--
-- Why. v_strength_gate_inputs emits one row per lift per candidate baseline
-- session, and for EACH of those rows ran correlated LATERAL subqueries over
-- CTEs (the e1RM window "at or before the baseline", the most reps at each
-- load in any later session, the newest later rated session at each load x
-- reps, the sets done against the plan since the baseline, the sets planned
-- since the baseline). A CTE has no index, so each of those scanned the whole
-- CTE per baseline row: sessions-of-a-lift squared. CTEs read more than once
-- are materialized, so on the service-role path (RLS bypassed, user_id
-- filtered outside the view) every user's rows were computed.
-- v_strength_fatigue_flags self-joined each point series three times
-- (rn = 1, 2, 3).
--
-- Same columns, types and rows, each input computed as a running window over
-- one ordered stream per lift:
--
--   gate inputs
--     working_sets_done        suffix SUM over the lift's sessions.
--     sessions_after, latest_* count / last_value over the whole lift.
--     e1rm_best3_baseline_*    baselines and rolled e1RM rows merged into one
--                              stream; each baseline takes the newest e1RM
--                              row at or before it (same tie rule:
--                              (performed_at, session_id) <=, e1RM first).
--     e1rm_best3_latest_*      first_value of the newest e1RM row.
--     rep_pr_*                 suffix MAX of reps at each load over LATER
--                              sessions.
--     rpe_*                    the newest later rated session at a load x
--                              reps is the newest rated session there
--                              overall, when it is not the baseline itself.
--     *_vs_plan                a running sum of sets done against the plan,
--                              newest session first, less the sets done for a
--                              planned day before the baseline's date. That
--                              bound only bites on a day trained after its
--                              own date, and reduces to two more running sums
--                              (see s2 below).
--     planned_*                a running sum of planned sets, latest date
--                              first.
--   The parts meet in one GROUP BY instead of joins, and every CTE is read
--   once (at_load_reps is inlined), so the caller's user_id filter reaches
--   v_live_sets on the service path.
--   fatigue flags
--     the rn = 2 and rn = 3 points are lead(1) and lead(2) over the same
--     window, so each series is read once.
--
-- After (same dataset): gate inputs 1.1 s through RLS for every baseline in
-- three years, 1.0 s as the service role, and get_strength_status's read
-- 0.9 s (its date filter cannot reach below the windows, since a baseline's
-- inputs depend on the sessions after it, so it costs a full read); fatigue
-- flags about 0.6 s either way, most of it v_adherence. The date predicates that compare with today now run once per
-- grouped row instead of once per set or prescription.
--
-- Nothing else changes: still security_invoker, still over v_live_sets /
-- v_e1rm / v_adherence / v_plan_workouts, still no ratio and no RPE required.
-- The old definitions are the ones in 20261206010000. scripts/view-perf.test.mjs
-- compares both views, old definition against new, row for row on the budget
-- dataset, and checks that the data reaches every branch (a rep PR, an RPE
-- drop and no drop, no comparable RPE, sets done against the plan, a lift with
-- no e1RM, and a planned day trained late).

create or replace view public.v_strength_fatigue_flags with (security_invoker = true) as
with lift_sessions as (
  select s.user_id, s.exercise_id, s.session_id, min(s.performed_at) as performed_at
    from public.v_live_sets s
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
         row_number() over w as rn,
         lead(session_id, 1) over w as b_session_id,
         lead(min(performed_at), 1) over w as b_performed_at,
         lead(max(e1rm_kg), 1) over w as b_best_e1rm_kg,
         lead(session_id, 2) over w as c_session_id,
         lead(min(performed_at), 2) over w as c_performed_at,
         lead(max(e1rm_kg), 2) over w as c_best_e1rm_kg
    from public.v_e1rm
   group by user_id, exercise_id, session_id
  window w as (partition by user_id, exercise_id order by min(performed_at) desc, session_id desc)
), rpe_points as (
  select user_id, exercise_id, session_id, load_kg, reps,
         min(performed_at) as performed_at,
         max(rpe) as rpe,
         row_number() over w as rn,
         lead(session_id, 1) over w as b_session_id,
         lead(min(performed_at), 1) over w as b_performed_at,
         lead(max(rpe), 1) over w as b_rpe,
         lead(session_id, 2) over w as c_session_id,
         lead(min(performed_at), 2) over w as c_performed_at,
         lead(max(rpe), 2) over w as c_rpe
    from public.v_live_sets
   where set_type = 'working' and reps > 0 and rpe is not null
   group by user_id, exercise_id, session_id, load_kg, reps
  window w as (partition by user_id, exercise_id, load_kg, reps order by min(performed_at) desc, session_id desc)
), rx_points as (
  select user_id, exercise_id, session_id,
         min(performed_at) as performed_at,
         count(*)::integer as prescribed_sets,
         (count(*) filter (where rep_outcome = 'missed'))::integer as missed_sets,
         row_number() over w as rn,
         lead(session_id, 1) over w as b_session_id,
         lead(min(performed_at), 1) over w as b_performed_at,
         lead(count(*)::integer, 1) over w as b_prescribed_sets,
         lead((count(*) filter (where rep_outcome = 'missed'))::integer, 1) over w as b_missed_sets
    from public.v_adherence
   where rep_outcome is not null
   group by user_id, exercise_id, session_id
  window w as (partition by user_id, exercise_id order by min(performed_at) desc, session_id desc)
)
select a.user_id, a.exercise_id, 'e1rm_down'::text as flag,
       a.session_id as latest_session_id, a.performed_at as latest_performed_at,
       null::numeric as load_kg, null::integer as reps,
       jsonb_build_array(
         jsonb_build_object('session_id', a.c_session_id, 'performed_at', a.c_performed_at, 'best_e1rm_kg', a.c_best_e1rm_kg),
         jsonb_build_object('session_id', a.b_session_id, 'performed_at', a.b_performed_at, 'best_e1rm_kg', a.b_best_e1rm_kg),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at, 'best_e1rm_kg', a.best_e1rm_kg)
       ) as evidence
  from e1rm_points a
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.b_session_id is not null and a.c_session_id is not null
   and a.best_e1rm_kg < a.b_best_e1rm_kg and a.b_best_e1rm_kg < a.c_best_e1rm_kg
union all
select a.user_id, a.exercise_id, 'rpe_up_at_load'::text as flag,
       a.session_id as latest_session_id, a.performed_at as latest_performed_at,
       a.load_kg, a.reps,
       jsonb_build_array(
         jsonb_build_object('session_id', a.c_session_id, 'performed_at', a.c_performed_at, 'rpe', a.c_rpe),
         jsonb_build_object('session_id', a.b_session_id, 'performed_at', a.b_performed_at, 'rpe', a.b_rpe),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at, 'rpe', a.rpe)
       ) as evidence
  from rpe_points a
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.b_session_id is not null and a.c_session_id is not null
   and a.rpe >= a.c_rpe + 1 and a.b_rpe >= a.c_rpe + 1
union all
select a.user_id, a.exercise_id, 'missed_reps'::text as flag,
       a.session_id as latest_session_id, a.performed_at as latest_performed_at,
       null::numeric as load_kg, null::integer as reps,
       jsonb_build_array(
         jsonb_build_object('session_id', a.b_session_id, 'performed_at', a.b_performed_at,
                            'missed_sets', a.b_missed_sets, 'prescribed_sets', a.b_prescribed_sets),
         jsonb_build_object('session_id', a.session_id, 'performed_at', a.performed_at,
                            'missed_sets', a.missed_sets, 'prescribed_sets', a.prescribed_sets)
       ) as evidence
  from rx_points a
  join latest l on l.user_id = a.user_id and l.exercise_id = a.exercise_id and l.session_id = a.session_id
 where a.rn = 1
   and a.b_session_id is not null
   and a.missed_sets > 0 and a.b_missed_sets > 0;

create or replace view public.v_strength_gate_inputs with (security_invoker = true) as
with lift_sessions as (
  select s.user_id, s.exercise_id, s.session_id,
         min(s.performed_at) as performed_at,
         count(*)::integer as working_sets
    from public.v_live_sets s
   where s.set_type = 'working' and s.reps > 0
   group by s.user_id, s.exercise_id, s.session_id
), seq as (
  -- One row per lift per session, oldest first: every candidate baseline.
  select d.user_id, d.exercise_id, d.session_id, d.performed_at, d.local_date,
         (sum(d.working_sets) over (w rows between current row and unbounded following))::integer
           as working_sets_done,
         (count(*) over wall - row_number() over w)::integer as sessions_after_baseline,
         last_value(d.session_id) over wall as latest_session_id,
         last_value(d.performed_at) over wall as latest_performed_at,
         last_value(d.local_date) over wall as latest_local_date
    from (
      select ls.*, (ls.performed_at at time zone public.app_tz(ls.user_id))::date as local_date
        from lift_sessions ls
    ) d
  window w as (partition by d.user_id, d.exercise_id order by d.performed_at, d.session_id),
         wall as (w rows between unbounded preceding and unbounded following)
), e1rm_rolled as (
  select e.user_id, e.exercise_id, e.session_id, e.performed_at,
         max(e.best_e1rm_kg) over w as best3_kg,
         count(*) over w as best3_n
    from (
      select user_id, exercise_id, session_id,
             min(performed_at) as performed_at,
             max(e1rm_kg) as best_e1rm_kg
        from public.v_e1rm
       group by user_id, exercise_id, session_id
    ) e
  window w as (partition by e.user_id, e.exercise_id order by e.performed_at, e.session_id
               rows between 2 preceding and current row)
), s1 as (
  -- Baselines (kind 1) and rolled e1RM rows (kind 0) in one ordered stream
  -- per lift. grp counts the e1RM rows so far, so a baseline shares its grp
  -- with the newest e1RM row at or before it, the only row in that grp with a
  -- value. The lift's latest e1RM is its newest kind-0 row.
  select m.*,
         max(m.e_kg) over g as best3_baseline_kg,
         max(m.e_n) over g as best3_baseline_n,
         first_value(m.e_kg) over newest as best3_latest_kg,
         first_value(m.e_n) over newest as best3_latest_n
    from (
      select x.*,
             count(*) filter (where x.kind = 0) over (
               partition by x.user_id, x.exercise_id
               order by x.performed_at, x.session_id, x.kind
               rows between unbounded preceding and current row) as grp
        from (
          select user_id, exercise_id, session_id, performed_at, local_date, working_sets_done,
                 sessions_after_baseline, latest_session_id, latest_performed_at, latest_local_date,
                 null::numeric as e_kg, null::bigint as e_n, 1 as kind
            from seq
          union all
          select user_id, exercise_id, session_id, performed_at, null, null, null, null, null, null,
                 best3_kg, best3_n, 0
            from e1rm_rolled
        ) x
    ) m
  window g as (partition by m.user_id, m.exercise_id, m.grp),
         newest as (partition by m.user_id, m.exercise_id
                    order by m.kind, m.performed_at desc, m.session_id desc)
), done_events as (
  -- Working sets done against a planned day up to today, per lift session
  -- and planned day. sess_at is the lift session's own time (seq's
  -- performed_at); late marks a planned day done after its own date.
  select g.user_id, g.exercise_id, g.session_id, g.sess_at, g.scheduled_date, g.sets,
         g.scheduled_date < (g.sess_at at time zone public.app_tz(g.user_id))::date as late
    from (
      select v.user_id, v.exercise_id, v.session_id, w.scheduled_date,
             min(v.sess_at) as sess_at, count(*)::integer as sets
        from (
          select s.user_id, s.exercise_id, s.session_id, s.prescription_id,
                 min(s.performed_at) over (partition by s.user_id, s.exercise_id, s.session_id) as sess_at
            from public.v_live_sets s
           where s.set_type = 'working' and s.reps > 0
        ) v
        join public.prescriptions p on p.id = v.prescription_id
        join public.v_plan_workouts w on w.id = p.planned_workout_id
       where p.set_type = 'working' and p.tracking = 'reps'
       group by v.user_id, v.exercise_id, v.session_id, w.scheduled_date
    ) g
   where g.scheduled_date <= (now() at time zone public.app_tz(g.user_id))::date
), planned_events as (
  select g.user_id, g.exercise_id, g.scheduled_date, g.sets
    from (
      select w.user_id, p.exercise_id, w.scheduled_date, sum(p.sets) as sets
        from public.prescriptions p
        join public.v_plan_workouts w on w.id = p.planned_workout_id
       where p.set_type = 'working' and p.tracking = 'reps'
       group by w.user_id, p.exercise_id, w.scheduled_date
    ) g
   where g.scheduled_date <= (now() at time zone public.app_tz(g.user_id))::date
), s2 as (
  -- Baselines (kind 1), sets done against the plan and planned days (kind 0)
  -- in one stream per lift, summed in three orders:
  --   done_after        done in the baseline's session or later (time, newest
  --                     first; a session's own sets ahead of its baseline).
  --   planned_after     planned on the baseline's date or later.
  --   the date bound    a set done for a day BEFORE the baseline's date is
  --                     excluded. local_date rises with time, so only a late
  --                     set (planned day before its session's date) can be
  --                     one, and every late set done BEFORE the baseline is
  --                     for an earlier day. So the excluded sets are
  --                       (late, day before the baseline's date)
  --                     less (late, done before the baseline):
  --                       late_before_date - (late_total - late_after).
  select y.*
    from (
      select x.*,
             sum(x.done) over by_time_desc as done_after,
             sum(x.late) over by_time_desc as late_after,
             sum(x.late) over lift as late_total,
             sum(x.late) over by_date_asc as late_before_date,
             sum(x.planned) over by_date_desc as planned_after
        from (
          select s1.user_id, s1.exercise_id, s1.session_id, s1.performed_at, s1.local_date as d,
                 s1.working_sets_done, s1.sessions_after_baseline, s1.latest_session_id,
                 s1.latest_performed_at, s1.latest_local_date,
                 s1.best3_baseline_kg, s1.best3_baseline_n, s1.best3_latest_kg, s1.best3_latest_n,
                 0 as done, 0 as late, 0::numeric as planned, 1 as kind
            from s1
           where s1.kind = 1
          union all
          select user_id, exercise_id, session_id, sess_at, scheduled_date,
                 null, null, null, null, null, null, null, null, null,
                 sets, case when late then sets else 0 end, 0, 0
            from done_events
          union all
          select user_id, exercise_id, null, null, scheduled_date,
                 null, null, null, null, null, null, null, null, null,
                 0, 0, sets, 0
            from planned_events
        ) x
      window lift as (partition by x.user_id, x.exercise_id),
             by_time_desc as (lift order by x.performed_at desc, x.session_id desc, x.kind
                              rows between unbounded preceding and current row),
             by_date_asc as (lift order by x.d, x.kind desc
                             rows between unbounded preceding and current row),
             by_date_desc as (lift order by x.d desc, x.kind
                              rows between unbounded preceding and current row)
    ) y
   where y.kind = 1
), at_load_reps as not materialized (
  -- Working sets per lift, session, load and reps. sess_at is the lift
  -- session's own time, so (sess_at, session_id) orders sessions as seq does.
  select g.*,
         min(g.performed_at) over (partition by g.user_id, g.exercise_id, g.session_id) as sess_at
    from (
      select user_id, exercise_id, session_id, load_kg, reps,
             min(performed_at) as performed_at, max(rpe) as rpe
        from public.v_live_sets
       where set_type = 'working' and reps > 0
       group by user_id, exercise_id, session_id, load_kg, reps
    ) g
), rep_prs as (
  -- More reps at the same load in any later session.
  select a.user_id, a.exercise_id, a.session_id,
         count(*)::integer as n,
         jsonb_agg(jsonb_build_object('load_kg', a.load_kg, 'baseline_reps', a.max_reps,
                                      'best_reps_after', a.best_after) order by a.load_kg desc) as evidence
    from (
      select al.*,
             max(al.max_reps) over (partition by al.user_id, al.exercise_id, al.load_kg
                                    order by al.sess_at, al.session_id
                                    rows between 1 following and unbounded following) as best_after
        from (
          select user_id, exercise_id, session_id, sess_at, load_kg, max(reps) as max_reps
            from at_load_reps
           group by user_id, exercise_id, session_id, sess_at, load_kg
        ) al
    ) a
   where a.best_after > a.max_reps
   group by a.user_id, a.exercise_id, a.session_id
), rpe_cmp as (
  -- The newest rated session at each load x reps, against every earlier
  -- rated session at that load x reps.
  select r.user_id, r.exercise_id, r.session_id,
         count(*)::integer as n,
         bool_or((r.rpe - r.later_rpe) >= 1) as any_drop,
         jsonb_agg(jsonb_build_object('load_kg', r.load_kg, 'reps', r.reps, 'baseline_rpe', r.rpe,
                                      'later_rpe', r.later_rpe, 'later_session_id', r.later_session_id)
                   order by r.load_kg desc, r.reps) as evidence
    from (
      select x.*,
             last_value(x.rpe) over w as later_rpe,
             last_value(x.session_id) over w as later_session_id
        from at_load_reps x
       where x.rpe is not null
      window w as (partition by x.user_id, x.exercise_id, x.load_kg, x.reps
                   order by x.sess_at, x.session_id
                   rows between unbounded preceding and unbounded following)
    ) r
   where r.later_session_id <> r.session_id
   group by r.user_id, r.exercise_id, r.session_id
)
-- The per-baseline parts meet in one GROUP BY rather than in joins: a join
-- the planner merges on (user, lift) alone rescans a lift's rows for every
-- baseline. Every CTE above is read once (at_load_reps is inlined), so a
-- caller's user_id filter reaches v_live_sets through each of them.
select g.user_id,
       g.exercise_id,
       g.session_id as baseline_session_id,
       g.baseline_performed_at,
       g.baseline_date,
       g.latest_session_id,
       g.latest_performed_at,
       g.latest_date,
       g.sessions_after_baseline,
       g.eb_kg as e1rm_best3_baseline_kg,
       g.eb_n::integer as e1rm_best3_baseline_n,
       g.el_kg as e1rm_best3_latest_kg,
       g.el_n::integer as e1rm_best3_latest_n,
       case when g.eb_kg > 0 and g.el_kg is not null
            then round((g.el_kg - g.eb_kg) / g.eb_kg * 100, 1)
            else null::numeric end as e1rm_change_pct,
       coalesce(g.rp_n, 0) > 0 as rep_pr_at_load,
       coalesce(g.rp_evidence, '[]'::jsonb) as rep_pr_evidence,
       coalesce(g.rr_n, 0) as rpe_comparable_n,
       case when coalesce(g.rr_n, 0) = 0 then null::boolean else g.rr_any_drop end as rpe_drop_at_load,
       coalesce(g.rr_evidence, '[]'::jsonb) as rpe_evidence,
       g.working_sets_done,
       coalesce(g.done_vs_plan, 0) as working_sets_done_vs_plan,
       coalesce(g.planned, 0) as planned_working_sets
  from (
    select u.user_id, u.exercise_id, u.session_id,
           max(u.performed_at) as baseline_performed_at,
           max(u.local_date) as baseline_date,
           (array_agg(u.latest_session_id) filter (where u.src = 1))[1] as latest_session_id,
           max(u.latest_performed_at) as latest_performed_at,
           max(u.latest_local_date) as latest_date,
           max(u.sessions_after_baseline) as sessions_after_baseline,
           max(u.working_sets_done) as working_sets_done,
           max(u.eb_kg) as eb_kg,
           max(u.eb_n) as eb_n,
           max(u.el_kg) as el_kg,
           max(u.el_n) as el_n,
           max(u.done_vs_plan) as done_vs_plan,
           max(u.planned) as planned,
           max(u.n) filter (where u.src = 2) as rp_n,
           (array_agg(u.evidence) filter (where u.src = 2))[1] as rp_evidence,
           max(u.n) filter (where u.src = 3) as rr_n,
           bool_or(u.any_drop) as rr_any_drop,
           (array_agg(u.evidence) filter (where u.src = 3))[1] as rr_evidence
      from (
        select s2.user_id, s2.exercise_id, s2.session_id, 1 as src,
               s2.performed_at, s2.d as local_date, s2.latest_session_id, s2.latest_performed_at,
               s2.latest_local_date, s2.sessions_after_baseline, s2.working_sets_done,
               s2.best3_baseline_kg as eb_kg, s2.best3_baseline_n as eb_n,
               s2.best3_latest_kg as el_kg, s2.best3_latest_n as el_n,
               (s2.done_after - s2.late_before_date + s2.late_total - s2.late_after)::integer as done_vs_plan,
               s2.planned_after::integer as planned,
               null::integer as n, null::boolean as any_drop, null::jsonb as evidence
          from s2
        union all
        select user_id, exercise_id, session_id, 2, null, null, null, null, null, null, null,
               null, null, null, null, null, null, n, null, evidence
          from rep_prs
        union all
        select user_id, exercise_id, session_id, 3, null, null, null, null, null, null, null,
               null, null, null, null, null, null, n, any_drop, evidence
          from rpe_cmp
      ) u
     group by u.user_id, u.exercise_id, u.session_id
  ) g;
