-- ST-185 (audit C-6): the client_mutations ledger keeps 400 days.
-- Branch: fix/aud-low-db. Decision: docs/decisions.md 2026-12-08 "Low
-- database findings C-5 to C-7 (ST-185)"; client contract:
-- docs/superpowers/specs/2026-12-08-sync-pull-contract.md (my_mutations).
--
-- The ledger (20261207010000) is one row per final mutation result, forever:
-- about 10,000 rows per active lifter-year, each with `result` and `client`
-- jsonb, and every live row also keeps a sync change entry and ships in a
-- device's initial `my_mutations` pull. It is operational state, not training
-- data: the personal export leaves it out, and its accepted results are the
-- rows they wrote.
--
-- What the ledger is for, and how long each job needs a row:
--   * Replay. The same mutation id answers the first result again
--     (`replayed: true`), and the same id with other args is refused
--     (`mutation_id_reused`). Needed for as long as a client can resend a
--     write it already sent. No client bounds that: the PWA outbox holds an
--     item until it is sent and answered (held items, for another identity,
--     indefinitely; a dead item is retried under a NEW id), and the native
--     mutation log never deletes a row and retries pending ones under the
--     same id. So no window can be "longer than any outbox"; safety past the
--     window comes from the mutations themselves. Every queued mutation is
--     idempotent when it runs again: its rows carry client UUIDs and insert
--     `on conflict do nothing` (log_set, void_set, start_session answer
--     `created: false`; skip_entries and log_bodyweight do nothing again),
--     and its updates are last-write-wins on a client stamp
--     (patch/finish/discard_session, set_set_note, set_exercise_pref,
--     set_exercise_note answer `current`, or `superseded` when a later stamp
--     is stored). So a resend whose ledger row was purged runs again, changes
--     nothing, answers `accepted` with `replayed: false`, and writes a fresh
--     ledger row. It answers from today's state, so a resend that was
--     accepted then can be refused now (a discard of a session that has since
--     gained a set: 23514), which is the true answer today. The one table a
--     resend can change is bodyweight_log, the only one with a delete:
--     log_bodyweight resent after its weigh-in was deleted puts it back (as
--     the direct outbox insert always could), edit_bodyweight is not stamped
--     (a resend after a later edit puts the old weight back), and
--     delete_bodyweight resent answers retry/parent_missing. No client queues
--     the edit or the delete today (the PWA does both online, with a direct
--     write), and the online plan mutations are not resent from a queue.
--   * The native overlay watermark. A device drops a mutation's overlay when
--     its ledger row arrives; it keeps ledger rows 30 days locally.
--   * Diagnostics. The ledger is the only server-side record of a refusal.
--
-- 400 days covers all three with margin: more than a year of refusals to look
-- back over, thirteen times the device's 30 days, and longer than the 90 days
-- after which a device that has not synced resets anyway (sync.prune). It
-- bounds the ledger at about 11,000 rows per active lifter.
--
-- A purged row leaves through the sync change log like any delete: a
-- tombstone in `my_mutations` (pruned itself after 90 days). On the device
-- that deletes the local ledger row and nothing else. It is not an arrival:
-- it neither acks a mutation nor drops an overlay, and an overlay already
-- dropped stays dropped (contract, "Ledger rows and overlays").
--
-- The delete scans the table (the only index leads with user_id); at a day's
-- worth of rows per run that is cheaper than a created_at index every
-- mutation would have to maintain.

create function public.purge_client_mutations(p_keep interval default interval '400 days')
returns bigint
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_n bigint;
begin
  -- Never shorter than the decided window: the replay and diagnostic reasons
  -- above are why it is 400 days, and changing that is a migration with a
  -- decision entry, not an argument.
  if p_keep is null or p_keep < interval '400 days' then
    raise exception 'purge_client_mutations keeps at least 400 days of the ledger, got %', p_keep
      using errcode = '22023';
  end if;
  delete from public.client_mutations c where c.created_at < now() - p_keep;
  get diagnostics v_n = row_count;
  return v_n;
end
$$;

comment on function public.purge_client_mutations(interval) is
  'Deletes client_mutations ledger rows older than p_keep (at least, and by '
  'default, 400 days). Run daily by pg_cron as "client-mutations-purge". A '
  'resend of a purged mutation id runs the mutation again (idempotent for every '
  'queued mutation). ST-185, docs/decisions.md 2026-12-08.';

-- Run as the job owner (pg_cron, as the table's owner, which RLS does not
-- bind); no client role and not the service role may call it. The table has
-- no delete policy and `authenticated` no delete grant either.
revoke all on function public.purge_client_mutations(interval) from public, anon, authenticated, service_role;

-- Daily, before sync-prune (04:41). Guarded like every job here: PGlite has
-- no pg_cron, and 20260907060000 installs it where it is available.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('client-mutations-purge')
      where exists (select 1 from cron.job where jobname = 'client-mutations-purge');
    perform cron.schedule('client-mutations-purge', '29 4 * * *', 'select public.purge_client_mutations()');
  end if;
end
$$;
