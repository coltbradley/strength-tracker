-- Weekly continuity (ST-110). Branch: feat/week-annotations-debriefs.
--
-- The 2026-12-06 feedback: consistency had to be worked out by hand. This is
-- the combined read: per local ISO week, how many strength sessions and how
-- many runs, the athlete's own weekly minimum, whether the week met it, the
-- streak of weeks meeting it, the reason a week fell short (a confirmed,
-- backdatable disruption), and a week-over-week ramp warning (the novice +30%
-- rule, Nielsen 2014).
--
-- COUNTS, NEVER A RATIO (AGENTS.md, weekly summary; validate-db ST-77). There
-- is no done/planned or met/total column here and there must never be one: a
-- percentage renders a short week as failure. The ramp compares a measurement
-- with last week's (a change in kilometres and seconds, plus a yes/no flag),
-- not a plan with what was done.
--
-- Strength and running are equals: one row per week with both counts side by
-- side, each with its own optional minimum. A strength session is a finished
-- app session (sessions.ended_at, not discarded), as v_weekly_summary counts
-- it. A run is a counted activity (v_live_activities) of a running sport;
-- walks and hikes are counted beside it, not inside it.
--
-- Nothing is forced: the minimum is optional per modality, a week with no
-- minimum is simply a week, and a reason is never asked for, only accepted.

-- 1. WEEKLY MINIMUMS ----------------------------------------------------------
--
-- The athlete's own floor, per modality, as of a week. Append-only history: a
-- change is a new row from a week onward, so past weeks keep the minimum that
-- applied to them. Both columns null means "no minimum from this week".
-- Written only by the athlete's own session: a coach never sets the floor an
-- athlete is judged against.
create table weekly_minimums (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null default auth.uid() references auth.users (id) on delete cascade,
  -- The Monday of the first week this applies to (normalized on insert;
  -- omitted means this local week).
  effective_from date not null,
  min_lifts      int constraint weekly_minimums_lifts check (min_lifts is null or min_lifts between 1 and 14),
  min_runs       int constraint weekly_minimums_runs check (min_runs is null or min_runs between 1 and 14),
  created_at     timestamptz not null default now()
);

comment on table weekly_minimums is
  'The athlete''s own weekly floor of strength sessions and runs, as of a week. '
  'Append-only; a change is a new row. Both null = no minimum. Written only by '
  'the athlete (never the coach). The earliest row also covers the weeks before it.';

create index idx_weekly_minimums_user on weekly_minimums (user_id, effective_from desc);

create or replace function guard_weekly_minimum()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    raise exception 'a weekly minimum is history; set a new one from a week onward'
      using errcode = '23514';
  end if;
  if auth.uid() is null or auth.uid() <> new.user_id then
    raise exception 'only the athlete sets their weekly minimum'
      using errcode = '42501',
            hint = 'The coach may suggest one in conversation; setting it is the athlete''s own act.';
  end if;
  new.effective_from := date_trunc('week',
    coalesce(new.effective_from, (now() at time zone app_tz(new.user_id))::date)::timestamp)::date;
  return new;
end;
$$;

revoke all on function guard_weekly_minimum() from public, anon, authenticated;

create trigger weekly_minimums_guard
  before insert or update on weekly_minimums
  for each row execute function guard_weekly_minimum();

alter table weekly_minimums enable row level security;
create policy weekly_minimums_select on weekly_minimums
  for select to authenticated using (user_id = (select auth.uid()));
create policy weekly_minimums_insert on weekly_minimums
  for insert to authenticated with check (user_id = (select auth.uid()));

-- 2. THE WEEKLY READ ----------------------------------------------------------
--
-- One row per local ISO week (app_tz of the owner), from the athlete's first
-- session, run or minimum to the current week, INCLUDING empty weeks: a week
-- with nothing in it is exactly the week this view exists to show.
--
-- Status of a week, in order:
--   no minimum     neither min_lifts nor min_runs is in force; no streak.
--   met            every minimum in force is reached (the current week can be
--                  met early).
--   in progress    the current week, not met yet. Neither counts nor breaks.
--   excused        below minimum, and a CONFIRMED disruption overlaps the week
--                  (the one-tap reason). Pauses the streak: neither counts nor
--                  breaks it. Coach-proposed disruptions do not excuse a week
--                  until the athlete confirms them.
--   below minimum  short, with no reason given. Breaks the streak.
--
-- streak_weeks: met weeks in a row ending at this week, with excused and
-- in-progress weeks passing through. 0 on a week that broke it; null when no
-- minimum is in force.
--
-- Ramp (running only): this week's run distance and run time against last
-- week's. The warning fires above +30% when last week had some. The distance
-- warning is NULL (unknown) when a run in either week has no distance: a run
-- with no distance is not a zero-kilometre run. For the same reason
-- run_distance_m itself is NULL for such a week (runs_with_distance says how
-- many runs did carry one), and so is any change measured against it. Time is
-- always measured (moving time, else elapsed).
create or replace view v_weekly_continuity with (security_invoker = true) as
with lifts as (
  select s.user_id,
         date_trunc('week', s.started_at at time zone app_tz(s.user_id))::date as week_start,
         count(*)::int as lifts
    from sessions s
   where s.discarded_at is null
     and s.ended_at is not null
   group by s.user_id, date_trunc('week', s.started_at at time zone app_tz(s.user_id))::date
), feet as (
  select a.user_id,
         date_trunc('week', a.started_at at time zone app_tz(a.user_id))::date as week_start,
         count(*) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))::int as runs,
         count(*) filter (where a.sport in ('walk', 'hike'))::int as walks_hikes,
         count(a.distance_m) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))::int
           as runs_with_distance,
         -- A week's run distance is a total only when every run in it has one:
         -- 8 km plus a run of unknown length is not an 8 km week. NULL = unknown.
         case when count(a.distance_m) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))
                 = count(*) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))
              then sum(a.distance_m) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))
         end as run_distance_m,
         sum(coalesce(a.moving_s, a.elapsed_s)) filter (where a.sport in ('run', 'trail_run', 'treadmill_run', 'track'))::int
           as run_moving_s
    from v_live_activities a
   where a.sport in ('run', 'trail_run', 'treadmill_run', 'track', 'walk', 'hike')
   group by a.user_id, date_trunc('week', a.started_at at time zone app_tz(a.user_id))::date
), firsts as (
  select x.user_id, min(x.week_start) as first_week
    from (
      select user_id, week_start from lifts
      union all
      select user_id, week_start from feet
      union all
      select user_id, effective_from from weekly_minimums
    ) x
   group by x.user_id
), weeks as (
  select f.user_id, g.week::date as week_start,
         (g.week::date = date_trunc('week', now() at time zone app_tz(f.user_id))::date) as in_progress
    from firsts f
   cross join lateral generate_series(
           least(f.first_week, date_trunc('week', now() at time zone app_tz(f.user_id))::date)::timestamp,
           date_trunc('week', now() at time zone app_tz(f.user_id)),
           interval '1 week') as g(week)
), counted as (
  select w.user_id, w.week_start, w.in_progress,
         coalesce(l.lifts, 0) as lifts,
         coalesce(r.runs, 0) as runs,
         coalesce(r.walks_hikes, 0) as walks_hikes,
         r.run_distance_m,
         coalesce(r.runs_with_distance, 0) as runs_with_distance,
         coalesce(r.run_moving_s, 0) as run_moving_s,
         m.min_lifts, m.min_runs,
         d.kinds as disruption_kinds
    from weeks w
    left join lifts l on l.user_id = w.user_id and l.week_start = w.week_start
    left join feet r on r.user_id = w.user_id and r.week_start = w.week_start
    left join lateral (
      select wm.min_lifts, wm.min_runs
        from weekly_minimums wm
       where wm.user_id = w.user_id
       order by (wm.effective_from <= w.week_start) desc,
                case when wm.effective_from <= w.week_start then wm.effective_from end desc nulls last,
                wm.effective_from asc,
                wm.created_at desc
       limit 1
    ) m on true
    left join lateral (
      select array_agg(distinct vd.kind order by vd.kind) as kinds
        from v_disruptions vd
       where vd.user_id = w.user_id
         and vd.starts_on <= w.week_start + 6
         and (vd.ends_on is null or vd.ends_on >= w.week_start)
    ) d on true
), judged as (
  select c.*,
         (c.min_lifts is not null or c.min_runs is not null) as has_minimum,
         ((c.min_lifts is not null or c.min_runs is not null)
          and (c.min_lifts is null or c.lifts >= c.min_lifts)
          and (c.min_runs is null or c.runs >= c.min_runs)) as met
    from counted c
), statused as (
  select j.*,
         case
           when not j.has_minimum then 'no_minimum'
           when j.met then 'met'
           when j.in_progress then 'in_progress'
           when j.disruption_kinds is not null then 'excused'
           else 'below_minimum'
         end as status,
         lag(j.runs) over w as prev_runs,
         lag(j.runs_with_distance) over w as prev_runs_with_distance,
         lag(j.run_distance_m) over w as prev_run_distance_m,
         lag(j.run_moving_s) over w as prev_run_moving_s
    from judged j
  window w as (partition by j.user_id order by j.week_start)
), grouped as (
  select s.*,
         sum(case when s.status in ('no_minimum', 'below_minimum') then 1 else 0 end)
           over (partition by s.user_id order by s.week_start) as streak_group
    from statused s
)
select g.user_id,
       g.week_start,
       g.week_start + 6 as week_end,
       g.in_progress,
       g.lifts,
       g.runs,
       g.walks_hikes,
       g.run_distance_m,
       g.runs_with_distance,
       g.run_moving_s,
       g.min_lifts,
       g.min_runs,
       g.status,
       g.disruption_kinds,
       case when g.has_minimum
            then (count(*) filter (where g.status = 'met')
                    over (partition by g.user_id, g.streak_group order by g.week_start))::int
       end as streak_weeks,
       g.prev_run_distance_m,
       g.prev_run_moving_s,
       (g.run_distance_m - g.prev_run_distance_m) as run_distance_change_m,
       (g.run_moving_s - g.prev_run_moving_s) as run_moving_change_s,
       case
         when g.runs > g.runs_with_distance or coalesce(g.prev_runs, 0) > coalesce(g.prev_runs_with_distance, 0) then null
         else coalesce(g.prev_run_distance_m, 0) > 0 and coalesce(g.run_distance_m, 0) > g.prev_run_distance_m * 1.3
       end as distance_ramp_warning,
       (coalesce(g.prev_run_moving_s, 0) > 0 and g.run_moving_s > g.prev_run_moving_s * 1.3) as time_ramp_warning
  from grouped g;

comment on view v_weekly_continuity is
  'Per local ISO week, empty weeks included: strength sessions and runs side by side '
  '(counts), the athlete''s minimum in force, status (no_minimum / met / in_progress / '
  'excused by a confirmed disruption / below_minimum), the streak of met weeks, and a '
  'week-over-week run ramp warning above +30% (distance NULL = unknown). Counts only, '
  'never a ratio.';
