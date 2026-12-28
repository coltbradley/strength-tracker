-- Where the person stands for their race (feat/run-status, part B), and the
-- model's reads of it and of what a run says.
-- Decision: docs/decisions.md 2026-12-28 "What a run says, and where the
-- person stands for the race".
--
-- One row per measure of the race's own lens (coach_goal_lens), plus climb and
-- descent when the race's are known: `now` (the last 6 weeks), `asks` (only
-- what the race or the athlete's own plan says, never inferred), `own` (their
-- own earlier figure and which one), `n` and `trust`. The weeks, the earlier
-- build and what counts as the longest run are those of the app's card "On
-- track" (OnTrackBuild.swift), so the agent and the page say one figure:
-- vectors/server/race_build.json holds both to it. 'unknown' is said, never
-- a zero. No readiness score, no percentage, no predicted time.

create function public.race_readiness(p_user uuid default auth.uid(), p_event uuid default null) returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  c_days constant int := 42;   -- OnTrack.span
  c_reach constant int := 112; -- OnTrack.reach: farther out than this no build has begun
  v_today date;
  v_race events%rowtype;
  v_ref events%rowtype;
  v_lens text;
  v_names text[];
  v_name text;
  v_now run_fact[];
  v_own run_fact[];
  v_own_from text;
  v_own_ok boolean;
  v_ids uuid[];
  v_efforts jsonb := '{}';
  v_to date;
  v_from date;
  v_ref_to date;
  v_ref_from date;
  v_finishes boolean;
  v_first timestamptz;  -- their first recorded run
  v_rows jsonb := '[]';
  v_goal_speed numeric;
  n record;
  o record;
  x jsonb;
  v_plan_g numeric;
  v_missing text[] := '{}';
  v_head jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  select e.* into v_race from events e
   where e.id = coalesce(p_event, public.goal_race(p_user, v_today)) and e.user_id = p_user
     and e.kind = 'race' and e.discarded_at is null;
  if v_race.id is null then return null; end if;
  -- The app's line for a race with no time in mind (RaceGoal).
  v_finishes := v_race.goal_time_s is null and split_part(coalesce(v_race.notes, ''), E'\n', 1) = 'Goal: just finish';
  v_head := jsonb_build_object('event_id', v_race.id, 'name', v_race.name, 'on', v_race.event_on,
    'days_to', v_race.event_on - v_today, 'priority', v_race.priority, 'km', coalesce(to_jsonb(v_race.distance_km), '"unknown"'),
    'ascent_m', coalesce(to_jsonb(v_race.ascent_m), '"unknown"'), 'descent_m', coalesce(to_jsonb(v_race.descent_m), '"unknown"'),
    'terrain', coalesce(v_race.terrain, 'unknown'),
    'goal_min', coalesce(to_jsonb(round(v_race.goal_time_s / 60.0)), case when v_finishes then '"just finish"'::jsonb else '"unknown"' end));
  if v_race.event_on < v_today then
    return jsonb_build_object('as_of', v_today, 'race', v_head, 'lens', 'race_is_past', 'measures', '[]'::jsonb, 'missing', '[]'::jsonb);
  end if;

  v_lens := public.goal_lens_name('race', v_race.distance_km, public.guardrail_param(p_user, 'ultra.descent', 'min_race_km'));
  -- No lens for the distance: the long run is asked of every race.
  v_names := coalesce(array(select jsonb_array_elements_text(public.coach_goal_lens(v_lens) -> 'measures')), '{}');
  if cardinality(v_names) = 0 then v_names := array['long_run_min']; end if;
  if v_race.descent_m is not null and not v_names && array['descent_m'] then v_names := v_names || 'descent_m'::text; end if;
  if v_race.ascent_m is not null then v_names := v_names || 'ascent_m'::text; end if;
  v_goal_speed := round(v_race.distance_km * 1000 / nullif(v_race.goal_time_s, 0), 2);

  -- THE WEEKS: to today once a run was recorded today, else to yesterday, so a
  -- day still running is never a day off.
  v_to := v_today - case when v_race.event_on > v_today and exists (select 1 from public.run_facts(p_user, v_today, v_today)) then 0 else 1 end;
  v_from := v_to - c_days + 1;
  -- THEIR OWN REFERENCE: the same weeks before their last race of half this
  -- distance or more, where runs were recorded by then, else the 6 weeks before these.
  select min(r.started_at) into v_first from v_live_activities r where r.user_id = p_user and public.is_run_sport(r.sport);
  if v_race.event_on - v_today <= c_reach then
    select e.* into v_ref from events e
     where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.event_on < v_today and e.event_on <= v_race.event_on - c_days
       -- A length nobody typed is the counted run's, looked up for such a race alone.
       and coalesce(coalesce(e.distance_km, (select a.distance_m / 1000.0 from activities a
                                              where a.id = any (array(select activity_copies(p_user, e.activity_id))) and a.user_id = p_user
                                              order by a.duplicate_of is not null limit 1)) >= 0.5 * v_race.distance_km, true)
       and v_first < ((v_from - (v_race.event_on - e.event_on) + 1)::timestamp at time zone app_tz(p_user))
     order by e.event_on desc, e.id limit 1;
  end if;
  v_ref_to := v_to - case when v_ref.id is not null then v_race.event_on - v_ref.event_on else c_days end;
  v_ref_from := v_ref_to - c_days + 1;
  v_own_from := case when v_ref.id is not null then format('same weeks before %s of %s', v_ref.name, v_ref.event_on)
                     when v_race.event_on - v_today <= 21 then 'the 6 weeks before these; less is normal in the last 3 weeks'
                     else 'the 6 weeks before these' end;

  select array_agg(f order by f.started_at desc) into v_now from public.run_facts(p_user, v_from, v_to) f;
  if v_first < ((v_ref_from + 1)::timestamp at time zone app_tz(p_user)) then
    select array_agg(f order by f.started_at desc) into v_own from public.run_facts(p_user, v_ref_from, v_ref_to) f;
  else
    v_own_from := 'no run recorded that far back';
  end if;

  if v_names && array['decoupling'] then
    v_ids := array(select f.activity_id from unnest(v_now) f where f.minutes >= 90 and not f.is_race and f.sport <> 'treadmill_run' order by f.started_at desc limit 12)
          || array(select f.activity_id from unnest(v_own) f where f.minutes >= 90 and not f.is_race and f.sport <> 'treadmill_run' order by f.started_at desc limit 12);
    select coalesce(jsonb_object_agg(e.activity_id::text, e.late_pct), '{}'::jsonb) into v_efforts
      from public.run_efforts(p_user, v_ids) e where e.late_pct is not null;
  end if;

  foreach v_name in array v_names loop
    x := null;
    if v_name in ('long_run_min', 'long_run', 'descent_m', 'ascent_m') then
      select max(case v_name when 'descent_m' then f.descent_m when 'ascent_m' then f.ascent_m else round(f.elapsed_min) end) as v,
             (array_agg(f.km order by f.elapsed_min desc nulls last, f.started_at desc))[1] as km, count(*)::int as n,
             count(*) filter (where f.sport not in ('treadmill_run', 'track') and ((v_name = 'descent_m' and f.descent_m is null) or (v_name = 'ascent_m' and f.ascent_m is null)))::int as blank,
             coalesce(bool_and(f.model_eligible), true) as ok
        into n from unnest(v_now) f;
      select max(case v_name when 'descent_m' then f.descent_m when 'ascent_m' then f.ascent_m else round(f.elapsed_min) end) as v,
             (array_agg(f.km order by f.elapsed_min desc nulls last, f.started_at desc))[1] as km, coalesce(bool_and(f.model_eligible), true) as ok
        into o from unnest(v_own) f;
      x := jsonb_build_object('measure', case when v_name = 'long_run' then 'long_run_min' else v_name end, 'what', 'most in one run',
        'now', n.v, 'own', o.v, 'n', n.n, 'n_of', 'runs',
        'trust', case when n.blank > 0 then format('%s of %s runs have no height', n.blank, n.n) else 'as recorded' end)
        || case v_name
             when 'descent_m' then jsonb_build_object('asks', v_race.descent_m, 'asks_from', 'race')
             when 'ascent_m' then jsonb_build_object('asks', v_race.ascent_m, 'asks_from', 'race')
             else jsonb_build_object('asks', round(v_race.goal_time_s / 60.0), 'asks_from', case when v_finishes then 'no goal time: just finish' else 'goal time' end,
                                     'now_km', n.km, 'asks_km', v_race.distance_km, 'own_km', o.km) end;
      v_own_ok := n.ok and o.ok;
    elsif v_name = 'fuel_g_per_h_gut' then
      select (rp.fuelling ->> 'carbs_g_per_h')::numeric into v_plan_g from race_plans rp
       where rp.event_id = v_race.id and rp.user_id = p_user and rp.superseded_at is null and jsonb_typeof(rp.fuelling -> 'carbs_g_per_h') = 'number';
      select max(h.carbs_g_per_h) filter (where h.local_date >= v_from) as v,
             max(h.carbs_g_per_h) filter (where h.local_date <= v_ref_to) as own,
             count(*) filter (where h.local_date >= v_from)::int as n, coalesce(bool_and(h.model_eligible), true) as ok
        into n from v_fuel_history h
       where h.user_id = p_user and h.gi_symptoms <= 1 and h.carbs_g_per_h is not null
         and (h.local_date between v_from and v_to or h.local_date between v_ref_from and v_ref_to);
      x := jsonb_build_object('measure', v_name, 'what', 'most taken well (gut 0 or 1) on a long run', 'now', round(n.v), 'own', round(n.own),
        'asks', v_plan_g, 'asks_from', 'their race plan', 'n', n.n, 'n_of', 'long runs reported', 'trust', 'as they reported it');
      v_own_ok := n.ok;
    elsif v_name = 'decoupling' then
      select round(percentile_cont(0.5) within group (order by (v_efforts ->> f.activity_id::text)::float8)::numeric) as v, count(*)::int as n,
             coalesce(bool_and(f.model_eligible), true) as ok
        into n from unnest(v_now) f where v_efforts ? f.activity_id::text;
      select round(percentile_cont(0.5) within group (order by (v_efforts ->> f.activity_id::text)::float8)::numeric) as v,
             coalesce(bool_and(f.model_eligible), true) as ok
        into o from unnest(v_own) f where v_efforts ? f.activity_id::text;
      x := jsonb_build_object('measure', v_name, 'what', 'late against early pace on like slopes, percent, middle long run (minus is slower)',
        'now', n.v, 'own', o.v, 'asks', null, 'asks_from', 'no figure: less slowing is better', 'n', n.n, 'n_of', 'long runs',
        'trust', case when n.n < 3 then 'few long runs: a hint only' else 'one run moves it by about 3' end);
      v_own_ok := n.ok and o.ok;
    elsif v_name = 'cs' then
      select z.value as v, z.method || ', ' || z.confidence || case when z.stale then ', old' else '' end as trust into n
        from v_zone_sets z where z.user_id = p_user and z.anchor = 'critical_speed' limit 1;
      select z.value as v into o from zone_sets z
       where z.user_id = p_user and z.anchor = 'critical_speed' and z.confirmed_at is not null and z.superseded_at is not null
       order by z.measured_on desc, z.confirmed_at desc limit 1;
      x := jsonb_build_object('measure', 'cs_m_per_s', 'what', 'confirmed critical speed', 'now', n.v, 'own', o.v, 'own_from', 'the one before',
        'asks', v_goal_speed, 'asks_from', 'goal time over the distance', 'n', case when n.v is null then 0 else 1 end, 'n_of', 'tests',
        'trust', n.trust);
      v_own_ok := true;  -- the athlete's own confirmed anchor, as coach_state shows it
    elsif v_name in ('heavy_min', 'severe_min') then
      select round(sum(z.s) filter (where z.run_on >= v_from) / 60.0) as v,
             round(sum(z.s) filter (where z.run_on < v_from) / 60.0) as own,
             count(*) filter (where z.run_on >= v_from and z.s is not null)::int as n, coalesce(bool_and(z.model_eligible), true) as ok
        into n
        from (select f.run_on, f.model_eligible, -- The view says 0 without anchors; that is unknown, not none.
                     case when d.upper_basis is null or (v_name = 'heavy_min' and d.lower_basis is null) then null
                          when v_name = 'heavy_min' then d.heavy_s else d.severe_s end as s
                from v_run_domain_time d join public.run_facts(p_user, v_from - c_days, v_to) f on f.activity_id = d.activity_id
               where d.user_id = p_user) z;
      x := jsonb_build_object('measure', v_name, 'what', 'minutes over 6 weeks', 'now', n.v, 'own', n.own, 'own_from', 'the 6 weeks before these',
        'asks', null, 'asks_from', 'no figure', 'n', n.n, 'n_of', 'runs with confirmed anchors', 'trust', 'from their confirmed anchors');
      v_own_ok := n.ok;
    elsif v_name in ('5k_tt', '10k_tt') then
      select (array_agg(round(f.elapsed_min, 1) order by f.started_at desc))[1] as v, min(round(f.elapsed_min, 1)) as own, count(*)::int as n,
             max(f.run_on) as last_on, coalesce(bool_and(f.model_eligible), true) as ok
        into n
        from events e cross join lateral public.run_facts(p_user, e.event_on - 1, e.event_on + 1) f
       where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.activity_id is not null
         and e.event_on between v_today - 730 and v_today and f.is_race
         and f.activity_id in (select activity_copies(p_user, e.activity_id))
         and f.km between 0.95 * split_part(v_name, 'k', 1)::int and 1.05 * split_part(v_name, 'k', 1)::int;
      x := jsonb_build_object('measure', v_name || '_min', 'what', 'latest race of that distance', 'now', n.v, 'own', n.own, 'own_from', 'best in two years',
        'asks', round(v_race.goal_time_s / 60.0, 1), 'asks_from', 'goal time', 'n', n.n, 'n_of', 'races',
        'trust', case when n.last_on < v_today - 180 then 'old: ' || n.last_on else 'as recorded' end);
      v_own_ok := n.ok;
    end if;
    continue when x is null;  -- a lens measure this file does not know yet says nothing
    select jsonb_object_agg(k.key, case when k.value = 'null'::jsonb then '"unknown"'::jsonb else k.value end) into x from jsonb_each(x) k;
    if not x ? 'own_from' then x := x || jsonb_build_object('own_from', v_own_from); end if;
    v_rows := v_rows || (x || jsonb_build_object('basis_eligible', v_own_ok));
  end loop;

  if v_race.distance_km is null then v_missing := v_missing || 'distance'::text; end if;
  -- Hills are asked about where they decide something: an ultra, a trail, or half told.
  if v_lens = 'ultra' or v_race.terrain in ('trail', 'mixed') or v_race.ascent_m is not null or v_race.descent_m is not null then
    if v_race.ascent_m is null then v_missing := v_missing || 'climb'::text; end if;
    if v_race.descent_m is null then v_missing := v_missing || 'descent'::text; end if;
  end if;
  if v_race.goal_time_s is null and not v_finishes then v_missing := v_missing || 'goal time'::text; end if;
  if 'fuel_g_per_h_gut' = any (v_names) and v_plan_g is null then v_missing := v_missing || 'race fuel plan'::text; end if;
  return jsonb_build_object('as_of', v_today,
    'race', v_head,
    'lens', coalesce(v_lens, 'none for this distance'), 'measures', v_rows, 'missing', to_jsonb(v_missing));
end
$$;
comment on function public.race_readiness(uuid, uuid) is
  'The next A race (or one named) and each measure of its lens: now (the last 6 weeks), what the race asks (never inferred), their own earlier figure, n and trust. unknown is spelled out. Null: no such race. Never a score or a prediction.';

-- THE MODEL'S READS --------------------------------------------------------------
-- The same two answers with everything that rests on a run it may not see withheld.

create function public.coach_race_readiness(p_user uuid, p_event uuid default null) returns jsonb
language sql stable
set search_path = public, pg_temp
as $$
  select r.j || jsonb_build_object('measures', coalesce((
    select jsonb_agg((m.value - 'basis_eligible') || case when (m.value ->> 'basis_eligible')::boolean then '{}'::jsonb
             else (select jsonb_object_agg(k, 'withheld') from unnest(array['now', 'own', 'now_km', 'own_km', 'n', 'trust']) k where m.value ? k) end order by m.n)
      from jsonb_array_elements(r.j -> 'measures') with ordinality m(value, n)), '[]'::jsonb))
    from (select public.race_readiness(p_user, p_event) as j offset 0) r
$$;
comment on function public.coach_race_readiness(uuid, uuid) is 'race_readiness for a model: a measure resting on a run it may not see reads withheld.';

-- The runs named, else the newest p_latest of the last 14 days.
create function public.coach_run_statuses(p_user uuid, p_activities uuid[] default null, p_latest int default 2) returns jsonb
language sql stable
set search_path = public, pg_temp
as $$
  select coalesce(jsonb_agg(case when (s.value ->> 'basis_eligible')::boolean
             then jsonb_build_object('activity_id', s.value -> 'activity_id', 'on', s.value -> 'on', 'code', s.value -> 'code',
                    'headline', public.metric_words(s.value ->> 'headline'), 'support', public.metric_words(s.value ->> 'support'), 'checked', s.value -> 'checked')
             else jsonb_build_object('activity_id', s.value -> 'activity_id', 'on', s.value -> 'on', 'code', 'withheld') end order by s.n), '[]'::jsonb)
    from jsonb_array_elements(public.run_statuses(p_user, coalesce(p_activities, array(
           select a.id from v_live_activities a
            where a.user_id = p_user and public.is_run_sport(a.sport) and a.started_at > now() - interval '14 days' and a.started_at <= now()
            order by a.started_at desc, a.id limit least(greatest(p_latest, 1), 5))))) with ordinality s(value, n)
$$;
comment on function public.coach_run_statuses(uuid, uuid[], int) is 'run_statuses for a model, in metric words: a run that is, or was held against, one it may not see reads withheld.';

-- GRANTS. Invoker functions: RLS or guardrail_assert_caller bounds every one.
do $$
declare f text;
begin
  foreach f in array array[
    'run_facts(uuid, date, date)', 'hill_cost(double precision)', 'goal_lens_name(text, numeric, numeric)', 'goal_race(uuid, date)', 'run_efforts(uuid, uuid[])', 'runs_held(uuid[])',
    'stands_apart(double precision[], int, int, double precision, double precision, double precision)',
    'minutes_words(numeric)', 'metric_words(text)', 'late_words(double precision)', 'same_ground(text, numeric, numeric, text, numeric, numeric)',
    'run_statuses(uuid, uuid[])', 'run_status(uuid, uuid)', 'race_readiness(uuid, uuid)',
    'coach_race_readiness(uuid, uuid)', 'coach_run_statuses(uuid, uuid[], int)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;

-- The coach's status asks the same zone time the run's page shows. It filters
-- nothing by itself for the service role, so callers pass a run already found
-- for its owner (run_statuses does).
grant execute on function public.activity_hr_zone_time(uuid) to service_role;
comment on function public.activity_hr_zone_time(uuid) is
  'Seconds per HR zone for one counted activity, from zone_set_zones (the anchors in force now), '
  'with the zone bounds, the AeT and LTHR they rest on, and uncovered_s: no usable heart rate, or '
  'a gap over 15 s (over the stride, when that is longer). outcome ok | no_heart_rate | no_anchor | blocked; zones '
  'is empty unless ok. SECURITY INVOKER. The service role must pass a run of the owner it acts for.';
