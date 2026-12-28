// Error handling for tool handlers. ToolError carries a message that is safe
// to show the caller (validation failures, missing rows). Anything else is
// logged in full server-side and returned as a generic message + request id.

// Extensionless on purpose: type-only import (erased at runtime), and the
// extensionless path is the one whose types resolve under Deno.
import type { CallToolResult } from "@modelcontextprotocol/sdk/types";
import { log } from "./log.ts";
import { captureError, pgCodeOf } from "./sentry.ts";

/** Expected, user-facing tool failure. The message goes to the client verbatim. */
export class ToolError extends Error {}

/**
 * An unexpected database error that keeps its Postgres/PostgREST code. The
 * shared unwrappers (`must`, `inChunks`) used to throw `new Error(message)`,
 * which dropped the one field that says WHAT failed: a statement timeout
 * (57014) and a missing column read the same to Sentry. Still a plain Error to
 * guard(), so it is logged, reported and answered generically exactly as before.
 */
export class DbError extends Error {
  readonly code: string | undefined;
  constructor(message: string, code: string | null | undefined) {
    super(message);
    this.name = "DbError";
    this.code = typeof code === "string" && code.length > 0 ? code : undefined;
  }
}

/** `what: message`, as a DbError carrying the code. */
export function dbError(
  what: string,
  error: { message: string; code?: string | null },
): DbError {
  return new DbError(`${what}: ${error.message}`, error.code);
}

/** Per-request state shared between index.ts and the tool guard. */
export interface RequestContext {
  requestId: string;
  ephemeral?: boolean;
  /**
   * TP-9: the in-app coach's PROMPT_VERSION and model for the turn this
   * request serves, read from the turn's token (mcp_tokens). Absent or null
   * for every other caller: the server never guesses which model is behind a
   * long-lived token or an OAuth client.
   */
  promptVersion?: string | null;
  modelId?: string | null;
  /** Set by guard() when a tool call fails; index.ts logs it as the outcome. */
  toolError?: string;
}

/** The PostgREST error fields the mappers below read. */
export interface DbErrorLike {
  code?: string | null;
  message: string;
  hint?: string | null;
}

/**
 * A database refusal that is the system working, not a bug: the plan-lock
 * triggers (55000 open session, 23001 day referenced by a session) and the
 * training-max history trigger (23514). The DB message and hint are written
 * for exactly this reader, so they go to the model verbatim; anything else
 * stays a plain Error and reaches Sentry via guard().
 */
export function dbRefusal(
  error: DbErrorLike,
  what: string,
  codes: readonly string[],
): Error {
  if (error.code && codes.includes(error.code)) {
    return new ToolError(
      `${what} was refused: ${error.message}.` +
        (error.hint ? ` ${error.hint}` : ""),
    );
  }
  return dbError(what, error);
}

/**
 * SQLSTATE 54000 from `cap_open_proposals()` (20261208080000, ST-183;
 * 20261208230000, #116): the
 * athlete already has the most coach proposals of that kind waiting. Its
 * message and hint say how many and what to do, for the model, so the
 * proposal tools pass it through `dbRefusal`.
 */
export const OPEN_PROPOSALS_FULL = "54000";

/**
 * SQLSTATE 23P01 (exclusion_violation) from the one-lead-per-block rule
 * (20261209130000, #199): a season draft whose phases share days but name two
 * different `block_lead` values. guard_season_proposal raises it on the
 * season_proposals insert, the only 23P01 that insert can raise, and its
 * message names both phases and their leads, so propose_season passes it
 * through `dbRefusal`. validateSeason refuses the same draft first; this is
 * the database's word when the two ever disagree.
 */
export const BLOCK_LEAD_CONFLICT = "23P01";

/**
 * SQLSTATE 23514 from the coach_observations trigger
 * `guard_under_fuelling_observation()` (20261209150000, TP-11): an
 * observation citing fuel.under_fuelling is accepted only when the engine's
 * count holds and the rule's repeat window has passed. Its message and hint
 * say which, for the model, so record_observation passes it through
 * `dbRefusal` (a CHECK on the row's own fields is the same code, and its
 * message is as useful).
 */
export const OBSERVATION_REFUSED = "23514";

/**
 * The plan-writing functions refuse a CONFIRMED program when the caller's
 * confirm_change is false, re-checked under the program lock
 * (replace_planned_workout_prescriptions, repeat_planned_workout_atomic,
 * write_program_atomic; ST-191). A tool pre-checks the same thing first, so
 * reaching this means a confirm committed between the tool's read and its
 * write: the model needs to ask the user, not see a server error.
 */
export function isConfirmChangeRefusal(error: DbErrorLike): boolean {
  return error.code === "22023" && error.message.includes("requires confirm_change");
}

/**
 * Refuse a call from an ephemeral token (the in-app coach's per-turn token).
 * The code half of the coach's disabled tools: the connector turns them off
 * too, but a connector config that drifts or misspells a name must not reopen
 * a destructive write. `instead` says where the person can do it.
 */
export function refuseIfEphemeral(
  ctx: RequestContext,
  action: string,
  instead = "Confirm from Claude Desktop or the plan editor.",
): void {
  if (ctx.ephemeral) {
    throw new ToolError(`The in-app coach cannot ${action}. ${instead}`);
  }
}

export function errorResult(text: string): CallToolResult {
  return { isError: true, content: [{ type: "text", text }] };
}

/**
 * Success result: data as compact JSON in a text block, optionally preceded by
 * extra text blocks (e.g. the upsert_program markdown table). Never indented:
 * the reader is a model, and indentation was about a third of a large answer.
 */
export function jsonResult(
  data: unknown,
  ...preamble: string[]
): CallToolResult {
  return {
    content: [
      ...preamble.map((text) => ({ type: "text" as const, text })),
      { type: "text" as const, text: JSON.stringify(data) },
    ],
  };
}

/**
 * Wrap a tool handler body. ToolError -> its message as an MCP tool error.
 * Anything else -> full detail logged, generic message + request id returned.
 */
export async function guard(
  ctx: RequestContext,
  tool: string,
  fn: () => Promise<CallToolResult>,
): Promise<CallToolResult> {
  try {
    return await fn();
  } catch (err) {
    if (err instanceof ToolError) {
      ctx.toolError = err.message;
      return errorResult(err.message);
    }
    const message = err instanceof Error ? err.message : String(err);
    ctx.toolError = message;
    log("error", "tool_unexpected_error", {
      request_id: ctx.requestId,
      tool,
      pg_code: pgCodeOf(err),
      error: message,
      stack: err instanceof Error ? err.stack : undefined,
    });
    // Reported as well as logged. This branch, not handleRequest's catch, is
    // where nearly everything that goes wrong in this server ends up: MCP
    // returns a tool failure as a successful HTTP response carrying an error
    // result, so a tool that throws never reaches the top-level handler. The
    // ToolError branch above deliberately does not report — a validation
    // message is the system working. Only the arguments-free facts go up; a
    // tool's arguments are the caller's training data.
    await captureError(err, { request_id: ctx.requestId, tool });
    return errorResult(
      "Unexpected server error. The fault is in the server, not in what you sent, so changing the " +
        "arguments will not help. A read can be tried once more. After a write, read the record back " +
        "before trying again: it may already have been saved. If it fails again, tell the user, with " +
        `request_id ${ctx.requestId} for the function logs.`,
    );
  }
}
