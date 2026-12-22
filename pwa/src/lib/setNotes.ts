// Merging a freshly fetched set-note map into what the screen already holds.
//
// set_notes is last-write-wins and the SERVER row is the acknowledged truth.
// The device cache holds acknowledged notes too, and an older copy of one must
// never beat a newer server note (UI-21): only a note this device still OWES
// the server (queued, dead or typed this visit) keeps its local text.

import type { OutboxEntry } from "./outbox";

/** The database refuses a longer one (20261222700100), as it does a check-in
 *  note. Counted in characters, as Postgres counts them. */
export const SET_NOTE_MAX_CHARS = 1000;

export function setNoteTooLong(note: string): boolean {
  return [...note].length > SET_NOTE_MAX_CHARS;
}

/** Current owner's set_notes writes still in the queue, dead ones included. */
export function pendingSetNotes(
  entries: readonly OutboxEntry[],
  ownerId: string,
): Record<string, string> {
  const notes: Record<string, string> = {};
  for (const e of entries) {
    if (e.op === null) continue;
    if (
      e.user_id === ownerId &&
      e.op.kind === "insert" && e.op.table === "set_notes"
    ) {
      notes[e.op.payload.set_id] = e.op.payload.note;
    }
  }
  return notes;
}

/**
 * `owed` = set ids whose local note is unsent. Everything else takes the
 * server's text. A local note the server does not list at all is kept: it may
 * be in flight, and a note is never deleted by a read that merely lacks it.
 */
export function mergeSetNotes(
  fresh: Record<string, string>,
  pending: Record<string, string>,
  editedAfterRead: Record<string, string>,
): Record<string, string> {
  const next: Record<string, string> = { ...fresh };
  Object.assign(next, pending, editedAfterRead);
  return next;
}
