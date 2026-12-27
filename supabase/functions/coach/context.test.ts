import {
  assert,
  assertEquals,
  assertStringIncludes,
} from "jsr:@std/assert@1";
import {
  boundContext,
  buildCoachContext,
  buildCoachContextWithin,
  CONTEXT_CHAR_LIMIT,
  formatLoad,
  formatSafety,
  formatStandingFacts,
  formatSummary,
  formatTrainingState,
  formatTrendsLine,
  HIDDEN_EXERCISE,
  parseSafety,
  type SafetyField,
  type TrendDigest,
  weekDates,
} from "./context.ts";
import { stateDocSha256, TRAINING_STATE_FIELDS, type TrainingState } from "../mcp-server/lib/trainingState.ts";
import { stripLegacyContext } from "./lib/legacyContext.ts";

const ME = "00000000-0000-4000-8000-0000000000a1";
const THEM = "00000000-0000-4000-8000-0000000000b2";
// 2026-12-09 is a Wednesday; 10:00 UTC is still the 9th in Los Angeles.
const NOW = new Date("2026-12-09T10:00:00Z");

type Row = Record<string, unknown>;
interface Recorded {
  table: string;
  eqs: [string, unknown][];
  ins: [string, unknown[]][];
}

/**
 * coach_safety's answer for one user (TP-12), tagged so a read for the wrong
 * user shows up as THEIRS in the block. ME opted in to the general items and
 * said yes to one; the sensitive items are not shared.
 */
function safetyFor(user: string): SafetyField {
  const tag = user === ME ? "MINE" : "THEIRS";
  return {
    safety_version: 1,
    blocks_running: false,
    blocks_training: false,
    verdicts: [{ rule: "pain.other", tag: "CONVENTION", outcome: "warn", reason: `${tag} running pain 4/10 near the rule.` }],
    open_episodes: [{ body_region: `${tag} knee`, side: "left", opened_on: "2026-11-20", worst_nrs_14d: 4, pain_checks_14d: 3, next_morning: "worse" }],
    screening: {
      general: {
        status: "answered",
        asked_on: "2026-12-01",
        screen_positive: true,
        referral_acknowledged: false,
        items: [
          { item: "unintended_weight_loss", label: `${tag} unintended weight loss`, answer: "yes" },
          { item: "recurrent_illness", label: "recurrent illness", answer: "no" },
          { item: "bone_stress_injury_ever", label: "a past bone stress injury", answer: "not_answered" },
          { item: "persistent_fatigue", label: "fatigue or a drop in performance that rest has not fixed", answer: "no" },
        ],
      },
      sensitive: { status: "not_shared" },
    },
  };
}

/**
 * A PostgREST-shaped fake that APPLIES the filters it is given, so a query
 * that forgets `user_id` really does return the other user's rows, and
 * records every query so the test can prove each one was scoped.
 */
function fakeDb(
  tables: Record<string, Row[]>,
  opts: {
    failTables?: string[];
    tz?: string;
    failRpcs?: string[];
    safety?: (user: string) => unknown;
    states?: Record<string, unknown>;
  } = {},
) {
  const queries: Recorded[] = [];
  const rpcs: { fn: string; args: Row }[] = [];
  const db = {
    from(table: string) {
      const rec: Recorded = { table, eqs: [], ins: [] };
      queries.push(rec);
      const preds: ((r: Row) => boolean)[] = [];
      let limit = Infinity;
      let single = false;
      const q = {
        select: () => q,
        order: () => q,
        or: () => q,
        eq(col: string, v: unknown) {
          rec.eqs.push([col, v]);
          preds.push((r) => r[col] === v);
          return q;
        },
        is(col: string, v: unknown) {
          preds.push((r) => (r[col] ?? null) === v);
          return q;
        },
        not(col: string, _op: string, _v: unknown) {
          preds.push((r) => (r[col] ?? null) !== null);
          return q;
        },
        in(col: string, vs: unknown[]) {
          rec.ins.push([col, vs]);
          preds.push((r) => vs.includes(r[col]));
          return q;
        },
        gte(col: string, v: string) {
          preds.push((r) => String(r[col]) >= v);
          return q;
        },
        lte(col: string, v: string) {
          preds.push((r) => String(r[col]) <= v);
          return q;
        },
        limit(n: number) {
          limit = n;
          return q;
        },
        maybeSingle() {
          single = true;
          return q;
        },
        then(
          ok: (v: { data: unknown; error: { message: string } | null }) => unknown,
          bad?: (e: unknown) => unknown,
        ) {
          if (opts.failTables?.includes(table)) {
            return Promise.resolve({ data: null, error: { message: `${table} down` } }).then(ok, bad);
          }
          const out = (tables[table] ?? []).filter((r) => preds.every((p) => p(r))).slice(0, limit);
          return Promise.resolve({
            data: single ? (out[0] ?? null) : out,
            error: null,
          }).then(ok, bad);
        },
      };
      return q;
    },
    rpc(fn: string, args: Row) {
      rpcs.push({ fn, args });
      if (opts.failRpcs?.includes(fn)) return Promise.resolve({ data: null, error: { message: `${fn} down` } });
      if (fn === "coach_safety") {
        return Promise.resolve({ data: (opts.safety ?? safetyFor)(String(args.p_user)), error: null });
      }
      // coach_state answers for the user it is ASKED about, so a call that
      // named anyone but the caller would put their document in the block.
      if (fn === "coach_state") {
        const states = opts.states ?? STATES;
        return Promise.resolve({ data: states[String(args.p_user)] ?? null, error: null });
      }
      return Promise.resolve({ data: opts.tz ?? "America/Los_Angeles", error: null });
    },
  };
  // deno-lint-ignore no-explicit-any
  return { db: db as any, queries, rpcs };
}

/**
 * A coach_state document per user (TP-8). ME's names one of their own lifts
 * and, as a row written before the visibility fix could, THEM's private lift,
 * which the block must drop wherever it appears.
 */
function stateFor(tag: string, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    state_version: 1,
    as_of: "2026-12-09",
    tz: "America/Los_Angeles",
    season: { plan_id: `plan-${tag}`, lead: "strength", goals: [{ kind: "strength_test", priority: "A" }], phases: [] },
    goal_lens: { goal: { kind: "strength_test", from: "season" }, lens: "strength" },
    safety: { blocks_running: false, blocks_training: false, refer: false, verdicts: [{ rule: "pain.other", outcome: "warn", reason: "STATE VERDICT" }], open_episodes: [], screening: "not_carried" },
    load_week: { week_start: "2026-12-07", by_modality: {}, sessions: 2, rated: 1, estimated: 1, withheld: 0, usual: "hidden_low_coverage" },
    load_trend: "unknown",
    run: { runs: 0, withheld_runs: 0, moving_min: 0, km: 0 },
    run_domains_7d: { runs: 0, withheld_runs: 0 },
    anchors: { aet_hr: "unknown", critical_speed: "unknown", lthr: "unknown", critical_power: "unknown" },
    legs: "none_this_week",
    strength: {
      lifts: [
        { exercise_id: "barbell-squat", lift: `${tag} Barbell Squat`, slot: 1, status: "steady" },
        { exercise_id: "their-secret-lift", lift: "THEIRS Secret Lift", pinned: true },
      ],
      benchmarks: [],
    },
    flags: [{ exercise_id: "their-secret-lift", lift: "THEIRS Secret Lift", flag: "e1rm_down", latest_on: "2026-12-01" }],
    gates: [],
    // #206: a standing Not yet to moving on, as jsonb orders its keys.
    not_yet: [{ on: "2026-12-06", track: "strength", phase_id: `phase-${tag}` }],
    feel_14d: { energy: {}, tags: {}, wellness: {}, wellness_withheld: 0 },
    // #205: coach_fuel, whole, as jsonb orders its keys: a withheld run, a
    // blank, and an active gut-training target.
    fuel: {
      long_runs: [
        { on: "2026-12-06", carbs_g: 111, g_per_h: "withheld", gut_0_3: 0 },
        { on: "2026-11-29", carbs_g: "not_reported", g_per_h: "not_reported", gut_0_3: 1 },
      ],
      gut_training: {
        actions: [
          { id: "gut_training.next", move: "up", default: true, bounded_by: ["fuel.gut_training", "ultra.fuelling"], target_g_per_h: 54.5 },
          { id: "gut_training.hold", move: "hold", bounded_by: ["fuel.gut_training"], target_g_per_h: 44.5 },
        ],
        race_km: 50, race_on: "2027-01-08", median_n: 3, ceiling_from: "ultra.fuelling", days_to_race: 30,
        from_g_per_h: 44.5, last_gut_0_3: 0, ceiling_g_per_h: 90,
      },
    },
    gaps: { lifting: { last_on: "2026-12-07", days: 2, band: "0-7" }, running: "unknown" },
    adaptations: [{ id: "pr-x", kind: "load_adjustment", modality: "strength", exercise_id: "their-secret-lift", status: "pending" }],
    // #188: the last outcomes as stored; the newest names THEM's private lift
    // inside its measures and is dropped whole.
    outcomes: [
      { proposal_id: `oc-${tag}-3`, kind: "deload", modality: "strength", evaluated_on: "2026-12-08",
        measures: { e1rm: [{ exercise_id: "their-secret-lift", before_best_kg: 50, vs_band: "inside" }] } },
      { proposal_id: `oc-${tag}-2`, kind: "deload", modality: "strength", evaluated_on: "2026-12-01",
        measures: { lifting_sessions: { before: 8, during: 2, after: 3 },
                    e1rm: [{ exercise_id: "barbell-squat", before_best_kg: 140, before_sessions: 4, after_best_kg: 141.5,
                             after_sessions: 2, band_kg: [133, 147], vs_band: "inside" }],
                    feel: { energy_morning: { before: { mean: 3.2, n: 9 }, during: { mean: 3.5, n: 2 }, after: { mean: null, n: 0 } } } } },
      { proposal_id: `oc-${tag}-1`, kind: "illness_swap", modality: "strength", evaluated_on: "2026-11-20",
        measures: { lifting_sessions: { before: 9, during: 0, after: 2 }, feel: {} } },
    ],
    allowed_today: {
      strength: {
        step_kg: 2.5,
        lifts: [
          { exercise_id: "barbell-squat", body: "lower", from_load_kg: 120, actions: [{ id: "barbell-squat.next", move: "add", load_kg: [122.5, 125], default: true, bounded_by: ["progression.add"] }] },
          { exercise_id: "their-secret-lift", body: "upper", from_load_kg: 50, actions: [{ id: "their-secret-lift.next", move: "hold", load_kg: [50, 50] }] },
        ],
        held: [],
        not_evaluable: [{ exercise_id: "their-secret-lift", lift: "THEIRS Secret Lift", rule: "progression.unrated" }],
      },
      running: { actions: [{ id: "long_run", max_km: 12, max_min: 80, default: true, bounded_by: ["spike_cap"] }], held: [] },
    },
    evidence: [{ id: "progression.add", tag: "CONVENTION", source: "s", population: "p", risk: "fitness" }],
    running_plan: "none",
    unknown: ["planned_runs"],
    truncated: [],
    ...extra,
  };
}
const STATES: Record<string, unknown> = { [ME]: stateFor("MINE"), [THEM]: stateFor("THEIRS") };

/** A full account for ME plus a decoy account for THEM in every table. */
function world(): Record<string, Row[]> {
  const both = (row: (u: string, tag: string) => Row) => [row(ME, "MINE"), row(THEM, "THEIRS")];
  return {
    coach_memory: both((u, t) => ({ id: `m-${t}`, user_id: u, kind: "injury", fact: `${t} left shoulder clicks`, updated_at: "2026-12-01" })),
    athlete_constraints: both((u, t) => ({ user_id: u, kind: "equipment", days: null, window_start: null, window_end: null, equipment: [`${t} dumbbells`], starts_on: null, ends_on: null, note: null, ended_at: null, created_at: "2026-11-01" })),
    v_injury_state: both((u, t) => ({ episode_id: `e-${t}`, user_id: u, body_region: `${t} knee`, side: "left", state: "active", opened_on: "2026-11-20", last_reported_on: "2026-12-05", closed_on: null })),
    v_symptom_episode_state: both((u, t) => ({ episode_id: `e-${t}`, user_id: u, consecutive_weeks: 3, persistent: true, latest_is_substantial: true, is_open: true })),
    training_plans: both((u, t) => ({ id: `plan-${t}`, user_id: u, objective: `${t} squat 200`, starts_on: "2026-11-01", ends_on: "2027-03-01", lead: "strength", goals: [{ kind: "strength_test", priority: "A", label: `${t} squat test` }], confirmed_at: "2026-11-01", superseded_at: null })),
    plan_phases: both((u, t) => ({ id: `ph-${t}`, user_id: u, plan_id: `plan-${t}`, position: 1, name: `${t} Accumulation`, kind: "accumulation", modality: "strength", starts_on: "2026-11-01", ends_on: "2026-12-31", focus: "volume", progression: "add 2.5 kg" })),
    v_phase_state: both((u, t) => ({ user_id: u, plan_id: `plan-${t}`, track: "strength", phase_id: `ph-${t}`, phase_name: `${t} Accumulation`, phase_kind: "accumulation", phase_started_on: "2026-11-02", current_ends_on: "2026-12-31", days_in_phase: 37 })),
    events: both((u, t) => ({ id: `ev-${t}`, user_id: u, kind: "strength_test", name: `${t} meet`, event_on: "2027-02-20", priority: "A", discarded_at: null })),
    v_weekly_summary: both((u) => ({ user_id: u, week_start: "2026-12-07", sessions: 2, working_sets: 31, planned_days: 4, planned_days_done: 2 })),
    v_trend_digest: both((u) => ({ user_id: u, bw_latest_kg: 80, bw_7d_mean_kg: 80.2, bw_7d_n: 3, bw_28d_mean_kg: 80.5, bw_28d_n: 9, bw_28d_slope_kg_per_week: -0.2, energy_14d_mean: 3.4, energy_14d_n: 5, lifts: [] })),
    coach_observations: both((u, t) => ({ id: `o-${t}`, user_id: u, topic: "squat", observation: `${t} depth drifting`, check_back_on: null, status: "open" })),
    programs: both((u, t) => ({ id: `prog-${t}`, user_id: u, confirmed_at: "2026-11-01", discarded_at: null })),
    v_plan_workouts: [
      { id: "w-today", user_id: ME, program_id: "prog-MINE", day_index: 0, label: "Lower A", notes: null, plan_note: null, scheduled_date: "2026-12-09", skipped_at: null, exercise_count: 2 },
      { id: "w-fri", user_id: ME, program_id: "prog-MINE", day_index: 1, label: "Upper A", notes: null, plan_note: null, scheduled_date: "2026-12-11", skipped_at: null, exercise_count: 1 },
      { id: "w-mon", user_id: ME, program_id: "prog-MINE", day_index: 2, label: "Draft day", notes: null, plan_note: null, scheduled_date: "2026-12-07", skipped_at: null, exercise_count: 0 },
      { id: "w-theirs", user_id: THEM, program_id: "prog-THEIRS", day_index: 0, label: "THEIRS day", notes: null, plan_note: null, scheduled_date: "2026-12-09", skipped_at: null, exercise_count: 1 },
    ],
    v_resolved_prescriptions: [
      { user_id: ME, planned_workout_id: "w-today", exercise_id: "barbell-squat", exercise_name: "Barbell Squat", position: 0, sets: 3, reps_min: 5, reps_max: 5, load_kg: 120, load_pct_tm: null, resolved_load_kg: 120, set_type: "working", superset_group: null, role: null, notes: null, load_entry: "total", entered_load: 120, entered_unit: "kg" },
      { user_id: ME, planned_workout_id: "w-today", exercise_id: "romanian-deadlift", exercise_name: "Romanian Deadlift", position: 1, sets: 3, reps_min: 8, reps_max: 10, load_kg: 90, load_pct_tm: null, resolved_load_kg: 90, set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null },
      { user_id: ME, planned_workout_id: "w-fri", exercise_id: "bench-press", exercise_name: "Bench Press", position: 0, sets: 4, reps_min: 6, reps_max: 6, load_kg: 95, load_pct_tm: null, resolved_load_kg: 95, set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null },
      { user_id: THEM, planned_workout_id: "w-theirs", exercise_name: "THEIRS lift", position: 0, sets: 1, reps_min: 1, reps_max: 1, load_kg: 1, load_pct_tm: null, resolved_load_kg: 1, set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null },
    ],
    sessions: [
      { id: "s-open-mine", user_id: ME, planned_workout_id: "w-today", started_at: "2026-12-09T09:30:00Z", ended_at: null, discarded_at: null },
      { id: "s-open-theirs", user_id: THEM, planned_workout_id: "w-theirs", started_at: "2026-12-09T09:59:00Z", ended_at: null, discarded_at: null },
    ],
    exercises: [
      { id: "barbell-squat", source: "free-exercise-db", name: "Barbell Squat" },
      { id: "romanian-deadlift", source: "curated", name: "Romanian Deadlift" },
      { id: "bench-press", source: "free-exercise-db", name: "Bench Press" },
      { id: "my-sled-push", source: "custom", name: "My Sled Push" },
      { id: "their-secret-lift", source: "custom", name: "THEIRS Secret Lift" },
    ],
    exercise_owners: [
      { exercise_id: "my-sled-push", user_id: ME },
      { exercise_id: "their-secret-lift", user_id: THEM },
    ],
    v_active_adaptations: [
      { adaptation_id: "ad-MINE", user_id: ME, kind: "deload", modality: "strength", exercise_id: null, starts_on: "2026-12-07", ends_on: "2026-12-13", in_effect: true },
      { adaptation_id: "ad-THEIRS", user_id: THEM, kind: "deload", modality: "both", exercise_id: null, starts_on: "2026-12-07", ends_on: "2026-12-13", in_effect: true },
    ],
    v_adaptation_proposals: [
      { proposal_id: "pr-MINE", user_id: ME, kind: "load_adjustment", modality: "strength", exercise_id: "barbell-squat", starts_on: "2026-12-10", ends_on: "2026-12-16", stale: false },
      { proposal_id: "pr-THEIRS", user_id: THEM, kind: "illness_swap", modality: "running", exercise_id: "their-secret-lift", starts_on: "2026-12-10", ends_on: "2026-12-16", stale: false },
    ],
    v_live_sets: [
      { user_id: ME, session_id: "s-open-mine", exercise_id: "barbell-squat", load_kg: 120, reps: 5, set_type: "working", duration_seconds: null, load_entry: "total", entered_load: 120, entered_unit: "kg", performed_at: "2026-12-09T09:40:00Z" },
    ],
  };
}

Deno.test("context: every read is scoped to the caller; another user's rows never appear", async () => {
  const { db, queries, rpcs } = fakeDb(world());
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.failures, []);
  assert(!built.text.includes("THEIRS"), built.text);
  assert(queries.length > 10);
  for (const q of queries) {
    // The shared library has no owner column; its one read takes custom ids
    // only, and ownership is then checked against exercise_owners for ME.
    if (q.table === "exercises") {
      // Either the custom-ids visibility read, or a names read of ids that
      // visibility already cleared: never another account's private row.
      const custom = q.eqs.some(([col, v]) => col === "source" && v === "custom");
      const cleared = q.ins.some(([col, vs]) => col === "id" && vs.length <= 12 && !vs.includes("their-secret-lift"));
      assert(custom || cleared, "exercises read beyond custom ids or cleared ids");
      continue;
    }
    assert(
      q.eqs.some(([col, v]) => col === "user_id" && v === ME),
      `${q.table} was read without user_id = caller`,
    );
  }
  assertEquals(rpcs, [
    { fn: "app_tz", args: { p_user_id: ME } },
    { fn: "coach_state", args: { p_user: ME } },
    { fn: "coach_safety", args: { p_user: ME } },
  ]);
});

Deno.test("TP-8 context: the training state renders every field in the spec's order, beside the prose", async () => {
  const { db } = fakeDb(world());
  const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(failures, []);
  const block = text.slice(text.indexOf("TRAINING STATE (coach_state v1, as of 2026-12-09 America/Los_Angeles)"));
  assert(block.length > 0 && text.indexOf("TRAINING STATE") > text.indexOf("ADAPTATIONS"), "after the prose");
  assert(text.indexOf("TRAINING STATE") < text.indexOf("THIS WEEK"), "ahead of the week lines a cut takes first");
  assertStringIncludes(block, "choose among allowed_today");
  const fields = block.split("\n").slice(1).map((l) => l.split(":")[0]).filter((f) => /^[a-z_0-9]+$/.test(f));
  assertEquals(fields.slice(0, TRAINING_STATE_FIELDS.length), [...TRAINING_STATE_FIELDS]);
  assertStringIncludes(block, `allowed_today: {"strength":{"step_kg":2.5,"lifts":[{"exercise_id":"barbell-squat"`);
  assertStringIncludes(block, '"load_kg":[122.5,125]');
  assert(!block.includes('fuel: "unknown"'), "#205: fuel is built");
  // #206: the standing Not yet sits on the line after the gates.
  assertStringIncludes(block, 'gates: []\nnot_yet: [{"on":"2026-12-06","track":"strength","phase_id":"phase-MINE"}]\n');
  // The prose sections are all still there.
  assertStringIncludes(text, "SCHEDULED TODAY: Lower A");
  assertStringIncludes(text, "RECENT TRAINING");
});

Deno.test("TP-8 context: another account's private lift is dropped from the state wherever it is named", async () => {
  const { db } = fakeDb(world());
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assert(!text.includes("their-secret-lift"), "the slug is a name: never in the block");
  assert(!text.includes("THEIRS"), "nor its name");
  assertStringIncludes(text, '"lift":"MINE Barbell Squat"');
  assertStringIncludes(text, 'flags: []');
  assertStringIncludes(text, `adaptations: [{"id":"pr-x","kind":"load_adjustment","modality":"strength","status":"pending"}]`);
  assert(!text.includes("oc-MINE-3"), "an outcome naming it is dropped whole, never edited");
});

Deno.test("#188 context: the last outcomes are one compact line, as stored, in the spec's place", async () => {
  const { db } = fakeDb(world());
  const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(failures, []);
  const block = text.slice(text.indexOf("TRAINING STATE"));
  const lines = block.split("\n").filter((l) => l.startsWith("outcomes: "));
  assertEquals(lines.length, 1, "one line");
  const visible = (STATES[ME] as { outcomes: unknown[] }).outcomes.slice(1);
  assertEquals(lines[0], `outcomes: ${JSON.stringify(visible)}`, "compact JSON of the frozen rows, numbers untouched");
  assertStringIncludes(lines[0], '"energy_morning":{"before":{"mean":3.2,"n":9}');
  assert(block.indexOf("adaptations: ") < block.indexOf("outcomes: ") &&
    block.indexOf("outcomes: ") < block.indexOf("allowed_today: "), "after adaptations, before allowed_today");
  // 'none' renders as the document says it.
  const { db: noneDb } = fakeDb(world(), { states: { [ME]: stateFor("MINE", { outcomes: "none" }) } });
  const none = await buildCoachContext({ db: noneDb, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(none.text, '\noutcomes: "none"\n');
});

Deno.test("#205 context: fuel is one compact line of coach_fuel, between feel and gaps, and the reading says how to take it", async () => {
  const { db } = fakeDb(world());
  const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(failures, []);
  const block = text.slice(text.indexOf("TRAINING STATE"));
  const lines = block.split("\n").filter((l) => l.startsWith("fuel: "));
  assertEquals(lines.length, 1, "one line");
  const fuel = (STATES[ME] as { fuel: unknown }).fuel;
  assertEquals(lines[0], `fuel: ${JSON.stringify(fuel)}`, "compact JSON, withheld and not_reported as SQL said them");
  assertStringIncludes(lines[0], '"g_per_h":"withheld"');
  assertStringIncludes(lines[0], '{"id":"gut_training.next","move":"up","default":true,');
  assert(block.indexOf("\nfeel_14d: ") < block.indexOf("\nfuel: ") && block.indexOf("\nfuel: ") < block.indexOf("\ngaps: "),
    "after feel_14d, before gaps: the spec's order");
  assertStringIncludes(block, "choose gut_training.next or the hold beside it, never another g/h");
  // The empty form and a cut field render as the document says them.
  for (const f of [{ long_runs: [], gut_training: "none" }, "truncated"]) {
    const { db: other } = fakeDb(world(), { states: { [ME]: stateFor("MINE", { fuel: f }) } });
    const built = await buildCoachContext({ db: other, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertStringIncludes(built.text, `\nfuel: ${JSON.stringify(f)}\n`);
  }
});

Deno.test("TP-8 context: a failed or unknown-version state is said, never read as none", async () => {
  const cases: [Parameters<typeof fakeDb>[1], string][] = [
    [{ failRpcs: ["coach_state"] }, "coach_state down"],
    [{ states: { [ME]: stateFor("MINE", { state_version: 2 }) } }, "state_version 2 is not 1"],
    [{ states: {} }, "no document returned"],
  ];
  for (const [opts, why] of cases) {
    const { db } = fakeDb(world(), opts);
    const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertEquals(built.failures.length, 1, built.failures.join("; "));
    assertStringIncludes(built.failures[0], "training_state:");
    assertStringIncludes(built.failures[0], why);
    assertStringIncludes(built.text, "Could not read the training state (coach_state");
    assert(!built.text.includes("allowed_today:"), "nothing from a document it could not read");
    assertEquals(built.stateDocSha256, null, "no document, no fingerprint");
  }
});

Deno.test("TP-9 context: the turn carries the fingerprint of the document as returned, before hidden lifts are dropped", async () => {
  const { db } = fakeDb(world());
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.stateDocSha256, await stateDocSha256(STATES[ME] as unknown as TrainingState),
    "the same hash a proposal made during the turn stores (lib/provenance.ts stateProvenance)");
});

Deno.test("TP-8 context: the state's safety points at the SAFETY section, and carries it when that read failed", async () => {
  {
    const { db } = fakeDb(world());
    const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertStringIncludes(text, 'safety: "the SAFETY section above (the same verdicts and open episodes)"');
    assert(!text.includes("STATE VERDICT"), "the same verdicts are not carried twice");
  }
  {
    const { db } = fakeDb(world(), { failRpcs: ["coach_safety"] });
    const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assert(failures.some((f) => f.startsWith("safety:")), failures.join("; "));
    assertStringIncludes(text, '"reason":"STATE VERDICT"');
    assertStringIncludes(text, '"screening":"not_carried"');
  }
});

Deno.test("TP-8 context: a field missing from the document is unknown, never left out", () => {
  const state = stateFor("MINE");
  delete state.gaps;
  const lines = formatTrainingState(state as Parameters<typeof formatTrainingState>[0]);
  assert(lines.includes('gaps: "unknown"'), lines.join("\n"));
});

Deno.test("context: carries profile, memory, confirmed injuries, season, counts and the day", async () => {
  const { db } = fakeDb(world());
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(text, "Today is 2026-12-09 (America/Los_Angeles)");
  assertStringIncludes(text, "equipment: MINE dumbbells");
  assertStringIncludes(text, "[injury] MINE left shoulder clicks");
  assertStringIncludes(text, "left MINE knee, since 2026-11-20 (3 weeks running; substantial");
  assertStringIncludes(text, 'Current strength phase: "MINE Accumulation" (accumulation), since 2026-11-02, day 37');
  assertStringIncludes(text, "[phase_id ph-MINE]");
  assertStringIncludes(text, "A strength_test: MINE squat test");
  assertStringIncludes(text, "2027-02-20 A strength_test: MINE meet");
  assertStringIncludes(text, "2 sessions finished, 31 working sets; 4 planned days, 2 of them with a finished session");
  assertStringIncludes(text, "OBSERVATIONS");
  assertStringIncludes(text, "A SESSION IS IN PROGRESS (Lower A)");
  assertStringIncludes(text, "Barbell Squat: 120 kg x 5 (working)");
  // The prose shows names; only the TRAINING STATE's JSON carries ids (action ids embed them).
  assert(!text.slice(0, text.indexOf("TRAINING STATE")).includes("barbell-squat"), "the session shows names, not raw ids");
  assertStringIncludes(text, "SCHEDULED TODAY: Lower A");
  assertStringIncludes(text, "Barbell Squat: 3x5 @ 120 kg");
});

Deno.test("context: injuries come only from the confirmed-only views", async () => {
  const { db, queries } = fakeDb(world());
  await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  const read = new Set(queries.map((q) => q.table));
  // symptom_episodes holds coach proposals; v_injury_proposals lists them.
  // Neither is a fact until the athlete confirms, so neither is read here.
  assert(!read.has("symptom_episodes"));
  assert(!read.has("v_injury_proposals"));
  assert(!read.has("phase_transitions"), "phase state comes from v_phase_state");
  assert(read.has("v_injury_state"));
  assert(read.has("v_phase_state"));
});

Deno.test("context: this week is names only, and a draft is never MISSED", async () => {
  const { db } = fakeDb(world());
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  const week = text.slice(text.indexOf("THIS WEEK"));
  assertStringIncludes(week, "Fri 2026-12-11 | UPCOMING | Upper A | Bench Press | id w-fri");
  assertStringIncludes(week, "Mon 2026-12-07 | DRAFT | Draft day | no exercises yet | id w-mon");
  assertStringIncludes(week, "Wed 2026-12-09 | TODAY | Lower A | Barbell Squat, Romanian Deadlift | id w-today");
  for (const line of week.split("\n").filter((l) => l.includes(" | "))) {
    assert(!/@|\dx\d| kg| lb/.test(line), `week line carries more than names: ${line}`);
  }
});

Deno.test("context: recent training is counts, never a ratio", () => {
  const lines = formatSummary([
    { week_start: "2026-12-07", sessions: 2, working_sets: 31, planned_days: 4, planned_days_done: 2 },
  ]).join("\n");
  assert(!lines.includes("%"));
  assert(!/\b\d+\s*\/\s*\d+\b/.test(lines), lines);
  assert(!/adherence|rate|ratio/i.test(lines), lines);
});

Deno.test("context: a failed read is said, never read as none, and never throws", async () => {
  const { db } = fakeDb(world(), { failTables: ["coach_memory", "v_injury_state", "v_plan_workouts"] });
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(built.text, "STANDING FACTS UNAVAILABLE");
  assertStringIncludes(built.text, 'Could not read current injuries just now; do not read its absence as "none"');
  assertStringIncludes(built.text, "Could not read today's plan or this week");
  assert(!built.text.includes("CURRENTLY BOTHERING THEM: nothing confirmed"));
  assertEquals(built.failures.length, 3);
});

Deno.test("context: unconfirmed season is not built against", async () => {
  const w = world();
  w.training_plans = [{ ...w.training_plans[0], confirmed_at: null }];
  const { db } = fakeDb(w);
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(text, "SEASON: one is drafted but not confirmed yet");
  assert(!text.includes("Current strength phase"));
});

Deno.test("context: the block stays under its size limit with everything at its caps", async () => {
  const long = (s: string) => `${s} ${"x".repeat(400)}`;
  const w = world();
  w.coach_memory = ["injury", "constraint", "preference", "context"].flatMap((kind) =>
    Array.from({ length: 41 }, (_, i) => ({ id: `${kind}-${i}`, user_id: ME, kind, fact: "f".repeat(300), updated_at: "2026-12-01" }))
  );
  w.athlete_constraints = Array.from({ length: 30 }, () => ({ ...w.athlete_constraints[0], note: long("note"), equipment: Array.from({ length: 30 }, () => "e".repeat(60)) }));
  w.v_injury_state = Array.from({ length: 30 }, (_, i) => ({ ...w.v_injury_state[0], episode_id: `x${i}`, body_region: "r".repeat(80) }));
  w.coach_observations = Array.from({ length: 30 }, () => ({ ...w.coach_observations[0], observation: long("obs") }));
  w.events = Array.from({ length: 30 }, (_, i) => ({ ...w.events[0], id: `e${i}`, name: "n".repeat(120) }));
  w.v_plan_workouts = Array.from({ length: 40 }, (_, i) => ({ ...w.v_plan_workouts[0], id: `w${i}`, label: "l".repeat(120), notes: long("n"), plan_note: long("p"), scheduled_date: "2026-12-09", exercise_count: 15 }));
  // Fifteen different exercises a day: a ramp of one id would collapse.
  w.v_resolved_prescriptions = w.v_plan_workouts.flatMap((d) =>
    Array.from({ length: 15 }, (_, i) => ({ ...w.v_resolved_prescriptions[0], planned_workout_id: d.id, position: i, exercise_id: `ex-${i}`, exercise_name: `E${i}${"n".repeat(70)}`, notes: long("rx") }))
  );
  const { db } = fakeDb(w);
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assert(built.text.length <= CONTEXT_CHAR_LIMIT, `block is ${built.text.length} chars`);
  // The safety-relevant sections come first, so a cut never costs them.
  assertStringIncludes(built.text, "WHAT YOU ALREADY KNOW ABOUT THEM");
  assertStringIncludes(built.text, "CURRENTLY BOTHERING THEM");
  assertStringIncludes(built.text, "SAFETY (");
  assertStringIncludes(built.text, "REDS SCREENING");
});

Deno.test("context: boundContext cuts at a line and says so", () => {
  const text = Array.from({ length: 100 }, (_, i) => `line ${i} ${"y".repeat(50)}`).join("\n");
  const out = boundContext(text, 1_000);
  assert(out.truncated);
  assert(out.text.length <= 1_000);
  assertStringIncludes(out.text, "Context truncated");
  assertEquals(boundContext("short", 1_000), { text: "short", truncated: false });
});

Deno.test("context: today is the lifter's calendar day, and the week follows their start day", async () => {
  const { db } = fakeDb(world(), { tz: "Pacific/Auckland" });
  const { text } = await buildCoachContext({ db, userId: ME, unit: "lb", weekStartsOn: 0, now: NOW });
  assertStringIncludes(text, "Today is 2026-12-09 (Pacific/Auckland)");
  assertStringIncludes(text, "THIS WEEK (2026-12-06 to 2026-12-12)");
  assertEquals(weekDates("2026-12-09", 1)[0], "2026-12-07");
  assertEquals(weekDates("2026-12-13", 1)[6], "2026-12-13");
  // Converted loads show at most one decimal; a typed kg total converts.
  assertStringIncludes(text, "Barbell Squat: 3x5 @ 264.6 lb");
});

Deno.test("legacy envelope: an old client's context is dropped, the lifter's words kept", () => {
  const envelope = JSON.stringify({ source: "app_current_context", trust: "x", content: "STALE" });
  assertEquals(stripLegacyContext(`${envelope}\n\nshould I drop a set?`), "should I drop a set?");
  assertEquals(
    stripLegacyContext("<current_context>\nOLD\n</current_context>\n\nand bench?"),
    "and bench?",
  );
  assertEquals(stripLegacyContext("  plain words  "), "  plain words  ");
});

Deno.test("context: another account's custom exercise is never named, in the plan or the session", async () => {
  const w = world();
  w.v_resolved_prescriptions.push(
    { user_id: ME, planned_workout_id: "w-today", exercise_id: "their-secret-lift", exercise_name: "THEIRS Secret Lift", position: 2, sets: 1, reps_min: 5, reps_max: 5, load_kg: 50, load_pct_tm: null, resolved_load_kg: 50, set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null },
    { user_id: ME, planned_workout_id: "w-today", exercise_id: "my-sled-push", exercise_name: "My Sled Push", position: 3, sets: 1, reps_min: 5, reps_max: 5, load_kg: 50, load_pct_tm: null, resolved_load_kg: 50, set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null },
  );
  w.v_live_sets.push({ user_id: ME, session_id: "s-open-mine", exercise_id: "their-secret-lift", load_kg: 50, reps: 5, set_type: "working", duration_seconds: null, load_entry: null, entered_load: null, entered_unit: null, performed_at: "2026-12-09T09:45:00Z" });
  const { db } = fakeDb(w);
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.failures, []);
  assert(!built.text.includes("THEIRS Secret Lift"), built.text);
  assert(!built.text.includes("their-secret-lift"), built.text);
  assertStringIncludes(built.text, HIDDEN_EXERCISE);
  assertStringIncludes(built.text, "My Sled Push");
});

Deno.test("context: a failed visibility check fails the plan closed and is reported", async () => {
  const w = world();
  const { db } = fakeDb(w, { failTables: ["exercises"] });
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assert(built.failures.some((f) => f.startsWith("week:")), built.failures.join("; "));
  assert(built.failures.some((f) => f.startsWith("session:")), built.failures.join("; "));
  assert(!built.text.includes("Barbell Squat"), built.text);
});

Deno.test("context: a kg load keeps its quarter step; a converted load one decimal", () => {
  assertEquals(formatLoad(21.25, "kg"), "21.25 kg");
  assertEquals(formatLoad(20, "kg"), "20 kg");
  assertEquals(formatLoad(21.25, "lb"), "46.8 lb");
});

Deno.test("context: a failed observations read says so", async () => {
  const { db } = fakeDb(world(), { failTables: ["coach_observations"] });
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(built.text, "Could not read open coach observations");
});

Deno.test("context: today's plan and the session come before what a cut may drop", async () => {
  const { db } = fakeDb(world());
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  const today = text.indexOf("Barbell Squat");
  const session = text.indexOf("SESSION IS IN PROGRESS");
  for (const later of ["SEASON", "RECENT TRAINING", "TRENDS"]) {
    const at = text.indexOf(later);
    assert(at > today && at > session, `${later} should follow today and the session`);
  }
});

Deno.test("context: a week past the read cap says today may be incomplete", async () => {
  const w = world();
  w.v_resolved_prescriptions = Array.from({ length: 300 }, (_, i) => ({
    user_id: ME, planned_workout_id: i % 2 ? "w-fri" : "w-today", exercise_id: "bench-press", exercise_name: "Bench Press",
    position: i, sets: 1, reps_min: 5, reps_max: 5, load_kg: 50, load_pct_tm: null, resolved_load_kg: 50,
    set_type: "working", superset_group: null, role: null, notes: null, load_entry: null, entered_load: null, entered_unit: null,
  }));
  const { db } = fakeDb(w);
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(text, "this list may be incomplete");
  assert(!text.includes("today in full"), text);
});

Deno.test("context: a read past its deadline gives a block that says so", async () => {
  const db = {
    from: () => ({ then: () => new Promise(() => {}) }),
    rpc: () => new Promise(() => {}),
  };
  // deno-lint-ignore no-explicit-any
  const built = await buildCoachContextWithin({ db: db as any, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW }, 20);
  assertStringIncludes(built.text, "could not read their current context in time");
  assertEquals(built.failures, ["timeout after 20 ms"]);
});

Deno.test("context: the session names its exercises with one read of the visible ids only", async () => {
  const w = world();
  w.v_live_sets.push({ user_id: ME, session_id: "s-open-mine", exercise_id: "their-secret-lift", load_kg: 50, reps: 5, set_type: "working", duration_seconds: null, load_entry: null, entered_load: null, entered_unit: null, performed_at: "2026-12-09T09:45:00Z" });
  const { db, queries } = fakeDb(w);
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  const names = queries.filter((q) => q.table === "exercises" && q.ins.some(([c]) => c === "id") && !q.eqs.some(([c]) => c === "source"));
  // One per section that names exercises: the session and the adaptations.
  assertEquals(names.length, 2);
  for (const q of names) for (const [, vs] of q.ins) assert(!vs.includes("their-secret-lift"), "a hidden id was sent to the names read");
  assertStringIncludes(built.text, "Barbell Squat: 120 kg x 5");
  assertStringIncludes(built.text, `${HIDDEN_EXERCISE}: 50 kg x 5`);
  assert(!built.text.includes("THEIRS Secret Lift"));
});

Deno.test("context: ADAPTATIONS lists the caller's confirmed and proposed ones, a proposal NOT in effect, no decoy", async () => {
  const { db, queries } = fakeDb(world());
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.failures, []);
  const text = built.text;
  assertStringIncludes(text, "ADAPTATIONS:");
  assertStringIncludes(text, "deload (strength) 2026-12-07 to 2026-12-13: in effect (they confirmed) [id ad-MINE]");
  assertStringIncludes(
    text,
    "load adjustment (strength, Barbell Squat) 2026-12-10 to 2026-12-16: proposed, waiting for their yes or no; NOT in effect [id pr-MINE]",
  );
  assertStringIncludes(text, "confirming comes in a later app release");
  // The decoy account's rows (and its private exercise) never appear.
  assert(!text.includes("ad-THEIRS") && !text.includes("pr-THEIRS"), text);
  assert(!text.includes("illness swap") && !text.includes("THEIRS Secret Lift"), text);
  for (const view of ["v_active_adaptations", "v_adaptation_proposals"]) {
    const qs = queries.filter((q) => q.table === view);
    assertEquals(qs.length, 1, view);
    assert(qs[0].eqs.some(([c, v]) => c === "user_id" && v === ME), `${view} read without user_id = caller`);
  }
});

Deno.test("context: another account's private exercise on MY adaptation is hidden, not named", async () => {
  const w = world();
  w.v_adaptation_proposals.push({ proposal_id: "pr-MINE-2", user_id: ME, kind: "deload", modality: "strength", exercise_id: "their-secret-lift", starts_on: "2026-12-10", ends_on: "2026-12-16", stale: false });
  const { db } = fakeDb(w);
  const { text } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(text, `deload (strength, ${HIDDEN_EXERCISE})`);
  assert(!text.includes("their-secret-lift") && !text.includes("THEIRS Secret Lift"), text);
});

Deno.test("context: a stale proposal is still NOT in effect; no adaptation at all says none", async () => {
  const w = world();
  w.v_adaptation_proposals = [{ ...w.v_adaptation_proposals[0], stale: true }];
  const stale = await buildCoachContext({ db: fakeDb(w).db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(stale.text, "window over; NOT in effect");
  w.v_active_adaptations = [];
  w.v_adaptation_proposals = [];
  const empty = await buildCoachContext({ db: fakeDb(w).db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertStringIncludes(empty.text, "ADAPTATIONS: none confirmed or proposed.");
});

Deno.test("context: a failed adaptations read is unknown, never none, and is reported", async () => {
  for (const failed of ["v_active_adaptations", "v_adaptation_proposals"]) {
    const { db } = fakeDb(world(), { failTables: [failed] });
    const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertStringIncludes(built.text, 'Could not read adaptations (confirmed or proposed) just now; do not read its absence as "none"');
    assert(!built.text.includes("none confirmed or proposed"), built.text);
    assert(!built.text.includes("[id ad-MINE]"), "a half-read section is not shown as the whole");
    assertEquals(built.failures.length, 1);
    assertStringIncludes(built.failures[0], "adaptations");
    assertStringIncludes(built.failures[0], failed);
  }
});

Deno.test("context: ADAPTATIONS is bounded, and sits after the safety sections and before the week", async () => {
  const w = world();
  w.v_adaptation_proposals = Array.from({ length: 30 }, (_, i) => ({ proposal_id: `pr-${i}`, user_id: ME, kind: "load_adjustment", modality: "strength", exercise_id: null, starts_on: "2026-12-10", ends_on: "2026-12-16", stale: false }));
  const { text } = await buildCoachContext({ db: fakeDb(w).db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(text.split("\n").filter((l) => l.includes("[id pr-") || l.includes("[id ad-")).length, 6);
  assertStringIncludes(text, "(25 more: get_adaptation_proposals)");
  const at = text.indexOf("ADAPTATIONS:");
  assert(text.indexOf("CURRENTLY BOTHERING THEM") < at && at < text.indexOf("THIS WEEK"));
});

// ST-140: the context block's memory footer no longer points at `forget`.
Deno.test("ST-140: standing facts footer offers remember, not forget", () => {
  const out = formatStandingFacts(
    [{
      id: "m1",
      kind: "injury",
      fact: "Left shoulder impingement",
      updated_at: "2026-12-01T00:00:00Z",
    }],
    {
      injury: { fetched: 1, hasMore: false },
      constraint: { fetched: 0, hasMore: false },
      preference: { fetched: 0, hasMore: false },
      context: { fetched: 0, hasMore: false },
    },
  );
  assertStringIncludes(out, "Use `remember`");
  assertStringIncludes(out, "You cannot delete or reword these.");
  assertEquals(out.includes("`forget`"), false);
});

// TP-12: the state document's safety field, with the REDs screening answers.
Deno.test("TP-12: the safety field carries the engine's verdicts and every screening answer the athlete shared", async () => {
  const { db } = fakeDb(world());
  const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(failures, []);
  assertStringIncludes(text, "WARN pain.other [CONVENTION]: MINE running pain 4/10 near the rule.");
  assertStringIncludes(text, "left MINE knee, since 2026-11-20: worst 4/10 over 3 checks; next morning worse");
  assertStringIncludes(
    text,
    "Health screen (weight, illness, bone stress, fatigue), answered 2026-12-01 (a yes; the app shows a referral on their Today screen until they acknowledge it):",
  );
  assertStringIncludes(
    text,
    "MINE unintended weight loss: yes; recurrent illness: no; a past bone stress injury: not answered; " +
      "fatigue or a drop in performance that rest has not fixed: no",
  );
  assertStringIncludes(text, "Periods and libido (their own opt-in): not shared (they have not opted in).");
  // Safety is read early: before the profile, the plan and the week.
  assert(text.indexOf("SAFETY (") < text.indexOf("PROFILE:"), "safety comes before the profile");
  assert(text.indexOf("REDS SCREENING") < text.indexOf("THIS WEEK"), "and before the week");
});

Deno.test("TP-12: answers are never a count or a score in the block", () => {
  const s = safetyFor(ME);
  if (s.screening.general.status !== "answered") throw new Error("fixture");
  s.screening.general.items = s.screening.general.items.map((i) => ({ ...i, answer: "yes" as const }));
  const text = formatSafety(s).join("\n");
  const screening = text.slice(text.indexOf("REDS SCREENING"));
  assertStringIncludes(screening, "never add them up, score or grade them");
  assert(!/\b\d+\s*(of|\/|yes answers|items)\b/i.test(screening), screening);
  assert(!/score:|positives|total|severity|level/i.test(screening.replace("score or grade them", "")), screening);
});

Deno.test("TP-12: not opted in, or nothing answered, says so and carries no answer", () => {
  const s = safetyFor(ME);
  s.screening = { general: { status: "not_shared" }, sensitive: { status: "not_answered_yet" } };
  s.verdicts = [];
  s.open_episodes = [];
  const text = formatSafety(s).join("\n");
  assertStringIncludes(text, "Nothing flagged: no open red flag, illness, pain over its rule or REDs item in their data.");
  assertStringIncludes(text, "Health screen (weight, illness, bone stress, fatigue): not shared (they have not opted in).");
  assertStringIncludes(text, "Periods and libido (their own opt-in): opted in, nothing answered yet.");
  const screening = text.slice(text.indexOf("REDS SCREENING"));
  assert(!/: (yes|no|not answered)\b/.test(screening), screening);
});

Deno.test("TP-12: a failed or malformed safety read is unknown, never 'nothing flagged'", async () => {
  for (const opts of [{ failRpcs: ["coach_safety"] }, { safety: () => "America/Los_Angeles" }, { safety: () => ({ safety_version: 2 }) }]) {
    const { db } = fakeDb(world(), opts);
    const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertStringIncludes(built.text, "Could not read safety (red flags, illness, pain, REDs screening answers) just now");
    assert(!built.text.includes("Nothing flagged"), built.text);
    assertEquals(built.failures.length, 1);
    assert(built.failures[0].startsWith("safety: coach_safety"), built.failures[0]);
  }
  assertEquals(parseSafety(safetyFor(ME)).safety_version, 1);
});

// ---------------------------------------------------------------------------
// TRENDS (#159): the line's content, through formatTrendsLine directly. Every
// mean carries its count; loads go through formatLoad; at most six lifts.

type TrendLift = NonNullable<TrendDigest["lifts"]>[number];
const trendLift = (exercise_id: string, name: string, over: Partial<TrendLift> = {}): TrendLift => ({
  exercise_id,
  name,
  e1rm_latest_kg: 140,
  e1rm_4w_ago_kg: 132,
  working_sets_this_week: 12,
  working_sets_last_week: 10,
  ...over,
});
const DIGEST: TrendDigest = {
  bw_latest_kg: 82.3,
  bw_7d_mean_kg: 82.1,
  bw_7d_n: 5,
  bw_28d_mean_kg: 81.8,
  bw_28d_n: 18,
  bw_28d_slope_kg_per_week: 0.3,
  energy_14d_mean: 3.6,
  energy_14d_n: 9,
  lifts: [],
};
const NO_BODY: TrendDigest = {
  bw_latest_kg: null,
  bw_7d_mean_kg: null,
  bw_7d_n: 0,
  bw_28d_mean_kg: null,
  bw_28d_n: 0,
  bw_28d_slope_kg_per_week: null,
  energy_14d_mean: null,
  energy_14d_n: 0,
  lifts: [],
};

Deno.test("#159 TRENDS: bodyweight latest, 7d and 28d means each with n, and a signed slope, in kg", () => {
  assertEquals(
    formatTrendsLine({ ...DIGEST, energy_14d_n: 0 }, "kg"),
    "\nTRENDS: bodyweight 82.3 kg (7d avg 82.1 kg, n=5; 28d avg 81.8 kg, n=18, +0.3 kg/wk)",
  );
  assertStringIncludes(formatTrendsLine({ ...DIGEST, bw_28d_slope_kg_per_week: -0.2 }, "kg"), "n=18, -0.2 kg/wk)");
});

Deno.test("#159 TRENDS: the same line in lb converts every load, the slope included", () => {
  assertEquals(
    formatTrendsLine({ ...DIGEST, energy_14d_n: 0 }, "lb"),
    "\nTRENDS: bodyweight 181.4 lb (7d avg 181 lb, n=5; 28d avg 180.3 lb, n=18, +0.7 lb/wk)",
  );
  assertStringIncludes(formatTrendsLine({ ...DIGEST, bw_28d_slope_kg_per_week: -0.2 }, "lb"), "n=18, -0.4 lb/wk)");
});

Deno.test("#159 TRENDS: no weigh-in in 7 days shows the latest alone, with no 7d mean and no 28d part", () => {
  const line = "\nTRENDS: bodyweight 82.3 kg";
  assertEquals(formatTrendsLine({ ...DIGEST, bw_7d_n: 0, bw_7d_mean_kg: null, energy_14d_n: 0 }, "kg"), line);
  // A mean sent with a zero count is still not printed.
  assertEquals(formatTrendsLine({ ...DIGEST, bw_7d_n: 0, energy_14d_n: 0 }, "kg"), line);
});

Deno.test("#170 TRENDS: a null 28-day slope is unknown, never flat; a real 0 is still +0", () => {
  const one = formatTrendsLine({ ...DIGEST, bw_28d_n: 1, bw_28d_slope_kg_per_week: null, energy_14d_n: 0 }, "kg");
  assertEquals(one, "\nTRENDS: bodyweight 82.3 kg (7d avg 82.1 kg, n=5; 28d avg 81.8 kg, n=1, slope unknown)");
  assert(!one.includes("kg/wk") && !one.includes("+0"), one);
  assertStringIncludes(formatTrendsLine({ ...DIGEST, bw_28d_slope_kg_per_week: 0 }, "kg"), "n=18, +0 kg/wk)");
  assertStringIncludes(formatTrendsLine({ ...DIGEST, bw_28d_slope_kg_per_week: null }, "lb"), "n=18, slope unknown)");
});

Deno.test("#159 TRENDS: no 28-day count leaves the 28d part out", () => {
  assertEquals(
    formatTrendsLine({ ...DIGEST, bw_28d_n: 0, energy_14d_n: 0 }, "kg"),
    "\nTRENDS: bodyweight 82.3 kg (7d avg 82.1 kg, n=5)",
  );
});

Deno.test("#159 TRENDS: energy appears only with a count, as X.X/5 (n=N)", () => {
  assertStringIncludes(formatTrendsLine(DIGEST, "kg"), "; energy 14d avg 3.6/5 (n=9)");
  assertEquals(formatTrendsLine({ ...NO_BODY, energy_14d_mean: 3, energy_14d_n: 2 }, "kg"), "\nTRENDS: energy 14d avg 3.0/5 (n=2)");
  assert(!formatTrendsLine({ ...DIGEST, energy_14d_n: 0 }, "kg").includes("energy"));
  assert(!formatTrendsLine({ ...DIGEST, energy_14d_mean: null }, "kg").includes("energy"));
});

Deno.test("#159 TRENDS: a null digest and a digest with nothing to show are both not enough data", () => {
  assertEquals(formatTrendsLine(null, "kg"), "\nTRENDS: not enough data yet.");
  assertEquals(formatTrendsLine(NO_BODY, "kg"), "\nTRENDS: not enough data yet.");
  assertEquals(formatTrendsLine({ ...NO_BODY, lifts: null }, "lb"), "\nTRENDS: not enough data yet.");
  // A count with no mean is still nothing to show.
  assertEquals(formatTrendsLine({ ...NO_BODY, energy_14d_n: 4 }, "kg"), "\nTRENDS: not enough data yet.");
});

Deno.test("#159 TRENDS: never a mean without its count, and never n=0", () => {
  for (const bw7 of [0, 1, 5]) {
    for (const bw28 of [0, 1, 18]) {
      for (const energy of [0, 9]) {
        for (const mean of [null, 80]) {
          const line = formatTrendsLine({
            ...DIGEST,
            bw_7d_n: bw7,
            bw_7d_mean_kg: mean,
            bw_28d_n: bw28,
            bw_28d_mean_kg: mean,
            energy_14d_n: energy,
            energy_14d_mean: mean === null ? null : 3.5,
          }, "kg");
          const avgs = line.match(/ avg /g)?.length ?? 0;
          const counts = line.match(/n=[1-9]\d*/g)?.length ?? 0;
          assertEquals(avgs, counts, line);
          assert(!line.includes("n=0"), line);
        }
      }
    }
  }
});

Deno.test("#159 TRENDS: each lift has its e1RM, the 4-week-ago figure and set counts, in the display unit", () => {
  const one = { ...NO_BODY, lifts: [trendLift("barbell-squat", "Barbell Squat")] };
  assertEquals(
    formatTrendsLine(one, "kg"),
    "\nTRENDS: Barbell Squat e1RM 140 kg (was 132 kg 4w ago), 12 sets this wk vs 10 last",
  );
  assertEquals(
    formatTrendsLine(one, "lb"),
    "\nTRENDS: Barbell Squat e1RM 308.6 lb (was 291 lb 4w ago), 12 sets this wk vs 10 last",
  );
  const unknown = formatTrendsLine(
    { ...NO_BODY, lifts: [trendLift("barbell-squat", "Barbell Squat", { e1rm_latest_kg: null, e1rm_4w_ago_kg: null })] },
    "kg",
  );
  assertStringIncludes(unknown, "Barbell Squat e1RM no e1RM yet, 12 sets this wk vs 10 last");
  assert(!unknown.includes("was"), unknown);
});

Deno.test("#159 TRENDS: at most six lifts are listed", () => {
  const names = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel"];
  const line = formatTrendsLine({ ...DIGEST, lifts: names.map((n) => trendLift(n.toLowerCase(), `${n} Lift`)) }, "kg");
  assertEquals(line.match(/ e1RM /g)?.length, 6, line);
  for (const shown of names.slice(0, 6)) assertStringIncludes(line, `${shown} Lift e1RM`);
  assert(!line.includes("Golf") && !line.includes("Hotel"), line);
  // Bodyweight and energy still lead the line.
  assert(line.startsWith("\nTRENDS: bodyweight 82.3 kg"), line);
  assertStringIncludes(line, "energy 14d avg 3.6/5 (n=9); Alpha Lift e1RM");
});

// ---------------------------------------------------------------------------
// TRENDS visibility (#167): v_trend_digest joins `exercises` with no
// visibility check, and the coach reads it as the service role.

function worldWithTrendLifts(): Record<string, Row[]> {
  const w = world();
  w.v_trend_digest = w.v_trend_digest.map((r) =>
    r.user_id !== ME ? r : {
      ...r,
      // One of the caller's own lifts names another account's private
      // exercise: a set written before ST-137 (20261208020000), or by a path
      // that skipped requireExercise.
      lifts: [
        trendLift("barbell-squat", "Barbell Squat"),
        trendLift("my-sled-push", "My Sled Push", { e1rm_latest_kg: 200, e1rm_4w_ago_kg: null, working_sets_this_week: 4, working_sets_last_week: 3 }),
        trendLift("their-secret-lift", "THEIRS Secret Lift", { e1rm_latest_kg: 60, e1rm_4w_ago_kg: null, working_sets_this_week: 2, working_sets_last_week: 1 }),
      ],
    }
  );
  return w;
}

Deno.test("#167: TRENDS names only exercises this caller can see; another account's private lift is never named", async () => {
  const { db, queries } = fakeDb(worldWithTrendLifts());
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.failures, []);
  assert(!built.text.includes("THEIRS Secret Lift"), built.text);
  assert(!built.text.includes("their-secret-lift"), built.text);
  const trends = built.text.split("\n").find((l) => l.startsWith("TRENDS:"));
  assert(trends !== undefined, built.text);
  // Shared and own custom lifts are named exactly as before.
  assertStringIncludes(trends, "bodyweight 80 kg (7d avg 80.2 kg, n=3; 28d avg 80.5 kg, n=9, -0.2 kg/wk)");
  assertStringIncludes(trends, "Barbell Squat e1RM 140 kg (was 132 kg 4w ago), 12 sets this wk vs 10 last");
  assertStringIncludes(trends, "My Sled Push e1RM 200 kg, 4 sets this wk vs 3 last");
  // The hidden lift keeps its line and its numbers: unnamed, never dropped.
  assertStringIncludes(trends, `${HIDDEN_EXERCISE} e1RM 60 kg, 2 sets this wk vs 1 last`);
  assertEquals(trends.match(/ e1RM /g)?.length, 3, trends);
  // The check reads ids only; no names read is ever sent the hidden id.
  for (const q of queries.filter((q) => q.table === "exercises")) {
    const custom = q.eqs.some(([c, v]) => c === "source" && v === "custom");
    if (!custom) for (const [, vs] of q.ins) assert(!vs.includes("their-secret-lift"), "a hidden id was sent to a names read");
  }
  assert(
    queries.some((q) => q.table === "exercise_owners" && q.eqs.some(([c, v]) => c === "user_id" && v === ME)),
    "ownership is checked against the caller",
  );
});

Deno.test("#167: a failed visibility check fails TRENDS closed, says so and is reported", async () => {
  for (const failed of ["exercises", "exercise_owners"]) {
    const { db } = fakeDb(worldWithTrendLifts(), { failTables: [failed] });
    const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
    assertStringIncludes(built.text, "TRENDS: could not be read just now.");
    assert(!built.text.includes("THEIRS Secret Lift"), built.text);
    assert(!built.text.includes("bodyweight 80 kg"), "a half-checked section is not shown as the whole");
    assert(
      built.failures.some((f) => f.startsWith("trends:") && f.includes(`${failed}:`)),
      built.failures.join("; "),
    );
  }
});

Deno.test("context: two different hidden exercises in a row stay two entries in the week line", async () => {
  const w = world();
  w.exercises.push({ id: "their-other-lift", source: "custom", name: "THEIRS Other Lift" });
  w.exercise_owners.push({ exercise_id: "their-other-lift", user_id: THEM });
  const rx = (position: number, exercise_id: string, exercise_name: string) => ({
    ...w.v_resolved_prescriptions[2],
    planned_workout_id: "w-fri",
    position,
    exercise_id,
    exercise_name,
  });
  w.v_resolved_prescriptions.push(
    rx(1, "their-secret-lift", "THEIRS Secret Lift"),
    rx(2, "their-other-lift", "THEIRS Other Lift"),
    rx(3, "bench-press", "Bench Press"),
    rx(4, "bench-press", "Bench Press"),
  );
  w.v_plan_workouts = w.v_plan_workouts.map((d) => d.id === "w-fri" ? { ...d, exercise_count: 5 } : d);
  const { db } = fakeDb(w);
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(built.failures, []);
  assert(!built.text.includes("THEIRS"), built.text);
  // A ramp of one exercise (positions 3 and 4) is still one entry.
  assertStringIncludes(
    built.text,
    `Fri 2026-12-11 | UPCOMING | Upper A | Bench Press, ${HIDDEN_EXERCISE}, ${HIDDEN_EXERCISE}, Bench Press | id w-fri`,
  );
});

Deno.test("ST-48 context: the coach reads how far each source goes before the run fields, and how to take it", async () => {
  const sources = [{ state: "stale", provider: "garmin", last_success_on: "2026-12-05", complete_through: "2026-12-05" }];
  const { db } = fakeDb(world(), { states: { [ME]: stateFor("MINE", { sources }) } });
  const { text, failures } = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assertEquals(failures, []);
  const block = text.slice(text.indexOf("TRAINING STATE"));
  assertStringIncludes(block, `\nsources: ${JSON.stringify(sources)}\nrunning_plan: `);
  assertStringIncludes(block, "call its totals a floor and never say they did not run");
});
