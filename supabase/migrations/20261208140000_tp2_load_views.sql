-- TP-2 (Linear ST-121): the load views. Branch feat/tp2-load-views.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 3.1 (the Load line), 3.4 (the load chart, including "Not drawn"),
-- 8 (derived objects; rules each change keeps) and 9 (TP-2). Evidence:
-- docs/research/2026-12-07-unified-load.md 4.1 and 4.2. Decisions: D1 and
-- D2 of the spec (docs/decisions.md 2026-12-07, "The training picture").
--
-- What this adds, nothing stored:
--
--   load_au_est, est_rpe, est_rated_sessions
--       Appended to v_strength_session_load and v_endurance_session_load,
--       each on its own side. An UNRATED session's estimate (D2): its minutes
--       x the athlete's median session RPE for that modality over the days
--       before it (load.estimate window_days, default 28), when at least
--       load.estimate min_rated_sessions (default 5) rated sessions of that
--       modality fall in the window. Otherwise load_au_est is NULL: the
--       session is "unrated, no estimate". est_rated_sessions is the count
--       the median rests on (a count beside every mean). A rated session has
--       all three NULL. load_au stays NULL when unrated: the estimate is never
--       written back, never zero, and never folded into rated load.
--       Modality: strength (the app's lifts), running, other. The window is
--       the athlete's local days [d - window_days, d - 1], so a session's
--       estimate does not move with today.
--
--   v_weekly_session_load + load_au_est, estimated_sessions (appended).
--
--   v_daily_session_load (cross-side rollup)
--       One row per athlete, local day and modality: the weekly rollup's
--       columns at day grain, rated and estimated kept apart.
--
--   v_load_trend (cross-side rollup)
--       One row per athlete per local day for the last 400 days (from the
--       first day with a session, if that is later). The "6-week load" and
--       "7-day load" lines (D1): EWMA of daily AU, x_t = x_(t-1) +
--       (AU_t - x_(t-1)) / tau, tau 42 and 7, in AU per day (the chart plots
--       them x7). The input is rated AU plus estimates: a line over rated
--       sessions alone would read an unrated session as zero, which D2
--       forbids. Days with no session are genuine zeros. Per-modality
--       components (lift, run, other) sum to the line, because the EWMA is
--       linear. Coverage: session counts over each line's window, rated,
--       estimated and withheld beside them, and whether the line is drawn
--       solid (load.coverage). The two lines are NEVER differenced, divided
--       or banded here: no TSB/Form, no ratio, no zone (section 3.4 "Not
--       drawn"). They are never labelled fitness or fatigue.
--
--       How it is computed, and the 400-day bound (section 8: "the EWMA ...
--       is the risk: bound it to 400 days"): no recursive CTE. The recursion
--       unrolls to x_T = (1/tau) sum_(t<=T) f^(T-t) AU_t with f = (tau-1)/tau,
--       which is one running window sum over a day grid:
--         x_T = (1/tau) f^(k_T) sum_(t<=T) AU_t f^(-k_t),  k = days since the
--       sum's origin, today - 525. That is linear in the athlete's days and
--       has no per-day query. The sum starts 126 days (3 x 42) before the
--       first row shown, from zero, so the oldest row shown carries its
--       history to within e^-3 (about 5%) instead of starting from zero; a
--       52-week chart never opens on a fake ramp. 526 days of f^(-k) is at
--       most about 1e35 for tau 7, well inside float8. The day grid and the
--       sums are bounded to those 526 days; the daily rollup under them is
--       read once over the athlete's history, like every other rollup here
--       (a bound on local_date cannot use an index; see the view).
--
--   v_weekly_load_vs_usual (cross-side rollup)
--       One row per athlete per week for the last 400 days, empty weeks
--       included from the athlete's first week: this week's rated AU and
--       estimate (never one summed figure), counts, whether the week's
--       coverage is met, and "your usual" (D1): min, median and max of the
--       qualifying weeks among the load.usual weeks (default 6) complete
--       weeks before it. A week qualifies when it meets load.coverage; its
--       value is the bar's full height, rated + estimated AU. Fewer than
--       load.usual min_weeks (default 3) qualifying weeks: no band (NULL),
--       with the count. The week is shown BESIDE the range. It is never
--       divided by it, and nothing here grades it.
--
-- Coverage (load.coverage, default 70): two counts compared,
--   rated_sessions * 100 >= min_rated_pct * (sessions + withheld_sessions).
-- It is never output as a percentage. A withheld effort (data_origin_policy,
-- 20261207080200) counts as a session whose load this reader cannot use, the
-- same as an unrated one, so the coach is never shown a band over efforts it
-- cannot see. A window with no session at all is met: its zeros are real.
--
-- Data origin: every sum here is model-eligible efforts only, the basis of
-- v_weekly_session_load since 20261207080200, so the bars, the band and the
-- lines agree. withheld_sessions counts the rest; it is never summed.
--
-- Catalogue (TP-1, 20261208110000): load.coverage, load.estimate and
-- load.usual are read through guardrail_param(user, rule, param), so an
-- athlete's override reaches every view with no change here. Each view reads
-- them once per athlete, never per row (a call is about 0.1 ms): the session
-- views from a grouped subquery (a group is not pulled up), the rollups on
-- the athlete's first row only, spread by a window (each CTE is read once, so
-- the caller's user_id filter still reaches the base tables on the service
-- path). The calls are made only for athletes whose rows the caller can see,
-- so guardrail_assert_caller holds under RLS.
-- v_weekly_load_vs_usual's frame looks back at most 12 weeks, the catalogue
-- maximum of load.usual weeks; validate-db asserts the two agree.
--
-- Performance (scripts/view-perf.mjs): under RLS a qual that calls a
-- function is not leakproof, so it cannot be an index condition and runs
-- after the policy, row by row. The estimate's window is therefore computed
-- as plain instants in a one-row aggregate before the scan, which then reads
-- only the window through (user_id, started_at). Every join that serves the
-- estimate is to one row, so a reader that never selects it (v_training_gaps)
-- has the joins removed by the planner.
--
-- Rules kept (AGENTS.md; docs/rules/database.md, record.md § RPE,
-- endurance-and-wellbeing.md):
--   * security_invoker on every view; no SECURITY DEFINER; nothing stored.
--   * Set-derived reads go through v_live_sets, activity reads through
--     v_live_activities (voids, discards and duplicates excluded).
--   * RPE nulls are permanent: nothing averages over them, nothing reads an
--     unrated session as easy or as zero. An unrated session is counted as
--     unrated and only estimated by the catalogue rule.
--   * Strength never waits on endurance: v_strength_session_load reads no
--     endurance relation; v_daily_session_load, v_load_trend and
--     v_weekly_load_vs_usual are cross-side rollups, named on the EB-19
--     allowlist (validate-db), which now follows dependencies through views.
--   * Columns are appended to the existing views; none is reordered or
--     retyped. Each rewrite starts from pg_get_viewdef of the replayed chain
--     (20261207080100 + 20261207080200).
--   * No ratio, ACWR, TSB/Form, composite or score column, anywhere.

-- 1. SESSION LOAD, EACH SIDE: + load_au_est -----------------------------------
--
-- The estimate's window reads the same rows the view counts (a finished,
-- undiscarded lift with a live set; a live non-strength activity of the same
-- modality), from the base relation, because a view cannot read itself.

create or replace view v_strength_session_load with (security_invoker = true) as
select s.user_id,
       'strength'::text as modality,
       'session'::text as source,
       s.id as source_id,
       (s.started_at at time zone app_tz(s.user_id))::date as local_date,
       round(extract(epoch from s.ended_at - s.started_at) / 60.0, 1) as duration_min,
       s.session_rpe as rpe,
       s.session_rpe_updated_at as rpe_recorded_at,
       case when s.session_rpe is null then null::numeric
            else round(s.session_rpe::numeric * extract(epoch from s.ended_at - s.started_at) / 60.0, 0)
       end as load_au,
       (s.ended_at - s.started_at) > '04:00:00'::interval as duration_over_4h,
       -- Appended (TP-2). NULL unless the session is unrated and estimable.
       round(est.rpe * extract(epoch from s.ended_at - s.started_at) / 60.0, 0) as load_au_est,
       est.rpe as est_rpe,
       est.rated_sessions as est_rated_sessions
  from sessions s
  -- The athlete's zone and load.estimate, once per athlete: a grouped
  -- subquery is not pulled up, so the calls are not repeated per row.
  left join (select x.user_id,
                    app_tz(x.user_id) as tz,
                    public.guardrail_param(x.user_id, 'load.estimate', 'window_days')::int as window_days,
                    public.guardrail_param(x.user_id, 'load.estimate', 'min_rated_sessions') as min_rated
               from sessions x
              group by x.user_id) p on p.user_id = s.user_id
  -- An unrated lift's window, [local day - window_days, local day), as two
  -- instants. Computed in its own one-row aggregate so the scan below sees
  -- plain values: under RLS a bound that still contains a function call is
  -- not leakproof, could not be an index condition, and was filtered row by
  -- row over the athlete's whole history.
  left join lateral (
    select min(((z.at_ts at time zone z.tz)::date - z.window_days)::timestamp at time zone z.tz) as lo,
           min(((z.at_ts at time zone z.tz)::date)::timestamp at time zone z.tz) as hi
      from (select s.started_at as at_ts, p.tz, p.window_days where s.session_rpe is null) z
  ) b on true
  left join lateral (
    -- One row; the scan runs only for an unrated lift (a one-time filter).
    select case when count(r.id) >= p.min_rated
                then (percentile_cont(0.5) within group (order by r.session_rpe))::numeric end as rpe,
           case when b.lo is not null then count(r.id)::int end as rated_sessions
      from sessions r
     where b.lo is not null
       and r.user_id = s.user_id
       and r.started_at >= b.lo
       and r.started_at < b.hi
       and r.session_rpe is not null
       and r.ended_at is not null
       and r.discarded_at is null
       and exists (select 1 from v_live_sets ls where ls.session_id = r.id and ls.user_id = r.user_id)
  ) est on true
  -- Every join above is to one row (a unique key, or an aggregate without
  -- GROUP BY), so a reader that never asks for the estimate (v_training_gaps)
  -- has them removed and does not pay for it.
 where s.ended_at is not null
   and s.discarded_at is null
   and exists (select 1 from v_live_sets ls where ls.session_id = s.id and ls.user_id = s.user_id);

comment on view v_strength_session_load is
  'Session RPE x minutes per finished lift. Strength tables only: it never reads an '
  'endurance table. load_au NULL when the RPE is missing: unrated is not easy. '
  'load_au_est (TP-2): an unrated lift''s minutes x the median session RPE of the '
  'athlete''s rated lifts in the load.estimate window before it, given enough of them '
  '(est_rated_sessions is the count); NULL otherwise and for a rated lift. Never zero, '
  'never folded into load_au.';

create or replace view v_endurance_session_load with (security_invoker = true) as
select a.user_id,
       case when is_running_sport(a.sport) then 'running'::text else 'other'::text end as modality,
       'activity'::text as source,
       a.id as source_id,
       (a.started_at at time zone app_tz(a.user_id))::date as local_date,
       round(coalesce(a.moving_s, a.elapsed_s)::numeric / 60.0, 1) as duration_min,
       a.perceived_rpe as rpe,
       a.rpe_recorded_at,
       case when a.perceived_rpe is null then null::numeric
            else round((a.perceived_rpe * coalesce(a.moving_s, a.elapsed_s))::numeric / 60.0, 0)
       end as load_au,
       false as duration_over_4h,
       coalesce(e.model_eligible, false) as model_eligible,
       -- Appended (TP-2). NULL unless the effort is unrated and estimable.
       round(est.rpe * coalesce(a.moving_s, a.elapsed_s)::numeric / 60.0, 0) as load_au_est,
       est.rpe as est_rpe,
       est.rated_sessions as est_rated_sessions
  from v_live_activities a
  left join v_activity_model_eligibility e on e.activity_id = a.id and e.user_id = a.user_id
  -- As in v_strength_session_load: zone and load.estimate once per athlete,
  -- the window as plain values, every join to one row.
  left join (select x.user_id,
                    app_tz(x.user_id) as tz,
                    public.guardrail_param(x.user_id, 'load.estimate', 'window_days')::int as window_days,
                    public.guardrail_param(x.user_id, 'load.estimate', 'min_rated_sessions') as min_rated
               from v_live_activities x
              group by x.user_id) p on p.user_id = a.user_id
  left join lateral (
    select min(((z.at_ts at time zone z.tz)::date - z.window_days)::timestamp at time zone z.tz) as lo,
           min(((z.at_ts at time zone z.tz)::date)::timestamp at time zone z.tz) as hi,
           bool_and(is_running_sport(z.sport)) as running
      from (select a.started_at as at_ts, a.sport, p.tz, p.window_days where a.perceived_rpe is null) z
  ) b on true
  left join lateral (
    -- The RPE is the athlete's own tap, whatever the effort's origin, so
    -- every rated effort of the modality informs the median; which efforts'
    -- LOAD reaches the coach is decided by the rollups (model_eligible).
    select case when count(r.id) >= p.min_rated
                then (percentile_cont(0.5) within group (order by r.perceived_rpe))::numeric end as rpe,
           case when b.lo is not null then count(r.id)::int end as rated_sessions
      from v_live_activities r
     where b.lo is not null
       and r.user_id = a.user_id
       and r.started_at >= b.lo
       and r.started_at < b.hi
       and r.perceived_rpe is not null
       and not is_strength_activity_sport(r.sport)
       and is_running_sport(r.sport) = b.running
  ) est on true
 where not is_strength_activity_sport(a.sport);

comment on view v_endurance_session_load is
  'Session RPE x minutes per live activity (strength-like watch activities excluded: the '
  'app log is the strength record). An endurance view: strength views never read it. '
  'load_au_est (TP-2): an unrated effort''s minutes x the median RPE of the athlete''s '
  'rated efforts of the same modality in the load.estimate window before it, given enough '
  'of them (est_rated_sessions is the count); NULL otherwise and for a rated effort.';

-- 2. WEEKLY: + load_au_est, estimated_sessions ---------------------------------

create or replace view v_weekly_session_load with (security_invoker = true) as
with l as (
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h,
         true as model_eligible, load_au_est
    from v_strength_session_load
  union all
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h,
         model_eligible, load_au_est
    from v_endurance_session_load
)
select l.user_id,
       date_trunc('week', l.local_date::timestamp with time zone)::date as week_start,
       l.modality,
       (count(*) filter (where l.model_eligible))::int                 as sessions,
       (count(l.rpe) filter (where l.model_eligible))::int             as rated_sessions,
       sum(l.load_au) filter (where l.model_eligible)                  as load_au,
       sum(l.duration_min) filter (where l.model_eligible)             as duration_min,
       (count(*) filter (where l.model_eligible and l.duration_over_4h))::int as over_4h_sessions,
       (count(*) filter (where not l.model_eligible))::int             as withheld_sessions,
       -- Appended (TP-2): the estimate beside the rated sum, never in it.
       sum(l.load_au_est) filter (where l.model_eligible)              as load_au_est,
       (count(l.load_au_est) filter (where l.model_eligible))::int     as estimated_sessions
  from l
 group by l.user_id, (date_trunc('week', l.local_date::timestamp with time zone)::date), l.modality;

comment on view v_weekly_session_load is
  'Weekly session load per side. rated_sessions is the count the load_au sum rests on; '
  'NULL load_au means nothing was rated, not a rest week. over_4h_sessions counts lifts '
  'whose clock ran past four hours. Endurance sums are model-eligible activities only '
  '(data_origin_policy); withheld_sessions counts the rest and is never summed. '
  'load_au_est sums the estimates of estimated_sessions unrated sessions (TP-2), beside '
  'load_au, never in it; sessions - rated - estimated are unrated with no estimate.';

-- 3. DAILY (cross-side rollup) --------------------------------------------------

create view v_daily_session_load with (security_invoker = true) as
with l as (
  select user_id, modality, local_date, rpe, load_au, load_au_est, duration_min, duration_over_4h,
         true as model_eligible
    from v_strength_session_load
  union all
  select user_id, modality, local_date, rpe, load_au, load_au_est, duration_min, duration_over_4h,
         model_eligible
    from v_endurance_session_load
)
select l.user_id,
       l.local_date,
       l.modality,
       (count(*) filter (where l.model_eligible))::int                 as sessions,
       (count(l.rpe) filter (where l.model_eligible))::int             as rated_sessions,
       (count(l.load_au_est) filter (where l.model_eligible))::int     as estimated_sessions,
       sum(l.load_au) filter (where l.model_eligible)                  as load_au,
       sum(l.load_au_est) filter (where l.model_eligible)              as load_au_est,
       sum(l.duration_min) filter (where l.model_eligible)             as duration_min,
       (count(*) filter (where l.model_eligible and l.duration_over_4h))::int as over_4h_sessions,
       (count(*) filter (where not l.model_eligible))::int             as withheld_sessions
  from l
 group by l.user_id, l.local_date, l.modality;

comment on view v_daily_session_load is
  'Session load per athlete, local day and modality (strength, running, other): a '
  'cross-side rollup (EB-19 allowlist); no strength view reads it. load_au sums rated '
  'sessions (NULL when none was rated); load_au_est sums estimates for unrated ones '
  '(NULL when none); they are never added together here. Model-eligible efforts only; '
  'withheld_sessions counts the rest.';

-- 4. THE LOAD LINES (cross-side rollup) ----------------------------------------

create view v_load_trend with (security_invoker = true) as
with days as (
  -- Each day with a session: the day's input per modality, rated AU plus
  -- estimates, and its counts. The 526-day domain (400 shown + 126 warm-up)
  -- is cut in grid, not here: pushed down into the session views, a bound
  -- on local_date calls app_tz again on every base row and still reads them
  -- all (local_date is not indexable), which measured slower than one read.
  select d.user_id,
         d.local_date,
         coalesce(sum(d.load_au) filter (where d.modality = 'strength'), 0)
           + coalesce(sum(d.load_au_est) filter (where d.modality = 'strength'), 0) as lift_in,
         coalesce(sum(d.load_au) filter (where d.modality = 'running'), 0)
           + coalesce(sum(d.load_au_est) filter (where d.modality = 'running'), 0)  as run_in,
         coalesce(sum(d.load_au) filter (where d.modality = 'other'), 0)
           + coalesce(sum(d.load_au_est) filter (where d.modality = 'other'), 0)    as other_in,
         sum(d.sessions)::int           as sessions,
         sum(d.rated_sessions)::int     as rated_sessions,
         sum(d.estimated_sessions)::int as estimated_sessions,
         sum(d.withheld_sessions)::int  as withheld_sessions
    from v_daily_session_load d
   group by d.user_id, d.local_date
), spans as (
  -- Each session day owns the days up to the next one (or today).
  select d.*,
         lead(d.local_date) over by_day as next_day,
         row_number() over by_day as nth
    from days d
  window by_day as (partition by d.user_id order by d.local_date)
), spans_p as (
  -- Today and load.coverage, once per athlete: the CASE makes the call on the
  -- athlete's first row only and the window carries it to the rest. (Every
  -- CTE here is read once, so the caller's user_id filter reaches the base
  -- tables on the service path; a second read would materialize them.)
  select s.*,
         max(case when s.nth = 1 then (now() at time zone app_tz(s.user_id))::date end) over by_user as today,
         max(case when s.nth = 1 then public.guardrail_param(s.user_id, 'load.coverage', 'min_rated_pct') end)
           over by_user as min_rated_pct
    from spans s
  window by_user as (partition by s.user_id)
), grid as (
  select s.user_id, s.today, s.min_rated_pct, g.day as local_date,
         -- k: days since the sum's origin, today - 525.
         (g.day - (s.today - 525))::float8 as k,
         case when g.day = s.local_date then s.lift_in  else 0 end::float8 as lift_in,
         case when g.day = s.local_date then s.run_in   else 0 end::float8 as run_in,
         case when g.day = s.local_date then s.other_in else 0 end::float8 as other_in,
         case when g.day = s.local_date then s.sessions           else 0 end as sessions,
         case when g.day = s.local_date then s.rated_sessions     else 0 end as rated_sessions,
         case when g.day = s.local_date then s.estimated_sessions else 0 end as estimated_sessions,
         case when g.day = s.local_date then s.withheld_sessions  else 0 end as withheld_sessions
    from spans_p s
    cross join lateral (
      select gs::date as day
        from generate_series(s.local_date::timestamp, least(coalesce(s.next_day - 1, s.today), s.today)::timestamp,
                             interval '1 day') gs) g
   -- The sum's domain, today - 525 to today (a session dated after today is
   -- not drawn).
   where s.local_date >= s.today - 525
     and s.local_date <= s.today
), acc as (
  select g.user_id, g.today, g.min_rated_pct, g.local_date, g.k,
         -- Running sums of AU_t * f^(-k_t), per modality and tau.
         sum(g.lift_in  * power(42.0 / 41.0, g.k)) over run_all as lift_s42,
         sum(g.run_in   * power(42.0 / 41.0, g.k)) over run_all as run_s42,
         sum(g.other_in * power(42.0 / 41.0, g.k)) over run_all as other_s42,
         sum(g.lift_in  * power(7.0 / 6.0, g.k))   over run_all as lift_s7,
         sum(g.run_in   * power(7.0 / 6.0, g.k))   over run_all as run_s7,
         sum(g.other_in * power(7.0 / 6.0, g.k))   over run_all as other_s7,
         sum(g.sessions)           over last42 as sessions_42d,
         sum(g.rated_sessions)     over last42 as rated_sessions_42d,
         sum(g.estimated_sessions) over last42 as estimated_sessions_42d,
         sum(g.withheld_sessions)  over last42 as withheld_sessions_42d,
         sum(g.sessions)           over last7  as sessions_7d,
         sum(g.rated_sessions)     over last7  as rated_sessions_7d,
         sum(g.estimated_sessions) over last7  as estimated_sessions_7d,
         sum(g.withheld_sessions)  over last7  as withheld_sessions_7d
    from grid g
  window run_all as (partition by g.user_id order by g.local_date rows between unbounded preceding and current row),
         last42  as (partition by g.user_id order by g.local_date rows between 41 preceding and current row),
         last7   as (partition by g.user_id order by g.local_date rows between 6 preceding and current row)
), lines as (
  -- x_T = (1/tau) f^(k_T) * running sum, f = (tau - 1) / tau.
  select a.*,
         power(41.0 / 42.0, a.k) / 42.0 as f42,
         power(6.0 / 7.0, a.k) / 7.0    as f7
    from acc a
)
select l.user_id,
       l.local_date,
       round(((l.lift_s42 + l.run_s42 + l.other_s42) * l.f42)::numeric, 1) as au42_per_day,
       round(((l.lift_s7 + l.run_s7 + l.other_s7) * l.f7)::numeric, 1)     as au7_per_day,
       round((l.lift_s42 * l.f42)::numeric, 1)  as lift_au42_per_day,
       round((l.run_s42 * l.f42)::numeric, 1)   as run_au42_per_day,
       round((l.other_s42 * l.f42)::numeric, 1) as other_au42_per_day,
       round((l.lift_s7 * l.f7)::numeric, 1)    as lift_au7_per_day,
       round((l.run_s7 * l.f7)::numeric, 1)     as run_au7_per_day,
       round((l.other_s7 * l.f7)::numeric, 1)   as other_au7_per_day,
       l.sessions_42d::int           as sessions_42d,
       l.rated_sessions_42d::int     as rated_sessions_42d,
       l.estimated_sessions_42d::int as estimated_sessions_42d,
       l.withheld_sessions_42d::int  as withheld_sessions_42d,
       l.sessions_7d::int            as sessions_7d,
       l.rated_sessions_7d::int      as rated_sessions_7d,
       l.estimated_sessions_7d::int  as estimated_sessions_7d,
       l.withheld_sessions_7d::int   as withheld_sessions_7d,
       -- load.coverage: two counts compared, never a percentage. True: draw solid.
       (l.rated_sessions_42d * 100 >= l.min_rated_pct * (l.sessions_42d + l.withheld_sessions_42d)) as coverage_42d_met,
       (l.rated_sessions_7d * 100  >= l.min_rated_pct * (l.sessions_7d + l.withheld_sessions_7d))   as coverage_7d_met
  from lines l
 where l.local_date >= l.today - 399;

comment on view v_load_trend is
  'The "6-week load" and "7-day load" lines (training-picture spec 3.4, D1): EWMA of daily '
  'rated + estimated AU, tau 42 and 7, AU per day, per athlete for the last 400 days; '
  'per-modality parts (lift, run, other) sum to each line. Coverage counts over each '
  'line''s window and whether load.coverage is met (draw solid). A cross-side rollup '
  '(EB-19 allowlist). Never labelled fitness or fatigue; the lines are never differenced, '
  'divided or banded (no TSB/Form, no ratio). Model-eligible efforts only.';

-- 5. THIS WEEK BESIDE YOUR USUAL (cross-side rollup) ----------------------------

create view v_weekly_load_vs_usual with (security_invoker = true) as
with wk as (
  -- Each week with a session, all modalities. Every week is read (the
  -- frames below need the weeks before the first one shown), and the
  -- 400-day cut is made at the end; see v_load_trend for why it is not
  -- pushed into the session views.
  select w.user_id,
         w.week_start,
         sum(w.sessions)::int           as sessions,
         sum(w.rated_sessions)::int     as rated_sessions,
         sum(w.estimated_sessions)::int as estimated_sessions,
         sum(w.withheld_sessions)::int  as withheld_sessions,
         sum(w.load_au)                 as load_au,
         sum(w.load_au_est)             as load_au_est
    from v_weekly_session_load w
   group by w.user_id, w.week_start
), spans as (
  select w.*,
         lead(w.week_start) over by_week as next_week,
         row_number() over by_week as nth
    from wk w
  window by_week as (partition by w.user_id order by w.week_start)
), spans_p as (
  -- This week, the first week shown, load.coverage and load.usual, once per
  -- athlete (the first row's CASE; see v_load_trend).
  select s.*,
         max(case when s.nth = 1 then date_trunc('week', ((now() at time zone app_tz(s.user_id))::date)::timestamp with time zone)::date end)
           over by_user as this_week,
         max(case when s.nth = 1 then date_trunc('week', ((now() at time zone app_tz(s.user_id))::date - 399)::timestamp with time zone)::date end)
           over by_user as first_shown,
         max(case when s.nth = 1 then public.guardrail_param(s.user_id, 'load.coverage', 'min_rated_pct') end)
           over by_user as min_rated_pct,
         max(case when s.nth = 1 then public.guardrail_param(s.user_id, 'load.usual', 'weeks')::int end)
           over by_user as usual_window,
         max(case when s.nth = 1 then public.guardrail_param(s.user_id, 'load.usual', 'min_weeks')::int end)
           over by_user as usual_min_weeks
    from spans s
  window by_user as (partition by s.user_id)
), grid as (
  -- Every week from the athlete's first week to this week; a week with no
  -- session is a real zero week.
  select s.user_id, s.this_week, s.first_shown, s.min_rated_pct, s.usual_window, s.usual_min_weeks,
         g.week_start,
         case when g.week_start = s.week_start then s.sessions           else 0 end as sessions,
         case when g.week_start = s.week_start then s.rated_sessions     else 0 end as rated_sessions,
         case when g.week_start = s.week_start then s.estimated_sessions else 0 end as estimated_sessions,
         case when g.week_start = s.week_start then s.withheld_sessions  else 0 end as withheld_sessions,
         case when g.week_start = s.week_start then s.load_au end     as load_au,
         case when g.week_start = s.week_start then s.load_au_est end as load_au_est
    from spans_p s
    cross join lateral (
      select gs::date as week_start
        from generate_series(s.week_start::timestamp, least(coalesce(s.next_week - 7, s.this_week), s.this_week)::timestamp,
                             interval '7 days') gs) g
   where s.week_start <= s.this_week
), cov as (
  select g.*,
         (g.rated_sessions * 100 >= g.min_rated_pct * (g.sessions + g.withheld_sessions)) as coverage_met
    from grid g
), framed as (
  -- The 12 weeks before each week, oldest first: a qualifying week's
  -- rated + estimated AU, NULL for a week that does not qualify.
  select c.*,
         array_agg(case when c.coverage_met then coalesce(c.load_au, 0) + coalesce(c.load_au_est, 0) end)
           over (partition by c.user_id order by c.week_start rows between 12 preceding and 1 preceding) as prior
    from cov c
)
select f.user_id,
       f.week_start,
       (f.week_start = f.this_week) as in_progress,
       f.sessions,
       f.rated_sessions,
       f.estimated_sessions,
       f.withheld_sessions,
       f.load_au,
       f.load_au_est,
       f.coverage_met,
       u.usual_weeks,
       case when u.usual_weeks >= f.usual_min_weeks then u.usual_min end    as usual_min_au,
       case when u.usual_weeks >= f.usual_min_weeks then u.usual_median end as usual_median_au,
       case when u.usual_weeks >= f.usual_min_weeks then u.usual_max end    as usual_max_au
  from framed f
  cross join lateral (
    -- The last load.usual weeks of the frame (fewer at the start of history).
    select count(v)::int as usual_weeks,
           min(v) as usual_min,
           round((percentile_cont(0.5) within group (order by v))::numeric, 0) as usual_median,
           max(v) as usual_max
      from unnest(coalesce(f.prior[greatest(1, cardinality(f.prior) - f.usual_window + 1):], '{}'::numeric[])) v
  ) u
 where f.week_start >= f.first_shown;

comment on view v_weekly_load_vs_usual is
  'Each week''s rated AU and estimate (never one summed figure) beside "your usual" '
  '(training-picture spec 3.4, D1): min, median and max of the qualifying weeks among the '
  'load.usual weeks before it, a week qualifying when it meets load.coverage, its value '
  'the bar''s full height (rated + estimated). usual_weeks is the count; under '
  'load.usual min_weeks the band is NULL. coverage_met says whether "vs usual" may be '
  'shown for the week. The week is shown beside the range, never divided by it. A '
  'cross-side rollup (EB-19 allowlist); model-eligible efforts only, last 400 days.';
