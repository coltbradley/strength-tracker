-- Every client grant in public, by name (Supabase discussion 45329).
--
-- Supabase granted each new table and view in public to anon, authenticated and
-- service_role through default privileges. From 2026-10-30 it stops doing so
-- for select, insert, update and delete, on existing projects too. Existing
-- objects keep their grants. Most objects made here since 20261206000000 relied
-- on the default, so where the change arrived first they answer 42501.
--
-- This grants what the chain leaves authenticated and service_role with under
-- the old defaults. Where they already hold it, nothing changes.
--
-- Deliberate limits:
--   * Nothing a migration revoked comes back. The lists were taken from the
--     finished schema, after every revoke.
--   * anon gets nothing. No client needs a table before sign-in.
--   * authenticated is left off five tables that have RLS and no policy:
--     ingest_devices, integration_credentials, integration_tokens, mcp_tokens
--     and push_config. It never could see a row in them.
--   * Only select, insert, update and delete: what Supabase stopped granting.
--     TRUNCATE is not subject to RLS, so it is never granted here.
--   * Functions are not part of Supabase's change. They are named so the schema
--     does not depend on that default either. Trigger functions are left out:
--     nobody can call one, and firing a trigger needs no EXECUTE.
--   * No default privilege, policy or RLS setting changes.
--
-- From here on a migration that creates a table, view or callable function in
-- public grants it by name; scripts/explicit-grants.test.mjs fails otherwise.

-- A grant is only as safe as the RLS behind it, so refuse to grant without it.
do $$
declare v_bad text;
begin
  select string_agg(c.relname, ', ' order by c.relname) into v_bad
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relowner = (select oid from pg_roles where rolname = current_user)
     and not exists (select 1 from pg_depend d
                      where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')
     and ((c.relkind in ('r', 'p') and not c.relrowsecurity)
       or (c.relkind = 'v' and not coalesce(c.reloptions && array['security_invoker=true', 'security_invoker=on'], false))
       or c.relkind in ('m', 'f'));
  if v_bad is not null then
    raise exception 'refusing to grant: no row level security, or not security_invoker: %', v_bad;
  end if;
end
$$;

-- 1. Tables both roles reach. RLS decides which rows authenticated sees.

grant select, insert, update, delete on table
  public.activities,
  public.activity_annotations,
  public.activity_laps,
  public.activity_streams,
  public.adaptation_proposals,
  public.app_config,
  public.athlete_constraints,
  public.athlete_training_prefs,
  public.bodyweight_log,
  public.checkins,
  public.coach_access,
  public.coach_memory,
  public.coach_observations,
  public.coach_usage,
  public.cycle_context,
  public.cycle_events,
  public.data_origin_overrides,
  public.data_origin_policy,
  public.disruptions,
  public.events,
  public.exercise_notes,
  public.exercise_owners,
  public.exercise_prefs,
  public.exercises,
  public.feedback,
  public.fuel_presets,
  public.gear,
  public.goals,
  public.guardrail_overrides,
  public.integration_status,
  public.pain_checks,
  public.phase_transitions,
  public.plan_phases,
  public.planned_workouts,
  public.prescriptions,
  public.programs,
  public.push_subscriptions,
  public.race_debriefs,
  public.race_plans,
  public.red_flags,
  public.report_prompts,
  public.rest_alerts,
  public.screening_answers,
  public.season_proposals,
  public.session_skips,
  public.sessions,
  public.set_notes,
  public.set_voids,
  public.sets,
  public.symptom_episodes,
  public.symptom_reports,
  public.training_maxes,
  public.training_plans,
  public.user_config,
  public.valid_time_zones,
  public.weekly_minimums,
  public.wellness_daily,
  public.zone_sets
to authenticated, service_role;

-- 2. Tables only the service role reaches in full. Most are tokens, keys and
-- delivery state; client_mutations, mutation_versions and activity_routes are
-- readable by their owner (part 3).

grant select, insert, update, delete on table
  public.activity_routes,
  public.client_mutations,
  public.endurance_sync_usage,
  public.ingest_devices,
  public.integration_credentials,
  public.integration_tokens,
  public.mcp_tokens,
  public.mutation_versions,
  public.push_config,
  public.push_subscription_revocations,
  public.rest_alert_deliveries
to service_role;

-- 3. Tables with a narrower grant, as their own migrations left them.

grant select on table
  public.activity_routes,
  public.adaptation_outcomes,
  public.client_mutations,
  public.mutation_versions
to authenticated;

grant select, insert on table
  public.plan_creation_receipts
to authenticated;

grant select, insert on table
  public.adaptation_outcomes,
  public.plan_creation_receipts
to service_role;

-- 4. Views. All are security_invoker, so the tables' RLS applies through them.

grant select, insert, update, delete on table
  public.v_active_adaptations,
  public.v_active_guardrail_overrides,
  public.v_activity_annotation_proposals,
  public.v_activity_annotations,
  public.v_activity_descent,
  public.v_activity_model_eligibility,
  public.v_activity_running_dynamics,
  public.v_adaptation_proposals,
  public.v_adherence,
  public.v_anchor_candidates,
  public.v_bodyweight,
  public.v_bodyweight_model,
  public.v_checkin_buckets,
  public.v_checkin_tag_counts,
  public.v_checkins_local,
  public.v_coach_cost,
  public.v_coach_spend_clock,
  public.v_coach_spend_daily,
  public.v_current_tm,
  public.v_cycle_screen,
  public.v_daily_session_load,
  public.v_disruption_proposals,
  public.v_disruptions,
  public.v_e1rm,
  public.v_endurance_session_load,
  public.v_event_ask_today,
  public.v_fuel_history,
  public.v_gear_mileage,
  public.v_goal_progress,
  public.v_hold_time_at_load,
  public.v_hop_test_capacity,
  public.v_injury_proposals,
  public.v_injury_state,
  public.v_integration_health,
  public.v_legs_weekly,
  public.v_live_activities,
  public.v_live_sets,
  public.v_load_trend,
  public.v_ostrc_severity,
  public.v_phase_state,
  public.v_phase_transition_proposals,
  public.v_plan_workouts,
  public.v_primary_lift_trend,
  public.v_primary_lifts,
  public.v_race_debrief_proposals,
  public.v_race_debriefs,
  public.v_race_lap_splits,
  public.v_rep_capacity_at_load,
  public.v_resolved_prescriptions,
  public.v_rest,
  public.v_run_best_efforts,
  public.v_run_domain_time,
  public.v_screening_answers,
  public.v_session_best_e1rm,
  public.v_session_set_counts,
  public.v_strength_benchmark_points,
  public.v_strength_benchmarks,
  public.v_strength_fatigue_flags,
  public.v_strength_gate_inputs,
  public.v_strength_session_load,
  public.v_symptom_episode_state,
  public.v_training_gaps,
  public.v_trend_digest,
  public.v_unilateral_capacity_at_load,
  public.v_weekly_continuity,
  public.v_weekly_endurance,
  public.v_weekly_fractional_sets,
  public.v_weekly_load_vs_usual,
  public.v_weekly_session_load,
  public.v_weekly_summary,
  public.v_weekly_volume,
  public.v_wellbeing_signals,
  public.v_wellness_signals,
  public.v_zone_set_proposals,
  public.v_zone_sets
to authenticated, service_role;

-- 5. Functions both roles may call.

grant execute on function
  public.activity_copies(uuid,uuid),
  public.activity_measurement_conflicts(integer,integer,numeric,integer,integer),
  public.adaptation_action_listed(jsonb,text),
  public.adaptation_change_valid(text,jsonb),
  public.adaptation_evidence_cites(jsonb,text[]),
  public.adaptation_evidence_valid(jsonb),
  public.adaptation_outcome_valid(jsonb),
  public.add_custom_exercise(uuid,text,text[],text[],text,text,text,text,text,text[]),
  public.app_tz(),
  public.app_tz(uuid),
  public.apply_mutation(jsonb),
  public.apply_plan_edit(uuid,uuid,jsonb,uuid[],text,boolean,uuid[]),
  public.apply_plan_edit_with_delete(uuid,uuid,jsonb,uuid[],text,boolean,uuid[],uuid),
  public.apply_session_patch(uuid,jsonb,jsonb,text),
  public.assert_transition_current(uuid,uuid,uuid,text,uuid,uuid,date),
  public.block_lead_conflict(jsonb,text),
  public.canonical_sport(text),
  public.coach_enabled(uuid),
  public.coach_fuel(uuid),
  public.coach_goal_lens(text),
  public.coach_safety(uuid),
  public.coach_state(uuid),
  public.coach_state_capped(jsonb,integer),
  public.create_planned_workout_atomic(uuid,uuid,uuid,boolean,jsonb,jsonb),
  public.evaluate_gate(uuid,jsonb,text,date,date,uuid),
  public.evaluate_phase_gates(uuid,uuid,date),
  public.exercise_pattern(text,text[],text),
  public.exit_gate_catalogue(),
  public.exit_gate_evidence(text),
  public.exit_gate_valid(jsonb,text),
  public.exit_gates_valid(jsonb,text),
  public.export_catalogue(),
  public.find_activity_match(public.activities),
  public.fuel_under_fuelling(uuid),
  public.gr_concurrent_interference(text,text,boolean,numeric,numeric),
  public.gr_concurrent_separation(numeric,numeric,numeric),
  public.gr_cp_fit(jsonb,numeric,numeric),
  public.gr_critical_speed(numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric),
  public.gr_cs_fit(jsonb,numeric,numeric),
  public.gr_detraining(integer,text,text,integer),
  public.gr_gut_training(jsonb,integer,boolean,numeric,numeric,numeric),
  public.gr_hr_zones(numeric,numeric,numeric),
  public.gr_illness(boolean,boolean,numeric,numeric,numeric,numeric),
  public.gr_load_range(numeric,text,numeric,numeric,numeric),
  public.gr_lthr(numeric,numeric),
  public.gr_novice_ramp(boolean,numeric,numeric,numeric),
  public.gr_pain_lifting(numeric,boolean,boolean,numeric),
  public.gr_pain_running(text,numeric,boolean,boolean,boolean,numeric,numeric),
  public.gr_progression(text,jsonb,numeric,numeric,numeric,numeric,integer,numeric),
  public.gr_progression_exposure(jsonb,numeric),
  public.gr_quality_cap(numeric,numeric),
  public.gr_race_week_lower_body(integer,numeric,numeric,numeric),
  public.gr_ramp_feasibility(numeric,numeric,integer,numeric,numeric,integer),
  public.gr_ramp_min_steps(numeric,numeric,numeric),
  public.gr_red_flags(boolean,boolean,boolean,boolean,boolean),
  public.gr_reds_screen(text[]),
  public.gr_spike_cap(text,numeric,numeric,numeric,numeric),
  public.gr_spike_cap_allowed(numeric,numeric,numeric),
  public.gr_taper(numeric,integer,numeric,boolean,boolean,numeric,numeric,numeric,numeric,numeric,numeric),
  public.gr_ultra_descent(numeric,numeric,numeric,numeric,numeric,numeric,numeric),
  public.gr_ultra_fuelling(numeric,numeric,numeric,numeric,numeric,numeric,numeric),
  public.gr_under_fuelling(jsonb,numeric,integer,integer),
  public.gr_verdict(text,text,text,jsonb),
  public.gr_zones(text,numeric,text[]),
  public.gr_zones_from(jsonb),
  public.guardrail_allowed_actions(uuid,text,jsonb),
  public.guardrail_assert_caller(uuid),
  public.guardrail_catalogue(),
  public.guardrail_catalogue_evidence(),
  public.guardrail_check_phase_change(uuid,text,uuid,uuid,date),
  public.guardrail_check_program(uuid,jsonb,boolean),
  public.guardrail_check_season(uuid,jsonb),
  public.guardrail_effective(uuid),
  public.guardrail_evidence(text),
  public.guardrail_lift_exposures(uuid,text,integer,numeric),
  public.guardrail_novice_ramp(uuid,date),
  public.guardrail_override_valid(text,jsonb),
  public.guardrail_param(uuid,text,text,uuid),
  public.guardrail_progression_table(uuid),
  public.guardrail_rules_evidence(text[]),
  public.guardrail_run_baseline(uuid,date),
  public.guardrail_runs(uuid,date,date),
  public.guardrail_safety(uuid,date),
  public.guardrail_sorted(jsonb),
  public.guardrail_status(uuid),
  public.guardrail_today(uuid),
  public.is_run_sport(text),
  public.is_running_sport(text),
  public.is_strength_activity_sport(text),
  public.iso_date_or_null(jsonb),
  public.merge_guardrail_review(jsonb,jsonb),
  public.next_annotation_confirmed_at(uuid),
  public.observation_cites_under_fuelling(jsonb),
  public.origin_model_eligible(uuid,text),
  public.phase_change_evidence_cites(jsonb,text[]),
  public.phase_kind_fits(text,text),
  public.phase_not_yet_on(uuid,uuid,jsonb),
  public.phase_not_yet_said_on(uuid,uuid),
  public.protein_target(uuid,boolean),
  public.race_fuelling_valid(jsonb),
  public.race_pacing_valid(jsonb),
  public.race_splits_valid(jsonb),
  public.replace_planned_workout_prescriptions(uuid,uuid,jsonb,jsonb,boolean),
  public.screening_catalogue(),
  public.screening_referral(uuid),
  public.season_events_valid(jsonb),
  public.season_goals_valid(jsonb,boolean),
  public.season_phases_valid(jsonb),
  public.swap_planned_workout_order(uuid,uuid),
  public.sync_pull(jsonb,integer,text[]),
  public.training_picture_day(date,date),
  public.training_picture_detraining_action(jsonb),
  public.training_picture_fill(text,jsonb),
  public.training_picture_range(jsonb),
  public.training_picture_today(uuid),
  public.training_picture_verdict(jsonb),
  public.zone_set_refuse_maf_after_lthr(uuid,text),
  public.zone_set_resolve(text,text,jsonb),
  public.zone_set_zones(uuid)
to authenticated, service_role;

-- 6. Functions only the service role may call.

grant execute on function
  public._integration_xor_obfuscate(bytea,text),
  public.adaptation_outcome_measures(uuid),
  public.attach_activity_file(uuid,uuid,jsonb),
  public.begin_coach_extraction(uuid,uuid),
  public.begin_coach_turn_generation(uuid,uuid),
  public.canonical_json(jsonb),
  public.canonical_json_number(numeric),
  public.charge_endurance_sync_budget(uuid,date,integer,bigint,integer,bigint),
  public.claim_rest_alert_delivery(uuid,uuid,timestamp with time zone,integer),
  public.complete_coach_extraction(uuid,uuid,integer,integer,integer,text,text,jsonb,jsonb),
  public.decrypt_integration_secret(bytea),
  public.encrypt_integration_secret(jsonb),
  public.evaluate_adaptation_outcomes(),
  public.finish_rest_alert_delivery_claim(uuid,uuid,timestamp with time zone,text,uuid,boolean,integer),
  public.finish_rest_alert_device_attempt(uuid,uuid,uuid,uuid,text,smallint,text,timestamp with time zone,timestamp with time zone),
  public.integration_encryption_key(),
  public.integration_vault_secret(text),
  public.lookup_plan_creation_receipt(uuid,uuid,text,jsonb),
  public.observe_under_fuelling(uuid),
  public.prepare_rest_alert_delivery_page(uuid,uuid,timestamp with time zone,integer),
  public.propose_zone_set_candidates(),
  public.purge_expired_mcp_tokens(),
  public.queue_push_subscription_revocation(uuid,uuid,smallint),
  public.record_program_guardrail_review(uuid,uuid,jsonb),
  public.recover_closed_delivery_attempts(timestamp with time zone,integer),
  public.refresh_valid_time_zones(),
  public.register_push_subscription(uuid,text,text,text,text),
  public.regroup_activity(uuid,uuid),
  public.release_coach_extraction(uuid,uuid),
  public.release_coach_turn_reservation(uuid,uuid),
  public.repeat_planned_workout_atomic(uuid,uuid,uuid,uuid,boolean,jsonb,jsonb),
  public.replace_rest_alert(uuid,uuid,text,timestamp with time zone,text),
  public.replace_training_plan(uuid,text,date,date,text,jsonb,boolean),
  public.reserve_coach_extraction(uuid,uuid,integer,integer,numeric),
  public.reserve_coach_turn(uuid,uuid,integer,numeric),
  public.resolve_coach_observation(uuid,uuid,text,text,uuid),
  public.retry_push_subscription_revocation(uuid),
  public.run_alert_sweep(),
  public.run_endurance_sweep(),
  public.start_rest_alert_device_attempt(uuid,uuid,uuid,uuid,timestamp with time zone,integer),
  public.state_doc_sha256(jsonb),
  public.write_program_atomic(uuid,uuid,uuid,boolean,jsonb)
to service_role;

-- 7. Functions only a signed-in user may call.

grant execute on function
  public.activity_hr_zone_time(uuid),
  public.confirm_season_proposal(uuid)
to authenticated;
