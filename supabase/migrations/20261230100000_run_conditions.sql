-- The conditions a run was run in, and what they cost it. Branch:
-- feat/run-conditions. Decision, sources, formulas and measured error rates:
-- docs/decisions.md 2026-12-28 "Weather of a run, and one correction for heat".
--
-- Evidence from outside, like the sync's own rows: endurance-sync asks a weather
-- service for the place rounded to 0.1 degree and whole UTC days, and writes what
-- it answered. Nothing derived is stored: the height correction, WBGT, the cost
-- of the heat and the air quality index are computed on read, each defined once.

-- 1. TABLES ------------------------------------------------------------------------

-- One row per outdoor run whose place is known. All values are the service's own,
-- at its grid point, averaged over the run's minutes; NULL was not given.
create table public.activity_weather (
  activity_id  uuid primary key,
  user_id      uuid not null references auth.users (id) on delete cascade,
  source       text not null,
  temp_c       numeric(4,1) not null,
  dew_c        numeric(4,1) not null,
  wind_mps     numeric(4,1),
  wind_deg     smallint,
  sun_wm2      smallint,
  rain_mm      numeric(5,1),
  max_temp_c   numeric(4,1) not null,
  -- The first and the last third of the run.
  early_temp_c numeric(4,1) not null,
  early_dew_c  numeric(4,1) not null,
  early_wind_mps numeric(4,1),
  early_sun_wm2 smallint,
  late_temp_c  numeric(4,1) not null,
  late_dew_c   numeric(4,1) not null,
  late_wind_mps numeric(4,1),
  late_sun_wm2 smallint,
  air_source   text,
  pm25_ugm3    numeric(6,1),
  ozone_ugm3   numeric(6,1),
  height_m     smallint,
  height_gap_m smallint,
  grid_km      smallint,
  fetched_at   timestamptz not null,
  version      smallint not null,
  constraint activity_weather_activity_user_fkey
    foreign key (activity_id, user_id) references public.activities (id, user_id) on delete cascade,
  constraint activity_weather_source check (source in ('open_meteo_forecast', 'open_meteo_era5', 'nasa_power')),
  constraint activity_weather_air_source check (air_source in ('open_meteo_cams')),
  constraint activity_weather_air check (air_source is not null or (pm25_ugm3 is null and ozone_ugm3 is null)),
  constraint activity_weather_temps check (
    least(temp_c, max_temp_c, early_temp_c, late_temp_c, dew_c, early_dew_c, late_dew_c) >= -80
    and greatest(temp_c, max_temp_c, early_temp_c, late_temp_c, dew_c, early_dew_c, late_dew_c) <= 60),
  constraint activity_weather_wind check (least(wind_mps, early_wind_mps, late_wind_mps) >= 0 and wind_deg between 0 and 359),
  constraint activity_weather_sun check (least(sun_wm2, early_sun_wm2, late_sun_wm2) >= 0 and greatest(sun_wm2, early_sun_wm2, late_sun_wm2) <= 1500),
  constraint activity_weather_rain check (rain_mm >= 0),
  constraint activity_weather_air_range check (pm25_ugm3 >= 0 and ozone_ugm3 >= 0)
);
comment on table public.activity_weather is
  'Weather of an outdoor run as a weather service gave it for the place rounded to 0.1 degree. Written by endurance-sync alone, '
  'never deleted by it. height_m: the run''s mean height. height_gap_m: that above the service''s grid point; NULL unknown. grid_km: how far that '
  'point is from the rounded place. Read v_activity_conditions, which has neither.';
create index activity_weather_user_idx on public.activity_weather (user_id);
create index activity_weather_activity_user_idx on public.activity_weather (activity_id, user_id);

-- What is still to be asked. No row: never asked.
create table public.weather_fetches (
  activity_id uuid primary key,
  user_id     uuid not null references auth.users (id) on delete cascade,
  attempts    smallint not null default 0,
  next_at     timestamptz not null,
  -- waiting: ask again at next_at. no_place: no route is stored, looked at again
  -- then. done: everything there is to have is in. gave_up: no source has it.
  state       text not null constraint weather_fetches_state check (state in ('waiting', 'no_place', 'done', 'gave_up')),
  constraint weather_fetches_activity_user_fkey
    foreign key (activity_id, user_id) references public.activities (id, user_id) on delete cascade
);
create index weather_fetches_user_idx on public.weather_fetches (user_id);
create index weather_fetches_activity_user_idx on public.weather_fetches (activity_id, user_id);

-- A service that said "too many" is left alone until it said to come back, by every run of the sync.
create table public.weather_sources (
  source     text primary key,
  held_until timestamptz not null
);
comment on table public.weather_sources is
  'Weather services that answered 429 (or are down), and until when none of our requests goes to them. Not about any person.';

-- The next days around where the athlete lately ran, one row each, replaced.
create table public.area_forecast (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  source       text not null constraint area_forecast_source check (source in ('open_meteo_forecast', 'us_weather_service')),
  fetched_at   timestamptz not null,
  height_gap_m smallint,
  -- [{"at", "temp_c", "dew_c", "wind_mps", "sun_wm2", "pm25", "ozone"}], an hour each.
  hours        jsonb not null constraint area_forecast_hours check (jsonb_typeof(hours) = 'array' and jsonb_array_length(hours) between 1 and 96)
);
comment on table public.area_forecast is
  'Forecast for the rounded area of the athlete''s recent runs, without the place. Written by endurance-sync while a run is planned '
  'today or tomorrow. Read run_outlook().';

alter table public.activity_weather enable row level security;
alter table public.weather_fetches enable row level security;
alter table public.weather_sources enable row level security;
alter table public.area_forecast enable row level security;
revoke all on table public.activity_weather, public.weather_fetches, public.weather_sources, public.area_forecast
  from public, anon, authenticated, service_role;
grant select on table public.activity_weather, public.area_forecast to authenticated;
grant select, insert, update on table public.activity_weather, public.weather_fetches, public.weather_sources, public.area_forecast to service_role;
create policy activity_weather_select on public.activity_weather for select to authenticated using (user_id = (select auth.uid()));
create policy area_forecast_select on public.area_forecast for select to authenticated using (user_id = (select auth.uid()));

insert into sync.never_sync (tbl, reason) values
  ('activity_weather', 'Derived again by the server: read on demand through v_activity_conditions under RLS'),
  ('area_forecast', 'Replaced every few hours: read on demand through run_outlook under RLS'),
  ('weather_fetches', 'The sync''s own queue; no client reads it'),
  ('weather_sources', 'Holds on weather services; about no person');

-- 2. THE ONE CORRECTION FOR HEAT ----------------------------------------------------

-- Wet-bulb globe temperature outdoors from temperature, dew point, sun and wind:
-- Ono and Tonouchi 2014 (Jpn J Biometeorol 50:147, fig. 6 equation, within 1 C over
-- six cities); humidity from the dew point by Magnus (Alduchov and Eskridge 1996).
-- Without sun or wind known: shade, and a light wind.
create function public.wbgt_c(p_temp double precision, p_dew double precision, p_sun double precision, p_wind double precision) returns double precision
language sql immutable parallel safe
set search_path = public, pg_temp
as $$
  select 0.735 * p_temp + 0.0374 * h + 0.00292 * p_temp * h + 7.619 * s - 4.557 * s * s - 0.0572 * coalesce(p_wind, 2) - 4.064
    from (select 100 * exp(17.625 * d / (243.04 + d) - 17.625 * p_temp / (243.04 + p_temp)) as h, greatest(0, least(1.1, coalesce(p_sun, 0) / 1000)) as s
            from (select least(p_dew, p_temp) as d) y) x
$$;
comment on function public.wbgt_c(double precision, double precision, double precision, double precision) is
  'Outdoor WBGT, C, from air temperature and dew point (C), sun (W/m2) and wind (m/s): Ono and Tonouchi 2014.';

-- Share of speed the heat takes: 0.03 is 3% slower. The published cost, for an
-- athlete nobody knows yet: 0.4% a degree of WBGT over 13. In 1,258 races speed fell 0.3 to
-- 0.4% a degree outside 7.5 to 15 C (Mantzios 2022), slower runners lose more and
-- from lower (Ely 2007), and more again at a held heart rate. Off by half either
-- way for one person, which every reader allows for. Heat of the last two weeks
-- takes part of it away: 5% of it for each day with a hot run, 40% at most.
create function public.heat_slower(p_wbgt double precision, p_heat_days int default 0) returns double precision
language sql immutable parallel safe
set search_path = public, pg_temp
as $$
  select 0.004 * greatest(0, p_wbgt - 13) * (1 - 0.05 * least(8, greatest(0, coalesce(p_heat_days, 0))))
$$;
comment on function public.heat_slower(double precision, int) is
  'THE correction for heat: the share of speed a WBGT costs, after so many days with a hot run in two weeks. Never write another; docs/rules/endurance-and-wellbeing.md.';

-- The same where only the watch's own thermometer is known: it sits on a warm
-- wrist, about 3 high, and knows no humidity. The phone's fallback is this one
-- (vectors/server/run_heat.json).
create function public.heat_slower_by_watch(p_temp double precision) returns double precision
language sql immutable parallel safe
set search_path = public, pg_temp
as $$
  select 0.003 * greatest(0, p_temp - 18)
$$;

-- US air quality index (EPA, breakpoints of 2024) of an hourly mean, the worse of the two; ug/m3, ozone at 25 C.
-- The index is defined over 24 h and 8 h: over an hour or two it is a guide.
create function public.air_quality_index(p_pm25 double precision, p_ozone double precision) returns int
language sql immutable parallel safe
set search_path = public, pg_temp
as $$
  select round(greatest(
    (select i0 + (i1 - i0) * (p_pm25 - c0) / (c1 - c0)
       from (values (0, 9, 0, 50), (9, 35.4, 50, 100), (35.4, 55.4, 100, 150), (55.4, 125.4, 150, 200), (125.4, 225.4, 200, 300), (225.4, 1e6, 300, 300)) b(c0, c1, i0, i1)
      where p_pm25 >= c0 and p_pm25 < c1),
    (select i0 + (i1 - i0) * (p_ozone / 1.96 - c0) / (c1 - c0)
       from (values (0, 54, 0, 50), (54, 70, 50, 100), (70, 85, 100, 150), (85, 105, 150, 200), (105, 200, 200, 300), (200, 1e6, 300, 300)) b(c0, c1, i0, i1)
      where p_ozone / 1.96 >= c0 and p_ozone / 1.96 < c1)))::int
$$;

-- What a run was run in, at its own height, and what the heat cost it. No place,
-- and nothing that would give one away.
create view public.v_activity_conditions with (security_invoker = true) as
select w.activity_id, w.user_id, a.started_at,
       round((w.temp_c + h.up)::numeric, 1) as temp_c, round((least(w.dew_c + h.up_dew, w.temp_c + h.up))::numeric, 1) as dew_c,
       round((w.max_temp_c + h.up)::numeric, 1) as max_temp_c, round((w.early_temp_c + h.up)::numeric, 1) as early_temp_c,
       round((w.late_temp_c + h.up)::numeric, 1) as late_temp_c,
       w.wind_mps, w.wind_deg, w.sun_wm2, w.rain_mm, w.pm25_ugm3, w.ozone_ugm3, public.air_quality_index(w.pm25_ugm3, w.ozone_ugm3) as aqi,
       round(g.whole::numeric, 1) as wbgt_c, d.n as heat_days,
       round(public.heat_slower(g.whole, d.n)::numeric, 4) as slower,
       round((public.heat_slower(g.late, d.n) - public.heat_slower(g.early, d.n))::numeric, 4) as late_slower,
       w.height_m as mean_height_m, w.source, w.air_source, w.fetched_at
  from public.activity_weather w
  join public.v_live_activities a on a.id = w.activity_id and a.user_id = w.user_id
 -- Air cools 6.5 C a km up, its dew point about 2.
 cross join lateral (select -0.0065 * coalesce(w.height_gap_m, 0) as up, -0.002 * coalesce(w.height_gap_m, 0) as up_dew) h
 cross join lateral (select public.wbgt_c(w.temp_c + h.up, w.dew_c + h.up_dew, w.sun_wm2, w.wind_mps) as whole,
                            public.wbgt_c(w.early_temp_c + h.up, w.early_dew_c + h.up_dew, w.early_sun_wm2, w.early_wind_mps) as early,
                            public.wbgt_c(w.late_temp_c + h.up, w.late_dew_c + h.up_dew, w.late_sun_wm2, w.late_wind_mps) as late) g
 -- Days of the two weeks before, the athlete's own, with half an hour or more in real heat.
 cross join lateral (
   select count(distinct (b.started_at at time zone z.tz)::date)::int as n
     from (select public.app_tz(w.user_id) as tz offset 0) z cross join public.v_live_activities b join public.activity_weather x on x.activity_id = b.id and x.user_id = b.user_id
    where b.user_id = w.user_id and b.started_at >= a.started_at - interval '14 days' and b.started_at < a.started_at and b.elapsed_s >= 1800
      and public.wbgt_c(x.temp_c - 0.0065 * coalesce(x.height_gap_m, 0), x.dew_c - 0.002 * coalesce(x.height_gap_m, 0), x.sun_wm2, x.wind_mps) >= 18) d;
comment on view public.v_activity_conditions is
  'Weather of an outdoor run at its own height: temperature, dew point, wind, sun, rain, air quality, WBGT; heat_days (days with a hot run '
  'in the two weeks before); slower: the share of speed the heat cost, by heat_slower; late_slower: how much more it cost in the last third than in the '
  'first. No row: no weather is known, never mild. An endurance view (EB-19 allowlist).';
revoke all on table public.v_activity_conditions from public, anon, authenticated, service_role;
grant select on table public.v_activity_conditions to authenticated, service_role;

-- 3. WHAT THE SYNC ASKS NEXT --------------------------------------------------------

-- The mean height of runs, m, from their samples. No row: no heights.
create function public.run_heights(p_ids uuid[]) returns table (activity_id uuid, height_m int)
language sql stable
set search_path = public, pg_temp
as $$
  select s.activity_id, round(avg(x))::int from activity_streams s cross join lateral unnest(s.samples) x
   where s.activity_id = any (p_ids) and s.channel = 'altitude' group by s.activity_id having avg(x) is not null
$$;

-- Outdoor runs without their weather, the newest first, for everyone or one
-- athlete. The place is not here: the sync reads it from the route itself.
create function public.weather_due(p_limit int, p_user uuid default null)
returns table (activity_id uuid, user_id uuid, started_at timestamptz, elapsed_s int, height_m int, has_weather boolean, attempts int)
language sql stable
set search_path = public, pg_temp
as $$
  select a.id, a.user_id, a.started_at, a.elapsed_s::int,
         h.height_m,
         exists (select 1 from activity_weather w where w.activity_id = a.id and w.user_id = a.user_id), coalesce(f.attempts, 0)::int
    from (select l.* from v_live_activities l
            left join weather_fetches f on f.activity_id = l.id and f.user_id = l.user_id
           where (p_user is null or l.user_id = p_user) and l.sport in ('run', 'trail_run', 'track') and l.started_at >= '2001-01-01'
             and l.elapsed_s > 0 and l.started_at + make_interval(secs => l.elapsed_s) < now()
             and (f.activity_id is null or (f.state in ('waiting', 'no_place') and f.next_at <= now()))
           order by l.started_at desc, l.id limit p_limit) a
    left join weather_fetches f on f.activity_id = a.id and f.user_id = a.user_id
    left join lateral run_heights(array[a.id]) h on true
   order by a.started_at desc, a.id
$$;

-- Athletes with a coach's run today or tomorrow and no forecast of the last six hours.
create function public.forecast_due(p_limit int, p_user uuid default null) returns table (user_id uuid)
language sql stable
set search_path = public, pg_temp
as $$
  select u.user_id
    from (select distinct s.user_id from v_external_plan_sessions s
           where (p_user is null or s.user_id = p_user) and s.modality = 'running'
             and s.planned_on between (now() at time zone app_tz(s.user_id))::date and (now() at time zone app_tz(s.user_id))::date + 1) u
    left join area_forecast f on f.user_id = u.user_id
   where f.user_id is null or f.fetched_at < now() - interval '6 hours'
   order by f.fetched_at nulls first limit p_limit
$$;

-- 4. BEFORE A RUN -------------------------------------------------------------------
--
-- For today and tomorrow, at the hour the athlete usually starts: only what
-- changes something. heat: 3% or more of speed, and until which hour it can be
-- started, or from which, with half of that at most. air: an index over 100, and
-- whether the other day is better. Null: nothing to say, or no fresh forecast.
create function public.run_outlook(p_user uuid default auth.uid()) returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  c_first constant int := 5;   -- nobody is sent out earlier, or later than
  c_last constant int := 21;
  f area_forecast%rowtype;
  v_tz text;
  v_now timestamp;
  v_hour int;
  v_long int;
  v_heat_days int;
  v_out jsonb := '[]';
  v_day date;
  v_at int;
  h record;
begin
  perform public.guardrail_assert_caller(p_user);
  select * into f from area_forecast where user_id = p_user and fetched_at > now() - interval '18 hours';
  if not found then return null; end if;
  v_tz := app_tz(p_user);
  v_now := now() at time zone v_tz;
  select percentile_disc(0.5) within group (order by extract(hour from r.started_at at time zone v_tz))::int,
         greatest(1, ceil(percentile_disc(0.5) within group (order by r.elapsed_s) / 3600.0))::int
    into v_hour, v_long
    from (select a.started_at, a.elapsed_s from v_live_activities a
           where a.user_id = p_user and a.sport in ('run', 'trail_run', 'track') and a.started_at > now() - interval '56 days'
           order by a.started_at desc limit 30) r;
  if v_hour is null then return null; end if;
  select count(distinct (c.started_at at time zone v_tz)::date)::int into v_heat_days
    from v_activity_conditions c join v_live_activities a on a.id = c.activity_id and a.user_id = c.user_id
   where c.user_id = p_user and c.started_at > now() - interval '14 days' and a.elapsed_s >= 1800 and c.wbgt_c >= 18;

  for v_day in select v_now::date + g from generate_series(0, 1) g loop
    -- Past the usual hour today, the question is about now.
    v_at := case when v_day = v_now::date then greatest(v_hour, extract(hour from v_now)::int) else v_hour end;
    with one as (
      select (x.at at time zone v_tz)::date as d, extract(hour from x.at at time zone v_tz)::int as hr,
             x.temp_c - 0.0065 * coalesce(f.height_gap_m, 0) as temp, x.dew_c - 0.002 * coalesce(f.height_gap_m, 0) as dew,
             x.sun_wm2 as sun, x.wind_mps as wind, x.pm25, x.ozone
        from jsonb_to_recordset(f.hours) x(at timestamptz, temp_c float8, dew_c float8, wind_mps float8, sun_wm2 float8, pm25 float8, ozone float8)
    ), starts as (
      select s.hr, count(*) as n, avg(o.temp) as temp, avg(o.dew) as dew,
             public.heat_slower(avg(public.wbgt_c(o.temp, o.dew, o.sun, o.wind)), v_heat_days) as slower,
             public.air_quality_index(avg(o.pm25), avg(o.ozone)) as aqi
        from one s join one o on o.d = s.d and o.hr between s.hr and s.hr + v_long - 1
       where s.d = v_day and s.hr between c_first and c_last and (v_day > v_now::date or s.hr >= extract(hour from v_now)::int)
       group by s.hr
    ), it as (select * from starts where hr = v_at and n = v_long)
    select it.*,
           (select max(s.hr) from starts s where s.hr < v_at and s.n = v_long and s.slower <= it.slower / 2 and coalesce(s.aqi, 0) <= 100
              and (v_day > v_now::date or s.hr > extract(hour from v_now)::int)
              and not exists (select 1 from starts b where b.hr < s.hr and b.slower > it.slower / 2)) as before,
           (select min(s.hr) from starts s where s.hr > v_at and s.n = v_long and s.slower <= it.slower / 2 and coalesce(s.aqi, 0) <= 100) as after,
           -- Moving it is only said when the other day is known to be clean, by a margin, and not hot; and today's usual hour is still to come.
           (select count(*) = v_long and public.air_quality_index(avg(o.pm25), avg(o.ozone)) <= least(100, it.aqi - 25)
                   and public.heat_slower(avg(public.wbgt_c(o.temp, o.dew, o.sun, o.wind)), v_heat_days) < 0.03
              from one o where o.d = case when v_day = v_now::date then v_day + 1 else v_day - 1 end
               and o.hr between v_hour and v_hour + v_long - 1
               and (v_day = v_now::date or v_hour > extract(hour from v_now)::int)) as other_ok
      into h from it;
    continue when not found;
    if h.aqi > 100 then
      v_out := v_out || jsonb_build_object('on', v_day, 'kind', 'air', 'hour', v_at, 'aqi', h.aqi, 'other_day_ok', coalesce(h.other_ok, false),
        'temp_c', round(h.temp::numeric, 1), 'dew_c', round(h.dew::numeric, 1), 'slower', round(h.slower::numeric, 4), 'before', null, 'after', null);
    elsif h.slower >= 0.03 then
      v_out := v_out || jsonb_build_object('on', v_day, 'kind', 'heat', 'hour', v_at, 'aqi', h.aqi, 'other_day_ok', false,
        'temp_c', round(h.temp::numeric, 1), 'dew_c', round(h.dew::numeric, 1), 'slower', round(h.slower::numeric, 4), 'before', h.before, 'after', h.after);
    end if;
  end loop;
  return nullif(v_out, '[]'::jsonb);
end
$$;
comment on function public.run_outlook(uuid) is
  'What the forecast changes about a run today or tomorrow at the athlete''s usual hour (local hours, 0 to 23), one line a day at most; before: '
  'the last start hour, after: the first, that halves the cost of the heat. Null: nothing, or nothing known. Never says the weather is fine.';

revoke all on function public.wbgt_c(double precision, double precision, double precision, double precision), public.heat_slower(double precision, int),
  public.heat_slower_by_watch(double precision), public.air_quality_index(double precision, double precision), public.run_heights(uuid[]), public.weather_due(int, uuid),
  public.forecast_due(int, uuid), public.run_outlook(uuid) from public, anon, authenticated, service_role;
grant execute on function public.wbgt_c(double precision, double precision, double precision, double precision), public.heat_slower(double precision, int),
  public.heat_slower_by_watch(double precision), public.air_quality_index(double precision, double precision), public.run_outlook(uuid) to authenticated, service_role;
grant execute on function public.run_heights(uuid[]), public.weather_due(int, uuid), public.forecast_due(int, uuid) to service_role;

-- 5. WHAT A RUN SAYS ----------------------------------------------------------------
--
-- run_efforts takes the correction in once, so held on (run_statuses, runs_held,
-- race_readiness) and ground per heartbeat rest on the same air. New columns:
--   slower     share of speed the heat cost (weather, else the watch's thermometer, else null)
--   late_heat  how much of late_pct was the day getting hotter or cooler, in points; it is in late_pct already
--   height_m   the mean height it was run at
--   by_weather slower is the weather's, not the watch's
drop function public.run_efforts(uuid, uuid[]);
create function public.run_efforts(p_user uuid, p_activities uuid[])
returns table (activity_id uuid, moving_s double precision, late_pct double precision,
               late_up_pct double precision, late_flat_pct double precision, late_down_pct double precision,
               beat_m double precision, beat_hr double precision, beat_s double precision, temp_c double precision,
               slower double precision, late_heat double precision, height_m double precision, by_weather boolean)
language sql stable
set search_path = public, pg_temp
as $$
  with conditions as materialized (
    select c.activity_id, c.slower, c.late_slower from v_activity_conditions c where c.user_id = p_user and c.activity_id = any (p_activities)
  ), pieces as (
    select st.activity_id, floor(x.t / 30)::int as b, max(x.t) as t_end, max(x.d) as d_end,
           avg(x.d) as d_mid, avg(x.a) as alt,
           avg(x.h) filter (where x.h between 30 and 250) as hr,
           count(*) filter (where x.h between 30 and 250) >= 0.8 * count(*) as hr_ok, avg(x.c) as c
      from activity_streams st
      join activity_streams sd on sd.activity_id = st.activity_id and sd.user_id = st.user_id and sd.channel = 'distance'
      left join activity_streams sa on sa.activity_id = st.activity_id and sa.user_id = st.user_id and sa.channel = 'altitude'
      left join activity_streams sh on sh.activity_id = st.activity_id and sh.user_id = st.user_id and sh.channel = 'heart_rate'
      left join activity_streams sc on sc.activity_id = st.activity_id and sc.user_id = st.user_id and sc.channel = 'temperature'
     cross join lateral unnest(st.samples, sd.samples, sa.samples, sh.samples, sc.samples) x(t, d, a, h, c)
     where st.user_id = p_user and st.activity_id = any (p_activities) and st.channel = 'time'
       and x.t is not null and x.d is not null
     group by 1, 2
  ), steps as (
    select p.*, t_end - lag(t_end) over w as dt, d_end - lag(d_end) over w as dd,
           lead(alt) over w - lag(alt) over w as rise, lead(d_mid) over w - lag(d_mid) over w as span
      from pieces p
    window w as (partition by p.activity_id order by p.b)
  ), moving as (
    select s.activity_id, s.dt, s.dd / s.dt as v, s.hr, s.hr_ok, s.c, g.slope, public.hill_cost(g.slope) as cost,
           case when g.slope > 0.05 then 'up' when g.slope < -0.05 then 'down' when g.slope is not null then 'flat' end as band,
           sum(s.dt) over (partition by s.activity_id order by s.b) as m
      from steps s
     cross join lateral (select case when s.span >= 40 and abs(s.rise / s.span) <= 0.45 then s.rise / s.span end as slope) g
     where s.dt between 15 and 60 and s.dd / s.dt between 0.5 and 7.5
  ), whole as (
    select mv.activity_id, max(mv.m) as total from moving mv group by 1
  ), high as (
    select p.activity_id, avg(p.alt)::float8 as m from pieces p group by 1
  ), sides as (
    select mv.activity_id, mv.band,
           sum(mv.v * mv.cost * mv.dt) filter (where mv.m > 600 and mv.m <= 600 + (w.total - 600) / 3)
             / sum(mv.dt) filter (where mv.m > 600 and mv.m <= 600 + (w.total - 600) / 3) as early,
           sum(mv.dt) filter (where mv.m > 600 and mv.m <= 600 + (w.total - 600) / 3) as early_s,
           sum(mv.v * mv.cost * mv.dt) filter (where mv.m > w.total - (w.total - 600) / 3)
             / sum(mv.dt) filter (where mv.m > w.total - (w.total - 600) / 3) as late,
           sum(mv.dt) filter (where mv.m > w.total - (w.total - 600) / 3) as late_s
      from moving mv join whole w on w.activity_id = mv.activity_id
     where w.total >= 5400 and mv.band is not null
     group by 1, 2
  ), held as (
    select s.activity_id,
           case when sum(least(s.early_s, s.late_s)) >= 600
                then exp(sum(ln(s.late / s.early) * least(s.early_s, s.late_s)) / sum(least(s.early_s, s.late_s))) end as ratio,
           max(s.late / s.early) filter (where s.band = 'up') as up,
           max(s.late / s.early) filter (where s.band = 'flat') as flat,
           max(s.late / s.early) filter (where s.band = 'down') as down
      from sides s
     where s.early_s >= 240 and s.late_s >= 240
     group by 1
  ), beats as (
    select mv.activity_id, sum(mv.dt) as s, sum(mv.v * mv.cost * mv.dt) / sum(mv.hr * mv.dt / 60) as metres,
           sum(mv.hr * mv.dt) / sum(mv.dt) as hr, avg(mv.c) as c
      from moving mv
     where mv.m > 600 and mv.m <= 4200 and abs(mv.slope) <= 0.10 and mv.v >= 1.5 and mv.hr_ok and mv.hr is not null
     group by 1
    having sum(mv.dt) >= 900
  )
  select w.activity_id, w.total, (h.ratio * k.late - 1) * 100, (h.up * k.late - 1) * 100, (h.flat * k.late - 1) * 100, (h.down * k.late - 1) * 100,
         b.metres, b.hr, b.s, b.c, coalesce(c.slower, public.heat_slower_by_watch(b.c)), (k.late - 1) * 100, t.m, c.slower is not null
    from whole w
    left join high t on t.activity_id = w.activity_id
    left join held h on h.activity_id = w.activity_id
    left join beats b on b.activity_id = w.activity_id
    left join conditions c on c.activity_id = w.activity_id
   cross join lateral (select exp(coalesce(c.late_slower, 0)::float8) as late) k
$$;
comment on function public.run_efforts(uuid, uuid[]) is
  'Held on (late_pct, by like slope, the change of the weather within the run taken off) and hill-adjusted metres per heartbeat (beat_m, as run; slower is what the heat cost) of the runs asked for, from their samples. Null: the run cannot say. Definitions: docs/decisions.md 2026-12-28; vectors/server/run_efforts.json.';
revoke all on function public.run_efforts(uuid, uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.run_efforts(uuid, uuid[]) to authenticated, service_role;

-- run_statuses from its definition of 20261228210100. Changed: the ground per
-- heartbeat is compared with the heat taken off, among runs whose heat differs
-- by 3 points at most and whose height differs by 500 m at most (VO2 max falls about 6% a km,
-- Wehrlin and Hallen 2006, and how much one has got used to it is not known). It was: 8 C on
-- the watch, nothing taken off. Both findings say so when it mattered.
-- It takes 2.5 of the usual spread to say it, not 2: it is asked again after every like run.
create or replace function public.run_statuses(p_user uuid, p_activities uuid[]) returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  -- A finding from samples must beat the person's own spread by this much
  -- (two-sided normal bound, turned into Student's t), and by a size worth saying.
  c_z constant float8 := 2.0;
  c_held_min constant float8 := 4;     -- points, late against early
  c_beat_min constant float8 := 3;     -- percent, the last 6 like runs
  c_beat_runs constant int := 6;
  c_beat_z constant float8 := 2.5;     -- wider than c_z: it is asked again at every like run
  c_min_before constant int := 6;      -- like runs before
  c_weeks constant int := 12;          -- what "lately" is for the plain facts
  v_facts run_fact[];
  t run_fact;
  v_first date;
  v_last date;
  v_race events%rowtype;
  v_lens text;
  v_measures jsonb;
  v_ultra_km numeric := public.guardrail_param(p_user, 'ultra.descent', 'min_race_km');
  v_efforts jsonb := '{}';
  v_sel jsonb := '{}';
  v_id uuid;
  v_ids uuid[] := '{}';
  v_held uuid[];
  v_beat uuid[];
  v_vals float8[];
  v_prev boolean;
  x record;
  s record;
  q record;
  v_found jsonb;
  v_checked jsonb;
  v_out jsonb := '[]';
  v_best jsonb;
  v_label text;
  v_easy boolean;
  v_since numeric;
  v_span text;
  v_base jsonb;
  v_verdict jsonb;
  v_n int;
  v_head text;
  v_support text;
  v_words text;
  v_heat boolean;
  v_by text;
begin
  perform public.guardrail_assert_caller(p_user);
  if coalesce(cardinality(p_activities), 0) = 0 then return v_out; end if;
  if cardinality(p_activities) > 10 then
    raise exception 'at most 10 runs at a time' using errcode = '22023';
  end if;

  -- The runs asked for and the 210 days before the oldest: one read.
  select min((a.started_at at time zone app_tz(p_user))::date), max((a.started_at at time zone app_tz(p_user))::date) into v_first, v_last
    from v_live_activities a where a.user_id = p_user and a.id = any (p_activities);
  if v_first is null then return v_out; end if;
  select array_agg(f order by f.started_at) into v_facts from public.run_facts(p_user, v_first - 210, v_last) f;

  -- Which older runs each is held against, so every sample is read once.
  foreach v_id in array p_activities loop
    select f.* into t from unnest(v_facts) f where f.activity_id = v_id;
    continue when t.activity_id is null or t.is_race;
    select e.* into v_race from events e where e.id = public.goal_race(p_user, t.run_on) and e.user_id = p_user;
    v_lens := public.goal_lens_name('race', v_race.distance_km, v_ultra_km);
    v_measures := coalesce(public.coach_goal_lens(v_lens) -> 'measures', '[]'::jsonb);
    v_held := '{}';
    v_beat := '{}';
    if v_measures ? 'decoupling' and t.minutes >= 90 and t.sport <> 'treadmill_run' then
      select coalesce(array_agg(p.activity_id order by p.started_at desc), '{}') into v_held
        from (select f.* from unnest(v_facts) f
               where f.started_at < t.started_at and f.run_on >= t.run_on - 182 and f.minutes between greatest(90, 0.6 * t.minutes) and 1.7 * t.minutes
                 and not f.is_race and f.sport <> 'treadmill_run'
                 and public.same_ground(t.sport, t.ascent_m, t.km, f.sport, f.ascent_m, f.km)
               order by f.started_at desc limit 14) p;
      v_ids := v_ids || v_id || v_held;
    end if;
    if v_measures ?| array['cs', 'decoupling'] and t.strap and t.avg_hr is not null and t.minutes >= 30 and t.sport <> 'treadmill_run' then
      select coalesce(array_agg(p.activity_id order by p.started_at desc), '{}') into v_beat
        from (select f.* from unnest(v_facts) f
               where f.started_at < t.started_at and f.run_on >= t.run_on - 182 and f.minutes >= 30 and f.strap and not f.is_race
                 and f.sport <> 'treadmill_run' and abs(f.avg_hr - t.avg_hr) <= 12
                 and public.same_ground(t.sport, t.ascent_m, t.km, f.sport, f.ascent_m, f.km)
               order by f.started_at desc limit 30) p;
      v_ids := v_ids || v_id || v_beat;
    end if;
    v_sel := v_sel || jsonb_build_object(v_id::text, jsonb_build_object('held', to_jsonb(v_held), 'beat', to_jsonb(v_beat)));
  end loop;
  if cardinality(v_ids) > 0 then
    select coalesce(jsonb_object_agg(e.activity_id::text, to_jsonb(e)), '{}'::jsonb) into v_efforts from public.run_efforts(p_user, v_ids) e;
  end if;

  foreach v_id in array p_activities loop
    select f.* into t from unnest(v_facts) f where f.activity_id = v_id;
    continue when t.activity_id is null;  -- not a counted run of theirs
    v_found := '[]';
    v_checked := '{}';
    v_race := null;

    if t.is_race then
      v_out := v_out || jsonb_build_object('activity_id', t.activity_id, 'on', t.run_on, 'kind', 'race', 'code', 'race',
        'headline', 'Race day. ' || coalesce('{km:' || round(t.km, 1) || '} in ', '') || public.minutes_words(t.elapsed_min) || '.',
        'support', null, 'checked', v_checked, 'basis_eligible', t.model_eligible);
      continue;
    end if;

    select e.* into v_race from events e where e.id = public.goal_race(p_user, t.run_on) and e.user_id = p_user;
    v_lens := public.goal_lens_name('race', v_race.distance_km, v_ultra_km);
    v_measures := coalesce(public.coach_goal_lens(v_lens) -> 'measures', '["long_run_min"]'::jsonb);

    -- The plan's own word for it (names what they meant; no measure).
    select p.source_labels, p.duration_min, p.distance_km into q
      from v_planned_run_matches m
      join v_external_plan_sessions p on p.planned_effort_id = m.planned_effort_id and p.user_id = m.user_id
     where m.user_id = p_user and m.activity_id = t.activity_id
     limit 1;
    v_label := case when q.source_labels is null then null
                    when q.source_labels && array['race'] then 'race'
                    when q.source_labels && array['key'] then 'key'
                    when q.source_labels && array['long'] then 'long'
                    when q.source_labels && array['recovery'] then 'recovery'
                    when q.source_labels && array['easy'] then 'easy' end;

    -- LATELY: every counted run of the 12 weeks before, races too.
    select count(*)::int as n, max(f.minutes) as minutes, max(f.elapsed_min) as elapsed, max(f.ascent_m) as ascent, max(f.descent_m) as descent,
           percentile_cont(0.5) within group (order by f.minutes) as median, min(f.run_on) as first_on,
           count(*) filter (where f.descent_m is null and f.minutes >= 0.6 * t.minutes)::int as no_descent,
           count(*) filter (where f.ascent_m is null and f.minutes >= 0.6 * t.minutes)::int as no_ascent
      into x
      from unnest(v_facts) f
     where f.started_at < t.started_at and f.run_on >= t.run_on - 7 * c_weeks;

    -- SPIKE: the catalogue's rule on the day, its own words. A distance within
    -- 2% of the cap is GPS; time over it only by standing still is not running.
    v_base := public.guardrail_run_baseline(p_user, t.run_on);
    if (v_base ->> 'runs')::int = 0 then
      v_checked := v_checked || '{"spike": "no_run_in_30_days"}';
    else
      if t.km > 1.02 * (v_base ->> 'next_allowed_km')::numeric then
        v_verdict := public.gr_spike_cap('distance', round(t.km, 1), round((v_base ->> 'max_km')::numeric, 1),
          public.guardrail_param(p_user, 'spike_cap', 'ratio'), public.guardrail_param(p_user, 'spike_cap.floor', 'km'));
      elsif least(t.minutes, t.elapsed_min) > (v_base ->> 'next_allowed_min')::numeric then
        v_verdict := public.gr_spike_cap('duration', round(t.elapsed_min), round((v_base ->> 'max_min')::numeric),
          public.guardrail_param(p_user, 'spike_cap.duration', 'ratio'), public.guardrail_param(p_user, 'spike_cap.floor', 'min'));
      else
        v_verdict := null;
      end if;
      if v_verdict ->> 'outcome' = 'block' then
        v_found := v_found || jsonb_build_object('code', 'spike', 'rank', 1, 'headline', 'A bigger jump than the spike rule allows.',
                                                 'support',
          -- The rule's own words; one decimal, and its distances as tokens.
          regexp_replace(regexp_replace(v_verdict ->> 'reason', '([0-9]+(\.[0-9])?)[0-9]* km', '{km:\1}', 'g'), '([0-9]+)(\.[0-9]+)? min', '\1 min', 'g'), 'short', 'A bigger jump than the spike rule allows.');
      else
        v_checked := v_checked || '{"spike": "within"}';
      end if;
    end if;

    -- LONGEST by time, moving and from start to finish (which is what is said): clear of everything in 12 weeks by 5% and 5 min, and
    -- moved on: past a half hour, or 10% clear.
    if not v_measures ?| array['long_run_min', 'long_run'] then
      v_checked := v_checked || '{"longest": "not_this_race"}';
    elsif x.n < 4 or t.run_on - x.first_on < 28 then
      v_checked := v_checked || jsonb_build_object('longest', 'too_few_runs', 'longest_n', x.n);
    elsif t.minutes < 45 or t.minutes < 1.2 * x.median then
      v_checked := v_checked || '{"longest": "not_a_long_run"}';
    elsif t.elapsed_min <= x.elapsed or t.minutes < x.minutes + greatest(5, 0.05 * x.minutes)
       or (t.minutes < 1.10 * x.minutes and floor(t.minutes / 30) = floor(x.minutes / 30)) then
      v_checked := v_checked || '{"longest": "within_usual"}';
    else
      select least(30, floor((t.run_on - coalesce(max(f.run_on) filter (where f.elapsed_min >= t.elapsed_min), min(f.run_on))) / 7.0))::int into v_n
        from unnest(v_facts) f where f.started_at < t.started_at;
      v_found := v_found || jsonb_build_object('code', 'longest', 'rank', 2,
        'headline', format('Longest run in %s weeks: %s.', v_n, public.minutes_words(t.elapsed_min)),
        'support', case when v_race.goal_time_s is not null then format('Your goal for the race is %s.', public.minutes_words(v_race.goal_time_s / 60.0))
                        when v_race.id is not null and v_race.distance_km is not null and t.km is not null
                          then format('It was {km:%s}; the race is {km:%s}.', round(t.km, 1), trim_scale(v_race.distance_km))
                        else format('The longest before was %s.', public.minutes_words(x.elapsed)) end,
        'short', format('Longest run in %s weeks, too: %s.', v_n, public.minutes_words(t.elapsed_min)));
    end if;

    -- CLIMB AND DESCENT towards what the race asks: clear of 12 weeks by 10%
    -- and 50 m (two barometers differ), and past the race's next quarter or
    -- 20% clear. An older run about as long without its height means nobody can say "most".
    select d.ok as down, u.ok as up into s
      from (select v_measures ? 'descent_m' and x.no_descent = 0 and x.n >= 4 and t.run_on - x.first_on >= 28
                   and t.descent_m >= coalesce(greatest(150, 0.15 * v_race.descent_m), 300)
                   and t.descent_m >= x.descent + greatest(50, 0.10 * x.descent)
                   and (t.descent_m >= 1.2 * x.descent
                        or floor(4.0 * t.descent_m / nullif(v_race.descent_m, 0)) > floor(4.0 * x.descent / nullif(v_race.descent_m, 0))) as ok) d
     cross join (select v_race.ascent_m >= 300 and x.no_ascent = 0 and x.n >= 4 and t.run_on - x.first_on >= 28
                   and t.ascent_m >= greatest(150, 0.15 * v_race.ascent_m)
                   and t.ascent_m >= x.ascent + greatest(50, 0.10 * x.ascent)
                   and (t.ascent_m >= 1.2 * x.ascent
                        or floor(4.0 * t.ascent_m / v_race.ascent_m) > floor(4.0 * x.ascent / v_race.ascent_m)) as ok) u;
    if coalesce(s.down, false) or coalesce(s.up, false) then
      v_words := case when s.up and s.down then format('Most climbing and descending in %s weeks: {m:%s} up, {m:%s} down.', c_weeks, t.ascent_m, t.descent_m)
                      when s.down then format('Most descending in %s weeks: {m:%s}.', c_weeks, t.descent_m)
                      else format('Most climbing in %s weeks: {m:%s}.', c_weeks, t.ascent_m) end;
      v_words := replace(v_words, c_weeks || ' weeks', least(c_weeks, (t.run_on - x.first_on) / 7) || ' weeks');
      v_found := v_found || jsonb_build_object('code', 'height', 'rank', 4, 'headline', v_words, 'short', v_words,
        'support', case when s.down and v_race.descent_m is not null and (not coalesce(s.up, false) or v_race.ascent_m is null)
                          then format('The race has {m:%s} down.', v_race.descent_m)
                        when s.up and s.down and v_race.descent_m is not null then format('The race has {m:%s} up and {m:%s} down.', v_race.ascent_m, v_race.descent_m)
                        when v_race.ascent_m is not null then format('The race has {m:%s} up.', v_race.ascent_m)
                        else format('The most before was {m:%s}.', x.descent) end);
    else
      v_checked := v_checked || jsonb_build_object('height', case
        when not (v_measures ? 'descent_m' or coalesce(v_race.ascent_m >= 300, false)) then 'not_this_race'
        when t.descent_m is null and t.ascent_m is null then 'height_unknown'
        when x.no_descent > 0 or x.no_ascent > 0 then 'height_unknown_on_older_runs'
        when x.n < 4 then 'too_few_runs' else 'within_usual' end);
    end if;

    -- HELD ON LATE, against their own like long runs.
    if not v_measures ? 'decoupling' then
      v_checked := v_checked || '{"held": "not_this_race"}';
    elsif t.minutes < 90 then
      v_checked := v_checked || '{"held": "too_short_to_test"}';
    elsif v_efforts -> t.activity_id::text ->> 'late_pct' is null then
      v_checked := v_checked || '{"held": "samples_cannot_say"}';
    else
      select array_agg((v_efforts -> i.id ->> 'late_pct')::float8 order by i.n) into v_vals
        from jsonb_array_elements_text(to_jsonb(array[t.activity_id]) || (v_sel -> t.activity_id::text -> 'held')) with ordinality i(id, n)
       where v_efforts -> i.id ->> 'late_pct' is not null;
      -- This run alone, else the last three together, against up to 10 before.
      select sa.*, k.k into s
        from (values (1), (3)) k(k)
       cross join lateral public.stands_apart(v_vals[1:k.k + 10], k.k, c_min_before, c_held_min, 2, c_z) sa
       order by sa.apart desc, k.k limit 1;
      -- New: neither of the two like runs before already said it.
      select bool_or(sa.apart and sign(sa.change) = sign(s.change) and abs(s.change) < abs(sa.change) + c_held_min) into v_prev
        from (values (2), (3)) o(o) cross join (values (1), (3)) k(k)
       cross join lateral public.stands_apart(v_vals[o.o:o.o + k.k + 9], k.k, c_min_before, c_held_min, 2, c_z) sa;
      if s.apart and not coalesce(v_prev, false) then
        select z.band into v_words
          from (values ('climbs', (v_efforts -> t.activity_id::text ->> 'late_up_pct')::float8),
                       ('flats', (v_efforts -> t.activity_id::text ->> 'late_flat_pct')::float8),
                       ('downhills', (v_efforts -> t.activity_id::text ->> 'late_down_pct')::float8)) z(band, pct)
         where z.pct is not null order by z.pct limit 1;
        select count(*)::int into v_n
          from (values ('late_up_pct'), ('late_flat_pct'), ('late_down_pct')) k(k)
         where (v_efforts -> t.activity_id::text ->> k.k)::float8 is not null;
        v_support := format('The %s like long runs before: %s.%s', s.n, public.late_words(s.before),
          case when s.k = 1 and s.change < 0 and v_n > 1 and (select min(b.p) from (values ((v_efforts -> t.activity_id::text ->> 'late_up_pct')::float8),
                 ((v_efforts -> t.activity_id::text ->> 'late_flat_pct')::float8), ((v_efforts -> t.activity_id::text ->> 'late_down_pct')::float8)) b(p))
                 <= s.recent - 4 then ' Most of it on the ' || v_words || '.' else '' end)
          || case when abs((v_efforts -> t.activity_id::text ->> 'late_heat')::float8) >= 1 then ' The change in the weather is allowed for.' else '' end;
        v_words := format(case when s.change < 0 then 'Slowed more than usual late on%s: %s on like slopes.'
                               else 'Held on better than usual late on%s: %s on like slopes.' end,
                          case when s.k = 1 then '' else ', last ' || s.k || ' long runs' end, public.late_words(s.recent));
        v_found := v_found || jsonb_build_object('code', case when s.change < 0 then 'faded' else 'held' end, 'rank', 3,
          'headline', v_words, 'short', v_words, 'support', v_support);
      else
        v_checked := v_checked || jsonb_build_object('held', case when s.n < c_min_before then 'too_few_like_runs'
          when s.apart then 'said_last_time' else 'within_usual' end, 'held_n', s.n);
      end if;
    end if;

    -- FUEL AN HOUR, by what their gut has taken well (0 or 1) on long runs before.
    if not v_measures ? 'fuel_g_per_h_gut' then
      v_checked := v_checked || '{"fuel": "not_this_race"}';
    else
      select h.carbs_g_per_h as g, h.gi_symptoms as gut into q from v_fuel_history h where h.user_id = p_user and h.activity_id = t.activity_id;
      if q.g is null or q.gut is null then
        v_checked := v_checked || jsonb_build_object('fuel', case when t.minutes > 90 then 'not_reported' else 'too_short_to_test' end);
      else
        select max(h.carbs_g_per_h) filter (where h.gi_symptoms <= 1) as well, count(*) filter (where h.gi_symptoms <= 1)::int as n
          into s
          from v_fuel_history h
         where h.user_id = p_user and h.started_at < t.started_at and h.local_date >= t.run_on - 182
           and h.carbs_g_per_h is not null and h.gi_symptoms is not null;
        if s.n < 3 then
          v_checked := v_checked || jsonb_build_object('fuel', 'too_few_long_runs', 'fuel_n', s.n);
        elsif q.gut <= 1 and q.g >= s.well + 5 then
          v_words := format('Most fuel your gut has taken well: %s g an hour.', round(q.g));
          v_found := v_found || jsonb_build_object('code', 'fuel', 'rank', 5, 'headline', v_words, 'short', v_words,
            'support', format('The most before was %s g, over %s long runs.', round(s.well), s.n));
        else
          v_checked := v_checked || jsonb_build_object('fuel', 'within_usual', 'fuel_n', s.n);
        end if;
      end if;
    end if;

    -- GROUND PER HEARTBEAT: the last six like runs beside the ones before.
    -- One run says nothing here; heat and sleep move it as much as training.
    if not v_measures ?| array['cs', 'decoupling'] then
      v_checked := v_checked || '{"beat": "not_this_race"}';
    elsif not t.strap then
      v_checked := v_checked || '{"beat": "no_strap_evidence"}';
    elsif v_efforts -> t.activity_id::text ->> 'beat_m' is null then
      v_checked := v_checked || '{"beat": "samples_cannot_say"}';
    else
      -- On a percent scale; the same heart rate within 8, what the heat cost taken off.
      -- That cost is only known to half of itself, so runs in very different heat stay apart.
      -- Every one by the weather, else every one by the watch: the two do not read alike.
      -- Only where neither gives enough runs is a run of unknown heat taken as it was run
      -- (without it a true gain is mostly missed: docs/decisions.md 2026-12-28); then the
      -- heat is not said to be allowed for.
      foreach v_by in array array['weather', 'watch', 'any'] loop
        select array_agg(100 * (ln((e.j ->> 'beat_m')::float8) + coalesce(h.it, 0)) order by i.n),
               max(h.it) >= 0.01 and bool_and(h.it is not null) into v_vals, v_heat
          from jsonb_array_elements_text(to_jsonb(array[t.activity_id]) || (v_sel -> t.activity_id::text -> 'beat')) with ordinality i(id, n)
         cross join lateral (select v_efforts -> i.id as j, v_efforts -> t.activity_id::text as own) e
         cross join lateral (select case when v_by = 'watch' then public.heat_slower_by_watch((e.j ->> 'temp_c')::float8)
                                         when v_by = 'any' or (e.j ->> 'by_weather')::boolean then (e.j ->> 'slower')::float8 end as it,
                                    case when v_by = 'watch' then public.heat_slower_by_watch((e.own ->> 'temp_c')::float8)
                                         when v_by = 'any' or (e.own ->> 'by_weather')::boolean then (e.own ->> 'slower')::float8 end as own) h
         where e.j ->> 'beat_m' is not null
           and abs((e.j ->> 'beat_hr')::float8 - (e.own ->> 'beat_hr')::float8) <= 8
           and coalesce(abs(h.it - h.own) <= 0.03, v_by = 'any')
           and coalesce(abs((e.j ->> 'height_m')::float8 - (e.own ->> 'height_m')::float8) <= 500, true);
        exit when cardinality(v_vals) >= c_beat_runs + c_min_before;
      end loop;
      select * into s from public.stands_apart(v_vals[1:c_beat_runs + 16], c_beat_runs, c_min_before, c_beat_min, 1.5, c_beat_z);
      -- New: none of the five like runs before already said it.
      select bool_or(sa.apart and sign(sa.change) = sign(s.change)) into v_prev
        from generate_series(2, 6) k
       cross join lateral public.stands_apart(v_vals[k:k + c_beat_runs + 15], c_beat_runs, c_min_before, c_beat_min, 1.5, c_beat_z) sa;
      if s.apart and not coalesce(v_prev, false) then
        v_words := format('%s ground per heartbeat: %s%% %s your last %s like runs.', case when s.change > 0 then 'More' else 'Less' end,
                          round(abs(s.change)::numeric), case when s.change > 0 then 'up over' else 'down over' end, c_beat_runs);
        v_found := v_found || jsonb_build_object('code', case when s.change > 0 then 'beat_up' else 'beat_down' end, 'rank', 6,
          'headline', v_words, 'short', v_words,
          'support', format('Beside the %s before, at about the same heart rate, with the hills%s allowed for.', s.n, case when v_heat then ' and the heat' else '' end));
      else
        v_checked := v_checked || jsonb_build_object('beat', case when coalesce(s.n, 0) < c_min_before then 'too_few_like_runs'
          when s.apart then 'said_lately' else 'within_usual' end, 'beat_n', coalesce(s.n, 0));
      end if;
    end if;

    -- AGAINST THE PLAN'S OWN INTENT: an easy day that was not, by strap and a
    -- measured aerobic threshold; and a key or long day done at its length.
    if v_label in ('easy', 'recovery') and t.strap then
      select sum((z.value ->> 'seconds')::int) as total, sum((z.value ->> 'seconds')::int) filter (where (z.value ->> 'low')::numeric >= h.aet_bpm) as over
        into s
        from public.activity_hr_zone_time(t.activity_id) h cross join lateral jsonb_array_elements(h.zones) z(value)
       where h.outcome = 'ok' and h.aet_method is not null and not coalesce(h.boundary_estimated, true);
      if s.over >= 600 and s.over >= 0.25 * s.total then
        v_words := format('Harder than the plan''s %s run: %s above zone 2.', v_label, public.minutes_words(s.over / 60.0));
        v_found := v_found || jsonb_build_object('code', 'easy_too_hard', 'rank', 7, 'headline', v_words, 'short', v_words,
          'support', format('Of %s with heart rate, by strap.', public.minutes_words(s.total / 60.0)));
      else
        v_checked := v_checked || jsonb_build_object('easy_day', case when s.total is null then 'no_measured_threshold' else 'as_planned' end);
      end if;
    elsif v_label in ('key', 'long') then
      select p.duration_min, p.distance_km into q
        from v_planned_run_matches m
        join v_external_plan_sessions p on p.planned_effort_id = m.planned_effort_id and p.user_id = m.user_id
       where m.user_id = p_user and m.activity_id = t.activity_id limit 1;
      if t.minutes between 0.95 * q.duration_min and 1.15 * q.duration_min
         or (q.duration_min is null and t.km between 0.95 * q.distance_km and 1.15 * q.distance_km) then
        v_words := case when q.duration_min is not null
          then format('The plan''s %s, done: %s%s, %s planned.', case v_label when 'key' then 'key session' else 'long run' end,
                      public.minutes_words(t.minutes), case when round(t.minutes) <> round(t.elapsed_min) then ' moving' else '' end, public.minutes_words(q.duration_min))
          else format('The plan''s %s, done: {km:%s}, {km:%s} planned.', case v_label when 'key' then 'key session' else 'long run' end,
                      round(t.km, 1), trim_scale(q.distance_km)) end;
        v_found := v_found || jsonb_build_object('code', 'as_planned', 'rank', 8, 'headline', v_words, 'short', v_words, 'support', null);
      end if;
    end if;

    -- ONE HEADLINE AND ONE LINE. A second finding is a better line than the
    -- first one's own detail, except the spike's: the rule speaks for itself.
    select f.value into v_best from jsonb_array_elements(v_found) f order by (f.value ->> 'rank')::int limit 1;
    if v_best is not null then
      v_head := v_best ->> 'headline';
      select f.value ->> 'short' into v_support from jsonb_array_elements(v_found) f
       where f.value ->> 'code' <> v_best ->> 'code' order by (f.value ->> 'rank')::int limit 1;
      if v_support is null or v_best ->> 'code' = 'spike' then v_support := v_best ->> 'support'; end if;
    else
      -- Easy by the plan, their rating or a strap; never when they rated it hard. By
      -- the zones of the run's own day, as its zone card (activity_hr_zone_time).
      select coalesce(a.perceived_rpe, 0) <= 6 and (v_label in ('easy', 'recovery') or a.perceived_rpe <= 4
             -- On a track the jogs between reps bring the average down: it does not say easy.
             or (t.strap and a.sport <> 'track' and t.avg_hr < (select z.value from public.zone_set_on(p_user, 'aet_hr', null, t.run_on) z)))
        into v_easy from v_live_activities a where a.id = t.activity_id and a.user_id = p_user;
      v_words := case when t.minutes >= 90 then 'Long run' when v_easy then 'Easy run' else 'Run' end;
      v_head := v_words || -- A planned key or long day that was not done at its length is only told.
                case when x.n < 4 or v_label in ('key', 'long') or (v_label in ('easy', 'recovery') and not coalesce(v_easy, false)) then '. '
                     when v_easy then ', as expected. ' else ', as usual. ' end
                || public.minutes_words(t.elapsed_min) || '.';
      v_support := null;
    end if;
    v_out := v_out || jsonb_build_object('activity_id', t.activity_id, 'on', t.run_on,
      'kind', case when v_best is null then 'quiet' else 'finding' end, 'code', coalesce(v_best ->> 'code', 'quiet'),
      'headline', v_head, 'support', v_support,
      'also', coalesce((select jsonb_agg(f.value ->> 'code' order by (f.value ->> 'rank')::int) from jsonb_array_elements(v_found) f
                         where f.value ->> 'code' <> v_best ->> 'code'), '[]'::jsonb),
      'race_on', v_race.event_on, 'checked', v_checked,
      -- What it was held against: the 12 weeks, the older long runs (the
      -- longest, held on, fuel) and the like runs whose samples were read.
      'basis_eligible', (select bool_and(f.model_eligible) from unnest(v_facts) f
                          where f.started_at <= t.started_at
                            and (f.run_on >= t.run_on - 7 * c_weeks or f.minutes >= 90 or f.minutes >= t.minutes or f.elapsed_min >= t.elapsed_min
                                 or v_sel -> t.activity_id::text -> 'beat' ? f.activity_id::text
                                 -- and the hot days before those, which their correction rests on
                                 or exists (select 1 from unnest(v_facts) g where v_sel -> t.activity_id::text -> 'beat' ? g.activity_id::text and f.run_on between g.run_on - 14 and g.run_on))));
  end loop;
  return v_out;
end
$$;

-- 6. EXPORT --------------------------------------------------------------------------
-- export_catalogue() from its live definition (20261227130000), two rows added.
create or replace function public.export_catalogue()
 RETURNS TABLE(ordinal integer, table_name text, key_columns text[], rest_filter text, row_count bigint)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if auth.uid() is null then
    raise exception 'export_catalogue: a personal export needs a signed-in lifter'
      using errcode = '42501',
            hint = 'Call it with the lifter''s own access token, never the service role.';
  end if;

  return query
  select v.ordinal, v.table_name, v.key_columns, v.rest_filter, v.row_count
  from (values
    -- the training record
    ( 1, 'sessions',             array['id'],                      null::text,         (select count(*) from sessions)),
    ( 2, 'sets',                 array['id'],                      null,               (select count(*) from sets)),
    ( 3, 'set_voids',            array['set_id'],                  null,               (select count(*) from set_voids)),
    ( 4, 'set_notes',            array['set_id'],                  null,               (select count(*) from set_notes)),
    ( 5, 'session_skips',        array['id'],                      null,               (select count(*) from session_skips)),
    -- plans, programs and goals
    ( 6, 'training_plans',       array['id'],                      null,               (select count(*) from training_plans)),
    ( 7, 'plan_phases',          array['id'],                      null,               (select count(*) from plan_phases)),
    ( 8, 'phase_transitions',    array['id'],                      null,               (select count(*) from phase_transitions)),
    ( 9, 'programs',             array['id'],                      null,               (select count(*) from programs)),
    (10, 'planned_workouts',     array['id'],                      null,               (select count(*) from planned_workouts)),
    (11, 'prescriptions',        array['id'],                      null,               (select count(*) from prescriptions)),
    (12, 'training_maxes',       array['id'],                      null,               (select count(*) from training_maxes)),
    (13, 'goals',                array['id'],                      null,               (select count(*) from goals)),
    (14, 'weekly_minimums',      array['id'],                      null,               (select count(*) from weekly_minimums)),
    (15, 'guardrail_overrides',  array['id'],                      null,               (select count(*) from guardrail_overrides)),
    (16, 'season_proposals',     array['id'],                      null,               (select count(*) from season_proposals)),
    (17, 'adaptation_proposals', array['id'],                      null,               (select count(*) from adaptation_proposals)),
    (18, 'athlete_constraints',  array['id'],                      null,               (select count(*) from athlete_constraints)),
    (19, 'disruptions',          array['id'],                      null,               (select count(*) from disruptions)),
    (20, 'events',               array['id'],                      null,               (select count(*) from events)),
    (21, 'race_plans',           array['id'],                      null,               (select count(*) from race_plans)),
    (22, 'race_debriefs',        array['id'],                      null,               (select count(*) from race_debriefs)),
    -- exercises: the lifter's own custom ones, their notes and preferences
    (23, 'exercises',            array['id'],                      'source=eq.custom', (select count(*) from exercises where source = 'custom')),
    (24, 'exercise_owners',      array['exercise_id'],             null,               (select count(*) from exercise_owners)),
    (25, 'exercise_notes',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_notes)),
    (26, 'exercise_prefs',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_prefs)),
    -- body, check-ins and wellbeing
    (27, 'bodyweight_log',       array['id'],                      null,               (select count(*) from bodyweight_log)),
    (28, 'checkins',             array['id'],                      null,               (select count(*) from checkins)),
    (29, 'wellness_daily',       array['user_id', 'day', 'source'], null,              (select count(*) from wellness_daily)),
    (30, 'symptom_episodes',     array['id'],                      null,               (select count(*) from symptom_episodes)),
    (31, 'symptom_reports',      array['id'],                      null,               (select count(*) from symptom_reports)),
    (32, 'pain_checks',          array['id'],                      null,               (select count(*) from pain_checks)),
    (33, 'red_flags',            array['id'],                      null,               (select count(*) from red_flags)),
    (34, 'report_prompts',       array['id'],                      null,               (select count(*) from report_prompts)),
    (35, 'cycle_context',        array['user_id'],                 null,               (select count(*) from cycle_context)),
    (36, 'cycle_events',         array['id'],                      null,               (select count(*) from cycle_events)),
    -- endurance
    (37, 'activities',           array['id'],                      null,               (select count(*) from activities)),
    (38, 'activity_laps',        array['activity_id', 'lap_index'], null,              (select count(*) from activity_laps)),
    (39, 'activity_streams',     array['activity_id', 'channel'],  null,               (select count(*) from activity_streams)),
    (40, 'activity_annotations', array['id'],                      null,               (select count(*) from activity_annotations)),
    (41, 'gear',                 array['id'],                      null,               (select count(*) from gear)),
    (42, 'data_origin_overrides', array['user_id', 'origin'],      null,               (select count(*) from data_origin_overrides)),
    -- the coach and settings
    (43, 'coach_memory',         array['id'],                      null,               (select count(*) from coach_memory)),
    (44, 'coach_observations',   array['id'],                      null,               (select count(*) from coach_observations)),
    (45, 'coach_usage',          array['id'],                      null,               (select count(*) from coach_usage)),
    (46, 'feedback',             array['id'],                      null,               (select count(*) from feedback)),
    (47, 'user_config',          array['user_id'],                 null,               (select count(*) from user_config)),
    -- TP-6: running anchors and the athlete's training prefs
    (48, 'zone_sets',            array['id'],                      null,               (select count(*) from zone_sets)),
    (49, 'athlete_training_prefs', array['user_id'],               null,               (select count(*) from athlete_training_prefs)),
    -- TP-12: REDs screening answers, withdrawn sets included
    (50, 'screening_answers',    array['id'],                      null,               (select count(*) from screening_answers)),
    -- TP-9: the frozen outcomes of the athlete's adaptations
    (51, 'adaptation_outcomes',  array['id'],                      null,               (select count(*) from adaptation_outcomes)),
    -- TP-10: fuel presets, retired ones included
    (52, 'fuel_presets',         array['id'],                      null,               (select count(*) from fuel_presets)),
    -- ST-178: the athlete's GPS routes
    (53, 'activity_routes',      array['activity_id'],             null,               (select count(*) from activity_routes)),
    -- ST-172: the answer to what the in-app coach sends
    (54, 'coach_consent',        array['user_id'],                 null,               (select count(*) from coach_consent)),
    -- ST-52: the frozen block reviews, dismissed ones included
    (55, 'block_reviews',        array['id'],                      null,               (select count(*) from block_reviews)),
    -- ST-52: what each exercise costs this athlete, superseded labels included
    (56, 'exercise_cost_labels', array['id'],                      null,               (select count(*) from exercise_cost_labels)),
    -- ST-53: a running coach's plan, every revision, and its sessions
    (57, 'external_plans',       array['id'],                      null,               (select count(*) from external_plans)),
    (58, 'planned_efforts',      array['id'],                      null,               (select count(*) from planned_efforts)),
    -- ST-53: the athlete's word on which run answered which session
    (59, 'effort_matches',       array['id'],                      null,               (select count(*) from effort_matches)),
    -- the runs and lifts of a ski day
    (60, 'activity_ski_legs',    array['activity_id', 'leg_index'], null,              (select count(*) from activity_ski_legs)),
    -- the weather of their runs, and the last forecast for them
    (61, 'activity_weather',     array['activity_id'],             null,               (select count(*) from activity_weather)),
    (62, 'area_forecast',        array['user_id'],                 null,               (select count(*) from area_forecast))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
