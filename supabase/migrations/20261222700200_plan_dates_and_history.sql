-- ST-62 (BE-124): phases stay inside their plan's dates, and a superseded
-- plan is history.
--
-- Both rules existed only in the MCP tool. The owner's RLS insert and update
-- policies are a second writer, and through them:
--   * a phase could lie outside its plan, or a plan's dates could be pulled in
--     past its phases;
--   * a superseded plan and its phases could be rewritten, added to, or made
--     live again, although a revision is a new row and the old one is kept as
--     what was planned (docs/rules/plans.md, "Training plans and phases").
--
-- NOT decided here: whether a CONFIRMED plan that is still live may be edited
-- in place. 20260905060000 left the owner's update policy for the app to use
-- later, and the season's lead is changed that way today. Live plans stay
-- editable, within their dates.
--
-- New writes only. A phase already outside its plan keeps every edit that does
-- not touch its dates, and widening a plan is always allowed. No column
-- changes, so no sync.stream_changed.

-- 1. PHASES -------------------------------------------------------------------
-- AFTER ROW and locking the plan, as plan_phases_lock_plan does (20261222200000,
-- which explains FOR NO KEY UPDATE and phases-before-plan). It locks for itself
-- because that trigger does not fire for a phase's text, and superseding the
-- plan must not slip past a write here. Two plans only when a phase is moved
-- between them; locked in id order.
create or replace function public.guard_phase_plan()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_plan record;
begin
  if tg_op = 'UPDATE' and new is not distinct from old then
    return null;
  end if;
  for v_plan in
    select id, starts_on, ends_on, superseded_at
      from training_plans
     where id = new.plan_id or (tg_op = 'UPDATE' and id = old.plan_id)
     order by id
       for no key update
  loop
    if v_plan.superseded_at is not null then
      raise exception 'plan % was superseded; its phases are history', v_plan.id
        using errcode = '23514', hint = 'Change the live plan, or write a new one.';
    end if;
    if v_plan.id = new.plan_id
       and (tg_op = 'INSERT'
            or (new.plan_id, new.starts_on, new.ends_on)
               is distinct from (old.plan_id, old.starts_on, old.ends_on))
       and (new.starts_on < v_plan.starts_on or new.ends_on > v_plan.ends_on) then
      raise exception 'phase "%" (% to %) is outside its plan (% to %)',
        new.name, new.starts_on, new.ends_on, v_plan.starts_on, v_plan.ends_on
        using errcode = '23514', hint = 'Widen the plan first, or move the phase inside it.';
    end if;
  end loop;
  return null;
end
$$;

revoke all on function public.guard_phase_plan() from public, anon, authenticated;

-- Named to fire after the overlap and one-lead rules, whose errors are unchanged.
create trigger plan_phases_within_plan
  after insert or update on public.plan_phases
  for each row execute function public.guard_phase_plan();

comment on function public.guard_phase_plan() is
  'ST-62: a phase fits its plan''s dates, and a superseded plan''s phases do not change.';

-- 2. PLANS --------------------------------------------------------------------
create or replace function public.guard_training_plan()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_phase record;
begin
  if new is not distinct from old then
    return null;
  end if;
  if old.superseded_at is not null then
    raise exception 'plan % was superseded; it is history', old.id
      using errcode = '23514', hint = 'A revision is a new plan.';
  end if;
  -- Only a side that was pulled in is judged, so widening always works.
  if new.starts_on > old.starts_on or new.ends_on < old.ends_on then
    select p.name, p.starts_on, p.ends_on into v_phase
      from plan_phases p
     where p.plan_id = new.id
       and ((new.starts_on > old.starts_on and p.starts_on < new.starts_on)
         or (new.ends_on < old.ends_on and p.ends_on > new.ends_on))
     order by p.position
     limit 1;
    if found then
      raise exception 'phase "%" (% to %) would be outside the plan (% to %)',
        v_phase.name, v_phase.starts_on, v_phase.ends_on, new.starts_on, new.ends_on
        using errcode = '23514', hint = 'Move the phase first.';
    end if;
  end if;
  return null;
end
$$;

revoke all on function public.guard_training_plan() from public, anon, authenticated;

create trigger training_plans_history_and_dates
  after update on public.training_plans
  for each row execute function public.guard_training_plan();

comment on function public.guard_training_plan() is
  'ST-62: a superseded plan does not change, and a plan''s dates are not pulled in past its phases.';

-- 3. WHAT IS ALREADY OUTSIDE: COUNTED, NEVER CHANGED -----------------------------
do $$
declare
  v_live bigint;
  v_old bigint;
begin
  select count(*) filter (where t.superseded_at is null),
         count(*) filter (where t.superseded_at is not null)
    into v_live, v_old
    from public.plan_phases p
    join public.training_plans t on t.id = p.plan_id
   where p.starts_on < t.starts_on or p.ends_on > t.ends_on;
  raise notice 'ST-62: % phase(s) of live plans and % of superseded plans are outside their plan''s dates', v_live, v_old;
end
$$;
