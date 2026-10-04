-- Bound push fanout and make each provider attempt recoverable without
-- resending a device whose acceptance may have happened before a worker died.

alter table public.rest_alerts
  add column delivery_claim_id uuid,
  add column delivery_lease_until timestamptz,
  add column delivery_cursor uuid,
  add column delivery_scan_complete boolean not null default false,
  add column delivery_next_attempt_at timestamptz,
  add column delivery_unattempted integer not null default 0
    check (delivery_unattempted >= 0);

create index rest_alerts_delivery_due
  on public.rest_alerts(delivery_next_attempt_at, fire_at, id)
  where sent_at is null and cancelled_at is null;

create table public.rest_alert_deliveries (
  alert_id uuid not null references public.rest_alerts(id) on delete cascade,
  subscription_id uuid not null references public.push_subscriptions(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending','sending','sent','retryable','permanent','ambiguous')),
  attempt_count integer not null default 0 check (attempt_count between 0 and 3),
  attempt_id uuid,
  claim_id uuid,
  lease_until timestamptz,
  next_attempt_at timestamptz,
  provider_status smallint,
  error_code text check (error_code is null or length(error_code) <= 32),
  sent_at timestamptz,
  primary key (alert_id, subscription_id)
);

alter table public.rest_alert_deliveries enable row level security;
revoke all on table public.rest_alert_deliveries from public, anon, authenticated;
grant select, insert, update, delete on table public.rest_alert_deliveries to service_role;
create index rest_alert_deliveries_due
  on public.rest_alert_deliveries(alert_id, status, next_attempt_at, subscription_id);

-- Serialize registrations by endpoint and owner. The endpoint lock makes
-- reassignment atomic; owner locks make the active-device count authoritative.
create or replace function public.register_push_subscription(
  p_user_id uuid,
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_user_agent text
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
  if p_user_id is null or p_endpoint is null or p_p256dh is null or p_auth is null then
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
  insert into public.push_subscriptions(user_id, endpoint, p256dh, auth, user_agent, revoked_at)
    values (p_user_id, p_endpoint, p_p256dh, p_auth, p_user_agent, null)
    on conflict (endpoint) do update set
      user_id = excluded.user_id,
      p256dh = excluded.p256dh,
      auth = excluded.auth,
      user_agent = excluded.user_agent,
      revoked_at = null;
  return 'registered';
end;
$$;
revoke all on function public.register_push_subscription(uuid,text,text,text,text)
  from public, anon, authenticated;
grant execute on function public.register_push_subscription(uuid,text,text,text,text) to service_role;

-- One active worker owns an alert row. Expired in-flight provider sends become
-- ambiguous, while pre-send pending rows remain safe to retry.
create or replace function public.claim_rest_alert_delivery(
  p_alert_id uuid,
  p_claim_id uuid,
  p_now timestamptz,
  p_lease_seconds integer
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  alert public.rest_alerts%rowtype;
  ambig integer;
  unattempted integer;
begin
  if p_alert_id is null or p_claim_id is null or p_now is null
    or p_lease_seconds not between 10 and 120 then
    raise exception 'invalid alert claim' using errcode = '22023';
  end if;
  select * into alert from public.rest_alerts where id = p_alert_id for update skip locked;
  if not found then return jsonb_build_object('status','busy'); end if;
  if alert.cancelled_at is not null or alert.sent_at is not null then
    return jsonb_build_object('status','closed');
  end if;
  if alert.fire_at > p_now then return jsonb_build_object('status','not_due'); end if;
  if alert.delivery_next_attempt_at is not null and alert.delivery_next_attempt_at > p_now then
    return jsonb_build_object('status','not_due');
  end if;
  if alert.delivery_lease_until is not null and alert.delivery_lease_until > p_now then
    return jsonb_build_object('status','busy');
  end if;
  if alert.delivery_claim_id is not null then
    update public.rest_alert_deliveries set status = 'ambiguous', lease_until = null,
      error_code = 'claim_expired'
      where alert_id = p_alert_id and status = 'sending'
        and lease_until <= p_now;
    get diagnostics ambig = row_count;
    if ambig > 0 then
      update public.rest_alerts set error = 'Some device sends became ambiguous after worker loss.'
        where id = p_alert_id;
    end if;
  end if;
  if alert.kind = 'rest' and p_now >= alert.fire_at + interval '60 seconds' then
    select count(*)::integer into unattempted
      from public.push_subscriptions s
      left join public.rest_alert_deliveries d
        on d.alert_id=p_alert_id and d.subscription_id=s.id
      where s.user_id=alert.user_id and s.revoked_at is null
        and coalesce(d.attempt_count,0)=0
        and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id);
    update public.rest_alert_deliveries set status = 'permanent', error_code = 'expired'
      where alert_id = p_alert_id and status in ('pending','retryable');
    update public.rest_alerts set sent_at = coalesce(sent_at, p_now),
      error = format('Rest alert expired; %s devices were not attempted.', unattempted),
      delivery_unattempted = unattempted,
      delivery_claim_id = null, delivery_lease_until = null
      where id = p_alert_id;
    return jsonb_build_object('status','expired');
  end if;
  if alert.kind <> 'rest' and p_now >= alert.fire_at + interval '6 hours' then
    update public.rest_alerts set sent_at = coalesce(sent_at, p_now), error = 'Alert expired before delivery.',
      delivery_claim_id = null, delivery_lease_until = null where id = p_alert_id;
    return jsonb_build_object('status','expired');
  end if;
  update public.rest_alerts set delivery_claim_id = p_claim_id,
    delivery_lease_until = p_now + make_interval(secs => p_lease_seconds),
    delivery_next_attempt_at = null
    where id = p_alert_id;
  return jsonb_build_object('status','claimed','claim_id',p_claim_id,
    'alert_id',alert.id,'user_id',alert.user_id,'kind',alert.kind,
    'label',alert.label,'fire_at',alert.fire_at,
    'cursor',alert.delivery_cursor,'scan_complete',alert.delivery_scan_complete);
end;
$$;
revoke all on function public.claim_rest_alert_delivery(uuid,uuid,timestamptz,integer)
  from public, anon, authenticated;
grant execute on function public.claim_rest_alert_delivery(uuid,uuid,timestamptz,integer) to service_role;

-- Return one stable page and create durable pending receipts before fanout.
create or replace function public.prepare_rest_alert_delivery_page(
  p_alert_id uuid, p_claim_id uuid, p_now timestamptz, p_limit integer default 50
) returns table(subscription_id uuid, endpoint text, p256dh text, auth text,
  receipt_status text, attempt_count integer, next_attempt_at timestamptz,
  has_more boolean, remaining_count integer)
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  alert public.rest_alerts%rowtype;
  page_count integer;
  last_id uuid;
  remaining integer;
  has_more_rows boolean;
begin
  if p_limit not between 1 and 50 then raise exception 'invalid page limit' using errcode='22023'; end if;
  select * into alert from public.rest_alerts where id=p_alert_id for update;
  if not found or alert.delivery_claim_id is distinct from p_claim_id
    or alert.delivery_lease_until is null or alert.delivery_lease_until <= p_now
    or alert.cancelled_at is not null or alert.sent_at is not null then
    raise exception 'stale delivery claim' using errcode='40001';
  end if;
  if not alert.delivery_scan_complete then
    with page as (
      select s.id, s.user_id from public.push_subscriptions s
      where s.user_id=alert.user_id and s.revoked_at is null
        and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id)
        and (alert.delivery_cursor is null or s.id > alert.delivery_cursor)
      order by s.id limit p_limit + 1
    ) select count(*)::integer, (array_agg(id order by id) filter (where ordinal <= p_limit))[least(p_limit, count(*)::integer)],
      count(*) filter (where ordinal > p_limit)::integer
      into page_count, last_id, remaining
      from (select page.*, row_number() over (order by id) as ordinal from page) q;
    has_more_rows := remaining > 0;
    if has_more_rows and last_id is not null then
      select count(*)::integer into remaining from public.push_subscriptions s
        where s.user_id=alert.user_id and s.revoked_at is null and s.id > last_id
          and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id);
    else
      remaining := 0;
    end if;
    insert into public.rest_alert_deliveries(alert_id,subscription_id,user_id)
      select p_alert_id, s.id, alert.user_id from public.push_subscriptions s
      where s.user_id=alert.user_id and s.revoked_at is null
        and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id)
        and (alert.delivery_cursor is null or s.id > alert.delivery_cursor)
      order by s.id limit p_limit
      on conflict on constraint rest_alert_deliveries_pkey do nothing;
    return query select s.id,s.endpoint,s.p256dh,s.auth,d.status,d.attempt_count,d.next_attempt_at,
      has_more_rows,remaining
      from public.push_subscriptions s join public.rest_alert_deliveries d
        on d.alert_id=p_alert_id and d.subscription_id=s.id
      where s.user_id=alert.user_id and s.revoked_at is null
        and (alert.delivery_cursor is null or s.id > alert.delivery_cursor)
      order by s.id limit p_limit;
    return;
  end if;
  update public.rest_alert_deliveries d set status='permanent', error_code='subscription_changed'
    where d.alert_id=p_alert_id and d.status in ('pending','retryable') and not exists (
      select 1 from public.push_subscriptions s where s.id=d.subscription_id
        and s.user_id=alert.user_id and s.revoked_at is null
    );
  return query select s.id,s.endpoint,s.p256dh,s.auth,d.status,d.attempt_count,d.next_attempt_at,
    false,0
    from public.rest_alert_deliveries d join public.push_subscriptions s on s.id=d.subscription_id
    where d.alert_id=p_alert_id and d.status in ('pending','retryable')
      and coalesce(d.next_attempt_at,p_now) <= p_now
      and s.user_id=alert.user_id and s.revoked_at is null
      and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id)
    order by coalesce(d.next_attempt_at,p_now),s.id limit p_limit;
end;
$$;
revoke all on function public.prepare_rest_alert_delivery_page(uuid,uuid,timestamptz,integer)
  from public, anon, authenticated;
grant execute on function public.prepare_rest_alert_delivery_page(uuid,uuid,timestamptz,integer) to service_role;

-- Mark exactly one provider attempt as sending after rechecking owner,
-- subscription activity and the parent lease. No transaction spans HTTP.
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
    'p256dh',sub.p256dh,'auth',sub.auth,'attempt',receipt.attempt_count+1);
end;
$$;
revoke all on function public.start_rest_alert_device_attempt(uuid,uuid,uuid,uuid,timestamptz,integer)
  from public, anon, authenticated;
grant execute on function public.start_rest_alert_device_attempt(uuid,uuid,uuid,uuid,timestamptz,integer) to service_role;

create or replace function public.finish_rest_alert_device_attempt(
  p_alert_id uuid,p_claim_id uuid,p_subscription_id uuid,p_attempt_id uuid,
  p_status text,p_provider_status smallint,p_error_code text,p_next_attempt_at timestamptz,p_now timestamptz
) returns boolean
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare changed integer;
begin
  if p_status not in ('sent','retryable','permanent','ambiguous') then
    raise exception 'invalid delivery status' using errcode='22023';
  end if;
  update public.rest_alert_deliveries d set
    status=p_status,provider_status=p_provider_status,
    error_code=left(p_error_code,32),next_attempt_at=p_next_attempt_at,
    lease_until=null,sent_at=case when p_status='sent' then p_now else null end
  from public.rest_alerts a
  where d.alert_id=p_alert_id and d.subscription_id=p_subscription_id
    and d.attempt_id=p_attempt_id and d.claim_id=p_claim_id and d.status='sending'
    and a.id=d.alert_id and a.delivery_claim_id=p_claim_id
    and a.delivery_lease_until > p_now;
  get diagnostics changed=row_count;
  return changed=1;
end;
$$;
revoke all on function public.finish_rest_alert_device_attempt(uuid,uuid,uuid,uuid,text,smallint,text,timestamptz,timestamptz)
  from public, anon, authenticated;
grant execute on function public.finish_rest_alert_device_attempt(uuid,uuid,uuid,uuid,text,smallint,text,timestamptz,timestamptz) to service_role;

-- A cancellation closes future attempts, but a worker already inside the
-- provider request may still return an exact result. If that worker died,
-- reconcile its expired receipt as ambiguous without ever retrying the send.
create or replace function public.recover_closed_delivery_attempts(
  p_now timestamptz, p_limit integer default 100
) returns integer
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare changed integer;
begin
  if p_now is null or p_limit is null or p_limit not between 1 and 100 then
    raise exception 'invalid recovery bounds' using errcode='22023';
  end if;
  with stale as (
    select d.alert_id,d.subscription_id
    from public.rest_alert_deliveries d
    join public.rest_alerts a on a.id=d.alert_id
    where d.status='sending' and d.lease_until is not null and d.lease_until <= p_now
      and (a.cancelled_at is not null or a.sent_at is not null)
    order by d.lease_until,d.alert_id,d.subscription_id
    for update of d skip locked
    limit p_limit
  )
  update public.rest_alert_deliveries d set status='ambiguous',lease_until=null,
    error_code='closed_alert_worker_lost'
  from stale s where d.alert_id=s.alert_id and d.subscription_id=s.subscription_id
    and d.status='sending' and d.lease_until <= p_now;
  get diagnostics changed=row_count;
  return changed;
end;
$$;
revoke all on function public.recover_closed_delivery_attempts(timestamptz,integer)
  from public, anon, authenticated;
grant execute on function public.recover_closed_delivery_attempts(timestamptz,integer) to service_role;

create or replace function public.finish_rest_alert_delivery_claim(
  p_alert_id uuid,p_claim_id uuid,p_now timestamptz,p_error text default null,
  p_cursor uuid default null,p_scan_complete boolean default true,p_unattempted integer default 0
) returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  alert public.rest_alerts%rowtype;
  pending_count integer;
  sent_count integer;
  next_at timestamptz;
  terminal_at timestamptz;
  unattempted integer;
begin
  select * into alert from public.rest_alerts where id=p_alert_id for update;
  if not found or alert.delivery_claim_id is distinct from p_claim_id
    or alert.delivery_lease_until is null or alert.delivery_lease_until <= p_now
    or alert.cancelled_at is not null or alert.sent_at is not null then
    return jsonb_build_object('status','stale_claim');
  end if;
  if alert.kind='rest' and p_now >= alert.fire_at + interval '60 seconds' then
    select count(*)::integer into unattempted
      from public.push_subscriptions s
      left join public.rest_alert_deliveries d
        on d.alert_id=p_alert_id and d.subscription_id=s.id
      where s.user_id=alert.user_id and s.revoked_at is null
        and coalesce(d.attempt_count,0)=0
        and not exists (select 1 from public.push_subscription_revocations r where r.subscription_id=s.id);
    update public.rest_alert_deliveries set status='permanent',error_code='expired'
      where alert_id=p_alert_id and status in ('pending','retryable');
    update public.rest_alerts set sent_at=coalesce(sent_at,p_now),
      error=format('Rest alert expired; %s devices were not attempted.', unattempted),
      delivery_unattempted=unattempted,
      delivery_claim_id=null,delivery_lease_until=null
      where id=p_alert_id;
    return jsonb_build_object('status','expired','unattempted',unattempted);
  end if;
  select count(*) into pending_count from public.rest_alert_deliveries
    where alert_id=p_alert_id and status in ('pending','sending','retryable');
  select count(*) into sent_count from public.rest_alert_deliveries
    where alert_id=p_alert_id and status='sent';
  select min(next_attempt_at) into next_at from public.rest_alert_deliveries
    where alert_id=p_alert_id and status='retryable';
  if not p_scan_complete then next_at := p_now; end if;
  if pending_count > 0 or not p_scan_complete then
    update public.rest_alerts set delivery_claim_id=null,delivery_lease_until=null,
      delivery_next_attempt_at=coalesce(next_at,p_now),delivery_cursor=p_cursor,
      delivery_scan_complete=p_scan_complete,delivery_unattempted=greatest(p_unattempted,0)
      where id=p_alert_id;
    return jsonb_build_object('status','pending','sent_devices',sent_count,
      'unattempted',alert.delivery_unattempted,'next_attempt_at',next_at);
  end if;
  update public.rest_alerts set sent_at=p_now,
    error=case when sent_count > 0 then null else coalesce(p_error,'every endpoint failed') end,
    delivery_claim_id=null,delivery_lease_until=null,delivery_next_attempt_at=null
    where id=p_alert_id;
  return jsonb_build_object('status',case when sent_count > 0 then 'sent' else 'failed' end,
    'sent_devices',sent_count);
end;
$$;
revoke all on function public.finish_rest_alert_delivery_claim(uuid,uuid,timestamptz,text,uuid,boolean,integer)
  from public, anon, authenticated;
grant execute on function public.finish_rest_alert_delivery_claim(uuid,uuid,timestamptz,text,uuid,boolean,integer) to service_role;
