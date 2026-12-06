import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import { chunk } from "../lib/chunk.ts";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  guard,
  jsonResult,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import { safeFilterTerm } from "../lib/filters.ts";

/** Candidates ranked before the cut to `limit`. */
const CANDIDATE_CAP = 300;
/** Recent rows per candidate chunk, plus one probe row to prove truncation. */
const TRAINED_SET_CAP = 400;

export function registerSearchExercises(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "search_exercises",
    {
      title: "Search exercises",
      description:
        "Search the global exercise library (800+ entries from free-exercise-db) by " +
        "name or id slug, optionally filtered by equipment and primary muscle. Use " +
        "this to find the exact exercise_id required by every other tool. Ids are " +
        "slugs like 'Barbell_Squat'.\n\n" +
        "Each result carries the user's NOTES on that movement when they have " +
        "any: `note` is the standing cue that applies every time (a " +
        "restriction, a setup detail), and `recent_set_notes` is what they " +
        "actually wrote while lifting it. Read them before programming the " +
        "exercise — 'left shoulder does not like this angle' is the difference " +
        "between a good prescription and one they will skip.",
      inputSchema: {
        query: z
          .string()
          .min(1)
          .describe(
            "Substring to match against exercise name or id slug, case-insensitive (e.g. 'bench press').",
          ),
        equipment: z
          .string()
          .optional()
          .describe(
            "Exact equipment filter (e.g. 'barbell', 'dumbbell', 'body only', 'cable', 'machine').",
          ),
        muscle: z
          .string()
          .optional()
          .describe(
            "Primary muscle filter (e.g. 'quadriceps', 'chest', 'lats', 'hamstrings').",
          ),
        limit: z
          .number()
          .int()
          .min(1)
          .max(50)
          .default(20)
          .describe("Max results to return. Default 20, max 50."),
      },
      annotations: {
        readOnlyHint: true,
        destructiveHint: false,
        openWorldHint: false,
      },
    },
    (args) =>
      guard(ctx, "search_exercises", async () => {
        // Strip everything reserved by the PostgREST or() grammar so user
        // input cannot break the filter. This used to miss `"` and `\`, and an
        // unbalanced quote made PostgREST fail to parse the filter at all —
        // surfacing to the model as "Unexpected server error" and to the logs
        // as an error with a stack trace. See lib/filters.ts.
        const q = safeFilterTerm(args.query);
        if (q === "") {
          throw new ToolError(
            `Search query '${args.query}' has no searchable characters — it is ` +
              "punctuation the exercise-name filter cannot use. Search for a " +
              "word from the movement's name, e.g. 'bench press'.",
          );
        }
        const slugQ = q.replace(/\s+/g, "_");

        // The seeded library is shared; a CUSTOM exercise belongs to one
        // person. This runs as the service role, which bypasses RLS, so the
        // scoping is explicit here or it does not happen: without it every
        // caller would see everyone's custom lifts.
        const owned = must(
          await db.client
            .from("exercise_owners")
            .select("exercise_id")
            .eq("user_id", db.ownerId),
          "own custom exercises",
        ) as { exercise_id: string }[];
        const mine = owned.map((o) => o.exercise_id);

        let query = db.client
          .from("exercises")
          .select("id, name, primary_muscles, equipment, mechanic, category")
          .or(`name.ilike.%${q}%,id.ilike.%${slugQ}%`)
          .or(
            mine.length > 0
              ? `source.neq.custom,id.in.(${mine.join(",")})`
              : "source.neq.custom",
          );
        if (args.equipment) query = query.eq("equipment", args.equipment);
        if (args.muscle) {
          query = query.contains("primary_muscles", [args.muscle]);
        }

        // Rank BEFORE cutting. Cutting to `limit` alphabetically first meant a
        // broad term ("press", "squat") could push the variant the lifter
        // actually trains past the page, so the model picked an untrained
        // twin and split their history (MCP-6). Pull a wider candidate page,
        // rank it, then take `limit`.
        const candidates = must(
          await query.order("name").limit(CANDIDATE_CAP),
          "search exercises",
        ) as unknown as { id: string }[];
        const candidateIds = candidates.map((r) => r.id);

        // The seeded library carries a dozen near-identical variants of most
        // movements — eleven lateral raises, five bench presses — in
        // alphabetical order. Handing that back unranked is how a program ends
        // up prescribing three squats that are the same squat. What the lifter
        // has ACTUALLY trained is the signal: it is the movement they have a
        // bar loaded for, a history in, and a working weight for.
        const trained: { exercise_id: string; performed_at: string }[] = [];
        const historyCompleteByExercise = new Map<string, boolean>();
        for (const ids of chunk(candidateIds)) {
          const page = must(
            await db.client
              .from("v_live_sets")
              .select("exercise_id, performed_at")
              .eq("user_id", db.ownerId)
              .in("exercise_id", ids)
              .order("performed_at", { ascending: false })
              .order("exercise_id", { ascending: true })
              .order("id", { ascending: true })
              .range(0, TRAINED_SET_CAP),
            "trained exercises",
          ) as unknown as { exercise_id: string; performed_at: string }[];
          const complete = page.length <= TRAINED_SET_CAP;
          for (const id of ids) historyCompleteByExercise.set(id, complete);
          trained.push(...page.slice(0, TRAINED_SET_CAP));
        }

        const lastTrained = new Map<string, string>();
        const setCount = new Map<string, number>();
        for (const t of trained) {
          const prev = lastTrained.get(t.exercise_id);
          if (prev === undefined || t.performed_at > prev) {
            lastTrained.set(t.exercise_id, t.performed_at);
          }
          setCount.set(t.exercise_id, (setCount.get(t.exercise_id) ?? 0) + 1);
        }

        // Trained first, most recent first within that; everything else keeps
        // its name order behind them (Array.sort is stable).
        const rows = candidates
          .map((r) => ({ r, last: lastTrained.get(r.id) }))
          .sort((a, b) => {
            if (a.last && b.last) return b.last.localeCompare(a.last);
            if (a.last) return -1;
            if (b.last) return 1;
            return 0;
          })
          .slice(0, args.limit)
          .map((x) => x.r);

        // Notes travel WITH the exercise. Programming a movement without
        // seeing what the lifter has said about it is how a plan ends up
        // prescribing the thing their shoulder does not like — and making the
        // assistant fetch history per exercise to find that out is a round
        // trip it will usually skip. Only the returned rows need them.
        const ids = rows.map((r) => r.id);
        const [standing, setNotes] = ids.length === 0
          ? [[], []]
          : await Promise.all([
            must(
              await db.client
                .from("exercise_notes")
                .select("exercise_id, note")
                .eq("user_id", db.ownerId)
                .in("exercise_id", ids),
              "exercise notes",
            ) as unknown as { exercise_id: string; note: string }[],
            // The lifter's own words from the gym floor, newest first. Capped
            // hard: this is context for a decision, not a transcript.
            must(
              await db.client
                .from("set_notes")
                .select("note, updated_at, sets!inner(exercise_id)")
                .eq("user_id", db.ownerId)
                .in("sets.exercise_id", ids)
                .order("updated_at", { ascending: false })
                .limit(60),
              "set notes",
            ) as unknown as {
              note: string;
              updated_at: string;
              sets: { exercise_id: string };
            }[],
          ]);

        const standingBy = new Map(
          standing.map((n) => [n.exercise_id, n.note]),
        );
        const recentBy = new Map<string, string[]>();
        for (const n of setNotes) {
          const id = n.sets?.exercise_id;
          if (!id) continue;
          const list = recentBy.get(id) ?? [];
          if (list.length < 3) {
            list.push(n.note);
            recentBy.set(id, list);
          }
        }

        const enriched = rows.map((r) => {
          const note = standingBy.get(r.id);
          const recent = recentBy.get(r.id);
          const last = lastTrained.get(r.id);
          const historyComplete = historyCompleteByExercise.get(r.id) ?? true;
          return {
            ...r,
            trained: last !== undefined ? true : historyComplete ? false : null,
            training_history_complete: historyComplete,
            ...(note ? { note } : {}),
            ...(recent && recent.length > 0
              ? { recent_set_notes: recent }
              : {}),
            ...(last
              ? {
                last_trained: last,
                logged_sets: setCount.get(r.id) ?? 0,
                logged_sets_complete: historyComplete,
              }
              : {}),
          };
        });

        return jsonResult({
          count: enriched.length,
          exercises: enriched,
          training_history_complete: [...historyCompleteByExercise.values()]
            .every(Boolean),
          guidance:
            "Results are ordered by what this lifter's recent log shows: " +
            "`trained` true means observed, false means the queried history " +
            "was complete, and null means a capped chunk leaves it unknown. " +
            "When `training_history_complete` is false, `logged_sets` is a " +
            "lower bound. Entries with `last_trained` are observed movements, " +
            "most recent " +
            "first. PREFER THOSE. The library holds many near-identical " +
            "variants of the same movement, and picking an untrained one " +
            "splits their history and gives them nothing to compare against. " +
            "Never put two variants of the same movement in one session " +
            "unless the coach explicitly asked for both.",
        });
      }),
  );
}
