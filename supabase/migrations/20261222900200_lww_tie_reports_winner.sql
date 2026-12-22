-- ST-118 item 2: on a last-write-wins tie, `state` tells the truth.
--
-- set_set_note, set_exercise_pref, set_exercise_note and the session patches
-- (patch, finish, discard) report whether this request's value is now the
-- stored one: `current`, or `superseded`. They compared the client stamps
-- only. When two devices write with the same stamp, one value is kept, both
-- stamps match, and the losing write was told `current`. A client that drops
-- its overlay on that answer believes its value is saved.
--
-- They now compare the value too. The same value under the same stamp (a
-- resend under a new id) is still `current`. Who wins a tie is unchanged: the
-- first note and session field to land, and the greater pref by the total
-- order in exercise_prefs_lww.
--
-- The loser is told `superseded`, the word it already knows, and not the
-- winning text: results are ledgered, and the ledger keeps ids and status
-- (20261222900300). The stored value reaches the device through the sync.
--
-- Starts from 20261207070100 and (session_patch) 20261207010100, the live
-- definitions. Owner and grants are kept.

create or replace function mutations.set_set_note_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_set uuid;
  v_note text;
  v_stamp timestamptz;
  v_current boolean;
begin
  perform mutations.check_keys(p_args, array['set_id', 'note', 'updated_at'], array[]::text[]);
  v_set := mutations.arg_uuid(p_args, 'set_id');
  v_note := mutations.arg_text(p_args, 'note', null);
  v_stamp := mutations.arg_stamp(p_args, 'updated_at');
  if not exists (select 1 from public.sets s where s.id = v_set and s.user_id = v_uid) then
    perform mutations.parent_missing('set');
  end if;

  insert into public.set_notes (set_id, user_id, note, updated_at)
  values (v_set, v_uid, v_note, v_stamp)
  on conflict (set_id) do update set note = excluded.note, updated_at = excluded.updated_at;

  select n.updated_at = v_stamp and n.note is not distinct from v_note into v_current
    from public.set_notes n where n.set_id = v_set and n.user_id = v_uid;
  return jsonb_build_object('set_id', v_set,
    'state', case when v_current then 'current' else 'superseded' end);
end
$$;

create or replace function mutations.set_exercise_pref_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
  v_row public.exercise_prefs%rowtype;
  v_stamp timestamptz;
  v_current boolean;
begin
  perform mutations.check_keys(p_args, array['exercise_id', 'updated_at'],
    array['bar_kg', 'rest_seconds', 'load_step_kg', 'load_unit', 'load_entry', 'load_style', 'user_id']);
  v_owner := mutations.arg_uuid(p_args, 'user_id');
  if v_owner is not null and v_owner <> v_uid then
    raise exception using errcode = 'MRREJ', message = 'owner_mismatch',
      detail = 'This preference was written for another account.';
  end if;
  perform mutations.arg_text(p_args, 'exercise_id', 200);
  v_stamp := mutations.arg_stamp(p_args, 'updated_at');
  v_row := jsonb_populate_record(null::public.exercise_prefs, p_args - 'user_id');

  insert into public.exercise_prefs (user_id, exercise_id, bar_kg, rest_seconds, load_step_kg,
    load_unit, load_entry, load_style, updated_at)
  values (v_uid, v_row.exercise_id, v_row.bar_kg, v_row.rest_seconds, v_row.load_step_kg,
    v_row.load_unit, v_row.load_entry, v_row.load_style, v_stamp)
  on conflict (user_id, exercise_id) do update set
    bar_kg = excluded.bar_kg, rest_seconds = excluded.rest_seconds,
    load_step_kg = excluded.load_step_kg, load_unit = excluded.load_unit,
    load_entry = excluded.load_entry, load_style = excluded.load_style,
    updated_at = excluded.updated_at;

  select p.updated_at = v_stamp
     and (p.bar_kg, p.rest_seconds, p.load_step_kg, p.load_unit, p.load_entry, p.load_style)
         is not distinct from
         (v_row.bar_kg, v_row.rest_seconds, v_row.load_step_kg, v_row.load_unit, v_row.load_entry, v_row.load_style)
    into v_current
    from public.exercise_prefs p
   where p.user_id = v_uid and p.exercise_id = v_row.exercise_id;
  return jsonb_build_object('exercise_id', v_row.exercise_id,
    'state', case when v_current then 'current' else 'superseded' end);
end
$$;

create or replace function mutations.set_exercise_note_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_ex text;
  v_stamp timestamptz;
  v_note text;
  v_current boolean;
begin
  perform mutations.check_keys(p_args, array['exercise_id', 'note', 'updated_at'], array[]::text[]);
  v_ex := mutations.arg_text(p_args, 'exercise_id', 200);
  v_stamp := mutations.arg_stamp(p_args, 'updated_at');
  if not exists (select 1 from public.exercises e where e.id = v_ex) then
    raise exception using errcode = 'MRREJ', message = 'exercise_not_found',
      detail = 'The exercise does not exist or is not visible to you.';
  end if;
  v_note := mutations.arg_text(p_args, 'note', 4000);
  insert into public.exercise_notes (user_id, exercise_id, note, updated_at)
  values (v_uid, v_ex, v_note, v_stamp)
  on conflict (user_id, exercise_id) do update
    set note = excluded.note, updated_at = excluded.updated_at
    where public.exercise_notes.updated_at < excluded.updated_at;
  select n.updated_at = v_stamp and n.note is not distinct from v_note into v_current
    from public.exercise_notes n where n.user_id = v_uid and n.exercise_id = v_ex;
  return jsonb_build_object('exercise_id', v_ex,
    'state', case when v_current then 'current' else 'superseded' end);
end
$$;

create or replace function mutations.session_patch(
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
  v_sent jsonb;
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
  -- The patch as the columns hold it (numeric(5,2), timestamptz), to compare
  -- with what is stored.
  v_sent := to_jsonb(jsonb_populate_record(null::public.sessions, v_patch));
  for v_field in select jsonb_object_keys(v_stamps) loop
    v_fields := v_fields || jsonb_build_object(v_field,
      case when (v_row ->> (v_field || '_updated_at'))::timestamptz = (v_stamps ->> v_field)::timestamptz
             and (v_row -> v_field) = (v_sent -> v_field)
           then 'current' else 'superseded' end);
  end loop;
  return jsonb_build_object('session_id', v_sid, 'applied', true, 'fields', v_fields);
end
$$;
