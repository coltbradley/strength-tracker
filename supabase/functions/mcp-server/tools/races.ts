// A race the athlete told, and where they stand for it (feat/run-status;
// docs/decisions.md 2026-12-28 "What a run says, and where the person stands
// for the race").
//
//   set_race             record_race(db.ownerId, ...): writes the athlete's own
//                        `events` row, a plain fact as set_goal's is. The same
//                        race told twice is one race; a value they said before
//                        is replaced only with confirm_change. Answers with
//                        what matters for that race and where they stand.
//   get_race_readiness   coach_race_readiness(db.ownerId): the same read alone.
//
// Every figure is computed in Postgres and passed on whole; what rests on a
// run a model may not see is withheld there. Scoped to db.ownerId: the service
// role bypasses RLS, and both functions filter every read and write on p_user.
// Nothing here deletes: a race that is off becomes priority C, or is removed by
// the athlete in the app.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import { assertIsoDate } from "../lib/dates.ts";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { dbError, guard, jsonResult, type RequestContext, ToolError } from "../lib/errors.ts";
import { trimmedSingleLineName } from "../lib/writeValidation.ts";

export const RACE_READING =
  "measures are the ones this race's lens cares about, each with now (the last 6 weeks), asks (what the race or " +
  "their own plan says), own (their own earlier figure, own_from says which) and n. Say the one or two that matter " +
  "most now, in plain words; do not list them all. 'unknown' was not recorded or not told: ask, never guess, and " +
  "never read it as zero. 'withheld' rests on a run whose source may not reach you (it counts in the app). " +
  "missing names what they have not told about the race: ask for the one that matters. Never a readiness score, a " +
  "percentage of the race, or a predicted time.";

interface Written {
  outcome: "created" | "updated" | "unchanged" | "needs_confirm" | "refused";
  event_id?: string;
  reason?: string;
  on?: string;
  run_on?: string;
  changes?: Record<string, { was: unknown; now: unknown }>;
  races?: unknown[];
  priority_why?: string;
  distance_from_run?: boolean;
}

function refusal(w: Written): string {
  switch (w.reason) {
    case "no_date":
      return "Give the race's date (on, YYYY-MM-DD), or activity_id for a race already run.";
    case "no_such_run":
      return "No run of theirs with that activity_id. get_activities lists their runs.";
    case "run_on_another_day":
      return `That run was on ${w.run_on}, not the date given. Leave out on, or pass the run of that day.`;
    case "no_such_race":
      return "No race with that event_id.";
    case "already_run":
      return `That race is tied to the run of ${w.on}, so its date stays. For a new race, use another name or date.`;
    case "several_races":
      return `More than one race fits. Ask which, then pass its event_id: ${JSON.stringify(w.races)}`;
    case "notes_full":
      return "Their notes on that race are full, so 'just finish' does not fit. They can shorten them in the app.";
    default:
      return "The race was not recorded.";
  }
}

/** Null when there is no such race. */
async function readiness(db: Db, event: string | null): Promise<unknown> {
  const { data, error } = await db.client.rpc("coach_race_readiness", { p_user: db.ownerId, p_event: event });
  if (error) throw dbError("coach_race_readiness", error);
  return data;
}

export function registerSetRace(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "set_race",
    {
      title: "Set a race",
      description:
        "Record a race the athlete says they are training for, or change one: \"I'm running a 50k on 12 April with " +
        "2,000 m of climbing\" is enough. Pass only what they said; never fill in a figure yourself. Saying it again is " +
        "safe: the same race is found by its date or its name. A blank is filled in at once; replacing something they " +
        "said before answers needs_confirm with was and now, so ask, then repeat with confirm_change true. The race of " +
        "priority A chooses what the app watches; without a priority the first race ahead is A and later ones B. " +
        "activity_id marks a past run as the race. A race that is off: priority C, or they remove it in the app. The " +
        "answer carries where they stand for it. " + RACE_READING,
      annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
      inputSchema: {
        name: trimmedSingleLineName(120, "name").optional()
          .describe("The race's name; if they gave none, a plain one from what they said, such as '50 km trail race'."),
        on: z.string().optional().describe("Race day, YYYY-MM-DD, in their own calendar."),
        distance_km: z.number().positive().max(1000).optional(),
        ascent_m: z.number().int().min(0).max(30000).optional().describe("Total climb in metres, only if they said it."),
        descent_m: z.number().int().min(0).max(30000).optional()
          .describe("Total descent in metres, only if they said it. Never copied from the climb."),
        terrain: z.enum(["road", "trail", "track", "mixed", "treadmill"]).optional(),
        priority: z.enum(["A", "B", "C"]).optional().describe("A is the race they train for."),
        goal_time_s: z.number().int().min(60).max(1000000).optional()
          .describe("Their own goal time in seconds, only if they said one. Never your estimate."),
        just_finish: z.boolean().optional()
          .describe("True when they said they only want to finish. Takes the place of a goal time."),
        activity_id: z.string().guid().optional().describe("A past run of theirs that was this race."),
        event_id: z.string().guid().optional().describe("The race to change, when a name or date is not enough."),
        confirm_change: z.boolean().optional().describe("True only after they said yes to the was and now you showed."),
      },
    },
    (args) =>
      guard(ctx, "set_race", async () => {
        if (args.just_finish && args.goal_time_s) throw new ToolError("Pass goal_time_s or just_finish, not both.");
        const on = args.on ? assertIsoDate(args.on, "on") : null;
        const w = must(
          await db.client.rpc("record_race", {
            p_user: db.ownerId,
            p_name: args.name ?? null,
            p_on: on,
            p_distance_km: args.distance_km ?? null,
            p_ascent_m: args.ascent_m ?? null,
            p_descent_m: args.descent_m ?? null,
            p_terrain: args.terrain ?? null,
            p_priority: args.priority ?? null,
            p_goal_time_s: args.goal_time_s ?? null,
            p_activity: args.activity_id ?? null,
            p_event: args.event_id ?? null,
            p_confirm: args.confirm_change ?? false,
            p_just_finish: args.just_finish ?? false,
          }),
          "record_race",
        ) as unknown as Written;
        if (w.outcome === "refused") throw new ToolError(refusal(w));
        if (w.outcome === "needs_confirm") {
          return jsonResult({
            data: w,
            metadata: { note: "Nothing was written. Show them was and now; with their yes, repeat with confirm_change true." },
          });
        }
        return jsonResult({
          data: { ...w, readiness: await readiness(db, w.event_id ?? null) },
          metadata: { note: RACE_READING },
        });
      }),
  );
}

export function registerGetRaceReadiness(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_race_readiness",
    {
      title: "Get race readiness",
      description:
        "Where the athlete stands for the race they are training for (the next A race, or event_id): " + RACE_READING,
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        event_id: z.string().guid().optional().describe("Another race of theirs; omit for the next A race."),
      },
    },
    (args) =>
      guard(ctx, "get_race_readiness", async () => {
        const data = await readiness(db, args.event_id ?? null);
        if (data === null && args.event_id) throw new ToolError("No race with that event_id.");
        return jsonResult({
          data: data ?? "none",
          metadata: { note: data ? RACE_READING : "No A race ahead. If they name one, record it with set_race." },
        });
      }),
  );
}
