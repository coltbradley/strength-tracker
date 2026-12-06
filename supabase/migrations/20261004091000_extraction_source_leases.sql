-- Separate a temporary worker claim from the durable processed marker. A dead
-- worker therefore stops owning the source when its lease expires, while a
-- successful extraction remains marked only after facts and usage are durable.
alter table public.checkins
  add column memory_claim_id uuid,
  add column memory_claimed_until timestamptz,
  add constraint checkins_memory_claim_pair check (
    (memory_claim_id is null) = (memory_claimed_until is null)
  );

alter table public.set_notes
  add column memory_claim_id uuid,
  add column memory_claimed_until timestamptz,
  add constraint set_notes_memory_claim_pair check (
    (memory_claim_id is null) = (memory_claimed_until is null)
  );

alter table public.sessions
  add column notes_memory_claim_id uuid,
  add column notes_memory_claimed_until timestamptz,
  add constraint sessions_memory_claim_pair check (
    (notes_memory_claim_id is null) = (notes_memory_claimed_until is null)
  );

-- These markers control which user-authored notes the coach will process next.
-- Owners may edit their note fields, but must not be able to forge a processed
-- marker or hold a lease indefinitely through the Data API.
create function public.guard_memory_extraction_metadata() returns trigger
  language plpgsql
  set search_path = public, pg_temp
as $$
declare
  new_row jsonb := to_jsonb(new);
  old_row jsonb;
  metadata_key text;
  metadata_keys text[];
begin
  if current_user <> 'service_role' then
    metadata_keys := case tg_table_name
      when 'sessions' then array['notes_memory_extracted_at','notes_memory_claim_id','notes_memory_claimed_until']
      else array['memory_extracted_at','memory_claim_id','memory_claimed_until']
    end;
    if tg_op = 'UPDATE' then old_row := to_jsonb(old); end if;
    foreach metadata_key in array metadata_keys loop
      if (tg_op = 'INSERT' and new_row->>metadata_key is not null)
        or (tg_op = 'UPDATE' and new_row->metadata_key is distinct from old_row->metadata_key) then
        raise exception 'memory extraction metadata is service managed' using errcode = '42501';
      end if;
    end loop;
  end if;
  return new;
end;
$$;

create trigger checkins_guard_memory_extraction_metadata
  before insert or update on public.checkins
  for each row execute function public.guard_memory_extraction_metadata();
create trigger set_notes_guard_memory_extraction_metadata
  before insert or update on public.set_notes
  for each row execute function public.guard_memory_extraction_metadata();
create trigger sessions_guard_memory_extraction_metadata
  before insert or update on public.sessions
  for each row execute function public.guard_memory_extraction_metadata();

-- Extraction claims and stamps are service-only metadata maintenance. Permit
-- that narrow UPDATE through the client note LWW trigger only when every
-- actual note/identity/timestamp field is unchanged.
create or replace function public.set_notes_lww() returns trigger
  language plpgsql
  set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' and current_user = 'service_role'
     and (to_jsonb(new) - 'memory_extracted_at' - 'memory_claim_id' - 'memory_claimed_until')
       is not distinct from
       (to_jsonb(old) - 'memory_extracted_at' - 'memory_claim_id' - 'memory_claimed_until') then
    return new;
  end if;
  if not isfinite(new.updated_at) then
    raise exception 'set_notes.updated_at must be finite' using errcode = '23514';
  end if;
  if new.updated_at > now() + interval '1 day' then
    raise exception 'set_notes.updated_at is more than a day in the future' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and new.updated_at <= old.updated_at then
    return null;
  end if;
  return new;
end;
$$;

comment on column public.checkins.memory_claimed_until is
  'Temporary check-in memory worker lease. memory_extracted_at remains the durable completion marker.';
comment on column public.set_notes.memory_claimed_until is
  'Temporary set-note memory worker lease. memory_extracted_at remains the durable completion marker.';
comment on column public.sessions.notes_memory_claimed_until is
  'Temporary session-note memory worker lease. notes_memory_extracted_at remains the durable completion marker.';

create index checkins_memory_pending_owner_time
  on public.checkins (user_id, recorded_at)
  where note is not null and memory_extracted_at is null;
create index set_notes_memory_pending_owner_time
  on public.set_notes (user_id, updated_at)
  where memory_extracted_at is null;
create index sessions_memory_pending_owner_time
  on public.sessions (user_id, started_at)
  where notes is not null and notes_memory_extracted_at is null;

-- One fact slot belongs to a specific version of one source row. The nullable
-- triple keeps coach-authored and chat-extracted facts outside this idempotency
-- key, while retries after a worker crash cannot insert the same slot twice.
alter table public.coach_memory
  add column source_item_table text,
  add column source_item_id uuid,
  add column source_item_version timestamptz,
  add column source_fact_index smallint,
  add constraint coach_memory_source_slot_pair check (
    (source_item_table is null and source_item_id is null and source_item_version is null and source_fact_index is null)
    or
    (source_item_table is not null and source_item_table in ('checkins', 'set_notes', 'sessions')
      and source_item_id is not null and source_item_version is not null
      and source_fact_index is not null and source_fact_index between 0 and 2)
  );

create unique index coach_memory_source_fact_slot_unique
  on public.coach_memory (
    user_id, source, source_item_table, source_item_id, source_item_version, source_fact_index
  );

comment on constraint coach_memory_source_slot_pair on public.coach_memory is
  'Source idempotency metadata is either absent or a complete bounded table/version/slot.';

alter table public.coach_usage
  add column extraction_receipt_hash text,
  add constraint coach_usage_extraction_receipt_hash check (
    extraction_receipt_hash is null or extraction_receipt_hash ~ '^[0-9a-f]{64}$'
  );

-- Land the provider result, exact usage and source completion as one transaction.
-- A response lost after commit is recoverable from the processed markers and
-- unique source slots without another paid provider request.
create function public.complete_coach_extraction(
  p_user_id uuid,
  p_operation_id uuid,
  p_input_tokens integer,
  p_output_tokens integer,
  p_latency_ms integer,
  p_receipt_hash text,
  p_response text,
  p_sources jsonb,
  p_facts jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_usage public.coach_usage%rowtype;
  v_source jsonb;
  v_fact jsonb;
  v_count integer := 0;
  v_rows integer;
begin
  if p_user_id is null or p_operation_id is null
     or p_input_tokens is null or p_output_tokens is null or p_latency_ms is null
     or p_receipt_hash is null or p_receipt_hash !~ '^[0-9a-f]{64}$'
     or p_input_tokens < 0 or p_output_tokens < 0 or p_latency_ms < 0
     or jsonb_typeof(p_sources) is distinct from 'array'
     or jsonb_typeof(p_facts) is distinct from 'array'
     or jsonb_array_length(p_sources) = 0 then
    raise exception 'invalid extraction completion' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  select * into v_usage from public.coach_usage
    where user_id = p_user_id and operation_id = p_operation_id for update;
  if not found then raise exception 'extraction reservation missing' using errcode = 'P0002'; end if;
  if v_usage.reservation_state = 'settled' then
    if v_usage.extraction_receipt_hash is distinct from p_receipt_hash
       or v_usage.response is distinct from p_response then
      raise exception 'extraction result differs from settled receipt' using errcode = '23514';
    end if;
    return jsonb_build_object('ok', true, 'inserted', 0, 'replayed', true);
  end if;
  if v_usage.kind <> 'extraction' or v_usage.model <> 'reserved'
     or v_usage.reservation_state <> 'generating' then
    raise exception 'extraction reservation is not generating' using errcode = '23514';
  end if;
  if p_input_tokens > v_usage.input_tokens or p_output_tokens > v_usage.output_tokens then
    raise exception 'provider usage exceeded its conservative reservation' using errcode = '23514';
  end if;

  for v_fact in select value from jsonb_array_elements(p_facts) loop
    if coalesce(v_fact->>'source_item_table', '') not in ('checkins', 'set_notes', 'sessions')
       or (v_fact->>'source_item_id') is null
       or (v_fact->>'source_item_version') is null
       or (v_fact->>'source_fact_index') is null
       or (v_fact->>'source_fact_index')::integer not between 0 and 2
       or coalesce(v_fact->>'kind', '') not in ('injury', 'constraint', 'preference', 'context')
       or length(btrim(v_fact->>'fact')) not between 1 and 300 then
      raise exception 'invalid source fact receipt' using errcode = '22023';
    end if;
    if not exists (
      select 1 from jsonb_array_elements(p_sources) s(value)
      where s.value->>'table' = v_fact->>'source_item_table'
        and s.value->>'id' = v_fact->>'source_item_id'
        and s.value->>'version' = v_fact->>'source_item_version'
    ) then
      raise exception 'fact does not belong to a receipted source' using errcode = '22023';
    end if;
    insert into public.coach_memory (
      user_id, kind, fact, source, source_turn_id, source_item_table,
      source_item_id, source_item_version, source_fact_index
    ) values (
      p_user_id, (v_fact->>'kind')::public.memory_kind, v_fact->>'fact',
      case when v_fact->>'source_item_table' = 'checkins' then 'checkin' else 'set_note' end,
      null, v_fact->>'source_item_table', (v_fact->>'source_item_id')::uuid,
      (v_fact->>'source_item_version')::timestamptz,
      (v_fact->>'source_fact_index')::smallint
    ) on conflict (user_id, source, source_item_table, source_item_id, source_item_version, source_fact_index)
      do nothing;
    get diagnostics v_rows = row_count;
    v_count := v_count + v_rows;
  end loop;

  for v_source in select value from jsonb_array_elements(p_sources) loop
    if v_source->>'table' = 'checkins' then
      update public.checkins set memory_extracted_at = now(), memory_claim_id = null, memory_claimed_until = null
      where user_id = p_user_id and id = (v_source->>'id')::uuid
        and recorded_at = (v_source->>'version')::timestamptz
        and note = v_source->>'text' and memory_claim_id = (v_source->>'claim_id')::uuid
        and memory_claimed_until > now()
        and memory_extracted_at is null;
    elsif v_source->>'table' = 'set_notes' then
      update public.set_notes set memory_extracted_at = now(), memory_claim_id = null, memory_claimed_until = null
      where user_id = p_user_id and set_id = (v_source->>'id')::uuid
        and updated_at = (v_source->>'version')::timestamptz
        and note = v_source->>'text' and memory_claim_id = (v_source->>'claim_id')::uuid
        and memory_claimed_until > now()
        and memory_extracted_at is null;
    elsif v_source->>'table' = 'sessions' then
      update public.sessions set notes_memory_extracted_at = now(), notes_memory_claim_id = null, notes_memory_claimed_until = null
      where user_id = p_user_id and id = (v_source->>'id')::uuid
        and notes = v_source->>'text' and notes_memory_claim_id = (v_source->>'claim_id')::uuid
        and notes_memory_claimed_until > now()
        and notes_memory_extracted_at is null
        and ((v_source->>'version')::timestamptz = notes_updated_at
          or (notes_updated_at is null and started_at = (v_source->>'recorded_at')::timestamptz));
    else
      raise exception 'invalid source table in extraction receipt' using errcode = '22023';
    end if;
    get diagnostics v_rows = row_count;
    if v_rows <> 1 then raise exception 'source changed or claim expired before completion' using errcode = '40001'; end if;
  end loop;

  update public.coach_usage set
    model = 'claude-haiku-4-5-20251001', input_tokens = p_input_tokens,
    output_tokens = p_output_tokens, latency_ms = p_latency_ms,
    response = p_response, extraction_receipt_hash = p_receipt_hash,
    reservation_state = 'settled'
  where user_id = p_user_id and operation_id = p_operation_id;
  return jsonb_build_object('ok', true, 'inserted', v_count, 'replayed', false);
end;
$$;

revoke all on function public.complete_coach_extraction(uuid, uuid, integer, integer, integer, text, text, jsonb, jsonb)
  from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.complete_coach_extraction(uuid, uuid, integer, integer, integer, text, text, jsonb, jsonb)
      to service_role;
  end if;
end $$;
