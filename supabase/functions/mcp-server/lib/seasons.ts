// Seasons, phases and exit gates (ST-98): the vocabulary the MCP layer
// validates against BEFORE Postgres sees a write, so the model gets a message
// naming the phase and the gate instead of a bare check violation.
//
// The database is the authority: exit_gate_catalogue(), exit_gates_valid(),
// phase_kind_fits() and season_phases_valid() in
// supabase/migrations/20261207030000_* and 20261207030300_*. The catalogue
// below is a COPY of exit_gate_catalogue()'s JSON (its latest body is
// 20261209090000_*), written as strict JSON between the markers so
// scripts/validate-db.mjs can parse it and fail if the two ever differ.
// Change both together. Each gate's `evidence` ({tag, source, population,
// risk}, #109) is part of that copy, so a gate's label here is the database's.
//
// Gate EVALUATION is not here and not in this change: that is the guardrails
// engine, in SQL. This file only says what a gate is.

import { ToolError } from "./errors.ts";
import type { RuleEvidence } from "./evidence.ts";

export type Modality = "strength" | "running" | "both";
export type GateModality = "strength" | "running" | "either";

export const PHASE_KINDS = [
  "accumulation",
  "intensification",
  "realization",
  "maintenance",
  "deload",
  "c25k_stage",
  "base",
  "build",
  "specific",
  "taper",
  "recovery",
  "return_to_run",
  "return_to_lift",
  "bridge",
] as const;
export type PhaseKind = (typeof PHASE_KINDS)[number];

export const MODALITIES = ["strength", "running", "both"] as const;
export const LEADS = ["strength", "endurance", "balanced"] as const;
export const PERIODIZATION_MODELS = ["linear", "undulating", "block"] as const;
export const GOAL_KINDS = [
  "race",
  "strength_test",
  "hypertrophy",
  "general",
] as const;
export const PRIORITIES = ["A", "B", "C"] as const;
export const TRANSITION_KINDS = [
  "start",
  "advance",
  "extend",
  "repeat",
  "drop_back",
  "restart",
  "skip",
] as const;
export type TransitionKind = (typeof TRANSITION_KINDS)[number];
export const DISRUPTION_KINDS = [
  "illness",
  "injury",
  "travel",
  "stress",
  "running_gap",
  "total_inactivity",
] as const;

const STRENGTH_ONLY: readonly string[] = [
  "accumulation",
  "intensification",
  "realization",
  "deload",
  "return_to_lift",
];
const RUNNING_ONLY: readonly string[] = [
  "c25k_stage",
  "base",
  "build",
  "specific",
  "taper",
  "return_to_run",
];

/** Mirror of phase_kind_fits() in SQL. */
export function phaseKindFits(kind: string, modality: Modality): boolean {
  if (STRENGTH_ONLY.includes(kind)) return modality === "strength";
  if (RUNNING_ONLY.includes(kind)) return modality === "running";
  return ["maintenance", "recovery", "bridge"].includes(kind);
}

interface ParamSpec {
  t: "int" | "num" | "text" | "id" | "uuid" | "enum";
  min?: number;
  max?: number;
  req?: boolean;
  values?: string[];
}
interface GateSpec {
  modality: GateModality;
  params: Record<string, ParamSpec>;
  exactly_one?: string[];
  at_least_one?: string[];
  ordered?: [string, string];
  /** {tag, source, population, risk}, as exit_gate_evidence() returns it (#109). */
  evidence: RuleEvidence;
}

// BEGIN EXIT GATE CATALOGUE (strict JSON; must equal exit_gate_catalogue())
const CATALOGUE_JSON = `{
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
}`;
// END EXIT GATE CATALOGUE

export const GATE_CATALOGUE: Record<string, GateSpec> = JSON.parse(
  CATALOGUE_JSON,
);
export const GATE_NAMES = Object.keys(GATE_CATALOGUE);

/**
 * What each gate MEANS, from spec section 6: its default and what a missing
 * answer means. Returned beside every gate definition so a reader never has to
 * guess whether silence passes or blocks. Keyed by the same names as the
 * catalogue (checked by the test). The gate's evidence is the catalogue's
 * (`evidence`), never prose here (#109).
 */
export const GATE_SEMANTICS: Record<
  string,
  { means: string; missing_answer_means: string }
> = {
  sessions_done: {
    means:
      "At least `count` completed sessions in the last `window_weeks` " +
      "(default 3), shown as a count ('11 of 12'), never a percentage.",
    missing_answer_means: "A session not logged counts as not completed.",
  },
  stage_completed: {
    means:
      "Every session of the couch-to-5k stage completed, with session RPE at " +
      "or under `max_session_rpe` (default 6) when given.",
    missing_answer_means:
      "A missing RPE does not block. Reported pain blocks.",
  },
  long_run_reached: {
    means:
      "Target long run reached within the spike cap: `distance_km` (road) or " +
      "`duration_min` (trail), exactly one.",
    missing_answer_means: "Not reached until a run shows it.",
  },
  no_reported_pain: {
    means:
      "No reported pain above `max_pain` (default 3/10) and no worse " +
      "next-morning pain, for `days` (default 14).",
    missing_answer_means:
      "Not reported counts as not blocking. A red flag or reported pain blocks.",
  },
  retest_not_regressed: {
    means: "The critical-speed or time-trial retest is at or above the previous one.",
    missing_answer_means: "The gate waits for a retest.",
  },
  e1rm_gain: {
    means:
      "Rolling best-of-3-sessions e1RM from sets of <= `max_reps` (default 8) " +
      "rises >= `min_gain_pct` (default and floor 5%) from block start to end. " +
      "Single-session changes under 5% are noise.",
    missing_answer_means: "The gate waits.",
  },
  rep_pr_at_load: {
    means: "More reps at `load_kg` than at block start.",
    missing_answer_means: "Not met until a set shows it.",
  },
  rpe_drop_at_load: {
    means:
      "RPE at `load_kg` x `reps` down by >= `min_drop` (default 1) since block start.",
    missing_answer_means: "RPE missing: not evaluable, never failed.",
  },
  working_sets_done: {
    means: "Prescribed working sets completed, as a count (optionally >= `min_sets`).",
    missing_answer_means: "A set not logged counts as not completed.",
  },
  key_session_done: {
    means: "The named race-specific session or test-day rehearsal (`label`) completed.",
    missing_answer_means: "Not met until it is logged.",
  },
  no_red_flags: {
    means: "No open red flag.",
    missing_answer_means: "Not reported counts as not blocking.",
  },
  time_in_phase: {
    means:
      "At least `min_weeks` in the phase before it may exit; at `max_weeks` " +
      "the engine proposes extend, repeat or drop back instead of waiting.",
    missing_answer_means: "Counted from the confirmed transition dates.",
  },
};

export interface GateInput {
  gate: string;
  [param: string]: unknown;
}
export interface ExitGatesInput {
  all?: GateInput[];
  any?: GateInput[];
}

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// deno-lint-ignore no-control-regex
const CONTROL_RE = /[\u0000-\u001f\u007f-\u009f]/;

/**
 * Validate one gate against the catalogue and the phase's modality. Mirrors
 * exit_gate_valid() in SQL, but throws a ToolError that names what is wrong.
 * Pure; exported for the test.
 */
export function assertGate(
  g: GateInput,
  modality: Modality,
  where: string,
): void {
  const spec = GATE_CATALOGUE[g.gate];
  if (!spec) {
    throw new ToolError(
      `${where}: unknown gate '${g.gate}'. The vocabulary is closed: ` +
        GATE_NAMES.join(", ") + ".",
    );
  }
  if (
    spec.modality !== "either" && modality !== "both" &&
    spec.modality !== modality
  ) {
    throw new ToolError(
      `${where}: '${g.gate}' is a ${spec.modality} gate and this phase trains ` +
        `${modality}. Use a ${modality} gate, or put it on a ${spec.modality} phase.`,
    );
  }
  for (const [k, v] of Object.entries(g)) {
    if (k === "gate") continue;
    const p = spec.params[k];
    if (!p) {
      const known = Object.keys(spec.params);
      throw new ToolError(
        `${where}: '${g.gate}' has no parameter '${k}'` +
          (known.length ? ` (it takes: ${known.join(", ")}).` : " (it takes none)."),
      );
    }
    const bad = (why: string) =>
      new ToolError(`${where}: '${g.gate}.${k}' ${why}.`);
    switch (p.t) {
      case "int":
      case "num":
        if (typeof v !== "number" || !Number.isFinite(v)) {
          throw bad("must be a number");
        }
        if (p.t === "int" && !Number.isInteger(v)) throw bad("must be a whole number");
        if (v < p.min! || v > p.max!) {
          throw bad(`must be between ${p.min} and ${p.max}`);
        }
        break;
      case "text":
        if (
          typeof v !== "string" || v.trim().length === 0 ||
          Array.from(v).length > p.max! || CONTROL_RE.test(v)
        ) {
          throw bad(`must be single-line text of 1 to ${p.max} characters`);
        }
        break;
      case "id":
        if (
          typeof v !== "string" || v.length < 1 || v.length > 200 ||
          /\s/.test(v) || CONTROL_RE.test(v)
        ) {
          throw bad("must be an exercise id from search_exercises");
        }
        break;
      case "uuid":
        if (typeof v !== "string" || !UUID_RE.test(v)) throw bad("must be a uuid");
        break;
      case "enum":
        if (typeof v !== "string" || !p.values!.includes(v)) {
          throw bad(`must be one of ${p.values!.join(", ")}`);
        }
        break;
    }
  }
  for (const [k, p] of Object.entries(spec.params)) {
    if (p.req && !(k in g)) {
      throw new ToolError(`${where}: '${g.gate}' needs '${k}'.`);
    }
  }
  if (spec.exactly_one) {
    const n = spec.exactly_one.filter((k) => k in g).length;
    if (n !== 1) {
      throw new ToolError(
        `${where}: '${g.gate}' needs exactly one of ${spec.exactly_one.join(", ")}.`,
      );
    }
  }
  if (spec.at_least_one) {
    if (!spec.at_least_one.some((k) => k in g)) {
      throw new ToolError(
        `${where}: '${g.gate}' needs at least one of ${spec.at_least_one.join(", ")}.`,
      );
    }
  }
  if (spec.ordered) {
    const [a, b] = spec.ordered;
    if (a in g && b in g && (g[a] as number) > (g[b] as number)) {
      throw new ToolError(`${where}: '${g.gate}.${a}' may not exceed '${b}'.`);
    }
  }
}

/** Validate a phase's exit rule; returns it in canonical {all, any} form. */
export function normalizeExitGates(
  gates: ExitGatesInput | undefined,
  modality: Modality,
  phaseName: string,
): { all: GateInput[]; any: GateInput[] } {
  const all = gates?.all ?? [];
  const any = gates?.any ?? [];
  for (const [list, name] of [[all, "all"], [any, "any"]] as const) {
    if (list.length > 12) {
      throw new ToolError(
        `Phase "${phaseName}": exit_gates.${name} has ${list.length} gates; at most 12.`,
      );
    }
    list.forEach((g, i) =>
      assertGate(g, modality, `Phase "${phaseName}" exit_gates.${name}[${i}]`)
    );
  }
  return { all, any };
}

/** Every exercise id a phase's gates name, for the visibility check. */
export function gateExerciseIds(gates: {
  all: GateInput[];
  any: GateInput[];
}): string[] {
  return [...gates.all, ...gates.any]
    .map((g) => g.exercise_id)
    .filter((x): x is string => typeof x === "string");
}

/** Every event id a phase's gates name (key_session_done). */
export function gateEventIds(gates: {
  all: GateInput[];
  any: GateInput[];
}): string[] {
  return [...gates.all, ...gates.any]
    .map((g) => g.event_id)
    .filter((x): x is string => typeof x === "string");
}

/** The two sides a phase of this modality trains. */
export function tracksOf(modality: Modality): ("strength" | "running")[] {
  return modality === "both" ? ["strength", "running"] : [modality];
}

function sharesTrack(a: Modality, b: Modality): boolean {
  return a === "both" || b === "both" || a === b;
}

export interface DatedPhase {
  name: string;
  modality: Modality;
  starts_on: string;
  ends_on: string;
}

/**
 * Phases that train the same side may not share a day; a strength and a
 * running phase may (a block runs one of each). Mirrors the SQL overlap
 * trigger and season_phases_valid(). Pure; exported for the test.
 */
export function assertNoSameTrackOverlap(phases: DatedPhase[]): void {
  for (let i = 0; i < phases.length; i++) {
    for (let j = i + 1; j < phases.length; j++) {
      const a = phases[i];
      const b = phases[j];
      if (
        sharesTrack(a.modality, b.modality) &&
        a.starts_on <= b.ends_on && b.starts_on <= a.ends_on
      ) {
        throw new ToolError(
          `Phases "${a.name}" (${a.modality}, ${a.starts_on} to ${a.ends_on}) and ` +
            `"${b.name}" (${b.modality}, ${b.starts_on} to ${b.ends_on}) overlap. ` +
            "Phases that train the same side may not share a day; a strength " +
            "phase and a running phase may run concurrently. 'both' conflicts " +
            "with everything.",
        );
      }
    }
  }
}

export interface LedPhase extends DatedPhase {
  block_lead?: string | null;
}

/**
 * One lead per block (#199). Phases that share a day are one block, and a
 * block has one lead: two phases that share a day may not have two different
 * EFFECTIVE leads, `block_lead ?? seasonLead` (decisions.md 2026-12-09, the
 * #199 follow-up). Unset inherits the season's lead, so it conflicts with a
 * phase naming another; a phase with no lead of its own and no season lead
 * has none and never conflicts. Mirrors block_lead_conflict(phases,
 * season_lead) in supabase/migrations/20261209230000_effective_block_lead.sql,
 * which the database runs on the same draft; this says it first, naming the
 * phases. Pure; exported for the test.
 */
export function assertOneLeadPerBlock(phases: LedPhase[], seasonLead?: string | null): void {
  const season = seasonLead ?? null;
  const leadOf = (p: LedPhase) => p.block_lead ?? season;
  const said = (p: LedPhase) => (p.block_lead == null ? `the season's ${season}` : p.block_lead);
  for (let i = 0; i < phases.length; i++) {
    for (let j = i + 1; j < phases.length; j++) {
      const a = phases[i];
      const b = phases[j];
      const la = leadOf(a);
      const lb = leadOf(b);
      if (
        la != null && lb != null && la !== lb &&
        a.starts_on <= b.ends_on && b.starts_on <= a.ends_on
      ) {
        throw new ToolError(
          `Phases "${a.name}" (${a.modality}, ${a.starts_on} to ${a.ends_on}) and ` +
            `"${b.name}" (${b.modality}, ${b.starts_on} to ${b.ends_on}) share days, so ` +
            `they are one block, and a block has one lead: they name two ` +
            `(${said(a)} and ${said(b)}). Give the phases that share days ` +
            "the same block_lead (strength, endurance or balanced), or leave " +
            `block_lead unset on each: unset means the season's lead (${season ?? "none"}).`,
        );
      }
    }
  }
}

/** Key-sorted JSON, so two proposals with the same content compare equal
 *  whatever order their keys arrived in (jsonb reorders keys). */
export function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) {
    return `[${value.map(canonicalJson).join(",")}]`;
  }
  if (value !== null && typeof value === "object") {
    const entries = Object.entries(value as Record<string, unknown>)
      .filter(([, v]) => v !== undefined)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${canonicalJson(v)}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

/** A gate definition with its meaning and its evidence ({tag, source,
 *  population, risk}, #109), as get_season returns it. */
export function describeGate(g: GateInput) {
  const spec = GATE_CATALOGUE[g.gate];
  const sem = GATE_SEMANTICS[g.gate];
  const { gate, ...params } = g;
  return {
    gate,
    params,
    modality: spec?.modality ?? null,
    means: sem?.means ?? null,
    missing_answer_means: sem?.missing_answer_means ?? null,
    evidence: spec?.evidence ?? null,
  };
}
