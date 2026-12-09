-- A withdrawn screening answer set may be deleted by its owner (decision 7).
-- Branch: feat/owner-decision-followups. Decision: docs/decisions.md
-- 2026-12-09 "Owner decisions, taken as recommended", training-picture
-- question 7: "Withdrawing screening stamps withdrawn_at as built, and a
-- withdrawn set may also be deleted by its owner on request: a delete policy
-- limited to withdrawn rows (the second after bodyweight_log)."
--
-- TP-12 (20261209010000) gave screening_answers owner select, insert and
-- update (stamps only) and no delete policy: opting out withdraws a group's
-- sets (stamps withdrawn_at) and every read, the Today verdict, the coach's
-- safety field and every device stop seeing them, while the row is kept
-- until the account is deleted. The owner answered the open question: keep
-- withdrawal as built, and let the athlete delete what they have withdrawn.
--
-- THE POLICY. FOR DELETE, TO authenticated, USING the owner's own row AND
-- withdrawn_at is not null. So:
--   * a live set (withdrawn_at null) is never deleted from a client: withdraw
--     first (opt out), which is what takes it off every read; the delete only
--     removes what nothing reads any more;
--   * another athlete's set is invisible to the USING clause, so their
--     delete matches no row (RLS: zero rows, no error);
--   * anon has no policy and no path;
--   * the service role bypasses RLS as it does for every table (an operator
--     honouring an erasure request), as it already may withdraw.
-- Withdrawal stays one-way (guard_screening_answers refuses clearing
-- withdrawn_at), so a set cannot be un-withdrawn to dodge or after a delete.
-- Nothing else changes: the guard trigger fires on insert and update only.
--
-- DEVICES. screening_answers syncs in my_body with the predicate
-- `withdrawn_at is null` (sync.register, 20261209010000). A withdrawn set
-- already reached every device as a tombstone. A delete is captured by the
-- table's zz_sync_del trigger like any hard delete (bodyweight_log,
-- wellness_daily): its key is stamped, the pull finds no visible row and
-- answers a tombstone, so a device that missed the withdrawal still drops the
-- row (sync contract, section 2: "the row may be hard-deleted"). The stream's
-- shape (key, scope, predicate, columns) is unchanged, so there is no
-- sync.stream_changed: an incremental pull already delivers a delete.
--
-- THE EXPORT. export_catalogue() reads screening_answers whole, withdrawn
-- sets included; a deleted set is simply gone from it. No change.
--
-- AGENTS.md's no-hard-delete rule is about deletes without an explicit ask:
-- this is the athlete's own act on their own withdrawn health answers,
-- decided by the owner. scripts/check-invariants.mjs allowlists exactly this
-- policy name; validate-db holds its command, role and clause.

create policy screening_answers_delete_withdrawn on screening_answers
  for delete to authenticated
  using (user_id = (select auth.uid()) and withdrawn_at is not null);

comment on table screening_answers is
  'REDs screening (TP-12): one row per answer set of one opt-in group (general; sensitive = '
  'menstrual and libido), one boolean per item, NULL = not answered. Never summed or scored. '
  'Opt-in, written only from the athlete''s session; withdrawal stamps withdrawn_at and every '
  'read (v_screening_answers) excludes the row. Owner select/insert/update (stamps only), and '
  'owner delete of a withdrawn set only (decision 7, 2026-12-09).';
