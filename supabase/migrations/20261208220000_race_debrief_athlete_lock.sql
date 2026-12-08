-- ST-185 (audit C-5): race debrief confirmations take the athlete lock.
-- Branch: fix/aud-low-db. Decision: docs/decisions.md 2026-12-08 "Low
-- database findings C-5 to C-7 (ST-185)".
--
-- One live confirmed debrief per race (idx_race_debriefs_live). A
-- confirmation supersedes the live one in its BEFORE trigger, and that
-- UPDATE only sees committed rows. Two confirmations for one race written
-- together (the athlete's phone and Mac, or a confirm racing a typed
-- revision) each missed the other's uncommitted row, so the second to commit
-- failed the live index with 23505. Failing kept the table right, but a
-- unique violation is "not retryable" in the outbox taxonomy
-- (docs/rules/offline.md, The visible queue): the same bytes get the same
-- answer, so that debrief would die in the queue although nothing about it
-- was wrong.
--
-- activity_annotations solved the same shape in 20261207100100, and this
-- copies it:
--   * guard_race_debrief takes pg_advisory_xact_lock('race_debriefs:' ||
--     user_id) before each supersede. The lock is held to commit and the
--     supersede UPDATE takes its snapshot after it, so the second
--     confirmation waits for the first, sees it committed, supersedes it, and
--     lands. The later write is the live one.
--   * a BEFORE STATEMENT trigger takes the same key for every athlete write
--     (auth.uid() set), before any row is locked, so every athlete write
--     orders the same way: athlete lock, then rows. A confirm of a proposal
--     or a withdrawal is an UPDATE, whose row is locked before the row
--     trigger runs; without the statement lock a multi-row statement could
--     hold one debrief's row while waiting for the athlete lock that a
--     confirmation holding it needs that row for. The row trigger's own take
--     is then a no-op within the transaction. The service role (no
--     auth.uid()) only ever inserts proposals, which supersede nothing, so it
--     takes no lock.
-- docs/rules/endurance-and-wellbeing.md already says every athlete write to
-- these tables takes the lock per statement; for debriefs that is now true.
--
-- guard_race_debrief below is its live definition (20261207100200, the only
-- one) with the two lock takes added and nothing else changed.

create or replace function guard_race_debrief()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_kind text;
  v_on date;
  v_discarded timestamptz;
begin
  if tg_op = 'INSERT' then
    select e.kind, e.event_on, e.discarded_at into v_kind, v_on, v_discarded
      from events e where e.id = new.event_id and e.user_id = new.user_id
       for share;
    if v_kind is distinct from 'race' then
      raise exception 'a debrief is for a race' using errcode = '23514';
    end if;
    if v_discarded is not null then
      raise exception 'that event was discarded' using errcode = '23514';
    end if;
    if v_on > (now() at time zone app_tz(new.user_id))::date then
      raise exception 'that race has not happened yet' using errcode = '23514';
    end if;
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null
                                      or new.superseded_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a debrief, in the app.';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'a debrief is written live; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed debrief'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
      -- One confirmation at a time per athlete: two written together would
      -- each miss the other's uncommitted row and the second would fail the
      -- live index (23505, which a queue treats as final). Held to commit;
      -- the update below takes its snapshot after the lock, so it sees the
      -- first and supersedes it.
      perform pg_advisory_xact_lock(hashtextextended('race_debriefs:' || new.user_id::text, 0));
      update race_debriefs o
         set superseded_at = now()
       where o.event_id = new.event_id and o.user_id = new.user_id
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.event_id, new.outcome, new.finish_s, new.place_overall,
      new.place_category, new.category, new.stopped_at_km, new.splits, new.conditions,
      new.temperature_c, new.carbs_g, new.sodium_mg, new.fluid_ml, new.fuelling_notes,
      new.problems, new.lessons, new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.event_id, old.outcome, old.finish_s, old.place_overall,
      old.place_category, old.category, old.stopped_at_km, old.splits, old.conditions,
      old.temperature_c, old.carbs_g, old.sodium_mg, old.fluid_ml, old.fuelling_notes,
      old.problems, old.lessons, old.proposed_by, old.created_at) then
    raise exception 'a debrief is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded debrief is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws a debrief'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed debrief stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
    end if;
    return new;
  end if;

  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    -- The race may have moved since the proposal: confirm only against a
    -- live race that has happened, exactly as an insert is checked. FOR
    -- SHARE holds the event as read until commit, so an edit to it waits.
    select e.kind, e.event_on, e.discarded_at into v_kind, v_on, v_discarded
      from events e where e.id = new.event_id and e.user_id = new.user_id
       for share;
    if v_kind is distinct from 'race' then
      raise exception 'that event is no longer a race' using errcode = '23514';
    end if;
    if v_discarded is not null then
      raise exception 'that event was discarded' using errcode = '23514';
    end if;
    if v_on > (now() at time zone app_tz(new.user_id))::date then
      raise exception 'that race has been moved and has not happened yet' using errcode = '23514';
    end if;
    new.confirmed_at := now();
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    -- The same lock as a confirmed insert (above).
    perform pg_advisory_xact_lock(hashtextextended('race_debriefs:' || new.user_id::text, 0));
    update race_debriefs o
       set superseded_at = now()
     where o.event_id = new.event_id and o.user_id = new.user_id and o.id <> new.id
       and o.confirmed_at is not null and o.superseded_at is null;
  elsif new.dismissed_at is not null then
    new.dismissed_at := now();
    new.confirmed_by := null;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function guard_race_debrief() from public, anon, authenticated;

-- Lock order: the athlete lock once per statement, before any row is touched
-- (lock_activity_annotation_writer, 20261207100100, is the same function for
-- annotations). The key is the one the row trigger takes.
create function lock_race_debrief_writer()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtextextended('race_debriefs:' || auth.uid()::text, 0));
  end if;
  return null;
end;
$$;

revoke all on function lock_race_debrief_writer() from public, anon, authenticated;

create trigger race_debriefs_writer_lock
  before insert or update on race_debriefs
  for each statement execute function lock_race_debrief_writer();
