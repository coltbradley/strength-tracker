-- ST-88 M2 step 5: the training-record mutations the PWA outbox sends
-- (native spec section 5, "Sets", "Body", "Prefs"; the write inventory's
-- outbox rows for sets, set_voids, set_notes, session_skips, bodyweight_log
-- and exercise_prefs, plus the online bodyweight edit/delete in data.ts and
-- `set_exercise_note` for the native client).
--
-- Same pattern as the lifecycle mutations (20261207010100): SECURITY DEFINER,
-- owned by app_mutator, identity only from auth.uid(), pinned search_path,
-- STRICT args (an unknown key is invalid_args). Every existing guard still
-- fires because the writes are ordinary inserts and updates under RLS:
-- the authored-load trigger, late-set restore, the set_notes and
-- exercise_prefs LWW triggers, the memory-extraction metadata guard.
--
-- Parent rows. A write whose parent (session, set, weigh-in) is not visible
-- to the caller is `retry/parent_missing`, never cached: the parent may still
-- be in this client's queue. The PWA outbox's `classify()` turns it dead at
-- once, whatever the parent's state: the queue replays in order, so by then
-- the parent has landed, died, is held for another account, or was never
-- queued here, and stopping the flush fixes none of those. `deadKind()` calls
-- it 'blocked', so Retry (retryDead) re-runs it in queue order, under a fresh
-- mutation id, once the parent is there (outbox.ts PARENT_MISSING_CODE).
--
-- Idempotency is twofold. The ledger replays a mutation id. Independently,
-- every row carries a client UUID and inserts are `on conflict do nothing`,
-- so the same row under a NEW mutation id (a legacy-queue replay, a retried
-- dead item) is accepted with `created: false`, and another account's id is
-- `<thing>_id_taken`.

grant create on schema mutations to app_mutator;

-- Direct grants for exactly what these mutations touch (validate-db pins the
-- list). sets: insert (select was granted in 010100). prescriptions and
-- exercises: read-only parent checks.
grant insert on public.sets to app_mutator;
grant select, insert on public.set_voids to app_mutator;
grant select, insert, update on public.set_notes to app_mutator;
grant select, insert on public.session_skips to app_mutator;
grant select, insert, update, delete on public.bodyweight_log to app_mutator;
grant select, insert, update on public.exercise_prefs to app_mutator;
grant select, insert, update on public.exercise_notes to app_mutator;
grant select on public.prescriptions, public.exercises to app_mutator;

-- --- more argument helpers -----------------------------------------------------
create function mutations.arg_text(p_args jsonb, p_key text, p_max integer)
returns text
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if p_args -> p_key is null or jsonb_typeof(p_args -> p_key) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_args -> p_key) <> 'string' then
    perform mutations.invalid_args(format('%s must be a string', p_key));
  end if;
  if p_max is not null and length(p_args ->> p_key) > p_max then
    perform mutations.invalid_args(format('%s is longer than %s characters', p_key, p_max));
  end if;
  return p_args ->> p_key;
end
$$;

-- A client stamp used as a last-write-wins clock: finite, and not more than a
-- day ahead (the same bound the LWW triggers apply, checked here so the
-- refusal is named).
create function mutations.arg_stamp(p_args jsonb, p_key text)
returns timestamptz
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v timestamptz := mutations.arg_timestamptz(p_args, p_key);
begin
  if v is null then
    perform mutations.invalid_args(format('%s is required', p_key));
  end if;
  if v > now() + interval '1 day' then
    raise exception using errcode = '23514', message = format('%s is more than a day in the future', p_key);
  end if;
  return v;
end
$$;

create function mutations.parent_missing(p_what text)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  raise exception using errcode = 'MRTRY', message = 'parent_missing', detail = p_what;
end
$$;

-- --- log_set v1 -----------------------------------------------------------------
-- args: the set row as the client built it (lib/setLoad.ts derives the load
-- fields): {id, session_id, exercise_id, set_index, load_kg, reps, performed_at,
--   prescription_id?, set_type?, rest_seconds_actual?, load_entry?,
--   entered_load?, entered_unit?, rpe?, duration_seconds?}
-- A prescription deleted on the server since the set was logged is dropped
-- from the set (`prescription_dropped: true`) rather than refusing the set:
-- the lifted weight is the fact worth keeping. This is what the outbox did
-- client-side on a prescription 23503 before mutations.
create function mutations.log_set_v1(p_mutation_id uuid, p_args jsonb)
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
  if v_row.prescription_id is not null and not exists (
    select 1 from public.prescriptions p where p.id = v_row.prescription_id and p.user_id = v_uid
  ) then
    v_row.prescription_id := null;
    v_dropped := true;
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

-- --- void_set v1 ----------------------------------------------------------------
-- args: {set_id, replacement_set_id?}
-- With replacement_set_id this is the void half of a correction, and the
-- server enforces what the outbox's hold enforces on the client: the void
-- never lands before its replacement (retry/parent_missing until it has), and
-- the replacement sits where the original did: same session, same set_index,
-- same performed_at (`not_a_correction` otherwise). Voiding an already voided
-- set is accepted with `created: false`, as the direct insert's do-nothing was.
create function mutations.void_set_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_set uuid;
  v_rep uuid;
  v_orig public.sets%rowtype;
  v_repl public.sets%rowtype;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['set_id'], array['replacement_set_id']);
  v_set := mutations.arg_uuid(p_args, 'set_id');
  v_rep := mutations.arg_uuid(p_args, 'replacement_set_id');
  if v_rep = v_set then
    perform mutations.invalid_args('a set cannot replace itself');
  end if;

  select * into v_orig from public.sets s where s.id = v_set and s.user_id = v_uid;
  if not found then
    perform mutations.parent_missing('set');
  end if;
  if v_rep is not null then
    select * into v_repl from public.sets s where s.id = v_rep and s.user_id = v_uid;
    if not found then
      perform mutations.parent_missing('replacement');
    end if;
    if v_repl.session_id <> v_orig.session_id or v_repl.set_index <> v_orig.set_index
       or v_repl.performed_at <> v_orig.performed_at then
      raise exception using errcode = 'MRREJ', message = 'not_a_correction',
        detail = 'A replacement keeps the original set''s session, set_index and performed_at.';
    end if;
  end if;

  insert into public.set_voids (set_id, user_id) values (v_set, v_uid)
  on conflict (set_id) do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('set_id', v_set, 'created', v_n = 1);
end
$$;

-- --- set_set_note v1 ------------------------------------------------------------
-- args: {set_id, note, updated_at}. Last write wins on the client stamp
-- (set_notes_lww); `state` says whether this request's text is now stored.
create function mutations.set_set_note_v1(p_mutation_id uuid, p_args jsonb)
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
  v_stored timestamptz;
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

  select n.updated_at into v_stored from public.set_notes n where n.set_id = v_set and n.user_id = v_uid;
  return jsonb_build_object('set_id', v_set,
    'state', case when v_stored = v_stamp then 'current' else 'superseded' end);
end
$$;

-- --- skip_entries v1 ------------------------------------------------------------
-- args: {session_id, skips: [{id, exercise_id, scope, prescription_id?, reason?}]}
-- Append-only, written at Finish (docs/rules/record.md, Session skips). The
-- PWA sends one skip per mutation (one per queued row); native may batch.
-- A deleted prescription is dropped from the skip, as for log_set.
create function mutations.skip_entries_v1(p_mutation_id uuid, p_args jsonb)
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

  for v_skip in select value from jsonb_array_elements(p_args -> 'skips') loop
    if jsonb_typeof(v_skip) <> 'object' then
      perform mutations.invalid_args('each skip must be an object');
    end if;
    perform mutations.check_keys(v_skip, array['id', 'exercise_id', 'scope'], array['prescription_id', 'reason']);
    v_id := mutations.arg_uuid(v_skip, 'id');
    v_pid := mutations.arg_uuid(v_skip, 'prescription_id');
    if v_pid is not null and not exists (
      select 1 from public.prescriptions p where p.id = v_pid and p.user_id = v_uid
    ) then
      v_pid := null;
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

-- --- log_bodyweight / edit_bodyweight / delete_bodyweight v1 -------------------------
-- bodyweight_log is the one body table with update and delete policies
-- (docs/rules/record.md, Bodyweight). A session's own bodyweight goes through
-- patch_session / finish_session, never here.
create function mutations.log_bodyweight_v1(p_mutation_id uuid, p_args jsonb)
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
  perform mutations.check_keys(p_args, array['id', 'measured_at', 'weight_kg'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  if jsonb_typeof(p_args -> 'weight_kg') <> 'number' then
    perform mutations.invalid_args('weight_kg must be a number');
  end if;
  insert into public.bodyweight_log (id, user_id, measured_at, weight_kg)
  values (v_id, v_uid, mutations.arg_timestamptz(p_args, 'measured_at'), (p_args ->> 'weight_kg')::numeric)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists (select 1 from public.bodyweight_log b where b.id = v_id and b.user_id = v_uid) then
    raise exception using errcode = 'MRREJ', message = 'bodyweight_id_taken',
      detail = 'Another account already holds this weigh-in id.';
  end if;
  return jsonb_build_object('id', v_id, 'created', v_n = 1);
end
$$;

create function mutations.edit_bodyweight_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_row public.bodyweight_log%rowtype;
begin
  perform mutations.check_keys(p_args, array['id', 'weight_kg'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  if jsonb_typeof(p_args -> 'weight_kg') <> 'number' then
    perform mutations.invalid_args('weight_kg must be a number');
  end if;
  update public.bodyweight_log b set weight_kg = (p_args ->> 'weight_kg')::numeric
   where b.id = v_id and b.user_id = v_uid
  returning * into v_row;
  if not found then
    perform mutations.parent_missing('weigh-in');
  end if;
  return jsonb_build_object('id', v_row.id, 'measured_at', v_row.measured_at, 'weight_kg', v_row.weight_kg);
end
$$;

create function mutations.delete_bodyweight_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  delete from public.bodyweight_log b where b.id = v_id and b.user_id = v_uid;
  if not found then
    perform mutations.parent_missing('weigh-in');
  end if;
  return jsonb_build_object('id', v_id, 'deleted', true);
end
$$;

-- --- set_exercise_pref v1 -------------------------------------------------------
-- args: {exercise_id, updated_at, bar_kg?, rest_seconds?, load_step_kg?,
--        load_unit?, load_entry?, load_style?, user_id?}
-- Presentation only, last-write-wins on the client stamp (exercise_prefs_lww);
-- every field null is the tombstone that clears a pref. `user_id`, when sent
-- (the PWA's queued row carries it), must be the caller: identity is never
-- taken from args. An exercise that is gone or not visible is refused by the
-- foreign key (23503) or the insert policy (42501), the codes the outbox
-- already treats as "discard this pref".
create function mutations.set_exercise_pref_v1(p_mutation_id uuid, p_args jsonb)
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
  v_stored timestamptz;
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

  select p.updated_at into v_stored from public.exercise_prefs p
   where p.user_id = v_uid and p.exercise_id = v_row.exercise_id;
  return jsonb_build_object('exercise_id', v_row.exercise_id,
    'state', case when v_stored = v_stamp then 'current' else 'superseded' end);
end
$$;

-- --- set_exercise_note v1 -------------------------------------------------------
-- args: {exercise_id, note, updated_at}. The lifter's standing note on an
-- exercise (one of the four homes for notes, docs/rules/record.md). Not
-- written by the PWA today; queued in native. Newer stamp wins; the exercise
-- must be visible to the caller (custom exercises are private).
create function mutations.set_exercise_note_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_ex text;
  v_stamp timestamptz;
  v_stored timestamptz;
begin
  perform mutations.check_keys(p_args, array['exercise_id', 'note', 'updated_at'], array[]::text[]);
  v_ex := mutations.arg_text(p_args, 'exercise_id', 200);
  v_stamp := mutations.arg_stamp(p_args, 'updated_at');
  if not exists (select 1 from public.exercises e where e.id = v_ex) then
    raise exception using errcode = 'MRREJ', message = 'exercise_not_found',
      detail = 'The exercise does not exist or is not visible to you.';
  end if;
  insert into public.exercise_notes (user_id, exercise_id, note, updated_at)
  values (v_uid, v_ex, mutations.arg_text(p_args, 'note', 4000), v_stamp)
  on conflict (user_id, exercise_id) do update
    set note = excluded.note, updated_at = excluded.updated_at
    where public.exercise_notes.updated_at < excluded.updated_at;
  select n.updated_at into v_stored from public.exercise_notes n where n.user_id = v_uid and n.exercise_id = v_ex;
  return jsonb_build_object('exercise_id', v_ex,
    'state', case when v_stored = v_stamp then 'current' else 'superseded' end);
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.arg_text(jsonb, text, integer)',
    'mutations.arg_stamp(jsonb, text)',
    'mutations.parent_missing(text)',
    'mutations.log_set_v1(uuid, jsonb)',
    'mutations.void_set_v1(uuid, jsonb)',
    'mutations.set_set_note_v1(uuid, jsonb)',
    'mutations.skip_entries_v1(uuid, jsonb)',
    'mutations.log_bodyweight_v1(uuid, jsonb)',
    'mutations.edit_bodyweight_v1(uuid, jsonb)',
    'mutations.delete_bodyweight_v1(uuid, jsonb)',
    'mutations.set_exercise_pref_v1(uuid, jsonb)',
    'mutations.set_exercise_note_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('log_set', 1, 1, 'queued'),
  ('void_set', 1, 1, 'queued'),
  ('set_set_note', 1, 1, 'queued'),
  ('skip_entries', 1, 1, 'queued'),
  ('log_bodyweight', 1, 1, 'queued'),
  ('edit_bodyweight', 1, 1, 'queued'),
  ('delete_bodyweight', 1, 1, 'queued'),
  ('set_exercise_pref', 1, 1, 'queued'),
  ('set_exercise_note', 1, 1, 'queued');

revoke create on schema mutations from app_mutator;
