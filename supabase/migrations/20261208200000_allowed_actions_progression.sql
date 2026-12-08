-- Allowed actions and the progression table (ST-126, TP-7). Branch:
-- feat/tp7-allowed-actions. Spec: docs/superpowers/specs/2026-12-07-training-
-- picture-and-coach-state.md sections 5.1-5.3, 7, 8 and 10. Decision:
-- docs/decisions.md 2026-12-08 "Allowed actions and the progression table".
--
-- Spec 5.1: code computes the numbers and the closed list of actions the
-- rules allow; the model chooses one of them and explains. This file is the
-- code half for strength progression and the long run:
--
--   gr_load_range            pure: the loads either side of a target on the
--                            lifter's step, and the same as percentages
--   gr_progression_exposure  pure: what one exposure at a prescription says
--                            (complete, rep floor, reps_max, rated sets
--                            against the target RPE)
--   gr_progression           pure: the progression table (5.3) applied to a
--                            lift's last exposures; vectored in
--                            vectors/server/guardrails.json
--   guardrail_progression_table   the table as the athlete sees it, in the
--                            spec's order, with their effective steps
--   guardrail_lift_exposures the last exposures of one lift at a prescription
--   guardrail_allowed_actions(p_user, p_kind, p_scope)   the closed list
--
-- THE STEPS ARE READ, NEVER WRITTEN HERE. +2.5% lower / +1.25% upper, -5%
-- after 2 bad exposures are TP-1's catalogue rows (20261208110000), every one
-- an unconfirmed placeholder (ST-181). The pure function takes them as
-- arguments; guardrail_allowed_actions reads them through guardrail_param, so
-- an athlete's override within bounds moves them with no change here.
--
-- THE TIE AT TARGET RPE (TP-1 left it open). Section 5.3 sends "every rated
-- set at or below target RPE" to progression.add and "at target RPE" to
-- progression.hold; at exactly target both match. The conservative reading
-- wins: a rated set AT target holds; add needs every rated set BELOW it.
-- "1 RPE or more over target" (progression.back_off's summary) is the margin
-- argument p_rpe_margin, passed as 1 by the one caller: it is a definition in
-- the rule's summary, not a section 10 placeholder, so it is not a catalogue
-- parameter (TP-1's entry: such numbers stay in the summary until the piece
-- that computes them needs them; this piece passes the summary's number).
--
-- TARGET RPE HAS NO HOME IN THE SCHEMA. prescriptions carries no target RPE
-- (a coach's "@8" lives in prescriptions.notes, the coach's cue, as text).
-- So the target is a scope input (target_rpe) a caller who knows it may pass,
-- and with none a rating has nothing to be compared with: it decides neither
-- add nor hold, and the rep rows decide (double progression at reps_max, else
-- hold). An unknown target is never read as easy, the same rule as an
-- unrated set (AGENTS.md, RPE). The MCP check passes no target, so the model
-- cannot widen its own range by naming one. A home for it is #143.
--
-- RPE nulls stay permanent: nothing here requires a rating, no mean runs over
-- the nulls (the hardest rated set is compared, a max), and an unrated set is
-- never read as easy (progression.unrated).
--
-- PRECEDENCE inside the list: safety first (guardrail_safety: illness stops
-- all strength actions; pain in lifting removes every increase and, when it
-- blocks, offers the return ramp from its verdict), then the lift's own gap
-- (gr_detraining on the days since its last exposure: 15+ days replaces the
-- table with the return load), then the table. Hold is always offered beside
-- an increase or a back-off: CONVENTION rows are visible defaults (spec 7),
-- and holding never raises a load.
--
-- Rules kept: security invoker everywhere, nothing SECURITY DEFINER, nothing
-- stored, no ratio and no composite (counts beside every value), set-derived
-- reads through v_live_sets, every rule in the output carries {tag, source,
-- population, risk} (TP-13's guardrail_evidence), the strength branch reads
-- no endurance relation (EB-19). No table changes, so no sync obligation.

-- 1. THE STEP ------------------------------------------------------------------
--
-- p_move: add (lo >= from), hold ([from, from]) or reduce (hi < from).
--   add     the two step multiples either side of the target (spec 5.3:
--           "offered as the two loads either side on the athlete's step"):
--           the one at or below from x (1 + p_lo_pct/100), the one at or
--           above from x (1 + p_hi_pct/100). A last load off the step
--           (another step, a lb plate) never makes an add lower than where
--           the lifter is.
--   reduce  both ends at or BELOW their targets: a back-off, a return after a
--           gap or after pain never offers more than its rule's percentage.
-- load_pct is the range relative to from, rounded outward to 0.01, so a
-- caller comparing a percentage never falls between the two.
create or replace function public.gr_load_range(
  p_from_kg numeric, p_move text, p_lo_pct numeric, p_hi_pct numeric, p_step_kg numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_k_lo numeric;
  v_k_hi numeric;
  v_lo numeric;
  v_hi numeric;
begin
  if p_from_kg is null or p_from_kg <= 0 then
    raise exception 'a load above zero to move from is required' using errcode = '22023';
  end if;
  if p_step_kg is null or p_step_kg <= 0 then
    raise exception 'the load step must be above zero' using errcode = '22023';
  end if;
  if p_move = 'hold' then
    v_lo := p_from_kg;
    v_hi := p_from_kg;
  elsif p_move in ('add', 'reduce') then
    if p_lo_pct is null or p_hi_pct is null or p_lo_pct > p_hi_pct
       or (p_move = 'add' and p_lo_pct < 0) or (p_move = 'reduce' and p_hi_pct >= 0) then
      raise exception '% needs a percentage range in its direction', p_move using errcode = '22023';
    end if;
    -- round(.., 9) keeps an exact multiple exact before floor and ceil.
    v_k_lo := floor(round(p_from_kg * (1 + p_lo_pct / 100) / p_step_kg, 9));
    v_k_hi := ceil(round(p_from_kg * (1 + p_hi_pct / 100) / p_step_kg, 9));
    if p_move = 'add' then
      v_lo := greatest(round(v_k_lo * p_step_kg, 2), p_from_kg);
      v_hi := greatest(round(v_k_hi * p_step_kg, 2), v_lo);
    else
      -- At or below the high target, and strictly below the last load.
      v_k_hi := least(floor(round(p_from_kg * (1 + p_hi_pct / 100) / p_step_kg, 9)),
                      ceil(round(p_from_kg / p_step_kg, 9)) - 1);
      v_k_lo := least(v_k_lo, v_k_hi);
      v_lo := round(greatest(v_k_lo, 0) * p_step_kg, 2);
      v_hi := round(greatest(v_k_hi, 0) * p_step_kg, 2);
    end if;
  else
    raise exception 'move is add, hold or reduce' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'move', p_move,
    'from_load_kg', p_from_kg,
    'step_kg', p_step_kg,
    'load_kg', jsonb_build_array(v_lo, v_hi),
    'load_pct', jsonb_build_array(floor((v_lo / p_from_kg - 1) * 10000) / 100,
                                  ceil((v_hi / p_from_kg - 1) * 10000) / 100));
end
$$;

-- 2. ONE EXPOSURE ----------------------------------------------------------------
--
-- p_exposure: {load_kg, sets, reps_min, reps_max, reps: [..], rpe: [..],
-- target_rpe} for the working sets logged at one prescription in one
-- finished session, rpe null where a set was not rated.
--   complete      at least the prescribed number of working sets
--   missed_floor  a set below reps_min
--   reps_hit      complete and no set below reps_min
--   at_reps_max   complete and every set at reps_max or more
--   comparable    a target RPE is known and at least one set is rated
--   hardest_rpe   the highest rated set (a max, never a mean over nulls)
--   over_target   comparable and hardest >= target + margin
--   at_target     comparable, hardest >= target, not over
--   below_target  comparable and hardest < target
--   bad           missed_floor or over_target (progression.back_off's test)
create or replace function public.gr_progression_exposure(p_exposure jsonb, p_rpe_margin numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_sets int := (p_exposure ->> 'sets')::int;
  v_min int := (p_exposure ->> 'reps_min')::int;
  v_max int := (p_exposure ->> 'reps_max')::int;
  v_target numeric := (p_exposure ->> 'target_rpe')::numeric;
  v_done int;
  v_missed boolean;
  v_all_max boolean;
  v_rated int;
  v_hardest numeric;
  v_complete boolean;
  v_comparable boolean;
  v_over boolean;
begin
  if jsonb_typeof(p_exposure) is distinct from 'object' or jsonb_typeof(p_exposure -> 'reps') is distinct from 'array'
     or v_sets is null or v_sets < 1 or v_min is null or v_min < 1 or v_max is null or v_max < v_min then
    raise exception 'an exposure needs sets, reps_min <= reps_max and a reps array' using errcode = '22023';
  end if;
  if p_exposure ? 'rpe' and jsonb_typeof(p_exposure -> 'rpe') <> 'null'
     and (jsonb_typeof(p_exposure -> 'rpe') <> 'array'
          or jsonb_array_length(p_exposure -> 'rpe') <> jsonb_array_length(p_exposure -> 'reps')) then
    raise exception 'rpe is one entry per set, null where unrated' using errcode = '22023';
  end if;
  if p_rpe_margin is null or p_rpe_margin <= 0 then
    raise exception 'the RPE margin must be above zero' using errcode = '22023';
  end if;
  select count(*)::int, coalesce(bool_or(r::int < v_min), false), coalesce(bool_and(r::int >= v_max), false)
    into v_done, v_missed, v_all_max
    from jsonb_array_elements_text(p_exposure -> 'reps') as x(r);
  select count(*)::int, max(x.value::text::numeric)
    into v_rated, v_hardest
    from jsonb_array_elements(case when jsonb_typeof(p_exposure -> 'rpe') = 'array'
                                   then p_exposure -> 'rpe' else '[]'::jsonb end) x
   where jsonb_typeof(x.value) = 'number';
  v_complete := v_done >= v_sets;
  v_comparable := v_target is not null and v_rated > 0;
  v_over := v_comparable and v_hardest >= v_target + p_rpe_margin;
  return jsonb_build_object(
    'sets_prescribed', v_sets,
    'sets_done', v_done,
    'reps_min', v_min,
    'reps_max', v_max,
    'complete', v_complete,
    'missed_floor', v_missed,
    'reps_hit', v_complete and not v_missed,
    'at_reps_max', v_complete and v_all_max,
    'rated_sets', v_rated,
    'target_rpe', v_target,
    'comparable', v_comparable,
    'hardest_rpe', v_hardest,
    'over_target', v_over,
    'at_target', v_comparable and v_hardest >= v_target and not v_over,
    'below_target', v_comparable and v_hardest < v_target,
    'bad', v_missed or v_over);
end
$$;

-- 3. THE PROGRESSION TABLE (spec 5.3), applied to the newest exposure ------------
--
-- p_exposures: newest first, at least one; the newest needs a load above
-- zero (bodyweight work progresses by reps, which the table does not cover).
-- p_body: lower (squat, hinge, single-leg, calf) or upper.
--
--   bad, and bad on p_bad_exposures in a row   back_off: reduce by
--                                              p_cut_pct, fatigue flag (warn)
--   bad, fewer in a row                         hold (back_off counting)
--   not every prescribed set logged             hold (progression.hold: add
--                                              and double need every set)
--   comparable, every rated set below target    add: +p_lower_pct / +p_upper_pct
--   comparable, hardest at target (< margin)    hold
--   not comparable, every set at reps_max       double: add's step, no rating
--   not comparable, reps_max not reached        unrated: hold
create or replace function public.gr_progression(
  p_body text, p_exposures jsonb, p_step_kg numeric,
  p_lower_pct numeric, p_upper_pct numeric, p_cut_pct numeric, p_bad_exposures int, p_rpe_margin numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_last jsonb;
  v_c jsonb;
  v_from numeric;
  v_pct numeric;
  v_run int := 0;
  v_e jsonb;
  v_extra jsonb;
  v_sets text;
begin
  if p_body is null or p_body not in ('lower', 'upper') then
    raise exception 'body is lower or upper' using errcode = '22023';
  end if;
  if jsonb_typeof(p_exposures) is distinct from 'array' or jsonb_array_length(p_exposures) = 0 then
    raise exception 'the progression table needs at least one exposure' using errcode = '22023';
  end if;
  if p_bad_exposures is null or p_bad_exposures < 1 or p_cut_pct is null or p_cut_pct <= 0
     or p_lower_pct is null or p_lower_pct <= 0 or p_upper_pct is null or p_upper_pct <= 0 then
    raise exception 'the progression steps must be above zero' using errcode = '22023';
  end if;
  v_last := p_exposures -> 0;
  v_from := (v_last ->> 'load_kg')::numeric;
  if v_from is null or v_from <= 0 then
    raise exception 'the last exposure needs a load above zero (bodyweight work progresses by reps)'
      using errcode = '22023';
  end if;
  v_c := public.gr_progression_exposure(v_last, p_rpe_margin);
  v_pct := case p_body when 'lower' then p_lower_pct else p_upper_pct end;
  for v_e in select x.value from jsonb_array_elements(p_exposures) with ordinality x(value, n) order by x.n loop
    exit when not (public.gr_progression_exposure(v_e, p_rpe_margin) ->> 'bad')::boolean;
    v_run := v_run + 1;
  end loop;
  v_extra := jsonb_build_object('body', p_body, 'exposure', v_c, 'bad_in_a_row', v_run, 'fatigue_flag', false);
  v_sets := format('%s x %s', v_c ->> 'sets_prescribed',
                   case when v_c ->> 'reps_min' = v_c ->> 'reps_max' then v_c ->> 'reps_min'
                        else (v_c ->> 'reps_min') || '-' || (v_c ->> 'reps_max') end);

  if (v_c ->> 'bad')::boolean then
    if v_run >= p_bad_exposures then
      return public.gr_verdict('progression.back_off', 'warn',
        format('%s bad exposures in a row (%s): -%s%% from %s kg, and the fatigue flag.',
               v_run,
               case when (v_c ->> 'missed_floor')::boolean then 'the last missed the rep floor of ' || v_sets
                    else format('the last had a set at RPE %s, %s or more over target %s',
                                v_c ->> 'hardest_rpe', p_rpe_margin, v_c ->> 'target_rpe') end,
               p_cut_pct, v_from),
        public.gr_load_range(v_from, 'reduce', -p_cut_pct, -p_cut_pct, p_step_kg)
          || v_extra || jsonb_build_object('fatigue_flag', true));
    end if;
    return public.gr_verdict('progression.back_off', 'ok',
      format('%s of %s bad exposures in a row (%s): hold %s kg; another in a row backs off %s%%.',
             v_run, p_bad_exposures,
             case when (v_c ->> 'missed_floor')::boolean then 'missed the rep floor of ' || v_sets
                  else format('a set at RPE %s, %s or more over target %s',
                              v_c ->> 'hardest_rpe', p_rpe_margin, v_c ->> 'target_rpe') end,
             v_from, p_cut_pct),
      public.gr_load_range(v_from, 'hold', null, null, p_step_kg) || v_extra);
  end if;

  if not (v_c ->> 'reps_hit')::boolean then
    return public.gr_verdict('progression.hold', 'ok',
      format('Not every prescribed set was logged (%s of %s): hold %s kg; a step needs every set.',
             v_c ->> 'sets_done', v_c ->> 'sets_prescribed', v_from),
      public.gr_load_range(v_from, 'hold', null, null, p_step_kg) || v_extra);
  end if;

  if (v_c ->> 'comparable')::boolean then
    if (v_c ->> 'below_target')::boolean then
      return public.gr_verdict('progression.add', 'ok',
        format('Every set of %s hit and every rated set below target RPE %s (hardest %s): +%s%% (%s body) from %s kg.',
               v_sets, v_c ->> 'target_rpe', v_c ->> 'hardest_rpe', v_pct, p_body, v_from),
        public.gr_load_range(v_from, 'add', v_pct, v_pct, p_step_kg) || v_extra);
    end if;
    return public.gr_verdict('progression.hold', 'ok',
      format('Reps hit with the hardest rated set at target RPE %s (RPE %s): hold %s kg. A set at target holds; add needs every rated set below it.',
             v_c ->> 'target_rpe', v_c ->> 'hardest_rpe', v_from),
      public.gr_load_range(v_from, 'hold', null, null, p_step_kg) || v_extra);
  end if;

  if (v_c ->> 'at_reps_max')::boolean then
    return public.gr_verdict('progression.double', 'ok',
      format('Every set of %s reached reps_max with no rating to compare: double progression, +%s%% (%s body) from %s kg.',
             v_sets, v_pct, p_body, v_from),
      public.gr_load_range(v_from, 'add', v_pct, v_pct, p_step_kg) || v_extra);
  end if;
  return public.gr_verdict('progression.unrated', 'ok',
    format('Reps hit, reps_max not reached and %s: hold %s kg. Unrated is never read as easy.',
           case when (v_c ->> 'rated_sets')::int > 0 then 'no target RPE to compare the ratings with'
                else 'RPE not given' end,
           v_from),
    public.gr_load_range(v_from, 'hold', null, null, p_step_kg) || v_extra);
end
$$;

-- 4. THE TABLE THE ATHLETE SEES --------------------------------------------------
--
-- The five rows in the spec's order, each with what triggers it and what it
-- offers in the athlete's own numbers, the rule's evidence, and per parameter
-- its default, effective value, bounds and whether an override set it. The
-- catalogue summaries keep the spec's words (TP-1); `when` says the tie as
-- settled here.
create or replace function public.guardrail_progression_table(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_cat jsonb := public.guardrail_catalogue();
  v_lower numeric;
  v_upper numeric;
  v_cut numeric;
  v_bad numeric;
  v_rows jsonb := '[]'::jsonb;
  v_row record;
  v_params jsonb;
  v_p record;
  v_eff numeric;
  v_ev jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_lower := public.guardrail_param(p_user, 'progression.add', 'lower_pct');
  v_upper := public.guardrail_param(p_user, 'progression.add', 'upper_pct');
  v_cut := public.guardrail_param(p_user, 'progression.back_off', 'cut_pct');
  v_bad := public.guardrail_param(p_user, 'progression.back_off', 'exposures');
  for v_row in
    select * from (values
      (1, 'progression.add',
       'Every prescribed set hit the rep floor and every rated set was BELOW the target RPE (a set at exactly target holds).',
       format('+%s%% lower body (squat, hinge, single-leg, calf) / +%s%% upper, offered as the two loads either side on the step.', v_lower, v_upper)),
      (2, 'progression.double',
       'Every set reached reps_max, and RPE was not given or there is no target RPE to compare it with.',
       format('The same step as progression.add (+%s%% / +%s%%): reaching the rep ceiling is a measurement.', v_lower, v_upper)),
      (3, 'progression.hold',
       'Reps hit with the hardest rated set at the target RPE (or less than 1 over it), or not every prescribed set logged.',
       'Hold the load.'),
      (4, 'progression.unrated',
       'Reps hit, RPE not given (or no target RPE), reps_max not reached.',
       'Hold: unrated is never read as easy.'),
      (5, 'progression.back_off',
       format('Missed the rep floor, or a rated set 1 RPE or more over target, on %s exposures in a row.', v_bad),
       format('-%s%% and the fatigue flag. Fewer bad exposures in a row hold.', v_cut))
    ) as t(n, rule_key, when_text, next_text)
    order by n
  loop
    v_params := '{}'::jsonb;
    for v_p in select key, value from jsonb_each(v_cat -> v_row.rule_key -> 'params') loop
      v_eff := public.guardrail_param(p_user, v_row.rule_key, v_p.key);
      v_params := v_params || jsonb_build_object(v_p.key, jsonb_build_object(
        'default', (v_p.value ->> 'default')::numeric,
        'effective', v_eff,
        'min', (v_p.value ->> 'min')::numeric,
        'max', (v_p.value ->> 'max')::numeric,
        'overridden', v_eff is distinct from (v_p.value ->> 'default')::numeric));
    end loop;
    v_ev := public.guardrail_evidence(v_row.rule_key);
    v_rows := v_rows || jsonb_build_object(
      'position', v_row.n,
      'rule', v_row.rule_key,
      'when', v_row.when_text,
      'next', v_row.next_text,
      'summary', v_cat -> v_row.rule_key ->> 'summary',
      'tag', v_ev ->> 'tag',
      'source', v_ev ->> 'source',
      'population', v_ev ->> 'population',
      'risk', v_ev ->> 'risk',
      'overridable', v_params <> '{}'::jsonb,
      'params', v_params);
  end loop;
  return v_rows;
end
$$;

-- 5. ONE LIFT'S LAST EXPOSURES ----------------------------------------------------
--
-- An exposure is one FINISHED session's working sets of the lift logged
-- against a working, reps-tracked prescription of that same lift. A session
-- with several such prescriptions (a top set and back-off sets) counts its
-- heaviest one. Its load is the lowest working load at that prescription:
-- the load every set carried. Sets come from v_live_sets (voids and
-- discarded sessions excluded). Newest first, at most p_limit.
--
-- The per-set arrays are built only for the exposures returned: aggregating
-- every exposure in the lift's history first cost the whole-panel call about
-- 860 ms on view-perf's dataset (~28,000 sets, PGlite); this shape, ~240 ms.
create or replace function public.guardrail_lift_exposures(
  p_user uuid, p_exercise_id text, p_limit int, p_target_rpe numeric default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_out jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  with px as (
    select s.session_id, s.prescription_id,
           min(s.performed_at) as performed_at,
           min(s.load_kg) as load_kg
      from v_live_sets s
      join sessions ss on ss.id = s.session_id and ss.user_id = p_user
     where s.user_id = p_user
       and s.exercise_id = p_exercise_id
       and s.set_type = 'working'
       and s.prescription_id is not null
       and ss.ended_at is not null
     group by s.session_id, s.prescription_id
  ), top as (
    select px.*, p.sets, p.reps_min, p.reps_max,
           row_number() over (partition by px.session_id
                              order by px.load_kg desc, p.position, p.id) as n
      from px
      join prescriptions p on p.id = px.prescription_id
     where p.user_id = p_user
       and p.exercise_id = p_exercise_id
       and p.set_type = 'working'
       and p.tracking = 'reps'
  ), recent as (
    select * from top where n = 1 order by performed_at desc limit greatest(coalesce(p_limit, 1), 1)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'session_id', r.session_id,
           'prescription_id', r.prescription_id,
           'performed_on', (r.performed_at at time zone public.app_tz(p_user))::date,
           'load_kg', r.load_kg,
           'sets', r.sets,
           'reps_min', r.reps_min,
           'reps_max', r.reps_max,
           'reps', w.reps,
           'rpe', w.rpe,
           'target_rpe', p_target_rpe) order by r.performed_at desc), '[]'::jsonb)
    into v_out
    from recent r
    cross join lateral (
      select jsonb_agg(s.reps order by s.set_index, s.performed_at, s.id) as reps,
             jsonb_agg(s.rpe order by s.set_index, s.performed_at, s.id) as rpe
        from v_live_sets s
       where s.user_id = p_user and s.session_id = r.session_id
         and s.prescription_id = r.prescription_id and s.exercise_id = p_exercise_id
         and s.set_type = 'working') w;
  return v_out;
end
$$;

-- 6. THE ALLOWED ACTIONS ------------------------------------------------------------
--
-- guardrail_allowed_actions(p_user, p_kind, p_scope) -> {
--   kind, on, actions: [...], held: [verdicts that removed or capped actions],
--   not_evaluable: [verdicts, one per lift that could not be judged],
--   params: {the numbers used}, evidence: [{rule, tag, source, population,
--   risk}] for every rule the answer names }
--
-- kind 'strength'. scope (all optional): exercise_id (one lift; otherwise
-- every lift on the Strength panel, v_primary_lifts), target_rpe (5-10 in
-- half points, the sets.rpe scale), step_kg (the lifter's step; default
-- 2.5 kg, the server's plate rounding in v_resolved_prescriptions). One lift's
-- actions, the first its default:
--   <exercise_id>.next         the table's answer (gr_progression)
--   <exercise_id>.hold         beside an increase or a back-off
--   <exercise_id>.gap_return   gr_detraining's load for the days since the
--                              lift's last exposure: the default from 15
--                              days (the table is not offered: its exposure
--                              is stale), an alternative at 8-14
--   <exercise_id>.pain_return  pain in lifting over its threshold: the return
--                              ramp its verdict names, the default
-- kind 'running'. scope: none. One action, long_run: the longest run the
-- spike cap allows today (guardrail_run_baseline), unless safety holds
-- running.
--
-- Each action carries its rule's verdict fields (rule, tag, precedence,
-- outcome, reason, evidence), bounded_by (every rule whose numbers set it)
-- and default. A strength action's load is load_kg [low, high] and load_pct
-- relative to from_load_kg.
create or replace function public.guardrail_allowed_actions(
  p_user uuid, p_kind text, p_scope jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  -- progression.back_off's "1 RPE or more over target" (its summary; see the
  -- header): the definition of over target, not a placeholder.
  c_rpe_margin constant numeric := 1;
  -- The default step: the server's plate rounding (v_resolved_prescriptions
  -- .plate_load_kg). exercise_prefs.load_step_kg is presentation only and
  -- no derived read uses it (20261001000000); a caller passes step_kg.
  c_default_step constant numeric := 2.5;
  v_scope jsonb := coalesce(p_scope, '{}'::jsonb);
  v_key text;
  v_today date;
  v_safety jsonb;
  v_actions jsonb := '[]'::jsonb;
  v_held jsonb := '[]'::jsonb;
  v_not jsonb := '[]'::jsonb;
  v_params jsonb := '{}'::jsonb;
  v_rules text[];
  v_exercise text;
  v_target numeric;
  v_step numeric := c_default_step;
  v_lower numeric;
  v_upper numeric;
  v_cut numeric;
  v_bad int;
  v_lift record;
  v_info jsonb;
  v_exp jsonb;
  v_from numeric;
  v_on date;
  v_days int;
  v_body text;
  v_prog jsonb;
  v_detr jsonb;
  v_gap jsonb;
  v_pct jsonb;
  v_lo numeric;
  v_hi numeric;
  v_lifting jsonb;
  v_lift_actions jsonb;
  v_base jsonb;
  v_v jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  if p_kind is null or p_kind not in ('strength', 'running') then
    raise exception 'kind is strength or running' using errcode = '22023';
  end if;
  if jsonb_typeof(v_scope) <> 'object' then
    raise exception 'scope is a JSON object' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(v_scope) loop
    if not (v_key = any (case p_kind when 'strength' then array['exercise_id', 'target_rpe', 'step_kg']
                                     else array[]::text[] end)) then
      raise exception 'unknown % scope key %', p_kind, v_key using errcode = '22023';
    end if;
  end loop;
  v_today := public.guardrail_today(p_user);
  v_safety := public.guardrail_safety(p_user, v_today);

  if p_kind = 'running' then
    if (v_safety ->> 'blocks_running')::boolean then
      select coalesce(jsonb_agg(x.value), '[]'::jsonb) into v_held
        from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' in ('block', 'refer')
         and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever');
    else
      v_base := public.guardrail_run_baseline(p_user, v_today);
      v_v := public.gr_verdict('spike_cap', 'ok',
        format('The longest run allowed today: %s km or %s min (the spike cap over a 30-day longest of %s km, %s min; races excluded; the floor always allowed).',
               v_base ->> 'next_allowed_km', v_base ->> 'next_allowed_min',
               coalesce(v_base ->> 'max_km', '0'), coalesce(v_base ->> 'max_min', '0')),
        jsonb_build_object(
          'max_km', (v_base ->> 'next_allowed_km')::numeric,
          'max_min', (v_base ->> 'next_allowed_min')::numeric,
          'baseline', jsonb_build_object('runs', v_base -> 'runs', 'max_km', v_base -> 'max_km',
                                         'max_min', v_base -> 'max_min', 'window_from', v_base -> 'window_from',
                                         'window_to', v_base -> 'window_to')));
      v_actions := jsonb_build_array(v_v || jsonb_build_object(
        'id', 'long_run', 'modality', 'running', 'default', true,
        'bounded_by', jsonb_build_array('spike_cap', 'spike_cap.duration', 'spike_cap.floor', 'spike_cap.exclude_events')));
    end if;
  else
    -- Strength scope.
    if v_scope ? 'exercise_id' then
      if jsonb_typeof(v_scope -> 'exercise_id') <> 'string' then
        raise exception 'exercise_id is a string' using errcode = '22023';
      end if;
      v_exercise := v_scope ->> 'exercise_id';
      -- Visible to this athlete: public, or their own custom lift. Another
      -- athlete's private lift reads exactly like one that does not exist.
      if not exists (select 1 from exercises e
                      where e.id = v_exercise
                        and (e.source <> 'custom'
                             or exists (select 1 from exercise_owners o
                                         where o.exercise_id = e.id and o.user_id = p_user))) then
        raise exception 'exercise % is not in the athlete''s library', v_exercise using errcode = '22023';
      end if;
    end if;
    if v_scope ? 'target_rpe' then
      if jsonb_typeof(v_scope -> 'target_rpe') <> 'number' then
        raise exception 'target_rpe is a number' using errcode = '22023';
      end if;
      v_target := (v_scope ->> 'target_rpe')::numeric;
      if v_target < 5 or v_target > 10 or v_target * 2 <> trunc(v_target * 2) then
        raise exception 'target_rpe is 5 to 10 in half points (the sets.rpe scale)' using errcode = '22023';
      end if;
    end if;
    if v_scope ? 'step_kg' then
      if jsonb_typeof(v_scope -> 'step_kg') <> 'number' then
        raise exception 'step_kg is a number' using errcode = '22023';
      end if;
      v_step := (v_scope ->> 'step_kg')::numeric;
      if v_step <= 0 or v_step > 100 then
        raise exception 'step_kg is above 0 and at most 100 (exercise_prefs.load_step_kg''s bounds)'
          using errcode = '22023';
      end if;
    end if;
    v_lower := public.guardrail_param(p_user, 'progression.add', 'lower_pct');
    v_upper := public.guardrail_param(p_user, 'progression.add', 'upper_pct');
    v_cut := public.guardrail_param(p_user, 'progression.back_off', 'cut_pct');
    v_bad := public.guardrail_param(p_user, 'progression.back_off', 'exposures')::int;
    v_params := jsonb_build_object('lower_pct', v_lower, 'upper_pct', v_upper, 'cut_pct', v_cut,
                                   'bad_exposures', v_bad, 'rpe_margin', c_rpe_margin, 'step_kg', v_step,
                                   'target_rpe', v_target);
    v_lifting := v_safety -> 'lifting';
    if jsonb_typeof(v_lifting) is distinct from 'object' or v_lifting ->> 'outcome' not in ('warn', 'block') then
      v_lifting := null;
    end if;

    if (v_safety ->> 'blocks_training')::boolean then
      -- Fever or chest symptoms: no training, so no strength action at all.
      select coalesce(jsonb_agg(x.value), '[]'::jsonb) into v_held
        from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' = 'block' and x.value ->> 'rule' = 'illness.fever';
    else
      if v_lifting is not null then
        v_held := jsonb_build_array(v_lifting);
      end if;
      for v_lift in
        with ids as (
          select v_exercise as exercise_id, 0::bigint as ord where v_exercise is not null
          union all
          select pl.exercise_id, row_number() over (order by pl.slot nulls last, pl.exercise_id)
            from v_primary_lifts pl
           where v_exercise is null and pl.user_id = p_user
        )
        select e.id as exercise_id, e.name as exercise_name,
               public.exercise_pattern(e.name, e.primary_muscles, e.category) as pattern
          from ids
          join exercises e on e.id = ids.exercise_id
         where e.source <> 'custom'
            or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = p_user)
         order by ids.ord
      loop
        v_body := case when v_lift.pattern in ('squat', 'hinge', 'single_leg', 'calf') then 'lower' else 'upper' end;
        v_info := jsonb_build_object('modality', 'strength', 'exercise_id', v_lift.exercise_id,
                                     'exercise_name', v_lift.exercise_name, 'pattern', v_lift.pattern, 'body', v_body);
        v_exp := public.guardrail_lift_exposures(p_user, v_lift.exercise_id, v_bad, v_target);
        if jsonb_array_length(v_exp) = 0 then
          v_not := v_not || (public.gr_verdict('progression.unrated', 'ok',
            'No finished session with working sets logged at a reps prescription of this lift: nothing to progress from.')
            || v_info);
          continue;
        end if;
        v_from := (v_exp -> 0 ->> 'load_kg')::numeric;
        v_on := (v_exp -> 0 ->> 'performed_on')::date;
        v_days := v_today - v_on;
        v_info := v_info || jsonb_build_object('last_exposure_on', v_on, 'days_since', v_days);
        if v_from <= 0 then
          v_not := v_not || (public.gr_verdict('progression.unrated', 'ok',
            'Bodyweight at the last exposure: no load to progress from (bodyweight work progresses by reps).')
            || v_info);
          continue;
        end if;

        v_lift_actions := '[]'::jsonb;
        -- The lift's own gap, read as a stop of everything (the conservative
        -- band): a lift rotated out for three weeks comes back reduced too.
        v_detr := public.gr_detraining(v_days, 'total_inactivity', 'strength');
        v_pct := v_detr -> 'load_pct';
        v_gap := null;
        if v_pct is not null then
          if jsonb_typeof(v_pct) = 'array' then
            v_lo := (v_pct ->> 0)::numeric; v_hi := (v_pct ->> 1)::numeric;
          else
            v_lo := (v_pct #>> '{}')::numeric; v_hi := v_lo;
          end if;
          v_gap := public.gr_verdict('detraining', v_detr ->> 'outcome',
            format('%s days since this lift''s last exposure: %s at about %s%% of %s kg.',
                   v_days,
                   case v_detr ->> 'action' when 'continue' then 'continue'
                                            when 'first_session_reduced' then 'the first session back'
                                            else 'restart the phase' end,
                   case when v_lo = v_hi then v_lo::text else v_lo || '-' || v_hi end,
                   v_from),
            public.gr_load_range(v_from, 'reduce', v_lo - 100, v_hi - 100, v_step)
              || jsonb_build_object('band', v_detr -> 'band', 'detraining_action', v_detr -> 'action'))
            || jsonb_build_object('id', v_lift.exercise_id || '.gap_return',
                                  'bounded_by', jsonb_build_array('detraining'));
        end if;
        if v_detr ->> 'action' <> 'continue' and v_gap is not null then
          -- 15 days or more since the lift: the return load, and only that.
          v_lift_actions := jsonb_build_array(v_gap);
        else
          v_prog := public.gr_progression(v_body, v_exp, v_step, v_lower, v_upper, v_cut, v_bad, c_rpe_margin);
          v_lift_actions := jsonb_build_array(v_prog || jsonb_build_object(
            'id', v_lift.exercise_id || '.next',
            'bounded_by', to_jsonb(array_remove(array[
              v_prog ->> 'rule',
              case when v_prog ->> 'rule' = 'progression.double' then 'progression.add' end,
              'detraining'], null))));
          if v_prog ->> 'move' <> 'hold' then
            v_lift_actions := v_lift_actions || (public.gr_verdict('progression.hold', 'ok',
              format('Hold %s kg instead of the table''s step: holding never raises a load.', v_from),
              public.gr_load_range(v_from, 'hold', null, null, v_step))
              || jsonb_build_object('id', v_lift.exercise_id || '.hold',
                                    'bounded_by', jsonb_build_array('progression.hold')));
          end if;
          if v_gap is not null then
            -- 8-14 days since the lift: "continue at about 95%" is offered too.
            v_lift_actions := v_lift_actions || v_gap;
          end if;
        end if;

        if v_lifting is not null then
          -- Pain in lifting outranks progression: nothing that raises a load.
          select coalesce(jsonb_agg(a.value || jsonb_build_object(
                   'bounded_by', (a.value -> 'bounded_by') || '["pain.lifting"]'::jsonb) order by a.n), '[]'::jsonb)
            into v_lift_actions
            from jsonb_array_elements(v_lift_actions) with ordinality a(value, n)
           where (a.value -> 'load_kg' ->> 1)::numeric <= v_from;
          if v_lifting ->> 'outcome' = 'block' then
            v_pct := coalesce(v_lifting -> 'return_ramp_pct', '[]'::jsonb);
            v_lift_actions := jsonb_build_array(
              public.gr_verdict('pain.lifting', 'warn',
                format('Pain in lifting over its threshold: stop the exercise that hurts; return from %s-%s%% of the previous working load (%s kg).',
                       v_pct ->> 0, v_pct ->> 1, v_from),
                public.gr_load_range(v_from, 'reduce', (v_pct ->> 0)::numeric - 100, (v_pct ->> 1)::numeric - 100, v_step))
              || jsonb_build_object('id', v_lift.exercise_id || '.pain_return',
                                    'bounded_by', jsonb_build_array('pain.lifting')))
              || v_lift_actions;
          end if;
        end if;

        -- The first action is the lift's default.
        select coalesce(jsonb_agg(v_info || a.value || jsonb_build_object('default', a.n = 1) order by a.n), '[]'::jsonb)
          into v_lift_actions
          from jsonb_array_elements(v_lift_actions) with ordinality a(value, n);
        v_actions := v_actions || v_lift_actions;
      end loop;
    end if;
  end if;

  select array_agg(r order by r) into v_rules
    from (select jsonb_array_elements_text(a.value -> 'bounded_by') as r from jsonb_array_elements(v_actions) a
          union
          select a.value ->> 'rule' from jsonb_array_elements(v_actions) a
          union
          select h.value ->> 'rule' from jsonb_array_elements(v_held) h
          union
          select n.value ->> 'rule' from jsonb_array_elements(v_not) n) x
   where r is not null;
  return jsonb_build_object(
    'kind', p_kind,
    'on', v_today,
    'actions', v_actions,
    'held', v_held,
    'not_evaluable', v_not,
    'params', v_params,
    'evidence', public.guardrail_rules_evidence(coalesce(v_rules, '{}'::text[])));
end
$$;

comment on function public.guardrail_allowed_actions(uuid, text, jsonb) is
  'The closed list of actions the rules allow (training-picture spec 5.1-5.3): strength, per lift, the '
  'progression table applied to its last exposure at a prescription, capped by safety and the lift''s '
  'gap; running, the longest run the spike cap allows. The model chooses one; the MCP server refuses a '
  'one-lift load change outside them. Every action carries its rule''s {tag, source, population, risk}.';
comment on function public.guardrail_progression_table(uuid) is
  'The progression table (training-picture spec 5.3) in the spec''s order with the athlete''s '
  'effective steps: CONVENTION, athlete-visible, overridable within bounds. Every number is an '
  'unconfirmed placeholder until ST-181.';

-- 7. GRANTS ---------------------------------------------------------------------
--
-- As the other engine reads (20261207060200): invoker, anon nothing, the
-- signed-in athlete about themselves (guardrail_assert_caller) and the
-- service role (the MCP server, which passes db.ownerId). The gr_* functions
-- are pure, read no table, and keep the default grants like every gr_*.
do $$
declare
  f text;
begin
  foreach f in array array[
    'guardrail_progression_table(uuid)',
    'guardrail_lift_exposures(uuid, text, int, numeric)',
    'guardrail_allowed_actions(uuid, text, jsonb)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
