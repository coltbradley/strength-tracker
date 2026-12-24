-- ST-151: mutations for writes both apps still make straight to a table.
--
--   open_symptom_episode   a pain check-in's new injury        queued
--   close_symptom_episode  the athlete's "cleared up"          queued
--   log_checkin            a check-in                          queued
--   add_prescriptions      exercises added to a planned day    online
--   confirm_program_draft  yes to a program the coach wrote    online
--   discard_program_draft  no to one                           online
--
-- Nothing is revoked. This is the catalogue the M5 revoke needs before it can
-- happen (docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md).
--
-- Same contract as 20261207070100: strict args, auth.uid() as the only
-- identity, RLS inside, an idempotent replay under a new mutation id. The
-- ledger outlives the rows (ST-118 item 3), so a result carries ids and
-- status, never a note, an energy score or a body part.

grant create on schema mutations to app_mutator;

grant select, insert on public.checkins to app_mutator;
grant select, insert, update on public.symptom_episodes to app_mutator;
grant select on public.activities to app_mutator;

-- `user_id` may be sent, because the queued rows carry it. It must be the
-- caller: identity is never taken from args.
create function mutations.check_owner(p_args jsonb)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_owner uuid := mutations.arg_uuid(p_args, 'user_id');
begin
  if v_owner is not null and v_owner <> auth.uid() then
    raise exception using errcode = 'MRREJ', message = 'owner_mismatch',
      detail = 'This was written for another account.';
  end if;
end
$$;

create function mutations.arg_date(p_args jsonb, p_key text)
returns date
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v text := mutations.arg_text(p_args, p_key, 10);
begin
  if v is null or v !~ '^\d{4}-\d{2}-\d{2}$' then
    perform mutations.invalid_args(format('%s must be a YYYY-MM-DD date', p_key));
  end if;
  return v::date;
end
$$;

-- --- open_symptom_episode v1 ----------------------------------------------------
-- args: {id, body_region, opened_on, side?, user_id?}. The athlete's own, so it
-- is confirmed by being written (the column default). A coach's proposal never
-- comes this way: the insert policy refuses proposed_by = 'coach'.
create function mutations.open_symptom_episode_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['id', 'body_region', 'opened_on'], array['side', 'user_id']);
  perform mutations.check_owner(p_args);
  v_id := mutations.arg_uuid(p_args, 'id');
  insert into public.symptom_episodes (id, user_id, body_region, side, opened_on)
  values (v_id, v_uid, mutations.arg_text(p_args, 'body_region', 60),
          mutations.arg_text(p_args, 'side', 20), mutations.arg_date(p_args, 'opened_on'))
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists (
    select 1 from public.symptom_episodes e where e.id = v_id and e.user_id = v_uid
  ) then
    raise exception using errcode = 'MRREJ', message = 'episode_id_taken',
      detail = 'Another account already holds this injury id.';
  end if;
  return jsonb_build_object('id', v_id, 'created', v_n = 1);
end
$$;

-- --- close_symptom_episode v1 ---------------------------------------------------
-- args: {id, closed_on}. Closing twice keeps the later answer, as the direct
-- write did.
create function mutations.close_symptom_episode_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id', 'closed_on'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  update public.symptom_episodes e set closed_on = mutations.arg_date(p_args, 'closed_on')
   where e.id = v_id and e.user_id = auth.uid();
  if not found then
    perform mutations.parent_missing('injury');
  end if;
  return jsonb_build_object('id', v_id, 'closed', true);
end
$$;

-- --- log_checkin v1 -------------------------------------------------------------
-- args: the row as the app queues it: {id, kind, recorded_at, note?, energy?,
--   feeling?, tags?, episode_id?, training_impact?, session_id?, activity_id?,
--   user_id?}. Every answer is optional (docs/rules/endurance-and-wellbeing.md).
-- What a check-in points at may still be in the queue ahead of it, so a missing
-- one is `parent_missing`, not a refusal: the note is the thing worth keeping.
create function mutations.log_checkin_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.checkins%rowtype;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['id', 'kind', 'recorded_at'],
    array['note', 'energy', 'feeling', 'tags', 'episode_id', 'training_impact',
          'session_id', 'activity_id', 'user_id']);
  perform mutations.check_owner(p_args);
  perform mutations.arg_uuid(p_args, 'id');
  perform mutations.arg_uuid(p_args, 'episode_id');
  perform mutations.arg_uuid(p_args, 'session_id');
  perform mutations.arg_uuid(p_args, 'activity_id');
  perform mutations.arg_timestamptz(p_args, 'recorded_at');
  perform mutations.arg_text(p_args, 'note', null);
  v_row := jsonb_populate_record(null::public.checkins, p_args - 'user_id');

  if v_row.episode_id is not null and not exists (
    select 1 from public.symptom_episodes e where e.id = v_row.episode_id and e.user_id = v_uid
  ) then
    perform mutations.parent_missing('injury');
  end if;
  if v_row.session_id is not null and not exists (
    select 1 from public.sessions s where s.id = v_row.session_id and s.user_id = v_uid
  ) then
    perform mutations.parent_missing('session');
  end if;
  if v_row.activity_id is not null and not exists (
    select 1 from public.activities a where a.id = v_row.activity_id and a.user_id = v_uid
  ) then
    perform mutations.parent_missing('activity');
  end if;

  insert into public.checkins (id, user_id, kind, recorded_at, note, energy, feeling, tags,
    episode_id, training_impact, session_id, activity_id)
  values (v_row.id, v_uid, v_row.kind, v_row.recorded_at, v_row.note, v_row.energy, v_row.feeling,
    coalesce(v_row.tags, '{}'::text[]), v_row.episode_id, v_row.training_impact, v_row.session_id,
    v_row.activity_id)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists (select 1 from public.checkins c where c.id = v_row.id and c.user_id = v_uid) then
    raise exception using errcode = 'MRREJ', message = 'checkin_id_taken',
      detail = 'Another account already holds this check-in id.';
  end if;
  return jsonb_build_object('id', v_row.id, 'created', v_n = 1);
end
$$;

-- --- add_prescriptions v1 -------------------------------------------------------
-- args: {planned_workout_id, prescriptions: [row, ...]}. One statement, so a
-- superset is never half stored. The day is locked first, as every plan
-- function does, so an add and an edit of one day take turns. The table's own
-- triggers still refuse a day a session references, and unique (day, position)
-- still refuses two adds that chose the same place.
create function mutations.add_prescriptions_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_day uuid;
  v_row jsonb;
  v_ids uuid[] := array[]::uuid[];
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['planned_workout_id', 'prescriptions'], array[]::text[]);
  v_day := mutations.arg_uuid(p_args, 'planned_workout_id');
  if jsonb_typeof(p_args -> 'prescriptions') <> 'array'
     or jsonb_array_length(p_args -> 'prescriptions') not between 1 and 200 then
    perform mutations.invalid_args('prescriptions must be an array of 1 to 200 rows');
  end if;
  for v_row in select value from jsonb_array_elements(p_args -> 'prescriptions') loop
    if jsonb_typeof(v_row) <> 'object' then
      perform mutations.invalid_args('each prescription must be an object');
    end if;
    perform mutations.check_keys(v_row, array['id', 'exercise_id', 'position', 'sets', 'reps_min', 'reps_max'],
      array['planned_workout_id', 'load_kg', 'load_pct_tm', 'rest_seconds', 'notes', 'set_type',
            'superset_group', 'section', 'tracking', 'load_entry', 'entered_load', 'entered_unit', 'role']);
    if coalesce(mutations.arg_uuid(v_row, 'planned_workout_id'), v_day) <> v_day then
      perform mutations.invalid_args('every prescription must belong to planned_workout_id');
    end if;
    v_ids := v_ids || mutations.arg_uuid(v_row, 'id');
  end loop;

  perform 1 from public.planned_workouts w
    where w.id = v_day and w.user_id = v_uid and w.discarded_at is null
    for update;
  if not found then
    raise exception using errcode = '42501', message = 'planned workout not found';
  end if;

  -- The same rows under a new mutation id: an answer that was lost, asked again.
  select count(*) into v_n from public.prescriptions p
    where p.id = any (v_ids) and p.user_id = v_uid and p.planned_workout_id = v_day;
  if v_n = cardinality(v_ids) then
    return jsonb_build_object('planned_workout_id', v_day, 'created', 0);
  end if;

  insert into public.prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets,
    reps_min, reps_max, load_kg, load_pct_tm, rest_seconds, notes, set_type, superset_group,
    section, tracking, load_entry, entered_load, entered_unit, role)
  select r.id, v_uid, v_day, r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
         r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
         coalesce(r.set_type, 'working'::public.set_type), r.superset_group, r.section,
         coalesce(r.tracking, 'reps'::public.tracking_mode), r.load_entry, r.entered_load,
         r.entered_unit, r.role
    from jsonb_populate_recordset(null::public.prescriptions, p_args -> 'prescriptions') as r
   order by r.position;
  return jsonb_build_object('planned_workout_id', v_day, 'created', cardinality(v_ids));
end
$$;

-- --- confirm_program_draft / discard_program_draft v1 ---------------------------
-- confirm args: {program_id, revision}. `revision` is the draft as the person
-- read it, compared inside the one UPDATE (#111): a coach edit that lands
-- first, or while this waits on the row lock, leaves it nothing to update.
-- discard args: {program_id}. Both decide a PENDING draft only, never a program
-- already confirmed or discarded. Online: a yes is given looking at the card.
create function mutations.refuse_draft(p_program_id uuid)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  -- Only chooses the words. The decision was the UPDATE's.
  if exists (
    select 1 from public.programs p
     where p.id = p_program_id and p.user_id = auth.uid()
       and p.confirmed_at is null and p.discarded_at is null
  ) then
    raise exception using errcode = 'MRREJ', message = 'draft_changed',
      detail = 'The draft changed since it was opened.';
  end if;
  raise exception using errcode = 'MRREJ', message = 'draft_not_pending',
    detail = 'That draft is no longer waiting for an answer.';
end
$$;

create function mutations.confirm_program_draft_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['program_id', 'revision'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'program_id');
  if jsonb_typeof(p_args -> 'revision') <> 'number' then
    perform mutations.invalid_args('revision must be a number');
  end if;
  update public.programs p set confirmed_at = now()
   where p.id = v_id and p.user_id = auth.uid()
     and p.confirmed_at is null and p.discarded_at is null
     and p.revision = (p_args ->> 'revision')::integer;
  if not found then
    perform mutations.refuse_draft(v_id);
  end if;
  return jsonb_build_object('program_id', v_id, 'confirmed', true);
end
$$;

create function mutations.discard_program_draft_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['program_id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'program_id');
  update public.programs p set discarded_at = now()
   where p.id = v_id and p.user_id = auth.uid()
     and p.confirmed_at is null and p.discarded_at is null;
  if not found then
    perform mutations.refuse_draft(v_id);
  end if;
  return jsonb_build_object('program_id', v_id, 'discarded', true);
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.check_owner(jsonb)',
    'mutations.arg_date(jsonb, text)',
    'mutations.refuse_draft(uuid)',
    'mutations.open_symptom_episode_v1(uuid, jsonb)',
    'mutations.close_symptom_episode_v1(uuid, jsonb)',
    'mutations.log_checkin_v1(uuid, jsonb)',
    'mutations.add_prescriptions_v1(uuid, jsonb)',
    'mutations.confirm_program_draft_v1(uuid, jsonb)',
    'mutations.discard_program_draft_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('open_symptom_episode', 1, 1, 'queued'),
  ('close_symptom_episode', 1, 1, 'queued'),
  ('log_checkin', 1, 1, 'queued'),
  ('add_prescriptions', 1, 1, 'online'),
  ('confirm_program_draft', 1, 1, 'online'),
  ('discard_program_draft', 1, 1, 'online');

revoke create on schema mutations from app_mutator;
