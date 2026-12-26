-- ST-48 P1, first part: one lifecycle for a provider connection.
-- Spec: docs/superpowers/specs/2026-12-09-endurance-provider-lifecycle.md,
-- sections 3 and 10.
--
--   integration_status       copies of what the owner may know about the
--                            connection (its row is unreadable to them), when
--                            Garmin said to come back, and activities that failed
--   v_integration_health     state, action, complete_through, appended
--   disconnect_integration   disable, forget the bearer, revoke the devices
--
-- State is derived, never stored. coach_state.sources follows in its own change.

-- 1. DISCONNECTED ----------------------------------------------------------------
alter table public.integration_credentials add column disconnected_at timestamptz;
alter table public.integration_credentials add constraint integration_credentials_disconnected_is_off
  check (disconnected_at is null or not enabled);
comment on column public.integration_credentials.disconnected_at is
  'When the athlete disconnected. Cleared by connecting again (enabled set true by the setup steps). '
  'Paused is enabled = false with this null.';

-- 2. WHAT THE OWNER MAY SEE ----------------------------------------------------------
alter table public.integration_status
  add column enabled           boolean,
  add column disconnected_at   timestamptz,
  add column pull_mode         text check (pull_mode in ('server', 'mac')),
  add column device_expires_at timestamptz,
  add column retry_after       timestamptz,
  add column activity_gaps     jsonb not null default '{}'::jsonb
    check (jsonb_typeof(activity_gaps) = 'object' and octet_length(activity_gaps::text) <= 8192);
comment on column public.integration_status.enabled is
  'Copy of integration_credentials.enabled, kept by trigger. Null: no connection row was ever seen.';
comment on column public.integration_status.disconnected_at is 'Copy of integration_credentials.disconnected_at.';
comment on column public.integration_status.pull_mode is 'Copy of integration_credentials.pull_mode: who pulls next.';
comment on column public.integration_status.device_expires_at is
  'When the newest live ingest device lapses. Null: no live device, which matters only for pull_mode mac.';
comment on column public.integration_status.retry_after is
  'The provider''s Retry-After from the last run, as a time. Scheduled pulls wait for it.';
comment on column public.integration_status.activity_gaps is
  'Activities that failed and are not held in any form: provider id -> start. Removed when one is stored '
  'or no longer listed. See v_integration_health.complete_through.';

-- Connecting again is what clears a disconnect, whichever setup step does it.
create function public.integration_credentials_reconnect() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp
as $$
begin
  if new.enabled and not old.enabled then
    new.disconnected_at := null;
  end if;
  return new;
end
$$;
create trigger integration_credentials_reconnect before update of enabled on public.integration_credentials
  for each row execute function public.integration_credentials_reconnect();

-- The copies. Runs as the writer, who is the service role or the operator: nobody
-- else can write either table. Also what makes a new connection visible before its
-- first pull.
create function public.integration_status_from_connection() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp
as $$
begin
  insert into public.integration_status as s
    (user_id, provider, enabled, disconnected_at, pull_mode, key_expires_at, device_expires_at)
  select c.user_id, c.provider, c.enabled, c.disconnected_at, c.pull_mode, c.key_expires_at,
         (select max(d.expires_at) from public.ingest_devices d
           where d.user_id = c.user_id and d.provider = c.provider and d.revoked_at is null)
    from public.integration_credentials c
   where c.user_id = new.user_id and c.provider = new.provider
  on conflict (user_id, provider) do update
    set enabled = excluded.enabled, disconnected_at = excluded.disconnected_at, pull_mode = excluded.pull_mode,
        key_expires_at = excluded.key_expires_at, device_expires_at = excluded.device_expires_at;
  return null;
end
$$;
create trigger integration_credentials_status
  after insert or update of enabled, disconnected_at, pull_mode, key_expires_at on public.integration_credentials
  for each row execute function public.integration_status_from_connection();
create trigger ingest_devices_status
  after insert or update of revoked_at, expires_at on public.ingest_devices
  for each row execute function public.integration_status_from_connection();

revoke all on function public.integration_credentials_reconnect() from public, anon, authenticated;
revoke all on function public.integration_status_from_connection() from public, anon, authenticated;

-- Connections made before today.
insert into public.integration_status as s
  (user_id, provider, enabled, disconnected_at, pull_mode, key_expires_at, device_expires_at)
select c.user_id, c.provider, c.enabled, c.disconnected_at, c.pull_mode, c.key_expires_at,
       (select max(d.expires_at) from public.ingest_devices d
         where d.user_id = c.user_id and d.provider = c.provider and d.revoked_at is null)
  from public.integration_credentials c
on conflict (user_id, provider) do update
  set enabled = excluded.enabled, disconnected_at = excluded.disconnected_at, pull_mode = excluded.pull_mode,
      device_expires_at = excluded.device_expires_at;

-- 3. THE LIFECYCLE ------------------------------------------------------------------------
-- 20261207090000's columns, then what is new. The first matching state wins
-- (spec section 10).
create or replace view public.v_integration_health with (security_invoker = true) as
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
  f.failing,
  f.key_expired,
  (s.key_expires_at is not null and s.key_expires_at > now()
     and s.key_expires_at <= now() + interval '30 days') as key_expires_soon,
  f.stale,
  s.pulled_by,
  case
    when s.disconnected_at is not null then 'disconnected'
    when s.enabled is false then 'paused'
    when f.action is not null then 'needs_action'
    when f.failing then 'retrying'
    when s.last_success_at is null then 'first_pull_pending'
    when s.activities_pending_from is not null or s.wellness_backfill_next is not null then 'backfilling'
    when f.stale then 'stale'
    else 'healthy'
  end as state,
  case when s.disconnected_at is null and s.enabled is distinct from false then f.action end as action,
  case when s.last_success_at is not null then
    least(s.last_success_at, s.activities_pending_from,
      -- The same run may since have come in as a file.
      (select min(g.value::timestamptz) from jsonb_each_text(s.activity_gaps) g
        where not exists (
          select 1 from v_live_activities a
           where a.user_id = s.user_id
             and a.started_at between g.value::timestamptz - interval '2 minutes'
                                  and g.value::timestamptz + interval '2 minutes')))
  end as complete_through,
  s.enabled,
  s.disconnected_at,
  s.pull_mode,
  s.retry_after
from integration_status s
cross join lateral (
  select (s.last_error_at is not null
            and (s.last_success_at is null or s.last_error_at > s.last_success_at)) as failing,
         (s.key_expires_at is not null and s.key_expires_at <= now()) as key_expired,
         (s.last_success_at is null or s.last_success_at < now() - interval '1 day') as stale
) b
cross join lateral (
  select b.failing, b.key_expired, b.stale,
         case
           when b.key_expired then 'renew_key'
           when s.pull_mode = 'mac' and (s.device_expires_at is null or s.device_expires_at <= now())
             then 'register_mac'
           when b.failing and s.last_result ? 'credential_rejected' then 'check_key'
           when b.failing and s.last_error_retryable is false then 'read_error'
         end as action
) f;

comment on view public.v_integration_health is
  'integration_status with what follows from it. state: disconnected, paused, needs_action, retrying, '
  'first_pull_pending, backfilling, stale, healthy; the first that holds. action says what a person must do: '
  'renew_key, register_mac, check_key or read_error (last_error). complete_through: activities up to here '
  'are all in, null before the first success; any day after it may be missing runs, also while healthy.';

-- 4. DISCONNECT ---------------------------------------------------------------------------------
-- One transaction, so a disconnect is never half done. The activities stay
-- (decision 3), and so does the key in Vault, which only the operator removes.
create function public.disconnect_integration(p_user_id uuid, p_provider text) returns boolean
language plpgsql set search_path = pg_catalog, pg_temp
as $$
begin
  update public.integration_credentials c
     set enabled = false, disconnected_at = coalesce(c.disconnected_at, now())
   where c.user_id = p_user_id and c.provider = p_provider;
  if not found then
    return false;
  end if;
  delete from public.integration_tokens t where t.user_id = p_user_id and t.provider = p_provider;
  update public.ingest_devices d set revoked_at = now()
   where d.user_id = p_user_id and d.provider = p_provider and d.revoked_at is null;
  return true;
end
$$;
comment on function public.disconnect_integration(uuid, text) is
  'ST-48: turn a connection off, delete its cached bearer and revoke its ingest devices. False when there is '
  'no connection. Service role only: endurance-sync /disconnect calls it for the signed-in athlete.';
revoke all on function public.disconnect_integration(uuid, text) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.disconnect_integration(uuid, text) to service_role;
  end if;
end
$$;

select sync.stream_changed('my_config', false,
  'ST-48: integration_status gains enabled, disconnected_at, pull_mode, device_expires_at, retry_after and activity_gaps');
