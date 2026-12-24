// Who may change a SHARED exercise-library row (ST-20, register BE-022;
// docs/decisions.md 2026-12-09 "Shared exercise edits"). Shared means every
// source but 'custom' ('free-exercise-db', 'curated', 'edited'): every account
// reads those rows, so one account's edit changes the name every other
// account's coach reads, their load-entry and plate defaults, and where the
// lift sits on their Strength panel.
//
// The list is the `LIBRARY_EDITORS` secret on mcp-server: user UUIDs separated
// by commas. It follows the coach's COACH_ALLOWED_USERS parse
// (coach/lib/allowlist.ts: trim, split on commas, compare in lower case) with
// two differences, which is why it is not that helper:
//   - unset or empty means NOBODY, not "not configured": every other tool has
//     to keep working, so there is no 503 to give;
//   - only a well-formed UUID counts. Anything else ('*', 'all', a typo) names
//     no one, so junk can never widen the list.
// A custom row is never gated here: its owner edits it as before, and another
// account's custom row is refused upstream as unknown (canSeeExercise).
//
// Read per call, never cached at module scope. Postgres RLS is not involved:
// the MCP server is the service role, and `authenticated` has no UPDATE on a
// shared row at all (exercises_update_own_custom wants source = 'custom').

import { ToolError } from "./errors.ts";

/** The secret's name, for the env read and the docs. */
export const LIBRARY_EDITORS_ENV = "LIBRARY_EDITORS";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/**
 * The editors a raw `LIBRARY_EDITORS` value names, in lower case. Each entry is
 * trimmed; an entry that is not a UUID is dropped. Unset, empty, whitespace or
 * nothing but junk is the empty set: nobody.
 */
export function parseLibraryEditors(
  raw: string | undefined,
): ReadonlySet<string> {
  const editors = new Set<string>();
  for (const entry of (raw ?? "").split(",")) {
    const id = entry.trim().toLowerCase();
    if (UUID.test(id)) editors.add(id);
  }
  return editors;
}

/** The current list, read from the environment at call time. */
export function libraryEditorsFromEnv(): ReadonlySet<string> {
  return parseLibraryEditors(Deno.env.get(LIBRARY_EDITORS_ENV));
}

/**
 * Refuse a change to a shared row unless the caller is a listed editor. A
 * 'custom' row passes untouched. Call it AFTER the visibility check, so another
 * account's custom row still reads as unknown, and BEFORE any write: the
 * refusal changes nothing. It only says that a shared row is shared, which
 * every account can already read.
 */
export function assertMayEditLibraryRow(
  id: string,
  source: string,
  userId: string,
  editors: ReadonlySet<string> = libraryEditorsFromEnv(),
): void {
  if (source === "custom") return;
  if (editors.has(userId.trim().toLowerCase())) return;
  throw new ToolError(
    `'${id}' is a shared library row (source '${source}'). Only a library ` +
      "editor the operator has named can change shared rows, so nothing was " +
      "changed. For yourself instead: set_exercise_note for a private cue, " +
      "add_exercise for your own variant, or the exercise's settings in the " +
      "app for load entry, plates and step. To fix the shared library itself, " +
      "ask the operator.",
  );
}
