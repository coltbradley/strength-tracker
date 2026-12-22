// Records what the REAL views answer a signed-in account, beside the rows
// `sync_pull` gives that account's device, for the local views in
// native/StrengthStore (LocalViews.swift, ST-167). The Swift tests put the rows
// in a store and hold every local view to these answers.
//
// The clock is set, not read: PGlite takes the time from Date.now, so `now()`,
// every default and every trigger's stamp follow `clock.at`. That is what lets
// a view be asked one second before and after an account's midnight, and makes
// two recordings of one schema byte for byte equal.
//
// The recording holds made-up users only.
import { bootChain } from "./pglite-chain.mjs";
import { A, B, pgliteAdapter } from "./sync-harness.mjs";
import { GROUPS } from "./sync-pull-fixtures.mjs";

/** The views with a local port. The Swift test fails if its list differs. */
export const PORTED = [
  "v_live_sets", "v_session_set_counts", "v_bodyweight",
  "v_plan_workouts", "v_resolved_prescriptions",
  "v_live_activities",
  "v_phase_state", "v_phase_transition_proposals",
  "v_disruptions", "v_disruption_proposals", "v_injury_proposals",
  "v_adaptation_proposals", "v_active_adaptations", "v_active_guardrail_overrides",
  "v_race_debrief_proposals", "v_cycle_screen",
  "v_activity_annotations", "v_activity_annotation_proposals", "v_race_debriefs",
];

const id = (n) => (u) => `${String(n).padStart(8, "0")}-0000-4000-8000-${u === A ? "0000000000a1" : "0000000000b2"}`;

/** Both accounts get the same rows, so a read that crossed over would show. */
function history(u) {
  const i = (n) => `'${id(n)(u)}'`;
  const U = `'${u}'`;
  const custom = u === A ? "Custom_A" : "Custom_B";
  const others = u === A ? "Custom_B" : "Custom_A";
  const evidence = `'{"as_of": "2026-12-01", "items": [{"source": "v_training_gaps", "side": "strength", "days_since": 3}]}'`;
  return [
    // --- a season that was replaced, then the live one
    ["2026-10-01T15:00:00Z", `
      insert into training_plans (id, user_id, objective, starts_on, ends_on, confirmed_at) values (${i(100)}, ${U}, 'Old season', '2026-10-01', '2027-06-30', now());
      insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on, modality) values (${i(110)}, ${U}, ${i(100)}, 0, 'Old base', '2026-10-01', '2027-06-30', 'both');
      insert into phase_transitions (id, user_id, plan_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(120)}, ${U}, ${i(100)}, ${i(110)}, 'start', '2026-10-01', 'athlete', now());
      insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, proposed_by, confirmed_at) values (${i(121)}, ${U}, ${i(100)}, ${i(110)}, ${i(110)}, 'extend', '2026-10-20', '2027-07-30', 'coach', null)`],
    ["2026-11-01T15:00:00Z", `
      update training_plans set superseded_at = now() where id = ${i(100)};
      insert into training_plans (id, user_id, objective, starts_on, ends_on) values (${i(101)}, ${U}, 'This season', '2026-11-01', '2027-06-30');
      insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on, modality, kind) values
        (${i(111)}, ${U}, ${i(101)}, 0, 'Accumulation', '2026-11-02', '2026-11-29', 'strength', 'accumulation'),
        (${i(112)}, ${U}, ${i(101)}, 1, 'Intensification', '2026-11-30', '2027-01-10', 'strength', 'intensification'),
        (${i(113)}, ${U}, ${i(101)}, 2, 'Running base', '2026-11-02', '2027-01-10', 'running', 'base'),
        (${i(114)}, ${U}, ${i(101)}, 3, 'Bridge', '2027-01-11', '2027-03-31', 'both', 'bridge')`],
    ["2026-11-02T15:00:00Z", `
      insert into phase_transitions (id, user_id, plan_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(122)}, ${U}, ${i(101)}, ${i(111)}, 'start', '2026-11-02', 'athlete', now());
      insert into phase_transitions (id, user_id, plan_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(123)}, ${U}, ${i(101)}, ${i(113)}, 'start', '2026-11-02', 'athlete', now())`],

    // --- the library, a plan and its training maxes
    ["2026-11-03T15:00:00Z", `
      insert into programs (id, user_id, name, confirmed_at) values (${i(200)}, ${U}, 'Block 1', now());
      insert into programs (id, user_id, name) values (${i(201)}, ${U}, 'Not approved yet');
      insert into programs (id, user_id, name, confirmed_at, discarded_at) values (${i(202)}, ${U}, 'Binned', now(), now());
      insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date, notes, plan_note, is_template, skipped_at, discarded_at) values
        (${i(210)}, ${U}, ${i(200)}, 0, 'Lower', '2026-12-07', 'from the coach', 'my own note', false, null, null),
        (${i(211)}, ${U}, ${i(200)}, 1, 'Upper', '2026-12-08', null, null, false, null, null),
        (${i(212)}, ${U}, ${i(200)}, 2, 'Nothing in it yet', '2026-12-10', null, null, false, null, null),
        (${i(213)}, ${U}, ${i(200)}, 3, 'Skipped', '2026-12-04', null, null, false, now(), null),
        (${i(214)}, ${U}, ${i(200)}, 4, 'No date', null, null, null, false, null, null),
        (${i(215)}, ${U}, ${i(200)}, 5, 'A template', null, null, null, true, null, null),
        (${i(216)}, ${U}, ${i(200)}, 6, 'Discarded day', '2026-12-09', null, null, false, null, now()),
        (${i(217)}, ${U}, ${i(201)}, 0, 'In a proposal', '2026-12-09', null, null, false, null, null),
        (${i(218)}, ${U}, ${i(202)}, 0, 'In a binned program', '2026-12-09', null, null, false, null, null);
      insert into training_maxes (id, user_id, exercise_id, value_kg, effective_date) values
        (${i(230)}, ${U}, 'Barbell_Squat', 145, '2026-11-01'),
        (${i(231)}, ${U}, 'Barbell_Squat', 150, '2026-12-01'),
        (${i(232)}, ${U}, 'Barbell_Squat', 152.5, '2026-12-08'),
        (${i(233)}, ${U}, 'Barbell_Squat', 160, '2027-03-15'),
        (${i(234)}, ${U}, 'Barbell_Bench', 100.1, '2026-11-01');
      insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg, load_pct_tm, rest_seconds, notes, superset_group, load_entry, set_type, section, tracking, entered_load, entered_unit, role, target_rpe) values
        -- 67.5% of 150, then 152.5, then 160: the max in force on the account's day
        (${i(220)}, ${U}, ${i(210)}, 'Barbell_Squat', 0, 3, 5, 5, null, 67.5, 180, 'brace', null, null, 'working', null, 'reps', null, null, 'primary', 8.5),
        -- exactly half a tenth (50.05), and a load half way between two plates
        (${i(221)}, ${U}, ${i(210)}, 'Barbell_Bench', 1, 3, 5, 8, null, 50, null, null, 1, null, 'working', null, 'reps', null, null, 'accessory', null),
        (${i(222)}, ${U}, ${i(210)}, '${custom}', 2, 1, 5, 8, 101.25, null, 90, null, 1, 'total', 'warmup', 'Finisher', 'reps', 101.25, 'kg', null, null),
        -- a percentage of a max nobody set, and no load at all: unknown, not zero
        (${i(223)}, ${U}, ${i(211)}, '${custom}', 0, 3, 5, 5, null, 80, null, null, null, null, 'working', null, 'reps', null, null, null, null),
        (${i(224)}, ${U}, ${i(211)}, 'Barbell_Bench', 1, 3, 1, 1, null, null, null, null, null, null, 'working', null, 'time', null, null, null, null),
        -- typed in pounds, and more digits than a tenth
        (${i(225)}, ${U}, ${i(211)}, 'Barbell_Squat', 2, 3, 5, 5, 61.23, null, null, null, null, 'per_side', 'working', null, 'reps', 67.5, 'lb', null, null),
        -- an exercise this account cannot see: counted in the day, not listed
        (${i(226)}, ${U}, ${i(211)}, '${others}', 3, 3, 5, 5, 40, null, null, null, null, null, 'working', null, 'reps', null, null, null, null),
        (${i(227)}, ${U}, ${i(215)}, 'Barbell_Squat', 0, 3, 5, 5, 90, null, null, null, null, null, 'working', null, 'reps', null, null, null, null),
        (${i(228)}, ${U}, ${i(216)}, 'Barbell_Squat', 0, 3, 5, 5, 90, null, null, null, null, null, 'working', null, 'reps', null, null, null, null),
        (${i(229)}, ${U}, ${i(218)}, 'Barbell_Squat', 0, 3, 5, 5, 90, null, null, null, null, null, 'working', null, 'reps', null, null, null, null),
        (${i(219)}, ${U}, ${i(217)}, 'Barbell_Squat', 0, 3, 5, 5, 90, null, null, null, null, null, 'working', null, 'reps', null, null, null, null)`],

    // --- the running phase extended, before it is repeated below: a repeat
    // starts it again, so this end date no longer counts then
    ["2026-11-20T15:00:00Z", `insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, proposed_by, confirmed_at) values (${i(131)}, ${U}, ${i(101)}, ${i(113)}, ${i(113)}, 'extend', '2026-11-20', '2027-01-31', 'athlete', now())`],

    // --- the training record
    ["2026-12-02T18:00:00Z", `
      insert into sessions (id, user_id, planned_workout_id, started_at, ended_at, bodyweight_kg) values
        (${i(300)}, ${U}, ${i(210)}, '2026-12-01T17:00:00Z', '2026-12-01T18:10:00.5Z', 80.55),
        (${i(301)}, ${U}, null, '2026-12-02T17:00:00Z', null, 80.25),
        (${i(302)}, ${U}, null, '2026-11-20T17:00:00Z', '2026-11-20T18:00:00Z', 79),
        (${i(303)}, ${U}, null, '2026-11-21T17:00:00Z', '2026-11-21T18:00:00Z', null),
        (${i(304)}, ${U}, null, '2026-11-22T17:00:00Z', '2026-11-22T18:00:00Z', null);
      insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rest_seconds_actual, performed_at, load_entry, rpe, duration_seconds, entered_load, entered_unit) values
        (${i(310)}, ${U}, ${i(300)}, 'Barbell_Squat', ${i(220)}, 0, 'warmup', 60, 5, null, '2026-12-01T17:05:00Z', null, null, null, null, null),
        (${i(311)}, ${U}, ${i(300)}, 'Barbell_Squat', ${i(220)}, 1, 'working', 1010, 5, 120, '2026-12-01T17:10:00Z', 'total', 8.5, null, 1010, 'kg'),
        (${i(312)}, ${U}, ${i(300)}, 'Barbell_Squat', ${i(220)}, 2, 'working', 101, 0, 180, '2026-12-01T17:15:00Z', 'total', null, null, 101, 'kg'),
        (${i(313)}, ${U}, ${i(300)}, '${custom}', null, 3, 'working', 0, 0, null, '2026-12-01T17:20:00Z', null, null, 45, null, null),
        (${i(314)}, ${U}, ${i(301)}, 'Barbell_Bench', null, 0, 'working', 61.23, 8, null, '2026-12-02T17:10:00Z', 'per_side', 7, null, 67.5, 'lb'),
        (${i(315)}, ${U}, ${i(302)}, 'Barbell_Bench', null, 0, 'working', 50, 8, null, '2026-11-20T17:10:00Z', null, null, null, null, null),
        (${i(316)}, ${U}, ${i(303)}, 'Barbell_Bench', null, 0, 'working', 50, 8, null, '2026-11-21T17:10:00Z', null, null, null, null, null);
      -- a correction: the void, and the set again at the same index and time
      insert into set_voids (set_id, user_id) values (${i(311)}, ${U});
      insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, rest_seconds_actual, performed_at, load_entry, rpe, entered_load, entered_unit) values
        (${i(317)}, ${U}, ${i(300)}, 'Barbell_Squat', ${i(220)}, 1, 'working', 101, 5, 120, '2026-12-01T17:10:00Z', 'total', 8.5, 101, 'kg');
      -- a session whose only set was withdrawn
      insert into set_voids (set_id, user_id) values (${i(316)}, ${U});
      -- one with sets, discarded before the trigger that now refuses that
      alter table sessions disable trigger sessions_prevent_discard_with_sets;
      update sessions set discarded_at = now() where id = ${i(302)};
      alter table sessions enable trigger sessions_prevent_discard_with_sets;
      insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, source_device) values
        (${i(320)}, ${U}, '2026-12-01T06:30:00Z', 80.4, 'manual', null);
      -- a scale's weight comes from the sync, which has no auth.uid()
      select set_config('app.user_id', '', true);
      insert into bodyweight_log (id, user_id, measured_at, weight_kg, origin, source_device) values
        (${i(321)}, ${U}, '2026-12-02T06:30:00.25Z', 80.35, 'garmin_api', 'Scale')`],

    // --- the coach's proposals and the athlete's answers
    ["2026-12-03T15:00:00Z", `
      insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(124)}, ${U}, ${i(101)}, ${i(111)}, ${i(112)}, 'advance', '2026-12-01', 'athlete', now());
      insert into symptom_episodes (id, user_id, body_region, side, opened_on, closed_on, proposed_by, confirmed_at, note) values
        (${i(400)}, ${U}, 'achilles', 'left', '2026-11-20', null, 'athlete', now(), null),
        (${i(401)}, ${U}, 'knee', 'right', '2026-12-01', null, 'coach', null, 'said it aches on stairs'),
        (${i(402)}, ${U}, 'hip', null, '2026-11-01', '2026-11-20', 'coach', null, null),
        (${i(403)}, ${U}, 'back', null, '2026-11-01', null, 'coach', null, null);
      update symptom_episodes set dismissed_at = now() where id = ${i(403)};
      insert into disruptions (id, user_id, kind, starts_on, ends_on, fever_days, episode_id, note, proposed_by, confirmed_at) values
        (${i(410)}, ${U}, 'illness', '2026-11-10', '2026-11-12', 1, null, 'flu', 'athlete', now()),
        (${i(411)}, ${U}, 'injury', '2026-12-01', null, null, ${i(400)}, null, 'athlete', now()),
        (${i(412)}, ${U}, 'travel', '2026-12-05', '2026-12-09', null, null, 'work trip', 'coach', null),
        (${i(413)}, ${U}, 'stress', '2026-11-25', null, null, null, null, 'coach', null);
      update disruptions set dismissed_at = now() where id = ${i(413)};
      insert into adaptation_proposals (id, user_id, kind, modality, exercise_id, phase_id, disruption_id, starts_on, ends_on, change, explanation, evidence, guardrail, proposed_by, confirmed_at) values
        -- its last day is the 7th
        (${i(420)}, ${U}, 'deload', 'strength', null, ${i(112)}, null, '2026-12-01', '2026-12-07', '{"volume_pct": -40, "intensity": "held"}', 'Tired.', ${evidence}, '{"status": "passed"}', 'athlete', now()),
        -- its first day is the 8th
        (${i(421)}, ${U}, 'load_adjustment', 'strength', 'Barbell_Squat', null, null, '2026-12-08', '2026-12-14', '{"load_pct": -7.50}', 'Squat stalled.', ${evidence}, '{"status": "warned"}', 'athlete', now()),
        -- 14 days ahead on the 7th, and on the 8th
        (${i(422)}, ${U}, 'volume_adjustment', 'both', null, null, null, '2026-12-21', '2026-12-28', '{"volume_pct": 10}', 'More room.', ${evidence}, '{"status": "passed"}', 'athlete', now()),
        (${i(423)}, ${U}, 'volume_adjustment', 'both', null, null, null, '2026-12-22', '2026-12-29', '{"volume_pct": 10}', 'More room.', ${evidence}, '{"status": "passed"}', 'athlete', now()),
        (${i(424)}, ${U}, 'illness_swap', 'running', null, null, ${i(410)}, '2026-12-05', '2026-12-07', '{"easy_days": 3}', 'After flu.', ${evidence}, '{"status": "passed"}', 'coach', null),
        (${i(425)}, ${U}, 'deload', 'strength', null, null, null, '2026-12-05', '2026-12-20', '{"volume_pct": -30}', 'Not wanted.', ${evidence}, '{"status": "passed"}', 'coach', null);
      update adaptation_proposals set dismissed_at = now() where id = ${i(425)};
      insert into guardrail_overrides (id, user_id, rule_key, phase_id, value, reason) values
        (${i(430)}, ${U}, 'quality_cap', null, '{"per_week": 3}', 'race week'),
        (${i(431)}, ${U}, 'quality_cap', ${i(113)}, '{"per_week": 2}', 'a mistake');
      insert into guardrail_overrides (id, user_id, rule_key, reason, revokes_id) values (${i(432)}, ${U}, 'quality_cap', 'took it back', ${i(431)});
      ${u === A
        // 100 days before the 7th, twice the typical length: a referral on the 8th
        ? `insert into cycle_context (user_id, status, typical_length_days) values (${U}, 'irregular_known', 50);
           insert into cycle_events (id, user_id, kind, local_date) values
             (${i(440)}, ${U}, 'period_start', '2026-08-29'), (${i(441)}, ${U}, 'period_start', '2026-07-01'), (${i(442)}, ${U}, 'spotting', '2026-11-30')`
        // no length said and no period logged: unknown, and no referral
        : `insert into cycle_context (user_id, status) values (${U}, 'natural')`}`],

    // --- endurance
    ["2026-12-04T15:00:00Z", `
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m, avg_hr, name) values
        (${i(500)}, ${U}, 'garmin', 'g1-${u}', 'trail_run', '2026-12-03T14:00:00Z', 3600, 3500, 10000.5, 250, null, 150, 'No descent known'),
        (${i(501)}, ${U}, 'manual', 'm1-${u}', 'run', '2026-12-02T14:00:00Z', 1800, null, null, null, null, null, null),
        (${i(502)}, ${U}, 'manual', 'm2-${u}', 'run', '2026-12-01T14:00:00Z', 1800, null, 5000, 0, 0, null, 'Binned');
      update activities set discarded_at = now() where id = ${i(502)};
      -- the same run from a second source, hidden: a note, a proposal and a race on it
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s) values (${i(503)}, ${U}, 'strava', 's1-${u}', 'trail_run', '2026-12-03T14:00:10Z', 3600);
      insert into activity_annotations (id, user_id, activity_id, carbs_g, proposed_by, confirmed_at) values (${i(510)}, ${U}, ${i(503)}, 60, 'athlete', now());
      insert into activity_annotations (id, user_id, activity_id, fluid_ml, proposed_by, confirmed_at) values (${i(511)}, ${U}, ${i(503)}, 500, 'coach', null);
      insert into events (id, user_id, kind, name, event_on, priority, distance_km, activity_id) values
        (${i(520)}, ${U}, 'race', 'Winter 10k', '2026-12-03', 'B', 10, ${i(503)}),
        (${i(521)}, ${U}, 'race', 'Autumn half', '2026-10-10', 'B', 21.1, null),
        (${i(522)}, ${U}, 'race', 'Called off', '2026-11-10', 'C', 10, null);
      insert into race_debriefs (id, user_id, event_id, finish_s, proposed_by, confirmed_at, lessons) values (${i(530)}, ${U}, ${i(520)}, 2700, 'athlete', now(), 'start slower');
      insert into race_debriefs (id, user_id, event_id, outcome, stopped_at_km, temperature_c, conditions, proposed_by, confirmed_at) values (${i(531)}, ${U}, ${i(521)}, 'dnf', 17.25, -3.5, 'ice', 'coach', null);
      insert into race_debriefs (id, user_id, event_id, finish_s, proposed_by, confirmed_at) values (${i(532)}, ${U}, ${i(521)}, 6000, 'coach', null), (${i(533)}, ${U}, ${i(522)}, 2800, 'coach', null);
      update race_debriefs set dismissed_at = now() where id = ${i(532)};
      update events set discarded_at = now() where id = ${i(522)}`],

    // --- notes and races on runs that are, or become, hidden copies
    ["2026-12-05T15:00:00Z", `
      insert into gear (id, user_id, kind, name) values (${i(540)}, ${U}, 'shoe', 'Trail shoe');
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, moving_s) values
        (${i(504)}, ${U}, 'manual', 'm4-${u}', 'run', '2026-11-25T14:00:00Z', 6400, null),
        (${i(505)}, ${U}, 'manual', 'm5-${u}', 'trail_run', '2026-11-14T06:00:00Z', 96000, null),
        (${i(506)}, ${U}, 'manual', 'm6-${u}', 'run', '2026-11-28T14:00:00Z', 5400, 5000),
        (${i(507)}, ${U}, 'manual', 'm7-${u}', 'run', '2026-11-29T14:00:00Z', 5500, 5100),
        (${i(508)}, ${U}, 'manual', 'm8-${u}', 'hike', '2026-11-27T14:00:00Z', 7200, 0),
        (${i(509)}, ${U}, 'manual', 'm9-${u}', 'run', '2026-11-26T14:00:00Z', 1800, null);
      insert into activity_annotations (id, user_id, activity_id, carbs_g, sodium_mg, fluid_ml, gear_id, hr_source, note, gi_symptoms, proposed_by, confirmed_at) values
        -- 33.75 an hour exactly, and 15.75: SQL rounds the first down and the second up
        (${i(512)}, ${U}, ${i(504)}, 60, 0, null, ${i(540)}, 'wrist', 'warm', 0, 'athlete', now()),
        (${i(513)}, ${U}, ${i(505)}, 420, 9999, 7000, null, 'chest_strap', null, 2, 'athlete', now()),
        -- no time moving: the amount is known, the rate is not
        (${i(514)}, ${U}, ${i(508)}, 30, null, null, null, null, null, null, 'athlete', now()),
        -- discarded since: no fact, and a proposal on it still waits
        (${i(515)}, ${U}, ${i(502)}, 30, null, null, null, null, null, null, 'athlete', now());
      insert into activity_annotations (id, user_id, activity_id, note, proposed_by, confirmed_at) values
        (${i(516)}, ${U}, ${i(502)}, 'said it was hot', 'coach', null),
        (${i(517)}, ${U}, ${i(504)}, 'not what I said', 'coach', null),
        (${i(542)}, ${U}, ${i(501)}, 'the only word on this run', 'coach', null);
      -- withdrawn, with nothing in its place
      insert into activity_annotations (id, user_id, activity_id, note, proposed_by, confirmed_at) values (${i(543)}, ${U}, ${i(509)}, 'wrong run', 'athlete', now());
      update activity_annotations set superseded_at = now() where id = ${i(543)};
      update activity_annotations set dismissed_at = now() where id = ${i(517)};
      -- two copies of one run, each with a note before anybody knew
      insert into activity_annotations (id, user_id, activity_id, carbs_g, proposed_by, confirmed_at) values (${i(518)}, ${U}, ${i(507)}, 40, 'athlete', now())`],
    ["2026-12-05T15:10:00Z", `insert into activity_annotations (id, user_id, activity_id, carbs_g, proposed_by, confirmed_at) values (${i(519)}, ${U}, ${i(506)}, 45, 'athlete', now())`],
    ["2026-12-05T15:20:00Z", `
      -- revised: the first is history
      insert into activity_annotations (id, user_id, activity_id, carbs_g, sodium_mg, fluid_ml, gear_id, hr_source, note, gi_symptoms, proposed_by, confirmed_at) values (${i(541)}, ${U}, ${i(505)}, 420, 10000, 7100, null, 'chest_strap', 'second thoughts', 2, 'athlete', now());
      insert into events (id, user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m, terrain, activity_id) values
        (${i(523)}, ${U}, 'race', 'Hundred', '2026-11-14', 'A', 160.9, 6000, null, 'trail', ${i(505)}),
        (${i(524)}, ${U}, 'race', 'On a binned run', '2026-12-01', 'C', 5, null, null, null, ${i(502)}),
        (${i(528)}, ${U}, 'race', 'On a copy of a copy', '2026-11-27', 'C', 5, null, null, null, ${i(508)}),
        (${i(525)}, ${U}, 'race', 'Moved to the 8th', '2026-12-02', 'C', 5, null, null, null, null),
        (${i(526)}, ${U}, 'race', 'Not a race after all', '2026-12-02', 'C', 5, null, null, null, null),
        (${i(527)}, ${U}, 'race', 'Struck off', '2026-12-02', 'C', 5, null, null, null, null);
      insert into race_debriefs (id, user_id, event_id, finish_s, carbs_g, sodium_mg, fluid_ml, proposed_by, confirmed_at) values
        (${i(534)}, ${U}, ${i(523)}, 90000, 400, null, null, 'athlete', now()),
        (${i(536)}, ${U}, ${i(524)}, 6400, 60, 0, 60, 'athlete', now()),
        (${i(544)}, ${U}, ${i(528)}, 7200, null, 750, 1001, 'athlete', now()),
        (${i(537)}, ${U}, ${i(525)}, 1500, null, null, null, 'athlete', now()),
        (${i(538)}, ${U}, ${i(526)}, 1500, null, null, null, 'athlete', now()),
        (${i(539)}, ${U}, ${i(527)}, 1500, null, null, null, 'athlete', now());
      insert into race_debriefs (id, user_id, event_id, finish_s, carbs_g, sodium_mg, fluid_ml, splits, proposed_by, confirmed_at) values
        (${i(535)}, ${U}, ${i(523)}, 96000, 420, 10000, 7100, '[{"label": "Halfway", "elapsed_s": 40000}]', 'athlete', now());
      update events set event_on = '2026-12-08' where id = ${i(525)};
      update events set kind = 'strength_test', distance_km = null, exercise_id = 'Barbell_Squat' where id = ${i(526)};
      update events set discarded_at = now() where id = ${i(527)}`],
    // The sync's work, which has no auth.uid(): 506 is a copy of 507; 508 of
    // 506, a chain the server never makes and never follows twice.
    ["2026-12-05T15:30:00Z", `
      select set_config('app.user_id', '', true);
      update activities set duplicate_of = ${i(507)} where id = ${i(506)};
      update activities set duplicate_of = ${i(506)} where id = ${i(508)}`],

    // --- one phase extended twice on one day, and changes of phase to come
    ["2026-12-07T18:00:00Z", `insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, proposed_by, confirmed_at) values (${i(129)}, ${U}, ${i(101)}, ${i(112)}, ${i(112)}, 'extend', '2026-12-07', '2027-01-17', 'athlete', now())`],
    ["2026-12-07T18:30:00Z", `insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, revised_ends_on, proposed_by, confirmed_at) values
        (${i(125)}, ${U}, ${i(101)}, ${i(112)}, ${i(112)}, 'extend', '2026-12-07', '2027-01-24', 'athlete', now()),
        (${i(130)}, ${U}, ${i(101)}, ${i(112)}, ${i(112)}, 'extend', '2026-12-07', '2027-01-24', 'athlete', now())`],
    ["2026-12-07T19:00:00Z", `
      insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, reason, snapshot, proposed_by, confirmed_at) values (${i(126)}, ${U}, ${i(101)}, ${i(113)}, ${i(113)}, 'repeat', '2026-12-08', 'too few easy weeks', '{"source": "coach_proposal", "weeks": 2.50}', 'coach', null);
      insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(127)}, ${U}, ${i(101)}, ${i(112)}, ${i(114)}, 'advance', '2026-12-06', 'coach', null);
      update phase_transitions set dismissed_at = now() where id = ${i(127)}`],
    ["2026-12-07T19:30:00Z", `insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, proposed_by, confirmed_at) values (${i(128)}, ${U}, ${i(101)}, ${i(112)}, ${i(114)}, 'advance', '2027-03-15', 'athlete', now())`],
  ];
}

/** What a day later changes: answers to the proposals, more corrections, rows
 *  that leave, and a move to another time zone. */
function later(u) {
  const i = (n) => `'${id(n)(u)}'`;
  const U = `'${u}'`;
  return [
    ["2026-12-08T08:00:00Z", `
      update symptom_episodes set confirmed_at = now() where id = ${i(401)};
      update disruptions set confirmed_at = now() where id = ${i(412)};
      update disruptions set ends_on = '2026-12-06' where id = ${i(411)};
      update adaptation_proposals set dismissed_at = now() where id = ${i(424)};
      update phase_transitions set confirmed_at = now() where id = ${i(126)};
      update race_debriefs set confirmed_at = now() where id = ${i(531)};
      insert into guardrail_overrides (id, user_id, rule_key, reason, revokes_id) values (${i(433)}, ${U}, 'quality_cap', 'done racing', ${i(430)});
      -- the correction corrected: the same index a third time
      insert into set_voids (set_id, user_id) values (${i(317)}, ${U});
      insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at) values
        (${i(318)}, ${U}, ${i(300)}, 'Barbell_Squat', ${i(220)}, 1, 'working', 102.5, 5, '2026-12-01T17:10:00Z');
      update sessions set ended_at = now() where id = ${i(301)};
      update sessions set discarded_at = now() where id = ${i(304)};
      delete from bodyweight_log where id = ${i(320)};
      delete from planned_workouts where id = ${i(215)};
      update planned_workouts set discarded_at = now() where id = ${i(212)};
      update planned_workouts set skipped_at = null where id = ${i(213)};
      update programs set confirmed_at = now() where id = ${i(201)};
      update activities set discarded_at = now() where id = ${i(501)};
      insert into training_maxes (id, user_id, exercise_id, value_kg, effective_date) values (${i(235)}, ${U}, 'Barbell_Bench', 105, '2026-12-09')`],
    // another copy counts now, and one was no copy at all
    ["2026-12-08T08:30:00Z", `
      select set_config('app.user_id', '', true);
      update activities set duplicate_of = null where id in (${i(506)}, ${i(508)});
      update activities set duplicate_of = ${i(506)} where id = ${i(507)}`],
    ["2026-12-08T09:00:00Z", u === A
      ? `insert into user_config (user_id, tz) values (${U}, 'Europe/Oslo') on conflict (user_id) do update set tz = excluded.tz;
         update cycle_context set status = 'hormonal_contraception' where user_id = ${U}`
      // 91 days before the 8th in Tokyo; 90 is the limit without a length
      : `insert into cycle_events (id, user_id, kind, local_date) values (${i(443)}, ${U}, 'period_start', '2026-09-08')`],
  ];
}

/** A second before midnight, and midnight: Denver in December and on the day
 *  after its clocks change, then Tokyo, which B gets from app_config. */
const FIRST = ["2026-12-07T14:59:59Z", "2026-12-07T15:00:00Z", "2026-12-08T06:59:59Z", "2026-12-08T07:00:00Z", "2027-03-15T05:59:59Z", "2027-03-15T06:00:00Z"];
/** Tokyo's again, then Oslo's, where A is by then. */
const SECOND = ["2026-12-08T14:59:59Z", "2026-12-08T15:00:00Z", "2026-12-08T22:59:59Z", "2026-12-08T23:00:00Z"];

export async function recordLocalViews() {
  const realNow = Date.now;
  const clock = { at: "2026-10-01T12:00:00Z" };
  Date.now = () => Date.parse(clock.at);
  let db;
  try {
    ({ db } = await bootChain({ platformTableGrants: true }));
    const a = pgliteAdapter(db);
    const run = async (u, steps) => {
      for (const [at, sql] of steps) {
        clock.at = at;
        // As the athlete where a guard asks who confirms (auth.uid()).
        await db.exec(`begin; select set_config('app.user_id', '${u}', true); ${sql}; commit`);
      }
    };
    await db.exec(`
      insert into auth.users (id, email) values ('${A}', 'a@example.test'), ('${B}', 'b@example.test');
      insert into exercises (id, name, source, equipment) values
        ('Barbell_Squat', 'Barbell Squat', 'free-exercise-db', 'barbell'), ('Barbell_Bench', 'Barbell Bench Press', 'free-exercise-db', 'barbell'),
        ('Custom_A', 'A''s press', 'custom', 'machine'), ('Custom_B', 'B''s row', 'custom', 'machine');
      insert into exercise_owners (exercise_id, user_id) values ('Custom_A', '${A}'), ('Custom_B', '${B}');
      insert into user_config (user_id, tz) values ('${A}', 'America/Denver');
      update app_config set value = 'Asia/Tokyo' where key = 'tz'`);

    const cursors = new Map([A, B].map((u) => [u, new Map(GROUPS.map(([g]) => [g, "{}"]))]));
    const scenarios = [];
    const record = async (name, owner, moments) => {
      const pages = [];
      for (const [group, streams] of GROUPS) {
        // A page the size of the group, with a cursor that says nothing: the
        // real one holds this database's transaction ids (sync-pull.json has those).
        const [{ page, cursor, done }] = await a.withUser(owner, (q) => q(`
          select jsonb_set(p, '{cursor}', '{"w": "0"}')::text page, (p -> 'cursor')::text "cursor", p -> 'done' done
            from public.sync_pull($1::jsonb, 5000, $2::text[]) p`, [cursors.get(owner).get(group), streams]));
        if (!done) throw new Error(`${name}: ${group} did not fit in one page`);
        cursors.get(owner).set(group, cursor);
        pages.push({ group, streams, page });
      }
      const answers = [];
      for (const at of moments) {
        clock.at = at;
        const views = {};
        for (const view of PORTED)
          views[view] = (await a.withUser(owner, (q) => q(`select to_jsonb(v)::text r from public.${view} v`))).map((x) => x.r).sort().map((r) => JSON.parse(r));
        answers.push({ at, views });
      }
      scenarios.push({ name, owner, pages, answers });
    };

    for (const u of [A, B]) await run(u, history(u));
    clock.at = "2026-12-07T20:00:00Z";
    await record("a whole history", A, FIRST);
    await record("another account with the same history", B, FIRST);
    clock.at = "2026-12-08T08:00:00Z";
    for (const u of [A, B]) await run(u, later(u));
    clock.at = "2026-12-08T10:00:00Z";
    await record("a day later, in another time zone", A, SECOND);
    await record("the other account a day later", B, SECOND);
    await run(B, [["2026-12-08T11:00:00Z", `update cycle_context set status = 'not_tracking' where user_id = '${B}'`]]);
    await record("the other account stops tracking its cycle", B, ["2026-12-08T12:00:00Z"]);
    return { ported: PORTED, scenarios };
  } finally {
    Date.now = realNow;
    await db?.close();
  }
}
