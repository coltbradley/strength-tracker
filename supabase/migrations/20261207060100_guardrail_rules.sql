-- Guardrails engine, part 2: the rules as pure functions (ST-97). Branch:
-- feat/guardrails-engine. Spec section 7 (running, strength, concurrent,
-- detraining), section 10 (zones) and section 6 (gate arithmetic).
--
-- Every function here is IMMUTABLE and reads no table: numbers in, a verdict
-- out. Thresholds are ARGUMENTS, so the caller decides whether an athlete's
-- CONVENTION override applies (guardrail_param, 20261207060000) and these stay
-- replayable from vectors/server/guardrails.json by scripts/guardrail-vectors.test.mjs
-- and, later, by the native port. Nothing here is stored: derived metrics are
-- never stored (AGENTS.md), and a verdict is a derived metric.
--
-- A verdict is one JSON object:
--   rule        the catalogue key
--   tag         STRONG | MODERATE | CONVENTION, from the catalogue
--   precedence  1 (red flags, illness, pain) .. 6 (volume and intensity)
--   outcome     ok | warn | block | refer
--                 warn   say it; the draft stands
--                 block  a model draft that does this is refused
--                 refer  stop what the rule covers and send the athlete to a
--                        clinician; refusals follow from it
--   reason      one plain sentence
-- plus the numbers that decided it.

create or replace function public.gr_verdict(p_rule text, p_outcome text, p_reason text, p_extra jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_rule jsonb := public.guardrail_catalogue() -> p_rule;
begin
  if v_rule is null then
    raise exception 'unknown guardrail %', p_rule using errcode = '22023';
  end if;
  if p_outcome not in ('ok', 'warn', 'block', 'refer') then
    raise exception 'unknown outcome %', p_outcome using errcode = '22023';
  end if;
  return jsonb_build_object(
    'rule', p_rule,
    'tag', v_rule ->> 'tag',
    'precedence', (v_rule ->> 'precedence')::int,
    'outcome', p_outcome,
    'reason', p_reason) || coalesce(p_extra, '{}'::jsonb);
end
$$;

-- 1. SPIKE CAP (Frandsen 2025) -------------------------------------------------
--
-- No single run longer than ratio x the longest run in the previous 30 days,
-- except that +floor is always allowed. Unit-agnostic: called by distance (km,
-- MODERATE, rule spike_cap) and by duration (minutes, CONVENTION, rule
-- spike_cap.duration). A baseline of NULL or 0 (no runs in the window) allows
-- the floor and nothing more: a 20 km first run after a month off is exactly
-- what the cap is for.
create or replace function public.gr_spike_cap_allowed(p_baseline numeric, p_ratio numeric, p_floor numeric)
returns numeric
language sql
immutable
set search_path = public, pg_temp
as $$
  select round(greatest(coalesce(p_baseline, 0) * p_ratio, coalesce(p_baseline, 0) + p_floor), 3)
$$;

create or replace function public.gr_spike_cap(
  p_measure text, p_candidate numeric, p_baseline numeric, p_ratio numeric, p_floor numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_rule text := case p_measure when 'distance' then 'spike_cap' when 'duration' then 'spike_cap.duration' end;
  v_unit text := case p_measure when 'distance' then 'km' else 'min' end;
  v_allowed numeric;
begin
  if v_rule is null then
    raise exception 'measure is distance or duration' using errcode = '22023';
  end if;
  v_allowed := public.gr_spike_cap_allowed(p_baseline, p_ratio, p_floor);
  if p_candidate is null then
    return public.gr_verdict(v_rule, 'ok', 'Nothing planned to check.', jsonb_build_object('allowed', v_allowed));
  end if;
  if p_candidate > v_allowed then
    return public.gr_verdict(v_rule, 'block',
      format('A %s %s run is over the spike cap: the longest allowed is %s %s (%s x the 30-day longest of %s %s, or +%s %s).',
             p_candidate, v_unit, v_allowed, v_unit, p_ratio, coalesce(p_baseline, 0), v_unit, p_floor, v_unit),
      jsonb_build_object('allowed', v_allowed, 'candidate', p_candidate, 'baseline', p_baseline));
  end if;
  return public.gr_verdict(v_rule, 'ok', format('Within the spike cap (%s %s allowed).', v_allowed, v_unit),
    jsonb_build_object('allowed', v_allowed, 'candidate', p_candidate, 'baseline', p_baseline));
end
$$;

-- 2. RAMP FEASIBILITY ------------------------------------------------------------
--
-- The lower bound is closed-form: from a 30-day longest run `current`, each
-- step multiplies by at most `ratio`, so reaching `target` takes at least
-- ceil(log(target / current) / log(ratio)) steps (ignoring the floor, which
-- only helps short runs). The ANSWER is the week-by-week simulation (spec
-- section 7: "never a closed-form formula"), which adds what the formula
-- leaves out: one long run a week, a recovery week every N weeks that does not
-- progress, the +floor, and the rolling 30-day window (the last four weekly
-- long runs, so a recovery week does not lower the baseline).
create or replace function public.gr_ramp_min_steps(p_current numeric, p_target numeric, p_ratio numeric)
returns int
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_target is null or p_ratio is null or p_ratio <= 1 then null
    when coalesce(p_current, 0) >= p_target then 0
    when coalesce(p_current, 0) <= 0 then null
    else ceil(ln(p_target / p_current) / ln(p_ratio) - 1e-9)::int
  end
$$;

create or replace function public.gr_ramp_feasibility(
  p_current numeric, p_target numeric, p_weeks_available int,
  p_ratio numeric, p_floor numeric, p_recovery_every int)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_hist numeric[] := array[coalesce(p_current, 0)];  -- weekly long runs, newest last
  v_week int := 0;
  v_base numeric;
  v_next numeric;
  v_needed int;
  v_schedule jsonb := '[]'::jsonb;
  v_min int := public.gr_ramp_min_steps(p_current, p_target, p_ratio);
begin
  if p_target is null or p_target <= 0 then
    return public.gr_verdict('ramp_feasibility', 'ok', 'No target long run to check.');
  end if;
  if coalesce(p_current, 0) >= p_target then
    return public.gr_verdict('ramp_feasibility', 'ok', 'The target long run is already within reach.',
      jsonb_build_object('weeks_needed', 0, 'min_steps', 0, 'current', p_current, 'target', p_target));
  end if;
  while v_week < 260 loop
    v_week := v_week + 1;
    -- The 30-day window: this week's long run is capped against the longest
    -- of the previous four weekly long runs.
    select max(x) into v_base
      from unnest(v_hist[greatest(1, cardinality(v_hist) - 3):cardinality(v_hist)]) as x;
    if p_recovery_every > 1 and v_week % p_recovery_every = 0 then
      v_next := round(v_hist[cardinality(v_hist)] * 0.8, 3);
      v_schedule := v_schedule || jsonb_build_object('week', v_week, 'long_run', v_next, 'recovery', true);
    else
      v_next := least(p_target, public.gr_spike_cap_allowed(v_base, p_ratio, p_floor));
      v_schedule := v_schedule || jsonb_build_object('week', v_week, 'long_run', v_next, 'recovery', false);
      if v_next >= p_target then
        v_needed := v_week;
        exit;
      end if;
    end if;
    v_hist := v_hist || v_next;
  end loop;

  if v_needed is null or (p_weeks_available is not null and v_needed > p_weeks_available) then
    return public.gr_verdict('ramp_feasibility', 'block',
      format('A %s long run is not reachable in %s weeks from a 30-day longest of %s within the spike cap: it needs %s weeks (at least %s progression steps).',
             p_target, coalesce(p_weeks_available::text, 'the time available'), coalesce(p_current, 0),
             coalesce(v_needed::text, 'more than 260'), coalesce(v_min::text, 'n/a')),
      jsonb_build_object('weeks_needed', v_needed, 'weeks_available', p_weeks_available, 'min_steps', v_min,
                         'current', p_current, 'target', p_target, 'schedule', v_schedule));
  end if;
  return public.gr_verdict('ramp_feasibility', 'ok',
    format('Reachable in %s weeks (%s available).', v_needed, coalesce(p_weeks_available::text, 'unbounded')),
    jsonb_build_object('weeks_needed', v_needed, 'weeks_available', p_weeks_available, 'min_steps', v_min,
                       'current', p_current, 'target', p_target, 'schedule', v_schedule));
end
$$;

-- 3. NOVICE RAMP (Nielsen 2014): a warning, never a refusal ---------------------
create or replace function public.gr_novice_ramp(
  p_is_novice boolean, p_previous_km numeric, p_recent_km numeric, p_pct numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_rise numeric;
begin
  if not coalesce(p_is_novice, false) then
    return public.gr_verdict('novice_ramp', 'ok', 'Not a novice by the definition in use.');
  end if;
  if coalesce(p_previous_km, 0) <= 0 or p_recent_km is null then
    return public.gr_verdict('novice_ramp', 'ok', 'No earlier fortnight to compare with.');
  end if;
  v_rise := round((p_recent_km / p_previous_km - 1) * 100, 1);
  if v_rise > p_pct then
    return public.gr_verdict('novice_ramp', 'warn',
      format('Running volume rose %s%% over two weeks (%s km to %s km); for a novice the warning line is %s%%.',
             v_rise, p_previous_km, p_recent_km, p_pct),
      jsonb_build_object('rise_pct', v_rise));
  end if;
  return public.gr_verdict('novice_ramp', 'ok', format('Volume rose %s%% over two weeks.', v_rise),
    jsonb_build_object('rise_pct', v_rise));
end
$$;

-- 4. QUALITY-SESSION CAP ----------------------------------------------------------
create or replace function public.gr_quality_cap(p_per_week numeric, p_cap numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_per_week is null then
    return public.gr_verdict('quality_cap', 'ok', 'No quality sessions declared.');
  end if;
  if p_per_week > p_cap then
    return public.gr_verdict('quality_cap', 'block',
      format('%s threshold or VO2 sessions a week is over the cap of %s; most running stays easy.', p_per_week, p_cap),
      jsonb_build_object('per_week', p_per_week, 'cap', p_cap));
  end if;
  return public.gr_verdict('quality_cap', 'ok', format('%s quality sessions a week (cap %s).', p_per_week, p_cap),
    jsonb_build_object('per_week', p_per_week, 'cap', p_cap));
end
$$;

-- 5. STRENGTH SCHEDULING (concurrent training) ------------------------------------
--
-- Same day: >= 3 h apart (MODERATE, block), 6 h preferred (CONVENTION, warn).
create or replace function public.gr_concurrent_separation(p_hours_apart numeric, p_min_hours numeric, p_preferred_hours numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_hours_apart is null then
    return public.gr_verdict('concurrent.separation', 'ok', 'Not on the same day.');
  end if;
  if p_hours_apart < p_min_hours then
    return public.gr_verdict('concurrent.separation', 'block',
      format('Lifting and running %s h apart; same-day sessions need at least %s h.', p_hours_apart, p_min_hours),
      jsonb_build_object('hours_apart', p_hours_apart));
  end if;
  if p_hours_apart < p_preferred_hours then
    return public.gr_verdict('concurrent.separation_preferred', 'warn',
      format('%s h apart is allowed; %s h is preferred.', p_hours_apart, p_preferred_hours),
      jsonb_build_object('hours_apart', p_hours_apart));
  end if;
  return public.gr_verdict('concurrent.separation', 'ok', format('%s h apart.', p_hours_apart),
    jsonb_build_object('hours_apart', p_hours_apart));
end
$$;

-- Interference across days, by the block's lead. p_hours_run_before_lift is
-- positive when the run comes first. A balanced block gets the warning only.
create or replace function public.gr_concurrent_interference(
  p_lead text, p_run_kind text, p_heavy_lower boolean, p_hours_run_before_lift numeric, p_window_hours numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_hit boolean := false;
  v_reason text;
begin
  if not coalesce(p_heavy_lower, false) or p_hours_run_before_lift is null then
    return public.gr_verdict('concurrent.interference', 'ok', 'No heavy lower-body work next to the run.');
  end if;
  if p_lead in ('strength', 'balanced') and p_run_kind in ('hard', 'long', 'key')
     and p_hours_run_before_lift > 0 and p_hours_run_before_lift < p_window_hours then
    v_hit := true;
    v_reason := format('A %s run %s h before heavy lower-body work in a strength-led block.', p_run_kind, p_hours_run_before_lift);
  elsif p_lead in ('endurance', 'balanced') and p_run_kind in ('long', 'key')
     and p_hours_run_before_lift < 0 and -p_hours_run_before_lift < p_window_hours then
    v_hit := true;
    v_reason := format('Heavy lower-body work %s h before a %s run in an endurance-led block.', -p_hours_run_before_lift, p_run_kind);
  end if;
  if not v_hit then
    return public.gr_verdict('concurrent.interference', 'ok', 'Outside the interference window.');
  end if;
  return public.gr_verdict('concurrent.interference', case when p_lead = 'balanced' then 'warn' else 'block' end,
    v_reason, jsonb_build_object('window_hours', p_window_hours));
end
$$;

-- Race week: no lower-body VOLUME within N days of an A race. A day with more
-- than the maintenance floor of hard lower-body sets is volume.
create or replace function public.gr_race_week_lower_body(
  p_days_to_race int, p_lower_body_sets numeric, p_free_days numeric, p_maintenance_max_sets numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_days_to_race is null or p_days_to_race < 0 or p_days_to_race > p_free_days
     or coalesce(p_lower_body_sets, 0) <= p_maintenance_max_sets then
    return public.gr_verdict('concurrent.race_week', 'ok', 'No lower-body volume in race week.',
      jsonb_build_object('days_to_race', p_days_to_race, 'lower_body_sets', p_lower_body_sets));
  end if;
  return public.gr_verdict('concurrent.race_week', 'block',
    format('%s lower-body sets %s days before an A race; within %s days keep it to at most %s hard maintenance sets.',
           p_lower_body_sets, p_days_to_race, p_free_days, p_maintenance_max_sets),
    jsonb_build_object('days_to_race', p_days_to_race, 'lower_body_sets', p_lower_body_sets));
end
$$;

-- 6. TAPER ------------------------------------------------------------------------
--
-- 5k to marathon: a taper phase must lead into the race, about two weeks long,
-- with any declared volume cut inside 41-60% and intensity and frequency held
-- (STRONG). Beyond the marathon the length is ASKED: a warning carrying the
-- default, never a refusal.
create or replace function public.gr_taper(
  p_race_km numeric, p_taper_days int, p_cut_pct numeric, p_intensity_held boolean, p_frequency_held boolean,
  p_min_days numeric, p_max_days numeric, p_cut_min numeric, p_cut_max numeric, p_max_race_km numeric,
  p_beyond_default_days numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_race_km is not null and p_race_km > p_max_race_km then
    if p_taper_days is null then
      return public.gr_verdict('taper.beyond_marathon', 'warn',
        format('Taper length beyond the marathon is the athlete''s call: ask them (default offered: %s days).', p_beyond_default_days),
        jsonb_build_object('default_days', p_beyond_default_days));
    end if;
    return public.gr_verdict('taper.beyond_marathon', 'ok',
      format('A %s-day taper; beyond the marathon its length is the athlete''s call.', p_taper_days));
  end if;
  if p_taper_days is null or p_taper_days <= 0 then
    return public.gr_verdict('taper', 'block', 'An A race up to the marathon needs a taper phase leading into it (about 2 weeks).');
  end if;
  if p_taper_days < p_min_days or p_taper_days > p_max_days then
    return public.gr_verdict('taper', 'block',
      format('A %s-day taper; for 5k to marathon it is about 2 weeks (%s-%s days).', p_taper_days, p_min_days, p_max_days),
      jsonb_build_object('taper_days', p_taper_days));
  end if;
  if p_cut_pct is not null and (p_cut_pct < p_cut_min or p_cut_pct > p_cut_max) then
    return public.gr_verdict('taper', 'block',
      format('A %s%% volume cut; the taper cuts volume %s-%s%%.', p_cut_pct, p_cut_min, p_cut_max),
      jsonb_build_object('cut_pct', p_cut_pct));
  end if;
  if p_intensity_held is false or p_frequency_held is false then
    return public.gr_verdict('taper', 'block', 'A taper holds intensity and frequency; it cuts volume.');
  end if;
  return public.gr_verdict('taper', 'ok', format('A %s-day taper.', p_taper_days), jsonb_build_object('taper_days', p_taper_days));
end
$$;

-- 7. ULTRA: DESCENT AND FUELLING ---------------------------------------------------
create or replace function public.gr_ultra_descent(
  p_race_km numeric, p_every_days numeric, p_last_days_before_race numeric,
  p_min_every numeric, p_max_every numeric, p_end_days numeric, p_min_race_km numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_race_km is null or p_race_km <= p_min_race_km then
    return public.gr_verdict('ultra.descent', 'ok', 'Not an ultra.');
  end if;
  if p_every_days is null and p_last_days_before_race is null then
    return public.gr_verdict('ultra.descent', 'warn',
      format('No descent sessions declared for a %s km race: plan them every %s-%s days, ending %s days out.',
             p_race_km, p_min_every, p_max_every, p_end_days));
  end if;
  if p_every_days is not null and (p_every_days < p_min_every or p_every_days > p_max_every) then
    return public.gr_verdict('ultra.descent', 'block',
      format('Descent sessions every %s days; the rule is every %s-%s days.', p_every_days, p_min_every, p_max_every),
      jsonb_build_object('every_days', p_every_days));
  end if;
  if p_last_days_before_race is not null and p_last_days_before_race < p_end_days then
    return public.gr_verdict('ultra.descent', 'block',
      format('The last descent session is %s days before the race; they end at least %s days out.', p_last_days_before_race, p_end_days),
      jsonb_build_object('last_days_before_race', p_last_days_before_race));
  end if;
  return public.gr_verdict('ultra.descent', 'ok', 'Descent sessions fit the rule.');
end
$$;

create or replace function public.gr_ultra_fuelling(
  p_race_km numeric, p_g_per_h numeric, p_from_days_before_race numeric,
  p_min numeric, p_max numeric, p_from_days numeric, p_min_race_km numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_race_km is null or p_race_km <= p_min_race_km then
    return public.gr_verdict('ultra.fuelling', 'ok', 'Not an ultra.');
  end if;
  if p_g_per_h is null and p_from_days_before_race is null then
    return public.gr_verdict('ultra.fuelling', 'warn',
      format('No fuelling practice declared for a %s km race: %s-%s g/h, practised from %s days out.',
             p_race_km, p_min, p_max, p_from_days));
  end if;
  if p_g_per_h is not null and (p_g_per_h < p_min or p_g_per_h > p_max) then
    return public.gr_verdict('ultra.fuelling', 'block',
      format('%s g of carbohydrate an hour; the rule is %s-%s g/h.', p_g_per_h, p_min, p_max),
      jsonb_build_object('g_per_h', p_g_per_h));
  end if;
  if p_from_days_before_race is not null and p_from_days_before_race < p_from_days then
    return public.gr_verdict('ultra.fuelling', 'block',
      format('Fuelling practice starts %s days out; it starts at least %s days (6 weeks) before the race.', p_from_days_before_race, p_from_days),
      jsonb_build_object('from_days_before_race', p_from_days_before_race));
  end if;
  return public.gr_verdict('ultra.fuelling', 'ok', 'Fuelling practice fits the rule.');
end
$$;

-- 8. PAIN GATES ---------------------------------------------------------------------
--
-- Running. tissue: 'tendon' (MODERATE, <= 5/10, settles by next morning, not
-- rising week to week), anything else or unknown (CONVENTION, <= 3/10). A
-- bone-stress sign stops running and refers, whatever the number. Pain not
-- reported counts as not blocking (spec section 6, no_reported_pain).
create or replace function public.gr_pain_running(
  p_tissue text, p_nrs numeric, p_settled_next_morning boolean, p_rising_week_to_week boolean,
  p_bone_stress_sign boolean, p_tendon_max numeric, p_other_max numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if coalesce(p_bone_stress_sign, false) then
    return public.gr_verdict('red_flag.bone_stress', 'refer',
      'A bone-stress sign: stop running and see a clinician before running again.');
  end if;
  if p_nrs is null then
    return public.gr_verdict(case when p_tissue = 'tendon' then 'pain.tendon' else 'pain.other' end, 'ok',
      'No pain reported; not reported counts as not blocking.');
  end if;
  if p_tissue = 'tendon' then
    if p_nrs > p_tendon_max then
      return public.gr_verdict('pain.tendon', 'block',
        format('Tendon pain %s/10 is over %s/10: hold running at this load.', p_nrs, p_tendon_max), jsonb_build_object('nrs', p_nrs));
    end if;
    if p_settled_next_morning is false then
      return public.gr_verdict('pain.tendon', 'block', 'Tendon pain did not settle by the next morning: reduce running.',
        jsonb_build_object('nrs', p_nrs));
    end if;
    if p_rising_week_to_week is true then
      return public.gr_verdict('pain.tendon', 'block', 'Tendon pain is rising week to week: reduce running.',
        jsonb_build_object('nrs', p_nrs));
    end if;
    return public.gr_verdict('pain.tendon', 'ok', format('Tendon pain %s/10 is within %s/10.', p_nrs, p_tendon_max),
      jsonb_build_object('nrs', p_nrs));
  end if;
  if p_nrs > p_other_max then
    return public.gr_verdict('pain.other', 'block',
      format('Pain %s/10 is over %s/10 for a non-tendon or unknown episode: hold running.', p_nrs, p_other_max),
      jsonb_build_object('nrs', p_nrs));
  end if;
  return public.gr_verdict('pain.other', 'ok', format('Pain %s/10 is within %s/10.', p_nrs, p_other_max),
    jsonb_build_object('nrs', p_nrs));
end
$$;

-- Lifting: <= max that settles within 24 h, continue; next morning worse,
-- reduce load or range or substitute (warn: the athlete chooses); over max,
-- stop that exercise and return from 50-70% of the previous working load.
create or replace function public.gr_pain_lifting(
  p_nrs numeric, p_settled_24h boolean, p_next_morning_worse boolean, p_max numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_nrs is null then
    return public.gr_verdict('pain.lifting', 'ok', 'No pain reported; not reported counts as not blocking.');
  end if;
  if p_nrs > p_max then
    return public.gr_verdict('pain.lifting', 'block',
      format('Pain %s/10 in lifting is over %s/10: stop that exercise; return from 50-70%% of the previous working load.', p_nrs, p_max),
      jsonb_build_object('nrs', p_nrs, 'return_ramp_pct', jsonb_build_array(50, 70)));
  end if;
  if p_next_morning_worse is true or p_settled_24h is false then
    return public.gr_verdict('pain.lifting', 'warn',
      'Pain was worse the next morning or did not settle within 24 h: reduce load or range, or substitute (the athlete chooses).',
      jsonb_build_object('nrs', p_nrs));
  end if;
  return public.gr_verdict('pain.lifting', 'ok', format('Pain %s/10 that settles: continue.', p_nrs), jsonb_build_object('nrs', p_nrs));
end
$$;

-- 9. RED FLAGS -------------------------------------------------------------------
--
-- The red_flags row's booleans. Focal bone tenderness, night or rest pain,
-- pain hopping, and pain in daily activity (walking) are bone-stress signs:
-- stop running and refer. Pain earlier in each run is a worsening sign: warn.
create or replace function public.gr_red_flags(
  p_focal_bone_tenderness boolean, p_night_or_rest_pain boolean, p_pain_on_single_leg_hop boolean,
  p_pain_in_daily_activity boolean, p_pain_earlier_in_run boolean)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_signs text[] := array_remove(array[
    case when p_focal_bone_tenderness then 'focal bone tenderness' end,
    case when p_night_or_rest_pain then 'night or rest pain' end,
    case when p_pain_on_single_leg_hop then 'pain hopping' end,
    case when p_pain_in_daily_activity then 'pain walking or in daily activity' end], null);
begin
  if cardinality(v_signs) > 0 then
    return public.gr_verdict('red_flag.bone_stress', 'refer',
      format('Bone-stress red flag (%s): stop running and see a clinician.', array_to_string(v_signs, ', ')),
      jsonb_build_object('signs', to_jsonb(v_signs)));
  end if;
  if coalesce(p_pain_earlier_in_run, false) then
    return public.gr_verdict('red_flag.bone_stress', 'warn',
      'Pain is arriving earlier in each run: a worsening sign. Ask about bone-stress signs.');
  end if;
  return public.gr_verdict('red_flag.bone_stress', 'ok', 'No red flag.');
end
$$;

-- 10. ILLNESS -------------------------------------------------------------------
create or replace function public.gr_illness(
  p_fever boolean, p_chest_symptoms boolean, p_fever_days numeric, p_resting_hr_delta numeric,
  p_rhr_threshold numeric, p_easy_days_per_fever_day numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if coalesce(p_fever, false) or coalesce(p_chest_symptoms, false) then
    return public.gr_verdict('illness.fever', 'block',
      'Fever or chest symptoms: no training. Return gradually once they clear.',
      jsonb_build_object('easy_days_after', coalesce(p_fever_days, 0) * p_easy_days_per_fever_day));
  end if;
  if p_resting_hr_delta is not null and p_resting_hr_delta > p_rhr_threshold then
    return public.gr_verdict('illness.resting_hr', 'warn',
      format('Resting HR is %s bpm above baseline: a flag to ask about, never a stop on its own.', p_resting_hr_delta),
      jsonb_build_object('resting_hr_delta', p_resting_hr_delta));
  end if;
  if coalesce(p_fever_days, 0) > 0 then
    return public.gr_verdict('illness.fever', 'ok',
      format('After %s days of fever: %s easy days before normal training.', p_fever_days, p_fever_days * p_easy_days_per_fever_day),
      jsonb_build_object('easy_days_after', p_fever_days * p_easy_days_per_fever_day));
  end if;
  return public.gr_verdict('illness.fever', 'ok', 'No illness reported.');
end
$$;

-- 11. REDs: SCREEN AND REFER -----------------------------------------------------
--
-- Never a severity, never a score: any positive screen item refers. The items
-- are a closed list that deliberately contains NOTHING from cycle_context or
-- cycle_events and nothing from readiness custom items: those never gate a
-- rule (AGENTS.md). Passing one is an error, not a silently ignored input, so
-- a future caller cannot wire cycle data in by accident.
create or replace function public.gr_reds_screen(p_signs text[])
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_allowed constant text[] := array['recurrent_bone_stress', 'athlete_reported_low_energy',
                                     'unintended_weight_loss', 'disordered_eating_concern', 'coach_concern'];
  v_bad text[];
begin
  select array_agg(s) into v_bad from unnest(coalesce(p_signs, '{}')) s where not (s = any (v_allowed));
  if v_bad is not null then
    raise exception 'REDs screen items are a closed list; % is not one (cycle data never gates a rule)', v_bad
      using errcode = '22023';
  end if;
  if cardinality(coalesce(p_signs, '{}')) = 0 then
    return public.gr_verdict('reds.screen', 'ok', 'No REDs screen item.');
  end if;
  return public.gr_verdict('reds.screen', 'refer',
    'A REDs screen item is present: refer to a clinician or sports dietitian. The engine does not grade it.',
    jsonb_build_object('signs', to_jsonb(p_signs)));
end
$$;

-- 12. DETRAINING, by what actually stopped ---------------------------------------
--
-- gap kinds (disruptions.kind vocabulary): running_gap (running stopped,
-- lifting continued), total_inactivity, illness (add easy days per fever day),
-- injury (the return-to phase). travel and stress count as total inactivity
-- for whatever actually stopped. p_side is the side being restarted.
create or replace function public.gr_detraining(p_gap_days int, p_gap_kind text, p_side text, p_fever_days int default 0)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_band text;
  v_action text;
  v_extra jsonb := '{}'::jsonb;
begin
  if p_side not in ('running', 'strength') then
    raise exception 'side is running or strength' using errcode = '22023';
  end if;
  if p_gap_kind not in ('running_gap', 'total_inactivity', 'illness', 'injury', 'travel', 'stress') then
    raise exception 'unknown gap kind %', p_gap_kind using errcode = '22023';
  end if;
  if p_gap_kind = 'running_gap' and p_side = 'strength' then
    return public.gr_verdict('detraining', 'ok', 'Lifting continued through a running-only gap: strength continues.',
      jsonb_build_object('band', 'none', 'action', 'continue'));
  end if;
  if p_gap_kind = 'injury' then
    return public.gr_verdict('detraining', 'warn',
      format('After an injury the way back is a %s phase, gated on pain response.',
             case p_side when 'running' then 'return_to_run' else 'return_to_lift' end),
      jsonb_build_object('band', 'injury', 'action', 'return_phase',
                         'phase_kind', case p_side when 'running' then 'return_to_run' else 'return_to_lift' end));
  end if;
  v_band := case when p_gap_days <= 7 then 'up_to_7' when p_gap_days <= 14 then '8_to_14'
                 when p_gap_days <= 28 then '15_to_28' else 'over_28' end;
  if p_side = 'running' then
    case v_band
      when 'up_to_7' then v_action := 'continue';
        v_extra := jsonb_build_object('note', 'Never make up missed sessions.');
      when '8_to_14' then v_action := 'repeat_last_week';
        v_extra := jsonb_build_object('volume_pct', jsonb_build_array(70, 80));
      when '15_to_28' then v_action := 'drop_back';
        v_extra := jsonb_build_object('weeks', jsonb_build_array(2, 3),
                                      'note', 'Long run capped against the reduced 30-day maximum.');
      else v_action := 'restart_phase';
    end case;
  else
    case v_band
      when 'up_to_7' then v_action := 'continue';
      when '8_to_14' then v_action := 'continue';
        v_extra := jsonb_build_object('load_pct', 95);
      when '15_to_28' then v_action := 'first_session_reduced';
        v_extra := jsonb_build_object('load_pct', 90);
      else v_action := 'restart_phase';
        v_extra := jsonb_build_object('load_pct', jsonb_build_array(85, 90),
                                      'note', 'Regained faster than the first time.');
    end case;
  end if;
  if p_gap_kind = 'illness' and coalesce(p_fever_days, 0) > 0 then
    v_extra := v_extra || jsonb_build_object('easy_days_first', p_fever_days);
  end if;
  return public.gr_verdict('detraining', case when v_action = 'continue' then 'ok' else 'warn' end,
    format('%s-day gap (%s) on the %s side: %s.', p_gap_days, p_gap_kind, p_side, replace(v_action, '_', ' ')),
    jsonb_build_object('band', v_band, 'action', v_action) || v_extra);
end
$$;

-- 13. ZONES -----------------------------------------------------------------------
--
-- Critical speed from two time trials by DURATION (about 3 and 9-12 min).
-- Distance-time model: d = CS * t + D', so CS is the slope between the trials.
create or replace function public.gr_critical_speed(
  p_d1_m numeric, p_t1_s numeric, p_d2_m numeric, p_t2_s numeric,
  p_short_min numeric, p_short_max numeric, p_long_min numeric, p_long_max numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_ds numeric; v_ts numeric; v_dl numeric; v_tl numeric;
  v_cs numeric; v_dprime numeric;
begin
  if p_t1_s <= p_t2_s then v_ds := p_d1_m; v_ts := p_t1_s; v_dl := p_d2_m; v_tl := p_t2_s;
  else v_ds := p_d2_m; v_ts := p_t2_s; v_dl := p_d1_m; v_tl := p_t1_s; end if;
  if v_ts < p_short_min or v_ts > p_short_max or v_tl < p_long_min or v_tl > p_long_max then
    return public.gr_verdict('zones.critical_speed', 'block',
      format('Trials of %s s and %s s; critical speed needs one of %s-%s s and one of %s-%s s.',
             v_ts, v_tl, p_short_min, p_short_max, p_long_min, p_long_max));
  end if;
  v_cs := (v_dl - v_ds) / (v_tl - v_ts);
  v_dprime := v_ds - v_cs * v_ts;
  if v_cs <= 0 or v_dprime < 0 then
    return public.gr_verdict('zones.critical_speed', 'block',
      'The two trials do not fit the distance-time model (the longer trial must be the slower pace).');
  end if;
  return public.gr_verdict('zones.critical_speed', 'ok', 'Critical speed estimated; shown as an estimate.',
    jsonb_build_object('cs_m_per_s', round(v_cs, 3), 'd_prime_m', round(v_dprime, 1),
                       'cs_pace_s_per_km', round(1000 / v_cs, 1)));
end
$$;

-- LTHR: the average HR of the last 20 minutes of a 30-minute time trial.
create or replace function public.gr_lthr(p_tt_minutes numeric, p_avg_hr_last_20 numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p_tt_minutes is null or p_tt_minutes < 28 or p_tt_minutes > 32 or p_avg_hr_last_20 is null
     or p_avg_hr_last_20 < 80 or p_avg_hr_last_20 > 230 then
    return public.gr_verdict('zones.lthr', 'block',
      'LTHR needs a 30-minute time trial and the average HR of its last 20 minutes.');
  end if;
  return public.gr_verdict('zones.lthr', 'ok', 'LTHR from the last 20 minutes of a 30-minute trial.',
    jsonb_build_object('lthr', round(p_avg_hr_last_20)));
end
$$;

-- Zones from an anchor. Five zones as fractions of the anchor (CONVENTION;
-- the zone model is the athlete's or coach's call, spec section 7 "ask"):
--   hr     of LTHR:              Z1 <85, Z2 85-89, Z3 90-94, Z4 95-99, Z5 >=100
--   speed  of critical speed:    Z1 <80, Z2 80-88, Z3 88-95, Z4 95-102, Z5 >=102
--   power  of CP (one source):   Z1 <80, Z2 80-90, Z3 90-100, Z4 100-115, Z5 >=115
-- Power zones refuse efforts from more than one power source: watts from a
-- wrist and from a footpod are different numbers.
create or replace function public.gr_zones(p_kind text, p_anchor numeric, p_power_sources text[] default null)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_bounds numeric[];
  v_rule text;
  v_zones jsonb := '[]'::jsonb;
  i int;
begin
  case p_kind
    when 'hr' then v_bounds := array[0, 0.85, 0.90, 0.95, 1.00]; v_rule := 'zones.lthr';
    when 'speed' then v_bounds := array[0, 0.80, 0.88, 0.95, 1.02]; v_rule := 'zones.critical_speed';
    when 'power' then v_bounds := array[0, 0.80, 0.90, 1.00, 1.15]; v_rule := 'zones.power';
    else raise exception 'zone kind is hr, speed or power' using errcode = '22023';
  end case;
  if p_kind = 'power' then
    if p_power_sources is null or cardinality(p_power_sources) = 0 then
      return public.gr_verdict('zones.power', 'block', 'Power zones need the power source of the CP efforts.');
    end if;
    if (select count(distinct s) from unnest(p_power_sources) s) > 1 then
      return public.gr_verdict('zones.power', 'block',
        format('CP efforts come from more than one power source (%s); power is never mixed across sources.',
               array_to_string(array(select distinct s from unnest(p_power_sources) s order by s), ', ')));
    end if;
  end if;
  if p_anchor is null or p_anchor <= 0 then
    return public.gr_verdict(v_rule, 'block', 'No anchor to compute zones from.');
  end if;
  for i in 1 .. 5 loop
    v_zones := v_zones || jsonb_build_object('zone', i,
      'low', round(p_anchor * v_bounds[i], case when p_kind = 'speed' then 3 else 0 end),
      'high', case when i < 5 then round(p_anchor * v_bounds[i + 1], case when p_kind = 'speed' then 3 else 0 end) end);
  end loop;
  return public.gr_verdict(v_rule, 'ok', format('%s zones from %s.', p_kind, p_anchor),
    jsonb_build_object('kind', p_kind, 'anchor', p_anchor, 'zones', v_zones,
                       'power_source', case when p_kind = 'power' then p_power_sources[1] end));
end
$$;

-- One entry point for zones, so a caller (the MCP server) never copies the
-- catalogue's trial windows. Input, by anchor:
--   {"anchor":"critical_speed","trials":[{"distance_m":..,"seconds":..},{..}]}
--   {"anchor":"lthr","tt_minutes":30,"avg_hr_last_20":172}
--   {"anchor":"power","cp_watts":280,"power_sources":["stryd"]}
-- Returns {anchor: <verdict>, zones: <verdict or null>}.
create or replace function public.gr_zones_from(p_input jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_cs jsonb := public.guardrail_catalogue() -> 'zones.critical_speed' -> 'params';
  v_a jsonb;
  v_t jsonb := p_input -> 'trials';
begin
  case p_input ->> 'anchor'
    when 'critical_speed' then
      if jsonb_typeof(v_t) is distinct from 'array' or jsonb_array_length(v_t) <> 2 then
        raise exception 'critical_speed needs exactly two trials' using errcode = '22023';
      end if;
      v_a := public.gr_critical_speed(
        (v_t -> 0 ->> 'distance_m')::numeric, (v_t -> 0 ->> 'seconds')::numeric,
        (v_t -> 1 ->> 'distance_m')::numeric, (v_t -> 1 ->> 'seconds')::numeric,
        (v_cs -> 'short_min_s' ->> 'default')::numeric, (v_cs -> 'short_max_s' ->> 'default')::numeric,
        (v_cs -> 'long_min_s' ->> 'default')::numeric, (v_cs -> 'long_max_s' ->> 'default')::numeric);
      return jsonb_build_object('anchor', v_a, 'zones',
        case when v_a ->> 'outcome' = 'ok' then public.gr_zones('speed', (v_a ->> 'cs_m_per_s')::numeric) end);
    when 'lthr' then
      v_a := public.gr_lthr((p_input ->> 'tt_minutes')::numeric, (p_input ->> 'avg_hr_last_20')::numeric);
      return jsonb_build_object('anchor', v_a, 'zones',
        case when v_a ->> 'outcome' = 'ok' then public.gr_zones('hr', (v_a ->> 'lthr')::numeric) end);
    when 'power' then
      return jsonb_build_object('anchor', null, 'zones',
        public.gr_zones('power', (p_input ->> 'cp_watts')::numeric,
          array(select jsonb_array_elements_text(coalesce(p_input -> 'power_sources', '[]'::jsonb)))));
    else
      raise exception 'anchor is critical_speed, lthr or power' using errcode = '22023';
  end case;
end
$$;
