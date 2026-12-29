// The in-app coach's MCP tool surface, named at the connector.
//
// A POSITIVE allowlist (ST-39, register BE-055). The connector's default is
// OFF (`default_config: { enabled: false }`) and only COACH_ALLOWED_TOOLS are
// turned on, each with the reason it was reviewed in. A tool the MCP server
// registers later is therefore off for the in-app coach until someone adds it
// here with a reason; Claude Desktop and other long-lived clients get it at
// once. Before 2026-12-09 this was a deny-list and a new tool was ON for the
// coach unless someone remembered to turn it off.
//
// Every registered tool must sit in exactly one of the two lists:
// mcp-server/lib/coachSurface.test.ts fails on an unlisted tool, on a listed
// name that is not registered, and on a tool in both. So a tool built for the
// coach is not silently missing either, and a misspelled name (the connector
// ignores unknown keys) is caught.
//
// Dependency-free on purpose: the MCP server's tests import it. The file keeps
// its deny-list-era name because AGENTS.md, the rules and the register cite
// this path.
//
// Adding a tool here, or moving one from COACH_DISABLED_TOOLS, is a security
// decision, not a bug fix (docs/rules/coach-and-mcp.md § Coach: disabled
// tools). The destructive and shared-row tools also refuse ephemeral coach
// tokens in code (`refuseIfEphemeral` in the MCP server), so a connector
// change alone does not reopen them.

/**
 * The tools the in-app coach may call, each with why. Every read is scoped to
 * the token's user (`db.ownerId`), like every MCP tool. Reviewed 2026-12-09
 * from the 59 tools the coach had under the deny-list: the set is unchanged.
 */
export const COACH_ALLOWED_TOOLS = {
  // Reads. Each writes nothing.
  search_exercises: "Read: the library the caller can see; every write needs its ids.",
  resolve_exercises: "Read: search_exercises' matcher, batched, for parsing a coach's screenshot.",
  get_lift_history: "Read: the lifter's own sets for one exercise.",
  get_recent_sessions: "Read: the lifter's own sessions.",
  get_checkins: "Read: the lifter's own check-ins.",
  get_checkin_buckets: "Read: check-ins summarised by day and time of day.",
  get_bodyweight: "Read: bodyweight through v_bodyweight, its one read.",
  get_activities: "Read: endurance activities, filtered by the data-origin policy.",
  get_activity: "Read: one activity in detail, filtered by the data-origin policy.",
  get_wellness: "Read: resting HR, HRV and sleep, each mean with its count.",
  get_injuries: "Read: injury episodes the athlete confirmed.",
  get_goal_progress: "Read: goal progress through v_goal_progress.",
  get_volume: "Read: weekly volume from the SQL views.",
  get_training_maxes: "Read: the maxes in effect; needed before writing a %TM program.",
  get_week_summary: "Read: v_weekly_summary's two counts, never a ratio.",
  get_strength_status: "Read: fractional sets, fatigue flags and gate inputs from SQL views.",
  suggest_trim: "Read: proposes what to drop from one day when time is short.",
  get_memory: "Read: standing memory.",
  list_programs: "Read: the live programs.",
  get_trends: "Read: bodyweight, energy and top-lift trends.",
  get_session_diff: "Read: the plan against what was logged in one session.",
  get_program: "Read: the current program; read before any plan edit.",
  get_exercise_notes: "Read: the lifter's standing movement notes.",
  get_observations: "Read: the coach's own conclusions.",
  find_similar_days: "Read: matching days; runs before update_planned_workout.",
  get_training_plan: "Read: strategy. The coach reads it and cannot write it.",
  get_season: "Read: the live season.",
  get_weekly_continuity: "Read: v_weekly_continuity's counts per week, never a ratio.",
  get_gear: "Read: the athlete's gear.",
  get_race_debriefs: "Read: confirmed race debriefs.",
  get_adaptation_evidence: "Read: the evidence for adapting training.",
  get_adaptation_proposals: "Read: adaptation proposals and their state.",
  get_guardrails: "Read: today's guardrails.",
  calculate_zones: "Read: arithmetic on test numbers the athlete gives.",
  get_zone_sets: "Read: running anchors and pending proposals.",
  get_training_state: "Read: coach_state, the document the per-turn block renders.",
  get_fuelling: "Read: fuelling and protein, every figure a model read.",
  get_block_review: "Read: one block's evidence, a model read, and the reviews already filed.",
  get_race_readiness: "Read: where they stand for their race, a model read; writes nothing.",
  list_feedback: "Read: the lifter's own filed feedback.",

  // Additive writes. Each adds or closes the lifter's own row; none deletes or
  // rewrites another.
  remember: "Adds one standing fact; cannot remove the fact beside it (ST-140).",
  upsert_program: "Drafts a new program; it lands unconfirmed and confirm_program is off.",
  add_exercise: "Adds a private custom exercise; the shared library is untouched.",
  submit_feedback: "Files the lifter's own app feedback, stamped in_app_coach.",
  resolve_feedback: "Marks the lifter's own feedback dealt with; nothing is deleted.",
  record_observation: "The coach's own conclusion with frozen evidence; the spec's mechanism.",
  resolve_observation: "Closes or supersedes the coach's own observation; nothing is deleted.",

  // Proposals. Each writes an unconfirmed row that only the athlete's own
  // session can confirm: a trigger refuses any other confirmer, and this token
  // is service-role.
  propose_injury_episode: "Proposal: an injury the athlete told the coach about.",
  propose_season: "Proposal: a season draft.",
  propose_phase_change: "Proposal: a phase change in the live season.",
  record_disruption: "Proposal: a disruption the athlete told the coach about.",
  propose_activity_annotation: "Proposal: the post-run log the athlete dictated.",
  propose_race_debrief: "Proposal: the race debrief the athlete told the coach.",
  propose_deload: "Proposal: a deload, never automatic.",
  propose_adjustment: "Proposal: a change inside the current phase.",
  propose_zone_set: "Proposal: a running anchor from a test the athlete described.",
  get_external_plan: "Read: the running plan the athlete's own coach wrote.",
  propose_external_plan: "Proposal: a draft copy of that plan; only the athlete confirms it.",
  propose_cost_label: "Proposal: what an exercise costs the athlete, in the words they used.",
  review_block: "Files a frozen review the athlete reads; it applies nothing and names proposals already waiting.",

  // Destructive, reviewed to stay on: COACH_REVIEWED_DESTRUCTIVE_TOOLS.
  update_planned_workout:
    "Edits one day, the coach's job. A day on a confirmed program needs confirm_change, refused for this token.",
  repeat_planned_workout:
    "Schedules a day again. confirm_change on a confirmed program is refused for this token.",
  set_goal: "Replaces the lifter's own goal for one exercise.",
  set_race:
    "As harmless as set_goal: the athlete's own race, a plain fact. Nothing is deleted, another account is never touched, and a value they gave before changes only with confirm_change.",
  set_training_max: "Adds a max; history is kept and a max logged sets used is never overwritten.",
  set_exercise_note: "Replaces the lifter's own standing note for one movement.",
} as const satisfies Record<string, string>;

/**
 * The tools reviewed and kept OFF for the in-app coach, each with why. Under
 * the allowlist the connector default already leaves them off; the request
 * still names each one `enabled: false`, so they stay off even if someone
 * drops `default_config`. Claude Desktop keeps all of them.
 */
export const COACH_DISABLED_TOOLS = {
  // Destructive.
  delete_program: "Destructive: deletes a program.",
  delete_exercise: "Destructive: deletes an exercise.",
  // The exercise library is SHARED: everything not sourced 'custom' is one
  // library that every user reads. Renaming a seeded row is a write nobody can
  // see happening, and that name then flows into every other user's model
  // context through search_exercises, get_program and the context block.
  // There is no coaching reason to rename a shared movement, and a screenshot
  // the coach is asked to parse is exactly the untrusted input that would ask
  // for it.
  update_exercise: "Shared-row write: renames a library row other people read.",
  // B · plan layer. The in-app coach READS the training plan on every turn
  // (get_training_plan stays on, and the context block carries the current
  // phase) and cannot write it. A deliberate authority split, not a safety
  // patch: strategy is set at a desk with time to think, and tactics are set
  // between sets. A coach that can rewrite the strategy mid-workout because
  // the lifter is tired is the wrong coach.
  set_training_plan: "Strategy is a desk decision; the coach reads the plan and cannot write it.",
  confirm_training_plan: "Strategy is a desk decision; a person confirms it outside the coach.",
  confirm_program: "The coach drafts; a person confirms outside the in-app coach.",
  // ST-140: standing memory (injuries, constraints) is read by every later
  // answer, so deleting or rewording a fact is the same harm as deleting a
  // program, and a screenshot or file the coach is asked to read could carry
  // text asking for it. `remember` stays on: it only adds a line. The
  // lifter's own corrections still land, additively, through the post-turn
  // extraction pass, which reads only what they typed.
  forget: "Deletes a standing fact every later answer reads (ST-140).",
  update_memory: "Rewords a standing fact every later answer reads (ST-140).",
  // TP-6 (spec 4.3): "confirm_zone_set is OFF for the in-app coach". It is not
  // listed because it does not exist: zone_sets' trigger accepts a
  // confirmation only from the athlete's own session, so no MCP caller can
  // confirm an anchor, and propose_zone_set (on) only proposes.
  // coachSurface.test.ts fails if a zone-set confirm tool is ever registered.
} as const satisfies Record<string, string>;

/**
 * Destructive tools (annotated `destructiveHint: true`) the coach KEEPS, each
 * one reviewed. A destructive tool in COACH_ALLOWED_TOOLS must also be here,
 * so nobody turns one on for the coach without deciding — which is how
 * `forget` was found on (ST-140). These stay because changing the plan
 * between sets is the coach's job and each either refuses a live-plan change
 * from an ephemeral token or writes only the lifter's own coaching data.
 */
export const COACH_REVIEWED_DESTRUCTIVE_TOOLS = [
  "update_planned_workout",
  "repeat_planned_workout",
  "set_goal",
  "set_race",
  "set_training_max",
  "set_exercise_note",
] as const satisfies readonly (keyof typeof COACH_ALLOWED_TOOLS)[];

export type CoachToolConfig = { enabled: boolean };

/** The connector's `mcp_toolset` entry for the in-app coach. */
export interface CoachToolset {
  type: "mcp_toolset";
  mcp_server_name: string;
  default_config: { enabled: false };
  configs: Record<string, CoachToolConfig>;
}

/**
 * Off by default; every allowed tool on; every disabled tool off by name as
 * well (belt and braces if `default_config` is ever dropped). Disabled is
 * written last, so a name that somehow landed in both lists stays off.
 */
export function coachToolset(mcpServerName: string): CoachToolset {
  return {
    type: "mcp_toolset",
    mcp_server_name: mcpServerName,
    default_config: { enabled: false },
    configs: {
      ...Object.fromEntries(
        Object.keys(COACH_ALLOWED_TOOLS).map((name) => [name, { enabled: true }]),
      ),
      ...Object.fromEntries(
        Object.keys(COACH_DISABLED_TOOLS).map((name) => [name, { enabled: false }]),
      ),
    },
  };
}

/**
 * Whether the connector offers `name` to the model under `toolset`: the tool's
 * own `configs` entry first, then `default_config`, then ON (the documented
 * resolution). Lets the tests read a toolset the way the provider does.
 */
export function connectorEnables(
  toolset: { default_config?: { enabled?: boolean }; configs?: Record<string, { enabled?: boolean }> },
  name: string,
): boolean {
  return toolset.configs?.[name]?.enabled ?? toolset.default_config?.enabled ?? true;
}
