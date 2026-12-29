-- Zones over time. Branch: feat/zones-over-time. Decision: docs/decisions.md
-- 2026-12-28 "Zones over time".
--
-- zone_sets already keeps every confirmed set. This adds from which day one
-- counts, two ways for the athlete to set one, and the zones of any past day.
--
--   zone_sets.starts_on   the first day it counts for: said on confirming, today
--                         when not said, never changed. NULL on older rows: the
--                         day they were confirmed.
--   zone_sets.zone_floor  a hand-set start of the zone that ends at this
--                         threshold (zone 2 at the AeT, zone 4 at the LTHR).
--                         NULL: from the usual share.
--   methods by_hand, max_hr   low confidence; never the engine's.
--   zone_set_on           the set in force on a day: of those that had started,
--                         the one confirmed last. Before the first, the first.
--   zone_set_zones_on, zone_set_timeline   the zones of a day, and each change.
--   set_zone_sets         the athlete's edit: all its thresholds or none.
--   answer_zone_proposal  the athlete takes a suggestion or leaves it.
--   zone_sets_check       both refuse what would leave no heart-rate zones.
--   activity_hr_zone_time, v_run_domain_time   by the zones of the run's own
--                         day; p_now and v_run_domain_time_zones: by today's.

-- 1. COLUMNS, METHODS ------------------------------------------------------------------
alter table public.zone_sets
  add column starts_on date,
  add column zone_floor numeric(5, 0),
  drop constraint zone_sets_method,
  add constraint zone_sets_method check (
       (anchor = 'critical_speed' and method in ('time_trials', 'training_bests', 'race', 'by_hand'))
    or (anchor = 'aet_hr' and method in ('lab', 'dfa_a1', 'hr_drift', 'maf', 'by_hand', 'max_hr'))
    or (anchor = 'lthr' and method in ('tt_30min', 'race_effort', 'watch_estimate', 'by_hand', 'max_hr'))
    or (anchor = 'critical_power' and method in ('cp_efforts', 'cp_bests', 'cp_floor', 'by_hand'))),
  add constraint zone_sets_zone_floor check (
    zone_floor is null or (anchor in ('aet_hr', 'lthr') and zone_floor >= 60 and zone_floor < value)),
  add constraint zone_sets_starts_on check (starts_on is null or (confirmed_at is not null and starts_on >= date '2000-01-01')),
  -- The engine measures; only a person gives a number.
  add constraint zone_sets_person_gave check (method not in ('by_hand', 'max_hr') or proposed_by <> 'engine');
comment on column public.zone_sets.starts_on is
  'The first day it counts for. Set with the confirmation, then fixed. NULL on rows confirmed before 20261229230000: the day of confirming.';
comment on column public.zone_sets.zone_floor is
  'Heart rate only: where the zone that ends at this threshold starts, when the athlete set it by hand. NULL: the usual share.';

create function public.zone_set_starts(p_user uuid, p_day date)
returns date language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_today date := (now() at time zone public.app_tz(p_user))::date;
begin
  if p_day > v_today then
    raise exception 'zones count from today or an earlier day (%)', p_day using errcode = '23514';
  end if;
  return coalesce(p_day, v_today);
end
$$;
revoke all on function public.zone_set_starts(uuid, date) from public, anon;
grant execute on function public.zone_set_starts(uuid, date) to authenticated, service_role;

-- The live body (20261209160000) with starts_on and zone_floor.
create or replace function public.guard_zone_set()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by <> 'athlete' and (new.confirmed_at is not null or new.dismissed_at is not null
                                         or new.superseded_at is not null) then
      raise exception 'a % proposal lands unconfirmed', new.proposed_by
        using errcode = '23514', hint = 'Only the athlete confirms a zone set, in the app.';
    end if;
    if new.confirmed_at is null and new.starts_on is not null then
      raise exception 'the day zones count from is the athlete''s to say, on confirming' using errcode = '23514';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'a zone set is written live or pending; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    -- #189: provenance is the server's record of how a coach or engine
    -- proposal was made. An athlete's own anchor has none to claim, and the
    -- engine is not a model: it has no prompt and no model id.
    if new.proposed_by = 'athlete'
       and num_nonnulls(new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id) > 0 then
      raise exception 'provenance is the server''s record of a coach or engine proposal; an athlete''s own anchor carries none'
        using errcode = '23514';
    end if;
    if new.proposed_by = 'engine' and num_nonnulls(new.prompt_version, new.model_id) > 0 then
      raise exception 'an engine proposal has no prompt and no model; it is not a model''s'
        using errcode = '23514';
    end if;
    if new.measured_on > (now() at time zone public.app_tz(new.user_id))::date then
      raise exception 'a zone set cannot be measured in the future (%)', new.measured_on
        using errcode = '23514';
    end if;
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed zone set'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
      new.starts_on := public.zone_set_starts(new.user_id, new.starts_on);
      -- The new anchor replaces the live one of its kind (and power source).
      -- One confirmation at a time per athlete: held to commit, and the
      -- update takes its snapshot after the lock, so it sees the first.
      perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
      update zone_sets o
         set superseded_at = now()
       where o.user_id = new.user_id and o.anchor = new.anchor
         and o.power_source is not distinct from new.power_source
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  -- UPDATE. What was proposed or recorded is fixed: a revision is a new row.
  -- #189: the provenance columns too.
  if (new.id, new.user_id, new.anchor, new.method, new.value, new.d_prime_m, new.w_prime_j,
      new.power_source, new.measured_on, new.inputs, new.note, new.proposed_by, new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id)
     is distinct from
     (old.id, old.user_id, old.anchor, old.method, old.value, old.d_prime_m, old.w_prime_j,
      old.power_source, old.measured_on, old.inputs, old.note, old.proposed_by, old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id) then
    raise exception 'a zone set is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  -- From which day it counts is said once, with the confirmation.
  if new.starts_on is distinct from old.starts_on
     and not (old.confirmed_at is null and old.dismissed_at is null and new.confirmed_at is not null) then
    raise exception 'the day a zone set counts from is fixed; write a new one to change it' using errcode = '23514';
  end if;
  -- A suggestion that names no start takes over the athlete's own, on being taken (answer_zone_proposal).
  if new.zone_floor is distinct from old.zone_floor
     and not (old.zone_floor is null and old.confirmed_at is null and old.dismissed_at is null and new.confirmed_at is not null) then
    raise exception 'a zone set is fixed once written; write a new one to revise it' using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded zone set is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws a zone set'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    -- Live: the only move is to withdraw it (superseded with no successor) or
    -- to be superseded by the athlete's next confirmation.
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed zone set stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
    end if;
    return new;
  end if;

  -- Pending proposal: confirmed or dismissed as written.
  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    new.confirmed_at := now();
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    new.starts_on := public.zone_set_starts(new.user_id, new.starts_on);
    perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
    update zone_sets o
       set superseded_at = now()
     where o.user_id = new.user_id and o.anchor = new.anchor
       and o.power_source is not distinct from new.power_source
       and o.id <> new.id
       and o.confirmed_at is not null and o.superseded_at is null;
  elsif new.dismissed_at is not null then
    new.dismissed_at := now();
    new.confirmed_by := null;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke all on function public.guard_zone_set() from public, anon, authenticated;

-- 2. VALUES AND EDGES ------------------------------------------------------------------
-- The live body (20261208161000) with by_hand and max_hr, and cp_floor exactly as 20261229020000
-- (running power) has it: this file runs after that one, so it must not take it away. Likewise the
-- words watch_estimate (20261229220000, the watch) and cp_floor in the constraint above.
create or replace function public.zone_set_resolve(p_anchor text, p_method text, p_input jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_cs jsonb := public.guardrail_catalogue() -> 'zones.critical_speed' -> 'params';
  v_short_min numeric := (v_cs -> 'short_min_s' ->> 'default')::numeric;
  v_short_max numeric := (v_cs -> 'short_max_s' ->> 'default')::numeric;
  v_long_min numeric := (v_cs -> 'long_min_s' ->> 'default')::numeric;
  v_long_max numeric := (v_cs -> 'long_max_s' ->> 'default')::numeric;
  v_rule text;
  v_fit jsonb;
  v_value numeric;
  v_d_prime numeric;
  v_w_prime numeric;
  v_list jsonb;
  v_n int;
  v_x numeric;
  v_floor numeric;
begin
  p_input := coalesce(p_input, '{}'::jsonb);
  v_rule := case p_anchor
    when 'critical_speed' then 'zones.critical_speed'
    when 'lthr' then 'zones.lthr'
    when 'critical_power' then 'zones.power'
    when 'aet_hr' then 'zones.aet_bands'
  end;
  if v_rule is null then
    raise exception 'anchor is critical_speed, aet_hr, lthr or critical_power' using errcode = '22023';
  end if;

  case p_anchor || '/' || coalesce(p_method, '')
    when 'critical_speed/time_trials' then
      v_list := p_input -> 'trials';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from time trials needs 2 or 3 trials.');
      end if;
      if not exists (select 1 from jsonb_array_elements(v_list) e
                      where (e ->> 'seconds')::numeric between v_short_min and v_short_max)
         or not exists (select 1 from jsonb_array_elements(v_list) e
                         where (e ->> 'seconds')::numeric between v_long_min and v_long_max) then
        return public.gr_verdict(v_rule, 'block',
          format('Time trials need one of %s-%s s and one of %s-%s s.', v_short_min, v_short_max, v_long_min, v_long_max));
      end if;
      v_fit := public.gr_cs_fit(v_list, v_short_min, v_long_max);
    when 'critical_speed/race' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from a race needs the race and a second effort (2 or 3 efforts).');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 3600);
    when 'critical_speed/training_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 900);
    when 'lthr/tt_30min' then
      v_fit := public.gr_lthr((p_input ->> 'tt_minutes')::numeric, (p_input ->> 'avg_hr_last_20')::numeric);
      if v_fit ->> 'outcome' = 'ok' then v_value := (v_fit ->> 'lthr')::numeric; end if;
    when 'lthr/race_effort' then
      v_list := p_input -> 'races';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'minutes')::numeric is null or (e ->> 'minutes')::numeric not between 30 and 60
                        or (e ->> 'avg_hr')::numeric is null or (e ->> 'avg_hr')::numeric not between 100 and 230) then
        return public.gr_verdict(v_rule, 'block', 'LTHR from racing needs races of 30-60 minutes with their average HR.');
      end if;
      select round((percentile_cont(0.5) within group (order by (e ->> 'avg_hr')::numeric))::numeric)
        into v_value from jsonb_array_elements(v_list) e;
    when 'aet_hr/lab' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A lab AeT (VT1 or LT1) needs its heart rate, 80-220 bpm.');
      end if;
    when 'aet_hr/dfa_a1' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A DFA-alpha1 AeT needs the heart rate where alpha1 crossed 0.75, 80-220 bpm.');
      end if;
    when 'aet_hr/hr_drift' then
      v_list := p_input -> 'runs';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'start_hr')::numeric is null or (e ->> 'start_hr')::numeric not between 80 and 220
                        or (e ->> 'drift')::numeric is null or (e ->> 'minutes')::numeric is null) then
        return public.gr_verdict(v_rule, 'block', 'A drift test needs each run''s starting HR, its Pa:Hr drift and its minutes.');
      end if;
      select max(round((e ->> 'start_hr')::numeric)) into v_value
        from jsonb_array_elements(v_list) e
       where (e ->> 'drift')::numeric < 5 and (e ->> 'minutes')::numeric >= 40;
      if v_value is null then
        return public.gr_verdict(v_rule, 'block',
          'No run of 40+ minutes drifted under 5%: the starting HR was above AeT. Repeat the test a few beats lower.');
      end if;
    when 'aet_hr/maf' then
      v_x := (p_input ->> 'age')::numeric;
      if v_x is null or v_x not between 14 and 90 then
        return public.gr_verdict(v_rule, 'block', 'MAF needs the athlete''s age (14-90).');
      end if;
      v_value := 180 - round(v_x);
    -- 20261229230000: the athlete's own number, and shares of a maximum heart
    -- rate (the Norwegian federation's scale: 72, 82, 87 and 92%). A guide, not a test.
    when 'aet_hr/by_hand', 'lthr/by_hand' then
      v_value := round((p_input ->> 'bpm')::numeric);
      v_floor := round((p_input ->> 'zone_floor')::numeric);
      if v_value is null or v_value not between 80 and 230 then
        return public.gr_verdict(v_rule, 'block', 'Give the heart rate, 80 to 230 bpm.');
      end if;
      if v_floor is not null and (v_floor >= v_value or v_floor < 60) then
        return public.gr_verdict(v_rule, 'block', 'A zone starts below where it ends, and not under 60 bpm.');
      end if;
    when 'aet_hr/max_hr', 'lthr/max_hr' then
      v_x := (p_input ->> 'max_bpm')::numeric;
      if v_x is null or v_x not between 120 and 230 then
        return public.gr_verdict(v_rule, 'block', 'Give the highest heart rate you have seen, 120 to 230 bpm.');
      end if;
      v_value := round(v_x * case p_anchor when 'aet_hr' then 0.82 else 0.92 end);
      v_floor := round(v_x * case p_anchor when 'aet_hr' then 0.72 else 0.87 end);
    when 'critical_speed/by_hand' then
      v_value := round((p_input ->> 'speed_mps')::numeric, 3);
      if v_value is null or v_value not between 1 and 8 then
        return public.gr_verdict(v_rule, 'block', 'Give a pace between 2:05 and 16:40 a kilometre.');
      end if;
    when 'critical_power/cp_floor' then
      -- What a firm but not all-out 12 to 15 minutes proves at the least: its watts less the share
      -- a modest reserve above CP (10 kJ) could have paid for.
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'watts')::numeric is null or (e ->> 'seconds')::numeric is null
                        or (e ->> 'seconds')::numeric not between 720 and 900) then
        return public.gr_verdict(v_rule, 'block', 'A lower bound of critical power needs the average watts of 12 to 15 minutes.');
      end if;
      select round(max((e ->> 'watts')::numeric - 10000 / (e ->> 'seconds')::numeric), 1) into v_value
        from jsonb_array_elements(v_list) e;
      if v_value not between 50 and 800 then
        return public.gr_verdict(v_rule, 'block', 'That is outside 50-800 W; check the efforts.');
      end if;
    when 'critical_power/by_hand' then
      v_value := round((p_input ->> 'watts')::numeric);
      if v_value is null or v_value not between 50 and 800 then
        return public.gr_verdict(v_rule, 'block', 'Give a power between 50 and 800 watts.');
      end if;
    when 'critical_power/cp_efforts' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power needs 2 or 3 efforts of 3-12 minutes from one power source.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    when 'critical_power/cp_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    else
      raise exception 'method % is not a method for %', p_method, p_anchor using errcode = '22023';
  end case;

  if v_fit is not null then
    if v_fit ->> 'outcome' <> 'ok' then
      return v_fit;
    end if;
    if p_anchor = 'critical_speed' then
      v_value := (v_fit ->> 'cs_m_per_s')::numeric;
      v_d_prime := (v_fit ->> 'd_prime_m')::numeric;
    elsif p_anchor = 'critical_power' then
      v_value := (v_fit ->> 'cp_watts')::numeric;
      v_w_prime := (v_fit ->> 'w_prime_j')::numeric;
    end if;
  end if;
  v_n := case when v_list is null then null else jsonb_array_length(v_list) end;

  return public.gr_verdict(v_rule, 'ok',
    format('%s from %s%s.', p_anchor, replace(p_method, '_', ' '),
           case when v_n is null then '' else format(' (%s)', v_n) end),
    jsonb_build_object(
      'anchor', p_anchor,
      'method', p_method,
      'value', v_value,
      'd_prime_m', v_d_prime,
      'w_prime_j', v_w_prime,
      'confidence', case p_method
        when 'time_trials' then 'high' when 'lab' then 'high' when 'tt_30min' then 'high' when 'cp_efforts' then 'high'
        when 'race' then 'low' when 'maf' then 'low' when 'cp_floor' then 'low' when 'by_hand' then 'low' when 'max_hr' then 'low'
        else 'medium' end,
      'inputs', p_input)
    || case when v_floor is null then '{}'::jsonb else jsonb_build_object('zone_floor', v_floor) end);
end
$$;

-- The live body (20261208161000) with the two hand-set starts. Dropped first: a
-- longer list of arguments would stand beside the old function.
drop function public.gr_hr_zones(numeric, numeric, numeric);
create or replace function public.gr_hr_zones(p_lthr numeric, p_aet numeric, p_z2_width_pct numeric,
                                              p_z2_low numeric default null, p_z4_low numeric default null)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_z2_low numeric;
  v_z3_high numeric;
  v_zones jsonb;
begin
  if p_aet is null and p_lthr > 0 and p_z4_low is not null then
    -- A hand-set start of zone 4 with no AeT: the rest are the LTHR fractions.
    return public.gr_verdict('zones.aet_bands', 'ok',
      'HR zones from LTHR fractions, zone 4 as set; the Z2/Z3 boundary is estimated (0.90 x LTHR) until an AeT is confirmed.',
      jsonb_build_object('basis', 'lthr_fractions', 'estimated', true, 'lthr', p_lthr, 'aet', null,
        'zones', jsonb_build_array(
          jsonb_build_object('zone', 1, 'low', 0, 'high', round(p_lthr * 0.85)),
          jsonb_build_object('zone', 2, 'low', round(p_lthr * 0.85), 'high', least(round(p_lthr * 0.90), round(p_z4_low) - 1)),
          jsonb_build_object('zone', 3, 'low', least(round(p_lthr * 0.90), round(p_z4_low) - 1), 'high', round(p_z4_low)),
          jsonb_build_object('zone', 4, 'low', round(p_z4_low), 'high', round(p_lthr)),
          jsonb_build_object('zone', 5, 'low', round(p_lthr), 'high', null))));
  end if;
  if p_aet is null then
    if p_lthr is null or p_lthr <= 0 then
      return public.gr_verdict('zones.aet_bands', 'block', 'No HR anchor: HR zones need an AeT or an LTHR.');
    end if;
    return public.gr_verdict('zones.aet_bands', 'ok',
      'HR zones from LTHR fractions; the Z2/Z3 boundary is estimated (0.90 x LTHR) until an AeT is confirmed.',
      jsonb_build_object('basis', 'lthr_fractions', 'estimated', true, 'lthr', p_lthr, 'aet', null,
                         'zones', public.gr_zones('hr', p_lthr) -> 'zones'));
  end if;
  if p_z2_width_pct is null or p_z2_width_pct <= 0 or p_z2_width_pct >= 50 then
    raise exception 'z2_width_pct must be between 0 and 50' using errcode = '22023';
  end if;
  v_z2_low := coalesce(round(p_z2_low), round(p_aet * (1 - p_z2_width_pct / 100)));
  if p_lthr is not null then
    v_z3_high := coalesce(round(p_z4_low), round(p_lthr * 0.95));
    if p_aet >= v_z3_high then
      return public.gr_verdict('zones.aet_bands', 'block',
        case when p_z4_low is null
          then format('AeT %s bpm is at or above 0.95 x LTHR (%s bpm); check both anchors.', round(p_aet), v_z3_high)
          else format('There is no zone 3 left: zone 2 ends at %s bpm, and zone 4 starts at %s bpm.', round(p_aet) - 1, v_z3_high) end);
    end if;
  end if;
  v_zones := jsonb_build_array(
    jsonb_build_object('zone', 1, 'low', 0, 'high', v_z2_low),
    jsonb_build_object('zone', 2, 'low', v_z2_low, 'high', round(p_aet)),
    jsonb_build_object('zone', 3, 'low', round(p_aet), 'high', v_z3_high));
  if p_lthr is not null then
    v_zones := v_zones
      || jsonb_build_array(jsonb_build_object('zone', 4, 'low', v_z3_high, 'high', round(p_lthr)),
                           jsonb_build_object('zone', 5, 'low', round(p_lthr), 'high', null));
  end if;
  return public.gr_verdict('zones.aet_bands', 'ok',
    case when p_lthr is null
         then 'Z1-Z2 from the measured AeT; no upper HR zones without an LTHR.'
         else 'Z2 ends at the measured AeT; Z3 runs to 0.95 x LTHR.' end,
    jsonb_build_object('basis', 'measured_aet', 'estimated', false, 'lthr', p_lthr, 'aet', round(p_aet),
                       'z2_width_pct', p_z2_width_pct, 'zones', v_zones));
end
$$;

revoke all on function public.gr_hr_zones(numeric, numeric, numeric, numeric, numeric) from public, anon;
grant execute on function public.gr_hr_zones(numeric, numeric, numeric, numeric, numeric) to authenticated, service_role;

create or replace view public.v_zone_sets with (security_invoker = true) as
with live as (
  select z.*,
         public.app_tz(z.user_id) as tz
    from zone_sets z
   where z.confirmed_at is not null and z.superseded_at is null
), dated as (
  select l.*, (now() at time zone l.tz)::date as today
    from live l
)
select d.id                                       as zone_set_id,
       d.user_id,
       d.anchor,
       d.method,
       d.confidence,
       d.value,
       d.d_prime_m,
       d.w_prime_j,
       d.power_source,
       (d.anchor <> 'critical_power'
        or (p.power_source is not null and d.power_source = p.power_source)) as in_use,
       d.measured_on,
       (d.today - d.measured_on)                  as age_days,
       g.longest_gap_days,
       ((d.today - d.measured_on) > 84 or g.longest_gap_days >= 14) as stale,
       case when (d.today - d.measured_on) > 84 then 'older_than_12_weeks'
            when g.longest_gap_days >= 14 then 'running_gap_since' end as stale_reason,
       d.inputs,
       d.note,
       d.proposed_by,
       d.confirmed_at,
       d.zone_floor,
       d.starts_on
  from dated d
  left join athlete_training_prefs p on p.user_id = d.user_id
  cross join lateral (
    select max(coalesce(n.next_on, d.today) - n.run_on)::int as longest_gap_days
      from (select r.run_on, lead(r.run_on) over (order by r.run_on) as next_on
              from (select d.measured_on as run_on
                    union
                    select (a.started_at at time zone d.tz)::date
                      from v_live_activities a
                     where a.user_id = d.user_id
                       and public.is_running_sport(a.sport)
                       and a.started_at >= d.measured_on::timestamp at time zone d.tz) r) n
  ) g;

create or replace view public.v_zone_set_proposals with (security_invoker = true) as
select z.id                as zone_set_id,
       z.user_id,
       z.anchor,
       z.method,
       z.confidence,
       z.value,
       z.d_prime_m,
       z.w_prime_j,
       z.power_source,
       z.measured_on,
       z.inputs,
       z.note,
       z.proposed_by,
       z.created_at        as proposed_at,
       c.id                as current_zone_set_id,
       c.value             as current_value,
       c.method            as current_method,
       c.measured_on       as current_measured_on,
       z.zone_floor
  from zone_sets z
  left join zone_sets c
    on c.user_id = z.user_id and c.anchor = z.anchor
   and c.power_source is not distinct from z.power_source
   and c.confirmed_at is not null and c.superseded_at is null
 where z.confirmed_at is null and z.dismissed_at is null;

create or replace function public.zone_set_zones(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_src text;
  v_aet numeric;
  v_lthr numeric;
  v_cs numeric;
  v_cp numeric;
  v_anchors jsonb;
  v_z2_low numeric;
  v_z4_low numeric;
begin
  perform public.guardrail_assert_caller(p_user);
  select p.power_source into v_src from athlete_training_prefs p where p.user_id = p_user;
  select coalesce(jsonb_agg(jsonb_build_object(
           'zone_set_id', z.zone_set_id, 'anchor', z.anchor, 'method', z.method, 'confidence', z.confidence,
           'value', z.value, 'd_prime_m', z.d_prime_m, 'w_prime_j', z.w_prime_j, 'power_source', z.power_source,
           'in_use', z.in_use, 'measured_on', z.measured_on, 'stale', z.stale, 'stale_reason', z.stale_reason)
           order by z.anchor, z.power_source), '[]'::jsonb),
         max(z.value) filter (where z.anchor = 'aet_hr'),
         max(z.value) filter (where z.anchor = 'lthr'),
         max(z.value) filter (where z.anchor = 'critical_speed'),
         max(z.value) filter (where z.anchor = 'critical_power' and z.in_use),
         max(z.zone_floor) filter (where z.anchor = 'aet_hr'),
         max(z.zone_floor) filter (where z.anchor = 'lthr')
    into v_anchors, v_aet, v_lthr, v_cs, v_cp, v_z2_low, v_z4_low
    from v_zone_sets z
   where z.user_id = p_user;
  return jsonb_build_object(
    'power_source', v_src,
    'anchors', v_anchors,
    'hr', case when v_aet is not null or v_lthr is not null
               then public.gr_hr_zones(v_lthr, v_aet, public.guardrail_param(p_user, 'zones.aet_bands', 'z2_width_pct'), v_z2_low, v_z4_low) end,
    'speed', case when v_cs is not null then public.gr_zones('speed', v_cs) end,
    'power', case when v_cp is not null then public.gr_zones('power', v_cp, array[v_src]) end,
    'noise', jsonb_build_object(
      'hr_bpm', public.guardrail_param(p_user, 'zones.change_threshold', 'hr_bpm'),
      'cs_pct', public.guardrail_param(p_user, 'zones.change_threshold', 'cs_pct')));
end
$$;

-- 3. THE ZONES OF A DAY ----------------------------------------------------------------
create function public.zone_set_from(p public.zone_sets)
returns date language sql stable set search_path = public, pg_temp
as $$ select coalesce(p.starts_on, (p.confirmed_at at time zone public.app_tz(p.user_id))::date) $$;

create function public.zone_set_on(p_user uuid, p_anchor text, p_source text, p_day date)
returns setof public.zone_sets language sql stable set search_path = public, pg_temp
as $$
  select z.*
    from (select y, public.zone_set_from(y) as from_day from public.zone_sets y
           where y.user_id = p_user and y.anchor = p_anchor and y.power_source is not distinct from p_source
             and y.confirmed_at is not null
           order by public.zone_set_from(y) <= p_day desc, case when public.zone_set_from(y) <= p_day then y.confirmed_at end desc nulls last,
                    -- Confirmed in one transaction: the one still live.
                    case when public.zone_set_from(y) <= p_day then y.superseded_at end desc nulls first,
                    public.zone_set_from(y), y.confirmed_at desc, y.superseded_at desc nulls first, y.id
           limit 1) f
   cross join lateral (select (f.y).*) z
   -- Withdrawn with nothing in its place (the guard stamps both alike): none since.
   where z.superseded_at is null or p_day < (z.superseded_at at time zone public.app_tz(p_user))::date
      or exists (select 1 from public.zone_sets n
                  where n.user_id = p_user and n.anchor = p_anchor and n.power_source is not distinct from p_source
                    and n.confirmed_at = z.superseded_at and n.id <> z.id)
$$;
comment on function public.zone_set_on(uuid, text, text, date) is
  'The confirmed zone set of one anchor (and power source) in force on a local day: of those that had started, the one '
  'confirmed last; before the first, the first. SECURITY INVOKER: RLS, and for the service role the user passed, is the boundary.';

create function public.zone_set_zones_on(p_user uuid, p_day date)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_src text;
  v_aet numeric;
  v_lthr numeric;
  v_cs numeric;
  v_cp numeric;
  v_anchors jsonb;
  v_z2_low numeric;
  v_z4_low numeric;
  v_width numeric;
  v_hr jsonb;
  v_drop text;
begin
  perform public.guardrail_assert_caller(p_user);
  select p.power_source into v_src from athlete_training_prefs p where p.user_id = p_user;
  select coalesce(jsonb_agg(jsonb_build_object(
           'zone_set_id', z.zone_set_id, 'anchor', z.anchor, 'method', z.method, 'confidence', z.confidence,
           'value', z.value, 'd_prime_m', z.d_prime_m, 'w_prime_j', z.w_prime_j, 'power_source', z.power_source,
           'in_use', z.in_use, 'measured_on', z.measured_on, 'zone_floor', z.zone_floor, 'note', z.note,
           'proposed_by', z.proposed_by, 'from', z.from_day)
           order by z.anchor, z.power_source), '[]'::jsonb),
         max(z.value) filter (where z.anchor = 'aet_hr'),
         max(z.value) filter (where z.anchor = 'lthr'),
         max(z.value) filter (where z.anchor = 'critical_speed'),
         max(z.value) filter (where z.anchor = 'critical_power' and z.in_use),
         max(z.zone_floor) filter (where z.anchor = 'aet_hr'),
         max(z.zone_floor) filter (where z.anchor = 'lthr')
    into v_anchors, v_aet, v_lthr, v_cs, v_cp, v_z2_low, v_z4_low
    from (select s.*, s.id as zone_set_id, public.zone_set_from(s) as from_day,
                 (s.anchor <> 'critical_power' or v_src is not null) as in_use
            from (values ('aet_hr', null), ('lthr', null), ('critical_speed', null), ('critical_power', v_src)) k(anchor, source)
           cross join lateral public.zone_set_on(p_user, k.anchor, k.source, p_day) s) z;
  v_width := public.guardrail_param(p_user, 'zones.aet_bands', 'z2_width_pct');
  if v_aet is not null or v_lthr is not null then
    v_hr := public.gr_hr_zones(v_lthr, v_aet, v_width, v_z2_low, v_z4_low);
  end if;
  if v_hr ->> 'outcome' <> 'ok' and v_aet is not null and v_lthr is not null then
    -- One that starts later only stands in for what was not known yet: where the two do not fit, it is left out.
    select x ->> 'anchor' into v_drop from jsonb_array_elements(v_anchors) x
     where x ->> 'anchor' in ('aet_hr', 'lthr') and (x ->> 'from')::date > p_day
     order by (x ->> 'from')::date desc, x ->> 'anchor' desc limit 1;
    if v_drop is not null then
      v_hr := case v_drop when 'lthr' then public.gr_hr_zones(null, v_aet, v_width, v_z2_low, null)
                          else public.gr_hr_zones(v_lthr, null, v_width, null, v_z4_low) end;
      select coalesce(jsonb_agg(x), '[]'::jsonb) into v_anchors from jsonb_array_elements(v_anchors) x where x ->> 'anchor' <> v_drop;
    end if;
  end if;
  return jsonb_build_object(
    'power_source', v_src,
    'anchors', v_anchors,
    'hr', v_hr,
    'speed', case when v_cs is not null then public.gr_zones('speed', v_cs) end,
    'power', case when v_cp is not null then public.gr_zones('power', v_cp, array[v_src]) end,
    'noise', jsonb_build_object(
      'hr_bpm', public.guardrail_param(p_user, 'zones.change_threshold', 'hr_bpm'),
      'cs_pct', public.guardrail_param(p_user, 'zones.change_threshold', 'cs_pct')));
end
$$;

comment on function public.zone_set_zones_on(uuid, date) is
  'zone_set_zones as they were on a local day (zone_set_on). Each anchor carries from, the first day it counts for. SECURITY INVOKER.';

-- [{from, is_first, hr, speed, power, changed: [zone_set_id], anchors}], oldest first.
create function public.zone_set_timeline(p_user uuid)
returns jsonb language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_day date;
  v_z jsonb;
  v_before text[] := '{}';
  v_now text[];
  v_out jsonb := '[]';
begin
  perform public.guardrail_assert_caller(p_user);
  for v_day in
    select distinct d from (
      select public.zone_set_from(z) as d from zone_sets z where z.user_id = p_user and z.confirmed_at is not null
      union all
      select (z.superseded_at at time zone public.app_tz(p_user))::date from zone_sets z where z.user_id = p_user and z.superseded_at is not null) x
    order by d
  loop
    v_z := public.zone_set_zones_on(p_user, v_day);
    -- One that starts later is only standing in for what is not known yet.
    select coalesce(array_agg(x ->> 'zone_set_id' order by x ->> 'anchor'), '{}') into v_now
      from jsonb_array_elements(v_z -> 'anchors') x where (x ->> 'from')::date <= v_day;
    if v_now is distinct from v_before then
      v_out := v_out || jsonb_build_array(jsonb_build_object('from', v_day, 'is_first', v_out = '[]'::jsonb,
        'hr', v_z -> 'hr', 'speed', v_z -> 'speed', 'power', v_z -> 'power',
        'anchors', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements(v_z -> 'anchors') x where (x ->> 'from')::date <= v_day),
        'changed', (select coalesce(jsonb_agg(i), '[]'::jsonb) from unnest(v_now) i where i <> all (v_before))));
      v_before := v_now;
    end if;
  end loop;
  return v_out;
end
$$;
comment on function public.zone_set_timeline(uuid) is
  'Every change of the athlete''s confirmed zones, oldest first: the day it counts from, the zones from then on, and which zone sets '
  'are new. SECURITY INVOKER; the signed-in athlete, or the service role for the user it passes.';

-- 4. THE ATHLETE'S EDIT ----------------------------------------------------------------
-- p_sets: [{id, anchor, method: by_hand | max_hr | from_runs, input, power_source?, note?}]; from_runs
-- (lthr) names no number: it takes what threshold_from_runs says, with the runs it rests on. ids made on the
-- device, so a retry writes nothing twice. A new revision of each; nothing is overwritten.

-- OUR threshold heart rate, worked out from the athlete's own recordings, and the one place that says it:
-- races of 30 to 60 minutes by their average heart rate, or a 30-minute trial by its last 20 minutes.
-- The heart rate is what the strap or the watch measured. No threshold, zone, training effect or VO2 max
-- of the watch's maker is read. Nothing when no such run is known: easy runs cannot say.
create function public.threshold_from_runs(p_user uuid)
returns table (value numeric, method text, measured_on date, runs int, inputs jsonb)
language sql stable set search_path = public, pg_temp
as $$
  select x.value, x.method, x.measured_on, x.runs, x.inputs
    from (select 1 as rank, a.value, a.method, a.measured_on, a.supporting_runs as runs, a.inputs
            from public.v_anchor_candidates a where a.user_id = p_user and a.anchor = 'lthr'
          union all
          -- Older than the eight weeks the candidates are read from, or told by the athlete: what was made of it then.
          select 2, z.value, z.method, z.measured_on, 1, z.inputs
            from public.zone_sets z
           where z.user_id = p_user and z.anchor = 'lthr' and z.confirmed_at is not null and z.method in ('race_effort', 'tt_30min')) x
   order by x.measured_on desc, x.rank limit 1
$$;
comment on function public.threshold_from_runs(uuid) is
  'The threshold heart rate worked out from the athlete''s own races and trials (v_anchor_candidates, else the newest confirmed one), '
  'independent of any watch maker''s estimate. No row when no such run is known. SECURITY INVOKER.';

-- Ours beside the watch's, for the athlete's own screen. The watch's figure is a third party's
-- (data_origin_policy): no tool reads this function.
create function public.threshold_opinions(p_user uuid)
returns jsonb language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_noise numeric;
  v_ours record;
  v_watch record;
  v_live uuid;
begin
  perform public.guardrail_assert_caller(p_user);
  v_noise := public.guardrail_param(p_user, 'zones.change_threshold', 'hr_bpm');
  select * into v_ours from public.threshold_from_runs(p_user);
  select z.* into v_watch from zone_sets z
   where z.user_id = p_user and z.anchor = 'lthr' and z.method = 'watch_estimate' order by z.created_at desc, z.id limit 1;
  select z.zone_set_id into v_live from v_zone_sets z where z.user_id = p_user and z.anchor = 'lthr' limit 1;
  return jsonb_build_object(
    'ours', case when v_ours.value is not null then jsonb_build_object('value', v_ours.value, 'method', v_ours.method, 'measured_on', v_ours.measured_on,
      'in_use', exists (select 1 from zone_sets z where z.id = v_live and z.method in ('race_effort', 'tt_30min') and z.value = v_ours.value)) end,
    'watch', case when v_watch.id is not null then jsonb_build_object('value', v_watch.value, 'measured_on', v_watch.measured_on, 'zone_set_id', v_watch.id,
      'in_use', v_watch.id is not distinct from v_live, 'waiting', v_watch.confirmed_at is null and v_watch.dismissed_at is null) end,
    'agree', case when v_ours.value is not null and v_watch.id is not null then abs(v_ours.value - v_watch.value) <= v_noise end);
end
$$;
comment on function public.threshold_opinions(uuid) is
  'The threshold heart rate two ways: ours (threshold_from_runs) and the watch''s newest (watch_estimate), whether they agree within '
  'zones.change_threshold, and which is in use. For the athlete''s own screen; no tool reads it. SECURITY INVOKER.';

-- Where the athlete had set the zone below this threshold to start, for a new value that says nothing of
-- it; NULL when it was a share. Refused, not dropped, when the two cannot go together.
create function public.zone_floor_kept(p_user uuid, p_anchor text, p_value numeric)
returns numeric language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_floor numeric;
begin
  select z.zone_floor into v_floor from zone_sets z
   where z.user_id = p_user and z.anchor = p_anchor and p_anchor in ('aet_hr', 'lthr') and z.method <> 'max_hr'
     and z.confirmed_at is not null and z.superseded_at is null;
  if v_floor >= round(p_value) then
    raise exception '%', case p_anchor
      when 'lthr' then format('You set zone 4 to start at %s bpm, and it has to start below a threshold heart rate of %s bpm. '
                              'First set the end of zone 3 to %s bpm or lower.', v_floor, round(p_value), round(p_value) - 2)
      else format('You set zone 2 to start at %s bpm, and it would end at %s bpm. First set the end of zone 1 to %s bpm or lower.',
                  v_floor, round(p_value) - 1, round(p_value) - 2) end
      using errcode = '23514';
  end if;
  return v_floor;
end
$$;

-- Zones never vanish by an edit or an answer: on each day from p_from on they hold, or the change is
-- refused with what to change. An end is said as the last beat in the zone, as the app shows it.
create function public.zone_sets_check(p_user uuid, p_from date)
returns void language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_today date := (now() at time zone public.app_tz(p_user))::date;
  v_day date;
  v_z jsonb;
  v_aet numeric;
  v_lthr numeric;
  v_floor numeric;
  v_z4 numeric;
  v_why text;
begin
  for v_day in
    select d from (select p_from as d union select v_today
                   union select public.zone_set_from(z) from zone_sets z
                          where z.user_id = p_user and z.anchor in ('aet_hr', 'lthr') and z.confirmed_at is not null) x
     where d between p_from and v_today order by d desc
  loop
    v_z := public.zone_set_zones_on(p_user, v_day);
    continue when v_z -> 'hr' ->> 'outcome' is null;
    select round(max((x ->> 'value')::numeric) filter (where x ->> 'anchor' = 'aet_hr')),
           round(max((x ->> 'value')::numeric) filter (where x ->> 'anchor' = 'lthr')),
           max((x ->> 'zone_floor')::numeric) filter (where x ->> 'anchor' = 'lthr')
      into v_aet, v_lthr, v_floor from jsonb_array_elements(v_z -> 'anchors') x;
    v_z4 := coalesce(v_floor, round(v_lthr * 0.95));
    v_why := null;
    if v_z -> 'hr' ->> 'outcome' <> 'ok' then
      v_why := case
        when v_aet is null or v_lthr is null then v_z -> 'hr' ->> 'reason'
        when v_floor is not null then
          format('Zone 2 ends at %s bpm, and you set zone 4 to start at %s bpm, so nothing is left for zone 3. Change one first: '
                 'zone 2 has to end at %s bpm or lower, or zone 3 at %s bpm or higher.', v_aet - 1, v_z4, v_z4 - 2, v_aet)
        else
          format('Zone 2 ends at %s bpm. With a threshold heart rate of %s bpm, zone 4 starts at %s bpm, so nothing is left for zone 3. '
                 'Change one first: zone 2 has to end at %s bpm or lower, or the threshold heart rate has to be %s bpm or higher.',
                 v_aet - 1, v_lthr, v_z4, v_z4 - 2, ceil((v_aet + 0.5) / 0.95)) end;
    elsif exists (select 1 from jsonb_array_elements(v_z -> 'hr' -> 'zones') b where (b ->> 'high')::numeric <= (b ->> 'low')::numeric) then
      v_why := format('You set zone 4 to start at %s bpm. With a threshold heart rate of %s bpm zone 2 starts at %s bpm, so nothing is left for '
                      'zones 2 and 3. First set the end of zone 3 to %s bpm or higher.', v_z4, v_lthr, round(v_lthr * 0.85), round(v_lthr * 0.85) + 1);
    end if;
    if v_why is not null then
      raise exception '%', case when v_day < v_today then format('For runs from %s: %s Or choose a later day.', to_char(v_day, 'FMDD Mon YYYY'), v_why) else v_why end
        using errcode = '23514';
    end if;
  end loop;
end
$$;
comment on function public.zone_sets_check(uuid, date) is
  'Refuses (23514, in words for the athlete) when the heart-rate zones do not hold on some day from p_from to today. Called by '
  'set_zone_sets and answer_zone_proposal, under their lock and after their writes. SECURITY INVOKER.';

create function public.set_zone_sets(p_sets jsonb, p_starts_on date default null)
returns jsonb language plpgsql set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_from date;
  v jsonb;
  v_r jsonb;
  v_method text;
  v_input jsonb;
  v_on date;
begin
  if v_user is null then
    raise exception 'only the athlete sets their zones' using errcode = '42501';
  end if;
  if jsonb_typeof(p_sets) is distinct from 'array' or jsonb_array_length(p_sets) not between 1 and 4 then
    raise exception 'give one to four thresholds' using errcode = '22023';
  end if;
  v_from := public.zone_set_starts(v_user, p_starts_on);
  perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || v_user::text, 0));
  for v in select value from jsonb_array_elements(p_sets) loop
    if coalesce(v ->> 'method', '') not in ('by_hand', 'max_hr', 'from_runs') then
      raise exception 'an edit is by_hand, max_hr or from_runs' using errcode = '22023';
    end if;
    -- Sent before. (The guard supersedes before a conflict could be seen.)
    continue when exists (select 1 from zone_sets z where z.id = (v ->> 'id')::uuid);
    v_method := v ->> 'method';
    v_input := v -> 'input';
    v_on := v_from;
    if v_method = 'from_runs' then
      -- The server's own reading; whatever number came with it is not looked at.
      select t.method, t.inputs, t.measured_on into v_method, v_input, v_on from public.threshold_from_runs(v_user) t where v ->> 'anchor' = 'lthr';
      if v_method is null then
        raise exception 'Your runs do not give this threshold yet.' using errcode = '23514';
      end if;
    end if;
    v_r := public.zone_set_resolve(v ->> 'anchor', v_method, v_input);
    if v_r ->> 'outcome' <> 'ok' then
      raise exception '%', v_r ->> 'reason' using errcode = '23514';
    end if;
    insert into zone_sets (id, user_id, anchor, method, value, zone_floor, power_source, measured_on, starts_on, inputs, note, proposed_by, confirmed_at)
    values ((v ->> 'id')::uuid, v_user, v ->> 'anchor', v_method, (v_r ->> 'value')::numeric,
            case when v ->> 'method' = 'from_runs' then public.zone_floor_kept(v_user, v ->> 'anchor', (v_r ->> 'value')::numeric) else (v_r ->> 'zone_floor')::numeric end,
            v ->> 'power_source', v_on, v_from, v_input, nullif(btrim(v ->> 'note'), ''), 'athlete', now());
    if v ->> 'method' = 'from_runs' then
      -- Their own is the answer to the watch's: it no longer waits.
      update zone_sets z set dismissed_at = now()
       where z.user_id = v_user and z.anchor = 'lthr' and z.method = 'watch_estimate' and z.confirmed_at is null and z.dismissed_at is null;
    end if;
  end loop;
  if exists (select 1 from jsonb_array_elements(p_sets) x where x ->> 'anchor' in ('aet_hr', 'lthr')) then
    perform public.zone_sets_check(v_user, v_from);
  end if;
  return public.zone_set_zones(v_user);
end
$$;

-- The athlete's answer to a suggestion, from today: taken by the same lock and check as an edit, or left.
-- The same answer sent again is done already. RLS and guard_zone_set decide whose it is.
create function public.answer_zone_proposal(p_id uuid, p_takes boolean)
returns void language plpgsql set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v zone_sets;
begin
  if v_user is null then
    raise exception 'only the athlete answers a zone proposal' using errcode = '42501';
  end if;
  if p_id is null or p_takes is null then
    raise exception 'give the proposal and the answer' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || v_user::text, 0));
  select * into v from zone_sets z where z.id = p_id and z.user_id = v_user;
  if v.id is null or v.proposed_by = 'athlete' or v.superseded_at is not null
     or (p_takes and v.dismissed_at is not null) or (not p_takes and v.confirmed_at is not null) then
    raise exception 'This proposal was already answered, or taken back.' using errcode = '23514';
  end if;
  if v.confirmed_at is not null or v.dismissed_at is not null then
    return;
  end if;
  if not p_takes then
    update zone_sets set dismissed_at = now() where id = p_id;
    return;
  end if;
  update zone_sets set confirmed_at = now(), zone_floor = coalesce(v.zone_floor, public.zone_floor_kept(v_user, v.anchor, v.value)) where id = p_id;
  if v.anchor in ('aet_hr', 'lthr') then
    perform public.zone_sets_check(v_user, (now() at time zone public.app_tz(v_user))::date);
  end if;
end
$$;
comment on function public.answer_zone_proposal(uuid, boolean) is
  'The athlete takes a waiting zone proposal (it counts from today) or leaves it. Refused in words when it would leave no heart-rate zones; '
  'a start of a zone they set by hand is kept. Idempotent. SECURITY INVOKER; authenticated only, so no tool can answer.';
comment on function public.set_zone_sets(jsonb, date) is
  'The athlete''s own edit of their zones: each threshold a new confirmed zone_sets row from a chosen day, all or none, idempotent by '
  'the ids given. Values through zone_set_resolve. SECURITY INVOKER; authenticated only, so no tool can set zones.';

-- 5. TIME IN ZONE BY THE ZONES OF THE DAY ----------------------------------------------
-- The live body (20261222300000), asked for the run's day, or for today's with p_now.
drop function public.activity_hr_zone_time(uuid);
create or replace function public.activity_hr_zone_time(p_activity uuid, p_now boolean default false)
returns table (
  activity_id        uuid,
  outcome            text,
  total_s            int,
  uncovered_s        int,
  zones              jsonb,    -- [{zone, low, high, seconds}], high NULL: no upper bound
  boundary_estimated boolean,  -- the Z2/Z3 boundary is 0.90 x LTHR, not an AeT
  aet_bpm            int,
  aet_method         text,
  aet_measured_on    date,
  lthr_bpm           int,
  lthr_method        text,
  lthr_measured_on   date,
  blocked_reason     text,
  zones_of           text,     -- day: those of the run's day; now: today's
  zones_from         date,     -- the first day those zones count from
  zones_differ       boolean   -- the other choice has other edges
)
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  with act as materialized (
    select a.id, a.user_id, a.elapsed_s,
           (a.started_at at time zone public.app_tz(a.user_id))::date as run_on,
           (now() at time zone public.app_tz(a.user_id))::date as today
      from v_live_activities a
     where a.id = p_activity
  ), anchors as materialized (
    select x.j, coalesce(x.j -> 'hr' -> 'zones', 'null') is distinct from coalesce(x.other -> 'hr' -> 'zones', 'null') as differ
      from (select public.zone_set_zones_on(act.user_id, case when p_now then act.today else act.run_on end) as j,
                   public.zone_set_zones_on(act.user_id, case when p_now then act.run_on else act.today end) as other
              from act offset 0) x
  ), stream as materialized (
    select st.samples as t, st.samples[2:] || act.elapsed_s::float8 as t_next, sh.samples as h,
           greatest(15, st.stride_s) as max_gap  -- greatest() skips a NULL stride
      from act
      join activity_streams st
        on st.activity_id = act.id and st.user_id = act.user_id and st.channel = 'time'
      left join activity_streams sh
        on sh.activity_id = act.id and sh.user_id = act.user_id and sh.channel = 'heart_rate'
  ), covered as materialized (
    -- Rounded as stride_s and the sync's times are, so float noise is no gap.
    select x.h, round((x.t_next - x.t)::numeric, 2) as dt
      from stream s
     cross join lateral unnest(s.t, s.t_next, s.h) as x(t, t_next, h)
     where x.t_next > x.t
       and round((x.t_next - x.t)::numeric, 2) <= s.max_gap
       and x.h between 30 and 250
  ), totals as (
    select greatest(act.elapsed_s, (select max(v) from stream s, unnest(s.t) as v)) as total,
           coalesce((select sum(c.dt) from covered c), 0) as covered
      from act
  ), placed as (
    select b.zone, b.low, b.high, coalesce(round(sum(c.dt)), 0)::int as seconds
      from anchors an
     cross join lateral jsonb_to_recordset(an.j -> 'hr' -> 'zones') as b(zone int, low numeric, high numeric)
      left join covered c on c.h >= b.low and (b.high is null or c.h < b.high)
     group by b.zone, b.low, b.high
  ), read as (
    select case when t.covered = 0 then 'no_heart_rate'
                when an.j -> 'hr' ->> 'outcome' is null then 'no_anchor'
                when an.j -> 'hr' ->> 'outcome' <> 'ok' then 'blocked'
                else 'ok' end as outcome,
           t.total, t.covered, an.j, an.differ
      from totals t cross join anchors an
  )
  select act.id,
         r.outcome,
         round(r.total)::int,
         greatest(round(r.total::numeric - r.covered), 0)::int,
         case when r.outcome = 'ok'
              then (select jsonb_agg(jsonb_build_object('zone', p.zone, 'low', p.low, 'high', p.high, 'seconds', p.seconds)
                                     order by p.zone) from placed p)
              else '[]'::jsonb end,
         case when r.outcome = 'ok' then (r.j -> 'hr' ->> 'estimated')::boolean end,
         round(aet.value)::int, aet.method, aet.measured_on,
         round(lthr.value)::int, lthr.method, lthr.measured_on,
         case when r.outcome = 'blocked' then r.j -> 'hr' ->> 'reason' end,
         case when p_now then 'now' else 'day' end,
         (select max((x ->> 'from')::date) from jsonb_array_elements(r.j -> 'anchors') x where x ->> 'anchor' in ('aet_hr', 'lthr')),
         r.differ
    from act
   cross join read r
    left join lateral jsonb_to_recordset(r.j -> 'anchors') as aet(anchor text, value numeric, method text, measured_on date)
      on aet.anchor = 'aet_hr'
    left join lateral jsonb_to_recordset(r.j -> 'anchors') as lthr(anchor text, value numeric, method text, measured_on date)
      on lthr.anchor = 'lthr';
$$;

comment on function public.activity_hr_zone_time(uuid, boolean) is
  'Seconds per HR zone for one counted activity, by the zones of its own day (p_now: today''s), '
  'with the zone bounds, the AeT and LTHR they rest on, and uncovered_s: no usable heart rate, or '
  'a gap over 15 s (over the stride, when that is longer). outcome ok | no_heart_rate | no_anchor | blocked; zones '
  'is empty unless ok. SECURITY INVOKER. The service role must pass a run of the owner it acts for.';

-- The live body (20261209020000) with each anchor as it was on the run's day, and again as it is now.
create view public.v_run_domain_time_zones with (security_invoker = true) as
SELECT r.user_id,
    r.id AS activity_id,
    r.started_at,
    r.sport,
    COALESCE(r.moving_s, r.elapsed_s) AS moving_s,
    COALESCE(s.samples, 0::bigint)::integer AS samples,
    COALESCE(round(s.moderate_s), 0::double precision)::integer AS moderate_s,
    COALESCE(round(s.heavy_s), 0::double precision)::integer AS heavy_s,
    COALESCE(round(s.severe_s), 0::double precision)::integer AS severe_s,
        CASE
            WHEN COALESCE(s.samples, 0::bigint) = 0 THEN COALESCE(r.moving_s, r.elapsed_s)::double precision
            ELSE COALESCE(round(s.not_evaluable_s), 0::double precision)
        END::integer AS not_evaluable_s,
    b.lower_basis,
    b.aet_bpm,
    b.aet_zone_set_id,
    b.upper_basis,
    b.upper_anchor,
    b.upper_zone_set_id,
        CASE
            WHEN b.upper_basis = 'power'::text THEN b.power_source
            ELSE NULL::text
        END AS power_source,
    COALESCE(m.model_eligible, false) AS model_eligible,
    k.zones_of
   FROM v_live_activities r
     CROSS JOIN (VALUES ('day'::text), ('now'::text)) k(zones_of)
     -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
     LEFT JOIN LATERAL ( SELECT me.model_eligible
           FROM v_activity_model_eligibility me
          WHERE me.activity_id = r.id AND me.user_id = r.user_id
         OFFSET 0) m ON true
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN aet.value IS NOT NULL THEN aet.value
                    WHEN lthr.value IS NOT NULL THEN round(0.90 * lthr.value)
                    ELSE NULL::numeric
                END AS aet_bpm,
                CASE
                    WHEN aet.value IS NOT NULL THEN 'aet_hr'::text
                    WHEN lthr.value IS NOT NULL THEN 'lthr_default'::text
                    ELSE NULL::text
                END AS lower_basis,
            COALESCE(aet.id, lthr.id) AS aet_zone_set_id,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN 'power'::text
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN 'speed'::text
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN 'hr_proxy'::text
                    ELSE NULL::text
                END AS upper_basis,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN cp.value
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN cs.value
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN lthr.value
                    ELSE NULL::numeric
                END AS upper_anchor,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN cp.id
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN cs.id
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN lthr.id
                    ELSE NULL::uuid
                END AS upper_zone_set_id,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN 'power'::text
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN 'speed'::text
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN 'heart_rate'::text
                    ELSE NULL::text
                END AS upper_channel,
            NOT (cp.value IS NOT NULL AND pw.activity_id IS NOT NULL) AND NOT (cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL) AS upper_hr,
            pref.power_source
           FROM ( SELECT ((CASE WHEN k.zones_of = 'now' THEN now() ELSE r.started_at END) AT TIME ZONE app_tz(r.user_id))::date AS on_day) one
             LEFT JOIN athlete_training_prefs pref ON pref.user_id = r.user_id
             LEFT JOIN LATERAL zone_set_on(r.user_id, 'aet_hr', NULL, one.on_day) aet ON true
             LEFT JOIN LATERAL zone_set_on(r.user_id, 'lthr', NULL, one.on_day) lthr ON true
             LEFT JOIN LATERAL zone_set_on(r.user_id, 'critical_speed', NULL, one.on_day) cs ON true
             LEFT JOIN LATERAL zone_set_on(r.user_id, 'critical_power', pref.power_source, one.on_day) cp ON true
             LEFT JOIN activity_streams pw ON pw.activity_id = r.id AND pw.user_id = r.user_id AND pw.channel = 'power'::text AND pw.power_source = pref.power_source
             LEFT JOIN activity_streams spd ON spd.activity_id = r.id AND spd.user_id = r.user_id AND spd.channel = 'speed'::text
             LEFT JOIN activity_streams hr ON hr.activity_id = r.id AND hr.user_id = r.user_id AND hr.channel = 'heart_rate'::text
         OFFSET 0) b
     LEFT JOIN LATERAL ( SELECT count(*) AS samples,
            sum(x.dt) FILTER (WHERE NOT x.severe AND x.lower_ok AND x.h < b.aet_bpm::double precision) AS moderate_s,
            sum(x.dt) FILTER (WHERE NOT x.severe AND x.upper_ok AND x.lower_ok AND x.h >= b.aet_bpm::double precision) AS heavy_s,
            sum(x.dt) FILTER (WHERE x.severe) AS severe_s,
            sum(x.dt) FILTER (WHERE NOT x.severe AND NOT (x.lower_ok AND x.h < b.aet_bpm::double precision) AND NOT (x.upper_ok AND x.lower_ok)) AS not_evaluable_s
           FROM ( SELECT v.t_next - v.t AS dt,
                    v.h,
                    COALESCE(v.h >= 30::double precision AND v.h <= 250::double precision, false) AND b.aet_bpm IS NOT NULL AS lower_ok,
                    COALESCE(v.u IS NOT NULL AND (NOT b.upper_hr OR v.u >= 30::double precision AND v.u <= 250::double precision), false) AND b.upper_basis IS NOT NULL AS upper_ok,
                    COALESCE(v.u IS NOT NULL AND (NOT b.upper_hr OR v.u >= 30::double precision AND v.u <= 250::double precision) AND v.u >= b.upper_anchor::double precision, false) AS severe
                   FROM activity_streams st
                     LEFT JOIN activity_streams sh ON sh.activity_id = st.activity_id AND sh.user_id = st.user_id AND sh.channel = 'heart_rate'::text
                     LEFT JOIN activity_streams su ON su.activity_id = st.activity_id AND su.user_id = st.user_id AND su.channel = b.upper_channel AND (b.upper_basis <> 'power'::text OR su.power_source = b.power_source)
                     CROSS JOIN LATERAL UNNEST(st.samples, st.samples[2:], sh.samples, su.samples) v(t, t_next, h, u)
                  WHERE st.activity_id = r.id AND st.user_id = r.user_id AND st.channel = 'time'::text AND (v.t_next - v.t) > 0::double precision AND (v.t_next - v.t) <= 15::double precision) x) s ON true
  WHERE is_running_sport(r.sport) AND r.started_at >= (now() - '56 days'::interval);
comment on view public.v_run_domain_time_zones is
  'v_run_domain_time twice for each run: zones_of day (the anchors in force on the run''s day) and now (today''s, to compare '
  'runs on both sides of a change). Always filter on zones_of. An endurance view (EB-19 allowlist).';

create or replace view public.v_run_domain_time with (security_invoker = true) as
select user_id, activity_id, started_at, sport, moving_s, samples, moderate_s, heavy_s, severe_s, not_evaluable_s,
       lower_basis, aet_bpm, aet_zone_set_id, upper_basis, upper_anchor, upper_zone_set_id, power_source, model_eligible
  from public.v_run_domain_time_zones
 where zones_of = 'day';
comment on view public.v_run_domain_time is
  'TP-6 (spec 4.1): per counted run of the last 56 days, seconds in the moderate (below AeT), heavy '
  '(AeT to CS) and severe (above CS) domains, and not_evaluable_s, with each boundary''s basis: '
  'lower aet_hr | lthr_default (0.90 x LTHR) | NULL; upper power (designated source vs CP) | speed '
  '(road, track, treadmill vs CS) | hr_proxy (vs LTHR) | NULL. The anchors in force on the run''s day (zone_set_on). Never folded into '
  'moderate. model_eligible per effort. An endurance view (EB-19 allowlist).';

-- 6. GRANTS, SYNC ----------------------------------------------------------------------
revoke all on function public.zone_set_from(public.zone_sets), public.zone_set_on(uuid, text, text, date),
  public.zone_set_zones_on(uuid, date), public.zone_set_timeline(uuid), public.set_zone_sets(jsonb, date),
  public.zone_floor_kept(uuid, text, numeric), public.zone_sets_check(uuid, date), public.answer_zone_proposal(uuid, boolean),
  public.activity_hr_zone_time(uuid, boolean) from public, anon, authenticated, service_role;
grant execute on function public.zone_set_from(public.zone_sets), public.zone_set_on(uuid, text, text, date),
  public.zone_set_zones_on(uuid, date), public.zone_set_timeline(uuid), public.activity_hr_zone_time(uuid, boolean) to authenticated, service_role;
revoke all on function public.threshold_from_runs(uuid), public.threshold_opinions(uuid) from public, anon, authenticated, service_role;
grant execute on function public.threshold_from_runs(uuid) to authenticated, service_role;
grant execute on function public.set_zone_sets(jsonb, date), public.answer_zone_proposal(uuid, boolean), public.threshold_opinions(uuid),
  public.zone_floor_kept(uuid, text, numeric), public.zone_sets_check(uuid, date) to authenticated;
revoke all on public.v_run_domain_time_zones from public, anon, authenticated, service_role;
grant select on public.v_run_domain_time_zones to authenticated, service_role;

select sync.stream_changed('my_endurance', false,
  'zones over time: zone_sets gains nullable starts_on and zone_floor with no default');
