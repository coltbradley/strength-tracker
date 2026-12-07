-- ST-103 added scope: a prescription's ROLE in its day. Branch
-- feat/strength-roles-benchmarks. Spec:
-- docs/superpowers/specs/2026-12-06-adaptive-training-design.md sections 6, 7
-- and 11; real feedback asked to trim a session by exercise priority when the
-- lifter is short on time.
--
--   primary    the lift the day exists for. A trim never drops it.
--   accessory  supporting work.
--   prehab     tendon, joint or injury-prevention work.
--   optional   finishers and extras: the first thing to go.
--   NULL       unspecified. Every existing row, and anything the coach did not
--              label. NULL is "we were not told", never "optional": a trim
--              does not drop an unspecified entry on a guess.
--
-- Text with a CHECK rather than an enum: the RPCs below read prescriptions out
-- of JSON as text (jsonb_to_recordset), and an enum column would need a cast
-- in every one of them. The CHECK closes the vocabulary the same way.
--
-- Additive only. The column is nullable with no default, so the ALTER rewrites
-- nothing and no existing row changes meaning.
--
-- The four plan-writing functions name their insert columns explicitly, so a
-- new column is silently DROPPED by them until they name it too. Each is
-- re-created below from its only definition (20260924040112 and
-- 20261004120000), changed in exactly one way: `role` is added to the insert
-- column list and to the select. Nothing else in their bodies moved.

alter table public.prescriptions
  add column role text
  constraint prescriptions_role_check
  check (role in ('primary', 'accessory', 'prehab', 'optional'));

comment on column public.prescriptions.role is
  'The prescription''s role in its day: primary | accessory | prehab | '
  'optional; NULL = unspecified (never read as optional). Used by trim '
  'proposals (suggest_trim), which drop optional, then prehab, then accessory '
  'entries and never a primary one. Presentation and planning only: no '
  'derived metric reads it.';

-- v_resolved_prescriptions: the 20260924003054 definition with role appended
-- after the established columns, so existing projections keep their order.
create or replace view v_resolved_prescriptions with (security_invoker = true) as
select
  p.id, p.user_id, p.planned_workout_id, p.exercise_id, e.name as exercise_name,
  p.position, p.sets, p.reps_min, p.reps_max, p.rest_seconds, p.notes,
  p.load_kg, p.load_pct_tm, tm.value_kg as tm_kg,
  coalesce(p.load_kg, round(p.load_pct_tm / 100.0 * tm.value_kg, 1)) as resolved_load_kg,
  round(coalesce(p.load_kg, round(p.load_pct_tm / 100.0 * tm.value_kg, 1)) / 2.5) * 2.5 as plate_load_kg,
  p.superset_group,
  p.load_entry,
  p.set_type,
  p.section,
  p.tracking,
  p.entered_load,
  p.entered_unit,
  p.role
from prescriptions p
join exercises e on e.id = p.exercise_id
join planned_workouts w on w.id = p.planned_workout_id
join programs pr on pr.id = w.program_id
left join v_current_tm tm
  on tm.user_id = p.user_id and tm.exercise_id = p.exercise_id
where w.discarded_at is null
  and pr.discarded_at is null;

-- MCP update_planned_workout's whole-day replacement (from 20260924040112).
create or replace function public.replace_planned_workout_prescriptions(
  p_user_id uuid,
  p_planned_workout_id uuid,
  p_rows jsonb,
  p_workout_patch jsonb default '{}'::jsonb
) returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_uid uuid;
  v_key text;
  v_owner uuid;
begin
  if current_user <> 'service_role' then
    v_uid := auth.uid();
    if v_uid is distinct from p_user_id then
      raise exception using errcode = '42501', message = 'not authorized for this planned workout';
    end if;
  end if;

  select w.user_id into v_owner
    from public.planned_workouts w
   where w.id = p_planned_workout_id
     and w.user_id = p_user_id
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
end
$$;

-- PWA day creation, duplicate, save-as-template, apply-template (from 20261004120000).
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

-- MCP upsert_program (from 20261004120000).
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
      set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit, role
    )
    select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
           r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
           r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
           coalesce(r.set_type, 'working'::public.set_type), r.section,
           coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
           r.load_entry, r.entered_load, r.entered_unit, r.role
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

-- MCP repeat_planned_workout (from 20261004120000).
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
    load_kg, load_pct_tm, rest_seconds, notes, set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit, role)
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id, r.exercise_id, r.position, r.sets,
    r.reps_min, r.reps_max, r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
    coalesce(r.set_type, 'working'::public.set_type), r.section,
    coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group, r.load_entry, r.entered_load, r.entered_unit, r.role
   from jsonb_populate_recordset(null::public.prescriptions, p_prescriptions) as r order by r.position;
  v_result := jsonb_build_object('planned_workout_id', v_workout_id, 'program_id', p_program_id,
    'day_index', v_day_index, 'confirmed', v_program.confirmed_at is not null,
    'tool_details', p_workout -> 'tool_details', 'replayed', false);
  insert into public.plan_creation_receipts (user_id, operation_id, operation_kind, request_fingerprint, result)
  values (v_owner, p_operation_id, 'mcp_repeat', v_fingerprint, v_result);
  return v_result;
end;
$$;

-- CREATE OR REPLACE keeps each function's owner and grants; restated anyway so
-- this file alone says who may call what.
revoke all on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb) from public, anon;
grant execute on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb) to authenticated, service_role;
revoke all on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to authenticated, service_role;
revoke all on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) from public, anon, authenticated;
grant execute on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) to service_role;
revoke all on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) to service_role;
