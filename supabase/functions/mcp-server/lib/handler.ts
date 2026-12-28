// The MCP request handler: everything the edge function does, minus the act of
// listening. index.ts is the two-line entry point that serves this.
//
// Split out so the protocol can be TESTED. Importing a module that calls
// Deno.serve at load binds a port and never returns; a plain
// (Request) => Response is callable from a test with no server, no port and no
// network, which is what protocol.test.ts does.
//
// Transport choice: the official TypeScript SDK's
// WebStandardStreamableHTTPServerTransport (@modelcontextprotocol/sdk >= 1.25,
// server/webStandardStreamableHttp.js). It speaks web-standard Request/Response
// so it runs natively on the Deno edge runtime — no Node req/res shimming, no
// need for the mcp-lite alternative. Stateless: sessionIdGenerator is omitted
// (no session ids generated or required) and enableJsonResponse returns plain
// JSON instead of opening an SSE stream. A fresh McpServer + transport pair is
// built per POST; no state survives between requests.

// The .js runtime specifiers don't type-resolve under Deno (the package's
// "./*" export maps types to a nonexistent *.js.d.ts), so point the checker
// at the extensionless paths explicitly.
// @ts-types="@modelcontextprotocol/sdk/server/mcp"
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
// @ts-types="@modelcontextprotocol/sdk/server/webStandardStreamableHttp"
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import { type Caller, resolveCaller } from "./auth.ts";
import { dbFor } from "./db.ts";
import { registerPrompts, SERVER_INSTRUCTIONS } from "./guidance.ts";
import {
  HEALTH_DOWN,
  HEALTH_OK,
  type HealthPing,
  mcpHealthStatus,
} from "./health.ts";
import type { RequestContext } from "./errors.ts";
import { log } from "./log.ts";
import { protectedResourceMetadata } from "./oauth.ts";
import { captureError, pgCodeOf, withRequestScope } from "./sentry.ts";
import {
  MCP_MAX_REQUEST_BODY_BYTES,
  readBoundedJson,
  RequestBodyError,
} from "./requestBody.ts";
import { registerCoachObservations } from "../tools/coach_observations.ts";
import { registerConfirmProgram } from "../tools/confirm_program.ts";
import { registerDeleteProgram } from "../tools/delete_program.ts";
import { registerExerciseNotes } from "../tools/exercise_notes.ts";
import { registerFeedback } from "../tools/feedback.ts";
import { registerGetBodyweight } from "../tools/get_bodyweight.ts";
import { registerGetActivities, registerGetActivity, registerGetWellness } from "../tools/endurance.ts";
import { registerGetGear, registerProposeActivityAnnotation } from "../tools/annotations.ts";
import { registerGetWeeklyContinuity } from "../tools/continuity.ts";
import { registerGetRaceDebriefs, registerProposeRaceDebrief } from "../tools/race_debriefs.ts";
import { registerGetCheckinBuckets } from "../tools/get_checkin_buckets.ts";
import { registerGetCheckins } from "../tools/get_checkins.ts";
import { registerGetGoalProgress } from "../tools/get_goal_progress.ts";
import { registerGetInjuries } from "../tools/get_injuries.ts";
import { registerProposeInjuryEpisode } from "../tools/propose_injury_episode.ts";
import { registerGetLiftHistory } from "../tools/get_lift_history.ts";
import {
  registerGetProgram,
  registerListPrograms,
} from "../tools/get_program.ts";
import { registerGetRecentSessions } from "../tools/get_recent_sessions.ts";
import { registerGetSessionDiff } from "../tools/get_session_diff.ts";
import { registerGetStrengthStatus } from "../tools/get_strength_status.ts";
import { registerSuggestTrim } from "../tools/suggest_trim.ts";
import { registerGetTrends } from "../tools/get_trends.ts";
import { registerGetVolume } from "../tools/get_volume.ts";
import { registerGetWeekSummary } from "../tools/get_week_summary.ts";
import { registerMemory } from "../tools/memory.ts";
import { registerManageExercises } from "../tools/manage_exercises.ts";
import { registerResolveExercises } from "../tools/resolve_exercises.ts";
import { registerSearchExercises } from "../tools/search_exercises.ts";
import { registerSetGoal } from "../tools/set_goal.ts";
import { registerGetRaceReadiness, registerSetRace } from "../tools/races.ts";
import { registerSetTrainingMax } from "../tools/set_training_max.ts";
// B · plan layer
import {
  registerConfirmTrainingPlan,
  registerGetTrainingPlan,
  registerSetTrainingPlan,
} from "../tools/training_plan.ts";
import {
  registerGetSeason,
  registerProposePhaseChange,
  registerProposeSeason,
  registerRecordDisruption,
} from "../tools/seasons.ts";
import {
  registerGetAdaptationEvidence,
  registerGetAdaptationProposals,
  registerProposeAdjustment,
  registerProposeDeload,
} from "../tools/adaptation.ts";
import { registerCalculateZones, registerGetGuardrails } from "../tools/guardrails.ts";
import { registerGetZoneSets, registerProposeZoneSet } from "../tools/zone_sets.ts";
import { registerGetTrainingState } from "../tools/training_state.ts";
import { registerGetBlockReview, registerReviewBlock } from "../tools/block_reviews.ts";
import { registerGetExternalPlan, registerProposeExternalPlan } from "../tools/external_plans.ts";
import { registerProposeCostLabel } from "../tools/cost_labels.ts";
import { registerGetFuelling } from "../tools/fuelling.ts";
import { registerUpdatePlannedWorkout } from "../tools/update_planned_workout.ts";
import { registerUpsertProgram } from "../tools/upsert_program.ts";
// C · the loop
import { registerFindSimilarDays } from "../tools/find_similar_days.ts";
import { registerRepeatPlannedWorkout } from "../tools/repeat_planned_workout.ts";

function buildServer(ctx: RequestContext, userId: string): McpServer {
  const server = new McpServer(
    { name: "strength-tracker", version: "1.0.0" },
    { instructions: SERVER_INSTRUCTIONS },
  );
  // Built per request from the token's user. Never hoist this out of here:
  // isolates are reused across callers and every tool trusts db.ownerId.
  const db = dbFor(userId);
  // Read tools (readOnlyHint: true).
  registerSearchExercises(server, db, ctx);
  // The batched counterpart. Registered next to it so the pair is obvious:
  // one name explored, or many names resolved in a single round trip.
  registerResolveExercises(server, db, ctx);
  registerGetLiftHistory(server, db, ctx);
  registerGetRecentSessions(server, db, ctx);
  registerGetCheckins(server, db, ctx);
  registerGetCheckinBuckets(server, db, ctx);
  // Registered next to the check-in tools, as the spec asks: another
  // read over the lifter's own log, same shape of tool.
  registerGetBodyweight(server, db, ctx);
  // Endurance (E-B): read-only, filtered by the data-origin policy.
  registerGetActivities(server, db, ctx);
  registerGetActivity(server, db, ctx);
  registerGetWellness(server, db, ctx);
  registerGetInjuries(server, db, ctx);
  registerGetGoalProgress(server, db, ctx);
  registerGetVolume(server, db, ctx);
  registerGetWeekSummary(server, db, ctx);
  // ST-103: fractional sets per muscle, fatigue flags and strength gate
  // inputs, all computed in SQL views; this only reads them for the caller.
  registerGetStrengthStatus(server, db, ctx);
  registerSuggestTrim(server, db, ctx);
  registerMemory(server, db, ctx);
  registerListPrograms(server, db, ctx);
  // Trends without recomputation, and the session diff the coach reviews
  // against ("what changed, for adapting the next session" — never a
  // completion score).
  registerGetTrends(server, db, ctx);
  registerGetSessionDiff(server, db, ctx);
  // Write tools. NEVER add tools that write sessions or sets: those tables
  // belong to the PWA (see CLAUDE.md hard rules).
  registerGetProgram(server, db, ctx);
  registerUpsertProgram(server, db, ctx);
  registerUpdatePlannedWorkout(server, db, ctx);
  registerConfirmProgram(server, db, ctx);
  registerDeleteProgram(server, db, ctx);
  registerSetTrainingMax(server, db, ctx);
  registerSetGoal(server, db, ctx);
  // A race the athlete told: their own events row, a plain fact like a goal
  // (a value they said before changes only with confirm_change), and where they
  // stand for it, a model read.
  registerSetRace(server, db, ctx);
  registerGetRaceReadiness(server, db, ctx);
  registerManageExercises(server, db, ctx);
  registerFeedback(server, db, ctx);
  registerExerciseNotes(server, db, ctx);
  // The coach's own conclusions: record/resolve are writes, get_observations
  // a read. All three enabled for the in-app coach — this is the mechanism
  // the spec asks it to use, not a destructive or cross-account write.
  registerCoachObservations(server, db, ctx);
  // Injury history from chat (ST-108). Enabled for the in-app coach: it only
  // writes a PROPOSAL, and a trigger refuses any confirmation that is not the
  // athlete's own session, so this service-role path cannot make it a fact.
  registerProposeInjuryEpisode(server, db, ctx);
  // C · the loop: recognise a day, repeat it forward. find_similar_days is a
  // read; repeat_planned_workout writes planned tables only, like the two
  // plan tools above it, and never sets or sessions.
  registerFindSimilarDays(server, db, ctx);
  registerRepeatPlannedWorkout(server, db, ctx);
  // B · plan layer. get_ is a read; set_ and confirm_ are switched off for
  // the in-app coach at the connector (coach/index.ts), not here: Desktop
  // keeps them.
  registerGetTrainingPlan(server, db, ctx);
  registerSetTrainingPlan(server, db, ctx);
  registerConfirmTrainingPlan(server, db, ctx);
  // ST-98 seasons. get_season is a read. The three writes are PROPOSALS
  // (season_proposals, unconfirmed phase_transitions and disruptions): the
  // athlete confirms in the app, and triggers refuse any confirmation that is
  // not their own session, so this service-role path cannot make one take
  // effect. That is why they stay ON for the in-app coach, unlike
  // set_training_plan, which supersedes the live plan on call.
  registerGetSeason(server, db, ctx);
  registerProposeSeason(server, db, ctx);
  registerProposePhaseChange(server, db, ctx);
  registerRecordDisruption(server, db, ctx);
  // ST-110/111/112: the weekly continuity read, the post-run log and race
  // debriefs. The two writes are proposals the athlete confirms in the app.
  registerGetWeeklyContinuity(server, db, ctx);
  registerGetGear(server, db, ctx);
  registerProposeActivityAnnotation(server, db, ctx);
  registerGetRaceDebriefs(server, db, ctx);
  registerProposeRaceDebrief(server, db, ctx);
  // ST-100 listening and adaptation. Two reads and two writes that are
  // PROPOSALS (unconfirmed adaptation_proposals rows, whose trigger refuses a
  // confirmation from anything but the athlete's own session), so they stay
  // ON for the in-app coach like propose_phase_change. The guardrails engine
  // (ST-97) plugs in as the fourth argument of the two proposal tools.
  registerGetAdaptationEvidence(server, db, ctx);
  registerGetAdaptationProposals(server, db, ctx);
  registerProposeDeload(server, db, ctx);
  registerProposeAdjustment(server, db, ctx);
  // ST-97 guardrails engine: reads only. The checks that refuse a draft run
  // inside propose_season, propose_phase_change, upsert_program and
  // update_planned_workout.
  registerGetGuardrails(server, db, ctx);
  registerCalculateZones(server, db, ctx);
  // TP-6 running anchors. get_zone_sets is a read; propose_zone_set writes an
  // unconfirmed zone_sets row whose trigger refuses a confirmation from
  // anything but the athlete's own session, so it stays ON for the in-app
  // coach. There is no confirm tool: no service-role caller can confirm.
  registerGetZoneSets(server, db, ctx);
  registerProposeZoneSet(server, db, ctx);
  // TP-8 the coach's state document: a read of coach_state for db.ownerId,
  // the same JSON the in-app coach's per-turn block renders.
  registerGetTrainingState(server, db, ctx);
  // TP-11 fuel and protein: a read (coach_fuel, fuel_under_fuelling and
  // protein_target for db.ownerId, every one a model read). On for the in-app
  // coach: it writes nothing (reviewed against coach/lib/disabledTools.ts).
  registerGetFuelling(server, db, ctx);
  // ST-52 block reviews. get_block_review reads; review_block files a frozen
  // document that applies nothing, so both are on for the in-app coach. No
  // confirm tool: only the athlete's session reads or dismisses one.
  registerGetBlockReview(server, db, ctx);
  registerReviewBlock(server, db, ctx);
  // An unconfirmed exercise_cost_labels row; only the athlete's session confirms.
  registerProposeCostLabel(server, db, ctx);
  // A running coach's plan: read, and drafts only. Protected in the database.
  registerGetExternalPlan(server, db, ctx);
  registerProposeExternalPlan(server, db, ctx);
  // Fixed text the person picks by hand; no prompt reads the database.
  registerPrompts(server);
  return server;
}

// CORS. MCP clients that run in a browser (the claude.ai and ChatGPT connector
// UIs, the MCP Inspector) cannot talk to this endpoint without these, and a
// missing header presents as an opaque "failed to connect" with nothing in the
// logs. `mcp-session-id` and `mcp-protocol-version` must be both accepted on
// the way in and EXPOSED on the way out, or a client cannot read the transport
// headers it needs.
const CORS: Record<string, string> = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "POST, GET, DELETE, OPTIONS",
  "access-control-allow-headers":
    "authorization, x-api-key, content-type, accept, mcp-session-id, mcp-protocol-version, last-event-id",
  "access-control-expose-headers":
    "mcp-session-id, mcp-protocol-version, www-authenticate",
  "access-control-max-age": "86400",
};

function withCors(res: Response): Response {
  const headers = new Headers(res.headers);
  for (const [k, v] of Object.entries(CORS)) headers.set(k, v);
  return new Response(res.body, {
    status: res.status,
    statusText: res.statusText,
    headers,
  });
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...CORS },
  });
}

export type CallerResolver = (
  req: Request,
  requestId: string,
) => Promise<Caller | Response>;

export function handleRequestWithCaller(
  req: Request,
  resolve: CallerResolver,
  options: { healthPing?: HealthPing } = {},
): Promise<Response> {
  const requestId = crypto.randomUUID();
  // Every Sentry capture below this point, however deep, carries this request
  // id and the function name (lib/sentry.ts; scoped to this call chain only).
  return withRequestScope(
    { function: "mcp-server", request_id: requestId },
    () => handleScoped(req, resolve, options, requestId),
  );
}

/**
 * Why the MCP transport refused a request, from its JSON-RPC error body. The
 * SDK writes these (wrong Accept header, not a JSON-RPC message, a batch it
 * will not take); they say nothing about the caller's data. Capped, and never
 * throws: a body that is not what we expect is just "unknown".
 */
export async function refusalReason(res: Response): Promise<string> {
  try {
    const body = await res.clone().json() as {
      error?: { message?: unknown } | string;
    };
    const message = typeof body.error === "string"
      ? body.error
      : body.error?.message;
    return typeof message === "string" ? message.slice(0, 200) : "unknown";
  } catch {
    return "unknown";
  }
}

async function handleScoped(
  req: Request,
  resolve: CallerResolver,
  options: { healthPing?: HealthPing },
  requestId: string,
): Promise<Response> {
  const started = performance.now();
  const ctx: RequestContext = { requestId };
  let method: string | undefined;
  let tool: string | undefined;
  // Which CREDENTIAL was used, never the token itself. Two people share these
  // logs; without it there is no way to tell whose call failed.
  let userLabel: string | undefined;
  // The same question answered as an opaque id, for the error tracker. The
  // label is a person's name and a client's name; Sentry gets the id instead,
  // because "enough to act on" there means "which log", not "which human".
  let userId: string | undefined;
  let publicRoute: "preflight" | "health" | "oauth_discovery" | undefined;
  let httpStatus: number | undefined;

  const finish = (outcome: "ok" | "error", error?: string): void => {
    log(outcome === "ok" ? "info" : "error", "request", {
      request_id: requestId,
      rpc_method: method,
      tool,
      caller: userLabel,
      duration_ms: Math.round(performance.now() - started),
      outcome,
      // Every line says what status the caller actually got. Refusals before
      // the MCP layer (a GET, a malformed body, the transport's own 4xx) used
      // to read as outcome "ok" or carry no status, so the gateway's 400s had
      // nothing to correlate with (ST-71).
      http_status: httpStatus,
      ...(publicRoute ? { route: publicRoute, http_method: req.method } : {}),
      ...(error ? { error } : {}),
    });
  };

  try {
    // Preflight, before auth: a browser sends OPTIONS with no Authorization
    // header by design, so answering it with 401 breaks every browser client.
    if (req.method === "OPTIONS") {
      publicRoute = "preflight";
      httpStatus = 204;
      finish("ok");
      return new Response(null, { status: 204, headers: CORS });
    }

    // Unauthenticated liveness probe. Deliberately says nothing about who is
    // configured or which users exist -- it exists so uptime checks and the
    // "is this URL an MCP server" question do not need a credential.
    const url = new URL(req.url);
    if (req.method === "GET" && url.pathname.endsWith("/health")) {
      publicRoute = "health";
      const code = await mcpHealthStatus(options.healthPing);
      httpStatus = code;
      finish(
        code === 200 ? "ok" : "error",
        code === 503 ? "health unavailable" : undefined,
      );
      return json(code, code === 200 ? HEALTH_OK : HEALTH_DOWN);
    }

    // RFC 9728 discovery, before auth for the same reason as /health: a client
    // with no credential has to be able to learn how to get one.
    if (
      req.method === "GET" &&
      url.pathname.endsWith("/.well-known/oauth-protected-resource")
    ) {
      publicRoute = "oauth_discovery";
      const metadata = protectedResourceMetadata();
      httpStatus = 200;
      finish("ok");
      return json(200, metadata);
    }

    // Auth before anything else.
    const caller = await resolve(req, requestId);
    if (caller instanceof Response) {
      httpStatus = caller.status;
      finish(
        "error",
        caller.status === 401 ? "unauthorized" : "auth unavailable",
      );
      return withCors(caller);
    }
    userLabel = caller.label;
    userId = caller.userId;
    ctx.ephemeral = caller.ephemeral;
    ctx.promptVersion = caller.promptVersion ?? null;
    ctx.modelId = caller.modelId ?? null;

    // Stateless streamable HTTP: POST only. There is no session to resume, so
    // there is no SSE stream to GET and nothing for DELETE to tear down. 405
    // with `Allow` is the spec's answer for a server that does not offer them,
    // and clients fall back to POST-only cleanly.
    if (req.method !== "POST") {
      httpStatus = 405;
      finish("error", `method not allowed: ${req.method}`);
      return new Response(
        JSON.stringify({
          error: "Method not allowed. POST JSON-RPC to this endpoint.",
        }),
        {
          status: 405,
          headers: {
            "content-type": "application/json",
            allow: "POST",
            ...CORS,
          },
        },
      );
    }

    let parsedBody: unknown;
    try {
      parsedBody = await readBoundedJson(req, MCP_MAX_REQUEST_BODY_BYTES);
    } catch (error) {
      if (error instanceof RequestBodyError && error.status === 413) {
        httpStatus = 413;
        finish("error", "request body too large");
        return json(413, { error: "Request body is too large" });
      }
      httpStatus = 400;
      log("warn", "request_refused", {
        request_id: requestId,
        http_status: 400,
        reason: "invalid JSON body",
        content_type: req.headers.get("content-type") ?? undefined,
        content_length: req.headers.get("content-length") ?? undefined,
        caller: userLabel,
      });
      finish("error", "invalid JSON body");
      return json(400, {
        jsonrpc: "2.0",
        error: { code: -32700, message: "Parse error: invalid JSON" },
        id: null,
      });
    }

    const rpc = parsedBody as {
      method?: string;
      params?: { name?: string };
    } | null;
    method = rpc?.method;
    tool = method === "tools/call" ? rpc?.params?.name : undefined;

    const server = buildServer(ctx, caller.userId);
    const transport = new WebStandardStreamableHTTPServerTransport({
      enableJsonResponse: true,
    });
    await server.connect(transport);
    const response = await transport.handleRequest(req, { parsedBody });
    httpStatus = response.status;

    // The transport answers some requests itself, before any tool runs: a
    // client that does not Accept both JSON and SSE (406), a body that is not
    // a JSON-RPC message (400), a notification-only batch (202 is fine). Those
    // refusals were logged as outcome "ok", with no reason and no status.
    if (response.status >= 400) {
      const reason = await refusalReason(response);
      log("warn", "request_refused", {
        request_id: requestId,
        http_status: response.status,
        reason,
        rpc_method: method,
        accept: req.headers.get("accept") ?? undefined,
        content_type: req.headers.get("content-type") ?? undefined,
        caller: userLabel,
      });
      finish("error", ctx.toolError ?? `refused: ${reason}`);
      return withCors(response);
    }

    finish(ctx.toolError ? "error" : "ok", ctx.toolError);
    return withCors(response);
  } catch (err) {
    httpStatus = 500;
    const message = err instanceof Error ? err.message : String(err);
    log("error", "request_unhandled_error", {
      request_id: requestId,
      pg_code: pgCodeOf(err),
      error: message,
      stack: err instanceof Error ? err.stack : undefined,
    });
    // Alongside the log line, never instead of it. Inert unless SENTRY_DSN is
    // set; see lib/sentry.ts for why this is awaited rather than fired off.
    await captureError(err, {
      request_id: requestId,
      rpc_method: method,
      tool,
      user_id: userId,
    });
    finish("error", message);
    return json(500, {
      error: "Internal server error",
      request_id: requestId,
    });
  }
}

export async function handleRequest(req: Request): Promise<Response> {
  return handleRequestWithCaller(req, resolveCaller);
}
