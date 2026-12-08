-- Race debriefs (ST-112). Branch: feat/week-annotations-debriefs.
--
-- events and race_plans (20261207030200) say what was planned. This says what
-- happened: the result (time, place, or that it was not finished), section or
-- aid-station splits, conditions, the fuelling actually taken, the problems
-- and the lessons. The coach reads debriefs across races so a lesson from the
-- last 50k reaches the next race plan.
--
-- Written by the athlete. The coach may PROPOSE a debrief from what the
-- athlete told it; a proposal is invisible to v_race_debriefs until the
-- athlete confirms it. One live confirmed debrief per event; a revision is a
-- new row that supersedes the old (the activity_annotations pattern,
-- 20261207100100). No delete policy.
--
-- Splits the athlete or coach typed are stored with the debrief (labels such
-- as aid-station names are not in any file). Splits FROM THE FILE are not
-- stored: v_race_lap_splits derives them from the race activity's laps.

create or replace function public.race_splits_valid(p jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_split jsonb;
  v_key text;
  v_prev_s numeric := -1;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 60 then
    return false;
  end if;
  for v_split in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v_split) <> 'object' then return false; end if;
    for v_key in select jsonb_object_keys(v_split) loop
      if v_key not in ('label', 'at_km', 'elapsed_s', 'note') then return false; end if;
    end loop;
    if not (v_split ? 'label' and v_split ? 'elapsed_s') then return false; end if;
    if jsonb_typeof(v_split -> 'label') <> 'string'
       or char_length(btrim(v_split ->> 'label')) not between 1 and 80
       or (v_split ->> 'label') ~ '[[:cntrl:]]' then
      return false;
    end if;
    if jsonb_typeof(v_split -> 'elapsed_s') <> 'number'
       or (v_split ->> 'elapsed_s')::numeric < 0
       or (v_split ->> 'elapsed_s')::numeric > 604800 then
      return false;
    end if;
    -- Cumulative race time, so each split is at or after the one before.
    if (v_split ->> 'elapsed_s')::numeric < v_prev_s then return false; end if;
    v_prev_s := (v_split ->> 'elapsed_s')::numeric;
    if v_split ? 'at_km' and (jsonb_typeof(v_split -> 'at_km') <> 'number'
                              or (v_split ->> 'at_km')::numeric < 0
                              or (v_split ->> 'at_km')::numeric > 1000) then
      return false;
    end if;
    if v_split ? 'note' and (jsonb_typeof(v_split -> 'note') <> 'string'
                             or char_length(v_split ->> 'note') > 200) then
      return false;
    end if;
  end loop;
  return true;
end
$$;

create table race_debriefs (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null default auth.uid() references auth.users (id) on delete cascade,
  event_id           uuid not null,
  -- finished / dnf (started, did not finish) / dns (did not start).
  outcome            text not null default 'finished'
    constraint race_debriefs_outcome check (outcome in ('finished', 'dnf', 'dns')),
  finish_s           int constraint race_debriefs_finish check (finish_s is null or finish_s between 1 and 604800),
  place_overall      int constraint race_debriefs_place check (place_overall is null or place_overall between 1 and 100000),
  place_category     int constraint race_debriefs_place_cat check (place_category is null or place_category between 1 and 100000),
  category           text constraint race_debriefs_category check (
    category is null or (char_length(btrim(category)) between 1 and 40 and category !~ '[[:cntrl:]]')),
  -- For a DNF: where it ended.
  stopped_at_km      numeric(7, 3) constraint race_debriefs_stopped check (stopped_at_km is null or stopped_at_km between 0 and 1000),
  splits             jsonb not null default '[]'::jsonb
    constraint race_debriefs_splits_valid check (public.race_splits_valid(splits)),
  conditions         text constraint race_debriefs_conditions_len check (conditions is null or char_length(conditions) between 1 and 500),
  temperature_c      numeric(4, 1) constraint race_debriefs_temperature check (temperature_c is null or temperature_c between -60 and 60),
  -- Fuelling actually taken over the race, in totals (rates are derived).
  carbs_g            int constraint race_debriefs_carbs check (carbs_g is null or carbs_g between 0 and 10000),
  sodium_mg          int constraint race_debriefs_sodium check (sodium_mg is null or sodium_mg between 0 and 100000),
  fluid_ml           int constraint race_debriefs_fluid check (fluid_ml is null or fluid_ml between 0 and 100000),
  fuelling_notes     text constraint race_debriefs_fuelling_notes_len check (fuelling_notes is null or char_length(fuelling_notes) between 1 and 500),
  problems           text constraint race_debriefs_problems_len check (problems is null or char_length(problems) between 1 and 2000),
  lessons            text constraint race_debriefs_lessons_len check (lessons is null or char_length(lessons) between 1 and 2000),
  proposed_by        text not null default 'athlete'
    constraint race_debriefs_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at         timestamptz not null default now(),
  confirmed_at       timestamptz default now(),
  confirmed_by       uuid,
  dismissed_at       timestamptz,
  superseded_at      timestamptz,
  constraint race_debriefs_event_user_fkey
    foreign key (event_id, user_id) references events (id, user_id) on delete cascade,
  constraint race_debriefs_outcome_fields check (
    (outcome = 'finished' and stopped_at_km is null)
    or (outcome = 'dnf' and finish_s is null and place_overall is null and place_category is null)
    or (outcome = 'dns' and finish_s is null and place_overall is null and place_category is null
        and stopped_at_km is null and splits = '[]'::jsonb
        and carbs_g is null and sodium_mg is null and fluid_ml is null)),
  constraint race_debriefs_athlete_confirmed check (proposed_by = 'coach' or confirmed_at is not null),
  constraint race_debriefs_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null),
  constraint race_debriefs_superseded_confirmed check (superseded_at is null or confirmed_at is not null)
);

comment on table race_debriefs is
  'What happened at a race: outcome, time, place, typed splits, conditions, fuelling '
  'actually taken, problems and lessons. A coach row is a PROPOSAL until the athlete '
  'confirms it. One live confirmed debrief per event; a revision supersedes. No delete.';

create index idx_race_debriefs_event on race_debriefs (event_id, user_id);
create index idx_race_debriefs_user on race_debriefs (user_id, created_at desc);
create unique index idx_race_debriefs_live on race_debriefs (event_id)
  where confirmed_at is not null and superseded_at is null;

create or replace function guard_race_debrief()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_kind text;
  v_on date;
  v_discarded timestamptz;
begin
  if tg_op = 'INSERT' then
    select e.kind, e.event_on, e.discarded_at into v_kind, v_on, v_discarded
      from events e where e.id = new.event_id and e.user_id = new.user_id
       for share;
    if v_kind is distinct from 'race' then
      raise exception 'a debrief is for a race' using errcode = '23514';
    end if;
    if v_discarded is not null then
      raise exception 'that event was discarded' using errcode = '23514';
    end if;
    if v_on > (now() at time zone app_tz(new.user_id))::date then
      raise exception 'that race has not happened yet' using errcode = '23514';
    end if;
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null
                                      or new.superseded_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a debrief, in the app.';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'a debrief is written live; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed debrief'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
      update race_debriefs o
         set superseded_at = now()
       where o.event_id = new.event_id and o.user_id = new.user_id
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.event_id, new.outcome, new.finish_s, new.place_overall,
      new.place_category, new.category, new.stopped_at_km, new.splits, new.conditions,
      new.temperature_c, new.carbs_g, new.sodium_mg, new.fluid_ml, new.fuelling_notes,
      new.problems, new.lessons, new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.event_id, old.outcome, old.finish_s, old.place_overall,
      old.place_category, old.category, old.stopped_at_km, old.splits, old.conditions,
      old.temperature_c, old.carbs_g, old.sodium_mg, old.fluid_ml, old.fuelling_notes,
      old.problems, old.lessons, old.proposed_by, old.created_at) then
    raise exception 'a debrief is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded debrief is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws a debrief'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed debrief stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
    end if;
    return new;
  end if;

  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    -- The race may have moved since the proposal: confirm only against a
    -- live race that has happened, exactly as an insert is checked. FOR
    -- SHARE holds the event as read until commit, so an edit to it waits.
    select e.kind, e.event_on, e.discarded_at into v_kind, v_on, v_discarded
      from events e where e.id = new.event_id and e.user_id = new.user_id
       for share;
    if v_kind is distinct from 'race' then
      raise exception 'that event is no longer a race' using errcode = '23514';
    end if;
    if v_discarded is not null then
      raise exception 'that event was discarded' using errcode = '23514';
    end if;
    if v_on > (now() at time zone app_tz(new.user_id))::date then
      raise exception 'that race has been moved and has not happened yet' using errcode = '23514';
    end if;
    new.confirmed_at := now();
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    update race_debriefs o
       set superseded_at = now()
     where o.event_id = new.event_id and o.user_id = new.user_id and o.id <> new.id
       and o.confirmed_at is not null and o.superseded_at is null;
  elsif new.dismissed_at is not null then
    new.dismissed_at := now();
    new.confirmed_by := null;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function guard_race_debrief() from public, anon, authenticated;

create trigger race_debriefs_guard
  before insert or update on race_debriefs
  for each row execute function guard_race_debrief();

alter table race_debriefs enable row level security;
create policy race_debriefs_select on race_debriefs
  for select to authenticated using (user_id = (select auth.uid()));
create policy race_debriefs_insert on race_debriefs
  for insert to authenticated with check (user_id = (select auth.uid()) and proposed_by = 'athlete');
create policy race_debriefs_update on race_debriefs
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- READS -----------------------------------------------------------------------
--
-- The live confirmed debrief of each live race, with the event beside it and
-- the race activity (events.activity_id followed to its counted row: a race
-- linked to a copy that a better copy has since replaced uses the better
-- one). Fuelling per hour is derived from the finish time; NULL without one.
-- Only a race that is still a race and still in the past (local date) shows:
-- an event edited after its debrief was confirmed does not turn a future race
-- into a finished one.
create or replace view v_race_debriefs with (security_invoker = true) as
select d.id as debrief_id,
       d.user_id,
       e.id as event_id,
       e.name as event_name,
       e.event_on,
       e.priority,
       e.distance_km,
       e.ascent_m,
       e.descent_m,
       e.terrain,
       c.id as activity_id,
       d.outcome, d.finish_s, d.place_overall, d.place_category, d.category, d.stopped_at_km,
       d.splits, d.conditions, d.temperature_c,
       d.carbs_g, d.sodium_mg, d.fluid_ml,
       round(d.carbs_g / nullif(d.finish_s / 3600.0, 0), 1) as carbs_g_per_h,
       round(d.sodium_mg / nullif(d.finish_s / 3600.0, 0), 0) as sodium_mg_per_h,
       round(d.fluid_ml / nullif(d.finish_s / 3600.0, 0), 0) as fluid_ml_per_h,
       d.fuelling_notes, d.problems, d.lessons,
       d.proposed_by, d.confirmed_at
  from race_debriefs d
  join events e on e.id = d.event_id and e.user_id = d.user_id
  left join activities a on a.id = e.activity_id and a.user_id = e.user_id
  left join v_live_activities c on c.id = coalesce(a.duplicate_of, a.id) and c.user_id = e.user_id
 where d.confirmed_at is not null
   and d.superseded_at is null
   and e.kind = 'race'
   and e.discarded_at is null
   and e.event_on <= (now() at time zone app_tz(e.user_id))::date;

comment on view v_race_debriefs is
  'The live confirmed debrief of each race: outcome, time, place, typed splits, '
  'conditions, fuelling taken (totals and per hour of finish time), problems, lessons. '
  'Proposals are in v_race_debrief_proposals.';

create or replace view v_race_debrief_proposals with (security_invoker = true) as
select d.id as debrief_id, d.user_id, d.event_id, e.event_on, d.outcome, d.finish_s, d.place_overall,
       d.place_category, d.category, d.stopped_at_km, d.splits, d.conditions, d.temperature_c,
       d.carbs_g, d.sodium_mg, d.fluid_ml, d.fuelling_notes, d.problems, d.lessons,
       d.proposed_by, d.created_at as proposed_at
  from race_debriefs d
  join events e on e.id = d.event_id and e.user_id = d.user_id
 where d.confirmed_at is null and d.dismissed_at is null
   and e.discarded_at is null;

comment on view v_race_debrief_proposals is
  'Coach-proposed race debriefs awaiting the athlete. NOT facts.';

-- Splits from the file: the race activity's laps (a lap button pressed at
-- each aid station is a section split), cumulative. Laps attach to the row
-- their file produced, so the race's activity is followed to its counted row
-- (through duplicate_of, when a better copy has replaced the linked one).
-- The running distance sums the laps that carry one (a lap with no distance
-- adds nothing, so a gap shows as a flat total, never as a zero lap).
create or replace view v_race_lap_splits with (security_invoker = true) as
select e.id as event_id,
       e.user_id,
       l.activity_id,
       l.lap_index,
       l.elapsed_s as lap_elapsed_s,
       l.distance_m as lap_distance_m,
       l.ascent_m as lap_ascent_m,
       l.descent_m as lap_descent_m,
       l.avg_hr as lap_avg_hr,
       sum(l.elapsed_s) over w as cumulative_elapsed_s,
       sum(l.distance_m) over w as cumulative_distance_m
  from events e
  join activities a on a.id = e.activity_id and a.user_id = e.user_id
  join v_live_activities c on c.id = coalesce(a.duplicate_of, a.id) and c.user_id = e.user_id
  join activity_laps l on l.activity_id = c.id and l.user_id = c.user_id
 where e.kind = 'race'
   and e.discarded_at is null
window w as (partition by e.id, l.activity_id order by l.lap_index
             rows between unbounded preceding and current row);

comment on view v_race_lap_splits is
  'Section splits from the race activity''s FIT laps, cumulative (derived, not '
  'stored). Only for a race linked to a counted activity.';
