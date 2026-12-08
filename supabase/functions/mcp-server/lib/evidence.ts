// The evidence policy as the MCP tools see it (ST-132, TP-13).
//
// Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
// section 7: "Every rule in tool output and in `evidence` carries {tag,
// source, population, risk}." The four come from the database
// (guardrail_evidence() over guardrail_catalogue() and its evidence overlay,
// 20261208130000), never from the model and never from a copy here: a rule's
// label is the catalogue's, so the model cannot upgrade a tag by citing it.
//
// Where they appear:
//   * every guardrail verdict (gr_verdict stamps `evidence`), so refusals,
//     warnings and stored program reviews carry it as the engine said it;
//   * get_guardrails' rules (population and risk beside tag and source);
//   * frozen snapshots the server writes: adaptation proposals and phase
//     changes (the rules they cite) and coach_observations (the rules an
//     observation applies, and a PERSONAL basis).
// A frozen copy is what the rule said THEN, the coach_observations.evidence
// rule: a memory of a label, never re-read as the current one.

import type { Db } from "./db.ts";
import { must } from "./db.ts";

/** A rule's evidence, exactly as guardrail_evidence() returns it. */
export interface RuleEvidence {
  /** STRONG | MODERATE | CONVENTION (the catalogue's code tag). */
  tag: string;
  source: string;
  /** Who the source studied, or "Not studied; ..." for practice-only. */
  population: string;
  /** fitness | tissue | health | race: the worst a wrong application costs. */
  risk: string;
}

/** A rule a snapshot or tool result cites, with its evidence. */
export interface CitedRule extends RuleEvidence {
  rule: string;
}

/** The catalogue's rule-key shape (guardrail_overrides.rule_key's CHECK). */
export const RULE_KEY = /^[a-z][a-z0-9_]*(\.[a-z0-9_]+)*$/;

/**
 * The evidence of each rule asked for, in the order asked, each once. Unknown
 * keys are left out; compare with the input to name them. A failed read is an
 * error (must), never an empty label.
 */
export async function readRuleEvidence(db: Db, rules: readonly string[]): Promise<CitedRule[]> {
  const unique = [...new Set(rules)];
  if (unique.length === 0) return [];
  return must(
    await db.client.rpc("guardrail_rules_evidence", { p_rules: unique }),
    "rule evidence",
  ) as CitedRule[];
}

/** {rule: evidence} for the verdicts that carry one. */
export function evidenceByRule(
  verdicts: readonly { rule: string; evidence?: RuleEvidence | null }[],
): Record<string, RuleEvidence> {
  const out: Record<string, RuleEvidence> = {};
  for (const v of verdicts) {
    if (v.evidence && !(v.rule in out)) out[v.rule] = v.evidence;
  }
  return out;
}

/** One line per rule, for a refusal the model reads as text. */
export function describeEvidence(rule: string, e: RuleEvidence): string {
  return `${rule}: ${e.tag}; source ${e.source}; population ${e.population}; risk ${e.risk}`;
}
