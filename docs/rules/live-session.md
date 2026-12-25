# The live workout screen

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Live-workout (Version D) invariants

- Live-workout (Version D) invariants. Each has a test named for it:
  - **LAST SET claims only receipt-proven state.** The card, the List marks and
    the ☰ roll-up show one set's own receipt (On this phone, Sending, Saved,
    Needs review, Held). Saved needs the exact set UUID from the server;
    Sending means only "the queue is flushing and this set's writes are in
    it"; never write "already saved". The header chip shows a neutral mark,
    never ✓, until `outbox.isStatusKnown()`, and `Held` needs pending > 0.
    A failed proof read (a locked phone aborts it) is asked again on return,
    on reconnect and every 15 s, and reported once per streak (ST-113).
  - A correction is an independent draft in the SET's own exercise's load
    convention; it never reads or writes the staged next-set draft. LAST SET,
    Fix last and the Note target are derived from the live `sets` (newest by
    `performed_at`, then `set_index`), never a held copy, so nothing targets a
    voided row.
  - A superset is logged member by member, each its own durable outbox write.
    A skipped member counts as finished; the in-round gap is not a rest (the
    second member records `rest_seconds_actual` null); rest starts only after
    the round's last member. The round maths lives in `lib/sessionFocus.ts`
    only.
  - The rest-over tone and notification fire once per rest (remembered by
    `startedAt` outside any component) and never for "End rest now".
  - One dock editor, one RestTimer API. Colour comes from role tokens only,
    type is never below 11 px, controls are at least 44 px, and the middle
    band scrolls above the dock.

## Session-local choices and the bound owner

- Session-local choices are not account prefs. The unit for THIS session and
  today's exercise order live in `sessionPrefs` (kv key per owner and session),
  never sync, and never touch the plan, a set index or the device default;
  per-exercise prefs (`ExercisePref`) are the account-synced record. Do not
  merge the two in code or in copy. `ExercisePref.loadUnit` (column
  `exercise_prefs.load_unit`) is RESERVED: parsed and round-tripped so sync
  never clobbers it, set and read by nothing; the unit is the device default or
  the session's own choice, never a per-exercise pref. The session screen does not wait for
  identity: it opens on the known owner (live, else persisted), or on the device
  unit and canonical order with none, and the outbox stamps or holds each write
  (identity is not authorization). A live session is bound to the first owner
  it knew; if the live identity becomes a different account, LOG, corrections,
  voids, notes and every cache write are refused with a message (never stamped
  as the new user against the old user's session) until it flips back.
