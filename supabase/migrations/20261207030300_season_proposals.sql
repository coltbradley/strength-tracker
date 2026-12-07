-- Season proposals: the coach drafts, the athlete confirms (ST-98).
-- Branch: feat/seasons-schema.
--
-- docs/decisions.md 2026-12-06: "The in-app coach may draft seasons and phase
-- changes. None takes effect until the athlete confirms it in the app, and a
-- draft never supersedes the live plan." set_training_plan supersedes the live
-- plan the moment it is called, so drafting cannot go through it.
--
-- Why a table of its own rather than an unconfirmed training_plans row (the
-- ST-108 "same table" shape, which phase_transitions and disruptions do use):
-- "live plan" is `superseded_at is null` to every reader that exists -- the
-- PWA (data.ts), get_training_plan, upsert_program's phase lookup, the coach's
-- context block -- and the partial unique index allows exactly one such row.
-- A draft in that table would either collide with the live plan or have to be
-- excluded by every one of those readers, and the one that forgot would be a
-- draft acting as the plan. A draft that is not in training_plans at all
-- cannot be mistaken for it by anything.
--
-- So a proposal is the whole season as data: objective, dates, lead, goals,
-- phases (with their typed exit gates) and the events it is built around. It
-- is validated when it is written, with the same vocabulary the live tables
-- enforce, so a draft the coach writes is one the athlete can confirm.
-- confirm_season_proposal() is the ONLY path from a proposal to a live plan:
-- it runs as the athlete (SECURITY INVOKER, auth.uid() required), and the
-- triggers below refuse every other way of marking a proposal confirmed or of
-- writing a plan that claims to come from one.

-- 1. VALIDATORS ---------------------------------------------------------------
create or replace function public.iso_date_or_null(p jsonb)
returns date
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  if p is null or jsonb_typeof(p) <> 'string' or (p #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$' then
    return null;
  end if;
  return (p #>> '{}')::date;
exception when others then
  return null;
end
$$;

create or replace function public.season_phases_valid(p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_ph jsonb;
  v_key text;
  v_kind text;
  v_mod text;
  v_s date;
  v_e date;
  v_starts date[] := '{}';
  v_ends date[] := '{}';
  v_mods text[] := '{}';
  i int;
  j int;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between 1 and 24 then
    return false;
  end if;
  for v_ph in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v_ph) <> 'object' then return false; end if;
    for v_key in select jsonb_object_keys(v_ph) loop
      if v_key not in ('name', 'kind', 'modality', 'starts_on', 'ends_on', 'focus',
                       'progression', 'sessions_per_week', 'primary_exercise_ids', 'notes',
                       'exit_gates', 'rules', 'periodization_model', 'block_lead') then
        return false;
      end if;
    end loop;
    if jsonb_typeof(v_ph -> 'name') is distinct from 'string'
       or char_length(btrim(v_ph ->> 'name')) not between 1 and 60
       or (v_ph ->> 'name') ~ '[[:cntrl:]]' then
      return false;
    end if;
    v_kind := v_ph ->> 'kind';
    v_mod := v_ph ->> 'modality';
    -- A drafted season names what each phase IS; only legacy phases may not.
    if v_kind is null or v_mod is null or v_mod not in ('strength', 'running', 'both')
       or not public.phase_kind_fits(v_kind, v_mod) then
      return false;
    end if;
    v_s := public.iso_date_or_null(v_ph -> 'starts_on');
    v_e := public.iso_date_or_null(v_ph -> 'ends_on');
    if v_s is null or v_e is null or v_e < v_s then return false; end if;
    if v_ph ? 'focus' and (jsonb_typeof(v_ph -> 'focus') <> 'string' or char_length(v_ph ->> 'focus') > 300) then
      return false;
    end if;
    if v_ph ? 'progression' and (jsonb_typeof(v_ph -> 'progression') <> 'string'
                                 or char_length(v_ph ->> 'progression') > 300) then
      return false;
    end if;
    if v_ph ? 'notes' and (jsonb_typeof(v_ph -> 'notes') <> 'string' or char_length(v_ph ->> 'notes') > 1000) then
      return false;
    end if;
    if v_ph ? 'sessions_per_week' and (
         jsonb_typeof(v_ph -> 'sessions_per_week') <> 'number'
         or (v_ph ->> 'sessions_per_week')::numeric not between 1 and 14
         or (v_ph ->> 'sessions_per_week')::numeric <> trunc((v_ph ->> 'sessions_per_week')::numeric)) then
      return false;
    end if;
    if v_ph ? 'primary_exercise_ids' and (
         jsonb_typeof(v_ph -> 'primary_exercise_ids') <> 'array'
         or jsonb_array_length(v_ph -> 'primary_exercise_ids') > 12
         or exists (select 1 from jsonb_array_elements(v_ph -> 'primary_exercise_ids') x
                     where jsonb_typeof(x.value) <> 'string'
                        or char_length(x.value #>> '{}') not between 1 and 200)) then
      return false;
    end if;
    if v_ph ? 'exit_gates' and not public.exit_gates_valid(v_ph -> 'exit_gates', v_mod) then
      return false;
    end if;
    if v_ph ? 'rules' and (jsonb_typeof(v_ph -> 'rules') <> 'object'
                           or pg_column_size(v_ph -> 'rules') > 8192) then
      return false;
    end if;
    if v_ph ? 'periodization_model'
       and coalesce(v_ph ->> 'periodization_model', '') not in ('linear', 'undulating', 'block') then
      return false;
    end if;
    if v_ph ? 'block_lead'
       and coalesce(v_ph ->> 'block_lead', '') not in ('strength', 'endurance', 'balanced') then
      return false;
    end if;
    v_starts := v_starts || v_s;
    v_ends := v_ends || v_e;
    v_mods := v_mods || v_mod;
  end loop;
  -- The live table's overlap rule, so a draft that would fail at confirm is
  -- refused when it is written instead.
  for i in 1 .. cardinality(v_starts) loop
    for j in i + 1 .. cardinality(v_starts) loop
      if (v_mods[i] = 'both' or v_mods[j] = 'both' or v_mods[i] = v_mods[j])
         and v_starts[i] <= v_ends[j] and v_starts[j] <= v_ends[i] then
        return false;
      end if;
    end loop;
  end loop;
  return true;
end
$$;

create or replace function public.season_events_valid(p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_ev jsonb;
  v_key text;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 20 then
    return false;
  end if;
  for v_ev in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v_ev) <> 'object' then return false; end if;
    for v_key in select jsonb_object_keys(v_ev) loop
      if v_key not in ('kind', 'name', 'event_on', 'priority', 'distance_km', 'ascent_m',
                       'descent_m', 'terrain', 'exercise_id', 'attempts', 'notes') then
        return false;
      end if;
      if v_key in ('distance_km', 'ascent_m', 'descent_m', 'attempts')
         and jsonb_typeof(v_ev -> v_key) <> 'number' then
        return false;
      end if;
      if v_key in ('kind', 'name', 'priority', 'terrain', 'exercise_id', 'notes')
         and jsonb_typeof(v_ev -> v_key) <> 'string' then
        return false;
      end if;
    end loop;
    if coalesce(v_ev ->> 'kind', '') not in ('race', 'strength_test')
       or coalesce(v_ev ->> 'priority', '') not in ('A', 'B', 'C')
       or char_length(btrim(coalesce(v_ev ->> 'name', ''))) not between 1 and 120
       or public.iso_date_or_null(v_ev -> 'event_on') is null then
      return false;
    end if;
    if v_ev ->> 'kind' = 'race' and (v_ev ? 'exercise_id' or v_ev ? 'attempts') then
      return false;
    end if;
    if v_ev ->> 'kind' = 'strength_test'
       and (not v_ev ? 'exercise_id' or v_ev ? 'distance_km' or v_ev ? 'ascent_m'
            or v_ev ? 'descent_m' or v_ev ? 'terrain') then
      return false;
    end if;
  end loop;
  return true;
end
$$;

-- 2. THE TABLE ----------------------------------------------------------------
create table season_proposals (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  objective         text not null
    constraint season_proposals_objective_len check (char_length(btrim(objective)) between 1 and 1000),
  starts_on         date not null,
  ends_on           date not null,
  lead              text
    constraint season_proposals_lead check (lead is null or lead in ('strength', 'endurance', 'balanced')),
  goals             jsonb not null default '[]'::jsonb
    constraint season_proposals_goals_valid check (public.season_goals_valid(goals, true)),
  phases            jsonb not null
    constraint season_proposals_phases_valid check (public.season_phases_valid(phases)),
  events            jsonb not null default '[]'::jsonb
    constraint season_proposals_events_valid check (public.season_events_valid(events)),
  -- Why the coach drafted it this way, for the athlete reading the diff.
  rationale         text
    constraint season_proposals_rationale_len check (rationale is null or char_length(rationale) <= 2000),
  source_note       text
    constraint season_proposals_source_note_len check (source_note is null or char_length(source_note) <= 120),
  -- The live plan when this was drafted: the diff's base, and the confirm
  -- refuses if the live plan has changed since.
  live_plan_id      uuid,
  created_at        timestamptz not null default now(),
  confirmed_at      timestamptz,
  confirmed_plan_id uuid,
  dismissed_at      timestamptz,
  constraint season_proposals_id_user unique (id, user_id),
  constraint season_proposals_dates check (ends_on >= starts_on),
  constraint season_proposals_live_plan_user_fkey
    foreign key (live_plan_id, user_id) references training_plans (id, user_id),
  constraint season_proposals_confirmed_plan_user_fkey
    foreign key (confirmed_plan_id, user_id) references training_plans (id, user_id),
  constraint season_proposals_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null),
  constraint season_proposals_confirmed_names_plan check ((confirmed_at is null) = (confirmed_plan_id is null))
);

comment on table season_proposals is
  'A drafted season (propose_season): objective, dates, lead, goals, phases with exit '
  'gates, events. NOT a plan: nothing reads it as one, and it never supersedes the live '
  'plan. confirm_season_proposal(), run by the athlete, is the only way it becomes one.';

create index idx_season_proposals_pending on season_proposals (user_id, created_at desc)
  where confirmed_at is null and dismissed_at is null;

alter table training_plans
  add column proposal_id uuid,
  add constraint training_plans_proposal_user_fkey
    foreign key (proposal_id, user_id) references season_proposals (id, user_id);

create unique index idx_training_plans_proposal on training_plans (proposal_id)
  where proposal_id is not null;

comment on column training_plans.proposal_id is
  'The season proposal this plan was confirmed from, or null for a plan written '
  'directly (set_training_plan, the app). Only the owner''s own session may set it.';

-- 3. GUARDS -------------------------------------------------------------------
create or replace function guard_season_proposal()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_live uuid;
begin
  if tg_op = 'INSERT' then
    if new.confirmed_at is not null or new.confirmed_plan_id is not null or new.dismissed_at is not null then
      raise exception 'a season proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a season, in the app.';
    end if;
    -- The diff base is the real live plan, whatever the writer claimed.
    select id into v_live from training_plans
     where user_id = new.user_id and superseded_at is null;
    if new.live_plan_id is distinct from v_live then
      raise exception 'live_plan_id must name the current live plan (%)', coalesce(v_live::text, 'none')
        using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.objective, new.starts_on, new.ends_on, new.lead, new.goals,
      new.phases, new.events, new.rationale, new.source_note, new.live_plan_id, new.created_at)
     is distinct from
     (old.id, old.user_id, old.objective, old.starts_on, old.ends_on, old.lead, old.goals,
      old.phases, old.events, old.rationale, old.source_note, old.live_plan_id, old.created_at) then
    raise exception 'a season proposal is confirmed or dismissed as written'
      using errcode = '23514', hint = 'Draft a new proposal to change it.';
  end if;
  if old.confirmed_at is not null or old.dismissed_at is not null then
    raise exception 'a decided season proposal is not edited' using errcode = '23514';
  end if;
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a season'
        using errcode = '42501';
    end if;
  end if;
  if new.confirmed_at is not null then
    -- Confirmed means a plan exists that came from THIS proposal, which only
    -- confirm_season_proposal writes.
    if new.confirmed_plan_id is null or not exists (
         select 1 from training_plans t
          where t.id = new.confirmed_plan_id and t.user_id = old.user_id
            and t.proposal_id = old.id) then
      raise exception 'confirm a season with confirm_season_proposal()'
        using errcode = '23514';
    end if;
    new.confirmed_at := now();
  elsif new.confirmed_plan_id is not null then
    raise exception 'confirmed_plan_id is set by confirming' using errcode = '23514';
  end if;
  if new.dismissed_at is not null then
    new.dismissed_at := now();
  end if;
  return new;
end;
$$;

revoke all on function guard_season_proposal() from public, anon, authenticated;

create trigger season_proposals_guard
  before insert or update on season_proposals
  for each row execute function guard_season_proposal();

-- A plan that says it came from a proposal is the athlete's act, from a
-- pending proposal of their own. The service role has no auth.uid(), so the
-- coach cannot mint one; and proposal_id never changes after insert.
create or replace function guard_plan_from_proposal()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    if new.proposal_id is distinct from old.proposal_id then
      raise exception 'training_plans.proposal_id is fixed when the plan is written'
        using errcode = '23514';
    end if;
    return new;
  end if;
  if new.proposal_id is null then
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> new.user_id then
    raise exception 'only the athlete turns a season proposal into a plan'
      using errcode = '42501';
  end if;
  if not exists (
    select 1 from season_proposals sp
     where sp.id = new.proposal_id and sp.user_id = new.user_id
       and sp.confirmed_at is null and sp.dismissed_at is null) then
    raise exception 'season proposal % is not pending', new.proposal_id using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function guard_plan_from_proposal() from public, anon, authenticated;

create trigger training_plans_from_proposal
  before insert or update of proposal_id on training_plans
  for each row execute function guard_plan_from_proposal();

-- RLS: the owner reads and decides; nobody but the service role (propose_season)
-- inserts, and there is no delete policy.
alter table season_proposals enable row level security;
create policy season_proposals_select on season_proposals
  for select to authenticated using (user_id = auth.uid());
create policy season_proposals_update on season_proposals
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 4. CONFIRMING -----------------------------------------------------------------
--
-- One transaction, as the athlete. SECURITY INVOKER: every write below goes
-- through the owner's own RLS policies, and auth.uid() is what the triggers
-- check, so the service role cannot run this to any effect (and is not
-- granted it). Steps:
--   1. take the per-user plan lock replace_training_plan takes, so the two
--      writers of training_plans serialize;
--   2. refuse if the live plan changed since the draft (its diff is stale);
--   3. write the proposed events, then the goals with event_index resolved;
--   4. supersede the live plan, write the new one confirmed, and its phases;
--   5. mark the proposal confirmed, naming the plan;
--   6. record a confirmed 'start' transition into the first phase on each side
--      that has not already ended, dated the phase's own start (a future
--      start becomes state on that day). Phase state is then derived, never
--      written onto a phase.
create or replace function public.confirm_season_proposal(p_proposal_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_prop public.season_proposals%rowtype;
  v_prev_id uuid;
  v_plan_id uuid := gen_random_uuid();
  v_event_ids uuid[] := '{}';
  v_event_id uuid;
  v_goals jsonb;
  v_today date;
  v_started uuid[];
  r record;
begin
  if v_uid is null then
    raise exception using errcode = '42501',
      message = 'confirming a season is the athlete''s own act';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('training_plan:' || v_uid::text, 0));

  select * into v_prop from public.season_proposals
   where id = p_proposal_id and user_id = v_uid
   for update;
  if not found then
    raise exception using errcode = '42501', message = 'season proposal not found';
  end if;
  if v_prop.confirmed_at is not null or v_prop.dismissed_at is not null then
    raise exception using errcode = '23514',
      message = format('season proposal %s was already %s', p_proposal_id,
                       case when v_prop.confirmed_at is not null then 'confirmed' else 'dismissed' end);
  end if;

  select id into v_prev_id from public.training_plans
   where user_id = v_uid and superseded_at is null
   for update;
  if v_prev_id is distinct from v_prop.live_plan_id then
    raise exception using errcode = '23514',
      message = 'the live plan changed after this season was drafted',
      hint = 'Dismiss it and ask the coach to draft the season again against the current plan.';
  end if;

  for r in
    select ev.*
      from jsonb_array_elements(v_prop.events) with ordinality as e(value, ord)
     cross join lateral jsonb_to_record(e.value) as ev(
       kind text, name text, event_on date, priority text, distance_km numeric,
       ascent_m int, descent_m int, terrain text, exercise_id text, attempts int, notes text)
     order by e.ord
  loop
    insert into public.events
      (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m,
       terrain, exercise_id, attempts, notes)
    values
      (v_uid, r.kind, btrim(r.name), r.event_on, r.priority, r.distance_km, r.ascent_m,
       r.descent_m, r.terrain, r.exercise_id, r.attempts, r.notes)
    returning id into v_event_id;
    v_event_ids := v_event_ids || v_event_id;
  end loop;

  if exists (
    select 1 from jsonb_array_elements(v_prop.goals) g
     where g.value ? 'event_index'
       and (g.value ->> 'event_index')::int >= cardinality(v_event_ids)) then
    raise exception using errcode = '23514',
      message = 'a goal names an event_index the proposal does not have';
  end if;
  select coalesce(jsonb_agg(
           case when g.value ? 'event_index'
                then (g.value - 'event_index')
                     || jsonb_build_object('event_id', v_event_ids[(g.value ->> 'event_index')::int + 1])
                else g.value end
           order by g.ord), '[]'::jsonb)
    into v_goals
    from jsonb_array_elements(v_prop.goals) with ordinality as g(value, ord);

  if v_prev_id is not null then
    update public.training_plans set superseded_at = now() where id = v_prev_id;
  end if;

  insert into public.training_plans
    (id, user_id, objective, starts_on, ends_on, source_note, goals, lead, confirmed_at, proposal_id)
  values
    (v_plan_id, v_uid, v_prop.objective, v_prop.starts_on, v_prop.ends_on, v_prop.source_note,
     v_goals, v_prop.lead, now(), v_prop.id);

  -- One statement, so the AFTER ROW overlap trigger sees every phase.
  insert into public.plan_phases
    (user_id, plan_id, position, name, kind, modality, starts_on, ends_on, focus, progression,
     sessions_per_week, primary_exercise_ids, notes, exit_gates, rules, periodization_model,
     block_lead)
  select v_uid, v_plan_id, (e.ord - 1)::int, btrim(ph.name), ph.kind, ph.modality, ph.starts_on,
         ph.ends_on, ph.focus, ph.progression, ph.sessions_per_week,
         coalesce(ph.primary_exercise_ids, '{}'), ph.notes,
         coalesce(ph.exit_gates, '{"all": [], "any": []}'::jsonb),
         coalesce(ph.rules, '{}'::jsonb), ph.periodization_model, ph.block_lead
    from jsonb_array_elements(v_prop.phases) with ordinality as e(value, ord)
   cross join lateral jsonb_to_record(e.value) as ph(
     name text, kind text, modality text, starts_on date, ends_on date, focus text,
     progression text, sessions_per_week int, primary_exercise_ids text[], notes text,
     exit_gates jsonb, rules jsonb, periodization_model text, block_lead text);

  update public.season_proposals
     set confirmed_at = now(), confirmed_plan_id = v_plan_id
   where id = v_prop.id;

  v_today := (now() at time zone app_tz(v_uid))::date;
  select array_agg(distinct s.id) into v_started
    from (
      select distinct on (t.track) p.id
        from public.plan_phases p
        join (values ('strength'), ('running')) as t(track)
          on p.modality = t.track or p.modality = 'both'
       where p.plan_id = v_plan_id and p.ends_on >= v_today
       order by t.track, p.starts_on, p.position
    ) s;

  insert into public.phase_transitions
    (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, reason, snapshot, proposed_by)
  select v_uid, v_plan_id, null, p.id, 'start', p.starts_on, 'season confirmed',
         jsonb_build_object('source', 'season_confirmed', 'proposal_id', v_prop.id),
         'athlete'
    from public.plan_phases p
   where p.id = any(coalesce(v_started, '{}'));

  return jsonb_build_object(
    'plan_id', v_plan_id,
    'superseded_plan_id', v_prev_id,
    'event_ids', to_jsonb(v_event_ids),
    'started_phase_ids', to_jsonb(coalesce(v_started, '{}')));
end
$$;

revoke all on function public.confirm_season_proposal(uuid) from public, anon, service_role;
grant execute on function public.confirm_season_proposal(uuid) to authenticated;

comment on function public.confirm_season_proposal(uuid) is
  'The athlete confirms a drafted season: supersedes the live plan, writes the new one '
  'confirmed with its phases and events, and starts the first phase on each side. The '
  'only path from season_proposals to training_plans. Invoker security; auth.uid() required.';
