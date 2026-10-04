-- Persist the input receipt on each newly-created day. It survives later edits
-- to the plan, so replay after an ambiguous response can prove the original
-- request without comparing against mutable prescriptions.
alter table public.planned_workouts
  add column creation_operation_id uuid,
  add column creation_ordinal integer,
  add column creation_fingerprint text;

alter table public.planned_workouts
  add constraint planned_workouts_creation_receipt_shape check (
    (creation_operation_id is null and creation_ordinal is null and creation_fingerprint is null)
    or
    (creation_operation_id is not null and creation_ordinal is not null and creation_ordinal >= 0 and creation_fingerprint is not null and creation_fingerprint ~ '^[0-9a-f]{32}$')
  );

create unique index planned_workouts_creation_receipt_unique
  on public.planned_workouts (user_id, creation_operation_id, creation_ordinal)
  where creation_operation_id is not null;

-- Operation receipts outlive a mutable/deletable template or planned day.
-- They are append-only from clients: no UPDATE/DELETE privilege or policy.
create table public.plan_creation_receipts (
  user_id uuid not null references auth.users(id) on delete cascade,
  operation_id uuid not null,
  operation_kind text not null check (operation_kind in ('pwa_day', 'mcp_program', 'mcp_repeat')),
  request_fingerprint text not null check (request_fingerprint ~ '^[0-9a-f]{32}$'),
  result jsonb not null check (jsonb_typeof(result) = 'object'),
  created_at timestamptz not null default now(),
  primary key (user_id, operation_id)
);
alter table public.plan_creation_receipts enable row level security;
create policy plan_creation_receipts_select_own on public.plan_creation_receipts
  for select to authenticated using (user_id = auth.uid());
create policy plan_creation_receipts_insert_own on public.plan_creation_receipts
  for insert to authenticated with check (user_id = auth.uid());
revoke all on public.plan_creation_receipts from public, anon, authenticated, service_role;
grant select, insert on public.plan_creation_receipts to authenticated, service_role;

create or replace function public.guard_plan_creation_receipt_columns()
returns trigger language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if old.creation_operation_id is not null and (
    new.creation_operation_id is distinct from old.creation_operation_id or
    new.creation_ordinal is distinct from old.creation_ordinal or
    new.creation_fingerprint is distinct from old.creation_fingerprint
  ) then
    raise exception using errcode = '23514', message = 'planned workout creation receipt is immutable';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_plan_creation_receipt_columns() from public, anon, authenticated, service_role;
create trigger planned_workouts_creation_receipt_immutable
  before update on public.planned_workouts
  for each row execute function public.guard_plan_creation_receipt_columns();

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
begin
  if auth.uid() is not null then
    if p_user_id is distinct from auth.uid() then
      raise exception using errcode = '42501', message = 'planned workout owner does not match the signed-in user';
    end if;
    v_owner := auth.uid();
  elsif current_user = 'service_role' and p_user_id is not null then
    v_owner := p_user_id;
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
    select p.id into v_program_id
      from public.programs p
     where p.id = p_program_id
       and p.user_id = v_owner
       and p.discarded_at is null
     for update;
    if not found then
      raise exception using errcode = '42501', message = 'program not found';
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
    entered_load, entered_unit
  )
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
         r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
         r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
         coalesce(r.set_type, 'working'::public.set_type), r.section,
         coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
         r.load_entry, r.entered_load, r.entered_unit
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

revoke all on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to authenticated, service_role;

-- The MCP parser writes either a complete new program or all days appended to
-- a phase's existing program. The caller prepares validated prescription rows;
-- this function owns parent selection, day-index allocation and the complete
-- transaction so a partial parse can never survive.
create or replace function public.write_program_atomic(
  p_user_id uuid,
  p_operation_id uuid,
  p_phase_id uuid,
  p_confirm_change boolean,
  p_program jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_owner uuid;
  v_program_id uuid;
  v_name text;
  v_phase_name text;
  v_phase_confirmed boolean := false;
  v_phase_filed_count integer := 0;
  v_target_confirmed boolean := false;
  v_append boolean := false;
  v_base integer := 0;
  v_index integer;
  v_ordinal integer := 0;
  v_created_program boolean := false;
  v_confirmed_matches integer := 0;
  v_replaced integer := 0;
  v_fingerprint text;
  v_receipt public.plan_creation_receipts%rowtype;
  v_result jsonb;
  v_ids jsonb := '[]'::jsonb;
  v_workout jsonb;
  v_rx jsonb;
  v_workout_id uuid;
  v_program public.programs%rowtype;
  v_phase_record record;
begin
  if auth.uid() is not null then
    if p_user_id is distinct from auth.uid() then
      raise exception using errcode = '42501', message = 'program owner does not match the signed-in user';
    end if;
    v_owner := auth.uid();
  elsif current_user = 'service_role' and p_user_id is not null then
    v_owner := p_user_id;
  else
    raise exception using errcode = '42501', message = 'a signed-in owner is required';
  end if;
  if p_operation_id is null or p_program is null or jsonb_typeof(p_program) is distinct from 'object'
     or jsonb_typeof(p_program -> 'workouts') is distinct from 'array'
     or p_confirm_change is null then
    raise exception using errcode = '22023', message = 'invalid program creation payload';
  end if;
  if jsonb_array_length(p_program -> 'workouts') = 0 then
    raise exception using errcode = '22023', message = 'program must contain at least one day';
  end if;
  v_name := p_program ->> 'name';
  if v_name is null or length(v_name) = 0 then
    raise exception using errcode = '22023', message = 'program name is required';
  end if;

  -- An operation retry serializes before looking for its durable day receipts.
  perform pg_advisory_xact_lock(hashtextextended(
    'mcp-program-op:' || v_owner::text || ':' || p_operation_id::text, 0
  ));
  v_fingerprint := md5(jsonb_build_object(
    'phase_id', p_phase_id,
    'confirm_change', p_confirm_change,
    'program', coalesce(p_program -> 'request', p_program)
  )::text);
  select * into v_receipt from public.plan_creation_receipts r
   where r.user_id = v_owner and r.operation_id = p_operation_id;
  if found then
    if v_receipt.operation_kind <> 'mcp_program'
       or v_receipt.request_fingerprint is distinct from v_fingerprint then
      raise exception using errcode = '22023', message = 'program operation id was already used for a different request';
    end if;
    return v_receipt.result || jsonb_build_object('replayed', true);
  end if;

  if p_phase_id is not null then
    perform pg_advisory_xact_lock(hashtextextended(
      'mcp-program-phase:' || v_owner::text || ':' || p_phase_id::text, 0
    ));
    select pp.id, pp.name, tp.confirmed_at, tp.superseded_at
      into v_phase_record
      from public.plan_phases pp
      join public.training_plans tp on tp.id = pp.plan_id
     where pp.id = p_phase_id and pp.user_id = v_owner and tp.user_id = v_owner
     for update of pp, tp;
    if not found then raise exception using errcode = '42501', message = 'plan phase not found'; end if;
    if v_phase_record.superseded_at is not null then
      raise exception using errcode = '22023', message = 'cannot add days to a superseded plan phase';
    end if;
    v_phase_name := v_phase_record.name;
    v_phase_confirmed := v_phase_record.confirmed_at is not null;
    select count(*) into v_phase_filed_count from public.programs p
     where p.user_id = v_owner and p.phase_id = p_phase_id and p.discarded_at is null;
    select p.id into v_program_id
      from public.programs p
     where p.user_id = v_owner and p.phase_id = p_phase_id and p.discarded_at is null
     order by p.created_at desc, p.id
     limit 1
     for update;
    if found then
      v_append := true;
      select p.confirmed_at is not null into v_target_confirmed from public.programs p where p.id = v_program_id;
      if v_target_confirmed and not p_confirm_change then
        raise exception using errcode = '22023', message = 'confirmed phase program requires confirm_change';
      end if;
    end if;
  end if;

  if not v_append then
    -- This lock is also the ordering point for same-name replacement. Name
    -- equality is deliberately not used to absorb a confirmed program.
    perform pg_advisory_xact_lock(hashtextextended(
      'mcp-program-name:' || v_owner::text || ':' || lower(v_name), 0
    ));
    select count(*) filter (where p.confirmed_at is not null),
           count(*) filter (where p.confirmed_at is null)
      into v_confirmed_matches, v_replaced
      from public.programs p
     where p.user_id = v_owner and p.name = v_name and p.discarded_at is null;
    perform 1 from public.programs p
     where p.user_id = v_owner and p.name = v_name and p.discarded_at is null
     order by p.id for update;
    insert into public.programs (user_id, name, source_note, confirmed_at, phase_id)
    values (v_owner, v_name, p_program ->> 'source_note', null, p_phase_id)
    returning id into v_program_id;
    v_created_program := true;
  else
    perform 1 from public.programs p where p.id = v_program_id and p.user_id = v_owner for update;
    select coalesce(max(w.day_index) + 1, 0) into v_base
      from public.planned_workouts w
     where w.user_id = v_owner and w.program_id = v_program_id;
  end if;

  for v_workout in select value from jsonb_array_elements(p_program -> 'workouts') loop
    v_index := v_base + (v_workout ->> 'day_index')::integer;
    if exists (
      select 1 from public.planned_workouts w
       where w.user_id = v_owner and w.program_id = v_program_id and w.day_index = v_index
    ) then raise exception using errcode = '23505', message = 'duplicate day_index in atomic program write'; end if;
    v_workout_id := gen_random_uuid();
    insert into public.planned_workouts (
      id, user_id, program_id, day_index, label, notes, scheduled_date,
      creation_operation_id, creation_ordinal, creation_fingerprint
    ) values (
      v_workout_id, v_owner, v_program_id, v_index,
      v_workout ->> 'label', v_workout ->> 'notes',
      nullif(v_workout ->> 'scheduled_date', '')::date,
      p_operation_id, v_ordinal, v_fingerprint
    );
    v_rx := v_workout -> 'prescriptions';
    insert into public.prescriptions (
      id, user_id, planned_workout_id, exercise_id, position, sets,
      reps_min, reps_max, load_kg, load_pct_tm, rest_seconds, notes,
      set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit
    )
    select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
           r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
           r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
           coalesce(r.set_type, 'working'::public.set_type), r.section,
           coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
           r.load_entry, r.entered_load, r.entered_unit
      from jsonb_populate_recordset(null::public.prescriptions, coalesce(v_rx, '[]'::jsonb)) as r
     order by r.position;
    v_ids := v_ids || jsonb_build_array(jsonb_build_object(
      'given', v_workout ->> 'day_index', 'written', v_index, 'planned_workout_id', v_workout_id
    ));
    v_ordinal := v_ordinal + 1;
  end loop;

  if not v_append then
    update public.programs p set discarded_at = now()
     where p.user_id = v_owner and p.name = v_name and p.discarded_at is null
       and p.id <> v_program_id and p.confirmed_at is null;
  end if;
  select * into v_program from public.programs p where p.id = v_program_id and p.user_id = v_owner;
  v_result := jsonb_build_object(
    'program_id', v_program_id,
    'name', v_program.name,
    'confirmed', v_program.confirmed_at is not null,
    'added_to_existing', v_append,
    'phase_id', p_phase_id,
    'phase_name', v_phase_name,
    'phase_confirmed', v_phase_confirmed,
    'phase_filed_count', v_phase_filed_count,
    'workouts', v_ordinal,
    'day_index_map', v_ids,
    'replayed', false,
    'created_program', v_created_program,
    'replaced_unconfirmed', case when v_append then 0 else v_replaced end,
    'confirmed_same_name', case when v_append then 0 else v_confirmed_matches end
  );
  insert into public.plan_creation_receipts (user_id, operation_id, operation_kind, request_fingerprint, result)
  values (v_owner, p_operation_id, 'mcp_program', v_fingerprint, v_result);
  return v_result;
end;
$$;

revoke all on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) from public, anon, authenticated;
grant execute on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) to service_role;

-- A caller-supplied MCP operation id can be checked before source preflight.
-- This matters when a committed repeat lost its response and the source day
-- was subsequently removed. Fingerprints compare the stable user request,
-- not materialized history or transformed prescription rows.
create or replace function public.lookup_plan_creation_receipt(
  p_user_id uuid,
  p_operation_id uuid,
  p_operation_kind text,
  p_request jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_owner uuid;
  v_receipt public.plan_creation_receipts%rowtype;
  v_fingerprint text;
begin
  if current_user <> 'service_role' or p_user_id is null then
    raise exception using errcode = '42501', message = 'service role is required';
  end if;
  if p_operation_id is null or p_operation_kind is null or p_operation_kind not in ('mcp_repeat')
     or p_request is null or jsonb_typeof(p_request) is distinct from 'object'
     or jsonb_typeof(p_request -> 'planned_workout_id') is distinct from 'string'
     or jsonb_typeof(p_request -> 'scheduled_date') is distinct from 'string'
     or jsonb_typeof(p_request -> 'confirm_change') is distinct from 'boolean' then
    raise exception using errcode = '22023', message = 'invalid receipt lookup request';
  end if;
  v_owner := p_user_id;
  v_fingerprint := md5(p_request::text);
  select * into v_receipt from public.plan_creation_receipts r
   where r.user_id = v_owner and r.operation_id = p_operation_id;
  if not found then return jsonb_build_object('found', false); end if;
  if v_receipt.operation_kind <> p_operation_kind
     or v_receipt.request_fingerprint is distinct from v_fingerprint then
    raise exception using errcode = '22023', message = 'operation id was already used for a different request';
  end if;
  return v_receipt.result || jsonb_build_object('found', true, 'replayed', true);
end;
$$;
revoke all on function public.lookup_plan_creation_receipt(uuid, uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.lookup_plan_creation_receipt(uuid, uuid, text, jsonb) to service_role;

create or replace function public.repeat_planned_workout_atomic(
  p_user_id uuid,
  p_operation_id uuid,
  p_source_workout_id uuid,
  p_program_id uuid,
  p_confirm_change boolean,
  p_workout jsonb,
  p_prescriptions jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_owner uuid;
  v_fingerprint text;
  v_receipt public.plan_creation_receipts%rowtype;
  v_day_index integer;
  v_program public.programs%rowtype;
  v_workout_id uuid;
  v_result jsonb;
begin
  if auth.uid() is not null then
    if p_user_id is distinct from auth.uid() then raise exception using errcode = '42501', message = 'workout owner mismatch'; end if;
    v_owner := auth.uid();
  elsif current_user = 'service_role' and p_user_id is not null then v_owner := p_user_id;
  else raise exception using errcode = '42501', message = 'a signed-in owner is required'; end if;
  if p_operation_id is null or p_source_workout_id is null or p_program_id is null
     or p_workout is null or jsonb_typeof(p_workout) is distinct from 'object'
     or p_prescriptions is null or jsonb_typeof(p_prescriptions) is distinct from 'array'
     or p_confirm_change is null
     or jsonb_typeof(p_workout -> 'request') is distinct from 'object'
     or (p_workout #>> '{request,planned_workout_id}')::uuid is distinct from p_source_workout_id
     or (p_workout #>> '{request,scheduled_date}') is distinct from (p_workout ->> 'scheduled_date')
     or (p_workout #>> '{request,confirm_change}')::boolean is distinct from p_confirm_change then
    raise exception using errcode = '22023', message = 'invalid repeated workout payload';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('mcp-repeat-op:' || v_owner::text || ':' || p_operation_id::text, 0));
  v_fingerprint := md5(coalesce(p_workout -> 'request', p_workout)::text);
  select * into v_receipt from public.plan_creation_receipts r
   where r.user_id = v_owner and r.operation_id = p_operation_id;
  if found then
    if v_receipt.operation_kind <> 'mcp_repeat' or v_receipt.request_fingerprint is distinct from v_fingerprint then
      raise exception using errcode = '22023', message = 'repeat operation id was already used for a different request';
    end if;
    return v_receipt.result || jsonb_build_object('replayed', true);
  end if;
  select * into v_program from public.programs p
   where p.id = p_program_id and p.user_id = v_owner and p.discarded_at is null for update;
  if not found then raise exception using errcode = '42501', message = 'program not found'; end if;
  if v_program.confirmed_at is not null and not p_confirm_change then
    raise exception using errcode = '22023', message = 'confirmed program requires confirm_change';
  end if;
  if not exists (select 1 from public.planned_workouts w where w.id = p_source_workout_id and w.program_id = p_program_id and w.user_id = v_owner and w.discarded_at is null and not w.is_template) then
    raise exception using errcode = '42501', message = 'source planned day not found';
  end if;
  select coalesce(max(w.day_index) + 1, 0) into v_day_index from public.planned_workouts w
   where w.user_id = v_owner and w.program_id = p_program_id;
  v_workout_id := p_operation_id;
  insert into public.planned_workouts (id, user_id, program_id, day_index, label, notes, scheduled_date,
    creation_operation_id, creation_ordinal, creation_fingerprint)
  values (v_workout_id, v_owner, p_program_id, v_day_index, p_workout ->> 'label', p_workout ->> 'notes',
    nullif(p_workout ->> 'scheduled_date', '')::date, p_operation_id, 0, v_fingerprint);
  insert into public.prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max,
    load_kg, load_pct_tm, rest_seconds, notes, set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit)
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id, r.exercise_id, r.position, r.sets,
    r.reps_min, r.reps_max, r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
    coalesce(r.set_type, 'working'::public.set_type), r.section,
    coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group, r.load_entry, r.entered_load, r.entered_unit
   from jsonb_populate_recordset(null::public.prescriptions, p_prescriptions) as r order by r.position;
  v_result := jsonb_build_object('planned_workout_id', v_workout_id, 'program_id', p_program_id,
    'day_index', v_day_index, 'confirmed', v_program.confirmed_at is not null,
    'tool_details', p_workout -> 'tool_details', 'replayed', false);
  insert into public.plan_creation_receipts (user_id, operation_id, operation_kind, request_fingerprint, result)
  values (v_owner, p_operation_id, 'mcp_repeat', v_fingerprint, v_result);
  return v_result;
end;
$$;

revoke all on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) to service_role;
