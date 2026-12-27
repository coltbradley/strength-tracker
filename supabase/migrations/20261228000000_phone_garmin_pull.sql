-- The owner's iPhone can run the Garmin pull (decisions.md 2026-12-28).
--
-- The same arrangement as the Mac's (20261207090000): the device holds the
-- Garmin key, calls Garmin itself, and hands what it fetched to endurance-sync's
-- /mac routes with its own ingest token. New here: a device says which kind it
-- is, 'phone' is a pull mode, and a signed-in phone can register itself.
--
-- One device pulls at a time. Registering one, of either kind, revokes the
-- others, and a device writes only while pull_mode names its kind. So a Mac and
-- a phone never both call Garmin: the last one set up does.

-- 1. VOCABULARY ------------------------------------------------------------------
alter table public.integration_credentials drop constraint integration_credentials_pull_mode_check;
alter table public.integration_credentials add constraint integration_credentials_pull_mode_check
  check (pull_mode in ('server', 'mac', 'phone'));
alter table public.integration_status drop constraint integration_status_pull_mode_check;
alter table public.integration_status add constraint integration_status_pull_mode_check
  check (pull_mode in ('server', 'mac', 'phone'));
alter table public.integration_status drop constraint integration_status_pulled_by_check;
alter table public.integration_status add constraint integration_status_pulled_by_check
  check (pulled_by is null or pulled_by in ('server', 'mac', 'phone'));

-- register.sh inserts without it, and what it registers is a Mac.
alter table public.ingest_devices add column kind text not null default 'mac'
  constraint ingest_devices_kind_check check (kind in ('mac', 'phone'));

comment on column public.integration_credentials.pull_mode is
  'Where this connection''s pull runs: ''server'' (the hourly endurance-sync sweep), ''mac'' '
  '(scripts/garmin-mac/) or ''phone'' (the iPhone app). The sweep pulls only ''server''; a '
  'device writes only while this names its kind.';
comment on column public.integration_status.pulled_by is
  'Which side ran the last pull: ''server'', ''mac'' or ''phone''. Set by the server from the '
  'device''s own row, never taken from the client. Null before the first run.';
comment on column public.ingest_devices.kind is
  'What registered: ''mac'' (scripts/garmin-mac/register.sh) or ''phone'' (register_phone_ingest). '
  'Must equal the connection''s pull_mode for the device to write.';
comment on table public.ingest_devices is
  'Per-device ingest tokens for a Garmin pull that runs on the owner''s Mac or iPhone, by sha256 '
  'only. Service role only. A token is live while revoked_at is null and expires_at is in the '
  'future; registering revokes every earlier device of that user, so one is live at a time. The '
  'plaintext lives in the device''s Keychain and nowhere else.';

-- 2. REGISTER ----------------------------------------------------------------------
-- What register.sh does from the CLI, as one transaction for the athlete
-- endurance-sync verified. It connects nobody new: without the connection row,
-- which only the operator makes, the answer is 'not_connected'. The kind is
-- fixed here, so a phone cannot register as anything else. Setting it up again
-- after a pause or a disconnect is connecting again (integration_credentials_reconnect).
create function public.register_phone_ingest(p_user_id uuid, p_label text, p_token_sha256 text) returns text
language plpgsql set search_path = pg_catalog, pg_temp
as $$
begin
  -- The connection row is the lock: two phones registering at once take turns.
  perform 1 from public.integration_credentials c
    where c.user_id = p_user_id and c.provider = 'garmin' for update;
  if not found then
    return 'not_connected';
  end if;
  -- Asked again because the first answer was lost.
  if exists (select 1 from public.ingest_devices d
              where d.token_sha256 = p_token_sha256 and d.user_id = p_user_id and d.kind = 'phone'
                and d.revoked_at is null and d.expires_at > now()) then
    return 'ok';
  end if;
  update public.ingest_devices d set revoked_at = now()
   where d.user_id = p_user_id and d.provider = 'garmin' and d.revoked_at is null;
  -- A hash that is already someone's fails here (23505) and undoes the revokes.
  insert into public.ingest_devices (user_id, provider, kind, label, token_sha256)
  values (p_user_id, 'garmin', 'phone', p_label, p_token_sha256);
  update public.integration_credentials c
     set pull_mode = 'phone', enabled = true,
         -- The phone's key may be newer than the one this date was noted for.
         key_expires_at = case when c.key_expires_at > now() then c.key_expires_at end
   where c.user_id = p_user_id and c.provider = 'garmin';
  return 'ok';
end
$$;
comment on function public.register_phone_ingest(uuid, text, text) is
  'Makes the signed-in athlete''s iPhone the one device that pulls their Garmin: revokes the others, '
  'stores the new token''s sha256 and sets pull_mode to phone. ''ok'' or ''not_connected''. Service '
  'role only: endurance-sync /phone calls it for the user it verified.';
revoke all on function public.register_phone_ingest(uuid, text, text) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.register_phone_ingest(uuid, text, text) to service_role;
  end if;
end
$$;

-- 3. HEALTH ------------------------------------------------------------------------
-- 20261225010000's view with one more action: a phone that no longer has a live
-- token. Columns and order unchanged.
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
           when s.pull_mode in ('mac', 'phone') and (s.device_expires_at is null or s.device_expires_at <= now())
             then 'register_' || s.pull_mode
           when b.failing and s.last_result ? 'credential_rejected' then 'check_key'
           when b.failing and s.last_error_retryable is false then 'read_error'
         end as action
) f;

comment on view public.v_integration_health is
  'integration_status with what follows from it. state: disconnected, paused, needs_action, retrying, '
  'first_pull_pending, backfilling, stale, healthy; the first that holds. action says what a person must do: '
  'renew_key, register_mac, register_phone, check_key or read_error (last_error). complete_through: activities up to here '
  'are all in, null before the first success; any day after it may be missing runs, also while healthy.';
