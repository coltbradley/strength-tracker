-- #143: a prescription carries an optional target RPE, and the progression
-- table reads it. Branch feat/prescription-target-rpe. Decision:
-- docs/decisions.md 2026-12-09 "Owner decisions, taken as recommended"
-- (Target RPE) and 2026-12-09 "Prescriptions carry an optional target RPE
-- (#143)". Spec: docs/superpowers/specs/2026-12-07-training-picture-and-
-- coach-state.md section 5.3.
--
-- THE COLUMN. prescriptions.target_rpe is the coach's "@8": how hard the
-- working sets of this prescription are meant to feel, on sets.rpe's scale
-- (5 to 10 in half points, pwa/src/lib/rpe.ts), with the same type and the
-- same CHECK as sets.rpe (20260906010000), so the two compare like for like.
-- Nullable with no default. NULL is "no target was set", never "easy" and
-- never a gap: nothing requires it, nothing infers it (least of all from
-- prescriptions.notes, which stays the coach's cue as text), and every
-- existing row keeps NULL. The ALTER rewrites nothing.
--
-- WHO WRITES IT: only the plan functions that already write prescriptions,
-- each re-created below from pg_get_functiondef of the replayed chain and
-- changed in exactly one way, target_rpe added where the other columns are
-- named. Nothing else in their bodies moved:
--   replace_planned_workout_prescriptions  MCP update_planned_workout
--                                          (20261209070000)
--   write_program_atomic                   MCP upsert_program (20261209070000)
--   repeat_planned_workout_atomic          MCP repeat_planned_workout
--                                          (20261209070000)
--   create_planned_workout_atomic          the owner's new day, duplicate and
--                                          apply-template (20261209070000)
--   apply_plan_edit                        the owner's row patch: target_rpe
--                                          joins the patchable fields
--                                          (20260924010000)
-- The insert functions name their columns, so a new column is silently
-- dropped by them until they name it (20261207040000 said so for role). No
-- new PostgREST path: the owner's existing prescriptions policies are the
-- only direct route, as they were.
--
-- THE LOCK. The column is a prescriptions column like every other, so the
-- trigger that guards the table (prescriptions_serialize_plan_writes,
-- guard_prescription_plan_write) covers it with no change: once a session
-- points at a day, its targets are fixed with the rest of it. That is what
-- keeps a judgement honest: an exposure is compared with the target its sets
-- were logged against, and nobody can raise that target afterwards to unlock
-- an increase.
--
-- THE PROGRESSION TABLE. guardrail_lift_exposures reads each exposure's own
-- prescription's target: coalesce(prescriptions.target_rpe, p_target_rpe).
-- With a stored target the RPE rows of the table (spec 5.3) are reachable
-- from real data: progression.add when every rated set is BELOW target, hold
-- when the hardest is at target (the tie holds, TP-7), back-off counting a
-- set 1 RPE or more over. With none stored, the exposure carries exactly
-- what it carried before (the caller's scope target_rpe, or null, and then
-- the rep rows decide: double at reps_max, else hold). The pure functions
-- (gr_progression_exposure, gr_progression) already read target_rpe per
-- exposure, so they and their vectors are unchanged, and
-- guardrail_allowed_actions needs no change: it passes its scope target
-- through as before, and a stored target outranks it. The MCP check still
-- passes none, so the model can never name a target into an answer: only a
-- target written into the plan (behind the same confirm gates as its sets
-- and loads) and then trained, after which the lock fixes it, is compared.
--
-- SYNC. prescriptions is in my_plan. A nullable column with no default reads
-- as absent on every existing row, so incremental pulls already deliver it:
-- no re-pull (contract section 9).
--
-- Rules kept: security invoker throughout, no SECURITY DEFINER, nothing
-- derived is stored, grants restated exactly as the replayed chain leaves
-- them (none for anon).

-- 1. THE COLUMN -------------------------------------------------------------------

alter table public.prescriptions
  add column target_rpe numeric(3,1)
  constraint prescriptions_target_rpe_check
  check (
    target_rpe is null
    or (target_rpe between 5 and 10 and target_rpe * 2 = trunc(target_rpe * 2))
  );

comment on column public.prescriptions.target_rpe is
  'The coach''s target RPE for this prescription''s sets, 5 to 10 in half '
  'points (sets.rpe''s scale, pwa/src/lib/rpe.ts). NULL = no target set, '
  'never read as easy and never inferred from notes. Written only through the '
  'plan functions and locked with the day. The progression table '
  '(guardrail_lift_exposures) compares each exposure''s rated sets with it.';

-- 2. THE PLAN READ ----------------------------------------------------------------
--
-- v_resolved_prescriptions: pg_get_viewdef of the replayed chain (last
-- written by 20261207040000) with target_rpe appended after role, so every
-- existing projection keeps its order. get_program reads it from here.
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
  p.role,
  p.target_rpe
from prescriptions p
join exercises e on e.id = p.exercise_id
join planned_workouts w on w.id = p.planned_workout_id
join programs pr on pr.id = w.program_id
left join v_current_tm tm
  on tm.user_id = p.user_id and tm.exercise_id = p.exercise_id
where w.discarded_at is null
  and pr.discarded_at is null;

-- 3. THE PLAN WRITES --------------------------------------------------------------
--
-- Each from pg_get_functiondef of the replayed chain; the only change in each
-- is target_rpe, marked "#143".

-- 3a. apply_plan_edit (20260924010000): the owner's row patch. target_rpe joins
-- the patchable fields and the UPDATE, so the native plan editor can set it
-- through the function that holds the day's lock. The PWA editor does not send
-- it (frozen to fixes); a row it patches keeps its target.
create or replace function public.apply_plan_edit(p_planned_workout_id uuid, p_target_id uuid, p_patch jsonb, p_section_ids uuid[], p_section text, p_apply_section boolean, p_ordered_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_patch public.prescriptions%rowtype;
  v_key text;
  v_count integer;
  v_park integer;
begin
  if v_uid is null then
    raise exception using errcode = '42501', message = 'authentication required';
  end if;

  -- A row lock serializes simultaneous edits to this day's plan. It does not
  -- claim to coordinate with sessions started on another device.
  perform 1
    from planned_workouts w
   where w.id = p_planned_workout_id
     and w.user_id = v_uid
     and w.discarded_at is null
   for update;
  if not found then
    raise exception using errcode = '42501', message = 'planned workout not found';
  end if;

  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception using errcode = '22023', message = 'patch must be a JSON object';
  end if;
  if p_section_ids is null or p_ordered_ids is null then
    raise exception using errcode = '22023', message = 'section and order arrays are required';
  end if;
  if p_apply_section and (p_section is not null and length(trim(p_section)) = 0) then
    raise exception using errcode = '22023', message = 'section must be null or non-empty';
  end if;

  -- Keep the browser caller to prescription fields it already edits. In
  -- particular, identity, ownership, parent day, and position are not patchable.
  for v_key in select jsonb_object_keys(p_patch)
  loop
    if v_key not in (
      'sets', 'reps_min', 'reps_max', 'load_kg', 'load_pct_tm',
      'rest_seconds', 'superset_group', 'load_entry', 'entered_load',
      'entered_unit', 'tracking', 'set_type', 'notes', 'target_rpe'  -- #143
    ) then
      raise exception using errcode = '22023', message = format('field %s cannot be edited here', v_key);
    end if;
  end loop;

  select count(*) into v_count
    from prescriptions p
   where p.planned_workout_id = p_planned_workout_id
     and p.user_id = v_uid;

  if cardinality(p_ordered_ids) <> v_count
     or (select count(distinct id) from unnest(p_ordered_ids) as ids(id)) <> v_count
     or exists (
       select 1
         from unnest(p_ordered_ids) as ids(id)
         left join prescriptions p
           on p.id = ids.id
          and p.planned_workout_id = p_planned_workout_id
          and p.user_id = v_uid
        where p.id is null
     ) then
    raise exception using errcode = '22023', message = 'order must contain every prescription in this day exactly once';
  end if;

  if exists (
    select 1
      from unnest(p_section_ids) as ids(id)
      left join prescriptions p
        on p.id = ids.id
       and p.planned_workout_id = p_planned_workout_id
       and p.user_id = v_uid
     where p.id is null
  ) or (select count(distinct id) from unnest(p_section_ids) as ids(id)) <> cardinality(p_section_ids) then
    raise exception using errcode = '22023', message = 'section rows must belong to this day exactly once';
  end if;

  if p_target_id is null then
    if p_patch <> '{}'::jsonb then
      raise exception using errcode = '22023', message = 'a patch requires a target prescription';
    end if;
  else
    select * into v_patch
      from prescriptions p
     where p.id = p_target_id
       and p.planned_workout_id = p_planned_workout_id
       and p.user_id = v_uid
     for update;
    if not found then
      raise exception using errcode = '42501', message = 'prescription not found';
    end if;

    v_patch := jsonb_populate_record(v_patch, p_patch);
    update prescriptions p set
      sets = case when p_patch ? 'sets' then v_patch.sets else p.sets end,
      reps_min = case when p_patch ? 'reps_min' then v_patch.reps_min else p.reps_min end,
      reps_max = case when p_patch ? 'reps_max' then v_patch.reps_max else p.reps_max end,
      load_kg = case when p_patch ? 'load_kg' then v_patch.load_kg else p.load_kg end,
      load_pct_tm = case when p_patch ? 'load_pct_tm' then v_patch.load_pct_tm else p.load_pct_tm end,
      rest_seconds = case when p_patch ? 'rest_seconds' then v_patch.rest_seconds else p.rest_seconds end,
      superset_group = case when p_patch ? 'superset_group' then v_patch.superset_group else p.superset_group end,
      load_entry = case when p_patch ? 'load_entry' then v_patch.load_entry else p.load_entry end,
      entered_load = case when p_patch ? 'entered_load' then v_patch.entered_load else p.entered_load end,
      entered_unit = case when p_patch ? 'entered_unit' then v_patch.entered_unit else p.entered_unit end,
      tracking = case when p_patch ? 'tracking' then v_patch.tracking else p.tracking end,
      set_type = case when p_patch ? 'set_type' then v_patch.set_type else p.set_type end,
      notes = case when p_patch ? 'notes' then v_patch.notes else p.notes end,
      target_rpe = case when p_patch ? 'target_rpe' then v_patch.target_rpe else p.target_rpe end  -- #143
    where p.id = p_target_id
      and p.planned_workout_id = p_planned_workout_id
      and p.user_id = v_uid;
  end if;

  if p_apply_section and cardinality(p_section_ids) > 0 then
    update prescriptions p
       set section = p_section
     where p.id = any(p_section_ids)
       and p.planned_workout_id = p_planned_workout_id
       and p.user_id = v_uid;
  end if;

  if v_count > 0 and exists (
    select 1
      from unnest(p_ordered_ids) with ordinality as wanted(id, ord)
      join prescriptions p on p.id = wanted.id
     where p.position <> wanted.ord - 1
  ) then
    select coalesce(max(position), -1) + v_count + 1 into v_park
      from prescriptions
     where planned_workout_id = p_planned_workout_id
       and user_id = v_uid;

    -- Positions are unique per day, so park the full ordered set before
    -- assigning its final contiguous positions. Both passes are one transaction.
    update prescriptions p
       set position = v_park + wanted.ord - 1
      from unnest(p_ordered_ids) with ordinality as wanted(id, ord)
     where p.id = wanted.id
       and p.planned_workout_id = p_planned_workout_id
       and p.user_id = v_uid;

    update prescriptions p
       set position = wanted.ord - 1
      from unnest(p_ordered_ids) with ordinality as wanted(id, ord)
     where p.id = wanted.id
       and p.planned_workout_id = p_planned_workout_id
       and p.user_id = v_uid;
  end if;
end
$function$;

-- 3b. create_planned_workout_atomic (20261209070000): a new day, a duplicate,
-- an applied template.
create or replace function public.create_planned_workout_atomic(p_user_id uuid, p_operation_id uuid, p_program_id uuid, p_create_confirmed_program boolean, p_workout jsonb, p_prescriptions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    -- #111: a day added to a chosen program changes what a confirm would
    -- activate. On the user's behalf that program is a draft (checked above);
    -- the owner's own add bumps too, under the FOR UPDATE it already holds,
    -- so the function keeps one rule. A program this call created starts at
    -- 0, and the default plan picked above is confirmed, so neither needs it.
    update public.programs p set revision = p.revision + 1 where p.id = v_program_id;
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
    entered_load, entered_unit, role, target_rpe  -- #143
  )
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
         r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
         r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
         coalesce(r.set_type, 'working'::public.set_type), r.section,
         coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
         r.load_entry, r.entered_load, r.entered_unit, r.role, r.target_rpe  -- #143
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
$function$;

-- 3c. repeat_planned_workout_atomic (20261209070000): MCP repeat_planned_workout.
create or replace function public.repeat_planned_workout_atomic(p_user_id uuid, p_operation_id uuid, p_source_workout_id uuid, p_program_id uuid, p_confirm_change boolean, p_workout jsonb, p_prescriptions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
  -- #111: a day added to the program changes what a confirm would activate.
  update public.programs p set revision = p.revision + 1 where p.id = p_program_id;
  select coalesce(max(w.day_index) + 1, 0) into v_day_index from public.planned_workouts w
   where w.user_id = v_owner and w.program_id = p_program_id;
  v_workout_id := p_operation_id;
  insert into public.planned_workouts (id, user_id, program_id, day_index, label, notes, scheduled_date,
    creation_operation_id, creation_ordinal, creation_fingerprint)
  values (v_workout_id, v_owner, p_program_id, v_day_index, p_workout ->> 'label', p_workout ->> 'notes',
    nullif(p_workout ->> 'scheduled_date', '')::date, p_operation_id, 0, v_fingerprint);
  insert into public.prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max,
    load_kg, load_pct_tm, rest_seconds, notes, set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit, role,
    target_rpe)  -- #143
  select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id, r.exercise_id, r.position, r.sets,
    r.reps_min, r.reps_max, r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
    coalesce(r.set_type, 'working'::public.set_type), r.section,
    coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group, r.load_entry, r.entered_load, r.entered_unit, r.role,
    r.target_rpe  -- #143
   from jsonb_populate_recordset(null::public.prescriptions, p_prescriptions) as r order by r.position;
  v_result := jsonb_build_object('planned_workout_id', v_workout_id, 'program_id', p_program_id,
    'day_index', v_day_index, 'confirmed', v_program.confirmed_at is not null,
    'tool_details', p_workout -> 'tool_details', 'replayed', false);
  insert into public.plan_creation_receipts (user_id, operation_id, operation_kind, request_fingerprint, result)
  values (v_owner, p_operation_id, 'mcp_repeat', v_fingerprint, v_result);
  return v_result;
end;
$function$;

-- 3d. replace_planned_workout_prescriptions (20261209070000): MCP
-- update_planned_workout's whole-day replacement. The JSON row type gains
-- target_rpe numeric; the column's own type and CHECK decide what lands.
create or replace function public.replace_planned_workout_prescriptions(p_user_id uuid, p_planned_workout_id uuid, p_rows jsonb, p_workout_patch jsonb DEFAULT '{}'::jsonb, p_confirm_change boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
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

  -- Parent first. #111: the lock is the revision bump itself (FOR NO KEY
  -- UPDATE), where ST-191 took FOR SHARE. It waits for an in-flight confirm or
  -- discard, then re-reads the committed row, so the decision below is taken
  -- on the program as it will be when this edit commits; and a confirm that
  -- arrives while this edit is open waits for it and then finds the revision
  -- it compares has moved. A refusal below rolls the bump back with the rest.
  update public.programs p
     set revision = p.revision + 1
   where p.id = v_program
     and p.user_id = p_user_id
     and p.discarded_at is null
  returning p.confirmed_at into v_confirmed_at;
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
      entered_load, entered_unit, role, target_rpe  -- #143
    )
    select p_user_id, p_planned_workout_id, x.exercise_id, x.position, x.sets,
           x.reps_min, x.reps_max, x.load_kg, x.load_pct_tm, x.rest_seconds,
           x.notes, x.set_type, x.superset_group, x.section, x.tracking,
           x.load_entry, x.entered_load, x.entered_unit, x.role, x.target_rpe  -- #143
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
        role text,
        target_rpe numeric  -- #143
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
$function$;

-- 3e. write_program_atomic (20261209070000): MCP upsert_program.
create or replace function public.write_program_atomic(p_user_id uuid, p_operation_id uuid, p_phase_id uuid, p_confirm_change boolean, p_program jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    insert into public.programs (user_id, name, source_note, confirmed_at, phase_id, guardrail_review)
    values (v_owner, v_name, p_program ->> 'source_note', null, p_phase_id, p_program -> 'guardrail_review')
    returning id into v_program_id;
    v_created_program := true;
  else
    perform 1 from public.programs p where p.id = v_program_id and p.user_id = v_owner for update;
    -- Days appended to an existing program add to what the athlete is shown.
    -- #111: and to what a confirm would activate, so the append bumps the
    -- revision whether or not it brings a review (merging a null review
    -- leaves the stored one as it is).
    update public.programs p
       set guardrail_review = public.merge_guardrail_review(p.guardrail_review, p_program -> 'guardrail_review'),
           revision = p.revision + 1
     where p.id = v_program_id and p.user_id = v_owner;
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
      set_type, section, tracking, superset_group, load_entry, entered_load, entered_unit, role,
      target_rpe  -- #143
    )
    select coalesce(r.id, gen_random_uuid()), v_owner, v_workout_id,
           r.exercise_id, r.position, r.sets, r.reps_min, r.reps_max,
           r.load_kg, r.load_pct_tm, r.rest_seconds, r.notes,
           coalesce(r.set_type, 'working'::public.set_type), r.section,
           coalesce(r.tracking, 'reps'::public.tracking_mode), r.superset_group,
           r.load_entry, r.entered_load, r.entered_unit, r.role,
           r.target_rpe  -- #143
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
$function$;

-- 4. THE PROGRESSION TABLE'S EXPOSURES --------------------------------------------
--
-- guardrail_lift_exposures (20261208200000): each exposure carries its own
-- prescription's target_rpe, else the caller's p_target_rpe (what every
-- exposure carried before), else null. The heaviest prescription of a session
-- is still the one chosen (by load, position, id); its target comes with it.
create or replace function public.guardrail_lift_exposures(p_user uuid, p_exercise_id text, p_limit integer, p_target_rpe numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_out jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  with px as (
    select s.session_id, s.prescription_id,
           min(s.performed_at) as performed_at,
           min(s.load_kg) as load_kg
      from v_live_sets s
      join sessions ss on ss.id = s.session_id and ss.user_id = p_user
     where s.user_id = p_user
       and s.exercise_id = p_exercise_id
       and s.set_type = 'working'
       and s.prescription_id is not null
       and ss.ended_at is not null
     group by s.session_id, s.prescription_id
  ), top as (
    select px.*, p.sets, p.reps_min, p.reps_max, p.target_rpe,  -- #143
           row_number() over (partition by px.session_id
                              order by px.load_kg desc, p.position, p.id) as n
      from px
      join prescriptions p on p.id = px.prescription_id
     where p.user_id = p_user
       and p.exercise_id = p_exercise_id
       and p.set_type = 'working'
       and p.tracking = 'reps'
  ), recent as (
    select * from top where n = 1 order by performed_at desc limit greatest(coalesce(p_limit, 1), 1)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'session_id', r.session_id,
           'prescription_id', r.prescription_id,
           'performed_on', (r.performed_at at time zone public.app_tz(p_user))::date,
           'load_kg', r.load_kg,
           'sets', r.sets,
           'reps_min', r.reps_min,
           'reps_max', r.reps_max,
           'reps', w.reps,
           'rpe', w.rpe,
           -- #143: the prescription's own target; with none, as before.
           'target_rpe', coalesce(r.target_rpe, p_target_rpe)) order by r.performed_at desc), '[]'::jsonb)
    into v_out
    from recent r
    cross join lateral (
      select jsonb_agg(s.reps order by s.set_index, s.performed_at, s.id) as reps,
             jsonb_agg(s.rpe order by s.set_index, s.performed_at, s.id) as rpe
        from v_live_sets s
       where s.user_id = p_user and s.session_id = r.session_id
         and s.prescription_id = r.prescription_id and s.exercise_id = p_exercise_id
         and s.set_type = 'working') w;
  return v_out;
end
$function$;

-- 5. GRANTS -------------------------------------------------------------------------
--
-- create or replace keeps each function's grants; restated exactly as the
-- replayed chain leaves them, so this file says who may call what. None for
-- anon. The owner's functions keep authenticated (and app_mutator, the
-- mutation wrappers' role); the MCP-only writers keep the service role alone.
revoke all on function public.apply_plan_edit(uuid, uuid, jsonb, uuid[], text, boolean, uuid[]) from public, anon;
grant execute on function public.apply_plan_edit(uuid, uuid, jsonb, uuid[], text, boolean, uuid[]) to authenticated, app_mutator;
revoke all on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to authenticated, service_role, app_mutator;
revoke all on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) to service_role;
revoke all on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb, boolean) from public, anon;
grant execute on function public.replace_planned_workout_prescriptions(uuid, uuid, jsonb, jsonb, boolean) to authenticated, service_role;
revoke all on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) from public, anon, authenticated;
grant execute on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) to service_role;
revoke all on function public.guardrail_lift_exposures(uuid, text, integer, numeric) from public, anon;
grant execute on function public.guardrail_lift_exposures(uuid, text, integer, numeric) to authenticated, service_role;

-- 6. SYNC ---------------------------------------------------------------------------
--
-- prescriptions is in my_plan. A nullable column with no default reads as
-- absent on every existing row, so an incremental pull already delivers it.
select sync.stream_changed('my_plan', false,
  '#143: prescriptions gains target_rpe, nullable with no default');
