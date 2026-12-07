-- Native M2 contract foundation (ST-88, native spec section 4 "The envelope
-- and server side"). Every client write becomes a named, versioned mutation
-- validated server-side in one transaction. This migration adds the machinery
-- only; the first mutations are 20261207010100. Nothing is revoked from
-- `authenticated` here: closing the direct-write doors is M5.
--
-- The grants problem. Once M5 revokes table writes from `authenticated`, an
-- invoker function cannot write, and a definer function in `public` would
-- break the empty definer allowlist (validate-db DB-13). So mutation functions
-- live in the NON-public `mutations` schema and are owned by `app_mutator`:
--   * NOLOGIN, not superuser, not BYPASSRLS, owns no table: RLS still applies
--     inside every mutation, against auth.uid() read from the request's JWT.
--   * a member of `authenticated`. That is how the policies written `to
--     authenticated` apply to it, and how it reaches auth.uid(): a migration
--     run as `postgres` cannot grant anything on the `auth` schema to a new
--     role directly (Supabase owns it), membership is the supported route.
--   * direct grants on exactly the tables its mutations touch, so the M5
--     revoke from `authenticated` does not take the mutations down with it.
-- docs/decisions.md 2026-12-07 records this as an amendment to the definer
-- rule, and validate-db asserts the role's exact privileges.

-- Roles are cluster-wide: a local `supabase db reset` replays this against a
-- cluster where the role already exists.
do $$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'app_mutator') then
    create role app_mutator nologin;
  end if;
end
$$;

grant authenticated to app_mutator;
-- ALTER ... OWNER TO needs the migrating role to be able to act as the new
-- owner.
grant app_mutator to current_user;

create schema mutations;
revoke all on schema mutations from public;
grant usage on schema mutations to authenticated, app_mutator;
-- Only while this migration hands its functions to app_mutator (ALTER OWNER
-- requires the new owner to hold CREATE on the schema); revoked at the end.
grant create on schema mutations to app_mutator;

-- --- the version registry ---------------------------------------------------
-- What the server publishes: per mutation name, the oldest and newest version
-- it accepts. Every version in [min_version, max_version] has a function
-- mutations.<name>_v<version>(uuid, jsonb) (validate-db asserts it). The
-- minimum moves only after the build that no longer sends it is on TestFlight
-- or the App Store; an older client holds its entries and asks for an update.
create table public.mutation_versions (
  name        text primary key check (name ~ '^[a-z][a-z0-9_]{0,48}$'),
  min_version integer not null check (min_version >= 1),
  max_version integer not null,
  mode        text not null check (mode in ('queued', 'online')),
  check (max_version >= min_version)
);
alter table public.mutation_versions enable row level security;
create policy mutation_versions_select on public.mutation_versions
  for select to authenticated using (true);
revoke all on public.mutation_versions from anon, authenticated;
grant select on public.mutation_versions to authenticated, app_mutator;

-- --- the ledger ---------------------------------------------------------------
-- One row per FINAL result, committed in the same transaction as the data it
-- describes. Its arrival through sync is the watermark that drops a
-- mutation's local overlay (spec section 4), so it carries created_at for the
-- 30-day stream and an index to serve it. `retry` is never stored: a replay of
-- a retried mutation runs again. A rejection caused by a server bug that is
-- later fixed is cleared by an operator migration so the replay succeeds.
create table public.client_mutations (
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  mutation_id uuid not null,
  name        text not null,
  version     integer not null,
  status      text not null check (status in ('accepted', 'rejected')),
  code        text,
  result      jsonb not null default '{}'::jsonb,
  client      jsonb,
  issued_at   timestamptz,
  created_at  timestamptz not null default now(),
  primary key (user_id, mutation_id),
  check ((status = 'rejected') = (code is not null))
);
create index client_mutations_user_created
  on public.client_mutations (user_id, created_at desc);
alter table public.client_mutations enable row level security;
create policy client_mutations_select on public.client_mutations
  for select to authenticated using (user_id = auth.uid());
-- The owner INSERT policy of the spec, narrowed: only the mutation path may
-- write a result. A token holder writing a ledger row directly could make a
-- mutation id read as already accepted without the data ever landing.
create policy client_mutations_insert on public.client_mutations
  for insert to app_mutator with check (user_id = auth.uid());
revoke all on public.client_mutations from anon, authenticated;
grant select on public.client_mutations to authenticated;
grant select, insert on public.client_mutations to app_mutator;

-- --- the dispatcher ---------------------------------------------------------
-- Errors a replay of the same bytes could get past: never cached. Statement
-- timeouts (57014) are not catchable by WHEN OTHERS and surface as an HTTP
-- error, which the client also retries.
create function mutations.is_transient(p_sqlstate text)
returns boolean
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select left(p_sqlstate, 2) in ('08', '40', '53', '57', '58', 'XX')
      or p_sqlstate in ('55P03', '55006');
$$;

-- The response every client sees:
--   {status: accepted|rejected|retry|unsupported, mutation_id, name, version,
--    code?, message?, data?, replayed}
-- accepted/rejected are final and ledgered; retry and unsupported are not.
-- A mutation function returns its jsonb data, or raises:
--   MRREJ  a semantic rejection, MESSAGE is the code, DETAIL the explanation
--   MRTRY  try again later (e.g. parent_missing: its parent may still be in
--          the client's queue); never cached
--   any other SQLSTATE: rejected with that code, unless is_transient().
create function mutations.apply(p_envelope jsonb)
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
  v_client := p_envelope -> 'client';

  -- Two deliveries of one mutation (a retry racing a slow first attempt)
  -- serialize here, so the second reads the first's ledger row.
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':' || v_id::text, 0));

  select * into v_prior
    from public.client_mutations c
   where c.user_id = v_uid and c.mutation_id = v_id;
  if found then
    if v_prior.name <> v_name then
      -- Not cached: the stored result belongs to the other mutation.
      return jsonb_build_object('status', 'rejected', 'code', 'mutation_id_reused',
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
      if mutations.is_transient(v_state) then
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
        (user_id, mutation_id, name, version, status, code, result, client, issued_at)
      values
        (v_uid, v_id, v_name, v_version, 'rejected', v_code,
         jsonb_build_object('message', v_msg), v_client, v_issued);
      return jsonb_build_object('status', 'rejected', 'code', v_code, 'message', v_msg,
        'mutation_id', v_id, 'name', v_name, 'version', v_version, 'replayed', false);
  end;

  v_data := coalesce(v_data, '{}'::jsonb);
  insert into public.client_mutations
    (user_id, mutation_id, name, version, status, code, result, client, issued_at)
  values
    (v_uid, v_id, v_name, v_version, 'accepted', null, v_data, v_client, v_issued);
  return jsonb_build_object('status', 'accepted', 'mutation_id', v_id, 'name', v_name,
    'version', v_version, 'data', v_data, 'replayed', false);
end
$$;

-- The one door PostgREST sees: `rpc('apply_mutation', {p_envelope})`. SECURITY
-- INVOKER, so it adds nothing to the public definer allowlist, and the
-- `mutations` schema never needs exposing in the API settings.
create function public.apply_mutation(p_envelope jsonb)
returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog, pg_temp
as $$ select mutations.apply(p_envelope) $$;

alter function mutations.is_transient(text) owner to app_mutator;
alter function mutations.apply(jsonb) owner to app_mutator;

revoke all on function mutations.is_transient(text) from public;
revoke all on function mutations.apply(jsonb) from public;
grant execute on function mutations.apply(jsonb) to authenticated;
revoke all on function public.apply_mutation(jsonb) from public, anon;
grant execute on function public.apply_mutation(jsonb) to authenticated;

revoke create on schema mutations from app_mutator;
