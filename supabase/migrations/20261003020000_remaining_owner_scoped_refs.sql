-- BE-006: close the remaining parent-link paths that accepted another
-- owner's row. The parent id is globally unique, but the composite key makes
-- the child owner part of the reference constraint as well.

alter table training_plans
  add constraint training_plans_id_user unique (id, user_id);
alter table plan_phases
  add constraint plan_phases_id_user unique (id, user_id);
alter table activities
  add constraint activities_id_user unique (id, user_id);
alter table coach_observations
  add constraint coach_observations_id_user unique (id, user_id);

alter table plan_phases
  drop constraint plan_phases_plan_id_fkey,
  add constraint plan_phases_plan_user_fkey
    foreign key (plan_id, user_id)
    references training_plans (id, user_id)
    on delete cascade;

alter table programs
  drop constraint programs_phase_id_fkey,
  add constraint programs_phase_user_fkey
    foreign key (phase_id, user_id)
    references plan_phases (id, user_id)
    on delete set null (phase_id);

alter table activities
  drop constraint activities_duplicate_of_fkey,
  add constraint activities_duplicate_user_fkey
    foreign key (duplicate_of, user_id)
    references activities (id, user_id)
    on delete set null (duplicate_of);

alter table pain_checks
  drop constraint pain_checks_episode_id_fkey,
  drop constraint pain_checks_activity_id_fkey,
  add constraint pain_checks_episode_user_fkey
    foreign key (episode_id, user_id)
    references symptom_episodes (id, user_id)
    on delete set null (episode_id),
  add constraint pain_checks_activity_user_fkey
    foreign key (activity_id, user_id)
    references activities (id, user_id)
    on delete set null (activity_id);

alter table checkins
  drop constraint checkins_episode_id_fkey,
  drop constraint checkins_activity_id_fkey,
  add constraint checkins_episode_user_fkey
    foreign key (episode_id, user_id)
    references symptom_episodes (id, user_id)
    on delete set null (episode_id),
  add constraint checkins_activity_user_fkey
    foreign key (activity_id, user_id)
    references activities (id, user_id)
    on delete set null (activity_id);

alter table coach_observations
  drop constraint coach_observations_superseded_by_fkey,
  add constraint coach_observations_superseded_user_fkey
    foreign key (superseded_by, user_id)
    references coach_observations (id, user_id);
