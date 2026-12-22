// The prescription — the unit both plan-writing tools share.
//
// `upsert_program` writes a whole program; `update_planned_workout` writes one
// day of an existing one; `repeat_planned_workout` clones one forward. They
// validate identically on purpose: an exercise that is unknown must fail the
// same way whichever door it came through, and a %TM with no current training
// max must be REPORTED the same way. Divergence here would mean a program could
// hold a prescription a day-level edit would have refused.

import { z } from "zod";
import type { Db } from "./db.ts";
import { must, visibleExerciseIds } from "./db.ts";
import { todayIso } from "./dates.ts";
import { ToolError } from "./errors.ts";
import { buildSetLoad, LoadIntegrityError } from "./setLoad.ts";

/** The closed vocabulary of prescriptions.role (20261207040000). NULL in the
 *  column is "unspecified", never one of these. */
export const PRESCRIPTION_ROLES = [
  "primary",
  "accessory",
  "prehab",
  "optional",
] as const;
export type PrescriptionRole = typeof PRESCRIPTION_ROLES[number];

// NOTE: there is deliberately no `position` field. The ARRAY ORDER is the
// order of the day, and both tools renumber from it. A caller-supplied
// position was a second source of truth that could disagree with the array —
// and adjacency is what encodes ramps, supersets and sections, so a gap or a
// duplicate silently reshapes the workout.
export const prescriptionSchema = z
  .object({
    exercise_id: z
      .string()
      .min(1)
      .describe(
        "Exercise id slug. Must exist in the library (use search_exercises).",
      ),
    sets: z
      .number()
      .int()
      .min(1)
      .max(20)
      .describe("Number of prescribed sets."),
    section: z
      .string()
      .min(1)
      .max(40)
      .optional()
      .describe(
        "Heading this exercise sits under — 'Activations', 'Abs', " +
          "'Cooldown', or whatever the coach called it. Consecutive " +
          "prescriptions sharing a section render as one titled block, so " +
          "keep them adjacent in `position`. Omit for the main body of the " +
          "workout, which needs no heading. Use the coach's own wording; do " +
          "not invent sections they did not write.",
      ),
    tracking: z
      .enum(["reps", "done", "time"])
      .optional()
      .describe(
        "How it is logged. 'reps' (the default) is weight and reps. 'done' " +
          "is a completion tick, for movements nobody counts — band " +
          "activations, mobility drills, anything the coach wrote without a " +
          "load or a rep target. A 'done' set records reps 0 at load 0 and " +
          "stays out of volume and e1RM. 'time' is a hold or a carry measured " +
          "in seconds (plank, farmer's carry, dead hang): the lifter logs the " +
          "seconds at the set, in the app, so the prescription holds no " +
          "duration. reps_min and reps_max are still required by the " +
          "database (use 1 and 1) and mean nothing for a timed row; put a " +
          "duration the coach wrote ('45s') in `notes`. Restate a day's " +
          "'time' rows as 'time' when you rewrite the day, or they come back " +
          "as rep sets.",
      ),
    set_type: z
      .enum(["warmup", "working", "backoff"])
      .optional()
      .describe(
        "What this set-group IS. Defaults to 'working'. Use 'warmup' for the " +
          "coach's explicit warmup or ramp-up sets ('warm up to', 'build to', " +
          "'2 light sets first') and 'backoff' for volume sets after a top " +
          "single ('then 3x5 @80%'). Warmup groups do not count toward the " +
          "day's working-set target. When the coach does not say, leave it " +
          "unset rather than guessing — 'working' is the honest default.",
      ),
    reps_min: z
      .number()
      .int()
      .min(1)
      .max(100)
      .describe("Bottom of the rep range."),
    reps_max: z
      .number()
      .int()
      .min(1)
      .max(100)
      .describe(
        "Top of the rep range. Must be >= reps_min. Equal for a fixed rep count.",
      ),
    load: z.object({
      value: z.number().positive(),
      unit: z.enum(["kg", "lb"]),
      entry: z.enum(["total", "per_side"]),
    }).optional().describe(
      "Direct load exactly as authored: {value, unit, entry}. For example, " +
        "225 lb barbell is {value:225,unit:'lb',entry:'total'}; 30 lb " +
        "dumbbells each is {value:30,unit:'lb',entry:'per_side'}. Do not " +
        "convert to unitless values. Omit for %TM or by-feel.",
    ),
    load_kg: z
      .number()
      .positive()
      .optional()
      .describe(
        "Temporary, unitless compatibility input for older MCP clients. " +
          "It requires load_entry and leaves authored provenance unknown. " +
          "New screenshot parses must use load:{value,unit,entry}.",
      ),
    load_pct_tm: z
      .number()
      .positive()
      .max(200)
      .optional()
      .describe(
          "Load as a percent of training max (e.g. 72.5). Mutually exclusive with " +
          "a direct load object. Write it whenever the coach wrote a percentage, whether or " +
          "not a training max exists yet: with none, the app shows the " +
          "percentage and 'no TM set', and the tool result lists the exercise " +
          "under unresolved_pct so you can propose a TM from the first session " +
          "(set_training_max). Never turn a percentage into prose in `notes`. " +
          "Omit both load fields when the coach said 'by feel'.",
      ),
    load_entry: z
      .enum(["total", "per_side"])
      .optional()
      .describe(
        "Compatibility-only convention for legacy load_kg input. For new " +
          "parses, put it in load.entry. load_kg and resolved analytics remain " +
          "TOTAL system kg; per_side means the authored value is one hand and " +
          "must be doubled when producing load_kg. Null remains UNKNOWN, never " +
          "implied total.",
      ),
    rest_seconds: z
      .number()
      .int()
      .min(0)
      .max(3600)
      .optional()
      .describe("Prescribed rest between sets, in seconds."),
    notes: z
      .string()
      .max(300)
      .optional()
      .describe(
        "The COACH's cue for this ONE exercise on this ONE day, in the " +
          "coach's own words, brief (a cue, a tempo, a caveat: 'pause 2s at " +
          "the bottom', 'stop 2 reps shy'). It renders next to the exercise on " +
          "a phone mid-set, so an essay here buries the sets and reps it is " +
          "supposed to qualify; capped at 300 characters like the day's notes. " +
          "NEVER parse commentary: not what the screenshot left blank, not " +
          "what you assumed, not the lifter's name, not a date, not a " +
          "percentage you could not resolve (that is load_pct_tm). Those go " +
          "in chat.",
      ),
    role: z
      .enum(PRESCRIPTION_ROLES)
      .optional()
      .describe(
        "This exercise's role in the day, when the coach made it clear: " +
          "'primary' (the lift the day is built around), 'accessory' " +
          "(supporting work), 'prehab' (tendon, joint or injury-prevention " +
          "work), 'optional' (a finisher or extra). Omit when it is not " +
          "clear: unset means unspecified, and suggest_trim never drops an " +
          "unspecified entry on a guess. Give every row of one ramp or " +
          "superset the same role. Restate roles when you rewrite a day, or " +
          "they come back unset.",
      ),
    target_rpe: z
      .number()
      .min(5)
      .max(10)
      .multipleOf(0.5)
      .optional()
      .describe(
        "The coach's target RPE for this exercise's sets, when the coach " +
          "wrote one as an RPE ('@8', 'RPE 7.5', '3x5 @ 8'): one number, 5 " +
          "to 10 in half points (the scale sets are rated on). Omit it " +
          "otherwise: unset means no target, never 'easy'. Never infer one " +
          "from reps, a percentage or a cue; a reps-in-reserve cue ('2 " +
          "RIR', 'stop 2 shy') or a range ('@7-8') stays in `notes` as the " +
          "coach wrote it. Once the day is trained, the progression table " +
          "compares the lifter's rated sets with it: every rated set below " +
          "target allows the next step, a set at target holds. Restate it " +
          "when you rewrite the day, or it comes back unset.",
      ),
    superset_group: z
      .number()
      .int()
      .min(1)
      .max(26)
      .optional()
      .describe(
        "Superset marker: prescriptions in the same workout sharing a group " +
          "number are performed as a superset (1 = A, 2 = B, ...). Each " +
          "group must be one contiguous run in prescription order with at " +
          "least two distinct exercises. Use when the coach pairs exercises " +
          "('A1/A2', 'superset with', arrows); keep each pair's rows " +
          "together and leave unrelated rows ungrouped.",
      ),
  })
  .refine((p) => !(p.load != null && p.load_kg != null), {
    message: "load and the compatibility load_kg input are mutually exclusive",
  })
  .refine((p) => p.load == null || p.load_entry == null || p.load.entry === p.load_entry, {
    message: "load.entry and load_entry cannot disagree",
  })
  .refine((p) => !((p.load != null || p.load_kg != null) && p.load_pct_tm != null), {
    message: "direct load and load_pct_tm are mutually exclusive",
  })
  .refine((p) => p.reps_max >= p.reps_min, {
    message: "reps_max must be >= reps_min",
  })
  .refine((p) => p.load_kg == null || p.load_entry != null, {
    message:
      "the compatibility load_kg input requires load_entry; use load:{value,unit,entry} for new parses",
  })
  .refine(
    (p) =>
      p.load?.entry === "per_side" ||
        (p.load_entry !== "per_side" || p.load_kg != null || p.load_pct_tm != null),
    {
      message:
        "load_entry 'per_side' needs a load; a 'by feel' prescription has no " +
        "side to halve",
    },
  );

export type Prescription = z.infer<typeof prescriptionSchema>;

/**
 * A superset is a contiguous run of at least two DISTINCT exercises
 * ALTERNATED with each other. A group of one is not a superset — it is a
 * mis-parse. The schema cannot see either rule: `superset_group` is validated
 * per prescription, while membership and adjacency are facts about the whole
 * day.
 *
 * It matters because the group is not decoration. The app pairs the members
 * and walks the lifter between them; a lone member renders as an A with
 * nothing to alternate with, and the far more likely truth is that the coach
 * wrote A1/A2 and the second one landed in the wrong day, lost its group, or
 * never got parsed at all. Refusing is how that gets noticed while the
 * screenshot is still on screen.
 *
 * `where` names the day in the message ("day 2", "this day") — a program-wide
 * write reports which day, a single-day edit has only one.
 */
export function assertSupersetGroups(
  prescriptions: Prescription[],
  where: string,
): void {
  const members = new Map<
    number,
    { exerciseIds: string[]; positions: number[] }
  >();
  for (const [position, p] of prescriptions.entries()) {
    if (p.superset_group == null) continue;
    const group = members.get(p.superset_group);
    if (group === undefined) {
      members.set(p.superset_group, {
        exerciseIds: [p.exercise_id],
        positions: [position],
      });
    } else {
      group.exerciseIds.push(p.exercise_id);
      group.positions.push(position);
    }
  }
  const invalid = [...members.entries()]
    .sort(([a], [b]) => a - b)
    .flatMap(([group, members]) => {
      const errors: string[] = [];
      const distinct = [...new Set(members.exerciseIds)];
      if (distinct.length < 2) {
        errors.push(
          `superset_group ${
            String.fromCharCode(64 + group)
          } needs two distinct exercises, ` +
            `not ${distinct[0] ?? "no exercises"}`,
        );
      }
      const first = members.positions[0]!;
      const last = members.positions.at(-1)!;
      if (last - first + 1 !== members.positions.length) {
        errors.push(
          `superset_group ${
            String.fromCharCode(64 + group)
          } must be contiguous in prescription order`,
        );
      }
      return errors;
    });
  if (invalid.length === 0) return;

  throw new ToolError(
    `On ${where}, ${invalid.join("; ")}. A superset is a contiguous run of ` +
      "two or more distinct exercises that alternate. Correct its order or " +
      "drop superset_group from rows that are not part of the pair.",
  );
}

/** Every exercise must exist AND be visible to this owner. */
export async function assertExercisesExist(
  db: Db,
  prescriptions: Prescription[],
): Promise<void> {
  const ids = [...new Set(prescriptions.map((p) => p.exercise_id))];
  if (ids.length === 0) return;
  const known = await visibleExerciseIds(db, ids);
  const unknown = ids.filter((id) => !known.has(id));
  if (unknown.length > 0) {
    throw new ToolError(
      `Unknown exercise ids: ${unknown.join(", ")}. Search the library with ` +
        "search_exercises and use the exact id, or add_exercise it first.",
    );
  }
}

/** The one sentence every tool attaches to an unresolved %TM. One string, so
 *  the three doors say the same thing. */
export const UNRESOLVED_PCT_NOTE =
  "no training max yet; the first session sets it — propose one with " +
  "set_training_max afterwards";

export interface TrainingMaxResolution {
  /** exercise_id -> current TM in kg, for every %TM exercise that has one */
  tms: Map<string, number>;
  /** %TM exercises with NO current TM, in first-seen order. Empty is the
   *  ordinary case. */
  unresolved_pct: string[];
  /** What to tell the caller about `unresolved_pct`, or null when it is
   *  empty. Carries the future-dated-TM explanation when one applies. */
  note: string | null;
}

/**
 * Resolve every %TM prescription against a CURRENT training max, and report
 * the ones that could not be — never refuse them.
 *
 * This REFUSED until 2026-09-05. The strictness was right for a %TM program
 * someone trains tomorrow and wrong for a FIRST session, which is the
 * calibration the TM would come from: a real coach wrote "60-75% of 1RM" for a
 * lifter with no TMs, the tool said no, and the model did the only thing left
 * and put the percentage in `notes` as prose with the load empty. The number
 * the session then produced (130 lb x 5) had nothing to become. Now the
 * percentage is stored as a percentage, `v_resolved_prescriptions` yields a
 * null load for it, the app shows "70% TM · no TM set", and the tool result
 * names the exercise so the post-session review can propose the TM.
 *
 * A future-dated TM is invisible to v_current_tm until its date arrives, and
 * saying "no training max" about a TM the user can see in the app is the kind
 * of answer that costs trust, so the note still explains that case.
 */
export async function resolveTrainingMaxes(
  db: Db,
  prescriptions: Prescription[],
): Promise<TrainingMaxResolution> {
  const pctIds = [
    ...new Set(
      prescriptions.filter((p) => p.load_pct_tm != null).map((p) =>
        p.exercise_id
      ),
    ),
  ];
  const tms = new Map<string, number>();
  if (pctIds.length === 0) return { tms, unresolved_pct: [], note: null };

  const tmRows = must(
    await db.client
      .from("v_current_tm")
      .select("exercise_id, value_kg")
      .eq("user_id", db.ownerId)
      .in("exercise_id", pctIds),
    "training max lookup",
  ) as { exercise_id: string; value_kg: number }[];
  for (const row of tmRows) tms.set(row.exercise_id, row.value_kg);

  const missingTm = pctIds.filter((id) => !tms.has(id));
  if (missingTm.length === 0) return { tms, unresolved_pct: [], note: null };

  // gte, not gt: the boundary day belongs to the database, which decides
  // currency with its own now() at app_tz().
  const futureRows = must(
    await db.client
      .from("training_maxes")
      .select("exercise_id, value_kg, effective_date")
      .eq("user_id", db.ownerId)
      .in("exercise_id", missingTm)
      .gte("effective_date", await todayIso(db))
      .order("effective_date", { ascending: true }),
    "future TM lookup",
  ) as { exercise_id: string; value_kg: number; effective_date: string }[];
  const futureNote = futureRows.length > 0
    ? " Note: future-dated TMs exist but are not yet current: " +
      futureRows
        .map((r) =>
          `${r.exercise_id} (${r.value_kg} kg effective ${r.effective_date})`
        )
        .join(", ") +
      "."
    : "";
  return {
    tms,
    unresolved_pct: missingTm,
    note: `${missingTm.join(", ")}: ${UNRESOLVED_PCT_NOTE}. The percentage ` +
      "is stored and the app shows it with 'no TM set'; the load resolves " +
      "the moment a TM exists." + futureNote,
  };
}

/** Insert rows for one day. Positions are renumbered from the array order:
 *  the caller's intent is the ORDER they listed, and a hand-written position
 *  gap or duplicate would silently reshape the day. */
export function prescriptionRows(
  ownerId: string,
  plannedWorkoutId: string,
  prescriptions: Prescription[],
): Record<string, unknown>[] {
  return prescriptions.map((p, i) => {
    // The authored load goes through the one derivation shared with the PWA
    // (lib/setLoad.ts, byte-identical to pwa/src/lib/setLoad.ts), so load_kg,
    // load_entry and the authored pair agree with the database rule exactly.
    // The old inline Math.round on a float product disagreed with Postgres
    // numeric on rounding ties and on values with more than 3 decimals.
    let built: ReturnType<typeof buildSetLoad> | null = null;
    if (p.load) {
      try {
        built = buildSetLoad({
          typedValue: p.load.value,
          typedUnit: p.load.unit,
          loadEntry: p.load.entry,
        });
      } catch (e) {
        if (e instanceof LoadIntegrityError) {
          throw new ToolError(`Prescription ${i + 1}: ${e.message}`);
        }
        throw e;
      }
    }
    return {
    user_id: ownerId,
    planned_workout_id: plannedWorkoutId,
    exercise_id: p.exercise_id,
    position: i,
    sets: p.sets,
    reps_min: p.reps_min,
    reps_max: p.reps_max,
    load_kg: built
      ? built.load_kg
      : p.load_kg == null
      ? null
      : Math.round(p.load_kg * 100) / 100,
    load_pct_tm: p.load_pct_tm ?? null,
    load_entry: built?.load_entry ?? p.load_entry ?? null,
    entered_load: built?.entered_load ?? null,
    entered_unit: built?.entered_unit ?? null,
    rest_seconds: p.rest_seconds ?? null,
    notes: p.notes ?? null,
    superset_group: p.superset_group ?? null,
    section: p.section ?? null,
    // ALWAYS present, never omitted. These were spread in only when the caller
    // said something, on the theory that leaving the key out lets the column
    // default ('working', 'reps') apply and keeps "the coach did not say" out
    // of the write path. True for one row. False for the ARRAY both tools
    // send: PostgREST builds a bulk insert from the union of every row's keys
    // and fills a row's missing key with NULL, not with the default. So a day
    // with one explicit 'warmup' activation and eight unset rows wrote eight
    // explicit nulls into a NOT NULL column — three 500s on a real user's
    // "Lower + Activation" day, 2026-09-05, request 55debbe7 — and any day
    // that mixed a 'done' tick with 'reps' rows would have failed the same
    // way. The default never preserved "unsaid" anyway: the DB stores
    // 'working' either way. Explicit here, homogeneous keys, no surprise.
    set_type: p.set_type ?? "working",
    tracking: p.tracking ?? "reps",
    // Same rule, and the reason it is spelled out: role is nullable, so a
    // missing key would land as NULL anyway, but only by the accident that
    // its default happens to be null too. Every row names every column.
    role: p.role ?? null,
    // #143: the coach's target RPE, null when none was written. Emitted on
    // every row for the same reason as role.
    target_rpe: p.target_rpe ?? null,
    };
  });
}
