-- #257 (ST-54, BE-099): two owner statements that each change several phases
-- of one plan queue instead of deadlocking.
--
-- plan_phases_lock_plan (20261222200000) is an AFTER ROW trigger, so a
-- statement holds all its phase rows before it locks the plan. That file says
-- a statement that moves several phases cannot deadlock with one that moves
-- one, which holds; two that each move several can lock the phases in
-- different orders (40P01), because an UPDATE locks in the order it scans.
--
-- As in 20261222800000: the owner's statement takes the athlete's lock before
-- any row. The key is the one replace_training_plan and
-- confirm_season_proposal already take first, so every writer orders the same
-- way: athlete, phases, plan. A change of training_plans.lead locks only the
-- plan row, and an insert locks no phase another writer can want, so neither
-- needs it. The plan row lock stays: it is what those two wait on.
--
-- The service role (no auth.uid()) writes phases only inside
-- replace_training_plan, which holds the key.

create function public.lock_phase_writer()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtextextended('training_plan:' || auth.uid()::text, 0));
  end if;
  return null;
end;
$$;

revoke all on function public.lock_phase_writer() from public, anon, authenticated;

create trigger plan_phases_writer_lock
  before update on public.plan_phases
  for each statement execute function public.lock_phase_writer();
