-- Adaptation proposals: the listening loop's output (ST-100, E-F).
-- Branch: feat/listening-adaptation.
-- Spec: docs/superpowers/specs/2026-12-06-adaptive-training-design.md
-- sections 7 (deload, detraining by what stopped, fatigue flags propose and
-- never act), 9 (light-touch wellbeing) and 14 (propose_deload; "never
-- supersede anything before the athlete confirms").
--
-- A load or volume adjustment, a deload, or a replan after a gap is a
-- DECISION the athlete makes from a proposal the coach writes. This table is
-- that proposal, the ST-108 shape phase_transitions and disruptions already
-- use: a coach row lands unconfirmed, only the owner's own session confirms or
-- dismisses it, and once decided nothing on it changes.
--
-- Phase changes are NOT here: they are phase_transitions (propose_phase_change),
-- the only source of phase state. This table covers what happens INSIDE a
-- phase.
--
-- What confirming does: it records the athlete's yes, nothing more. No
-- program, prescription or planned day is rewritten by a trigger. The
-- confirmed adaptation is in v_active_adaptations, the coach reads it in its
-- context block, and applying it to a planned day goes through the existing
-- plan tools (update_planned_workout), whose own rules (locks, approval in
-- chat) still hold. Nothing here can change the training record.
--
-- EVIDENCE is a frozen snapshot of the athlete's own data the proposal was
-- based on, built by the server (not typed by the model), the
-- coach_observations.evidence rule: a MEMORY of a metric, never a live one.
-- It must carry its as_of date and at least one item, so a proposal always
-- cites something. Every mean inside it carries its count (spec section 9),
-- which the builder guarantees; the table checks the shape.
--
-- GUARDRAILS are ST-97's (the deterministic rules engine, built in parallel).
-- This migration does not encode any rule's band: a CONVENTION band in a CHECK
-- could not be overridden, which the spec requires. `guardrail` records what
-- the engine said at proposal time; until the engine lands the server writes
-- {"status": "not_evaluated"} and says so to the coach. The seam is
-- supabase/functions/mcp-server/lib/adaptation.ts `checkGuardrails`.

-- 1. SHAPE VALIDATORS ---------------------------------------------------------

-- The change itself, by kind. Keys are closed; bounds are sanity, not rules.
--   volume_pct        -100..50   relative change in volume (sets, or running
--                                time/distance), e.g. -40 for a deload
--   load_pct          -60..20    relative change in load (strength) or
--                                intensity target (running)
--   intensity         'held' | 'reduced' | 'increased'
--   repeat_last_week  boolean    the 8-14 day gap answer for running
--   drop_back_weeks   0..8       the 15-28 day gap answer
--   restart_phase     boolean    the >28 day gap answer
--   first_session_pct 50..100    "first session at about 90% of the previous load"
--   easy_days         0..60      illness: one easy day per day of fever
--   swap              'easy_for_quality' | 'rest_for_session' | 'shorter_session'
--                     | 'lower_body_for_upper' | 'run_for_cross_training'
--   note              string <= 300
create or replace function public.adaptation_change_valid(p_kind text, p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_key text;
  v_num numeric;
begin
  if p is null or jsonb_typeof(p) <> 'object' or p = '{}'::jsonb then
    return false;
  end if;
  for v_key in select jsonb_object_keys(p) loop
    case v_key
      when 'volume_pct', 'load_pct', 'drop_back_weeks', 'first_session_pct', 'easy_days' then
        if jsonb_typeof(p -> v_key) <> 'number' then return false; end if;
        v_num := (p ->> v_key)::numeric;
        if v_key = 'volume_pct' and v_num not between -100 and 50 then return false; end if;
        if v_key = 'load_pct' and v_num not between -60 and 20 then return false; end if;
        if v_key = 'drop_back_weeks' and (v_num not between 0 and 8 or v_num <> trunc(v_num)) then return false; end if;
        if v_key = 'first_session_pct' and v_num not between 50 and 100 then return false; end if;
        if v_key = 'easy_days' and (v_num not between 0 and 60 or v_num <> trunc(v_num)) then return false; end if;
      when 'intensity' then
        if jsonb_typeof(p -> v_key) <> 'string'
           or (p ->> v_key) not in ('held', 'reduced', 'increased') then
          return false;
        end if;
      when 'repeat_last_week', 'restart_phase' then
        if jsonb_typeof(p -> v_key) <> 'boolean' then return false; end if;
      when 'swap' then
        if jsonb_typeof(p -> v_key) <> 'string'
           or (p ->> v_key) not in ('easy_for_quality', 'rest_for_session', 'shorter_session',
                                    'lower_body_for_upper', 'run_for_cross_training') then
          return false;
        end if;
      when 'note' then
        if jsonb_typeof(p -> v_key) <> 'string' or char_length(p ->> v_key) > 300 then return false; end if;
      else
        return false;
    end case;
  end loop;
  -- What each kind must say. A deload says how much volume comes off; an
  -- adjustment says what it adjusts; a replan says which answer to a gap; a
  -- swap says what is swapped.
  return coalesce(case p_kind
    when 'deload'            then p ? 'volume_pct' and (p ->> 'volume_pct')::numeric < 0
    when 'load_adjustment'   then p ? 'load_pct'
    when 'volume_adjustment' then p ? 'volume_pct'
    when 'detraining_replan' then p ?| array['repeat_last_week', 'drop_back_weeks', 'restart_phase',
                                             'first_session_pct', 'volume_pct']
    when 'illness_swap'      then p ?| array['swap', 'easy_days']
    when 'stress_swap'       then p ? 'swap'
    else false
  end, false);
end
$$;

-- The frozen evidence: {as_of: 'YYYY-MM-DD', items: [ {...}, ... ], ...}.
create or replace function public.adaptation_evidence_valid(p jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  -- coalesce: a CHECK that evaluates to NULL passes, and a missing key here
  -- would otherwise make every comparison NULL.
  select coalesce(
       p is not null
       and jsonb_typeof(p) = 'object'
       and jsonb_typeof(p -> 'as_of') = 'string'
       and (p ->> 'as_of') ~ '^\d{4}-\d{2}-\d{2}$'
       and jsonb_typeof(p -> 'items') = 'array'
       and jsonb_array_length(p -> 'items') between 1 and 60
       and pg_column_size(p) <= 32768,
       false)
$$;

-- 2. THE TABLE ----------------------------------------------------------------
create table adaptation_proposals (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind          text not null
    constraint adaptation_proposals_kind check (kind in (
      'deload', 'load_adjustment', 'volume_adjustment', 'detraining_replan',
      'illness_swap', 'stress_swap')),
  -- Strength and running are equals: every kind exists for both sides.
  modality      text not null
    constraint adaptation_proposals_modality check (modality in ('strength', 'running', 'both')),
  -- Optional scope: one lift, one phase, the disruption that prompted it.
  exercise_id   text references exercises (id),
  phase_id      uuid,
  disruption_id uuid references disruptions (id),
  starts_on     date not null,
  -- Every proposal has a window: a deload is a week, a replan covers the
  -- return. Open-ended changes are phase changes, not adaptations.
  ends_on       date not null,
  change        jsonb not null,
  -- "Each replan comes with an explanation citing the athlete's own data."
  explanation   text not null
    constraint adaptation_proposals_explanation_len check (char_length(btrim(explanation)) between 1 and 1000),
  evidence      jsonb not null
    constraint adaptation_proposals_evidence_shape check (public.adaptation_evidence_valid(evidence)),
  guardrail     jsonb not null default '{"status": "not_evaluated"}'::jsonb
    constraint adaptation_proposals_guardrail_shape check (
      coalesce(jsonb_typeof(guardrail) = 'object'
               and guardrail ->> 'status' in ('not_evaluated', 'passed', 'warned', 'refused')
               and pg_column_size(guardrail) <= 8192, false)),
  proposed_by   text not null default 'athlete'
    constraint adaptation_proposals_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at    timestamptz not null default now(),
  confirmed_at  timestamptz default now(),
  confirmed_by  uuid,
  dismissed_at  timestamptz,
  constraint adaptation_proposals_id_user unique (id, user_id),
  constraint adaptation_proposals_phase_user_fkey
    foreign key (phase_id, user_id) references plan_phases (id, user_id),
  constraint adaptation_proposals_dates check (ends_on >= starts_on and ends_on - starts_on <= 84),
  constraint adaptation_proposals_change_valid check (public.adaptation_change_valid(kind, change)),
  constraint adaptation_proposals_exercise_is_strength check (exercise_id is null or modality = 'strength'),
  -- A rule that refused the draft is not a proposal: the model fixes it.
  constraint adaptation_proposals_not_refused check (guardrail ->> 'status' <> 'refused'),
  constraint adaptation_proposals_athlete_confirmed check (proposed_by = 'coach' or confirmed_at is not null),
  constraint adaptation_proposals_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null)
);

comment on table adaptation_proposals is
  'Load/volume adjustments, deloads, gap replans and illness/stress swaps (ST-100). A '
  'coach row is a PROPOSAL until the athlete confirms it in the app; confirming records '
  'the decision and rewrites nothing. evidence is a frozen snapshot, never a live metric. '
  'Append-only once decided; no delete policy.';
comment on column adaptation_proposals.evidence is
  'The athlete''s own data the proposal cites, built by the server at proposal time and '
  'frozen. Never read as a current metric (the coach_observations.evidence rule).';
comment on column adaptation_proposals.guardrail is
  'What the guardrails engine (ST-97) said at proposal time. not_evaluated until it lands.';

create index idx_adaptation_proposals_user on adaptation_proposals (user_id, starts_on desc);
create index idx_adaptation_proposals_phase on adaptation_proposals (phase_id, user_id);
create index idx_adaptation_proposals_exercise on adaptation_proposals (exercise_id);
create index idx_adaptation_proposals_disruption on adaptation_proposals (disruption_id)
  where disruption_id is not null;
-- At most one PENDING proposal per scope, so two concurrent identical calls
-- cannot leave two cards. A null exercise is a value here (whole side).
create unique index uq_adaptation_proposals_pending on adaptation_proposals
  (user_id, kind, modality, coalesce(exercise_id, ''), starts_on, ends_on)
  where confirmed_at is null and dismissed_at is null;

-- 3. THE GUARD ----------------------------------------------------------------
create or replace function guard_adaptation_proposal()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_today date;
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms an adaptation, in the app.';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed adaptation'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'', confirmed_at null) instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    -- The scope belongs to the same athlete. phase_id is pinned by its
    -- composite key; a disruption is checked here (its table has no
    -- (id, user_id) key to point at).
    if new.disruption_id is not null and not exists (
         select 1 from disruptions d where d.id = new.disruption_id and d.user_id = new.user_id) then
      raise exception 'disruption % is not this athlete''s', new.disruption_id using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.kind, new.modality, new.exercise_id, new.phase_id, new.disruption_id,
      new.starts_on, new.ends_on, new.change, new.explanation, new.evidence, new.guardrail,
      new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.kind, old.modality, old.exercise_id, old.phase_id, old.disruption_id,
      old.starts_on, old.ends_on, old.change, old.explanation, old.evidence, old.guardrail,
      old.proposed_by, old.created_at) then
    raise exception 'an adaptation proposal is decided as written; propose a new one'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed adaptation stays confirmed' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses an adaptation'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
      -- A proposal whose window has passed describes a week that is over.
      v_today := (now() at time zone app_tz(old.user_id))::date;
      if old.ends_on < v_today then
        raise exception 'this proposal''s window ended on %; it can only be dismissed', old.ends_on
          using errcode = '23514', hint = 'Ask the coach for a fresh proposal from today''s data.';
      end if;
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

revoke all on function guard_adaptation_proposal() from public, anon, authenticated;

create trigger adaptation_proposals_guard
  before insert or update on adaptation_proposals
  for each row execute function guard_adaptation_proposal();

-- RLS: owner reads; owner inserts their own (athlete) adaptations; owner
-- updates only to confirm or dismiss (the trigger pins the rest). No delete.
alter table adaptation_proposals enable row level security;

create policy adaptation_proposals_select on adaptation_proposals
  for select to authenticated using (user_id = (select auth.uid()));
-- The exercise must be one the caller can see (the goals and events rule).
create policy adaptation_proposals_insert on adaptation_proposals
  for insert to authenticated
  with check (user_id = (select auth.uid()) and proposed_by = 'athlete'
              and (exercise_id is null or exists (select 1 from exercises e where e.id = exercise_id)));
create policy adaptation_proposals_update on adaptation_proposals
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 4. READS --------------------------------------------------------------------

-- Waiting for the athlete's yes or no. A proposal whose window has ended is
-- not waiting any more: it can only be dismissed, and is listed as stale so
-- the app can clear it.
create or replace view v_adaptation_proposals with (security_invoker = true) as
select a.id as proposal_id, a.user_id, a.kind, a.modality, a.exercise_id, a.phase_id,
       a.disruption_id, a.starts_on, a.ends_on, a.change, a.explanation, a.evidence,
       a.guardrail, a.proposed_by, a.created_at as proposed_at,
       (a.ends_on < (now() at time zone app_tz(a.user_id))::date) as stale
  from adaptation_proposals a
 where a.confirmed_at is null and a.dismissed_at is null;

comment on view v_adaptation_proposals is
  'Coach-proposed adaptations awaiting the athlete. NOT decisions. stale: the window '
  'has ended, so it can only be dismissed.';

-- Confirmed adaptations whose window covers the athlete's today, or starts
-- within the next two weeks.
create or replace view v_active_adaptations with (security_invoker = true) as
select a.id as adaptation_id, a.user_id, a.kind, a.modality, a.exercise_id, a.phase_id,
       a.disruption_id, a.starts_on, a.ends_on, a.change, a.explanation, a.proposed_by,
       a.confirmed_at,
       (a.starts_on <= t.today) as in_effect
  from adaptation_proposals a
  cross join lateral (select (now() at time zone app_tz(a.user_id))::date as today) t
 where a.confirmed_at is not null
   and a.ends_on >= t.today
   and a.starts_on <= t.today + 14;

comment on view v_active_adaptations is
  'Confirmed adaptations in effect today (in_effect) or starting within 14 days. The '
  'athlete''s decisions; the evidence they were made from stays on the proposal row.';

-- 5. EVENT-DRIVEN ASKS: the kinds widen (spec sections 9 and 12) --------------
--
-- report_prompts records every ask and every skip: the denominator that says
-- whether asking works at all. session_rpe is the one-tap offer after a run
-- or lift; red_flag and stage_check are asked only when pain words appear or
-- a return-to stage is due. The one-a-day cap is applied where asks are
-- CHOSEN (v_event_ask_today, next migration), never by refusing a row here:
-- a recorded skip is a fact and is never refused.
alter table report_prompts drop constraint report_prompts_kind_check;
alter table report_prompts add constraint report_prompts_kind_check check (kind in (
  'daily_readiness', 'ostrc_weekly', 'next_morning_pain', 'followup',
  'session_rpe', 'red_flag', 'stage_check'));
