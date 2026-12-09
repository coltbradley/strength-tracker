// Exercise library management: Claude can add and modify exercises. The SEEDED
// library (free-exercise-db + curated) is shared by everyone; a CUSTOM entry
// belongs to the person who made it, via the exercise_owners side table. These
// are the only MCP write tools touching a table that is not itself user-scoped,
// so three rules keep it safe:
//  - add_exercise writes source='custom' in one service-only database
//    transaction that also claims the row for the caller. Re-running the
//    free-exercise-db seed can never clobber it (that seed only updates its
//    own rows), and another authenticated caller cannot claim it in between.
//  - update_exercise flips a seeded row to 'edited' on edit for the same
//    reason: an edited row must survive upstream re-seeds. 'edited' is still
//    a SHARED row — only 'custom' is private — so fixing a typo in the shared
//    library does not take the movement away from everybody else.
//  - a custom exercise someone else owns does not exist as far as this caller
//    is concerned. The service role bypasses RLS, so that has to be enforced
//    HERE; the database policy only covers the PWA path.
// Separately, a shared row (any source but 'custom') is changed only by a
// caller named in the LIBRARY_EDITORS secret, which names nobody by default
// (ST-20, lib/libraryEditors.ts). update_exercise is the one MCP path that
// writes a shared row; delete_exercise refuses them all and add_exercise only
// ever inserts a custom one.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { canSeeExercise, must } from "../lib/db.ts";
import {
  guard,
  jsonResult,
  refuseIfEphemeral,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import { assertMayEditLibraryRow } from "../lib/libraryEditors.ts";
import { trimmedSingleLineName } from "../lib/writeValidation.ts";

/** An exercise plus its owner row, if it has one (seeded rows do not). */
interface ExerciseLookup {
  id: string;
  name: string;
  source: string;
  exercise_owners: { user_id: string }[] | { user_id: string } | null;
}

/**
 * Refuse to act on a custom exercise belonging to somebody else, and say the
 * same thing as "no such exercise" -- confirming that an id exists but is
 * another person's is itself a leak.
 *
 * Whether the caller can see the row is `canSeeExercise`, the one visibility
 * rule in lib/db.ts, never a second copy of it here that could drift (#168).
 * That rule treats a custom row with NO owner as not-mine too. That
 * combination only arises if a claim failed midway, and quietly letting
 * anyone edit it is the wrong recovery.
 */
function assertVisible(row: ExerciseLookup, userId: string, id: string): void {
  if (canSeeExercise(row, userId)) return;
  throw new ToolError(
    `No exercise with id '${id}'. Use search_exercises to find the right slug.`,
  );
}

// Vocabulary from free-exercise-db; the PWA filters on these exact strings
// (e.g. equipment 'barbell'/'machine' turns on the plate calculator).
const MUSCLES = [
  "abdominals",
  "abductors",
  "adductors",
  "biceps",
  "calves",
  "chest",
  "forearms",
  "glutes",
  "hamstrings",
  "lats",
  "lower back",
  "middle back",
  "neck",
  "quadriceps",
  "shoulders",
  "traps",
  "triceps",
] as const;

const EQUIPMENT = [
  "barbell",
  "dumbbell",
  "kettlebells",
  "machine",
  "cable",
  "bands",
  "body only",
  "medicine ball",
  "exercise ball",
  "e-z curl bar",
  "foam roll",
  "other",
] as const;

const CATEGORIES = [
  "strength",
  "stretching",
  "plyometrics",
  "powerlifting",
  "olympic weightlifting",
  "cardio",
] as const;

const fieldSchemas = {
  name: trimmedSingleLineName(80, "name").describe(
    "Display name, e.g. 'Pallof Press'.",
  ),
  primary_muscles: z
    .array(z.enum(MUSCLES))
    .min(1)
    .describe("Primary muscles worked."),
  secondary_muscles: z
    .array(z.enum(MUSCLES))
    .default([])
    .describe("Secondary muscles worked."),
  equipment: z
    .enum(EQUIPMENT)
    .describe(
      "Equipment. 'barbell' and 'machine' enable the app's plate calculator.",
    ),
  mechanic: z.enum(["compound", "isolation"]).optional(),
  force: z.enum(["push", "pull", "static"]).optional(),
  category: z.enum(CATEGORIES).default("strength"),
  level: z.enum(["beginner", "intermediate", "expert"]).default("intermediate"),
  instructions: z
    .array(z.string().min(1))
    .max(20)
    .optional()
    .describe(
      "Numbered how-to steps, in order. On update_exercise this is only " +
        "accepted for a row this caller owns with source='custom' — the " +
        "seeded and 'edited' rows are a SHARED library every other " +
        "account's coach reads through search_exercises and the plan; use " +
        "set_exercise_note for a private cue on any exercise instead.",
    ),
};

/**
 * Only a caller-owned 'custom' row may have its instructions rewritten here.
 * The seeded library ('free-exercise-db', 'curated') and an 'edited' row
 * (still shared, per CLAUDE.md) are read by every other account's coach
 * through search_exercises, get_program and the per-turn context block, so
 * rewriting their how-to steps is a write nobody else can see happening,
 * flowing straight into other people's model context — the same reasoning
 * that keeps renaming a shared exercise off the table. A private cue on ANY
 * exercise, shared or custom, belongs in set_exercise_note instead. Pure, and
 * exported for the test.
 */
export function assertInstructionsAllowed(source: string): void {
  if (source === "custom") return;
  throw new ToolError(
    `instructions can only be set on a custom exercise you own (this one is ` +
      `'${source}', a shared library row). Use set_exercise_note for a ` +
      "private cue instead.",
  );
}

export function registerManageExercises(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "add_exercise",
    {
      title: "Add exercise",
      description:
        "Add an exercise to the shared library (source='custom'). Search first " +
        "with search_exercises — near-duplicates confuse history and prefill. " +
        "The id slug is derived from the name (e.g. 'Pallof Press' -> " +
        "'Pallof_Press') unless given explicitly.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        id: z
          .string()
          .regex(/^[0-9a-zA-Z_-]+$/)
          .optional()
          .describe(
            "Id slug. Defaults to the name with spaces as underscores.",
          ),
        ...fieldSchemas,
      },
    },
    (args) =>
      guard(ctx, "add_exercise", async () => {
        // Accents fold to ASCII first ("Écarté" -> "Ecarte"). A name with no
        // Latin letters at all would otherwise collapse to "_" and collide
        // with the next such name from ANY account, since ids are global.
        const derived = args.name
          .normalize("NFKD")
          .replace(/\p{M}/gu, "")
          .replace(/[^0-9a-zA-Z]+/g, "_");
        const id = args.id ?? derived;
        if (
          !/^[0-9a-zA-Z_-]+$/.test(id) ||
          (args.id === undefined && !/[0-9a-zA-Z]/.test(derived))
        ) {
          throw new ToolError(
            `Derived id '${id}' is not a valid slug; pass id explicitly.`,
          );
        }
        const { error } = await db.client.rpc("add_custom_exercise", {
          p_owner_id: db.ownerId,
          p_id: id,
          p_name: args.name,
          p_primary_muscles: args.primary_muscles,
          p_secondary_muscles: args.secondary_muscles,
          p_equipment: args.equipment,
          p_mechanic: args.mechanic ?? null,
          p_force: args.force ?? null,
          p_category: args.category,
          p_level: args.level,
          p_instructions: args.instructions ?? [],
        });
        if (error) {
          if (error.code === "23505") {
            // Deliberately neutral: the id is in one global space, so "already
            // exists" would confirm that another account owns it. A caller who
            // meant an existing movement finds it with search_exercises.
            throw new ToolError(
              `Exercise id '${id}' is not available. Pass a different id ` +
                "(or search_exercises if you meant an existing exercise).",
            );
          }
          throw new Error(`add custom exercise: ${error.message}`);
        }
        return jsonResult({ id, name: args.name, source: "custom" });
      }),
  );

  server.registerTool(
    "update_exercise",
    {
      title: "Update exercise",
      description:
        "Update fields on an existing exercise. Only the fields passed are " +
        "changed. Your own custom exercises are always editable. A shared " +
        "library row (any source but 'custom') can be changed only by a " +
        "library editor the operator has named; anyone else is refused and " +
        "nothing changes. Editing a seeded row ('free-exercise-db' or " +
        "'curated') re-tags it source='edited' so re-seeds never revert the " +
        "edit; it stays a shared library row. The id " +
        "itself cannot change (history references it), and exercises cannot " +
        "be deleted (logged sets reference them) — rename or repurpose instead. " +
        "instructions is refused on anything but a custom exercise you own " +
        "(see its own description) — use set_exercise_note for a private cue " +
        "on a shared row instead.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: true,
        openWorldHint: false,
      },
      inputSchema: {
        id: z
          .string()
          .min(1)
          .describe("Exercise id slug (from search_exercises)."),
        name: fieldSchemas.name.optional(),
        primary_muscles: fieldSchemas.primary_muscles.optional(),
        secondary_muscles: z.array(z.enum(MUSCLES)).optional(),
        equipment: fieldSchemas.equipment.optional(),
        mechanic: z.enum(["compound", "isolation"]).nullable().optional(),
        force: z.enum(["push", "pull", "static"]).nullable().optional(),
        category: z.enum(CATEGORIES).optional(),
        level: z.enum(["beginner", "intermediate", "expert"]).optional(),
        instructions: fieldSchemas.instructions,
      },
    },
    (args) =>
      guard(ctx, "update_exercise", async () => {
        refuseIfEphemeral(ctx, "edit the exercise library");
        const existing = must(
          await db.client
            .from("exercises")
            .select("id, name, source, exercise_owners(user_id)")
            .eq("id", args.id),
          "exercise lookup",
        ) as ExerciseLookup[];
        if (existing.length === 0) {
          throw new ToolError(
            `No exercise with id '${args.id}'. Use search_exercises to find ` +
              "the right slug, or add_exercise to create it.",
          );
        }
        assertVisible(existing[0], db.ownerId, args.id);

        // ST-20: a shared row needs a listed library editor; the default list
        // names nobody. After the visibility check (another account's custom
        // row stays unknown) and before anything is written.
        assertMayEditLibraryRow(args.id, existing[0].source, db.ownerId);

        const patch: Record<string, unknown> = {};
        for (
          const key of [
            "name",
            "primary_muscles",
            "secondary_muscles",
            "equipment",
            "mechanic",
            "force",
            "category",
            "level",
          ] as const
        ) {
          if (args[key] !== undefined) patch[key] = args[key];
        }
        if (args.instructions !== undefined) {
          assertInstructionsAllowed(existing[0].source);
          patch.instructions = args.instructions;
        }
        if (Object.keys(patch).length === 0) {
          throw new ToolError("Pass at least one field to change.");
        }
        // Edited rows must survive a re-seed: both the free-exercise-db and
        // curated seeds only update rows still carrying their own source tag.
        //
        // 'edited', NOT 'custom'. Re-tagging a shared row 'custom' made it
        // private — and private to nobody, because the claim trigger fires on
        // insert and this path is the service role, which has no auth.uid().
        // The row became readable by no one and took every prescription naming
        // it out of the plan. See 20260901010000_edited_exercise_source.sql.
        // A custom row stays custom; its owner is not disturbed by an edit.
        if (existing[0].source !== "custom") patch.source = "edited";
        // Audit trail only: the service role has no auth.uid(), so the
        // trigger cannot name who edited. Nothing may branch on this column.
        patch.updated_by = db.ownerId;

        const { error } = await db.client
          .from("exercises")
          .update(patch)
          .eq("id", args.id);
        if (error) throw new Error(`update exercise: ${error.message}`);

        return jsonResult({
          id: args.id,
          updated: Object.keys(patch),
          previous_source: existing[0].source,
        });
      }),
  );

  server.registerTool(
    "delete_exercise",
    {
      title: "Delete exercise",
      description:
        "Delete a CUSTOM exercise that nothing references (no sets, " +
        "prescriptions, training maxes, or goals) — cleanup for mistaken " +
        "add_exercise calls. Seeded exercises ('free-exercise-db'/'curated') " +
        "can't be deleted (re-seeding restores them), and any referenced " +
        "exercise is protected: history is never orphaned.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: true,
        openWorldHint: false,
      },
      inputSchema: {
        id: z.string().min(1).describe("Exercise id slug to delete."),
      },
    },
    (args) =>
      guard(ctx, "delete_exercise", async () => {
        refuseIfEphemeral(ctx, "delete an exercise");
        const existing = must(
          await db.client
            .from("exercises")
            .select("id, name, source, exercise_owners(user_id)")
            .eq("id", args.id),
          "exercise lookup",
        ) as ExerciseLookup[];
        if (existing.length === 0) {
          throw new ToolError(`No exercise with id '${args.id}'.`);
        }
        assertVisible(existing[0], db.ownerId, args.id);
        if (existing[0].source !== "custom") {
          throw new ToolError(
            `'${args.id}' is a seeded exercise (source ` +
              `'${existing[0].source}') — deleting it would just be undone ` +
              "by the next re-seed. Only custom exercises can be deleted.",
          );
        }
        const { error } = await db.client
          .from("exercises")
          .delete()
          .eq("id", args.id);
        if (error) {
          // FK restraint = something references it; that's the guarantee
          if (error.code === "23503") {
            throw new ToolError(
              `'${args.id}' is referenced by logged sets, prescriptions, ` +
                "training maxes, or goals — it cannot be deleted. A goal " +
                "(including one pinned in the app's Record tab) blocks it " +
                "until it is removed there. Otherwise rename it with " +
                "update_exercise instead.",
            );
          }
          throw new Error(`delete exercise: ${error.message}`);
        }
        return jsonResult({
          deleted: true,
          id: args.id,
          name: existing[0].name,
        });
      }),
  );
}
