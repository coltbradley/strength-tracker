// The listening and adaptation loop (ST-100, E-F): read the evidence, propose.
//
// Four tools:
//   get_adaptation_evidence   what the athlete already gave, both sides, every
//                             mean with its count, and what is NOT evaluable
//   propose_deload            a deload (volume down, intensity held)
//   propose_adjustment        a load or volume adjustment, a replan after a
//                             gap, or an illness/stress swap
//   get_adaptation_proposals  what is waiting for the athlete, what they
//                             confirmed, what they dismissed
//
// Phase changes are propose_phase_change (seasons.ts): phase_transitions is the
// only source of phase state. These tools cover what happens inside a phase.
//
// Every write is a PROPOSAL: an unconfirmed adaptation_proposals row. Its
// trigger refuses a confirmed row from anything but the owner's own session,
// and this server is the service role with no auth.uid(), so these tools
// structurally cannot decide anything. That is why they are ON for the
// in-app coach, like propose_phase_change.
//
// The evidence on a proposal is built HERE, from the database, and frozen:
// the model writes the explanation, never the numbers it cites.
//
// Every proposal is checked against the engine's allowed actions for each
// side it changes (TP-7's list, lib/provenance.ts allowedActionsEngine)
// before anything is written: a one-lift load change must fall inside one of
// the lift's actions, and a safety hold refuses any increase. The model
// chooses among the loads code computed, never outside them.
//
// PROVENANCE (TP-9, spec 5.4). The server stores how each proposal was made:
// the training state's fingerprint (SHA-256 of coach_state's canonical JSON
// and its version), the coach's prompt version and model from the turn's
// token (null for any other caller: never guessed), the allowed actions it was
// checked against and the one it chose, and the evidence ids it cites. Every
// evidence item carries a stable id; a proposal must cite at least one that
// is present in what it freezes. check_back_on is when its outcome is
// measured (adaptation_outcomes, written by the daily job, never here).
//
// Everything is scoped to db.ownerId in code: the service role bypasses RLS.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must, requireExercise, visibleExerciseIds } from "../lib/db.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import { trimmedText } from "../lib/writeValidation.ts";
import {
  dbRefusal,
  guard,
  jsonResult,
  OPEN_PROPOSALS_FULL,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import type { ActionCheck, AllowedAction } from "../lib/guardrails.ts";
import {
  ADAPTATION_KINDS,
  ADAPTATION_MODALITIES,
  type AdaptationDraft,
  type AdaptationKind,
  type AdaptationModality,
  addDays,
  buildEvidence,
  type Evidence,
  type EvidenceItem,
  freezeEvidence,
  type GuardrailEngine,
  isSummaryItem,
  specNotes,
  SWAPS,
} from "../lib/adaptation.ts";
import {
  allowedActionsEngine,
  type CheckedVerdict,
  checkCitations,
  exerciseIdsInJson,
  stateProvenance,
  storedVerdict,
  withEvidenceIds,
  withoutHiddenExerciseIds,
} from "../lib/provenance.ts";

// .guid(), as in every other tool: any 8-4-4-4-12 hex id Postgres accepts.
// zod's .uuid() also checks the RFC version and variant bits, so it refused
// ids the database stores and other tools return (audit D-8).
const UUID = z.string().guid();

const PROPOSAL_COLUMNS =
  "proposal_id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on, change, explanation, guardrail, proposed_at, stale";
const ACTIVE_COLUMNS =
  "adaptation_id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on, change, explanation, confirmed_at, in_effect";
const DECIDED_COLUMNS =
  "id, kind, modality, exercise_id, starts_on, ends_on, change, confirmed_at, dismissed_at, check_back_on";
const DETAIL_COLUMNS =
  "id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on, change, explanation, evidence, guardrail, proposed_by, created_at, confirmed_at, dismissed_at, state_doc_sha256, state_version, prompt_version, model_id, allowed_actions, chosen_action_id, cited_evidence_ids, check_back_on";
const OUTCOME_COLUMNS = "proposal_id, evaluated_on, outcome";
const PENDING_SCOPE_COLUMNS =
  "id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on, change";

type Side = "strength" | "running";
const BOTH_SIDES: readonly Side[] = ["strength", "running"];
// Which side(s) a disruption stops. Only running_gap is one-sided; illness,
// injury, travel, stress and total inactivity can stop either.
const DISRUPTION_SIDES: Record<string, readonly Side[]> = {
  running_gap: ["running"],
  total_inactivity: BOTH_SIDES,
  illness: BOTH_SIDES,
  injury: BOTH_SIDES,
  travel: BOTH_SIDES,
  stress: BOTH_SIDES,
};

/** What a proposal result says about the allowed action its change matched. */
function allowedActionSummary(a: AllowedAction | null) {
  if (a === null) return null;
  return {
    id: a.id,
    rule: a.rule,
    tag: a.tag,
    move: a.move ?? null,
    from_load_kg: a.from_load_kg ?? null,
    load_kg: a.load_kg ?? null,
    load_pct: a.load_pct ?? null,
    default: a.default,
  };
}

/** The evidence with a stable id on every item (TP-9): what a proposal cites. */
function identified(ev: Evidence): Evidence {
  return { ...ev, items: withEvidenceIds(ev.items) };
}

/** Key-order independent JSON, to compare a draft's change with a stored one. */
function canonical(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(canonical).join(",")}]`;
  if (v !== null && typeof v === "object") {
    return `{${Object.keys(v as Record<string, unknown>).sort()
      .map((k) => `${JSON.stringify(k)}:${canonical((v as Record<string, unknown>)[k])}`).join(",")}}`;
  }
  return JSON.stringify(v);
}

// ---------------------------------------------------------------------------
// get_adaptation_evidence

export function registerGetAdaptationEvidence(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_adaptation_evidence",
    {
      title: "Get adaptation evidence",
      description:
        "What the athlete has already given, read as evidence for adapting " +
        "their training, strength and running alike: days since the last " +
        "lift and run with the spec's detraining band (and its reference " +
        "text, CONVENTION), weekly session load (RPE x minutes) with how " +
        "many sessions were rated, weekly endurance volume, strength fatigue " +
        "flags and under-dosed muscles, confirmed disruptions, open injury " +
        "episodes, recent pain checks, check-in energy per time-of-day " +
        "bucket against their own baseline (each with its count) and tag " +
        "counts, the current phase per side, and adaptations already in " +
        "effect. not_evaluable lists what cannot be judged and why. Every " +
        "input is optional: a missing RPE or check-in is UNKNOWN, never easy " +
        "or fine. There is no readiness score; never make one up. Read this " +
        "before propose_deload or propose_adjustment, and cite it: every item " +
        "has a stable id, and a proposal's evidence_ids names the ones it rests on.",
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_adaptation_evidence", async () => {
        const today = await todayIso(db);
        const ev = identified(await buildEvidence(db, today));
        return jsonResult({
          data: ev,
          metadata: {
            note:
              "Live data, read now. Flags and bands PROPOSE a conversation; the " +
              "athlete decides. A proposal freezes this evidence as it is when " +
              "proposed, and must cite at least one item id (or a rule id from " +
              "rule_evidence or the training state's evidence) in evidence_ids.",
          },
        });
      }),
  );
}

// ---------------------------------------------------------------------------
// Shared proposal path

interface ProposalArgs {
  kind: AdaptationKind;
  modality: AdaptationModality;
  starts_on?: string;
  ends_on?: string;
  days?: number;
  change: Record<string, unknown>;
  explanation: string;
  exercise_id?: string;
  phase_id?: string;
  disruption_id?: string;
  /** The evidence ids the proposal rests on (TP-9): at least one, each present. */
  evidence_ids: string[];
}

/** The evidence_ids input both proposal tools take. */
const EVIDENCE_IDS = z.array(z.string().min(1).max(120)).min(1).max(10).describe(
  "The evidence this proposal rests on, by id: item ids from get_adaptation_evidence (e.g. " +
    "'flag.barbell_squat.e1rm_down', 'gap.running'), or rule ids from its rule_evidence, the training " +
    "state's evidence or the chosen action's bounded_by (e.g. 'progression.add'). At least one; every id " +
    "must be in the evidence the server freezes, or the proposal is refused with the ids it could cite.",
);

async function propose(
  db: Db,
  engine: GuardrailEngine,
  args: ProposalArgs,
  ctx: RequestContext,
) {
  const today = await todayIso(db);
  const starts_on = args.starts_on === undefined ? today : assertIsoDate(args.starts_on, "starts_on");
  if (starts_on < addDays(today, -7)) {
    throw new ToolError(
      `starts_on ${starts_on} is more than a week ago; propose from today's data instead.`,
    );
  }
  if (starts_on > addDays(today, 60)) {
    throw new ToolError(`starts_on ${starts_on} is more than 60 days ahead.`);
  }
  const ends_on = args.ends_on !== undefined
    ? assertIsoDate(args.ends_on, "ends_on")
    : addDays(starts_on, (args.days ?? 7) - 1);
  if (ends_on < starts_on) {
    throw new ToolError(`ends_on ${ends_on} is before starts_on ${starts_on}.`);
  }
  if (ends_on > addDays(starts_on, 84)) {
    throw new ToolError("A proposal covers at most 12 weeks; a longer change is a phase change.");
  }
  if (ends_on < today) {
    throw new ToolError(`ends_on ${ends_on} has passed; the athlete could only dismiss it.`);
  }
  if (args.exercise_id !== undefined) {
    if (args.modality !== "strength") {
      throw new ToolError("exercise_id is only for a strength proposal.");
    }
    await requireExercise(db, args.exercise_id);
  }
  if (args.phase_id !== undefined) {
    const ph = must(
      await db.client
        .from("plan_phases")
        .select("id")
        .eq("user_id", db.ownerId)
        .eq("id", args.phase_id),
      "phase lookup",
    ) as unknown as { id: string }[];
    if (ph.length === 0) {
      throw new ToolError(`${args.phase_id} is not one of the athlete's phases (get_season).`);
    }
  }

  let disruption: Disruption | null = null;
  if (args.disruption_id !== undefined) {
    const d = must(
      await db.client
        .from("disruptions")
        .select("id, kind, confirmed_at, starts_on, ends_on")
        .eq("user_id", db.ownerId)
        .eq("id", args.disruption_id)
        .is("dismissed_at", null),
      "disruption lookup",
    ) as unknown as Disruption[];
    if (d.length === 0) {
      throw new ToolError(
        `${args.disruption_id} is not one of the athlete's disruptions (record_disruption first).`,
      );
    }
    // A coach-proposed disruption is not a fact until the athlete confirms it
    // (the same rule as injury episodes): nothing may be adapted around one.
    if (d[0].confirmed_at === null) {
      throw new ToolError(
        `${args.disruption_id} is a proposed disruption the athlete has not confirmed. ` +
          "Adapt around it only once they have confirmed it (get_season lists confirmed disruptions).",
      );
    }
    disruption = d[0];
  }

  // What each kind needs before it is a proposal at all. These are facts the
  // proposal stands on, not guardrail rules: a swap for an illness nobody
  // reported, or a replan for a gap the log does not show, cites nothing.
  if (args.kind === "illness_swap" && disruption?.kind !== "illness") {
    throw new ToolError(
      "An illness swap needs the illness: pass disruption_id of an illness (record_disruption proposes one).",
    );
  }
  if (args.kind === "stress_swap" && disruption?.kind !== "stress") {
    throw new ToolError(
      "A stress swap needs the stress: pass disruption_id of a stress disruption (record_disruption proposes one).",
    );
  }

  // A strength load increase is per lift (TP-7, spec 5.3): the progression
  // table is applied to one lift's last exposure, so a whole-side increase is
  // no allowed action, and is refused before the engine is asked.
  const loadPct = typeof args.change.load_pct === "number" ? args.change.load_pct : null;
  if (
    args.kind === "load_adjustment" && args.modality !== "running" && loadPct !== null && loadPct > 0 &&
    args.exercise_id === undefined
  ) {
    throw new ToolError(
      "A strength load increase is per lift: the progression table is applied to one lift's last " +
        "exposure at a prescription. Pass exercise_id and keep load_pct inside that lift's allowed " +
        "actions (a refusal lists them); a whole-side increase is not an allowed action.",
    );
  }

  const evidence = await buildEvidence(db, today);
  if (args.kind === "detraining_replan") {
    // Every side the replan changes needs its own gap: one in the log over 7
    // days, or a disruption that stops that side. A 'both' replan with a gap on
    // one side only would cut the other side's training for nothing.
    const sides: readonly Side[] = args.modality === "both" ? BOTH_SIDES : [args.modality as Side];
    const covered = disruption !== null ? DISRUPTION_SIDES[disruption.kind] ?? [] : [];
    const missing = sides.filter((side) =>
      !(covered.includes(side) && disruptionReaches(disruption!, side, evidence.items, today)) &&
      !evidence.items.some((i) =>
        i.source === "v_training_gaps" && i.side === side &&
        typeof i.days_since === "number" && i.days_since > 7
      )
    );
    if (missing.length > 0) {
      throw new ToolError(
        `No gap over 7 days on ${missing.join(" or ")} in the log` +
          (disruption !== null
            ? `, and the ${disruption.kind} disruption (${disruption.starts_on} to ${disruption.ends_on ?? "ongoing"}) ` +
              "does not stop it or does not reach its last session"
            : "") +
          ". A replan needs a gap on every side it changes: pass disruption_id if the " +
          "athlete told you about one" +
          (args.modality === "both" ? ", or propose only the side that has one." : "."),
      );
    }
  }

  const draft: AdaptationDraft = {
    kind: args.kind,
    modality: args.modality,
    starts_on,
    ends_on,
    change: args.change,
    exercise_id: args.exercise_id ?? null,
    phase_id: args.phase_id ?? null,
    disruption_id: args.disruption_id ?? null,
  };
  // The allowed actions (TP-7, spec 5.1-5.3) for every side the draft
  // changes: a one-lift load change must fall inside the lift's actions, and
  // a safety hold refuses any increase. The model chose; the engine says
  // whether it may, and what it checked is stored with the proposal (TP-9).
  const verdict: CheckedVerdict = await engine.checkAdaptation(db, draft, "model");
  if (verdict.status === "refused") {
    const why = verdict.rules.filter((r) => r.outcome === "refused")
      .map((r) => `${r.rule_key} (${r.tag}): ${r.message}`).join("; ");
    throw new ToolError(`A guardrail refused this draft: ${why}. Fix the draft and propose again.`);
  }
  const allowed: ActionCheck | null = verdict.lift_check ?? null;
  const chosen: AllowedAction | null = verdict.chosen_action ?? null;

  // The disruption the proposal stands on is cited evidence in its own right
  // (an illness reported by someone with no history yet), pinned first. Ids
  // are given over the pinned items and the read together, so each is unique.
  const pinnedRaw: EvidenceItem[] = disruption === null ? [] : [{
    source: "disruptions",
    disruption_id: disruption.id,
    kind: disruption.kind,
    status: "confirmed", // an unconfirmed disruption is refused above
  }];
  const ided = withEvidenceIds([...pinnedRaw, ...evidence.items]);
  const pinned = ided.slice(0, pinnedRaw.length);
  const firstFrozen = freezeEvidence({ ...evidence, items: ided.slice(pinnedRaw.length) }, args.modality, pinned);
  // The log's overall gap label is context, not a citation.
  if ((firstFrozen.items as EvidenceItem[]).filter((i) => !isSummaryItem(i)).length === 0) {
    throw new ToolError(
      "There is no data on that side to cite. A proposal must rest on something the athlete logged or told you.",
    );
  }

  // Provenance (TP-9): the training state's fingerprint, read now, and the
  // ids the proposal cites, each present in what it freezes. A rule id from
  // the state's evidence or the chosen action is frozen with its evidence.
  const state = await stateProvenance(db);
  const { frozen, cited } = await checkCitations(db, firstFrozen, args.evidence_ids, [
    ...state.evidence_ids,
    ...(chosen === null ? [] : [chosen.rule, ...chosen.bounded_by]),
  ]);
  const promptVersion = ctx.promptVersion ?? null;
  const modelId = ctx.modelId ?? null;
  const checkBackOn = addDays(ends_on, 7);

  // One pending proposal per scope (kind, side, lift, dates); the database
  // holds the same rule (uq_adaptation_proposals_pending) for concurrent calls.
  const findPending = async () =>
    (must(
      await db.client
        .from("adaptation_proposals")
        .select(PENDING_SCOPE_COLUMNS)
        .eq("user_id", db.ownerId)
        .is("confirmed_at", null)
        .is("dismissed_at", null),
      "pending adaptations",
    ) as unknown as Record<string, unknown>[]).find((p) =>
      p.kind === draft.kind && p.modality === draft.modality &&
      (p.exercise_id ?? null) === draft.exercise_id &&
      p.starts_on === starts_on && p.ends_on === ends_on
    );
  // Same scope and same change: a retry, answered with the stored row. Same
  // scope, different change: refused, so the athlete never sees one change
  // while the coach believes it proposed another.
  const settle = (p: Record<string, unknown>) => {
    const same = canonical(p.change) === canonical(draft.change) &&
      (p.phase_id ?? null) === draft.phase_id &&
      (p.disruption_id ?? null) === draft.disruption_id;
    if (!same) {
      throw new ToolError(
        `A ${draft.kind} (${draft.modality}) for ${starts_on} to ${ends_on} is already waiting ` +
          `for the athlete (${p.id}, change ${JSON.stringify(p.change)}). They answer that one ` +
          "first; propose different dates only if this is a separate change.",
      );
    }
    return p;
  };
  let stored = await findPending();
  if (stored !== undefined) settle(stored);
  const id = stored ? (stored.id as string) : crypto.randomUUID();
  if (!stored) {
    const { error } = await db.client
        .from("adaptation_proposals")
        .insert({
          id,
          user_id: db.ownerId,
          kind: draft.kind,
          modality: draft.modality,
          exercise_id: draft.exercise_id,
          phase_id: draft.phase_id,
          disruption_id: draft.disruption_id,
          starts_on,
          ends_on,
          change: draft.change,
          explanation: args.explanation,
          evidence: frozen,
          guardrail: storedVerdict(verdict),
          proposed_by: "coach",
          // Explicit: the column default confirms, and only the athlete's own
          // session may write a confirmed row.
          confirmed_at: null,
          // TP-9 provenance, every key on every row (the bulk-insert rule).
          state_doc_sha256: state.state_doc_sha256,
          state_version: state.state_version,
          prompt_version: promptVersion,
          model_id: modelId,
          allowed_actions: verdict.allowed_actions ?? null,
          chosen_action_id: verdict.chosen_action_id ?? null,
          cited_evidence_ids: cited,
          check_back_on: checkBackOn,
        })
        .select("id");
    if (error && error.code === "23505") {
      // A concurrent identical call won the race: answer with its row.
      stored = await findPending();
      if (stored === undefined) must({ data: null, error }, "propose adaptation");
      settle(stored!);
    } else if (error) {
      // At the open-proposal cap (#116) the database's own words go back.
      throw dbRefusal(error, "This adaptation proposal", [OPEN_PROPOSALS_FULL]);
    }
  }
  const resultId = stored ? (stored.id as string) : id;

  return jsonResult({
    data: {
      proposal: {
        proposal_id: resultId,
        status: "proposed_unconfirmed",
        kind: draft.kind,
        modality: draft.modality,
        exercise_id: draft.exercise_id,
        starts_on,
        ends_on,
        change: stored ? stored.change : draft.change,
        evidence_items: (frozen.items as unknown[]).length,
        // What THIS call cited; an identical proposal already waiting keeps its own.
        ...(stored ? {} : { cited_evidence_ids: cited }),
        guardrail: verdict.status,
        ...(allowed === null ? {} : { allowed_action: allowedActionSummary(allowed.allowed_action) }),
        check_back_on: checkBackOn,
      },
    },
    metadata: {
      already_proposed: stored !== undefined,
      spec_notes: specNotes(draft),
      guardrail_note: verdict.note ?? null,
      provenance_note:
        `Stored with the training state's fingerprint (state_version ${state.state_version}), the allowed ` +
        "actions it was checked against and the evidence ids it cites. " +
        (promptVersion === null && modelId === null
          ? "This connection is not the in-app coach, so the prompt version and the model are not known and are " +
            "stored as null rather than guessed."
          : `Prompt ${promptVersion ?? "unknown"}, model ${modelId ?? "unknown"}.`) +
        ` Its outcome is measured on ${checkBackOn} if the athlete confirms it.`,
      ...(allowed === null ? {} : {
        allowed_action_note: allowed.note ??
          "Checked against this lift's allowed actions (the progression table on its last exposure, " +
            "capped by safety and the gap since it): the load change is inside the action named.",
      }),
      note:
        "Proposed, NOT confirmed, and NOT in effect. The app cannot confirm or " +
        "dismiss a proposal yet: that surface arrives in a later app release, so " +
        "it stays pending until then. Do not describe it as done, and do not " +
        "tell the athlete to confirm it in the app today. Changing a planned " +
        "day still goes through update_planned_workout with their approval.",
    },
  });
}

// ---------------------------------------------------------------------------
// propose_deload

export function registerProposeDeload(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
  engine: GuardrailEngine = allowedActionsEngine,
): void {
  server.registerTool(
    "propose_deload",
    {
      title: "Propose deload",
      description:
        "Propose a deload for strength, running or both: volume down, " +
        "intensity HELD (spec: volume -30 to -50%, 5-7 days, CONVENTION; " +
        "never automatic). Use it when get_adaptation_evidence shows a " +
        "reason (fatigue flags, a run of hard rated sessions, the athlete " +
        "saying they are worn down), and say which in explanation, citing " +
        "their numbers, and name the evidence ids in evidence_ids. The server " +
        "freezes the evidence it read with the proposal, checks it against the " +
        "safety holds and stores how it was made. It lands UNCONFIRMED and is " +
        "NOT in effect: confirming or dismissing a proposal comes in a later " +
        "app release, so until then it only waits.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        modality: z.enum(ADAPTATION_MODALITIES),
        volume_pct: z.number().min(-60).max(-10).optional().describe(
          "Relative volume change, default -40.",
        ),
        starts_on: z.string().optional().describe("YYYY-MM-DD, default today."),
        days: z.number().int().min(3).max(14).optional().describe("Length in days, default 7."),
        exercise_id: z.string().min(1).max(200).optional().describe(
          "Strength only: deload one lift rather than the whole side.",
        ),
        phase_id: UUID.optional(),
        explanation: trimmedText(1000, "explanation").describe(
          "Why, citing the athlete's own data (e.g. 'squat e1RM fell 142 -> 139 -> 136 " +
            "over three sessions; RPE at 120x5 rose 7 -> 8.5').",
        ),
        evidence_ids: EVIDENCE_IDS,
      },
    },
    (args) =>
      guard(ctx, "propose_deload", () =>
        propose(db, engine, {
          kind: "deload",
          modality: args.modality as AdaptationModality,
          starts_on: args.starts_on,
          days: args.days,
          change: { volume_pct: args.volume_pct ?? -40, intensity: "held" },
          explanation: args.explanation,
          exercise_id: args.exercise_id,
          phase_id: args.phase_id,
          evidence_ids: args.evidence_ids,
        }, ctx)),
  );
}

// ---------------------------------------------------------------------------
// propose_adjustment

const changeSchema = z
  .object({
    volume_pct: z.number().min(-100).max(50).optional(),
    load_pct: z.number().min(-60).max(20).optional(),
    intensity: z.enum(["held", "reduced", "increased"]).optional(),
    repeat_last_week: z.boolean().optional(),
    drop_back_weeks: z.number().int().min(0).max(8).optional(),
    restart_phase: z.boolean().optional(),
    first_session_pct: z.number().min(50).max(100).optional(),
    easy_days: z.number().int().min(0).max(60).optional(),
    swap: z.enum(SWAPS).optional(),
    note: trimmedText(300, "note").optional(),
  })
  .strict()
  .describe(
    "What changes. load_adjustment needs load_pct; volume_adjustment needs " +
      "volume_pct; detraining_replan needs one of repeat_last_week, " +
      "drop_back_weeks, restart_phase, first_session_pct or volume_pct; " +
      "illness_swap needs swap or easy_days; stress_swap needs swap.",
  );

const NEEDS: Record<Exclude<AdaptationKind, "deload">, string[]> = {
  load_adjustment: ["load_pct"],
  volume_adjustment: ["volume_pct"],
  detraining_replan: ["repeat_last_week", "drop_back_weeks", "restart_phase", "first_session_pct", "volume_pct"],
  illness_swap: ["swap", "easy_days"],
  stress_swap: ["swap"],
};

export function registerProposeAdjustment(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
  engine: GuardrailEngine = allowedActionsEngine,
): void {
  server.registerTool(
    "propose_adjustment",
    {
      title: "Propose adjustment",
      description:
        "Propose a change inside the current phase, for strength, running or " +
        "both, from what get_adaptation_evidence shows: load_adjustment, " +
        "volume_adjustment, detraining_replan (after a gap: the spec's table " +
        "by days and side is in the evidence's reference), illness_swap or " +
        "stress_swap (both need disruption_id; record_disruption proposes " +
        "one). Write explanation citing the athlete's own numbers and name " +
        "the evidence ids in evidence_ids; the server freezes the evidence it " +
        "read, checks every side the change touches against the safety holds " +
        "(an increase under one is refused) and stores how the proposal was " +
        "made. A strength load_adjustment " +
        "for one lift (exercise_id) must fall inside that lift's allowed " +
        "actions: the progression table (get_guardrails, progression.*) on " +
        "its last exposure at a prescription, capped by pain in lifting, " +
        "illness and the gap since the lift; load_pct is relative to that " +
        "last load, and a refusal lists the allowed loads. A whole-side load " +
        "increase is refused: name the lift. It lands UNCONFIRMED; the " +
        "proposal is NOT in effect: confirming or dismissing it comes in a later " +
        "app release, so until then it only waits. For a deload use " +
        "propose_deload; to move between phases use propose_phase_change.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        kind: z.enum(["load_adjustment", "volume_adjustment", "detraining_replan", "illness_swap", "stress_swap"]),
        modality: z.enum(ADAPTATION_MODALITIES),
        change: changeSchema,
        starts_on: z.string().optional().describe("YYYY-MM-DD, default today."),
        ends_on: z.string().optional().describe("YYYY-MM-DD, default 7 days from starts_on."),
        exercise_id: z.string().min(1).max(200).optional(),
        phase_id: UUID.optional(),
        disruption_id: UUID.optional(),
        explanation: trimmedText(1000, "explanation"),
        evidence_ids: EVIDENCE_IDS,
      },
    },
    (args) =>
      guard(ctx, "propose_adjustment", () => {
        const kind = args.kind as Exclude<AdaptationKind, "deload">;
        const change = Object.fromEntries(
          Object.entries(args.change as Record<string, unknown>).filter(([, v]) => v !== undefined),
        );
        if (!NEEDS[kind].some((k) => k in change)) {
          throw new ToolError(`${kind} needs one of: ${NEEDS[kind].join(", ")} in change.`);
        }
        if (kind === "stress_swap" && !("swap" in change)) {
          throw new ToolError("stress_swap needs swap in change.");
        }
        return propose(db, engine, {
          kind,
          modality: args.modality as AdaptationModality,
          starts_on: args.starts_on,
          ends_on: args.ends_on,
          change,
          explanation: args.explanation,
          exercise_id: args.exercise_id,
          phase_id: args.phase_id,
          disruption_id: args.disruption_id,
          evidence_ids: args.evidence_ids,
        }, ctx);
      }),
  );
}

/**
 * The frozen outcomes of these proposals (TP-9), by proposal id, owner-scoped.
 * An entry naming an exercise the caller may no longer see is dropped from
 * what is returned (the stored row is never changed).
 */
async function outcomesFor(db: Db, ids: string[]): Promise<Map<string, Record<string, unknown>>> {
  const out = new Map<string, Record<string, unknown>>();
  if (ids.length === 0) return out;
  const rows = must(
    await db.client.from("adaptation_outcomes").select(OUTCOME_COLUMNS)
      .eq("user_id", db.ownerId).in("proposal_id", ids),
    "adaptation outcomes",
  ) as unknown as Record<string, unknown>[];
  for (const r of rows) out.set(r.proposal_id as string, { evaluated_on: r.evaluated_on, outcome: r.outcome });
  return out;
}

/**
 * Copies of `rows` without anything naming an exercise the caller may not
 * see: a list entry that names one is dropped, and a row's own exercise_id is
 * removed (the row stays). One visibility read for all of them.
 */
async function visibleOnly<T>(db: Db, rows: T[]): Promise<T[]> {
  const ids = [...exerciseIdsInJson(rows)];
  if (ids.length === 0) return rows;
  const visible = await visibleExerciseIds(db, ids);
  return rows.map((r) => withoutHiddenExerciseIds(r, (id) => !visible.has(id)) as T);
}

// ---------------------------------------------------------------------------
// get_adaptation_proposals

export function registerGetAdaptationProposals(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_adaptation_proposals",
    {
      title: "Get adaptation proposals",
      description:
        "Adaptations for the athlete: pending (NOT in effect; waiting for their " +
        "yes or no, which the app cannot take yet: confirming and dismissing " +
        "come in a later app release; stale means its window ended), active " +
        "(confirmed and in effect today, or starting within two weeks) and " +
        "decided in the last 60 days, each confirmed one with its outcome once " +
        "measured (on check_back_on: counts, means with n and positions against " +
        "a band, frozen; never a verdict). Check pending before proposing again. " +
        "Pass proposal_id for one proposal in full, with the evidence frozen " +
        "when it was proposed (get_adaptation_evidence is today's data) and its " +
        "provenance: the training state's fingerprint, the prompt version and " +
        "model (null when not made by the in-app coach), the allowed actions it " +
        "was checked against and the evidence ids it cites.",
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        proposal_id: UUID.optional().describe("One proposal, with its frozen evidence."),
      },
    },
    ({ proposal_id }: { proposal_id?: string }) =>
      guard(ctx, "get_adaptation_proposals", async () => {
        if (proposal_id !== undefined) {
          const found = must(
            await db.client.from("adaptation_proposals").select(DETAIL_COLUMNS)
              .eq("user_id", db.ownerId).eq("id", proposal_id),
            "adaptation proposal",
          ) as unknown as Record<string, unknown>[];
          if (found.length === 0) {
            throw new ToolError(`${proposal_id} is not one of the athlete's adaptation proposals.`);
          }
          const r = found[0];
          const outcome = (await outcomesFor(db, [r.id as string])).get(r.id as string) ?? null;
          const [proposal] = await visibleOnly(db, [{
            ...r,
            decision: r.confirmed_at !== null
              ? "confirmed"
              : r.dismissed_at !== null
              ? "dismissed"
              : "pending",
            outcome,
          }]);
          return jsonResult({
            data: { proposal },
            metadata: {
              note:
                "evidence, allowed_actions and outcome are snapshots frozen when they were written, not current " +
                "metrics. outcome is null until the check-back job measures a confirmed proposal on check_back_on.",
            },
          });
        }
        const today = await todayIso(db);
        const since = `${addDays(today, -60)}T00:00:00Z`;
        const [pending, active, decided] = await Promise.all([
          db.client.from("v_adaptation_proposals").select(PROPOSAL_COLUMNS)
            .eq("user_id", db.ownerId).order("proposed_at", { ascending: false }),
          db.client.from("v_active_adaptations").select(ACTIVE_COLUMNS)
            .eq("user_id", db.ownerId).order("starts_on", { ascending: true }),
          db.client.from("adaptation_proposals").select(DECIDED_COLUMNS)
            .eq("user_id", db.ownerId)
            .or(`confirmed_at.gte.${since},dismissed_at.gte.${since}`)
            .order("starts_on", { ascending: false }).limit(30),
        ]);
        const decidedRows = must(decided, "decided adaptations") as unknown as Record<string, unknown>[];
        const outcomes = await outcomesFor(
          db,
          decidedRows.filter((r) => r.confirmed_at !== null).map((r) => r.id as string),
        );
        return jsonResult({
          data: {
            pending: must(pending, "pending adaptations"),
            active: must(active, "active adaptations"),
            decided: await visibleOnly(
              db,
              decidedRows.map((r): Record<string, unknown> => ({
                ...r,
                decision: r.confirmed_at !== null ? "confirmed" : "dismissed",
                ...(r.confirmed_at !== null ? { outcome: outcomes.get(r.id as string) ?? null } : {}),
              })),
            ),
          },
          metadata: {
            note:
              "A dismissed proposal is the athlete's answer; do not propose the " +
              "same change again unless something new in the evidence says so.",
          },
        });
      }),
  );
}

interface Disruption {
  id: string;
  kind: string;
  confirmed_at: string | null;
  starts_on: string;
  ends_on: string | null;
}

/**
 * The guardrail engine's overlap rule (gr_detraining): a disruption explains a
 * side's gap only if it has started and reaches that side's last session. One
 * that ended long before the gap explains nothing. With no readable last
 * session on that side, it must still be running.
 */
export function disruptionReaches(
  d: Pick<Disruption, "starts_on" | "ends_on">,
  side: Side,
  items: readonly Record<string, unknown>[],
  today: string,
): boolean {
  if (d.starts_on > today) return false;
  const until = d.ends_on ?? today;
  const gap = items.find((i) => i.source === "v_training_gaps" && i.side === side);
  const last = typeof gap?.last_on === "string" ? gap.last_on : null;
  return last === null ? until >= today : until >= last;
}
