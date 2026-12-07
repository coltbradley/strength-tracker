-- Events, race plans, athlete constraints, disruptions and guardrail
-- overrides (ST-98). Branch: feat/seasons-schema.
--
-- The season's surroundings (adaptive-training spec section 12). Each table
-- states its write class:
--
--   events               the athlete's (or a confirmed season's) races and
--                        tests. Soft-deleted (discarded_at), never deleted:
--                        the spike-cap baseline will exclude them, and a past
--                        race is history.
--   race_plans           pacing and fuelling for a race. Revised by a new row,
--                        the old one superseded, one live per event.
--   athlete_constraints  days, time windows, equipment, travel. Preferences,
--                        so owner-editable and deletable.
--   disruptions          illness, injury, travel, stress, a running-only gap,
--                        total inactivity. Backdatable. Proposed (coach or a
--                        later extraction pass) then confirmed by the athlete,
--                        the ST-108 shape. No delete policy.
--   guardrail_overrides  the athlete's logged overrides of CONVENTION rules.
--                        Append-only, and written ONLY by the athlete's own
--                        session: the coach never overrides a guardrail.
--
-- Every table is owner-scoped by RLS; the MCP server is the service role and
-- scopes by db.ownerId in code.

-- 1. EVENTS -------------------------------------------------------------------
create table events (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind         text not null
    constraint events_kind check (kind in ('race', 'strength_test')),
  name         text not null
    constraint events_name_shape check (
      char_length(btrim(name)) between 1 and 120 and name !~ '[[:cntrl:]]'),
  event_on     date not null,
  priority     text not null
    constraint events_priority check (priority in ('A', 'B', 'C')),
  -- A race: distance, vert (ascent and descent kept apart, as on activities:
  -- descent is what the eccentric block is dosed against) and terrain.
  distance_km  numeric(7, 3)
    constraint events_distance check (distance_km is null or (distance_km > 0 and distance_km <= 1000)),
  ascent_m     int constraint events_ascent check (ascent_m is null or ascent_m between 0 and 30000),
  descent_m    int constraint events_descent check (descent_m is null or descent_m between 0 and 30000),
  terrain      text
    constraint events_terrain check (terrain is null or terrain in ('road', 'trail', 'track', 'mixed', 'treadmill')),
  -- A strength test: the lift and how many attempts.
  exercise_id  text references exercises (id),
  attempts     int constraint events_attempts check (attempts is null or attempts between 1 and 9),
  -- The activity that WAS the race, once it happened: what the spike-cap
  -- baseline excludes.
  activity_id  uuid,
  notes        text constraint events_notes_len check (notes is null or char_length(notes) <= 500),
  created_at   timestamptz not null default now(),
  discarded_at timestamptz,
  constraint events_id_user unique (id, user_id),
  constraint events_activity_user_fkey
    foreign key (activity_id, user_id) references activities (id, user_id)
    on delete set null (activity_id),
  constraint events_kind_fields check (
    (kind = 'race' and exercise_id is null and attempts is null)
    or (kind = 'strength_test' and distance_km is null and ascent_m is null
        and descent_m is null and terrain is null and exercise_id is not null))
);

comment on table events is
  'Races and strength tests a season is built around (A/B/C). Soft-deleted '
  '(discarded_at). activity_id links the race once run; the spike-cap baseline '
  'excludes it.';

create index idx_events_user_date on events (user_id, event_on) where discarded_at is null;

alter table events enable row level security;
create policy events_select on events
  for select to authenticated using (user_id = auth.uid());
-- The exercise must be one the caller can see (the goals rule,
-- 20261001010000): another person's private exercise fails like a missing one.
create policy events_insert on events
  for insert to authenticated
  with check (user_id = auth.uid()
              and (exercise_id is null or exists (select 1 from exercises e where e.id = exercise_id)));
create policy events_update on events
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid()
              and (exercise_id is null or exists (select 1 from exercises e where e.id = exercise_id)));

-- 2. RACE PLANS ---------------------------------------------------------------
--
-- Pacing by segment, as HR or RPE bands (never pace targets from a model the
-- spec refuses), and fuelling in grams of carbohydrate an hour.
create or replace function public.race_pacing_valid(p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_seg jsonb;
  v_key text;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 40 then
    return false;
  end if;
  for v_seg in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v_seg) <> 'object' then return false; end if;
    for v_key in select jsonb_object_keys(v_seg) loop
      if v_key not in ('from_km', 'to_km', 'hr_low', 'hr_high', 'rpe_low', 'rpe_high', 'note') then
        return false;
      end if;
      if v_key <> 'note' and jsonb_typeof(v_seg -> v_key) <> 'number' then return false; end if;
    end loop;
    if not (v_seg ? 'from_km' and v_seg ? 'to_km') then return false; end if;
    if (v_seg ->> 'from_km')::numeric < 0
       or (v_seg ->> 'to_km')::numeric <= (v_seg ->> 'from_km')::numeric
       or (v_seg ->> 'to_km')::numeric > 1000 then
      return false;
    end if;
    -- A band is a pair, by HR or by RPE (or both).
    if (v_seg ? 'hr_low') <> (v_seg ? 'hr_high') or (v_seg ? 'rpe_low') <> (v_seg ? 'rpe_high') then
      return false;
    end if;
    if not (v_seg ? 'hr_low' or v_seg ? 'rpe_low') then return false; end if;
    if v_seg ? 'hr_low' and ((v_seg ->> 'hr_low')::numeric < 40
                             or (v_seg ->> 'hr_high')::numeric > 230
                             or (v_seg ->> 'hr_low')::numeric > (v_seg ->> 'hr_high')::numeric) then
      return false;
    end if;
    if v_seg ? 'rpe_low' and ((v_seg ->> 'rpe_low')::numeric < 1
                              or (v_seg ->> 'rpe_high')::numeric > 10
                              or (v_seg ->> 'rpe_low')::numeric > (v_seg ->> 'rpe_high')::numeric) then
      return false;
    end if;
    if v_seg ? 'note' and (jsonb_typeof(v_seg -> 'note') <> 'string'
                           or char_length(v_seg ->> 'note') > 200) then
      return false;
    end if;
  end loop;
  return true;
end
$$;

create or replace function public.race_fuelling_valid(p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_key text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return false; end if;
  for v_key in select jsonb_object_keys(p) loop
    case v_key
      when 'carbs_g_per_h' then
        if jsonb_typeof(p -> v_key) <> 'number' or (p ->> v_key)::numeric not between 0 and 150 then return false; end if;
      when 'fluid_ml_per_h' then
        if jsonb_typeof(p -> v_key) <> 'number' or (p ->> v_key)::numeric not between 0 and 2000 then return false; end if;
      when 'sodium_mg_per_h' then
        if jsonb_typeof(p -> v_key) <> 'number' or (p ->> v_key)::numeric not between 0 and 3000 then return false; end if;
      when 'interval_min' then
        if jsonb_typeof(p -> v_key) <> 'number' or (p ->> v_key)::numeric not between 5 and 120 then return false; end if;
      when 'notes' then
        if jsonb_typeof(p -> v_key) <> 'string' or char_length(p ->> v_key) > 300 then return false; end if;
      else
        return false;
    end case;
  end loop;
  return true;
end
$$;

create table race_plans (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  event_id      uuid not null,
  pacing        jsonb not null default '[]'::jsonb
    constraint race_plans_pacing_valid check (public.race_pacing_valid(pacing)),
  fuelling      jsonb not null default '{}'::jsonb
    constraint race_plans_fuelling_valid check (public.race_fuelling_valid(fuelling)),
  notes         text constraint race_plans_notes_len check (notes is null or char_length(notes) <= 1000),
  created_at    timestamptz not null default now(),
  superseded_at timestamptz,
  constraint race_plans_event_user_fkey
    foreign key (event_id, user_id) references events (id, user_id) on delete cascade
);

comment on table race_plans is
  'Pacing (HR or RPE bands by segment) and fuelling (g/h) for a race. A revision is a '
  'new row; the old one is superseded, never deleted. One live plan per event.';

create unique index idx_race_plans_live on race_plans (event_id) where superseded_at is null;

alter table race_plans enable row level security;
create policy race_plans_select on race_plans
  for select to authenticated using (user_id = auth.uid());
create policy race_plans_insert on race_plans
  for insert to authenticated with check (user_id = auth.uid());
create policy race_plans_update on race_plans
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 3. ATHLETE CONSTRAINTS ------------------------------------------------------
create table athlete_constraints (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind          text not null
    constraint athlete_constraints_kind check (kind in ('available_days', 'time_window', 'equipment', 'travel')),
  -- ISO days of week, Monday = 1.
  days          int[]
    constraint athlete_constraints_days check (
      days is null or (cardinality(days) between 1 and 7 and days <@ array[1, 2, 3, 4, 5, 6, 7])),
  window_start  time,
  window_end    time,
  equipment     text[]
    constraint athlete_constraints_equipment check (
      equipment is null or (cardinality(equipment) between 1 and 30
                            and array_position(equipment, null) is null)),
  starts_on     date,
  ends_on       date,
  note          text constraint athlete_constraints_note_len check (note is null or char_length(note) <= 300),
  created_at    timestamptz not null default now(),
  ended_at      timestamptz,
  constraint athlete_constraints_dates check (ends_on is null or starts_on is null or ends_on >= starts_on),
  constraint athlete_constraints_window check (
    (window_start is null) = (window_end is null)),
  constraint athlete_constraints_kind_fields check (
    case kind
      when 'available_days' then days is not null
      when 'time_window'    then window_start is not null
      when 'equipment'      then equipment is not null
      when 'travel'         then starts_on is not null and ends_on is not null
    end)
);

comment on table athlete_constraints is
  'Standing scheduling facts: available days, time windows, equipment, travel. '
  'Preferences, so the owner edits and deletes them; ended_at retires one.';

create index idx_athlete_constraints_user on athlete_constraints (user_id) where ended_at is null;

alter table athlete_constraints enable row level security;
create policy athlete_constraints_select on athlete_constraints
  for select to authenticated using (user_id = auth.uid());
create policy athlete_constraints_insert on athlete_constraints
  for insert to authenticated with check (user_id = auth.uid());
create policy athlete_constraints_update on athlete_constraints
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy athlete_constraints_delete on athlete_constraints
  for delete to authenticated using (user_id = auth.uid());

-- 4. DISRUPTIONS --------------------------------------------------------------
--
-- What stopped, and when (spec section 7, "Detraining, by what actually
-- stopped"). A running-only gap (lifting continued) and total inactivity are
-- DIFFERENT kinds because they detrain differently. Illness carries its fever
-- days (one easy day per day of fever on return). An injury may name the
-- confirmed symptom episode it belongs to.
create table disruptions (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind         text not null
    constraint disruptions_kind check (kind in (
      'illness', 'injury', 'travel', 'stress', 'running_gap', 'total_inactivity')),
  starts_on    date not null,
  -- NULL: still going on.
  ends_on      date,
  fever_days   int
    constraint disruptions_fever_days check (fever_days is null or fever_days between 0 and 60),
  episode_id   uuid,
  note         text
    constraint disruptions_note_len check (note is null or char_length(note) between 1 and 500),
  proposed_by  text not null default 'athlete'
    constraint disruptions_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at   timestamptz not null default now(),
  confirmed_at timestamptz default now(),
  confirmed_by uuid,
  dismissed_at timestamptz,
  constraint disruptions_dates check (ends_on is null or ends_on >= starts_on),
  constraint disruptions_fever_is_illness check (fever_days is null or kind = 'illness'),
  constraint disruptions_episode_is_injury check (episode_id is null or kind = 'injury'),
  constraint disruptions_episode_user_fkey
    foreign key (episode_id, user_id) references symptom_episodes (id, user_id),
  constraint disruptions_athlete_confirmed check (proposed_by = 'coach' or confirmed_at is not null),
  constraint disruptions_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null)
);

comment on table disruptions is
  'Training disruptions by what stopped (illness, injury, travel, stress, running-only '
  'gap, total inactivity). Backdatable. A coach row is a PROPOSAL until the athlete '
  'confirms it; v_disruptions reads confirmed rows only. No delete policy.';

create index idx_disruptions_user on disruptions (user_id, starts_on desc);

create or replace function guard_disruption()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a disruption, in the app.';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed disruption'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.kind, new.starts_on, new.fever_days, new.episode_id,
      new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.kind, old.starts_on, old.fever_days, old.episode_id,
      old.proposed_by, old.created_at) then
    raise exception 'a disruption''s kind, start and provenance are fixed; record a new one'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed disruption stays confirmed' using errcode = '23514';
    end if;
    -- The athlete may end an ongoing disruption or correct its note; nobody
    -- else touches a fact.
    if (new.ends_on, new.note) is distinct from (old.ends_on, old.note)
       and (auth.uid() is null or auth.uid() <> old.user_id) then
      raise exception 'only the athlete edits a confirmed disruption' using errcode = '42501';
    end if;
    return new;
  end if;

  -- Pending: only the decision may change, and only by the owner.
  if (new.ends_on, new.note) is distinct from (old.ends_on, old.note) then
    raise exception 'a pending proposal is confirmed or dismissed as written'
      using errcode = '23514';
  end if;
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a disruption'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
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

revoke all on function guard_disruption() from public, anon, authenticated;

create trigger disruptions_guard
  before insert or update on disruptions
  for each row execute function guard_disruption();

alter table disruptions enable row level security;
create policy disruptions_select on disruptions
  for select to authenticated using (user_id = auth.uid());
create policy disruptions_insert on disruptions
  for insert to authenticated with check (user_id = auth.uid() and proposed_by = 'athlete');
create policy disruptions_update on disruptions
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

create or replace view v_disruptions with (security_invoker = true) as
select d.id as disruption_id, d.user_id, d.kind, d.starts_on, d.ends_on,
       (d.ends_on is null) as ongoing,
       (coalesce(d.ends_on, (now() at time zone app_tz(d.user_id))::date) - d.starts_on + 1)::int as days,
       d.fever_days, d.episode_id, d.note, d.proposed_by, d.confirmed_at
  from disruptions d
 where d.confirmed_at is not null;

comment on view v_disruptions is
  'Confirmed disruptions (facts). days counts calendar days inclusive, to today while '
  'ongoing. Proposals are in v_disruption_proposals and are not facts.';

create or replace view v_disruption_proposals with (security_invoker = true) as
select d.id as disruption_id, d.user_id, d.kind, d.starts_on, d.ends_on, d.fever_days,
       d.episode_id, d.note, d.proposed_by, d.created_at as proposed_at
  from disruptions d
 where d.confirmed_at is null and d.dismissed_at is null;

comment on view v_disruption_proposals is
  'Coach-proposed disruptions awaiting the athlete. NOT facts.';

-- 5. GUARDRAIL OVERRIDES ------------------------------------------------------
--
-- Spec section 2: CONVENTION rows are visible defaults the athlete may
-- override, with the override logged. This is the log. It is the athlete's act
-- alone, so an insert needs auth.uid() to be the owner: the coach (service
-- role) can never override a guardrail, however it is asked. Append-only: an
-- override is withdrawn by a later row that revokes it.
--
-- Which rule keys are CONVENTION (and so overridable) is the guardrails
-- engine's catalogue, which does not exist yet; rule_key is shape-checked
-- here and checked against that catalogue when it lands.
create table guardrail_overrides (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  rule_key    text not null
    constraint guardrail_overrides_rule_key check (
      char_length(rule_key) <= 80 and rule_key ~ '^[a-z][a-z0-9_]*(\.[a-z0-9_]+)*$'),
  phase_id    uuid,
  value       jsonb
    constraint guardrail_overrides_value_shape check (
      value is null or (jsonb_typeof(value) in ('object', 'number', 'boolean')
                        and pg_column_size(value) <= 2048)),
  reason      text not null
    constraint guardrail_overrides_reason_len check (char_length(btrim(reason)) between 1 and 500),
  revokes_id  uuid,
  created_at  timestamptz not null default now(),
  constraint guardrail_overrides_id_user unique (id, user_id),
  constraint guardrail_overrides_phase_user_fkey
    foreign key (phase_id, user_id) references plan_phases (id, user_id),
  constraint guardrail_overrides_revokes_user_fkey
    foreign key (revokes_id, user_id) references guardrail_overrides (id, user_id)
);

comment on table guardrail_overrides is
  'The athlete''s logged overrides of CONVENTION guardrail rules. Append-only; written '
  'only by the owner''s own session (never the coach). A later row with revokes_id '
  'withdraws one.';

create or replace function guard_guardrail_override()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  -- Append-only for every role, the service role included (it bypasses RLS).
  if tg_op = 'UPDATE' then
    raise exception 'a guardrail override is append-only; revoke it with a new row'
      using errcode = '23514';
  end if;
  if auth.uid() is null or auth.uid() <> new.user_id then
    raise exception 'only the athlete overrides a guardrail'
      using errcode = '42501',
            hint = 'The coach may explain a rule; overriding it is the athlete''s own act in the app.';
  end if;
  return new;
end;
$$;

revoke all on function guard_guardrail_override() from public, anon, authenticated;

create trigger guardrail_overrides_guard
  before insert or update on guardrail_overrides
  for each row execute function guard_guardrail_override();

alter table guardrail_overrides enable row level security;
create policy guardrail_overrides_select on guardrail_overrides
  for select to authenticated using (user_id = auth.uid());
create policy guardrail_overrides_insert on guardrail_overrides
  for insert to authenticated with check (user_id = auth.uid());

create or replace view v_active_guardrail_overrides with (security_invoker = true) as
select o.id as override_id, o.user_id, o.rule_key, o.phase_id, o.value, o.reason, o.created_at
  from guardrail_overrides o
 where o.revokes_id is null
   and not exists (select 1 from guardrail_overrides r
                    where r.revokes_id = o.id and r.user_id = o.user_id);
