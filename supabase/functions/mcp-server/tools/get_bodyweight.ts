import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  appTz,
  assertIsoDate,
  localDayStart,
  nextIsoDate,
} from "../lib/dates.ts";
import { originVerdicts, withheldNote } from "../lib/originPolicy.ts";
import {
  guard,
  jsonResult,
  ToolError,
  type RequestContext,
} from "../lib/errors.ts";

/**
 * Bodyweight over time, from BOTH sources v_bodyweight unions: the standalone
 * log (a day with no training) and sessions.bodyweight_kg (captured at
 * Finish). Points plus 7- and 28-day means with counts, the same shape
 * get_trends reports for the same numbers, so a client that wants the raw
 * series and a client that wants the rollup agree on what the rollup means.
 *
 * Since E-B a reading can come from a scale (origin garmin_api) as well as be
 * typed (manual). Each point carries its origin and device, and a point whose
 * origin is not cleared to reach the model is withheld and counted, exactly as
 * the endurance reads do. The means run over what is shown.
 */

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

interface BodyweightRow {
  measured_at: string;
  weight_kg: number;
  source: "log" | "session";
  source_id: string;
  origin: string;
  source_device: string | null;
}

export function registerGetBodyweight(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "get_bodyweight",
    {
      title: "Get bodyweight",
      description:
        "Bodyweight measurements, newest first, from both the standalone " +
        "weigh-in log and sessions where it was captured at Finish (source " +
        "tells them apart; origin says typed or imported from a scale, with " +
        "its device). Plus 7-day and 28-day means, each with its own " +
        "count since a mean over one point is not the same claim as a mean " +
        "over ten. from/to bound by local date (YYYY-MM-DD); omit both for " +
        "the default 90-day window.",
      inputSchema: {
        from: z
          .string()
          .regex(ISO_DATE)
          .optional()
          .describe(
            "First date (their local calendar), YYYY-MM-DD. Replaces the " +
              "default window when given, alone or with to.",
          ),
        to: z
          .string()
          .regex(ISO_DATE)
          .optional()
          .describe(
            "Last date, YYYY-MM-DD. Replaces the default window when " +
              "given, alone or with from.",
          ),
      },
      annotations: {
        readOnlyHint: true,
        destructiveHint: false,
        openWorldHint: false,
      },
    },
    (args) =>
      guard(ctx, "get_bodyweight", async () => {
        // Shape is not reality: 2026-02-30 matches the regex and would reach
        // Postgres as an opaque error.
        if (args.from) assertIsoDate(args.from, "from");
        if (args.to) assertIsoDate(args.to, "to");
        if (args.from && args.to && args.from > args.to) {
          throw new ToolError("from must be on or before to.");
        }

        let q = db.client
          .from("v_bodyweight")
          .select("measured_at, weight_kg, source, source_id, origin, source_device")
          .eq("user_id", db.ownerId);

        let since: string | undefined;
        // The end of the window, for the rolling means: a window that ended
        // last month must not be averaged "over the last 7 days from now".
        let anchorMs = Date.now();
        if (args.from || args.to) {
          // measured_at is a timestamptz and from/to are the lifter's LOCAL
          // dates, so bound by the instants those days start at. A bare date
          // compares as UTC midnight, which dropped the whole `to` day.
          const tz = await appTz(db);
          if (args.from) {
            q = q.gte("measured_at", localDayStart(args.from, tz).toISOString());
          }
          if (args.to) {
            const endExclusive = localDayStart(nextIsoDate(args.to), tz);
            q = q.lt("measured_at", endExclusive.toISOString());
            anchorMs = Math.min(anchorMs, endExclusive.getTime());
          }
        } else {
          since = new Date(Date.now() - 90 * 86_400_000).toISOString();
          q = q.gte("measured_at", since);
        }

        const all = must(
          await q.order("measured_at", { ascending: false }),
          "bodyweight",
        ) as unknown as BodyweightRow[];
        const verdicts = await originVerdicts(db, all.map((r) => r.origin));
        // Each shown point names whose measurement it is (the policy's
        // attribution), wherever values from that origin appear.
        const rows = all
          .filter((r) => verdicts.get(r.origin)?.eligible)
          .map((r) => ({ ...r, attribution: verdicts.get(r.origin)!.attribution }));
        const withheld = all.length - rows.length;

        const meanOver = (days: number) => {
          const cutoff = anchorMs - days * 86_400_000;
          const inWindow = rows.filter(
            (r) => Date.parse(r.measured_at) >= cutoff,
          );
          if (inWindow.length === 0) return { mean_kg: null, n: 0 };
          const sum = inWindow.reduce((acc, r) => acc + r.weight_kg, 0);
          return {
            mean_kg: Math.round((sum / inWindow.length) * 100) / 100,
            n: inWindow.length,
          };
        };

        return jsonResult({
          data: {
            points: rows,
            latest_kg: rows[0]?.weight_kg ?? null,
            mean_7d: meanOver(7),
            mean_28d: meanOver(28),
          },
          metadata: {
            ...(since ? { since } : { from: args.from, to: args.to }),
            count: rows.length,
            withheld,
            ...(withheld ? { note: withheldNote(withheld) } : {}),
          },
        });
      }),
  );
}
