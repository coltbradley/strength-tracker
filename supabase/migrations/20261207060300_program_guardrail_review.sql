-- Guardrail review stored with the program Claude wrote (ST-97 review).
-- Branch: feat/guardrails-engine.
--
-- `authored_by` on upsert_program / update_planned_workout is the model's own
-- word. 'human_coach' downgrades a refusal to a warning (spec section 7: a
-- coach's plan is recorded, not rewritten), but nothing proved the claim, so
-- a model could turn any refused draft into a warning by saying so. The
-- downgrade stays; it is now honest: the claim, and every warning (with the
-- block it was downgraded from), are written WITH the program, which lands
-- unconfirmed, and the in-app confirm card shows them before the athlete says
-- yes. The athlete attests that the program is their coach's.
--
-- programs.guardrail_review jsonb, NULL for programs nothing reviewed (every
-- user-authored program, every program written before this):
--   {"authored_by": "claude" | "human_coach", "checked_at": ts,
--    "warnings": [verdict, ...]}   verdicts as guardrail_check_program returns them
-- It is a nullable column with no default on purpose: a default would be a
-- claim ("reviewed, clean") that NULL does not make, and the PostgREST bulk
-- insert rule (a missing key becomes NULL, not the default) then costs nothing.

alter table public.programs add column guardrail_review jsonb;

alter table public.programs
  add constraint programs_guardrail_review_shape check (
    guardrail_review is null
    or (jsonb_typeof(guardrail_review) = 'object'
        and guardrail_review ->> 'authored_by' in ('claude', 'human_coach')
        and jsonb_typeof(guardrail_review -> 'warnings') = 'array'));

comment on column public.programs.guardrail_review is
  'The guardrails verdicts and the authorship Claude CLAIMED when it wrote this program '
  '(authored_by is the model''s word; the athlete attests on the confirm card). NULL = nothing reviewed.';

-- Merge a new review into the stored one: a claim of human_coach sticks (the
-- athlete is shown that it was claimed at any point), warnings accumulate and
-- are de-duplicated, capped so a long-lived program cannot grow without bound.
create or replace function public.merge_guardrail_review(p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_new is null then p_old
    when p_old is null then p_new
    else jsonb_build_object(
      'authored_by', case when p_old ->> 'authored_by' = 'human_coach' or p_new ->> 'authored_by' = 'human_coach'
                          then 'human_coach' else 'claude' end,
      'checked_at', coalesce(p_new -> 'checked_at', p_old -> 'checked_at'),
      'warnings', (select coalesce(jsonb_agg(w.value order by w.value::text), '[]'::jsonb)
                     from (select distinct x.value
                             from jsonb_array_elements(coalesce(p_old -> 'warnings', '[]'::jsonb)
                                                       || coalesce(p_new -> 'warnings', '[]'::jsonb)) x
                            limit 50) w))
  end
$$;

-- update_planned_workout and repeat_planned_workout edit a day of an existing
-- program; they record what the guardrails said about it on that program.
-- Service role only (the MCP server); owner-scoped on both ids.
create or replace function public.record_program_guardrail_review(p_user_id uuid, p_program_id uuid, p_review jsonb)
returns void
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  if p_review is null then return; end if;
  update public.programs p
     set guardrail_review = public.merge_guardrail_review(p.guardrail_review, p_review)
   where p.id = p_program_id and p.user_id = p_user_id;
end
$$;

revoke all on function public.merge_guardrail_review(jsonb, jsonb) from public, anon;
grant execute on function public.merge_guardrail_review(jsonb, jsonb) to authenticated, service_role;
revoke all on function public.record_program_guardrail_review(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.record_program_guardrail_review(uuid, uuid, jsonb) to service_role;

-- write_program_atomic (from 20261207040000) stores the review on a new
-- program and merges it into the one an append lands on. The receipt
-- fingerprint is over p_program -> 'request', which the review is not in, so
-- a retry of the same request still replays.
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
    insert into public.programs (user_id, name, source_note, confirmed_at, phase_id, guardrail_review)
    values (v_owner, v_name, p_program ->> 'source_note', null, p_phase_id, p_program -> 'guardrail_review')
    returning id into v_program_id;
    v_created_program := true;
  else
    perform 1 from public.programs p where p.id = v_program_id and p.user_id = v_owner for update;
    -- Days appended to an existing program add to what the athlete is shown.
    update public.programs p
       set guardrail_review = public.merge_guardrail_review(p.guardrail_review, p_program -> 'guardrail_review')
     where p.id = v_program_id and p.user_id = v_owner
       and p_program -> 'guardrail_review' is not null;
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

revoke all on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) from public, anon, authenticated;
grant execute on function public.write_program_atomic(uuid, uuid, uuid, boolean, jsonb) to service_role;
