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
--      not splitting a small transaction across pages;
--   3. when done, hands back nw as the client's new watermark w.
-- Anything that commits after page 1's snapshot has txid >= nw and is read
-- again next round. Re-delivery is harmless: the client applies "current row
-- or tombstone", which is idempotent.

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

-- One page entry; the pull carries a page as an array of these (no temp
-- table, so a read-only transaction or a read replica can serve it).
create type sync.entry as (tbl text, pk text, txid xid8, seq bigint);

-- The pull. SECURITY INVOKER: every row it returns came through RLS.
--
--   p_cursor   {}                         start from nothing (initial sync)
--              {"w": "<xid8>"}            a new round from watermark w
--              {"w","nw","t","s"}         continuing a round
--              The client treats the cursor as opaque and stores it whole.
--   p_limit    entries per page, 1..5000 (default 1000)
--   p_streams  optional stream names; null means every stream. A client
--              that pulls stream groups separately keeps one cursor per group.
--
-- returns {"changes": [{"t": table, "k": key, "r": row or null}],
--          "cursor": {...}, "done": bool, "reset": bool, "at": timestamptz}
-- "r": null is a tombstone: delete local row k of table t.
-- "done": round complete; the client commits "cursor" as its watermark.
-- "reset": the watermark is older than retention; drop local synced data
--          and pull again from {}.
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
  v_w     xid8;
  v_nw    xid8;
  v_t     xid8;
  v_s     bigint;
  v_tbls  text[];
  v_page  sync.entry[];
  v_more  sync.entry[];
  v_last  sync.entry;
  v_n     integer;
  v_out   jsonb := '[]'::jsonb;
  v_tb    record;
  v_got   jsonb;
  v_hz    xid8;
begin
  if v_me is null then
    raise exception 'sync.pull needs a signed-in user' using errcode = '28000';
  end if;
  if p_cursor is null or jsonb_typeof(p_cursor) <> 'object' then
    raise exception 'sync.pull: cursor must be a JSON object' using errcode = '22023';
  end if;
  p_limit := least(greatest(coalesce(p_limit, 1000), 1), 5000);

  begin
    v_w  := coalesce(p_cursor->>'w', '0')::xid8;
    v_nw := coalesce(p_cursor->>'nw', pg_snapshot_xmin(pg_current_snapshot())::text)::xid8;
    v_t  := coalesce(p_cursor->>'t', '0')::xid8;
    v_s  := coalesce((p_cursor->>'s')::bigint, 0);
  exception when others then
    raise exception 'sync.pull: malformed cursor' using errcode = '22023';
  end;

  if p_streams is not null then
    select coalesce(array_agg(t.tbl), '{}') into v_tbls from sync.tables t where t.stream = any(p_streams);
    if exists (select 1 from unnest(p_streams) s
                where s not in (select distinct stream from sync.tables)) then
      raise exception 'sync.pull: unknown stream in %', p_streams using errcode = '22023';
    end if;
  end if;

  -- A watermark at or below the prune horizon may have missed a tombstone.
  select h.pruned_through into v_hz from sync.horizon h;
  if v_w > '0'::xid8 and v_w <= v_hz then
    return jsonb_build_object('changes', '[]'::jsonb, 'cursor', '{}'::jsonb,
                              'done', false, 'reset', true, 'at', now());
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
    -- Finish the last transaction on this page, so a mutation's ledger row
    -- and the rows it wrote arrive together. Capped at 4x the page: a bulk
    -- transaction (a backfill, a library re-seed) is still split, which is
    -- safe for completeness because the keyset is (txid, seq) and a committed
    -- transaction is visible whole.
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
  select h.pruned_through into v_hz from sync.horizon h;
  if v_w > '0'::xid8 and v_w <= v_hz then
    return jsonb_build_object('changes', '[]'::jsonb, 'cursor', '{}'::jsonb,
                              'done', false, 'reset', true, 'at', now());
  end if;

  if v_n < p_limit then
    return jsonb_build_object('changes', v_out, 'cursor', jsonb_build_object('w', v_nw::text),
                              'done', true, 'reset', false, 'at', now());
  end if;
  return jsonb_build_object('changes', v_out,
    'cursor', jsonb_build_object('w', v_w::text, 'nw', v_nw::text, 't', v_last.txid::text, 's', v_last.seq),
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

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('sync-prune')
      where exists (select 1 from cron.job where jobname = 'sync-prune');
    perform cron.schedule('sync-prune', '41 4 * * *', 'select sync.prune()');
  end if;
end
$$;
