// The guardrails engine (ST-97) as the MCP tools see it. The rules and their
// thresholds live in Postgres (supabase/migrations/2026120706*), where the PWA
// and the coach read the same answer; this file only calls them, scoped to the
// token's owner, and turns a refusal into a ToolError the model can act on.
//
// A draft that breaks a STRONG or MODERATE rule is refused with the rule's
// reason. Warnings ride along in the tool's result so the model can say them.
// The model cannot change a threshold: only CONVENTION parameters are
// overridable, by the athlete, in guardrail_overrides.
import type { Db } from "./db.ts";
import { must } from "./db.ts";
import { ToolError } from "./errors.ts";

export type GuardrailOutcome = "ok" | "warn" | "block" | "refer";

export interface GuardrailVerdict {
  rule: string;
  tag: "STRONG" | "MODERATE" | "CONVENTION";
  precedence: number;
  outcome: GuardrailOutcome;
  reason: string;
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
  throw new ToolError(
    `${what} was refused by the guardrails:\n- ${lines.join("\n- ")}\n` +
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
export function guardrailSummary(check: GuardrailCheck): {
  warnings: string[];
} {
  return { warnings: warnings(check).map(describeVerdict) };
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
  prescriptions: { exercise_id: string; sets: number }[];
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
      prescriptions: d.prescriptions.map((p) => ({ exercise_id: p.exercise_id, sets: p.sets })),
    }));
  if (dated.length === 0) return null;
  const check = await checkGuardrails(db, "guardrail_check_program", {
    p_days: dated,
    p_human_coach: authoredBy === "human_coach",
  });
  refuseIfBlocked(check, "This program");
  return check;
}
