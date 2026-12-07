-- ST-82 item 3: RLS initplan (Supabase advisor lint 0003, auth_rls_initplan).
--
-- A policy that says `user_id = auth.uid()` calls auth.uid() once per row it
-- checks. Written `user_id = (select auth.uid())`, the planner evaluates it
-- once per statement as an InitPlan and compares a constant. The value is the
-- same for every row of one statement, so the rows a policy admits are the
-- same; only the number of calls changes.
--
-- ALTER POLICY, not drop-and-create: it replaces only the USING / WITH CHECK
-- expressions and keeps each policy's name, command, roles and
-- permissive/restrictive mode, and there is no moment where a table has lost
-- a policy. Every expression below is pg_policies.qual / with_check of the
-- replayed migration chain (the same rule as a view rewrite: start from the
-- catalog, never an old migration), with each auth.uid() wrapped and nothing
-- else changed. scripts/advisor-lints.test.mjs proves that: it boots the
-- chain without this file, then with it, and requires every policy to be
-- identical once the wrapper is removed, and requires zero lint 0003 hits.
--
-- Generated from 100 policies; the three that do not mention auth.uid()
-- (app_config_read, exercises_insert_custom, valid_time_zones_read) are
-- untouched.

alter policy activities_insert on public.activities
  with check (((user_id = (select auth.uid())) AND (source = ANY (ARRAY['manual'::text, 'fit_upload'::text]))));
alter policy activities_select on public.activities
  using ((user_id = (select auth.uid())));
alter policy activities_update on public.activities
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy bw_delete on public.bodyweight_log
  using ((user_id = (select auth.uid())));
alter policy bw_insert on public.bodyweight_log
  with check ((user_id = (select auth.uid())));
alter policy bw_select on public.bodyweight_log
  using ((user_id = (select auth.uid())));
alter policy bw_update on public.bodyweight_log
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy checkins_insert on public.checkins
  with check ((user_id = (select auth.uid())));
alter policy checkins_select on public.checkins
  using ((user_id = (select auth.uid())));
alter policy checkins_update on public.checkins
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy coach_access_select on public.coach_access
  using ((user_id = (select auth.uid())));
alter policy coach_memory_delete on public.coach_memory
  using ((user_id = (select auth.uid())));
alter policy coach_memory_insert on public.coach_memory
  with check ((user_id = (select auth.uid())));
alter policy coach_memory_select on public.coach_memory
  using ((user_id = (select auth.uid())));
alter policy coach_memory_update on public.coach_memory
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy coach_observations_delete on public.coach_observations
  using ((user_id = (select auth.uid())));
alter policy coach_observations_select on public.coach_observations
  using ((user_id = (select auth.uid())));
alter policy coach_usage_select on public.coach_usage
  using ((user_id = (select auth.uid())));
alter policy cycle_ctx_delete on public.cycle_context
  using ((user_id = (select auth.uid())));
alter policy cycle_ctx_insert on public.cycle_context
  with check ((user_id = (select auth.uid())));
alter policy cycle_ctx_select on public.cycle_context
  using ((user_id = (select auth.uid())));
alter policy cycle_ctx_update on public.cycle_context
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy cycle_ev_delete on public.cycle_events
  using ((user_id = (select auth.uid())));
alter policy cycle_ev_insert on public.cycle_events
  with check ((user_id = (select auth.uid())));
alter policy cycle_ev_select on public.cycle_events
  using ((user_id = (select auth.uid())));
alter policy cycle_ev_update on public.cycle_events
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy exercise_notes_insert on public.exercise_notes
  with check ((user_id = (select auth.uid())));
alter policy exercise_notes_select on public.exercise_notes
  using ((user_id = (select auth.uid())));
alter policy exercise_notes_update on public.exercise_notes
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy exercise_owners_insert on public.exercise_owners
  with check ((user_id = (select auth.uid())));
alter policy exercise_owners_select on public.exercise_owners
  using ((user_id = (select auth.uid())));
alter policy exercise_prefs_insert on public.exercise_prefs
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = exercise_prefs.exercise_id)))));
alter policy exercise_prefs_select on public.exercise_prefs
  using ((user_id = (select auth.uid())));
alter policy exercise_prefs_update on public.exercise_prefs
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = exercise_prefs.exercise_id)))));
alter policy exercises_delete_own_custom on public.exercises
  using (((source = 'custom'::text) AND (EXISTS ( SELECT 1
   FROM exercise_owners o
  WHERE ((o.exercise_id = exercises.id) AND (o.user_id = (select auth.uid())))))));
alter policy exercises_read on public.exercises
  using (((source <> 'custom'::text) OR (EXISTS ( SELECT 1
   FROM exercise_owners o
  WHERE ((o.exercise_id = exercises.id) AND (o.user_id = (select auth.uid())))))));
alter policy exercises_update_own_custom on public.exercises
  using (((source = 'custom'::text) AND (EXISTS ( SELECT 1
   FROM exercise_owners o
  WHERE ((o.exercise_id = exercises.id) AND (o.user_id = (select auth.uid())))))))
  with check ((source = 'custom'::text));
alter policy feedback_insert on public.feedback
  with check ((user_id = (select auth.uid())));
alter policy feedback_select on public.feedback
  using ((user_id = (select auth.uid())));
alter policy feedback_update on public.feedback
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy goals_delete on public.goals
  using ((user_id = (select auth.uid())));
alter policy goals_insert on public.goals
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = goals.exercise_id)))));
alter policy goals_select on public.goals
  using ((user_id = (select auth.uid())));
alter policy goals_update on public.goals
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = goals.exercise_id)))));
alter policy pain_insert on public.pain_checks
  with check ((user_id = (select auth.uid())));
alter policy pain_select on public.pain_checks
  using ((user_id = (select auth.uid())));
alter policy plan_creation_receipts_insert_own on public.plan_creation_receipts
  with check ((user_id = (select auth.uid())));
alter policy plan_creation_receipts_select_own on public.plan_creation_receipts
  using ((user_id = (select auth.uid())));
alter policy plan_phases_insert on public.plan_phases
  with check ((user_id = (select auth.uid())));
alter policy plan_phases_select on public.plan_phases
  using ((user_id = (select auth.uid())));
alter policy plan_phases_update on public.plan_phases
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy pw_delete_template on public.planned_workouts
  using (((user_id = (select auth.uid())) AND is_template));
alter policy pw_insert on public.planned_workouts
  with check ((user_id = (select auth.uid())));
alter policy pw_select on public.planned_workouts
  using ((user_id = (select auth.uid())));
alter policy pw_update on public.planned_workouts
  using ((user_id = (select auth.uid())));
alter policy rx_delete on public.prescriptions
  using ((user_id = (select auth.uid())));
alter policy rx_insert on public.prescriptions
  with check ((user_id = (select auth.uid())));
alter policy rx_select on public.prescriptions
  using ((user_id = (select auth.uid())));
alter policy rx_update on public.prescriptions
  using ((user_id = (select auth.uid())));
alter policy programs_insert on public.programs
  with check ((user_id = (select auth.uid())));
alter policy programs_select on public.programs
  using ((user_id = (select auth.uid())));
alter policy programs_update on public.programs
  using ((user_id = (select auth.uid())));
alter policy push_subscriptions_insert on public.push_subscriptions
  with check ((user_id = (select auth.uid())));
alter policy push_subscriptions_select on public.push_subscriptions
  using ((user_id = (select auth.uid())));
alter policy push_subscriptions_update on public.push_subscriptions
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy flags_insert on public.red_flags
  with check ((user_id = (select auth.uid())));
alter policy flags_select on public.red_flags
  using ((user_id = (select auth.uid())));
alter policy flags_update on public.red_flags
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy prompts_insert on public.report_prompts
  with check ((user_id = (select auth.uid())));
alter policy prompts_select on public.report_prompts
  using ((user_id = (select auth.uid())));
alter policy prompts_update on public.report_prompts
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy rest_alerts_select on public.rest_alerts
  using ((user_id = (select auth.uid())));
alter policy session_skips_insert on public.session_skips
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM sessions s
  WHERE ((s.id = session_skips.session_id) AND (s.user_id = (select auth.uid())))))));
alter policy session_skips_select on public.session_skips
  using ((user_id = (select auth.uid())));
alter policy sessions_insert on public.sessions
  with check ((user_id = (select auth.uid())));
alter policy sessions_select on public.sessions
  using ((user_id = (select auth.uid())));
alter policy sessions_update on public.sessions
  using ((user_id = (select auth.uid())));
alter policy set_notes_insert on public.set_notes
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM sets s
  WHERE ((s.id = set_notes.set_id) AND (s.user_id = (select auth.uid())))))));
alter policy set_notes_select on public.set_notes
  using ((user_id = (select auth.uid())));
alter policy set_notes_update on public.set_notes
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM sets s
  WHERE ((s.id = set_notes.set_id) AND (s.user_id = (select auth.uid())))))));
alter policy set_voids_insert on public.set_voids
  with check (((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM sets s
  WHERE ((s.id = set_voids.set_id) AND (s.user_id = (select auth.uid())))))));
alter policy set_voids_select on public.set_voids
  using ((user_id = (select auth.uid())));
alter policy sets_insert on public.sets
  with check ((user_id = (select auth.uid())));
alter policy sets_select on public.sets
  using ((user_id = (select auth.uid())));
alter policy sym_ep_insert on public.symptom_episodes
  with check (((user_id = (select auth.uid())) AND (proposed_by = 'athlete'::text)));
alter policy sym_ep_select on public.symptom_episodes
  using ((user_id = (select auth.uid())));
alter policy sym_ep_update on public.symptom_episodes
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy sym_rp_insert on public.symptom_reports
  with check ((user_id = (select auth.uid())));
alter policy sym_rp_select on public.symptom_reports
  using ((user_id = (select auth.uid())));
alter policy sym_rp_update on public.symptom_reports
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy tm_delete on public.training_maxes
  using ((user_id = (select auth.uid())));
alter policy tm_insert on public.training_maxes
  with check ((user_id = (select auth.uid())));
alter policy tm_select on public.training_maxes
  using ((user_id = (select auth.uid())));
alter policy tm_update on public.training_maxes
  using ((user_id = (select auth.uid())));
alter policy training_plans_insert on public.training_plans
  with check ((user_id = (select auth.uid())));
alter policy training_plans_select on public.training_plans
  using ((user_id = (select auth.uid())));
alter policy training_plans_update on public.training_plans
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy user_config_insert on public.user_config
  with check ((user_id = (select auth.uid())));
alter policy user_config_select on public.user_config
  using ((user_id = (select auth.uid())));
alter policy user_config_update on public.user_config
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
