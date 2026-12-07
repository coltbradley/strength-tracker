-- ST-82: the 34 foreign keys the Supabase advisor reports as unindexed
-- (lint 0001, unindexed_foreign_keys).
--
-- The lint asks for an index whose LEADING columns are the foreign key's
-- columns in the key's own order. Most keys here are composite owner keys,
-- (child_id, user_id) -> parent(id, user_id), so an existing single-column
-- index on child_id (idx_sets_session, idx_sets_prescription, set_voids_pkey,
-- idx_sessions_planned, ...) already serves the lookup but does not satisfy
-- the lint. Each index below is exactly the key's columns in key order, so the
-- advisor is clean and a parent delete or ON DELETE SET NULL finds children by
-- index. Where an older single-column index overlaps, it stays: dropping one
-- is not additive, and some carry an order (idx_sets_session is
-- (session_id, performed_at)) that queries rely on. At this table size each
-- extra index costs one small btree insert per row.
--
-- Plain CREATE INDEX, not CONCURRENTLY: migrations run in a transaction, and
-- the largest table (sets) holds tens of thousands of rows, so the write lock
-- lasts well under a second. scripts/advisor-lints.test.mjs runs the lint's
-- own query against the replayed chain and requires zero rows.

-- activities
create index if not exists activities_duplicate_of_user_id_fk_idx on public.activities (duplicate_of, user_id); -- activities_duplicate_user_fkey -> activities
create index if not exists activities_planned_workout_id_user_id_fk_idx on public.activities (planned_workout_id, user_id); -- activities_planned_workout_user_fkey -> planned_workouts

-- checkins
create index if not exists checkins_activity_id_user_id_fk_idx on public.checkins (activity_id, user_id); -- checkins_activity_user_fkey -> activities
create index if not exists checkins_episode_id_user_id_fk_idx on public.checkins (episode_id, user_id); -- checkins_episode_user_fkey -> symptom_episodes
create index if not exists checkins_session_id_user_id_fk_idx on public.checkins (session_id, user_id); -- checkins_session_user_fkey -> sessions

-- coach_access
create index if not exists coach_access_updated_by_fk_idx on public.coach_access (updated_by); -- coach_access_updated_by_fkey -> auth.users

-- coach_observations
create index if not exists coach_observations_superseded_by_user_id_fk_idx on public.coach_observations (superseded_by, user_id); -- coach_observations_superseded_user_fkey -> coach_observations

-- exercises
create index if not exists exercises_updated_by_fk_idx on public.exercises (updated_by); -- exercises_updated_by_fkey -> auth.users

-- pain_checks
create index if not exists pain_checks_activity_id_user_id_fk_idx on public.pain_checks (activity_id, user_id); -- pain_checks_activity_user_fkey -> activities
create index if not exists pain_checks_episode_id_user_id_fk_idx on public.pain_checks (episode_id, user_id); -- pain_checks_episode_user_fkey -> symptom_episodes
create index if not exists pain_checks_session_id_user_id_fk_idx on public.pain_checks (session_id, user_id); -- pain_checks_session_user_fkey -> sessions
create index if not exists pain_checks_user_id_fk_idx on public.pain_checks (user_id); -- pain_checks_user_id_fkey -> auth.users

-- plan_phases
create index if not exists plan_phases_plan_id_user_id_fk_idx on public.plan_phases (plan_id, user_id); -- plan_phases_plan_user_fkey -> training_plans
create index if not exists plan_phases_user_id_fk_idx on public.plan_phases (user_id); -- plan_phases_user_id_fkey -> auth.users

-- planned_workouts
create index if not exists planned_workouts_program_id_user_id_fk_idx on public.planned_workouts (program_id, user_id); -- planned_workouts_program_user_fkey -> programs

-- prescriptions
create index if not exists prescriptions_planned_workout_id_user_id_fk_idx on public.prescriptions (planned_workout_id, user_id); -- prescriptions_planned_workout_user_fkey -> planned_workouts

-- programs
create index if not exists programs_phase_id_user_id_fk_idx on public.programs (phase_id, user_id); -- programs_phase_user_fkey -> plan_phases

-- push_subscription_revocations
create index if not exists push_subscription_revocations_subscription_id_user_id_fk_idx on public.push_subscription_revocations (subscription_id, user_id); -- push_subscription_revocations_owner_fk -> push_subscriptions

-- push_subscriptions
create index if not exists push_subscriptions_user_id_fk_idx on public.push_subscriptions (user_id); -- push_subscriptions_user_id_fkey -> auth.users

-- red_flags
create index if not exists red_flags_episode_id_fk_idx on public.red_flags (episode_id); -- red_flags_episode_id_fkey -> symptom_episodes
create index if not exists red_flags_user_id_fk_idx on public.red_flags (user_id); -- red_flags_user_id_fkey -> auth.users

-- rest_alert_deliveries
create index if not exists rest_alert_deliveries_subscription_id_fk_idx on public.rest_alert_deliveries (subscription_id); -- rest_alert_deliveries_subscription_id_fkey -> push_subscriptions
create index if not exists rest_alert_deliveries_user_id_fk_idx on public.rest_alert_deliveries (user_id); -- rest_alert_deliveries_user_id_fkey -> auth.users

-- session_skips
create index if not exists session_skips_exercise_id_fk_idx on public.session_skips (exercise_id); -- session_skips_exercise_id_fkey -> exercises
create index if not exists session_skips_prescription_id_user_id_fk_idx on public.session_skips (prescription_id, user_id); -- session_skips_prescription_user_fkey -> prescriptions
create index if not exists session_skips_session_id_user_id_fk_idx on public.session_skips (session_id, user_id); -- session_skips_session_user_fkey -> sessions
create index if not exists session_skips_user_id_fk_idx on public.session_skips (user_id); -- session_skips_user_id_fkey -> auth.users

-- sessions
create index if not exists sessions_planned_workout_id_user_id_fk_idx on public.sessions (planned_workout_id, user_id); -- sessions_planned_workout_user_fkey -> planned_workouts

-- set_notes
create index if not exists set_notes_set_id_user_id_fk_idx on public.set_notes (set_id, user_id); -- set_notes_set_user_fkey -> sets

-- set_voids
create index if not exists set_voids_set_id_user_id_fk_idx on public.set_voids (set_id, user_id); -- set_voids_set_user_fkey -> sets

-- sets
create index if not exists sets_prescription_id_user_id_fk_idx on public.sets (prescription_id, user_id); -- sets_prescription_user_fkey -> prescriptions
create index if not exists sets_session_id_user_id_fk_idx on public.sets (session_id, user_id); -- sets_session_user_fkey -> sessions

-- symptom_reports
create index if not exists symptom_reports_episode_id_user_id_fk_idx on public.symptom_reports (episode_id, user_id); -- symptom_reports_episode_user_fkey -> symptom_episodes
create index if not exists symptom_reports_user_id_fk_idx on public.symptom_reports (user_id); -- symptom_reports_user_id_fkey -> auth.users
