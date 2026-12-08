-- Native sync, read half (ST-136; decision 2026-12-08 in docs/decisions.md).
-- The client contract is docs/superpowers/specs/2026-12-08-sync-pull-contract.md.
--
-- What this adds: a trigger-fed, compacted per-user change log. sync.changes
-- holds ONE entry per (recipient, table, primary key): the latest transaction
-- that touched that row for that recipient. It names WHO to tell and WHICH
-- row, never the row's data. The pull (next migration) is SECURITY INVOKER
-- and reads the current row through RLS, so RLS stays the only read
-- boundary: an entry routed to the wrong user can leak at most a key, and the
-- row it names comes back as a tombstone because RLS hides it. A hard delete
-- needs no stored tombstone: the entry outlives the row, and the pull says
-- "gone".
--
-- Productionised from the spike (tag archive/spike/native-sync-server,
-- spikes/native-sync/sql/20_changelog.sql). Differences from the spike:
--   * capture is a STATEMENT trigger per event with transition tables and a
--     generated, plan-cached function per table (the spike was a row trigger
--     with generic jsonb routing): a bulk statement costs one insert into the
--     log, a single-row write costs about the same as before;
--   * composite keys are encoded as a JSON array of text, so no key value
--     can collide with another by containing the separator;
--   * entries carry changed_at, for the retention prune (next migration);
--   * every table in public is classified here or in sync.never_sync, and
--     validate-db fails on one that is in neither;
--   * every stream has a schema version that cursors carry, and its shape is
--     recorded, so a later column change has to say whether devices re-pull
--     (sync.stream_changed; validate-db fails until it does).
--
-- Writes are untouched: they stay on mutations.apply (and the PWA's direct
-- writes until it moves). Nothing here writes any table but sync.changes.

create schema sync;
revoke all on schema sync from public;
grant usage on schema sync to authenticated, service_role;

comment on schema sync is
  'Native sync, read half (ST-136): compacted per-user change log, the table '
  'registry and sync.pull. Client contract: '
  'docs/superpowers/specs/2026-12-08-sync-pull-contract.md.';

-- The recipient for rows everyone may read (app_config, seeded exercises).
create function sync.everyone() returns uuid
language sql immutable parallel safe
set search_path = pg_catalog
as $$ select '00000000-0000-0000-0000-000000000000'::uuid $$;
revoke all on function sync.everyone() from public;
grant execute on function sync.everyone() to authenticated, service_role;

create sequence sync.change_seq;

create table sync.changes (
  user_id    uuid        not null,   -- recipient; sync.everyone() for global rows
  tbl        text        not null,
  pk         text        not null,   -- see sync.key_expr: text, or a JSON array of text
  txid       xid8        not null,   -- the writing transaction; the watermark compares this
  seq        bigint      not null,   -- tie-break inside a transaction, keyset order
  changed_at timestamptz not null default now(),
  primary key (user_id, tbl, pk)
);
-- The pull's keyset: one user's entries in (txid, seq) order.
create index changes_cursor on sync.changes (user_id, txid, seq);
-- The prune's scan: oldest first.
create index changes_changed_at on sync.changes (changed_at);

comment on table sync.changes is
  'One entry per (recipient, table, key): the last transaction that touched '
  'that row for that recipient. No row data. Never written by a client; '
  'written by the capture triggers (sync.cap_*) and pruned by sync.prune.';

alter table sync.changes enable row level security;
create policy changes_select on sync.changes for select to authenticated
  using (user_id = (select auth.uid()) or user_id = sync.everyone());
grant select on sync.changes to authenticated;

-- The streams, each with a schema version. A cursor carries the version of
-- the streams it covers (the pull, next migration), so bumping a stream's
-- version makes every device re-pull that stream and nothing else. `shape` is
-- a digest of what the stream returns (its tables, their shipped columns and
-- types, keys, filters), recorded by sync.stream_changed; validate-db fails
-- while a stream's live shape differs from the recorded one, so a migration
-- that changes a synced table's columns must decide whether devices re-pull.
-- Why it matters: `alter table ... add column ... default` touches no row and
-- writes no change entry, so without a re-pull devices keep rows without it.
create table sync.streams (
  stream     text primary key,
  version    integer     not null default 1 check (version > 0),
  shape      text        not null default '',
  reason     text        not null default 'created',
  changed_at timestamptz not null default now()
);
comment on table sync.streams is
  'The sync streams, their schema version (in every cursor; a bump re-pulls '
  'the stream) and the shape digest last recorded by sync.stream_changed.';
grant select on sync.streams to authenticated;
insert into sync.streams (stream) values
  ('my_config'), ('my_plan'), ('my_training'), ('my_body'), ('my_prefs'),
  ('my_mutations'), ('my_endurance'), ('library');

-- What syncs and how. A table NOT here never leaves the server through sync.
create table sync.tables (
  tbl         text primary key,
  stream      text   not null references sync.streams (stream),
  scope       text   not null check (scope in ('owner', 'global', 'exercise')),
  pk_cols     text[] not null,
  exclude     text[] not null default '{}',     -- columns that never ship
  row_filter  text   not null default 'true',   -- a row failing it is a tombstone
  fetch_sql   text   not null,                  -- generated by sync.register
  visible_sql text   not null                   -- generated; used by sync.prune
);
comment on table sync.tables is
  'The sync registry: one row per synced table, its stream (the client''s '
  'priority group), how its rows are routed, columns that never ship and the '
  'stream predicate. Rows are generated by sync.register; edit through it.';
grant select on sync.tables to authenticated;

-- Tables in public that never sync, each with its reason. Every public table
-- is in exactly one of sync.tables and sync.never_sync (validate-db).
create table sync.never_sync (
  tbl    text primary key,
  reason text not null
);
grant select on sync.never_sync to authenticated;

insert into sync.never_sync (tbl, reason) values
  ('coach_usage',                   'holds prompt and response text'),
  ('mcp_tokens',                    'token digests'),
  ('integration_credentials',       'service-role only secrets'),
  ('integration_tokens',            'OAuth tokens'),
  ('ingest_devices',                'device token digests'),
  ('push_config',                   'server push keys'),
  ('push_subscriptions',            'web push endpoints; native uses APNs'),
  ('push_subscription_revocations', 'web push bookkeeping'),
  ('rest_alerts',                   'server-side rest timer delivery queue'),
  ('rest_alert_deliveries',         'server-side rest timer delivery receipts'),
  ('report_prompts',                'server-side prompt scheduling'),
  ('coach_access',                  'server-side coach gate; the coach is called online'),
  ('feedback',                      'bug reports read by the maintainer, not the app'),
  ('plan_creation_receipts',        'MCP idempotency receipts'),
  ('exercise_owners',               'routing only: it decides who receives a custom exercise'),
  ('valid_time_zones',              'static IANA list; the device has its own tz database'),
  ('activity_streams',              'per-second samples, fetched on demand, never synced');

-- ---------------------------------------------------------------------------
-- Key encoding. One column: the value as text (uuid lower-case, date
-- YYYY-MM-DD, integer as digits). Several: a JSON array of the values as
-- text, so "a|b" in one column can never equal another row's key. The text
-- comes from to_jsonb, not ::text: a date's ::text follows the session's
-- DateStyle, so a writer on 'SQL, MDY' would record a key the pull (on ISO)
-- never matches. JSON output is ISO whatever the session says. A timestamptz
-- key would still follow TimeZone; none is registered, and one needs this
-- revisited first.
create function sync.key_expr(p_cols text[], p_alias text) returns text
language sql immutable
set search_path = pg_catalog
as $$
  select case when cardinality(p_cols) = 1
    then format('(to_jsonb(%I.%I) #>> ''{}'')', p_alias, p_cols[1])
    else format('jsonb_build_array(%s)::text',
                (select string_agg(format('(to_jsonb(%I.%I) #>> ''{}'')', p_alias, c), ', ' order by i)
                   from unnest(p_cols) with ordinality u(c, i)))
  end
$$;
revoke all on function sync.key_expr(text[], text) from public;

-- Who receives a row of a table with this scope, as an expression over alias
-- x: the owner, everyone, or (exercises) everyone for a seeded/curated/edited
-- row and the one owner for a custom row.
create function sync.recipient_expr(p_scope text) returns text
language sql immutable
set search_path = pg_catalog
as $$
  select case p_scope
    when 'owner'  then 'x.user_id'
    when 'global' then 'sync.everyone()'
    when 'exercise' then
      '(case when x.source is distinct from ''custom'' then sync.everyone() '
      'else (select eo.user_id from public.exercise_owners eo where eo.exercise_id = x.id) end)'
  end
$$;
revoke all on function sync.recipient_expr(text) from public;

-- Ping: one Realtime Broadcast per recipient per transaction, with no data.
-- On Supabase realtime.send() inserts into realtime.messages and the Realtime
-- server fans it out AFTER COMMIT to subscribers whose JWT passes the
-- realtime.messages RLS for the topic (policy below). realtime.send swallows
-- its own errors as a WARNING, so a Realtime outage never fails a write.
-- Where Realtime does not exist (PGlite validation, a bare Postgres) this is
-- a no-op. The ping only says "pull now": the pull is the boundary.
create function sync.ping(p_user uuid) returns void
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_guc text := 'sync.pinged_' || replace(p_user::text, '-', '');
  v_xid text := pg_current_xact_id()::text;
begin
  if current_setting(v_guc, true) is not distinct from v_xid then
    return;
  end if;
  perform set_config(v_guc, v_xid, true);
  if to_regprocedure('realtime.send(jsonb,text,text,boolean)') is not null then
    execute 'select realtime.send($1, $2, $3, true)'
      using '{}'::jsonb, 'changed',
            case when p_user = sync.everyone() then 'sync:library' else 'sync:' || p_user::text end;
  end if;
end
$$;
revoke all on function sync.ping(uuid) from public;

-- Records entries for (recipient, key) pairs and pings each recipient once.
-- Called only by the generated capture functions (definer, owned by the
-- migration role); not executable by any client role.
create function sync.record(p_tbl text, p_users uuid[], p_keys text[]) returns void
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_user uuid;
begin
  if p_users is null or cardinality(p_users) = 0 then
    return;
  end if;
  -- Compaction only ever moves an entry FORWARD in (txid, seq). A transaction
  -- with a lower xid that writes a row after a higher-xid one committed keeps
  -- the higher txid: moving the entry back could put it behind a pull round's
  -- scan while the round is running, so a round that began after the row's
  -- earlier writer committed would end without the row (read-your-writes,
  -- and the ledger rule of contract section 3, would fail). The watermark
  -- still holds: whoever records during a round records txid >= its own xid,
  -- which is >= the round's nw, so the next round reads it.
  insert into sync.changes as c (user_id, tbl, pk, txid, seq, changed_at)
  select x.u, p_tbl, x.k, pg_current_xact_id(), nextval('sync.change_seq'), now()
    from (select distinct u, k from unnest(p_users, p_keys) as y(u, k) where u is not null and k is not null) x
  on conflict (user_id, tbl, pk) do update
    set txid = greatest(c.txid, excluded.txid),
        -- nextval ran before the conflict wait, so excluded.seq can be lower
        -- than the stored one: only a later txid may take a lower seq.
        seq = case when excluded.txid > c.txid then excluded.seq else greatest(c.seq, excluded.seq) end,
        changed_at = excluded.changed_at;
  for v_user in select distinct u from unnest(p_users) u where u is not null loop
    perform sync.ping(v_user);
  end loop;
end
$$;
revoke all on function sync.record(text, uuid[], text[]) from public;

-- ---------------------------------------------------------------------------
-- Registration: writes the sync.tables row, generates the table's capture
-- function and its three statement triggers, and backfills entries for the
-- rows that already exist. Re-running it for a table replaces all of that.
create function sync.register(p_tbl text, p_stream text, p_scope text, p_pk text[],
                              p_exclude text[] default '{}', p_filter text default 'true')
returns void
language plpgsql
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_rel   regclass := ('public.' || quote_ident(p_tbl))::regclass;
  v_key_t text := sync.key_expr(p_pk, 't');
  v_key_x text := sync.key_expr(p_pk, 'x');
  v_recip text;   -- recipient expression over alias x
  v_match text;   -- "t's key is one of $1"
  v_vis   text;   -- "row c.pk is visible to c.user_id"
  v_types text[];
  v_fn    text := format('sync.%I', 'cap_' || p_tbl);
begin
  if p_scope not in ('owner', 'global', 'exercise') then
    raise exception 'sync.register: unknown scope %', p_scope;
  end if;
  select array_agg(format_type(a.atttypid, a.atttypmod) order by u.i) into v_types
    from unnest(p_pk) with ordinality u(c, i)
    join pg_attribute a on a.attrelid = v_rel and a.attname = u.c and not a.attisdropped;
  if cardinality(v_types) is distinct from cardinality(p_pk) then
    raise exception 'sync.register: % has no column among %', p_tbl, p_pk;
  end if;

  v_recip := sync.recipient_expr(p_scope);

  -- Index-friendly key match for the pull. One column: = any(typed array).
  -- Several: join the decoded JSON arrays back to typed columns.
  if cardinality(p_pk) = 1 then
    v_match := format('t.%I = any($1::%s[])', p_pk[1], v_types[1]);
  else
    v_match := format('(%s) in (select %s from (select k::jsonb j from unnest($1::text[]) k) d)',
      (select string_agg(format('t.%I', c), ', ' order by i) from unnest(p_pk) with ordinality u(c, i)),
      (select string_agg(format('(d.j->>%s)::%s', i - 1, v_types[i]), ', ' order by i)
         from unnest(p_pk) with ordinality u(c, i)));
  end if;

  v_vis := format('exists (select 1 from public.%I t where %s = c.pk and (%s) and %s)',
    p_tbl, v_key_t, p_filter,
    case p_scope
      when 'owner'  then 't.user_id = c.user_id'
      when 'global' then 'c.user_id = sync.everyone()'
      else '(case when t.source is distinct from ''custom'' then sync.everyone() '
           'else (select eo.user_id from public.exercise_owners eo where eo.exercise_id = t.id) end) = c.user_id'
    end);

  insert into sync.tables (tbl, stream, scope, pk_cols, exclude, row_filter, fetch_sql, visible_sql)
  values (p_tbl, p_stream, p_scope, p_pk, p_exclude, p_filter,
          format('select %s as k, to_jsonb(t) - $2::text[] as r from public.%I t where %s and (%s)',
                 v_key_t, p_tbl, v_match, p_filter),
          v_vis)
  on conflict (tbl) do update set
    stream = excluded.stream, scope = excluded.scope, pk_cols = excluded.pk_cols,
    exclude = excluded.exclude, row_filter = excluded.row_filter,
    fetch_sql = excluded.fetch_sql, visible_sql = excluded.visible_sql;

  -- The capture function. Statement level, transition tables n (new) and o
  -- (old). An UPDATE that left a row byte-identical records nothing; one that
  -- moved a row to another owner records it for both.
  execute format($f$
    create or replace function %1$s() returns trigger
    language plpgsql
    security definer
    set search_path = pg_catalog, pg_temp
    as $body$
    declare
      v_u uuid[];
      v_k text[];
    begin
      if tg_op = 'INSERT' then
        select array_agg(%2$s), array_agg(%3$s) into v_u, v_k from n x;
      elsif tg_op = 'DELETE' then
        select array_agg(%2$s), array_agg(%3$s) into v_u, v_k from o x;
      else
        select array_agg(d.u), array_agg(d.k) into v_u, v_k from (
          (select %2$s u, %3$s k, to_jsonb(x) j from n x
           except
           select %2$s, %3$s, to_jsonb(x) from o x)
          union
          (select %2$s, %3$s, to_jsonb(x) from o x
           except
           select %2$s, %3$s, to_jsonb(x) from n x)
        ) d;
      end if;
      perform sync.record(%4$L, v_u, v_k);
      return null;
    end
    $body$
  $f$, v_fn, v_recip, v_key_x, p_tbl);
  execute format('revoke all on function %s() from public', v_fn);

  execute format('drop trigger if exists zz_sync_ins on public.%I', p_tbl);
  execute format('drop trigger if exists zz_sync_upd on public.%I', p_tbl);
  execute format('drop trigger if exists zz_sync_del on public.%I', p_tbl);
  execute format('create trigger zz_sync_ins after insert on public.%I referencing new table as n '
                 'for each statement execute function %s()', p_tbl, v_fn);
  execute format('create trigger zz_sync_upd after update on public.%I referencing old table as o new table as n '
                 'for each statement execute function %s()', p_tbl, v_fn);
  execute format('create trigger zz_sync_del after delete on public.%I referencing old table as o '
                 'for each statement execute function %s()', p_tbl, v_fn);

  -- Backfill: every existing row gets an entry, in this transaction.
  perform sync.backfill(p_tbl);
end
$$;
revoke all on function sync.register(text, text, text, text[], text[], text) from public;

-- An entry for every existing row of a registered table that has none, in
-- the calling transaction. sync.register runs it; so does sync.rebase (next
-- migration), which rebuilds the whole log after a restore.
create function sync.backfill(p_tbl text) returns void
language plpgsql
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_scope text;
  v_pk    text[];
begin
  select t.scope, t.pk_cols into v_scope, v_pk from sync.tables t where t.tbl = p_tbl;
  if not found then
    raise exception 'sync.backfill: % is not registered', p_tbl;
  end if;
  execute format(
    'insert into sync.changes (user_id, tbl, pk, txid, seq, changed_at)
     select u, %1$L, k, pg_current_xact_id(), nextval(''sync.change_seq''), now()
       from (select %2$s u, %3$s k from public.%4$I x) b
      where u is not null
     on conflict (user_id, tbl, pk) do nothing',
    p_tbl, sync.recipient_expr(v_scope), sync.key_expr(v_pk, 'x'), p_tbl);
end
$$;
revoke all on function sync.backfill(text) from public;

-- The shape of what a stream returns: for each of its tables the key, scope,
-- excluded columns, stream predicate, and every shipped column with its type.
-- A digest, compared by validate-db with the one sync.stream_changed recorded.
create function sync.stream_shape(p_stream text) returns text
language sql stable
set search_path = pg_catalog
as $$
  select md5(coalesce(string_agg(x.d, E'\n' order by x.tbl), ''))
    from (
      select t.tbl,
             concat_ws('|', t.tbl, t.scope, t.pk_cols::text, t.exclude::text, t.row_filter,
               (select string_agg(a.attname::text || ' ' || format_type(a.atttypid, a.atttypmod), ',' order by a.attname)
                  from pg_attribute a
                 where a.attrelid = ('public.' || quote_ident(t.tbl))::regclass
                   and a.attnum > 0 and not a.attisdropped
                   and not (a.attname::text = any (t.exclude)))) d
        from sync.tables t
       where t.stream = p_stream
    ) x
$$;
revoke all on function sync.stream_shape(text) from public;

-- Every migration that changes what a stream returns ends with this call:
-- a column added, dropped, renamed or retyped on a synced table, a table
-- registered, or a filter or exclusion changed. p_repull says whether devices
-- must re-pull the stream (bumps its version, so every cursor covering it
-- answers reset): true when existing rows changed without a change entry (a
-- column added with a default, a type rewrite, a narrower filter); false when
-- an incremental pull already delivers the change (a new table, backfilled
-- above; a new nullable column with no default; an UPDATE-driven backfill).
create function sync.stream_changed(p_stream text, p_repull boolean, p_reason text) returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if p_repull is null or p_reason is null or btrim(p_reason) = '' then
    raise exception 'sync.stream_changed: say whether devices re-pull, and why';
  end if;
  update sync.streams s
     set shape = sync.stream_shape(p_stream),
         version = s.version + case when p_repull then 1 else 0 end,
         reason = p_reason, changed_at = now()
   where s.stream = p_stream;
  if not found then
    raise exception 'sync.stream_changed: unknown stream %', p_stream;
  end if;
end
$$;
revoke all on function sync.stream_changed(text, boolean, text) from public;

-- Ownership rows route a custom exercise; the ownership row itself never syncs.
create function sync.cap_exercise_owners() returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_u uuid[];
  v_k text[];
begin
  if tg_op = 'INSERT' then
    select array_agg(x.user_id), array_agg(x.exercise_id) into v_u, v_k from n x;
  elsif tg_op = 'DELETE' then
    select array_agg(x.user_id), array_agg(x.exercise_id) into v_u, v_k from o x;
  else
    select array_agg(d.u), array_agg(d.k) into v_u, v_k from (
      (select x.user_id u, x.exercise_id k from n x except select x.user_id, x.exercise_id from o x)
      union
      (select x.user_id, x.exercise_id from o x except select x.user_id, x.exercise_id from n x)
    ) d;
  end if;
  perform sync.record('exercises', v_u, v_k);
  return null;
end
$$;
revoke all on function sync.cap_exercise_owners() from public;

create trigger zz_sync_ins after insert on public.exercise_owners referencing new table as n
  for each statement execute function sync.cap_exercise_owners();
create trigger zz_sync_upd after update on public.exercise_owners referencing old table as o new table as n
  for each statement execute function sync.cap_exercise_owners();
create trigger zz_sync_del after delete on public.exercise_owners referencing old table as o
  for each statement execute function sync.cap_exercise_owners();

-- ---------------------------------------------------------------------------
-- The registry. Streams follow native spec §6, with the newer tables placed
-- where the app reads them. Season-level inputs that both halves read (events,
-- constraints, disruptions, phase transitions) sit in my_plan, so a client
-- that never pulls my_endurance still has a coherent strength app: the
-- endurance half never becomes a dependency of the strength half.

-- my_config: first screen
select sync.register('user_config',            'my_config', 'owner',  '{user_id}');
select sync.register('app_config',             'my_config', 'global', '{key}');
select sync.register('mutation_versions',      'my_config', 'global', '{name}');
select sync.register('data_origin_policy',     'my_config', 'global', '{origin}');
select sync.register('data_origin_overrides',  'my_config', 'owner',  '{user_id,origin}');
select sync.register('integration_status',     'my_config', 'owner',  '{user_id,provider}');

-- my_plan: strategy, programs, prescriptions; discarded rows included
select sync.register('training_plans',         'my_plan', 'owner', '{id}');
select sync.register('plan_phases',            'my_plan', 'owner', '{id}');
select sync.register('phase_transitions',      'my_plan', 'owner', '{id}');
select sync.register('season_proposals',       'my_plan', 'owner', '{id}');
select sync.register('adaptation_proposals',   'my_plan', 'owner', '{id}');
select sync.register('guardrail_overrides',    'my_plan', 'owner', '{id}');
select sync.register('weekly_minimums',        'my_plan', 'owner', '{id}');
select sync.register('events',                 'my_plan', 'owner', '{id}');
select sync.register('athlete_constraints',    'my_plan', 'owner', '{id}');
select sync.register('disruptions',            'my_plan', 'owner', '{id}');
select sync.register('programs',               'my_plan', 'owner', '{id}');
select sync.register('planned_workouts',       'my_plan', 'owner', '{id}');
select sync.register('prescriptions',          'my_plan', 'owner', '{id}');
select sync.register('training_maxes',         'my_plan', 'owner', '{id}');
select sync.register('goals',                  'my_plan', 'owner', '{id}');

-- my_training: the full record
select sync.register('sessions',               'my_training', 'owner', '{id}');
select sync.register('sets',                   'my_training', 'owner', '{id}');
select sync.register('set_voids',              'my_training', 'owner', '{set_id}');
select sync.register('set_notes',              'my_training', 'owner', '{set_id}');
select sync.register('session_skips',          'my_training', 'owner', '{id}');

-- my_body: bodyweight, wellbeing, injuries, opt-in cycle data
select sync.register('bodyweight_log',         'my_body', 'owner', '{id}');
select sync.register('checkins',               'my_body', 'owner', '{id}');
select sync.register('symptom_episodes',       'my_body', 'owner', '{id}');
select sync.register('symptom_reports',        'my_body', 'owner', '{id}');
select sync.register('pain_checks',            'my_body', 'owner', '{id}');
select sync.register('red_flags',              'my_body', 'owner', '{id}');
select sync.register('cycle_context',          'my_body', 'owner', '{user_id}');
select sync.register('cycle_events',           'my_body', 'owner', '{id}');
select sync.register('wellness_daily',         'my_body', 'owner', '{user_id,day,source}');

-- my_prefs: coach_observations.evidence is a frozen snapshot and never ships
select sync.register('exercise_prefs',         'my_prefs', 'owner', '{user_id,exercise_id}');
select sync.register('exercise_notes',         'my_prefs', 'owner', '{user_id,exercise_id}');
select sync.register('coach_memory',           'my_prefs', 'owner', '{id}');
select sync.register('coach_observations',     'my_prefs', 'owner', '{id}', '{evidence}');

-- my_mutations: the ledger the client overlays its outbox against
select sync.register('client_mutations',       'my_mutations', 'owner', '{user_id,mutation_id}');

-- my_endurance: activities follow v_live_activities' rule, so a discard or a
-- duplicate mark arrives as a tombstone. Laps, annotations, gear, debriefs
-- and race plans are the athlete's own rows, as RLS shows them.
select sync.register('activities',             'my_endurance', 'owner', '{id}', '{}',
                     't.discarded_at is null and t.duplicate_of is null');
select sync.register('activity_laps',          'my_endurance', 'owner', '{activity_id,lap_index}');
select sync.register('activity_annotations',   'my_endurance', 'owner', '{id}');
select sync.register('gear',                   'my_endurance', 'owner', '{id}');
select sync.register('race_plans',             'my_endurance', 'owner', '{id}');
select sync.register('race_debriefs',          'my_endurance', 'owner', '{id}');

-- library: seeded exercises for everyone, custom ones for their owner
select sync.register('exercises',              'library', 'exercise', '{id}');

-- Each stream's shape as registered here; version 1 everywhere.
select sync.stream_changed(s.stream, false, 'initial registry (20261208010000)')
  from sync.streams s order by s.stream;

-- ---------------------------------------------------------------------------
-- Realtime authorization for the ping. Private channels: a subscriber
-- receives "sync:<own uid>" and "sync:library", nothing else. Only where
-- Realtime's schema exists (hosted Supabase, the local stack).
do $$
begin
  if to_regclass('realtime.messages') is not null
     and to_regprocedure('realtime.topic()') is not null then
    execute 'drop policy if exists sync_ping_receive on realtime.messages';
    execute $p$
      create policy sync_ping_receive on realtime.messages
        for select to authenticated
        using (
          realtime.messages.extension = 'broadcast'
          and (select realtime.topic()) in ('sync:' || (select auth.uid())::text, 'sync:library')
        )$p$;
  end if;
end
$$;
