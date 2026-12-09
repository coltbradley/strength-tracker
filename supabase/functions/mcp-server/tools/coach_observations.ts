import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { assertIsoDate } from "../lib/dates.ts";
import { MCP_MAX_REQUEST_BODY_BYTES } from "../lib/requestBody.ts";
import { assertEvidenceWithinRequestLimit, trimmedText } from "../lib/writeValidation.ts";
import { type CitedRule, readRuleEvidence, RULE_KEY } from "../lib/evidence.ts";
import {
  dbRefusal,
  guard,
  jsonResult,
  OBSERVATION_REFUSED,
  ToolError,
  type RequestContext,
} from "../lib/errors.ts";

/**
 * The coach's own conclusions from the numbers, each with an optional
 * check-back date — `coach_observations`, distinct from `coach_memory`
 * (standing facts about the person) and from `goals` (measured against real
 * sets). Written only here, as the service role: RLS gives the owner select
 * and delete but no insert or update, so a lifter cannot author or edit the
 * coach's own opinion by hand.
 */

const TOPICS = [
  "bodyweight",
  "fueling",
  "recovery",
  "lift",
  "injury",
  "other",
] as const;

const STATUSES = ["open", "resolved", "superseded"] as const;

interface ObservationRow {
  id: string;
  topic: string;
  observation: string;
  recommendation: string | null;
  evidence: unknown;
  check_back_on: string | null;
  status: string;
  outcome: string | null;
  superseded_by: string | null;
  created_at: string;
  resolved_at: string | null;
}

/**
 * Validate a resolve_observation call before Postgres sees it: a status of
 * 'superseded' must name what replaces it, and 'resolved' must not carry a
 * superseded_by nobody asked for. Pure, and exported for the test.
 */
export function assertResolveShape(
  status: (typeof STATUSES)[number],
  supersededBy: string | null | undefined,
): void {
  if (status === "superseded" && !supersededBy) {
    throw new ToolError(
      "status 'superseded' requires superseded_by: the id of the " +
        "observation that replaces this one. Call record_observation for " +
        "the new one first, then resolve this one with its id.",
    );
  }
  if (status === "resolved" && supersededBy) {
    throw new ToolError(
      "superseded_by is only meaningful with status 'superseded'. Drop it, " +
        "or use status 'superseded' if this observation is being replaced " +
        "rather than concluded.",
    );
  }
}

/**
 * Keys of an observation's evidence the SERVER writes (TP-13): the cited
 * rules' catalogue evidence and a PERSONAL basis. The model passes `rules`,
 * `basis` and `exposures` instead, so it can never type a rule's label itself.
 */
export const SERVER_EVIDENCE_KEYS = ["rule_evidence", "basis", "exposures"] as const;

/**
 * The evidence policy's rules for an observation, before any read: reserved
 * keys stay the server's, and a PERSONAL basis (spec section 7: the athlete's
 * own response over at least 3 comparable exposures) names its exposure count
 * and the rules it would tune. Pure, and exported for the test.
 */
export function assertObservationEvidenceShape(args: {
  evidence?: Record<string, unknown>;
  rules?: string[];
  basis?: "personal_evidence";
  exposures?: number;
}): void {
  const typed = SERVER_EVIDENCE_KEYS.filter((k) => args.evidence !== undefined && k in args.evidence);
  if (typed.length > 0) {
    throw new ToolError(
      `evidence.${typed.join(", evidence.")} is written by the server. Pass the rule keys as ` +
        "`rules` (and a personal finding as `basis` with `exposures`); the server stamps each " +
        "rule's tag, source, population and risk from the catalogue.",
    );
  }
  if (args.basis !== undefined && (args.exposures === undefined || (args.rules ?? []).length === 0)) {
    throw new ToolError(
      "basis 'personal_evidence' needs exposures (at least 3 comparable exposures in the " +
        "evidence) and rules: the CONVENTION default(s) this finding would tune.",
    );
  }
  if (args.exposures !== undefined && args.basis === undefined) {
    throw new ToolError("exposures is only meaningful with basis 'personal_evidence'.");
  }
}

/**
 * The cited rules as the catalogue labels them, refusing a key it does not
 * have and, for a PERSONAL basis, any rule that is not CONVENTION: the
 * athlete's own response may tune a practice default, never override STRONG,
 * MODERATE or NEGATIVE evidence (spec section 7).
 */
async function citedRules(
  db: Db,
  rules: string[],
  basis: "personal_evidence" | undefined,
): Promise<CitedRule[]> {
  const found = await readRuleEvidence(db, rules);
  const known = new Set(found.map((r) => r.rule));
  const unknown = [...new Set(rules)].filter((r) => !known.has(r));
  if (unknown.length > 0) {
    throw new ToolError(
      `Unknown guardrail rule(s): ${unknown.join(", ")}. get_guardrails lists every rule key.`,
    );
  }
  if (basis === "personal_evidence") {
    const fixed = found.filter((r) => r.tag !== "CONVENTION");
    if (fixed.length > 0) {
      throw new ToolError(
        `Personal evidence may tune a CONVENTION default only: ${
          fixed.map((r) => `${r.rule} is ${r.tag}`).join(", ")
        }, which the athlete's own response never overrides. Record it without basis, or ` +
          "cite only the CONVENTION rule it would tune.",
      );
    }
  }
  return found;
}

export function registerCoachObservations(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "record_observation",
    {
      title: "Record observation",
      description:
        "Record a conclusion reached from the numbers — 'bodyweight is down " +
        "1.8 kg over 28 days during a stated fueling-focused block' — with " +
        "an optional check-back date and the evidence behind it. Use this " +
        "after a session review or any weight/energy/fueling conclusion " +
        "worth revisiting later. evidence should be the relevant slice of " +
        "get_trends' output, frozen at the moment of this call: it is read " +
        "back only for a then-vs-now comparison in resolve_observation, " +
        "never as a live number. When the conclusion applies a guardrail " +
        "rule (an under-fuelling pattern, a gut-training step), pass its key " +
        "in rules: the server freezes the rule's tag, source, population and " +
        "risk with it. fuel.under_fuelling is the engine's count (get_fuelling): " +
        "it is accepted only when that count holds, at most once per its repeat " +
        "window, and the engine's numbers are frozen with it; the engine records " +
        "it daily on its own. When it is the athlete's own response over 3 or more " +
        "comparable exposures, pass basis 'personal_evidence' with exposures: " +
        "that may tune a CONVENTION default only, and the athlete decides in " +
        "the app whether to.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        topic: z
          .enum(TOPICS)
          .describe("bodyweight, fueling, recovery, lift, injury, or other."),
        observation: trimmedText(500, "observation")
          .describe("What was concluded, in a sentence or two."),
        recommendation: z
          .string()
          .max(500)
          .optional()
          .describe("What to do about it, if anything."),
        evidence: z
          .record(z.string(), z.unknown())
          .optional()
          .describe(
            "The numbers behind this conclusion, e.g. a slice of " +
              "get_trends' output. Frozen at write time for a later " +
              "comparison; never treated as a live metric by anything that " +
              "reads it back.",
          ),
        check_back_on: z
          .string()
          .regex(/^\d{4}-\d{2}-\d{2}$/)
          .optional()
          .describe(
            "When to revisit this, YYYY-MM-DD. Omit if this needs no " +
              "follow-up.",
          ),
        rules: z
          .array(z.string().min(1).max(80).regex(RULE_KEY))
          .min(1)
          .max(6)
          .optional()
          .describe(
            "Guardrail rule keys this observation applies or would tune " +
              "(get_guardrails lists them), e.g. ['fuel.under_fuelling']. " +
              "Their evidence is frozen into this observation's evidence as " +
              "rule_evidence; cite the tag from there.",
          ),
        basis: z
          .enum(["personal_evidence"])
          .optional()
          .describe(
            "'personal_evidence' when this observation is the athlete's own " +
              "logged response (spec: PERSONAL). Needs exposures and rules, " +
              "and every rule must be CONVENTION.",
          ),
        exposures: z
          .number()
          .int()
          .min(3)
          .max(500)
          .optional()
          .describe("With basis: how many comparable exposures the evidence covers (at least 3)."),
      },
    },
    (args) =>
      guard(ctx, "record_observation", async () => {
        if (args.check_back_on !== undefined) {
          assertIsoDate(args.check_back_on, "check_back_on");
        }
        if (args.evidence !== undefined) {
          assertEvidenceWithinRequestLimit(args.evidence, MCP_MAX_REQUEST_BODY_BYTES);
        }
        assertObservationEvidenceShape(args);
        const ruleEvidence = args.rules === undefined ? [] : await citedRules(db, args.rules, args.basis);
        // The model's numbers, then what the server read: a frozen snapshot of
        // the labels as they were, never re-read as current (TP-13).
        const evidence: Record<string, unknown> = {
          ...(args.evidence ?? {}),
          ...(ruleEvidence.length === 0 ? {} : { rule_evidence: ruleEvidence }),
          ...(args.basis === undefined ? {} : { basis: args.basis, exposures: args.exposures }),
        };
        const res = await db.client
          .from("coach_observations")
          .insert({
            user_id: db.ownerId,
            topic: args.topic,
            observation: args.observation,
            recommendation: args.recommendation ?? null,
            evidence,
            check_back_on: args.check_back_on ?? null,
            status: "open",
          })
          .select("id, topic, observation, check_back_on, created_at");
        // TP-11: an observation citing fuel.under_fuelling is the engine's
        // count, accepted at most once per its repeat window; the database
        // refuses it otherwise and says why, for the model.
        if (res.error) throw dbRefusal(res.error, "record observation", [OBSERVATION_REFUSED]);
        const rows = must(res, "record observation") as unknown as ObservationRow[];

        return jsonResult({
          data: {
            observation: rows[0] ?? null,
            ...(ruleEvidence.length === 0 ? {} : { rule_evidence: ruleEvidence }),
          },
          metadata: {
            note:
              "Recorded. When check_back_on arrives, compare the evidence " +
              "here to a fresh get_trends call and resolve_observation it.",
          },
        });
      }),
  );

  server.registerTool(
    "resolve_observation",
    {
      title: "Resolve observation",
      description:
        "Close out an observation: 'resolved' with an outcome, or " +
        "'superseded' by a newer observation's id when the check-back date " +
        "arrived and the picture changed enough to restate rather than " +
        "close. Compare the observation's frozen evidence to a fresh " +
        "get_trends call before deciding which.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        id: z
          .string()
          .guid()
          .describe("Observation id, from get_observations."),
        status: z.enum(["resolved", "superseded"]),
        outcome: z
          .string()
          .max(500)
          .optional()
          .describe("What actually happened, in a sentence or two."),
        superseded_by: z
          .string()
          .guid()
          .optional()
          .describe(
            "Required with status 'superseded': the id of the observation " +
              "that replaces this one.",
          ),
      },
    },
    (args) =>
      guard(ctx, "resolve_observation", async () => {
        assertResolveShape(args.status, args.superseded_by);

        const { data, error } = await db.client.rpc(
          "resolve_coach_observation",
          {
            p_user_id: db.ownerId,
            p_id: args.id,
            p_status: args.status,
            p_outcome: args.outcome ?? null,
            p_superseded_by: args.superseded_by ?? null,
          },
        );
        if (error?.code === "P0002") {
          if (error.message === "replacement observation not found") {
            throw new ToolError(
              "The replacement observation was not found for this user. " +
                "Use get_observations to choose an open observation.",
            );
          }
          throw new ToolError(
            `No observation with id ${args.id} belongs to this user. Use ` +
              "get_observations to get a valid id.",
          );
        }
        if (error?.code === "22023") throw new ToolError(error.message);
        if (error) throw new Error(`resolve observation: ${error.message}`);
        if (data === null || typeof data !== "object") {
          throw new Error("resolve observation: RPC returned no observation");
        }
        return jsonResult({ data: { observation: data as ObservationRow } });
      }),
  );

  server.registerTool(
    "get_observations",
    {
      title: "Get observations",
      description:
        "The coach's own conclusions, newest first. Pass status to filter " +
        "('open', 'resolved', 'superseded'); omit it for all of them. Use " +
        "this before record_observation, so the same conclusion is not " +
        "written twice, and to find items due for resolve_observation.",
      inputSchema: {
        status: z.enum(STATUSES).optional(),
        n: z.number().int().min(1).max(100).default(25),
      },
      annotations: {
        readOnlyHint: true,
        destructiveHint: false,
        openWorldHint: false,
      },
    },
    (args) =>
      guard(ctx, "get_observations", async () => {
        let q = db.client
          .from("coach_observations")
          .select(
            "id, topic, observation, recommendation, evidence, " +
              "check_back_on, status, outcome, superseded_by, created_at, " +
              "resolved_at",
          )
          .eq("user_id", db.ownerId)
          .order("created_at", { ascending: false })
          .limit(args.n);
        if (args.status) q = q.eq("status", args.status);

        const rows = must(
          await q,
          "observations",
        ) as unknown as ObservationRow[];
        return jsonResult({ count: rows.length, observations: rows });
      }),
  );
}
