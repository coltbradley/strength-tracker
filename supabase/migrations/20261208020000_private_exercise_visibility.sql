-- ST-137 (audit 2026-12-08 C-1 / D-1): a row may only name an exercise its
-- writer can see.
--
-- The insert policies on sets, prescriptions, training_maxes, exercise_notes
-- and session_skips proved `user_id = auth.uid()` and nothing about the
-- exercise, and the update policies on prescriptions, training_maxes and
-- exercise_notes did the same for a row re-pointed at another exercise. The
-- foreign key's own check runs as the table owner and bypasses RLS, so a write
-- naming another user's PRIVATE custom exercise (ids are name slugs, so
-- guessable: mcp-server/tools/manage_exercises.ts) said "success" where a
-- missing id said 23503. That is:
--   1. an existence oracle for another account's custom exercise, by slug;
--   2. a griefing vector: the stranger's row blocks the owner's
--      delete_exercise (none of these FKs cascade except exercise_notes');
--   3. a name leak: service-role readers that resolve exercise names for the
--      attacker's own rows would print the private name into their coach
--      context (fixed in the MCP server in the same change).
-- goals, exercise_prefs, events and adaptation_proposals already carry the
-- rule (20261001000000, 20261001010000, 20261207030200, 20261207080000); this
-- applies it to the remaining five tables that reference exercises.
--
-- The rule is the same `exists` subquery those policies use. It runs under the
-- caller's RLS, so `exercises_read` (a shared library row, or a custom row with
-- an exercise_owners row for me) decides, and another person's private exercise
-- fails EXACTLY like a nonexistent id: the policy refuses with 42501 before the
-- FK is consulted, for both.
--
-- Who it reaches:
--   * direct PostgREST writes by the PWA (authenticated);
--   * every mutation (mutations.log_set_v1, skip_entries_v1,
--     set_exercise_note_v1, and the plan mutations through the SECURITY
--     INVOKER plan functions): they run as app_mutator, a member of
--     `authenticated` and not BYPASSRLS, so these `to authenticated` policies
--     apply inside them. A refusal there is ledgered as rejected/42501, the
--     same code a direct write gets, so the PWA outbox classifies both wires
--     alike (dead, 'blocked'; outbox.ts classify/deadKind). log_set_v1 needs
--     no second, named check of its own: one would answer 422 where the direct
--     write answers 403 and the two wires would disagree.
--   * NOT the service role (MCP): it bypasses RLS and checks visibility in
--     code (requireExercise / visibleExerciseIds), unchanged.
--
-- ALTER POLICY, not drop-and-create, as in 20261207051000: name, command,
-- roles and mode are kept and no table is ever without its policy. Each
-- expression starts from pg_policies of the replayed chain, keeps the
-- (select auth.uid()) initplan form (advisor lint 0003), and only adds the
-- exercise clause. rx_update and tm_update had no WITH CHECK (so their USING
-- doubled as one); they gain an explicit one, USING unchanged.
--
-- The update arm is unconditional, as goals_update and exercise_prefs_update
-- are: an update of a row whose exercise its owner cannot see is refused even
-- when exercise_id is unchanged. No legitimate row is in that state: unowned
-- custom rows were repaired to 'edited' in 20260901010000, and every writer
-- since has checked visibility except the paths closed here. Such a row is
-- already invisible in the plan (v_resolved_prescriptions inner-joins
-- exercises under RLS).
--
-- Append-only: existing rows are untouched (policies do not run over stored
-- data); only new inserts and updates are held to the rule. sets and
-- session_skips have no update policy and stay that way.

alter policy sets_insert on public.sets
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = sets.exercise_id)))));

alter policy session_skips_insert on public.session_skips
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM sessions s
  WHERE ((s.id = session_skips.session_id) AND (s.user_id = (select auth.uid()))))) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = session_skips.exercise_id)))));

alter policy rx_insert on public.prescriptions
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = prescriptions.exercise_id)))));
alter policy rx_update on public.prescriptions
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = prescriptions.exercise_id)))));

alter policy tm_insert on public.training_maxes
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = training_maxes.exercise_id)))));
alter policy tm_update on public.training_maxes
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = training_maxes.exercise_id)))));

alter policy exercise_notes_insert on public.exercise_notes
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = exercise_notes.exercise_id)))));
alter policy exercise_notes_update on public.exercise_notes
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = exercise_notes.exercise_id)))));
