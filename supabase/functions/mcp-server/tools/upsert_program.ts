import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  guard,
  isConfirmChangeRefusal,
  jsonResult,
  refuseIfEphemeral,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import { formatRepRange, humanKg } from "../lib/format.ts";
import { assertIsoDate } from "../lib/dates.ts";
import {
  AUTHORED_BY,
  AUTHORED_BY_DESCRIPTION,
  checkProgramDays,
  guardrailReview,
  guardrailSummary,
} from "../lib/guardrails.ts";
import {
  assertExercisesExist,
  assertSupersetGroups,
  prescriptionRows,
  prescriptionSchema,
  resolveTrainingMaxes,
} from "../lib/prescriptions.ts";

export const MAX_PROGRAM_WRITE_DAYS = 366;
export const MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY = 100;
export const MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL = 10_000;

const workoutSchema = z.object({
  day_index: z
    .number()
    .int()
    .min(0)
    .describe(
      "Day within the program, 0-based. Unique per program. When the write " +
        "ADDS days to a phase's existing program (see phase_id), these are " +
        "offset past the program's last day and the result reports the map.",
    ),
  label: z
    .string()
    .min(1)
    .max(60)
    .describe("Human label, e.g. 'Day 1 - Squat'.")
    .optional(),
  notes: z
    .string()
    .max(300)
    .optional()
    .describe(
      "The coach's OWN words for the day, brief (cues, intent). This renders " +
        "prominently on the user's phone mid-workout — do NOT store parse " +
        "caveats, omission lists, or assumptions here; report those in chat " +
        "instead.",
    ),
  scheduled_date: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/)
    .optional()
    .describe(
      "Calendar date (YYYY-MM-DD) this workout is planned for. The app only " +
        "lets the user START a workout on its scheduled date, so set real " +
        "dates when the user says which days they train. Omit when unknown — " +
        "the user can schedule and move days in the app.",
    ),
  prescriptions: z
    .array(prescriptionSchema)
    .min(1)
    .max(MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY)
    .describe(
      `Ordered prescriptions for this day (maximum ${MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY}).`,
    ),
});

export const programSchema = z.object({
  name: z
    .string()
    .min(1)
    .max(120)
    .describe(
      "Program name, e.g. 'Block 3 - Strength'. Short: it is the handle the " +
        "user and every other tool refer to this program by, and it is what " +
        "upsert_program matches on when replacing an unconfirmed draft.",
    ),
  source_note: z
    .string()
    .max(120)
    .optional()
    .describe(
      "Provenance in a few words, e.g. 'coach screenshot 2026-08-25'. Not " +
        "shown in the app's main flow — keep parse commentary out of it.",
    ),
  workouts: z
    .array(workoutSchema)
    .min(1)
    .max(MAX_PROGRAM_WRITE_DAYS)
    .describe(
      `The program's training days (maximum ${MAX_PROGRAM_WRITE_DAYS} per submitted payload).`,
    ),
}).superRefine((program, refinement) => {
  const count = program.workouts.reduce(
    (total, workout) => total + workout.prescriptions.length,
    0,
  );
  if (count > MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL) {
    refinement.addIssue({
      code: "custom",
      path: ["workouts"],
      message:
        `The submitted program has ${count} prescriptions; the maximum is ` +
        `${MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL} total.`,
    });
  }
});

export type Program = z.infer<typeof programSchema>;

// Loads are stored as totals; the summary echoes the per-side number too, so
// the user reviewing the parse sees the figure their coach actually wrote.
function kgLabel(
  totalKg: number,
  entry: "total" | "per_side" | undefined,
): string {
  if (entry !== "per_side") return `${totalKg} kg`;
  return `${humanKg(totalKg / 2)} kg x 2 (${totalKg} kg total)`;
}

function loadLabel(
  rx: Program["workouts"][number]["prescriptions"][number],
  tms: Map<string, number>,
): string {
  if (rx.load != null) {
    return `${rx.load.value} ${rx.load.unit}${rx.load.entry === "per_side" ? "/side" : ""}`;
  }
  if (rx.load_kg != null) return kgLabel(rx.load_kg, rx.load_entry);
  if (rx.load_pct_tm != null) {
    const tm = tms.get(rx.exercise_id);
    const resolved =
      tm != null
        ? ` (~${kgLabel(
            Math.round((rx.load_pct_tm / 100) * tm * 10) / 10,
            rx.load_entry,
          )})`
        : "";
    return `${rx.load_pct_tm}% TM${resolved}`;
  }
  return "by feel";
}

/** The review table. `dayIndexOf` is identity for a new program and the
 *  offset map when days were added to an existing one, so the table shows
 *  the indexes that were actually written. */
function summaryTable(
  program: Program,
  tms: Map<string, number>,
  dayIndexOf: (w: Program["workouts"][number]) => number,
): string[] {
  const lines = [
    "| Day | Date | Label | Section | # | Exercise | SS | Type | Role | Sets x Reps | Load | RPE | Rest |",
    "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
  ];
  for (const w of [...program.workouts].sort(
    (a, b) => a.day_index - b.day_index,
  )) {
    // Array order IS the order written, so the review table shows it
    // rather than re-sorting by a field that no longer exists.
    for (const [position, p] of w.prescriptions.entries()) {
      lines.push(
        `| ${dayIndexOf(w)} | ${w.scheduled_date ?? ""} | ${w.label ?? ""} ` +
          `| ${p.section ?? ""} | ${position} | ${p.exercise_id} ` +
          // The superset group is the thing most worth catching in
          // review: a mis-parsed A1/A2 pairing changes how the session is
          // actually performed, and it was written but never shown back.
          `| ${
            p.superset_group == null
              ? ""
              : String.fromCharCode(64 + p.superset_group)
          } ` +
          `| ${p.set_type ?? "working"} ` +
          `| ${p.role ?? ""} ` +
          `| ${
            p.tracking === "done"
              ? "tick"
              : p.tracking === "time"
              ? `${p.sets}x timed`
              : formatRepRange(p.sets, p.reps_min, p.reps_max)
          } ` +
          `| ${p.tracking === "done" ? "" : loadLabel(p, tms)} ` +
          // #143: the target the progression table will compare with, shown
          // back for review like every other number the athlete approves.
          `| ${p.target_rpe != null ? `@${p.target_rpe}` : ""} ` +
          `| ${p.rest_seconds != null ? `${p.rest_seconds}s` : ""} |`,
      );
    }
  }
  return lines;
}

interface PhaseLookupRow {
  id: string;
  name: string;
  training_plans:
    | { id: string; confirmed_at: string | null; superseded_at: string | null }
    | {
        id: string;
        confirmed_at: string | null;
        superseded_at: string | null;
      }[]
    | null;
}

export function registerUpsertProgram(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "upsert_program",
    {
      title: "Upsert program",
      description:
        "Write a training program (workouts + prescriptions) parsed from coach " +
        "programming. For each direct load, use load:{value,unit,entry} with " +
        "the coach's exact number and unit. Examples: 225 lb barbell is " +
        "{value:225,unit:'lb',entry:'total'}, 100 kg cable stack is " +
        "{value:100,unit:'kg',entry:'total'}, and 30 lb dumbbells each is " +
        "{value:30,unit:'lb',entry:'per_side'}. Never convert screenshot loads " +
        "to unitless numbers. Use load_pct_tm for 60% TM. The program lands UNCONFIRMED and is not " +
        "used by the app until confirm_program is called after the user approves " +
        "it in chat. If an unconfirmed program with the same name already exists " +
        "it is replaced (safe to iterate on a parse); confirmed programs are " +
        "never touched. Every exercise_id must exist (use search_exercises). " +
        "A %TM prescription with no current training max is written as " +
        "written and listed under unresolved_pct in the result: propose the " +
        "TM from the first session with set_training_max rather than turning " +
        "the percentage into prose.\n\n" +
        "When the user has a training plan (get_training_plan), pass the " +
        "current phase's id as phase_id. If a live program is already filed " +
        "under that phase, the days are ADDED to it instead of a second " +
        "program being created — one program per phase, not one per " +
        "screenshot. Adding days to a CONFIRMED program is live on the " +
              "calendar at once and needs confirm_change=true after the user's " +
              "approval in chat, like editing a day.\n\n" +
        `Each submitted payload is limited to ${MAX_PROGRAM_WRITE_DAYS} days, ` +
        `${MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY} prescriptions per day, ` +
        `and ${MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL} prescriptions total. ` +
        "This bounds a single write request; get_program still pages and " +
        "returns existing longer programs.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        program: programSchema.describe("The full program to write."),
        phase_id: z
          .string()
          .guid()
          .optional()
          .describe(
            "The plan phase this program belongs to, from get_training_plan " +
              "(the context block names the current one). With it, days join " +
              "the phase's existing live program when there is one; without " +
              "it, a new program is created and filed under nothing.",
          ),
        confirm_change: z
          .boolean()
          .default(false)
          .describe(
            "Only consulted when phase_id names a phase whose live program " +
              "is CONFIRMED: adding days to it changes the user's calendar " +
              "immediately. Set it only after the user approved these " +
              "specific days in chat, in their own words.",
          ),
        operation_id: z
          .string()
          .guid()
          .optional()
          .describe(
            "Optional stable UUID for retrying this exact write after an ambiguous response. Reuse it only with the identical program, phase, and approval flag.",
          ),
        authored_by: z.enum(AUTHORED_BY).default("claude").describe(AUTHORED_BY_DESCRIPTION),
      },
    },
    (args) =>
      guard(ctx, "upsert_program", async () => {
        if (args.confirm_change) {
          refuseIfEphemeral(ctx, "confirm a live plan change");
        }
        const program = args.program;

        // Structural checks the DB would otherwise reject with an opaque 500.
        const dayIndexes = program.workouts.map((w) => w.day_index);
        if (new Set(dayIndexes).size !== dayIndexes.length) {
          throw new ToolError(
            "Duplicate day_index values in program.workouts.",
          );
        }
        // A regex proves SHAPE, not that the date exists: 2026-02-30 and
        // 2026-13-01 both match ^\d{4}-\d{2}-\d{2}$ and then arrive at
        // Postgres as an opaque date-out-of-range error, which the guard turns
        // into "Unexpected server error" — a generic 500 for what is really a
        // typo the model could fix on the next call. assertIsoDate names the
        // parameter and the value.
        for (const [i, w] of program.workouts.entries()) {
          if (w.scheduled_date !== undefined) {
            assertIsoDate(
              w.scheduled_date,
              `program.workouts[${i}].scheduled_date`,
            );
          }
        }

        // A superset group with one member is a pairing that lost its other
        // half somewhere in the parse. Checked per day, because that is the
        // scope the group has.
        for (const w of program.workouts) {
          assertSupersetGroups(w.prescriptions, `day ${w.day_index}`);
        }

        // Every exercise_id must exist AND be one this caller can see.
        //
        // This ran as a bare existence check, and the service role bypasses
        // RLS, so another account's custom exercise passed it, was written
        // into the program, and came back out of get_program by name. Slugs
        // are derived from names, so they are guessable rather than secret.
        // Both validations are shared with update_planned_workout, so an
        // exercise or a %TM that fails here fails there identically.
        const allRx = program.workouts.flatMap((w) => w.prescriptions);
        await assertExercisesExist(db, allRx);
        const tmRes = await resolveTrainingMaxes(db, allRx);
        const tms = tmRes.tms;

        // The guardrails engine (ST-97): lower-body volume in the days before
        // an A race. Refused for Claude's own programs; a human coach's is
        // written as the coach wrote it, with the warning.
        const guardrails = await checkProgramDays(db, program.workouts, args.authored_by);

        // The phase, when given, must be this user's and on the LIVE plan. A
        // phase of a superseded plan is history; filing new days under it
        // would hide them from get_training_plan, which reads the live plan.
        let phase: {
          id: string;
          name: string;
          plan_confirmed: boolean;
        } | null = null;
        // The program already filed under that phase, if any: the write adds
        // days to it rather than creating a second one.
        let target: {
          id: string;
          name: string;
          confirmed_at: string | null;
        } | null = null;
        if (args.phase_id !== undefined) {
          const rows = must(
            await db.client
              .from("plan_phases")
              .select(
                "id, name, training_plans!inner(id, confirmed_at, superseded_at)",
              )
              .eq("user_id", db.ownerId)
              .eq("id", args.phase_id),
            "phase lookup",
          ) as unknown as PhaseLookupRow[];
          if (rows.length === 0) {
            throw new ToolError(
              `No plan phase with id ${args.phase_id} belongs to this user. ` +
                "Call get_training_plan for the current phase ids.",
            );
          }
          const row = rows[0];
          const plan = Array.isArray(row.training_plans)
            ? row.training_plans[0]
            : row.training_plans;
          if (!plan) {
            throw new ToolError(
              `Phase ${row.id} has no plan. Nothing to file under.`,
            );
          }
          if (plan.superseded_at !== null) {
            throw new ToolError(
              `Phase "${row.name}" (${row.id}) belongs to a plan superseded on ` +
                `${plan.superseded_at}. Call get_training_plan for the live ` +
                "plan's phase ids and file under one of those.",
            );
          }
          phase = {
            id: row.id,
            name: row.name,
            plan_confirmed: plan.confirmed_at !== null,
          };

          const filed = must(
            await db.client
              .from("programs")
              .select("id, name, confirmed_at")
              .eq("user_id", db.ownerId)
              .eq("phase_id", row.id)
              .is("discarded_at", null)
              .order("created_at", { ascending: false }),
            "programs by phase",
          ) as { id: string; name: string; confirmed_at: string | null }[];
          if (filed.length > 0) {
            target = filed[0];
            if (target.confirmed_at !== null && !args.confirm_change) {
              throw new ToolError(
                `Phase "${row.name}" already has a live program, ` +
                  `'${target.name}' (${target.id}), and it is CONFIRMED — the ` +
                  "plan the user is following, so days added to it land on " +
                  "their calendar the moment they are written. Show them the " +
                  "days you intend to add, get their approval in chat, then " +
                  "retry with confirm_change=true. To change a day that is " +
                  "already there, use update_planned_workout instead.",
              );
            }
          }
        }

        const operationId = args.operation_id ?? crypto.randomUUID();
        // Stored with the program (it lands unconfirmed): the claimed
        // authorship and the warnings, which the confirm card shows the
        // athlete before they say yes.
        const review = guardrailReview(guardrails, args.authored_by);
        const writePayload = {
          ...program,
          ...(review === null ? {} : { guardrail_review: review }),
          // Keep the validated caller request beside resolved row values.
          // On a retry, changed training-max data must not turn the same
          // request UUID into a different operation.
          request: program,
          workouts: program.workouts.map((w) => ({
            ...w,
            prescriptions: prescriptionRows(
              db.ownerId,
              "00000000-0000-4000-8000-000000000000",
              w.prescriptions,
            ),
          })),
        };
        const writeRes = await db.client.rpc("write_program_atomic", {
          p_user_id: db.ownerId,
          p_operation_id: operationId,
          p_phase_id: args.phase_id ?? null,
          p_confirm_change: args.confirm_change,
          p_program: writePayload,
        });
        // A phase append re-checks confirm_change under the program lock. The
        // pre-check above passed, so the phase's program was confirmed in
        // between (ST-191).
        if (writeRes.error && isConfirmChangeRefusal(writeRes.error)) {
          throw new ToolError(
            `The live program for this phase was confirmed after this write ` +
              "was checked, so days added to it would land on the user's " +
              "calendar the moment they are written. Nothing was written. " +
              "Show them the days you intend to add, get their approval in " +
              "chat, then retry with confirm_change=true.",
          );
        }
        const written = must(writeRes, "write program atomically") as {
          program_id: string;
          name: string;
          confirmed: boolean;
          added_to_existing: boolean;
          phase_id: string | null;
          phase_name?: string;
          phase_confirmed?: boolean;
          phase_filed_count?: number;
          workouts: number;
          day_index_map: { given: string | number; written: number; planned_workout_id: string }[];
          replayed: boolean;
          replaced_unconfirmed: number;
          confirmed_same_name?: number;
        };
        const indexByInput = new Map(
          written.day_index_map.map((entry) => [Number(entry.given), entry.written]),
        );
        const lines = [
          written.added_to_existing
            ? `## Days added to: ${written.name}`
            : `## Program written: ${program.name}`,
          "",
          ...summaryTable(program, tms, (w) => indexByInput.get(w.day_index) ?? w.day_index),
        ];
        if (written.phase_id && written.phase_name) {
          lines.push(
            "",
            `Filed under plan phase "${written.phase_name}"` +
              (written.phase_confirmed ? "." : ". The plan itself is not confirmed yet."),
          );
        }
        if (written.added_to_existing) {
          lines.push(
            "",
            `The submitted name '${program.name}' was not used; this phase already has '${written.name}'.`,
          );
        }
        if ((written.phase_filed_count ?? 0) > 1) {
          lines.push(
            "",
            `${written.phase_filed_count} live programs are filed under this phase; the days went to the newest.`,
          );
        }
        lines.push(
          "",
          written.confirmed
            ? "The program is CONFIRMED, so these days are live on the user's calendar now."
            : `This program is UNCONFIRMED. Review it with the user; after explicit approval in chat, call confirm_program with program_id ${written.program_id}.`,
        );
        if (tmRes.note !== null) lines.push("", `Unresolved %TM: ${tmRes.note}`);
        if ((written.confirmed_same_name ?? 0) > 0) {
          lines.push("", `${written.confirmed_same_name} CONFIRMED program(s) with the same name were left untouched.`);
        }
        if (written.replayed) lines.push("", "This is the confirmed result of the earlier identical operation.");
        if (guardrails !== null && guardrailSummary(guardrails).warnings.length > 0) {
          lines.push("", "Guardrail warnings (tell the athlete):", ...guardrailSummary(guardrails).warnings.map((w) => `- ${w}`));
        }
        if (args.authored_by === "human_coach") {
          lines.push(
            "",
            "authored_by 'human_coach' is recorded with this program as your claim. The athlete sees it, and any warning, on the confirm card and attests that it is their coach's program.",
          );
        }

        return jsonResult(
          {
            operation_id: operationId,
            program_id: written.program_id,
            name: written.name,
            confirmed: written.confirmed,
            added_to_existing: written.added_to_existing,
            phase: written.phase_id ? { id: written.phase_id, name: written.phase_name ?? phase?.name ?? "" } : null,
            replaced_unconfirmed: written.replaced_unconfirmed,
            workouts: written.workouts,
            day_index_map: written.day_index_map,
            prescriptions: program.workouts.reduce((n, w) => n + w.prescriptions.length, 0),
            unresolved_pct: tmRes.unresolved_pct,
            ...(tmRes.note === null ? {} : { unresolved_pct_note: tmRes.note }),
            replayed: written.replayed,
            ...(guardrails === null && review === null
              ? {}
              : {
                guardrails: guardrails === null
                  ? { warnings: [], authored_by: args.authored_by }
                  : guardrailSummary(guardrails, args.authored_by),
              }),
          },
          lines.join("\n"),
        );

      }),
  );
}
