-- #254 (ST-56, BE-107): an owner's edit and an import of the same activities
-- lock in one order.
--
-- Every import holds the athlete's activities_dedup advisory lock before it
-- locks a row, then locks the rows of one group: the copy it changed, the
-- canonical one, the copies behind it. An owner's UPDATE took no advisory
-- lock. One that touches several activities locks them in scan order, so it
-- could hold a row the import needed next while waiting for one the import
-- held (40P01). The server log showed this pair each time:
--
--   update activities set perceived_rpe = ... where user_id = $1
--   select attach_activity_file($1, $2, $3::jsonb)
--
-- Locking the import's rows in id order would not help: a plain UPDATE locks
-- in the order it scans, which no function of ours chooses.
--
-- So the owner's statement takes the same advisory lock first. A ROW trigger
-- could not (its row is locked before it runs); a BEFORE STATEMENT trigger
-- runs before any row is touched. This is lock_activity_annotation_writer
-- (20261207100100) and lock_race_debrief_writer (20261208220000) for
-- activities. An insert already takes the lock in its own trigger.
--
-- The service role (no auth.uid()) names no athlete here and takes no lock:
-- the sync's own multi-row writes are inside functions that hold it, and its
-- one bare UPDATE (details_written_at) is of a single row.

create function public.lock_activity_writer()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtextextended('activities_dedup:' || auth.uid()::text, 0));
  end if;
  return null;
end;
$$;

revoke all on function public.lock_activity_writer() from public, anon, authenticated;

create trigger activities_writer_lock
  before update on public.activities
  for each statement execute function public.lock_activity_writer();
