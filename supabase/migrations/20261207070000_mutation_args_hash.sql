-- ST-88 M2 step 5: a reused mutation_id whose args differ is refused.
--
-- Until now a replay was matched on (user_id, mutation_id, name) only, so a
-- client bug that reused an id for a DIFFERENT write (another set, another
-- note) got the first write's result back as `replayed: true`, and the second
-- write was silently never made. The ledger now keeps a hash of the args as
-- sent, and a replay whose args hash differs is `rejected/mutation_id_reused`,
-- never cached, exactly like a reuse under another name.
--
-- Rows written before this migration have no hash and keep replaying on name
-- alone; nothing is backfilled because the original args were never stored.
--
-- What the hash covers: the args object only, as jsonb text (jsonb normalises
-- key order and whitespace, so the same logical args always hash the same).
-- Not the version: a client that upcasts a held entry it never sent is fine,
-- but a client must never rewrite the args of an entry that may already have
-- reached the server under the same id (native spec section 4). The PWA
-- outbox gives a rewritten item a fresh id for that reason (outbox.ts).
--
-- A server fault is not the client's fault. Until now every SQLSTATE that was
-- not transient was ledgered as a final rejection, so a bug in a mutation
-- function (an undefined column after a bad migration, a feature the server
-- lacks, a plpgsql assertion) turned the write into a permanent refusal that
-- even a fixed server would replay to the same mutation id. Those classes
-- are now `retry` with the SQLSTATE as the code, never ledgered: once the
-- server is fixed the same id (or the fresh id the PWA's Retry gives it) runs
-- for real. What counts is `mutations.is_server_fault` below; a judgement on
-- the ROW (class 22/23, 42501, MRREJ, the named P0001/P0002 refusals) stays a
-- ledgered rejection.

alter table public.client_mutations add column args_hash text;

-- SQLSTATEs that say the SERVER is wrong, not the write:
--   42 (except 42501)  syntax error or access rule violation: an undefined
--                      column/table/function is a migration bug. 42501 is the
--                      policy judging the caller, a real refusal.
--   0A                 feature not supported
--   38, 39             external routine exception / invocation
--   2F                 SQL routine exception (a function fell off its end)
--   P0 (except P0001 raise_exception, P0002 no_data_found, which existing
--   functions raise on purpose as refusals): plpgsql_error, too_many_rows.
--   (assert_failure, P0004, is listed for completeness: plpgsql's WHEN OTHERS
--   cannot catch it, so it surfaces as an error from apply_mutation itself
--   and is never ledgered either way.)
-- Owned by app_mutator like is_transient; ALTER OWNER needs the new owner to
-- hold CREATE on the schema, granted for this statement only.
grant create on schema mutations to app_mutator;
create function mutations.is_server_fault(p_sqlstate text)
returns boolean
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select (left(p_sqlstate, 2) = '42' and p_sqlstate <> '42501')
      or left(p_sqlstate, 2) in ('0A', '38', '39', '2F')
      or (left(p_sqlstate, 2) = 'P0' and p_sqlstate not in ('P0001', 'P0002'));
$$;
alter function mutations.is_server_fault(text) owner to app_mutator;
revoke all on function mutations.is_server_fault(text) from public;
revoke create on schema mutations from app_mutator;

create or replace function mutations.apply(p_envelope jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_name text;
  v_version integer;
  v_args jsonb;
  v_hash text;
  v_client jsonb;
  v_issued timestamptz;
  v_fn text;
  v_reg public.mutation_versions%rowtype;
  v_prior public.client_mutations%rowtype;
  v_data jsonb;
  v_state text;
  v_msg text;
  v_detail text;
  v_code text;
begin
  if v_uid is null then
    raise exception using errcode = '42501', message = 'authentication required';
  end if;

  if jsonb_typeof(p_envelope) is distinct from 'object'
     or jsonb_typeof(p_envelope -> 'mutation_id') is distinct from 'string'
     or jsonb_typeof(p_envelope -> 'name') is distinct from 'string'
     or jsonb_typeof(p_envelope -> 'version') is distinct from 'number'
     or jsonb_typeof(p_envelope -> 'args') is distinct from 'object'
     or (p_envelope ? 'client' and jsonb_typeof(p_envelope -> 'client') is distinct from 'object')
     or (p_envelope ? 'issued_at' and jsonb_typeof(p_envelope -> 'issued_at') is distinct from 'string') then
    return jsonb_build_object('status', 'rejected', 'code', 'invalid_envelope', 'replayed', false);
  end if;
  begin
    v_id := (p_envelope ->> 'mutation_id')::uuid;
    v_version := (p_envelope ->> 'version')::integer;
    v_issued := (p_envelope ->> 'issued_at')::timestamptz;
  exception when others then
    return jsonb_build_object('status', 'rejected', 'code', 'invalid_envelope', 'replayed', false);
  end;
  if (p_envelope -> 'version')::numeric <> v_version then
    return jsonb_build_object('status', 'rejected', 'code', 'invalid_envelope', 'replayed', false);
  end if;
  v_name := p_envelope ->> 'name';
  v_args := p_envelope -> 'args';
  v_hash := md5(v_args::text);
  v_client := p_envelope -> 'client';

  -- Two deliveries of one mutation (a retry racing a slow first attempt)
  -- serialize here, so the second reads the first's ledger row.
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':' || v_id::text, 0));

  select * into v_prior
    from public.client_mutations c
   where c.user_id = v_uid and c.mutation_id = v_id;
  if found then
    if v_prior.name <> v_name
       or (v_prior.args_hash is not null and v_prior.args_hash <> v_hash) then
      -- Not cached: the stored result belongs to the other write.
      return jsonb_build_object('status', 'rejected', 'code', 'mutation_id_reused',
        'message', 'This mutation id was already used for a different write.',
        'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
    end if;
    return jsonb_strip_nulls(jsonb_build_object(
      'status', v_prior.status, 'mutation_id', v_id, 'name', v_prior.name,
      'version', v_prior.version, 'code', v_prior.code,
      'message', case when v_prior.status = 'rejected' then v_prior.result ->> 'message' end,
      'data', case when v_prior.status = 'accepted' then v_prior.result end,
      'replayed', true));
  end if;

  select * into v_reg from public.mutation_versions r where r.name = v_name;
  if not found then
    return jsonb_build_object('status', 'unsupported', 'code', 'unknown_mutation',
      'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
  end if;
  if v_version < v_reg.min_version or v_version > v_reg.max_version then
    return jsonb_build_object('status', 'unsupported',
      'code', case when v_version < v_reg.min_version then 'version_too_old' else 'version_too_new' end,
      'min_version', v_reg.min_version, 'max_version', v_reg.max_version,
      'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
  end if;
  v_fn := format('mutations.%I(uuid,jsonb)', v_name || '_v' || v_version);
  if to_regprocedure(v_fn) is null then
    -- A registry row without its function is a server bug, not the client's.
    return jsonb_build_object('status', 'unsupported', 'code', 'not_implemented',
      'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
  end if;

  begin
    execute format('select mutations.%I($1, $2)', v_name || '_v' || v_version)
      into v_data using v_id, v_args;
  exception
    when sqlstate 'MRTRY' then
      return jsonb_build_object('status', 'retry', 'code', sqlerrm,
        'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
    when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_detail = pg_exception_detail;
      if mutations.is_transient(v_state) or mutations.is_server_fault(v_state) then
        -- Not ledgered: a transient error or a server bug says nothing about
        -- the write, and the same id must be able to succeed later.
        return jsonb_build_object('status', 'retry', 'code', v_state, 'message', v_msg,
          'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
      end if;
      if v_state = 'MRREJ' then
        v_code := v_msg;
        v_msg := coalesce(nullif(v_detail, ''), v_msg);
      else
        v_code := v_state;
      end if;
      insert into public.client_mutations
        (user_id, mutation_id, name, version, status, code, result, client, issued_at, args_hash)
      values
        (v_uid, v_id, v_name, v_version, 'rejected', v_code,
         jsonb_build_object('message', v_msg), v_client, v_issued, v_hash);
      return jsonb_build_object('status', 'rejected', 'code', v_code, 'message', v_msg,
        'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
  end;

  v_data := coalesce(v_data, '{}'::jsonb);
  insert into public.client_mutations
    (user_id, mutation_id, name, version, status, code, result, client, issued_at, args_hash)
  values
    (v_uid, v_id, v_name, v_version, 'accepted', null, v_data, v_client, v_issued, v_hash);
  return jsonb_build_object('status', 'accepted', 'mutation_id', v_id, 'name', v_name,
    'version', v_version, 'data', v_data, 'replayed', false);
end
$$;
