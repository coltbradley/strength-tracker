// Seasons (ST-98): the coach drafts, the athlete confirms.
//
// Four tools. `get_season` reads the live season: its goals and lead, its
// phases with their exit-gate DEFINITIONS (what each gate means and what a
// missing answer means; evaluation is the guardrails engine's job, not this
// one's), the derived phase state per side, the transition history, the
// events, and what is waiting for the athlete's yes or no.
//
// The three writes are PROPOSALS and nothing else:
//   propose_season        a whole season as a season_proposals row. It never
//                         touches training_plans: the live plan stays the
//                         plan until the athlete runs confirm_season_proposal()
//                         in the app, which only their own session can.
//   propose_phase_change  an unconfirmed phase_transitions row. Phase state is
//                         derived from confirmed rows only.
//   record_disruption     an unconfirmed disruptions row.
// Each table's trigger refuses a confirmed row from anything but the owner's
// own session, and this server is the service role with no auth.uid(), so
// these tools structurally cannot make anything true. That is why they are ON
// for the in-app coach (docs/decisions.md 2026-12-06: the coach may draft
// seasons and phase changes; the athlete confirms in the app).
//
// #189: a season draft and a phase change store how they were made, as an
// adaptation proposal does (TP-9, lib/provenance.ts): the training state's
// fingerprint and the turn's prompt and model. A phase change also cites the
// ids it rests on (evidence_ids), each present in what it freezes: a gate of
// the phase it moves from (gate_evidence, #109), a warned rule, or a rule id
// from the training state's evidence, frozen with it.
//
// Everything is scoped to db.ownerId in code: the service role bypasses RLS.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must, visibleExerciseIds } from "../lib/db.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import { trimmedSingleLineName, trimmedText } from "../lib/writeValidation.ts";
import {
  BLOCK_LEAD_CONFLICT,
  dbRefusal,
  guard,
  jsonResult,
  OPEN_PROPOSALS_FULL,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import {
  assertNoSameTrackOverlap,
  assertOneLeadPerBlock,
  canonicalJson,
  describeGate,
  DISRUPTION_KINDS,
  type ExitGatesInput,
  gateEventIds,
  gateExerciseIds,
  type GateInput,
  GATE_NAMES,
  GOAL_KINDS,
  LEADS,
  MODALITIES,
  type Modality,
  normalizeExitGates,
  PERIODIZATION_MODELS,
  PHASE_KINDS,
  phaseKindFits,
  PRIORITIES,
  tracksOf,
  TRANSITION_KINDS,
  type TransitionKind,
} from "../lib/seasons.ts";
import { checkGuardrails, guardrailSummary, refuseIfBlocked } from "../lib/guardrails.ts";
import { checkCitations, proposalProvenance } from "../lib/provenance.ts";

const UUID = z.string().guid();

/** Where a phase change's citable ids come from, for its refusal (#189). */
const PHASE_CHANGE_CITATION_SOURCES =
  "Gate ids are the exit gates of the phase it moves from, as get_guardrails evaluates them; rule ids are " +
  "the rules a warning here names or the training state's evidence.";

/** The evidence_ids input propose_phase_change takes (#189). */
const PHASE_CHANGE_EVIDENCE_IDS = z.array(z.string().min(1).max(120)).max(10).describe(
  "The evidence this change rests on, by id (1 to 10): a gate of the phase it moves from (e.g. " +
    "'working_sets_done', 'time_in_phase', 'long_run_reached'; get_guardrails evaluates them), a rule a " +
    "warning on this change names, or a rule id from the training state's evidence. Every id must be in " +
    "what the server freezes with the proposal, or it is refused with the ids it could cite.",
);

function addDays(iso: string, days: number): string {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

// ---------------------------------------------------------------------------
// Schemas

const gateSchema = z
  .object({
    gate: z
      .string()
      .describe(`One of: ${GATE_NAMES.join(", ")}.`),
  })
  .passthrough();

const exitGatesSchema = z
  .object({
    all: z.array(gateSchema).max(12).optional(),
    any: z.array(gateSchema).max(12).optional(),
  })
  .describe(
    "The phase's exit rule: every gate in `all` must pass and, if `any` is " +
      "non-empty, at least one gate in `any`. Example strength block: " +
      '{"all":[{"gate":"working_sets_done"},{"gate":"time_in_phase",' +
      '"min_weeks":4,"max_weeks":6}],"any":[{"gate":"e1rm_gain",' +
      '"exercise_id":"Barbell_Squat"},{"gate":"rep_pr_at_load",' +
      '"exercise_id":"Barbell_Squat","load_kg":120}]}. Gates are counts or ' +
      "measured changes, never a done/planned percentage.",
  );

const RULE_DATE = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "a YYYY-MM-DD date");
const RULE_NUM = (max: number) => z.number().finite().min(0).max(max);

/**
 * The phase `rules` keys the guardrails engine reads
 * (guardrail_check_season, migration 20261207060200). An unrecognised key or
 * a value of the wrong type is a ToolError here, not a Postgres 22P02 on a
 * ::numeric cast. All optional.
 */
export const phaseRulesSchema = z.object({
  target_long_run_km: RULE_NUM(500).optional(),
  target_long_run_min: RULE_NUM(2000).optional(),
  first_long_run_km: RULE_NUM(500).optional(),
  first_long_run_min: RULE_NUM(2000).optional(),
  quality_sessions_per_week: RULE_NUM(14).optional(),
  weekly_km_start: RULE_NUM(1000).optional(),
  weekly_km_end: RULE_NUM(1000).optional(),
  taper_volume_cut_pct: RULE_NUM(100).optional(),
  taper_intensity_held: z.boolean().optional(),
  taper_frequency_held: z.boolean().optional(),
  descent_every_days: RULE_NUM(365).optional(),
  descent_until: RULE_DATE.optional(),
  fuelling_g_per_h: RULE_NUM(300).optional(),
  fuelling_from: RULE_DATE.optional(),
  lift_run_hours_apart: RULE_NUM(48).optional(),
  run_before_heavy_lower_hours: z.number().finite().min(-96).max(96).optional(),
  run_kind: z.enum(["hard", "long", "key"]).optional(),
}).strict();
export type PhaseRules = z.infer<typeof phaseRulesSchema>;

export const PHASE_RULES_DESCRIPTION =
  "Phase-level rule parameters for the guardrails engine; an object with only " +
  "these optional keys (numbers are numbers, not strings): " +
  "target_long_run_km, target_long_run_min (the long run the phase should " +
  "reach by its end: checked against the athlete's own ramp); " +
  "first_long_run_km, first_long_run_min (the longest run in the phase's " +
  "first week: held to the spike cap); quality_sessions_per_week (cap 2 " +
  "unless the athlete raised it); weekly_km_start, weekly_km_end (novice " +
  "ramp); taper_volume_cut_pct, taper_intensity_held (boolean), " +
  "taper_frequency_held (boolean) on a taper phase; descent_every_days, " +
  "descent_until (YYYY-MM-DD) and fuelling_g_per_h, fuelling_from " +
  "(YYYY-MM-DD) for an ultra; lift_run_hours_apart (hours between lifting " +
  "and running on the same day), run_before_heavy_lower_hours (hours from a " +
  "run to heavy lower-body work; negative when the lift comes first) with " +
  "run_kind ('hard', 'long' or 'key', default 'hard'). Anything else is " +
  "refused. The engine checks only what a phase declares.";

/** Validate a phase's rules; a ToolError names the key and what it must be. */
export function normalizePhaseRules(
  rules: Record<string, unknown> | undefined,
  phaseName: string,
): PhaseRules | undefined {
  if (rules === undefined) return undefined;
  const parsed = phaseRulesSchema.safeParse(rules);
  if (parsed.success) return parsed.data;
  const why = parsed.error.issues
    .map((i) => {
      if (i.code === "unrecognized_keys") {
        return `unknown rule key(s) ${i.keys.map((k) => `'${k}'`).join(", ")}`;
      }
      return `rules.${i.path.join(".")}: ${i.message}`;
    })
    .join("; ");
  throw new ToolError(
    `Phase "${phaseName}": invalid rules (${why}). Recognised keys: ` +
      `${Object.keys(phaseRulesSchema.shape).join(", ")}.`,
  );
}

export const seasonPhaseSchema = z.object({
  name: trimmedSingleLineName(60, "phase name"),
  kind: z.enum(PHASE_KINDS),
  modality: z
    .enum(MODALITIES)
    .describe(
      "Which side it trains. A block runs one strength and one running " +
        "phase concurrently; phases of the same side may not share a day. " +
        "'both' is one phase for the whole athlete and conflicts with every " +
        "other phase it overlaps.",
    ),
  starts_on: z.string().describe("YYYY-MM-DD, first day."),
  ends_on: z.string().describe("YYYY-MM-DD, last day, inclusive."),
  focus: trimmedText(300, "focus").optional(),
  progression: trimmedText(300, "progression").optional(),
  sessions_per_week: z.number().int().min(1).max(14).optional(),
  primary_exercise_ids: z.array(z.string().min(1).max(200)).max(12).optional(),
  notes: trimmedText(1000, "notes").optional(),
  exit_gates: exitGatesSchema.optional(),
  rules: z.record(z.string(), z.unknown()).optional().describe(PHASE_RULES_DESCRIPTION),
  periodization_model: z.enum(PERIODIZATION_MODELS).optional().describe(
    "The coach's preference, recorded. Never claim one is optimal.",
  ),
  block_lead: z.enum(LEADS).optional().describe(
    "Whose key sessions are protected in this block; defaults to the season's lead. " +
      "Phases that share days are one block and must have one lead: an unset block_lead " +
      "counts as the season's lead, so it may not sit beside a phase naming another.",
  ),
});
export type SeasonPhaseInput = z.infer<typeof seasonPhaseSchema>;

export const seasonEventSchema = z.object({
  kind: z.enum(["race", "strength_test"]),
  name: trimmedSingleLineName(120, "event name"),
  event_on: z.string().describe("YYYY-MM-DD."),
  priority: z.enum(PRIORITIES),
  distance_km: z.number().positive().max(1000).optional(),
  ascent_m: z.number().int().min(0).max(30000).optional(),
  descent_m: z.number().int().min(0).max(30000).optional(),
  terrain: z.enum(["road", "trail", "track", "mixed", "treadmill"]).optional(),
  exercise_id: z.string().min(1).max(200).optional(),
  attempts: z.number().int().min(1).max(9).optional(),
  notes: trimmedText(500, "event notes").optional(),
});
export type SeasonEventInput = z.infer<typeof seasonEventSchema>;

export const seasonGoalSchema = z.object({
  kind: z.enum(GOAL_KINDS),
  priority: z.enum(PRIORITIES),
  label: trimmedSingleLineName(120, "goal label"),
  event_id: UUID.optional().describe("An existing event (get_season lists them)."),
  event_index: z.number().int().min(0).max(19).optional().describe(
    "Index into this proposal's `events`, for a race proposed alongside.",
  ),
  goal_id: UUID.optional().describe("An existing e1RM goal (set_goal)."),
  exercise_id: z.string().min(1).max(200).optional(),
  muscles: z.array(z.string().min(1).max(40)).min(1).max(20).optional(),
  notes: trimmedText(300, "goal notes").optional(),
});
export type SeasonGoalInput = z.infer<typeof seasonGoalSchema>;

// ---------------------------------------------------------------------------
// Pure validation (exported for the tests)

export interface NormalizedSeason {
  starts_on: string;
  ends_on: string;
  phases: Record<string, unknown>[];
  events: Record<string, unknown>[];
  goals: Record<string, unknown>[];
}

function compact<T extends Record<string, unknown>>(o: T): Record<string, unknown> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined));
}

export function validateSeason(args: {
  starts_on?: string;
  ends_on?: string;
  /** The season's lead: a phase with no block_lead takes it (#199). */
  lead?: string | null;
  phases: SeasonPhaseInput[];
  events?: SeasonEventInput[];
  goals?: SeasonGoalInput[];
}): NormalizedSeason {
  const phases = args.phases;
  if (phases.length === 0) throw new ToolError("A season needs at least one phase.");
  if (phases.length > 24) throw new ToolError("A season has at most 24 phases.");

  const normalized = phases.map((p, i) => {
    assertIsoDate(p.starts_on, `phases[${i}].starts_on`);
    assertIsoDate(p.ends_on, `phases[${i}].ends_on`);
    if (p.ends_on < p.starts_on) {
      throw new ToolError(
        `Phase "${p.name}" ends (${p.ends_on}) before it starts (${p.starts_on}).`,
      );
    }
    if (!phaseKindFits(p.kind, p.modality as Modality)) {
      throw new ToolError(
        `Phase "${p.name}": a '${p.kind}' phase cannot be modality '${p.modality}'. ` +
          "accumulation, intensification, realization, deload and return_to_lift " +
          "are strength; c25k_stage, base, build, specific, taper and " +
          "return_to_run are running; maintenance, recovery and bridge fit either " +
          "side or both.",
      );
    }
    const gates = normalizeExitGates(
      p.exit_gates as ExitGatesInput | undefined,
      p.modality as Modality,
      p.name,
    );
    return compact({
      name: p.name,
      kind: p.kind,
      modality: p.modality,
      starts_on: p.starts_on,
      ends_on: p.ends_on,
      focus: p.focus,
      progression: p.progression,
      sessions_per_week: p.sessions_per_week,
      primary_exercise_ids: p.primary_exercise_ids,
      notes: p.notes,
      exit_gates: gates,
      rules: normalizePhaseRules(p.rules, p.name),
      periodization_model: p.periodization_model,
      block_lead: p.block_lead,
    });
  });
  // position comes from array order and resolveTransition reads it as time
  // (advance, skip, drop_back), so a side's phases must be listed by date.
  for (const track of ["strength", "running"] as const) {
    let prev: SeasonPhaseInput | undefined;
    for (const p of phases) {
      if (p.modality !== track && p.modality !== "both") continue;
      if (prev && p.starts_on <= prev.starts_on) {
        throw new ToolError(
          `Phases must be listed in date order per side: "${p.name}" ` +
            `(from ${p.starts_on}) is listed after "${prev.name}" (from ` +
            `${prev.starts_on}) on the ${track} side. Reorder the array; position follows it.`,
        );
      }
      prev = p;
    }
  }
  assertNoSameTrackOverlap(
    phases.map((p) => ({
      name: p.name,
      modality: p.modality as Modality,
      starts_on: p.starts_on,
      ends_on: p.ends_on,
    })),
  );
  assertOneLeadPerBlock(
    phases.map((p) => ({
      name: p.name,
      modality: p.modality as Modality,
      starts_on: p.starts_on,
      ends_on: p.ends_on,
      block_lead: p.block_lead,
    })),
    args.lead,
  );

  const first = phases.map((p) => p.starts_on).sort()[0];
  const last = phases.map((p) => p.ends_on).sort().at(-1)!;
  const starts_on = args.starts_on === undefined
    ? first
    : assertIsoDate(args.starts_on, "starts_on");
  const ends_on = args.ends_on === undefined
    ? last
    : assertIsoDate(args.ends_on, "ends_on");
  if (ends_on < starts_on) {
    throw new ToolError(`The season ends (${ends_on}) before it starts (${starts_on}).`);
  }
  if (first < starts_on || last > ends_on) {
    throw new ToolError(
      `The phases run ${first} to ${last}, outside the season's own dates ` +
        `(${starts_on} to ${ends_on}). Widen the season or omit starts_on and ` +
        "ends_on to derive them from the phases.",
    );
  }

  const events = (args.events ?? []).map((e, i) => {
    assertIsoDate(e.event_on, `events[${i}].event_on`);
    if (e.kind === "race" && (e.exercise_id !== undefined || e.attempts !== undefined)) {
      throw new ToolError(
        `Event "${e.name}": a race has no exercise_id or attempts; those are for a strength_test.`,
      );
    }
    if (e.kind === "strength_test") {
      if (e.exercise_id === undefined) {
        throw new ToolError(`Event "${e.name}": a strength_test names its exercise_id.`);
      }
      if (
        e.distance_km !== undefined || e.ascent_m !== undefined ||
        e.descent_m !== undefined || e.terrain !== undefined
      ) {
        throw new ToolError(
          `Event "${e.name}": distance, vert and terrain are for a race, not a strength_test.`,
        );
      }
    }
    return compact({ ...e });
  });
  if (events.length > 20) throw new ToolError("A season proposes at most 20 events.");

  const goals = (args.goals ?? []).map((g) => {
    if (g.event_id !== undefined && g.event_index !== undefined) {
      throw new ToolError(`Goal "${g.label}": give event_id OR event_index, not both.`);
    }
    if (g.event_index !== undefined && g.event_index >= events.length) {
      throw new ToolError(
        `Goal "${g.label}": event_index ${g.event_index} is past this proposal's ` +
          `${events.length} event(s).`,
      );
    }
    if (g.kind === "race" && g.event_id === undefined && g.event_index === undefined) {
      throw new ToolError(
        `Goal "${g.label}": a race goal points at its event (event_id of an existing ` +
          "event, or event_index into this proposal's events).",
      );
    }
    if (g.kind === "strength_test" && g.exercise_id === undefined) {
      throw new ToolError(`Goal "${g.label}": a strength_test goal names its exercise_id.`);
    }
    if (g.kind === "hypertrophy" && g.muscles === undefined) {
      throw new ToolError(`Goal "${g.label}": a hypertrophy goal names its muscles.`);
    }
    return compact({ ...g });
  });
  if (goals.length > 12) throw new ToolError("A season has at most 12 goals.");

  return { starts_on, ends_on, phases: normalized, events, goals };
}

/**
 * Resolve which phase a proposed transition leaves and enters, from the live
 * plan's phases and the derived state. Pure; exported for the test.
 */
export interface PhaseLite {
  id: string;
  name: string;
  position: number;
  modality: Modality;
  starts_on: string;
  ends_on: string;
}
export interface StateLite {
  track: "strength" | "running";
  phase_id: string;
  phase_name: string;
  days_in_phase: number;
  current_ends_on: string;
}

export function resolveTransition(
  kind: TransitionKind,
  toPhaseId: string | undefined,
  track: "strength" | "running" | undefined,
  phases: PhaseLite[],
  state: StateLite[],
): { from: PhaseLite | null; to: PhaseLite; track: "strength" | "running" | null } {
  const byId = new Map(phases.map((p) => [p.id, p]));
  const to0 = toPhaseId === undefined ? undefined : byId.get(toPhaseId);
  if (toPhaseId !== undefined && to0 === undefined) {
    throw new ToolError(
      `${toPhaseId} is not a phase of the live season. get_season lists them.`,
    );
  }
  const current = (t: "strength" | "running") => state.find((s) => s.track === t);

  if (kind === "start") {
    if (to0 === undefined) throw new ToolError("'start' needs to_phase_id.");
    for (const t of tracksOf(to0.modality)) {
      const cur = current(t);
      if (cur) {
        throw new ToolError(
          `The ${t} side is already in "${cur.phase_name}". 'start' is only for a ` +
            "side with no phase in effect; propose advance, skip or drop_back instead.",
        );
      }
    }
    return { from: null, to: to0, track: null };
  }

  // Which side the change is on.
  let side = track;
  if (side === undefined && to0 !== undefined && to0.modality !== "both") {
    side = to0.modality;
  }
  if (side === undefined) {
    const sides = state.map((s) => s.track);
    const distinct = [...new Set(state.map((s) => s.phase_id))];
    if (sides.length === 1 || (sides.length > 1 && distinct.length === 1)) {
      side = sides[0];
    } else {
      throw new ToolError(
        "Say which side this changes: pass track 'strength' or 'running'.",
      );
    }
  }
  const cur = current(side);
  if (!cur) {
    throw new ToolError(
      `No phase is in effect on the ${side} side, so there is nothing to ${kind}. ` +
        "Propose 'start' into its first phase.",
    );
  }
  const from = byId.get(cur.phase_id)!;
  if (to0 !== undefined && !tracksOf(to0.modality).includes(side)) {
    throw new ToolError(
      `"${to0.name}" trains ${to0.modality}, not the ${side} side.`,
    );
  }

  if (kind === "extend" || kind === "repeat") {
    if (to0 !== undefined && to0.id !== from.id) {
      throw new ToolError(
        `'${kind}' stays in the current phase ("${from.name}"); omit to_phase_id.`,
      );
    }
    return { from, to: from, track: side };
  }
  if (to0 === undefined) throw new ToolError(`'${kind}' needs to_phase_id.`);
  const to = to0;
  if ((kind === "advance" || kind === "skip") && to.position <= from.position) {
    throw new ToolError(
      `'${kind}' moves forward, and "${to.name}" is not after "${from.name}". ` +
        "Use drop_back or restart to go back.",
    );
  }
  if (kind === "skip") {
    const between = phases.filter((p) =>
      p.position > from.position && p.position < to.position &&
      tracksOf(p.modality).includes(side!)
    );
    if (between.length === 0) {
      throw new ToolError(
        `Nothing on the ${side} side lies between "${from.name}" and "${to.name}"; that is an advance, not a skip.`,
      );
    }
  }
  if (kind === "drop_back" && to.position >= from.position) {
    throw new ToolError(
      `'drop_back' goes to an earlier phase, and "${to.name}" is not before "${from.name}".`,
    );
  }
  if (kind === "restart" && to.position > from.position) {
    throw new ToolError(
      `'restart' restarts the current phase or an earlier one, not "${to.name}".`,
    );
  }
  return { from, to, track: side };
}

// ---------------------------------------------------------------------------
// Reads shared by the tools

interface PlanRow {
  id: string;
  objective: string;
  starts_on: string;
  ends_on: string;
  source_note: string | null;
  confirmed_at: string | null;
  created_at: string;
  goals: Record<string, unknown>[];
  lead: string | null;
  proposal_id: string | null;
}

interface PhaseRow {
  id: string;
  position: number;
  name: string;
  kind: string | null;
  modality: Modality;
  starts_on: string;
  ends_on: string;
  focus: string | null;
  progression: string | null;
  sessions_per_week: number | null;
  primary_exercise_ids: string[];
  notes: string | null;
  exit_gates: { all?: GateInput[]; any?: GateInput[] };
  rules: Record<string, unknown>;
  periodization_model: string | null;
  block_lead: string | null;
}

interface StateRow extends StateLite {
  phase_kind: string | null;
  modality: Modality;
  transition_id: string;
  transition_kind: string;
  transition_on: string;
  phase_started_on: string;
  planned_ends_on: string;
}

async function livePlan(db: Db): Promise<PlanRow | null> {
  const { data, error } = await db.client
    .from("training_plans")
    .select(
      "id, objective, starts_on, ends_on, source_note, confirmed_at, created_at, " +
        "goals, lead, proposal_id",
    )
    .eq("user_id", db.ownerId)
    .is("superseded_at", null)
    .maybeSingle();
  if (error) throw new Error(`live plan lookup: ${error.message}`);
  return (data as PlanRow | null) ?? null;
}

async function planPhases(db: Db, planId: string): Promise<PhaseRow[]> {
  return must(
    await db.client
      .from("plan_phases")
      .select(
        "id, position, name, kind, modality, starts_on, ends_on, focus, progression, " +
          "sessions_per_week, primary_exercise_ids, notes, exit_gates, rules, " +
          "periodization_model, block_lead",
      )
      .eq("user_id", db.ownerId)
      .eq("plan_id", planId)
      .order("position", { ascending: true }),
    "season phases",
  ) as unknown as PhaseRow[];
}

async function phaseState(db: Db, planId: string): Promise<StateRow[]> {
  return must(
    await db.client
      .from("v_phase_state")
      .select(
        "track, phase_id, phase_name, phase_kind, modality, transition_id, " +
          "transition_kind, transition_on, phase_started_on, planned_ends_on, " +
          "current_ends_on, days_in_phase",
      )
      .eq("user_id", db.ownerId)
      .eq("plan_id", planId),
    "phase state",
  ) as unknown as StateRow[];
}

/** Owner-scoped, live (not discarded) events among `ids`. */
async function ownedEventIds(db: Db, ids: string[]): Promise<Set<string>> {
  if (ids.length === 0) return new Set();
  const rows = must(
    await db.client
      .from("events")
      .select("id")
      .eq("user_id", db.ownerId)
      .is("discarded_at", null)
      .in("id", ids),
    "events lookup",
  ) as unknown as { id: string }[];
  return new Set(rows.map((r) => r.id));
}

// ---------------------------------------------------------------------------
// get_season

export function registerGetSeason(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_season",
    {
      title: "Get season",
      description:
        "The athlete's live season: objective, lead and goals (race, " +
        "strength_test, hypertrophy, general; A/B/C), its phases with kind, " +
        "modality and EXIT GATE DEFINITIONS (each with what it means and what " +
        "a missing answer means), the current phase on each side (strength, " +
        "running) derived from confirmed transitions, the transition history, " +
        "the season's events (races, tests), and what is waiting for the " +
        "athlete to confirm: season drafts, phase changes and disruptions. " +
        "Gates are definitions only: get_guardrails says whether one has " +
        "passed. Pending items are proposals, not facts. Use this rather than " +
        "get_training_plan for goals, races and which phase is in effect; " +
        "get_training_plan lists the programs filed under each phase.",
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_season", async () => {
        // The plan's own reads need its id; the rest need only the caller.
        const [[plan, phases, state, transitions], events, seasonDrafts, disruptionProposals, disruptions] = await Promise.all([
          (async () => {
            const plan = await livePlan(db);
            const [phases, state, transitions] = plan === null
              ? [[], [], []] as [PhaseRow[], StateRow[], Record<string, unknown>[]]
              : await Promise.all([
                planPhases(db, plan.id),
                phaseState(db, plan.id),
                (async () => must(
                  await db.client
                    .from("phase_transitions")
                    .select(
                      "id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, " +
                        "reason, proposed_by, confirmed_at, dismissed_at, created_at",
                    )
                    .eq("user_id", db.ownerId)
                    .eq("plan_id", plan.id)
                    .order("effective_on", { ascending: true }),
                  "phase transitions",
                ) as unknown as Record<string, unknown>[])(),
              ]);
            return [plan, phases, state, transitions] as const;
          })(),
          (async () =>
            must(
              await db.client
                .from("events")
                .select(
                  "id, kind, name, event_on, priority, distance_km, ascent_m, descent_m, " +
                    "terrain, exercise_id, attempts, activity_id, notes",
                )
                .eq("user_id", db.ownerId)
                .is("discarded_at", null)
                .order("event_on", { ascending: true })
                .limit(100),
              "events",
            ) as unknown as Record<string, unknown>[])(),
          (async () =>
            must(
              await db.client
                .from("season_proposals")
                .select("id, objective, starts_on, ends_on, lead, live_plan_id, created_at")
                .eq("user_id", db.ownerId)
                .is("confirmed_at", null)
                .is("dismissed_at", null)
                .order("created_at", { ascending: false })
                .limit(10),
              "season proposals",
            ) as unknown as Record<string, unknown>[])(),
          (async () =>
            must(
              await db.client
                .from("v_disruption_proposals")
                .select("disruption_id, kind, starts_on, ends_on, fever_days, episode_id, note, proposed_at")
                .eq("user_id", db.ownerId)
                .order("starts_on", { ascending: false })
                .limit(20),
              "disruption proposals",
            ) as unknown as Record<string, unknown>[])(),
          (async () =>
            must(
              await db.client
                .from("v_disruptions")
                .select("disruption_id, kind, starts_on, ends_on, ongoing, days, fever_days, episode_id, note")
                .eq("user_id", db.ownerId)
                .order("starts_on", { ascending: false })
                .limit(20),
              "disruptions",
            ) as unknown as Record<string, unknown>[])(),
        ]);

        const name = new Map(phases.map((p) => [p.id, p.name]));
        const decided = transitions.filter((t) => t.confirmed_at !== null);
        const pendingChanges = transitions.filter(
          (t) => t.confirmed_at === null && t.dismissed_at === null,
        );
        const shapeTransition = (t: Record<string, unknown>) => ({
          transition_id: t.id,
          kind: t.kind,
          from_phase: t.from_phase_id ? name.get(t.from_phase_id as string) ?? t.from_phase_id : null,
          to_phase: name.get(t.to_phase_id as string) ?? t.to_phase_id,
          to_phase_id: t.to_phase_id,
          effective_on: t.effective_on,
          revised_ends_on: t.revised_ends_on,
          reason: t.reason,
          proposed_by: t.proposed_by,
        });

        return jsonResult({
          data: {
            season: plan === null ? null : {
              plan_id: plan.id,
              objective: plan.objective,
              starts_on: plan.starts_on,
              ends_on: plan.ends_on,
              lead: plan.lead,
              goals: plan.goals ?? [],
              confirmed: plan.confirmed_at !== null,
              from_proposal: plan.proposal_id,
            },
            current: state.map((s) => ({
              track: s.track,
              phase_id: s.phase_id,
              phase: s.phase_name,
              kind: s.phase_kind,
              since: s.phase_started_on,
              days_in_phase: s.days_in_phase,
              planned_ends_on: s.planned_ends_on,
              current_ends_on: s.current_ends_on,
              via: s.transition_kind,
            })),
            phases: phases.map((p) => ({
              phase_id: p.id,
              position: p.position,
              name: p.name,
              kind: p.kind,
              modality: p.modality,
              starts_on: p.starts_on,
              ends_on: p.ends_on,
              block_lead: p.block_lead ?? plan?.lead ?? null,
              focus: p.focus,
              progression: p.progression,
              sessions_per_week: p.sessions_per_week,
              periodization_model: p.periodization_model,
              exit_gates: {
                all: (p.exit_gates?.all ?? []).map(describeGate),
                any: (p.exit_gates?.any ?? []).map(describeGate),
              },
              rules: p.rules,
            })),
            transitions: decided.map(shapeTransition),
            events,
            disruptions,
            pending: {
              seasons: seasonDrafts,
              phase_changes: pendingChanges.map(shapeTransition),
              disruptions: disruptionProposals,
            },
          },
          metadata: {
            gates_evaluated: false,
            gates_tool: "get_guardrails evaluates the current phases' exit gates and safety.",
            note: plan === null
              ? "No live season. propose_season drafts one for the athlete to confirm in the app."
              : "Exit gates are definitions; nothing here says whether one has passed. " +
                "Everything under pending is a proposal the athlete has not confirmed: " +
                "never describe it as decided.",
          },
        });
      }),
  );
}

// ---------------------------------------------------------------------------
// propose_season

export function registerProposeSeason(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_season",
    {
      title: "Propose season",
      description:
        "Draft a whole SEASON for the athlete to confirm in the app: objective, " +
        "lead (strength, endurance or balanced), goals (race, strength_test, " +
        "hypertrophy, general; each A, B or C), dated phases (kind, modality, " +
        "exit gates from a closed vocabulary) and the events it is built " +
        "around. It is a DRAFT: the current plan stays in force, nothing " +
        "changes until the athlete confirms it in the app, and you cannot " +
        "confirm it. Run one strength phase and one running phase " +
        "concurrently where both are trained; phases on the same side may not " +
        "share a day. Gates are counts or measured changes, never a " +
        "percentage of planned sessions. Ask the athlete for the season's " +
        "priorities, test dates and periodization model rather than deciding " +
        "them. After calling, tell them in a line what you drafted and that it " +
        "is waiting for them to confirm.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        objective: trimmedText(1000, "objective"),
        starts_on: z.string().optional().describe("Defaults to the first phase's start."),
        ends_on: z.string().optional().describe("Defaults to the last phase's end."),
        lead: z.enum(LEADS).optional(),
        goals: z.array(seasonGoalSchema).max(12).optional(),
        phases: z.array(seasonPhaseSchema).min(1).max(24),
        events: z.array(seasonEventSchema).max(20).optional(),
        rationale: trimmedText(2000, "rationale").optional().describe(
          "Why the season is shaped this way, for the athlete reading the draft.",
        ),
        source_note: trimmedSingleLineName(120, "source_note").optional(),
      },
    },
    (args) =>
      guard(ctx, "propose_season", async () => {
        const season = validateSeason(args);

        // Exercise ids, through the visibility gate every exercise read takes.
        const exerciseIds = [
          ...new Set([
            ...season.phases.flatMap((p) => (p.primary_exercise_ids as string[] | undefined) ?? []),
            ...season.phases.flatMap((p) =>
              gateExerciseIds(p.exit_gates as { all: GateInput[]; any: GateInput[] })
            ),
            ...season.goals.map((g) => g.exercise_id as string | undefined).filter((x): x is string => !!x),
            ...season.events.map((e) => e.exercise_id as string | undefined).filter((x): x is string => !!x),
          ]),
        ];
        const visible = await visibleExerciseIds(db, exerciseIds);
        const unknown = exerciseIds.filter((id) => !visible.has(id));
        if (unknown.length > 0) {
          throw new ToolError(
            `Unknown exercise id(s): ${unknown.join(", ")}. Use ids from search_exercises.`,
          );
        }

        const eventIds = [
          ...new Set([
            ...season.goals.map((g) => g.event_id as string | undefined).filter((x): x is string => !!x),
            ...season.phases.flatMap((p) =>
              gateEventIds(p.exit_gates as { all: GateInput[]; any: GateInput[] })
            ),
          ]),
        ];
        const owned = await ownedEventIds(db, eventIds);
        const missingEvents = eventIds.filter((id) => !owned.has(id));
        if (missingEvents.length > 0) {
          throw new ToolError(
            `Unknown event id(s): ${missingEvents.join(", ")}. get_season lists the ` +
              "athlete's events; propose a new one in `events` and point at it with event_index.",
          );
        }

        const goalIds = season.goals.map((g) => g.goal_id as string | undefined).filter((x): x is string => !!x);
        if (goalIds.length > 0) {
          const rows = must(
            await db.client.from("goals").select("id").eq("user_id", db.ownerId).in("id", goalIds),
            "goals lookup",
          ) as unknown as { id: string }[];
          const have = new Set(rows.map((r) => r.id));
          const missing = goalIds.filter((id) => !have.has(id));
          if (missing.length > 0) {
            throw new ToolError(`Unknown goal id(s): ${missing.join(", ")}.`);
          }
        }

        // The guardrails engine (ST-97): a draft that breaks a STRONG or
        // MODERATE rule, or the athlete's own CONVENTION setting, is refused
        // with the rule's reason before anything is written.
        const guardrails = await checkGuardrails(db, "guardrail_check_season", {
          p_draft: { goals: season.goals, phases: season.phases, events: season.events },
        });
        refuseIfBlocked(guardrails, "This season draft");

        // #189: how the draft was made, written by the server, never the
        // model. A state that cannot be read refuses the draft (NULL means
        // written before #189, never "could not read").
        const provenance = await proposalProvenance(db, ctx);

        const live = await livePlan(db);
        const content = {
          objective: args.objective,
          starts_on: season.starts_on,
          ends_on: season.ends_on,
          lead: args.lead ?? null,
          goals: season.goals,
          phases: season.phases,
          events: season.events,
          live_plan_id: live?.id ?? null,
        };

        // The same draft twice (a retried turn) is one draft, not two cards.
        const pending = must(
          await db.client
            .from("season_proposals")
            .select("id, objective, starts_on, ends_on, lead, goals, phases, events, live_plan_id")
            .eq("user_id", db.ownerId)
            .is("confirmed_at", null)
            .is("dismissed_at", null),
          "pending season proposals",
        ) as unknown as Record<string, unknown>[];
        const key = canonicalJson(content);
        const duplicate = pending.find((p) =>
          canonicalJson({
            objective: p.objective,
            starts_on: p.starts_on,
            ends_on: p.ends_on,
            lead: p.lead ?? null,
            goals: p.goals,
            phases: p.phases,
            events: p.events,
            live_plan_id: p.live_plan_id ?? null,
          }) === key
        );

        const id = duplicate ? (duplicate.id as string) : crypto.randomUUID();
        if (!duplicate) {
          const inserted = await db.client
            .from("season_proposals")
            .insert({
              id,
              user_id: db.ownerId,
              ...content,
              rationale: args.rationale ?? null,
              source_note: args.source_note ?? null,
              // #189 provenance, every key on every row (the bulk-insert rule).
              ...provenance.columns,
            })
            .select("id");
          // At the open-draft cap (ST-183), or with two leads in one block
          // (#199), the database's own words go back.
          if (inserted.error) {
            throw dbRefusal(inserted.error, "This season draft", [OPEN_PROPOSALS_FULL, BLOCK_LEAD_CONFLICT]);
          }
        }

        return jsonResult({
          data: {
            proposal: {
              proposal_id: id,
              status: "proposed_unconfirmed",
              objective: args.objective,
              starts_on: season.starts_on,
              ends_on: season.ends_on,
              lead: args.lead ?? null,
              phases: season.phases.map((p) => ({
                name: p.name,
                kind: p.kind,
                modality: p.modality,
                starts_on: p.starts_on,
                ends_on: p.ends_on,
              })),
              events: season.events.map((e) => ({ name: e.name, event_on: e.event_on, priority: e.priority })),
            },
            replaces_on_confirm: live === null
              ? null
              : { plan_id: live.id, objective: live.objective, confirmed: live.confirmed_at !== null },
          },
          metadata: {
            already_proposed: duplicate !== undefined,
            other_pending_drafts: pending.filter((p) => p.id !== id).length,
            guardrails: guardrailSummary(guardrails),
            provenance_note: duplicate
              ? "The identical draft already waiting keeps the provenance it was stored with."
              : provenance.note,
            note:
              "Drafted, NOT confirmed. The current plan stays in force until the " +
              "athlete confirms this in the app; do not describe it as their plan. " +
              "If the live plan changes first, the draft can no longer be confirmed " +
              "and must be drafted again.",
          },
        });
      }),
  );
}

// ---------------------------------------------------------------------------
// propose_phase_change

export function registerProposePhaseChange(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_phase_change",
    {
      title: "Propose phase change",
      description:
        "Propose moving the athlete between phases of the live season: start " +
        "(a side with no phase in effect), advance, skip, extend (stay longer: " +
        "give revised_ends_on), repeat, drop_back or restart. It lands as a " +
        "PROPOSAL the athlete confirms in the app; until then the current " +
        "phase is unchanged. Base it on what get_season and the training data " +
        "show, and say why in reason. Name the evidence it rests on in " +
        "evidence_ids (a gate of the phase it moves from, a warned rule, or a " +
        "rule id from the training state). Pass evidence (the numbers you " +
        "looked at) and it is stored as a snapshot of what you saw, never as a " +
        "live metric; the server freezes the gate evaluation too and stores " +
        "how the proposal was made. For a phase that trains both sides, or " +
        "extend/repeat when both sides have a phase, pass track.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        kind: z.enum(TRANSITION_KINDS),
        to_phase_id: UUID.optional().describe(
          "The phase to move into (get_season's phase_id). Omit for extend and repeat.",
        ),
        track: z.enum(["strength", "running"]).optional(),
        effective_on: z.string().optional().describe(
          "YYYY-MM-DD, default today. May be in the past (what already happened) " +
            "or up to 90 days ahead.",
        ),
        revised_ends_on: z.string().optional().describe(
          "Required for extend: the phase's new last day. Optional for drop_back.",
        ),
        reason: trimmedText(500, "reason"),
        evidence: z.record(z.string(), z.unknown()).optional(),
        evidence_ids: PHASE_CHANGE_EVIDENCE_IDS,
      },
    },
    (args) =>
      guard(ctx, "propose_phase_change", async () => {
        const today = await todayIso(db);
        const effective_on = args.effective_on === undefined
          ? today
          : assertIsoDate(args.effective_on, "effective_on");
        if (effective_on > addDays(today, 90)) {
          throw new ToolError(`effective_on ${effective_on} is more than 90 days ahead.`);
        }
        const kind = args.kind as TransitionKind;
        if (kind === "extend" && args.revised_ends_on === undefined) {
          throw new ToolError("'extend' needs revised_ends_on, the phase's new last day.");
        }
        if (args.revised_ends_on !== undefined) {
          if (kind !== "extend" && kind !== "drop_back") {
            throw new ToolError("revised_ends_on is only for extend and drop_back.");
          }
          assertIsoDate(args.revised_ends_on, "revised_ends_on");
          if (args.revised_ends_on < effective_on) {
            throw new ToolError(
              `revised_ends_on ${args.revised_ends_on} is before effective_on ${effective_on}.`,
            );
          }
        }

        const plan = await livePlan(db);
        if (plan === null) {
          throw new ToolError("There is no live season. propose_season drafts one.");
        }
        const phases = await planPhases(db, plan.id);
        const state = await phaseState(db, plan.id);
        const { from, to, track } = resolveTransition(
          kind,
          args.to_phase_id,
          args.track,
          phases,
          state,
        );

        // Safety (red flags, illness, pain) holds a move into training; an
        // advance or skip is held until the phase's exit gates say ready.
        // drop_back is never held. The gate evaluation is stored in the
        // snapshot as what the engine saw, never as a live metric.
        const guardrails = await checkGuardrails(db, "guardrail_check_phase_change", {
          p_kind: kind,
          p_from_phase: from?.id ?? null,
          p_to_phase: to.id,
          p_effective_on: effective_on,
        });
        refuseIfBlocked(guardrails, `This ${kind}`);

        // #189: the gate evaluation of the phase it moves from is frozen for
        // every move from a phase, not only the advance and skip the engine
        // checks, so the proposal can cite the gates it rests on (an extend
        // cites the gates that have not passed). The same evaluation
        // get_guardrails shows; a 'start' moves from nothing.
        const gates = guardrails.evaluation ??
          (from === null ? null : must(
            await db.client.rpc("evaluate_phase_gates", { p_user: db.ownerId, p_phase_id: from.id }),
            "phase gates",
          ));

        const snapshot = {
          source: "coach_proposal",
          proposed_on: today,
          gates,
          guardrails: guardrailSummary(guardrails).warnings,
          // The warned rules' {tag, source, population, risk} as the engine
          // said them at proposal time (TP-13): frozen, never re-read as live.
          guardrail_evidence: guardrailSummary(guardrails).evidence ?? {},
          state_then: state.map((s) => ({
            track: s.track,
            phase: s.phase_name,
            days_in_phase: s.days_in_phase,
            current_ends_on: s.current_ends_on,
          })),
          evidence: args.evidence ?? null,
        };

        // #189 provenance: the training state's fingerprint, read now, and
        // the ids the proposal cites, each present in what it freezes. A rule
        // id from the state's evidence is frozen with its evidence
        // (rule_evidence), TP-9's way.
        const provenance = await proposalProvenance(db, ctx);
        const { frozen, cited } = await checkCitations(
          db,
          snapshot,
          args.evidence_ids,
          provenance.state.evidence_ids,
          PHASE_CHANGE_CITATION_SOURCES,
        );
        if (new TextEncoder().encode(JSON.stringify(frozen)).byteLength > 12000) {
          throw new ToolError("evidence is too large; keep it to the numbers that decided this.");
        }

        const pending = must(
          await db.client
            .from("phase_transitions")
            .select("id, kind, from_phase_id, to_phase_id, effective_on, revised_ends_on")
            .eq("user_id", db.ownerId)
            .eq("plan_id", plan.id)
            .is("confirmed_at", null)
            .is("dismissed_at", null),
          "pending phase changes",
        ) as unknown as Record<string, unknown>[];
        const duplicate = pending.find((p) =>
          p.kind === kind && (p.from_phase_id ?? null) === (from?.id ?? null) &&
          p.to_phase_id === to.id && p.effective_on === effective_on &&
          (p.revised_ends_on ?? null) === (args.revised_ends_on ?? null)
        );
        const id = duplicate ? (duplicate.id as string) : crypto.randomUUID();
        if (!duplicate) {
          const inserted = await db.client
            .from("phase_transitions")
            .insert({
              id,
              user_id: db.ownerId,
              plan_id: plan.id,
              from_phase_id: from?.id ?? null,
              to_phase_id: to.id,
              kind,
              effective_on,
              revised_ends_on: args.revised_ends_on ?? null,
              reason: args.reason,
              snapshot: frozen,
              proposed_by: "coach",
              // Explicit: the column default confirms, and only the athlete's
              // own session may write a confirmed row.
              confirmed_at: null,
              // #189 provenance, every key on every row (the bulk-insert rule).
              ...provenance.columns,
              cited_evidence_ids: cited,
            })
            .select("id");
          // At the open-proposal cap (#116) the database's own words go back.
          if (inserted.error) throw dbRefusal(inserted.error, "This phase change", [OPEN_PROPOSALS_FULL]);
        }

        return jsonResult({
          data: {
            proposal: {
              transition_id: id,
              status: "proposed_unconfirmed",
              kind,
              track,
              from_phase: from?.name ?? null,
              to_phase: to.name,
              to_phase_id: to.id,
              effective_on,
              revised_ends_on: args.revised_ends_on ?? null,
              // What THIS call cited; an identical proposal already waiting keeps its own.
              ...(duplicate ? {} : { cited_evidence_ids: cited }),
            },
            gates,
          },
          metadata: {
            already_proposed: duplicate !== undefined,
            guardrails: guardrailSummary(guardrails),
            provenance_note: duplicate
              ? "The identical proposal already waiting keeps the provenance and citations it was stored with."
              : `${provenance.note} The gate evaluation and the evidence ids it cites are frozen with it.`,
            note:
              "Proposed, NOT confirmed. The athlete's current phase is unchanged " +
              "until they confirm this in the app; do not describe it as done.",
          },
        });
      }),
  );
}

// ---------------------------------------------------------------------------
// record_disruption

export function registerRecordDisruption(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "record_disruption",
    {
      title: "Record disruption",
      description:
        "Propose a training disruption the athlete TOLD you about: illness " +
        "(with fever_days if they had a fever), injury (episode_id of the " +
        "injury, if one is on record), travel, stress, running_gap (running " +
        "stopped but lifting continued) or total_inactivity. These detrain " +
        "differently, so pick the kind that matches what actually stopped. " +
        "Backdate it to when it started; leave ends_on out if it is still " +
        "going on. It lands as a PROPOSAL the athlete confirms in the app; " +
        "never record one they did not describe.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        kind: z.enum(DISRUPTION_KINDS),
        starts_on: z.string().describe("YYYY-MM-DD; may be in the past."),
        ends_on: z.string().optional().describe("YYYY-MM-DD; omit if ongoing."),
        fever_days: z.number().int().min(0).max(60).optional(),
        episode_id: UUID.optional(),
        note: trimmedText(500, "note").optional(),
      },
    },
    (args) =>
      guard(ctx, "record_disruption", async () => {
        const today = await todayIso(db);
        assertIsoDate(args.starts_on, "starts_on");
        const ahead = args.kind === "travel" ? addDays(today, 365) : today;
        if (args.starts_on > ahead) {
          throw new ToolError(
            args.kind === "travel"
              ? `starts_on ${args.starts_on} is more than a year ahead.`
              : `starts_on ${args.starts_on} is in the future (today is ${today}); only travel is planned ahead.`,
          );
        }
        if (args.ends_on !== undefined) {
          assertIsoDate(args.ends_on, "ends_on");
          if (args.ends_on < args.starts_on) {
            throw new ToolError(`ends_on ${args.ends_on} is before starts_on ${args.starts_on}.`);
          }
          if (args.kind !== "travel" && args.ends_on > today) {
            throw new ToolError(
              `ends_on ${args.ends_on} is in the future; leave it out while it is ongoing.`,
            );
          }
        }
        if (args.fever_days !== undefined && args.kind !== "illness") {
          throw new ToolError("fever_days is only for an illness.");
        }
        if (args.episode_id !== undefined) {
          if (args.kind !== "injury") throw new ToolError("episode_id is only for an injury.");
          const ep = must(
            await db.client
              .from("symptom_episodes")
              .select("id")
              .eq("user_id", db.ownerId)
              .eq("id", args.episode_id)
              .is("dismissed_at", null)
              // A coach-proposed episode stays invisible until the athlete
              // confirms it; a disruption must not surface it early.
              .not("confirmed_at", "is", null),
            "episode lookup",
          ) as unknown as { id: string }[];
          if (ep.length === 0) {
            throw new ToolError(`${args.episode_id} is not one of the athlete's injury episodes (get_injuries).`);
          }
        }

        const pending = must(
          await db.client
            .from("disruptions")
            .select("id, kind, starts_on, ends_on")
            .eq("user_id", db.ownerId)
            .is("confirmed_at", null)
            .is("dismissed_at", null),
          "pending disruptions",
        ) as unknown as { id: string; kind: string; starts_on: string; ends_on: string | null }[];
        const duplicate = pending.find((p) =>
          p.kind === args.kind && p.starts_on === args.starts_on &&
          (p.ends_on ?? null) === (args.ends_on ?? null)
        );
        const id = duplicate ? duplicate.id : crypto.randomUUID();
        if (!duplicate) {
          const inserted = await db.client
            .from("disruptions")
            .insert({
              id,
              user_id: db.ownerId,
              kind: args.kind,
              starts_on: args.starts_on,
              ends_on: args.ends_on ?? null,
              fever_days: args.fever_days ?? null,
              episode_id: args.episode_id ?? null,
              note: args.note ?? null,
              proposed_by: "coach",
              confirmed_at: null,
            })
            .select("id");
          // At the open-proposal cap (ST-183) the database's own words go back.
          if (inserted.error) throw dbRefusal(inserted.error, "This disruption", [OPEN_PROPOSALS_FULL]);
        }

        return jsonResult({
          data: {
            proposal: {
              disruption_id: id,
              status: "proposed_unconfirmed",
              kind: args.kind,
              starts_on: args.starts_on,
              ends_on: args.ends_on ?? null,
              ongoing: args.ends_on === undefined,
            },
          },
          metadata: {
            already_proposed: duplicate !== undefined,
            note:
              "Proposed, NOT confirmed. It is not on record until the athlete " +
              "confirms it in the app.",
          },
        });
      }),
  );
}
