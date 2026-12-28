-- The person names their runs, ski days and workouts.
--
-- activities.name was the owner's to edit since 20260907030000, but nothing
-- said which names were theirs, so a copy of the same run that took over
-- (regroup_activity) could put the watch's title back. The rule is the one the
-- corrected sport has (20261222400000):
--
--     renamed  <=>  name is distinct from source_name
--
-- source_name is what the source called it: written at import, never by the
-- owner, and what "Use the watch's name again" goes back to. What it cannot
-- see is a person who types exactly the watch's own title.
--
-- A workout had no name of its own, only its planned day's, and that day is
-- locked once a session points at it. sessions.name is one, null for "the
-- plan's". The app writes both through mutations, queued on the phone.

-- 1. ACTIVITIES -----------------------------------------------------------------------------

alter table public.activities add column source_name text
  constraint activities_source_name_length check (source_name is null or length(source_name) <= 200);

comment on column public.activities.source_name is
  'What the source called it, kept when the owner renames it. The owner renamed the row exactly when '
  'name is distinct from source_name. Never the owner''s to write.';

-- No app has offered a rename, so what is held is the source's own.
update public.activities set source_name = name where name is not null;

create or replace function activities_fill_ingest_fields() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if tg_op = 'INSERT' then
      if new.sport_raw is null then
        new.sport_raw := new.sport;
      end if;
      new.sport := canonical_sport(new.sport_raw);
      -- Computed, never taken from the writer.
      new.source_name := new.name;
      -- A signed-in client writes only manual and fit_upload rows (RLS). It
      -- does not get to pick a fidelity that would make its row canonical over
      -- a synced one, nor an origin.
      if auth.uid() is not null then
        new.origin := case new.source when 'manual' then 'manual' else 'athlete_file' end;
        new.fidelity := 0;
      elsif new.origin is null then
        new.origin := case new.source
          when 'garmin'        then 'garmin_api'
          when 'intervals_icu' then 'intervals_icu'
          when 'strava'        then 'strava'
          when 'manual'        then 'manual'
          else 'athlete_file' end;
      end if;
    elsif new.sport_raw is distinct from old.sport_raw then
      -- A new label from the source (only the sync can write one): an attached
      -- file, or a type renamed upstream and re-synced. The owner's correction
      -- outlives it, whatever sport the statement carries.
      new.sport := case when old.sport is distinct from canonical_sport(old.sport_raw)
                        then old.sport else canonical_sport(new.sport_raw) end;
    end if;
    return new;
  end
  $$;

-- As in 20261222200100, plus source_name.
create or replace function refuse_activity_measurement_edits() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if auth.uid() is null then
      return new;
    end if;
    if new.source           is distinct from old.source
    or new.external_id      is distinct from old.external_id
    or new.started_at       is distinct from old.started_at
    or new.elapsed_s        is distinct from old.elapsed_s
    or new.moving_s         is distinct from old.moving_s
    or new.distance_m       is distinct from old.distance_m
    or new.ascent_m         is distinct from old.ascent_m
    or new.descent_m        is distinct from old.descent_m
    or new.avg_hr           is distinct from old.avg_hr
    or new.max_hr           is distinct from old.max_hr
    or new.avg_power_w      is distinct from old.avg_power_w
    or new.avg_cadence      is distinct from old.avg_cadence
    or new.duplicate_of     is distinct from old.duplicate_of
    or new.sport_raw        is distinct from old.sport_raw
    or new.source_name      is distinct from old.source_name
    or new.origin           is distinct from old.origin
    or new.source_device    is distinct from old.source_device
    or new.power_source     is distinct from old.power_source
    or new.fit_file_id      is distinct from old.fit_file_id
    or new.fidelity         is distinct from old.fidelity
    or new.raw_file_path    is distinct from old.raw_file_path
    or new.raw_sha256       is distinct from old.raw_sha256
    or new.details_written_at is distinct from old.details_written_at
    or new.measurement_conflicts is distinct from old.measurement_conflicts
    then
      raise exception using
        errcode = 'insufficient_privilege',
        message = 'measurements come from the sync and are not editable',
        hint = 'A user may set sport, perceived_rpe, rpe_recorded_at, name, '
               'planned_workout_id and discarded_at. To correct a measurement, '
               'fix it upstream and re-sync.';
    end if;
    return new;
  end
  $$;

-- As in 20261207020100, plus source_name. The held row's name wins there already.
create or replace function promote_higher_fidelity_activity() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  declare
    match_id uuid;
    match_fidelity smallint;
    match_discarded timestamptz;
  begin
    if new.duplicate_of is not null or new.discarded_at is not null then
      return null;
    end if;
    match_id := find_activity_match(new);
    if match_id is null then
      return null;
    end if;
    -- Re-read the match under a row lock rather than trust the before-insert
    -- trigger's view: the matcher ran again and may have chosen another row,
    -- and an owner's discard can land in between. Only a live, strictly lower
    -- copy is demoted; an equal or higher one makes the newcomer the duplicate.
    select fidelity, discarded_at into match_fidelity, match_discarded
      from activities
     where id = match_id and user_id = new.user_id
       for update;
    if not found or match_discarded is not null then
      return null;
    end if;
    if match_fidelity >= new.fidelity then
      update activities set duplicate_of = match_id
       where id = new.id and user_id = new.user_id;
      return null;
    end if;
    --
    -- The owner's annotations belong to the EFFORT, not to a copy: RPE, the
    -- planned day it fulfilled, a name, a corrected sport. They move to the new
    -- canonical row. Conflict rule: what the owner already set on the held row
    -- wins; the newcomer's value fills only a gap. Measurements are the
    -- newcomer's own and are not touched.
    update activities n
       set perceived_rpe      = coalesce(h.perceived_rpe, n.perceived_rpe),
           rpe_recorded_at    = case when h.perceived_rpe is not null then h.rpe_recorded_at else n.rpe_recorded_at end,
           planned_workout_id = coalesce(h.planned_workout_id, n.planned_workout_id),
           name               = coalesce(h.name, n.name),
           source_name        = coalesce(h.source_name, n.source_name),
           sport              = case when h.sport is distinct from canonical_sport(h.sport_raw)
                                     then h.sport else n.sport end
      from activities h
     where n.id = new.id
       and h.id = match_id
       and h.user_id = new.user_id;
    -- The held row and everything already marked against it now point here.
    update activities
       set duplicate_of = new.id
     where user_id = new.user_id
       and (id = match_id or duplicate_of = match_id)
       and id <> new.id;
    return null;
  end
  $$;

-- As in 20261222400000, but a renamed copy keeps its name whichever copy wins.
create or replace function public.regroup_activity(p_user_id uuid, p_activity_id uuid)
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  a activities;       -- the row whose measurements changed
  o activities;       -- the canonical row it is compared with
  v_winner uuid;
  v_loser uuid;
  v_match uuid;
  v_first uuid;       -- whose annotations win; the other's fill the gaps
  v_hidden boolean;
begin
  loop
    select * into a from activities
     where id = p_activity_id and user_id = p_user_id for update;
    if not found or a.discarded_at is not null then
      return;
    end if;

    v_hidden := a.duplicate_of is not null;
    if v_hidden then
      -- Hidden already (another copy landed first): it stays, unless its new
      -- fidelity outranks the row that hides it.
      select * into o from activities
       where id = a.duplicate_of and user_id = p_user_id for update;
      if not found or o.discarded_at is not null or a.fidelity <= o.fidelity then
        return;
      end if;
    else
      v_match := find_activity_match(a);
      if v_match is null then
        -- The matcher compares sports. The athlete's correction is not what
        -- the other copy was labelled with, so ask again with the source's own.
        a.sport := canonical_sport(a.sport_raw);
        v_match := find_activity_match(a);
      end if;
      select * into o from activities
       where id = v_match and user_id = p_user_id for update;
      if not found or o.discarded_at is not null then
        return;
      end if;
      -- Two groups may each hold a copy from one source. Unless a shared FIT
      -- file id says it is one recording, that is a split (Part 1 / Part 2),
      -- which the matcher never pairs through a third copy.
      if not exists (
           select 1 from activities y
            where y.user_id = p_user_id and y.discarded_at is null
              and coalesce(y.duplicate_of, y.id) = o.id
              and y.fit_file_id = a.fit_file_id)
         and exists (
           select 1 from activities x
             join activities y on y.user_id = x.user_id and y.source = x.source
            where x.user_id = p_user_id and x.discarded_at is null and y.discarded_at is null
              and coalesce(x.duplicate_of, x.id) = a.id
              and coalesce(y.duplicate_of, y.id) = o.id) then
        return;
      end if;
    end if;

    -- Equal fidelity keeps the other row, as an insert would.
    if a.fidelity > o.fidelity then
      v_winner := a.id; v_loser := o.id;
    else
      v_winner := o.id; v_loser := a.id;
    end if;

    -- The owner's annotations belong to the effort. Of two live copies the
    -- winner keeps its own and the other's fill the gaps. A copy that was
    -- hidden holds what was said before it was: the live row's are the later.
    v_first := case when v_hidden then o.id else v_winner end;
    update activities w
       set duplicate_of       = null,
           perceived_rpe      = coalesce(f.perceived_rpe, s.perceived_rpe),
           rpe_recorded_at    = case when f.perceived_rpe is not null then f.rpe_recorded_at else s.rpe_recorded_at end,
           planned_workout_id = coalesce(f.planned_workout_id, s.planned_workout_id),
           -- A rename, else the source's own, by the precedence sport has below.
           -- What the source said goes with it, so that it still reads as one.
           name               = case when f.name is distinct from f.source_name then f.name
                                     when not v_hidden and s.name is distinct from s.source_name then s.name
                                     else coalesce(f.source_name, s.source_name) end,
           source_name        = case when f.name is not distinct from f.source_name and not v_hidden
                                      and s.name is distinct from s.source_name
                                     then coalesce(s.source_name, f.source_name)
                                     else coalesce(f.source_name, s.source_name) end,
           -- A correction, else the winner's own source. A hidden copy's is
           -- not used: the live row had it, so its absence there is later.
           sport              = case when f.sport is distinct from canonical_sport(f.sport_raw) then f.sport
                                     when not v_hidden
                                      and s.sport is distinct from canonical_sport(s.sport_raw) then s.sport
                                     else canonical_sport(w.sport_raw) end
      from activities f, activities s
     where w.id = v_winner and f.id = v_first
       and s.id = case when v_first = v_winner then v_loser else v_winner end
       and w.user_id = p_user_id and f.user_id = p_user_id and s.user_id = p_user_id;
    update activities
       set duplicate_of = v_winner
     where user_id = p_user_id
       and (id = v_loser or duplicate_of = v_loser)
       and id <> v_winner;

    if v_winner <> p_activity_id then
      return;
    end if;
    -- It won, and may match a further row: each pass hides one canonical
    -- row, so this ends.
  end loop;
end
$$;

-- `select a.*` was expanded when the view was created. Same filter; the new
-- column is appended.
create or replace view v_live_activities with (security_invoker = true) as
select a.*
from activities a
where a.discarded_at is null
  and a.duplicate_of is null;

-- 2. WORKOUTS -------------------------------------------------------------------------------
--
-- The limits of exercises.name (20260905020000): the coach reads it.
alter table public.sessions add column name text
  constraint sessions_name_plain check (
    char_length(name) between 1 and 80
    and name = btrim(name)
    and name !~ '[\u0001-\u001f\u007f-\u009f]'
    and name !~ '[\u2028\u2029]'
    and name !~ '[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff\ufff9-\ufffb]'
  );

comment on column public.sessions.name is
  'What the lifter calls this workout. Null: it goes by its planned day''s label. Never changes the plan. '
  'Untrusted text to the coach.';

-- 3. THE WRITES -----------------------------------------------------------------------------
--
-- Each takes {<id>, name}; null or blank is "go back to the original". Sending
-- one again is harmless, and of two the later to arrive stands. The ledger
-- outlives the rows (ST-118 item 3), so no result carries the name.

grant create on schema mutations to app_mutator;
-- One column of it, but validate-db pins whole-table grants: the measurement
-- trigger is what keeps the rest of the row the sync's.
grant update on public.activities to app_mutator;

create function mutations.arg_name(p_args jsonb)
returns text
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v text;
begin
  if not p_args ? 'name' then
    perform mutations.invalid_args('name is required; null goes back to the original');
  end if;
  v := nullif(btrim(mutations.arg_text(p_args, 'name', 200)), '');
  if char_length(v) > 80
     or v ~ '[\u0001-\u001f\u007f-\u009f\u2028\u2029]'
     or v ~ '[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff\ufff9-\ufffb]' then
    perform mutations.invalid_args('a name is one line of at most 80 visible characters');
  end if;
  return v;
end
$$;

-- --- rename_activity v1: {activity_id, name} ---------------------------------------------
-- The phone may name a copy that another has since taken over from: the name
-- belongs to the effort, so it goes to the row that counts.
create function mutations.rename_activity_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_name text;
begin
  perform mutations.check_keys(p_args, array['activity_id'], array['name']);
  v_name := mutations.arg_name(p_args);
  -- What an import of this athlete holds: which copy counts cannot change
  -- between the two statements.
  perform pg_advisory_xact_lock(hashtextextended('activities_dedup:' || v_uid::text, 0));
  select coalesce(a.duplicate_of, a.id) into v_id from public.activities a
   where a.id = mutations.arg_uuid(p_args, 'activity_id') and a.user_id = v_uid;
  update public.activities a set name = coalesce(v_name, a.source_name)
   where a.id = v_id and a.user_id = v_uid;
  if not found then
    raise exception using errcode = 'MRREJ', message = 'activity_not_found',
      detail = 'This activity is not on the server.';
  end if;
  return jsonb_build_object('activity_id', v_id, 'renamed', true);
end
$$;

-- --- rename_session v1: {session_id, name} -----------------------------------------------
create function mutations.rename_session_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['session_id'], array['name']);
  v_id := mutations.arg_uuid(p_args, 'session_id');
  update public.sessions s set name = mutations.arg_name(p_args)
   where s.id = v_id and s.user_id = auth.uid();
  if not found then
    perform mutations.parent_missing('session');
  end if;
  return jsonb_build_object('session_id', v_id, 'renamed', true);
end
$$;

-- --- rename_planned_workout v1: {planned_workout_id, name} --------------------------------
-- A day still ahead, online as every plan edit. The program first, then the
-- day; one a session points at is refused by its own trigger (55000).
create function mutations.rename_planned_workout_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_name text;
  v_program uuid;
begin
  perform mutations.check_keys(p_args, array['planned_workout_id'], array['name']);
  v_id := mutations.arg_uuid(p_args, 'planned_workout_id');
  v_name := mutations.arg_name(p_args);
  select w.program_id into v_program from public.planned_workouts w
   where w.id = v_id and w.user_id = auth.uid() and w.discarded_at is null;
  if not found then
    raise exception using errcode = 'MRREJ', message = 'planned_workout_not_found',
      detail = 'This day is not on the server.';
  end if;
  update public.programs p set revision = p.revision + 1 where p.id = v_program and p.user_id = auth.uid();
  update public.planned_workouts w set label = v_name where w.id = v_id and w.user_id = auth.uid();
  return jsonb_build_object('planned_workout_id', v_id, 'renamed', true);
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.arg_name(jsonb)',
    'mutations.rename_activity_v1(uuid, jsonb)',
    'mutations.rename_session_v1(uuid, jsonb)',
    'mutations.rename_planned_workout_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('rename_activity', 1, 1, 'queued'),
  ('rename_session', 1, 1, 'queued'),
  ('rename_planned_workout', 1, 1, 'online');

revoke create on schema mutations from app_mutator;

-- 4. SYNC -----------------------------------------------------------------------------------
--
-- Both columns are nullable with no default; the held activities changed by
-- UPDATE, which writes change entries. Nothing to pull again.
select sync.stream_changed('my_endurance', false,
  'activities gains nullable source_name with no default; held rows changed by UPDATE');
select sync.stream_changed('my_training', false,
  'sessions gains nullable name with no default; no held row changed');
