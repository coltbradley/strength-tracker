-- The coach's state document (ST-127, TP-8). Branch: feat/tp8-coach-state.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 5.1, 5.2 (the field table), 5.5 (goal lenses), 7 and 8. Decision:
-- docs/decisions.md 2026-12-09 "The coach state document (TP-8, ST-127)".
--
-- Spec 5.1: numbers come from the engine; the model chooses among the allowed
-- actions and explains. This is the one read that hands the model those
-- numbers, the same JSON for the in-app coach (coach/context.ts renders it in
-- the per-turn block) and for MCP (get_training_state returns it).
--
--   coach_goal_lens(lens)   PURE (immutable): spec 5.5's optimisation row for
--                           5k, half, ultra or strength, as data.
--   coach_state_capped(doc, bytes)  PURE: the 4 KB cap and its fixed order.
--   coach_state(p_user)     INVOKER, guardrail_assert_caller, versioned JSON.
--
-- COMPOSED, NEVER RECOMPUTED. Every number is read from the view or engine
-- function that already derives it: v_weekly_session_load and
-- v_weekly_load_vs_usual (load_week), v_load_trend (load_trend), v_legs_weekly
-- and guardrail_run_baseline (run, legs), v_run_domain_time (run_domains_7d),
-- v_zone_sets (anchors), v_primary_lifts / v_primary_lift_trend /
-- v_strength_benchmarks (strength), v_strength_fatigue_flags and
-- evaluate_phase_gates (flags, gates), v_wellbeing_signals /
-- v_checkin_tag_counts / v_wellness_signals (feel_14d), v_training_gaps
-- (gaps), v_active_adaptations / v_adaptation_proposals (adaptations),
-- TP-12's coach_safety WITHOUT its screening answers (safety),
-- guardrail_allowed_actions
-- (allowed_today) and guardrail_rules_evidence (evidence). This file only
-- selects, rounds for display, and withholds.
--
-- IT IS A MODEL READ, so it withholds what the model may not see
-- (data_origin_policy; docs/rules/endurance-and-wellbeing.md, "A coach read
-- withholds ..."):
--   * a week's running measurements when v_legs_weekly.withheld_runs > 0, its
--     usual bands when basis_withheld_runs > 0 (counts always reach it);
--   * the next long run allowed (run.next_allowed_*, allowed_today long_run)
--     when a week overlapping guardrail_run_baseline's window holds a withheld
--     run;
--   * domain minutes of a run that is not model-eligible (counted instead);
--   * a wellness row whose model_eligible is false (counted instead);
--   * a running phase's gate results when a week since the phase started
--     holds a withheld run (TP-5's row 7 rule, by whole weeks);
--   * the running gap when v_training_gaps says running_withheld.
-- Which runs are withheld comes from v_legs_weekly.withheld_runs per week
-- (its per-activity eligibility probe, #140), never from a join of
-- v_activity_model_eligibility here.
--
-- SCREENING IS NOT CARRIED. safety is coach_safety minus `screening`: the
-- answers reach a model only through coach_safety in the in-app coach's own
-- block (TP-12; check-invariants check 6), so get_training_state, which other
-- MCP clients call, never carries them and the opt-in sheet stays true.
-- Loads and the load lines are already on the model-eligible basis (TP-2).
--
-- Rules kept (AGENTS.md; spec 2 and 5.2):
--   * No composite, no score, no ratio. Counts sit beside every mean and sum;
--     "6 of 7" is two numbers. The 4-week change in the 6-week line is given
--     as its two ends, never as a slope target or a ratio.
--   * Missing data is spelled out: "unknown" (not built, or no data),
--     "not_evaluable" (the engine cannot judge it), "withheld" (origin), and
--     every name the document could not fill is listed under `unknown`.
--   * RPE nulls are permanent: nothing here averages a rating.
--   * Exercise names pass the one visibility rule (exercise_owners, as
--     guardrail_allowed_actions does): another account's private lift is
--     never named and never listed, not even by id (ids are name slugs).
--   * Units are in field names; kg, km, m, min, bpm, m/s, W, AU.
--   * Target 2 KB; hard cap 4 KB (octet_length of the JSON text). Lists are
--     capped; if the document is still over, coach_state_capped takes the
--     lowest-priority steps in a fixed order and names them under
--     `truncated`. The cap and its order are asserted in validate-db.
--   * Security invoker, nothing SECURITY DEFINER, nothing stored. Every read
--     is filtered on p_user (the service role bypasses RLS).
--   * VERSIONING. state_version is 1. A field that moves from `unknown` to
--     present (fuel from TP-10, outcomes from TP-9) is
--     additive and keeps the version; a change to an existing field's shape
--     or meaning bumps it. The coach's PROMPT_VERSION is separate.

-- 1. THE GOAL LENSES (pure) ---------------------------------------------------
--
-- Spec 5.5, as data: what the engine protects first and which allowed
-- actions are listed first. A lens never relaxes a rule: the guardrails
-- refuse what they refuse whatever the lens says. Tags are the spec's; the
-- intensity "model" strings are labels, not targets.
create or replace function public.coach_goal_lens(p_lens text)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_lens
    when '5k' then jsonb_build_object(
      'lens', '5k',
      'protect', jsonb_build_array('quality_sessions', 'cs_retests'),
      'key_sessions', jsonb_build_array('vo2_at_cs_dprime', 'threshold'),
      'intensity', 'pyramidal, toward polarized near the race (MODERATE)',
      'strength', 'heavy >=80% 1RM 1-2x/wk; plyometrics last 6 wk',
      'measures', jsonb_build_array('cs', '5k_tt', 'severe_min'),
      'rules', jsonb_build_array('quality_cap'))
    when 'half' then jsonb_build_object(
      'lens', 'half',
      'protect', jsonb_build_array('threshold', 'long_run_to_2h'),
      'key_sessions', jsonb_build_array('tempo_at_cs_flat'),
      'intensity', 'pyramidal',
      'strength', 'heavy maintenance',
      'measures', jsonb_build_array('cs', 'long_run', 'heavy_min'),
      'rules', jsonb_build_array('quality_cap'))
    when 'ultra' then jsonb_build_object(
      'lens', 'ultra',
      'protect', jsonb_build_array('long_run_and_back_to_backs', 'descent_10_14d_until_3wk_out', 'gut_training_from_6wk'),
      'key_sessions', jsonb_build_array('long_trail_at_rpe', 'descent', 'race_sim'),
      'intensity', 'mostly easy (STRONG); VO2-first or ME-first is the athlete''s choice (PRACTICE-ONLY)',
      'strength', 'maintenance 1-2x: heavy, low volume; eccentric quads',
      'measures', jsonb_build_array('long_run_min', 'descent_m', 'fuel_g_per_h_gut', 'decoupling'),
      'rules', jsonb_build_array('spike_cap', 'ultra.descent', 'ultra.fuelling'))
    when 'strength' then jsonb_build_object(
      'lens', 'strength',
      'protect', jsonb_build_array('heavy_lower_days', 'no_hard_run_24h_before'),
      'key_sessions', jsonb_build_array('primary_lifts'),
      'intensity', 'running at maintenance: volume -1/3 to -2/3, intensity kept',
      'strength', 'accumulation, intensification, realization',
      'measures', jsonb_build_array('e1rm', 'rep_prs', 'rpe_at_fixed_load'),
      'rules', jsonb_build_array('concurrent.interference'))
  end
$$;

comment on function public.coach_goal_lens(text) is
  'Spec 5.5''s goal-specific optimisation row (5k, half, ultra, strength) as data: what to protect '
  'first and which actions to list first. Never relaxes a rule. NULL for any other lens.';

-- 2. THE HARD CAP (pure) ----------------------------------------------------------
--
-- Spec 5.2's hard cap on the document's JSON text (jsonb's own text, which is
-- longer than compact JSON: the conservative measure). While it is over, the
-- next step in this order (lowest priority first) is taken and named under
-- `truncated`. First, evidence.detail: every evidence item keeps {id, tag,
-- risk} and loses its source and population, the catalogue's static citation
-- text (get_guardrails has it; the prompt says how to speak a tag). Then a
-- section at a time becomes "truncated", the athlete's least decisive facts
-- first. safety, load_week, run, gaps, allowed_today and the evidence ids are
-- never cut: they are what a proposal stands on. Pure, so validate-db proves
-- the order with a small cap on a real document.
create or replace function public.coach_state_capped(p_doc jsonb, p_cap_bytes int)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_doc jsonb := p_doc;
  v_cut text[] := array[]::text[];
  v_key text;
begin
  foreach v_key in array array['evidence.detail', 'feel_14d', 'run_domains_7d', 'anchors', 'legs', 'load_trend',
                               'adaptations', 'gates', 'flags', 'strength', 'season', 'goal_lens'] loop
    exit when octet_length(v_doc::text) <= p_cap_bytes;
    if v_key = 'evidence.detail' then
      continue when jsonb_typeof(v_doc -> 'evidence') is distinct from 'array';
      v_doc := jsonb_set(v_doc, '{evidence}', coalesce((
        select jsonb_agg(jsonb_build_object('id', e.value -> 'id', 'tag', e.value -> 'tag', 'risk', e.value -> 'risk')
                         order by e.n)
          from jsonb_array_elements(v_doc -> 'evidence') with ordinality e(value, n)), '[]'::jsonb));
    else
      continue when not v_doc ? v_key or v_doc -> v_key = to_jsonb('truncated'::text);
      v_doc := jsonb_set(v_doc, array[v_key], to_jsonb('truncated'::text));
    end if;
    v_cut := v_cut || v_key;
    v_doc := v_doc || jsonb_build_object('truncated', to_jsonb(v_cut));
  end loop;
  return v_doc;
end
$$;

comment on function public.coach_state_capped(jsonb, int) is
  'coach_state''s hard cap (spec 5.2: 4 KB): takes the lowest-priority steps, in a fixed order, until the '
  'JSON text fits (a section becomes "truncated"; evidence.detail drops each rule''s source and '
  'population); never safety, load_week, run, gaps, allowed_today or the evidence ids.';

-- 3. THE STATE DOCUMENT ---------------------------------------------------------
create or replace function public.coach_state(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  c_version constant int := 1;
  -- Spec 5.2: target 2 KB, hard cap 4 KB.
  c_cap_bytes constant int := 4096;
  -- A race within 10% of a lens's distance takes that lens; an ultra is a
  -- race at or above ultra.descent's min_race_km (the catalogue's own line).
  c_lens_tolerance constant numeric := 0.10;
  c_lifts_cap constant int := 4;
  c_allowed_lifts_cap constant int := 4;
  c_flags_cap constant int := 4;
  c_adaptations_cap constant int := 4;
  c_benchmarks_cap constant int := 3;
  c_tags_cap constant int := 6;
  c_phases_cap constant int := 4;
  c_goals_cap constant int := 6;
  v_tz text;
  v_today date;
  v_week date;
  v_unknown text[] := array['fuel', 'outcomes', 'planned_runs'];
  v_rules text[] := array[]::text[];
  -- Weeks holding a run the model may not see (v_legs_weekly.withheld_runs).
  v_withheld_weeks date[] := array[]::date[];
  v_plan record;
  v_season jsonb;
  v_lens jsonb;
  v_goal jsonb;
  v_ultra_km numeric;
  v_km numeric;
  v_lens_name text;
  v_safety jsonb;
  v_load_week jsonb;
  v_load_trend jsonb;
  v_lw v_legs_weekly%rowtype;
  v_row v_legs_weekly%rowtype;
  v_base jsonb;
  v_base_withheld int;
  v_run jsonb;
  v_legs jsonb;
  v_domains jsonb;
  v_anchors jsonb;
  v_strength jsonb;
  v_flags jsonb;
  v_gates jsonb;
  v_feel jsonb;
  v_gaps jsonb;
  v_adapt jsonb;
  v_allowed jsonb;
  v_aa jsonb;
  v_lift_rules text[];
  v_more_lifts int;
  v_evidence jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_tz := public.app_tz(p_user);
  v_today := public.guardrail_today(p_user);
  v_week := date_trunc('week', v_today::timestamp)::date;

  -- RUNS THE MODEL MAY NOT SEE. Composed from v_legs_weekly, which reads each
  -- run's eligibility through its per-activity probe (#140): one pass gives
  -- this week's row and every week that holds a withheld run. A window is
  -- withheld when any week overlapping it holds one (whole weeks: the
  -- conservative side). Never a per-activity join of
  -- v_activity_model_eligibility here.
  for v_row in select * from v_legs_weekly l where l.user_id = p_user loop
    if v_row.week_start = v_week then v_lw := v_row; end if;
    if coalesce(v_row.withheld_runs, 0) > 0 then v_withheld_weeks := v_withheld_weeks || v_row.week_start; end if;
  end loop;

  -- SEASON: the confirmed live plan, its goals, the current phases. ---------------
  select tp.id, tp.lead, tp.goals, tp.confirmed_at into v_plan
    from training_plans tp
   where tp.user_id = p_user and tp.superseded_at is null
   limit 1;
  if v_plan.id is null then
    v_season := to_jsonb('none'::text);
  elsif v_plan.confirmed_at is null then
    v_season := to_jsonb('unconfirmed'::text);
  else
    v_season := jsonb_build_object(
      'plan_id', v_plan.id,
      'lead', coalesce(v_plan.lead, 'unknown'),
      'goals', coalesce((
        select jsonb_agg(jsonb_build_object('kind', g.value ->> 'kind', 'priority', g.value ->> 'priority')
                 || case when e.id is not null then jsonb_build_object('on', e.event_on, 'km', e.distance_km)
                         else '{}'::jsonb end
                 order by g.ord)
          from jsonb_array_elements(coalesce(v_plan.goals, '[]'::jsonb)) with ordinality g(value, ord)
          left join events e on e.user_id = p_user and e.discarded_at is null
                            and e.id::text = g.value ->> 'event_id'
         where g.ord <= c_goals_cap), '[]'::jsonb),
      -- One entry per phase; a phase that trains both sides lists both tracks.
      'phases', coalesce((
        select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'phase_id', x.phase_id, 'tracks', x.tracks, 'name', x.name, 'kind', x.kind,
                 'started_on', x.started_on, 'week', x.days / 7 + 1,
                 'of_weeks', case when x.ends_on is not null then ceil((x.ends_on - x.started_on + 1) / 7.0)::int end,
                 'block_lead', x.block_lead))
                 order by x.tracks[1])
          from (select s.phase_id, array_agg(s.track order by s.track) as tracks, min(left(s.phase_name, 60)) as name,
                       min(s.phase_kind) as kind, min(s.phase_started_on) as started_on, min(s.current_ends_on) as ends_on,
                       min(s.days_in_phase) as days, min(p.block_lead) as block_lead
                  from v_phase_state s
                  join plan_phases p on p.id = s.phase_id and p.user_id = p_user
                 where s.user_id = p_user and s.plan_id = v_plan.id
                 group by s.phase_id) x), '[]'::jsonb));
  end if;

  -- GOAL LENS: the season's A goal (the earliest upcoming A race first, then
  -- an A strength goal); with no confirmed season, the next A event. ------------
  v_ultra_km := public.guardrail_param(p_user, 'ultra.descent', 'min_race_km');
  if v_plan.confirmed_at is not null then
    select x.g into v_goal
      from (
        select jsonb_strip_nulls(jsonb_build_object('kind', g.value ->> 'kind', 'on', e.event_on,
                                                    'km', e.distance_km, 'from', 'season')) as g,
               case when g.value ->> 'kind' = 'race' then 0 else 1 end as k, e.event_on, g.ord
          from jsonb_array_elements(coalesce(v_plan.goals, '[]'::jsonb)) with ordinality g(value, ord)
          left join events e on e.user_id = p_user and e.discarded_at is null
                            and e.id::text = g.value ->> 'event_id'
         where g.value ->> 'priority' = 'A'
           and (g.value ->> 'kind' <> 'race' or e.event_on >= v_today)
      ) x
     order by x.k, x.event_on nulls last, x.ord
     limit 1;
  end if;
  if v_goal is null then
    select jsonb_strip_nulls(jsonb_build_object('kind', e.kind, 'on', e.event_on, 'km', e.distance_km, 'from', 'events'))
      into v_goal
      from events e
     where e.user_id = p_user and e.discarded_at is null and e.priority = 'A' and e.event_on >= v_today
     order by e.event_on, e.id
     limit 1;
  end if;
  if v_goal is null then
    v_lens := to_jsonb('none'::text);
  else
    v_km := (v_goal ->> 'km')::numeric;
    v_lens_name := case
      when v_goal ->> 'kind' in ('strength_test', 'hypertrophy') then 'strength'
      when v_goal ->> 'kind' <> 'race' then null
      when v_km is null then null
      when abs(v_km - 5) <= 5 * c_lens_tolerance then '5k'
      when abs(v_km - 21.0975) <= 21.0975 * c_lens_tolerance then 'half'
      when v_km >= v_ultra_km then 'ultra'
    end;
    if v_lens_name is null then
      v_lens := jsonb_build_object('goal', v_goal, 'lens', 'not_evaluable',
        'reason', case when v_goal ->> 'kind' = 'general' then 'a general goal has no lens'
                       when v_km is null then 'the race distance is unknown'
                       else format('no lens for a %s km race yet (5k, half, ultra and strength exist)', v_km) end);
    else
      v_lens := jsonb_build_object('goal', v_goal) || public.coach_goal_lens(v_lens_name);
      v_rules := v_rules || coalesce(array(select jsonb_array_elements_text(v_lens -> 'rules')), '{}');
    end if;
  end if;

  -- SAFETY: TP-12's coach_safety, embedded WITHOUT its screening answers.
  -- Screening reaches the model only through coach_safety in the in-app
  -- coach's own block (TP-12, check-invariants check 6), so get_training_state
  -- never carries it and the privacy sheet's list of clients stays true. Each
  -- verdict keeps its rule, outcome, reason and figures; its tag and sources
  -- are in `evidence`, once.
  v_safety := public.coach_safety(p_user);
  v_rules := v_rules || coalesce(array(select x.value ->> 'rule'
                                         from jsonb_array_elements(coalesce(v_safety -> 'verdicts', '[]'::jsonb)) x), '{}');
  v_safety := jsonb_build_object(
    'blocks_running', coalesce((v_safety ->> 'blocks_running')::boolean, false),
    'blocks_training', coalesce((v_safety ->> 'blocks_training')::boolean, false),
    'refer', coalesce((v_safety ->> 'refer')::boolean, false),
    'verdicts', coalesce((select jsonb_agg(x.value - 'evidence' - 'tag' - 'precedence' order by x.n)
                            from jsonb_array_elements(coalesce(v_safety -> 'verdicts', '[]'::jsonb))
                                 with ordinality x(value, n)), '[]'::jsonb),
    'open_episodes', coalesce(v_safety -> 'open_episodes', '[]'::jsonb),
    'screening', 'not_carried');

  -- LOAD: this week per modality beside the usual band; the two lines. ----------
  -- Rated AU and the estimate stay apart, never one summed figure (spec 3.4).
  select coalesce(jsonb_object_agg(s.modality, jsonb_build_object(
           'load_au', round(s.load_au, 1), 'load_au_est', round(s.load_au_est, 1),
           'sessions', s.sessions, 'rated', s.rated_sessions, 'estimated', s.estimated_sessions,
           'withheld', s.withheld_sessions)), '{}'::jsonb)
    into v_load_week
    from v_weekly_session_load s
   where s.user_id = p_user and s.week_start = v_week;
  v_load_week := jsonb_build_object('week_start', v_week, 'by_modality', v_load_week)
    || coalesce((
      select jsonb_build_object(
               'load_au', round(w.load_au, 1), 'load_au_est', round(w.load_au_est, 1),
               'sessions', w.sessions, 'rated', w.rated_sessions, 'estimated', w.estimated_sessions,
               'withheld', w.withheld_sessions,
               'usual', case when not w.coverage_met then to_jsonb('hidden_low_coverage'::text)
                             when w.usual_min_au is null
                               then jsonb_build_object('weeks', w.usual_weeks, 'band', 'not_enough_data')
                             else jsonb_build_object('min_au', round(w.usual_min_au, 1),
                                                     'median_au', round(w.usual_median_au, 1),
                                                     'max_au', round(w.usual_max_au, 1), 'weeks', w.usual_weeks) end)
        from v_weekly_load_vs_usual w
       where w.user_id = p_user and w.week_start = v_week),
      jsonb_build_object('sessions', 0, 'rated', 0, 'estimated', 0, 'withheld', 0, 'usual', 'unknown'));

  -- The two lines today, and the 6-week line 28 days ago: its 4-week change
  -- as two ends, described, never a target (one read of the view).
  with t as (
    select * from v_load_trend t
     where t.user_id = p_user and t.local_date in (v_today, v_today - 28)
  )
  select jsonb_build_object(
           'au42_per_day', round(t.au42_per_day, 1), 'au7_per_day', round(t.au7_per_day, 1),
           'au42_per_day_28d_ago', (select round(p.au42_per_day, 1) from t p where p.local_date = v_today - 28),
           'sessions_42d', t.sessions_42d, 'rated_42d', t.rated_sessions_42d,
           'estimated_42d', t.estimated_sessions_42d, 'withheld_42d', t.withheld_sessions_42d,
           'sessions_7d', t.sessions_7d, 'rated_7d', t.rated_sessions_7d,
           'coverage_42d_met', t.coverage_42d_met, 'coverage_7d_met', t.coverage_7d_met)
    into v_load_trend
    from t
   where t.local_date = v_today;
  v_load_trend := coalesce(v_load_trend, to_jsonb('unknown'::text));

  -- RUN and LEGS: this week (v_legs_weekly), the next long run allowed. ----------
  v_base := public.guardrail_run_baseline(p_user, v_today);
  select count(*)::int into v_base_withheld
    from unnest(v_withheld_weeks) w
   where w between (v_base ->> 'window_from')::date - 6 and (v_base ->> 'window_to')::date;
  v_run := jsonb_build_object('runs', coalesce(v_lw.runs, 0), 'withheld_runs', coalesce(v_lw.withheld_runs, 0));
  if coalesce(v_lw.runs, 0) = 0 then
    v_run := v_run || jsonb_build_object('moving_min', 0, 'km', 0);
  elsif v_lw.withheld_runs > 0 then
    v_run := v_run || jsonb_build_object('measurements', 'withheld');
  else
    v_run := v_run || jsonb_build_object(
      'moving_min', round(v_lw.run_moving_min, 1), 'km', round(v_lw.run_km, 2),
      'runs_without_distance', v_lw.runs_without_distance,
      'longest_km', round(v_lw.long_run_km, 2), 'longest_min', round(v_lw.long_run_elapsed_min, 1),
      'ascent_m', round(v_lw.ascent_m), 'descent_m', round(v_lw.descent_m),
      'runs_without_descent', v_lw.runs_without_descent);
  end if;
  v_run := v_run || jsonb_build_object(
    'descent_usual', case when coalesce(v_lw.basis_withheld_runs, 0) > 0 then to_jsonb('withheld'::text)
                          when v_lw.descent_usual_min is null then to_jsonb('not_enough_data'::text)
                          else jsonb_build_object('min_m', round(v_lw.descent_usual_min), 'median_m', round(v_lw.descent_usual_median),
                                                  'max_m', round(v_lw.descent_usual_max), 'weeks', v_lw.descent_usual_weeks) end,
    'next_allowed_long_km', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else v_base -> 'next_allowed_km' end,
    'next_allowed_long_min', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else v_base -> 'next_allowed_min' end,
    'baseline_runs', v_base -> 'runs');

  v_legs := case when v_lw.user_id is null then to_jsonb('none_this_week'::text)
                 else jsonb_build_object(
                   'hard_sets', jsonb_build_object(
                     'quadriceps', round(v_lw.quadriceps_sets, 1), 'glutes', round(v_lw.glutes_sets, 1),
                     'hamstrings', round(v_lw.hamstrings_sets, 1), 'calves', round(v_lw.calves_sets, 1),
                     'adductors', round(v_lw.adductors_sets, 1)),
                   'min_dose_sets', v_lw.min_dose_sets) end;

  -- RUN DOMAINS, last 7 local days: model-eligible runs only, the rest counted.
  select jsonb_build_object(
           'runs', count(*) filter (where d.model_eligible),
           'withheld_runs', count(*) filter (where not d.model_eligible),
           'moderate_min', round(coalesce(sum(d.moderate_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'heavy_min', round(coalesce(sum(d.heavy_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'severe_min', round(coalesce(sum(d.severe_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'not_evaluable_min', round(coalesce(sum(d.not_evaluable_s) filter (where d.model_eligible), 0) / 60.0, 1))
    into v_domains
    from v_run_domain_time d
   where d.user_id = p_user and d.started_at >= (v_today - 6)::timestamp at time zone v_tz;

  -- ANCHORS: the live ones, value in its unit; never their inputs. ---------------
  select jsonb_object_agg(z.anchor, jsonb_build_object(
           case z.anchor when 'critical_speed' then 'm_per_s' when 'critical_power' then 'w' else 'bpm' end, z.value,
           'method', z.method, 'confidence', z.confidence, 'measured_on', z.measured_on, 'stale', z.stale)
           || case when z.anchor = 'critical_speed' then jsonb_build_object('d_prime_m', z.d_prime_m)
                   when z.anchor = 'critical_power' then jsonb_build_object('w_prime_j', z.w_prime_j, 'power_source', z.power_source)
                   else '{}'::jsonb end)
    into v_anchors
    from v_zone_sets z
   where z.user_id = p_user and (z.anchor <> 'critical_power' or z.in_use);
  v_anchors := coalesce(v_anchors, '{}'::jsonb);
  if not v_anchors ? 'aet_hr' then
    v_anchors := v_anchors || jsonb_build_object('aet_hr', case when v_anchors ? 'lthr'
      then 'unknown (zones use 0.90 x LTHR, estimated)' else 'unknown' end);
  end if;
  if not v_anchors ? 'critical_speed' then v_anchors := v_anchors || '{"critical_speed": "unknown"}'::jsonb; end if;
  if not v_anchors ? 'lthr' then v_anchors := v_anchors || '{"lthr": "unknown"}'::jsonb; end if;
  if not v_anchors ? 'critical_power' then v_anchors := v_anchors || '{"critical_power": "unknown"}'::jsonb; end if;

  -- STRENGTH: the panel (v_primary_lifts handles name visibility), its newest
  -- e1RM week, and recent benchmarks of visible lifts. ---------------------------
  -- The first c_lifts_cap panel lifts in panel order (slots, then pins), the
  -- same order allowed_today lists them in; the rest are counted. An e1RM lift
  -- carries its newest week's median (n points), band and the median 4 weeks
  -- earlier; a fixed-load lift its kind and load.
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'exercise_id', l.exercise_id, 'lift', l.exercise_name,
           'pinned', case when l.pinned then true end,
           'fixed_kind', l.fixed_kind, 'fixed_load_kg', l.fixed_load_kg,
           'week_start', t.week_start, 'median_e1rm_kg', round(t.median_e1rm_kg, 1), 'n', t.median_points,
           'band_kg', case when t.band_low_kg is not null then jsonb_build_array(round(t.band_low_kg, 1), round(t.band_high_kg, 1)) end,
           'median_4w_ago_kg', round(t.compare_median_kg, 1),
           'status', coalesce(t.status, case when l.chart = 'e1rm' then 'not_enough_data' end)))
           order by l.k) filter (where l.k <= c_lifts_cap), '[]'::jsonb),
         count(*) filter (where l.k > c_lifts_cap)
    into v_strength, v_more_lifts
    from (select pl.*, row_number() over (order by pl.slot nulls last, pl.exercise_id) as k
            from v_primary_lifts pl where pl.user_id = p_user) l
    left join v_primary_lift_trend t on t.user_id = p_user and t.exercise_id = l.exercise_id and t.is_latest
                                    and l.k <= c_lifts_cap;
  v_strength := jsonb_build_object(
    'lifts', v_strength,
    'more_lifts', coalesce(v_more_lifts, 0),
    'benchmarks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'exercise_id', b.exercise_id, 'kind', b.kind, 'load_kg', b.load_kg, 'measure', b.measure,
               'baseline', b.baseline_value, 'latest', b.latest_value, 'latest_on', b.latest_date,
               'sessions', b.sessions_after_baseline + 1)
               order by b.latest_date desc, b.exercise_id)
        from (select b.* from v_strength_benchmarks b
                join exercises e on e.id = b.exercise_id
               where b.user_id = p_user and b.latest_date >= v_today - 84 and b.sessions_after_baseline >= 1
                 and (e.source <> 'custom'
                      or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = p_user))
               order by b.latest_date desc, b.exercise_id
               limit c_benchmarks_cap) b), '[]'::jsonb));

  -- FLAGS and GATES. Fatigue flags on visible lifts trained in the last 8
  -- weeks (TP-5's row 8 window); gate results as counts per current phase. ------
  select coalesce(jsonb_agg(jsonb_build_object(
           'exercise_id', f.exercise_id, 'lift', f.name, 'flag', f.flag, 'latest_on', f.latest_on)
           order by f.latest_on desc, f.exercise_id, f.flag), '[]'::jsonb)
    into v_flags
    from (select f.exercise_id, x.name, f.flag, (f.latest_performed_at at time zone v_tz)::date as latest_on
            from v_strength_fatigue_flags f
            join exercises x on x.id = f.exercise_id
                            and (x.source <> 'custom'
                                 or exists (select 1 from exercise_owners o where o.exercise_id = x.id and o.user_id = p_user))
           where f.user_id = p_user
             and (f.latest_performed_at at time zone v_tz)::date >= v_today - 56
           order by f.latest_performed_at desc, f.exercise_id, f.flag
           limit c_flags_cap) f;

  select coalesce(jsonb_agg(g.r order by g.track), '[]'::jsonb) into v_gates
    from (
      select ph.modality as track,
             case when ph.modality in ('running', 'both')
                       and exists (select 1 from unnest(v_withheld_weeks) w where w >= ph.started_on - 6)
                  then jsonb_build_object('phase_id', ph.phase_id, 'track', ph.modality, 'results', 'withheld')
                  else jsonb_build_object('phase_id', ph.phase_id, 'track', ph.modality,
                         'ready', coalesce((ev.e ->> 'ready')::boolean, false),
                         'gates', jsonb_array_length(coalesce(ev.e -> 'all', '[]'::jsonb) || coalesce(ev.e -> 'any', '[]'::jsonb)),
                         'by_status', coalesce((
                           select jsonb_object_agg(st.status, st.n)
                             from (select gg.value ->> 'status' as status, count(*)::int as n
                                     from jsonb_array_elements(coalesce(ev.e -> 'all', '[]'::jsonb) || coalesce(ev.e -> 'any', '[]'::jsonb)) gg
                                    group by 1) st), '{}'::jsonb)) end as r
        from (select s.phase_id, min(s.modality) as modality, min(s.phase_started_on) as started_on
                from v_phase_state s
               where s.user_id = p_user and v_plan.confirmed_at is not null and s.plan_id = v_plan.id
               group by s.phase_id
               order by min(s.modality)
               limit c_phases_cap) ph
        cross join lateral (select public.evaluate_phase_gates(p_user, ph.phase_id, v_today) as e) ev
    ) g;

  -- FEEL: energy per bucket (n), tag counts, wellness vs its band (eligible
  -- origins only, the rest counted). Each signal its own line; never combined.
  v_feel := jsonb_build_object(
    'energy', coalesce((
      select jsonb_object_agg(s.item, jsonb_build_object(
               'mean_7d', round(s.recent_mean, 2), 'n_7d', s.recent_n, 'baseline_n', s.baseline_n,
               'lower_than_usual', case when s.lower is null then to_jsonb('not_evaluable'::text) else to_jsonb(s.lower) end))
        from v_wellbeing_signals s where s.user_id = p_user and s.recent_n > 0), '{}'::jsonb),
    'tags', coalesce((
      select jsonb_object_agg(t.tag, jsonb_build_object('last_7d', t.last_7d, 'prior_8w', t.prior_8w))
        from (select * from v_checkin_tag_counts t where t.user_id = p_user and t.last_7d > 0
               order by t.last_7d desc, t.tag limit c_tags_cap) t), '{}'::jsonb),
    'wellness', coalesce((
      select jsonb_object_agg(w.item || ':' || w.source, jsonb_build_object(
               'mean_7d', round(w.recent_mean, 1), 'n_7d', w.recent_n,
               'band_28d', case when w.band_low is not null then jsonb_build_array(round(w.band_low, 1), round(w.band_high, 1)) end,
               'baseline_n', w.baseline_n, 'position', coalesce(w.position, 'not_evaluable')))
        from v_wellness_signals w where w.user_id = p_user and w.model_eligible and w.recent_n > 0), '{}'::jsonb),
    'wellness_withheld', (select count(*)::int from v_wellness_signals w where w.user_id = p_user and not w.model_eligible));

  -- GAPS: v_training_gaps (it already withholds the running side). ---------------
  select jsonb_build_object(
           'lifting', case when g.last_lift_on is null then to_jsonb('unknown'::text)
                           else jsonb_build_object('last_on', g.last_lift_on, 'days', g.days_since_lift, 'band', g.strength_band) end,
           'running', case when g.running_withheld then to_jsonb('withheld'::text)
                           when g.last_run_on is null then to_jsonb('unknown'::text)
                           else jsonb_build_object('last_on', g.last_run_on, 'days', g.days_since_run, 'band', g.running_band) end)
    into v_gaps
    from v_training_gaps g where g.user_id = p_user;
  v_gaps := coalesce(v_gaps, jsonb_build_object('lifting', 'unknown', 'running', 'unknown'));

  -- ADAPTATIONS: in effect or upcoming (confirmed), and waiting (not stale). ----
  select coalesce(jsonb_agg(a.j order by a.ord, a.starts_on, a.id), '[]'::jsonb) into v_adapt
    from (
      select x.id, x.starts_on, x.ord,
             jsonb_strip_nulls(jsonb_build_object('id', x.id, 'kind', x.kind, 'modality', x.modality,
               'exercise_id', case when x.exercise_id is null then null
                                   when exists (select 1 from exercises e where e.id = x.exercise_id
                                                  and (e.source <> 'custom'
                                                       or exists (select 1 from exercise_owners o
                                                                   where o.exercise_id = e.id and o.user_id = p_user)))
                                   then x.exercise_id end,
               'starts_on', x.starts_on, 'ends_on', x.ends_on, 'status', x.status)) as j
        from (
          select aa.adaptation_id as id, aa.kind, aa.modality, aa.exercise_id, aa.starts_on, aa.ends_on,
                 case when aa.in_effect then 'in_effect' else 'upcoming' end as status, 0 as ord
            from v_active_adaptations aa where aa.user_id = p_user
          union all
          select ap.proposal_id, ap.kind, ap.modality, ap.exercise_id, ap.starts_on, ap.ends_on, 'pending', 1
            from v_adaptation_proposals ap where ap.user_id = p_user and not ap.stale
        ) x
       order by x.ord, x.starts_on, x.id
       limit c_adaptations_cap
    ) a;

  -- ALLOWED TODAY: the engine's closed lists, compacted (spec 5.3). An action
  -- is its id, its range (load_kg on the step, and load_pct, the figure
  -- propose_adjustment checks), whether it is the lift's default, and the rule
  -- ids that bound it (the first is the rule that decided it). The first
  -- c_allowed_lifts_cap lifts in panel order are listed; the rest are named
  -- in not_shown (propose_adjustment still checks them, and its refusal lists
  -- their allowed loads).
  v_aa := public.guardrail_allowed_actions(p_user, 'strength', '{}'::jsonb);
  with lifts as (
    select a.value ->> 'exercise_id' as exercise_id,
           min((a.value ->> 'from_load_kg')::numeric) as from_kg, min(a.n) as first,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'id', a.value ->> 'id',
             'load_kg', a.value -> 'load_kg', 'load_pct', a.value -> 'load_pct',
             'default', case when (a.value ->> 'default')::boolean then true end,
             'bounded_by', a.value -> 'bounded_by')) order by a.n) as actions
      from jsonb_array_elements(coalesce(v_aa -> 'actions', '[]'::jsonb)) with ordinality a(value, n)
     group by a.value ->> 'exercise_id'
  ), ranked as (
    select l.*, row_number() over (order by l.first) as k from lifts l
  )
  select jsonb_build_object(
           'step_kg', v_aa -> 'params' -> 'step_kg',
           'lifts', coalesce(jsonb_agg(jsonb_build_object(
                      'exercise_id', r.exercise_id, 'from_load_kg', r.from_kg, 'actions', r.actions) order by r.first)
                      filter (where r.k <= c_allowed_lifts_cap), '[]'::jsonb),
           'not_shown', coalesce(jsonb_agg(r.exercise_id order by r.first) filter (where r.k > c_allowed_lifts_cap), '[]'::jsonb)),
         (select coalesce(array_agg(b.rule), '{}')
            from ranked s
            cross join lateral jsonb_array_elements(s.actions) x
            cross join lateral jsonb_array_elements_text(coalesce(x.value -> 'bounded_by', '[]'::jsonb)) b(rule)
           where s.k <= c_allowed_lifts_cap)
    into v_allowed, v_lift_rules
    from ranked r;
  v_allowed := jsonb_build_object('strength', coalesce(v_allowed,
                 jsonb_build_object('step_kg', v_aa -> 'params' -> 'step_kg', 'lifts', '[]'::jsonb, 'not_shown', '[]'::jsonb))
    || jsonb_build_object(
         'held', coalesce((select jsonb_agg(jsonb_build_object('rule', h.value ->> 'rule', 'outcome', h.value ->> 'outcome'))
                             from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '[]'::jsonb),
         'not_evaluable', coalesce((select jsonb_agg(jsonb_build_object('exercise_id', ne.value ->> 'exercise_id',
                                                                         'rule', ne.value ->> 'rule'))
                                      from jsonb_array_elements(coalesce(v_aa -> 'not_evaluable', '[]'::jsonb)) ne), '[]'::jsonb)));
  v_rules := v_rules || coalesce(v_lift_rules, '{}')
    || coalesce(array(select h.value ->> 'rule' from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '{}')
    || coalesce(array(select ne.value ->> 'rule' from jsonb_array_elements(coalesce(v_aa -> 'not_evaluable', '[]'::jsonb)) ne), '{}');
  v_aa := public.guardrail_allowed_actions(p_user, 'running', '{}'::jsonb);
  v_allowed := v_allowed || jsonb_build_object('running', jsonb_build_object(
    'actions', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'id', a.value ->> 'id',
               'max_km', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else a.value -> 'max_km' end,
               'max_min', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else a.value -> 'max_min' end,
               'default', case when (a.value ->> 'default')::boolean then true end,
               'bounded_by', a.value -> 'bounded_by')) order by a.n)
        from jsonb_array_elements(coalesce(v_aa -> 'actions', '[]'::jsonb)) with ordinality a(value, n)), '[]'::jsonb),
    'held', coalesce((select jsonb_agg(jsonb_build_object('rule', h.value ->> 'rule', 'outcome', h.value ->> 'outcome'))
                        from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '[]'::jsonb)));
  v_rules := v_rules || coalesce(array(select ev.value ->> 'rule'
                                         from jsonb_array_elements(coalesce(v_aa -> 'evidence', '[]'::jsonb)) ev), '{}');

  -- EVIDENCE: every rule a proposal can stand on (the shown actions' bounds,
  -- the safety verdicts, the lens's rules), once, as {id, tag, source,
  -- population, risk} (TP-13). The model cites these ids.
  select coalesce(jsonb_agg(jsonb_build_object('id', e.value ->> 'rule') || (e.value - 'rule') order by e.n), '[]'::jsonb)
    into v_evidence
    from jsonb_array_elements(public.guardrail_rules_evidence(v_rules)) with ordinality e(value, n);

  if v_load_trend = to_jsonb('unknown'::text) then v_unknown := v_unknown || 'load_trend'::text; end if;
  if v_lens = to_jsonb('none'::text) then v_unknown := v_unknown || 'goal_lens'::text; end if;
  v_unknown := v_unknown || coalesce(array(select 'anchors.' || k from jsonb_each(v_anchors) a(k, v)
                                            where jsonb_typeof(v) = 'string' order by k), '{}');

  return public.coach_state_capped(jsonb_build_object(
    'state_version', c_version,
    'as_of', v_today,
    'tz', v_tz,
    'season', v_season,
    'goal_lens', v_lens,
    'safety', v_safety,
    'load_week', v_load_week,
    'load_trend', v_load_trend,
    'run', v_run,
    'run_domains_7d', v_domains,
    'anchors', v_anchors,
    'legs', v_legs,
    'strength', v_strength,
    'flags', v_flags,
    'gates', v_gates,
    'feel_14d', v_feel,
    'fuel', 'unknown',
    'gaps', v_gaps,
    'adaptations', v_adapt,
    'outcomes', 'unknown',
    'allowed_today', v_allowed,
    'evidence', v_evidence,
    'unknown', to_jsonb(v_unknown),
    'truncated', '[]'::jsonb), c_cap_bytes);
end
$$;

comment on function public.coach_state(uuid) is
  'The coach''s state document (training-picture spec 5.2): versioned JSON (state_version 1) of '
  'the season, goal lens, safety, load, running, anchors, legs, strength, flags, gates, feel, '
  'gaps, adaptations, the allowed actions with the rule ids that bound them, and their evidence. '
  'A model read: withholds what data_origin_policy keeps from the model, counts beside every '
  'mean, no ratio or score, capped at 4 KB. Rendered by coach/context.ts; returned by MCP '
  'get_training_state. Computes on read, stores nothing.';

-- 4. GRANTS ---------------------------------------------------------------------
--
-- SECURITY INVOKER throughout. anon gets nothing: an anonymous answer would be
-- computed over no rows. coach_goal_lens is pure and keeps the same grants so
-- the native app can show the lens it was given.
do $$
declare
  f text;
begin
  foreach f in array array['coach_goal_lens(text)', 'coach_state_capped(jsonb, int)', 'coach_state(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
