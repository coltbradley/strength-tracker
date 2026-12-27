-- Block review evidence (ST-52 P1). Spec:
-- docs/superpowers/specs/2026-12-09-block-review-and-proposals.md 3.1, 3.2,
-- and its corrections in section 10.
--
-- One finished (or current) phase run, or a custom window of up to 16 weeks,
-- looked at as a whole: counts beside every mean, no ratio, no score, and a
-- `missing` list that names every gap. Read-only. P2 freezes the document in a
-- review; nothing here stores, proposes or changes anything.
--
-- A MODEL READ, like coach_state: a run whose origin may not reach the model is
-- counted and its measurements are left out.
--
-- THE WINDOW IS EXACT. Every section filters on the athlete's local day between
-- `from` and `to`, both included. The two weekly views it reads (hard sets, and
-- the plan's rule for a planned day) have whole weeks only, so muscle sets come
-- from the weeks that lie wholly inside, and the others are named in `missing`.

-- 0. ONE VISIBILITY RULE --------------------------------------------------------------------------
-- The service role bypasses RLS, so every place below that names a lift asks.
create function public.exercise_visible_to(p_exercise_id text, p_user uuid)
returns boolean language sql stable set search_path = public, pg_temp
as $$
  select exists (select 1 from exercises e
                  where e.id = p_exercise_id
                    and (e.source <> 'custom'
                         or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = p_user)))
$$;
comment on function public.exercise_visible_to(text, uuid) is
  'The exercise is in the shared library or is this athlete''s own (docs/rules/exercises.md).';

-- 1. THE GATES AS OF A FINISHED RUN -----------------------------------------------------------
-- evaluate_phase_gates measures from the CURRENT run's start and falls back to
-- the planned start for a finished one (section 10.2). This takes the run's own
-- start and end. Counts only.
create function public.phase_gates_as_of(p_user uuid, p_phase_id uuid, p_started_on date, p_on date)
returns jsonb language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_phase record;
  v_out jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  select p.* into v_phase from plan_phases p where p.id = p_phase_id and p.user_id = p_user;
  if v_phase.id is null then
    return null;
  end if;
  select jsonb_agg(jsonb_build_object('gate', e.r ->> 'gate', 'group', g.grp, 'status', e.r ->> 'status', 'shown', e.r ->> 'shown')
                   order by g.grp, g.n)
    into v_out
    from (select 'all' as grp, a.value, a.n
            from jsonb_array_elements(coalesce(v_phase.exit_gates -> 'all', '[]')) with ordinality a(value, n)
          union all
          select 'any', b.value, b.n
            from jsonb_array_elements(coalesce(v_phase.exit_gates -> 'any', '[]')) with ordinality b(value, n)) g
   cross join lateral (select public.evaluate_gate(p_user, g.value, v_phase.modality, p_started_on, p_on, p_phase_id) as r) e;
  return coalesce(v_out, '[]'::jsonb);
end
$$;
comment on function public.phase_gates_as_of(uuid, uuid, date, date) is
  'ST-52: a phase''s exit gates judged from the given start to the given day, for a run that has ended. '
  'evaluate_phase_gates judges the current run. Null when the phase is not the athlete''s.';

-- 2. THE EVIDENCE ---------------------------------------------------------------------------------
create function public.block_review_evidence(p_user uuid, p_phase_id uuid default null, p_from date default null,
                                             p_to date default null)
returns jsonb language plpgsql stable set search_path = public, pg_temp
as $$
declare
  c_version constant int := 1;
  c_max_custom_days constant int := 112;
  c_lifts_cap constant int := 8;
  c_benchmarks_cap constant int := 3;
  c_ids_cap constant int := 20;
  v_tz text;
  v_today date;
  v_from date := p_from;
  v_to date := p_to;
  v_t0 timestamptz;
  v_t1 timestamptz;
  v_phase plan_phases%rowtype;
  v_tracks text[];
  v_run record;
  v_next date;
  v_superseded date;
  v_window jsonb;
  v_plan jsonb;
  v_strength jsonb;
  v_muscles jsonb;
  v_partial_weeks int;
  v_flags jsonb;
  v_rpe jsonb;
  v_notes jsonb;
  v_running jsonb;
  v_feel jsonb;
  v_adapt jsonb;
  v_gates jsonb;
  v_missing jsonb := '[]'::jsonb;
  v_n int;
  v_m int;
  v_ids jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_tz := public.app_tz(p_user);
  v_today := public.guardrail_today(p_user);

  -- THE WINDOW ------------------------------------------------------------------------
  if p_phase_id is not null then
    if p_to is not null then
      raise exception 'a phase''s own run sets the end: pass no end date' using errcode = '22023';
    end if;
    select p.* into v_phase from plan_phases p where p.id = p_phase_id and p.user_id = p_user;
    if v_phase.id is null then
      raise exception 'no such phase' using errcode = 'P0002';
    end if;
    v_tracks := case when v_phase.modality = 'both' then array['running', 'strength'] else array[v_phase.modality] end;
    -- The run that started on p_from, else the phase's latest. An extend stays
    -- in the same run (section 10.1).
    select pt.effective_on, pt.confirmed_at, pt.created_at, pt.id into v_run
      from phase_transitions pt
     where pt.user_id = p_user and pt.to_phase_id = p_phase_id and pt.confirmed_at is not null
       and pt.kind <> 'extend' and pt.effective_on <= v_today
       and (p_from is null or pt.effective_on = p_from)
     order by pt.effective_on desc, pt.confirmed_at desc, pt.created_at desc, pt.id desc
     limit 1;
    if v_run.id is null then
      raise exception 'this phase has no run that started%', coalesce(' on ' || p_from, '') using errcode = 'P0002';
    end if;
    v_from := v_run.effective_on;
    -- It ends the day before the next run starts on any of its tracks, in this
    -- plan or the one that replaced it, or the day its plan was replaced.
    select min(pt.effective_on) into v_next
      from phase_transitions pt
      join plan_phases np on np.id = pt.to_phase_id and np.user_id = p_user
     where pt.user_id = p_user and pt.confirmed_at is not null and pt.kind <> 'extend'
       and (np.modality = 'both' or np.modality = any (v_tracks) or v_phase.modality = 'both')
       and (pt.effective_on, pt.confirmed_at, pt.created_at, pt.id)
         > (v_run.effective_on, v_run.confirmed_at, v_run.created_at, v_run.id);
    select (tp.superseded_at at time zone v_tz)::date into v_superseded
      from training_plans tp where tp.id = v_phase.plan_id and tp.user_id = p_user;
    -- least() passes over what is null: no next run, or a plan still live.
    v_to := least(v_today, v_next - 1, case when v_superseded is not null then greatest(v_superseded, v_from) end);
    if v_to < v_from then
      raise exception 'that run lasted no days: another phase started the same day' using errcode = '22023';
    end if;
  else
    if v_from is null or v_to is null or v_to < v_from or v_to > v_today or v_to - v_from + 1 > c_max_custom_days then
      raise exception 'a window needs a start and an end, no later than today and at most % days', c_max_custom_days
        using errcode = '22023';
    end if;
  end if;
  v_t0 := v_from::timestamp at time zone v_tz;
  v_t1 := (v_to + 1)::timestamp at time zone v_tz;
  v_window := jsonb_build_object('from', v_from, 'to', v_to, 'days', v_to - v_from + 1, 'tz', v_tz,
    'in_progress', p_phase_id is not null and v_to = v_today
                   and (v_next is null or v_next > v_today) and v_superseded is null,
    'phase', case when p_phase_id is null then to_jsonb('custom'::text)
                  else jsonb_build_object('phase_id', v_phase.id, 'name', left(v_phase.name, 60), 'kind', v_phase.kind,
                                          'tracks', to_jsonb(v_tracks)) end);

  -- PLAN: planned and done, two counts a week, never divided. A planned day is
  -- v_weekly_summary's: dated, with exercises, in a confirmed program. ----------
  with days as (
    select date_trunc('week', w.scheduled_date::timestamp)::date as week_start, 1 as planned,
           (exists (select 1 from sessions s where s.planned_workout_id = w.id and s.user_id = p_user
                       and s.ended_at is not null and s.discarded_at is null))::int as planned_done, 0 as sessions
      from v_plan_workouts w
     where w.user_id = p_user and w.scheduled_date between v_from and v_to and w.exercise_count > 0
       and exists (select 1 from programs pr where pr.id = w.program_id and pr.confirmed_at is not null)
    union all
    select date_trunc('week', s.started_at at time zone v_tz)::date, 0, 0, 1
      from sessions s
     where s.user_id = p_user and s.discarded_at is null and s.ended_at is not null
       and s.started_at >= v_t0 and s.started_at < v_t1
  ), weeks as (
    select g::date as week_start
      from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp, interval '7 days') g
  ), counted as (
    select k.week_start, coalesce(sum(d.planned), 0)::int as planned, coalesce(sum(d.planned_done), 0)::int as planned_done,
           coalesce(sum(d.sessions), 0)::int as sessions
      from weeks k left join days d using (week_start) group by k.week_start
  )
  select jsonb_build_object('weeks', jsonb_agg(to_jsonb(c) order by c.week_start)) into v_plan from counted c;
  v_plan := v_plan || jsonb_build_object(
    'skipped', coalesce((
      select jsonb_agg(jsonb_build_object('exercise_id', x.exercise_id, 'lift', x.name, 'times', x.n) order by x.n desc, x.exercise_id)
        from (select k.exercise_id, e.name, count(*)::int as n
                from session_skips k
                join sessions s on s.id = k.session_id and s.user_id = p_user and s.discarded_at is null
                join exercises e on e.id = k.exercise_id and public.exercise_visible_to(e.id, p_user)
               where k.user_id = p_user and s.started_at >= v_t0 and s.started_at < v_t1
               group by k.exercise_id, e.name order by count(*) desc, k.exercise_id limit c_ids_cap) x), '[]'::jsonb),
    'disruptions', coalesce((
      select jsonb_agg(jsonb_build_object('id', d.disruption_id, 'kind', d.kind, 'starts_on', d.starts_on, 'ends_on', d.ends_on)
                       order by d.starts_on, d.disruption_id)
        from v_disruptions d
       where d.user_id = p_user and d.starts_on <= v_to and coalesce(d.ends_on, v_to) >= v_from), '[]'::jsonb));

  -- STRENGTH: the phase's own primary lifts, then those trained as primary in
  -- the window, then the most trained. v_primary_lifts is today's panel, so it
  -- cannot say what mattered in a block that ended. -------------------------------
  with trained as (
    select s.exercise_id, count(distinct s.session_id)::int as exposures, bool_or(rx.role = 'primary') as as_primary
      from v_live_sets s
      left join prescriptions rx on rx.id = s.prescription_id and rx.user_id = p_user
     where s.user_id = p_user and s.set_type = 'working' and (s.reps > 0 or s.duration_seconds is not null)
       and s.performed_at >= v_t0 and s.performed_at < v_t1
     group by s.exercise_id
  ), named as (
    select e.id as exercise_id, e.name, coalesce(t.exposures, 0) as exposures,
           coalesce(e.id = any (v_phase.primary_exercise_ids), false) as of_phase, coalesce(t.as_primary, false) as as_primary
      from exercises e left join trained t on t.exercise_id = e.id
     where (t.exercise_id is not null or e.id = any (v_phase.primary_exercise_ids))
       and public.exercise_visible_to(e.id, p_user)
  ), ranked as (
    select n.*, row_number() over (order by n.of_phase desc, n.as_primary desc, n.exposures desc, n.exercise_id) as k from named n
  ), best as (
    -- Best per session, in order; the first and last three never share one.
    select b.exercise_id, b.best_e1rm_kg, (b.performed_at at time zone v_tz)::date as on_day,
           row_number() over (partition by b.exercise_id order by b.performed_at, b.session_id) as a,
           row_number() over (partition by b.exercise_id order by b.performed_at desc, b.session_id desc) as z,
           count(*) over (partition by b.exercise_id) as n
      from v_session_best_e1rm b
      join ranked r on r.exercise_id = b.exercise_id and r.k <= c_lifts_cap
     where b.user_id = p_user and b.performed_at >= v_t0 and b.performed_at < v_t1
  ), ends as (
    select b.exercise_id,
           percentile_cont(0.5) within group (order by b.best_e1rm_kg) filter (where b.a <= greatest(1, least(3, b.n / 2))) as start_kg,
           count(*) filter (where b.a <= greatest(1, least(3, b.n / 2)))::int as start_n,
           percentile_cont(0.5) within group (order by b.best_e1rm_kg) filter (where b.n >= 2 and b.z <= least(3, b.n / 2)) as end_kg,
           count(*) filter (where b.n >= 2 and b.z <= least(3, b.n / 2))::int as end_n
      from best b group by b.exercise_id
  ), marks as (
    select p.exercise_id, p.kind, p.load_kg, p.measure, count(*)::int as sessions,
           (array_agg(jsonb_build_object('on', p.local_date, 'value', p.best_value) order by p.performed_at, p.session_id))[1] as first,
           (array_agg(jsonb_build_object('on', p.local_date, 'value', p.best_value) order by p.performed_at desc, p.session_id desc))[1] as last,
           (array_agg(jsonb_build_object('on', p.local_date, 'value', p.best_value) order by p.best_value desc, p.performed_at))[1] as best,
           row_number() over (partition by p.exercise_id order by count(*) desc, max(p.performed_at) desc, p.kind, p.load_kg) as k
      from v_strength_benchmark_points p
      join ranked r on r.exercise_id = p.exercise_id and r.k <= c_lifts_cap
     where p.user_id = p_user and p.performed_at >= v_t0 and p.performed_at < v_t1
     group by p.exercise_id, p.kind, p.load_kg, p.measure
  ), lifts as (
    select r.*, m.has_baseline,
           jsonb_build_object('exercise_id', r.exercise_id, 'lift', r.name, 'phase_primary', r.of_phase, 'exposures', r.exposures,
             'e1rm_start', case when e.start_kg is null then to_jsonb('no_data'::text) else jsonb_build_object(
               'median_kg', round(e.start_kg::numeric, 1), 'n', e.start_n,
               'band_kg', jsonb_build_array(round(e.start_kg::numeric * 0.95, 1), round(e.start_kg::numeric * 1.05, 1))) end,
             'e1rm_end', case when e.end_kg is null then to_jsonb('not_enough_data'::text) else jsonb_build_object(
               'median_kg', round(e.end_kg::numeric, 1), 'n', e.end_n,
               'band_kg', jsonb_build_array(round(e.end_kg::numeric * 0.95, 1), round(e.end_kg::numeric * 1.05, 1))) end,
             'benchmarks', coalesce(m.j, '[]'::jsonb)) as j
      from ranked r
      left join ends e on e.exercise_id = r.exercise_id
      left join lateral (
        select jsonb_agg(jsonb_build_object('kind', x.kind, 'load_kg', x.load_kg, 'measure', x.measure, 'sessions', x.sessions,
                 'baseline', x.first, 'latest', case when x.sessions > 1 then x.last end, 'best', x.best) order by x.k)
                 filter (where x.k <= c_benchmarks_cap) as j,
               bool_or(x.sessions > 1) as has_baseline
          from marks x where x.exercise_id = r.exercise_id) m on true
     where r.k <= c_lifts_cap
  )
  select jsonb_build_object('lifts', coalesce(jsonb_agg(l.j order by l.k), '[]'::jsonb),
                            'more_lifts', (select count(*) from ranked r where r.k > c_lifts_cap)),
         v_missing
           || coalesce(jsonb_agg(jsonb_build_object('what', 'lift_under_two_exposures', 'exercise_id', l.exercise_id, 'exposures', l.exposures)
                                 order by l.k) filter (where l.exposures < 2), '[]'::jsonb)
           || coalesce(jsonb_agg(jsonb_build_object('what', 'benchmark_without_baseline', 'exercise_id', l.exercise_id)
                                 order by l.k) filter (where l.exposures >= 2 and not coalesce(l.has_baseline, false)), '[]'::jsonb)
    into v_strength, v_missing
    from lifts l;

  -- Hard sets per muscle, from the weeks wholly inside the window.
  select count(*) filter (where k < v_from or k + 6 > v_to) into v_partial_weeks
    from (select g::date as k from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp, interval '7 days') g) w;
  select jsonb_agg(jsonb_build_object('week_start', x.week_start, 'sets', x.sets) order by x.week_start) into v_muscles
    from (select f.week_start, jsonb_object_agg(f.muscle, round(f.fractional_sets, 1)) as sets
            from v_weekly_fractional_sets f
           where f.user_id = p_user and f.week_start >= v_from and f.week_start + 6 <= v_to
           group by f.week_start) x;
  -- A flag is judged on a lift's latest session only, so one raised and since
  -- replaced by a later session is not here; `missing` counts those lifts.
  select coalesce(jsonb_agg(jsonb_build_object('exercise_id', f.exercise_id, 'flag', f.flag,
                    'on', (f.latest_performed_at at time zone v_tz)::date) order by f.latest_performed_at, f.exercise_id, f.flag), '[]'::jsonb)
    into v_flags
    from v_strength_fatigue_flags f
   where f.user_id = p_user and f.latest_performed_at >= v_t0 and f.latest_performed_at < v_t1
     and public.exercise_visible_to(f.exercise_id, p_user);
  v_strength := v_strength || jsonb_build_object('hard_sets_per_week', coalesce(v_muscles, '[]'::jsonb), 'fatigue_flags', v_flags);
  if v_partial_weeks > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'hard_sets_in_partial_weeks', 'weeks', v_partial_weeks);
  end if;
  select count(*) into v_n
    from (select s.exercise_id from v_live_sets s
           where s.user_id = p_user and s.set_type = 'working' and s.reps > 0
           group by s.exercise_id
          having bool_or(s.performed_at >= v_t0 and s.performed_at < v_t1) and bool_or(s.performed_at >= v_t1)) x;
  if v_n > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'fatigue_flags_superseded_by_later_sessions', 'lifts', v_n);
  end if;

  -- RPE: how many were rated, of how many. Unrated is unknown, never easy. ---------
  select jsonb_build_object('sets_rated', count(*) filter (where s.rpe is not null), 'sets', count(*)) into v_rpe
    from v_live_sets s
   where s.user_id = p_user and s.set_type = 'working' and s.performed_at >= v_t0 and s.performed_at < v_t1;
  select v_rpe || jsonb_build_object('sessions_rated', count(*) filter (where s.session_rpe is not null), 'sessions', count(*)) into v_rpe
    from sessions s
   where s.user_id = p_user and s.discarded_at is null and s.ended_at is not null and s.started_at >= v_t0 and s.started_at < v_t1;
  if v_rpe -> 'sets' <> v_rpe -> 'sets_rated' then
    v_missing := v_missing || jsonb_build_object('what', 'unrated_sets', 'n', (v_rpe ->> 'sets')::int - (v_rpe ->> 'sets_rated')::int,
                                                 'of', v_rpe -> 'sets');
  end if;
  if v_rpe -> 'sessions' <> v_rpe -> 'sessions_rated' then
    v_missing := v_missing || jsonb_build_object('what', 'unrated_sessions',
      'n', (v_rpe ->> 'sessions')::int - (v_rpe ->> 'sessions_rated')::int, 'of', v_rpe -> 'sessions');
  end if;

  -- NOTES: counts and the newest ids; the text stays where it lives. --------------
  select jsonb_build_object('n', count(*), 'set_ids', coalesce(jsonb_agg(x.id order by x.k) filter (where x.k <= c_ids_cap), '[]'::jsonb))
    into v_ids
    from (select s.id, row_number() over (order by s.performed_at desc, s.id) as k
            from set_notes sn join v_live_sets s on s.id = sn.set_id and s.user_id = p_user
           where sn.user_id = p_user and s.performed_at >= v_t0 and s.performed_at < v_t1) x;
  v_notes := jsonb_build_object('sets', v_ids);
  select jsonb_build_object('n', count(*), 'session_ids', coalesce(jsonb_agg(x.id order by x.k) filter (where x.k <= c_ids_cap), '[]'::jsonb))
    into v_ids
    from (select s.id, row_number() over (order by s.started_at desc, s.id) as k
            from sessions s
           where s.user_id = p_user and s.discarded_at is null and nullif(btrim(s.notes), '') is not null
             and s.started_at >= v_t0 and s.started_at < v_t1) x;
  v_notes := v_notes || jsonb_build_object('sessions', v_ids);
  select jsonb_build_object('n', count(*), 'exercise_ids', coalesce(jsonb_agg(x.id order by x.k) filter (where x.k <= c_ids_cap), '[]'::jsonb))
    into v_ids
    from (select n.exercise_id as id, row_number() over (order by n.updated_at desc, n.exercise_id) as k
            from exercise_notes n
           where n.user_id = p_user and n.updated_at >= v_t0 and n.updated_at < v_t1
             and public.exercise_visible_to(n.exercise_id, p_user)) x;
  v_notes := v_notes || jsonb_build_object('exercises', v_ids);

  -- RUNNING: its own section; no strength figure above reads it (EB-19). -----------
  with runs as (
    select a.id, a.distance_m, a.ascent_m, a.descent_m, coalesce(a.moving_s, a.elapsed_s) as moving_s,
           date_trunc('week', a.started_at at time zone v_tz)::date as week_start, coalesce(m.model_eligible, false) as readable
      from v_live_activities a
      left join lateral (select me.model_eligible from v_activity_model_eligibility me
                          where me.activity_id = a.id and me.user_id = p_user offset 0) m on true
     where a.user_id = p_user and public.is_running_sport(a.sport) and a.started_at >= v_t0 and a.started_at < v_t1
  )
  select jsonb_build_object('runs', count(*), 'withheld_runs', count(*) filter (where not r.readable),
           'moving_min', round(sum(r.moving_s) filter (where r.readable) / 60.0, 1),
           'km', round(sum(r.distance_m) filter (where r.readable) / 1000.0, 2),
           'runs_without_distance', count(*) filter (where r.readable and r.distance_m is null),
           'longest_km', round(max(r.distance_m) filter (where r.readable) / 1000.0, 2),
           'ascent_m', round(sum(r.ascent_m) filter (where r.readable)),
           'runs_without_ascent', count(*) filter (where r.readable and r.ascent_m is null),
           'descent_m', round(sum(r.descent_m) filter (where r.readable)),
           'runs_without_descent', count(*) filter (where r.readable and r.descent_m is null)),
         count(distinct r.week_start) filter (where r.readable and r.descent_m is null)
    into v_running, v_n
    from runs r;
  if v_n > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'weeks_with_unknown_descent', 'weeks', v_n);
  end if;
  if (v_running ->> 'withheld_runs')::int > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'runs_withheld_by_origin', 'n', v_running -> 'withheld_runs');
  end if;
  select v_running || jsonb_build_object('domains', jsonb_build_object('runs', count(*),
           'moderate_min', round(coalesce(sum(d.moderate_s), 0) / 60.0, 1), 'heavy_min', round(coalesce(sum(d.heavy_s), 0) / 60.0, 1),
           'severe_min', round(coalesce(sum(d.severe_s), 0) / 60.0, 1),
           'not_evaluable_min', round(coalesce(sum(d.not_evaluable_s), 0) / 60.0, 1)))
    into v_running
    from v_run_domain_time d
   where d.user_id = p_user and d.model_eligible and d.started_at >= v_t0 and d.started_at < v_t1;
  -- ST-48: a source that stopped before the window's end may still owe runs.
  v_missing := v_missing || coalesce((
    select jsonb_agg(jsonb_build_object('what', 'runs_may_be_missing', 'provider', h.provider,
                                        'complete_through', (h.complete_through at time zone v_tz)::date) order by h.provider)
      from v_integration_health h
     where h.user_id = p_user
       and (h.complete_through is null or (h.complete_through at time zone v_tz)::date < v_to)), '[]'::jsonb);

  -- FEEL: energy means with their counts, episodes open in the window, pain. ------
  select jsonb_build_object('energy', coalesce(jsonb_object_agg(b.bucket, jsonb_build_object('mean', b.mean, 'n', b.n)), '{}'::jsonb))
    into v_feel
    from (select c.bucket, round(avg(c.energy), 2) as mean, count(*)::int as n
            from v_checkins_local c
           where c.user_id = p_user and c.energy is not null and c.local_date between v_from and v_to group by c.bucket) b;
  v_feel := v_feel || jsonb_build_object(
    'episodes', coalesce((
      select jsonb_agg(jsonb_build_object('id', e.id, 'region', e.body_region, 'side', e.side, 'opened_on', e.opened_on,
                                          'closed_on', e.closed_on) order by e.opened_on, e.id)
        from symptom_episodes e
       where e.user_id = p_user and e.confirmed_at is not null and e.opened_on <= v_to
         and coalesce(e.closed_on, v_to) >= v_from), '[]'::jsonb),
    'pain_checks', (select jsonb_build_object('n', count(*), 'highest_0_10', max(p.nrs_0_10)) from pain_checks p
                     where p.user_id = p_user and p.captured_at >= v_t0 and p.captured_at < v_t1));
  select count(*) into v_n
    from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp, interval '7 days') g
   where not exists (select 1 from v_checkins_local c
                      where c.user_id = p_user and c.local_date between greatest(g::date, v_from) and least(g::date + 6, v_to));
  if v_n > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'weeks_without_a_check_in', 'weeks', v_n);
  end if;

  -- ADAPTATIONS confirmed for days in the window, and their outcomes as frozen. ---
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'kind', a.kind, 'modality', a.modality,
           'exercise_id', a.exercise_id, 'starts_on', a.starts_on, 'ends_on', a.ends_on,
           'outcome', o.outcome -> 'measures', 'evaluated_on', o.evaluated_on)) order by a.starts_on, a.id), '[]'::jsonb),
         count(*) filter (where o.id is null)
    into v_adapt, v_n
    from (select ap.* from adaptation_proposals ap
           where ap.user_id = p_user and ap.confirmed_at is not null and ap.starts_on <= v_to
             and coalesce(ap.ends_on, v_to) >= v_from
             and (ap.exercise_id is null or public.exercise_visible_to(ap.exercise_id, p_user))
           order by ap.starts_on desc, ap.id limit c_ids_cap) a
    left join lateral (
      select ao.id, ao.outcome, ao.evaluated_on from adaptation_outcomes ao
       where ao.user_id = p_user and ao.proposal_id = a.id
         and not exists (select 1 from jsonb_path_query(ao.outcome, 'lax $.**.exercise_id') x(id)
                          where jsonb_typeof(x.id) = 'string' and not public.exercise_visible_to(x.id #>> '{}', p_user))
       order by ao.evaluated_on desc, ao.created_at desc, ao.id limit 1) o on true;
  if v_n > 0 then
    v_missing := v_missing || jsonb_build_object('what', 'adaptations_without_an_outcome', 'n', v_n);
  end if;

  -- GATES at the run's end. A gate that read a withheld run would say what it
  -- measured, so a phase that runs is withheld whole (coach_state's rule). -------
  if p_phase_id is null then
    v_gates := to_jsonb('not_a_phase'::text);
  elsif v_phase.modality in ('running', 'both') and exists (
    select 1 from v_live_activities a
      left join lateral (select me.model_eligible from v_activity_model_eligibility me
                          where me.activity_id = a.id and me.user_id = p_user offset 0) m on true
     where a.user_id = p_user and public.is_running_sport(a.sport) and not coalesce(m.model_eligible, false)
       and a.started_at >= v_t0 - interval '6 days' and a.started_at < v_t1) then
    v_gates := to_jsonb('withheld'::text);
    v_missing := v_missing || jsonb_build_object('what', 'gates_withheld');
  else
    v_gates := public.phase_gates_as_of(p_user, p_phase_id, v_from, v_to);
    select count(*) filter (where g.value ->> 'status' = 'not_evaluable'), count(*) into v_n, v_m
      from jsonb_array_elements(v_gates) g;
    v_gates := jsonb_build_object('gates', v_m, 'by_status', coalesce((
      select jsonb_object_agg(s.status, s.n)
        from (select g.value ->> 'status' as status, count(*)::int as n from jsonb_array_elements(v_gates) g group by 1) s), '{}'::jsonb));
    if v_n > 0 then
      v_missing := v_missing || jsonb_build_object('what', 'gates_not_evaluable', 'n', v_n);
    end if;
  end if;

  return jsonb_build_object('evidence_version', c_version, 'window', v_window, 'plan', v_plan, 'strength', v_strength,
    'rpe', v_rpe, 'notes', v_notes, 'running', v_running, 'feel', v_feel, 'adaptations', v_adapt, 'gates', v_gates,
    'missing', v_missing);
end
$$;
comment on function public.block_review_evidence(uuid, uuid, date, date) is
  'ST-52: the evidence for a block review: one run of a phase (the one that started on p_from, else its latest) or a '
  'custom window of at most 112 days. Counts beside every mean, no ratio; `missing` names every gap. A model read: a '
  'withheld run is counted, never measured. Computes on read, stores nothing.';

do $$
declare
  f text;
begin
  foreach f in array array['exercise_visible_to(text, uuid)', 'phase_gates_as_of(uuid, uuid, date, date)', 'block_review_evidence(uuid, uuid, date, date)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
