-- Exit gates carry catalogue evidence (#109; a TP-13 follow-up). Branch:
-- fix/exit-gate-evidence. Decision: docs/decisions.md 2026-12-09 "Exit gates
-- carry catalogue evidence (#109)".
--
-- The training-picture spec (2026-12-07) section 7: "every rule in tool
-- output carries {tag, source, population, risk}". TP-13 (20261208130000) did
-- that for the guardrail catalogue. The exit gates are a second catalogue
-- (exit_gate_catalogue(), 20261207030000) and were left out: SQL carried no
-- evidence at all, and the MCP copy carried a prose tag per gate
-- ("MODERATE (distance) / CONVENTION (duration)") with no source, population
-- or risk.
--
--   1. exit_gate_catalogue(): the replayed body (20261207030000's, never
--      replaced) with an `evidence` object appended to each of the twelve
--      gates. Modality, parameters, bounds and the exactly_one / at_least_one
--      / ordered groups are unchanged, so exit_gate_valid() (which reads only
--      those) and the plan_phases CHECK accept exactly what they did.
--   2. exit_gate_evidence(gate): one gate's {tag, source, population, risk},
--      the shape guardrail_evidence() returns; NULL for an unknown gate. Pure.
--   3. evaluate_phase_gates(): the replayed body (20261207060200's, never
--      replaced) with `gate_evidence` added to what it returns: each distinct
--      gate the phase evaluated, once, with its evidence. Nothing else in it
--      changes, so coach_state (TP-8) and training_picture_today (#175), which
--      read only its counts, return what they did.
-- Each body is pg_get_functiondef of the replayed chain; only the header is
-- restyled.
--
-- WHY IN THE CATALOGUE, NOT AN OVERLAY. TP-13 put population and risk in an
-- overlay because a parallel change was replacing the 41-row guardrail
-- catalogue. Nothing else replaces this one, and a gate has no tag or source
-- in SQL to join to, so the four live with the gate they describe. The MCP
-- copy (lib/seasons.ts) carries them too; validate-db's parity check fails if
-- the two differ, and the tests fail for a gate without all four.
--
-- WHY A MAP, NOT EVIDENCE ON EVERY RESULT. A phase may hold 24 gates (12 in
-- `all`, 12 in `any`), often the same gate for several lifts. Stamped on each
-- result, the evidence would repeat per lift and could push a phase change's
-- frozen snapshot (which holds this evaluation) past its 12,000-byte limit.
-- Keyed by gate it is bounded by the twelve-gate vocabulary, as TP-8 keeps a
-- rule's evidence once in the state document.
--
-- THE VALUES are the repository's reading of the adaptive spec's section 6
-- table and the research it cites (docs/research/2026-12-07-unified-load.md,
-- docs/endurance-research.md), like TP-13's. Every gate is CONVENTION: no
-- study tested any of them as a rule for ending a phase, so every population
-- starts "Not studied as an exit gate" and the tests hold such a gate to
-- CONVENTION. Where the spec named supporting evidence (Relph 2023, the spike
-- cap's Frandsen 2025, Grgic 2020's noise floor, the refer rules) the source
-- keeps it. long_run_reached was "MODERATE (distance) / CONVENTION
-- (duration)": the MODERATE part is the spike cap the gate counts within, a
-- rule with its own evidence (spike_cap); reaching a target long run as the
-- signal to move on is practice. The risk is what following the gate wrongly,
-- or ignoring it, costs at worst, in TP-13's closed words. Changing a value is
-- a migration and a decision entry, like the catalogue.
--
-- No number is added, no gate or default changes, and nothing here gates
-- anything new: the gates still decide through phase_gates, as before.
-- CREATE OR REPLACE keeps each function's owner and grants.

-- 1. THE CATALOGUE ----------------------------------------------------------------

create or replace function public.exit_gate_catalogue()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select $json${
    "sessions_done": {"modality": "either", "params": {
      "count":        {"t": "int", "min": 1, "max": 60, "req": true},
      "window_weeks": {"t": "int", "min": 1, "max": 12}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; periodisation practice", "risk": "fitness"}},
    "stage_completed": {"modality": "running", "params": {
      "max_session_rpe": {"t": "num", "min": 1, "max": 10}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6 (supported by Relph 2023)",
        "population": "Not studied as an exit gate; novice runners on a run-walk couch-to-5k plan", "risk": "tissue"}},
    "long_run_reached": {"modality": "running", "params": {
      "distance_km":  {"t": "num", "min": 0.1, "max": 400},
      "duration_min": {"t": "int", "min": 1, "max": 3000}},
      "exactly_one": ["distance_km", "duration_min"],
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6; counted within the spike cap (Frandsen 2025: MODERATE by distance, CONVENTION by duration)",
        "population": "Not studied as an exit gate; the cap within it: recreational runners by distance, extrapolated by duration", "risk": "tissue"}},
    "no_reported_pain": {"modality": "either", "params": {
      "max_pain": {"t": "int", "min": 0, "max": 10},
      "days":     {"t": "int", "min": 1, "max": 60}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; return-from-pain practice", "risk": "tissue"}},
    "retest_not_regressed": {"modality": "running", "params": {
      "test": {"t": "enum", "values": ["critical_speed", "time_trial"], "req": true}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; runners retesting critical speed or a time trial", "risk": "fitness"}},
    "e1rm_gain": {"modality": "strength", "params": {
      "exercise_id":  {"t": "id", "req": true},
      "min_gain_pct": {"t": "num", "min": 5, "max": 50},
      "max_reps":     {"t": "int", "min": 1, "max": 8}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6; its 5% floor is 1RM test-retest noise (Grgic 2020, CV about 4%)",
        "population": "Not studied as an exit gate; the floor is from 1RM test-retest studies", "risk": "fitness"}},
    "rep_pr_at_load": {"modality": "strength", "params": {
      "exercise_id": {"t": "id", "req": true},
      "load_kg":     {"t": "num", "min": 0.5, "max": 1000, "req": true}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; lifters progressing at a fixed load", "risk": "fitness"}},
    "rpe_drop_at_load": {"modality": "strength", "params": {
      "exercise_id": {"t": "id", "req": true},
      "load_kg":     {"t": "num", "min": 0.5, "max": 1000, "req": true},
      "reps":        {"t": "int", "min": 1, "max": 30, "req": true},
      "min_drop":    {"t": "num", "min": 1, "max": 5}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; lifters who rate sets by RPE", "risk": "fitness"}},
    "working_sets_done": {"modality": "strength", "params": {
      "min_sets": {"t": "int", "min": 1, "max": 500}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; block periodisation practice", "risk": "fitness"}},
    "key_session_done": {"modality": "either", "params": {
      "label":    {"t": "text", "max": 120, "req": true},
      "event_id": {"t": "uuid"}},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; race and test-day rehearsal practice", "risk": "race"}},
    "no_red_flags": {"modality": "either", "params": {},
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6 (a refer rule: Hoenig 2025, IOC 2023; CONVENTION as a gate)",
        "population": "Not studied as an exit gate; the referrals behind it are consensus statements", "risk": "tissue"}},
    "time_in_phase": {"modality": "either", "params": {
      "min_weeks": {"t": "int", "min": 0, "max": 52},
      "max_weeks": {"t": "int", "min": 1, "max": 52}},
      "at_least_one": ["min_weeks", "max_weeks"],
      "ordered": ["min_weeks", "max_weeks"],
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; periodisation practice", "risk": "fitness"}}
  }$json$::jsonb
$$;

comment on function public.exit_gate_catalogue() is
  'The closed exit-gate vocabulary (adaptive-training spec section 6): gate name -> '
  'modality, typed parameters and evidence {tag, source, population, risk} (training-picture '
  'spec section 7; #109). Read by exit_gates_valid and exit_gate_evidence; the MCP layer''s '
  'copy is checked against it by validate-db. Adding a gate is a migration and a decision entry.';

-- 2. ONE GATE'S EVIDENCE ------------------------------------------------------------
--
-- {tag, source, population, risk}, as guardrail_evidence() answers for a rule;
-- NULL for an unknown gate. A gate with no evidence says "unknown" rather than
-- leaving a blank that reads as nothing to say (the tests keep that from
-- shipping). Built key by key so the answer is exactly the four.
create or replace function public.exit_gate_evidence(p_gate text)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when g.gate is null then null else jsonb_build_object(
    'tag', coalesce(g.gate -> 'evidence' ->> 'tag', 'unknown'),
    'source', coalesce(g.gate -> 'evidence' ->> 'source', 'unknown'),
    'population', coalesce(g.gate -> 'evidence' ->> 'population', 'unknown'),
    'risk', coalesce(g.gate -> 'evidence' ->> 'risk', 'unknown')) end
  from (select public.exit_gate_catalogue() -> p_gate as gate) g
$$;

comment on function public.exit_gate_evidence(text) is
  'One exit gate''s evidence, {tag, source, population, risk}, from exit_gate_catalogue() '
  '(#109); NULL for an unknown gate. The shape guardrail_evidence() returns for a rule.';

-- 3. THE EVALUATION SAYS EACH GATE'S EVIDENCE, ONCE -------------------------------
--
-- From pg_get_functiondef of the replayed chain (20261207060200's body, not
-- replaced since). The one change: `gate_evidence`, {gate: evidence} for each
-- distinct gate in `all` and `any`, is added to the answer. get_guardrails
-- (guardrail_status) and propose_phase_change (guardrail_check_phase_change's
-- `evaluation`, frozen into the transition's snapshot) pass it on as it is.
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
  v_evidence jsonb;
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

  -- #109: each distinct gate's {tag, source, population, risk}, once.
  select coalesce(jsonb_object_agg(k.gate, public.exit_gate_evidence(k.gate)), '{}'::jsonb) into v_evidence
    from (select distinct g.value ->> 'gate' as gate from jsonb_array_elements(v_all || v_any) g) k
   where public.exit_gate_evidence(k.gate) is not null;

  return jsonb_build_object(
    'phase_id', v_phase.id, 'found', true, 'phase', v_phase.name, 'kind', v_phase.kind,
    'modality', v_phase.modality, 'in_phase', v_state.phase_id is not null,
    'started_on', v_started, 'evaluated_on', v_on,
    'all', v_all, 'any', v_any, 'ready', v_ready, 'at_max', v_at_max,
    'proposal', case when v_ready then 'advance'
                     when v_at_max then 'extend_repeat_or_drop_back'
                     else 'continue' end,
    'gate_evidence', v_evidence);
end
$$;
