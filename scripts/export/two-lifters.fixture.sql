-- Two lifters with a row in every table the personal export reads (ST-189).
--
-- Test fixture only: run by scripts/export/personal-export.test.mjs in PGlite
-- and by scripts/backup/seed-drill-source.mjs against a LOCAL `supabase start`
-- stack. Never against a hosted project. It writes sets and sessions directly,
-- which no app path may do; that is why it lives under scripts/ and creates
-- its helpers in a schema of its own (export_fixture), never in public.
--
--   select export_fixture.seed('<uuid>', 'a');   -- one lifter, tag 'a'
--
-- Every id is md5(tag || key), so two tags never collide and a re-run of the
-- same tag fails on the first primary key rather than doubling rows.

create schema if not exists export_fixture;

create or replace function export_fixture.id(k text) returns uuid
  language sql immutable set search_path = pg_catalog as $$ select md5(k)::uuid $$;

create or replace function export_fixture.seed(u uuid, tag text) returns void
  language plpgsql
  set search_path = public, pg_temp
as $$
declare
  ex   text := 'Export_Fixture_' || tag;          -- this lifter's custom exercise
  d    date := current_date;
  plan uuid := export_fixture.id(tag || 'plan');
  ph   uuid := export_fixture.id(tag || 'phase');
  pr   uuid := export_fixture.id(tag || 'program');
  pw   uuid := export_fixture.id(tag || 'day');
  rx   uuid := export_fixture.id(tag || 'rx');
  s    uuid := export_fixture.id(tag || 'session');
  st0  uuid := export_fixture.id(tag || 'set0');
  st1  uuid := export_fixture.id(tag || 'set1');
  st1b uuid := export_fixture.id(tag || 'set1b');  -- the correction of st1
  ep   uuid := export_fixture.id(tag || 'episode');
  act  uuid := export_fixture.id(tag || 'activity');
  gr   uuid := export_fixture.id(tag || 'gear');
  ev   uuid := export_fixture.id(tag || 'event');
  t0   timestamptz := now() - interval '1 hour';
begin
  -- Triggers that accept only the athlete's own session read auth.uid():
  -- PGlite's shim reads app.user_id, Supabase reads request.jwt.claims.
  perform set_config('app.user_id', u::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  insert into auth.users (id, email) values (u, 'export-' || tag || '@example.test') on conflict (id) do nothing;
  insert into user_config (user_id, tz) values (u, 'UTC') on conflict (user_id) do nothing;

  -- exercises: one private custom exercise per lifter
  -- (claim_custom_exercise writes its exercise_owners row)
  insert into exercises (id, name, source, primary_muscles) values (ex, 'Export fixture ' || tag, 'custom', array['quadriceps']);
  insert into exercise_notes (user_id, exercise_id, note) values (u, ex, 'brace first');
  insert into exercise_prefs (user_id, exercise_id, updated_at, rest_seconds) values (u, ex, now(), 120);

  -- strategy and plans
  insert into training_plans (id, user_id, objective, starts_on, ends_on, confirmed_at)
    values (plan, u, 'Fixture season ' || tag, d - 10, d + 60, now());
  insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on)
    values (ph, u, plan, 0, 'Base', d - 10, d + 60);
  insert into phase_transitions (user_id, plan_id, to_phase_id, kind, effective_on)
    values (u, plan, ph, 'start', d - 10);
  insert into weekly_minimums (user_id, effective_from, min_lifts) values (u, d, 2);
  insert into guardrail_overrides (user_id, rule_key, value, reason, phase_id)
    values (u, 'quality_cap', '{"per_week": 3}', 'fixture override', ph);
  insert into programs (id, user_id, name, confirmed_at, phase_id) values (pr, u, 'Block ' || tag, now(), ph);
  insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
    values (pw, u, pr, 0, 'Day A', d);
  insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
    values (rx, u, pw, ex, 0, 3, 5, 5, 100);
  insert into training_maxes (user_id, exercise_id, value_kg, effective_date) values (u, ex, 120, d - 5);
  insert into goals (user_id, exercise_id, target_e1rm_kg, target_date) values (u, ex, 150, d + 90);
  insert into season_proposals (user_id, objective, starts_on, ends_on, live_plan_id, phases)
    values (u, 'Next season ' || tag, d + 70, d + 120, plan,
            jsonb_build_array(jsonb_build_object('name', 'Accumulation', 'kind', 'accumulation',
              'modality', 'strength', 'starts_on', d + 70, 'ends_on', d + 120)));
  insert into adaptation_proposals (id, user_id, kind, modality, starts_on, ends_on, change, explanation, evidence)
    values (export_fixture.id(tag || 'adaptation'), u, 'deload', 'strength', d + 1, d + 7,
            '{"volume_pct": -40, "intensity": "held"}', 'Fixture deload',
            jsonb_build_object('as_of', d::text, 'items',
              jsonb_build_array(jsonb_build_object('source', 'v_training_gaps', 'side', 'strength', 'days_since', 3))));
  -- TP-9: its frozen outcome, as the check-back job (the scheduler) writes it
  insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome)
    values (u, export_fixture.id(tag || 'adaptation'), d + 14,
            '{"version": 1, "kind": "deload", "windows": {}, "measures": {}, "not_evaluable": []}');

  -- the training record: a session, a correction (void + replacement at the
  -- same set_index and performed_at), a set note and a skip
  insert into sessions (id, user_id, planned_workout_id, started_at, ended_at, bodyweight_kg)
    values (s, u, pw, t0, t0 + interval '50 minutes', 80);
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at) values
    (st0, u, s, ex, rx, 0, 'working', 100, 5, t0 + interval '5 minutes'),
    (st1, u, s, ex, rx, 1, 'working', 100, 4, t0 + interval '9 minutes');
  insert into set_voids (set_id, user_id) values (st1, u);
  insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, set_type, load_kg, reps, performed_at)
    values (st1b, u, s, ex, rx, 1, 'working', 100, 5, t0 + interval '9 minutes');
  insert into set_notes (set_id, user_id, note) values (st0, u, 'moved well');
  insert into session_skips (id, user_id, session_id, prescription_id, exercise_id, scope, reason)
    values (export_fixture.id(tag || 'skip'), u, s, rx, ex, 'warmups', 'warm from the run');

  -- body and wellbeing
  insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (export_fixture.id(tag || 'bw'), u, now(), 80.4);
  insert into checkins (id, user_id, kind, energy, feeling, session_id)
    values (export_fixture.id(tag || 'checkin'), u, 'pre_session', 3, 4, s);
  insert into symptom_episodes (id, user_id, body_region, side, opened_on, confirmed_at)
    values (ep, u, 'knee', 'left', d - 3, now());
  insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1, q2, q3, q4)
    values (export_fixture.id(tag || 'report'), u, ep, 'ostrc_o2', d, 1, 1, 1, 1);
  insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10)
    values (export_fixture.id(tag || 'pain'), u, ep, 'post', 3);
  insert into red_flags (id, user_id, episode_id, night_or_rest_pain) values (export_fixture.id(tag || 'flag'), u, ep, true);
  insert into report_prompts (id, user_id, kind, scheduled_for, channel)
    values (export_fixture.id(tag || 'prompt'), u, 'daily_readiness', now(), 'in_app');
  insert into cycle_context (user_id, status) values (u, 'not_tracking');
  insert into cycle_events (id, user_id, kind, local_date) values (export_fixture.id(tag || 'cycle'), u, 'period_start', d - 2);
  insert into disruptions (user_id, kind, starts_on, confirmed_at) values (u, 'travel', d - 1, now());
  insert into athlete_constraints (user_id, kind, days) values (u, 'available_days', array[1, 3, 5]);

  -- endurance: an activity with a raw file path, a lap, a stream, gear and an
  -- annotation; wellness; an origin override; a race with a plan and debrief
  insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, origin, raw_file_path, raw_sha256)
    values (act, u, 'fit_upload', 'fixture-' || tag, 'run', now() - interval '2 days', 3600, 'athlete_file',
            u::text || '/' || encode(sha256(convert_to('fit-' || tag, 'UTF8')), 'hex') || '.fit',
            encode(sha256(convert_to('fit-' || tag, 'UTF8')), 'hex'));
  insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, distance_m)
    values (act, u, 0, now() - interval '2 days', 600, 2000);
  insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count)
    values (act, u, 'heart_rate', 'bpm', array[120, 130, 140], 3);
  -- ST-178: its route, as endurance-sync derives one (Google's published
  -- example polyline: synthetic, nobody's route).
  insert into activity_routes (activity_id, user_id, segments, point_count, min_lat, max_lat, min_lon, max_lon,
                               km_markers, source_points, trim_radius_m, source_sha256, derivation_version)
    values (act, u, array['_p~iF~ps|U_ulLnnqC_mqNvxq`@'], 3, 38.5, 43.252, -126.453, -120.2, '[[1, 40.7, -120.95]]', 3, 200,
            encode(sha256(convert_to('fit-' || tag, 'UTF8')), 'hex'), 1);
  -- One leg of a made-up ski day (the table does not ask the sport).
  insert into activity_ski_legs (activity_id, user_id, leg_index, kind, started_at, ended_at, vertical_m)
    values (act, u, 0, 'run', now() - interval '2 days', now() - interval '47 hours', 300);
  -- Made-up weather, of the run and of the days to come.
  insert into activity_weather (activity_id, user_id, source, temp_c, dew_c, max_temp_c, early_temp_c, early_dew_c, late_temp_c, late_dew_c, fetched_at, version)
    values (act, u, 'nasa_power', 20, 12, 22, 18, 12, 22, 12, now(), 1);
  insert into area_forecast (user_id, source, fetched_at, hours)
    values (u, 'us_weather_service', now(), jsonb_build_array(jsonb_build_object('at', now(), 'temp_c', 20, 'dew_c', 12)));
  insert into gear (id, user_id, name) values (gr, u, 'Fixture shoe ' || tag);
  insert into activity_annotations (user_id, activity_id, gear_id, note) values (u, act, gr, 'hot day');
  insert into wellness_daily (user_id, day, source, origin, resting_hr) values (u, d, 'garmin', 'garmin_api', 50);
  insert into data_origin_overrides (user_id, origin, model_eligible, reason) values (u, 'garmin_api', true, 'my own watch');
  insert into events (id, user_id, kind, name, event_on, priority, distance_km)
    values (ev, u, 'race', 'Fixture 10k ' || tag, d - 7, 'B', 10);
  insert into race_plans (user_id, event_id) values (u, ev);
  insert into race_debriefs (user_id, event_id, outcome, finish_s) values (u, ev, 'finished', 2700);
  -- TP-6: the power source and a confirmed anchor (the athlete's own session).
  -- TP-12: the screening opt-in (the athlete's own act) and an answer set.
  insert into athlete_training_prefs (user_id, power_source, screening_opt_in) values (u, 'native', true);
  insert into screening_answers (user_id, item_group, unintended_weight_loss, recurrent_illness)
    values (u, 'general', false, false);
  insert into zone_sets (user_id, anchor, method, value, measured_on, inputs)
    values (u, 'lthr', 'tt_30min', 170, d - 7, '{"tt_minutes": 30, "avg_hr_last_20": 170}');
  -- TP-10: a fuel preset (the athlete's own session) and a skipped fuel prompt.
  insert into fuel_presets (user_id, label, carbs_g) values (u, 'Fixture gel ' || tag, 25);
  insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, activity_id)
    values (export_fixture.id(tag || 'fuelprompt'), u, 'fuel', now(), 'in_app', true, act);
  -- #156: a "Not yet" to moving on from the phase (the athlete's own session).
  insert into report_prompts (id, user_id, kind, scheduled_for, channel, responded_at, skipped, phase_id)
    values (export_fixture.id(tag || 'notyet'), u, 'phase_advance', now(), 'in_app', now(), true, ph);

  -- coach
  insert into block_reviews (user_id, window_from, window_to, evidence, missing, explanation, cited_evidence_ids)
    values (u, d - 28, d - 1, jsonb_build_object('evidence_version', 1, 'window', jsonb_build_object('from', d - 28, 'to', d - 1),
            'plan', '{}'::jsonb, 'missing', '[]'::jsonb), '[]', 'Trained every week', '{plan}');
  insert into external_plans (id, user_id, source_kind, source_label, covers_from, covers_to, proposed_by)
    values (export_fixture.id(tag || 'extplan'), u, 'coach_text', 'Coach', d, d + 6, 'coach');
  insert into planned_efforts (user_id, external_plan_id, planned_on, position, title) values (u, export_fixture.id(tag || 'extplan'), d + 1, 0, 'Easy');
  insert into effort_matches (user_id, planned_effort_id, decided_at) select u, e.id, now() from planned_efforts e where e.user_id = u;
  insert into exercise_cost_labels (user_id, exercise_id, local_cost, note, proposed_by) values (u, ex, 'high', 'Sore for days', 'coach');
  insert into coach_consent (user_id, accepted, notice_version) values (u, true, 1);
  insert into coach_memory (user_id, kind, fact, source) values (u, 'context', 'Trains before work', 'coach');
  insert into coach_observations (user_id, topic, observation, evidence)
    values (u, 'lift', 'Squat moving well', '{"e1rm": 120}');
  insert into coach_usage (user_id, model, kind) values (u, 'fixture-model', 'turn');
  insert into feedback (user_id, kind, title, source) values (u, 'question', 'Fixture feedback ' || tag, 'user');
end
$$;
