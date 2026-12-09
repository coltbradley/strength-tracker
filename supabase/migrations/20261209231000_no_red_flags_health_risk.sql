-- The no_red_flags exit gate's risk is `health` (#109 follow-up). Branch:
-- feat/owner-decision-followups. Decision: docs/decisions.md 2026-12-09
-- "Owner decisions, taken as recommended" ("Exit-gate evidence (#109):
-- long_run_reached stays CONVENTION with risk tissue; no_red_flags moves to
-- risk health. The wording stands.").
--
-- 20261209090000 gave every exit gate {tag, source, population, risk} and
-- labelled no_red_flags `tissue`. The gate reads guardrail_safety's refer,
-- which is a bone-stress red flag (red_flag.bone_stress, risk tissue in
-- TP-13's overlay) or the data's REDs item (reds.screen, risk health). That
-- entry read both as bone; the owner took the worse of the two. The risk is
-- TP-13's closed word for the worst a wrong application costs, and ignoring a
-- REDs referral costs health (energy availability, not only bone), so the
-- gate carries the worst word of the rules it rests on.
--
-- exit_gate_catalogue(): pg_get_functiondef of the replayed chain
-- (20261209090000's body, not replaced since) with that one value changed.
-- Every other gate, every parameter, bound and group, and no_red_flags' tag,
-- source and population are byte for byte as they were, so exit_gates_valid()
-- and the plan_phases CHECK accept exactly what they did, and long_run_reached
-- stays CONVENTION / tissue. exit_gate_evidence() and evaluate_phase_gates()'s
-- gate_evidence read the catalogue live, so they say `health` from here. A
-- phase change's frozen snapshot keeps the evidence it was written with:
-- frozen evidence is never recomputed.
--
-- The MCP copy (supabase/functions/mcp-server/lib/seasons.ts, between the
-- EXIT GATE CATALOGUE markers) changes in the same commit; validate-db's
-- parity check fails if the two differ. CREATE OR REPLACE keeps the owner,
-- grants and comment. No table changes: no sync.stream_changed.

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
        "population": "Not studied as an exit gate; the referrals behind it are consensus statements", "risk": "health"}},
    "time_in_phase": {"modality": "either", "params": {
      "min_weeks": {"t": "int", "min": 0, "max": 52},
      "max_weeks": {"t": "int", "min": 1, "max": 52}},
      "at_least_one": ["min_weeks", "max_weeks"],
      "ordered": ["min_weeks", "max_weeks"],
      "evidence": {"tag": "CONVENTION", "source": "Spec section 6",
        "population": "Not studied as an exit gate; periodisation practice", "risk": "fitness"}}
  }$json$::jsonb
$$;
