-- GitHub #111 (the ST-65 residual left by ST-191): the PWA confirm card
-- activates exactly the draft the lifter reviewed, or nothing. Branch
-- fix/draft-confirm-revision.
--
-- The race. The card re-read the draft's days and rows, compared them with
-- what it had shown (draftRevision in pwa/src/lib/coachDrafts.ts, retired
-- with this change) and only
-- then sent its confirm UPDATE: a check before the write, not under a lock. A
-- Claude edit to the draft (update_planned_workout, repeat_planned_workout, an
-- upsert_program phase append) could commit between the two, and the confirm
-- activated days nobody saw. ST-191 (20261208070000) made every such edit lock
-- the program row and re-check confirmed_at, so an edit can no longer land
-- AFTER a confirm unapproved. This closes the window BEFORE it.
--
-- The fix. programs.revision counts the changes made to a program's content
-- on the user's behalf. Every function that changes a program's days, rows or
-- guardrail review bumps it, in the transaction that makes the change, on the
-- program row it already locks:
--
--   replace_planned_workout_prescriptions  update_planned_workout
--   repeat_planned_workout_atomic          repeat_planned_workout
--   write_program_atomic (append)          upsert_program with a phase_id
--   create_planned_workout_atomic          any day added to a chosen program
--   record_program_guardrail_review        the review the card shows
--
-- The card reads revision with the program, before the days, and confirms with
-- ONE statement:
--
--   update programs set confirmed_at = now()
--    where id = $1 and confirmed_at is null and discarded_at is null
--      and revision = <the revision the card loaded>
--
-- Under READ COMMITTED an UPDATE that meets an uncommitted edit's row lock
-- waits, then re-evaluates its WHERE on the committed row. So an edit that
-- commits before the confirm, or while it waits, leaves it zero rows: refused,
-- and the card reloads. If the card loaded the revision, then an edit landed,
-- then the card read the edited days, the confirm is refused too (the revision
-- it holds is older than the days it showed). Nothing compares content in
-- SQL: the counter is the revision, so draftRevision is not duplicated here.
--
-- Lock mode. The replacement took the program FOR SHARE so that two edits to
-- two days of one program ran side by side. A bump is an UPDATE, and FOR
-- SHARE cannot be upgraded to one safely: two edits each holding SHARE would
-- each wait for the other (a deadlock Postgres breaks by failing one). So the
-- replacement now takes its program lock BY the bump (FOR NO KEY UPDATE), as
-- its first lock, exactly where it took FOR SHARE. Two Claude edits to one
-- program now queue on its row for the few milliseconds each takes; nothing
-- else changes. The lock still conflicts with a confirm and a discard (so
-- ST-191's serialisation holds), still does not conflict with the KEY SHARE an
-- insert's foreign key takes, and the order is still program, then day.
-- repeat, append and create already held the program FOR UPDATE and bump under
-- it. record_program_guardrail_review's UPDATE is its own lock.
--
-- Not bumped, deliberately:
--   - The owner's own day edits (apply_plan_edit[_with_delete],
--     swap_planned_workout_order, bare owner-RLS writes). They lock the day and
--     never the program, so a bump there would lock day-then-program against
--     the replacement's program-then-day. And an owner's edit is their own
--     approval (ST-191): it is not the change this rule keeps off a calendar.
--     (create_planned_workout_atomic's owner path does bump: it already holds
--     the program FOR UPDATE, so the function keeps one rule for free.)
--   - The confirm and the discard themselves. A confirm needs a pending row
--     (confirmed_at is null, discarded_at is null) whatever the revision.
--   - write_program_atomic's NEW program: it starts at 0, and no card can have
--     loaded it before it existed. The same-name draft it supersedes is
--     discarded, which refuses a confirm sent for it.
--   - A replayed operation (a receipt hit): nothing changes, so nothing bumps.
--
-- MCP confirm_program is unchanged: what the lifter approved there is the
-- model's summary in chat, not a revision a client read (docs/decisions.md,
-- 2026-12-09 entry for #111). The native confirm path (unmerged, #43) must send
-- the revision it loaded the same way; that entry says what it must do.
--
-- The column. NOT NULL DEFAULT 0: every existing program reads as revision 0.
-- Nothing inserts programs through PostgREST today (they are inserted in SQL
-- by write_program_atomic and create_planned_workout_atomic). A future bulk
-- insert that omits the key fails NOT NULL (23502) rather than storing a NULL
-- no confirm could ever match; its row builder emits revision on every row
-- (AGENTS.md, "Bulk inserts"). Owner RLS lets the owner write the column, as it
-- lets them write every other column of their own program: the rule protects
-- the lifter from unseen Claude edits, not from their own device.
--
-- The function bodies below are their live definitions (pg_get_functiondef
-- after replaying the chain), each changed only where a comment says "#111".
-- CREATE OR REPLACE keeps owners and grants; they are restated so this file
-- says who may call what, unchanged from the migrations that set them.

alter table public.programs add column revision integer not null default 0;

comment on column public.programs.revision is
  'Counts content changes made on the user''s behalf (days, rows, guardrail review), bumped under the program row '
  'lock by every function that makes one (#111). A confirm compares it in the same UPDATE: '
  '... where confirmed_at is null and discarded_at is null and revision = <reviewed>.';

-- ---------------------------------------------------------------------------
-- update_planned_workout (from 20261208070000).
create or replace function public.replace_planned_workout_prescriptions(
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
  'Locks the program by bumping programs.revision (#111), then the day; refuses a confirmed program unless '
  'p_confirm_change is true (ST-191). Returns {planned_workout_id, program_id, confirmed} as seen under the lock.';

-- ---------------------------------------------------------------------------
-- MCP repeat_planned_workout (from 20261207040000).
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

revoke all on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.repeat_planned_workout_atomic(uuid, uuid, uuid, uuid, boolean, jsonb, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- MCP upsert_program (from 20261207060300).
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

-- ---------------------------------------------------------------------------
-- PWA day creation, duplicate, save-as-template, apply-template; on the
-- user's behalf only into a draft (from 20261208070000).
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

revoke all on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) from public, anon;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- update_planned_workout and repeat_planned_workout record the guardrail
-- review on the program BEFORE their edit, in its own call (from
-- 20261207060300). The card shows the review and the lifter attests to it, so
-- a review rewritten after the card loaded must refuse its confirm as a day
-- edit does (ST-184). #111: the UPDATE bumps the revision with the review.
create or replace function public.record_program_guardrail_review(p_user_id uuid, p_program_id uuid, p_review jsonb)
returns void
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  if p_review is null then return; end if;
  update public.programs p
     set guardrail_review = public.merge_guardrail_review(p.guardrail_review, p_review),
         revision = p.revision + 1
   where p.id = p_program_id and p.user_id = p_user_id;
end
$$;

revoke all on function public.record_program_guardrail_review(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.record_program_guardrail_review(uuid, uuid, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- Sync (contract section 9). programs is in my_plan. The column was added with
-- a default, so every existing row changed without a change entry: a device
-- holding programs would never learn their revision until each next changed,
-- and a native confirm must send the revision it holds. Re-pull my_plan. Cost:
-- one re-pull of the plan stream per device, once; no native build that syncs
-- has shipped yet (#43 is unmerged), so in practice nobody pays it.
select sync.stream_changed('my_plan', true,
  '#111: programs.revision added with default 0; existing rows changed without change entries');
