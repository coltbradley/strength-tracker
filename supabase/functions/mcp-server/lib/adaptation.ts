// The listening loop's evidence and the guardrails seam (ST-100, E-F).
//
// Spec: docs/superpowers/specs/2026-12-06-adaptive-training-design.md
// sections 7 (detraining by what stopped; flags propose, never act), 9
// (light-touch wellbeing) and 14 (proposals only).
//
// buildEvidence reads what the athlete already gives (finished lifts and their
// RPE, runs, check-ins, pain checks, disruptions, open injury episodes, the
// strength views) and returns it as a list of items. The SAME builder backs the
// read tool (get_adaptation_evidence) and every proposal, which freezes its
// output as the proposal's evidence: a proposal cites data the server read,
// never numbers the model typed.
//
// Rules this file keeps (AGENTS.md, Endurance and wellbeing):
//   * every read filters on db.ownerId: the service role bypasses RLS;
//   * every mean is reported beside its count, and a missing answer is a
//     missing item or a null, never a zero or "fine";
//   * no composite score: items are listed one by one;
//   * cycle data and custom readiness items are never read here;
//   * strength and running are equals: both sides are read the same way.
//
// THE SEAM (ST-97). The guardrails engine plugs in as a GuardrailEngine. The
// tools' default is lib/provenance.ts allowedActionsEngine (TP-9): every side
// a draft changes is checked against guardrail_allowed_actions, and the
// stored verdict says what that found; rows written before TP-9 say
// not_evaluated. The detraining table below is the spec's text, served as a
// labelled REFERENCE so the coach can cite it; it decides nothing.
//
// EVIDENCE POLICY (TP-13). An item that applies a catalogue rule names it
// (`rule`: a gap's band cites detraining, a strength fatigue flag cites
// strength.fatigue_flags), and the evidence lists each cited rule's {tag,
// source, population, risk} from the catalogue under `rule_evidence`. A
// proposal freezes the rules its kept items cite, so the label it was
// proposed under is part of the snapshot.

import type { Db } from "./db.ts";
import { must } from "./db.ts";
import { type CitedRule, readRuleEvidence } from "./evidence.ts";

export const ADAPTATION_KINDS = [
  "deload",
  "load_adjustment",
  "volume_adjustment",
  "detraining_replan",
  "illness_swap",
  "stress_swap",
] as const;
export type AdaptationKind = (typeof ADAPTATION_KINDS)[number];

export const ADAPTATION_MODALITIES = ["strength", "running", "both"] as const;
export type AdaptationModality = (typeof ADAPTATION_MODALITIES)[number];

export const SWAPS = [
  "easy_for_quality",
  "rest_for_session",
  "shorter_session",
  "lower_body_for_upper",
  "run_for_cross_training",
] as const;

export type Band = "up_to_7" | "8_14" | "15_28" | "over_28";

export function addDays(iso: string, days: number): string {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

// ---------------------------------------------------------------------------
// Reference: spec section 7, "Detraining, by what actually stopped".
// CONVENTION built on MODERATE evidence (Mujika and Padilla; Bosquet 2013).

export const DETRAINING_REFERENCE: Record<
  "running" | "strength",
  Record<Band, string>
> = {
  running: {
    up_to_7: "Continue; never make up sessions.",
    "8_14": "Repeat the last completed week at 70-80% volume.",
    "15_28":
      "Drop back 2-3 weeks; long run capped against the reduced 30-day maximum.",
    over_28: "Restart the phase.",
  },
  strength: {
    up_to_7: "Continue.",
    "8_14": "Continue at about 95%.",
    "15_28": "First session at about 90% of the previous load.",
    over_28:
      "Restart the phase at about 85-90%; regained faster than the first time.",
  },
};

export const DETRAINING_SOURCE = {
  tag: "CONVENTION",
  basis: "MODERATE evidence (Mujika and Padilla; Bosquet 2013)",
  spec: "adaptive-training spec section 7, Detraining by what actually stopped",
  note:
    "Reference only. Illness adds one easy day per day of fever. The " +
    "guardrails engine (ST-97) owns these rules when it lands.",
} as const;

// ---------------------------------------------------------------------------
// The guardrails seam.

export interface AdaptationDraft {
  kind: AdaptationKind;
  modality: AdaptationModality;
  starts_on: string;
  ends_on: string;
  change: Record<string, unknown>;
  exercise_id: string | null;
  phase_id: string | null;
  disruption_id: string | null;
}

export interface GuardrailRuleResult {
  rule_key: string;
  tag: "STRONG" | "MODERATE" | "CONVENTION" | "WEAK";
  outcome: "passed" | "warned" | "refused";
  message: string;
}

export interface GuardrailVerdict {
  status: "not_evaluated" | "passed" | "warned" | "refused";
  engine: string | null;
  rules: GuardrailRuleResult[];
  note?: string;
}

/**
 * What ST-97 implements. `author` is always 'model' from these tools: a
 * model-authored draft that breaks a rule is REFUSED (the model fixes it); a
 * human program is only warned about (spec section 7, precedence).
 */
export interface GuardrailEngine {
  checkAdaptation(
    db: Db,
    draft: AdaptationDraft,
    author: "model" | "human",
  ): Promise<GuardrailVerdict>;
}

// The ST-97 follow-up that mapped checkAdaptation onto the #65 verdict shape
// is lib/provenance.ts allowedActionsEngine (TP-9). The `not_evaluated` stub
// that stood here until then is gone; `not_evaluated` stays a valid stored
// status for the rows it wrote.

/**
 * Where the draft sits against the spec's published ranges, said back to the
 * coach in the tool result. NOT a guardrail: nothing is refused or stored
 * from this, it only keeps the coach honest until ST-97 can.
 */
export function specNotes(d: AdaptationDraft): string[] {
  const notes: string[] = [];
  const vol = typeof d.change.volume_pct === "number" ? d.change.volume_pct : null;
  if (d.kind === "deload") {
    if (vol !== null && (vol > -30 || vol < -50)) {
      notes.push(
        `Spec section 7: a deload is volume -30 to -50% (CONVENTION); this is ${vol}%.`,
      );
    }
    if (d.change.intensity !== undefined && d.change.intensity !== "held") {
      notes.push("Spec section 7: a deload holds intensity (CONVENTION).");
    }
    const days = Math.round(
      (Date.parse(`${d.ends_on}T00:00:00Z`) - Date.parse(`${d.starts_on}T00:00:00Z`)) /
          86_400_000,
    ) + 1;
    if (days < 5 || days > 7) {
      notes.push(`Spec section 7: a deload lasts 5-7 days (CONVENTION); this is ${days}.`);
    }
  }
  return notes;
}

// ---------------------------------------------------------------------------
// Evidence.

// One literal per relation, so scripts/check-selects.mjs checks the columns.
const GAP_COLUMNS =
  "today, last_lift_on, days_since_lift, strength_band, last_run_on, days_since_run, running_band, running_withheld, logged_gap";
const LOAD_COLUMNS =
  "week_start, modality, sessions, rated_sessions, load_au, duration_min, over_4h_sessions, withheld_sessions";
const FLAG_COLUMNS =
  "exercise_id, flag, latest_session_id, latest_performed_at, load_kg, reps, evidence";
const DOSE_COLUMNS =
  "week_start, muscle, fractional_sets, direct_sets, indirect_sets, below_minimum_dose";
const DISRUPTION_COLUMNS =
  "disruption_id, kind, starts_on, ends_on, ongoing, days, fever_days, episode_id";
const EPISODE_COLUMNS =
  "episode_id, body_region, side, opened_on, latest_severity, latest_is_substantial, consecutive_weeks, persistent";
const PAIN_COLUMNS = "episode_id, phase, nrs_0_10, captured_at";
const SIGNAL_COLUMNS =
  "item, recent_mean, recent_n, baseline_mean, baseline_sd, baseline_n, history_days, evaluable, lower";
const TAG_COLUMNS = "tag, last_7d, prior_8w";
const WELLNESS_COLUMNS =
  "item, source, origin, attribution, model_eligible, recent_mean, recent_n, baseline_mean, baseline_sd, baseline_n, band_low, band_high, history_days, evaluable, position, latest_day, latest_value";
const PHASE_COLUMNS =
  "track, phase_id, phase_name, phase_kind, phase_started_on, current_ends_on, days_in_phase";
const ACTIVE_COLUMNS =
  "adaptation_id, kind, modality, exercise_id, starts_on, ends_on, change, in_effect";

/** The catalogue rule every v_strength_fatigue_flags item cites (#155). */
const FATIGUE_FLAG_RULE = "strength.fatigue_flags";

export type EvidenceItem = { source: string } & Record<string, unknown>;

export interface Evidence {
  as_of: string;
  items: EvidenceItem[];
  /** What could not be read or evaluated, and why. Never silently empty. */
  not_evaluable: string[];
  /** Each catalogue rule an item cites (`item.rule`), with its evidence. */
  rule_evidence?: CitedRule[];
  reference: {
    detraining: typeof DETRAINING_REFERENCE;
    source: typeof DETRAINING_SOURCE;
  };
}

type Row = Record<string, unknown>;

async function rows(
  q: PromiseLike<{ data: unknown; error: { message: string; code?: string | null } | null }>,
  what: string,
): Promise<Row[]> {
  return must(await q as { data: Row[] | null; error: { message: string } | null }, what);
}

/**
 * Everything the listening loop reads, as of the athlete's `today`. Every
 * query is owner-scoped. Windows are short on purpose: the last four weeks of
 * load and volume, fourteen days of pain checks.
 */
export async function buildEvidence(db: Db, today: string): Promise<Evidence> {
  const since28 = addDays(today, -28);
  const since14 = addDays(today, -14);
  const c = db.client;
  const me = db.ownerId;

  const [
    gaps,
    load,
    flags,
    dose,
    disruptions,
    episodes,
    pain,
    signals,
    tags,
    phases,
    active,
    wellness,
  ] = await Promise.all([
    rows(c.from("v_training_gaps").select(GAP_COLUMNS).eq("user_id", me), "training gaps"),
    rows(
      c.from("v_weekly_session_load").select(LOAD_COLUMNS).eq("user_id", me)
        .gte("week_start", since28).order("week_start", { ascending: true }),
      "session load",
    ),
    rows(
      c.from("v_strength_fatigue_flags").select(FLAG_COLUMNS).eq("user_id", me)
        .order("latest_performed_at", { ascending: false }).limit(20),
      "fatigue flags",
    ),
    rows(
      c.from("v_weekly_fractional_sets").select(DOSE_COLUMNS).eq("user_id", me)
        .gte("week_start", addDays(today, -7)).eq("below_minimum_dose", true)
        .order("week_start", { ascending: true }).limit(40),
      "fractional sets",
    ),
    rows(
      c.from("v_disruptions").select(DISRUPTION_COLUMNS).eq("user_id", me)
        .or(`ongoing.eq.true,ends_on.gte.${since28}`)
        .order("starts_on", { ascending: false }).limit(20),
      "disruptions",
    ),
    rows(
      c.from("v_symptom_episode_state").select(EPISODE_COLUMNS).eq("user_id", me)
        .eq("is_open", true),
      "open episodes",
    ),
    rows(
      c.from("pain_checks").select(PAIN_COLUMNS).eq("user_id", me)
        .gte("captured_at", `${since14}T00:00:00Z`)
        .order("captured_at", { ascending: false }).limit(30),
      "pain checks",
    ),
    rows(c.from("v_wellbeing_signals").select(SIGNAL_COLUMNS).eq("user_id", me), "wellbeing signals"),
    rows(c.from("v_checkin_tag_counts").select(TAG_COLUMNS).eq("user_id", me), "check-in tags"),
    rows(c.from("v_phase_state").select(PHASE_COLUMNS).eq("user_id", me), "phase state"),
    rows(c.from("v_active_adaptations").select(ACTIVE_COLUMNS).eq("user_id", me), "active adaptations"),
    rows(
      c.from("v_wellness_signals").select(WELLNESS_COLUMNS).eq("user_id", me)
        .order("item", { ascending: true }).order("origin", { ascending: true }),
      "wellness signals",
    ),
  ]);

  const items: EvidenceItem[] = [];
  const notEvaluable: string[] = [];

  const g = gaps[0];
  if (g) {
    for (const side of ["strength", "running"] as const) {
      const last = side === "strength" ? g.last_lift_on : g.last_run_on;
      if (side === "running" && g.running_withheld === true) {
        notEvaluable.push(
          "Running gap: not evaluable. A run newer than any you may read comes from a data " +
            "source the athlete's data-origin policy keeps from the model; it is not a gap.",
        );
        continue;
      }
      if (last === null || last === undefined) {
        notEvaluable.push(`No ${side === "strength" ? "finished lift" : "run"} on record: no ${side} gap to read.`);
        continue;
      }
      const band = (side === "strength" ? g.strength_band : g.running_band) as Band;
      items.push({
        source: "v_training_gaps",
        side,
        last_on: last,
        days_since: side === "strength" ? g.days_since_lift : g.days_since_run,
        band,
        reference: DETRAINING_REFERENCE[side][band],
        rule: "detraining",
      });
    }
    items.push({ source: "v_training_gaps", logged_gap: g.logged_gap });
  } else {
    notEvaluable.push("Nothing logged on either side yet: no gaps or load to read.");
  }

  for (const w of load) items.push({ source: "v_weekly_session_load", ...w });
  if (load.length > 0 && load.every((w) => (w.rated_sessions as number) === 0)) {
    notEvaluable.push(
      "No session in the last four weeks was rated: session load is unknown (not low).",
    );
  }
  // Endurance load is model-eligible activities only (data_origin_policy).
  // What was withheld is counted, never summed: the totals above are partial.
  const withheld = load.reduce((n, w) => n + (Number(w.withheld_sessions) || 0), 0);
  if (withheld > 0) {
    notEvaluable.push(
      `${withheld} endurance session(s) in these weeks come from a data source the ` +
        "athlete's data-origin policy keeps from the model: they are counted in " +
        "withheld_sessions and left out of the load and duration totals, which are " +
        "therefore partial, not low.",
    );
  }
  // A fatigue flag applies the catalogue rule strength.fatigue_flags (#155,
  // #184): the item names it, so the rule's evidence is read below with the
  // other cited rules and frozen with any proposal that keeps the item. Set
  // after the row, so nothing the view returns can rename the rule.
  for (const f of flags) {
    items.push({ source: "v_strength_fatigue_flags", side: "strength", ...f, rule: FATIGUE_FLAG_RULE });
  }
  for (const m of dose) items.push({ source: "v_weekly_fractional_sets", side: "strength", ...m });
  for (const d of disruptions) items.push({ source: "v_disruptions", ...d });
  for (const e of episodes) items.push({ source: "v_symptom_episode_state", ...e });
  for (const p of pain) items.push({ source: "pain_checks", ...p });
  for (const s of signals) items.push({ source: "v_wellbeing_signals", ...s });
  if (signals.length > 0 && signals.every((s) => s.evaluable !== true)) {
    notEvaluable.push(
      "Check-in energy is not evaluable against a baseline yet (needs 6 weeks, 3 recent " +
        "and 14 baseline answers in a bucket). Missing answers are not read as fine.",
    );
  }
  for (const t of tags) items.push({ source: "v_checkin_tag_counts", ...t });
  for (const p of phases) items.push({ source: "v_phase_state", ...p });
  for (const a of active) items.push({ source: "v_active_adaptations", ...a });

  // Resting HR, HRV and sleep (v_wellness_signals, TP-4): each its own item,
  // never combined into a score. Only origins cleared for the model reach it
  // (data_origin_policy); the rest are counted, never described.
  const shownWellness = wellness.filter((w) => w.model_eligible === true);
  for (const w of shownWellness) {
    // The row's own `source` is the device's ("garmin"); the evidence item's
    // `source` names the view, as every other item's does.
    const { model_eligible: _eligible, source: device, ...item } = w;
    items.push({ source: "v_wellness_signals", ...item, recorded_by: device });
  }
  const withheldWellness = wellness.length - shownWellness.length;
  if (withheldWellness > 0) {
    notEvaluable.push(
      `${withheldWellness} wellness signal(s) (resting HR, HRV or sleep) come from a data source ` +
        "the athlete's data-origin policy keeps from the model: withheld, not normal and not missing.",
    );
  }
  notEvaluable.push(...wellnessFlag(shownWellness, signals, items));

  const cited = items.map((i) => i.rule).filter((r): r is string => typeof r === "string");
  return {
    as_of: today,
    items,
    not_evaluable: notEvaluable,
    rule_evidence: await readRuleEvidence(db, cited),
    reference: { detraining: DETRAINING_REFERENCE, source: DETRAINING_SOURCE },
  };
}

/**
 * The adaptive spec's section 9 flag, over what the model may read: a 7-day
 * resting-HR or HRV mean beyond 0.5 x the athlete's own SD (v_wellness_signals
 * `position` outside the band, which already needs 6 weeks of history) AND a
 * worse subjective signal (a check-in energy bucket `lower`) produce a
 * suggestion. A flag to raise, never a gate and never a score: the signals stay
 * separate items, and the flag only names which ones moved. Pushes the flag
 * item when both halves hold; returns what could not be evaluated.
 */
export function wellnessFlag(wellness: Row[], energy: Row[], items: EvidenceItem[]): string[] {
  const objective = wellness.filter((w) => w.item === "resting_hr_bpm" || w.item === "hrv_overnight_ms");
  const judged = objective.filter((w) => w.evaluable === true);
  if (judged.length === 0) {
    return [
      objective.length === 0
        ? "Resting-HR / HRV flag: not evaluable. No resting HR or HRV the model may read has been synced."
        : "Resting-HR / HRV flag: not evaluable yet. It needs 6 weeks of history, 3 of the last 7 " +
          "nights and 14 of the 28 before. Missing nights are not read as normal.",
    ];
  }
  const moved = judged.filter((w) => w.position === "above" || w.position === "below");
  if (moved.length === 0) return [];
  const lower = energy.filter((s) => s.lower === true);
  if (lower.length > 0) {
    items.push({
      source: "v_wellness_signals",
      flag: "wellness_and_energy",
      objective: moved.map((w) => ({
        item: w.item,
        position: w.position,
        recent_mean: w.recent_mean,
        recent_n: w.recent_n,
        band_low: w.band_low,
        band_high: w.band_high,
        baseline_n: w.baseline_n,
      })),
      subjective: lower.map((s) => s.item),
      note: "Adaptive spec section 9: a suggestion to raise with the athlete, never a gate. " +
        "Each signal moved on its own; nothing here is a combined score.",
    });
    return [];
  }
  if (!energy.some((s) => s.evaluable === true)) {
    return [
      `Resting-HR / HRV flag: ${moved.map((w) => `${w.item} is ${w.position} its band`).join(", ")}, ` +
        "but check-in energy is not evaluable, so the flag's subjective half cannot be judged.",
    ];
  }
  return [];
}

/** Bytes of the evidence as stored (the column allows 32 KiB). */
export const EVIDENCE_MAX_BYTES = 28_000;
/** Items in a stored snapshot (the column allows 1 to 60). */
export const EVIDENCE_MAX_ITEMS = 60;

/**
 * Context, not a citation: the log's overall gap label, and a load week whose
 * every session was withheld by the data-origin policy (it says data exists,
 * not what it was, so nothing can rest on it).
 */
export function isSummaryItem(i: EvidenceItem): boolean {
  if (i.source === "v_training_gaps") return i.side === undefined;
  if (i.source === "v_weekly_session_load") return Number(i.sessions ?? 0) === 0;
  return false;
}

/**
 * The evidence as frozen on a proposal: `pinned` items first (what the
 * proposal cites directly, such as its disruption), then items relevant to its
 * side, the reference dropped (it is static text), and trimmed to fit the
 * column's byte and item limits. Pinned items are never trimmed. A trimmed
 * snapshot says so.
 */
export function freezeEvidence(
  ev: Evidence,
  modality: AdaptationModality,
  pinned: EvidenceItem[] = [],
): Record<string, unknown> {
  const side = (i: EvidenceItem): boolean => {
    if (modality === "both") return true;
    // An episode's `side` is body laterality (left, right, bilateral), not a
    // training side: an open injury is evidence for either modality.
    if (i.source === "v_symptom_episode_state") return true;
    const s = i.side ?? i.modality ?? i.track;
    // Cross-training ('other') is load on both sides; a 'both' row is too.
    return s === undefined || s === modality || s === "other" || s === "both";
  };
  const ordered = [...pinned, ...ev.items.filter(side)];
  // The rules the kept items cite, with the evidence they carried today.
  const citedBy = (items: EvidenceItem[]) =>
    (ev.rule_evidence ?? []).filter((r) => items.some((i) => i.rule === r.rule));
  const out: Record<string, unknown> = {
    as_of: ev.as_of,
    items: ordered,
    not_evaluable: ev.not_evaluable,
    frozen: true,
  };
  const rules = citedBy(ordered);
  if (rules.length > 0) out.rule_evidence = rules;
  const size = () => new TextEncoder().encode(JSON.stringify(out)).byteLength;
  let trimmed = 0;
  while (
    (size() > EVIDENCE_MAX_BYTES || ordered.length > EVIDENCE_MAX_ITEMS) &&
    ordered.length > Math.max(1, pinned.length)
  ) {
    ordered.pop();
    trimmed++;
  }
  if (trimmed > 0) {
    out.trimmed_items = trimmed;
    // A rule only its trimmed items cited is no longer cited (smaller, so the
    // snapshot still fits).
    const kept = citedBy(ordered);
    if (kept.length > 0) out.rule_evidence = kept;
    else delete out.rule_evidence;
  }
  return out;
}
