-- Reserve the existing monthly extraction budget before the provider request.
-- The service supplies an upper bound for the complete prompt and output cap;
-- pending rows participate in the same 30-day aggregate as settled spend.
alter table public.coach_usage
  add column operation_id uuid;

create unique index coach_usage_operation_id_unique
  on public.coach_usage (operation_id)
  where operation_id is not null;

comment on column public.coach_usage.operation_id is
  'Exact idempotency key for a non-turn operation such as a check-in memory extraction reservation.';

create function public.reserve_coach_extraction(
  p_user_id uuid,
  p_operation_id uuid,
  p_input_token_bound integer,
  p_output_token_bound integer,
  p_month_token_limit numeric
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_existing text;
  v_spent numeric;
  v_reservation numeric;
begin
  if p_user_id is null or p_operation_id is null
     or p_input_token_bound is null or p_output_token_bound is null
     or p_month_token_limit is null
     or p_input_token_bound < 0 or p_output_token_bound < 0
     or p_month_token_limit < 0 then
    raise exception 'invalid extraction reservation' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  -- Only rows which have not crossed the provider-start boundary are safe to
  -- reclaim. `generating` is retained because its provider spend is unknown.
  delete from public.coach_usage
  where user_id = p_user_id
    and operation_id is not null
    and kind = 'extraction'
    and model = 'reserved'
    and reservation_state = 'reserved'
    and created_at < now() - interval '15 minutes';

  select reservation_state into v_existing
  from public.coach_usage
  where user_id = p_user_id and operation_id = p_operation_id;
  if found then
    return jsonb_build_object('ok', false, 'reason', 'duplicate_operation', 'state', v_existing);
  end if;

  v_reservation := p_output_token_bound + p_input_token_bound / 5.0;
  select coalesce(sum(output_tokens + input_tokens / 5.0), 0)
    into v_spent
  from public.coach_usage
  where user_id = p_user_id
    and created_at >= now() - interval '30 days';

  if v_spent + v_reservation > p_month_token_limit then
    return jsonb_build_object('ok', false, 'reason', 'monthly_limit');
  end if;

  insert into public.coach_usage (
    user_id, model, kind, input_tokens, output_tokens, operation_id,
    reservation_state, latency_ms, prompt, response
  ) values (
    p_user_id, 'reserved', 'extraction', p_input_token_bound,
    p_output_token_bound, p_operation_id, 'reserved', null, null, null
  );

  return jsonb_build_object('ok', true);
end;
$$;

create function public.begin_coach_extraction(
  p_user_id uuid,
  p_operation_id uuid
) returns boolean
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  update public.coach_usage
  set reservation_state = 'generating'
  where user_id = p_user_id
    and operation_id = p_operation_id
    and kind = 'extraction'
    and model = 'reserved'
    and reservation_state = 'reserved';
  return found;
end;
$$;

create function public.release_coach_extraction(
  p_user_id uuid,
  p_operation_id uuid
) returns text
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_state text;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  delete from public.coach_usage
  where user_id = p_user_id
    and operation_id = p_operation_id
    and kind = 'extraction'
    and model = 'reserved'
    and reservation_state = 'reserved'
  returning reservation_state into v_state;
  if found then return 'released'; end if;

  select reservation_state into v_state
  from public.coach_usage
  where user_id = p_user_id and operation_id = p_operation_id;
  if not found then return 'missing'; end if;
  return v_state;
end;
$$;

revoke all on function public.reserve_coach_extraction(uuid, uuid, integer, integer, numeric)
  from public, anon, authenticated;
revoke all on function public.begin_coach_extraction(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.release_coach_extraction(uuid, uuid)
  from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.reserve_coach_extraction(uuid, uuid, integer, integer, numeric)
      to service_role;
    grant execute on function public.begin_coach_extraction(uuid, uuid)
      to service_role;
    grant execute on function public.release_coach_extraction(uuid, uuid)
      to service_role;
  end if;
end
$$;
