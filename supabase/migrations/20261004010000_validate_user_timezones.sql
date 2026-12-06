-- User-entered timezone text feeds AT TIME ZONE across the read model. Reject
-- an invalid override at the write boundary, and keep legacy bad values from
-- taking views down while operators review them. This migration deliberately
-- does not rewrite existing user_config or app_config rows.

create or replace function public.validate_user_config_timezone()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from pg_catalog.pg_timezone_names z where z.name = new.tz
  ) then
    raise exception using
      errcode = '22023',
      message = 'tz must be a recognized IANA time zone';
  end if;
  return new;
end
$$;

create trigger user_config_validate_timezone
before insert or update on public.user_config
for each row execute function public.validate_user_config_timezone();

create or replace function public.app_tz(p_user_id uuid) returns text
language sql stable
set search_path = public, pg_temp
as $$
  select coalesce(
    (
      select c.tz
      from public.user_config c
      where c.user_id = p_user_id
        and exists (select 1 from pg_catalog.pg_timezone_names z where z.name = c.tz)
    ),
    (
      select c.value
      from public.app_config c
      where c.key = 'tz'
        and exists (select 1 from pg_catalog.pg_timezone_names z where z.name = c.value)
    ),
    'UTC'
  )
$$;

create or replace function public.app_tz() returns text
language sql stable
set search_path = public, pg_temp
as $$ select public.app_tz(auth.uid()) $$;
