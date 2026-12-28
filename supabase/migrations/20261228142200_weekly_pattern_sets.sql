-- Working sets a week by movement: push, pull, squat, hinge and the rest. The
-- Strength page draws push beside pull and squat beside hinge from it.
--
-- No rule of its own: a working set, its week and the athlete's time zone are
-- v_weekly_volume's, and what a lift trains is exercise_pattern(), the rule
-- v_primary_lifts already sorts by. Counts only, never a ratio of the two.
create view public.v_weekly_pattern_sets with (security_invoker = true) as
select v.user_id,
       v.week_start,
       public.exercise_pattern(e.name, e.primary_muscles, e.category) as pattern,
       sum(v.working_sets)::integer as working_sets
  from public.v_weekly_volume v
  join public.exercises e on e.id = v.exercise_id
 group by v.user_id, v.week_start, public.exercise_pattern(e.name, e.primary_muscles, e.category);

comment on view public.v_weekly_pattern_sets is
  'Working sets of 1 or more reps per week and movement pattern (exercise_pattern), from v_weekly_volume. '
  'A week without a set of a pattern has no row. Counts, never a ratio; holds are not in it.';

-- Restated where the old default privileges would have given more.
revoke all on public.v_weekly_pattern_sets from public, anon, authenticated, service_role;
grant select on public.v_weekly_pattern_sets to authenticated, service_role;
