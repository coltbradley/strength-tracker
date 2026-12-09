// Proposal provenance (TP-9, ST-128; training-picture spec 5.4).
//
// What the server records about how an adaptation proposal was made, at
// insert, never from the model:
//   * evidence ids: every item of the evidence a proposal freezes gets a
//     stable id (evidenceItemId), and the proposal must cite at least one id
//     that is present (checkCitations). A rule id the training state or the
//     chosen action names is citable too; its evidence is then frozen with
//     the proposal, so the cited id is present in the snapshot (the table's
//     CHECK, adaptation_evidence_cites, holds it).
//   * the training state's fingerprint (stateProvenance): SHA-256 of the
//     canonical JSON of coach_state, with its state_version.
//   * the allowed actions the proposal was checked against, and the one its
//     change matched (allowedActionsEngine). This is the guardrails seam of
//     lib/adaptation.ts made real: a proposal is checked against the engine's
//     allowed actions for every side it changes, and the stored `guardrail`
//     says what that check found instead of `not_evaluated`.
// The prompt version and the model come from the turn's token (lib/auth.ts),
// and are null for any caller that is not the in-app coach.
//
// #189: the same record on the other proposals the server writes. A season
// draft (propose_season), a phase change (propose_phase_change) and a zone set
// (propose_zone_set) store the state's fingerprint and the prompt and model
// (proposalProvenance); a phase change also cites ids from what it freezes,
// through the same checkCitations (its gates and warned rules, citableIds).
// The nightly zone-set job is SQL and stores the same fingerprint through
// state_doc_sha256() (20261209160000), held byte-identical to stateDocSha256
// by validate-db.
//
// Everything is a frozen snapshot: never re-read as today's numbers.
// Every read is scoped to db.ownerId: the service role bypasses RLS.

import type { Db } from "./db.ts";
import { must } from "./db.ts";
import { type RequestContext, ToolError } from "./errors.ts";
import { type CitedRule, readRuleEvidence } from "./evidence.ts";
import {
  type ActionCheck,
  type AllowedAction,
  type AllowedActions,
  allowedActions,
  matchLiftLoad,
  refuseIfBlocked,
} from "./guardrails.ts";
import type {
  AdaptationDraft,
  EvidenceItem,
  GuardrailEngine,
  GuardrailRuleResult,
  GuardrailVerdict,
} from "./adaptation.ts";
import { parseTrainingState, stateDocSha256 } from "./trainingState.ts";

type Obj = Record<string, unknown>;
const isObj = (x: unknown): x is Obj => typeof x === "object" && x !== null && !Array.isArray(x);

// ---------------------------------------------------------------------------
// Evidence ids

/** A lower-case token for an id part: letters, digits, `_` and `-` only. */
function part(v: unknown, max = 40): string {
  const t = String(v ?? "").toLowerCase().replace(/[^a-z0-9_-]+/g, "_").replace(/^_+|_+$/g, "").slice(0, max);
  return t.length > 0 ? t : "x";
}
/** The first eight hex digits of a uuid: unique enough inside one snapshot. */
const short = (v: unknown) => part(String(v ?? "").replace(/-/g, ""), 8);

/**
 * A stable id for one evidence item, from what identifies it (its side, week,
 * lift, episode...), never from its position: the same row read again gets
 * the same id, so an id the coach saw in get_adaptation_evidence is the id the
 * proposal freezes.
 */
export function evidenceItemId(i: EvidenceItem): string {
  switch (i.source) {
    case "v_training_gaps":
      return typeof i.side === "string" ? `gap.${part(i.side)}` : "gap.logged";
    case "v_weekly_session_load":
      return `load.${part(i.week_start)}.${part(i.modality)}`;
    case "v_strength_fatigue_flags":
      return `flag.${part(i.exercise_id)}.${part(i.flag)}`;
    case "v_weekly_fractional_sets":
      return `dose.${part(i.week_start)}.${part(i.muscle)}`;
    case "v_disruptions":
    case "disruptions":
      return `disruption.${short(i.disruption_id)}`;
    case "v_symptom_episode_state":
      return `episode.${short(i.episode_id)}`;
    case "pain_checks":
      return `pain.${short(i.episode_id)}.${part(String(i.captured_at ?? "").slice(0, 10))}.${part(i.phase)}`;
    case "v_wellbeing_signals":
      return `signal.${part(i.item)}`;
    case "v_checkin_tag_counts":
      return `tag.${part(i.tag)}`;
    case "v_phase_state":
      return `phase.${part(i.track)}`;
    case "v_active_adaptations":
      return `adaptation.${short(i.adaptation_id)}`;
    case "v_wellness_signals":
      return typeof i.flag === "string" ? `wellness.${part(i.flag)}` : `wellness.${part(i.item)}.${part(i.origin)}`;
    default:
      return part(i.source);
  }
}

/**
 * The items with their ids, in order. A second item with the same id (a
 * pinned disruption that is also listed, two pain checks on one day) takes
 * `.2`, `.3`: the first keeps the plain id. Never mutates its argument.
 */
export function withEvidenceIds<T extends EvidenceItem>(items: readonly T[]): (T & { id: string })[] {
  const seen = new Map<string, number>();
  return items.map((i) => {
    const base = evidenceItemId(i);
    const n = (seen.get(base) ?? 0) + 1;
    seen.set(base, n);
    const id = n === 1 ? base : `${base}.${n}`;
    return Object.assign({ id }, i, { id });
  });
}

/**
 * The ids a frozen snapshot carries: its items' and its rules'. An
 * adaptation's evidence has `items` and `rule_evidence`. A phase change's
 * snapshot (#189) has the gate evaluation it froze, whose gates (the keys of
 * `gates.gate_evidence`, #109) are its items, and the warned rules' evidence
 * (`guardrail_evidence`, TP-13) beside any `rule_evidence` a citation froze.
 * The CHECKs adaptation_evidence_cites and phase_change_evidence_cites read
 * the same places.
 */
export function citableIds(frozen: Obj): { items: string[]; rules: string[] } {
  const gates = isObj(frozen.gates) && isObj(frozen.gates.gate_evidence) ? Object.keys(frozen.gates.gate_evidence) : [];
  const items = [
    ...(Array.isArray(frozen.items) ? frozen.items : [])
      .map((i) => (isObj(i) ? i.id : null)).filter((x): x is string => typeof x === "string"),
    ...gates,
  ];
  const rules = [
    ...(Array.isArray(frozen.rule_evidence) ? frozen.rule_evidence : [])
      .map((r) => (isObj(r) ? r.rule : null)).filter((x): x is string => typeof x === "string"),
    ...(isObj(frozen.guardrail_evidence) ? Object.keys(frozen.guardrail_evidence) : []),
  ];
  return { items: [...new Set(items)], rules: [...new Set(rules)] };
}

/** Where an adaptation's citable ids come from, for its refusal. */
export const ADAPTATION_CITATION_SOURCES =
  "Item ids come from get_adaptation_evidence; rule ids from the training state's evidence or the " +
  "chosen action's bounded_by.";

/**
 * Check the ids a proposal cites against what it freezes, and return the
 * snapshot to store. Every cited id must be an item id of the snapshot, a rule
 * in its rule_evidence, or one of `extraRules` (rule ids the training state
 * lists as evidence, or the rules that bound the chosen action); a rule cited
 * from `extraRules` has its evidence read from the catalogue and frozen too,
 * so the stored snapshot holds every id the proposal cites. Refused, with the
 * ids it could cite, otherwise. `sources` ends the refusal: where the model
 * finds those ids for this kind of proposal.
 */
export async function checkCitations(
  db: Db,
  frozen: Obj,
  cited: readonly string[],
  extraRules: readonly string[],
  sources: string = ADAPTATION_CITATION_SOURCES,
): Promise<{ frozen: Obj; cited: string[] }> {
  const ids = [...new Set(cited)];
  const { items, rules } = citableIds(frozen);
  const present = new Set([...items, ...rules]);
  const extra = new Set(extraRules.filter((r) => !present.has(r)));
  const unknown = ids.filter((id) => !present.has(id) && !extra.has(id));
  if (ids.length === 0 || unknown.length > 0) {
    const offer = [...items, ...rules, ...extra].slice(0, 40);
    throw new ToolError(
      (ids.length === 0
        ? "A proposal cites at least one evidence id."
        : `evidence_ids ${unknown.join(", ")} ${unknown.length === 1 ? "is" : "are"} not in the evidence this ` +
          "proposal freezes.") +
        (offer.length === 0
          ? " There is nothing in it to cite."
          : ` Cite the ids it rests on: ${offer.join(", ")}` +
            (frozen.trimmed_items ? ". Some items were trimmed to fit the snapshot; cite one that was kept." : ".")) +
        ` ${sources}`,
    );
  }
  const fromCatalogue = ids.filter((id) => extra.has(id));
  if (fromCatalogue.length === 0) return { frozen, cited: ids };
  const read = await readRuleEvidence(db, fromCatalogue);
  const found = new Set(read.map((r) => r.rule));
  const missing = fromCatalogue.filter((r) => !found.has(r));
  if (missing.length > 0) {
    throw new ToolError(`evidence_ids ${missing.join(", ")}: not a catalogue rule (get_guardrails lists them).`);
  }
  const ruleEvidence = [...((frozen.rule_evidence as CitedRule[] | undefined) ?? []), ...read];
  return { frozen: { ...frozen, rule_evidence: ruleEvidence }, cited: ids };
}

// ---------------------------------------------------------------------------
// The training state's fingerprint

export interface StateProvenance {
  state_doc_sha256: string;
  state_version: number;
  /** The rule ids the document lists as evidence: citable by a proposal. */
  evidence_ids: string[];
}

/**
 * Read coach_state for the token's owner and fingerprint it. A failed read or
 * an unknown version is an error: the proposal is not written without its
 * provenance (NULL means "written before TP-9", never "could not read").
 */
export async function stateProvenance(db: Db): Promise<StateProvenance> {
  const state = parseTrainingState(
    must(await db.client.rpc("coach_state", { p_user: db.ownerId }), "coach_state"),
  );
  const evidence = Array.isArray(state.evidence) ? state.evidence : [];
  return {
    state_doc_sha256: await stateDocSha256(state),
    state_version: state.state_version,
    evidence_ids: evidence.map((e) => (isObj(e) ? e.id : null)).filter((x): x is string => typeof x === "string"),
  };
}

/** The four provenance columns every server-written proposal stores (TP-9; #189). */
export interface ProvenanceColumns {
  state_doc_sha256: string;
  state_version: number;
  prompt_version: string | null;
  model_id: string | null;
}

/**
 * The training state's fingerprint (read now, through stateProvenance) and
 * the turn's prompt version and model (from the token; null for any caller
 * that is not the in-app coach), as the columns a proposal row stores, with
 * the line the tool result says about them. #189's writers use it;
 * adaptation proposals (TP-9) store the same four.
 */
export async function proposalProvenance(
  db: Db,
  ctx: RequestContext,
): Promise<{ state: StateProvenance; columns: ProvenanceColumns; note: string }> {
  const state = await stateProvenance(db);
  const columns: ProvenanceColumns = {
    state_doc_sha256: state.state_doc_sha256,
    state_version: state.state_version,
    prompt_version: ctx.promptVersion ?? null,
    model_id: ctx.modelId ?? null,
  };
  const note = `Stored with the training state's fingerprint (state_version ${state.state_version}). ` +
    (columns.prompt_version === null && columns.model_id === null
      ? "This connection is not the in-app coach, so the prompt version and the model are not known and are " +
        "stored as null rather than guessed."
      : `Prompt ${columns.prompt_version ?? "unknown"}, model ${columns.model_id ?? "unknown"}.`);
  return { state, columns, note };
}

// ---------------------------------------------------------------------------
// The allowed actions a proposal is checked against

type Side = "strength" | "running";

/** One side of the snapshot: ids, bounds and verdict fields; no names, no prose. */
export interface SideSnapshot {
  scope: Obj;
  actions: Obj[];
  held: Obj[];
  not_evaluable: Obj[];
  more_actions?: number;
}

export interface AllowedSnapshot {
  on: string | null;
  sides: Partial<Record<Side, SideSnapshot>>;
}

const ACTION_KEYS = [
  "id", "modality", "rule", "tag", "outcome", "bounded_by", "default", "exercise_id", "move",
  "from_load_kg", "load_kg", "load_pct", "max_km", "max_min",
] as const;
const VERDICT_KEYS = ["rule", "tag", "outcome", "precedence", "exercise_id"] as const;
/** Actions kept per side; the rest are counted (a whole-side list of many pinned lifts). */
export const SNAPSHOT_MAX_ACTIONS = 32;

const pick = (o: Obj, keys: readonly string[]): Obj =>
  Object.fromEntries(keys.filter((k) => o[k] !== undefined).map((k) => [k, o[k]]));

/** The engine's answer as stored: names and reasons dropped (the catalogue has them). */
export function compactAllowed(answer: AllowedActions, scope: Obj): SideSnapshot {
  const actions = answer.actions.map((a) => pick(a as Obj, ACTION_KEYS));
  const out: SideSnapshot = {
    scope,
    actions: actions.slice(0, SNAPSHOT_MAX_ACTIONS),
    held: answer.held.map((v) => pick(v as Obj, VERDICT_KEYS)),
    not_evaluable: answer.not_evaluable.slice(0, 16).map((v) => pick(v as Obj, VERDICT_KEYS)),
  };
  if (actions.length > SNAPSHOT_MAX_ACTIONS) out.more_actions = actions.length - SNAPSHOT_MAX_ACTIONS;
  return out;
}

/** What the engine's check of a draft returns: the verdict, and what was checked. */
export interface CheckedVerdict extends GuardrailVerdict {
  /** Stored as adaptation_proposals.allowed_actions. */
  allowed_actions?: AllowedSnapshot;
  /** Stored as adaptation_proposals.chosen_action_id. */
  chosen_action_id?: string | null;
  /** The action the choice fell inside, with its bounding rules. */
  chosen_action?: AllowedAction | null;
  /** TP-7: a one-lift load change matched against the lift's actions. */
  lift_check?: ActionCheck;
}

const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);

/** Does the change raise anything (load, volume or intensity)? */
export function raises(change: Obj): boolean {
  return (num(change.load_pct) ?? 0) > 0 || (num(change.volume_pct) ?? 0) > 0 || change.intensity === "increased";
}

const KIND_LABEL: Record<string, string> = {
  deload: "deload",
  load_adjustment: "load adjustment",
  volume_adjustment: "volume adjustment",
  detraining_replan: "replan after a gap",
  illness_swap: "illness swap",
  stress_swap: "stress swap",
};

/**
 * The guardrails engine for adaptation proposals (ST-97's seam, TP-7's list).
 * For every side the draft changes it reads guardrail_allowed_actions (the
 * lift's actions when the draft names one, else the side's), and:
 *   * a one-lift load change must fall inside one of the lift's actions
 *     (matchLiftLoad), or it is refused with the allowed loads; the action it
 *     falls inside is the chosen action;
 *   * a safety hold (block or refer) refuses any increase on that side, from
 *     a model; a reduction or a hold under one, and any warning, is warned;
 *   * nothing held: passed.
 * The catalogue has no action for a deload, a volume adjustment, a replan or a
 * swap (TP-7: no deload row), so for those the check is the safety holds and
 * the note says so: passed never means a rule bounded the numbers.
 * A human's draft is warned where a model's is refused (spec 7, precedence).
 */
export const allowedActionsEngine: GuardrailEngine = {
  async checkAdaptation(db: Db, draft: AdaptationDraft, author: "model" | "human"): Promise<CheckedVerdict> {
    const sides: Side[] = draft.modality === "both" ? ["strength", "running"] : [draft.modality as Side];
    const loadPct = num(draft.change.load_pct);
    const up = raises(draft.change);
    const liftRules: GuardrailRuleResult[] = [];
    const holdRules: GuardrailRuleResult[] = [];
    const snapshot: AllowedSnapshot = { on: null, sides: {} };
    let lift: ActionCheck | undefined;
    let chosen: AllowedAction | null = null;
    for (const side of sides) {
      const scope: Obj = side === "strength" && draft.exercise_id !== null ? { exercise_id: draft.exercise_id } : {};
      const answer = await allowedActions(db, side, scope);
      snapshot.on = answer.on ?? snapshot.on;
      snapshot.sides[side] = compactAllowed(answer, scope);
      if (side === "strength" && draft.kind === "load_adjustment" && draft.exercise_id !== null && loadPct !== null) {
        lift = matchLiftLoad(answer, { exercise_id: draft.exercise_id, load_pct: loadPct });
        if (author === "model") refuseIfBlocked(lift, "This load adjustment");
        chosen = lift.allowed_action;
        if (chosen !== null) {
          liftRules.push({
            rule_key: chosen.rule,
            tag: chosen.tag,
            outcome: "passed",
            message: `Inside ${chosen.id} (bounded by ${chosen.bounded_by.join(", ")}).`,
          });
        } else if (lift.refused) {
          // A human's draft outside the list: warned, never refused.
          for (const v of lift.verdicts) {
            liftRules.push({ rule_key: v.rule, tag: v.tag, outcome: "warned", message: v.reason });
          }
        } else {
          liftRules.push({
            rule_key: "progression.unrated",
            tag: "CONVENTION",
            outcome: "warned",
            message: lift.note ?? "Not judged by the progression table.",
          });
        }
      }
      for (const v of answer.held) {
        const blocking = v.outcome === "block" || v.outcome === "refer";
        const refused = blocking && up && author === "model";
        holdRules.push({
          rule_key: v.rule,
          tag: v.tag,
          outcome: refused ? "refused" : "warned",
          message: refused
            ? `${v.reason} Nothing on the ${side} side may increase while it holds.`
            : `${v.reason}${blocking ? " (held; this change increases nothing on that side)" : ""}`,
        });
      }
    }
    const rules = [...liftRules, ...holdRules];
    const status = rules.some((r) => r.outcome === "refused")
      ? "refused"
      : rules.some((r) => r.outcome === "warned")
      ? "warned"
      : "passed";
    const holds = holdRules.map((r) => r.rule_key);
    const sideText = sides.join(" and ");
    const note = lift !== undefined
      ? (chosen !== null
        ? `Checked against the lift's allowed actions: inside ${chosen.id}.`
        : "Checked against the lift's allowed actions: no action covers it" +
          (lift.refused
            ? " (a human's program: warned, not refused)."
            : ", and the progression table could not judge the lift, so the athlete's confirmation is the check.")) +
        (holds.length > 0 ? ` Safety holds on the ${sideText} side: ${holds.join(", ")}.` : "")
      : `No catalogue action bounds a ${KIND_LABEL[draft.kind] ?? draft.kind}'s numbers; the draft was ` +
        `checked against the safety holds on the ${sideText} side: ` +
        (holds.length === 0 ? "none held." : `${holds.join(", ")}.`);
    return {
      status,
      engine: "guardrail_allowed_actions",
      rules,
      note,
      allowed_actions: snapshot,
      chosen_action_id: chosen?.id ?? null,
      chosen_action: chosen,
      ...(lift === undefined ? {} : { lift_check: lift }),
    };
  },
};

/** The verdict as the `guardrail` column stores it: without what is stored beside it. */
export function storedVerdict(v: GuardrailVerdict): GuardrailVerdict {
  const { allowed_actions: _a, chosen_action_id: _c, chosen_action: _ca, lift_check: _l, ...rest } =
    v as CheckedVerdict;
  return rest;
}

// ---------------------------------------------------------------------------
// Exercise visibility in stored JSON (outcomes and snapshots read back)

/** Every `exercise_id` string anywhere in a JSON value. */
export function exerciseIdsInJson(v: unknown, out = new Set<string>()): Set<string> {
  if (Array.isArray(v)) v.forEach((x) => exerciseIdsInJson(x, out));
  else if (isObj(v)) {
    for (const [k, x] of Object.entries(v)) {
      if (k === "exercise_id" && typeof x === "string" && x.length > 0) out.add(x);
      else exerciseIdsInJson(x, out);
    }
  }
  return out;
}

/**
 * A copy without anything naming a hidden exercise: an array entry that names
 * one is dropped, and an object's own `exercise_id` is removed (an exercise id
 * is a slug of its name). Never mutates its argument.
 */
export function withoutHiddenExerciseIds(v: unknown, isHidden: (id: string) => boolean): unknown {
  const hides = (x: unknown) => isObj(x) && typeof x.exercise_id === "string" && isHidden(x.exercise_id);
  if (Array.isArray(v)) return v.filter((x) => !hides(x)).map((x) => withoutHiddenExerciseIds(x, isHidden));
  if (isObj(v)) {
    const out: Obj = {};
    for (const [k, x] of Object.entries(v)) {
      if (k === "exercise_id" && typeof x === "string" && isHidden(x)) continue;
      out[k] = withoutHiddenExerciseIds(x, isHidden);
    }
    return out;
  }
  return v;
}
