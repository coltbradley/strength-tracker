-- ST-141 (audit D-5): a per-athlete daily budget for endurance-sync's user
-- routes, /upload, /poll and /backfill.
--
-- Any signed-in account could store up to 25 MB per upload (a ZIP inflating
-- to 128 MB, 1,000 entries), as often as it liked: storage, rows and parse
-- CPU on the deployment's bill. Cost only, no cross-user effect. The function
-- now charges each athlete's request, and each upload's bytes, against a daily
-- allowance BEFORE any parsing or storage (supabase/functions/endurance-sync/
-- budget.ts); over it is 429 with a Retry-After to the athlete's midnight.
-- The limits are the function's env (ENDURANCE_SYNC_DAILY_REQUESTS,
-- ENDURANCE_SYNC_DAILY_BYTES; docs/deploy.md), passed into every charge, so
-- changing them needs no migration.
--
-- coach_usage was considered and is not the place: its rows are coach turns
-- and extraction passes (model, tokens, prompt text), its monthly spend sums
-- every row a user has, and it is exported. A day's two counters per athlete
-- are a different thing, so they get their own small table.
--
-- Not charged: /sweep (the server's cron, its own secret) and /mac (the
-- owner's Mac pull, its own ingest token). Neither is an athlete's request.

-- 1. The counter: one row per athlete per local day (app_tz, computed by the
--    function from app_tz(user_id), the zone every view buckets by). Service
--    role only: RLS on and no policies (the push_config pattern), no client
--    grants. Never synced, never exported.
create table public.endurance_sync_usage (
  user_id    uuid        not null references auth.users (id) on delete cascade,
  day        date        not null,
  requests   integer     not null default 0 check (requests >= 0),
  bytes      bigint      not null default 0 check (bytes >= 0),
  updated_at timestamptz not null default now(),
  primary key (user_id, day)
);

comment on table public.endurance_sync_usage is
  'ST-141: what each athlete has used of endurance-sync''s daily budget '
  '(/upload, /poll and /backfill together): requests and upload bytes per '
  'local day. Written only through charge_endurance_sync_budget by the '
  'service role; five weeks are kept. Not training data: never synced, '
  'never exported.';

alter table public.endurance_sync_usage enable row level security;
revoke all on table public.endurance_sync_usage from public, anon, authenticated;

insert into sync.never_sync (tbl, reason) values
  ('endurance_sync_usage', 'endurance-sync''s daily request budget; service role only');

-- 2. The charge. One atomic statement adds to (user, day) only if BOTH totals
--    stay within the limits; refused, nothing is added (so calling past the
--    limit grows no counter) and the answer says what is already used. The
--    row lock taken by ON CONFLICT DO UPDATE re-checks the WHERE against the
--    latest row, so two requests at once cannot both pass.
--
--    SECURITY INVOKER and executable only by the service role, which bypasses
--    RLS; no client can call it, so no client can spend another athlete's
--    budget or reset its own.
create or replace function public.charge_endurance_sync_budget(
  p_user_id      uuid,
  p_day          date,
  p_requests     integer,
  p_bytes        bigint,
  p_max_requests integer,
  p_max_bytes    bigint
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_requests integer;
  v_bytes    bigint;
begin
  if p_user_id is null or p_day is null
     or p_requests is null or p_requests < 0 or p_bytes is null or p_bytes < 0
     or p_max_requests is null or p_max_requests < 0 or p_max_bytes is null or p_max_bytes < 0 then
    raise exception using
      errcode = '22023',
      message = 'charge_endurance_sync_budget: every argument is required and none may be negative';
  end if;

  -- Old days answer nothing; keep five weeks of this athlete's rows.
  delete from public.endurance_sync_usage u
   where u.user_id = p_user_id and u.day < p_day - 35;

  if p_requests <= p_max_requests and p_bytes <= p_max_bytes then
    insert into public.endurance_sync_usage as u (user_id, day, requests, bytes)
    values (p_user_id, p_day, p_requests, p_bytes)
    on conflict (user_id, day) do update
      set requests   = u.requests + excluded.requests,
          bytes      = u.bytes + excluded.bytes,
          updated_at = now()
      where u.requests + excluded.requests <= p_max_requests
        and u.bytes + excluded.bytes <= p_max_bytes
    returning u.requests, u.bytes into v_requests, v_bytes;
    if found then
      return jsonb_build_object('ok', true, 'requests', v_requests, 'bytes', v_bytes);
    end if;
  end if;

  select u.requests, u.bytes into v_requests, v_bytes
    from public.endurance_sync_usage u
   where u.user_id = p_user_id and u.day = p_day;
  return jsonb_build_object('ok', false, 'requests', coalesce(v_requests, 0), 'bytes', coalesce(v_bytes, 0));
end;
$$;

comment on function public.charge_endurance_sync_budget(uuid, date, integer, bigint, integer, bigint) is
  'ST-141: add p_requests and p_bytes to the athlete''s endurance-sync usage '
  'for p_day only if both stay within the limits; {ok, requests, bytes}. '
  'Service role only.';

revoke all on function public.charge_endurance_sync_budget(uuid, date, integer, bigint, integer, bigint)
  from public, anon, authenticated;

-- PGlite replay paths without the role shim have no service_role; Supabase
-- always does. Guarded so one migration body works everywhere.
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select, insert, update, delete on table public.endurance_sync_usage to service_role;
    grant execute on function public.charge_endurance_sync_budget(uuid, date, integer, bigint, integer, bigint)
      to service_role;
  end if;
end
$$;
