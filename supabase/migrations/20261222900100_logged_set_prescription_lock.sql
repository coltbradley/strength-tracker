-- ST-118 item 1: a plan delete at the same moment cannot cost a logged set.
--
-- log_set and skip_entries drop a prescription that is gone and keep the row.
-- They looked with a plain read, which takes no lock, so a plan write deleting
-- that prescription at the same moment still showed it. The insert's foreign
-- key then waited for the delete and failed with 23503, which is ledgered as a
-- final refusal: the set was lost to a race the lifter never saw.
--
-- The look is now FOR KEY SHARE, the lock the foreign key itself takes:
--   * the plan delete first: the look waits, finds nothing, and the set lands
--     without the link (`prescription_dropped: true`);
--   * the set first: the delete waits, sees the set, and is refused (23001,
--     refuse_orphaning_logged_sets), so the plan keeps what it asked for.
--
-- Lock order. Plan functions lock program, then day (FOR UPDATE), then
-- prescriptions. log_set takes one prescription and never a day, so no plan
-- function can be waiting for something it holds while it waits for them.
-- skip_entries can name up to 200 prescriptions, so it takes their days first,
-- in id order, FOR KEY SHARE, which waits for a plan function's FOR UPDATE.
-- Neither touches the program row. scripts/plan-confirm-race.test.mjs proves
-- both orders and runs them against each other.
--
-- app_mutator already holds the UPDATE privilege a row lock needs on both
-- tables. A deadlock or serialization failure (class 40) is `retry` anyway.
--
-- Starts from 20261207070100, the live definitions. Owner and grants are kept.

create or replace function mutations.log_set_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.sets%rowtype;
  v_n integer;
  v_dropped boolean := false;
begin
  perform mutations.check_keys(p_args,
    array['id', 'session_id', 'exercise_id', 'set_index', 'load_kg', 'reps', 'performed_at'],
    array['prescription_id', 'set_type', 'rest_seconds_actual', 'load_entry', 'entered_load',
          'entered_unit', 'rpe', 'duration_seconds']);
  perform mutations.arg_uuid(p_args, 'id');
  perform mutations.arg_uuid(p_args, 'session_id');
  perform mutations.arg_uuid(p_args, 'prescription_id');
  perform mutations.arg_timestamptz(p_args, 'performed_at');
  perform mutations.arg_text(p_args, 'exercise_id', 200);
  -- Typed columns (enums, integers, numerics) are cast by Postgres itself:
  -- a value it cannot read is 22P02, a final rejection like a direct insert.
  v_row := jsonb_populate_record(null::public.sets, p_args);

  if not exists (select 1 from public.sessions s where s.id = v_row.session_id and s.user_id = v_uid) then
    perform mutations.parent_missing('session');
  end if;
  if v_row.prescription_id is not null then
    -- Held to the end of the transaction, so the answer is still true when the
    -- insert's foreign key asks. A plan write already deleting the row is
    -- waited for, and then the row is gone.
    perform 1 from public.prescriptions p
      where p.id = v_row.prescription_id and p.user_id = v_uid
      for key share;
    if not found then
      v_row.prescription_id := null;
      v_dropped := true;
    end if;
  end if;

  insert into public.sets (
    id, user_id, session_id, exercise_id, prescription_id, set_index, set_type,
    load_kg, reps, rest_seconds_actual, performed_at, load_entry, rpe,
    duration_seconds, entered_load, entered_unit
  ) values (
    v_row.id, v_uid, v_row.session_id, v_row.exercise_id, v_row.prescription_id,
    v_row.set_index, coalesce(v_row.set_type, 'working'::public.set_type),
    v_row.load_kg, v_row.reps, v_row.rest_seconds_actual, v_row.performed_at,
    v_row.load_entry, v_row.rpe, v_row.duration_seconds, v_row.entered_load, v_row.entered_unit
  )
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    if not exists (select 1 from public.sets s where s.id = v_row.id and s.user_id = v_uid) then
      raise exception using errcode = 'MRREJ', message = 'set_id_taken',
        detail = 'Another account already holds this set id.';
    end if;
    return jsonb_build_object('set_id', v_row.id, 'created', false);
  end if;
  return jsonb_build_object('set_id', v_row.id, 'created', true, 'prescription_dropped', v_dropped);
end
$$;

create or replace function mutations.skip_entries_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_sid uuid;
  v_skip jsonb;
  v_id uuid;
  v_pid uuid;
  v_n integer;
  v_created integer := 0;
  v_pids uuid[] := array[]::uuid[];
begin
  perform mutations.check_keys(p_args, array['session_id', 'skips'], array[]::text[]);
  v_sid := mutations.arg_uuid(p_args, 'session_id');
  if jsonb_typeof(p_args -> 'skips') <> 'array' or jsonb_array_length(p_args -> 'skips') = 0
     or jsonb_array_length(p_args -> 'skips') > 200 then
    perform mutations.invalid_args('skips must be an array of 1 to 200 entries');
  end if;
  if not exists (select 1 from public.sessions s where s.id = v_sid and s.user_id = v_uid) then
    perform mutations.parent_missing('session');
  end if;

  -- The planned days first, in id order, then (below) each prescription: the
  -- order every plan function locks in. Several prescriptions locked in the
  -- client's order, with no day lock, can deadlock with a plan write that is
  -- deleting the same ones. A prescription never moves to another day, so the
  -- days read here are the right ones.
  for v_skip in select value from jsonb_array_elements(p_args -> 'skips') loop
    if jsonb_typeof(v_skip) = 'object' then
      v_pids := v_pids || mutations.arg_uuid(v_skip, 'prescription_id');
    end if;
  end loop;
  perform 1 from public.planned_workouts w
    where w.user_id = v_uid
      and w.id in (select p.planned_workout_id from public.prescriptions p
                    where p.id = any (v_pids) and p.user_id = v_uid)
    order by w.id
    for key share;

  for v_skip in select value from jsonb_array_elements(p_args -> 'skips') loop
    if jsonb_typeof(v_skip) <> 'object' then
      perform mutations.invalid_args('each skip must be an object');
    end if;
    perform mutations.check_keys(v_skip, array['id', 'exercise_id', 'scope'], array['prescription_id', 'reason']);
    v_id := mutations.arg_uuid(v_skip, 'id');
    v_pid := mutations.arg_uuid(v_skip, 'prescription_id');
    if v_pid is not null then
      perform 1 from public.prescriptions p where p.id = v_pid and p.user_id = v_uid for key share;
      if not found then
        v_pid := null;
      end if;
    end if;
    insert into public.session_skips (id, user_id, session_id, prescription_id, exercise_id, scope, reason)
    values (v_id, v_uid, v_sid, v_pid, mutations.arg_text(v_skip, 'exercise_id', 200),
            mutations.arg_text(v_skip, 'scope', 20), mutations.arg_text(v_skip, 'reason', null))
    on conflict (id) do nothing;
    get diagnostics v_n = row_count;
    if v_n = 0 and not exists (
      select 1 from public.session_skips k where k.id = v_id and k.user_id = v_uid
    ) then
      raise exception using errcode = 'MRREJ', message = 'skip_id_taken',
        detail = 'Another account already holds this skip id.';
    end if;
    v_created := v_created + v_n;
  end loop;
  return jsonb_build_object('session_id', v_sid, 'created', v_created);
end
$$;
