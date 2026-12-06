// "Last time": what was actually logged the most recent time a planned day was
// trained. Shared by find_similar_days (which shows it) and
// repeat_planned_workout (which carries it forward), so the two describe the
// same session in the same words.
//
// Reads v_live_sets and v_adherence, never `sets`: voided sets and discarded
// sessions are already gone at the view, and a repeat built on a set the
// lifter corrected would carry the typo forward.

import type { Db } from "./db.ts";
import { chunk, inChunks, PAGE } from "./chunk.ts";
import { type LoggedSet, performedOrder, readsAsInstruction } from "./loop.ts";

export interface LastTimeSet extends LoggedSet {
  set_id: string;
  exercise_name: string | null;
  /** from v_adherence, for working/backoff sets that had a prescription */
  prescribed_load_kg?: number | null;
  rep_outcome?: "missed" | "hit" | "exceeded";
}

export interface NoteToConsider {
  exercise_id: string;
  exercise_name: string | null;
  set_index: number;
  note: string;
}

export interface LastTime {
  session: {
    id: string;
    started_at: string;
    ended_at: string | null;
    session_rpe: number | null;
    notes: string | null;
  };
  /** every live set of that session, in the order performed */
  sets: LastTimeSet[];
  /** exercise ids by FIRST performed_at */
  performed_order: string[];
  /** set notes that read as instructions to next time (see loop.ts) */
  notes_to_consider: NoteToConsider[];
  /** the remaining set notes, so nothing the lifter wrote is hidden */
  other_notes: NoteToConsider[];
}

interface SessionRow {
  id: string;
  planned_workout_id: string;
  started_at: string;
  ended_at: string | null;
  session_rpe: number | null;
  notes: string | null;
}

interface SetRow {
  id: string;
  session_id: string;
  exercise_id: string;
  set_index: number;
  set_type: string;
  load_kg: number;
  load_entry: string | null;
  entered_load: number | null;
  entered_unit: "kg" | "lb" | null;
  reps: number;
  performed_at: string;
}

/** PostgREST answers at most 1000 rows; a handful of sessions is far below
 *  that, but the cap is reported rather than trusted. */
const SET_CAP = PAGE;
const SESSION_CAP = PAGE;
const MAX_ROUNDS = 10;

/**
 * The most recent non-discarded session against each of `plannedWorkoutIds`,
 * with its sets, adherence and notes. `unresolved_day_ids` distinguishes a
 * bounded/inconclusive read from a day confirmed to have no trained session.
 * `incomplete_set_day_ids` marks chosen sessions whose returned sets are a
 * bounded prefix. Every read is owner-scoped because this is the service role.
 */
export async function lastTimeFor(
  db: Db,
  plannedWorkoutIds: string[],
): Promise<{
  byDay: Map<string, LastTime>;
  sets_truncated: boolean;
  unresolved_day_ids: string[];
  incomplete_set_day_ids: string[];
}> {
  const byDay = new Map<string, LastTime>();
  if (plannedWorkoutIds.length === 0) {
    return {
      byDay,
      sets_truncated: false,
      unresolved_day_ids: [],
      incomplete_set_day_ids: [],
    };
  }

  // Read a bounded page plus one row to detect whether a chunk was clipped by
  // its scan budget. Stable grouping order lets us identify which day groups
  // may continue beyond the page; no omitted session can be treated as empty.
  const candidates = new Map<string, SessionRow[]>();
  const sessionUncertain = new Set<string>();
  for (const ids of chunk(plannedWorkoutIds)) {
    const build = (from: number, to: number) =>
      db.client
        .from("sessions")
        .select(
          "id, planned_workout_id, started_at, ended_at, session_rpe, notes",
        )
        .eq("user_id", db.ownerId)
        .is("discarded_at", null)
        .in("planned_workout_id", ids)
        .order("planned_workout_id", { ascending: true })
        .order("started_at", { ascending: false })
        .order("id", { ascending: true })
        .range(from, to);
    const first = await inChunks<SessionRow>(
      ids,
      "sessions against planned days",
      () => build(0, SESSION_CAP - 1),
    );
    let overflow: SessionRow[] = [];
    if (first.length === SESSION_CAP) {
      overflow = await inChunks<SessionRow>(
        ids,
        "sessions against planned days",
        () => build(SESSION_CAP, SESSION_CAP),
      );
    }
    const ordered = first.sort((a, b) =>
      a.planned_workout_id.localeCompare(b.planned_workout_id) ||
      b.started_at.localeCompare(a.started_at) || a.id.localeCompare(b.id)
    );
    for (const s of ordered) {
      const list = candidates.get(s.planned_workout_id);
      if (list === undefined) candidates.set(s.planned_workout_id, [s]);
      else list.push(s);
    }
    if (overflow.length > 0) {
      const tail = ordered[ordered.length - 1]!.planned_workout_id;
      const firstOverflow = overflow[0]!.planned_workout_id;
      for (const id of ids) {
        if (id > tail && id >= firstOverflow) sessionUncertain.add(id);
        else if (id === tail && firstOverflow === tail) {
          sessionUncertain.add(id);
        }
      }
    }
  }

  // This existing SQL view emits one row per live session with sets. It proves
  // existence without allowing one large session to consume the row cap and
  // hide another candidate's sets.
  const candidateSessions = [...candidates.values()].flatMap((rows) =>
    rows.slice(0, MAX_ROUNDS)
  );
  const setBearingRows = await inChunks<{ session_id: string }>(
    candidateSessions.map((s) => s.id),
    "last-time session set counts",
    (ids) =>
      db.client.from("v_session_set_counts")
        .select("session_id")
        .eq("user_id", db.ownerId)
        .in("session_id", ids),
  );
  const sessionsWithSets = new Set(setBearingRows.map((r) => r.session_id));
  const latest = new Map<string, SessionRow>();
  const unresolved = new Set<string>();
  for (const dayId of plannedWorkoutIds) {
    const rows = candidates.get(dayId) ?? [];
    const probes = rows.slice(0, MAX_ROUNDS);
    const found = probes.find((s) => sessionsWithSets.has(s.id));
    if (found) latest.set(dayId, found);
    else if (probes.length >= MAX_ROUNDS || sessionUncertain.has(dayId)) {
      unresolved.add(dayId);
    }
  }

  if (latest.size === 0) {
    return {
      byDay,
      sets_truncated: false,
      unresolved_day_ids: plannedWorkoutIds.filter((id) => unresolved.has(id)),
      incomplete_set_day_ids: [],
    };
  }

  const setRows: SetRow[] = [];
  const incompleteSetDays = new Set<string>();
  const sessionToDay = new Map(
    [...latest].map(([dayId, s]) => [s.id, dayId] as const),
  );
  // Detailed sets are also bounded per 100-session query chunk. The session
  // aggregate above already proved which candidate was newest; if a details
  // page ends before one selected session is complete, callers get an explicit
  // incomplete marker and must not repeat it as if the set list were whole.
  for (const ids of chunk([...latest.values()].map((s) => s.id))) {
    const build = (from: number, to: number) =>
      db.client
        .from("v_live_sets")
        .select(
          "id, session_id, exercise_id, set_index, set_type, load_kg, load_entry, reps, performed_at, entered_load, entered_unit",
        )
        .eq("user_id", db.ownerId)
        .in("session_id", ids)
        .order("session_id", { ascending: true })
        .order("performed_at", { ascending: false })
        .order("id", { ascending: true })
        .range(from, to);
    const first = await inChunks<SetRow>(
      ids,
      "last time's sets",
      () => build(0, SET_CAP - 1),
    );
    setRows.push(...first);
    if (first.length === SET_CAP) {
      const overflow = await inChunks<SetRow>(
        ids,
        "last time's sets",
        () => build(SET_CAP, SET_CAP),
      );
      if (overflow.length > 0) {
        const tail = first[first.length - 1]!.session_id;
        const probe = overflow[0]!.session_id;
        for (const sessionId of ids) {
          if (sessionId > tail || (sessionId === tail && probe === tail)) {
            const dayId = sessionToDay.get(sessionId);
            if (dayId) incompleteSetDays.add(dayId);
          }
        }
      }
    }
  }
  for (const [dayId, sessionRow] of latest) {
    if (!setRows.some((r) => r.session_id === sessionRow.id)) {
      latest.delete(dayId);
      unresolved.add(dayId);
    }
  }
  if (latest.size === 0) {
    return {
      byDay,
      sets_truncated: incompleteSetDays.size > 0,
      unresolved_day_ids: plannedWorkoutIds.filter((id) => unresolved.has(id)),
      incomplete_set_day_ids: plannedWorkoutIds.filter((id) =>
        incompleteSetDays.has(id)
      ),
    };
  }
  setRows.sort((a, b) =>
    a.performed_at < b.performed_at
      ? -1
      : a.performed_at > b.performed_at
      ? 1
      : 0
  );
  const sessionIds = [...latest.values()].map((s) => s.id);

  const exIds = [...new Set(setRows.map((r) => r.exercise_id))];
  const setIds = setRows.map((r) => r.id);
  // Three small reads, in sequence: PostgREST calls from an edge function are
  // milliseconds apart and the code that reads them stays flat.
  const nameRows = await inChunks<{ id: string; name: string }>(
    exIds,
    "exercise names",
    (ids) => db.client.from("exercises").select("id, name").in("id", ids),
  );
  const noteRows = await inChunks<{ set_id: string; note: string }>(
    setIds,
    "set notes",
    (ids) =>
      db.client
        .from("set_notes")
        .select("set_id, note")
        .eq("user_id", db.ownerId)
        .in("set_id", ids),
  );
  const adherenceRows = await inChunks<{
    set_id: string;
    prescribed_load_kg: number | null;
    rep_outcome: "missed" | "hit" | "exceeded";
  }>(
    sessionIds,
    "adherence",
    (ids) =>
      db.client
        .from("v_adherence")
        .select("set_id, prescribed_load_kg, rep_outcome")
        .eq("user_id", db.ownerId)
        .in("session_id", ids),
  );
  const nameById = new Map(nameRows.map((e) => [e.id, e.name] as const));
  const noteById = new Map(noteRows.map((n) => [n.set_id, n.note] as const));
  const adherenceById = new Map(
    adherenceRows.map((a) => [a.set_id, a] as const),
  );

  const setsBySession = new Map<string, LastTimeSet[]>();
  for (const r of setRows) {
    const note = noteById.get(r.id);
    const adh = adherenceById.get(r.id);
    const row: LastTimeSet = {
      set_id: r.id,
      exercise_id: r.exercise_id,
      exercise_name: nameById.get(r.exercise_id) ?? null,
      set_index: r.set_index,
      set_type: r.set_type,
      load_kg: r.load_kg,
      load_entry: r.load_entry,
      entered_load: r.entered_load ?? null,
      entered_unit: r.entered_unit ?? null,
      reps: r.reps,
      performed_at: r.performed_at,
      ...(note === undefined ? {} : { note }),
      ...(adh === undefined ? {} : {
        prescribed_load_kg: adh.prescribed_load_kg,
        rep_outcome: adh.rep_outcome,
      }),
    };
    const list = setsBySession.get(r.session_id);
    if (list === undefined) setsBySession.set(r.session_id, [row]);
    else list.push(row);
  }

  for (const [dayId, s] of latest) {
    const sets = setsBySession.get(s.id) ?? [];
    const noted = sets.filter((x): x is LastTimeSet & { note: string } =>
      x.note !== undefined && x.note.trim() !== ""
    );
    const toNote = (x: LastTimeSet & { note: string }): NoteToConsider => ({
      exercise_id: x.exercise_id,
      exercise_name: x.exercise_name,
      set_index: x.set_index,
      note: x.note,
    });
    byDay.set(dayId, {
      session: {
        id: s.id,
        started_at: s.started_at,
        ended_at: s.ended_at,
        session_rpe: s.session_rpe,
        notes: s.notes,
      },
      sets,
      performed_order: performedOrder(sets),
      notes_to_consider: noted.filter((x) => readsAsInstruction(x.note)).map(
        toNote,
      ),
      other_notes: noted.filter((x) => !readsAsInstruction(x.note)).map(toNote),
    });
  }
  return {
    byDay,
    sets_truncated: incompleteSetDays.size > 0,
    unresolved_day_ids: plannedWorkoutIds.filter((id) => unresolved.has(id)),
    incomplete_set_day_ids: plannedWorkoutIds.filter((id) =>
      incompleteSetDays.has(id)
    ),
  };
}
