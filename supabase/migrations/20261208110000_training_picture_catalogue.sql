-- The training picture, part 1: catalogue rows (ST-120, TP-1). Branch:
-- feat/tp1-catalogue-rows. Spec: docs/superpowers/specs/2026-12-07-training-
-- picture-and-coach-state.md sections 3.4, 4.2-4.3, 5.3, 6.2, 7, 8 and 10.
-- Decision: docs/decisions.md 2026-12-08 "Training-picture catalogue rows".
--
-- Replaces guardrail_catalogue() (20261207060000) with the same 29 rules,
-- byte for byte, plus twelve CONVENTION rows the training picture reads.
-- The body was taken from pg_get_functiondef of the replayed chain, which is
-- still the 20261207060000 body: no later migration replaced it.
--
--   load.coverage           70% of sessions rated (3.4)
--   load.estimate           28-day median RPE, >= 5 rated sessions (3.4)
--   load.usual              6 prior weeks, >= 3 qualifying (3.4)
--   progression.add         +2.5% lower body / +1.25% upper (5.3)
--   progression.double      same step, no rating needed (5.3)
--   progression.hold        hold (5.3)
--   progression.unrated     hold: unrated is never easy (5.3)
--   progression.back_off    -5% after 2 bad exposures (5.3)
--   fuel.gut_training       start 45 g/h, +/-10 g/h steps (6.2)
--   fuel.under_fuelling     < 30 g/h on >= 3 of the last 5 runs of 2 h+ (6.2)
--   zones.change_threshold  CS 2.5%, HR 3 bpm, >= 2 independent runs (4.3)
--   zones.aet_bands         Z2 = AeT -10% to AeT (4.2)
--
-- EVERY NUMBER IN THESE ROWS IS A PLACEHOLDER awaiting the owner's
-- confirmation (Linear ST-181), defaults and bounds alike. The owner asked
-- that the build not wait for it. Each row says so in its source, which
-- starts "Unconfirmed placeholder (ST-181):", and
-- scripts/guardrail-vectors.test.mjs holds the list. Confirming or changing
-- one is a NEW migration replacing this function (starting from its live
-- definition), a new docs/decisions.md entry, and the matching
-- vectors/server/guardrails.json cases; the confirmed row drops the marker.
--
-- Shape: the existing row shape exactly (tag, precedence, domain, summary,
-- source, params), so the override trigger, guardrail_param and
-- guardrail_effective need no change. The evidence fields of spec section 7
-- (population, risk) are not in the catalogue yet; they are TP-13's.
--
-- Precedence: 6 (volume and intensity defaults) for all but
-- fuel.gut_training, which shares ultra.fuelling's 3 because it is that
-- rule's practice block before an A race, as spike_cap.duration shares the
-- spike cap's 2 and taper.beyond_marathon the taper's 3.
--
-- Bounds: chosen so no pair of overrides inside them contradicts itself.
-- load.usual's min_weeks tops out at 4 where weeks starts, and
-- fuel.under_fuelling's runs_under tops out at 4 where of_last_runs starts,
-- because the override check validates one parameter at a time.
--
-- progression.double, .hold and .unrated have no parameters, so no override
-- can move or switch them off (guardrail_override_valid refuses an empty or
-- unknown value). That is the point for .unrated: RPE nulls are permanent and
-- absence is never read as easy (AGENTS.md, RPE). .double takes .add's step.
--
-- Nothing reads the new rows yet. TP-2 (load), TP-6 (zones), TP-7
-- (progression) and TP-11 (fuel) read them through guardrail_param, so an
-- athlete's override reaches them with no change here.
--
-- CREATE OR REPLACE keeps the function's grants; the comment is restated to
-- name the training-picture spec.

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
      "params": {"z2_width_pct": {"default": 10, "min": 5, "max": 15}}}
  }$json$::jsonb
$$;

comment on function public.guardrail_catalogue() is
  'The guardrails (adaptive-training spec section 7; training-picture spec sections 8 and 10): '
  'rule key -> evidence tag, precedence (1 highest), domain, summary, source and numeric params '
  'with defaults and, for CONVENTION rules, the bounds an athlete override may use. A source '
  'starting "Unconfirmed placeholder (ST-181):" marks numbers awaiting the owner''s confirmation. '
  'One list for the override check, the rule functions, validate-db and '
  'vectors/server/guardrails.json.';
