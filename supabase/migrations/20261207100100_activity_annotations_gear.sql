-- Activity annotations and gear (ST-111). Branch: feat/week-annotations-debriefs.
--
-- The post-run log: what the athlete actually took (carbohydrate, sodium,
-- fluid), what they wore (a shoe, so mileage per shoe and a retire threshold),
-- and where the heart rate came from (chest strap or wrist: a wrist trace is
-- not a chest trace, and HR targets lean on it). Session RPE already lives on
-- activities (perceived_rpe, rpe_recorded_at).
--
-- WRITE CLASSES (spec section 12: measurements come from sync, annotations
-- from the athlete, derived values are views):
--   activities            the sync's. Untouched here: an annotation is its
--                         own row, never a column the sync could overwrite.
--   gear                  the athlete's kit. Owner-written, retired rather
--                         than deleted (an annotation may point at it).
--   activity_annotations  the athlete's. The coach may PROPOSE one from what
--                         the athlete dictated in chat; it is invisible to
--                         every fact read (v_activity_annotations,
--                         v_gear_mileage) until the athlete confirms it in one
--                         tap. The disruptions pattern (20261207030200).
--
-- An annotation attaches to the activity row it was written against. When a
-- higher-fidelity copy of the same run later becomes canonical, the reads
-- follow duplicate_of to the canonical row; nothing is moved.

-- 1. GEAR ---------------------------------------------------------------------
create table gear (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind          text not null default 'shoe'
    constraint gear_kind check (kind in ('shoe', 'other')),
  name          text not null
    constraint gear_name_shape check (
      char_length(btrim(name)) between 1 and 80 and name !~ '[[:cntrl:]]'),
  -- Distance already on it before it was tracked here (a used pair, or a pair
  -- worn before the app). Kilometres, so the retire threshold reads the same.
  initial_km    numeric(7, 1) not null default 0
    constraint gear_initial_km check (initial_km between 0 and 10000),
  -- The athlete's own threshold; NULL means none set. Never a default: shoe
  -- lifespan is a convention, not evidence.
  retire_at_km  numeric(7, 1)
    constraint gear_retire_at_km check (retire_at_km is null or retire_at_km between 1 and 10000),
  notes         text constraint gear_notes_len check (notes is null or char_length(notes) <= 300),
  created_at    timestamptz not null default now(),
  retired_at    timestamptz,
  constraint gear_id_user unique (id, user_id)
);

comment on table gear is
  'The athlete''s gear (shoes first): starting distance, an optional retire threshold. '
  'Owner-written; retired (retired_at), never deleted, because annotations cite it. '
  'Mileage is v_gear_mileage.';

create index idx_gear_user on gear (user_id) where retired_at is null;

alter table gear enable row level security;
create policy gear_select on gear
  for select to authenticated using (user_id = (select auth.uid()));
create policy gear_insert on gear
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy gear_update on gear
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 2. ACTIVITY ANNOTATIONS -----------------------------------------------------
--
-- Every field optional, but an annotation says something. One LIVE confirmed
-- annotation per activity: a revision is a new row that supersedes the old
-- one (the trigger retires the previous one when the new one is confirmed).
-- Fuelling is what was actually taken, in totals; per-hour rates are derived
-- in the view from the activity's own duration.
create table activity_annotations (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  activity_id   uuid not null,
  carbs_g       int constraint activity_annotations_carbs check (carbs_g is null or carbs_g between 0 and 5000),
  sodium_mg     int constraint activity_annotations_sodium check (sodium_mg is null or sodium_mg between 0 and 50000),
  fluid_ml      int constraint activity_annotations_fluid check (fluid_ml is null or fluid_ml between 0 and 50000),
  gear_id       uuid,
  -- Where the HR trace came from. NULL: not said (unknown), never "wrist".
  hr_source     text
    constraint activity_annotations_hr_source check (
      hr_source is null or hr_source in ('chest_strap', 'wrist', 'arm_band', 'none')),
  note          text
    constraint activity_annotations_note_len check (note is null or char_length(note) between 1 and 1000),
  proposed_by   text not null default 'athlete'
    constraint activity_annotations_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at    timestamptz not null default now(),
  confirmed_at  timestamptz default now(),
  confirmed_by  uuid,
  dismissed_at  timestamptz,
  superseded_at timestamptz,
  constraint activity_annotations_activity_user_fkey
    foreign key (activity_id, user_id) references activities (id, user_id) on delete cascade,
  constraint activity_annotations_gear_user_fkey
    foreign key (gear_id, user_id) references gear (id, user_id),
  constraint activity_annotations_says_something check (
    carbs_g is not null or sodium_mg is not null or fluid_ml is not null
    or gear_id is not null or hr_source is not null or note is not null),
  constraint activity_annotations_athlete_confirmed check (proposed_by = 'coach' or confirmed_at is not null),
  constraint activity_annotations_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null),
  constraint activity_annotations_superseded_confirmed check (superseded_at is null or confirmed_at is not null)
);

comment on table activity_annotations is
  'The athlete''s post-activity log: fuelling actually taken (g, mg, ml), gear, HR '
  'source, a note. A coach row is a PROPOSAL until the athlete confirms it. One live '
  'confirmed row per activity; a revision supersedes. No delete policy.';

create index idx_activity_annotations_activity on activity_annotations (activity_id, user_id);
create index idx_activity_annotations_user on activity_annotations (user_id, created_at desc);
create index idx_activity_annotations_gear on activity_annotations (gear_id, user_id) where gear_id is not null;
create unique index idx_activity_annotations_live on activity_annotations (activity_id)
  where confirmed_at is not null and superseded_at is null;

-- Every stored copy of one activity: the canonical row and each row marked a
-- duplicate of it, found from any one of them. An annotation follows its
-- activity to the canonical row (the views below), so a revision written
-- against one copy must retire the live annotation on every other copy, or
-- withdrawing the revision would bring the old one back. Plain SQL, invoker's
-- rights: it sees only what the caller may see.
create or replace function activity_copies(p_user_id uuid, p_activity_id uuid)
returns setof uuid
language sql
stable
set search_path = public, pg_temp
as $$
  select m.id
    from activities m
   where m.user_id = p_user_id
     and coalesce(m.duplicate_of, m.id) = (
           select coalesce(x.duplicate_of, x.id)
             from activities x
            where x.id = p_activity_id and x.user_id = p_user_id)
$$;

revoke all on function activity_copies(uuid, uuid) from public, anon;
grant execute on function activity_copies(uuid, uuid) to authenticated, service_role;

-- The athlete's next confirmation instant. The view below resolves two live
-- annotations on one run (written on two copies before they were merged) by
-- "most recently confirmed", so confirmed_at has to be a strict order per
-- athlete. clock_timestamp() alone is not one: it has microsecond resolution
-- on hosted Postgres but only millisecond resolution under PGlite, and either
-- way two confirmations can land in one tick, which left the winner to heap
-- order. Taken under the athlete lock (the same key the guard uses; a repeat
-- take within the transaction is a no-op), the result is always later than
-- every confirmation this athlete has already made.
create or replace function next_annotation_confirmed_at(p_user_id uuid)
returns timestamptz
language plpgsql
set search_path = public, pg_temp
as $$
declare
  latest timestamptz;
begin
  perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || p_user_id::text, 0));
  select max(confirmed_at) into latest from activity_annotations where user_id = p_user_id;
  return greatest(clock_timestamp(), latest + interval '1 microsecond');
end;
$$;

revoke all on function next_annotation_confirmed_at(uuid) from public, anon;
grant execute on function next_annotation_confirmed_at(uuid) to authenticated;

create or replace function guard_activity_annotation()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null
                                      or new.superseded_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms an annotation, in the app.';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'an annotation is written live; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    if new.gear_id is not null and exists (
         select 1 from gear g where g.id = new.gear_id and g.user_id = new.user_id and g.retired_at is not null) then
      raise exception 'that gear is retired' using errcode = '23514';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed annotation'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := next_annotation_confirmed_at(new.user_id);
      new.confirmed_by := auth.uid();
      -- The athlete's new word on this activity replaces the old one, on
      -- every copy. One confirmation at a time per athlete: two written
      -- together on two copies would each miss the other's uncommitted row
      -- and both stay live (the live index is per copy). Held to commit; the
      -- update below takes its snapshot after the lock, so it sees the first.
      perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || new.user_id::text, 0));
      update activity_annotations o
         set superseded_at = now()
       where o.user_id = new.user_id
         and o.activity_id in (select activity_copies(new.user_id, new.activity_id))
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  -- UPDATE. What was said is fixed: a correction is a new annotation.
  if (new.id, new.user_id, new.activity_id, new.carbs_g, new.sodium_mg, new.fluid_ml,
      new.gear_id, new.hr_source, new.note, new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.activity_id, old.carbs_g, old.sodium_mg, old.fluid_ml,
      old.gear_id, old.hr_source, old.note, old.proposed_by, old.created_at) then
    raise exception 'an annotation is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded annotation is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws an annotation'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    -- Live and confirmed: the only move is to withdraw it (superseded with no
    -- successor) or to be superseded by the athlete's next one.
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed annotation stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
      -- A withdrawal by the athlete (not a supersede cascading from a new
      -- confirmation) leaves NOTHING live on any copy: two copies may each
      -- have held a confirmed annotation before a merge, and the older one
      -- must not resurface as the fact.
      if pg_trigger_depth() = 1 then
        perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || new.user_id::text, 0));
        update activity_annotations o
           set superseded_at = now()
         where o.user_id = new.user_id
           and o.activity_id in (select activity_copies(new.user_id, new.activity_id))
           and o.id <> new.id
           and o.confirmed_at is not null and o.superseded_at is null;
      end if;
    end if;
    return new;
  end if;

  -- Pending proposal: confirmed or dismissed as written.
  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    if new.gear_id is not null and exists (
         select 1 from gear g where g.id = new.gear_id and g.user_id = new.user_id and g.retired_at is not null) then
      raise exception 'that gear has been retired since this was proposed' using errcode = '23514';
    end if;
    new.confirmed_at := next_annotation_confirmed_at(new.user_id);
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || new.user_id::text, 0));
    update activity_annotations o
       set superseded_at = now()
     where o.user_id = new.user_id
       and o.activity_id in (select activity_copies(new.user_id, new.activity_id))
       and o.id <> new.id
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

revoke all on function guard_activity_annotation() from public, anon, authenticated;

create trigger activity_annotations_guard
  before insert or update on activity_annotations
  for each row execute function guard_activity_annotation();

-- Lock order. A withdrawal or a proposal confirmation is an UPDATE, so its
-- row is locked before the row trigger above runs; if it then waited for the
-- athlete lock while a confirmation holding that lock waited for its row, the
-- two would deadlock. Taking the athlete lock once per statement, before any
-- row is touched, puts every athlete write in the same order: athlete lock,
-- then rows. The row trigger's own calls take the same key again, which is a
-- no-op within the transaction. The service role (no auth.uid()) only ever
-- inserts proposals, which supersede nothing, so it takes no lock.
create or replace function lock_activity_annotation_writer()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || auth.uid()::text, 0));
  end if;
  return null;
end;
$$;

revoke all on function lock_activity_annotation_writer() from public, anon, authenticated;

create trigger activity_annotations_writer_lock
  before insert or update on activity_annotations
  for each statement execute function lock_activity_annotation_writer();

alter table activity_annotations enable row level security;
create policy activity_annotations_select on activity_annotations
  for select to authenticated using (user_id = (select auth.uid()));
create policy activity_annotations_insert on activity_annotations
  for insert to authenticated with check (user_id = (select auth.uid()) and proposed_by = 'athlete');
create policy activity_annotations_update on activity_annotations
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 3. READS --------------------------------------------------------------------
--
-- Facts: the live confirmed annotation of each COUNTED activity, attached to
-- the canonical row (an annotation written against a copy that has since been
-- marked a duplicate follows it). If two copies of one run were annotated, the
-- most recently confirmed wins. Rates per hour use the activity's moving time
-- (elapsed when moving is unknown); NULL when nothing was recorded.
create or replace view v_activity_annotations with (security_invoker = true) as
select distinct on (c.id)
       n.id as annotation_id,
       c.id as activity_id,
       n.user_id,
       c.started_at,
       c.sport,
       n.carbs_g, n.sodium_mg, n.fluid_ml,
       round(n.carbs_g / nullif(coalesce(c.moving_s, c.elapsed_s) / 3600.0, 0), 1) as carbs_g_per_h,
       round(n.sodium_mg / nullif(coalesce(c.moving_s, c.elapsed_s) / 3600.0, 0), 0) as sodium_mg_per_h,
       round(n.fluid_ml / nullif(coalesce(c.moving_s, c.elapsed_s) / 3600.0, 0), 0) as fluid_ml_per_h,
       n.gear_id, g.name as gear_name,
       n.hr_source, n.note, n.proposed_by, n.confirmed_at
  from activity_annotations n
  join activities a on a.id = n.activity_id and a.user_id = n.user_id
  join v_live_activities c on c.id = coalesce(a.duplicate_of, a.id) and c.user_id = n.user_id
  left join gear g on g.id = n.gear_id and g.user_id = n.user_id
 where n.confirmed_at is not null
   and n.superseded_at is null
 order by c.id, n.confirmed_at desc;

comment on view v_activity_annotations is
  'The live confirmed annotation per counted activity (canonical row), with fuelling '
  'per hour derived from the activity''s duration. Proposals are not here.';

-- Pending proposals, each with the copy it was written against (activity_id)
-- and the canonical row it now belongs to (canonical_activity_id): a proposal
-- made before a better copy arrived is still pending on that activity.
create or replace view v_activity_annotation_proposals with (security_invoker = true) as
select n.id as annotation_id, n.user_id, n.activity_id,
       coalesce(a.duplicate_of, a.id) as canonical_activity_id,
       n.carbs_g, n.sodium_mg, n.fluid_ml,
       n.gear_id, n.hr_source, n.note, n.proposed_by, n.created_at as proposed_at
  from activity_annotations n
  join activities a on a.id = n.activity_id and a.user_id = n.user_id
 where n.confirmed_at is null and n.dismissed_at is null;

comment on view v_activity_annotation_proposals is
  'Coach-proposed annotations awaiting the athlete''s one-tap confirm, with the canonical '
  'activity each now belongs to. NOT facts.';

-- Mileage per piece of gear: its starting distance plus every counted activity
-- whose live annotation names it. distance_km counts only activities that
-- carry a distance; activities_without_distance says how many did not (a
-- treadmill run with no distance is unknown, not zero, so the total is a floor).
create or replace view v_gear_mileage with (security_invoker = true) as
select g.id as gear_id,
       g.user_id,
       g.kind,
       g.name,
       g.initial_km,
       g.retire_at_km,
       g.retired_at,
       count(v.activity_id)::int as activities,
       count(v.activity_id) filter (where c.distance_m is null)::int as activities_without_distance,
       round(g.initial_km + coalesce(sum(c.distance_m), 0) / 1000.0, 1) as distance_km,
       (g.retire_at_km is not null
        and g.initial_km + coalesce(sum(c.distance_m), 0) / 1000.0 >= g.retire_at_km) as retire_due,
       max(c.started_at) as last_used_at
  from gear g
  left join v_activity_annotations v on v.gear_id = g.id and v.user_id = g.user_id
  left join v_live_activities c on c.id = v.activity_id and c.user_id = g.user_id
 group by g.id, g.user_id, g.kind, g.name, g.initial_km, g.retire_at_km, g.retired_at;

comment on view v_gear_mileage is
  'Distance per piece of gear: initial_km plus counted activities whose live annotation '
  'names it. activities_without_distance makes the total a floor. retire_due compares '
  'with the athlete''s own threshold only.';
