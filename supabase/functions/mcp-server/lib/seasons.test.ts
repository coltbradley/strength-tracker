import { assertEquals, assertThrows } from "jsr:@std/assert@^1";
import { ToolError } from "./errors.ts";
import {
  assertGate,
  assertNoSameTrackOverlap,
  canonicalJson,
  describeGate,
  GATE_CATALOGUE,
  GATE_NAMES,
  GATE_SEMANTICS,
  normalizeExitGates,
  phaseKindFits,
} from "./seasons.ts";

Deno.test("the gate vocabulary is the spec's twelve, each with its meaning", () => {
  assertEquals(GATE_NAMES.sort(), [
    "e1rm_gain",
    "key_session_done",
    "long_run_reached",
    "no_red_flags",
    "no_reported_pain",
    "rep_pr_at_load",
    "retest_not_regressed",
    "rpe_drop_at_load",
    "sessions_done",
    "stage_completed",
    "time_in_phase",
    "working_sets_done",
  ]);
  assertEquals(Object.keys(GATE_SEMANTICS).sort(), GATE_NAMES.sort());
  for (const name of GATE_NAMES) {
    const d = describeGate({ gate: name });
    // Every definition says what silence means: a gate a reader has to guess
    // about is the thing the spec forbids.
    assertEquals(typeof d.missing_answer_means, "string", name);
  }
});

// #109: every gate carries {tag, source, population, risk} in the closed
// vocabulary (training-picture spec section 7, TP-13's words). The copy's
// values are the SQL catalogue's (validate-db's parity check); this fails for
// a gate added to the copy without all four.
Deno.test("every gate carries its evidence: one code tag, a source, a population and a risk", () => {
  const TAGS = ["STRONG", "MODERATE", "CONVENTION"];
  const RISKS = ["fitness", "tissue", "health", "race"];
  for (const [name, spec] of Object.entries(GATE_CATALOGUE)) {
    const e = spec.evidence;
    assertEquals(typeof e, "object", `${name}: evidence`);
    assertEquals(Object.keys(e).sort(), ["population", "risk", "source", "tag"], `${name}: exactly the four`);
    assertEquals(TAGS.includes(e.tag), true, `${name}: tag ${e.tag} is one code word`);
    assertEquals(RISKS.includes(e.risk), true, `${name}: risk ${e.risk}`);
    for (const k of ["source", "population"] as const) {
      assertEquals(typeof e[k] === "string" && e[k].length > 0 && e[k].length <= 140, true, `${name}: ${k}`);
      assertEquals(/[\n\r\t]/.test(e[k]), false, `${name}: ${k} is one line`);
    }
    // A practice-only gate is never labelled as studied: "Not studied" is CONVENTION.
    if (/^Not studied/.test(e.population)) assertEquals(e.tag, "CONVENTION", `${name}: not studied, so CONVENTION`);
    assertEquals(describeGate({ gate: name }).evidence, e, `${name}: describeGate carries it`);
  }
});

// The owner's decision (decisions.md 2026-12-09, #109): no_red_flags carries
// risk `health`, the worst of the refer rules it reads (reds.screen beside the
// bone-stress flag); long_run_reached stays CONVENTION / tissue. get_season
// returns this through describeGate, so the change reaches MCP output.
Deno.test("#109 follow-up: no_red_flags is risk health; long_run_reached stays CONVENTION / tissue", () => {
  assertEquals(describeGate({ gate: "no_red_flags" }).evidence, {
    tag: "CONVENTION",
    source: "Spec section 6 (a refer rule: Hoenig 2025, IOC 2023; CONVENTION as a gate)",
    population: "Not studied as an exit gate; the referrals behind it are consensus statements",
    risk: "health",
  });
  const long = describeGate({ gate: "long_run_reached", duration_min: 150 }).evidence;
  assertEquals([long?.tag, long?.risk], ["CONVENTION", "tissue"]);
  const risks = Object.fromEntries(Object.entries(GATE_CATALOGUE).map(([g, s]) => [g, s.evidence.risk]));
  assertEquals(risks, {
    sessions_done: "fitness",
    stage_completed: "tissue",
    long_run_reached: "tissue",
    no_reported_pain: "tissue",
    retest_not_regressed: "fitness",
    e1rm_gain: "fitness",
    rep_pr_at_load: "fitness",
    rpe_drop_at_load: "fitness",
    working_sets_done: "fitness",
    key_session_done: "race",
    no_red_flags: "health",
    time_in_phase: "fitness",
  }, "every other gate's risk as #109 set it");
});

Deno.test("no gate is a done/planned ratio", () => {
  for (const [name, spec] of Object.entries(GATE_CATALOGUE)) {
    for (const p of Object.keys(spec.params)) {
      assertEquals(/(^|_)(ratio|adherence|completion)(_|$)|pct_done|percent_done/.test(p), false, `${name}.${p}`);
    }
  }
});

Deno.test("unknown gates and unknown parameters are refused, never ignored", () => {
  assertThrows(() => assertGate({ gate: "adherence_pct" }, "both", "x"), ToolError, "closed");
  assertThrows(
    () => assertGate({ gate: "sessions_done", count: 3, pct: 0.9 }, "both", "x"),
    ToolError,
    "no parameter 'pct'",
  );
});

Deno.test("gates fit the phase's modality", () => {
  assertThrows(
    () => assertGate({ gate: "e1rm_gain", exercise_id: "Barbell_Squat" }, "running", "x"),
    ToolError,
    "strength gate",
  );
  assertThrows(
    () => assertGate({ gate: "long_run_reached", distance_km: 30 }, "strength", "x"),
    ToolError,
    "running gate",
  );
  // 'both' takes either side's gates; 'either' gates fit anywhere.
  assertGate({ gate: "e1rm_gain", exercise_id: "Barbell_Squat" }, "both", "x");
  assertGate({ gate: "no_red_flags" }, "running", "x");
});

Deno.test("parameters are typed and bounded; the e1RM noise floor is enforced", () => {
  assertThrows(
    () => assertGate({ gate: "e1rm_gain", exercise_id: "S", min_gain_pct: 2 }, "strength", "x"),
    ToolError,
    "between 5 and 50",
  );
  assertThrows(
    () => assertGate({ gate: "e1rm_gain", exercise_id: "S", max_reps: 10 }, "strength", "x"),
    ToolError,
    "between 1 and 8",
  );
  assertThrows(() => assertGate({ gate: "sessions_done", count: 2.5 }, "both", "x"), ToolError, "whole");
  assertThrows(() => assertGate({ gate: "sessions_done" }, "both", "x"), ToolError, "needs 'count'");
  assertThrows(
    () => assertGate({ gate: "long_run_reached", distance_km: 30, duration_min: 240 }, "running", "x"),
    ToolError,
    "exactly one",
  );
  assertThrows(() => assertGate({ gate: "time_in_phase" }, "both", "x"), ToolError, "at least one");
  assertThrows(
    () => assertGate({ gate: "time_in_phase", min_weeks: 8, max_weeks: 6 }, "both", "x"),
    ToolError,
    "may not exceed",
  );
  assertThrows(
    () => assertGate({ gate: "retest_not_regressed", test: "vo2max" }, "running", "x"),
    ToolError,
    "one of",
  );
  assertGate({ gate: "time_in_phase", min_weeks: 4, max_weeks: 6 }, "both", "x");
});

Deno.test("the strength block rule fits the all/any shape", () => {
  const g = normalizeExitGates(
    {
      all: [{ gate: "working_sets_done" }],
      any: [
        { gate: "e1rm_gain", exercise_id: "Barbell_Squat" },
        { gate: "rep_pr_at_load", exercise_id: "Barbell_Squat", load_kg: 120 },
        { gate: "rpe_drop_at_load", exercise_id: "Barbell_Squat", load_kg: 120, reps: 5 },
      ],
    },
    "strength",
    "Intensification",
  );
  assertEquals(g.all.length, 1);
  assertEquals(g.any.length, 3);
  assertEquals(normalizeExitGates(undefined, "running", "Base"), { all: [], any: [] });
});

Deno.test("phase kinds fit their modality", () => {
  assertEquals(phaseKindFits("accumulation", "strength"), true);
  assertEquals(phaseKindFits("accumulation", "running"), false);
  assertEquals(phaseKindFits("taper", "running"), true);
  assertEquals(phaseKindFits("taper", "both"), false);
  assertEquals(phaseKindFits("maintenance", "running"), true);
  assertEquals(phaseKindFits("bridge", "both"), true);
});

Deno.test("phases overlap only across sides", () => {
  // A block: one strength and one running phase on the same dates.
  assertNoSameTrackOverlap([
    { name: "Accumulation", modality: "strength", starts_on: "2027-01-04", ends_on: "2027-02-14" },
    { name: "Base", modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" },
  ]);
  assertThrows(
    () =>
      assertNoSameTrackOverlap([
        { name: "Base", modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" },
        { name: "Build", modality: "running", starts_on: "2027-02-28", ends_on: "2027-04-01" },
      ]),
    ToolError,
    "overlap",
  );
  assertThrows(
    () =>
      assertNoSameTrackOverlap([
        { name: "Accumulation", modality: "strength", starts_on: "2027-01-04", ends_on: "2027-02-14" },
        { name: "Recovery", modality: "both", starts_on: "2027-02-01", ends_on: "2027-02-20" },
      ]),
    ToolError,
    "overlap",
  );
});

Deno.test("canonicalJson ignores key order and undefined", () => {
  assertEquals(
    canonicalJson({ b: 1, a: [{ y: 2, x: 1 }], c: undefined }),
    canonicalJson({ a: [{ x: 1, y: 2 }], b: 1 }),
  );
});
