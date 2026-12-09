# The exercise library

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Images and instructions

- `exercises.images` and `exercises.instructions` (20260905040000) are the
  seed's demo photos and how-to steps. `images` holds PATHS under the upstream
  repo, never URLs, and a CHECK pins that shape: the library is shared, so an
  image URL a person could type into a shared row would be a tracking pixel in
  every other account's session screen. The host is one constant in
  `pwa/src/lib/exerciseMedia.ts`. Photos are cross-origin and deliberately not
  cached by the service worker; the steps ride on the row and are cached like
  every other read.

## Library sources, ownership and names

- Exercise library sources: 'free-exercise-db' (generated seed), 'curated'
  (hand-maintained seed), 'edited' (a seeded row a human changed), 'custom'
  (MCP add_exercise / PWA). The column carries TWO facts and the vocabulary
  keeps them apart: which seed may overwrite the row, and whether it is
  shared. Only 'custom' is private. Every policy and every MCP guard branches
  on `= 'custom'` vs `<> 'custom'`, so the other three land on the shared side
  without any of them needing to know the difference, and a CHECK closes the
  set because a typo here ('Custom') would publish a private row.
  Each seed only updates its own source's rows; update_exercise re-tags an
  edited SEEDED row 'edited' so re-seeds can't revert it, and it stays shared.
  (It re-tagged to 'custom' until 20260901010000: that made the row private,
  and private to NOBODY, because the claim trigger fires on insert and the MCP
  path is the service role with no auth.uid(). The row became readable by no
  one, and v_resolved_prescriptions inner-joins exercises, so every
  prescription naming it silently left the plan.) delete_exercise removes ONLY
  custom exercises that nothing references (FKs enforce it); seeded or
  referenced exercises are never deleted — history is never orphaned.
  `exercises` never grows a column whose value differs per VIEWER, and never a
  column the generated seed cannot populate: 873 rows would sit null forever
  and each re-seed would write it back. Ownership therefore lives in
  `exercise_owners`: SEEDED rows have no entry and are shared by everyone, a
  'custom' row belongs to one person. A custom row is created only through
  `add_custom_exercise`, which makes the id (the name as a slug, `-`, 16
  random hex characters), inserts the row and claims it in one transaction,
  and returns the id (#99, 20261209250000). Ids made before that are name
  slugs and stay as they are. For an authenticated caller the claim is the
  `after insert` trigger's, running as the table owner, for the `auth.uid()`
  that inserted the row. No client may insert into `exercise_owners`: it has
  no insert policy. `exercises_insert_custom` admits only the server id
  shape, and `exercises_update_own_custom` refuses any re-key. So a guessed
  id is 42501 on every direct write, whether another account owns it or
  nobody does. The service-role (MCP) path has no auth.uid(), so the function
  writes the owner row itself. Never derive an id from a name in a client,
  and never assume an id is a slug.
  The service role bypasses RLS, so every MCP read of `exercises` must scope
  by owner in code — `requireExercise` is the gate (`visibleExerciseIds` for a
  list, `visibleExerciseNames` to label rows already read). Another user's
  custom exercise reports as UNKNOWN, never as forbidden, and in the same
  words as a missing id: `unknownExercise` in `lib/db.ts` is the one reply
  (`update_exercise` and `delete_exercise` included, #99).
  The other direction is a write: every table that references `exercises`
  requires, in its `authenticated` insert and update policies, that the
  exercise is visible to the writer (`exists (select 1 from exercises e where
  e.id = exercise_id)`, which runs under the caller's `exercises_read`). The
  foreign key alone checks as the table owner, so without the clause another
  user's private exercise was accepted where a missing id said 23503: an
  existence oracle by slug, a row that blocked the owner's delete, and a
  private name for the service-role readers to print (ST-137,
  20261208020000; goals and prefs got it in 20261001010000). validate-db fails
  on any such policy without the clause. Movement hints (unilateral,
  bar type) are derived client-side from `equipment` and the name; a person's
  overrides live in their per-exercise prefs (`exercise_prefs`, below), never
  on `exercises`.
  The per-user-column rule has exactly one carve-out, `updated_at` /
  `updated_by` (20260905020000), and it rests on the distinction the rule is
  really about. Those two are a single GLOBAL fact about the row rather than a
  different answer per reader; null there IS the answer ("unmodified since it
  was seeded"), not a placeholder; and neither seed's ON CONFLICT clause names
  them, so no re-seed writes them back. A `before update` trigger stamps them,
  the authenticated `auth.uid()` always wins. The service-role path with
  no live auth identity may explicitly supply the token user in `updated_by`;
  omitting it clears attribution instead of inheriting the previous actor.
  Metadata-only changes preserve the previous stamp, and an update that
  changes no content stamps nothing (20261004020000). They are an AUDIT TRAIL and nothing else: no policy, no view and no
  MCP guard may branch on `updated_by`. It answers "who touched this", never
  "whose is this" — ownership remains `exercise_owners` and only
  `exercise_owners`, which is exactly the distinction `source` failed to make.
  `exercises.name` is bounded (20260905020000) to 80 characters of single-line
  printable text: no C0/C1 controls, no U+2028/U+2029, no invisible formatting
  characters. It is the one field a user writes that every OTHER user's coach
  reads — through `search_exercises`, `get_program` and the per-turn context
  block — which makes it untrusted cross-user input rather than a label. The
  constraint names what is dangerous instead of whitelisting what is allowed,
  so it cannot refuse a script nobody here happens to read.

## Who may change a shared row (ST-20)

- A shared row is any row whose `source` is not 'custom'. Every account reads
  it, so an edit is a cross-user write: it changes the name every other
  account's coach reads, their load-entry and plate defaults (derived from
  `equipment` and the name), and where the lift sits on their Strength panel
  (`exercise_pattern`). Only callers named in the `LIBRARY_EDITORS` secret on
  `mcp-server` may make it. The secret is user UUIDs separated by commas;
  unset or empty names nobody, which is the default, and an entry that is not
  a UUID names no one (`lib/libraryEditors.ts`). Junk can never mean
  everyone. Owners keep editing their own 'custom' rows as before.
- The gate is in code because the MCP server is the service role.
  `update_exercise` checks it after `canSeeExercise` (another account's custom
  row still reads as unknown, and the list never widens reads) and before any
  write. The refusal changes nothing and names the per-account remedies:
  `set_exercise_note`, `add_exercise`, the exercise's settings in the app.
  The ephemeral refusal still comes first, so a listed account's in-app coach
  is refused too. `update_exercise` is the only MCP path that writes a shared
  row: `delete_exercise` refuses every shared row and `add_exercise` only
  inserts a 'custom' one.
- RLS already closes the client side. `exercises_update_own_custom` is the
  only UPDATE policy on `exercises`; its USING clause wants `source = 'custom'`
  and an owner row for the caller, and its WITH CHECK keeps the row 'custom'.
  `authenticated` therefore cannot update a shared row at all, and validate-db
  asserts it for every shared source.
- An editor's change still re-tags a seeded row 'edited' and stamps
  `updated_by` with the editor; the audit trail is unchanged and nothing
  branches on it. Library fixes the operator wants reviewed can still ship as
  a migration or a seed change (`docs/deploy.md`). Decision: `docs/decisions.md`
  2026-12-09 "Shared exercise edits need a listed library editor".
