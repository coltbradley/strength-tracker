-- A request can remain in flight after its local IndexedDB lease expires.
-- Keep editable notes last-write-wins at the database boundary as well, using
-- the enqueue-time updated_at carried by the outbox.
-- Client clocks are the ordering source for offline edits, so skew can make a
-- genuinely newer offline edit look older; equal stamps keep the first value.
-- The one-day future bound rejects wildly incorrect client clocks.
create function set_notes_lww() returns trigger
  language plpgsql
  set search_path = public, pg_temp
as $$
begin
  if not isfinite(new.updated_at) then
    raise exception 'set_notes.updated_at must be finite'
      using errcode = '23514';
  end if;
  if new.updated_at > now() + interval '1 day' then
    raise exception 'set_notes.updated_at is more than a day in the future'
      using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and new.updated_at <= old.updated_at then
    -- First accepted value wins an equal-timestamp tie. Identical replay is
    -- therefore an idempotent no-op, as is any late older write.
    return null;
  end if;
  return new;
end;
$$;

create trigger set_notes_lww
  before insert or update on set_notes
  for each row execute function set_notes_lww();
