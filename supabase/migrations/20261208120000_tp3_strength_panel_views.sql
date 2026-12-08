-- TP-3 (Linear ST-122): the Strength panel's reads. Branch
-- feat/tp3-strength-panel-views. Spec:
-- docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- section 3.5 ("The Strength panel"), section 8 (derived objects, strength
-- side) and section 10 question 6.
--
-- Three objects, nothing stored:
--
--   exercise_pattern(name, primary_muscles, category)
--       An IMMUTABLE function of its arguments only: which movement pattern a
--       library row is. squat, hinge, single_leg, calf, push, pull, carry,
--       core, other. Name first, then the library category, then the first
--       primary muscle. It reads no table and is never a column: a pattern is
--       a property of the exercise row, the same for every viewer, so it can
--       never become per-viewer state (section 10 Q6). If the name rules
--       misplace lifts, the answer is a seed-generator column on exercises,
--       not a per-user override. The cases it must keep are in
--       vectors/server/exercise_pattern.json.
--
--   v_primary_lifts
--       Up to four lifts, one per movement pattern, plus every pinned lift
--       (a goals row) in addition. One row per lift.
--         candidates  lifts with role = 'primary' in a prescription dated in
--                     the last 8 weeks (v_resolved_prescriptions, so a
--                     discarded day or program never counts; templates are
--                     dateless and never count). A lifter with no such
--                     prescription: the lifts trained in 1-8 rep working sets
--                     in the last 8 weeks ("most trained").
--         choice      one lift per pattern, the one with the most exposures
--                     (sessions with a working set of it in the last 8 weeks;
--                     for "most trained", sessions with a 1-8 rep working
--                     set), ties to the other count, then the id. Slots fill
--                     squat, hinge, single_leg, calf, then push and pull by
--                     exposure count. At most four. carry, core and other
--                     never take a slot.
--         pinned      a goals row puts the lift on the panel without a slot.
--         chart       'e1rm' when the lift has 1-8 rep sets with load in the
--                     last 8 weeks; 'fixed_load' when it was trained in the
--                     window but never so (kept submax, timed, bodyweight or
--                     high-rep); with nothing in the window, whichever its
--                     history holds; 'no_data' when it holds neither. A
--                     fixed-load lift names the benchmark series to draw
--                     (fixed_kind, fixed_load_kg): the kind and load with the
--                     most sessions, recent first, from
--                     v_strength_benchmark_points, so the panel and the
--                     benchmark views classify a set the same way.
--
--   v_primary_lift_trend
--       For each 'e1rm' panel lift, one row per local week with an e1RM set:
--       the week's best e1RM (v_e1rm), the set and session counts behind it,
--       rep PRs (a set with more reps than every earlier e1RM set of the lift
--       at the same load; the first set at a load is never a PR), a 3-point
--       rolling median over the weekly bests, and a +-5% band around it.
--       status compares the median with the median as of 4 weeks earlier
--       (the newest week at least 28 days before): inside +-5% of it is
--       'steady', above 'up', below 'down'. Both medians must be full
--       3-point medians, otherwise 'not_enough_data', spelled out, never a
--       blank. is_latest marks each lift's newest week (the Today line and
--       the coach state read that row).
--       The +-5% band is 1RM test-retest CV (median 4.2%, Grgic 2020,
--       STRONG); it is not a placeholder (spec section 3.5).
--
-- Rules kept (AGENTS.md, docs/rules/database.md, docs/rules/record.md):
--   * security_invoker on both views; the function is invoker, reads no
--     table, and no SECURITY DEFINER is added.
--   * Set-derived reads go through v_live_sets and v_e1rm (itself over
--     v_live_sets): voids and discarded sessions are excluded, never sets.
--   * Nothing reads rpe: a rating is never required and its nulls are never
--     averaged. tracking is not filtered: done ticks and timed sets are
--     reps 0, outside v_e1rm by its own filters, and a timed lift is a
--     fixed-load (hold_time) lift.
--   * Counts beside every value; no ratio, no percentage, no score.
--   * Strength side only: no endurance relation is read (EB-19).
--   * Exercise visibility: an exercise counts only if the caller may see it,
--     and, independent of the caller, only if it is public or owned by the
--     row's user (exercise_owners). So the service role (MCP, RLS bypassed)
--     never shows a lifter another user's private custom exercise, even if a
--     row points at one.
--   * The user_id filter reaches v_live_sets on the service path: every
--     window partitions by user_id (on the columns it outputs) and every CTE
--     is read once (20261207053000's lesson); app_tz runs once per lift, not
--     per set. scripts/view-perf.mjs, ~28,000 sets for the lifter, PGlite:
--     v_primary_lifts ~25 ms and v_primary_lift_trend ~70-90 ms through RLS
--     and as the service role, inside the 500 ms default.

create or replace function exercise_pattern(p_name text, p_primary_muscles text[], p_category text)
returns text
language sql
immutable
parallel safe
set search_path = public, pg_temp
as $$
  with x as (
    select lower(coalesce(p_name, '')) as n,
           lower(coalesce(p_category, '')) as c,
           lower(coalesce(p_primary_muscles[1], '')) as m
  )
  select case
    -- Not strength patterns: stretches, cardio, plyometrics (their measure is
    -- the hop-test benchmark), jumps, and hip/psoas isolation.
    when x.c in ('stretching', 'cardio', 'plyometrics') then 'other'
    when x.n ~ '\y(jump(s|ing)?|hops?|hopping|bounds?|bounding)\y' then 'other'
    when x.n ~ '\y(hip (adductions?|abductions?|flexions?)|psoas)\y' then 'other'
    -- Loaded locomotion.
    when x.n ~ ('\y(carry|carries|farmers?|farmer''s|suitcase|yoke|waiters?|waiter''s'
                '|sled (push(es)?|pulls?|drags?)|(backward|forward) drags?|conan''s)\y') then 'carry'
    -- Before calf: "Calf-Machine Shoulder Shrug" is a shrug.
    when x.n ~ '\yshrugs?\y' then 'pull'
    when x.n ~ '\y(calf|calves|heel raises?|toe raises?|tib(ialis)? (bar )?raises?)\y' then 'calf'
    when x.n ~ '\y(turkish )?get[- ]?ups?\y' then 'core'
    -- One-leg work before core and squat: "Step-up with Knee Raise",
    -- "Bulgarian Split Squat", "Single Leg Romanian Deadlift".
    when x.n ~ ('\y((single|one|1)[- ]?leg(ged)?|split squats?|lunges?|step[- ]?ups?|step[- ]?downs?'
                '|bulgarian|pistols?|(skater|shrimp|cossack) squats?)\y') then 'single_leg'
    when x.n ~ ('\y(planks?|crunch(es)?|sit[- ]?ups?|situps?|curl[- ]ups?|ab (wheel|roller|rollouts?)|rollouts?'
                '|pallof|dead ?bugs?|bird ?dogs?|hollow|leg raises?|knee raises?|russian twists?'
                '|wood ?chop(per)?s?|side bridges?|side bends?|anti[- ]rotation|copenhagen|v[- ]ups?'
                '|jackknife|l[- ]sits?|flutter kicks?|obliques?|pull[- ]ins?|windmills?|toes[- ]to[- ]bar)\y') then 'core'
    -- Olympic lifts: the pull from the floor is a hinge, a jerk is a press.
    -- "Front Squat (Clean Grip)" is a squat.
    when x.n ~ '\y(cleans?|snatch(es)?)\y(?! grip)' then 'hinge'
    when x.n ~ '\yjerks?\y' then 'push'
    when x.n ~ '\y(squats?|leg press(es)?|leg extensions?|wall sits?|hack|reverse nordics?)\y' then 'squat'
    when x.n ~ ('\y(deadlifts?|dls?|rdls?|romanian|good ?mornings?|hip thrusts?|(glute|hip) bridges?|swings?'
                '|back extensions?|hyperextensions?|leg curls?|hamstring curls?|nordics?|glute[- ]ham'
                '|pull[- ]?throughs?|rack pulls?|hip hinges?|tire flips?|atlas stones?|(sandbag|keg) loads?)\y') then 'hinge'
    -- Rear-delt and rotator work pulls, though "fly" and "raise" read as push.
    when x.n ~ ('\y(reverse fl(y|ies|yes?)|rear[- ]delts?|rear laterals?|pull[- ]?aparts?|face pulls?'
                '|(external|internal) rotations?)\y') then 'pull'
    when x.n ~ ('\y(press(es)?|ohp|push[- ]?ups?|pushups?|dips?|fl(y|ies|yes?)|push[- ]?downs?|pushdowns?'
                '|skull ?crushers?|triceps?)\y') then 'push'
    when x.n ~ ('\y(rows?|rowing|pull[- ]?ups?|pullups?|chin[- ]?ups?|chinups?|pull[- ]?downs?|pulldowns?'
                '|curls?|pulls?|pullovers?|muscle[- ]ups?)\y') then 'pull'
    -- "Bench" alone is the press; after pull, so "Wrist Curl Over A Bench"
    -- stays a curl.
    when x.n ~ '\ybench\y' then 'push'
    -- No name rule: the first primary muscle.
    when x.m = 'quadriceps' then 'squat'
    when x.m in ('glutes', 'hamstrings', 'lower back') then 'hinge'
    when x.m = 'calves' then 'calf'
    when x.m = 'abdominals' then 'core'
    when x.m in ('chest', 'triceps', 'shoulders') then 'push'
    when x.m in ('lats', 'middle back', 'biceps', 'traps', 'forearms') then 'pull'
    else 'other'
  end
  from x
$$;

comment on function exercise_pattern(text, text[], text) is
  'Movement pattern of a library row from its name, primary muscles and '
  'category: squat, hinge, single_leg, calf, push, pull, carry, core or other. '
  'Immutable, arguments only; never a column and never per viewer. Cases: '
  'vectors/server/exercise_pattern.json.';

create view v_primary_lifts with (security_invoker = true) as
with stream as (
  -- One stream per lifter: primary prescriptions dated in the last 8 weeks
  -- (in the lifter's own calendar), pins, and the working sets of the last
  -- 8 weeks. Grouped once below, so each source is read once.
  select p.user_id, p.exercise_id, true as role_primary, false as pinned,
         null::uuid as session_id, false as low_rep, false as e1rm
    from v_resolved_prescriptions p
    join planned_workouts w on w.id = p.planned_workout_id
   where p.role = 'primary'
     -- A day either side of any zone first (cheap, indexable), so app_tz runs
     -- only for the days near the window, then the lifter's own calendar.
     and w.scheduled_date between current_date - 57 and current_date + 1
     and w.scheduled_date <= (now() at time zone app_tz(p.user_id))::date
     and w.scheduled_date > (now() at time zone app_tz(p.user_id))::date - 56
  union all
  select g.user_id, g.exercise_id, false, true, null::uuid, false, false
    from goals g
  union all
  -- A done tick (reps 0, no duration) trains nothing; a timed set does.
  select s.user_id, s.exercise_id, false, false, s.session_id,
         s.reps between 1 and 8,
         s.reps between 1 and 8 and s.load_kg > 0
    from v_live_sets s
   where s.set_type = 'working'
     and (s.reps > 0 or s.duration_seconds is not null)
     and s.performed_at > now() - interval '56 days'
), per_lift as (
  select st.user_id, st.exercise_id,
         bool_or(st.role_primary) as role_primary,
         bool_or(st.pinned) as pinned,
         count(distinct st.session_id)::integer as exposures,
         count(distinct st.session_id) filter (where st.low_rep)::integer as low_rep_exposures,
         count(*) filter (where st.e1rm)::integer as e1rm_sets
    from stream st
   group by st.user_id, st.exercise_id
), visible as (
  -- Visible to the caller (RLS on exercises) AND public or the row user's
  -- own custom exercise, whoever reads.
  select l.*, e.name as exercise_name,
         exercise_pattern(e.name, e.primary_muscles, e.category) as pattern,
         bool_or(l.role_primary) over (partition by l.user_id) as user_has_role
    from per_lift l
    join exercises e on e.id = l.exercise_id
   where e.source <> 'custom'
      or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = l.user_id)
), ranked as (
  select v.*,
         case when v.user_has_role then v.role_primary else v.low_rep_exposures > 0 end as candidate,
         case when v.user_has_role then v.exposures else v.low_rep_exposures end as rank_exposures,
         case when v.user_has_role then v.low_rep_exposures else v.exposures end as rank_tiebreak
    from visible v
), per_pattern as (
  select r.*,
         row_number() over (partition by r.user_id, r.pattern, r.candidate
                            order by r.rank_exposures desc, r.rank_tiebreak desc, r.exercise_id) as pattern_rank
    from ranked r
), eligible as (
  -- The best candidate of each slot-taking pattern.
  select p.*,
         p.candidate and p.pattern_rank = 1
           and p.pattern in ('squat', 'hinge', 'single_leg', 'calf', 'push', 'pull') as takes_slot
    from per_pattern p
), slotted as (
  select e.*,
         case when e.takes_slot
              then row_number() over (
                     partition by e.user_id, e.takes_slot
                     order by case e.pattern when 'squat' then 1 when 'hinge' then 2
                                             when 'single_leg' then 3 when 'calf' then 4 else 5 end,
                              e.rank_exposures desc, e.rank_tiebreak desc, e.pattern)
         end as slot_order
    from eligible e
), panel as (
  select s.user_id, s.exercise_id, s.exercise_name, s.pattern,
         case when s.slot_order <= 4 then s.slot_order::integer end as slot,
         case when s.slot_order <= 4 then case when s.user_has_role then 'role' else 'most_trained' end
              else 'pinned' end as source,
         s.pinned, s.exposures, s.low_rep_exposures, s.e1rm_sets
    from slotted s
   where s.slot_order <= 4 or s.pinned
)
select p.user_id,
       p.exercise_id,
       p.exercise_name,
       p.pattern,
       p.slot,
       p.source,
       p.pinned,
       p.exposures,
       p.low_rep_exposures,
       p.e1rm_sets,
       c.chart,
       fx.kind as fixed_kind,
       fx.load_kg as fixed_load_kg
  from panel p
  cross join lateral (
    select case
             when p.e1rm_sets > 0 then 'e1rm'
             when p.exposures > 0 then 'fixed_load'
             when exists (select 1 from v_e1rm v where v.user_id = p.user_id and v.exercise_id = p.exercise_id)
               then 'e1rm'
             when exists (select 1 from v_live_sets s
                           where s.user_id = p.user_id and s.exercise_id = p.exercise_id
                             and s.set_type = 'working' and (s.reps > 0 or s.duration_seconds is not null))
               then 'fixed_load'
             else 'no_data'
           end as chart
  ) c
  left join lateral (
    -- Only for a fixed-load lift: the chart test is a one-time filter here,
    -- so the benchmark points are never read for an e1RM lift.
    select b.kind, b.load_kg
      from v_strength_benchmark_points b
     where c.chart = 'fixed_load' and b.user_id = p.user_id and b.exercise_id = p.exercise_id
     group by b.kind, b.load_kg
     order by count(*) filter (where b.performed_at > now() - interval '56 days') desc,
              count(*) desc, max(b.performed_at) desc, b.kind, b.load_kg
     limit 1
  ) fx on true;

comment on view v_primary_lifts is
  'The Strength panel''s lifts: up to four, one per movement pattern '
  '(exercise_pattern), filled squat, hinge, single_leg, calf, then push and '
  'pull by exposures; candidates are role = primary prescriptions dated in '
  'the last 8 weeks, else lifts trained in 1-8 rep working sets in the last 8 '
  'weeks. Pinned lifts (goals) are added without a slot. exposures counts '
  'sessions with a working set in the last 8 weeks. chart is e1rm, '
  'fixed_load (with the benchmark kind and load to draw) or no_data. No rpe, '
  'no ratio; only exercises the row''s user may see.';

create view v_primary_lift_trend with (security_invoker = true) as
with lifts as (
  -- Grouped (one row per lift already) so the subquery is not flattened and
  -- app_tz runs once per lift, not once per set; a user_id filter still
  -- reaches it, user_id being a grouping column.
  select l.user_id, l.exercise_id, l.pattern, l.slot, l.pinned, app_tz(l.user_id) as tz
    from v_primary_lifts l
   where l.chart = 'e1rm'
   group by l.user_id, l.exercise_id, l.pattern, l.slot, l.pinned
), points as (
  -- user_id and exercise_id from v_e1rm, the window's own partition columns,
  -- so the caller's user_id filter passes the window (service path).
  select v.user_id, v.exercise_id, l.pattern, l.slot, l.pinned,
         date_trunc('week', v.performed_at at time zone l.tz)::date as week_start,
         v.session_id,
         v.e1rm_kg,
         -- A rep PR: more reps than every earlier e1RM set of this lift at
         -- the same load. Nothing earlier at the load: NULL, never a PR.
         v.reps > max(v.reps) over (partition by v.user_id, v.exercise_id, v.load_kg
                                    order by v.performed_at, v.set_id
                                    rows between unbounded preceding and 1 preceding) as rep_pr
    from lifts l
    join v_e1rm v on v.user_id = l.user_id and v.exercise_id = l.exercise_id
), weekly as (
  select pt.user_id, pt.exercise_id, pt.pattern, pt.slot, pt.pinned, pt.week_start,
         max(pt.e1rm_kg) as best_e1rm_kg,
         count(*)::integer as e1rm_sets,
         count(distinct pt.session_id)::integer as sessions,
         count(*) filter (where pt.rep_pr)::integer as rep_prs
    from points pt
   group by pt.user_id, pt.exercise_id, pt.pattern, pt.slot, pt.pinned, pt.week_start
), rolled as (
  select w.*,
         row_number() over s as n,
         lag(w.best_e1rm_kg, 1) over s as prev1,
         lag(w.best_e1rm_kg, 2) over s as prev2,
         row_number() over (partition by w.user_id, w.exercise_id order by w.week_start desc) = 1 as is_latest
    from weekly w
  window s as (partition by w.user_id, w.exercise_id order by w.week_start)
), medians as (
  select r.*,
         least(r.n, 3)::integer as median_points,
         case when r.n >= 3
                then greatest(least(r.best_e1rm_kg, r.prev1), least(greatest(r.best_e1rm_kg, r.prev1), r.prev2))
              when r.n = 2 then round((r.best_e1rm_kg + r.prev1) / 2, 1)
              else r.best_e1rm_kg
         end as median_e1rm_kg
    from rolled r
), compared as (
  -- The median as of 4 weeks earlier: the newest week at least 28 days
  -- before this one.
  select m.*,
         last_value(m.week_start) over c as compare_week_start,
         last_value(m.median_e1rm_kg) over c as compare_median_kg,
         last_value(m.median_points) over c as compare_points
    from medians m
  window c as (partition by m.user_id, m.exercise_id order by m.week_start
               range between unbounded preceding and interval '28 days' preceding)
)
select c.user_id,
       c.exercise_id,
       c.pattern,
       c.slot,
       c.pinned,
       c.week_start,
       c.best_e1rm_kg,
       c.e1rm_sets,
       c.sessions,
       c.rep_prs,
       c.median_e1rm_kg,
       c.median_points,
       round(c.median_e1rm_kg * 0.95, 1) as band_low_kg,
       round(c.median_e1rm_kg * 1.05, 1) as band_high_kg,
       c.compare_week_start,
       c.compare_median_kg,
       case
         when c.median_points < 3 or c.compare_points is distinct from 3 then 'not_enough_data'
         when c.median_e1rm_kg > c.compare_median_kg * 1.05 then 'up'
         when c.median_e1rm_kg < c.compare_median_kg * 0.95 then 'down'
         else 'steady'
       end as status,
       c.is_latest
  from compared c;

comment on view v_primary_lift_trend is
  'Weekly e1RM per e1rm-chart panel lift (v_primary_lifts): best e1RM from '
  'v_e1rm with its set and session counts, rep PRs, a 3-point rolling median '
  'with a +-5% band, and status vs the median as of 4 weeks earlier: steady '
  '(inside +-5%), up, down, or not_enough_data unless both are full 3-point '
  'medians. is_latest marks the newest week. Local weeks; no rpe; no ratio.';
