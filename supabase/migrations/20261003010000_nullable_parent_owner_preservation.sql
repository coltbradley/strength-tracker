-- BE-005: composite owner FKs must null only the optional parent reference.
-- PostgreSQL's default composite SET NULL action clears every FK column,
-- including the required user_id that keeps a retained child owner-scoped.
-- Preserve each relationship's original delete behavior and target only the
-- nullable parent id when the parent is removed.

alter table sessions
  drop constraint sessions_planned_workout_user_fkey,
  add constraint sessions_planned_workout_user_fkey
    foreign key (planned_workout_id, user_id)
    references planned_workouts (id, user_id)
    on delete set null (planned_workout_id);

alter table sets
  drop constraint sets_prescription_user_fkey,
  add constraint sets_prescription_user_fkey
    foreign key (prescription_id, user_id)
    references prescriptions (id, user_id)
    on delete set null (prescription_id);

alter table session_skips
  drop constraint session_skips_prescription_user_fkey,
  add constraint session_skips_prescription_user_fkey
    foreign key (prescription_id, user_id)
    references prescriptions (id, user_id)
    on delete set null (prescription_id);

alter table checkins
  drop constraint checkins_session_user_fkey,
  add constraint checkins_session_user_fkey
    foreign key (session_id, user_id)
    references sessions (id, user_id)
    on delete set null (session_id);

alter table pain_checks
  drop constraint pain_checks_session_user_fkey,
  add constraint pain_checks_session_user_fkey
    foreign key (session_id, user_id)
    references sessions (id, user_id)
    on delete set null (session_id);

alter table activities
  drop constraint activities_planned_workout_user_fkey,
  add constraint activities_planned_workout_user_fkey
    foreign key (planned_workout_id, user_id)
    references planned_workouts (id, user_id)
    on delete set null (planned_workout_id);
