// The MCP tools the in-app coach cannot call, named at the connector.
//
// The coach gets the full MCP surface EXCEPT these. Claude Desktop keeps them;
// the in-app coach has no coaching use for them, and turning them off converts
// "the prompt says ask first" into something an injected instruction cannot
// reach. Dependency-free on purpose: the MCP server's tests import it to check
// every name against the registered tools, because the connector ignores a
// misspelled key and that would leave the real tool ON without a sound.
//
// Re-enabling any of these for the coach is a security decision, not a bug fix
// (docs/rules/coach-and-mcp.md § Coach: disabled tools). The destructive and
// shared-row ones also refuse ephemeral coach tokens in code
// (`refuseIfEphemeral` in the MCP server), so a connector change alone does not
// reopen them.
export const COACH_DISABLED_TOOLS = [
  // Destructive.
  "delete_program",
  "delete_exercise",
  // update_exercise is here because the exercise library is SHARED: everything
  // not sourced 'custom' is one library that every user reads. Renaming a
  // seeded row is a write nobody can see happening, and that name then flows
  // into every other user's model context through search_exercises,
  // get_program and the context block. There is no coaching reason to rename a
  // shared movement, and a screenshot the coach is asked to parse is exactly
  // the untrusted input that would ask for it.
  "update_exercise",
  // B · plan layer. The in-app coach READS the training plan on every turn
  // (get_training_plan stays on, and the context block carries the current
  // phase) and cannot write it. This is a deliberate authority split, not a
  // safety patch: strategy is set at a desk with time to think, and tactics are
  // set between sets. A coach that can rewrite the strategy mid-workout because
  // the lifter is tired is the wrong coach. Claude Desktop keeps both.
  "set_training_plan",
  "confirm_training_plan",
  // The coach drafts; a person confirms outside the in-app coach.
  "confirm_program",
  // ST-140: standing memory (injuries, constraints) is read by every later
  // answer, so deleting or rewording a fact is the same harm as deleting a
  // program, and a screenshot or file the coach is asked to read could carry
  // text asking for it. `remember` stays on: it only adds a line, which cannot
  // remove the injury fact beside it. The lifter's own corrections still land,
  // additively, through the post-turn extraction pass, which reads only what
  // they typed. Deleting or rewording a fact is done from a client the lifter
  // drives directly (Claude Desktop with a long-lived token today).
  "forget",
  "update_memory",
  // TP-6 (spec 4.3): "confirm_zone_set is OFF for the in-app coach". It is not
  // listed because it does not exist: zone_sets' trigger accepts a
  // confirmation only from the athlete's own session, so no MCP caller can
  // confirm an anchor, and propose_zone_set (on) only proposes. The connector
  // ignores unknown names, and coachSurface.test.ts fails if a zone-set confirm
  // tool is ever registered, so adding one forces a decision here.
] as const;

/**
 * Destructive tools (annotated `destructiveHint: true`) the coach KEEPS, each
 * one reviewed. A new destructive tool must land in this list or in
 * COACH_DISABLED_TOOLS before its tests pass, so nobody leaves one on for the
 * coach by not deciding — which is how `forget` was found on (ST-140). These
 * stay because changing the plan between sets is the coach's job and each
 * either refuses a live-plan change from an ephemeral token or writes only the
 * lifter's own coaching data:
 */
export const COACH_REVIEWED_DESTRUCTIVE_TOOLS = [
  "update_planned_workout",
  "repeat_planned_workout",
  "set_goal",
  "set_training_max",
  "set_exercise_note",
] as const;

/** The connector `configs` block: every disabled tool, `enabled: false`. */
export function coachToolConfigs(): Record<string, { enabled: false }> {
  return Object.fromEntries(
    COACH_DISABLED_TOOLS.map((name) => [name, { enabled: false as const }]),
  );
}
