-- Strength fatigue flags carry catalogue evidence (#155; a TP-5 / TP-13
-- follow-up). Branch: fix/fatigue-flag-evidence. Decision: docs/decisions.md
-- 2026-12-08 "Fatigue flags are a catalogue rule (#155)".
--
-- The adaptive spec (2026-12-06, section 7, Strength table) makes the fatigue
-- flags a CONVENTION rule, Bell 2023 (coach consensus): like with like on one
-- lift, and flags propose, they never act. v_strength_fatigue_flags (TP-3,
-- 20261207053000) computes them, but no catalogue row named them, so nothing
-- that states a flag could carry {tag, source, population, risk}
-- (training-picture spec section 7). The Today verdict's row 8 returned
-- rule null and evidence null (TP-5, 20261208170000).
--
-- This adds one rule, strength.fatigue_flags, and names it on row 8:
--   1. guardrail_catalogue(): the replayed body (TP-1's 20261208110000, not
--      replaced since) with the one row appended after the last. The 41
--      existing rules are unchanged, byte for byte.
--   2. guardrail_catalogue_evidence(): TP-13's body (20261208130000, not
--      replaced since) with the rule's population and risk appended.
--   3. training_picture_verdict(jsonb): TP-5's body (20261208170000, not
--      replaced since) with row 8's rule set to 'strength.fatigue_flags' (and
--      its comment naming it). The verdict already returns
--      guardrail_evidence(rule) for any row that states a rule, so row 8 now
--      carries that rule's evidence. Nothing else in it changes.
-- Each body is pg_get_functiondef of the replayed chain; only the header is
-- restyled.
--
-- NO PARAMETER. The flags' numbers (two sessions in a row; RPE up 1 or more
-- at the same load and reps) are the adaptive spec's, computed by the view,
-- which reads no override; the summary states them. A parameter nothing reads
-- would let an athlete's override move a number with no effect. With none,
-- no override can move the rule or switch it off (guardrail_override_valid
-- refuses a rule with no parameters), as for progression.hold. Precedence 6,
-- with the other volume and intensity defaults.
--
-- IT NEVER GATES. CONVENTION is a visible default, and no rule function
-- returns a verdict for it: the flags stay a view that proposes a
-- conversation, and row 8 is a watch line ("Watch {lift}: {flag}.").
--
-- Population and risk are the repository's reading (TP-13's policy): Bell
-- 2023 is a Delphi consensus of strength and physique coaches on deloading,
-- so the thresholds themselves are "Not studied"; the risk is fitness, the
-- CONVENTION admission test's "costs fitness at worst".
--
-- Not replaced here: training_picture_today (#175 is replacing it; it passes
-- the verdict through unchanged, so the Today read carries the evidence),
-- guardrail_safety, guardrail_evidence, v_strength_fatigue_flags. The MCP
-- listening loop's fatigue-flag evidence items still cite no rule (a
-- follow-up). CREATE OR REPLACE keeps each function's owner, grants and
-- comment.

-- 1. THE CATALOGUE ----------------------------------------------------------------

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
      "source": "Convention", "params": {}},
    "load.coverage": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "'Vs usual' is shown, and a load line is drawn solid, only when at least 70% of the sessions in its window are rated. Two counts are compared (rated, sessions); the share is never displayed as a percentage.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 3.4 (owner decision D2)",
      "params": {"min_rated_pct": {"default": 70, "min": 50, "max": 100}}},
    "load.estimate": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "An unrated session's estimate (load_au_est) is its minutes x the athlete's median session RPE for that modality over the previous 28 days, given at least 5 rated sessions of that modality in the window; otherwise there is no estimate. Never zero, never folded into rated load.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 3.4 (owner decision D2)",
      "params": {"window_days": {"default": 28, "min": 14, "max": 56},
                 "min_rated_sessions": {"default": 5, "min": 3, "max": 10}}},
    "load.usual": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "'Your usual' is the min-max (median tick) of the 6 complete weeks before this one, counting only weeks that meet load.coverage; with fewer than 3 such weeks there is no band.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 3.4 (owner decision D1)",
      "params": {"weeks": {"default": 6, "min": 4, "max": 12},
                 "min_weeks": {"default": 3, "min": 2, "max": 4}}},
    "progression.add": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "All prescribed reps hit and every rated set at or below target RPE: next load +2.5% (lower body) or +1.25% (upper), offered as the two loads either side on the athlete's step. Squat, hinge, single-leg and calf patterns are lower body.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 5.3 (double progression and RPE autoregulation; load research)",
      "params": {"lower_pct": {"default": 2.5, "min": 1.25, "max": 5},
                 "upper_pct": {"default": 1.25, "min": 0.5, "max": 2.5}}},
    "progression.double": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "All sets reached reps_max with RPE not given: the same step as progression.add. Double progression needs no rating, because reaching the rep ceiling is a measurement.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 5.3", "params": {}},
    "progression.hold": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "Reps hit at target RPE: hold the load.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 5.3", "params": {}},
    "progression.unrated": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "Reps hit, RPE not given and reps_max not reached: hold. Unrated is never read as easy.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 5.3", "params": {}},
    "progression.back_off": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "Missed the rep floor, or one RPE or more over target, on 2 exposures in a row: -5% and the fatigue flag.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 5.3 (load research)",
      "params": {"cut_pct": {"default": 5, "min": 2.5, "max": 10},
                 "exposures": {"default": 2, "min": 1, "max": 3}}},
    "fuel.gut_training": {"tag": "CONVENTION", "precedence": 3, "domain": "running",
      "summary": "From 6 weeks before an A race of 42.2 km or more (ultra.fuelling), the next long run's g/h target starts at the median of the last 3 reported long runs (45 g/h if none); +10 g/h after gut symptoms <= 1, hold after 2 or not reported, -10 after 3. Ceiling: the race plan's target, else 90; above 90 only when the athlete asks.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 6.2 (gut training is MODERATE; the steps are CONVENTION)",
      "params": {"start_g_per_h": {"default": 45, "min": 30, "max": 60},
                 "step_g_per_h": {"default": 10, "min": 5, "max": 15}}},
    "fuel.under_fuelling": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "Observation only, never a gate: at least 3 of the last 5 runs of 2 h or more with reported carbohydrate are under 30 g/h. The coach mentions it once, tagged, at most every 6 weeks. A run with nothing reported never counts.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 6.2 (PRACTICE-ONLY)",
      "params": {"under_g_per_h": {"default": 30, "min": 20, "max": 60},
                 "runs_under": {"default": 3, "min": 2, "max": 4},
                 "of_last_runs": {"default": 5, "min": 4, "max": 8},
                 "min_run_min": {"default": 120, "min": 90, "max": 180}}},
    "zones.change_threshold": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "An anchor candidate becomes a proposal, never a silent change, only when it differs from the current anchor by more than the method's noise (CS 2.5%, HR 3 bpm) and at least 2 independent runs support it. The athlete confirms it.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 4.3",
      "params": {"cs_pct": {"default": 2.5, "min": 1, "max": 5},
                 "hr_bpm": {"default": 3, "min": 2, "max": 6},
                 "min_runs": {"default": 2, "min": 2, "max": 4}}},
    "zones.aet_bands": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "With a confirmed AeT HR, Z2 is AeT -10% to AeT and Z3 is AeT to 0.95 x LTHR; Z4 and Z5 are unchanged. Without one, the LTHR fractions, labelled estimated. Speed and power zones keep their CS and CP fractions.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 4.2 (Uphill Athlete)",
      "params": {"z2_width_pct": {"default": 10, "min": 5, "max": 15}}},
    "strength.fatigue_flags": {"tag": "CONVENTION", "precedence": 6, "domain": "strength",
      "summary": "Fatigue flags, compared like with like on one lift: e1RM down two sessions in a row; RPE up 1 or more at the same load and reps, two rated sessions in a row; prescribed reps missed two sessions in a row. Fatigue is performance down with RPE up; a plateau is flat with flat RPE. An unrated set is never an RPE point. Flags propose a conversation; they never act.",
      "source": "Bell 2023 (coach consensus)", "params": {}}
  }$json$::jsonb
$$;

-- 2. ITS EVIDENCE (population and risk; tag and source are the catalogue's) -------

create or replace function public.guardrail_catalogue_evidence()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select $json${
    "red_flag.bone_stress": {"population": "Runners; clinical consensus on bone stress injury (the referral is consensus, the flag list is practice)", "risk": "tissue"},
    "pain.tendon": {"population": "Adults with Achilles tendinopathy (one RCT), applied to other tendon episodes", "risk": "tissue"},
    "pain.other": {"population": "Not studied as a threshold; general return-to-run practice", "risk": "tissue"},
    "pain.lifting": {"population": "Adults with tendinopathy or chronic musculoskeletal pain, applied to lifting", "risk": "tissue"},
    "illness.fever": {"population": "Athletes; a consensus statement on thin evidence", "risk": "health"},
    "illness.resting_hr": {"population": "Athletes; a consensus statement on thin evidence", "risk": "health"},
    "reds.screen": {"population": "Female and male athletes; a consensus statement (diagnosis is physician-led)", "risk": "health"},
    "spike_cap": {"population": "Recreational runners; one explorative observational cohort, by distance", "risk": "tissue"},
    "spike_cap.duration": {"population": "Not studied by duration; extrapolated from runners' distance data to trail and ultra", "risk": "tissue"},
    "spike_cap.floor": {"population": "Not studied; beginners and athletes returning after a gap", "risk": "tissue"},
    "spike_cap.exclude_events": {"population": "Not studied; runners with a race in the 30-day window", "risk": "tissue"},
    "ramp_feasibility": {"population": "Recreational runners; the spike cap's cohort, applied week by week", "risk": "tissue"},
    "ramp_feasibility.recovery_cadence": {"population": "Not studied; common periodisation practice", "risk": "fitness"},
    "novice_ramp": {"population": "Novice runners; one prospective cohort", "risk": "tissue"},
    "novice_ramp.definition": {"population": "Not studied; defines who counts as a novice runner", "risk": "tissue"},
    "quality_cap": {"population": "Recreational runners; the cap itself is coaching practice", "risk": "fitness"},
    "taper": {"population": "Trained endurance athletes, 5k to marathon; meta-analyses", "risk": "race"},
    "taper.beyond_marathon": {"population": "Not studied beyond the marathon", "risk": "race"},
    "ultra.descent": {"population": "Trail and ultra runners; repeated-bout studies, extrapolated to race preparation", "risk": "race"},
    "ultra.fuelling": {"population": "Endurance athletes in events of 2-3 h or more; gut-training studies", "risk": "race"},
    "concurrent.separation": {"population": "Adults combining strength and endurance training; meta-analysis", "risk": "fitness"},
    "concurrent.separation_preferred": {"population": "Adults combining strength and endurance training; the 6 h preference and the order are practice", "risk": "fitness"},
    "concurrent.interference": {"population": "Not studied as a 24 h rule; concurrent-training practice", "risk": "fitness"},
    "concurrent.race_week": {"population": "Not studied; maintenance practice before an A race", "risk": "race"},
    "detraining": {"population": "Trained athletes after a training stop; reviews, with the table itself as practice", "risk": "tissue"},
    "phase_gates": {"population": "Not studied; this app's periodisation rule", "risk": "fitness"},
    "zones.critical_speed": {"population": "Runners; critical speed from two time trials", "risk": "fitness"},
    "zones.lthr": {"population": "Not studied as a protocol; endurance coaching practice", "risk": "fitness"},
    "zones.power": {"population": "Not studied; running power differs between devices", "risk": "fitness"},
    "load.coverage": {"population": "Not studied; a display rule over this athlete's own log", "risk": "fitness"},
    "load.estimate": {"population": "Not studied; this athlete's own median RPE", "risk": "fitness"},
    "load.usual": {"population": "Not studied; this athlete's own recent weeks", "risk": "fitness"},
    "progression.add": {"population": "Not studied as a step size; lifters progressing by reps and RPE", "risk": "fitness"},
    "progression.double": {"population": "Not studied as a rule; double progression is common lifting practice", "risk": "fitness"},
    "progression.hold": {"population": "Not studied as a rule; common lifting practice", "risk": "fitness"},
    "progression.unrated": {"population": "Not studied as a rule; an unrated set is never read as easy", "risk": "fitness"},
    "progression.back_off": {"population": "Not studied as a step size; common lifting practice", "risk": "fitness"},
    "fuel.gut_training": {"population": "Endurance athletes before long events; gut training is studied, the steps are not", "risk": "race"},
    "fuel.under_fuelling": {"population": "Not studied as a threshold; runners on runs of 2 h or more", "risk": "health"},
    "zones.change_threshold": {"population": "Not studied; method-noise placeholders for this athlete's anchors", "risk": "fitness"},
    "zones.aet_bands": {"population": "Not studied; Uphill Athlete lineage", "risk": "fitness"},
    "strength.fatigue_flags": {"population": "Not studied as a threshold; a Delphi consensus of strength and physique coaches on deloading", "risk": "fitness"}
  }$json$::jsonb
$$;

-- 3. THE TODAY VERDICT'S ROW 8 NAMES THE RULE ------------------------------------

create or replace function public.training_picture_verdict(p_facts jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_today date;
  v_lead_side text;
  v_c jsonb := '[]'::jsonb;
  v_x jsonb;
  v_rule text;
  v_out text;
  v_side text;
  v_rank int;
  v_item text;
  v_win jsonb;
  v_rows jsonb;
  v_also int;
  v_watch jsonb;
  v_template text;
  v_fill jsonb;
  v_params jsonb;
  v_day date;
  v_since text;
begin
  if p_facts is null or jsonb_typeof(p_facts) <> 'object' or nullif(p_facts ->> 'today', '') is null then
    raise exception 'facts.today is required' using errcode = '22023';
  end if;
  v_today := (p_facts ->> 'today')::date;
  if coalesce(p_facts ->> 'lead', 'balanced') not in ('strength', 'endurance', 'balanced') then
    raise exception 'facts.lead is strength, endurance, balanced or null' using errcode = '22023';
  end if;
  v_lead_side := case p_facts ->> 'lead' when 'strength' then 'lifting' when 'endurance' then 'running' end;

  -- Safety: rows 1-4 by the engine's rule and outcome; the rest are watch items.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'safety', '[]'::jsonb)) loop
    v_rule := v_x ->> 'rule';
    v_out := v_x ->> 'outcome';
    if v_rule = 'red_flag.bone_stress' and v_out = 'refer' then
      v_item := coalesce(nullif((select string_agg(s, ', ') from jsonb_array_elements_text(
                         case when jsonb_typeof(v_x -> 'signs') = 'array' then v_x -> 'signs' else '[]'::jsonb end) s), ''),
                         'a bone-stress sign');
      v_c := v_c || jsonb_build_object('row', 1, 'key', 'red_flag', 'rule', v_rule, 'side', 'running',
        'points_at', 'safety',
        'sort', jsonb_build_array(-coalesce(extract(epoch from (v_x ->> 'reported_at')::timestamptz), 0)),
        'tie', coalesce(v_x ->> 'red_flag_id', ''),
        'template', 'Stop running: {flag}. See a clinician.',
        'fill', jsonb_build_object('flag', v_item),
        'params', jsonb_build_object('flag', v_item, 'signs', coalesce(v_x -> 'signs', '[]'::jsonb),
                                     'red_flag_id', v_x -> 'red_flag_id', 'reported_at', v_x -> 'reported_at'));
    elsif v_rule = 'reds.screen' and v_out = 'refer' then
      v_item := (select string_agg(case s
                    when 'recurrent_bone_stress' then 'recurrent bone stress'
                    when 'athlete_reported_low_energy' then 'low energy you reported'
                    when 'unintended_weight_loss' then 'unintended weight loss'
                    when 'disordered_eating_concern' then 'a concern about eating'
                    when 'coach_concern' then 'a concern your coach raised'
                    else replace(s, '_', ' ') end, ', ')
                   from jsonb_array_elements_text(
                     case when jsonb_typeof(v_x -> 'signs') = 'array' then v_x -> 'signs' else '[]'::jsonb end) s);
      v_item := coalesce(nullif(v_item, ''), 'a REDs screen item');
      v_c := v_c || jsonb_build_object('row', 2, 'key', 'screening', 'rule', v_rule, 'side', null,
        'points_at', 'screening', 'sort', jsonb_build_array(1), 'tie', v_item,
        'template', 'Worth a word with a sports physician: {item}.',
        'fill', jsonb_build_object('item', v_item),
        'params', jsonb_build_object('item', v_item, 'signs', coalesce(v_x -> 'signs', '[]'::jsonb), 'from', 'data'));
    elsif v_rule = 'illness.fever' and v_out = 'block' then
      v_day := nullif(v_x -> 'context' ->> 'since', '')::date;
      v_item := coalesce(nullif(v_x -> 'context' ->> 'symptom', ''), 'fever');
      v_c := v_c || jsonb_build_object('row', 3, 'key', 'illness', 'rule', v_rule, 'side', null,
        'points_at', 'feel', 'sort', jsonb_build_array(coalesce(v_day - date '2000-01-01', 0)), 'tie', v_item,
        -- An unknown start is left out, never guessed.
        'template', case when v_day is null then 'Rest today: {symptom}.' else 'Rest today: {symptom} since {day}.' end,
        'fill', jsonb_build_object('symptom', v_item, 'day', public.training_picture_day(v_day, v_today)),
        'params', jsonb_build_object('symptom', v_item, 'day', v_day));
    elsif (v_rule in ('pain.other', 'pain.tendon') and v_out = 'block')
          or (v_rule = 'pain.lifting' and v_out in ('block', 'warn')) then
      v_side := case when v_rule = 'pain.lifting' then 'lifting' else 'running' end;
      v_rank := case when v_side = v_lead_side then 0 when v_side = 'running' then 1 else 2 end;
      v_day := nullif(v_x -> 'context' ->> 'on', '')::date;
      v_item := coalesce(nullif(v_x -> 'context' ->> 'site', ''), 'pain');
      v_c := v_c || jsonb_build_object('row', 4, 'key', 'pain', 'rule', v_rule, 'side', v_side,
        'points_at', 'feel',
        'sort', jsonb_build_array(case v_out when 'block' then 0 else 1 end,
                                  -coalesce((v_x ->> 'nrs')::numeric, 0), v_rank),
        'tie', v_side,
        'template', case when v_day is null then 'Hold {side}: {site} {nrs}/10.'
                         else 'Hold {side}: {site} {nrs}/10 since {day}.' end,
        'fill', jsonb_build_object('side', v_side, 'site', v_item, 'nrs', coalesce(v_x ->> 'nrs', '?'),
                                   'day', public.training_picture_day(v_day, v_today)),
        'params', jsonb_build_object('side', v_side, 'site', v_item, 'nrs', v_x -> 'nrs', 'day', v_day,
                                     'outcome', v_out));
    elsif v_out <> 'ok' or (v_rule = 'illness.fever' and coalesce((v_x ->> 'easy_days_after')::numeric, 0) > 0) then
      v_item := case
        when v_rule = 'red_flag.bone_stress' then 'pain arriving earlier in each run'
        when v_rule = 'illness.fever' and v_out = 'warn' then 'sick today (fever or chest symptoms mean rest)'
        when v_rule = 'illness.fever' then format('%s easy days after the fever', (v_x ->> 'easy_days_after')::numeric)
        when v_rule = 'illness.resting_hr' then 'resting HR above your baseline'
        else rtrim(coalesce(v_x ->> 'reason', v_rule), '.') end;
      v_c := v_c || jsonb_build_object('row', 9, 'key', 'on_plan', 'rule', v_rule, 'side', null,
        'points_at', 'feel', 'sort', jsonb_build_array(0, 0, 0), 'tie', v_item,
        'template', 'On plan. One thing to watch: {item}.',
        'fill', jsonb_build_object('item', v_item), 'params', jsonb_build_object('item', v_item, 'outcome', v_out));
    end if;
  end loop;

  -- Row 2 also takes screening answers (TP-12) once they exist.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'screening', '[]'::jsonb)) loop
    v_item := coalesce(nullif(v_x ->> 'item', ''), 'a screening answer');
    v_c := v_c || jsonb_build_object('row', 2, 'key', 'screening', 'rule', 'reds.screen', 'side', null,
      'points_at', 'screening', 'sort', jsonb_build_array(0), 'tie', v_item,
      'template', 'Worth a word with a sports physician: {item}.',
      'fill', jsonb_build_object('item', v_item),
      'params', jsonb_build_object('item', v_item, 'from', 'screening', 'asked_on', v_x -> 'asked_on'));
  end loop;

  -- Row 5: a logged gap of 15+ days on a side in play.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'gaps', '[]'::jsonb)) loop
    continue when coalesce((v_x ->> 'days')::int, 0) < 15 or not coalesce((v_x ->> 'in_play')::boolean, false);
    v_side := v_x ->> 'side';
    v_item := public.training_picture_detraining_action(coalesce(v_x -> 'detraining', '{}'::jsonb));
    v_c := v_c || jsonb_build_object('row', 5, 'key', 'returning', 'rule', 'detraining', 'side', v_side,
      'points_at', 'today',
      'sort', jsonb_build_array(case when v_side = v_lead_side then 0 else 1 end, -(v_x ->> 'days')::int,
                                case when v_side = 'running' then 0 else 1 end),
      'tie', v_side,
      'model_eligible', coalesce((v_x ->> 'model_eligible')::boolean, true),
      'template', 'Returning after {n} days off {side}: {action}.',
      'fill', jsonb_build_object('n', (v_x ->> 'days')::int, 'side', v_side, 'action', v_item),
      'params', jsonb_build_object('n', (v_x ->> 'days')::int, 'side', v_side, 'action', v_item,
                                   'last_on', v_x -> 'last_on', 'band', v_x -> 'detraining' -> 'band',
                                   'detraining_action', v_x -> 'detraining' -> 'action'));
  end loop;

  -- Row 6: a decision waiting.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'proposals', '[]'::jsonb)) loop
    v_item := coalesce(nullif(v_x ->> 'summary', ''), 'a proposal');
    v_c := v_c || jsonb_build_object('row', 6, 'key', 'decision_waiting', 'rule', null, 'side', null,
      'points_at', 'proposal',
      'sort', jsonb_build_array(coalesce(extract(epoch from (v_x ->> 'proposed_at')::timestamptz), 0)),
      'tie', coalesce(v_x ->> 'id', ''),
      'template', 'Decision waiting: {summary}.',
      'fill', jsonb_build_object('summary', v_item),
      'params', jsonb_build_object('summary', v_item, 'source', v_x -> 'source', 'id', v_x -> 'id'));
  end loop;

  -- Row 7: the engine says ready, something was measured as passing, and
  -- there is somewhere to move to.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'phases', '[]'::jsonb)) loop
    continue when not coalesce((v_x ->> 'ready')::boolean, false)
               or coalesce((v_x ->> 'passed')::int, 0) < 1
               or nullif(v_x ->> 'next_phase', '') is null;
    v_rank := case when (v_x ->> 'track') = 'strength' and v_lead_side = 'lifting' then 0
                   when (v_x ->> 'track') = 'running' and v_lead_side = 'running' then 0
                   when (v_x ->> 'track') = 'running' then 1
                   when (v_x ->> 'track') = 'strength' then 2 else 3 end;
    v_c := v_c || jsonb_build_object('row', 7, 'key', 'ready_to_move', 'rule', 'phase_gates',
      'side', case v_x ->> 'track' when 'strength' then 'lifting' when 'running' then 'running' end,
      'points_at', 'season', 'sort', jsonb_build_array(v_rank), 'tie', coalesce(v_x ->> 'phase', ''),
      'model_eligible', coalesce((v_x ->> 'model_eligible')::boolean, true),
      'template', 'Ready to move to {next_phase}.',
      'fill', jsonb_build_object('next_phase', v_x ->> 'next_phase'),
      'params', jsonb_build_object('next_phase', v_x ->> 'next_phase', 'phase', v_x -> 'phase',
                                   'phase_id', v_x -> 'phase_id', 'track', v_x -> 'track',
                                   'passed', v_x -> 'passed'));
  end loop;

  -- Row 8: a strength fatigue flag (strength.fatigue_flags). Flags propose; they never act.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'fatigue_flags', '[]'::jsonb)) loop
    v_item := case v_x ->> 'flag'
      when 'e1rm_down' then 'e1RM down two sessions in a row'
      when 'rpe_up_at_load' then 'RPE up at the same load and reps, two sessions in a row'
      when 'missed_reps' then 'missed prescribed reps two sessions in a row'
      else replace(coalesce(v_x ->> 'flag', 'a fatigue flag'), '_', ' ') end;
    v_day := nullif(v_x ->> 'latest_on', '')::date;
    v_c := v_c || jsonb_build_object('row', 8, 'key', 'watch_lift', 'rule', 'strength.fatigue_flags', 'side', 'lifting',
      'points_at', 'strength',
      'sort', jsonb_build_array(case when coalesce((v_x ->> 'on_strength_line')::boolean, false) then 0 else 1 end,
                                coalesce((v_x ->> 'slot')::int, 99),
                                -coalesce(v_day - date '2000-01-01', 0)),
      'tie', coalesce(v_x ->> 'exercise_id', '') || ':' || coalesce(v_x ->> 'flag', ''),
      'template', 'Watch {lift}: {flag}.',
      'fill', jsonb_build_object('lift', coalesce(v_x ->> 'lift', v_x ->> 'exercise_id'), 'flag', v_item),
      'params', jsonb_build_object('lift', coalesce(v_x ->> 'lift', v_x ->> 'exercise_id'), 'flag', v_item,
                                   'exercise_id', v_x -> 'exercise_id', 'flag_kind', v_x -> 'flag',
                                   'latest_on', v_day, 'load_kg', v_x -> 'load_kg', 'reps', v_x -> 'reps'));
  end loop;

  -- Row 9's watch items: pain readings under the rule.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'pain', '[]'::jsonb)) loop
    continue when coalesce((v_x ->> 'nrs')::numeric, 0) <= 0;
    v_day := nullif(v_x ->> 'on', '')::date;
    v_item := coalesce(nullif(v_x ->> 'site', ''), 'pain') || ' ' || (v_x ->> 'nrs') || '/10';
    v_c := v_c || jsonb_build_object('row', 9, 'key', 'on_plan',
      'rule', case when v_x ->> 'side' = 'lifting' then 'pain.lifting' else 'pain.other' end,
      'side', v_x ->> 'side', 'points_at', 'feel',
      'sort', jsonb_build_array(1, -(v_x ->> 'nrs')::numeric, -coalesce(v_day - date '2000-01-01', 0)),
      'tie', v_item,
      'template', 'On plan. One thing to watch: {item}.',
      'fill', jsonb_build_object('item', v_item),
      'params', jsonb_build_object('item', v_item, 'site', v_x -> 'site', 'nrs', v_x -> 'nrs', 'day', v_day,
                                   'side', v_x -> 'side'));
  end loop;

  select x.value into v_win
    from jsonb_array_elements(v_c) x
   order by (x.value ->> 'row')::int, x.value -> 'sort', x.value ->> 'tie'
   limit 1;
  -- Every row that matched, so a caller can see what the winner outranked.
  select coalesce(jsonb_agg(r order by r), '[]'::jsonb) into v_rows
    from (select distinct (x.value ->> 'row')::int as r from jsonb_array_elements(v_c) x) d;

  if v_win is null then
    v_win := jsonb_build_object('row', 9, 'key', 'on_plan', 'rule', null, 'side', null, 'points_at', null,
      'template', 'On plan. Nothing flagged.', 'fill', '{}'::jsonb, 'params', '{}'::jsonb);
  end if;
  select count(*)::int - 1 into v_also
    from jsonb_array_elements(v_c) x where (x.value ->> 'row')::int = (v_win ->> 'row')::int;

  return jsonb_build_object(
    'row', (v_win ->> 'row')::int,
    'key', v_win ->> 'key',
    'sentence', public.training_picture_fill(v_win ->> 'template', v_win -> 'fill'),
    'template', v_win ->> 'template',
    'params', v_win -> 'params',
    'points_at', v_win -> 'points_at',
    'side', v_win -> 'side',
    'rule', v_win -> 'rule',
    'evidence', case when v_win ->> 'rule' is null then null
                     else public.guardrail_evidence(v_win ->> 'rule') end,
    'model_eligible', coalesce((v_win ->> 'model_eligible')::boolean, true),
    'also', greatest(coalesce(v_also, 0), 0),
    'rows', v_rows);
end
$$;

-- Unchanged from 20261208170000 (create or replace keeps them; restated so this
-- file stands alone): invoker, no anon, the athlete and the service role.
revoke all on function public.training_picture_verdict(jsonb) from public, anon;
grant execute on function public.training_picture_verdict(jsonb) to authenticated, service_role;
