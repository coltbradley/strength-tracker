-- Direct writes, counted by role, and a minimum build that can refuse them.
-- ST-118 item 4; steps 2 and 3 of
-- docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md.
--
-- M5 revokes the apps' table writes. Before that, two things have to be known
-- and one has to be possible:
--   * which tables `authenticated` still writes itself, and from which build.
--     pg_stat_user_tables cannot say: it counts every role, so MCP, the sync
--     and the mutations themselves would hide the answer;
--   * a build too old to know the mutations must be told so, on UPDATE and
--     DELETE as well as INSERT.
--
-- One BEFORE STATEMENT trigger on every table `authenticated` can write does
-- both. Its WHEN clause reads the role that runs the statement: a mutation
-- runs as `app_mutator`, MCP and the functions as `service_role`, a foreign
-- key's cascade as the table's owner, and none of them fires it. A SECURITY
-- INVOKER function called by the app does, because M5 closes those too.
--
-- Nothing is refused by this migration. The minimum is null, which is off.

-- Its own schema, because `mutations` holds only what `app_mutator` owns
-- (validate-db), and a client role may use that one. No role may use this.
create schema rollout;
revoke all on schema rollout from public;

-- One row per direct statement. A log and not a counter: a counter row would
-- be locked until each writer commits, and two people logging sets could then
-- wait on each other, or deadlock. No user id and no content, on purpose: the
-- question is which build and which table, never who.
create table rollout.direct_writes (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  table_name text not null,
  op         text not null check (op in ('INSERT', 'UPDATE', 'DELETE')),
  -- As the client names itself, so a claim, not a fact. Null: a build from
  -- before it named itself, or one that never has (the iPhone app today).
  app        text,
  build      text,
  built      timestamptz
);
create index direct_writes_at on rollout.direct_writes (at);

create table rollout.direct_write_policy (
  only_row      boolean primary key default true check (only_row),
  -- A direct write from a build made before this, or from one that does not
  -- say when it was made, is refused. Null: no direct write is refused.
  minimum_built timestamptz
);
insert into rollout.direct_write_policy default values;

alter table rollout.direct_writes enable row level security;
alter table rollout.direct_write_policy enable row level security;
revoke all on rollout.direct_writes, rollout.direct_write_policy
  from public, anon, authenticated, service_role;

-- The parameter `p_key` of the X-Client-Info header (`sdk/1; app=x; build=y`),
-- or null. Anything outside a plain version's characters is null too: this is
-- text a client chose.
create function rollout.client_info(p_key text)
returns text
language plpgsql
stable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_part text;
begin
  foreach v_part in array string_to_array(coalesce(
    nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-client-info', ''), ';') loop
    if split_part(btrim(v_part), '=', 1) = p_key then
      return substring(btrim(v_part) from '^[a-z]+=([A-Za-z0-9.+:_-]{1,64})$');
    end if;
  end loop;
  return null;
exception when others then
  return null;
end
$$;

create function rollout.on_direct_write()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_built   timestamptz;
  v_minimum timestamptz;
begin
  begin
    v_built := rollout.client_info('built')::timestamptz;
  exception when others then
    v_built := null;
  end;

  select p.minimum_built into v_minimum from rollout.direct_write_policy p;
  if v_minimum is not null and (v_built is null or v_built < v_minimum) then
    -- 42501 because every build ever shipped parks it with Retry offered and
    -- keeps the queue moving (outbox.ts, classify and deadKind). The wording
    -- must not say "row-level security", which one op reads as "drop it".
    raise exception 'This version of the app is too old to sync. Update it, then retry: what you logged is still on this device.'
      using errcode = '42501';
  end if;

  -- A count is never worth a set: if it cannot be written, the write goes on.
  begin
    insert into rollout.direct_writes (table_name, op, app, build, built)
    values (tg_table_name, tg_op, rollout.client_info('app'), rollout.client_info('build'), v_built);
  exception when others then
    raise warning 'direct write to % not counted: % %', tg_table_name, sqlstate, sqlerrm;
  end;
  return null;
end
$$;

-- For a migration that lets `authenticated` write a new table: call this in it.
-- validate-db fails when one is missing.
create function rollout.watch_direct_writes(p_table regclass)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  execute format(
    'create or replace trigger aa_direct_write before insert or update or delete on %s '
    'for each statement when (current_user = ''authenticated'') execute function rollout.on_direct_write()',
    p_table);
end
$$;

-- 120 days: the plan asks for 14 quiet days in a row, with room to look back.
create function rollout.purge_direct_writes()
returns bigint
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_n bigint;
begin
  delete from rollout.direct_writes d where d.at < now() - interval '120 days';
  get diagnostics v_n = row_count;
  return v_n;
end
$$;

revoke all on function
  rollout.client_info(text),
  rollout.on_direct_write(),
  rollout.watch_direct_writes(regclass),
  rollout.purge_direct_writes()
from public, anon, authenticated, service_role;

-- Every table `authenticated` can write today, by oid (see the M5 readiness
-- check in scripts/validate-db.mjs for why not by name).
do $$
declare
  t regclass;
begin
  for t in
    select c.oid::regclass from pg_class c
    where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
      and (has_any_column_privilege('authenticated', c.oid, 'insert')
        or has_any_column_privilege('authenticated', c.oid, 'update')
        or has_table_privilege('authenticated', c.oid, 'delete'))
  loop
    perform rollout.watch_direct_writes(t);
  end loop;
end
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('direct-writes-purge')
      where exists (select 1 from cron.job where jobname = 'direct-writes-purge');
    perform cron.schedule('direct-writes-purge', '35 4 * * *', 'select rollout.purge_direct_writes()');
  end if;
end
$$;
