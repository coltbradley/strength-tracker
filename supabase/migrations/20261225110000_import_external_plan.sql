-- The athlete imports their running coach's workout files (ST-53 P4).
--
-- endurance-sync /plan-files reads the files and stores nothing. A workout file has no
-- calendar day, so the athlete gives each one its day and this writes the draft, in
-- their own session. Confirming it is still a second act (confirm_external_plan).
--
-- args: {id, source_label, covers_from, covers_to, sessions, source_ref?, unreadable?, supersedes?}
-- supersedes: the draft that is waiting, when there is one. The plan's trigger refuses
-- a second waiting draft and a wrong id.
grant create on schema mutations to app_mutator;
create function mutations.import_external_plan_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id', 'source_label', 'covers_from', 'covers_to', 'sessions'],
                               array['source_ref', 'unreadable', 'supersedes']);
  v_id := mutations.arg_uuid(p_args, 'id');
  if exists (select 1 from public.external_plans p where p.id = v_id and p.user_id = auth.uid()) then
    return jsonb_build_object('id', v_id, 'created', false);
  end if;
  begin
    return public.write_external_plan(v_id, auth.uid(), 'athlete',
      jsonb_build_object('source_kind', 'fit_workouts') || (p_args - 'id' - 'sessions'), p_args -> 'sessions', null, null, null, null)
      || jsonb_build_object('created', true);
  exception
    when check_violation or invalid_parameter_value or not_null_violation or invalid_text_representation
         or numeric_value_out_of_range or unique_violation or foreign_key_violation then
      raise exception using errcode = 'MRREJ', message = 'external_plan_refused', detail = sqlerrm;
  end;
end
$$;
alter function mutations.import_external_plan_v1(uuid, jsonb) owner to app_mutator;
revoke all on function mutations.import_external_plan_v1(uuid, jsonb) from public;
insert into public.mutation_versions (name, min_version, max_version, mode) values ('import_external_plan', 1, 1, 'online');
revoke create on schema mutations from app_mutator;
