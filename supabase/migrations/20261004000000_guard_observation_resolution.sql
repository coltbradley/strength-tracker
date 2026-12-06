-- BE-042: make observation resolution a single service-only transaction.
-- The owner-scoped advisory lock serializes competing link changes for one
-- owner, so an inverse concurrent supersession cannot pass stale checks.
create or replace function public.resolve_coach_observation(
  p_user_id uuid,
  p_id uuid,
  p_status text,
  p_outcome text,
  p_superseded_by uuid
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_source public.coach_observations%rowtype;
  v_target public.coach_observations%rowtype;
  v_would_cycle boolean := false;
begin
  if p_user_id is null or p_id is null or p_status is null
     or p_status not in ('resolved', 'superseded') then
    raise exception using
      errcode = '22023',
      message = 'Resolution requires an owner, observation id, and terminal status.';
  end if;
  if p_status = 'superseded' and p_superseded_by is null then
    raise exception using
      errcode = '22023',
      message = 'A superseded observation requires a replacement observation id.';
  end if;
  if p_status = 'resolved' and p_superseded_by is not null then
    raise exception using
      errcode = '22023',
      message = 'A resolved observation cannot name a replacement.';
  end if;

  -- All resolver calls for this owner take the same transaction lock before
  -- reading either endpoint. Row locks then protect both records through the
  -- write. This closes the concurrent inverse-edge race, rather than doing a
  -- check in the MCP process followed by a separate update.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_user_id::text, 0)
  );

  select * into v_source
    from public.coach_observations
   where id = p_id and user_id = p_user_id
   for update;
  if not found then
    raise exception using
      errcode = 'P0002',
      message = 'source observation not found';
  end if;

  -- An identical retry returns the first committed result without changing
  -- resolved_at. A terminal row otherwise cannot be rewritten.
  if v_source.status <> 'open' then
    if v_source.status = p_status
       and v_source.outcome is not distinct from p_outcome
       and v_source.superseded_by is not distinct from p_superseded_by then
      return to_jsonb(v_source);
    end if;
    raise exception using
      errcode = '22023',
      message = 'Observation is already terminal and cannot be changed.';
  end if;

  if p_status = 'superseded' then
    if p_superseded_by = p_id then
      raise exception using
        errcode = '22023',
        message = 'An observation cannot supersede itself.';
    end if;

    select * into v_target
      from public.coach_observations
     where id = p_superseded_by and user_id = p_user_id
     for update;
    if not found then
      -- Keep a foreign id indistinguishable from an unknown id.
      raise exception using
        errcode = 'P0002',
        message = 'replacement observation not found';
    end if;
    if v_target.status <> 'open' then
      raise exception using
        errcode = '22023',
        message = 'The replacement observation must still be open.';
    end if;

    with recursive supersession_chain(id, visited, cycle) as (
      select v_target.id, array[v_target.id], false
      union all
      select next_row.superseded_by,
             chain.visited || next_row.superseded_by,
             next_row.superseded_by = p_id
               or next_row.superseded_by = any(chain.visited)
        from supersession_chain chain
        join public.coach_observations next_row
          on next_row.id = chain.id and next_row.user_id = p_user_id
       where next_row.superseded_by is not null and not chain.cycle
    )
    select coalesce(bool_or(cycle or id = p_id), false)
      into v_would_cycle
      from supersession_chain;
    if v_would_cycle then
      raise exception using
        errcode = '22023',
        message = 'Superseding this observation would create a cycle.';
    end if;
  end if;

  update public.coach_observations
     set status = p_status,
         outcome = p_outcome,
         superseded_by = p_superseded_by,
         resolved_at = now()
   where id = p_id and user_id = p_user_id
   returning * into v_source;

  return to_jsonb(v_source);
end;
$$;

revoke all on function public.resolve_coach_observation(uuid, uuid, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.resolve_coach_observation(uuid, uuid, text, text, uuid)
  to service_role;
