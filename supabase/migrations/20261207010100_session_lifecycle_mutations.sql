-- The first mutations: the session lifecycle (ST-88 M2 step 4; also closes
-- the server half of ST-26). Each is a thin function over the rules that
-- already exist, which keep firing exactly as they do for a direct write:
--   * start_session   -> the sessions insert; the plan-lock trigger takes the
--                        planned day's row lock and refuses another owner's day
--   * patch_session   -> apply_session_patch (per-field LWW, 20261003000100)
--   * finish_session  -> apply_session_patch with ended_at, under the terminal
--                        lifecycle guard (BE-123, 20261004140000)
--   * discard_session -> apply_session_patch with discarded_at; a session with
--                        sets is refused 23514 (20260924052445), and a late set
--                        from another device still restores an empty discarded
--                        session (20260924051114)
-- The PWA does not call these yet (M2 step 5) and nothing is revoked (M5).
--
-- Arguments are STRICT: a key the function does not know is `invalid_args`,
-- not ignored. A newer client sending a field an older server drops would be
-- a silent loss of what the lifter typed; refusing it is visible.

grant create on schema mutations to app_mutator;

-- Direct grants for exactly what these mutations touch (validate-db pins the
-- list). Read: sets (the discard guard), planned_workouts (the start check).
grant select, insert, update on public.sessions to app_mutator;
grant select on public.sets, public.planned_workouts to app_mutator;
-- The sessions insert trigger lock_planned_workout_for_session takes
-- SELECT ... FOR UPDATE on the planned day, which needs UPDATE privilege.
-- Without it a planned start fails with 42501 once M5 revokes the
-- authenticated write grants, and that rejection is final. Only these
-- mutations run as app_mutator and none updates a planned day; RLS and the
-- plan-lock triggers still apply.
grant update on public.planned_workouts to app_mutator;
grant execute on function public.apply_session_patch(uuid, jsonb, jsonb, text) to app_mutator;

-- --- argument helpers ---------------------------------------------------------
create function mutations.invalid_args(p_detail text)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  raise exception using errcode = 'MRREJ', message = 'invalid_args', detail = p_detail;
end
$$;

create function mutations.check_keys(p_args jsonb, p_required text[], p_optional text[])
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_key text;
begin
  foreach v_key in array p_required loop
    if not (p_args ? v_key) or jsonb_typeof(p_args -> v_key) = 'null' then
      perform mutations.invalid_args(format('%s is required', v_key));
    end if;
  end loop;
  for v_key in select jsonb_object_keys(p_args) loop
    if not (v_key = any (p_required) or v_key = any (p_optional)) then
      perform mutations.invalid_args(format('unknown argument %s', v_key));
    end if;
  end loop;
end
$$;

create function mutations.arg_uuid(p_args jsonb, p_key text)
returns uuid
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if p_args -> p_key is null or jsonb_typeof(p_args -> p_key) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_args -> p_key) <> 'string' then
    perform mutations.invalid_args(format('%s must be a uuid string', p_key));
  end if;
  begin
    return (p_args ->> p_key)::uuid;
  exception when invalid_text_representation then
    perform mutations.invalid_args(format('%s must be a uuid string', p_key));
  end;
  return null;
end
$$;

create function mutations.arg_timestamptz(p_args jsonb, p_key text)
returns timestamptz
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v timestamptz;
begin
  if p_args -> p_key is null or jsonb_typeof(p_args -> p_key) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_args -> p_key) <> 'string' then
    perform mutations.invalid_args(format('%s must be a timestamp string', p_key));
  end if;
  begin
    v := (p_args ->> p_key)::timestamptz;
  exception when others then
    perform mutations.invalid_args(format('%s must be a timestamp string', p_key));
  end;
  if not isfinite(v) then
    perform mutations.invalid_args(format('%s must be finite', p_key));
  end if;
  return v;
end
$$;

-- The shared body of patch/finish/discard: validate the patch's field set,
-- apply it through apply_session_patch (LWW and every guard), and report per
-- field whether the stored stamp is now this request's ('current') or a newer
-- one ('superseded'), which is what the client's overlay needs to drop.
create function mutations.session_patch(
  p_args jsonb,
  p_required_field text,
  p_allowed_fields text[],
  p_preconditions text[]
) returns jsonb
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_sid uuid;
  v_patch jsonb;
  v_stamps jsonb;
  v_pre text;
  v_field text;
  v_applied boolean;
  v_row jsonb;
  v_fields jsonb := '{}'::jsonb;
begin
  perform mutations.check_keys(p_args, array['session_id', 'patch', 'field_timestamps'], array['precondition']);
  v_sid := mutations.arg_uuid(p_args, 'session_id');
  v_patch := p_args -> 'patch';
  v_stamps := p_args -> 'field_timestamps';
  if jsonb_typeof(v_patch) <> 'object' or jsonb_typeof(v_stamps) <> 'object' then
    perform mutations.invalid_args('patch and field_timestamps must be objects');
  end if;
  -- Present AND a string: a null Finish or Discard would be accepted and
  -- stamped, then supersede the real one that arrives with an older stamp.
  if p_required_field is not null and coalesce(jsonb_typeof(v_patch -> p_required_field), 'null') <> 'string' then
    perform mutations.invalid_args(format('patch.%s is required and must be a timestamp', p_required_field));
  end if;
  for v_field in select jsonb_object_keys(v_patch) loop
    if not v_field = any (p_allowed_fields) then
      perform mutations.invalid_args(format('patch.%s is not allowed here', v_field));
    end if;
  end loop;
  v_pre := coalesce(p_args ->> 'precondition', 'none');
  if jsonb_typeof(p_args -> 'precondition') not in ('string', 'null') or not v_pre = any (p_preconditions) then
    perform mutations.invalid_args(format('precondition must be one of %s', array_to_string(p_preconditions, ', ')));
  end if;

  -- 22023 / 23514 from here (bad shapes, unequal field sets, a stamp a day in
  -- the future, a check constraint, a lifecycle guard, discard-with-sets) are
  -- final rejections with that SQLSTATE, as the outbox treats them today.
  v_applied := public.apply_session_patch(v_sid, v_patch, v_stamps, v_pre);

  select to_jsonb(s) into v_row from public.sessions s where s.id = v_sid;
  if v_row is null then
    -- Not visible: never started, still in this client's queue, or not this
    -- caller's. Not final, so the start can land first.
    raise exception using errcode = 'MRTRY', message = 'parent_missing';
  end if;
  if not v_applied then
    return jsonb_build_object('session_id', v_sid, 'applied', false, 'reason', 'precondition_failed',
      'ended_at', v_row -> 'ended_at', 'discarded_at', v_row -> 'discarded_at');
  end if;
  for v_field in select jsonb_object_keys(v_stamps) loop
    v_fields := v_fields || jsonb_build_object(v_field,
      case when (v_row ->> (v_field || '_updated_at'))::timestamptz = (v_stamps ->> v_field)::timestamptz
           then 'current' else 'superseded' end);
  end loop;
  return jsonb_build_object('session_id', v_sid, 'applied', true, 'fields', v_fields);
end
$$;

-- --- start_session v1 -----------------------------------------------------------
-- args: {session_id, started_at, planned_workout_id?}
create function mutations.start_session_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_sid uuid;
  v_day uuid;
  v_started timestamptz;
  v_n integer;
  v_existing public.sessions%rowtype;
begin
  perform mutations.check_keys(p_args, array['session_id', 'started_at'], array['planned_workout_id']);
  v_sid := mutations.arg_uuid(p_args, 'session_id');
  v_day := mutations.arg_uuid(p_args, 'planned_workout_id');
  v_started := mutations.arg_timestamptz(p_args, 'started_at');

  -- The lock trigger would refuse this too (42501); naming it lets the client
  -- offer to start without the plan link instead of losing the workout.
  if v_day is not null and not exists (
    select 1 from public.planned_workouts w where w.id = v_day and w.user_id = v_uid
  ) then
    raise exception using errcode = 'MRREJ', message = 'planned_workout_not_found',
      detail = 'The planned day does not exist or is not yours.';
  end if;

  insert into public.sessions (id, user_id, planned_workout_id, started_at)
  values (v_sid, v_uid, v_day, v_started)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 1 then
    return jsonb_build_object('session_id', v_sid, 'created', true);
  end if;

  -- The id exists. The caller's own row (a replay through the legacy outbox,
  -- or a lost response) is success: sets can attach to it either way, and
  -- rejecting would kill every set queued behind this start.
  select * into v_existing from public.sessions s where s.id = v_sid and s.user_id = v_uid;
  if found then
    return jsonb_build_object('session_id', v_sid, 'created', false,
      'matches', v_existing.planned_workout_id is not distinct from v_day
                 and v_existing.started_at = v_started);
  end if;
  raise exception using errcode = 'MRREJ', message = 'session_id_taken',
    detail = 'Another account already holds this session id.';
end
$$;

-- --- patch_session v1 -----------------------------------------------------------
-- args: {session_id, patch: {session_rpe?, bodyweight_kg?, notes?},
--        field_timestamps: {<same keys>: iso}}
-- Lifecycle fields go through finish_session / discard_session.
create function mutations.patch_session_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  return mutations.session_patch(p_args, null,
    array['session_rpe', 'bodyweight_kg', 'notes'], array['none']);
end
$$;

-- --- finish_session v1 ----------------------------------------------------------
-- args: {session_id, patch: {ended_at, session_rpe?, bodyweight_kg?, notes?},
--        field_timestamps, precondition?: 'none' | 'ended_at_null'}
-- 'none' is the End screen's Finish; 'ended_at_null' is reconciliation's
-- auto-complete, which must not move a Finish another device already made.
create function mutations.finish_session_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  return mutations.session_patch(p_args, 'ended_at',
    array['ended_at', 'session_rpe', 'bodyweight_kg', 'notes'], array['none', 'ended_at_null']);
end
$$;

-- --- discard_session v1 ---------------------------------------------------------
-- args: {session_id, patch: {discarded_at}, field_timestamps,
--        precondition?: 'none' | 'open'}
-- A session with any set is refused (23514, final): discard is only for an
-- accidental, server-confirmed empty start.
create function mutations.discard_session_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  return mutations.session_patch(p_args, 'discarded_at',
    array['discarded_at'], array['none', 'open']);
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.invalid_args(text)',
    'mutations.check_keys(jsonb, text[], text[])',
    'mutations.arg_uuid(jsonb, text)',
    'mutations.arg_timestamptz(jsonb, text)',
    'mutations.session_patch(jsonb, text, text[], text[])',
    'mutations.start_session_v1(uuid, jsonb)',
    'mutations.patch_session_v1(uuid, jsonb)',
    'mutations.finish_session_v1(uuid, jsonb)',
    'mutations.discard_session_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('start_session', 1, 1, 'queued'),
  ('patch_session', 1, 1, 'queued'),
  ('finish_session', 1, 1, 'queued'),
  ('discard_session', 1, 1, 'queued');

revoke create on schema mutations from app_mutator;
