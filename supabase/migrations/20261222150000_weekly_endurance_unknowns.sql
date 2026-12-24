-- ST-179: v_weekly_endurance says what its sums leave out.
--
-- sum() skips NULLs, and a NULL distance, ascent or descent means UNKNOWN,
-- never zero (docs/rules/endurance-and-wellbeing.md, Activities). A week whose
-- run came from a gain-only file therefore showed a descent total that was
-- silently a floor. The native activity list prints "+ 1 unknown" beside such a
-- sum (frame G1), and only the server can count it: a client holds a page of
-- the list, not the whole week. A treadmill run has no elevation to know, so it
-- is not counted as an unknown one.
--
-- The same view with three columns appended (create or replace keeps grants and
-- every existing reader).
create or replace view v_weekly_endurance with (security_invoker = true) as
select
  user_id,
  (date_trunc('week', started_at at time zone app_tz(user_id)))::date as week_start,
  count(*)::int                as activities,
  sum(coalesce(moving_s, elapsed_s))::int as moving_s,
  sum(distance_m)              as distance_m,
  sum(ascent_m)                as ascent_m,
  sum(descent_m)               as descent_m,
  max(coalesce(moving_s, elapsed_s))::int as longest_moving_s,
  max(distance_m)              as longest_distance_m,
  count(*) filter (where sport in ('run','trail_run','treadmill_run','track'))::int as runs,
  (count(*) - count(distance_m))::int as activities_without_distance,
  (count(*) filter (where ascent_m is null and sport <> 'treadmill_run'))::int  as activities_without_ascent,
  (count(*) filter (where descent_m is null and sport <> 'treadmill_run'))::int as activities_without_descent
from v_live_activities
where sport in ('run','trail_run','treadmill_run','track','walk','hike')
group by user_id, (date_trunc('week', started_at at time zone app_tz(user_id)))::date;

comment on column v_weekly_endurance.activities_without_descent is
  'Activities in the week whose descent is unknown (treadmill runs excluded): '
  'when above 0, descent_m is a floor, not a total.';
