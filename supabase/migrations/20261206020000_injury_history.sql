-- Injury history from chat (ST-108). Branch: feat/injury-history.
--
-- On 2026-12-06 the owner told the coach about a knee problem, and about an
-- Achilles and a posterior tibial history behind it. Nothing could record any of
-- it: an episode was only ever opened by a pain check-in, dated today, so
-- get_injuries came back empty and the coach had nowhere to put what it had
-- just been told.
--
-- The shape follows the adaptive-training spec (sections 9 and 14): the coach
-- PROPOSES, the athlete CONFIRMS. A proposal is a row in the same table, not a
-- second table, because confirming one must not mean copying it: the episode
-- the athlete confirms is the episode later check-ins file against. Until it is
-- confirmed it is not a fact, so every view that reads episodes as facts
-- (v_injury_state, v_symptom_episode_state) drops it, and a proposal is read
-- only through v_injury_proposals, which says what it is in its name.
--
-- Injury stays self-reported and never predicted: the coach may only write
-- down what the athlete said, and the athlete is the only one who can make it
-- true. Backdating is the point of the feature, so opened_on/closed_on are the
-- athlete's dates, and a resolved history lands with closed_on set, which is
-- 'closed' in v_injury_state and never counts as current pain.

-- 1. PROVENANCE AND CONFIRMATION --------------------------------------------
alter table symptom_episodes
  add column proposed_by text not null default 'athlete'
    constraint symptom_episodes_proposed_by check (proposed_by in ('athlete', 'coach')),
  add column confirmed_at timestamptz,
  add column dismissed_at timestamptz,
  add column note text
    constraint symptom_episodes_note_len check (note is null or char_length(note) between 1 and 500);

-- Every episode that already exists was opened by the athlete's own pain
-- check-in, which is a confirmation by authorship.
update symptom_episodes set confirmed_at = created_at where confirmed_at is null;

-- The PWA's insert names neither column (and is a single-row insert, so the
-- default applies): what the athlete writes is confirmed on creation, the way a
-- user-authored program is.
alter table symptom_episodes alter column confirmed_at set default now();

alter table symptom_episodes
  add constraint symptom_episodes_athlete_confirmed
    check (proposed_by = 'coach' or confirmed_at is not null),
  add constraint symptom_episodes_confirmed_xor_dismissed
    check (confirmed_at is null or dismissed_at is null);

comment on column symptom_episodes.proposed_by is
  'Who wrote the row: the athlete (a pain check-in) or the coach (propose_injury_episode, '
  'from something the athlete said in chat). Provenance only; never ownership.';
comment on column symptom_episodes.confirmed_at is
  'When the athlete confirmed it. NULL is a pending coach proposal, which is not a fact: '
  'v_injury_state and v_symptom_episode_state exclude it. Only the owner can set it.';
comment on column symptom_episodes.dismissed_at is
  'When the athlete declined a proposal. A dismissed row is kept, never shown, never edited.';
comment on column symptom_episodes.note is
  'The specific structure or context in the athlete''s words ("Achilles tendinopathy", '
  '"approximate: spring 2021"). Owner-only data, never instructions.';

-- 2. THE TRANSITIONS --------------------------------------------------------
--
-- The service role bypasses RLS, so "the coach cannot confirm" is a trigger and
-- not a policy: confirming needs auth.uid() to be the row's owner, which the
-- MCP path (bearer token, no auth.uid()) can never be. A prompt-injected
-- screenshot can make the coach propose; it cannot make anything true.
create or replace function guard_symptom_episode_confirmation()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514',
              hint = 'Only the athlete confirms an injury episode, in the app.';
    end if;
    return new;
  end if;

  if new.proposed_by is distinct from old.proposed_by then
    raise exception 'proposed_by is fixed when the episode is written'
      using errcode = '23514';
  end if;

  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited'
      using errcode = '23514',
            hint = 'Propose the episode again if it should exist.';
  end if;

  if old.confirmed_at is not null then
    if new.confirmed_at is distinct from old.confirmed_at then
      raise exception 'a confirmed episode stays confirmed'
        using errcode = '23514',
              hint = 'Close it with closed_on instead.';
    end if;
    if new.dismissed_at is not null then
      raise exception 'a confirmed episode cannot be dismissed'
        using errcode = '23514';
    end if;
    return new;
  end if;

  -- Pending. Confirming or dismissing is the owner's act alone, stamped with
  -- the server's clock rather than whatever the client sent.
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses an injury proposal'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then new.confirmed_at := now(); end if;
    if new.dismissed_at is not null then new.dismissed_at := now(); end if;
  end if;
  return new;
end;
$$;

create trigger symptom_episodes_confirmation
  before insert or update on symptom_episodes
  for each row execute function guard_symptom_episode_confirmation();

-- The athlete never authors a proposal: what they write is confirmed by
-- writing it. Narrows the insert policy; select and update are unchanged.
drop policy sym_ep_insert on symptom_episodes;
create policy sym_ep_insert on symptom_episodes
  for insert to authenticated
  with check (user_id = auth.uid() and proposed_by = 'athlete');

-- 3. VIEWS: FACTS ARE CONFIRMED ---------------------------------------------
--
-- Rewritten from pg_get_viewdef of the replayed chain. The only change to
-- either body is the confirmed_at filter; v_injury_state also appends
-- proposed_by and note (CREATE OR REPLACE may only add columns at the end).
create or replace view v_injury_state with (security_invoker = true) as
select
  e.id as episode_id,
  e.user_id,
  e.body_region,
  e.side,
  e.opened_on,
  e.closed_on,
  r.first_reported_at,
  r.last_reported_at,
  (r.last_reported_at at time zone app_tz(e.user_id))::date as last_reported_on,
  r.reports,
  r.impact_none,
  r.impact_modified,
  r.impact_stopped,
  case
    when e.closed_on is not null then 'closed'
    when coalesce(r.last_reported_at, e.opened_on::timestamptz) < now() - interval '14 days'
      then 'quiet'
    else 'active'
  end as state,
  e.proposed_by,
  e.note
from symptom_episodes e
cross join lateral (
  select
    min(c.recorded_at) as first_reported_at,
    max(c.recorded_at) as last_reported_at,
    count(*)::int as reports,
    (count(*) filter (where c.training_impact = 'none'))::int as impact_none,
    (count(*) filter (where c.training_impact = 'modified'))::int as impact_modified,
    (count(*) filter (where c.training_impact = 'stopped'))::int as impact_stopped
  from checkins c
  where c.episode_id = e.id
) r
where e.confirmed_at is not null;

create or replace view v_symptom_episode_state with (security_invoker = true) as
with reports as (
  select
    s.id, s.user_id, s.episode_id, s.instrument, s.recall_end, s.recorded_at,
    s.q1, s.q2, s.q3, s.q4, s.severity, s.is_health_problem, s.is_substantial,
    row_number() over (partition by s.episode_id order by s.recall_end desc) as rn,
    s.recall_end
      - lag(s.recall_end) over (partition by s.episode_id order by s.recall_end)
      as gap_days
  from v_ostrc_severity s
),
runs as (
  select reports.*,
    sum(case when gap_days = 7 then 0 else 1 end)
      over (partition by episode_id order by recall_end
            rows between unbounded preceding and current row) as run_id
  from reports
)
select
  e.id as episode_id, e.user_id, e.body_region, e.side, e.opened_on, e.closed_on,
  (e.closed_on is null) as is_open,
  latest.severity        as latest_severity,
  latest.recall_end      as latest_recall_end,
  latest.is_substantial  as latest_is_substantial,
  coalesce(streak.weeks, 0)::int as consecutive_weeks,
  (coalesce(streak.weeks, 0) >= 3) as persistent
from symptom_episodes e
left join lateral (
  select r.severity, r.recall_end, r.is_substantial
    from runs r where r.episode_id = e.id and r.rn = 1
) latest on true
left join lateral (
  select count(*) as weeks
    from runs r
   where r.episode_id = e.id
     and r.run_id = (select r2.run_id from runs r2
                      where r2.episode_id = e.id and r2.rn = 1)
) streak on true
where e.confirmed_at is not null;

-- What is waiting for the athlete's yes or no. Pending only: a confirmed row
-- is in v_injury_state, a dismissed one is nowhere.
create or replace view v_injury_proposals with (security_invoker = true) as
select
  e.id as episode_id,
  e.user_id,
  e.body_region,
  e.side,
  e.opened_on,
  e.closed_on,
  case when e.closed_on is null then 'active' else 'resolved' end as status,
  e.note,
  e.proposed_by,
  e.created_at as proposed_at
from symptom_episodes e
where e.confirmed_at is null
  and e.dismissed_at is null;

comment on view v_injury_proposals is
  'Coach-proposed injury episodes awaiting the athlete. NOT facts: nothing derived may '
  'read this as an injury the athlete has. Confirm with an owner update of confirmed_at.';
