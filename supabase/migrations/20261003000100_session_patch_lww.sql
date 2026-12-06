-- Session patches can remain in flight after the local outbox lease expires.
-- Fence each independently editable field at the database boundary so a late
-- RPE cannot overwrite a newer RPE, while a Finish patch can still land its
-- unrelated ended_at, notes, and bodyweight fields.
-- Client enqueue timestamps are the ordering source. Offline clock skew can
-- make a newer edit appear older; equal timestamps keep the first value.
-- Stamps more than a day in the future are refused, matching set_notes.

alter table public.sessions
  add column ended_at_updated_at timestamptz,
  add column session_rpe_updated_at timestamptz,
  add column bodyweight_kg_updated_at timestamptz,
  add column notes_updated_at timestamptz,
  add column discarded_at_updated_at timestamptz;

create function public.apply_session_patch(
  p_session_id uuid,
  p_patch jsonb,
  p_field_timestamps jsonb,
  p_precondition text
) returns boolean
  language plpgsql
  set search_path = public, pg_temp
as $$
declare
  v_session public.sessions%rowtype;
  v_field text;
  v_stamp timestamptz;
  v_accept_ended boolean := false;
  v_accept_rpe boolean := false;
  v_accept_bodyweight boolean := false;
  v_accept_notes boolean := false;
  v_accept_discarded boolean := false;
begin
  if jsonb_typeof(p_patch) is distinct from 'object'
     or jsonb_typeof(p_field_timestamps) is distinct from 'object'
     or p_patch = '{}'::jsonb
     or p_precondition is null
     or p_precondition not in ('none', 'ended_at_null', 'open') then
    raise exception 'invalid session patch request' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_object_keys(p_patch) as keys(field)
    where field not in ('ended_at', 'session_rpe', 'bodyweight_kg', 'notes', 'discarded_at')
  ) or exists (
    select 1 from jsonb_object_keys(p_field_timestamps) as keys(field)
    where field not in ('ended_at', 'session_rpe', 'bodyweight_kg', 'notes', 'discarded_at')
  ) or (select array_agg(field order by field) from jsonb_object_keys(p_patch) as keys(field))
     is distinct from
     (select array_agg(field order by field) from jsonb_object_keys(p_field_timestamps) as keys(field)) then
    raise exception 'session patch fields and timestamp fields must match the allowlist'
      using errcode = '22023';
  end if;

  for v_field in select jsonb_object_keys(p_field_timestamps)
  loop
    if jsonb_typeof(p_field_timestamps -> v_field) is distinct from 'string' then
      raise exception 'session patch timestamps must be strings' using errcode = '22023';
    end if;
    begin
      v_stamp := (p_field_timestamps ->> v_field)::timestamptz;
    exception when others then
      raise exception 'invalid session patch timestamp' using errcode = '22023';
    end;
    if not isfinite(v_stamp) then
      raise exception 'session patch timestamps must be finite' using errcode = '23514';
    end if;
    if v_stamp > now() + interval '1 day' then
      raise exception 'session patch timestamp is more than a day in the future'
        using errcode = '23514';
    end if;
  end loop;

  select s.* into v_session
  from public.sessions s
  where s.id = p_session_id and s.user_id = auth.uid()
  for update;
  if not found then
    return false;
  end if;
  if p_precondition = 'ended_at_null' and v_session.ended_at is not null then
    return false;
  end if;
  if p_precondition = 'open' and (v_session.ended_at is not null or v_session.discarded_at is not null) then
    return false;
  end if;

  -- Re-evaluate against the locked row. The first version of the loop above
  -- validates input but has no row values until after SELECT FOR UPDATE.
  v_accept_ended := false;
  v_accept_rpe := false;
  v_accept_bodyweight := false;
  v_accept_notes := false;
  v_accept_discarded := false;
  for v_field in select jsonb_object_keys(p_field_timestamps)
  loop
    v_stamp := (p_field_timestamps ->> v_field)::timestamptz;
    case v_field
      when 'ended_at' then v_accept_ended := v_stamp > coalesce(v_session.ended_at_updated_at, '-infinity'::timestamptz);
      when 'session_rpe' then v_accept_rpe := v_stamp > coalesce(v_session.session_rpe_updated_at, '-infinity'::timestamptz);
      when 'bodyweight_kg' then v_accept_bodyweight := v_stamp > coalesce(v_session.bodyweight_kg_updated_at, '-infinity'::timestamptz);
      when 'notes' then v_accept_notes := v_stamp > coalesce(v_session.notes_updated_at, '-infinity'::timestamptz);
      when 'discarded_at' then v_accept_discarded := v_stamp > coalesce(v_session.discarded_at_updated_at, '-infinity'::timestamptz);
    end case;
  end loop;

  update public.sessions s set
    ended_at = case when v_accept_ended then (p_patch ->> 'ended_at')::timestamptz else s.ended_at end,
    ended_at_updated_at = case when v_accept_ended then (p_field_timestamps ->> 'ended_at')::timestamptz else s.ended_at_updated_at end,
    session_rpe = case when v_accept_rpe then (p_patch ->> 'session_rpe')::smallint else s.session_rpe end,
    session_rpe_updated_at = case when v_accept_rpe then (p_field_timestamps ->> 'session_rpe')::timestamptz else s.session_rpe_updated_at end,
    bodyweight_kg = case when v_accept_bodyweight then (p_patch ->> 'bodyweight_kg')::numeric(5,2) else s.bodyweight_kg end,
    bodyweight_kg_updated_at = case when v_accept_bodyweight then (p_field_timestamps ->> 'bodyweight_kg')::timestamptz else s.bodyweight_kg_updated_at end,
    notes = case when v_accept_notes then p_patch ->> 'notes' else s.notes end,
    notes_updated_at = case when v_accept_notes then (p_field_timestamps ->> 'notes')::timestamptz else s.notes_updated_at end,
    discarded_at = case when v_accept_discarded then (p_patch ->> 'discarded_at')::timestamptz else s.discarded_at end,
    discarded_at_updated_at = case when v_accept_discarded then (p_field_timestamps ->> 'discarded_at')::timestamptz else s.discarded_at_updated_at end
  where s.id = p_session_id and s.user_id = auth.uid();
  return true;
end;
$$;

revoke all on function public.apply_session_patch(uuid, jsonb, jsonb, text) from public;
revoke all on function public.apply_session_patch(uuid, jsonb, jsonb, text) from anon;
grant execute on function public.apply_session_patch(uuid, jsonb, jsonb, text) to authenticated;
