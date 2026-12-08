-- ST-191 (GitHub #56): a plan edit made on the user's behalf carries the
-- confirm-change decision INTO the locked write, and the database checks it
-- there. Branch fix/plan-edit-confirm-race.
--
-- The race. update_planned_workout read programs.confirmed_at when it looked
-- the day up and demanded confirm_change=true only if the program was
-- confirmed at that moment. The write then went through
-- replace_planned_workout_prescriptions, which locked the planned_workouts row
-- but never looked at the program. An edit admitted while the program was a
-- draft could therefore commit after a confirm (Claude Desktop's
-- confirm_program, the PWA confirm card from ST-65) and change a live calendar
-- without the approval a confirmed-plan edit requires.
--
-- The rule, everywhere a day is edited on the user's behalf (service role):
-- lock the parent programs row first, re-read confirmed_at under that lock,
-- and refuse when it is confirmed and the caller's decision is not true.
-- Confirming is an UPDATE of that row, and an UPDATE's row lock (FOR NO KEY
-- UPDATE) conflicts with FOR SHARE and FOR UPDATE, so a confirm and an edit
-- now serialise: whichever commits second sees the other.
--
--   replace_planned_workout_prescriptions  this file: takes p_confirm_change,
--                                          locks the program FOR SHARE, then
--                                          the day, and returns what it saw
--   repeat_planned_workout_atomic          already: program FOR UPDATE, then
--                                          the check (20261004120000)
--   write_program_atomic (phase append)    already: program FOR UPDATE, then
--                                          the check (20261207060300)
--   create_planned_workout_atomic          this file: a service-role caller
--                                          carries no decision here, so it
--                                          cannot add to or create a
--                                          confirmed program
--
-- An owner's own edit is its own approval. apply_plan_edit[_with_delete],
-- swap_planned_workout_order and the owner path of
-- create_planned_workout_atomic require auth.uid() to be the owner (so do
-- their mutations.* wrappers, which pass the caller through), and the
-- confirm_change rule exists to stop CLAUDE changing a plan the lifter did not
-- approve. They are unchanged.
--
-- Lock order is parent first everywhere: programs, then planned_workouts.
-- create/repeat/write_program already take the program first; this brings the
-- replacement in line. No path locks a day and then a program, and FOR SHARE
-- does not conflict with the KEY SHARE a planned_workouts insert takes on its
-- program, so edits to two days of one program still run side by side.
--
-- replace_planned_workout_prescriptions changes signature (a fifth argument)
-- and return type (void -> jsonb), so the old function is dropped rather than
-- left as an overload PostgREST could not choose between. p_confirm_change
-- defaults to FALSE: a caller that does not say is refused on a confirmed
-- program. Between this migration and the mcp-server redeploy (deploy.yml
-- pushes migrations first), the old tool's edits to CONFIRMED programs are
-- refused; draft edits and everything else keep working.

drop function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb);

create function public.replace_planned_workout_prescriptions(
  p_user_id uuid,
  p_planned_workout_id uuid,
  p_rows jsonb,
  p_workout_patch jsonb default '{}'::jsonb,
  p_confirm_change boolean default false
) returns jsonb
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_uid uuid;
  v_key text;
  v_program uuid;
  v_confirmed_at timestamptz;
begin
  if current_user <> 'service_role' then
    v_uid := auth.uid();
    if v_uid is distinct from p_user_id then
      raise exception using errcode = '42501', message = 'not authorized for this planned workout';
    end if;
  end if;

  if p_confirm_change is null then
    raise exception using errcode = '22023', message = 'confirm_change must be true or false';
  end if;

  -- Find the parent. Read without a lock only to learn which program to lock;
  -- the day is re-checked against it once both locks are held.
  select w.program_id into v_program
    from public.planned_workouts w
   where w.id = p_planned_workout_id
     and w.user_id = p_user_id
     and w.discarded_at is null;
  if not found then
    raise exception using errcode = '42501', message = 'planned workout not found';
  end if;

  -- Parent first. FOR SHARE waits for an in-flight confirm or discard (an
  -- UPDATE of this row) and then reads the committed result, so the decision
  -- below is taken on the program as it will be when this edit commits. A
  -- plain read here would see the draft a concurrent confirm is replacing.
  select p.confirmed_at into v_confirmed_at
    from public.programs p
   where p.id = v_program
     and p.user_id = p_user_id
     and p.discarded_at is null
   for share;
  if not found then
    raise exception using errcode = '42501', message = 'program not found';
  end if;
  if v_confirmed_at is not null and not p_confirm_change then
    raise exception using errcode = '22023',
      message = 'confirmed program requires confirm_change',
      hint = 'The program is confirmed, so this edit would be live the moment it lands. '
             'Show the user the change, get their approval in chat, then retry with confirm_change=true.';
  end if;

  select w.program_id into v_program
    from public.planned_workouts w
   where w.id = p_planned_workout_id
     and w.user_id = p_user_id
     and w.program_id = v_program
     and w.discarded_at is null
   for update;
  if not found then
    raise exception using errcode = '42501', message = 'planned workout not found';
  end if;

  if p_workout_patch is null or jsonb_typeof(p_workout_patch) <> 'object' then
    raise exception using errcode = '22023', message = 'workout patch must be a JSON object';
  end if;
  for v_key in select jsonb_object_keys(p_workout_patch)
  loop
    if v_key not in ('label', 'notes', 'scheduled_date') then
      raise exception using errcode = '22023', message = format('field %s cannot be edited here', v_key);
    end if;
  end loop;

  if p_rows is not null and jsonb_typeof(p_rows) <> 'array' then
    raise exception using errcode = '22023', message = 'prescriptions must be a JSON array';
  end if;

  if p_rows is not null then
    delete from public.prescriptions
     where user_id = p_user_id
       and planned_workout_id = p_planned_workout_id;

    insert into public.prescriptions (
      user_id, planned_workout_id, exercise_id, position, sets,
      reps_min, reps_max, load_kg, load_pct_tm, rest_seconds, notes,
      set_type, superset_group, section, tracking, load_entry,
      entered_load, entered_unit, role
    )
    select p_user_id, p_planned_workout_id, x.exercise_id, x.position, x.sets,
           x.reps_min, x.reps_max, x.load_kg, x.load_pct_tm, x.rest_seconds,
           x.notes, x.set_type, x.superset_group, x.section, x.tracking,
           x.load_entry, x.entered_load, x.entered_unit, x.role
      from jsonb_to_recordset(p_rows) as x(
        exercise_id text,
        position integer,
        sets integer,
        reps_min integer,
        reps_max integer,
        load_kg numeric,
        load_pct_tm numeric,
        rest_seconds integer,
        notes text,
        set_type public.set_type,
        superset_group smallint,
        section text,
        tracking public.tracking_mode,
        load_entry public.load_entry_mode,
        entered_load numeric,
        entered_unit public.load_unit,
        role text
      );
  end if;

  if p_workout_patch ? 'label' or p_workout_patch ? 'notes' or p_workout_patch ? 'scheduled_date' then
    update public.planned_workouts set
      label = case when p_workout_patch ? 'label' then p_workout_patch ->> 'label' else label end,
      notes = case when p_workout_patch ? 'notes' then p_workout_patch ->> 'notes' else notes end,
      scheduled_date = case when p_workout_patch ? 'scheduled_date'
        then (p_workout_patch ->> 'scheduled_date')::date else scheduled_date end
     where id = p_planned_workout_id
       and user_id = p_user_id;
  end if;

  -- What the decision was taken on, so the caller reports the state the edit
  -- actually landed in rather than the one it looked up earlier.
  return jsonb_build_object(
    'planned_workout_id', p_planned_workout_id,
    'program_id', v_program,
    'confirmed', v_confirmed_at is not null
  );
end
$$;

revoke all on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb, boolean) from public, anon;
grant execute on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb, boolean) to authenticated, service_role;

comment on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb, boolean) is
  'MCP update_planned_workout: replace one day''s prescriptions and patch label/notes/date in one transaction. '
  'Locks the program (FOR SHARE) then the day; refuses a confirmed program unless p_confirm_change is true '
  '(ST-191). Returns {planned_workout_id, program_id, confirmed} as seen under the lock.';

-- PWA day creation, duplicate, save-as-template, apply-template (from
-- 20261207040000). Changed in one way: the service-role branch (a caller
-- acting on the user's behalf, which this function gives no way to carry a
-- confirm decision) may not create a confirmed program or add a day to one.
-- On the user's behalf, days are added by repeat_planned_workout_atomic and
-- write_program_atomic, which take confirm_change. No caller uses the
-- service-role branch today; this closes the door rather than leave it.
create or replace function public.create_planned_workout_atomic(
  p_user_id uuid,
  p_operation_id uuid,
  p_program_id uuid,
  p_create_confirmed_program boolean,
  p_workout jsonb,
  p_prescriptions jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_owner uuid;
  v_program_id uuid;
  v_workout_id uuid := p_operation_id;
  v_day_index integer;
  v_fingerprint text;
  v_receipt public.plan_creation_receipts%rowtype;
  v_result jsonb;
  v_created_program boolean := false;
  v_on_behalf boolean := false;
  v_confirmed_at timestamptz;
begin
  if auth.uid() is not null then
    if p_user_id is distinct from auth.uid() then
      raise exception using errcode = '42501', message = 'planned workout owner does not match the signed-in user';
    end if;
    v_owner := auth.uid();
  elsif current_user = 'service_role' and p_user_id is not null then
    v_owner := p_user_id;
    v_on_behalf := true;
  else
    raise exception using errcode = '42501', message = 'a signed-in owner is required';
  end if;

  if p_operation_id is null or p_workout is null or jsonb_typeof(p_workout) is distinct from 'object'
     or p_prescriptions is null or jsonb_typeof(p_prescriptions) is distinct from 'array'
     or p_create_confirmed_program is null then
    raise exception using errcode = '22023', message = 'invalid planned workout creation payload';
  end if;
  if p_program_id is null and not p_create_confirmed_program then
    raise exception using errcode = '22023', message = 'a program is required';
  end if;
  if p_program_id is not null and p_create_confirmed_program then
    raise exception using errcode = '22023', message = 'cannot create a confirmed program when a target program is supplied';
  end if;
  if v_on_behalf and p_create_confirmed_program then
    raise exception using errcode = '22023',
      message = 'only the owner can add a day to their confirmed plan here',
      hint = 'On the user''s behalf, add days with repeat_planned_workout or upsert_program, which carry confirm_change.';
  end if;

  -- Serialize concurrent retries of the same operation before checking its
  -- receipt. A same-program request cannot rely on the parent lock here,
  -- because both callers would otherwise pass the empty-receipt check first.
  perform pg_advisory_xact_lock(hashtextextended(
    'plan-create-op:' || v_owner::text || ':' || p_operation_id::text, 0
  ));

  v_fingerprint := md5(jsonb_build_object(
    'program_id', p_program_id,
    'create_confirmed_program', p_create_confirmed_program,
    'workout', p_workout,
    'prescriptions', p_prescriptions
  )::text);

  select * into v_receipt from public.plan_creation_receipts r
   where r.user_id = v_owner and r.operation_id = p_operation_id;
  if found then
    if v_receipt.operation_kind <> 'pwa_day' or v_receipt.request_fingerprint is distinct from v_fingerprint then
      raise exception using errcode = '22023', message = 'plan operation id was already used for a different request';
    end if;
    return v_receipt.result || jsonb_build_object('replayed', true);
  end if;

  if p_program_id is null then
    -- Serialize default-plan selection so two first-day requests cannot leave
    -- two confirmed empty parents behind.
    perform pg_advisory_xact_lock(hashtextextended('pwa-confirmed-plan:' || v_owner::text, 0));
    select p.id into v_program_id
      from public.programs p
     where p.user_id = v_owner
       and p.confirmed_at is not null
       and p.discarded_at is null
     order by p.created_at desc, p.id
     limit 1
     for update;
    if not found then
      insert into public.programs (user_id, name, source_note, confirmed_at)
      values (v_owner, 'My plan', 'Created in the app', now())
      returning id into v_program_id;
      v_created_program := true;
    end if;
  else
    select p.id, p.confirmed_at into v_program_id, v_confirmed_at
      from public.programs p
     where p.id = p_program_id
       and p.user_id = v_owner
       and p.discarded_at is null
     for update;
    if not found then
      raise exception using errcode = '42501', message = 'program not found';
    end if;
    -- Read under the program lock, so a confirm that commits first is seen.
    if v_on_behalf and v_confirmed_at is not null then
      raise exception using errcode = '22023',
        message = 'confirmed program requires confirm_change',
        hint = 'On the user''s behalf, add days with repeat_planned_workout or upsert_program, which carry confirm_change.';
    end if;
  end if;

  select coalesce(max(w.day_index) + 1, 0) into v_day_index
    from public.planned_workouts w
   where w.user_id = v_owner and w.program_id = v_program_id;

  insert into public.planned_workouts (
    id, user_id, program_id, day_index, label, notes, plan_note,
    scheduled_date, is_template, creation_operation_id,
    creation_ordinal, creation_fingerprint
  ) values (
    v_workout_id, v_owner, v_program_id, v_day_index,
    nullif(p_workout ->> 'label', ''),
    p_workout ->> 'notes',
    p_workout ->> 'plan_note',
    nullif(p_workout ->> 'scheduled_date', '')::date,
    coalesce((p_workout ->> 'is_template')::boolean, false),
    p_operation_id, 0, v_fingerprint
  );

  insert into public.prescriptions (
    id, user_id, planned_workout_id, exercise_id, position, sets,
    reps_min, reps_max, load_kg, load_pct_tm, rest_seconds, notes,
    set_type, section, tracking, superset_group, load_entry,
    entered_load, entered_unit, role
  )
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
         r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
         r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
         coalesce(r.set_type, 'working'::public.set_type), r.section,
         coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
         r.load_entry, r.entered_load, r.entered_unit, r.role
    from jsonb_populate_recordset(null::public.prescriptions, p_prescriptions) as r
   order by r.position;

  v_result := jsonb_build_object(
    'planned_workout_id', v_workout_id,
    'program_id', v_program_id,
    'day_index', v_day_index,
    'created_program', v_created_program,
    'replayed', false
  );
  insert into public.plan_creation_receipts (user_id, operation_id, operation_kind, request_fingerprint, result)
  values (v_owner, p_operation_id, 'pwa_day', v_fingerprint, v_result);
  return v_result;
end;
$$;

-- CREATE OR REPLACE keeps the owner and grants; restated so this file says
-- who may call what.
revoke all on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to authenticated, service_role;
