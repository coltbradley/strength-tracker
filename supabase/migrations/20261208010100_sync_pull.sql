-- Native sync, read half (ST-136), part 2: the pull and retention.
-- Contract: docs/superpowers/specs/2026-12-08-sync-pull-contract.md.
--
-- Watermark: xid8. Commit order is not txid order, and neither is timestamp
-- or sequence order, so "entries after cursor N" misses a transaction that
-- took a lower number and committed later (the spike's naive seq cursor
-- missed 87-146 sets under 8 concurrent writers; this design missed 0). The
-- fix is the snapshot xmin: every transaction still in flight, or not yet
-- started, when a snapshot is taken has txid >= pg_snapshot_xmin(snapshot).
-- A pull ROUND therefore:
--   1. on its first page records nw := pg_snapshot_xmin(pg_current_snapshot());
--   2. pages through entries with txid >= w in keyset order (txid, seq),
--      not splitting entries that share a txid across pages;
--   3. when done, hands back nw as the client's new watermark w.
-- Anything that commits after page 1's snapshot has txid >= nw and is read
-- again next round. Re-delivery is harmless: the client applies "current row
-- or tombstone", which is idempotent. Every cursor also carries the server
-- epoch and the schema version of its streams (below), and the pull answers
-- reset when either no longer matches.

-- Retention horizon: the highest txid of any entry the prune has deleted. A
-- client whose watermark is at or below it may have missed a tombstone, so
-- its pull answers reset and it re-syncs from scratch.
create table sync.horizon (
  id             boolean primary key default true check (id),
  pruned_through xid8        not null default '0'::xid8,
  pruned_at      timestamptz
);
insert into sync.horizon default values;
grant select on sync.horizon to authenticated;

-- Server epoch: what a cursor's xid8 values are relative to. A watermark is
-- only meaningful on the database timeline that issued it. After a restore,
-- point-in-time recovery or a move to another cluster, transaction ids
-- rewind or restart while devices still hold watermarks from before; their
-- pulls would then filter out every new write (txid < w) and never say so.
-- So every cursor carries an epoch, and a pull whose cursor names another
-- epoch answers reset. The epoch digests three things:
--   * pg_control_system().system_identifier: changes with a new cluster
--     (a logical restore into a new project, pg_upgrade);
--   * pg_control_checkpoint().timeline_id: changes with point-in-time
--     recovery, a restore that replays WAL to a target, and a failover;
--   * sync.epoch.epoch: changes only through sync.rebase, which the restore
--     runbook calls after ANY restore. It is the only signal for a restore
--     that keeps the cluster and timeline (a disk snapshot, a dump restored
--     into the same project): the row itself is restored with the data, so
--     nothing automatic can tell.
-- The pull also answers reset to a cursor whose xids are above anything this
-- server has issued (only possible after a rewind); that catches an
-- unrebased restore until new writes catch up with the device's watermark,
-- which is why the runbook step is still required.
create table sync.epoch (
  id         boolean primary key default true check (id),
  epoch      uuid        not null default gen_random_uuid(),
  reason     text        not null default 'created',
  changed_at timestamptz not null default now()
);
insert into sync.epoch default values;
grant select on sync.epoch to authenticated;

-- One page entry; the pull carries a page as an array of these (no temp
-- table, so a read-only transaction or a read replica can serve it).
create type sync.entry as (tbl text, pk text, txid xid8, seq bigint);

-- The pull. SECURITY INVOKER: every row it returns came through RLS.
--
--   p_cursor   {}                    start from nothing (initial sync)
--              anything else         the cursor of the previous response,
--                                    unchanged. The client treats it as
--                                    opaque and stores it whole. Fields:
--                e   server epoch (above)
--                v   schema version of the streams asked for (sync.streams)
--                w   watermark: entries with txid >= w are this round's
--                nw  mid-round: the watermark the round hands out when done
--                t,s mid-round: keyset position (txid, seq) of the last entry
--                h   mid-round: the prune horizon when the round began
--   p_limit    entries per page, 1..5000 (default 1000)
--   p_streams  null for every stream, or a non-empty list of stream names. A
--              client that pulls stream groups separately keeps one cursor
--              per group and always sends a group the same list.
--
-- returns {"changes": [{"t": table, "k": key, "r": row or null}],
--          "cursor": {...}, "done": bool, "reset": bool, "at": timestamptz}
--         and, when reset, "reset_reason": "epoch" | "schema" | "retention".
-- "r": null is a tombstone: delete local row k of table t.
-- "done": round complete; the client commits "cursor" as its watermark.
-- "reset": the cursor is from another epoch or schema version, or older than
--          retention; drop local synced data for these streams and pull again
--          from {}.
create function sync.pull(p_cursor jsonb default '{}', p_limit integer default 1000, p_streams text[] default null)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = pg_catalog, pg_temp
as $$
declare
  v_me    uuid := auth.uid();
  v_all   uuid := sync.everyone();
  v_fresh boolean;   -- cursor {}: a first round starting now, nothing held yet
  v_e     text;      -- this server's epoch
  v_v     integer;   -- schema version of the streams asked for
  v_w     xid8;
  v_nw    xid8;
  v_t     xid8;
  v_s     bigint;
  v_h     xid8;
  v_tbls  text[];
  v_page  sync.entry[];
  v_more  sync.entry[];
  v_last  sync.entry;
  v_n     integer;
  v_out   jsonb := '[]'::jsonb;
  v_tb    record;
  v_got   jsonb;
  v_hz    xid8;
  v_why   text;
begin
  if v_me is null then
    raise exception 'sync.pull needs a signed-in user' using errcode = '28000';
  end if;
  if p_cursor is null or jsonb_typeof(p_cursor) <> 'object' then
    raise exception 'sync.pull: cursor must be a JSON object' using errcode = '22023';
  end if;
  -- An empty list would select no table, answer done and advance the
  -- watermark: a client that committed that cursor for a group would skip the
  -- group's changes for good. Null means every stream; say so with null.
  if p_streams is not null
     and (cardinality(p_streams) = 0 or exists (select 1 from unnest(p_streams) s where s is null)) then
    raise exception 'sync.pull: p_streams must be null or name at least one stream' using errcode = '22023';
  end if;
  p_limit := least(greatest(coalesce(p_limit, 1000), 1), 5000);

  if p_streams is not null then
    if exists (select 1 from unnest(p_streams) s
                where s not in (select st.stream from sync.streams st)) then
      raise exception 'sync.pull: unknown stream in %', p_streams using errcode = '22023';
    end if;
    select coalesce(array_agg(t.tbl), '{}') into v_tbls from sync.tables t where t.stream = any(p_streams);
  end if;

  select md5(concat_ws(':', cs.system_identifier, cc.timeline_id, e.epoch))
    into v_e
    from pg_control_system() cs, pg_control_checkpoint() cc, sync.epoch e;
  select coalesce(sum(st.version), 0)::integer into v_v
    from sync.streams st
   where p_streams is null or st.stream = any(p_streams);

  v_fresh := p_cursor = '{}'::jsonb;
  begin
    v_w  := coalesce(p_cursor->>'w', '0')::xid8;
    v_nw := coalesce(p_cursor->>'nw', pg_snapshot_xmin(pg_current_snapshot())::text)::xid8;
    v_t  := coalesce(p_cursor->>'t', '0')::xid8;
    v_s  := coalesce((p_cursor->>'s')::bigint, 0);
    v_h  := (p_cursor->>'h')::xid8;
  exception when others then
    raise exception 'sync.pull: malformed cursor' using errcode = '22023';
  end;

  if not v_fresh then
    if p_cursor->>'e' is distinct from v_e then
      v_why := 'epoch';     -- another cluster, timeline or rebase (or a pre-epoch cursor)
    elsif not pg_is_in_recovery()
          and greatest(v_w, v_nw, v_t) > pg_snapshot_xmax(pg_current_snapshot()) then
      v_why := 'epoch';     -- xids this server has not issued yet: it was rewound
    elsif (p_cursor->'v') is distinct from to_jsonb(v_v) then
      v_why := 'schema';    -- a stream asked for was bumped by sync.stream_changed
    end if;
  end if;

  -- Retention. An incremental round (w > 0) may have missed a tombstone if
  -- the prune deleted any entry at or above w. A first round (w = 0) holds
  -- only what it has read since it began: a row it stored can have lost its
  -- tombstone only to a prune that ran after the round began and deleted an
  -- entry at or above the round's own snapshot (nw). `h` is the horizon the
  -- round began under (a continuation without it is checked strictly).
  select hz.pruned_through into v_hz from sync.horizon hz;
  if v_h is null then
    v_h := case when p_cursor ? 't' then '0'::xid8 else v_hz end;
  end if;
  if v_why is null
     and ((v_w > '0'::xid8 and v_w <= v_hz)
          or (v_w = '0'::xid8 and v_hz > v_h and v_hz >= v_nw)) then
    v_why := 'retention';
  end if;
  if v_why is not null then
    return jsonb_build_object('changes', '[]'::jsonb, 'cursor', '{}'::jsonb,
                              'done', false, 'reset', true, 'reset_reason', v_why, 'at', now());
  end if;

  select coalesce(array_agg(row(x.tbl, x.pk, x.txid, x.seq)::sync.entry order by x.txid, x.seq), '{}')
    into v_page
    from (
      select * from (
        (select c.tbl, c.pk, c.txid, c.seq from sync.changes c
          where c.user_id = v_me and c.txid >= v_w and (c.txid, c.seq) > (v_t, v_s)
            and (v_tbls is null or c.tbl = any(v_tbls))
          order by c.txid, c.seq limit p_limit)
        union all
        (select c.tbl, c.pk, c.txid, c.seq from sync.changes c
          where c.user_id = v_all and c.txid >= v_w and (c.txid, c.seq) > (v_t, v_s)
            and (v_tbls is null or c.tbl = any(v_tbls))
          order by c.txid, c.seq limit p_limit)
      ) u order by u.txid, u.seq limit p_limit
    ) x;
  v_n := cardinality(v_page);

  if v_n = p_limit then
    -- Finish the last txid on this page, so entries that share it arrive
    -- together. Capped at 4x the page: a bulk transaction (a backfill, a
    -- library re-seed) is still split. Either way completeness holds: an
    -- entry that becomes visible behind the page boundary was recorded by a
    -- transaction that committed after this round began, so its txid >= nw
    -- and the next round reads it. This does NOT keep a mutation's ledger
    -- row with its data: a later write to the same row moves that row's
    -- entry forward to the later transaction (compaction). Contract section 3.
    v_last := v_page[v_n];
    select coalesce(array_agg(row(c.tbl, c.pk, c.txid, c.seq)::sync.entry order by c.seq), '{}')
      into v_more
      from (select c.tbl, c.pk, c.txid, c.seq from sync.changes c
             where c.user_id in (v_me, v_all) and c.txid = v_last.txid and c.seq > v_last.seq
               and (v_tbls is null or c.tbl = any(v_tbls))
             order by c.seq limit p_limit * 4) c;
    v_page := v_page || v_more;
    v_last := v_page[cardinality(v_page)];
  end if;

  for v_tb in
    select t.tbl, t.fetch_sql, t.exclude, array_agg(distinct e.pk) pks
      from unnest(v_page) e join sync.tables t on t.tbl = e.tbl
     group by t.tbl, t.fetch_sql, t.exclude
     order by t.tbl
  loop
    execute format('select coalesce(jsonb_object_agg(x.k, x.r), ''{}'') from (%s) x', v_tb.fetch_sql)
      into v_got using v_tb.pks, v_tb.exclude;
    select v_out || coalesce(jsonb_agg(jsonb_build_object('t', v_tb.tbl, 'k', k, 'r', v_got->k) order by k), '[]')
      into v_out from unnest(v_tb.pks) k;
  end loop;

  -- Re-read the horizon after the scan. Under READ COMMITTED each statement
  -- above took its own snapshot, so a prune that committed between the first
  -- check and the page scan could have removed a tombstone this round needed;
  -- handing out a watermark above the new horizon would then hide the miss
  -- for good. A prune committing after this read cannot matter: the scan's
  -- snapshot predates it and saw the entries it deletes.
  select hz.pruned_through into v_hz from sync.horizon hz;
  if (v_w > '0'::xid8 and v_w <= v_hz) or (v_w = '0'::xid8 and v_hz > v_h and v_hz >= v_nw) then
    return jsonb_build_object('changes', '[]'::jsonb, 'cursor', '{}'::jsonb,
                              'done', false, 'reset', true, 'reset_reason', 'retention', 'at', now());
  end if;

  if v_n < p_limit then
    return jsonb_build_object('changes', v_out,
      'cursor', jsonb_build_object('e', v_e, 'v', v_v, 'w', v_nw::text),
      'done', true, 'reset', false, 'at', now());
  end if;
  return jsonb_build_object('changes', v_out,
    'cursor', jsonb_build_object('e', v_e, 'v', v_v, 'w', v_w::text, 'nw', v_nw::text,
                                 't', v_last.txid::text, 's', v_last.seq, 'h', v_h::text),
    'done', false, 'reset', false, 'at', now());
end
$$;
revoke all on function sync.pull(jsonb, integer, text[]) from public;
grant execute on function sync.pull(jsonb, integer, text[]) to authenticated;

-- The one door PostgREST sees: POST /rest/v1/rpc/sync_pull. SECURITY
-- INVOKER, like apply_mutation, so it adds nothing to the public definer
-- allowlist and the sync schema never needs exposing in the API settings.
create function public.sync_pull(p_cursor jsonb default '{}', p_limit integer default 1000, p_streams text[] default null)
returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog, pg_temp
as $$ select sync.pull(p_cursor, p_limit, p_streams) $$;
revoke all on function public.sync_pull(jsonb, integer, text[]) from public, anon;
grant execute on function public.sync_pull(jsonb, integer, text[]) to authenticated;

comment on function public.sync_pull(jsonb, integer, text[]) is
  'Native sync pull (ST-136). Pages the caller''s change log and returns each '
  'named row as RLS shows it, or null when it is gone. Contract: '
  'docs/superpowers/specs/2026-12-08-sync-pull-contract.md.';

-- Retention. Deletes entries older than p_keep whose row the recipient can
-- no longer see (hard-deleted, discarded out of a filtered stream, moved to
-- another owner, owner deleted), plus entries for tables no longer
-- registered, then raises the horizon to the highest txid it deleted. Live
-- rows' entries are never pruned, so the log stays bounded by "rows that
-- exist" plus p_keep of tombstones. Runs as the job owner (pg_cron); no
-- client role can execute it.
create function sync.prune(p_keep interval default interval '90 days')
returns bigint
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_cut timestamptz := now() - p_keep;
  v_t   record;
  v_max xid8;
  v_n   bigint := 0;
  v_c   bigint;
  v_m   xid8;
begin
  -- Serialise with any concurrent prune.
  perform 1 from sync.horizon for update;

  with d as (
    delete from sync.changes c
     where c.changed_at < v_cut and not exists (select 1 from sync.tables t where t.tbl = c.tbl)
    returning c.txid)
  select count(*), max(txid) into v_c, v_m from d;
  v_n := v_n + v_c;
  v_max := v_m;

  for v_t in select tbl, visible_sql from sync.tables order by tbl loop
    execute format(
      'with d as (delete from sync.changes c where c.tbl = %L and c.changed_at < $1 and not %s returning c.txid)
       select count(*), max(txid) from d', v_t.tbl, v_t.visible_sql)
      into v_c, v_m using v_cut;
    v_n := v_n + v_c;
    if v_m is not null and (v_max is null or v_m > v_max) then v_max := v_m; end if;
  end loop;

  if v_max is not null then
    update sync.horizon
       set pruned_through = greatest(pruned_through, v_max), pruned_at = now();
  end if;
  return v_n;
end
$$;
revoke all on function sync.prune(interval) from public;

-- After ANY restore of the database (a backup, point-in-time recovery, a
-- dump loaded into a new or the same project), the operator runs
--   select sync.rebase('<what was restored, and when>');
-- (docs/deploy.md, Rollback). It rebuilds the change log from the tables as
-- they are now, stamped with this timeline's transaction id, so no entry
-- carries an xid from the old timeline; resets the prune horizon, which was
-- measured in the old timeline's xids too; and starts a new epoch, so every
-- cursor issued before answers reset (contract section 6) and every device
-- re-pulls from {}. Tombstones are not needed after that: no device keeps a
-- watermark across the epoch change. Writers wait for it (the log is locked
-- against writes); pulls keep reading the old log until it commits, then
-- reset. Returns the number of entries in the rebuilt log.
create function sync.rebase(p_reason text)
returns bigint
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_t record;
  v_n bigint;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'sync.rebase: say what was restored';
  end if;
  perform 1 from sync.horizon for update;          -- serialise with the prune
  lock table sync.changes in exclusive mode;        -- and with the capture triggers
  delete from sync.changes;
  for v_t in select tbl from sync.tables order by tbl loop
    perform sync.backfill(v_t.tbl);
  end loop;
  update sync.horizon set pruned_through = '0'::xid8, pruned_at = null;
  update sync.epoch set epoch = gen_random_uuid(), reason = p_reason, changed_at = now();
  select count(*) into v_n from sync.changes;
  return v_n;
end
$$;
revoke all on function sync.rebase(text) from public;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('sync-prune')
      where exists (select 1 from cron.job where jobname = 'sync-prune');
    perform cron.schedule('sync-prune', '41 4 * * *', 'select sync.prune()');
  end if;
end
$$;
