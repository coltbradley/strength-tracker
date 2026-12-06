-- Replace one open alert per user/kind transactionally, and retain a retry
-- record when a push provider says a subscription endpoint is gone.

create or replace function public.replace_rest_alert(
  p_alert_id uuid,
  p_user_id uuid,
  p_kind text,
  p_fire_at timestamptz,
  p_label text
) returns uuid
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  prior rest_alerts%rowtype;
begin
  if p_alert_id is null or p_user_id is null or p_fire_at is null or p_kind is null
    or p_label is null or p_kind not in ('rest', 'ostrc_weekly', 'next_morning_pain') then
    raise exception 'invalid alert replacement input' using errcode = '22023';
  end if;

  -- This lock is the replacement's serialization point. Different kinds do
  -- not block one another; the last lock-linearized accepted call stays open.
  perform pg_advisory_xact_lock(
    hashtextextended('rest_alert:' || p_user_id::text || ':' || p_kind, 0)
  );

  select * into prior from public.rest_alerts where id = p_alert_id;
  if found then
    if prior.user_id <> p_user_id or prior.kind <> p_kind
      or prior.fire_at is distinct from p_fire_at or prior.label is distinct from p_label then
      raise exception 'alert request id reused with different input'
        using errcode = '23505';
    end if;
    -- A replay returns the same result and never cancels a newer request.
    return prior.id;
  end if;

  update public.rest_alerts
     set cancelled_at = now()
   where user_id = p_user_id
     and kind = p_kind
     and sent_at is null
     and cancelled_at is null;

  insert into public.rest_alerts(id, user_id, kind, fire_at, label)
  values (p_alert_id, p_user_id, p_kind, p_fire_at, p_label);
  return p_alert_id;
end;
$$;

revoke all on function public.replace_rest_alert(uuid, uuid, text, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.replace_rest_alert(uuid, uuid, text, timestamptz, text)
  to service_role;

-- The composite FK keeps the owner attached to the exact subscription if an
-- endpoint row is reassigned during account switching.
alter table public.push_subscriptions
  add constraint push_subscriptions_id_user_unique unique (id, user_id);

create table public.push_subscription_revocations (
  id uuid primary key default gen_random_uuid(),
  subscription_id uuid not null unique,
  user_id uuid not null,
  provider_status smallint not null check (provider_status in (404, 410)),
  attempts integer not null default 0 check (attempts between 0 and 1000000),
  last_attempt_at timestamptz,
  last_error_code text check (last_error_code is null or length(last_error_code) <= 16),
  created_at timestamptz not null default now(),
  constraint push_subscription_revocations_owner_fk
    foreign key (subscription_id, user_id)
    references public.push_subscriptions(id, user_id)
    on update cascade on delete cascade
);

alter table public.push_subscription_revocations enable row level security;
revoke all on table public.push_subscription_revocations from public, anon, authenticated;
grant select, insert, update, delete on table public.push_subscription_revocations to service_role;

create index push_subscription_revocations_retry
  on public.push_subscription_revocations(user_id, created_at, id);

create or replace function public.queue_push_subscription_revocation(
  p_subscription_id uuid,
  p_user_id uuid,
  p_provider_status smallint
) returns uuid
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  actual_user_id uuid;
  job_id uuid;
begin
  if p_subscription_id is null or p_user_id is null
    or p_provider_status not in (404, 410) then
    raise exception 'invalid subscription revocation input' using errcode = '22023';
  end if;
  select user_id into actual_user_id
    from public.push_subscriptions where id = p_subscription_id;
  if actual_user_id is null or actual_user_id <> p_user_id then
    raise exception 'subscription owner mismatch' using errcode = '42501';
  end if;

  insert into public.push_subscription_revocations(subscription_id, user_id, provider_status)
  values (p_subscription_id, p_user_id, p_provider_status)
  on conflict (subscription_id) do update
    set provider_status = excluded.provider_status,
        last_error_code = null
  returning id into job_id;
  return job_id;
end;
$$;

revoke all on function public.queue_push_subscription_revocation(uuid, uuid, smallint)
  from public, anon, authenticated;
grant execute on function public.queue_push_subscription_revocation(uuid, uuid, smallint)
  to service_role;

create or replace function public.retry_push_subscription_revocation(
  p_job_id uuid
) returns text
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  job public.push_subscription_revocations%rowtype;
begin
  select * into job from public.push_subscription_revocations where id = p_job_id for update;
  if not found then return 'missing'; end if;

  begin
    update public.push_subscriptions
       set revoked_at = coalesce(revoked_at, now())
     where id = job.subscription_id and user_id = job.user_id;
    delete from public.push_subscription_revocations where id = job.id;
    return 'resolved';
  exception when others then
    update public.push_subscription_revocations
       set attempts = least(attempts + 1, 1000000),
           last_attempt_at = now(),
           last_error_code = sqlstate
     where id = job.id;
    return 'pending';
  end;
end;
$$;

revoke all on function public.retry_push_subscription_revocation(uuid)
  from public, anon, authenticated;
grant execute on function public.retry_push_subscription_revocation(uuid)
  to service_role;
