import { assertEquals } from "jsr:@std/assert@^1";
import type { AllowedActions } from "./guardrails.ts";
import {
  citableIds,
  compactAllowed,
  evidenceItemId,
  exerciseIdsInJson,
  raises,
  SNAPSHOT_MAX_ACTIONS,
  storedVerdict,
  withEvidenceIds,
  withoutHiddenExerciseIds,
} from "./provenance.ts";
import { canonicalJson } from "./trainingState.ts";

Deno.test("TP-9 evidence ids: from what identifies the item, never its position", () => {
  const ep = "3f2a9c1b-0000-4000-8000-000000000001";
  assertEquals(evidenceItemId({ source: "v_training_gaps", side: "running" }), "gap.running");
  assertEquals(evidenceItemId({ source: "v_training_gaps", logged_gap: "none" }), "gap.logged");
  assertEquals(evidenceItemId({ source: "v_strength_fatigue_flags", exercise_id: "Barbell_Squat", flag: "e1rm_down" }),
    "flag.barbell_squat.e1rm_down");
  assertEquals(evidenceItemId({ source: "pain_checks", episode_id: ep, captured_at: "2026-12-07T08:00:00+00:00", phase: "post" }),
    "pain.3f2a9c1b.2026-12-07.post");
  assertEquals(evidenceItemId({ source: "disruptions", disruption_id: ep }), evidenceItemId({ source: "v_disruptions", disruption_id: ep }));
  assertEquals(evidenceItemId({ source: "v_wellness_signals", item: "resting_hr_bpm", origin: "garmin_api" }),
    "wellness.resting_hr_bpm.garmin_api");
  assertEquals(evidenceItemId({ source: "v_wellness_signals", flag: "wellness_and_energy" }), "wellness.wellness_and_energy");
  // A pinned disruption that is also listed: the first keeps the plain id.
  const items = withEvidenceIds([
    { source: "disruptions", disruption_id: ep },
    { source: "v_disruptions", disruption_id: ep },
    { source: "v_disruptions", disruption_id: ep },
  ]);
  assertEquals(items.map((i) => i.id), ["disruption.3f2a9c1b", "disruption.3f2a9c1b.2", "disruption.3f2a9c1b.3"]);
  const input = [{ source: "v_phase_state", track: "running" }];
  withEvidenceIds(input);
  assertEquals("id" in input[0], false, "never mutates");
});

Deno.test("TP-9 citableIds: item ids and rule keys of a frozen snapshot", () => {
  assertEquals(
    citableIds({ items: [{ id: "gap.strength" }, { source: "x" }], rule_evidence: [{ rule: "detraining" }] }),
    { items: ["gap.strength"], rules: ["detraining"] },
  );
  assertEquals(citableIds({}), { items: [], rules: [] });
});

Deno.test("#189 citableIds: a phase change's gates (gate_evidence), warned rules and frozen rules", () => {
  const ev = { tag: "CONVENTION", source: "s", population: "p", risk: "fitness" };
  assertEquals(
    citableIds({
      gates: { ready: true, gate_evidence: { working_sets_done: ev, time_in_phase: ev } },
      guardrail_evidence: { "detraining.running": ev },
      rule_evidence: [{ rule: "detraining", ...ev }],
    }),
    { items: ["working_sets_done", "time_in_phase"], rules: ["detraining", "detraining.running"] },
  );
  // A start froze no evaluation; a gate list with no evidence map cites nothing.
  assertEquals(citableIds({ gates: null, guardrail_evidence: {} }), { items: [], rules: [] });
  assertEquals(citableIds({ gates: { all: [{ gate: "time_in_phase" }] } }), { items: [], rules: [] });
});

Deno.test("TP-9 raises: only a positive load, volume or an increased intensity", () => {
  assertEquals([raises({ load_pct: 2.5 }), raises({ volume_pct: 10 }), raises({ intensity: "increased" })], [true, true, true]);
  assertEquals([raises({ load_pct: -5 }), raises({ volume_pct: -40, intensity: "held" }), raises({ swap: "rest_for_session" })],
    [false, false, false]);
});

Deno.test("TP-9 compactAllowed: ids, bounds and rules; no names or prose; capped and counted", () => {
  const action = (i: number) => ({
    id: `L${i}.next`, modality: "strength", rule: "progression.add", tag: "CONVENTION", precedence: 6, outcome: "ok",
    reason: "prose", evidence: { tag: "CONVENTION" }, bounded_by: ["progression.add"], default: true,
    exercise_id: `L${i}`, exercise_name: "A Name", move: "add", from_load_kg: 100, load_kg: [102.5, 102.5], load_pct: [2.5, 2.5],
  });
  const answer = {
    kind: "strength", on: "2026-12-08",
    actions: Array.from({ length: SNAPSHOT_MAX_ACTIONS + 3 }, (_, i) => action(i)),
    held: [{ rule: "pain.lifting", tag: "CONVENTION", precedence: 2, outcome: "warn", reason: "prose" }],
    not_evaluable: [], evidence: [],
  } as unknown as AllowedActions;
  const snap = compactAllowed(answer, {});
  assertEquals(snap.actions.length, SNAPSHOT_MAX_ACTIONS);
  assertEquals(snap.more_actions, 3);
  assertEquals(Object.keys(snap.actions[0]).sort(), [
    "bounded_by", "default", "exercise_id", "from_load_kg", "id", "load_kg", "load_pct", "modality", "move", "outcome", "rule", "tag",
  ]);
  assertEquals(snap.held, [{ rule: "pain.lifting", tag: "CONVENTION", outcome: "warn", precedence: 2 }]);
  assertEquals(JSON.stringify(snap).includes("A Name") || JSON.stringify(snap).includes("prose"), false);
});

Deno.test("TP-9 storedVerdict: the verdict without what is stored beside it", () => {
  const v = { status: "passed" as const, engine: "e", rules: [], allowed_actions: { on: null, sides: {} }, chosen_action_id: "x" };
  assertEquals(storedVerdict(v), { status: "passed", engine: "e", rules: [] });
});

Deno.test("TP-9 hidden exercises: entries naming one are dropped, an object's own id removed, input untouched", () => {
  const v = {
    exercise_id: "Hidden",
    measures: { e1rm: [{ exercise_id: "Shared", n: 1 }, { exercise_id: "Hidden", n: 2 }] },
  };
  assertEquals([...exerciseIdsInJson(v)].sort(), ["Hidden", "Shared"]);
  assertEquals(withoutHiddenExerciseIds(v, (id) => id === "Hidden"), { measures: { e1rm: [{ exercise_id: "Shared", n: 1 }] } });
  assertEquals(v.measures.e1rm.length, 2, "never mutates");
});

Deno.test("TP-9 canonicalJson: sorted keys at every depth, arrays in order, undefined dropped", () => {
  assertEquals(canonicalJson({ b: 1, a: { d: [2, 1], c: null }, e: undefined }), '{"a":{"c":null,"d":[2,1]},"b":1}');
});
