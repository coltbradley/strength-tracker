-- ST-54 (BE-099): two direct owner writes to one plan's phases can no longer
-- both pass the overlap rule.
--
-- refuse_overlapping_phases and refuse_conflicting_block_leads are AFTER ROW
-- triggers that read the plan's other phases. Two transactions at once each
-- read before the other committed, so both passed and the plan kept an
-- overlap (or a block with two leads). 20260905060000 accepted that because
-- one tool wrote every phase in one statement; the owner's RLS insert and
-- update policies are a second writer, and replace_training_plan's advisory
-- lock is not taken by them.
--
-- The fix is the lock an exclusion constraint would have given: every phase
-- write that either rule judges first locks its plan row. The second writer
-- waits, and the rules' own queries, which take a new snapshot after the lock
-- (READ COMMITTED), then see the first writer's phases.
--
--   * Its own trigger, so neither rule's body changes. Row triggers of one
--     event fire in name order: plan_phases_lock_plan, then
--     plan_phases_no_overlap, then plan_phases_one_lead_per_block.
--   * AFTER, not BEFORE: an UPDATE already holds its phase rows by then, so
--     every writer locks phases first and the plan second, and a statement
--     that moves several phases cannot deadlock with one that moves one.
--   * FOR NO KEY UPDATE, not FOR UPDATE: each writer's foreign key check has
--     already taken FOR KEY SHARE on the same plan row, and two of those
--     upgrading to FOR UPDATE would deadlock.
--   * It also serializes with a change of training_plans.lead (an update of
--     that row), which refuse_season_lead_conflicts judges against phases.
--
-- As the writer (no SECURITY DEFINER): the owner's update policy lets them
-- lock their own plan. A plan they cannot see locks nothing, and the
-- composite foreign key has already refused the phase. New writes only:
-- nothing is re-validated. No column changes, so no sync.stream_changed.

create or replace function public.lock_phase_plan()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  perform 1 from training_plans where id = new.plan_id for no key update;
  return null;
end
$$;

revoke all on function public.lock_phase_plan() from public, anon, authenticated;

create trigger plan_phases_lock_plan
  after insert or update of plan_id, starts_on, ends_on, modality, block_lead on plan_phases
  for each row execute function public.lock_phase_plan();

comment on function public.lock_phase_plan() is
  'Serializes writers of one plan''s phases (ST-54): locks the plan row before '
  'plan_phases_no_overlap and plan_phases_one_lead_per_block read the other phases.';
