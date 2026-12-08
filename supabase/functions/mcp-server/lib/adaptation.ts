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
// THE SEAM (ST-97). The guardrails engine is built in parallel. It plugs in as
// a GuardrailEngine; until then `pendingEngine` answers not_evaluated, the
// proposal is stored with that status, and the coach is told plainly that no
// rule has checked it. The detraining table below is the spec's text, served
// as a labelled REFERENCE so the coach can cite it; it decides nothing and is
// replaced by the engine's catalogue when that lands.

import type { Db } from "./db.ts";
import { must } from "./db.ts";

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

// TODO(ST-97 follow-up: adapt checkAdaptation onto the #65 verdict shape):
// PR #65's guardrails engine has landed with its own verdict shape. Until a
// follow-up maps `checkAdaptation` onto it, this stub stays the default and
// stamps `not_evaluated`. Do not wire the new engine in without that mapping.
export const pendingEngine: GuardrailEngine = {
  checkAdaptation(): Promise<GuardrailVerdict> {
    return Promise.resolve({
      status: "not_evaluated",
      engine: null,
      rules: [],
      note:
        "The guardrails engine (ST-97) has not landed; no rule has checked this " +
        "proposal. The athlete's confirmation is the only check.",
    });
  },
};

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
  "today, last_lift_on, days_since_lift, strength_band, last_run_on, days_since_run, running_band, logged_gap";
const LOAD_COLUMNS =
  "week_start, modality, sessions, rated_sessions, load_au, duration_min, over_4h_sessions";
const ENDURANCE_COLUMNS =
  "week_start, activities, runs, moving_s, distance_m, ascent_m, descent_m, longest_moving_s, longest_distance_m";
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
const PHASE_COLUMNS =
  "track, phase_id, phase_name, phase_kind, phase_started_on, current_ends_on, days_in_phase";
const ACTIVE_COLUMNS =
  "adaptation_id, kind, modality, exercise_id, starts_on, ends_on, change, in_effect";

export type EvidenceItem = { source: string } & Record<string, unknown>;

export interface Evidence {
  as_of: string;
  items: EvidenceItem[];
  /** What could not be read or evaluated, and why. Never silently empty. */
  not_evaluable: string[];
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

/** A read that may fail without failing the rest (endurance only). */
async function settled(
  p: Promise<Row[]>,
): Promise<{ ok: true; rows: Row[] } | { ok: false; error: string }> {
  try {
    return { ok: true, rows: await p };
  } catch (e) {
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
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
    endurance,
    flags,
    dose,
    disruptions,
    episodes,
    pain,
    signals,
    tags,
    phases,
    active,
  ] = await Promise.all([
    rows(c.from("v_training_gaps").select(GAP_COLUMNS).eq("user_id", me), "training gaps"),
    rows(
      c.from("v_weekly_session_load").select(LOAD_COLUMNS).eq("user_id", me)
        .gte("week_start", since28).order("week_start", { ascending: true }),
      "session load",
    ),
    // The endurance half may never become a dependency of the strength half:
    // a failed endurance read is reported as unavailable, never as an empty
    // log, and the strength evidence still stands.
    settled(rows(
      c.from("v_weekly_endurance").select(ENDURANCE_COLUMNS).eq("user_id", me)
        .gte("week_start", since28).order("week_start", { ascending: true }),
      "endurance volume",
    )),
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
  ]);

  const items: EvidenceItem[] = [];
  const notEvaluable: string[] = [];

  const g = gaps[0];
  if (g) {
    for (const side of ["strength", "running"] as const) {
      const last = side === "strength" ? g.last_lift_on : g.last_run_on;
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
  if (endurance.ok) {
    // On-foot volume (run, trail, treadmill, track, walk, hike), not runs alone;
    // `runs` counts the runs. Cycling and other cross-training are not in it.
    for (const w of endurance.rows) {
      items.push({ source: "v_weekly_endurance", side: "running", scope: "on_foot", ...w });
    }
  } else {
    notEvaluable.push(
      `Weekly endurance volume could not be read (${endurance.error}): unavailable, not zero. ` +
        "Strength evidence is unaffected.",
    );
  }
  for (const f of flags) items.push({ source: "v_strength_fatigue_flags", side: "strength", ...f });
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

  notEvaluable.push(
    "Resting-HR / HRV flag: not evaluated yet. wellness_daily holds resting HR and HRV, " +
      "but the flag over it is not built; the spec's flag also needs a worse subjective " +
      "signal and 6 weeks of data.",
  );

  return {
    as_of: today,
    items,
    not_evaluable: notEvaluable,
    reference: { detraining: DETRAINING_REFERENCE, source: DETRAINING_SOURCE },
  };
}

/** Bytes of the evidence as stored (the column allows 32 KiB). */
export const EVIDENCE_MAX_BYTES = 28_000;
/** Items in a stored snapshot (the column allows 1 to 60). */
export const EVIDENCE_MAX_ITEMS = 60;

/** A row-free summary (the log's overall gap label): context, not a citation. */
export function isSummaryItem(i: EvidenceItem): boolean {
  return i.source === "v_training_gaps" && i.side === undefined;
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
    const s = i.side ?? i.modality ?? i.track;
    // Cross-training ('other') is load on both sides; a 'both' row is too.
    return s === undefined || s === modality || s === "other" || s === "both";
  };
  const ordered = [...pinned, ...ev.items.filter(side)];
  const out: Record<string, unknown> = {
    as_of: ev.as_of,
    items: ordered,
    not_evaluable: ev.not_evaluable,
    frozen: true,
  };
  const size = () => new TextEncoder().encode(JSON.stringify(out)).byteLength;
  let trimmed = 0;
  while (
    (size() > EVIDENCE_MAX_BYTES || ordered.length > EVIDENCE_MAX_ITEMS) &&
    ordered.length > Math.max(1, pinned.length)
  ) {
    ordered.pop();
    trimmed++;
  }
  if (trimmed > 0) out.trimmed_items = trimmed;
  return out;
}
