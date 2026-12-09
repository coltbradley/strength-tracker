// Race debriefs (ST-112): what happened at a race, so the next plan learns.
//
//   propose_race_debrief  the athlete told the coach how the race went; this
//                         writes it as a PROPOSAL they confirm in the app.
//   get_race_debriefs     confirmed debriefs across races, newest first, each
//                         beside what was planned (the race plan's pacing
//                         and fuelling) and the splits from the race file's
//                         laps, so a lesson from one race reaches the next.
//
// A proposal is all this server can make: the table's trigger refuses a
// confirmed row from anything but the owner's own session. Scoped to
// db.ownerId in code (the service role bypasses RLS).

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { inChunksPaged } from "../lib/chunk.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import {
  dbRefusal,
  guard,
  jsonResult,
  OPEN_PROPOSALS_FULL,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import { trimmedSingleLineName, trimmedText } from "../lib/writeValidation.ts";

const UUID = z.string().guid();
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

function maybe<T>(res: { data: T | null; error: { message: string } | null }, what: string): T | null {
  if (res.error) throw new Error(`${what}: ${res.error.message}`);
  return res.data;
}

const splitSchema = z.object({
  label: trimmedSingleLineName(80, "split label"),
  at_km: z.number().min(0).max(1000).optional(),
  elapsed_s: z.number().int().min(0).max(604800).describe("Race time at this point, cumulative seconds."),
  note: trimmedText(200, "split note").optional(),
});

export type Outcome = "finished" | "dnf" | "dns";

export interface DebriefInput {
  outcome: Outcome;
  finish_s?: number;
  place_overall?: number;
  place_category?: number;
  category?: string;
  stopped_at_km?: number;
  splits?: { label: string; at_km?: number; elapsed_s: number; note?: string }[];
  conditions?: string;
  temperature_c?: number;
  carbs_g?: number;
  sodium_mg?: number;
  fluid_ml?: number;
  fuelling_notes?: string;
  problems?: string;
  lessons?: string;
}

/** The same rules the table's constraints hold, said in words before the insert. */
export function debriefProblems(d: DebriefInput): string[] {
  const out: string[] = [];
  if (d.outcome !== "finished" && (d.finish_s !== undefined || d.place_overall !== undefined ||
    d.place_category !== undefined)) {
    out.push(`A ${d.outcome} has no finish time or place.`);
  }
  if (d.outcome !== "dnf" && d.stopped_at_km !== undefined) out.push("stopped_at_km is only for a DNF.");
  if (d.outcome === "dns" && ((d.splits?.length ?? 0) > 0 || d.carbs_g !== undefined ||
    d.sodium_mg !== undefined || d.fluid_ml !== undefined)) {
    out.push("A race not started has no splits or fuelling.");
  }
  const splits = d.splits ?? [];
  for (let i = 1; i < splits.length; i++) {
    if (splits[i].elapsed_s < splits[i - 1].elapsed_s) {
      out.push(`Split "${splits[i].label}" is earlier than "${splits[i - 1].label}": splits are cumulative race time.`);
      break;
    }
  }
  if (splits.length > 60) out.push("At most 60 splits.");
  return out;
}

export function registerProposeRaceDebrief(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_race_debrief",
    {
      title: "Propose race debrief",
      description:
        "Write the race debrief the athlete TOLD you as a proposal they " +
        "confirm in the app: outcome (finished, dnf, dns), finish time in " +
        "seconds and place, splits at sections or aid stations they named " +
        "(cumulative race time; the file's lap splits are read separately by " +
        "get_race_debriefs), conditions, fuelling actually taken over the race " +
        "(totals), problems and lessons. The event_id is a past race from " +
        "get_season. Send only what they said; never fill a number in. Until " +
        "confirmed it is not on record; confirming replaces their earlier " +
        "debrief of the same race.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        event_id: UUID,
        outcome: z.enum(["finished", "dnf", "dns"]).optional().describe("Default finished."),
        finish_s: z.number().int().min(1).max(604800).optional(),
        place_overall: z.number().int().min(1).max(100000).optional(),
        place_category: z.number().int().min(1).max(100000).optional(),
        category: trimmedSingleLineName(40, "category").optional(),
        stopped_at_km: z.number().min(0).max(1000).optional().describe("For a DNF: where it ended."),
        splits: z.array(splitSchema).max(60).optional(),
        conditions: trimmedText(500, "conditions").optional(),
        temperature_c: z.number().min(-60).max(60).optional(),
        carbs_g: z.number().int().min(0).max(10000).optional(),
        sodium_mg: z.number().int().min(0).max(100000).optional(),
        fluid_ml: z.number().int().min(0).max(100000).optional(),
        fuelling_notes: trimmedText(500, "fuelling notes").optional(),
        problems: trimmedText(2000, "problems").optional(),
        lessons: trimmedText(2000, "lessons").optional(),
      },
    },
    (args) =>
      guard(ctx, "propose_race_debrief", async () => {
        const input: DebriefInput = { ...args, outcome: args.outcome ?? "finished" };
        const problems = debriefProblems(input);
        if (problems.length > 0) throw new ToolError(problems.join(" "));

        const ev = maybe(
          await db.client.from("events").select("id, kind, name, event_on, discarded_at")
            .eq("user_id", db.ownerId).eq("id", args.event_id).maybeSingle(),
          "event",
        ) as unknown as { id: string; kind: string; name: string; event_on: string; discarded_at: string | null } | null;
        if (!ev || ev.discarded_at) throw new ToolError(`${args.event_id} is not one of the athlete's events (get_season).`);
        if (ev.kind !== "race") throw new ToolError("A debrief is for a race; this event is a strength test.");
        const today = await todayIso(db);
        if (ev.event_on > today) throw new ToolError(`${ev.name} is on ${ev.event_on}; it has not happened yet.`);

        const row = {
          outcome: input.outcome,
          finish_s: args.finish_s ?? null,
          place_overall: args.place_overall ?? null,
          place_category: args.place_category ?? null,
          category: args.category ?? null,
          stopped_at_km: args.stopped_at_km ?? null,
          splits: args.splits ?? [],
          conditions: args.conditions ?? null,
          temperature_c: args.temperature_c ?? null,
          carbs_g: args.carbs_g ?? null,
          sodium_mg: args.sodium_mg ?? null,
          fluid_ml: args.fluid_ml ?? null,
          fuelling_notes: args.fuelling_notes ?? null,
          problems: args.problems ?? null,
          lessons: args.lessons ?? null,
        };
        const id = crypto.randomUUID();
        const inserted = await db.client.from("race_debriefs").insert({
          id,
          user_id: db.ownerId,
          event_id: ev.id,
          ...row,
          proposed_by: "coach",
          confirmed_at: null,
        }).select("id");
        // At the open-proposal cap (#116) the database's own words go back.
        if (inserted.error) throw dbRefusal(inserted.error, "This race debrief", [OPEN_PROPOSALS_FULL]);
        return jsonResult({
          data: { proposal: { debrief_id: id, status: "proposed_unconfirmed", event_id: ev.id, event_name: ev.name, ...row } },
          metadata: {
            note: "Proposed, NOT confirmed. It is not on record until the athlete confirms it in the app.",
          },
        });
      }),
  );
}

interface DebriefRow {
  debrief_id: string;
  event_id: string;
  event_name: string;
  event_on: string;
  activity_id: string | null;
  [k: string]: unknown;
}

const DEBRIEF_COLUMNS =
  "debrief_id, event_id, event_name, event_on, priority, distance_km, ascent_m, descent_m, terrain, activity_id, " +
  "outcome, finish_s, place_overall, place_category, category, stopped_at_km, splits, conditions, temperature_c, " +
  "carbs_g, sodium_mg, fluid_ml, carbs_g_per_h, sodium_mg_per_h, fluid_ml_per_h, fuelling_notes, problems, " +
  "lessons, proposed_by, confirmed_at";

export function registerGetRaceDebriefs(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_race_debriefs",
    {
      title: "Get race debriefs",
      description:
        "The athlete's confirmed race debriefs, newest first: outcome, time, " +
        "place, the splits they gave, conditions, fuelling actually taken " +
        "(totals, and per hour of finish time), problems and lessons. Each " +
        "sits beside what was PLANNED for that race (the race plan's pacing " +
        "and fuelling, when there was one) and the section splits from the " +
        "race file's laps. Read this before drafting the next race plan so " +
        "the lessons carry forward. Races still waiting for a debrief, and " +
        "debriefs proposed but not yet confirmed, are listed separately. " +
        "from/to filter by race date.",
      inputSchema: {
        from: z.string().regex(ISO_DATE).optional().describe("Earliest race date, YYYY-MM-DD."),
        to: z.string().regex(ISO_DATE).optional().describe("Latest race date, YYYY-MM-DD."),
        event_id: UUID.optional().describe("Only this race."),
        limit: z.number().int().min(1).max(50).optional().describe("At most this many (default 20)."),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    (args) =>
      guard(ctx, "get_race_debriefs", async () => {
        if (args.from) assertIsoDate(args.from, "from");
        if (args.to) assertIsoDate(args.to, "to");
        if (args.from && args.to && args.from > args.to) throw new ToolError("from must be on or before to.");
        let q = db.client.from("v_race_debriefs").select(DEBRIEF_COLUMNS).eq("user_id", db.ownerId);
        if (args.event_id) q = q.eq("event_id", args.event_id);
        if (args.from) q = q.gte("event_on", args.from);
        if (args.to) q = q.lte("event_on", args.to);
        const debriefs = must(
          await q.order("event_on", { ascending: false }).limit(args.limit ?? 20),
          "race debriefs",
        ) as unknown as DebriefRow[];
        const eventIds = debriefs.map((d) => d.event_id);
        const activityIds = debriefs.map((d) => d.activity_id).filter((x): x is string => !!x);

        const [plans, laps, eligibility] = await Promise.all([
          eventIds.length === 0 ? Promise.resolve([]) : db.client.from("race_plans")
            .select("event_id, pacing, fuelling, notes").eq("user_id", db.ownerId)
            .in("event_id", eventIds).is("superseded_at", null)
            .then((r) => must(r, "race plans") as unknown as { event_id: string }[]),
          // Paged: 20 races of 60 laps would pass the API's row cap, and a
          // cut there drops the last sections of every race silently.
          eventIds.length === 0 ? Promise.resolve([]) : inChunksPaged<{ event_id: string; activity_id: string }>(
            eventIds,
            "lap splits",
            (ids, from, to) =>
              db.client.from("v_race_lap_splits")
                .select("event_id, activity_id, lap_index, lap_elapsed_s, lap_distance_m, lap_ascent_m, lap_descent_m, " +
                  "lap_avg_hr, cumulative_elapsed_s, cumulative_distance_m")
                .eq("user_id", db.ownerId).in("event_id", ids)
                .order("event_id", { ascending: true })
                .order("activity_id", { ascending: true })
                .order("lap_index", { ascending: true })
                .range(from, to),
          ),
          activityIds.length === 0 ? Promise.resolve([]) : db.client.from("v_activity_model_eligibility")
            .select("activity_id, model_eligible").eq("user_id", db.ownerId).in("activity_id", activityIds)
            .then((r) => must(r, "activity eligibility") as unknown as { activity_id: string; model_eligible: boolean }[]),
        ]);
        const eligible = new Set(eligibility.filter((e) => e.model_eligible).map((e) => e.activity_id));
        let withheldLaps = 0;
        const races = debriefs.map((d) => {
          const own = laps.filter((l) => l.event_id === d.event_id);
          const lapsShown = own.filter((l) => eligible.has(l.activity_id))
            .map(({ event_id: _e, activity_id: _a, ...rest }) => rest);
          if (own.length > lapsShown.length) withheldLaps++;
          const { event_id: _e, ...plan } = (plans as { event_id: string }[]).find((p) => p.event_id === d.event_id) ??
            { event_id: "" };
          return {
            ...d,
            planned: Object.keys(plan).length > 0 ? plan : null,
            lap_splits: lapsShown,
          };
        });

        // Past races with no confirmed debrief, and proposals awaiting a yes.
        const today = await todayIso(db);
        let pastQ = db.client.from("events").select("id, name, event_on, priority")
          .eq("user_id", db.ownerId).eq("kind", "race").is("discarded_at", null).lte("event_on", today);
        if (args.from) pastQ = pastQ.gte("event_on", args.from);
        if (args.to) pastQ = pastQ.lte("event_on", args.to);
        if (args.event_id) pastQ = pastQ.eq("id", args.event_id);
        const past = must(await pastQ.order("event_on", { ascending: false }).limit(100), "past races") as unknown as {
          id: string;
          name: string;
          event_on: string;
          priority: string;
        }[];
        let propQ = db.client.from("v_race_debrief_proposals").select("debrief_id, event_id, event_on, proposed_at")
          .eq("user_id", db.ownerId);
        if (args.event_id) propQ = propQ.eq("event_id", args.event_id);
        if (args.from) propQ = propQ.gte("event_on", args.from);
        if (args.to) propQ = propQ.lte("event_on", args.to);
        const proposals = must(
          await propQ.order("proposed_at", { ascending: false }),
          "debrief proposals",
        ) as unknown as { debrief_id: string; event_id: string; event_on: string; proposed_at: string }[];
        const debriefed = new Set(
          (must(
            await db.client.from("v_race_debriefs").select("event_id").eq("user_id", db.ownerId),
            "debriefed races",
          ) as unknown as { event_id: string }[]).map((r) => r.event_id),
        );
        const without = past.filter((e) => !debriefed.has(e.id))
          .map((e) => ({ event_id: e.id, name: e.name, event_on: e.event_on, priority: e.priority }));

        return jsonResult({
          data: {
            races,
            races_without_debrief: without,
            pending_proposals: proposals,
          },
          metadata: {
            count: races.length,
            ...(withheldLaps
              ? {
                note: `${withheldLaps} race file(s) come from a data source not cleared to reach the model; ` +
                  "their lap splits are withheld. The athlete's own debrief is shown.",
              }
              : {}),
          },
        });
      }),
  );
}
