-- What was planned for a finished day and has no logged set and no skip (ST-80).
--
-- session_skips says what the athlete chose not to do and why. This is the rest: they
-- ran out of time, forgot, or did it and did not log it. Nothing here knows which, so
-- it is "not logged", never "missed", and it is never divided into a rate. It is
-- context for the next session, like a skip.
--
-- One row per prescription, on the day's last finished session, so a day done in two
-- visits is read once. It has no row when:
--   - any live set names the prescription, a swapped lift included, in any session;
--   - a visit to that day has a set of the same lift that names no prescription;
--   - a visit to that day skipped the lift;
--   - it is a warmup, which many lifters do not log.
create view public.v_prescriptions_not_logged with (security_invoker = true) as
select s.user_id, s.id as session_id, s.planned_workout_id, s.ended_at,
       p.id as prescription_id, p.exercise_id, p.position, p.set_type, p.sets as planned_sets
  from public.sessions s
  join public.prescriptions p on p.planned_workout_id = s.planned_workout_id and p.user_id = s.user_id
 where s.ended_at is not null and s.discarded_at is null and p.set_type <> 'warmup'
   and not exists (select 1 from public.sessions n
                    where n.planned_workout_id = s.planned_workout_id and n.user_id = s.user_id
                      and n.discarded_at is null and (n.ended_at is null or (n.ended_at, n.id) > (s.ended_at, s.id)))
   and not exists (select 1 from public.v_live_sets l where l.prescription_id = p.id and l.user_id = p.user_id)
   and not exists (select 1 from public.sessions v
                     join public.v_live_sets l on l.session_id = v.id and l.user_id = v.user_id
                    where v.planned_workout_id = s.planned_workout_id and v.user_id = s.user_id
                      and l.prescription_id is null and l.exercise_id = p.exercise_id)
   and not exists (select 1 from public.sessions v
                     join public.session_skips k on k.session_id = v.id and k.user_id = v.user_id
                    where v.planned_workout_id = s.planned_workout_id and v.user_id = s.user_id and k.scope = 'exercise'
                      and (k.prescription_id = p.id or k.exercise_id = p.exercise_id));
comment on view public.v_prescriptions_not_logged is
  'ST-80: prescriptions on a finished day with no logged set and no skip. Say "not logged", never "missed": it may have '
  'been done. Never a ratio.';
revoke all on public.v_prescriptions_not_logged from public, anon, authenticated, service_role;
grant select on public.v_prescriptions_not_logged to authenticated, service_role;
