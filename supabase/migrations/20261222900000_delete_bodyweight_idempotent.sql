-- ST-152 (audit 2026-12-08 C-4): deleting a weigh-in that is already gone is
-- done, not blocked.
--
-- delete_bodyweight answered retry/parent_missing when it found no row, so a
-- delete resent under a new mutation id, or made on two devices, could never
-- finish: the client parks parent_missing as dead and "blocked", and Retry got
-- the same answer. The row's absence is what the delete asked for, so it is
-- now `accepted` and ledgered, with `deleted` saying whether THIS call removed
-- a row.
--
-- One answer for every row the caller does not hold: a weigh-in that never
-- existed, one deleted earlier, and one that belongs to another account are
-- all {id, deleted: false}. The delete is filtered on the caller, so the
-- function cannot tell them apart either, and another account's id is not
-- confirmed to exist.
--
-- Only the delete. edit_bodyweight and void_set keep parent_missing: they need
-- a row to act on, and accepting an edit or a void that changed nothing would
-- report as saved a write that was lost.
--
-- The delete no longer waits for a weigh-in still in a queue. A client that
-- deletes a queued weigh-in must send it behind the insert, as the native log
-- does (`dependsOn`); the PWA edits and deletes online.
--
-- Starts from 20261207070100, the live definition. Owner and grants are kept.

create or replace function mutations.delete_bodyweight_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  delete from public.bodyweight_log b where b.id = v_id and b.user_id = v_uid;
  return jsonb_build_object('id', v_id, 'deleted', found);
end
$$;
