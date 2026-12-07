-- Listening views: what the athlete already gives, read as evidence (ST-100).
-- Branch: feat/listening-adaptation.
--
-- Spec section 9, "infer first, listen always, ask only when it earns it,
-- never block on an answer". Everything here is a security_invoker view over
-- existing tables, nothing stored, and every rule from AGENTS.md
-- "Endurance and wellbeing" holds:
--   * every input optional; a missing answer is NULL (not evaluable), never
--     read as easy or as fine;
--   * every rolling mean carries its count;
--   * no composite readiness score: signals are listed item by item;
--   * cycle data and custom readiness items are not read here at all, so they
--     cannot gate anything;
--   * set-derived reads go through v_live_sets, activities through
--     v_live_activities (ST-77).
--
-- Strength and running are equals: session load is one unit across both
-- (session RPE x minutes, spec section 2), and gaps are measured per side.
--
-- Seams, named so they are easy to find:
--   * running sport: is_running_sport() matches the canonical values
--     canonical_sport() writes (20261207020100).
--   * resting HR and HRV: wellness_daily (20261207020300) now carries them
--     from Garmin. The section 9 resting-HR/HRV flag over it is a follow-up;
--     until then the evidence lists it as not evaluable (see section 4).
--   * session load is split by side: v_strength_session_load reads no
--     endurance relation, v_endurance_session_load reads v_live_activities
--     (validate-db EB-19 names it), and only v_weekly_session_load and
--     v_training_gaps read both.
--   * delivery of asks: v_event_ask_today CHOOSES at most one ask a day;
--     push-alerts (or the native app) delivers it. Nothing delivers it yet.

-- 1. WHICH ACTIVITIES ARE RUNNING ---------------------------------------------
-- activities.sport is canonical since 20261207020100 (canonical_sport() at
-- ingest): run, trail_run, treadmill_run, track, walk, hike, strength, other.
create or replace function public.is_running_sport(p_sport text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(p_sport, '') in ('run', 'trail_run', 'treadmill_run', 'track')
$$;

-- Strength-like activities from a watch are NOT counted: the app's own log is
-- the strength record, and counting the watch's copy would double the load.
create or replace function public.is_strength_activity_sport(p_sport text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(p_sport, '') = 'strength'
$$;

-- 2. SESSION LOAD, ONE VIEW PER SIDE ------------------------------------------
--
-- Endurance is never a dependency of strength (AGENTS.md, validate-db EB-19),
-- so session load is TWO views, each reading only its own side, and the one
-- thing that puts them side by side (v_weekly_session_load) is a weekly
-- rollup that is not a strength view.
--
-- load_au = RPE x minutes when BOTH are known; an unrated session has load_au
-- NULL, never 0: unrated is not easy. rpe_recorded_at is part of the
-- measurement (validity depends on ~30 min post), so it rides along; a lift's
-- is when its session_rpe was last set. duration_over_4h marks a lift whose
-- clock was probably left running (an overnight sweep closing it, say):
-- reported and counted, never corrected.

-- One row per finished lift (a session with at least one live set). Reads
-- sessions and v_live_sets only.
create or replace view v_strength_session_load with (security_invoker = true) as
select s.user_id,
       'strength'::text                                     as modality,
       'session'::text                                      as source,
       s.id                                                 as source_id,
       (s.started_at at time zone app_tz(s.user_id))::date  as local_date,
       round((extract(epoch from (s.ended_at - s.started_at)) / 60.0)::numeric, 1) as duration_min,
       s.session_rpe                                        as rpe,
       s.session_rpe_updated_at                             as rpe_recorded_at,
       case when s.session_rpe is null then null
            else round((s.session_rpe * extract(epoch from (s.ended_at - s.started_at)) / 60.0)::numeric, 0)
       end                                                  as load_au,
       (s.ended_at - s.started_at > interval '4 hours')     as duration_over_4h
  from sessions s
 where s.ended_at is not null
   and s.discarded_at is null
   and exists (select 1 from v_live_sets ls where ls.session_id = s.id and ls.user_id = s.user_id);

comment on view v_strength_session_load is
  'Session RPE x minutes per finished lift. Strength tables only: it never reads an '
  'endurance table. load_au NULL when the RPE is missing: unrated is not easy.';

-- One row per live non-strength activity. Strength-like watch activities are
-- excluded: the app's own log is the strength record. This is an ENDURANCE
-- view (EB-19 allowlist).
create or replace view v_endurance_session_load with (security_invoker = true) as
select a.user_id,
       case when public.is_running_sport(a.sport) then 'running' else 'other' end as modality,
       'activity'::text                                     as source,
       a.id                                                 as source_id,
       (a.started_at at time zone app_tz(a.user_id))::date  as local_date,
       round((coalesce(a.moving_s, a.elapsed_s) / 60.0)::numeric, 1) as duration_min,
       a.perceived_rpe                                      as rpe,
       a.rpe_recorded_at                                    as rpe_recorded_at,
       case when a.perceived_rpe is null then null
            else round((a.perceived_rpe * coalesce(a.moving_s, a.elapsed_s) / 60.0)::numeric, 0)
       end                                                  as load_au,
       false                                                as duration_over_4h
  from v_live_activities a
 where not public.is_strength_activity_sport(a.sport);

comment on view v_endurance_session_load is
  'Session RPE x minutes per live activity (strength-like watch activities excluded: the '
  'app log is the strength record). An endurance view: strength views never read it.';

-- Per week and side: counts beside every sum. rated_sessions is how many rows
-- the load sum stands on; load_au is NULL when none was rated. over_4h_sessions
-- is how many of the sessions ran past four hours (a clock left running), so a
-- reader can discount a long-session load it would otherwise trust.
create or replace view v_weekly_session_load with (security_invoker = true) as
with l as (
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h
    from v_strength_session_load
  union all
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h
    from v_endurance_session_load
)
select l.user_id,
       date_trunc('week', l.local_date)::date as week_start,
       l.modality,
       count(*)::int                           as sessions,
       count(l.rpe)::int                       as rated_sessions,
       sum(l.load_au)                          as load_au,
       sum(l.duration_min)                     as duration_min,
       (count(*) filter (where l.duration_over_4h))::int as over_4h_sessions
  from l
 group by l.user_id, date_trunc('week', l.local_date)::date, l.modality;

comment on view v_weekly_session_load is
  'Weekly session load per side. rated_sessions is the count the load_au sum rests on; '
  'NULL load_au means nothing was rated, not a rest week. over_4h_sessions counts lifts '
  'whose clock ran past four hours.';

-- 3. GAPS, PER SIDE -----------------------------------------------------------
--
-- What the LOG shows stopped, per side, as of the athlete's today: the last
-- day a lift was finished, the last day a run was logged, and the spec's
-- detraining band each gap falls in (section 7: up to 7, 8-14, 15-28, over
-- 28 days). logged_gap describes the log only. Why it stopped (illness,
-- injury, travel) is the athlete's to say, in a confirmed disruption.
-- Never trained on a side: NULL, not a gap.
create or replace view v_training_gaps with (security_invoker = true) as
with users as (
  select user_id from v_strength_session_load
  union
  select user_id from v_endurance_session_load
), last_by_side as (
  select u.user_id,
         (now() at time zone app_tz(u.user_id))::date as today,
         (select max(l.local_date) from v_strength_session_load l
           where l.user_id = u.user_id) as last_lift_on,
         (select max(l.local_date) from v_endurance_session_load l
           where l.user_id = u.user_id and l.modality = 'running') as last_run_on
    from users u
), days as (
  select b.*,
         (b.today - b.last_lift_on)::int as days_since_lift,
         (b.today - b.last_run_on)::int  as days_since_run
    from last_by_side b
)
select d.user_id, d.today, d.last_lift_on, d.days_since_lift,
       case when d.days_since_lift is null then null
            when d.days_since_lift <= 7 then 'up_to_7'
            when d.days_since_lift <= 14 then '8_14'
            when d.days_since_lift <= 28 then '15_28'
            else 'over_28' end as strength_band,
       d.last_run_on, d.days_since_run,
       case when d.days_since_run is null then null
            when d.days_since_run <= 7 then 'up_to_7'
            when d.days_since_run <= 14 then '8_14'
            when d.days_since_run <= 28 then '15_28'
            else 'over_28' end as running_band,
       case
         when d.days_since_run > 7 and d.days_since_lift > 7 then 'total_inactivity'
         when d.days_since_run > 7 and d.days_since_lift <= 7 then 'running_gap'
         when d.days_since_lift > 7 and d.days_since_run <= 7 then 'lifting_gap'
         when d.days_since_run is null and d.days_since_lift > 7 then 'lifting_gap'
         when d.days_since_lift is null and d.days_since_run > 7 then 'running_gap'
         else 'none'
       end as logged_gap
  from days d;

comment on view v_training_gaps is
  'Days since the last finished lift and the last logged run, with the spec section 7 '
  'detraining band per side. logged_gap describes the log, not the reason; the reason is '
  'a confirmed disruption.';

-- 4. WELLBEING SIGNALS, ITEM BY ITEM -----------------------------------------
--
-- The check-in is the one subjective capture (20260916000000): energy 1-5 and
-- tags, any number a day, every field optional. Energy has a daily rhythm, so
-- it is only ever compared within its time-of-day bucket (v_checkins_local):
-- each bucket is its own item, never averaged with another.
--
-- One row per athlete per energy bucket:
--   recent    the last 7 local days (today included): mean and count;
--   baseline  the 8th to 63rd day back: mean, sample SD and count;
--   history_days  days since energy was FIRST given in that bucket.
-- lower is NULL (not evaluable) unless the bucket has 6 weeks of history
-- (spec section 9: "it needs at least 6 weeks of data"), at least 3 recent
-- answers, 14 baseline answers and a non-zero SD; then it says whether the
-- recent mean is below the athlete's own baseline by more than 0.5 SD. A
-- check-in without energy is simply absent: it moves no mean, counts nowhere,
-- and is never read as fine.
--
-- The section 9 flag ("a 7-day HRV or resting-HR mean beyond 0.5 x own SD,
-- AND a worse subjective signal") needs resting HR or HRV. wellness_daily (20261207020300) now holds them
-- from Garmin; the flag over it, beside this view, is a follow-up. Until then
-- the evidence says "not evaluable" and why.
create or replace view v_wellbeing_signals with (security_invoker = true) as
with answered as (
  select l.user_id, l.local_date, 'energy_' || l.bucket as item, l.energy::numeric as value
    from v_checkins_local l
   where l.energy is not null
), today as (
  -- app_tz() once per user, not once per check-in (view-perf, ST-82).
  select u.user_id, (now() at time zone app_tz(u.user_id))::date as today
    from (select distinct user_id from answered) u
), dated as (
  select a.user_id, a.local_date, a.item, a.value, t.today
    from answered a join today t on t.user_id = a.user_id
), agg as (
  select d.user_id, d.item, max(d.today) as today,
         avg(d.value) filter (where d.local_date between d.today - 6 and d.today) as recent_mean,
         count(*) filter (where d.local_date between d.today - 6 and d.today)::int as recent_n,
         avg(d.value) filter (where d.local_date between d.today - 62 and d.today - 7) as baseline_mean,
         stddev_samp(d.value) filter (where d.local_date between d.today - 62 and d.today - 7) as baseline_sd,
         count(*) filter (where d.local_date between d.today - 62 and d.today - 7)::int as baseline_n,
         (max(d.today) - min(d.local_date))::int as history_days
    from dated d
   where d.local_date <= d.today
   group by d.user_id, d.item
)
select a.user_id, a.item, a.today,
       round(a.recent_mean, 2)   as recent_mean, a.recent_n,
       round(a.baseline_mean, 2) as baseline_mean,
       round(a.baseline_sd, 2)   as baseline_sd, a.baseline_n,
       a.history_days,
       (a.history_days >= 42 and a.recent_n >= 3 and a.baseline_n >= 14
        and coalesce(a.baseline_sd, 0) > 0) as evaluable,
       case when a.history_days >= 42 and a.recent_n >= 3 and a.baseline_n >= 14
                 and coalesce(a.baseline_sd, 0) > 0
            then a.baseline_mean - a.recent_mean > 0.5 * a.baseline_sd
       end as lower
  from agg a;

comment on view v_wellbeing_signals is
  'Check-in energy per time-of-day bucket (never across buckets): 7-day mean and count '
  'against the athlete''s own 8-63 day baseline. lower is NULL (not evaluable) under 6 '
  'weeks of history, 3 recent or 14 baseline answers. No composite score.';

-- Check-in tags as counts: the last 7 days and the 8 weeks before. Counts
-- only; a tag nobody used has no row, and no tag is ever scored.
create or replace view v_checkin_tag_counts with (security_invoker = true) as
with tagged as (
  select l.user_id, t.tag, l.local_date, (now() at time zone app_tz(l.user_id))::date as today
    from v_checkins_local l
    cross join lateral unnest(l.tags) as t(tag)
)
select g.user_id, g.tag, max(g.today) as today,
       count(*) filter (where g.local_date between g.today - 6 and g.today)::int as last_7d,
       count(*) filter (where g.local_date between g.today - 62 and g.today - 7)::int as prior_8w
  from tagged g
 where g.local_date <= g.today
 group by g.user_id, g.tag;

comment on view v_checkin_tag_counts is
  'How often each check-in tag was used in the last 7 days and the 8 weeks before. '
  'Counts, never a score.';

-- 5. AT MOST ONE EVENT-DRIVEN ASK A DAY ---------------------------------------
--
-- Spec section 9: "at most one event-driven ask a day ... a skipped ask is
-- recorded ... never a repeated prompt". One-tap session RPE is OFFERED, not
-- pushed, so it is not an event-driven ask and does not count.
--
-- This view CHOOSES. It returns at most one row per athlete, and none at all
-- once any event-driven ask was scheduled for their today (answered, skipped
-- or ignored). Candidates, most urgent first:
--   1. next_morning_pain: a during/post pain check was captured yesterday,
--      and no next-morning check has been captured since.
--   2. ostrc_weekly: a confirmed episode is open and has had no report in
--      the last 7 days, and no OSTRC ask in the last 6.
-- red_flag (pain words in chat or a check-in) and stage_check (a return-to
-- phase stage due) are armed by the extraction pass and by return-to phases,
-- which do not exist yet; their kinds are accepted so their asks and skips
-- can be recorded from day one.
create or replace view v_event_ask_today with (security_invoker = true) as
with people as (
  select u.user_id, (now() at time zone app_tz(u.user_id))::date as today
    from (select user_id from pain_checks
          union select user_id from symptom_episodes) u
), not_yet_asked as (
  select p.*
    from people p
   where not exists (
     select 1 from report_prompts rp
      where rp.user_id = p.user_id
        and rp.kind in ('ostrc_weekly', 'next_morning_pain', 'followup', 'red_flag', 'stage_check')
        and (rp.scheduled_for at time zone app_tz(p.user_id))::date = p.today)
), candidates as (
  select n.user_id, n.today, 'next_morning_pain'::text as kind, 1 as priority,
         pc.episode_id, pc.id as because_of_pain_check_id
    from not_yet_asked n
    -- The latest of yesterday's pain checks still without an answer: a
    -- next-morning check for the same episode captured AFTER it. Filtered
    -- before the limit, so an answered later check never hides an unanswered
    -- earlier one; compared by time, so this morning's answer to an older
    -- check does not cover a newer one.
    join lateral (
      select c.id, c.episode_id
        from pain_checks c
       where c.user_id = n.user_id
         and c.phase in ('during', 'post')
         and (c.captured_at at time zone app_tz(n.user_id))::date = n.today - 1
         and not exists (
           select 1 from pain_checks m
            where m.user_id = c.user_id and m.phase = 'next_morning'
              and m.captured_at > c.captured_at
              and (m.episode_id is not distinct from c.episode_id))
       order by c.captured_at desc
       limit 1) pc on true
  union all
  select n.user_id, n.today, 'ostrc_weekly', 2, e.id, null::uuid
    from not_yet_asked n
    join symptom_episodes e
      on e.user_id = n.user_id and e.closed_on is null
     and e.confirmed_at is not null and e.dismissed_at is null
   where not exists (
     select 1 from symptom_reports sr
      where sr.episode_id = e.id and sr.user_id = n.user_id and sr.recall_end > n.today - 7)
     and not exists (
     select 1 from report_prompts rp
      where rp.user_id = n.user_id and rp.kind = 'ostrc_weekly'
        and (rp.scheduled_for at time zone app_tz(n.user_id))::date > n.today - 6)
)
select distinct on (c.user_id) c.user_id, c.today, c.kind, c.episode_id, c.because_of_pain_check_id
  from candidates c
 order by c.user_id, c.priority, c.episode_id;

comment on view v_event_ask_today is
  'The ONE event-driven ask for the athlete''s today, or no row. None once any '
  'event-driven ask was scheduled today. Session RPE is offered, not asked, and is not '
  'counted. Delivery is push-alerts'' or the native app''s (not wired yet).';
