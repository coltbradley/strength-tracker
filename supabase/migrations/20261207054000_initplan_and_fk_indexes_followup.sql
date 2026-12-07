-- ST-82 follow-up: 20261207050000 (FK covering indexes) and 20261207051000
-- (RLS initplan) were written before the mutations (20261207010*) and seasons
-- (20261207030*) migrations merged, so the tables those added still had
-- unindexed foreign keys and policies that call auth.uid() per row. Same
-- treatment here. Generated from the replayed chain: each ALTER POLICY keeps
-- the policy's command, roles and mode and changes only the expressions, by
-- wrapping auth.uid() as (select auth.uid()); scripts/advisor-lints.test.mjs
-- proves the meaning is unchanged. New tables must follow the same form: the
-- lint tests fail otherwise.

-- Covering indexes for foreign keys added after 20261207050000 was written.
create index if not exists disruptions_episode_user_idx on public.disruptions (episode_id, user_id);
create index if not exists events_activity_user_idx on public.events (activity_id, user_id);
create index if not exists events_exercise_id_idx on public.events (exercise_id);
create index if not exists guardrail_overrides_phase_user_idx on public.guardrail_overrides (phase_id, user_id);
create index if not exists guardrail_overrides_revokes_user_idx on public.guardrail_overrides (revokes_id, user_id);
create index if not exists guardrail_overrides_user_id_idx on public.guardrail_overrides (user_id);
create index if not exists phase_transitions_from_phase_user_idx on public.phase_transitions (from_phase_id, user_id);
create index if not exists phase_transitions_plan_user_idx on public.phase_transitions (plan_id, user_id);
create index if not exists phase_transitions_to_phase_user_idx on public.phase_transitions (to_phase_id, user_id);
create index if not exists race_plans_event_user_idx on public.race_plans (event_id, user_id);
create index if not exists race_plans_user_id_idx on public.race_plans (user_id);
create index if not exists season_proposals_confirmed_plan_user_idx on public.season_proposals (confirmed_plan_id, user_id);
create index if not exists season_proposals_live_plan_user_idx on public.season_proposals (live_plan_id, user_id);
create index if not exists training_plans_proposal_user_idx on public.training_plans (proposal_id, user_id);

-- Policies added after 20261207051000 was written: same expressions, auth.uid() evaluated once per statement.
alter policy athlete_constraints_delete on public.athlete_constraints
  using ((user_id = (select auth.uid())));
alter policy athlete_constraints_insert on public.athlete_constraints
  with check ((user_id = (select auth.uid())));
alter policy athlete_constraints_select on public.athlete_constraints
  using ((user_id = (select auth.uid())));
alter policy athlete_constraints_update on public.athlete_constraints
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy client_mutations_insert on public.client_mutations
  with check ((user_id = (select auth.uid())));
alter policy client_mutations_select on public.client_mutations
  using ((user_id = (select auth.uid())));
alter policy disruptions_insert on public.disruptions
  with check (((user_id = (select auth.uid())) AND (proposed_by = 'athlete'::text)));
alter policy disruptions_select on public.disruptions
  using ((user_id = (select auth.uid())));
alter policy disruptions_update on public.disruptions
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy events_insert on public.events
  with check (((user_id = (select auth.uid())) AND ((exercise_id IS NULL) OR (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = events.exercise_id))))));
alter policy events_select on public.events
  using ((user_id = (select auth.uid())));
alter policy events_update on public.events
  using ((user_id = (select auth.uid())))
  with check (((user_id = (select auth.uid())) AND ((exercise_id IS NULL) OR (EXISTS ( SELECT 1
   FROM exercises e
  WHERE (e.id = events.exercise_id))))));
alter policy guardrail_overrides_insert on public.guardrail_overrides
  with check ((user_id = (select auth.uid())));
alter policy guardrail_overrides_select on public.guardrail_overrides
  using ((user_id = (select auth.uid())));
alter policy phase_transitions_insert on public.phase_transitions
  with check (((user_id = (select auth.uid())) AND (proposed_by = 'athlete'::text)));
alter policy phase_transitions_select on public.phase_transitions
  using ((user_id = (select auth.uid())));
alter policy phase_transitions_update on public.phase_transitions
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy race_plans_insert on public.race_plans
  with check ((user_id = (select auth.uid())));
alter policy race_plans_select on public.race_plans
  using ((user_id = (select auth.uid())));
alter policy race_plans_update on public.race_plans
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
alter policy season_proposals_select on public.season_proposals
  using ((user_id = (select auth.uid())));
alter policy season_proposals_update on public.season_proposals
  using ((user_id = (select auth.uid())))
  with check ((user_id = (select auth.uid())));
