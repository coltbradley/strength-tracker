// The guardrails engine (ST-97) as the MCP tools see it. The rules and their
// thresholds live in Postgres (supabase/migrations/2026120706*), where the PWA
// and the coach read the same answer; this file only calls them, scoped to the
// token's owner, and turns a refusal into a ToolError the model can act on.
//
// A draft that breaks a STRONG or MODERATE rule is refused with the rule's
// reason. Warnings ride along in the tool's result so the model can say them.
// The model cannot change a threshold: only CONVENTION parameters are
// overridable, by the athlete, in guardrail_overrides.
//
// Every verdict carries its rule's evidence, {tag, source, population, risk}
// (TP-13, lib/evidence.ts), stamped by the engine. Summaries and refusals pass
// it on, so the model cites the catalogue's label rather than its own.
//
// ALLOWED ACTIONS (TP-7, spec 5.1-5.3). The engine also returns the closed
// list of actions the rules allow (guardrail_allowed_actions, 20261208200000):
// per lift, the progression table applied to its last exposure, capped by
// safety and the lift's gap. The model chooses; checkLiftLoadChoice matches
// the choice against the list, so a one-lift load change outside it is
// refused at this same seam, in the same verdict shape.
import type { Db } from "./db.ts";
import { must } from "./db.ts";
import { ToolError } from "./errors.ts";
import { type CitedRule, describeEvidence, evidenceByRule, type RuleEvidence } from "./evidence.ts";

export type GuardrailOutcome = "ok" | "warn" | "block" | "refer";

export interface GuardrailVerdict {
  rule: string;
  tag: "STRONG" | "MODERATE" | "CONVENTION";
  precedence: number;
  outcome: GuardrailOutcome;
  reason: string;
  /** The rule's evidence as the engine stamped it (gr_verdict). */
  evidence?: RuleEvidence;
  [k: string]: unknown;
}

export interface GuardrailCheck {
  refused: boolean;
  verdicts: GuardrailVerdict[];
  [k: string]: unknown;
}

/**
 * Call one of the guardrail_check_* functions for the token's owner. A null
 * answer is an error (must), never a pass: the engine failing open would let
 * a refused draft through.
 */
export async function checkGuardrails(
  db: Db,
  fn: "guardrail_check_season" | "guardrail_check_phase_change" | "guardrail_check_program",
  args: Record<string, unknown>,
): Promise<GuardrailCheck> {
  const res = must(
    await db.client.rpc(fn, { p_user: db.ownerId, ...args }),
    fn,
  ) as GuardrailCheck;
  return { ...res, refused: res.refused === true, verdicts: res.verdicts ?? [] };
}

/** Block and refer verdicts, highest precedence first (the engine's order). */
export function refusals(check: GuardrailCheck): GuardrailVerdict[] {
  return check.verdicts.filter((v) => v.outcome === "block" || v.outcome === "refer");
}

export function warnings(check: GuardrailCheck): GuardrailVerdict[] {
  return check.verdicts.filter((v) => v.outcome === "warn");
}

/** One line per verdict: what the model shows the athlete. */
export function describeVerdict(v: GuardrailVerdict): string {
  const label = v.outcome === "refer" ? "REFER" : v.outcome.toUpperCase();
  const where = typeof v.phase === "string" ? ` (${v.phase})` : "";
  return `${label} ${v.rule} [${v.tag}]${where}: ${v.reason}`;
}

/**
 * Throw when the engine refused. The message names every refusing rule and
 * says what the model may not do about it.
 */
export function refuseIfBlocked(check: GuardrailCheck, what: string): void {
  if (!check.refused) return;
  const lines = refusals(check).map(describeVerdict);
  const refer = refusals(check).some((v) => v.outcome === "refer");
  const evidence = Object.entries(evidenceByRule(refusals(check)))
    .map(([rule, e]) => describeEvidence(rule, e));
  throw new ToolError(
    `${what} was refused by the guardrails:\n- ${lines.join("\n- ")}\n` +
      (evidence.length === 0
        ? ""
        : `Evidence (tag; source; population; risk):\n- ${evidence.join("\n- ")}\n`) +
      "These thresholds are fixed evidence-based rules or the athlete's own " +
      "settings; you cannot change them. Revise the draft so it no longer " +
      "breaks them" +
      (refer
        ? ", and tell the athlete plainly that a sign they reported needs a " +
          "clinician before running continues. Do not diagnose."
        : ", or tell the athlete why it was refused.") ,
  );
}

/** The compact form a tool result carries. */
export function guardrailSummary(check: GuardrailCheck, authoredBy?: AuthoredBy): {
  warnings: string[];
  /** {rule: {tag, source, population, risk}} for each rule warned about. */
  evidence?: Record<string, RuleEvidence>;
  authored_by?: AuthoredBy;
  downgraded?: number;
  note?: string;
} {
  const w = warnings(check);
  const downgraded = w.filter((v) => v.downgraded_from === "block").length;
  const evidence = evidenceByRule(w);
  return {
    warnings: w.map(describeVerdict),
    ...(Object.keys(evidence).length === 0 ? {} : { evidence }),
    ...(authoredBy === undefined ? {} : { authored_by: authoredBy }),
    ...(downgraded === 0 ? {} : { downgraded }),
    ...(authoredBy === "human_coach"
      ? {
        note:
          "authored_by 'human_coach' is your claim, not something the server " +
          "can check. It is stored with the program with these warnings" +
          (downgraded > 0 ? ` (${downgraded} would have been refused as your own program)` : "") +
          ", and the athlete sees them on the confirm card and attests that " +
          "it is their coach's program before it goes on their calendar.",
      }
      : {}),
  };
}

/**
 * What is stored with the program and shown to the athlete at confirm time
 * (programs.guardrail_review). `authored_by` is the claim the model made.
 * Null when there is nothing to show: Claude's own program with no warning.
 */
export function guardrailReview(
  check: GuardrailCheck | null,
  authoredBy: AuthoredBy,
): { authored_by: AuthoredBy; checked_at: string; warnings: GuardrailVerdict[] } | null {
  const w = check === null ? [] : warnings(check);
  if (authoredBy === "claude" && w.length === 0) return null;
  return { authored_by: authoredBy, checked_at: new Date().toISOString(), warnings: w };
}

/** Who wrote a program: a human coach's program is warned, never refused. */
export const AUTHORED_BY = ["claude", "human_coach"] as const;
export type AuthoredBy = typeof AUTHORED_BY[number];
export const AUTHORED_BY_DESCRIPTION =
  "Whose program this is. 'human_coach' when you are transcribing a program " +
  "the athlete's coach wrote (a screenshot, a message): the guardrails then " +
  "WARN rather than refuse, because you record the coach's plan and do not " +
  "rewrite it; say the warning to the athlete. 'claude' (the default) when " +
  "you are writing the program yourself.";

export interface ProgramDay {
  scheduled_date?: string | null;
  prescriptions: { exercise_id: string; sets: number; set_type?: string | null }[];
}

/**
 * The program-level rules (race-week lower-body volume near an A race) over
 * the dated days being written. Undated days and templates have no place on
 * the calendar and nothing to check.
 */
export async function checkProgramDays(
  db: Db,
  days: ProgramDay[],
  authoredBy: AuthoredBy,
): Promise<GuardrailCheck | null> {
  const dated = days
    .filter((d) => typeof d.scheduled_date === "string" && d.scheduled_date.length > 0)
    .map((d) => ({
      scheduled_date: d.scheduled_date,
      prescriptions: d.prescriptions.map((p) => ({
        exercise_id: p.exercise_id,
        sets: p.sets,
        // Warm-up and other non-working sets are not volume to the rules.
        ...(p.set_type == null ? {} : { set_type: p.set_type }),
      })),
    }));
  if (dated.length === 0) return null;
  const check = await checkGuardrails(db, "guardrail_check_program", {
    p_days: dated,
    p_human_coach: authoredBy === "human_coach",
  });
  refuseIfBlocked(check, "This program");
  return check;
}

// ---------------------------------------------------------------------------
// Allowed actions (TP-7)

/** One action the rules allow, as guardrail_allowed_actions returns it. */
export interface AllowedAction {
  /** `<exercise_id>.next | .hold | .gap_return | .pain_return`, or `long_run`. */
  id: string;
  modality: "strength" | "running";
  /** The rule that decided it, with its verdict fields and evidence. */
  rule: string;
  tag: GuardrailVerdict["tag"];
  precedence: number;
  outcome: GuardrailOutcome;
  reason: string;
  evidence?: RuleEvidence;
  /** Every rule whose numbers set this action. */
  bounded_by: string[];
  /** The first action of a lift (or the only running one) is its default. */
  default: boolean;
  exercise_id?: string;
  exercise_name?: string;
  move?: "add" | "hold" | "reduce";
  from_load_kg?: number;
  /** [low, high] on the step. */
  load_kg?: [number, number];
  /** The same range relative to from_load_kg, rounded outward to 0.01. */
  load_pct?: [number, number];
  max_km?: number;
  max_min?: number;
  [k: string]: unknown;
}

export interface AllowedActions {
  kind: "strength" | "running";
  on: string;
  actions: AllowedAction[];
  /** Safety verdicts that removed or capped actions. */
  held: GuardrailVerdict[];
  /** One verdict per lift the table could not judge, with the reason. */
  not_evaluable: (GuardrailVerdict & { exercise_id?: string; exercise_name?: string })[];
  /** {rule, tag, source, population, risk} for every rule the answer names. */
  evidence: CitedRule[];
  [k: string]: unknown;
}

/**
 * The allowed actions for the token's owner. A null answer is an error, never
 * an empty list: an empty list would read as "nothing allowed" or, to a
 * careless caller, as nothing to check.
 */
export async function allowedActions(
  db: Db,
  kind: "strength" | "running",
  scope: Record<string, unknown> = {},
): Promise<AllowedActions> {
  const res = must(
    await db.client.rpc("guardrail_allowed_actions", { p_user: db.ownerId, p_kind: kind, p_scope: scope }),
    "guardrail_allowed_actions",
  ) as AllowedActions;
  return {
    ...res,
    actions: res.actions ?? [],
    held: res.held ?? [],
    not_evaluable: res.not_evaluable ?? [],
    evidence: res.evidence ?? [],
  };
}

/** A one-lift load change the model chose: load_pct relative to the lift's last exposure. */
export interface LiftLoadChoice {
  exercise_id: string;
  load_pct: number;
}

export interface ActionCheck extends GuardrailCheck {
  /** The allowed action the choice falls inside; null when it matched none. */
  allowed_action: AllowedAction | null;
  allowed: AllowedActions;
  /** Said when the choice passed without a rule judging it. */
  note?: string;
}

const fmtPct = (n: number) => `${n > 0 ? "+" : ""}${n}%`;
const fmtKg = (lo: number, hi: number) => (lo === hi ? `${lo} kg` : `${lo}-${hi} kg`);

/** One line per allowed action, as a refusal lists them. */
export function describeAction(a: AllowedAction): string {
  const load = a.load_kg && a.load_pct
    ? ` ${fmtKg(a.load_kg[0], a.load_kg[1])} (${
      a.load_pct[0] === a.load_pct[1]
        ? fmtPct(a.load_pct[0])
        : `${fmtPct(a.load_pct[0])} to ${fmtPct(a.load_pct[1])}`
    })`
    : "";
  return `${a.id}${load}, ${a.rule} [${a.tag}]${a.default ? ", the default" : ""}`;
}

/**
 * Match a one-lift load change against the allowed list. Pure: the list is
 * the engine's. Inside one of the lift's actions (both ends inclusive) passes
 * and names it; outside all of them is refused. With no action for the lift:
 * a safety hold refuses any change; a lift the table could not judge (no
 * exposure at a prescription, bodyweight) refuses an increase, because
 * nothing supports one and unknown is never read as ready, and lets a hold or
 * a reduction through, said as unchecked.
 */
export function matchLiftLoad(allowed: AllowedActions, choice: LiftLoadChoice): ActionCheck {
  const pass = (action: AllowedAction | null, note?: string): ActionCheck => ({
    refused: false,
    verdicts: [],
    allowed_action: action,
    allowed,
    ...(note === undefined ? {} : { note }),
  });
  const refuse = (verdicts: GuardrailVerdict[]): ActionCheck => ({
    refused: true,
    verdicts,
    allowed_action: null,
    allowed,
  });
  const lift = allowed.actions.filter((a) =>
    a.exercise_id === choice.exercise_id && Array.isArray(a.load_pct) && a.load_pct.length === 2
  );
  if (lift.length > 0) {
    const hit = lift.find((a) => choice.load_pct >= a.load_pct![0] && choice.load_pct <= a.load_pct![1]);
    if (hit) return pass(hit);
    const def = lift.find((a) => a.default) ?? lift[0];
    const name = def.exercise_name ?? choice.exercise_id;
    return refuse([{
      rule: def.rule,
      tag: def.tag,
      precedence: def.precedence,
      outcome: "block",
      reason: `${name} at ${fmtPct(choice.load_pct)} from ${def.from_load_kg} kg is outside every allowed ` +
        `action for this lift. Allowed: ${lift.map(describeAction).join("; ")}.`,
      ...(def.evidence ? { evidence: def.evidence } : {}),
    }]);
  }
  const held = allowed.held.filter((v) => v.outcome === "block" || v.outcome === "refer");
  if (held.length > 0) return refuse(held);
  const unjudged = allowed.not_evaluable.find((v) => v.exercise_id === choice.exercise_id);
  const why = unjudged?.reason ?? "The progression table has no action for this lift.";
  if (choice.load_pct > 0) {
    return refuse([{
      rule: unjudged?.rule ?? "progression.unrated",
      tag: unjudged?.tag ?? "CONVENTION",
      precedence: unjudged?.precedence ?? 6,
      outcome: "block",
      reason: `${why} A load increase needs an exposure to progress from; unknown is never read as ready.`,
      ...(unjudged?.evidence ? { evidence: unjudged.evidence } : {}),
    }]);
  }
  return pass(
    null,
    `${why} A hold or a reduction is not checked against the progression table; the athlete's ` +
      "confirmation is the check.",
  );
}

/** The allowed actions for one lift, and the choice matched against them. */
export async function checkLiftLoadChoice(db: Db, choice: LiftLoadChoice): Promise<ActionCheck> {
  return matchLiftLoad(await allowedActions(db, "strength", { exercise_id: choice.exercise_id }), choice);
}
