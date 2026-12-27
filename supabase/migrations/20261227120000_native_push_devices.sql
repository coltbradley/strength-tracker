-- iPhones receive the same alerts as browsers, through APNs (ST-162).
--
-- An iPhone is a push address like a browser: one row in push_subscriptions,
-- one receipt per alert in rest_alert_deliveries, one revocation when the
-- provider says the address is gone. A second table would need a second copy of
-- the claim, page, lease, retry and revoke functions. So the address gets a
-- platform, and what only a browser has becomes optional.
--
-- A device token is stored as the address Apple gives it,
-- https://api.push.apple.com/3/device/<token>, which also records whether it
-- belongs to a development build (api.sandbox...). It is a capability, like a
-- browser's endpoint: never logged, never exported.
--
-- What the table already has, and keeps: owner-only select, insert and update,
-- no delete policy, named grants to authenticated and service_role
-- (20261222950000), the direct-write watch, and sync.never_sync.

alter table public.push_subscriptions
  add column platform text not null default 'web',
  -- Whether the person lets this iPhone show alerts. A phone registers either
  -- way; nothing is sent to one that would not show it.
  add column alerts_allowed boolean not null default true,
  alter column p256dh drop not null,
  alter column auth drop not null,
  add constraint push_subscriptions_platform_check check (platform in ('web', 'apns')),
  add constraint push_subscriptions_address_shape check (
    case platform
      when 'web' then p256dh is not null and auth is not null and alerts_allowed
      else p256dh is null and auth is null
        and endpoint ~ '^https://api(\.sandbox)?\.push\.apple\.com/3/device/[0-9a-f]{64,200}$'
    end
  );

comment on table public.push_subscriptions is
  'Push addresses, one per device: a browser (web) or an iPhone (apns). Written '
  'by the push-alerts edge function (service role) and readable by the owner. '
  'revoked_at is set when the person turns alerts off or signs out, or the '
  'provider says the address is gone.';

update sync.never_sync
   set reason = 'push addresses (browser endpoints, iPhone tokens): capabilities, never on another device'
 where tbl = 'push_subscriptions';

-- The registration, with two more arguments. The defaults keep a push-alerts
-- deployed before this migration working. Dropped first: another argument list
-- would be a second function, and a call by name would be ambiguous.
drop function public.register_push_subscription(uuid, text, text, text, text);
create function public.register_push_subscription(
  p_user_id uuid,
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_user_agent text,
  p_platform text default 'web',
  p_alerts_allowed boolean default true
) returns text
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  prior_user uuid;
  prior_id uuid;
  prior_active boolean;
  owner_to_lock uuid;
  active_count integer;
begin
  if p_user_id is null or p_endpoint is null or p_platform is null or p_alerts_allowed is null
    or (p_platform = 'web' and (p_p256dh is null or p_auth is null)) then
    raise exception 'invalid subscription registration' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('push-endpoint:' || p_endpoint, 0));
  select id, user_id, revoked_at is null into prior_id, prior_user, prior_active
    from public.push_subscriptions where endpoint = p_endpoint for update;
  for owner_to_lock in
    select distinct owners.owner_id from unnest(array[p_user_id, prior_user]) as owners(owner_id)
      where owners.owner_id is not null order by owners.owner_id
  loop
    perform pg_advisory_xact_lock(hashtextextended('push-owner:' || owner_to_lock::text, 0));
  end loop;
  select count(*) into active_count from public.push_subscriptions
    where user_id = p_user_id and revoked_at is null
      and (prior_id is null or id <> prior_id);
  if not (coalesce(prior_user = p_user_id, false) and coalesce(prior_active, false))
    and active_count >= 10 then
    return 'capacity';
  end if;
  insert into public.push_subscriptions(user_id, endpoint, p256dh, auth, user_agent, revoked_at,
                                        platform, alerts_allowed)
    values (p_user_id, p_endpoint, p_p256dh, p_auth, p_user_agent, null, p_platform, p_alerts_allowed)
    on conflict (endpoint) do update set
      user_id = excluded.user_id,
      p256dh = excluded.p256dh,
      auth = excluded.auth,
      user_agent = excluded.user_agent,
      platform = excluded.platform,
      alerts_allowed = excluded.alerts_allowed,
      revoked_at = null;
  return 'registered';
end;
$$;
revoke all on function public.register_push_subscription(uuid,text,text,text,text,text,boolean)
  from public, anon, authenticated;
grant execute on function public.register_push_subscription(uuid,text,text,text,text,text,boolean) to service_role;

-- The sender is told which provider to use. Only the last statement changed
-- from 20261004110000.
create or replace function public.start_rest_alert_device_attempt(
  p_alert_id uuid,p_claim_id uuid,p_subscription_id uuid,p_attempt_id uuid,
  p_now timestamptz,p_lease_seconds integer
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  alert public.rest_alerts%rowtype;
  sub public.push_subscriptions%rowtype;
  receipt public.rest_alert_deliveries%rowtype;
begin
  select * into alert from public.rest_alerts where id=p_alert_id for update;
  if not found or alert.delivery_claim_id is distinct from p_claim_id
    or alert.delivery_lease_until is null or alert.delivery_lease_until <= p_now
    or alert.cancelled_at is not null or alert.sent_at is not null then
    return jsonb_build_object('status','stale_claim');
  end if;
  if (alert.kind = 'rest' and p_now >= alert.fire_at + interval '60 seconds')
    or (alert.kind <> 'rest' and p_now >= alert.fire_at + interval '6 hours') then
    return jsonb_build_object('status','expired');
  end if;
  select * into sub from public.push_subscriptions where id=p_subscription_id for update;
  if not found or sub.user_id <> alert.user_id or sub.revoked_at is not null
    or exists (select 1 from public.push_subscription_revocations r where r.subscription_id=sub.id) then
    update public.rest_alert_deliveries set status='permanent', error_code='subscription_changed'
      where alert_id=p_alert_id and subscription_id=p_subscription_id and status in ('pending','retryable');
    return jsonb_build_object('status','subscription_changed');
  end if;
  select * into receipt from public.rest_alert_deliveries
    where alert_id=p_alert_id and subscription_id=p_subscription_id for update;
  if not found or receipt.status not in ('pending','retryable') or receipt.attempt_count >= 3
    or (receipt.next_attempt_at is not null and receipt.next_attempt_at > p_now) then
    return jsonb_build_object('status','not_eligible');
  end if;
  update public.rest_alert_deliveries set status='sending',attempt_count=attempt_count+1,
    attempt_id=p_attempt_id,claim_id=p_claim_id,
    lease_until=p_now + make_interval(secs => p_lease_seconds),next_attempt_at=null
    where alert_id=p_alert_id and subscription_id=p_subscription_id;
  update public.rest_alerts set delivery_lease_until=p_now + make_interval(secs => p_lease_seconds)
    where id=p_alert_id and delivery_claim_id=p_claim_id;
  return jsonb_build_object('status','started','endpoint',sub.endpoint,
    'p256dh',sub.p256dh,'auth',sub.auth,'attempt',receipt.attempt_count+1,
    'platform',sub.platform,'alerts_allowed',sub.alerts_allowed);
end;
$$;
revoke all on function public.start_rest_alert_device_attempt(uuid,uuid,uuid,uuid,timestamptz,integer)
  from public, anon, authenticated;
grant execute on function public.start_rest_alert_device_attempt(uuid,uuid,uuid,uuid,timestamptz,integer) to service_role;
