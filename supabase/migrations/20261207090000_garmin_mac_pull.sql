-- ST-96: the Garmin pull runs on the owner's Mac mini (decisions.md 2026-12-07).
--
-- Garmin's Personal API refuses a valid key from Supabase's egress (HTTP 500
-- from the edge function and from pg_net; the same key returns 200 from the
-- owner's Mac). So for a connection marked pull_mode = 'mac', the Mac runs the
-- same pull (endurance-sync's runGarmin) and hands what it fetched to
-- endurance-sync's /mac routes, which parse, validate and write as the sync
-- always has. The cloud sweep leaves such a connection alone; a future user
-- whose key works server-side keeps the default, 'server'.

-- 1. Who pulls each connection. Written by the service role only (the table
--    has no policies); the owner's registration step sets 'mac'.
alter table integration_credentials add column pull_mode text not null default 'server'
  check (pull_mode in ('server', 'mac'));

comment on column integration_credentials.pull_mode is
  'Where this connection''s pull runs: ''server'' (the hourly endurance-sync '
  'sweep) or ''mac'' (the owner''s Mac mini via scripts/garmin-mac/, which '
  'Garmin accepts when it refuses Supabase''s egress). The sweep skips ''mac''.';

-- 2. The Mac's credential: a per-device ingest token, stored only as its
--    sha256, revocable, good only for that user's Garmin data through
--    endurance-sync's /mac routes. Not a Supabase session: it opens nothing
--    else. Service role only (RLS on, no policies, the push_config pattern).
create table ingest_devices (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  provider     text not null default 'garmin' check (provider in ('garmin')),
  label        text not null check (length(label) between 1 and 80 and label !~ '[[:cntrl:]]'),
  token_sha256 text not null unique check (token_sha256 ~ '^[0-9a-f]{64}$'),
  created_at   timestamptz not null default now(),
  last_used_at timestamptz,
  -- A token lapses after a year whatever happens to the device; re-register
  -- (scripts/garmin-mac/register.sh) to rotate it.
  expires_at   timestamptz not null default now() + interval '1 year',
  -- Revoked, not deleted: the row says which device once wrote.
  revoked_at   timestamptz
);

create index ingest_devices_user_id_idx on ingest_devices (user_id);

comment on table ingest_devices is
  'Per-device ingest tokens for the owner''s Mac Garmin pull, by sha256 only. '
  'Service role only. A token is live while revoked_at is null and expires_at '
  'is in the future; registering revokes every earlier device of that user '
  '(one Mac). The plaintext lives in the device''s Keychain and nowhere else.';

alter table ingest_devices enable row level security;

-- 3. Which side ran the pull behind each status write, so the app can say
--    "pulled by your Mac" and a stale Mac pull is not read as a server fault.
alter table integration_status add column pulled_by text
  check (pulled_by is null or pulled_by in ('server', 'mac'));

comment on column integration_status.pulled_by is
  'Which side ran the last pull: ''server'' (endurance-sync sweep or /poll) or '
  '''mac'' (the owner''s Mac via /mac, set by the server, never by the client). '
  'Null before the first run.';

-- 4. v_integration_health carries it. The existing definition, unchanged, with
--    pulled_by appended (pg_get_viewdef of 20261207020400's view).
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
  (s.last_error_at is not null
     and (s.last_success_at is null or s.last_error_at > s.last_success_at)) as failing,
  (s.key_expires_at is not null and s.key_expires_at <= now()) as key_expired,
  (s.key_expires_at is not null and s.key_expires_at > now()
     and s.key_expires_at <= now() + interval '30 days') as key_expires_soon,
  (s.last_success_at is null or s.last_success_at < now() - interval '1 day') as stale,
  s.pulled_by
from integration_status s;

comment on view v_integration_health is
  'integration_status plus the derived warnings: failing, key_expired, '
  'key_expires_soon (within 30 days) and stale (no success for a day). '
  'pulled_by says whether the server or the owner''s Mac ran the last pull.';
