-- key_session_done honours its evaluation date (#203). Branch:
-- fix/key-session-gate-date. Decision: docs/decisions.md 2026-12-09 "Row 7
-- stays quiet after Not yet (#156)", whose known limit this closes.
--
-- evaluate_gate(p_user, p_gate, p_modality, p_started_on, p_on, p_phase_id)
-- answers "as of p_on" for every exit gate but one. key_session_done passed
-- when its event was a race with a linked activity, or a strength test with
-- sets of its lift on event_on, whatever p_on was: evaluated for a day before
-- the event, it still said pass once the race was linked or the test logged.
--
-- Every caller evaluated today until #156 (20261209140000). Its
-- training_picture_today compares today's gates with evaluate_phase_gates as
-- of the day the athlete said "Not yet" to row 7, and brings row 7 back when a
-- gate passes now that did not pass then. A key session done after the Not yet
-- read as passing on that day too, so it never brought row 7 back.
--
-- CHANGED (pg_get_functiondef of the replayed chain, only this gate edited):
--   evaluate_gate(uuid, jsonb, text, date, date, uuid)  20261207060200's body,
--                   not replaced since. key_session_done passes only when the
--                   key session was done on or before p_on: the event's
--                   event_on <= p_on, AND the race's linked activity or the
--                   strength test's sets on its day, as before. An event after
--                   p_on falls through to the existing answer, 'waiting'
--                   (event_on is not before p_on), which is what the same
--                   event read before it was done. Its `shown` text, the
--                   no-event and not-this-athlete answers, and every other gate
--                   are byte for byte the replayed body.
--
-- NOT CHANGED: evaluate_phase_gates (#109's body, 20261209090000, with
-- gate_evidence) calls this function and is not replaced; its readiness rule,
-- the gate catalogue and its evidence are untouched. For p_on = today nothing
-- changes on real data: a key session cannot be done before its date.
--
-- Still by the day: a key session on the same day as the Not yet (said in the
-- morning, raced in the afternoon) passes on that day, so it is not a new gate
-- (#156 measures gates by the day, and says so).
--
-- CREATE OR REPLACE keeps the owner and grants (20261207060200 section 5:
-- authenticated and service_role execute, anon and public none), and the
-- function stays SECURITY INVOKER behind guardrail_assert_caller.

CREATE OR REPLACE FUNCTION public.evaluate_gate(p_user uuid, p_gate jsonb, p_modality text, p_started_on date, p_on date, p_phase_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    -- #203: done as of p_on, so only a key session on or before it counts. A
    -- race linked or a test logged later does not pass for an earlier day.
    if v_event.event_on <= p_on and (
       (v_event.kind = 'race' and v_event.activity_id is not null)
       or (v_event.kind = 'strength_test' and exists (
             select 1 from v_live_sets s
              where s.user_id = p_user and s.exercise_id = v_event.exercise_id
                and (s.performed_at at time zone app_tz(p_user))::date = v_event.event_on))) then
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
$function$
;
