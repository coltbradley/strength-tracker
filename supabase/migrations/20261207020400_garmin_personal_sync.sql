-- E-B (ST-96, ST-106): the Garmin Personal API pull, on a server schedule.
--
-- Decided 2026-12-06 (decisions.md): the owner's Personal API key lives in
-- Supabase VAULT, read server-side only, never in a table column, never
-- logged; the owner places it there himself. The function exchanges it for a
-- 24-hour JWT and caches the JWT server-side until expiry. Failures are visible
-- in the app, and the key's one-year expiry is warned 30 days ahead.
--
-- Every piece is guarded the way 20260907060000 guards pg_cron: PGlite (the
-- validation path) has no vault, no storage schema and no pg_cron, so each
-- block asks the catalog first and is a no-op there.

-- 1. A Garmin connection is a credentials row like the retired providers. Its
--    secret_enc holds only the NAME of the Vault secret, never the key, so the
--    key has one home. The retired providers stay legal so their rows (and the
--    intervals.icu key ST-102 deletes before 2026-12-31) keep loading.
alter table integration_credentials drop constraint integration_credentials_provider_check;
alter table integration_credentials add constraint integration_credentials_provider_check
  check (provider in ('intervals_icu','strava','garmin'));
alter table integration_credentials add column key_expires_at timestamptz;

comment on column integration_credentials.key_expires_at is
  'When the provider credential itself expires (the Garmin Personal API key '
  'lasts one year). Copied to integration_status so the app can warn 30 days '
  'ahead; the credential stays unreadable.';

-- 2. The 24-hour bearer, cached. Service role only (RLS on, no policies, the
--    push_config pattern), encrypted with the integration key like every other
--    stored provider secret. key_fingerprint ties a cached token to the key it
--    was minted from, so a rotated key never reuses the old key's token.
create table integration_tokens (
  user_id         uuid not null references auth.users (id) on delete cascade,
  provider        text not null check (provider in ('garmin')),
  token_enc       bytea not null,
  expires_at      timestamptz not null,
  key_fingerprint text not null check (key_fingerprint ~ '^[0-9a-f]{64}$'),
  created_at      timestamptz not null default now(),
  primary key (user_id, provider)
);

comment on table integration_tokens is
  'Short-lived provider bearer tokens (Garmin Personal API JWT, 24 h), '
  'encrypted. Service role only. Safe to delete at any time: the next sync '
  'mints a new one.';

alter table integration_tokens enable row level security;

-- 3. What the owner may see about their own connection. The credential is
--    unreadable to every client; the STATE of the sync must not be, or a key
--    that expired in March is discovered in June.
create table integration_status (
  user_id          uuid not null references auth.users (id) on delete cascade,
  provider         text not null check (provider in ('intervals_icu','strava','garmin')),
  last_attempt_at  timestamptz,
  last_success_at  timestamptz,
  last_error       text check (last_error is null or length(last_error) <= 500),
  last_error_at    timestamptz,
  -- True when the failure is one waiting will fix (rate limit, Garmin down);
  -- false when a person has to act (key rejected, key expired).
  last_error_retryable boolean,
  -- Counts from the last successful run, for "it ran and found nothing" vs
  -- "it never ran".
  last_result      jsonb,
  key_expires_at   timestamptz,
  -- Last day each part has fetched through, advanced only when that part
  -- succeeds: a failed wellness or weight part retries its own missing range
  -- instead of inheriting the activity part's progress.
  wellness_through date,
  weight_through   date,
  -- A backfill's older wellness range, worked forward a chunk at a time on
  -- later runs: the next day still to fetch, null when none is pending. Kept
  -- apart from wellness_through so a backfill never pulls that back.
  wellness_backfill_next date,
  -- The first day of that range as asked for. A request repeated while the
  -- range is still in flight (asked >= this) keeps wellness_backfill_next
  -- instead of starting over; only an earlier start widens the range.
  wellness_backfill_from date,
  -- The oldest activity start still to list again: set by a backfill and by
  -- a run that deferred or failed part of its work, cleared once a run gets
  -- through. The normal cursor (newest row held) cannot see older gaps.
  activities_pending_from timestamptz,
  -- A weight range's start, saved before the call and cleared after it, so a
  -- failed backfill or first run keeps its start.
  weight_pending_from date,
  primary key (user_id, provider)
);

comment on table integration_status is
  'Owner-readable state of each sync: last attempt, last success, last error '
  'and the credential''s expiry. Written by the sync only. Read through '
  'v_integration_health.';

alter table integration_status enable row level security;
create policy integration_status_select on integration_status
  for select to authenticated using (user_id = auth.uid());

create or replace view v_integration_health with (security_invoker = true) as
select
  s.user_id,
  s.provider,
  s.last_attempt_at,
  s.last_success_at,
  s.last_error,
  s.last_error_at,
  s.last_error_retryable,
  s.last_result,
  s.key_expires_at,
  -- Failing: an error is recorded and no success has come since. A first run
  -- still in flight (no error, no success yet) is not failing; "stale" below
  -- covers a sync that never succeeds without ever recording an error.
  (s.last_error_at is not null
     and (s.last_success_at is null or s.last_error_at > s.last_success_at)) as failing,
  (s.key_expires_at is not null and s.key_expires_at <= now()) as key_expired,
  (s.key_expires_at is not null and s.key_expires_at > now()
     and s.key_expires_at <= now() + interval '30 days') as key_expires_soon,
  -- Scheduled hourly; a day with no success is worth a look even if no error
  -- was recorded (the schedule itself may have stopped).
  (s.last_success_at is null or s.last_success_at < now() - interval '1 day') as stale
from integration_status s;

comment on view v_integration_health is
  'integration_status plus the derived warnings: failing, key_expired, '
  'key_expires_soon (within 30 days) and stale (no success for a day).';

-- 4. The Vault reader. SECURITY DEFINER because only the definer can reach the
--    vault schema; execute is revoked from every client role (validate-db
--    asserts no definer function is callable by anon or authenticated) and
--    granted to the service role alone. It answers only for Garmin Personal API
--    key names, so it is not a general way to read Vault.
create or replace function integration_vault_secret(secret_name text) returns text
  language plpgsql
  security definer
  set search_path = public, vault, pg_temp
  as $$
  declare
    v text;
  begin
    if secret_name is null
       or secret_name !~ '^garmin_personal_api_key(_[a-z0-9_]{1,40})?$' then
      raise exception using errcode = 'insufficient_privilege',
        message = 'not an integration key name';
    end if;
    if not exists (select 1 from pg_extension where extname = 'supabase_vault') then
      return null;
    end if;
    execute 'select decrypted_secret from vault.decrypted_secrets where name = $1'
      into v using secret_name;
    return v;
  end
  $$;

comment on function integration_vault_secret(text) is
  'Returns a Garmin Personal API key from Vault by name, or null when absent. '
  'Service role only. Callers must never log the value.';

revoke all on function integration_vault_secret(text) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function integration_vault_secret(text) to service_role;
  end if;
end
$$;

-- 5. Raw files. A private bucket, one folder per owner
--    (<user_id>/<sha256>.fit). The owner may read their own files; only the
--    service role writes (the sync and the upload route both run there).
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage')
     and exists (select 1 from pg_tables where schemaname = 'storage' and tablename = 'buckets') then
    insert into storage.buckets (id, name, public)
    values ('activity-files', 'activity-files', false)
    on conflict (id) do update set public = false;

    if not exists (select 1 from pg_policies
                    where schemaname = 'storage' and tablename = 'objects'
                      and policyname = 'activity_files_owner_read') then
      execute $p$
        create policy activity_files_owner_read on storage.objects
          for select to authenticated
          using (bucket_id = 'activity-files'
                 and (storage.foldername(name))[1] = auth.uid()::text)
      $p$;
    end if;
  end if;
end
$$;

-- 6. The schedule. Hourly at :17, off the top of the hour. The function reads
--    project_url and endurance_sweep_secret from Vault at run time and does
--    nothing (with a notice) when either is missing, like run_alert_sweep.
create or replace function run_endurance_sweep() returns void
  language plpgsql
  security definer
  set search_path = public, extensions, vault, pg_temp
  as $$
  declare
    base_url text;
    secret   text;
  begin
    if not exists (select 1 from pg_extension where extname = 'supabase_vault')
       or not exists (select 1 from pg_extension where extname = 'pg_net') then
      raise notice 'endurance sweep skipped: vault or pg_net not installed';
      return;
    end if;
    execute 'select decrypted_secret from vault.decrypted_secrets where name = $1'
      into base_url using 'project_url';
    execute 'select decrypted_secret from vault.decrypted_secrets where name = $1'
      into secret using 'endurance_sweep_secret';
    if base_url is null or secret is null then
      raise notice 'endurance sweep skipped: project_url or endurance_sweep_secret missing from vault';
      return;
    end if;
    execute 'select net.http_post(url := $1, headers := $2, body := $3, timeout_milliseconds := $4)'
      using base_url || '/functions/v1/endurance-sync/sweep',
            jsonb_build_object('Content-Type', 'application/json',
                               'x-sweep-secret', secret),
            '{}'::jsonb,
            5000;
  end
  $$;

comment on function run_endurance_sweep() is
  'Calls endurance-sync/sweep so every enabled Garmin connection is pulled. '
  'Reads project_url and endurance_sweep_secret from Vault at run time; does '
  'nothing when either is missing. Scheduled by pg_cron as "endurance-sweep".';

revoke all on function run_endurance_sweep() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('endurance-sweep')
      where exists (select 1 from cron.job where jobname = 'endurance-sweep');
    perform cron.schedule('endurance-sweep', '17 * * * *', 'select run_endurance_sweep()');
  end if;
end
$$;
