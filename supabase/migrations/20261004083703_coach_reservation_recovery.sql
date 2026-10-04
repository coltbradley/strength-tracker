-- Distinguish a quota placeholder from a turn that may have reached Anthropic.
-- Only untouched pre-generation reservations are safe to release after a
-- failure or expire automatically; generation and settled spend stay charged.
alter table coach_usage
  add column reservation_state text not null default 'settled'
  check (reservation_state in ('reserved', 'generating', 'settled'));

-- Old `reserved` rows predate the state marker. Their provider outcome is
-- unknown, so preserve them conservatively as generation-started.
update coach_usage
set reservation_state = 'generating'
where model = 'reserved';

comment on column coach_usage.reservation_state is
  'Quota lifecycle for coach turns: reserved means provider generation has not '
  'started and may be refunded/expired; generating means spend is unknown and '
  'must remain counted; settled means the turn usage record was finalized.';

create or replace function public.reserve_coach_turn(
  p_user_id uuid,
  p_turn_id uuid,
  p_day_limit int,
  p_month_token_limit numeric
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  day_n int;
  month_spent numeric;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  -- A worker that died before the provider-start marker never spent. Expire
  -- only these rows; `generating` is deliberately never reclaimed here.
  delete from coach_usage
  where user_id = p_user_id
    and kind = 'turn'
    and model = 'reserved'
    and reservation_state = 'reserved'
    and refused is null
    and created_at < now() - interval '15 minutes';

  select count(*)::int into day_n
  from coach_usage
  where user_id = p_user_id
    and kind = 'turn'
    and refused is null
    and created_at >= now() - interval '1 day';

  if day_n >= p_day_limit then
    return jsonb_build_object(
      'ok', false,
      'reason', 'Daily limit reached (' || p_day_limit ||
        ' messages). It resets a day after your first message today.'
    );
  end if;

  select coalesce(sum(output_tokens + input_tokens / 5.0), 0) into month_spent
  from coach_usage
  where user_id = p_user_id
    and created_at >= now() - interval '30 days';

  if month_spent >= p_month_token_limit then
    return jsonb_build_object(
      'ok', false,
      'reason', 'Monthly limit reached for the coach. Tell Colt if you need it raised.'
    );
  end if;

  begin
    insert into coach_usage (
      user_id, turn_id, model, kind, input_tokens, output_tokens, reservation_state
    ) values (
      p_user_id, p_turn_id, 'reserved', 'turn', 0, 0, 'reserved'
    );
  exception when unique_violation then
    return jsonb_build_object('ok', false, 'reason', 'duplicate_turn');
  end;

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.reserve_coach_turn(uuid, uuid, int, numeric)
  from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.reserve_coach_turn(uuid, uuid, int, numeric)
      to service_role;
  end if;
end
$$;

create or replace function public.begin_coach_turn_generation(
  p_user_id uuid,
  p_turn_id uuid
) returns boolean
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  update coach_usage
  set reservation_state = 'generating'
  where user_id = p_user_id
    and turn_id = p_turn_id
    and model = 'reserved'
    and kind = 'turn'
    and refused is null
    and reservation_state = 'reserved';
  return found;
end;
$$;

create or replace function public.release_coach_turn_reservation(
  p_user_id uuid,
  p_turn_id uuid
) returns text
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  current_state text;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  delete from coach_usage
  where user_id = p_user_id
    and turn_id = p_turn_id
    and model = 'reserved'
    and kind = 'turn'
    and refused is null
    and reservation_state = 'reserved'
  returning reservation_state into current_state;
  if found then return 'released'; end if;

  select reservation_state into current_state
  from coach_usage
  where user_id = p_user_id and turn_id = p_turn_id;
  if not found then return 'missing'; end if;
  return current_state;
end;
$$;

revoke all on function public.begin_coach_turn_generation(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.release_coach_turn_reservation(uuid, uuid)
  from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.begin_coach_turn_generation(uuid, uuid)
      to service_role;
    grant execute on function public.release_coach_turn_reservation(uuid, uuid)
      to service_role;
  end if;
end
$$;
