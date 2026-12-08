-- ST-150 (audit 2026-12-08 C-2): a missing PRIVILEGE inside a mutation is a
-- server fault, never a ledgered refusal.
--
-- `mutations.is_server_fault` (20261207070000) took the SQLSTATE alone and
-- excluded 42501, "the policy judging the caller". But 42501 is two different
-- things:
--   (a) the engine refusing the SERVER's own code a privilege: "permission
--       denied for table set_voids", "... for function ...", "... for schema
--       ...", "must be owner of ...". A deploy fault. Once M5 revokes the
--       direct table grants from `authenticated`, any mutation path that
--       reaches a table, column, sequence or function `app_mutator` holds no
--       grant on (a new trigger reading a new table) fails this way, for every
--       client, until a migration adds the grant.
--   (b) a verdict about THIS request: a row-level security policy refusing the
--       row ("new row violates row-level security policy for table ...", which
--       is how ST-137, 20261208020000, refuses a set naming another user's
--       private exercise, the same answer a direct write gets), or this
--       repo's own code refusing it with `raise ... using errcode = '42501'`
--       ("planned workout not found", "not authorized for this planned
--       workout", "only the athlete ...").
-- Read as (b), a case of (a) was ledgered in `client_mutations` as
-- rejected/42501 and replayed to the same mutation id as rejected even after
-- the grant was fixed: every phone that hit it would hold a dead write
-- (probed in PGlite: revoke, void_set rejected 42501; re-grant; the same id
-- still rejected, `replayed: true`). Masked today only because `app_mutator`
-- inherits `authenticated`'s write grants.
--
-- The discriminator. A 42501 is a VERDICT when either:
--   * its message says a row-level security policy was violated
--     (`violates row-level security policy`: the INSERT/UPDATE WITH CHECK,
--     ON CONFLICT and MERGE forms all carry it), or
--   * it was raised by a PL/pgSQL RAISE: the innermost line of
--     PG_EXCEPTION_CONTEXT is "PL/pgSQL function <f> line <n> at RAISE".
-- Any other 42501 is the engine refusing a privilege: a server fault, answered
-- `retry` with code 42501 and never ledgered, so the same mutation id (or the
-- fresh one the PWA's Retry gives it) runs for real once the grant is fixed.
--
-- Why that way round, and not "42501 whose message starts with 'permission
-- denied' is a fault" (the audit's sketch):
--   * The verdict side is a closed set this repository owns: RLS policies and
--     our own RAISEs. The privilege side is the engine's, and open: "permission
--     denied for <every object kind>", "must be owner of ...", "must be able to
--     SET ROLE ...", "cannot set parameter ... within security-definer
--     function", worded differently across Postgres majors. A message
--     allowlist that missed one would ledger it, the data-loss direction.
--   * A deliberate refusal is recognised by HOW it was raised, not by what it
--     says, so a future `raise ... '42501' message 'permission denied: ...'`
--     is still a verdict.
--   * Misreading fails safe. Both tests read English text (lc_messages is C
--     on Supabase and in PGlite). If either stopped matching, a verdict would
--     be answered `retry` and NOT ledgered: the write is still refused, the
--     client still holds it, nothing is lost. The other way round (a fault
--     ledgered) is the bug being fixed. validate-db pins all three kinds on
--     real mutation paths, so a format change in a Postgres upgrade is a red
--     test, not a silent drift.
--   * Not "catch privilege errors at a narrower point": the paths that can
--     fault are every statement, trigger and policy subquery a mutation
--     reaches, including ones a later PR adds. The dispatcher is the one place
--     that sees all of them.
-- A re-throw must stay a bare `raise;`, which keeps the original error's
-- context (so a re-thrown privilege error is still a fault); wrapping it in a
-- new `raise ... using errcode = '42501'` makes it a verdict on purpose.
--
-- The other classes are unchanged from 20261207070000: class 42 except 42501,
-- 0A, 38, 39, 2F, and P0 except P0001/P0002 are server faults by SQLSTATE
-- alone.
--
-- What a client sees. A privilege fault is `retry` with code 42501, which no
-- earlier server ever sent (it ledgered 42501 as `rejected`). The PWA
-- transport reads it as the direct write reads the same missing grant (403,
-- 42501): dead, so it does not stall the writes behind it, and 'blocked', so
-- OutboxSheet offers Retry (pwa/src/lib/mutationTransport.ts). A verdict is
-- unchanged: `rejected/42501`, ledgered, the same 403 to the PWA.
--
-- Rows already ledgered as rejected/42501 are not rewritten: this cannot tell
-- an old privilege fault from a verdict after the fact (the context was never
-- stored), and none can exist yet, since `app_mutator` has held every write
-- grant `authenticated` holds since the mutations shipped.

-- Owned by app_mutator like is_transient; ALTER OWNER needs the new owner to
-- hold CREATE on the schema, granted for this block only.
grant create on schema mutations to app_mutator;
create function mutations.is_server_fault(p_sqlstate text, p_message text, p_context text)
returns boolean
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select case
    when p_sqlstate = '42501' then
      not (coalesce(p_message, '') like '%violates row-level security policy%'
           or split_part(coalesce(p_context, ''), E'\n', 1) ~ ' at RAISE$')
    else (left(p_sqlstate, 2) = '42')
      or left(p_sqlstate, 2) in ('0A', '38', '39', '2F')
      or (left(p_sqlstate, 2) = 'P0' and p_sqlstate not in ('P0001', 'P0002'))
  end;
$$;
alter function mutations.is_server_fault(text, text, text) owner to app_mutator;
revoke all on function mutations.is_server_fault(text, text, text) from public;
revoke create on schema mutations from app_mutator;

-- Starts from 20261207070000's definition, the live one; the only change is
-- that the handler reads PG_EXCEPTION_CONTEXT and passes the message and the
-- context to is_server_fault.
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
  v_context text;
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
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text,
        v_detail = pg_exception_detail, v_context = pg_exception_context;
      if mutations.is_transient(v_state) or mutations.is_server_fault(v_state, v_msg, v_context) then
        -- Not ledgered: a transient error or a server bug (a missing grant
        -- included) says nothing about the write, and the same id must be
        -- able to succeed later.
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

-- The SQLSTATE-only form has no caller left; keeping it would leave a second,
-- weaker answer to the same question in the schema.
drop function mutations.is_server_fault(text);
