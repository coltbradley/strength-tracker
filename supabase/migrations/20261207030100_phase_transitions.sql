-- Phase transitions: the ONLY source of phase state (ST-98).
-- Branch: feat/seasons-schema.
--
-- Spec section 5: "Phase state is derived from phase_transitions, never stored
-- twice. Date changes (extend, drop back) are revisions recorded as
-- transitions, not edits in place." So nothing on plan_phases says which phase
-- is current or how long it has run. A transition says "from this day, the
-- athlete is in that phase", and v_phase_state reads the latest confirmed one
-- per side (strength, running) of the live plan.
--
-- Proposed, then confirmed, the ST-108 shape (20261206020000): a coach row
-- lands unconfirmed and is NOT state until the athlete confirms it. A trigger
-- refuses every confirmation that is not the owner's own session, and refuses
-- any row that arrives already confirmed unless the owner is writing it, so
-- the service-role MCP path can propose and can never make anything true.
--
-- Append-only: no delete policy, and once a row is decided (confirmed or
-- dismissed) nothing on it changes. A wrong transition is answered by a new
-- one (drop_back, restart), which is also what the athlete actually did.
--
-- The snapshot is the gate evaluation the athlete saw when they confirmed: a
-- MEMORY of a metric, like coach_observations.evidence, never a live one. No
-- view, chart or tool may read it as a current metric.

create table phase_transitions (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plan_id         uuid not null,
  from_phase_id   uuid,
  to_phase_id     uuid not null,
  kind            text not null
    constraint phase_transitions_kind check (kind in (
      'start', 'advance', 'extend', 'repeat', 'drop_back', 'restart', 'skip')),
  -- The athlete's date: backdatable ("I actually started the taper Monday"),
  -- and future-dated for a planned advance, which becomes state on the day.
  effective_on    date not null,
  -- extend and drop_back revise when the phase now ends. Recorded here, never
  -- written over plan_phases.ends_on.
  revised_ends_on date,
  reason          text
    constraint phase_transitions_reason_len check (reason is null or char_length(reason) between 1 and 500),
  snapshot        jsonb not null default '{}'::jsonb
    constraint phase_transitions_snapshot_shape check (
      jsonb_typeof(snapshot) = 'object' and pg_column_size(snapshot) <= 16384),
  proposed_by     text not null default 'athlete'
    constraint phase_transitions_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at      timestamptz not null default now(),
  -- The athlete's own write is confirmed by writing it (the column default),
  -- the way a user-authored program is. A coach row passes null.
  confirmed_at    timestamptz default now(),
  confirmed_by    uuid,
  dismissed_at    timestamptz,
  constraint phase_transitions_plan_user_fkey
    foreign key (plan_id, user_id) references training_plans (id, user_id) on delete cascade,
  constraint phase_transitions_to_phase_user_fkey
    foreign key (to_phase_id, user_id) references plan_phases (id, user_id),
  constraint phase_transitions_from_phase_user_fkey
    foreign key (from_phase_id, user_id) references plan_phases (id, user_id),
  constraint phase_transitions_athlete_confirmed
    check (proposed_by = 'coach' or confirmed_at is not null),
  constraint phase_transitions_confirmed_xor_dismissed
    check (confirmed_at is null or dismissed_at is null),
  -- 'start' enters a season's first phase on a side; everything else moves
  -- from somewhere.
  constraint phase_transitions_from_shape
    check ((kind = 'start') = (from_phase_id is null)),
  -- extend and repeat stay in the phase; extend says until when.
  constraint phase_transitions_same_phase
    check (kind not in ('extend', 'repeat') or from_phase_id = to_phase_id),
  constraint phase_transitions_extend_dates
    check (kind <> 'extend' or (revised_ends_on is not null and revised_ends_on >= effective_on)),
  constraint phase_transitions_revised_after
    check (revised_ends_on is null or revised_ends_on >= effective_on)
);

comment on table phase_transitions is
  'The ONLY source of phase state (adaptive-training spec section 5). Append-only. A '
  'coach row (propose_phase_change) is a PROPOSAL until the athlete confirms it in the '
  'app; v_phase_state reads confirmed rows of the live plan only. snapshot is the gate '
  'evaluation the athlete saw: a memory, never a live metric.';
comment on column phase_transitions.snapshot is
  'What the gates said when this was proposed or confirmed, frozen. Never read as a '
  'current metric (the coach_observations.evidence rule).';

create index idx_phase_transitions_plan
  on phase_transitions (user_id, plan_id, effective_on desc);
create index idx_phase_transitions_to_phase on phase_transitions (to_phase_id);
create index idx_phase_transitions_from_phase on phase_transitions (from_phase_id)
  where from_phase_id is not null;

-- THE GUARD -------------------------------------------------------------------
-- A confirmation must describe the athlete's actual state (review of PR #49):
-- a 'start' only where no confirmed phase is in effect yet on the to-phase's
-- sides, anything else only FROM the phase the athlete is in, on every side
-- the from-phase trains, as of effective_on. "In" uses v_phase_state's rule:
-- the latest confirmed transition on that side, ties to the later
-- confirmation. Serialised per athlete so two confirmations cannot both pass.
create or replace function assert_transition_current(
  p_user uuid, p_plan uuid, p_id uuid, p_kind text, p_from uuid, p_to uuid, p_on date)
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_tracks text[];
  v_track text;
  v_cur uuid;
  v_mod text;
begin
  perform pg_advisory_xact_lock(hashtextextended('phase_transition:' || p_user::text, 0));
  select modality into v_mod from plan_phases
   where id = case when p_kind = 'start' or p_from is null then p_to else p_from end;
  v_tracks := case v_mod when 'both' then array['strength', 'running'] else array[v_mod] end;
  foreach v_track in array v_tracks loop
    select pt.to_phase_id into v_cur
      from phase_transitions pt
      join plan_phases p on p.id = pt.to_phase_id
     where pt.user_id = p_user and pt.plan_id = p_plan and pt.id <> p_id
       and pt.confirmed_at is not null and pt.effective_on <= p_on
       and (p.modality = v_track or p.modality = 'both')
     order by pt.effective_on desc, pt.confirmed_at desc, pt.created_at desc, pt.id desc
     limit 1;
    if p_kind = 'start' or p_from is null then
      if v_cur is not null then
        raise exception 'the % side already has a phase in effect on %; a start would rewrite it', v_track, p_on
          using errcode = '23514',
                hint = 'Dismiss this proposal and propose a change from the current phase.';
      end if;
    elsif v_cur is distinct from p_from then
      raise exception 'this change starts from a phase the athlete is no longer in on the % side', v_track
        using errcode = '23514',
              hint = 'Dismiss this proposal and propose it again from the current phase.';
    end if;
    v_cur := null;
  end loop;
end;
$$;

revoke all on function assert_transition_current(uuid, uuid, uuid, text, uuid, uuid, date) from public, anon;
-- Called from the guard trigger as the confirming athlete, so EXECUTE is
-- needed; it reads only RLS-visible rows and can only raise.
grant execute on function assert_transition_current(uuid, uuid, uuid, text, uuid, uuid, date) to authenticated;

create or replace function guard_phase_transition()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_superseded timestamptz;
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514',
              hint = 'Only the athlete confirms a phase change, in the app.';
    end if;
    -- A confirmed row is phase STATE. Only the owner's own session writes
    -- state; the service role (no auth.uid()) cannot, whatever proposed_by says.
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed phase transition'
          using errcode = '42501',
                hint = 'Propose it (proposed_by = ''coach'', confirmed_at null) instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    -- Both phases belong to the plan the row names, and that plan is live:
    -- a transition into a superseded season changes nothing and would only
    -- confuse the history.
    if not exists (select 1 from plan_phases p
                    where p.id = new.to_phase_id and p.plan_id = new.plan_id) then
      raise exception 'to_phase_id is not a phase of plan %', new.plan_id using errcode = '23514';
    end if;
    if new.from_phase_id is not null and not exists (
         select 1 from plan_phases p where p.id = new.from_phase_id and p.plan_id = new.plan_id) then
      raise exception 'from_phase_id is not a phase of plan %', new.plan_id using errcode = '23514';
    end if;
    select superseded_at into v_superseded from training_plans where id = new.plan_id;
    if v_superseded is not null then
      raise exception 'plan % was superseded; a transition belongs to the live season', new.plan_id
        using errcode = '23514';
    end if;
    if new.confirmed_at is not null then
      perform assert_transition_current(new.user_id, new.plan_id, new.id, new.kind,
        new.from_phase_id, new.to_phase_id, new.effective_on);
    end if;
    return new;
  end if;

  -- UPDATE: everything but the decision is fixed at insert.
  if (new.id, new.user_id, new.plan_id, new.from_phase_id, new.to_phase_id, new.kind,
      new.effective_on, new.revised_ends_on, new.reason, new.snapshot, new.proposed_by,
      new.created_at)
     is distinct from
     (old.id, old.user_id, old.plan_id, old.from_phase_id, old.to_phase_id, old.kind,
      old.effective_on, old.revised_ends_on, old.reason, old.snapshot, old.proposed_by,
      old.created_at) then
    raise exception 'a phase transition is append-only; record a new one'
      using errcode = '23514',
            hint = 'A wrong transition is answered by another (drop_back, restart).';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed transition stays confirmed' using errcode = '23514';
    end if;
    return new;
  end if;

  -- Pending: confirming or dismissing is the owner's act alone, stamped with
  -- the server's clock and the owner's id rather than whatever was sent.
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a phase change'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
      select superseded_at into v_superseded from training_plans where id = old.plan_id;
      if v_superseded is not null then
        raise exception 'plan % was superseded; this proposal can only be dismissed', old.plan_id
          using errcode = '23514';
      end if;
      perform assert_transition_current(old.user_id, old.plan_id, old.id, old.kind,
        old.from_phase_id, old.to_phase_id, old.effective_on);
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    else
      new.dismissed_at := now();
      new.confirmed_by := null;
    end if;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function guard_phase_transition() from public, anon, authenticated;

create trigger phase_transitions_guard
  before insert or update on phase_transitions
  for each row execute function guard_phase_transition();

-- RLS: owner reads; owner inserts their OWN (athlete) transitions; owner
-- updates only to confirm or dismiss (the trigger pins the rest). No delete
-- policy: this table is append-only.
alter table phase_transitions enable row level security;

create policy phase_transitions_select on phase_transitions
  for select to authenticated using (user_id = auth.uid());
create policy phase_transitions_insert on phase_transitions
  for insert to authenticated
  with check (user_id = auth.uid() and proposed_by = 'athlete');
create policy phase_transitions_update on phase_transitions
  for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- DERIVED STATE ---------------------------------------------------------------
--
-- One row per side (strength, running) of each live plan that has a confirmed
-- transition in effect: the latest confirmed transition whose effective_on is
-- on or before the athlete's own today, among phases that train that side (a
-- 'both' phase trains both). Ties on the date go to the later confirmation.
--
--   phase_started_on  the latest confirmed entry into this phase that is not
--                     an extend: a repeat or restart starts the clock again,
--                     an extend does not.
--   current_ends_on   the latest revised_ends_on recorded since then, else the
--                     phase's planned length counted from phase_started_on.
--
-- Nothing here evaluates a gate. Gate status is the guardrails engine's, in
-- SQL, next; this is where it will look up which phase to evaluate.
create or replace view v_phase_state with (security_invoker = true) as
with live as (
  select tp.id, tp.user_id
    from training_plans tp
   where tp.superseded_at is null
),
confirmed as (
  select pt.id, pt.user_id, pt.plan_id, pt.from_phase_id, pt.to_phase_id, pt.kind,
         pt.effective_on, pt.revised_ends_on, pt.confirmed_at, pt.created_at,
         p.name as phase_name, p.kind as phase_kind, p.modality,
         p.starts_on as planned_starts_on, p.ends_on as planned_ends_on,
         (now() at time zone app_tz(pt.user_id))::date as today
    from phase_transitions pt
    join live l on l.id = pt.plan_id and l.user_id = pt.user_id
    join plan_phases p on p.id = pt.to_phase_id and p.user_id = pt.user_id
   where pt.confirmed_at is not null
),
by_track as (
  select c.*, tr.track
    from confirmed c
    join (values ('strength'), ('running')) as tr(track)
      on c.modality = tr.track or c.modality = 'both'
   where c.effective_on <= c.today
),
latest as (
  select distinct on (b.user_id, b.plan_id, b.track) b.*
    from by_track b
   order by b.user_id, b.plan_id, b.track, b.effective_on desc, b.confirmed_at desc,
            b.created_at desc, b.id desc
)
select
  l.user_id,
  l.plan_id,
  l.track,
  l.to_phase_id                                   as phase_id,
  l.phase_name,
  l.phase_kind,
  l.modality,
  l.id                                            as transition_id,
  l.kind                                          as transition_kind,
  l.effective_on                                  as transition_on,
  coalesce(run.started_on, l.effective_on)        as phase_started_on,
  l.planned_starts_on,
  l.planned_ends_on,
  coalesce(rev.revised_ends_on,
           coalesce(run.started_on, l.effective_on) + (l.planned_ends_on - l.planned_starts_on))
                                                  as current_ends_on,
  (l.today - coalesce(run.started_on, l.effective_on))::int as days_in_phase
from latest l
left join lateral (
  select max(b.effective_on) as started_on
    from by_track b
   where b.user_id = l.user_id and b.plan_id = l.plan_id and b.track = l.track
     and b.to_phase_id = l.to_phase_id and b.kind <> 'extend'
) run on true
left join lateral (
  select b.revised_ends_on
    from by_track b
   where b.user_id = l.user_id and b.plan_id = l.plan_id and b.track = l.track
     and b.to_phase_id = l.to_phase_id and b.revised_ends_on is not null
     and b.effective_on >= coalesce(run.started_on, l.effective_on)
   order by b.effective_on desc, b.confirmed_at desc, b.created_at desc
   limit 1
) rev on true;

comment on view v_phase_state is
  'Current phase per side (strength, running) of the live season, derived ONLY from '
  'confirmed phase_transitions in effect on the athlete''s today. No stored state.';

-- What is waiting for the athlete's yes or no. Pending only, live plan only:
-- a proposal against a superseded season can no longer be confirmed.
create or replace view v_phase_transition_proposals with (security_invoker = true) as
select pt.id as transition_id, pt.user_id, pt.plan_id, pt.from_phase_id, pt.to_phase_id,
       pt.kind, pt.effective_on, pt.revised_ends_on, pt.reason, pt.snapshot,
       pt.proposed_by, pt.created_at as proposed_at
  from phase_transitions pt
  join training_plans tp on tp.id = pt.plan_id and tp.user_id = pt.user_id
 where pt.confirmed_at is null
   and pt.dismissed_at is null
   and tp.superseded_at is null;

comment on view v_phase_transition_proposals is
  'Coach-proposed phase changes awaiting the athlete. NOT state: v_phase_state ignores '
  'them. Confirm with an owner update of confirmed_at.';
