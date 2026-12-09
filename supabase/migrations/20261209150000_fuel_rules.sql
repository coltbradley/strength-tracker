-- Fuel and protein coach rules (ST-130, TP-11). Branch: feat/tp11-fuel-rules.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 5.2, 5.3, 6.2, 6.3, 6.5, 7 and 10. Decision: docs/decisions.md
-- 2026-12-09 "Fuel and protein coach rules (TP-11, ST-130)". Builds on TP-10's
-- capture (20261209100000: v_fuel_history), TP-7's allowed actions
-- (20261208200000), TP-13's evidence policy (20261208130000) and the
-- coach_observations frozen-evidence rule (20260917010000).
--
-- THE RULES:
--   fuel.gut_training     an allowed action (kind 'fuel'): from ultra.fuelling's
--                         window before an A race of its min_race_km or more,
--                         the next long run's g/h target starts at the median
--                         of the last median_runs reported long runs (the
--                         start if none) and steps by the latest long run's
--                         gut tap: up after 0-1 (with its carbohydrate
--                         reported), hold after 2 or not reported, down after
--                         3. Ceiling: the live race plan's g/h, else
--                         ultra.fuelling's max_g_per_h.
--   fuel.under_fuelling   an observation, never a gate: at least runs_under of
--                         the last of_last_runs runs of min_run_min or more
--                         with carbohydrate reported are under under_g_per_h.
--                         Recorded in coach_observations as a frozen snapshot,
--                         at most once every repeat_weeks (a trigger, under the
--                         athlete's lock), by a daily job or by the coach's
--                         record_observation, whichever comes first.
--   protein.target        shown, never tracked: min-max g/kg a day and per
--                         meal times the latest bodyweight. MODERATE (spec
--                         6.3: STRONG / MODERATE), so its numbers are fixed
--                         catalogue defaults, not athlete overrides.
--   nutrition.no_tracking refused: calorie counting, macro tracking, food
--                         diaries, meal photos, protein intake capture.
--
-- EVERY NUMBER IS A CATALOGUE PARAMETER, read through guardrail_param:
--   fuel.gut_training     start_g_per_h 45, step_g_per_h 10 (TP-1), and
--                         median_runs 3 (new: TP-1 kept it in the summary
--                         until this piece computed it);
--   fuel.under_fuelling   under_g_per_h 30, runs_under 3, of_last_runs 5,
--                         min_run_min 120 (TP-1), and repeat_weeks 6 (new,
--                         likewise);
--   ultra.fuelling        from_days_before 42, min_race_km 42.2, max_g_per_h
--                         90 (ST-97, MODERATE): the window and the ceiling;
--   protein.target        1.6-1.8 g/kg/day and 0.3-0.4 g/kg a meal (new).
-- The CONVENTION ones stay "Unconfirmed placeholder (ST-181)". The gut tap's
-- cut points (0-1 up, 2 hold, 3 down) are the 0-3 scale's own words, the
-- rule's definition rather than a placeholder (as TP-7's one-RPE margin).
--
-- REPLACED from pg_get_functiondef of the replayed chain (nothing else moves):
--   guardrail_catalogue()           #155's body (20261209060000): the two fuel
--                                   rows gain their parameter and an exact
--                                   summary; two rows are appended.
--   guardrail_catalogue_evidence()  #155's body: two entries appended.
--   guardrail_allowed_actions()     TP-7's body (20261208200000): kind 'fuel'.
--
-- NEW: gr_gut_training, gr_under_fuelling (pure, vectored in
-- vectors/server/guardrails.json); fuel_under_fuelling, coach_fuel,
-- protein_target (invoker reads, guardrail_assert_caller);
-- observation_cites_under_fuelling (pure); the coach_observations trigger
-- guard_under_fuelling_observation; the daily job observe_under_fuelling.
--
-- WHAT A MODEL READS (data_origin_policy, TP-10's model_eligible):
--   * g/h is built on the run's file (its duration), so a coach read withholds
--     it for a run the model may not read; the athlete's own total and gut tap
--     stay. coach_fuel and fuel_under_fuelling are model reads.
--   * The gut-training action carries model_eligible (every run in its median
--     may be read); coach_fuel withholds its g/h figures when it is false, as
--     coach_state withholds the long run (TP-8).
--   * The under-fuelling observation is evaluated over the actual last runs;
--     if any of them may not reach the model it is not recorded (status
--     'withheld': counted, never measured, TP-9's rule). Never a guess from
--     the eligible ones alone, which could skip newer runs that disagree.
--   * protein_target(p_user, true) reads v_bodyweight_model, as every
--     model-facing bodyweight digest does (20261207020300).
--
-- RULES KEPT: nothing stored but the observation's frozen evidence (the
-- coach_observations carve-out: a quote, never read back as a metric); no
-- column holds a rate; counts beside the median and the count of runs under;
-- a blank is 'not_reported', never zero; no ratio, no composite; security
-- invoker everywhere, nothing SECURITY DEFINER; no table, column or sync
-- change (the trigger touches only coach_observations.evidence, which never
-- syncs: 20261208010000).
--
-- NOT HERE: coach_state's `fuel` field stays 'unknown' (#188 owned coach_state
-- while this was built; coach_fuel(p_user) is that field, ready to be read
-- there: #205). training_picture_today and report_prompts are unchanged.

-- 1. THE CATALOGUE ----------------------------------------------------------------
--
-- #155's body, replayed (pg_get_functiondef). fuel.gut_training gains
-- median_runs and fuel.under_fuelling repeat_weeks, each summary now says
-- exactly what the engine computes, and protein.target and
-- nutrition.no_tracking are appended. The other 40 rules are byte for byte
-- the replayed chain's.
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
      "summary": "From 6 weeks before an A race of 42.2 km or more (ultra.fuelling), the next long run's g/h target starts at the median of the last 3 long runs with carbohydrate reported (45 g/h if none); +10 g/h when the latest long run reported its carbohydrate and gut symptoms <= 1, hold after 2 or not reported, -10 after 3. Ceiling: the race plan's target, else 90; above 90 only when the athlete asks. An allowed action: the model chooses it or the hold beside it, never another number.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 6.2 (gut training is MODERATE; the steps are CONVENTION)",
      "params": {"start_g_per_h": {"default": 45, "min": 30, "max": 60},
                 "step_g_per_h": {"default": 10, "min": 5, "max": 15},
                 "median_runs": {"default": 3, "min": 2, "max": 5}}},
    "fuel.under_fuelling": {"tag": "CONVENTION", "precedence": 6, "domain": "running",
      "summary": "Observation only, never a gate: at least 3 of the last 5 runs of 2 h or more with reported carbohydrate are under 30 g/h. Recorded once, tagged, at most every 6 weeks, and only when one of those runs is newer than the last observation and inside that window. A run with nothing reported never counts; when one of the runs may not reach the model, nothing is recorded.",
      "source": "Unconfirmed placeholder (ST-181): training-picture spec 6.2 (PRACTICE-ONLY)",
      "params": {"under_g_per_h": {"default": 30, "min": 20, "max": 60},
                 "runs_under": {"default": 3, "min": 2, "max": 4},
                 "of_last_runs": {"default": 5, "min": 4, "max": 8},
                 "min_run_min": {"default": 120, "min": 90, "max": 180},
                 "repeat_weeks": {"default": 6, "min": 4, "max": 12}}},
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
      "source": "Bell 2023 (coach consensus)", "params": {}},
    "protein.target": {"tag": "MODERATE", "precedence": 6, "domain": "both",
      "summary": "Protein is shown, never tracked: 1.6-1.8 g per kg of the latest bodyweight a day, and about 0.3-0.4 g/kg a meal, on request and once when a strength development block starts. Nothing is captured, and protein is never named as the cause of a stall.",
      "source": "Morton 2018 (about 1.6 g/kg/day, STRONG); Kato 2016 and Witard 2025 (about 1.8 for endurance, MODERATE); Moore 2015 (per meal)",
      "params": {"min_g_per_kg_day": {"default": 1.6}, "max_g_per_kg_day": {"default": 1.8},
                 "meal_min_g_per_kg": {"default": 0.3}, "meal_max_g_per_kg": {"default": 0.4}}},
    "nutrition.no_tracking": {"tag": "CONVENTION", "precedence": 6, "domain": "both",
      "summary": "Refused: calorie counting, macro tracking, food diaries, meal photos and protein intake capture, including a weekly tap. Fuel is the carbohydrate taken on a long run or race (a total, with an optional gut tap); protein is a target shown, never logged.",
      "source": "Training-picture spec 6.5: a practice-only refusal (no outcome evidence for food logging); protein capture refused by owner decision",
      "params": {}}
  }$json$::jsonb
$$;

-- 2. ITS EVIDENCE (population and risk; tag and source are the catalogue's) -------
--
-- #155's body, replayed, with the two new rules' entries appended.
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
    "strength.fatigue_flags": {"population": "Not studied as a threshold; a Delphi consensus of strength and physique coaches on deloading", "risk": "fitness"},
    "protein.target": {"population": "Adults in resistance training (a meta-analysis of 49 RCTs); endurance athletes in amino-acid oxidation studies", "risk": "fitness"},
    "nutrition.no_tracking": {"population": "Not studied as a benefit; athletes, in whom food logging carries REDs and disordered-eating risk", "risk": "health"}
  }$json$::jsonb
$$;

-- 3. THE TWO RULES AS PURE FUNCTIONS (vectors/server/guardrails.json) -------------
--
-- gr_gut_training: the next long run's g/h target from
--   p_rates                the g/h of the last median_runs long runs with
--                          carbohydrate reported, newest first (zero is a
--                          real answer: nothing taken);
--   p_last_gut             the latest long run's gut tap, 0-3, NULL when not
--                          reported;
--   p_last_carbs_reported  whether that run reported its carbohydrate;
--   p_start, p_step, p_ceiling  read by the caller through guardrail_param.
-- No reported run: the start, with no step (nothing says what was tolerated).
-- Otherwise the median, rounded to 0.1 g/h like the rate it is built from,
-- then: gut 3 (severe) steps down; gut 0-1 steps up only when that run's
-- carbohydrate was reported too, so the tolerance is at a known intake (the
-- conservative reading of "after gut <= 1"); anything else holds (gut 2, not
-- reported, or a tap with no intake). The result is clamped to [0, ceiling]
-- and says when the ceiling cut it. median_n is the median's count.
create or replace function public.gr_gut_training(
  p_rates jsonb, p_last_gut int, p_last_carbs_reported boolean,
  p_start numeric, p_step numeric, p_ceiling numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_n int;
  v_from numeric;
  v_move text;
  v_raw numeric;
  v_target numeric;
  v_why text;
begin
  if p_rates is null or jsonb_typeof(p_rates) <> 'array'
     or exists (select 1 from jsonb_array_elements(p_rates) r
                 where jsonb_typeof(r.value) <> 'number' or (r.value #>> '{}')::numeric < 0) then
    raise exception 'rates are an array of reported g/h, each zero or more' using errcode = '22023';
  end if;
  if p_last_gut is not null and p_last_gut not between 0 and 3 then
    raise exception 'the gut tap is 0 to 3, or null when not reported' using errcode = '22023';
  end if;
  if p_start is null or p_start <= 0 or p_step is null or p_step <= 0 or p_ceiling is null or p_ceiling < 0 then
    raise exception 'the start and the step are above zero and the ceiling is zero or more' using errcode = '22023';
  end if;
  v_n := jsonb_array_length(p_rates);
  if v_n = 0 then
    v_from := p_start;
    v_move := 'start';
    v_raw := p_start;
    v_why := format('No long run with carbohydrate reported: start at %s g/h.', trim_scale(p_start));
  else
    select round(percentile_cont(0.5) within group (order by (r.value #>> '{}')::numeric)::numeric, 1)
      into v_from
      from jsonb_array_elements(p_rates) r;
    if p_last_gut = 3 then
      v_move := 'down';
      v_raw := v_from - p_step;
      v_why := format('Severe gut symptoms (3) on the latest long run: %s g/h below the median of %s (%s runs).',
                      trim_scale(p_step), trim_scale(v_from), v_n);
    elsif p_last_gut <= 1 and coalesce(p_last_carbs_reported, false) then
      v_move := 'up';
      v_raw := v_from + p_step;
      v_why := format('Gut symptoms %s on the latest long run, its carbohydrate reported: %s g/h above the median of %s (%s runs).',
                      p_last_gut, trim_scale(p_step), trim_scale(v_from), v_n);
    else
      v_move := 'hold';
      v_raw := v_from;
      v_why := format('%s: hold at the median of %s g/h (%s runs).',
                      case when p_last_gut = 2 then 'Moderate gut symptoms (2) on the latest long run'
                           when p_last_gut is null then 'Gut symptoms not reported on the latest long run'
                           else 'The latest long run''s carbohydrate was not reported' end,
                      trim_scale(v_from), v_n);
    end if;
  end if;
  v_target := greatest(least(v_raw, p_ceiling), 0);
  if v_raw > p_ceiling then
    v_why := v_why || format(' Capped at the ceiling, %s g/h.', trim_scale(p_ceiling));
  end if;
  return public.gr_verdict('fuel.gut_training', 'ok', v_why, jsonb_build_object(
    'move', v_move, 'from_g_per_h', v_from, 'median_n', v_n, 'step_g_per_h', p_step,
    'target_g_per_h', v_target, 'ceiling_g_per_h', p_ceiling, 'capped', v_raw > p_ceiling,
    'last_gut', p_last_gut));
end
$$;

-- gr_under_fuelling: does the pattern hold over p_rates, the g/h of the last
-- runs of min_run_min or more with carbohydrate reported, newest first? Only
-- the first p_of_last count; strictly under p_under is under (30.0 is not).
-- With fewer runs than p_of_last, the pattern holds when p_runs_under of them
-- are under: "at least 3 of the last 5" never needs 5 to exist, and one run
-- is never a pattern because p_runs_under is at least 2 (its bounds). Two
-- counts, never a share.
create or replace function public.gr_under_fuelling(
  p_rates jsonb, p_under numeric, p_runs_under int, p_of_last int)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_counted int;
  v_under int;
begin
  if p_rates is null or jsonb_typeof(p_rates) <> 'array'
     or exists (select 1 from jsonb_array_elements(p_rates) r
                 where jsonb_typeof(r.value) <> 'number' or (r.value #>> '{}')::numeric < 0) then
    raise exception 'rates are an array of reported g/h, each zero or more' using errcode = '22023';
  end if;
  if p_under is null or p_under <= 0 or p_of_last is null or p_of_last < 1
     or p_runs_under is null or p_runs_under < 1 or p_runs_under > p_of_last then
    raise exception 'the threshold is above zero and runs_under is 1 to of_last_runs' using errcode = '22023';
  end if;
  select count(*)::int, (count(*) filter (where (r.value #>> '{}')::numeric < p_under))::int
    into v_counted, v_under
    from jsonb_array_elements(p_rates) with ordinality r(value, n)
   where r.n <= p_of_last;
  return public.gr_verdict('fuel.under_fuelling', 'ok',
    format('%s of the last %s runs with carbohydrate reported under %s g/h; the observation needs %s.',
           v_under, v_counted, trim_scale(p_under), p_runs_under),
    jsonb_build_object('holds', v_under >= p_runs_under, 'runs_counted', v_counted, 'runs_under', v_under,
                       'needed', p_runs_under, 'of_last_runs', p_of_last, 'under_g_per_h', p_under));
end
$$;

-- Whether an observation's evidence cites the under-fuelling rule as its
-- finding: the engine's marker, or the rule among the cited rules of a row
-- that is not a PERSONAL finding (record_observation with basis
-- personal_evidence cites a rule it would TUNE, which is not this
-- observation). Pure.
create or replace function public.observation_cites_under_fuelling(p_evidence jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_evidence is null or jsonb_typeof(p_evidence) <> 'object' then false
    when p_evidence ->> 'engine_rule' = 'fuel.under_fuelling' then true
    when coalesce(p_evidence ->> 'basis', '') = 'personal_evidence' then false
    when jsonb_typeof(p_evidence -> 'rule_evidence') <> 'array' then false
    else exists (select 1 from jsonb_array_elements(p_evidence -> 'rule_evidence') e
                  where jsonb_typeof(e.value) = 'object' and e.value ->> 'rule' = 'fuel.under_fuelling')
  end
$$;

-- 4. THE ALLOWED ACTIONS GAIN KIND 'fuel' -------------------------------------------
--
-- TP-7's body, replayed (pg_get_functiondef). Only the kind check, the
-- declarations and the 'fuel' branch are new; strength and running are
-- unchanged. kind 'fuel', no scope: the gut-training target for the next
-- long run (gut_training.next, the default, and gut_training.hold beside a
-- step up: holding never raises the target), held when safety holds
-- running, and not_evaluable outside ultra.fuelling's window before an A
-- race. Each action carries model_eligible: whether every run in its median
-- may reach the model (a model read withholds its g/h figures otherwise).
create or replace function public.guardrail_allowed_actions(
  p_user uuid, p_kind text, p_scope jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  -- progression.back_off's "1 RPE or more over target" (its summary; see the
  -- header): the definition of over target, not a placeholder.
  c_rpe_margin constant numeric := 1;
  -- The default step: the server's plate rounding (v_resolved_prescriptions
  -- .plate_load_kg). exercise_prefs.load_step_kg is presentation only and
  -- no derived read uses it (20261001000000); a caller passes step_kg.
  c_default_step constant numeric := 2.5;
  v_scope jsonb := coalesce(p_scope, '{}'::jsonb);
  v_key text;
  v_today date;
  v_safety jsonb;
  v_actions jsonb := '[]'::jsonb;
  v_held jsonb := '[]'::jsonb;
  v_not jsonb := '[]'::jsonb;
  v_params jsonb := '{}'::jsonb;
  v_rules text[];
  v_exercise text;
  v_target numeric;
  v_step numeric := c_default_step;
  v_lower numeric;
  v_upper numeric;
  v_cut numeric;
  v_bad int;
  v_lift record;
  v_info jsonb;
  v_exp jsonb;
  v_from numeric;
  v_on date;
  v_days int;
  v_body text;
  v_prog jsonb;
  v_detr jsonb;
  v_gap jsonb;
  v_pct jsonb;
  v_lo numeric;
  v_hi numeric;
  v_lifting jsonb;
  v_lift_actions jsonb;
  v_base jsonb;
  v_v jsonb;
  -- kind 'fuel' (TP-11).
  v_from_days numeric;
  v_min_km numeric;
  v_start numeric;
  v_gstep numeric;
  v_median_runs int;
  v_ceiling numeric;
  v_plan_g numeric;
  v_race_id uuid;
  v_race_name text;
  v_race_on date;
  v_race_km numeric;
  v_rates jsonb;
  v_runs jsonb;
  v_eligible boolean;
  v_last_id uuid;
  v_last_on date;
  v_last_gut int;
  v_last_carbs boolean;
  v_last_eligible boolean;
  v_g jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  if p_kind is null or p_kind not in ('strength', 'running', 'fuel') then
    raise exception 'kind is strength, running or fuel' using errcode = '22023';
  end if;
  if jsonb_typeof(v_scope) <> 'object' then
    raise exception 'scope is a JSON object' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(v_scope) loop
    if not (v_key = any (case p_kind when 'strength' then array['exercise_id', 'target_rpe', 'step_kg']
                                     else array[]::text[] end)) then
      raise exception 'unknown % scope key %', p_kind, v_key using errcode = '22023';
    end if;
  end loop;
  v_today := public.guardrail_today(p_user);
  v_safety := public.guardrail_safety(p_user, v_today);

  if p_kind = 'running' then
    if (v_safety ->> 'blocks_running')::boolean then
      select coalesce(jsonb_agg(x.value), '[]'::jsonb) into v_held
        from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' in ('block', 'refer')
         and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever');
    else
      v_base := public.guardrail_run_baseline(p_user, v_today);
      v_v := public.gr_verdict('spike_cap', 'ok',
        format('The longest run allowed today: %s km or %s min (the spike cap over a 30-day longest of %s km, %s min; races excluded; the floor always allowed).',
               v_base ->> 'next_allowed_km', v_base ->> 'next_allowed_min',
               coalesce(v_base ->> 'max_km', '0'), coalesce(v_base ->> 'max_min', '0')),
        jsonb_build_object(
          'max_km', (v_base ->> 'next_allowed_km')::numeric,
          'max_min', (v_base ->> 'next_allowed_min')::numeric,
          'baseline', jsonb_build_object('runs', v_base -> 'runs', 'max_km', v_base -> 'max_km',
                                         'max_min', v_base -> 'max_min', 'window_from', v_base -> 'window_from',
                                         'window_to', v_base -> 'window_to')));
      v_actions := jsonb_build_array(v_v || jsonb_build_object(
        'id', 'long_run', 'modality', 'running', 'default', true,
        'bounded_by', jsonb_build_array('spike_cap', 'spike_cap.duration', 'spike_cap.floor', 'spike_cap.exclude_events')));
    end if;
  elsif p_kind = 'fuel' then
    -- TP-11: the gut-training target for the next long run (spec 6.2). The
    -- window and the ceiling are ultra.fuelling's; the start, the step and
    -- the median's length are fuel.gut_training's. No scope.
    v_from_days := public.guardrail_param(p_user, 'ultra.fuelling', 'from_days_before');
    v_min_km := public.guardrail_param(p_user, 'ultra.fuelling', 'min_race_km');
    v_start := public.guardrail_param(p_user, 'fuel.gut_training', 'start_g_per_h');
    v_gstep := public.guardrail_param(p_user, 'fuel.gut_training', 'step_g_per_h');
    v_median_runs := public.guardrail_param(p_user, 'fuel.gut_training', 'median_runs')::int;
    v_params := jsonb_build_object('start_g_per_h', v_start, 'step_g_per_h', v_gstep, 'median_runs', v_median_runs,
                                   'from_days_before', v_from_days, 'min_race_km', v_min_km,
                                   'max_g_per_h', public.guardrail_param(p_user, 'ultra.fuelling', 'max_g_per_h'));
    if (v_safety ->> 'blocks_running')::boolean then
      -- No long run while safety holds running, so no target for one.
      select coalesce(jsonb_agg(x.value), '[]'::jsonb) into v_held
        from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' in ('block', 'refer')
         and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever');
    else
      -- The next A race of min_race_km or more inside the window (the
      -- fuel.gut_training summary: "42.2 km or more", as the ultra lens).
      select e.id, e.name, e.event_on, e.distance_km
        into v_race_id, v_race_name, v_race_on, v_race_km
        from events e
       where e.user_id = p_user and e.kind = 'race' and e.priority = 'A' and e.discarded_at is null
         and e.distance_km >= v_min_km
         and e.event_on >= v_today and e.event_on - v_today <= v_from_days
       order by e.event_on, e.id
       limit 1;
      if v_race_id is null then
        v_not := jsonb_build_array(public.gr_verdict('fuel.gut_training', 'ok',
          format('No A race of %s km or more in the next %s days: no gut-training target.', v_min_km, v_from_days))
          || jsonb_build_object('modality', 'fuel'));
      else
        -- The ceiling: the race's live plan, which only the athlete writes
        -- (race_plans has no service-role writer), so a figure above
        -- max_g_per_h is the athlete asking; else ultra.fuelling's max.
        select (rp.fuelling ->> 'carbs_g_per_h')::numeric into v_plan_g
          from race_plans rp
         where rp.event_id = v_race_id and rp.user_id = p_user and rp.superseded_at is null
           and jsonb_typeof(rp.fuelling -> 'carbs_g_per_h') = 'number';
        v_ceiling := coalesce(v_plan_g, (v_params ->> 'max_g_per_h')::numeric);
        -- The last median_runs long runs with carbohydrate reported, newest
        -- first: their g/h is v_fuel_history's (ST-111's rate), never recomputed.
        select coalesce(jsonb_agg(h.carbs_g_per_h order by h.started_at desc, h.activity_id), '[]'::jsonb),
               coalesce(jsonb_agg(jsonb_build_object('activity_id', h.activity_id, 'on', h.local_date,
                                                     'carbs_g', h.carbs_g, 'carbs_g_per_h', h.carbs_g_per_h,
                                                     'model_eligible', h.model_eligible)
                                  order by h.started_at desc, h.activity_id), '[]'::jsonb),
               coalesce(bool_and(h.model_eligible), true)
          into v_rates, v_runs, v_eligible
          from (select f.activity_id, f.started_at, f.local_date, f.carbs_g, f.carbs_g_per_h, f.model_eligible
                  from v_fuel_history f
                 where f.user_id = p_user and f.long_run and f.carbs_g_per_h is not null and f.started_at <= now()
                 order by f.started_at desc, f.activity_id
                 limit v_median_runs) h;
        -- The latest long run, reported or not: its gut tap decides the step.
        select f.activity_id, f.local_date, f.gi_symptoms, f.carbs_g is not null, f.model_eligible
          into v_last_id, v_last_on, v_last_gut, v_last_carbs, v_last_eligible
          from v_fuel_history f
         where f.user_id = p_user and f.long_run and f.started_at <= now()
         order by f.started_at desc, f.activity_id
         limit 1;
        v_g := public.gr_gut_training(v_rates, v_last_gut, coalesce(v_last_carbs, false), v_start, v_gstep, v_ceiling);
        v_info := jsonb_build_object(
          'modality', 'fuel',
          'race', jsonb_build_object('event_id', v_race_id, 'name', v_race_name, 'event_on', v_race_on,
                                     'distance_km', v_race_km, 'days_to_race', v_race_on - v_today),
          'ceiling_from', case when v_plan_g is null then 'ultra.fuelling' else 'race_plan' end,
          'basis', jsonb_build_object(
            'runs', v_runs,
            'last_long_run', case when v_last_id is null then null else jsonb_build_object(
              'activity_id', v_last_id, 'on', v_last_on, 'gi_symptoms', v_last_gut,
              'carbs_reported', v_last_carbs, 'model_eligible', v_last_eligible) end),
          'model_eligible', v_eligible);
        v_actions := jsonb_build_array(v_g || v_info || jsonb_build_object(
          'id', 'gut_training.next', 'default', true,
          'bounded_by', jsonb_build_array('fuel.gut_training', 'ultra.fuelling')));
        if v_g ->> 'move' = 'up' and (v_g ->> 'target_g_per_h')::numeric > (v_g ->> 'from_g_per_h')::numeric then
          -- Beside a step up, the hold: CONVENTION rows are visible defaults
          -- (spec 7), and holding never raises the target.
          v_actions := v_actions || (public.gr_verdict('fuel.gut_training', 'ok',
              format('Hold %s g/h instead of the step: holding never raises the target.', v_g ->> 'from_g_per_h'),
              jsonb_build_object('move', 'hold', 'from_g_per_h', (v_g -> 'from_g_per_h'),
                                 'median_n', (v_g -> 'median_n'), 'step_g_per_h', v_gstep,
                                 'target_g_per_h', (v_g -> 'from_g_per_h'), 'ceiling_g_per_h', v_ceiling,
                                 'capped', false, 'last_gut', v_g -> 'last_gut'))
            || v_info || jsonb_build_object('id', 'gut_training.hold', 'default', false,
                                            'bounded_by', jsonb_build_array('fuel.gut_training')));
        end if;
      end if;
    end if;
  else
    -- Strength scope.
    if v_scope ? 'exercise_id' then
      if jsonb_typeof(v_scope -> 'exercise_id') <> 'string' then
        raise exception 'exercise_id is a string' using errcode = '22023';
      end if;
      v_exercise := v_scope ->> 'exercise_id';
      -- Visible to this athlete: public, or their own custom lift. Another
      -- athlete's private lift reads exactly like one that does not exist.
      if not exists (select 1 from exercises e
                      where e.id = v_exercise
                        and (e.source <> 'custom'
                             or exists (select 1 from exercise_owners o
                                         where o.exercise_id = e.id and o.user_id = p_user))) then
        raise exception 'exercise % is not in the athlete''s library', v_exercise using errcode = '22023';
      end if;
    end if;
    if v_scope ? 'target_rpe' then
      if jsonb_typeof(v_scope -> 'target_rpe') <> 'number' then
        raise exception 'target_rpe is a number' using errcode = '22023';
      end if;
      v_target := (v_scope ->> 'target_rpe')::numeric;
      if v_target < 5 or v_target > 10 or v_target * 2 <> trunc(v_target * 2) then
        raise exception 'target_rpe is 5 to 10 in half points (the sets.rpe scale)' using errcode = '22023';
      end if;
    end if;
    if v_scope ? 'step_kg' then
      if jsonb_typeof(v_scope -> 'step_kg') <> 'number' then
        raise exception 'step_kg is a number' using errcode = '22023';
      end if;
      v_step := (v_scope ->> 'step_kg')::numeric;
      if v_step <= 0 or v_step > 100 then
        raise exception 'step_kg is above 0 and at most 100 (exercise_prefs.load_step_kg''s bounds)'
          using errcode = '22023';
      end if;
    end if;
    v_lower := public.guardrail_param(p_user, 'progression.add', 'lower_pct');
    v_upper := public.guardrail_param(p_user, 'progression.add', 'upper_pct');
    v_cut := public.guardrail_param(p_user, 'progression.back_off', 'cut_pct');
    v_bad := public.guardrail_param(p_user, 'progression.back_off', 'exposures')::int;
    v_params := jsonb_build_object('lower_pct', v_lower, 'upper_pct', v_upper, 'cut_pct', v_cut,
                                   'bad_exposures', v_bad, 'rpe_margin', c_rpe_margin, 'step_kg', v_step,
                                   'target_rpe', v_target);
    v_lifting := v_safety -> 'lifting';
    if jsonb_typeof(v_lifting) is distinct from 'object' or v_lifting ->> 'outcome' not in ('warn', 'block') then
      v_lifting := null;
    end if;

    if (v_safety ->> 'blocks_training')::boolean then
      -- Fever or chest symptoms: no training, so no strength action at all.
      select coalesce(jsonb_agg(x.value), '[]'::jsonb) into v_held
        from jsonb_array_elements(v_safety -> 'verdicts') x
       where x.value ->> 'outcome' = 'block' and x.value ->> 'rule' = 'illness.fever';
    else
      if v_lifting is not null then
        v_held := jsonb_build_array(v_lifting);
      end if;
      for v_lift in
        with ids as (
          select v_exercise as exercise_id, 0::bigint as ord where v_exercise is not null
          union all
          select pl.exercise_id, row_number() over (order by pl.slot nulls last, pl.exercise_id)
            from v_primary_lifts pl
           where v_exercise is null and pl.user_id = p_user
        )
        select e.id as exercise_id, e.name as exercise_name,
               public.exercise_pattern(e.name, e.primary_muscles, e.category) as pattern
          from ids
          join exercises e on e.id = ids.exercise_id
         where e.source <> 'custom'
            or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = p_user)
         order by ids.ord
      loop
        v_body := case when v_lift.pattern in ('squat', 'hinge', 'single_leg', 'calf') then 'lower' else 'upper' end;
        v_info := jsonb_build_object('modality', 'strength', 'exercise_id', v_lift.exercise_id,
                                     'exercise_name', v_lift.exercise_name, 'pattern', v_lift.pattern, 'body', v_body);
        v_exp := public.guardrail_lift_exposures(p_user, v_lift.exercise_id, v_bad, v_target);
        if jsonb_array_length(v_exp) = 0 then
          v_not := v_not || (public.gr_verdict('progression.unrated', 'ok',
            'No finished session with working sets logged at a reps prescription of this lift: nothing to progress from.')
            || v_info);
          continue;
        end if;
        v_from := (v_exp -> 0 ->> 'load_kg')::numeric;
        v_on := (v_exp -> 0 ->> 'performed_on')::date;
        v_days := v_today - v_on;
        v_info := v_info || jsonb_build_object('last_exposure_on', v_on, 'days_since', v_days);
        if v_from <= 0 then
          v_not := v_not || (public.gr_verdict('progression.unrated', 'ok',
            'Bodyweight at the last exposure: no load to progress from (bodyweight work progresses by reps).')
            || v_info);
          continue;
        end if;

        v_lift_actions := '[]'::jsonb;
        -- The lift's own gap, read as a stop of everything (the conservative
        -- band): a lift rotated out for three weeks comes back reduced too.
        v_detr := public.gr_detraining(v_days, 'total_inactivity', 'strength');
        v_pct := v_detr -> 'load_pct';
        v_gap := null;
        if v_pct is not null then
          if jsonb_typeof(v_pct) = 'array' then
            v_lo := (v_pct ->> 0)::numeric; v_hi := (v_pct ->> 1)::numeric;
          else
            v_lo := (v_pct #>> '{}')::numeric; v_hi := v_lo;
          end if;
          v_gap := public.gr_verdict('detraining', v_detr ->> 'outcome',
            format('%s days since this lift''s last exposure: %s at about %s%% of %s kg.',
                   v_days,
                   case v_detr ->> 'action' when 'continue' then 'continue'
                                            when 'first_session_reduced' then 'the first session back'
                                            else 'restart the phase' end,
                   case when v_lo = v_hi then v_lo::text else v_lo || '-' || v_hi end,
                   v_from),
            public.gr_load_range(v_from, 'reduce', v_lo - 100, v_hi - 100, v_step)
              || jsonb_build_object('band', v_detr -> 'band', 'detraining_action', v_detr -> 'action'))
            || jsonb_build_object('id', v_lift.exercise_id || '.gap_return',
                                  'bounded_by', jsonb_build_array('detraining'));
        end if;
        if v_detr ->> 'action' <> 'continue' and v_gap is not null then
          -- 15 days or more since the lift: the return load, and only that.
          v_lift_actions := jsonb_build_array(v_gap);
        else
          v_prog := public.gr_progression(v_body, v_exp, v_step, v_lower, v_upper, v_cut, v_bad, c_rpe_margin);
          v_lift_actions := jsonb_build_array(v_prog || jsonb_build_object(
            'id', v_lift.exercise_id || '.next',
            'bounded_by', to_jsonb(array_remove(array[
              v_prog ->> 'rule',
              case when v_prog ->> 'rule' = 'progression.double' then 'progression.add' end,
              'detraining'], null))));
          if v_prog ->> 'move' <> 'hold' then
            v_lift_actions := v_lift_actions || (public.gr_verdict('progression.hold', 'ok',
              format('Hold %s kg instead of the table''s step: holding never raises a load.', v_from),
              public.gr_load_range(v_from, 'hold', null, null, v_step))
              || jsonb_build_object('id', v_lift.exercise_id || '.hold',
                                    'bounded_by', jsonb_build_array('progression.hold')));
          end if;
          if v_gap is not null then
            -- 8-14 days since the lift: "continue at about 95%" is offered too.
            v_lift_actions := v_lift_actions || v_gap;
          end if;
        end if;

        if v_lifting is not null then
          -- Pain in lifting outranks progression: nothing that raises a load.
          select coalesce(jsonb_agg(a.value || jsonb_build_object(
                   'bounded_by', (a.value -> 'bounded_by') || '["pain.lifting"]'::jsonb) order by a.n), '[]'::jsonb)
            into v_lift_actions
            from jsonb_array_elements(v_lift_actions) with ordinality a(value, n)
           where (a.value -> 'load_kg' ->> 1)::numeric <= v_from;
          if v_lifting ->> 'outcome' = 'block' then
            v_pct := coalesce(v_lifting -> 'return_ramp_pct', '[]'::jsonb);
            v_lift_actions := jsonb_build_array(
              public.gr_verdict('pain.lifting', 'warn',
                format('Pain in lifting over its threshold: stop the exercise that hurts; return from %s-%s%% of the previous working load (%s kg).',
                       v_pct ->> 0, v_pct ->> 1, v_from),
                public.gr_load_range(v_from, 'reduce', (v_pct ->> 0)::numeric - 100, (v_pct ->> 1)::numeric - 100, v_step))
              || jsonb_build_object('id', v_lift.exercise_id || '.pain_return',
                                    'bounded_by', jsonb_build_array('pain.lifting')))
              || v_lift_actions;
          end if;
        end if;

        -- The first action is the lift's default.
        select coalesce(jsonb_agg(v_info || a.value || jsonb_build_object('default', a.n = 1) order by a.n), '[]'::jsonb)
          into v_lift_actions
          from jsonb_array_elements(v_lift_actions) with ordinality a(value, n);
        v_actions := v_actions || v_lift_actions;
      end loop;
    end if;
  end if;

  select array_agg(r order by r) into v_rules
    from (select jsonb_array_elements_text(a.value -> 'bounded_by') as r from jsonb_array_elements(v_actions) a
          union
          select a.value ->> 'rule' from jsonb_array_elements(v_actions) a
          union
          select h.value ->> 'rule' from jsonb_array_elements(v_held) h
          union
          select n.value ->> 'rule' from jsonb_array_elements(v_not) n) x
   where r is not null;
  return jsonb_build_object(
    'kind', p_kind,
    'on', v_today,
    'actions', v_actions,
    'held', v_held,
    'not_evaluable', v_not,
    'params', v_params,
    'evidence', public.guardrail_rules_evidence(coalesce(v_rules, '{}'::text[])));
end
$$;

comment on function public.guardrail_allowed_actions(uuid, text, jsonb) is
  'The closed list of actions the rules allow (training-picture spec 5.1-5.3, 6.2): strength, per lift, the '
  'progression table applied to its last exposure at a prescription, capped by safety and the lift''s '
  'gap; running, the longest run the spike cap allows; fuel, the next long run''s gut-training g/h '
  'before an A race (TP-11). The model chooses one; the MCP server refuses a one-lift load change '
  'outside them. Every action carries its rule''s {tag, source, population, risk}.';

-- 5. THE UNDER-FUELLING READ ---------------------------------------------------------
--
-- What the rule says today, for a model: the last of_last_runs runs of
-- min_run_min or more with carbohydrate reported (v_fuel_history, the athlete's
-- live answers; a run with nothing reported never counts), the pattern over
-- them, and whether an observation may be recorded now. status, first match:
--   no_reported_runs  nothing to count;
--   withheld          a counted run may not reach the model: its duration and
--                     g/h are withheld and so is the count under (counted,
--                     never measured); nothing is recorded;
--   not_met           fewer than runs_under are under;
--   throttled         an observation citing the rule was recorded within
--                     repeat_weeks;
--   stale             no counted run is newer than the last observation, or
--                     the newest is older than repeat_weeks: the pattern was
--                     already said, or is history rather than now;
--   due               record it.
-- Two counts (runs_counted, runs_under), never a share; per run its date, the
-- athlete's own total and, when the model may read the run, its duration, g/h
-- and whether it is under.
create or replace function public.fuel_under_fuelling(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_today date;
  v_under numeric;
  v_need int;
  v_of int;
  v_min numeric;
  v_weeks int;
  v_rates jsonb;
  v_runs jsonb;
  v_withheld int;
  v_newest timestamptz;
  v_newest_on date;
  v_eval jsonb;
  v_last timestamptz;
  v_throttled boolean;
  v_fresh boolean;
  v_status text;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  v_under := public.guardrail_param(p_user, 'fuel.under_fuelling', 'under_g_per_h');
  v_need := public.guardrail_param(p_user, 'fuel.under_fuelling', 'runs_under')::int;
  v_of := public.guardrail_param(p_user, 'fuel.under_fuelling', 'of_last_runs')::int;
  v_min := public.guardrail_param(p_user, 'fuel.under_fuelling', 'min_run_min');
  v_weeks := public.guardrail_param(p_user, 'fuel.under_fuelling', 'repeat_weeks')::int;

  select coalesce(jsonb_agg(h.carbs_g_per_h order by h.started_at desc, h.activity_id), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object(
           'activity_id', h.activity_id,
           'on', h.local_date,
           'carbs_g', h.carbs_g,
           'duration_min', case when h.model_eligible then to_jsonb(round(h.duration_s / 60.0))
                                else to_jsonb('withheld'::text) end,
           'g_per_h', case when h.model_eligible then to_jsonb(h.carbs_g_per_h) else to_jsonb('withheld'::text) end,
           'under', case when h.model_eligible then to_jsonb(h.carbs_g_per_h < v_under)
                         else to_jsonb('withheld'::text) end)
           order by h.started_at desc, h.activity_id), '[]'::jsonb),
         (count(*) filter (where not h.model_eligible))::int,
         max(h.started_at),
         max(h.local_date)
    into v_rates, v_runs, v_withheld, v_newest, v_newest_on
    from (select f.activity_id, f.started_at, f.local_date, f.duration_s, f.carbs_g, f.carbs_g_per_h, f.model_eligible
            from v_fuel_history f
           where f.user_id = p_user and f.long_run and f.carbs_g_per_h is not null
             and f.duration_s >= v_min * 60 and f.started_at <= now()
           order by f.started_at desc, f.activity_id
           limit v_of) h;
  v_eval := public.gr_under_fuelling(v_rates, v_under, v_need, v_of);

  select max(o.created_at) into v_last
    from coach_observations o
   where o.user_id = p_user and public.observation_cites_under_fuelling(o.evidence);
  v_throttled := v_last is not null and v_last > now() - make_interval(weeks => v_weeks);
  v_fresh := v_newest is not null and v_newest > now() - make_interval(weeks => v_weeks)
             and (v_last is null or v_newest > v_last);
  v_status := case
    when jsonb_array_length(v_rates) = 0 then 'no_reported_runs'
    when v_withheld > 0 then 'withheld'
    when not (v_eval ->> 'holds')::boolean then 'not_met'
    when v_throttled then 'throttled'
    when not v_fresh then 'stale'
    else 'due' end;

  return jsonb_build_object(
    'rule', 'fuel.under_fuelling',
    'on', v_today,
    'status', v_status,
    'params', jsonb_build_object('under_g_per_h', v_under, 'runs_under', v_need, 'of_last_runs', v_of,
                                 'min_run_min', v_min, 'repeat_weeks', v_weeks),
    'runs_counted', jsonb_array_length(v_rates),
    'runs_under', case when v_withheld > 0 then to_jsonb('withheld'::text) else v_eval -> 'runs_under' end,
    'withheld_runs', v_withheld,
    'runs', v_runs,
    'newest_run_on', v_newest_on,
    'last_observed_on', (v_last at time zone app_tz(p_user))::date,
    'next_allowed_on', case when v_last is null then null
                            else ((v_last + make_interval(weeks => v_weeks)) at time zone app_tz(p_user))::date end,
    'evidence', public.guardrail_evidence('fuel.under_fuelling'));
end
$$;

comment on function public.fuel_under_fuelling(uuid) is
  'fuel.under_fuelling for one athlete (TP-11, training-picture spec 6.2): the last of_last_runs runs of '
  'min_run_min or more with carbohydrate reported, the two counts, and whether an observation may be '
  'recorded now (status). A model read: a run the model may not read withholds its g/h and the count.';

-- 6. THE 6-WEEK THROTTLE, IN SQL ------------------------------------------------------
--
-- Every coach_observations row that cites fuel.under_fuelling as its finding
-- (observation_cites_under_fuelling), whoever writes it (the daily job below,
-- or the coach's record_observation as the service role), is accepted only
-- when fuel_under_fuelling says 'due', read under the athlete's observation
-- lock (resolve_coach_observation's key), so two writers in parallel record it
-- once. Refused with 23514 and a message and hint written for the model. An
-- accepted row gets the engine's count frozen into its evidence as
-- under_fuelling (overwriting any key of that name the writer sent), and the
-- rule's evidence if the writer cited none. The athlete deleting an
-- observation is their own choice (owner delete policy): the rule may then be
-- recorded again on a newer run.
create or replace function public.guard_under_fuelling_observation()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v jsonb;
  v_p jsonb;
begin
  if not public.observation_cites_under_fuelling(new.evidence) then
    return new;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.user_id::text, 0));
  v := public.fuel_under_fuelling(new.user_id);
  v_p := v -> 'params';
  if v ->> 'status' = 'throttled' then
    raise exception using
      errcode = '23514',
      message = format('fuel.under_fuelling is recorded at most once every %s weeks; the last was on %s, so the next may be on %s',
                       v_p ->> 'repeat_weeks', v ->> 'last_observed_on', v ->> 'next_allowed_on'),
      hint = 'The earlier observation stands: read it with get_observations rather than recording it again.';
  elsif v ->> 'status' <> 'due' then
    raise exception using
      errcode = '23514',
      message = format('fuel.under_fuelling is recorded only when at least %s of the last %s runs of %s min or more with carbohydrate reported are under %s g/h, one of them newer than the last observation and from the last %s weeks, and the model may read them all (now: %s)',
                       v_p ->> 'runs_under', v_p ->> 'of_last_runs', v_p ->> 'min_run_min', v_p ->> 'under_g_per_h',
                       v_p ->> 'repeat_weeks', replace(v ->> 'status', '_', ' ')),
      hint = 'get_fuelling shows the count. One run is never a pattern, and a run with nothing reported never counts.';
  end if;
  new.evidence := coalesce(new.evidence, '{}'::jsonb)
    || jsonb_build_object('under_fuelling', v - 'status' - 'next_allowed_on' - 'evidence' - 'rule')
    || case when new.evidence ? 'rule_evidence' then '{}'::jsonb
            else jsonb_build_object('rule_evidence', public.guardrail_rules_evidence(array['fuel.under_fuelling'])) end;
  return new;
end
$$;

create trigger coach_observations_under_fuelling
  before insert on coach_observations
  for each row execute function public.guard_under_fuelling_observation();

-- 7. THE DAILY JOB ------------------------------------------------------------------
--
-- Records the under-fuelling observation for every athlete it is due for, as
-- the coach's own (topic 'fueling', open, no check-back date, so the coach's
-- context lists it at once), with the engine's marker (engine_rule) and the
-- rule's evidence; the trigger freezes the count. An open earlier one is
-- superseded by the new one (resolve_coach_observation). Candidates are the
-- athletes with a confirmed carbohydrate answer made within the widest window
-- any athlete may set (repeat_weeks' max bound, read from the catalogue): an
-- older answer can only be about a run too old to be fresh. Runs as the
-- scheduler (pg_cron's owner, RLS not in its way) or an operator as the
-- service role, never as an athlete. p_user limits it to one athlete.
create or replace function public.observe_under_fuelling(p_user uuid default null)
returns int
language plpgsql
set search_path = public, pg_temp
as $$
declare
  c record;
  v jsonb;
  v_p jsonb;
  v_old uuid;
  v_new uuid;
  v_window int := (public.guardrail_catalogue() #>> '{fuel.under_fuelling,params,repeat_weeks,max}')::int;
  n int := 0;
begin
  if auth.uid() is not null then
    raise exception 'the under-fuelling observation is recorded by the scheduler, not by an athlete'
      using errcode = '42501';
  end if;
  for c in
    select distinct x.user_id
      from activity_annotations x
     where x.confirmed_at is not null and x.carbs_g is not null
       and x.created_at > now() - make_interval(weeks => v_window)
       and (p_user is null or x.user_id = p_user)
     order by x.user_id
  loop
    v := public.fuel_under_fuelling(c.user_id);
    continue when v ->> 'status' <> 'due';
    v_p := v -> 'params';
    v_old := null;
    select o.id into v_old
      from coach_observations o
     where o.user_id = c.user_id and o.status = 'open' and o.evidence ->> 'engine_rule' = 'fuel.under_fuelling'
     order by o.created_at desc, o.id
     limit 1;
    v_new := null;
    begin
      insert into coach_observations (user_id, topic, observation, recommendation, evidence, check_back_on, status)
      values (c.user_id, 'fueling',
        format('Fuelling on long runs: %s of your last %s runs of %s min or more with carbohydrate reported were under %s g/h (fuel.under_fuelling: common coaching practice, not tested in studies).',
               v ->> 'runs_under', v ->> 'runs_counted', v_p ->> 'min_run_min', v_p ->> 'under_g_per_h'),
        'An observation, never a gate: mention it once, with its tag, then resolve it. It changes no plan and no target.',
        jsonb_build_object('engine_rule', 'fuel.under_fuelling',
                           'rule_evidence', public.guardrail_rules_evidence(array['fuel.under_fuelling'])),
        null, 'open')
      returning id into v_new;
    exception when check_violation then
      -- Another writer recorded it first: the trigger re-checks under the lock.
      v_new := null;
    end;
    continue when v_new is null;
    if v_old is not null then
      perform public.resolve_coach_observation(c.user_id, v_old, 'superseded',
        'Restated by the engine: the pattern held again on newer runs.', v_new);
    end if;
    n := n + 1;
  end loop;
  return n;
end
$$;

comment on function public.observe_under_fuelling(uuid) is
  'TP-11 daily job: records fuel.under_fuelling as a coach observation for every athlete it is due for '
  '(fuel_under_fuelling), superseding an open earlier one. Returns how many were recorded. Scheduled by '
  'pg_cron as "under-fuelling"; refused from a signed-in session.';

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('under-fuelling')
      where exists (select 1 from cron.job where jobname = 'under-fuelling');
    -- 10:47 UTC: after the outcome check-back (10:41).
    perform cron.schedule('under-fuelling', '47 10 * * *', 'select public.observe_under_fuelling()');
  end if;
end
$$;

-- 8. PROTEIN: SHOWN, NEVER TRACKED -------------------------------------------------
--
-- protein.target times the latest bodyweight: g a day and g a meal, whole
-- grams, beside the g/kg band. Nothing is read but bodyweight and nothing is
-- written. No bodyweight is 'unknown', never a guess. p_model_read reads
-- v_bodyweight_model (only readings the athlete's model may use), as every
-- model-facing bodyweight digest does; the athlete's own read is v_bodyweight.
create or replace function public.protein_target(p_user uuid, p_model_read boolean default false)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_lo numeric;
  v_hi numeric;
  v_meal_lo numeric;
  v_meal_hi numeric;
  v_kg numeric;
  v_at timestamptz;
begin
  perform public.guardrail_assert_caller(p_user);
  v_lo := public.guardrail_param(p_user, 'protein.target', 'min_g_per_kg_day');
  v_hi := public.guardrail_param(p_user, 'protein.target', 'max_g_per_kg_day');
  v_meal_lo := public.guardrail_param(p_user, 'protein.target', 'meal_min_g_per_kg');
  v_meal_hi := public.guardrail_param(p_user, 'protein.target', 'meal_max_g_per_kg');
  if coalesce(p_model_read, false) then
    select b.weight_kg, b.measured_at into v_kg, v_at
      from v_bodyweight_model b
     where b.user_id = p_user and b.weight_kg is not null
     order by b.measured_at desc
     limit 1;
  else
    select b.weight_kg, b.measured_at into v_kg, v_at
      from v_bodyweight b
     where b.user_id = p_user and b.weight_kg is not null
     order by b.measured_at desc
     limit 1;
  end if;
  return jsonb_build_object(
    'rule', 'protein.target',
    'display_only', true,
    'on', public.guardrail_today(p_user),
    'g_per_kg_per_day', jsonb_build_array(v_lo, v_hi),
    'g_per_kg_per_meal', jsonb_build_array(v_meal_lo, v_meal_hi),
    'bodyweight_kg', coalesce(to_jsonb(v_kg), to_jsonb('unknown'::text)),
    'bodyweight_on', (v_at at time zone app_tz(p_user))::date,
    'g_per_day', case when v_kg is null then to_jsonb('unknown'::text)
                      else jsonb_build_array(round(v_lo * v_kg), round(v_hi * v_kg)) end,
    'g_per_meal', case when v_kg is null then to_jsonb('unknown'::text)
                       else jsonb_build_array(round(v_meal_lo * v_kg), round(v_meal_hi * v_kg)) end,
    'never_tracked', 'nutrition.no_tracking',
    'evidence', public.guardrail_evidence('protein.target'));
end
$$;

comment on function public.protein_target(uuid, boolean) is
  'protein.target for one athlete (TP-11, training-picture spec 6.3): g/kg a day and a meal, and the grams '
  'at the latest bodyweight. Display only: nothing captured, nothing stored. p_model_read uses only '
  'readings the model may see (v_bodyweight_model).';

-- 9. THE STATE DOCUMENT'S fuel FIELD, READY (spec 5.2) ---------------------------------
--
-- "Last 3 long runs: g/h, gut 0-3 or not_reported; the gut-training target if
-- active." The runs shown are the last median_runs long runs, reported or not
-- (the ones the target's median is drawn from, so no second number). A model
-- read: a run the model may not read shows its total and tap and withholds its
-- g/h; the action's g/h figures are withheld unless every run in its median may
-- be read. coach_state still says 'unknown' for fuel; reading this there is
-- the follow-up once #188 lands. get_fuelling (MCP) returns it today.
create or replace function public.coach_fuel(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_n int;
  v_runs jsonb;
  v_aa jsonb;
  v_gt jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_n := public.guardrail_param(p_user, 'fuel.gut_training', 'median_runs')::int;
  select coalesce(jsonb_agg(jsonb_build_object(
           'on', h.local_date,
           'g_per_h', case when h.carbs_g_per_h is null then to_jsonb('not_reported'::text)
                           when not h.model_eligible then to_jsonb('withheld'::text)
                           else to_jsonb(h.carbs_g_per_h) end,
           'carbs_g', coalesce(to_jsonb(h.carbs_g), to_jsonb('not_reported'::text)),
           'gut_0_3', coalesce(to_jsonb(h.gi_symptoms), to_jsonb('not_reported'::text)))
           order by h.started_at desc, h.activity_id), '[]'::jsonb)
    into v_runs
    from (select f.activity_id, f.started_at, f.local_date, f.carbs_g, f.carbs_g_per_h, f.gi_symptoms, f.model_eligible
            from v_fuel_history f
           where f.user_id = p_user and f.long_run and f.started_at <= now()
           order by f.started_at desc, f.activity_id
           limit v_n) h;

  v_aa := public.guardrail_allowed_actions(p_user, 'fuel', '{}'::jsonb);
  if jsonb_array_length(v_aa -> 'held') > 0 then
    v_gt := jsonb_build_object('held', (select jsonb_agg(jsonb_build_object('rule', h.value ->> 'rule', 'outcome', h.value ->> 'outcome'))
                                          from jsonb_array_elements(v_aa -> 'held') h));
  elsif jsonb_array_length(v_aa -> 'actions') = 0 then
    v_gt := to_jsonb('none'::text);
  else
    select jsonb_build_object(
             'race_on', a.value -> 'race' -> 'event_on',
             'race_km', a.value -> 'race' -> 'distance_km',
             'days_to_race', a.value -> 'race' -> 'days_to_race',
             'median_n', a.value -> 'median_n',
             'from_g_per_h', case when (a.value ->> 'model_eligible')::boolean then a.value -> 'from_g_per_h'
                                  else to_jsonb('withheld'::text) end,
             'last_gut_0_3', coalesce(nullif(a.value -> 'basis' -> 'last_long_run' -> 'gi_symptoms', 'null'::jsonb),
                                      to_jsonb('not_reported'::text)),
             'ceiling_g_per_h', a.value -> 'ceiling_g_per_h',
             'ceiling_from', a.value -> 'ceiling_from',
             'actions', (select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                                  'id', x.value ->> 'id',
                                  'move', x.value ->> 'move',
                                  'target_g_per_h', case when (x.value ->> 'model_eligible')::boolean then x.value -> 'target_g_per_h'
                                                         else to_jsonb('withheld'::text) end,
                                  'default', case when (x.value ->> 'default')::boolean then true end,
                                  'bounded_by', x.value -> 'bounded_by')) order by x.n)
                           from jsonb_array_elements(v_aa -> 'actions') with ordinality x(value, n)))
      into v_gt
      from jsonb_array_elements(v_aa -> 'actions') with ordinality a(value, n)
     where a.n = 1;
  end if;
  return jsonb_build_object('long_runs', v_runs, 'gut_training', v_gt);
end
$$;

comment on function public.coach_fuel(uuid) is
  'The coach state''s fuel field (training-picture spec 5.2, TP-11): the last median_runs long runs (g/h, '
  'total and gut tap, or not_reported) and the gut-training actions when active. A model read: g/h is '
  'withheld for a run the model may not read.';

-- 10. GRANTS --------------------------------------------------------------------------
--
-- As the other engine reads: invoker, anon nothing, the signed-in athlete
-- about themselves (guardrail_assert_caller) and the service role (the MCP
-- server, which passes db.ownerId). The pure gr_* functions and
-- observation_cites_under_fuelling read no table and keep the default grants,
-- like every gr_*. The job is the scheduler's and an operator's only; the
-- trigger function is called by nobody.
do $$
declare
  f text;
begin
  foreach f in array array['fuel_under_fuelling(uuid)', 'protein_target(uuid, boolean)', 'coach_fuel(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
revoke all on function public.observe_under_fuelling(uuid) from public, anon, authenticated;
grant execute on function public.observe_under_fuelling(uuid) to service_role;
revoke all on function public.guard_under_fuelling_observation() from public, anon, authenticated;
