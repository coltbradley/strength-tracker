-- What a run says (feat/run-status, parts B and C).
-- Decision, with every definition and its measured error rates:
-- docs/decisions.md 2026-12-28 "What a run says, and where the person stands
-- for the race". Evidence that a finding is signal: scripts/run-status-noise.mjs.
--
-- Nothing here is stored. Everything is SECURITY INVOKER, filters user_id
-- itself, and names no route (ST-177).

-- 1. THE SHARED DEFINITIONS --------------------------------------------------------

-- What a metre at this slope costs beside a flat one: Minetti 2002 between
-- -45% and +45%, never under 0.8 going down (the pace plan's own floor,
-- scripts/garmin-workouts/pace-plan.mjs). Slope is rise over distance.
create function public.hill_cost(p_slope double precision) returns double precision
language sql immutable parallel safe
set search_path = public, pg_temp
as $$
  select greatest(0.8, (155.4 * i ^ 5 - 30.4 * i ^ 4 - 43.3 * i ^ 3 + 46.3 * i ^ 2 + 19.5 * i + 3.6) / 3.6)
    from (select greatest(-0.45, least(0.45, p_slope)) as i) x
$$;
comment on function public.hill_cost(double precision) is
  'Cost of a metre at a slope beside a flat metre (Minetti 2002, floor 0.8). Hill-adjusted speed is speed times this. WEAK evidence: compares a person with themselves, never a grade.';

-- The lens a race's distance takes. coach_state and the race readings both ask here.
create function public.goal_lens_name(p_kind text, p_km numeric, p_ultra_km numeric) returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select case
    when p_kind in ('strength_test', 'hypertrophy') then 'strength'
    when p_kind <> 'race' or p_km is null then null
    when abs(p_km - 5) <= 5 * 0.10 then '5k'
    when abs(p_km - 10) <= 10 * 0.10 then '10k'
    when abs(p_km - 21.0975) <= 21.0975 * 0.10 then 'half'
    -- Before the ultra: a marathon entered as 42.2 km is a marathon.
    when abs(p_km - 42.2) <= 42.2 * 0.10 then 'marathon'
    when p_km >= p_ultra_km then 'ultra'
  end
$$;
comment on function public.goal_lens_name(text, numeric, numeric) is
  'Which coach_goal_lens a goal takes: a race within 10% of a lens''s distance, else an ultra from ultra.descent''s min_race_km. Null: none exists.';

-- The race being trained for on a day: the confirmed season's next A race,
-- else the next A race (coach_state's own order).
create function public.goal_race(p_user uuid, p_on date) returns uuid
language sql stable
set search_path = public, pg_temp
as $$
  select e.id
    from events e
    left join lateral (
      select true as in_season
        from training_plans tp
       cross join lateral jsonb_array_elements(coalesce(tp.goals, '[]'::jsonb)) g(value)
       where tp.user_id = p_user and tp.superseded_at is null and tp.confirmed_at is not null
         and g.value ->> 'kind' = 'race' and g.value ->> 'priority' = 'A' and g.value ->> 'event_id' = e.id::text
       limit 1) s on true
   where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.event_on >= p_on
     and (s.in_season or e.priority = 'A')
   order by s.in_season nulls last, e.event_on, e.id
   limit 1
$$;
comment on function public.goal_race(uuid, date) is
  'The A race a day''s training is for: the confirmed season''s next, else the next A event. Null: none.';

-- One row per counted run of some days: the plain facts, whether its heart
-- rate is a strap's, and whether it was a race. Always bounded: a run's
-- eligibility and copies are looked up one by one.
create type public.run_fact as (
  activity_id uuid, user_id uuid, started_at timestamptz, run_on date, sport text, minutes numeric, elapsed_min numeric,
  km numeric, ascent_m numeric, descent_m numeric, avg_hr int, strap boolean, is_race boolean, model_eligible boolean);

create function public.run_facts(p_user uuid, p_from date, p_to date) returns setof public.run_fact
language sql stable
set search_path = public, pg_temp
as $$
  with zone as materialized (
    select app_tz(p_user) as tz
  )
  select a.id, a.user_id, a.started_at, d.run_on, a.sport,
         -- Moving time, as fuel per hour is counted (v_fuel_history); elapsed when unknown.
         round(coalesce(a.moving_s, a.elapsed_s) / 60.0, 1),
         -- Start to finish, as the app shows a run's time everywhere.
         coalesce(a.elapsed_s, a.moving_s) / 60.0,
         round(a.distance_m / 1000.0, 2),
         round(a.ascent_m), round(a.descent_m), round(a.avg_hr)::int,
         -- Strap evidence: the athlete's word, else a channel only a strap or a
         -- pod records. An arm band is optical. Anything else is not evidence.
         coalesce(n.hr_source = 'chest_strap', exists (
           select 1 from activity_streams s
            where s.activity_id = a.id and s.channel in ('rr', 'gct_balance') and s.sample_count > 0)),
         -- The race may name another copy of this run; copies are a day's matter.
         exists (select 1 from events e
                  where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.activity_id is not null
                    and e.event_on between d.run_on - 1 and d.run_on + 1
                    and e.activity_id in (select activity_copies(a.user_id, a.id))),
         coalesce(m.model_eligible, false)
    from zone
    join v_live_activities a on a.user_id = p_user
         and a.started_at >= (p_from::timestamp at time zone zone.tz) and a.started_at < ((p_to + 1)::timestamp at time zone zone.tz)
   cross join lateral (select (a.started_at at time zone zone.tz)::date as run_on) d
    -- By activity: the view is one row an activity, so only that filter reaches it.
    left join lateral (select x.hr_source from v_activity_annotations x where x.activity_id = a.id offset 0) n on true
    left join lateral (select me.model_eligible from v_activity_model_eligibility me
                        where me.activity_id = a.id offset 0) m on true
   where public.is_run_sport(a.sport)
$$;
comment on function public.run_facts(uuid, date, date) is
  'The counted runs of some local days: moving minutes, minutes from start to finish, distance, height, strap evidence (hr_source chest_strap, else beat intervals or left/right balance recorded) and whether it was a race. Null is unknown.';

-- What the samples of some runs say. Only the runs asked for are read.
--
-- A run is cut into pieces of 30 s. A piece counts when it was recorded
-- through (15 to 60 s) and moving (0.5 to 7.5 m/s). Its slope is taken over
-- itself and its two neighbours, at least 40 m of ground.
--   LIKE SLOPE: up over +5%, down under -5%, flat between (the bands the
--     phone's map paints).
--   HELD ON, late_pct: hill-adjusted speed in the last third of the moving
--     time after minute 10 against the first third, compared within each band
--     and weighted by the shorter side. Needs 90 min, 4 min of a band on both
--     sides, and 10 min in all. Minus is slower.
--   beat_m: hill-adjusted metres per heartbeat from minute 10 to 70, slopes to
--     10%, running (1.5 m/s and over). Needs 15 min.
create function public.run_efforts(p_user uuid, p_activities uuid[])
returns table (activity_id uuid, moving_s double precision, late_pct double precision,
               late_up_pct double precision, late_flat_pct double precision, late_down_pct double precision,
               beat_m double precision, beat_hr double precision, beat_s double precision, temp_c double precision)
language sql stable
set search_path = public, pg_temp
as $$
  with pieces as (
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
  select w.activity_id, w.total, (h.ratio - 1) * 100, (h.up - 1) * 100, (h.flat - 1) * 100, (h.down - 1) * 100,
         b.metres, b.hr, b.s, b.c
    from whole w
    left join held h on h.activity_id = w.activity_id
    left join beats b on b.activity_id = w.activity_id
$$;
comment on function public.run_efforts(uuid, uuid[]) is
  'Held on (late_pct, by like slope) and hill-adjusted metres per heartbeat (beat_m) of the runs asked for, from their samples. Null: the run cannot say. Definitions: docs/decisions.md 2026-12-28; vectors/server/run_efforts.json.';

-- The same for the signed-in athlete's page "On track", which picks the runs.
create function public.runs_held(p_activities uuid[]) returns table (activity_id uuid, late_pct double precision)
language sql stable
set search_path = public, pg_temp
as $$
  select e.activity_id, e.late_pct from public.run_efforts(auth.uid(), p_activities[1:24]) e where e.late_pct is not null
$$;
comment on function public.runs_held(uuid[]) is
  'Held on (run_efforts.late_pct, minus is slower) of up to 24 of the caller''s own runs; a run that cannot say is absent.';

-- Whether the newest values stand apart from the ones before them. Values are
-- newest first, on a percent scale. The noise is the person's own: the spread
-- of the values before (never taken as under p_min_sd). The bar is Student's
-- t for p_z on that many values, so few runs need a larger change.
create function public.stands_apart(p_values double precision[], p_recent int, p_min_before int, p_min_change double precision,
                                    p_min_sd double precision, p_z double precision)
returns table (change double precision, recent double precision, before double precision, n int, needed double precision, apart boolean)
language sql immutable
set search_path = public, pg_temp
as $$
  select r.m - b.m, r.m, b.m, b.n, q.needed,
         coalesce(b.n >= p_min_before and r.n = p_recent and abs(r.m - b.m) >= q.needed, false)
    from (select avg(v) as m, count(*)::int as n from unnest(p_values[1:p_recent]) v) r
   cross join (select avg(v) as m, count(*)::int as n, greatest(p_min_sd, stddev_samp(v)) as sd
                 from unnest(p_values[p_recent + 1:]) v) b
   cross join lateral (
     select greatest(p_min_change,
              (p_z + (p_z ^ 3 + p_z) / (4 * nullif(b.n - 1, 0)) + (5 * p_z ^ 5 + 16 * p_z ^ 3 + 3 * p_z) / (96 * nullif(b.n - 1, 0) ^ 2))
              * b.sd * sqrt(1.0 / p_recent + 1.0 / nullif(b.n, 0))) as needed) q
$$;

-- "38 min", "3 h 05 min".
create function public.minutes_words(p_minutes numeric) returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select case when m < 60 then m || ' min' when m % 60 = 0 then m / 60 || ' h'
              else m / 60 || ' h ' || lpad((m % 60)::text, 2, '0') || ' min' end
    from (select round(p_minutes)::int as m) x
$$;

-- A status's text carries its heights and distances as {m:1240} and {km:28.1},
-- because kilometres or miles is each phone's own choice. This is the metric reading.
create function public.metric_words(p_text text) returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select regexp_replace(regexp_replace(p_text, '\{m:(-?[0-9.]+)\}', '\1 m', 'g'), '\{km:(-?[0-9.]+)\}', '\1 km', 'g')
$$;

-- Alike enough to hold one against the other: trail with trail, and about as
-- hilly (metres up per km within 8, or within 40%). Unknown is like unknown only.
create function public.same_ground(p_sport_a text, p_up_a numeric, p_km_a numeric, p_sport_b text, p_up_b numeric, p_km_b numeric)
returns boolean
language sql immutable
set search_path = public, pg_temp
as $$
  select (p_sport_a = 'trail_run') = (p_sport_b = 'trail_run')
     and case when a is null or b is null then a is null and b is null
              else abs(a - b) <= greatest(8, 0.4 * greatest(a, b)) end
    from (select p_up_a / nullif(p_km_a, 0) as a, p_up_b / nullif(p_km_b, 0) as b) x
$$;

-- 2. WHAT A RUN SAYS ----------------------------------------------------------------
--
-- The one definition, for the phone and the agent. For each run asked for, in
-- order: at most one headline and one supporting line, or the quiet one.
-- `checked` says why each other finding was not said. `basis_eligible` is
-- false when the run, or a run it was held against, may not reach a model:
-- the model reads (coach_run_statuses) then withhold the words.
create function public.run_statuses(p_user uuid, p_activities uuid[]) returns jsonb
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
                 <= s.recent - 4 then ' Most of it on the ' || v_words || '.' else '' end);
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
      -- On a percent scale; the same heart rate within 8, the same air within 8 C.
      select array_agg(100 * ln((e.j ->> 'beat_m')::float8) order by i.n) into v_vals
        from jsonb_array_elements_text(to_jsonb(array[t.activity_id]) || (v_sel -> t.activity_id::text -> 'beat')) with ordinality i(id, n)
       cross join lateral (select v_efforts -> i.id as j, v_efforts -> t.activity_id::text as own) e
       where e.j ->> 'beat_m' is not null
         and abs((e.j ->> 'beat_hr')::float8 - (e.own ->> 'beat_hr')::float8) <= 8
         and coalesce(abs((e.j ->> 'temp_c')::float8 - (e.own ->> 'temp_c')::float8) <= 8, true);
      select * into s from public.stands_apart(v_vals[1:c_beat_runs + 16], c_beat_runs, c_min_before, c_beat_min, 1.5, c_z);
      -- New: none of the five like runs before already said it.
      select bool_or(sa.apart and sign(sa.change) = sign(s.change)) into v_prev
        from generate_series(2, 6) k
       cross join lateral public.stands_apart(v_vals[k:k + c_beat_runs + 15], c_beat_runs, c_min_before, c_beat_min, 1.5, c_z) sa;
      if s.apart and not coalesce(v_prev, false) then
        v_words := format('%s ground per heartbeat: %s%% %s your last %s like runs.', case when s.change > 0 then 'More' else 'Less' end,
                          round(abs(s.change)::numeric), case when s.change > 0 then 'up over' else 'down over' end, c_beat_runs);
        v_found := v_found || jsonb_build_object('code', case when s.change > 0 then 'beat_up' else 'beat_down' end, 'rank', 6,
          'headline', v_words, 'short', v_words,
          'support', format('Beside the %s before, at about the same heart rate, with the hills allowed for.', s.n));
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
        v_words := format('Harder than the plan''s %s run: %s above your aerobic threshold.', v_label, public.minutes_words(s.over / 60.0));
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
      -- Easy by the plan, their rating or a strap; never when they rated it hard.
      select coalesce(a.perceived_rpe, 0) <= 6 and (v_label in ('easy', 'recovery') or a.perceived_rpe <= 4
             or (t.strap and t.avg_hr < (select z.value from v_zone_sets z where z.user_id = p_user and z.anchor = 'aet_hr' and not coalesce(z.stale, false) limit 1)))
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
                                 or v_sel -> t.activity_id::text -> 'beat' ? f.activity_id::text)));
  end loop;
  return v_out;
end
$$;
comment on function public.run_statuses(uuid, uuid[]) is
  'What each run says: one headline and one line, or the quiet one, with why nothing else was said (checked). Heights and distances are tokens ({m:}, {km:}); metric_words() or the phone words them. Never a score, a prediction or a cause.';

create function public.late_words(p_pct double precision) returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select case when r = 0 then 'the same pace' when r < 0 then -r || '% slower' else r || '% faster' end
    from (select round(p_pct::numeric)::int as r) x
$$;

-- The latest run (no id), or one run. What the phone's Today and a run's page read.
create function public.run_status(p_user uuid default auth.uid(), p_activity uuid default null) returns jsonb
language sql stable
set search_path = public, pg_temp
as $$
  select public.run_statuses(p_user, array(
    select a.id from v_live_activities a
     where a.user_id = p_user and public.is_run_sport(a.sport)
       and case when p_activity is not null then a.id = p_activity else a.started_at > now() - interval '7 days' and a.started_at <= now() end
     order by a.started_at desc, a.id limit 1)) -> 0
$$;
comment on function public.run_status(uuid, uuid) is
  'What one run says (run_statuses), or the latest of the last 7 days when no run is named. Null: not a counted run, or none.';
