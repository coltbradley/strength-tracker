-- ST-88 M2 step 5: the PWA's plan edits that already go through locking,
-- atomic functions, now also reachable as mutations (native spec section 5,
-- "Plan", mode online). Each is a WRAPPER: it calls the existing function
-- with the caller's identity and adds nothing but the ledger, so the plan
-- locks, the logged-history guards and the parent-first serialisation are
-- exactly the rules a direct call meets (docs/rules/plans.md, Plan locks).
-- Never a second implementation, never a bare table write.
--
--   apply_plan_edit         -> public.apply_plan_edit_with_delete
--   swap_day_order          -> public.swap_planned_workout_order
--   create_planned_workout  -> public.create_planned_workout_atomic
--
-- Online: plan locks refuse edits to a day a session references, so an edit
-- queued offline could be refused after the lifter left the screen. The PWA
-- calls these while the editor is open and shows a refusal there.
--
-- The wrapped functions are SECURITY INVOKER, so inside a mutation they run
-- as app_mutator and need its direct grants on the tables they write (and,
-- through their triggers, row-lock). Each grant below is exercised by the
-- validate-db M5-readiness test with every authenticated table write revoked.

grant create on schema mutations to app_mutator;

grant insert on public.planned_workouts to app_mutator; -- select, update: 010100
grant insert, update, delete on public.prescriptions to app_mutator; -- select: 070100
grant select, insert, update on public.programs to app_mutator;
grant select, insert on public.plan_creation_receipts to app_mutator;
grant execute on function public.apply_plan_edit_with_delete(uuid, uuid, jsonb, uuid[], text, boolean, uuid[], uuid) to app_mutator;
grant execute on function public.apply_plan_edit(uuid, uuid, jsonb, uuid[], text, boolean, uuid[]) to app_mutator;
grant execute on function public.swap_planned_workout_order(uuid, uuid) to app_mutator;
grant execute on function public.create_planned_workout_atomic(uuid, uuid, uuid, boolean, jsonb, jsonb) to app_mutator;

create function mutations.arg_uuid_array(p_args jsonb, p_key text)
returns uuid[]
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v uuid[];
begin
  if p_args -> p_key is null or jsonb_typeof(p_args -> p_key) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_args -> p_key) <> 'array' then
    perform mutations.invalid_args(format('%s must be an array of uuid strings', p_key));
  end if;
  begin
    select coalesce(array_agg(e.value::uuid order by e.ordinality), array[]::uuid[]) into v
      from jsonb_array_elements_text(p_args -> p_key) with ordinality as e(value, ordinality);
  exception when others then
    perform mutations.invalid_args(format('%s must be an array of uuid strings', p_key));
  end;
  return v;
end
$$;

-- --- apply_plan_edit v1 -----------------------------------------------------------
-- args: {planned_workout_id, ordered_ids, target_id?, patch?, section_ids?,
--        section?, apply_section?, delete_id?}  (the RPC's parameters, unprefixed)
create function mutations.apply_plan_edit_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_day uuid;
begin
  perform mutations.check_keys(p_args, array['planned_workout_id', 'ordered_ids'],
    array['target_id', 'patch', 'section_ids', 'section', 'apply_section', 'delete_id']);
  v_day := mutations.arg_uuid(p_args, 'planned_workout_id');
  if p_args ? 'patch' and jsonb_typeof(p_args -> 'patch') not in ('object', 'null') then
    perform mutations.invalid_args('patch must be an object');
  end if;
  if p_args ? 'apply_section' and jsonb_typeof(p_args -> 'apply_section') not in ('boolean', 'null') then
    perform mutations.invalid_args('apply_section must be a boolean');
  end if;
  perform public.apply_plan_edit_with_delete(
    v_day,
    mutations.arg_uuid(p_args, 'target_id'),
    coalesce(nullif(p_args -> 'patch', 'null'::jsonb), '{}'::jsonb),
    coalesce(mutations.arg_uuid_array(p_args, 'section_ids'), array[]::uuid[]),
    mutations.arg_text(p_args, 'section', 80),
    coalesce((p_args ->> 'apply_section')::boolean, false),
    mutations.arg_uuid_array(p_args, 'ordered_ids'),
    mutations.arg_uuid(p_args, 'delete_id'));
  return jsonb_build_object('planned_workout_id', v_day, 'applied', true);
end
$$;

-- --- swap_day_order v1 ------------------------------------------------------------
-- args: {first_id, second_id}
create function mutations.swap_day_order_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  perform mutations.check_keys(p_args, array['first_id', 'second_id'], array[]::text[]);
  perform public.swap_planned_workout_order(mutations.arg_uuid(p_args, 'first_id'),
                                            mutations.arg_uuid(p_args, 'second_id'));
  return jsonb_build_object('applied', true);
end
$$;

-- --- create_planned_workout v1 -------------------------------------------------------
-- args: {operation_id, create_confirmed_program, workout, prescriptions,
--        program_id?}. The owner is the caller, never an argument. The
-- function's own operation receipt still makes the create idempotent across
-- mutation ids (a retry after a lost response gets `replayed: true`).
create function mutations.create_planned_workout_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  perform mutations.check_keys(p_args, array['operation_id', 'create_confirmed_program', 'workout', 'prescriptions'],
    array['program_id']);
  if jsonb_typeof(p_args -> 'create_confirmed_program') <> 'boolean' then
    perform mutations.invalid_args('create_confirmed_program must be a boolean');
  end if;
  return public.create_planned_workout_atomic(
    auth.uid(),
    mutations.arg_uuid(p_args, 'operation_id'),
    mutations.arg_uuid(p_args, 'program_id'),
    (p_args ->> 'create_confirmed_program')::boolean,
    p_args -> 'workout',
    p_args -> 'prescriptions');
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.arg_uuid_array(jsonb, text)',
    'mutations.apply_plan_edit_v1(uuid, jsonb)',
    'mutations.swap_day_order_v1(uuid, jsonb)',
    'mutations.create_planned_workout_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('apply_plan_edit', 1, 1, 'online'),
  ('swap_day_order', 1, 1, 'online'),
  ('create_planned_workout', 1, 1, 'online');

revoke create on schema mutations from app_mutator;
