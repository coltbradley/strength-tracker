-- The training picture, part 4: the Legs and How-you-feel reads (ST-123,
-- TP-4). Branch: feat/tp4-legs-feel-views. Spec:
-- docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 3.1-3.3 (Legs line and card), 3.6 (How-you-feel panel), 5.2
-- (`run`, `legs`, `feel_14d`), 8 and 9. Decision: docs/decisions.md
-- 2026-12-08 "Legs and feel views (TP-4, ST-123)".
--
-- Two security_invoker views, nothing stored:
--
--   v_legs_weekly       CROSS-SIDE rollup (EB-19 allowlist). Per athlete and
--                       local ISO week: run volume, the long run against the
--                       spike cap, ascent and descent against their usual
--                       range, and lower-body fractional hard sets per muscle.
--                       Reads v_live_activities (+ v_activity_model_eligibility,
--                       events) and v_weekly_fractional_sets (over v_live_sets).
--   v_wellness_signals  ENDURANCE view (EB-19 allowlist). Resting HR, HRV and
--                       sleep, each its own line: 7-day mean (n) against the
--                       athlete's own 28-day band (mean +/- 0.5 SD, n).
--
-- Rules both keep (AGENTS.md; spec section 2):
--   * Counts beside every mean and sum. A NULL measurement is UNKNOWN: it is
--     left out of the sum and counted (runs_without_descent, recent_n), never
--     summed as 0. descent_m NULL is not flat (a treadmill has no vert).
--   * No composite, no score, no ratio. Each wellness signal is its own row;
--     nothing is averaged across signals. A band position is a comparison of
--     one signal with its own history, not a grade.
--   * Strength never reads endurance: no strength view reads either of these.
--   * data_origin_policy, per effort. These are the athlete's own complete
--     reads (spec 3.6: Garmin-origin values are SHOWN, with attribution), so
--     they carry what a coach read needs to withhold:
--       v_legs_weekly       withheld_runs (this week's efforts the model may
--                           not see, v_activity_model_eligibility: every copy
--                           of the effort must be eligible) and
--                           basis_withheld_runs (the same, over the earlier
--                           weeks the caps and usual bands rest on);
--       v_wellness_signals  one row per item AND origin, with attribution and
--                           model_eligible, so a coach read keeps the eligible
--                           rows and never mixes origins into one mean.
--     The rule for a coach read (counts reach the model whatever the source;
--     the measurements do not -- the get_weekly_continuity rule): a week with
--     withheld_runs > 0 has its running measurements withheld, and its caps
--     and usual bands too when basis_withheld_runs > 0; a wellness row with
--     model_eligible false is withheld.
--
-- Catalogue parameters (guardrail_param, so an athlete's override reaches
-- them): spike_cap.ratio, spike_cap.duration.ratio, spike_cap.floor.km/min
-- (the long-run caps, as guardrail_run_baseline computes them) and
-- load.usual.weeks/min_weeks (the usual band, spec 3.4, reused for ascent
-- and descent). They are read at the TOP of v_legs_weekly, per output row,
-- so they are only ever asked about a row the caller can see.
--
-- Two numbers are read straight from guardrail_catalogue() because a window
-- frame offset must be a constant: spike_cap.window_days (MODERATE, so
-- guardrail_param returns the default for every athlete; validate-db TP-4
-- fails if that tag ever becomes overridable) and load.usual.weeks' MAX bound
-- (the widest window any override may ask for; the top level then narrows it
-- to the athlete's effective value).
--
-- Seams closed:
--   * ST-100 (20261207080100, section 4): "the resting-HR/HRV flag over
--     wellness_daily is a follow-up". v_wellness_signals is the read it was
--     waiting for; the listening evidence (mcp-server/lib/adaptation.ts) now
--     reads it, origin-filtered, and evaluates the spec section 9 flag.
-- Seams left (not ST-100's): guardrail_safety (20261207060200) still passes a
-- NULL resting HR to gr_illness. latest_value and baseline_mean here are what
-- it needs; wiring it is a separate change (GitHub issue #132).

-- 1. LEGS, PER WEEK -------------------------------------------------------------
--
-- A run is a counted activity of a running sport (is_running_sport: run,
-- trail_run, treadmill_run, track), as in v_endurance_session_load, and
-- run_moving_min counts the same minutes as that view's running rows. Walks
-- and hikes are not runs here (as in v_weekly_continuity), so their descent is
-- not counted. Raw running descent stands in for a weighted eccentric dose
-- that does not exist yet, and the surface that shows it says so (spec 3.3,
-- 10.3).
--
-- Columns, per (user_id, week_start = the local Monday):
--   runs, event_runs        all counted runs; those linked to a race or goal
--                           event (spike_cap.exclude_events).
--   withheld_runs, basis_withheld_runs   see the header.
--   run_moving_min          moving time, else elapsed (session-load minutes).
--   run_km, runs_without_distance       sum of the KNOWN distances, and how
--                           many runs had none: a floor when that count > 0.
--   long_run_km, long_run_km_cap        the week's longest non-event run by
--                           distance, and the spike cap in force on its day:
--                           ratio x the longest non-event run in the
--                           window_days before it, or + floor, whichever is
--                           more (gr_spike_cap_allowed; guardrail_run_baseline
--                           computes the same thing for today).
--   long_run_elapsed_min, long_run_elapsed_min_cap   the same by time on feet
--                           (elapsed, the duration twin of the cap).
--   ascent_m / descent_m, runs_without_ascent / runs_without_descent
--                           sums of the KNOWN values and the unknown count.
--                           0 only when there were no runs; NULL when every
--                           run's value is unknown.
--   *_usual_min/median/max, *_usual_weeks   load.usual applied to ascent and
--                           descent: min, median and max over the weeks
--                           before this one (load.usual.weeks of them) that
--                           QUALIFY -- at least one run, and every run's value
--                           known (the analogue of load.coverage: a week with
--                           an unknown is a floor, and would drag the band
--                           down). *_usual_weeks is the count the band rests
--                           on; the band is NULL under load.usual.min_weeks.
--   quadriceps/glutes/hamstrings/calves/adductors_sets
--                           fractional working sets (v_weekly_fractional_sets:
--                           direct 1.0, indirect 0.5). The app's log is the
--                           strength record, so a muscle not trained is 0.
--   min_dose_sets           the ~4 sets a week floor v_weekly_fractional_sets
--                           flags below (Pelland 2025): shown against, never
--                           acted on.
--   in_progress             the athlete's current week (partial).
-- A week appears when it has a run or a lower-body set.
create or replace view v_legs_weekly with (security_invoker = true) as
with zone as (
  -- app_tz once per athlete, not once per run: a per-row call is re-evaluated
  -- wherever the column is used (view-perf, ST-82 / ST-107). Grouped, so the
  -- planner cannot flatten it back into a per-row expression.
  select a.user_id, public.app_tz(a.user_id) as tz
    from v_live_activities a
   group by a.user_id
), run_rows as (
  select a.user_id,
         a.id                                                  as activity_id,
         a.started_at,
         (a.started_at at time zone z.tz)::date                as run_on,
         coalesce(a.moving_s, a.elapsed_s)                     as moving_s,
         -- guardrail_runs' units, so a cap here equals the engine's.
         round(a.elapsed_s / 60.0, 1)                          as elapsed_min,
         round(a.distance_m / 1000.0, 3)                       as km,
         a.distance_m,
         a.ascent_m,
         a.descent_m,
         ev.activity_id is not null                            as is_event,
         coalesce(m.model_eligible, false)                     as model_eligible
    from v_live_activities a
    join zone z on z.user_id = a.user_id
    left join v_activity_model_eligibility m on m.activity_id = a.id and m.user_id = a.user_id
    -- A run that WAS a race or goal event (guardrail_runs' exclusion). A
    -- lateral, not an EXISTS in the select list, so it is read once per run.
    left join lateral (
      select e.activity_id from events e
       where e.user_id = a.user_id and e.activity_id = a.id and e.discarded_at is null
       limit 1) ev on true
   where public.is_running_sport(a.sport)
), run_base as (
  -- Per run: the longest non-event run in the spike-cap window before its day
  -- (guardrail_run_baseline's window: day - window_days .. day - 1).
  select r.*,
         r.run_on - (extract(isodow from r.run_on)::int - 1)          as week_start,
         max(r.km) filter (where not r.is_event) over cap_window          as base_km,
         max(r.elapsed_min) filter (where not r.is_event) over cap_window as base_min
    from run_rows r
  window cap_window as (
    partition by r.user_id order by r.run_on
    range between make_interval(days => (public.guardrail_catalogue() #>> '{spike_cap,params,window_days,default}')::int) preceding
              and interval '1 day' preceding)
), run_weeks as (
  select b.user_id,
         b.week_start,
         count(*)::int                                          as runs,
         (count(*) filter (where b.is_event))::int              as event_runs,
         (count(*) filter (where not b.model_eligible))::int    as withheld_runs,
         round(sum(b.moving_s) / 60.0, 1)                       as run_moving_min,
         round(sum(b.distance_m) / 1000.0, 2)                   as run_km,
         (count(*) - count(b.distance_m))::int                  as runs_without_distance,
         max(b.km) filter (where not b.is_event)                as long_run_km,
         (array_agg(b.base_km order by b.km desc, b.started_at, b.activity_id)
            filter (where not b.is_event and b.km is not null))[1]  as long_run_km_base,
         max(b.elapsed_min) filter (where not b.is_event)       as long_run_elapsed_min,
         (array_agg(b.base_min order by b.elapsed_min desc, b.started_at, b.activity_id)
            filter (where not b.is_event))[1]                   as long_run_min_base,
         sum(b.ascent_m)                                        as ascent_m,
         (count(*) - count(b.ascent_m))::int                    as runs_without_ascent,
         sum(b.descent_m)                                       as descent_m,
         (count(*) - count(b.descent_m))::int                   as runs_without_descent
    from run_base b
   group by b.user_id, b.week_start
), leg_sets as (
  select f.user_id,
         f.week_start,
         sum(f.fractional_sets) filter (where f.muscle = 'quadriceps') as quadriceps_sets,
         sum(f.fractional_sets) filter (where f.muscle = 'glutes')     as glutes_sets,
         sum(f.fractional_sets) filter (where f.muscle = 'hamstrings') as hamstrings_sets,
         sum(f.fractional_sets) filter (where f.muscle = 'calves')     as calves_sets,
         sum(f.fractional_sets) filter (where f.muscle = 'adductors')  as adductors_sets
    from v_weekly_fractional_sets f
   where f.muscle in ('quadriceps', 'glutes', 'hamstrings', 'calves', 'adductors')
   group by f.user_id, f.week_start
), keyed as (
  -- UNION ALL, then GROUP BY (not a FULL JOIN), so a caller's user_id filter
  -- reaches both sides instead of every athlete's weeks being built first.
  select r.user_id, r.week_start, r.runs, r.event_runs, r.withheld_runs, r.run_moving_min, r.run_km,
         r.runs_without_distance, r.long_run_km, r.long_run_km_base, r.long_run_elapsed_min, r.long_run_min_base,
         r.ascent_m, r.runs_without_ascent, r.descent_m, r.runs_without_descent,
         null::numeric as quadriceps_sets, null::numeric as glutes_sets, null::numeric as hamstrings_sets,
         null::numeric as calves_sets, null::numeric as adductors_sets
    from run_weeks r
  union all
  select l.user_id, l.week_start, null::int, null::int, null::int, null::numeric, null::numeric,
         null::int, null::numeric, null::numeric, null::numeric, null::numeric,
         null::numeric, null::int, null::numeric, null::int,
         l.quadriceps_sets, l.glutes_sets, l.hamstrings_sets, l.calves_sets, l.adductors_sets
    from leg_sets l
), merged as (
  -- At most one row per side per week, so max() picks it.
  select k.user_id, k.week_start,
         coalesce(max(k.runs), 0)                  as runs,
         coalesce(max(k.event_runs), 0)            as event_runs,
         coalesce(max(k.withheld_runs), 0)         as withheld_runs,
         coalesce(max(k.run_moving_min), 0)        as run_moving_min,
         -- No runs: a true zero. Runs, none with the measurement: unknown.
         case when coalesce(max(k.runs), 0) = 0 then 0 else max(k.run_km) end    as run_km,
         coalesce(max(k.runs_without_distance), 0) as runs_without_distance,
         max(k.long_run_km)                        as long_run_km,
         max(k.long_run_km_base)                   as long_run_km_base,
         max(k.long_run_elapsed_min)               as long_run_elapsed_min,
         max(k.long_run_min_base)                  as long_run_min_base,
         case when coalesce(max(k.runs), 0) = 0 then 0 else max(k.ascent_m) end  as ascent_m,
         coalesce(max(k.runs_without_ascent), 0)   as runs_without_ascent,
         case when coalesce(max(k.runs), 0) = 0 then 0 else max(k.descent_m) end as descent_m,
         coalesce(max(k.runs_without_descent), 0)  as runs_without_descent,
         coalesce(max(k.quadriceps_sets), 0)       as quadriceps_sets,
         coalesce(max(k.glutes_sets), 0)           as glutes_sets,
         coalesce(max(k.hamstrings_sets), 0)       as hamstrings_sets,
         coalesce(max(k.calves_sets), 0)           as calves_sets,
         coalesce(max(k.adductors_sets), 0)        as adductors_sets
    from keyed k
   group by k.user_id, k.week_start
), banded as (
  -- The earlier weeks each row's band and caps may rest on, up to the widest
  -- load.usual window an override may ask for. The top level narrows them.
  select m.*,
         array_agg(m.week_start) over prior                                           as prior_week,
         array_agg(m.ascent_m) over prior                                             as prior_ascent,
         array_agg(m.runs > 0 and m.runs_without_ascent = 0) over prior               as prior_ascent_known,
         array_agg(m.descent_m) over prior                                            as prior_descent,
         array_agg(m.runs > 0 and m.runs_without_descent = 0) over prior              as prior_descent_known,
         array_agg(m.withheld_runs) over prior                                        as prior_withheld
    from merged m
  window prior as (
    partition by m.user_id order by m.week_start
    range between make_interval(days => 7 * (public.guardrail_catalogue() #>> '{load.usual,params,weeks,max}')::int) preceding
              and interval '7 days' preceding)
)
select b.user_id,
       b.week_start,
       (b.week_start = date_trunc('week', now() at time zone app_tz(b.user_id))::date) as in_progress,
       b.runs,
       b.event_runs,
       b.withheld_runs,
       u.basis_withheld_runs,
       b.run_moving_min,
       b.run_km,
       b.runs_without_distance,
       b.long_run_km,
       case when b.long_run_km is not null
            then public.gr_spike_cap_allowed(b.long_run_km_base, p.km_ratio, p.km_floor) end          as long_run_km_cap,
       b.long_run_elapsed_min,
       case when b.long_run_elapsed_min is not null
            then public.gr_spike_cap_allowed(b.long_run_min_base, p.min_ratio, p.min_floor) end       as long_run_elapsed_min_cap,
       b.ascent_m,
       b.runs_without_ascent,
       case when u.ascent_weeks >= p.usual_min_weeks then u.ascent_min end                            as ascent_usual_min,
       case when u.ascent_weeks >= p.usual_min_weeks then u.ascent_median end                         as ascent_usual_median,
       case when u.ascent_weeks >= p.usual_min_weeks then u.ascent_max end                            as ascent_usual_max,
       u.ascent_weeks                                                                                 as ascent_usual_weeks,
       b.descent_m,
       b.runs_without_descent,
       case when u.descent_weeks >= p.usual_min_weeks then u.descent_min end                          as descent_usual_min,
       case when u.descent_weeks >= p.usual_min_weeks then u.descent_median end                       as descent_usual_median,
       case when u.descent_weeks >= p.usual_min_weeks then u.descent_max end                          as descent_usual_max,
       u.descent_weeks                                                                                as descent_usual_weeks,
       b.quadriceps_sets,
       b.glutes_sets,
       b.hamstrings_sets,
       b.calves_sets,
       b.adductors_sets,
       4::numeric                                                                                     as min_dose_sets
  from banded b
  -- The athlete's effective parameters, asked only for rows the caller sees.
  -- OFFSET 0 keeps this a subquery: flattened, every use of p.* below would
  -- call guardrail_param again (once per prior week per FILTER).
  cross join lateral (
    select public.guardrail_param(b.user_id, 'spike_cap', 'ratio')               as km_ratio,
           public.guardrail_param(b.user_id, 'spike_cap.floor', 'km')            as km_floor,
           public.guardrail_param(b.user_id, 'spike_cap.duration', 'ratio')      as min_ratio,
           public.guardrail_param(b.user_id, 'spike_cap.floor', 'min')           as min_floor,
           public.guardrail_param(b.user_id, 'spike_cap', 'window_days')::int    as window_days,
           public.guardrail_param(b.user_id, 'load.usual', 'weeks')::int         as usual_weeks,
           public.guardrail_param(b.user_id, 'load.usual', 'min_weeks')::int     as usual_min_weeks
     offset 0
  ) p
  cross join lateral (
    select (count(*) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.ascent_known))::int  as ascent_weeks,
           min(q.ascent) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.ascent_known)    as ascent_min,
           round((percentile_cont(0.5) within group (order by q.ascent)
             filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.ascent_known))::numeric, 1) as ascent_median,
           max(q.ascent) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.ascent_known)    as ascent_max,
           (count(*) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.descent_known))::int as descent_weeks,
           min(q.descent) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.descent_known)  as descent_min,
           round((percentile_cont(0.5) within group (order by q.descent)
             filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.descent_known))::numeric, 1) as descent_median,
           max(q.descent) filter (where q.wk >= b.week_start - 7 * p.usual_weeks and q.descent_known)  as descent_max,
           -- Withheld efforts in every earlier week a cap or band here can rest
           -- on: the band's weeks, and the spike-cap window before this week.
           coalesce(sum(q.withheld) filter (
             where q.wk >= b.week_start - 7 * greatest(p.usual_weeks, ceil(p.window_days / 7.0)::int)), 0)::int
                                                                                                       as basis_withheld_runs
      from unnest(b.prior_week, b.prior_ascent, b.prior_ascent_known, b.prior_descent, b.prior_descent_known,
                  b.prior_withheld) as q(wk, ascent, ascent_known, descent, descent_known, withheld)
  ) u;

comment on view v_legs_weekly is
  'Per local week: run volume, the longest non-event run against the spike cap in force on its day '
  '(guardrail params), ascent and descent with the count of runs whose value is unknown (NULL is '
  'unknown, never flat) and the load.usual band over qualifying earlier weeks, and lower-body '
  'fractional hard sets per muscle. A cross-side rollup (EB-19 allowlist); no strength view reads it. '
  'The athlete''s complete read: a coach read withholds a week''s running measurements when '
  'withheld_runs > 0, and its caps and bands when basis_withheld_runs > 0 (data_origin_policy).';

-- 2. WELLNESS SIGNALS, ITEM BY ITEM ------------------------------------------
--
-- wellness_daily (20261207020300) is three measurements a day from the watch,
-- each nullable. One row per athlete, item, source and origin:
--   item          resting_hr_bpm, hrv_overnight_ms, sleep_h (units in the
--                 name; sleep converted from seconds).
--   recent        the last 7 local days, today included: mean and count.
--   baseline      the 28 days before that (day 8 to 35 back): mean, sample
--                 SD and count, and the band mean -/+ 0.5 SD (spec 3.6).
--   history_days  days since the item was first measured (this source and
--                 origin).
--   evaluable     6 weeks of history (adaptive spec section 9), at least 3 of
--                 the last 7 nights, 14 of the 28 before, and a non-zero SD.
--   position      'below', 'within' or 'above' the band; NULL (not
--                 evaluable) otherwise. One signal against its own history.
--   latest_day, latest_value   the newest measurement (for the
--                 illness.resting_hr rule: bpm above baseline).
-- A night the watch was off is absent: it moves no mean and counts nowhere.
-- Sleep stages and vendor recovery figures are not stored, so cannot appear.
-- Origins are never mixed into one mean: each origin is its own row, with
-- its attribution (data_origin_policy) and whether the model may see it.
create or replace view v_wellness_signals with (security_invoker = true) as
with today as (
  -- app_tz once per athlete, not once per night: a per-row "today" is
  -- re-evaluated in every FILTER below (view-perf, ST-82 / ST-107). Grouped,
  -- so the planner cannot flatten it back into a per-row expression.
  select w.user_id, (now() at time zone public.app_tz(w.user_id))::date as today
    from wellness_daily w
   group by w.user_id
), measured as (
  select w.user_id, w.source, w.origin, w.day, x.item, x.value, t.today
    from wellness_daily w
    join today t on t.user_id = w.user_id
    cross join lateral (values
      ('resting_hr_bpm'::text,   w.resting_hr::numeric),
      ('hrv_overnight_ms'::text, w.hrv_overnight_ms::numeric),
      ('sleep_h'::text,          w.sleep_s / 3600.0)) as x(item, value)
   where x.value is not null
), agg as (
  select m.user_id, m.item, m.source, m.origin,
         max(m.today)                                                                  as today,
         avg(m.value) filter (where m.day between m.today - 6 and m.today)             as recent_mean,
         (count(*) filter (where m.day between m.today - 6 and m.today))::int          as recent_n,
         avg(m.value) filter (where m.day between m.today - 34 and m.today - 7)        as baseline_mean,
         stddev_samp(m.value) filter (where m.day between m.today - 34 and m.today - 7) as baseline_sd,
         (count(*) filter (where m.day between m.today - 34 and m.today - 7))::int     as baseline_n,
         (max(m.today) - min(m.day))::int                                              as history_days,
         max(m.day)                                                                    as latest_day,
         (array_agg(m.value order by m.day desc))[1]                                   as latest_value
    from measured m
   where m.day <= m.today
   group by m.user_id, m.item, m.source, m.origin
), judged as (
  select a.*,
         (a.history_days >= 42 and a.recent_n >= 3 and a.baseline_n >= 14
          and coalesce(a.baseline_sd, 0) > 0) as evaluable
    from agg a
)
select j.user_id,
       j.item,
       j.source,
       j.origin,
       p.attribution,
       public.origin_model_eligible(j.user_id, j.origin)   as model_eligible,
       j.today,
       round(j.recent_mean, 2)                             as recent_mean,
       j.recent_n,
       round(j.baseline_mean, 2)                           as baseline_mean,
       round(j.baseline_sd, 2)                             as baseline_sd,
       j.baseline_n,
       round(j.baseline_mean - 0.5 * j.baseline_sd, 2)     as band_low,
       round(j.baseline_mean + 0.5 * j.baseline_sd, 2)     as band_high,
       j.history_days,
       j.evaluable,
       case when j.evaluable then
         case when j.recent_mean > j.baseline_mean + 0.5 * j.baseline_sd then 'above'
              when j.recent_mean < j.baseline_mean - 0.5 * j.baseline_sd then 'below'
              else 'within' end
       end                                                 as position,
       j.latest_day,
       round(j.latest_value, 2)                            as latest_value
  from judged j
  left join data_origin_policy p on p.origin = j.origin;

comment on view v_wellness_signals is
  'Resting HR, HRV and sleep from wellness_daily, each its own row per origin: 7-day mean and count '
  'against the athlete''s own 28-day band (mean +/- 0.5 SD, with its count). position is NULL (not '
  'evaluable) under 6 weeks of history, 3 recent or 14 baseline nights. No composite, no score. '
  'Attribution and model_eligible per origin (data_origin_policy): a coach read keeps eligible rows '
  'only. An endurance view (EB-19 allowlist); no strength view reads it.';
