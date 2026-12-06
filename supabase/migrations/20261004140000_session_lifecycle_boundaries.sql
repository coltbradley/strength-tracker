-- Finished and discarded sessions are historical lifecycle facts. Keep the
-- existing empty-session late-set restoration path, prevent ordinary writes
-- from rewriting them, and preserve the session-patch LWW finish contract.
create or replace function public.guard_session_lifecycle_update()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  -- Open-session fields remain editable. Once finished, its start time is
  -- fixed. Same-value Finish retries remain idempotent; a different end time
  -- is accepted only with the newer per-field stamp contract used by
  -- apply_session_patch. Owner grants also allow supplying that stamp directly;
  -- this is not an RPC-only privilege boundary. Reconciliation and an offline Finish can race, and
  -- the authoritative newer Finish patch must still be able to win.
  if old.ended_at is not null
     and new.ended_at is distinct from old.ended_at then
    if new.ended_at is not null
       and new.ended_at_updated_at is not null
       and new.ended_at_updated_at > coalesce(
         old.ended_at_updated_at,
         '-infinity'::timestamptz
       ) then
      null;
    else
      raise exception using errcode = '23514',
        message = 'cannot reopen or retimestamp a finished session without a newer finish patch';
    end if;
  end if;
  if old.ended_at is not null
     and new.started_at is distinct from old.started_at then
    raise exception using errcode = '23514',
      message = 'cannot retimestamp a finished session';
  end if;

  -- A discarded row's timestamp is terminal too. The only supported clear is
  -- the nested
  -- UPDATE issued by restore_session_for_late_set while accepting a new set.
  -- That UPDATE changes no other lifecycle field, and ordinary owner/RPC
  -- updates run at trigger depth one and cannot use this exception.
  if old.discarded_at is not null
     and new.discarded_at is distinct from old.discarded_at then
    if new.discarded_at is null
       and pg_trigger_depth() = 2
       and new.started_at is not distinct from old.started_at
       and new.ended_at is not distinct from old.ended_at then
      null;
    else
      raise exception using errcode = '23514',
        message = 'cannot rewrite a discarded session';
    end if;
  end if;
  if old.discarded_at is not null
     and new.started_at is distinct from old.started_at then
    raise exception using errcode = '23514',
      message = 'cannot retimestamp a discarded session';
  end if;

  return new;
end
$$;

create trigger sessions_guard_lifecycle_update
  before update of started_at, ended_at, discarded_at on public.sessions
  for each row execute function public.guard_session_lifecycle_update();

revoke all on function public.guard_session_lifecycle_update()
  from public, anon, authenticated;
