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
  formatSummary,
  HIDDEN_EXERCISE,
  weekDates,
} from "./context.ts";
import { stripLegacyContext } from "./lib/legacyContext.ts";

const ME = "00000000-0000-4000-8000-0000000000a1";
const THEM = "00000000-0000-4000-8000-0000000000b2";
// 2026-12-09 is a Wednesday; 10:00 UTC is still the 9th in Los Angeles.
const NOW = new Date("2026-12-09T10:00:00Z");

type Row = Record<string, unknown>;
interface Recorded {
  table: string;
  eqs: [string, unknown][];
}

/**
 * A PostgREST-shaped fake that APPLIES the filters it is given, so a query
 * that forgets `user_id` really does return the other user's rows, and
 * records every query so the test can prove each one was scoped.
 */
function fakeDb(
  tables: Record<string, Row[]>,
  opts: { failTables?: string[]; tz?: string } = {},
) {
  const queries: Recorded[] = [];
  const rpcs: { fn: string; args: Row }[] = [];
  const db = {
    from(table: string) {
      const rec: Recorded = { table, eqs: [] };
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
      return Promise.resolve({ data: opts.tz ?? "America/Los_Angeles", error: null });
    },
  };
  // deno-lint-ignore no-explicit-any
  return { db: db as any, queries, rpcs };
}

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
      { id: "barbell-squat", source: "free-exercise-db" },
      { id: "romanian-deadlift", source: "curated" },
      { id: "bench-press", source: "free-exercise-db" },
      { id: "my-sled-push", source: "custom" },
      { id: "their-secret-lift", source: "custom" },
    ],
    exercise_owners: [
      { exercise_id: "my-sled-push", user_id: ME },
      { exercise_id: "their-secret-lift", user_id: THEM },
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
      assert(q.eqs.some(([col, v]) => col === "source" && v === "custom"), "exercises read beyond custom ids");
      continue;
    }
    assert(
      q.eqs.some(([col, v]) => col === "user_id" && v === ME),
      `${q.table} was read without user_id = caller`,
    );
  }
  assertEquals(rpcs, [{ fn: "app_tz", args: { p_user_id: ME } }]);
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
  assertStringIncludes(text, "barbell-squat: 120 kg x 5 (working)");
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
  w.v_resolved_prescriptions = w.v_plan_workouts.flatMap((d) =>
    Array.from({ length: 15 }, (_, i) => ({ ...w.v_resolved_prescriptions[0], planned_workout_id: d.id, position: i, exercise_name: `E${i}${"n".repeat(70)}`, notes: long("rx") }))
  );
  const { db } = fakeDb(w);
  const built = await buildCoachContext({ db, userId: ME, unit: "kg", weekStartsOn: 1, now: NOW });
  assert(built.text.length <= CONTEXT_CHAR_LIMIT, `block is ${built.text.length} chars`);
  // The safety-relevant sections come first, so a cut never costs them.
  assertStringIncludes(built.text, "WHAT YOU ALREADY KNOW ABOUT THEM");
  assertStringIncludes(built.text, "CURRENTLY BOTHERING THEM");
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
