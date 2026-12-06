-- Create a private custom exercise and its owner in one transaction. The MCP
-- service role has no auth.uid(), so an exercise INSERT trigger cannot claim
-- this row. A separate follow-up owner INSERT left a brief row that any
-- authenticated caller could claim through exercise_owners_insert.
create or replace function public.add_custom_exercise(
  p_owner_id uuid,
  p_id text,
  p_name text,
  p_primary_muscles text[],
  p_secondary_muscles text[],
  p_equipment text,
  p_mechanic text,
  p_force text,
  p_category text,
  p_level text,
  p_instructions text[]
) returns text
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  insert into public.exercises (
    id, name, primary_muscles, secondary_muscles, equipment,
    mechanic, force, category, level, instructions, source
  ) values (
    p_id, p_name, p_primary_muscles, p_secondary_muscles, p_equipment,
    p_mechanic, p_force, p_category, p_level, p_instructions, 'custom'
  );

  insert into public.exercise_owners (exercise_id, user_id)
  values (p_id, p_owner_id);

  return p_id;
end;
$$;

revoke all on function public.add_custom_exercise(
  uuid,text,text,text[],text[],text,text,text,text,text,text[]
) from public, anon, authenticated;
grant execute on function public.add_custom_exercise(
  uuid,text,text,text[],text[],text,text,text,text,text,text[]
) to service_role;
