-- Guardrails engine, part 3: evaluation over the athlete's data (ST-97).
-- Branch: feat/guardrails-engine. Spec sections 6 (gates) and 7 (guardrails).
--
-- The pure rules (20261207060100) applied to what the athlete actually did.
-- Everything here is SECURITY INVOKER and STABLE, computes on read and stores
-- nothing; set-derived numbers read v_live_sets and run-derived ones read
-- v_live_activities, never the base tables (AGENTS.md, derived metrics).
--
-- OWNER SCOPING. Each function takes p_user and every row it reads is
-- filtered on it, because the MCP server calls these as the service role,
-- which bypasses RLS. A signed-in caller may only pass their own id
-- (guardrail_assert_caller). The ids stored inside JSON -- exercise_id and
-- event_id in plan_phases.exit_gates, event_id in training_plans.goals -- are
-- only shape-checked by the database (review of PR #49), so a lookup from one
-- is ALWAYS `id = <json id> and user_id = p_user`: another athlete's id
-- resolves to nothing, never to their row (validate-db proves it).
--
-- SEPARATION. Endurance never becomes a dependency of the strength half
-- (AGENTS.md): strength gates read only sets, sessions and pain; running
-- gates read activities. No strength write path calls into this file. Cycle
-- data and custom readiness items are read by nothing here.

-- 0. SMALL HELPERS ---------------------------------------------------------------

-- Running sports, raw or canonical. activities.sport is the source's raw
-- value on main ("Run", "TrailRun", "VirtualRun", ...); the canonical enum
-- (run, trail_run, treadmill_run, track) is matched too, so this survives the
-- Garmin foundation's mapping unchanged.
create or replace function public.is_run_sport(p_sport text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select lower(regexp_replace(coalesce(p_sport, ''), '[^A-Za-z]', '', 'g')) in (
    'run', 'running', 'trailrun', 'trailrunning', 'virtualrun', 'treadmillrun', 'treadmillrunning',
    'track', 'trackrun', 'trackrunning', 'indoorrun', 'indoorrunning', 'streetrun', 'ultrarun')
$$;

create or replace function public.guardrail_today(p_user uuid)
returns date
language sql
stable
set search_path = public, pg_temp
as $$
  select (now() at time zone app_tz(p_user))::date
$$;

-- An athlete's live runs, excluding any run that WAS a race or goal event
-- (spike_cap.exclude_events): the baseline and the cap ignore them.
create or replace function public.guardrail_runs(p_user uuid, p_from date, p_to date)
returns table (activity_id uuid, run_on date, km numeric, minutes numeric)
language sql
stable
set search_path = public, pg_temp
as $$
  select a.id, (a.started_at at time zone app_tz(p_user))::date,
         round(a.distance_m / 1000.0, 3), round(a.elapsed_s / 60.0, 1)
    from v_live_activities a
   where a.user_id = p_user
     and public.is_run_sport(a.sport)
     and (a.started_at at time zone app_tz(p_user))::date between p_from and p_to
     and not exists (select 1 from events e
                      where e.user_id = p_user and e.activity_id = a.id and e.discarded_at is null)
$$;

-- 1. THE 30-DAY BASELINE AND THE NEXT LONG RUN ALLOWED ---------------------------
create or replace function public.guardrail_run_baseline(p_user uuid, p_before date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_on date;
  v_days int;
  v_out jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_on := coalesce(p_before, public.guardrail_today(p_user));
  v_days := public.guardrail_param(p_user, 'spike_cap', 'window_days')::int;
  select jsonb_build_object(
           'window_from', v_on - v_days, 'window_to', v_on - 1,
           'runs', count(*), 'max_km', max(r.km), 'max_min', max(r.minutes))
    into v_out
    from public.guardrail_runs(p_user, v_on - v_days, v_on - 1) r;
  return v_out || jsonb_build_object(
    'next_allowed_km', public.gr_spike_cap_allowed((v_out ->> 'max_km')::numeric,
                         public.guardrail_param(p_user, 'spike_cap', 'ratio'),
                         public.guardrail_param(p_user, 'spike_cap.floor', 'km')),
    'next_allowed_min', public.gr_spike_cap_allowed((v_out ->> 'max_min')::numeric,
                         public.guardrail_param(p_user, 'spike_cap.duration', 'ratio'),
                         public.guardrail_param(p_user, 'spike_cap.floor', 'min')));
end
$$;

-- Novice status and the two-week volume comparison (Nielsen 2014).
create or replace function public.guardrail_novice_ramp(p_user uuid, p_on date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_on date;
  v_first date;
  v_weeks numeric;
  v_recent numeric;
  v_prev numeric;
  v_novice boolean;
begin
  perform public.guardrail_assert_caller(p_user);
  v_on := coalesce(p_on, public.guardrail_today(p_user));
  v_weeks := public.guardrail_param(p_user, 'novice_ramp.definition', 'history_weeks');
  select min((a.started_at at time zone app_tz(p_user))::date) into v_first
    from v_live_activities a where a.user_id = p_user and public.is_run_sport(a.sport);
  v_novice := v_first is not null and v_first > v_on - (v_weeks * 7)::int;
  select coalesce(sum(km) filter (where run_on > v_on - 14), 0),
         coalesce(sum(km) filter (where run_on <= v_on - 14), 0)
    into v_recent, v_prev
    from public.guardrail_runs(p_user, v_on - 27, v_on);
  return public.gr_novice_ramp(v_novice, v_prev, v_recent, public.guardrail_param(p_user, 'novice_ramp', 'pct'))
         || jsonb_build_object('is_novice', v_novice, 'first_run_on', v_first);
end
$$;

-- 2. SAFETY: red flags, illness, pain, REDs (precedence 1) ------------------------
--
-- A red flag is OPEN while its episode is open, or for 28 days when it names
-- no episode (CONVENTION: a flag with nothing to close it must not block for
-- ever, nor vanish the next day).
create or replace function public.guardrail_safety(p_user uuid, p_on date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_on date;
  v_verdicts jsonb := '[]'::jsonb;
  v_flag record;
  v_v jsonb;
  v_bone boolean := false;
  v_fever boolean;
  v_fever_days int;
  v_recent_fever_days int;
  v_illness_today boolean;
  v_rhr numeric;
  v_rhr_base numeric;
  v_run_nrs numeric;
  v_lift_nrs numeric;
  v_lift_worse boolean;
  v_reds text[] := '{}';
  v_lifting jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_on := coalesce(p_on, public.guardrail_today(p_user));

  for v_flag in
    select f.* from red_flags f
      left join symptom_episodes e on e.id = f.episode_id and e.user_id = p_user
     where f.user_id = p_user
       and ((f.episode_id is not null and e.id is not null and e.closed_on is null)
            or (f.episode_id is null and f.reported_at >= now() - interval '28 days'))
     order by f.reported_at desc
  loop
    v_v := public.gr_red_flags(v_flag.focal_bone_tenderness, v_flag.night_or_rest_pain,
             v_flag.pain_on_single_leg_hop, v_flag.pain_in_daily_activity, v_flag.pain_earlier_in_run)
           || jsonb_build_object('red_flag_id', v_flag.id, 'reported_at', v_flag.reported_at);
    if v_v ->> 'outcome' = 'refer' then v_bone := true; end if;
    if v_v ->> 'outcome' <> 'ok' then v_verdicts := v_verdicts || v_v; end if;
  end loop;

  -- Illness: an ongoing confirmed illness with fever days is a fever; a
  -- recent one with fever days owes easy days. A 'sick' check-in tag
  -- is not a fever, so it asks rather than stops.
  select bool_or(coalesce(d.fever_days, 0) > 0 and (d.ends_on is null or d.ends_on >= v_on)),
         max(d.fever_days) filter (where d.ends_on is null or d.ends_on >= v_on),
         max(d.fever_days) filter (where d.ends_on < v_on
                                     and d.ends_on >= v_on - (d.fever_days
                                         * public.guardrail_param(p_user, 'illness.fever', 'easy_days_per_fever_day'))::int)
    into v_fever, v_fever_days, v_recent_fever_days
    from disruptions d
   where d.user_id = p_user and d.kind = 'illness'
     and d.confirmed_at is not null and d.dismissed_at is null
     and d.starts_on <= v_on;
  -- A 'sick' check-in today is not a fever, so it asks rather than stops.
  -- The morning readiness panel (and its resting HR) was removed by
  -- 20260916000000_checkin_redesign; nothing records resting HR now, so the
  -- resting-HR flag is evaluated only by gr_illness when a caller has one.
  select coalesce(bool_or('sick' = any (c.tags)), false) into v_illness_today
    from v_checkins_local c where c.user_id = p_user and c.local_date = v_on;
  v_rhr := null;
  v_rhr_base := null;
  v_v := public.gr_illness(coalesce(v_fever, false), null, coalesce(v_fever_days, v_recent_fever_days),
           round(v_rhr - v_rhr_base, 1),
           public.guardrail_param(p_user, 'illness.resting_hr', 'bpm_above_baseline'),
           public.guardrail_param(p_user, 'illness.fever', 'easy_days_per_fever_day'));
  if v_v ->> 'outcome' <> 'ok' or coalesce(v_recent_fever_days, 0) > 0 then
    v_verdicts := v_verdicts || v_v;
  end if;
  if coalesce(v_illness_today, false) and not coalesce(v_fever, false) then
    v_verdicts := v_verdicts || public.gr_verdict('illness.fever', 'warn',
      'Illness ticked on this morning''s panel: ask about fever or chest symptoms, which mean no training.');
  end if;

  -- Pain in the last 14 days. Episode tissue is not recorded, so the stricter
  -- non-tendon threshold applies to running pain; nothing is inferred from a
  -- free-text body region.
  select max(p.nrs_0_10) into v_run_nrs
    from pain_checks p
   where p.user_id = p_user and p.session_id is null
     and p.captured_at >= now() - interval '14 days';
  v_v := public.gr_pain_running('other', v_run_nrs, null, null, v_bone,
           public.guardrail_param(p_user, 'pain.tendon', 'max_nrs'),
           public.guardrail_param(p_user, 'pain.other', 'max_nrs'));
  if v_v ->> 'outcome' not in ('ok', 'refer') then v_verdicts := v_verdicts || v_v; end if;

  select max(p.nrs_0_10) into v_lift_nrs
    from pain_checks p
   where p.user_id = p_user and p.session_id is not null and p.phase <> 'next_morning'
     and p.captured_at >= now() - interval '14 days';
  select bool_or(nm.nrs_0_10 > prior.nrs) into v_lift_worse
    from pain_checks nm
    cross join lateral (
      select max(p.nrs_0_10) as nrs from pain_checks p
       where p.user_id = p_user and p.phase <> 'next_morning'
         and p.captured_at between nm.captured_at - interval '36 hours' and nm.captured_at
         and (p.episode_id is not distinct from nm.episode_id)) prior
   where nm.user_id = p_user and nm.phase = 'next_morning'
     and nm.captured_at >= now() - interval '14 days';
  v_v := public.gr_pain_lifting(v_lift_nrs, null, v_lift_worse,
           public.guardrail_param(p_user, 'pain.lifting', 'max_nrs'));
  if v_v ->> 'outcome' <> 'ok' then
    v_verdicts := v_verdicts || v_v;
    v_lifting := v_v;
  end if;

  -- REDs: screen items the data can show. Recurrent bone stress: focal bone
  -- tenderness on two or more distinct episodes (or unattached flags) in two
  -- years. Nothing from cycle data or custom readiness items.
  if (select count(distinct coalesce(f.episode_id, f.id)) from red_flags f
       where f.user_id = p_user and f.focal_bone_tenderness
         and f.reported_at >= now() - interval '730 days') >= 2 then
    v_reds := v_reds || 'recurrent_bone_stress'::text;
  end if;
  v_v := public.gr_reds_screen(v_reds);
  if v_v ->> 'outcome' <> 'ok' then v_verdicts := v_verdicts || v_v; end if;

  return jsonb_build_object(
    'on', v_on,
    'blocks_running', exists (select 1 from jsonb_array_elements(v_verdicts) x
                               where x.value ->> 'outcome' in ('block', 'refer')
                                 and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever')),
    'blocks_training', exists (select 1 from jsonb_array_elements(v_verdicts) x
                                where x.value ->> 'outcome' = 'block' and x.value ->> 'rule' = 'illness.fever'),
    'refer', exists (select 1 from jsonb_array_elements(v_verdicts) x where x.value ->> 'outcome' = 'refer'),
    -- The pain.lifting verdict when it is not ok (null otherwise): a program
    -- check applies it to the lifting days it is about to schedule.
    'lifting', v_lifting,
    'verdicts', v_verdicts);
end
$$;

-- 3. GATE EVALUATION ----------------------------------------------------------------
--
-- One gate of one phase, for one athlete. Status:
--   pass           the count or measured change is there
--   not_met        measured, and short (a missing answer that "counts as not
--                  completed" lands here)
--   blocked        reported pain or an open red flag holds it
--   waiting        the data that decides it does not exist yet ("gate waits")
--   not_evaluable  the gate cannot be judged and is never failed for it
--                  (RPE missing on rpe_drop_at_load)
-- Every count is shown as "N of M", never a percentage (spec section 6).
create or replace function public.evaluate_gate(
  p_user uuid, p_gate jsonb, p_modality text, p_started_on date, p_on date, p_phase_id uuid default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_name text := p_gate ->> 'gate';
  v_n numeric;
  v_m numeric;
  v_a numeric;
  v_b numeric;
  v_from date;
  v_event record;
  v_ex text := p_gate ->> 'exercise_id';
  v_ratio numeric;
  v_floor numeric;
  v_max_reps int;
  v_win int;
  v_load numeric;
  v_reps int;
  v_before numeric[];
  v_in_asc numeric[];
  v_in_desc numeric[];
begin
  perform public.guardrail_assert_caller(p_user);
  case v_name
  when 'sessions_done' then
    v_m := (p_gate ->> 'count')::numeric;
    v_from := greatest(p_started_on, p_on - coalesce((p_gate ->> 'window_weeks')::int, 3) * 7 + 1);
    v_n := 0;
    if p_modality in ('strength', 'both') then
      v_n := v_n + (select count(*) from sessions s
                     where s.user_id = p_user and s.discarded_at is null and s.ended_at is not null
                       and (s.started_at at time zone app_tz(p_user))::date between v_from and p_on);
    end if;
    if p_modality in ('running', 'both') then
      v_n := v_n + (select count(*) from public.guardrail_runs(p_user, v_from, p_on));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('%s of %s sessions', v_n, v_m), 'done', v_n, 'of', v_m, 'since', v_from);

  when 'stage_completed' then
    if exists (select 1 from pain_checks p
                where p.user_id = p_user and p.nrs_0_10 > 3
                  and (p.captured_at at time zone app_tz(p_user))::date between p_started_on and p_on) then
      return jsonb_build_object('gate', v_name, 'status', 'blocked', 'shown', 'pain reported during the stage');
    end if;
    -- Nothing links a planned stage to the runs that did it, so no data can
    -- ever pass this gate. 'waiting' here would refuse every advance out of a
    -- c25k_stage phase for ever; not_evaluable is never a failure, and the
    -- athlete's confirmation of the advance is the stage confirmation.
    return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
      'shown', 'athlete confirms in app');

  when 'long_run_reached' then
    v_win := public.guardrail_param(p_user, 'spike_cap', 'window_days', p_phase_id)::int;
    v_ratio := public.guardrail_param(p_user, case when p_gate ? 'distance_km' then 'spike_cap' else 'spike_cap.duration' end, 'ratio', p_phase_id);
    v_floor := public.guardrail_param(p_user, 'spike_cap.floor', case when p_gate ? 'distance_km' then 'km' else 'min' end, p_phase_id);
    v_m := coalesce((p_gate ->> 'distance_km')::numeric, (p_gate ->> 'duration_min')::numeric);
    select max(case when p_gate ? 'distance_km' then r.km else r.minutes end)
             filter (where (case when p_gate ? 'distance_km' then r.km else r.minutes end)
                           <= public.gr_spike_cap_allowed(base.top, v_ratio, v_floor)),
           max(case when p_gate ? 'distance_km' then r.km else r.minutes end)
      into v_n, v_a
      from public.guardrail_runs(p_user, p_started_on, p_on) r
      cross join lateral (
        select max(case when p_gate ? 'distance_km' then b.km else b.minutes end) as top
          from public.guardrail_runs(p_user, r.run_on - v_win, r.run_on - 1) b) base;
    if coalesce(v_n, 0) >= v_m then
      return jsonb_build_object('gate', v_name, 'status', 'pass',
        'shown', format('longest %s %s of %s, within the spike cap', v_n, case when p_gate ? 'distance_km' then 'km' else 'min' end, v_m));
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'not_met',
      'shown', case when coalesce(v_a, 0) >= v_m
                    then format('reached %s only by a run over the spike cap; longest within it %s', v_m, coalesce(v_n, 0))
                    else format('longest %s of %s %s', coalesce(v_a, 0), v_m, case when p_gate ? 'distance_km' then 'km' else 'min' end) end);

  when 'no_reported_pain' then
    v_m := coalesce((p_gate ->> 'max_pain')::numeric, 3);
    v_from := p_on - coalesce((p_gate ->> 'days')::int, 14) + 1;
    select max(p.nrs_0_10) into v_n from pain_checks p
     where p.user_id = p_user and (p.captured_at at time zone app_tz(p_user))::date between v_from and p_on;
    if coalesce(v_n, 0) > v_m
       or exists (select 1 from pain_checks nm
                   where nm.user_id = p_user and nm.phase = 'next_morning'
                     and (nm.captured_at at time zone app_tz(p_user))::date between v_from and p_on
                     and nm.nrs_0_10 > (select max(p.nrs_0_10) from pain_checks p
                                         where p.user_id = p_user and p.phase <> 'next_morning'
                                           and p.episode_id is not distinct from nm.episode_id
                                           and p.captured_at between nm.captured_at - interval '36 hours' and nm.captured_at))
       or (public.guardrail_safety(p_user, p_on) ->> 'refer')::boolean then
      return jsonb_build_object('gate', v_name, 'status', 'blocked',
        'shown', format('pain above %s/10, worse next-morning pain, or an open red flag in the last %s days',
                        v_m, p_on - v_from + 1));
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass',
      'shown', case when v_n is null then 'no pain reported (not reported counts as not blocking)'
                    else format('highest reported %s/10', v_n) end);

  when 'retest_not_regressed' then
    -- No benchmark efforts are linked to a phase, so this can never pass on
    -- data; not_evaluable rather than a gate that blocks every advance.
    return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
      'shown', 'athlete confirms in app');

  when 'e1rm_gain' then
    v_max_reps := coalesce((p_gate ->> 'max_reps')::int, 8);
    v_m := coalesce((p_gate ->> 'min_gain_pct')::numeric, 5);
    -- Best e1RM per session, from this athlete's own sets of the exercise.
    -- Block start: the best of the last 3 sessions before the phase began; with
    -- no history before it, the best of the first 3 in the phase once there
    -- are 6 (so start and now are different sessions). Now: the best of the
    -- latest 3 in the phase.
    select array_agg(ps.best order by ps.at desc) filter (where not ps.in_phase),
           array_agg(ps.best order by ps.at asc) filter (where ps.in_phase),
           array_agg(ps.best order by ps.at desc) filter (where ps.in_phase)
      into v_before, v_in_asc, v_in_desc
      from (
        select min(s.performed_at) as at, max(s.e1rm_kg) as best,
               (min(s.performed_at) at time zone app_tz(p_user))::date >= p_started_on as in_phase
          from v_e1rm s
         where s.user_id = p_user and s.exercise_id = v_ex
           and s.reps <= v_max_reps
           and (s.performed_at at time zone app_tz(p_user))::date <= p_on
         group by s.session_id) ps;
    v_a := (select max(x) from unnest(v_before[1:3]) x);
    if v_a is null and coalesce(cardinality(v_in_asc), 0) >= 6 then
      v_a := (select max(x) from unnest(v_in_asc[1:3]) x);
    end if;
    v_b := (select max(x) from unnest(v_in_desc[1:3]) x);
    if v_a is null or v_b is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting',
        'shown', 'not enough sessions of this lift to compare best-of-3 at block start and now');
    end if;
    v_n := round((v_b / v_a - 1) * 100, 1);
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('best-of-3 e1RM %s to %s kg (%s%%; needs %s%%)', v_a, v_b, v_n, v_m),
      'start_kg', v_a, 'now_kg', v_b, 'gain_pct', v_n);

  when 'rep_pr_at_load' then
    v_load := (p_gate ->> 'load_kg')::numeric;
    select max(s.reps) filter (where (s.performed_at at time zone app_tz(p_user))::date < p_started_on),
           max(s.reps) filter (where (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on)
      into v_a, v_b
      from v_live_sets s
     where s.user_id = p_user and s.exercise_id = v_ex and abs(s.load_kg - v_load) <= 0.05 and s.reps is not null;
    if v_a is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', format('no set at %s kg before the block to beat', v_load));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when coalesce(v_b, 0) > v_a then 'pass' else 'not_met' end,
      'shown', format('%s reps at %s kg now; %s at block start', coalesce(v_b, 0), v_load, v_a));

  when 'rpe_drop_at_load' then
    v_load := (p_gate ->> 'load_kg')::numeric;
    v_reps := (p_gate ->> 'reps')::int;
    v_m := coalesce((p_gate ->> 'min_drop')::numeric, 1);
    select (array_agg(s.rpe order by s.performed_at desc) filter (where (s.performed_at at time zone app_tz(p_user))::date < p_started_on))[1],
           (array_agg(s.rpe order by s.performed_at desc) filter (where (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on))[1]
      into v_a, v_b
      from v_live_sets s
     where s.user_id = p_user and s.exercise_id = v_ex and abs(s.load_kg - v_load) <= 0.05
       and s.reps = v_reps and s.rpe is not null;
    if v_a is null or v_b is null then
      return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
        'shown', 'RPE missing at this load and reps: not evaluable, never failed');
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_a - v_b >= v_m then 'pass' else 'not_met' end,
      'shown', format('RPE %s at block start, %s now, at %s kg x %s (needs a drop of %s)', v_a, v_b, v_load, v_reps, v_m));

  when 'working_sets_done' then
    select count(*) into v_n from v_live_sets s
     where s.user_id = p_user and s.set_type = 'working'
       and (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on;
    if p_gate ? 'min_sets' then
      v_m := (p_gate ->> 'min_sets')::numeric;
    else
      -- Prescribed working sets on this phase's dated days up to today, and
      -- what was logged on them.
      select coalesce(sum(rx.sets), 0) into v_m
        from prescriptions rx
        join planned_workouts w on w.id = rx.planned_workout_id and w.user_id = p_user
        join programs pr on pr.id = w.program_id and pr.user_id = p_user
       where rx.user_id = p_user and pr.phase_id = p_phase_id and pr.discarded_at is null
         and w.discarded_at is null and coalesce(rx.set_type, 'working') = 'working'
         and w.scheduled_date between p_started_on and p_on;
      select count(*) into v_n
        from v_live_sets s
        join sessions se on se.id = s.session_id and se.user_id = p_user
        join planned_workouts w on w.id = se.planned_workout_id and w.user_id = p_user
        join programs pr on pr.id = w.program_id and pr.user_id = p_user
       where s.user_id = p_user and s.set_type = 'working' and pr.phase_id = p_phase_id
         and w.scheduled_date between p_started_on and p_on;
      if v_m = 0 then
        return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', 'no prescribed working sets on this phase''s days yet');
      end if;
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('%s of %s working sets', v_n, v_m), 'done', v_n, 'of', v_m);

  when 'key_session_done' then
    -- No event to look for: nothing can show it was done, so the gate waits.
    -- not_evaluable would let it pass without anything having happened.
    if not (p_gate ? 'event_id') then
      return jsonb_build_object('gate', v_name, 'status', 'waiting',
        'shown', format('"%s": no event is linked, so nothing can show it was done', p_gate ->> 'label'));
    end if;
    -- Owner-scoped: another athlete's event id finds nothing.
    select e.* into v_event from events e
     where e.id = (p_gate ->> 'event_id')::uuid and e.user_id = p_user and e.discarded_at is null;
    if v_event.id is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', 'no such event for this athlete');
    end if;
    if (v_event.kind = 'race' and v_event.activity_id is not null)
       or (v_event.kind = 'strength_test' and exists (
             select 1 from v_live_sets s
              where s.user_id = p_user and s.exercise_id = v_event.exercise_id
                and (s.performed_at at time zone app_tz(p_user))::date = v_event.event_on)) then
      return jsonb_build_object('gate', v_name, 'status', 'pass', 'shown', format('%s done', v_event.name));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_event.event_on < p_on then 'not_met' else 'waiting' end,
      'shown', format('%s on %s not logged', v_event.name, v_event.event_on));

  when 'no_red_flags' then
    if (public.guardrail_safety(p_user, p_on) ->> 'refer')::boolean then
      return jsonb_build_object('gate', v_name, 'status', 'blocked', 'shown', 'an open red flag');
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass', 'shown', 'no open red flag (not reported counts as not blocking)');

  when 'time_in_phase' then
    v_n := p_on - p_started_on;
    if p_gate ? 'min_weeks' and v_n < (p_gate ->> 'min_weeks')::int * 7 then
      return jsonb_build_object('gate', v_name, 'status', 'not_met',
        'shown', format('%s of at least %s days in phase', v_n, (p_gate ->> 'min_weeks')::int * 7), 'days', v_n);
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass',
      'shown', format('%s days in phase', v_n), 'days', v_n,
      'at_max', p_gate ? 'max_weeks' and v_n >= (p_gate ->> 'max_weeks')::int * 7);
  else
    raise exception 'unknown gate %', v_name using errcode = '22023';
  end case;
end
$$;

-- A phase's exit rule, evaluated. Phase looked up by id AND owner. ready means
-- every `all` gate passed (not_evaluable is never a failure) and, if `any` is
-- non-empty, at least one `any` gate passed. Passing proposes an advance;
-- not ready at the phase's maximum length proposes extend, repeat or drop
-- back. The athlete confirms either; nothing is stored.
create or replace function public.evaluate_phase_gates(p_user uuid, p_phase_id uuid, p_on date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_phase record;
  v_state record;
  v_on date;
  v_started date;
  v_all jsonb := '[]'::jsonb;
  v_any jsonb := '[]'::jsonb;
  v_g jsonb;
  v_ready boolean;
  v_at_max boolean := false;
begin
  perform public.guardrail_assert_caller(p_user);
  v_on := coalesce(p_on, public.guardrail_today(p_user));
  select p.* into v_phase from plan_phases p where p.id = p_phase_id and p.user_id = p_user;
  if v_phase.id is null then
    return jsonb_build_object('phase_id', p_phase_id, 'found', false);
  end if;
  select s.* into v_state from v_phase_state s
   where s.user_id = p_user and s.phase_id = p_phase_id
   order by s.phase_started_on desc limit 1;
  v_started := coalesce(v_state.phase_started_on, v_phase.starts_on);

  for v_g in select value from jsonb_array_elements(coalesce(v_phase.exit_gates -> 'all', '[]')) loop
    v_all := v_all || public.evaluate_gate(p_user, v_g, v_phase.modality, v_started, v_on, v_phase.id);
  end loop;
  for v_g in select value from jsonb_array_elements(coalesce(v_phase.exit_gates -> 'any', '[]')) loop
    v_any := v_any || public.evaluate_gate(p_user, v_g, v_phase.modality, v_started, v_on, v_phase.id);
  end loop;

  v_ready := not exists (select 1 from jsonb_array_elements(v_all) g
                          where g.value ->> 'status' not in ('pass', 'not_evaluable'))
             and (jsonb_array_length(v_any) = 0
                  or exists (select 1 from jsonb_array_elements(v_any) g where g.value ->> 'status' = 'pass'));
  select coalesce(bool_or((g.value ->> 'at_max')::boolean), false) into v_at_max
    from jsonb_array_elements(v_all || v_any) g where g.value ? 'at_max';
  if not v_at_max and v_state.current_ends_on is not null then
    v_at_max := v_on >= v_state.current_ends_on;
  end if;

  return jsonb_build_object(
    'phase_id', v_phase.id, 'found', true, 'phase', v_phase.name, 'kind', v_phase.kind,
    'modality', v_phase.modality, 'in_phase', v_state.phase_id is not null,
    'started_on', v_started, 'evaluated_on', v_on,
    'all', v_all, 'any', v_any, 'ready', v_ready, 'at_max', v_at_max,
    'proposal', case when v_ready then 'advance'
                     when v_at_max then 'extend_repeat_or_drop_back'
                     else 'continue' end);
end
$$;

-- 4. DRAFT CHECKS: what the MCP tools refuse ------------------------------------
--
-- Each returns {verdicts: [...non-ok verdicts, highest precedence first],
-- refused: bool}. refused is true when any verdict is block or refer. The
-- model gets the reasons and must fix the draft; a human coach's program gets
-- the same verdicts downgraded to warnings (spec section 7: a warning, never a
-- rewrite).

create or replace function public.guardrail_sorted(p_verdicts jsonb)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'verdicts', coalesce(jsonb_agg(v.value order by (v.value ->> 'precedence')::int,
                                   case v.value ->> 'outcome' when 'refer' then 0 when 'block' then 1 else 2 end), '[]'::jsonb),
    'refused', coalesce(bool_or(v.value ->> 'outcome' in ('block', 'refer')), false))
  from jsonb_array_elements(coalesce(p_verdicts, '[]'::jsonb)) v
  where v.value ->> 'outcome' <> 'ok'
$$;

-- A season draft (the propose_season payload: phases, events, goals).
-- Recognised phase.rules keys (all optional; the engine checks what a draft
-- declares and warns about what an ultra leaves out):
--   target_long_run_km, target_long_run_min   ramp feasibility by phase end
--   first_long_run_km, first_long_run_min      the longest run planned in the
--                                              phase's first week, held to the
--                                              spike cap (gr_spike_cap)
--   quality_sessions_per_week                  quality cap
--   weekly_km_start, weekly_km_end             novice ramp (warning)
--   lift_run_hours_apart                       planned gap between same-day
--                                              lifting and running (separation)
--   run_before_heavy_lower_hours, run_kind     hours from a hard/long/key run to
--                                              heavy lower-body work (positive:
--                                              run first; negative: lift first)
--                                              and the run's kind (interference)
--   taper_volume_cut_pct, taper_intensity_held, taper_frequency_held
--   descent_every_days, descent_until (date)   ultra descent
--   fuelling_g_per_h, fuelling_from (date)     ultra fuelling
create or replace function public.guardrail_check_season(p_user uuid, p_draft jsonb)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_today date;
  v_base jsonb;
  v_safety jsonb;
  v_out jsonb := '[]'::jsonb;
  v_ph jsonb;
  v_race record;
  v_s date;
  v_e date;
  v_taper jsonb;
  v_rules jsonb;
  v_desc jsonb;
  v_fuel jsonb;
  v_weeks numeric;
  v_novice jsonb;
  v_running boolean;
  v_lead text;
  v_plan_lead text;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  -- A strength-only season reads no activity: the running baseline and the
  -- novice comparison are computed only when some phase runs.
  v_running := exists (select 1 from jsonb_array_elements(coalesce(p_draft -> 'phases', '[]')) x
                        where x.value ->> 'modality' in ('running', 'both'));
  if v_running then
    v_base := public.guardrail_run_baseline(p_user, v_today);
    v_novice := public.guardrail_novice_ramp(p_user, v_today);
  end if;
  v_safety := public.guardrail_safety(p_user, v_today);
  select tp.lead into v_plan_lead from training_plans tp
   where tp.user_id = p_user and tp.superseded_at is null limit 1;

  -- Precedence 1: no new running block over an open bone-stress referral or
  -- running pain; no block starting this week through a fever.
  for v_ph in select value from jsonb_array_elements(coalesce(p_draft -> 'phases', '[]')) loop
    v_s := public.iso_date_or_null(v_ph -> 'starts_on');
    v_e := public.iso_date_or_null(v_ph -> 'ends_on');
    if (v_safety ->> 'blocks_running')::boolean and v_ph ->> 'modality' in ('running', 'both')
       and coalesce(v_ph ->> 'kind', '') not in ('return_to_run', 'recovery', 'bridge')
       and v_s <= v_today + 28 and v_e >= v_today then
      v_out := v_out || (
        (select x.value from jsonb_array_elements(v_safety -> 'verdicts') x
          where x.value ->> 'outcome' in ('block', 'refer') limit 1)
        || jsonb_build_object('phase', v_ph ->> 'name',
             'reason', format('Phase "%s" puts running in the next 4 weeks over an open safety stop: %s Plan return_to_run once cleared.',
                              v_ph ->> 'name',
                              (select x.value ->> 'reason' from jsonb_array_elements(v_safety -> 'verdicts') x
                                where x.value ->> 'outcome' in ('block', 'refer') limit 1))));
    end if;
    if (v_safety ->> 'blocks_training')::boolean and v_s <= v_today + 7
       and coalesce(v_ph ->> 'kind', '') not in ('recovery', 'return_to_run', 'return_to_lift') then
      v_out := v_out || public.gr_verdict('illness.fever', 'warn',
        format('Phase "%s" starts while a fever is ongoing: no training until it clears, then easy days.', v_ph ->> 'name'));
    end if;

    v_rules := coalesce(v_ph -> 'rules', '{}'::jsonb);
    v_lead := coalesce(v_ph ->> 'block_lead', p_draft ->> 'lead', v_plan_lead, 'balanced');

    -- Concurrent training, where the draft declares the planned gaps. A
    -- planned phase carries no times of day, so these run only on what the
    -- phase says (docs/decisions.md, ST-97 review).
    if v_rules ? 'lift_run_hours_apart' then
      v_out := v_out || (public.gr_concurrent_separation(
        (v_rules ->> 'lift_run_hours_apart')::numeric,
        public.guardrail_param(p_user, 'concurrent.separation', 'min_hours'),
        public.guardrail_param(p_user, 'concurrent.separation_preferred', 'hours'))
        || jsonb_build_object('phase', v_ph ->> 'name'));
    end if;
    if v_rules ? 'run_before_heavy_lower_hours' then
      v_out := v_out || (public.gr_concurrent_interference(
        v_lead, coalesce(v_rules ->> 'run_kind', 'hard'), true,
        (v_rules ->> 'run_before_heavy_lower_hours')::numeric,
        public.guardrail_param(p_user, 'concurrent.interference', 'hours'))
        || jsonb_build_object('phase', v_ph ->> 'name'));
    end if;

    if v_ph ->> 'modality' in ('running', 'both') then
      if v_rules ? 'first_long_run_km' then
        v_out := v_out || (public.gr_spike_cap('distance', (v_rules ->> 'first_long_run_km')::numeric,
          (v_base ->> 'max_km')::numeric,
          public.guardrail_param(p_user, 'spike_cap', 'ratio'),
          public.guardrail_param(p_user, 'spike_cap.floor', 'km')) || jsonb_build_object('phase', v_ph ->> 'name'));
      end if;
      if v_rules ? 'first_long_run_min' then
        v_out := v_out || (public.gr_spike_cap('duration', (v_rules ->> 'first_long_run_min')::numeric,
          (v_base ->> 'max_min')::numeric,
          public.guardrail_param(p_user, 'spike_cap.duration', 'ratio'),
          public.guardrail_param(p_user, 'spike_cap.floor', 'min')) || jsonb_build_object('phase', v_ph ->> 'name'));
      end if;
      if v_rules ? 'target_long_run_km' and v_e >= v_today then
        v_out := v_out || (public.gr_ramp_feasibility(
          (v_base ->> 'max_km')::numeric, (v_rules ->> 'target_long_run_km')::numeric,
          ((v_e - v_today) / 7)::int,
          public.guardrail_param(p_user, 'spike_cap', 'ratio'),
          public.guardrail_param(p_user, 'spike_cap.floor', 'km'),
          public.guardrail_param(p_user, 'ramp_feasibility.recovery_cadence', 'every_weeks')::int)
          - 'schedule' || jsonb_build_object('phase', v_ph ->> 'name'));
      end if;
      if v_rules ? 'target_long_run_min' and v_e >= v_today then
        v_out := v_out || (public.gr_ramp_feasibility(
          (v_base ->> 'max_min')::numeric, (v_rules ->> 'target_long_run_min')::numeric,
          ((v_e - v_today) / 7)::int,
          public.guardrail_param(p_user, 'spike_cap.duration', 'ratio'),
          public.guardrail_param(p_user, 'spike_cap.floor', 'min'),
          public.guardrail_param(p_user, 'ramp_feasibility.recovery_cadence', 'every_weeks')::int)
          - 'schedule' || jsonb_build_object('phase', v_ph ->> 'name', 'measure', 'duration'));
      end if;
      if v_rules ? 'quality_sessions_per_week' then
        v_out := v_out || (public.gr_quality_cap((v_rules ->> 'quality_sessions_per_week')::numeric,
                             public.guardrail_param(p_user, 'quality_cap', 'per_week'))
                           || jsonb_build_object('phase', v_ph ->> 'name'));
      end if;
      if v_rules ? 'weekly_km_start' and v_rules ? 'weekly_km_end'
         and (v_rules ->> 'weekly_km_start')::numeric > 0 then
        v_weeks := greatest((v_e - v_s + 1) / 7.0, 2);
        v_out := v_out || (public.gr_novice_ramp((v_novice ->> 'is_novice')::boolean,
          (v_rules ->> 'weekly_km_start')::numeric * 2,
          round((v_rules ->> 'weekly_km_start')::numeric * 2
                * power((v_rules ->> 'weekly_km_end')::numeric / (v_rules ->> 'weekly_km_start')::numeric, 2 / v_weeks), 1),
          public.guardrail_param(p_user, 'novice_ramp', 'pct')) || jsonb_build_object('phase', v_ph ->> 'name'));
      end if;
    end if;
  end loop;

  -- Race protection, for each A race the draft is built around: drafted
  -- events, and existing events its goals point at (owner-scoped lookup).
  for v_race in
    select x.value ->> 'name' as name, public.iso_date_or_null(x.value -> 'event_on') as event_on,
           (x.value ->> 'distance_km')::numeric as distance_km
      from jsonb_array_elements(coalesce(p_draft -> 'events', '[]')) x
     where x.value ->> 'kind' = 'race' and x.value ->> 'priority' = 'A'
    union all
    select e.name, e.event_on, e.distance_km
      from jsonb_array_elements(coalesce(p_draft -> 'goals', '[]')) g
      join events e on e.id::text = g.value ->> 'event_id' and e.user_id = p_user
     where e.discarded_at is null and e.kind = 'race' and e.priority = 'A'
  loop
    -- Only seasons that plan running are judged on running rules.
    continue when not exists (select 1 from jsonb_array_elements(coalesce(p_draft -> 'phases', '[]')) p
                               where p.value ->> 'modality' in ('running', 'both'));
    continue when v_race.event_on is null or v_race.event_on < v_today;
    select p.value into v_taper
      from jsonb_array_elements(p_draft -> 'phases') p
     where p.value ->> 'modality' in ('running', 'both') and p.value ->> 'kind' = 'taper'
       and public.iso_date_or_null(p.value -> 'starts_on') <= v_race.event_on - 1
       and public.iso_date_or_null(p.value -> 'ends_on') >= v_race.event_on - 1
     limit 1;
    v_out := v_out || (public.gr_taper(v_race.distance_km,
      case when v_taper is null then null
           else (v_race.event_on - 1) - public.iso_date_or_null(v_taper -> 'starts_on') + 1 end,
      (v_taper -> 'rules' ->> 'taper_volume_cut_pct')::numeric,
      (v_taper -> 'rules' ->> 'taper_intensity_held')::boolean,
      (v_taper -> 'rules' ->> 'taper_frequency_held')::boolean,
      public.guardrail_param(p_user, 'taper', 'min_days'), public.guardrail_param(p_user, 'taper', 'max_days'),
      public.guardrail_param(p_user, 'taper', 'cut_min_pct'), public.guardrail_param(p_user, 'taper', 'cut_max_pct'),
      public.guardrail_param(p_user, 'taper', 'max_race_km'),
      public.guardrail_param(p_user, 'taper.beyond_marathon', 'default_days'))
      || jsonb_build_object('event', v_race.name));

    select p.value -> 'rules' into v_desc
      from jsonb_array_elements(p_draft -> 'phases') p
     where p.value -> 'rules' ? 'descent_every_days' or p.value -> 'rules' ? 'descent_until' limit 1;
    v_out := v_out || (public.gr_ultra_descent(v_race.distance_km,
      (v_desc ->> 'descent_every_days')::numeric,
      v_race.event_on - public.iso_date_or_null(v_desc -> 'descent_until'),
      public.guardrail_param(p_user, 'ultra.descent', 'every_min_days'),
      public.guardrail_param(p_user, 'ultra.descent', 'every_max_days'),
      public.guardrail_param(p_user, 'ultra.descent', 'end_days_before'),
      public.guardrail_param(p_user, 'ultra.descent', 'min_race_km')) || jsonb_build_object('event', v_race.name));

    select p.value -> 'rules' into v_fuel
      from jsonb_array_elements(p_draft -> 'phases') p
     where p.value -> 'rules' ? 'fuelling_g_per_h' or p.value -> 'rules' ? 'fuelling_from' limit 1;
    v_out := v_out || (public.gr_ultra_fuelling(v_race.distance_km,
      (v_fuel ->> 'fuelling_g_per_h')::numeric,
      v_race.event_on - public.iso_date_or_null(v_fuel -> 'fuelling_from'),
      public.guardrail_param(p_user, 'ultra.fuelling', 'min_g_per_h'),
      public.guardrail_param(p_user, 'ultra.fuelling', 'max_g_per_h'),
      public.guardrail_param(p_user, 'ultra.fuelling', 'from_days_before'),
      public.guardrail_param(p_user, 'ultra.fuelling', 'min_race_km')) || jsonb_build_object('event', v_race.name));
  end loop;

  return public.guardrail_sorted(v_out) || jsonb_build_object('baseline', v_base);
end
$$;

-- A phase change (propose_phase_change). Moving INTO work (start, advance,
-- skip, restart, repeat) is held by safety stops; moving to less (extend,
-- drop_back) never is. An advance or skip is refused while the from-phase's
-- gates do not say so. Detraining advice rides along as a warning.
create or replace function public.guardrail_check_phase_change(
  p_user uuid, p_kind text, p_from_phase uuid, p_to_phase uuid, p_effective_on date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_today date;
  v_to record;
  v_safety jsonb;
  v_eval jsonb;
  v_out jsonb := '[]'::jsonb;
  v_stop jsonb;
  v_last_run date;
  v_last_lift date;
  v_gap int;
  v_kind text;
  v_fever int;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  select p.* into v_to from plan_phases p where p.id = p_to_phase and p.user_id = p_user;
  if v_to.id is null then
    raise exception 'no such phase for this athlete' using errcode = '22023';
  end if;
  v_safety := public.guardrail_safety(p_user, v_today);

  if p_kind in ('start', 'advance', 'skip', 'restart', 'repeat') then
    if (v_safety ->> 'blocks_training')::boolean
       and coalesce(v_to.kind, '') not in ('recovery', 'return_to_run', 'return_to_lift') then
      select x.value into v_stop from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'rule' = 'illness.fever' and x.value ->> 'outcome' = 'block' limit 1;
      v_out := v_out || v_stop;
    end if;
    if (v_safety ->> 'blocks_running')::boolean and v_to.modality in ('running', 'both')
       and coalesce(v_to.kind, '') not in ('recovery', 'return_to_run', 'bridge') then
      select x.value into v_stop from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' in ('block', 'refer') and x.value ->> 'rule' <> 'illness.fever' limit 1;
      if v_stop is not null then v_out := v_out || v_stop; end if;
    end if;
  end if;

  if p_kind in ('advance', 'skip') and p_from_phase is not null then
    v_eval := public.evaluate_phase_gates(p_user, p_from_phase, v_today);
    if (v_eval ->> 'found')::boolean and not (v_eval ->> 'ready')::boolean then
      v_out := v_out || public.gr_verdict('phase_gates', 'block',
        format('The exit gates of "%s" do not pass yet: %s.%s', v_eval ->> 'phase',
          (select string_agg(format('%s %s (%s)', g.value ->> 'gate', replace(g.value ->> 'status', '_', ' '), g.value ->> 'shown'), '; ')
             from jsonb_array_elements((v_eval -> 'all') || (v_eval -> 'any')) g
            where g.value ->> 'status' not in ('pass', 'not_evaluable')),
          case when (v_eval ->> 'at_max')::boolean
               then ' The phase is at its maximum length: propose extend, repeat or drop_back instead.' else '' end));
    end if;
  end if;

  -- Detraining: what stopped and for how long, on the side being entered.
  if p_kind in ('start', 'advance', 'skip', 'restart') then
    select max(r.run_on) into v_last_run from public.guardrail_runs(p_user, v_today - 400, v_today) r;
    select max((s.started_at at time zone app_tz(p_user))::date) into v_last_lift
      from sessions s where s.user_id = p_user and s.discarded_at is null and s.ended_at is not null;
    if v_to.modality in ('running', 'both') and v_last_run is not null then
      v_gap := v_today - v_last_run;
      v_kind := case when v_last_lift > v_last_run then 'running_gap' else 'total_inactivity' end;
      select d.kind, d.fever_days into v_kind, v_fever from disruptions d
       where d.user_id = p_user and d.confirmed_at is not null and d.kind in ('illness', 'injury')
         and d.starts_on <= v_today and coalesce(d.ends_on, v_today) >= v_last_run
       order by d.starts_on desc limit 1;
      v_kind := coalesce(v_kind, case when v_last_lift > v_last_run then 'running_gap' else 'total_inactivity' end);
      if v_gap > 7 then
        v_out := v_out || public.gr_detraining(v_gap, v_kind, 'running', coalesce(v_fever, 0));
      end if;
    end if;
    if v_to.modality in ('strength', 'both') and v_last_lift is not null and v_today - v_last_lift > 7 then
      v_out := v_out || public.gr_detraining(v_today - v_last_lift, 'total_inactivity', 'strength');
    end if;
  end if;

  return public.guardrail_sorted(v_out) || jsonb_build_object('evaluation', v_eval);
end
$$;

-- Program days (upsert_program, update_planned_workout, repeat_planned_workout).
-- p_days: [{scheduled_date, prescriptions: [{exercise_id, sets}]}]. Exercises
-- resolve only if this athlete can see them. Three rules apply to a dated
-- day that has not passed:
--   concurrent.race_week   lower-body volume within N days of an A race
--   pain.lifting           pain reported in lifting in the last 14 days, on
--                          lifting days in the next 7 (pain checks record no
--                          exercise, so the whole day is held, not one lift)
--   concurrent.separation / .interference
--                          heavy lower-body work (more than the maintenance
--                          floor of sets) on a race day or the days next to
--                          a race, by the athlete's block lead. A planned day
--                          has no time of day: a race-day lift cannot be
--                          shown to be 3 h apart, and a day next to a race is
--                          taken as 12 h inside the window.
-- p_human_coach downgrades every block to a warning and says so on the
-- verdict (downgraded_from), so what the athlete is shown is what would have
-- been refused for Claude's own program.
create or replace function public.guardrail_check_program(p_user uuid, p_days jsonb, p_human_coach boolean default false)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_today date;
  v_day jsonb;
  v_date date;
  v_race record;
  v_near record;
  v_sets numeric;
  v_work numeric;
  v_out jsonb := '[]'::jsonb;
  v_one jsonb[];
  v_v jsonb;
  v_lead text;
  v_safety jsonb;
  v_lifting jsonb;
  v_gap int;
  v_max numeric;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  select tp.lead into v_lead from training_plans tp
   where tp.user_id = p_user and tp.superseded_at is null limit 1;
  v_lead := coalesce(v_lead, 'balanced');
  v_max := public.guardrail_param(p_user, 'concurrent.race_week', 'maintenance_max_sets');
  for v_day in select value from jsonb_array_elements(coalesce(p_days, '[]')) loop
    v_date := public.iso_date_or_null(v_day -> 'scheduled_date');
    continue when v_date is null or v_date < v_today;
    v_one := '{}';

    select coalesce(sum(coalesce((rx.value ->> 'sets')::numeric, 1)), 0),
           coalesce(sum(coalesce((rx.value ->> 'sets')::numeric, 1)) filter (
             where x.primary_muscles && array['quadriceps', 'hamstrings', 'glutes', 'calves', 'adductors', 'abductors']), 0)
      into v_work, v_sets
      from jsonb_array_elements(coalesce(v_day -> 'prescriptions', '[]')) rx
      join exercises x on x.id = rx.value ->> 'exercise_id'
     where (x.source <> 'custom'
            or exists (select 1 from exercise_owners o where o.exercise_id = x.id and o.user_id = p_user))
       and coalesce(rx.value ->> 'set_type', 'working') = 'working';

    -- Race week.
    select e.name, e.event_on into v_race from events e
     where e.user_id = p_user and e.kind = 'race' and e.priority = 'A' and e.discarded_at is null
       and e.event_on >= v_date
     order by e.event_on limit 1;
    if v_race.event_on is not null then
      v_one := v_one || (public.gr_race_week_lower_body(v_race.event_on - v_date, v_sets,
               public.guardrail_param(p_user, 'concurrent.race_week', 'lower_body_free_days'),
               public.guardrail_param(p_user, 'concurrent.race_week', 'maintenance_max_sets'))
             || jsonb_build_object('scheduled_date', v_date, 'event', v_race.name));
    end if;

    -- Pain in lifting, on a lifting day soon enough for the report to matter.
    if v_work > 0 and v_date <= v_today + 7 then
      if v_safety is null then v_safety := public.guardrail_safety(p_user, v_today); end if;
      v_lifting := v_safety -> 'lifting';
      if v_lifting is not null and v_lifting <> 'null'::jsonb and v_lifting ->> 'outcome' in ('block', 'warn') then
        v_one := v_one || (v_lifting || jsonb_build_object('scheduled_date', v_date));
      end if;
    end if;

    -- Concurrent training around races (a race is a key run).
    if v_sets > v_max then
      for v_near in
        select e.name, e.event_on from events e
         where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null
           and e.event_on between v_date - 2 and v_date + 2
         order by e.event_on
      loop
        v_gap := v_date - v_near.event_on;
        if v_gap = 0 then
          v_one := v_one || public.gr_verdict('concurrent.separation', 'block',
            format('%s lower-body sets planned on the day of %s: a planned day carries no time of day, so the 3 h separation from the race cannot be shown. Move the lower-body work.', v_sets, v_near.name),
            jsonb_build_object('scheduled_date', v_date, 'event', v_near.name));
        else
          v_one := v_one || (public.gr_concurrent_interference(v_lead, 'key'::text, true,
            (sign(v_gap) * (abs(v_gap) * 24 - 12))::numeric,
            public.guardrail_param(p_user, 'concurrent.interference', 'hours'))
            || jsonb_build_object('scheduled_date', v_date, 'event', v_near.name));
        end if;
      end loop;
    end if;

    foreach v_v in array v_one loop
      if v_v ->> 'outcome' = 'ok' then continue; end if;
      if p_human_coach and v_v ->> 'outcome' = 'block' then
        v_v := v_v || jsonb_build_object('outcome', 'warn', 'downgraded_from', 'block',
          'reason', (v_v ->> 'reason') || ' (Your coach''s program: a warning, not a change.)');
      end if;
      v_out := v_out || v_v;
    end loop;
  end loop;
  return public.guardrail_sorted(v_out);
end
$$;

-- What get_guardrails shows: the athlete's effective rules, safety, the
-- spike-cap baseline and next allowed long run, the novice comparison, and the
-- gate evaluation of each current phase.
create or replace function public.guardrail_status(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_gates jsonb := '[]'::jsonb;
  v_state record;
begin
  perform public.guardrail_assert_caller(p_user);
  for v_state in select s.phase_id, s.track from v_phase_state s where s.user_id = p_user order by s.track loop
    v_gates := v_gates || (public.evaluate_phase_gates(p_user, v_state.phase_id)
                           || jsonb_build_object('track', v_state.track));
  end loop;
  return jsonb_build_object(
    'on', public.guardrail_today(p_user),
    'safety', public.guardrail_safety(p_user),
    'running', jsonb_build_object('baseline', public.guardrail_run_baseline(p_user),
                                  'novice', public.guardrail_novice_ramp(p_user)),
    'phases', v_gates,
    'rules', public.guardrail_effective(p_user));
end
$$;

-- 5. GRANTS -----------------------------------------------------------------------
--
-- SECURITY INVOKER throughout: RLS still applies to a signed-in caller and the
-- service role is the MCP server. anon gets nothing: an anonymous answer
-- would be computed over no rows and read as "all clear".
do $$
declare
  f text;
begin
  foreach f in array array[
    'guardrail_param(uuid, text, text, uuid)', 'guardrail_effective(uuid)', 'guardrail_today(uuid)',
    'guardrail_runs(uuid, date, date)', 'guardrail_run_baseline(uuid, date)', 'guardrail_novice_ramp(uuid, date)',
    'guardrail_safety(uuid, date)', 'evaluate_gate(uuid, jsonb, text, date, date, uuid)',
    'evaluate_phase_gates(uuid, uuid, date)', 'guardrail_check_season(uuid, jsonb)',
    'guardrail_check_phase_change(uuid, text, uuid, uuid, date)', 'guardrail_check_program(uuid, jsonb, boolean)',
    'guardrail_status(uuid)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
