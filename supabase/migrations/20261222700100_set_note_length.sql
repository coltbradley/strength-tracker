-- ST-59 (BE-118): a set note is at most 1000 characters.
--
-- set_notes.note was unbounded: a 200,000 character note was accepted, and is
-- then read into History, exports and the coach's context. 1000 is the limit
-- the check-in note already has, in its column and in its text box.
--
-- AFTER, not BEFORE: it judges only text that is really being stored. An
-- upsert fires BEFORE INSERT even when the row exists and set_notes_lww then
-- drops the write as stale, and a replay of an old long note that already
-- landed must stay the no-op it is (docs/rules/offline.md, "Idempotent client
-- writes").
--
-- A trigger, not a CHECK: a CHECK, even NOT VALID, would also be judged when
-- the coach stamps memory_extracted_at on an existing long note, and would
-- stop that pass. The set itself is a separate write and is not affected.
-- No column changes, so no sync.stream_changed.

create or replace function public.refuse_long_set_note()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' and new.note is not distinct from old.note then
    return null;
  end if;
  if char_length(new.note) > 1000 then
    raise exception 'a set note is at most 1000 characters (this one has %)', char_length(new.note)
      using errcode = '23514';
  end if;
  return null;
end
$$;

revoke all on function public.refuse_long_set_note() from public, anon, authenticated;

create trigger set_notes_length
  after insert or update of note on public.set_notes
  for each row execute function public.refuse_long_set_note();

comment on function public.refuse_long_set_note() is
  'ST-59: a stored set note is at most 1000 characters (SET_NOTE_MAX_CHARS in the PWA). '
  'New text only; longer notes from before are kept.';

-- What is already longer: counted, never changed.
do $$
declare n bigint;
begin
  select count(*) into n from public.set_notes where char_length(note) > 1000;
  raise notice 'ST-59: % existing set note(s) are longer than 1000 characters', n;
end
$$;
