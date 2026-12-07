-- Guardrails engine, part 1: the rule catalogue (ST-97). Branch:
-- feat/guardrails-engine. Spec: docs/superpowers/specs/2026-12-06-adaptive-
-- training-design.md section 7 (guardrails, precedence) and section 17.
--
-- Every guardrail is deterministic code outside the model. This file is the
-- list of them: for each rule its evidence TAG, its PRECEDENCE (spec section 7,
-- highest first), its source, and its numeric parameters with defaults and the
-- bounds an athlete override may move them within.
--
--   STRONG / MODERATE  fixed. Nobody overrides them through this table: not
--                      the model (it never could, 20261207030200), and not the
--                      athlete either, because the override log is only for
--                      CONVENTION rows (spec section 7).
--   CONVENTION         a visible default the athlete may override in the app.
--                      The override is logged (guardrail_overrides) and can
--                      only move a parameter inside its declared bounds, so
--                      "override the quality cap to 9 a week" is refused.
--
-- Precedence (spec section 7): 1 red flags, illness, reported pain; 2 spike
-- cap; 3 race and test protection; 4 the block lead's key sessions;
-- 5 concurrent-training separation; 6 volume and intensity defaults.
--
-- The catalogue is data in one immutable function, like exit_gate_catalogue()
-- (20261207030000): the override trigger, the rule functions, validate-db and
-- the shared vectors (vectors/server/guardrails.json) all read this one list.
-- Changing a tag, a default or a bound is a migration and a decision entry.

create or replace function public.guardrail_catalogue()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select $json${
    "red_flag.bone_stress": {"tag": "STRONG", "precedence": 1, "domain": "running",
      "summary": "Bone-stress red flags (focal bone tenderness, night or rest pain, pain hopping or walking): stop running and refer.",
      "source": "Hoenig 2025 (refer: STRONG consensus; the flag list is CONVENTION)", "params": {}},
    "pain.tendon": {"tag": "MODERATE", "precedence": 1, "domain": "running",
      "summary": "Tendon episode: running allowed at pain <= 5/10 if it settles by the next morning and is not rising week to week.",
      "source": "Silbernagel 2007", "params": {"max_nrs": {"default": 5}}},
    "pain.other": {"tag": "CONVENTION", "precedence": 1, "domain": "running",
      "summary": "Non-tendon or unknown episode: running allowed at pain <= 3/10 (2-3/10); any bone-stress sign stops running.",
      "source": "Hoenig 2025 (convention)", "params": {"max_nrs": {"default": 3, "min": 0, "max": 3}}},
    "pain.lifting": {"tag": "MODERATE", "precedence": 1, "domain": "strength",
      "summary": "Pain in lifting <= 5/10 that settles within 24 h: continue. Next-morning pain worse: reduce load or range, or substitute. Return ramp from 50-70% of the previous working load.",
      "source": "Silbernagel 2007; Smith 2017", "params": {"max_nrs": {"default": 5}}},
    "illness.fever": {"tag": "CONVENTION", "precedence": 1, "domain": "both",
      "summary": "Fever or chest symptoms: no training. Return gradually: one easy day per day of fever.",
      "source": "IOC 2022 (thin)", "params": {"easy_days_per_fever_day": {"default": 1, "min": 1, "max": 3}}},
    "illness.resting_hr": {"tag": "CONVENTION", "precedence": 1, "domain": "both",
      "summary": "Resting HR more than 10 bpm above the athlete's baseline is a FLAG, never a stop on its own.",
      "source": "IOC 2022 (thin)", "params": {"bpm_above_baseline": {"default": 10, "min": 5, "max": 20}}},
    "reds.screen": {"tag": "STRONG", "precedence": 1, "domain": "both",
      "summary": "REDs: screen and refer. Never stratify severity. Cycle data and custom readiness items never gate it.",
      "source": "IOC 2023", "params": {}},
    "spike_cap": {"tag": "MODERATE", "precedence": 2, "domain": "running",
      "summary": "No single run longer than 1.10 x the longest run in the previous 30 days, by distance.",
      "source": "Frandsen 2025, BJSM 59:1203 (explorative observational; HRs 1.64 / 1.52 / 2.28, not monotonic)",
      "params": {"ratio": {"default": 1.10}, "window_days": {"default": 30}}},
    "spike_cap.duration": {"tag": "CONVENTION", "precedence": 2, "domain": "running",
      "summary": "Duration twin of the spike cap, for trail and ultra (and run-walk, by total time on feet).",
      "source": "Extrapolated from Frandsen 2025", "params": {"ratio": {"default": 1.10, "min": 1.00, "max": 1.20}}},
    "spike_cap.floor": {"tag": "CONVENTION", "precedence": 2, "domain": "running",
      "summary": "Absolute floor: +1 km or +10 min over the 30-day longest run is always allowed (couch-to-5k, return after a gap).",
      "source": "Review finding", "params": {"km": {"default": 1, "min": 0, "max": 2}, "min": {"default": 10, "min": 0, "max": 15}}},
    "spike_cap.exclude_events": {"tag": "CONVENTION", "precedence": 2, "domain": "running",
      "summary": "Races and goal events are excluded from the 30-day baseline and from the cap.",
      "source": "Review finding", "params": {}},
    "ramp_feasibility": {"tag": "MODERATE", "precedence": 2, "domain": "running",
      "summary": "A target long run is reachable only by steps the spike cap allows, simulated week by week; a date it cannot reach is said plainly.",
      "source": "Frandsen 2025 (applied)", "params": {}},
    "ramp_feasibility.recovery_cadence": {"tag": "CONVENTION", "precedence": 2, "domain": "running",
      "summary": "Every Nth week is a recovery week that does not progress the long run.",
      "source": "Convention", "params": {"every_weeks": {"default": 4, "min": 2, "max": 6}}},
    "novice_ramp": {"tag": "MODERATE", "precedence": 6, "domain": "running",
      "summary": "Novices: warn when running volume rises more than 30% over 2 weeks. A warning, never a refusal.",
      "source": "Nielsen 2014", "params": {"pct": {"default": 30}, "window_weeks": {"default": 2}}},
    "novice_ramp.definition": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "A novice is an athlete whose first logged run is less than this many weeks old.",
      "source": "Convention", "params": {"history_weeks": {"default": 26, "min": 8, "max": 104}}},
    "quality_cap": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "At most 2 threshold or VO2 sessions a week for recreational runners. ('Most running easy' is STRONG; the cap is CONVENTION.)",
      "source": "Oliveira 2024; research.md", "params": {"per_week": {"default": 2, "min": 1, "max": 3}}},
    "taper": {"tag": "STRONG", "precedence": 3, "domain": "running",
      "summary": "Taper for 5k to marathon: about 2 weeks, volume -41 to 60%, intensity and frequency held.",
      "source": "Bosquet 2007; Wang 2023",
      "params": {"min_days": {"default": 7}, "max_days": {"default": 21},
                 "cut_min_pct": {"default": 41}, "cut_max_pct": {"default": 60}, "max_race_km": {"default": 42.2}}},
    "taper.beyond_marathon": {"tag": "CONVENTION", "precedence": 3, "domain": "running",
      "summary": "Taper length beyond the marathon is ASKED of the athlete; this is only the default offered.",
      "source": "No meta-analysis covers it", "params": {"default_days": {"default": 14, "min": 7, "max": 28}}},
    "ultra.descent": {"tag": "MODERATE", "precedence": 3, "domain": "running",
      "summary": "Ultra: descent sessions every 10-14 days, ending >= 3 weeks before the race.",
      "source": "research.md", "params": {"every_min_days": {"default": 10}, "every_max_days": {"default": 14},
                                          "end_days_before": {"default": 21}, "min_race_km": {"default": 42.2}}},
    "ultra.fuelling": {"tag": "MODERATE", "precedence": 3, "domain": "running",
      "summary": "Ultra: fuelling 60-90 g carbohydrate an hour, practised from 6 weeks out.",
      "source": "research.md; gut-training evidence", "params": {"min_g_per_h": {"default": 60}, "max_g_per_h": {"default": 90},
                                                                "from_days_before": {"default": 42}, "min_race_km": {"default": 42.2}}},
    "concurrent.separation": {"tag": "MODERATE", "precedence": 5, "domain": "both",
      "summary": "Same-day lifting and running at least 3 h apart.",
      "source": "Schumann 2022", "params": {"min_hours": {"default": 3}}},
    "concurrent.separation_preferred": {"tag": "CONVENTION", "precedence": 5, "domain": "both",
      "summary": "6 h apart is preferred; in a strength-led block, lift first.",
      "source": "Schumann 2022 (convention)", "params": {"hours": {"default": 6, "min": 3, "max": 12}}},
    "concurrent.interference": {"tag": "CONVENTION", "precedence": 4, "domain": "both",
      "summary": "Strength-led: no hard or long run within about 24 h before heavy lower-body work. Endurance-led: no heavy lower-body work within about 24 h before a key or long run.",
      "source": "research.md", "params": {"hours": {"default": 24, "min": 12, "max": 48}}},
    "concurrent.race_week": {"tag": "CONVENTION", "precedence": 3, "domain": "strength",
      "summary": "Race week: maintenance only. No lower-body volume within 5-7 days of an A race; at most a few hard maintenance sets.",
      "source": "research.md maintenance floor", "params": {"lower_body_free_days": {"default": 5, "min": 5, "max": 7},
                                                         "maintenance_max_sets": {"default": 3, "min": 0, "max": 3}}},
    "detraining": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "What to do after a gap, by what actually stopped (running only, everything, illness, injury).",
      "source": "Mujika and Padilla; Bosquet 2013 (CONVENTION built on MODERATE evidence)", "params": {}},
    "phase_gates": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "A phase is advanced only when its exit gates say so; a gate failing at the phase's maximum length proposes extend, repeat or drop back.",
      "source": "Spec section 6", "params": {}},
    "zones.critical_speed": {"tag": "MODERATE", "precedence": 6, "domain": "running",
      "summary": "Critical speed from two time trials by duration, about 3 and 9-12 minutes.",
      "source": "Lipkova 2025", "params": {"short_min_s": {"default": 120}, "short_max_s": {"default": 300},
                                           "long_min_s": {"default": 540}, "long_max_s": {"default": 720}}},
    "zones.lthr": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "LTHR is the average HR of the last 20 minutes of a 30-minute time trial.",
      "source": "Convention", "params": {}},
    "zones.power": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "Power CP per power source, never mixed across sources.",
      "source": "Convention", "params": {}}
  }$json$::jsonb
$$;

comment on function public.guardrail_catalogue() is
  'The guardrails (adaptive-training spec section 7): rule key -> evidence tag, precedence '
  '(1 highest), domain, summary, source and numeric params with defaults and, for '
  'CONVENTION rules, the bounds an athlete override may use. One list for the override '
  'check, the rule functions, validate-db and vectors/server/guardrails.json.';

-- 1. OVERRIDES ARE CHECKED AGAINST THE CATALOGUE --------------------------------
--
-- 20261207030200 shape-checked rule_key and left the catalogue check "for when
-- it lands". It has landed. An override that names a STRONG or MODERATE rule,
-- an unknown rule, an unknown parameter or a value outside the parameter's
-- bounds is refused, whoever writes it. A revocation (revokes_id set) must
-- name the same rule as the row it revokes and carries no value.
create or replace function public.guardrail_override_valid(p_rule_key text, p_value jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_rule jsonb := public.guardrail_catalogue() -> p_rule_key;
  v_kv record;
  v_param jsonb;
  v_n numeric;
begin
  if v_rule is null or v_rule ->> 'tag' <> 'CONVENTION' then
    return false;
  end if;
  -- A threshold is moved, never deleted: an override always carries a value,
  -- so no rule can be switched off, and rules without a numeric parameter
  -- (behaviours such as excluding races from the spike baseline) are not
  -- overridable at all.
  if p_value is null then
    return false;
  end if;
  if jsonb_typeof(p_value) <> 'object' or p_value = '{}'::jsonb then
    return false;
  end if;
  for v_kv in select key, value from jsonb_each(p_value) loop
    v_param := v_rule -> 'params' -> v_kv.key;
    if v_param is null or not (v_param ? 'min') or jsonb_typeof(v_kv.value) <> 'number' then
      return false;
    end if;
    v_n := (v_kv.value #>> '{}')::numeric;
    if v_n < (v_param ->> 'min')::numeric or v_n > (v_param ->> 'max')::numeric then
      return false;
    end if;
  end loop;
  return true;
end
$$;

create or replace function check_guardrail_override_rule()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_revoked text;
begin
  if new.revokes_id is not null then
    select o.rule_key into v_revoked
      from guardrail_overrides o
     where o.id = new.revokes_id and o.user_id = new.user_id;
    if v_revoked is distinct from new.rule_key or new.value is not null then
      raise exception 'a revocation names the same rule as the override it withdraws and carries no value'
        using errcode = '23514';
    end if;
    return new;
  end if;
  if not public.guardrail_override_valid(new.rule_key, new.value) then
    raise exception 'guardrail % cannot be overridden with %', new.rule_key, coalesce(new.value::text, 'no value')
      using errcode = '23514',
            hint = 'Only CONVENTION rules are overridable, and only within their bounds '
                   '(guardrail_catalogue()). STRONG and MODERATE rules are fixed.';
  end if;
  return new;
end
$$;

revoke all on function check_guardrail_override_rule() from public, anon, authenticated;

-- Fires after guardrail_overrides_guard (trigger names sort alphabetically:
-- "guardrail_overrides_guard" < "guardrail_overrides_rule"), so the
-- athlete-only and append-only refusals still come first.
create trigger guardrail_overrides_rule
  before insert on guardrail_overrides
  for each row execute function check_guardrail_override_rule();

-- 2. WHO MAY ASK -----------------------------------------------------------------
--
-- Every engine function takes the athlete as p_user because the MCP server is
-- the service role with no auth.uid(): it passes db.ownerId, and every lookup
-- below filters on p_user. A signed-in caller may only ask about themselves;
-- RLS would hide another athlete's rows anyway, but an answer computed over
-- nothing ("no pain reported") would be a wrong answer, not an empty one.
create or replace function public.guardrail_assert_caller(p_user uuid)
returns void
language plpgsql
stable
set search_path = public, pg_temp
as $$
begin
  if p_user is null then
    raise exception 'the athlete is required' using errcode = '22004';
  end if;
  if auth.uid() is not null and auth.uid() <> p_user then
    raise exception 'guardrails are evaluated for the signed-in athlete only'
      using errcode = '42501';
  end if;
end
$$;

-- 3. THE EFFECTIVE THRESHOLD ---------------------------------------------------
--
-- The catalogue default, or for a CONVENTION rule the athlete's latest active
-- override of that parameter. A phase-scoped override applies only when that
-- phase is the one being evaluated. STRONG and MODERATE rules ignore the table
-- entirely, so even a row that somehow got past the trigger changes nothing.
create or replace function public.guardrail_param(
  p_user uuid, p_rule text, p_param text, p_phase uuid default null)
returns numeric
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_rule jsonb := public.guardrail_catalogue() -> p_rule;
  v_default numeric;
  v_override numeric;
begin
  perform public.guardrail_assert_caller(p_user);
  if v_rule is null or v_rule -> 'params' -> p_param is null then
    raise exception 'unknown guardrail parameter %.%', p_rule, p_param using errcode = '22023';
  end if;
  v_default := (v_rule -> 'params' -> p_param ->> 'default')::numeric;
  if v_rule ->> 'tag' <> 'CONVENTION' then
    return v_default;
  end if;
  select (o.value ->> p_param)::numeric into v_override
    from v_active_guardrail_overrides o
   where o.user_id = p_user
     and o.rule_key = p_rule
     and o.value ? p_param
     and (o.phase_id is null or o.phase_id = p_phase)
   order by (o.phase_id is not null) desc, o.created_at desc, o.override_id desc
   limit 1;
  return coalesce(v_override, v_default);
end
$$;

-- The catalogue with this athlete's effective values, for get_guardrails and
-- the app: every rule, its tag, whether it is overridable, and per parameter
-- the default, the effective value and whether an override set it.
create or replace function public.guardrail_effective(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_out jsonb := '{}'::jsonb;
  v_rule record;
  v_param record;
  v_params jsonb;
  v_eff numeric;
begin
  perform public.guardrail_assert_caller(p_user);
  for v_rule in select key, value from jsonb_each(public.guardrail_catalogue()) loop
    v_params := '{}'::jsonb;
    for v_param in select key, value from jsonb_each(v_rule.value -> 'params') loop
      v_eff := public.guardrail_param(p_user, v_rule.key, v_param.key);
      v_params := v_params || jsonb_build_object(v_param.key, jsonb_build_object(
        'default', (v_param.value ->> 'default')::numeric,
        'effective', v_eff,
        'overridden', v_eff is distinct from (v_param.value ->> 'default')::numeric));
    end loop;
    v_out := v_out || jsonb_build_object(v_rule.key, jsonb_build_object(
      'tag', v_rule.value ->> 'tag',
      'precedence', (v_rule.value ->> 'precedence')::int,
      'domain', v_rule.value ->> 'domain',
      'summary', v_rule.value ->> 'summary',
      'source', v_rule.value ->> 'source',
      'overridable', v_rule.value ->> 'tag' = 'CONVENTION' and v_rule.value -> 'params' <> '{}'::jsonb,
      'params', v_params));
  end loop;
  return v_out;
end
$$;
