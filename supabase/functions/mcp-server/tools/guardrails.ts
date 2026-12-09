// get_guardrails and calculate_zones (ST-97). Both read the guardrails engine
// in Postgres; neither writes anything. Derived numbers (baselines, gate
// counts, zones) are computed on every call and never stored.
import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { guard, jsonResult, type RequestContext } from "../lib/errors.ts";

export const GUARDRAIL_READING_RULES =
  "Each rule carries its evidence: tag, source, population (who it was " +
  "studied in, or 'Not studied' for coaching practice) and risk (what being " +
  "wrong costs: fitness, tissue, health or race); every verdict carries the " +
  "same as `evidence`, and each evaluated phase's `gate_evidence` gives its " +
  "exit gates' four, by gate. STRONG and MODERATE thresholds are " +
  "fixed and you cannot change them; CONVENTION ones are the athlete's to " +
  "set within bounds in the app, and an overridden parameter's basis says " +
  "whether that was their choice (athlete_choice) or their own response " +
  "(personal_evidence). A 'refer' outcome means a clinician: say so " +
  "plainly and never diagnose. Gates are counts and measured changes (N of " +
  "M), never a percentage; 'not_evaluable' (for example RPE never logged) is " +
  "not a failure, and 'waiting' means the data is not there yet.";

export function registerGetGuardrails(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_guardrails",
    {
      title: "Get guardrails",
      description:
        "The training guardrails as they stand for the athlete today: safety " +
        "(red flags, illness, pain, REDs screen) and whether it holds running " +
        "or all training, the running baseline (longest run in the last 30 " +
        "days, races excluded, and the next run the 1.10 spike cap allows), the " +
        "novice ramp check, each current phase's exit gates evaluated, and " +
        "every rule's effective threshold. Read it before proposing a season " +
        "or a phase change. " + GUARDRAIL_READING_RULES,
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_guardrails", async () => {
        const status = must(
          await db.client.rpc("guardrail_status", { p_user: db.ownerId }),
          "guardrail status",
        ) as Record<string, unknown>;
        return jsonResult({
          data: status,
          metadata: {
            note: GUARDRAIL_READING_RULES,
          },
        });
      }),
  );
}

const trial = z.object({
  distance_m: z.number().positive().max(100_000),
  seconds: z.number().positive().max(86_400),
});

export function registerCalculateZones(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "calculate_zones",
    {
      title: "Calculate zones",
      description:
        "Training zones from a test the athlete did: critical speed from two " +
        "time trials (one of about 2-5 minutes and one of 9-12 minutes), LTHR " +
        "from a 30-minute time trial (average HR of its last 20 minutes), or " +
        "power zones from a critical power and the power source it came from. " +
        "Power from different sources (a footpod and a wrist) is never mixed: " +
        "efforts from two sources are refused. The zones are an estimate from " +
        "one test; nothing is stored.",
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        anchor: z.enum(["critical_speed", "lthr", "power"]),
        trials: z.array(trial).length(2).optional().describe("critical_speed: the two time trials."),
        tt_minutes: z.number().positive().max(120).optional().describe("lthr: the trial's length."),
        avg_hr_last_20: z.number().positive().max(250).optional().describe(
          "lthr: average HR over the trial's last 20 minutes.",
        ),
        cp_watts: z.number().positive().max(2000).optional().describe("power: critical power."),
        power_sources: z.array(z.string().min(1).max(60)).min(1).max(10).optional().describe(
          "power: the source of each CP effort (e.g. 'stryd'), one entry per effort.",
        ),
      },
    },
    (args) =>
      guard(ctx, "calculate_zones", async () => {
        const result = must(
          await db.client.rpc("gr_zones_from", { p_input: args }),
          "zones",
        ) as { anchor: Record<string, unknown> | null; zones: Record<string, unknown> | null };
        return jsonResult({
          data: result,
          metadata: {
            note: "An estimate from one test, computed now and not stored. The zone " +
              "model (how many zones, where the edges sit) is a convention: ask the " +
              "athlete or their coach which they use.",
          },
        });
      }),
  );
}
