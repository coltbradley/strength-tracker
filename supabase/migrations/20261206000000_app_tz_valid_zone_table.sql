-- ST-107: app_tz() must be cheap. It is called once per row by eleven views
-- (v_weekly_summary, v_trend_digest, v_weekly_volume, v_adherence,
-- v_current_tm, v_injury_state, v_checkins_local, v_coach_spend_daily,
-- v_coach_spend_clock, v_cycle_screen, v_weekly_endurance).
--
-- 20261004010000 (BE-098) made it check each stored zone against
-- pg_catalog.pg_timezone_names on every call. That view is a set-returning
-- function that enumerates the whole time zone database, so with only 413
-- sets in production v_weekly_summary and v_trend_digest hit the statement
-- timeout (8.6-10.5 s) and MCP get_trends / get_week_summary failed.
--
-- The guard itself stays: a legacy invalid zone must still fall back rather
-- than take the views down, and nothing repairs legacy rows. What changes is
-- where the list of valid names comes from: a small table, filled once from
-- pg_timezone_names and looked up by primary key. The write-time trigger uses
-- the same table, so what app_tz() accepts and what a write may store are one
-- list. A zone the server's tz database adds later is accepted once a migration
-- refreshes this table (refresh_valid_time_zones()); until then it is rejected
-- at write time, never silently ignored at read time.

create table public.valid_time_zones (
  name text primary key
);

insert into public.valid_time_zones (name)
select distinct z.name from pg_catalog.pg_timezone_names z
on conflict do nothing;

alter table public.valid_time_zones enable row level security;

create policy valid_time_zones_read on public.valid_time_zones
  for select to anon, authenticated
  using (true);

grant select on public.valid_time_zones to anon, authenticated, service_role;

-- Operator-only refresh after a tz database upgrade. Not callable by clients.
create or replace function public.refresh_valid_time_zones()
returns integer
language sql
set search_path = public, pg_temp
as $$
  with added as (
    insert into public.valid_time_zones (name)
    select distinct z.name from pg_catalog.pg_timezone_names z
    on conflict do nothing
    returning 1
  )
  select count(*)::int from added
$$;

revoke all on function public.refresh_valid_time_zones() from public, anon, authenticated;

create or replace function public.validate_user_config_timezone()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from public.valid_time_zones z where z.name = new.tz
  ) then
    raise exception using
      errcode = '22023',
      message = 'tz must be a recognized IANA time zone';
  end if;
  return new;
end
$$;

create or replace function public.app_tz(p_user_id uuid) returns text
language sql stable
set search_path = public, pg_temp
as $$
  select coalesce(
    (
      select c.tz
      from public.user_config c
      join public.valid_time_zones z on z.name = c.tz
      where c.user_id = p_user_id
    ),
    (
      select c.value
      from public.app_config c
      join public.valid_time_zones z on z.name = c.value
      where c.key = 'tz'
    ),
    'UTC'
  )
$$;
