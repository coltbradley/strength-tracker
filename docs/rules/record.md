# The training record: sets, sessions, voids, notes

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Who writes the training record

- `sets`, `sessions`, `set_voids`, and `set_notes` are written ONLY by the
  PWA. MCP tools never write them.

## Append-only sets and corrections

- `sets` is append-only. No update/delete paths anywhere (RLS enforces this).
  Corrections are voids: an insert into `set_voids` (itself append-only)
  hides a set from every view. Never add an update or delete policy.
  "Editing" a logged set in the PWA is a void PLUS a new row at the same
  `set_index` with the same `performed_at`, rest and prescription
  (`pwa/src/lib/corrections.ts`); only load, reps, type and rpe change. Never
  give it the next index: that is how a corrected set 2 became set 5.
  `isNoopCorrection` normalises undefined to null before comparing, because a
  row cached before a column exists reads back undefined and `undefined ===
null` is false: without it, saving an unrated set unrated writes a void and a
  duplicate row.
  `set_notes` is the one editable set-adjacent row (a user annotation,
  last-write-wins) — the sessions.notes mutability class, never a way to
  edit the set itself.

## Held voids and the load-repair exception

- A correction's void is HELD behind its replacement in the outbox (insert
  before void, never the reverse) and `receipt` is an outbox status: a witness
  row kept after a correction's void is acknowledged, excluded from counts,
  flush and exports. While the void is held the server has BOTH rows live, so
  the replacement says "Correction waiting to send"; do not reorder the pair to
  shorten that window. `repairDeadLoadSets` (23514 load mismatch only, owner,
  fresh export, all-or-nothing) is the one export-gated exception to "a
  constraint violation is not retryable" (`docs/decisions.md`, 2026-10-01
  "Integrating the seven branches"). It restores the TYPED
  weight only when `solveTypedLoad` proves it exactly (else null/null, total
  kept) and changes nothing but `entered_load`/`entered_unit`; the proof for a
  real queue is `scripts/rehearse-queue-repair.mjs`.
- Through mutations (ST-88) the server enforces the same order: a correction's
  `void_set` names its `replacement_set_id`, and is refused (`parent_missing`,
  never cached) until that replacement is on the server, or refused outright
  (`not_a_correction`) if the replacement is not at the same `set_index` and
  `performed_at`. The client's queue order does not change because of this
  (`docs/decisions.md`, 2026-12-07 "The PWA outbox writes through mutations").

## Session skips

- `session_skips` (20260917000000) is the record of an exercise the
  lifter skipped mid-session, WHY they skipped it (an optional
  200-character reason), and whether the whole slot was skipped or only
  its warmups. It is append-only like `sets` — no update or delete policy
  — because a skip is a historical fact about that session, not a state
  to be corrected in place. It is written by the PWA ONLY, through the
  outbox, one row per skipped entry, at Finish (`End.tsx`): un-skipping
  mid-session therefore never touches the network, and a session that is
  never finished loses its skips, which `docs/decisions.md` accepts
  rather than writing skips as they happen. `get_recent_sessions` and
  `get_session_diff` read it back beside a session's sets so the coach
  can say what changed and why, never to compute a ratio — the same rule
  `v_weekly_summary`'s two counts already enforce for planned days: a
  skip is context for the NEXT session, not a score on this one.
- `v_prescriptions_not_logged` is the rest of a finished day: planned, with no
  set and no skip. It may have been done, so it reads "not logged", never
  "missed", and is never divided into a rate. Warmups are left out.

## Soft delete (sessions, programs, planned days)

- `sessions` are soft-deleted only (`discarded_at`); no delete policy exists.
  A discarded session leaves every view but stays in Postgres. So are
  `programs` and, since 20260901030000, `planned_workouts` — one soft-delete
  idiom, one column name, three tables. A HARD delete of a planned day
  cascaded to its prescriptions and, through `on delete set null`, severed the
  link from every set ever logged against them: the sets survived but what the
  plan ASKED for did not, and `sets` being append-only, nothing could restore
  it. Prescriptions deliberately have NO discarded_at of their own — a
  prescription has no life outside its day, and a second nullable timestamp
  would mean every read filtering on two. A `before delete` trigger refuses to
  delete a prescription that has sets against it instead; one nothing has been
  logged against still deletes freely, which is the ordinary edit case.
  Soft-deleting in the CODE was not enough. Both migrations left the DELETE
  policies standing, so anyone holding a session token could still perform that
  cascade straight through PostgREST — the PWA is not the boundary, RLS is.
  Since 20260905010000 `programs_delete` and `exercise_owners_delete` are gone
  outright (deleting your own ownership row does not unshare a custom exercise,
  it makes the row readable by NOBODY), and `pw_delete` is NARROWED to
  `pw_delete_template` rather than dropped: the PWA hard-deletes templates
  today, a template is dateless by constraint so nothing can ever have been
  logged against its own prescriptions, and RLS refuses by returning ZERO ROWS
  rather than an error, so a bare drop would have made that button silently do
  nothing. The danger was never "delete" as a verb, it was deleting a DATED
  day. `rx_delete` stays for the same reason the trigger exists.

## A workout's own name

- `sessions.name` is what the lifter calls that one workout; null means its
  planned day's label. It is written by `rename_session` alone, from the phone's
  queue, and never changes the plan: a day a session points at stays locked. It
  is the lifter's text (80 characters, one line, `sessions_name_plain`) and the
  coach reads it as data.

## Empty session

- "Empty session" is a SERVER-confirmed zero. A local set count of zero can
  simply mean this device never had the cache; never lead with a destructive
  default on an unconfirmed count. So the overnight sweep may COMPLETE any open
  session from anywhere — sets that arrive later still belong to it, and
  `ended_at` only says the day is over — but may DISCARD only the session this
  device holds the active pointer for. Both emptiness signals are local truths
  (`queuedSetCount` reads THIS outbox, `lastSetAt` reads a server the other
  phone has not reached), and a foreign session that looks empty is left OPEN
  for Today's orphan card: an open session is a card someone dismisses, a
  wrongly discarded one is training only SQL can find. The same rule one level
  down — a session bootstrap that THREW is not an empty log, so `setsFailed`
  disables LOG and says why rather than computing `set_index` 0 on top of sets
  it could not read.

## Tracking: reps, done, time

- `prescriptions.tracking` is 'reps' (weight and reps), 'done' (a tick, for
  activations and mobility) or 'time' (a hold or a carry). All three write a
  REAL row in `sets`: a tick is reps 0 at load 0, both already legal, and a
  timed set is reps 0 with the seconds in `sets.duration_seconds` and
  `load_kg` still the total system load, so a weighted carry records both what
  was carried and for how long. Never invent a second completion record — no
  view, chart or MCP tool would know how to read it. Volume and e1RM exclude
  all of it through the filters they already have; do NOT add a `tracking`
  filter to those views, which would couple the analysis to the plan the way
  `v_adherence` deliberately does not. The count views do filter on `reps`
  rather than `tracking`: a set with reps 0 is not a working set, and
  `rep_outcome` is null (undefined), not 'missed', for done and time
  prescriptions. Timed-set `duration_seconds` is 1 to 7200, enforced in the
  outbox admission gate as well as the column check.
  Seconds are NOT stored in `reps`, and the reason is worth keeping: `reps` is
  checked `between 0 and 100`, so a three minute carry is not representable at
  all, and a 45 second carry at 64 kg would otherwise fall inside `v_e1rm`'s
  `reps between 1 and 8` window and inside `v_weekly_volume`'s tonnage as
  64 x 45. A nullable column makes nothing branch; a reinterpreted one prices
  seconds as repetitions in the two views the whole analysis rests on.

## RPE

- `sets.rpe` is how hard a set felt, 5 to 10 in half points, and NULL is the
  ordinary case. Rating is one optional tap, and because `sets` is append-only
  an unrated set can only be rated by voiding and relogging, so the nulls are
  permanent: nothing derived may require an RPE, no average may run over the
  nulls, and absence is never evidence a set was easy. The scale lives in
  `pwa/src/lib/rpe.ts`, derived from the column's bounds rather than retyped;
  the UI floor (6.5) sits deliberately above the column floor (5), because the
  column decides what is LEGAL and the chip row decides what is worth a tap.
- `prescriptions.target_rpe` (#143) is the coach's target on the same scale
  and type. It is optional the same way: NULL is "no target set", never easy,
  never inferred from `notes`. Only the plan functions write it and the plan
  lock fixes it once the day is trained. The progression table compares each
  exposure's rated sets with its own prescription's target (the hardest rated
  set, a max, never a mean over the nulls).

## Bodyweight

- Bodyweight has two homes and one read. `sessions.bodyweight_kg` is the
  weigh-in attached to a session; `bodyweight_log` is a measurement on a day
  with no training, queued through the outbox with a client id like every
  other write. Read `v_bodyweight`, never one source alone — a caller that
  reads one silently answers the wrong question about the weeks the other
  covers. `bodyweight_log` is the one table carrying update and delete
  policies, and that is the append-only rule applied rather than relaxed: a set
  has dependents, views derived from it and a void mechanism, and a weigh-in
  has none of the three, so a mistyped 700 would otherwise sit in the trend
  forever with no way to say so.

## Programs are soft-deleted

- `programs` are soft-deleted (`discarded_at`), like sessions. Nothing an LLM
  can write is hard-deleted. The one exception is `upsert_program`'s
  compensating rollback, which removes a fragment of a failed write that
  nobody ever saw.

## Four homes for notes

- Notes have four homes and they are not interchangeable: `planned_workouts.notes`
  is the COACH's words from a parse and `plan_note` is the user's own (a parse
  must never touch it); `prescriptions.notes` is per-exercise-per-day;
  `set_notes` is one logged set; `exercise_notes` is a standing cue for a
  MOVEMENT, keyed (user_id, exercise_id) because `exercises` is a shared
  seeded library that never grows a per-user column.
- A set note is at most 1000 characters (`SET_NOTE_MAX_CHARS`, 20261222700100,
  ST-59). The rule judges only new text that is really stored, so a longer note
  from before is kept, its replay stays a no-op and the coach can still stamp
  it as read.
