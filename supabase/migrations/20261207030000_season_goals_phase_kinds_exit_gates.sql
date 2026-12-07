-- Seasons, phase kinds and exit gates (ST-98). Branch: feat/seasons-schema.
--
-- The adaptive-training spec (docs/superpowers/specs/2026-12-06-adaptive-
-- training-design.md, sections 4 to 6 and 12) makes `training_plans` a SEASON:
-- goals with an A/B/C priority, phases that say what kind of block they are
-- and which modality they train, and typed exit gates that say when a phase is
-- done. This migration is the vocabulary. Phase STATE is not here and is never
-- stored on a phase: it is derived from `phase_transitions` (20261207030100).
--
-- Everything is additive. Existing plans keep working unchanged:
--   * every new column is nullable or has a default that means "unset";
--   * a legacy phase gets modality 'both', which conflicts with every other
--     phase of its plan exactly as the old no-overlap rule did;
--   * replace_training_plan (set_training_plan) names none of the new columns,
--     so it writes the defaults.

-- 1. THE EXIT-GATE CATALOGUE --------------------------------------------------
--
-- A CLOSED vocabulary (spec section 6). Each gate is expressed as counts or
-- measured changes, never a done/planned ratio, so there is no gate here that
-- could be one. The catalogue is data in one immutable function so the
-- validator below, validate-db and the MCP layer's copy
-- (supabase/functions/mcp-server/lib/seasons.ts, checked against this by
-- validate-db) all read one list.
--
-- Per gate: the modality it applies to ('strength', 'running' or 'either'),
-- and its parameters with a type and bounds. 'req' marks a required parameter;
-- 'exactly_one' and 'at_least_one' name parameter groups; 'ordered' says the
-- first parameter may not exceed the second.
--
-- Bounds that carry evidence:
--   e1rm_gain.min_gain_pct >= 5: single-session e1RM changes under 5% are
--     noise (1RM test-retest CV about 4%, Grgic 2020). A gate below the noise
--     floor would pass on noise, so it is not expressible.
--   e1rm_gain.max_reps <= 8: the e1RM estimate is taken from sets of <= 8 reps
--     (v_e1rm's window).
--   rpe_drop_at_load.min_drop >= 1: the gate is "RPE down >= 1".
create or replace function public.exit_gate_catalogue()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select $json${
    "sessions_done": {"modality": "either", "params": {
      "count":        {"t": "int", "min": 1, "max": 60, "req": true},
      "window_weeks": {"t": "int", "min": 1, "max": 12}}},
    "stage_completed": {"modality": "running", "params": {
      "max_session_rpe": {"t": "num", "min": 1, "max": 10}}},
    "long_run_reached": {"modality": "running", "params": {
      "distance_km":  {"t": "num", "min": 0.1, "max": 400},
      "duration_min": {"t": "int", "min": 1, "max": 3000}},
      "exactly_one": ["distance_km", "duration_min"]},
    "no_reported_pain": {"modality": "either", "params": {
      "max_pain": {"t": "int", "min": 0, "max": 10},
      "days":     {"t": "int", "min": 1, "max": 60}}},
    "retest_not_regressed": {"modality": "running", "params": {
      "test": {"t": "enum", "values": ["critical_speed", "time_trial"], "req": true}}},
    "e1rm_gain": {"modality": "strength", "params": {
      "exercise_id":  {"t": "id", "req": true},
      "min_gain_pct": {"t": "num", "min": 5, "max": 50},
      "max_reps":     {"t": "int", "min": 1, "max": 8}}},
    "rep_pr_at_load": {"modality": "strength", "params": {
      "exercise_id": {"t": "id", "req": true},
      "load_kg":     {"t": "num", "min": 0.5, "max": 1000, "req": true}}},
    "rpe_drop_at_load": {"modality": "strength", "params": {
      "exercise_id": {"t": "id", "req": true},
      "load_kg":     {"t": "num", "min": 0.5, "max": 1000, "req": true},
      "reps":        {"t": "int", "min": 1, "max": 30, "req": true},
      "min_drop":    {"t": "num", "min": 1, "max": 5}}},
    "working_sets_done": {"modality": "strength", "params": {
      "min_sets": {"t": "int", "min": 1, "max": 500}}},
    "key_session_done": {"modality": "either", "params": {
      "label":    {"t": "text", "max": 120, "req": true},
      "event_id": {"t": "uuid"}}},
    "no_red_flags": {"modality": "either", "params": {}},
    "time_in_phase": {"modality": "either", "params": {
      "min_weeks": {"t": "int", "min": 0, "max": 52},
      "max_weeks": {"t": "int", "min": 1, "max": 52}},
      "at_least_one": ["min_weeks", "max_weeks"],
      "ordered": ["min_weeks", "max_weeks"]}
  }$json$::jsonb
$$;

comment on function public.exit_gate_catalogue() is
  'The closed exit-gate vocabulary (adaptive-training spec section 6): gate name -> '
  'modality and typed parameters. Read by exit_gates_valid; the MCP layer''s copy is '
  'checked against it by validate-db. Adding a gate is a migration and a decision entry.';

-- One gate object against its catalogue entry and the phase's modality.
create or replace function public.exit_gate_valid(p_gate jsonb, p_modality text)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_spec jsonb;
  v_param jsonb;
  v_kv record;
  v_n numeric;
  v_s text;
  v_present int;
begin
  if p_gate is null or jsonb_typeof(p_gate) <> 'object'
     or jsonb_typeof(p_gate -> 'gate') is distinct from 'string' then
    return false;
  end if;
  v_spec := public.exit_gate_catalogue() -> (p_gate ->> 'gate');
  if v_spec is null then
    return false;
  end if;
  -- A strength gate on a running phase (or the reverse) can never be
  -- evaluated against what that phase trains. 'both' phases take either.
  if v_spec ->> 'modality' <> 'either'
     and p_modality is distinct from 'both'
     and p_modality is distinct from (v_spec ->> 'modality') then
    return false;
  end if;

  for v_kv in select key, value from jsonb_each(p_gate) loop
    continue when v_kv.key = 'gate';
    v_param := v_spec -> 'params' -> v_kv.key;
    if v_param is null then
      return false;  -- an unknown parameter is a typo, never ignored
    end if;
    case v_param ->> 't'
      when 'int', 'num' then
        if jsonb_typeof(v_kv.value) <> 'number' then return false; end if;
        v_n := (v_kv.value #>> '{}')::numeric;
        if v_param ->> 't' = 'int' and v_n <> trunc(v_n) then return false; end if;
        if v_n < (v_param ->> 'min')::numeric or v_n > (v_param ->> 'max')::numeric then
          return false;
        end if;
      when 'text' then
        if jsonb_typeof(v_kv.value) <> 'string' then return false; end if;
        v_s := v_kv.value #>> '{}';
        if char_length(btrim(v_s)) = 0 or char_length(v_s) > (v_param ->> 'max')::int
           or v_s ~ '[[:cntrl:]]' then
          return false;
        end if;
      when 'id' then
        if jsonb_typeof(v_kv.value) <> 'string' then return false; end if;
        v_s := v_kv.value #>> '{}';
        if char_length(v_s) not between 1 and 200 or v_s ~ '[[:cntrl:][:space:]]' then
          return false;
        end if;
      when 'uuid' then
        if jsonb_typeof(v_kv.value) <> 'string'
           or (v_kv.value #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          return false;
        end if;
      when 'enum' then
        if jsonb_typeof(v_kv.value) <> 'string'
           or not ((v_param -> 'values') ? (v_kv.value #>> '{}')) then
          return false;
        end if;
      else
        return false;
    end case;
  end loop;

  -- Required parameters.
  if exists (
    select 1 from jsonb_each(v_spec -> 'params') p
     where coalesce((p.value ->> 'req')::boolean, false) and not (p_gate ? p.key)
  ) then
    return false;
  end if;

  if v_spec ? 'exactly_one' then
    select count(*) into v_present
      from jsonb_array_elements_text(v_spec -> 'exactly_one') k where p_gate ? k;
    if v_present <> 1 then return false; end if;
  end if;
  if v_spec ? 'at_least_one' then
    select count(*) into v_present
      from jsonb_array_elements_text(v_spec -> 'at_least_one') k where p_gate ? k;
    if v_present < 1 then return false; end if;
  end if;
  if v_spec ? 'ordered'
     and p_gate ? (v_spec -> 'ordered' ->> 0)
     and p_gate ? (v_spec -> 'ordered' ->> 1)
     and (p_gate ->> (v_spec -> 'ordered' ->> 0))::numeric
         > (p_gate ->> (v_spec -> 'ordered' ->> 1))::numeric then
    return false;
  end if;
  return true;
end
$$;

-- A phase's exit rule: {"all": [gate, ...], "any": [gate, ...]}. The phase is
-- done when every gate in "all" passes and, if "any" is non-empty, at least
-- one gate in "any" passes. That one shape states the spec's strength block
-- rule ("working_sets_done AND any one of e1rm_gain, rep_pr_at_load,
-- rpe_drop_at_load") and any running rule. Empty lists mean no gates.
create or replace function public.exit_gates_valid(p_gates jsonb, p_modality text)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_key text;
  v_list jsonb;
begin
  if p_gates is null or jsonb_typeof(p_gates) <> 'object' then
    return false;
  end if;
  for v_key in select jsonb_object_keys(p_gates) loop
    if v_key not in ('all', 'any') then return false; end if;
    v_list := p_gates -> v_key;
    if jsonb_typeof(v_list) <> 'array' or jsonb_array_length(v_list) > 12 then
      return false;
    end if;
    if exists (
      select 1 from jsonb_array_elements(v_list) g
       where not public.exit_gate_valid(g.value, p_modality)
    ) then
      return false;
    end if;
  end loop;
  return true;
end
$$;

-- 2. PHASE KINDS AND MODALITY ---------------------------------------------------
--
-- Which kinds belong to which modality (spec section 5). 'maintenance',
-- 'recovery' and 'bridge' happen on either side (the off-season runs
-- maintenance; a block after an ultra recovers both). A phase of modality
-- 'both' is one phase for the whole athlete: only the either-side kinds fit.
create or replace function public.phase_kind_fits(p_kind text, p_modality text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_kind is null then true
    when p_kind in ('accumulation', 'intensification', 'realization', 'deload', 'return_to_lift')
      then p_modality = 'strength'
    when p_kind in ('c25k_stage', 'base', 'build', 'specific', 'taper', 'return_to_run')
      then p_modality = 'running'
    when p_kind in ('maintenance', 'recovery', 'bridge')
      then p_modality in ('strength', 'running', 'both')
    else false
  end
$$;

alter table plan_phases
  add column kind text
    constraint plan_phases_kind check (kind is null or kind in (
      'accumulation', 'intensification', 'realization', 'maintenance', 'deload',
      'c25k_stage', 'base', 'build', 'specific', 'taper', 'recovery',
      'return_to_run', 'return_to_lift', 'bridge')),
  add column modality text not null default 'both'
    constraint plan_phases_modality check (modality in ('strength', 'running', 'both')),
  add column exit_gates jsonb not null default '{"all": [], "any": []}'::jsonb,
  add column rules jsonb not null default '{}'::jsonb
    constraint plan_phases_rules_shape check (
      jsonb_typeof(rules) = 'object' and pg_column_size(rules) <= 8192),
  add column periodization_model text
    constraint plan_phases_periodization_model check (
      periodization_model is null or periodization_model in ('linear', 'undulating', 'block')),
  add column block_lead text
    constraint plan_phases_block_lead check (
      block_lead is null or block_lead in ('strength', 'endurance', 'balanced'));

alter table plan_phases
  add constraint plan_phases_kind_fits_modality check (public.phase_kind_fits(kind, modality)),
  add constraint plan_phases_exit_gates_valid check (public.exit_gates_valid(exit_gates, modality));

comment on column plan_phases.kind is
  'What kind of block this is (spec section 5). NULL on phases written before seasons. '
  'Must fit modality (phase_kind_fits).';
comment on column plan_phases.modality is
  'Which side of the athlete the phase trains: strength, running, or both. A block runs '
  'one strength and one running phase concurrently, so phases of DIFFERENT single '
  'modalities may share days; a ''both'' phase (every phase written before seasons) '
  'shares a day with nothing, as before.';
comment on column plan_phases.exit_gates is
  'The typed exit rule: {"all": [...], "any": [...]} over the closed vocabulary in '
  'exit_gate_catalogue(). A DEFINITION only: evaluating it is the guardrails engine''s '
  'job, in SQL, and nothing about a gate''s result is ever stored here.';
comment on column plan_phases.rules is
  'Phase-level rule parameters for the guardrails engine (a JSON object). No stored state.';
comment on column plan_phases.periodization_model is
  'The coach''s periodization preference for this phase (linear, undulating, block). '
  'Recorded, never claimed optimal by the engine.';
comment on column plan_phases.block_lead is
  'Which side leads the block this phase belongs to (strength, endurance, balanced): '
  'whose key sessions are protected when the rules collide. NULL inherits '
  'training_plans.lead.';

-- 3. PHASES OVERLAP ONLY ACROSS MODALITIES ----------------------------------
--
-- Rewritten from 20260905060000's body. The only change is the modality test:
-- two phases of one plan conflict when they share a day AND either is 'both'
-- or both train the same side. Every phase that exists today is 'both', so for
-- them the rule is exactly the old one. The trigger now also fires when
-- modality changes.
create or replace function refuse_overlapping_phases() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if exists (
      select 1
        from plan_phases p
       where p.plan_id = new.plan_id
         and p.id <> new.id
         and (p.modality = 'both' or new.modality = 'both' or p.modality = new.modality)
         and daterange(p.starts_on, p.ends_on, '[]')
             && daterange(new.starts_on, new.ends_on, '[]')
    ) then
      raise exception using
        errcode = 'exclusion_violation',
        message = format(
          'phase "%s" (%s to %s) overlaps another %s phase of the same plan',
          new.name, new.starts_on, new.ends_on, new.modality),
        hint = 'Phases that train the same side may not share a day. End each '
               'phase the day before the next one starts; a strength phase and a '
               'running phase may run concurrently.';
    end if;
    return new;
  end
  $$;

drop trigger plan_phases_no_overlap on plan_phases;
create trigger plan_phases_no_overlap
  after insert or update of plan_id, starts_on, ends_on, modality on plan_phases
  for each row execute function refuse_overlapping_phases();

-- 4. SEASON GOALS AND LEAD ----------------------------------------------------
--
-- A season's goals (spec section 4): race, strength_test, hypertrophy or
-- general, each A, B or C. A JSON array on the plan rather than a table,
-- because a plan is revised by writing a NEW row and superseding the old one:
-- the goals belong to that revision and go with it. They reference the
-- measurement rather than restating it: a race goal points at an `events` row
-- (20261207030200), a strength goal at an exercise (and, optionally, an
-- existing `goals` row, which is what v_goal_progress measures).
--
-- p_allow_index: a season PROPOSAL may point a goal at one of the events it
-- proposes alongside it ("event_index"), which confirming turns into an
-- event_id. A live plan may not.
create or replace function public.season_goals_valid(p_goals jsonb, p_allow_index boolean default false)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_goal jsonb;
  v_key text;
  v_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
  if p_goals is null or jsonb_typeof(p_goals) <> 'array' or jsonb_array_length(p_goals) > 12 then
    return false;
  end if;
  for v_goal in select value from jsonb_array_elements(p_goals) loop
    if jsonb_typeof(v_goal) <> 'object' then return false; end if;
    for v_key in select jsonb_object_keys(v_goal) loop
      if v_key not in ('kind', 'priority', 'label', 'event_id', 'event_index',
                       'goal_id', 'exercise_id', 'muscles', 'notes') then
        return false;
      end if;
    end loop;
    if (v_goal ->> 'kind') is null
       or v_goal ->> 'kind' not in ('race', 'strength_test', 'hypertrophy', 'general') then
      return false;
    end if;
    if (v_goal ->> 'priority') is null or v_goal ->> 'priority' not in ('A', 'B', 'C') then
      return false;
    end if;
    if jsonb_typeof(v_goal -> 'label') is distinct from 'string'
       or char_length(btrim(v_goal ->> 'label')) = 0
       or char_length(v_goal ->> 'label') > 120
       or (v_goal ->> 'label') ~ '[[:cntrl:]]' then
      return false;
    end if;
    if v_goal ? 'event_id' and (jsonb_typeof(v_goal -> 'event_id') <> 'string'
                                or (v_goal ->> 'event_id') !~* v_uuid) then
      return false;
    end if;
    if v_goal ? 'event_index' and (not p_allow_index
                                   or jsonb_typeof(v_goal -> 'event_index') <> 'number'
                                   or (v_goal ->> 'event_index')::numeric not between 0 and 19
                                   or (v_goal ->> 'event_index')::numeric
                                      <> trunc((v_goal ->> 'event_index')::numeric)) then
      return false;
    end if;
    if v_goal ? 'event_id' and v_goal ? 'event_index' then return false; end if;
    if v_goal ? 'goal_id' and (jsonb_typeof(v_goal -> 'goal_id') <> 'string'
                               or (v_goal ->> 'goal_id') !~* v_uuid) then
      return false;
    end if;
    if v_goal ? 'exercise_id' and (jsonb_typeof(v_goal -> 'exercise_id') <> 'string'
                                   or char_length(v_goal ->> 'exercise_id') not between 1 and 200) then
      return false;
    end if;
    if v_goal ? 'muscles' and (
         jsonb_typeof(v_goal -> 'muscles') <> 'array'
         or jsonb_array_length(v_goal -> 'muscles') > 20
         or exists (select 1 from jsonb_array_elements(v_goal -> 'muscles') m
                     where jsonb_typeof(m.value) <> 'string'
                        or char_length(m.value #>> '{}') not between 1 and 40)) then
      return false;
    end if;
    if v_goal ? 'notes' and (jsonb_typeof(v_goal -> 'notes') <> 'string'
                             or char_length(v_goal ->> 'notes') > 300) then
      return false;
    end if;
    -- What each kind is measured by must be named.
    if v_goal ->> 'kind' = 'race' and not (v_goal ? 'event_id' or v_goal ? 'event_index') then
      return false;
    end if;
    if v_goal ->> 'kind' = 'strength_test' and not (v_goal ? 'exercise_id') then
      return false;
    end if;
    if v_goal ->> 'kind' = 'hypertrophy' and not (v_goal ? 'muscles') then
      return false;
    end if;
  end loop;
  return true;
end
$$;

alter table training_plans
  add column goals jsonb not null default '[]'::jsonb
    constraint training_plans_goals_valid check (public.season_goals_valid(goals, false)),
  add column lead text
    constraint training_plans_lead check (lead is null or lead in ('strength', 'endurance', 'balanced'));

comment on column training_plans.goals is
  'The season''s goals (spec section 4): [{kind: race|strength_test|hypertrophy|general, '
  'priority: A|B|C, label, event_id | exercise_id (+ goal_id) | muscles, notes}]. '
  'References the measurement (events, goals, v_e1rm) rather than restating it.';
comment on column training_plans.lead is
  'The season''s default block lead (strength, endurance, balanced); a phase''s '
  'block_lead overrides it for that block. NULL on plans written before seasons.';
