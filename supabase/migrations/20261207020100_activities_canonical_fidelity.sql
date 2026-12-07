-- E-B (ST-96): activities become ingest-agnostic. Spec section 12.
--
--   * `sport` is now a CANONICAL enum mapped at ingest by one SQL function;
--     whatever the source called it is kept in `sport_raw`.
--   * `source` widens to 'garmin' (Personal API pull) and 'archive' (an
--     account export). The retired 'intervals_icu' and 'strava' stay legal so
--     the rows they wrote keep their meaning.
--   * `origin`, `source_device`, `power_source`: where a value came from, on
--     what, and whose power algorithm it is. Power is never mixed across
--     sources.
--   * Dedupe chooses the canonical row by FIDELITY, not arrival order.
--
-- Additive only: no column is dropped and every existing row is backfilled in
-- this file. Endurance is never a dependency of strength; nothing here is read
-- by a strength view.

alter table activities drop constraint activities_source_check;
alter table activities add constraint activities_source_check
  check (source in ('intervals_icu','strava','manual','fit_upload','garmin','archive'));

alter table activities
  add column sport_raw     text check (sport_raw is null or length(sport_raw) <= 80),
  add column origin        text references data_origin_policy (origin),
  add column source_device text check (source_device is null or length(source_device) <= 120),
  add column power_source  text check (power_source in ('native','developer')),
  -- FIT file_id as "<serial>:<time_created epoch>": the identity of ONE
  -- recording, shared by the watch original and Garmin's copy of it.
  add column fit_file_id   text check (fit_file_id is null or length(fit_file_id) <= 64),
  -- Fidelity rank, higher wins: 40 original FIT the athlete supplied, 30 FIT
  -- from the Garmin API, 20 GPX/TCX, 10 an API summary with no file, 0 typed.
  add column fidelity      smallint not null default 0 check (fidelity between 0 and 100),
  -- The raw file in storage (bucket activity-files), and its SHA-256. The file
  -- is the re-parseable source of truth for laps and streams.
  add column raw_file_path text check (raw_file_path is null or length(raw_file_path) <= 300),
  add column raw_sha256    text check (raw_sha256 is null or raw_sha256 ~ '^[0-9a-f]{64}$'),
  -- Set by the sync once this row's laps and streams are written. A canonical
  -- row with a raw file and no stamp was interrupted: the next import of the
  -- same file (upload or Garmin poll) writes what is missing.
  add column details_written_at timestamptz;

comment on column activities.sport is
  'Canonical sport: run, trail_run, treadmill_run, track, walk, hike, strength, '
  'other. Mapped from sport_raw by canonical_sport() at ingest; the owner may '
  'correct it. Cycling and everything else is ingested as other and excluded '
  'by the endurance views, so cross-training still exists as a row.';
comment on column activities.sport_raw is
  'What the source called it (Garmin typeKey, FIT sport:sub_sport, Strava type). '
  'A measurement: the owner cannot edit it.';
comment on column activities.fidelity is
  'Rank used to choose the canonical row among duplicates: 40 athlete-supplied '
  'original FIT, 30 Garmin API FIT, 20 GPX/TCX, 10 API summary, 0 manual.';

-- One mapping, in SQL, so the sync, an upload and a hand-typed row agree.
-- Keyed on letters only, so "TrailRun", "trail_running" and "running:trail"
-- are one key. Order matters: cycling first (a "track cycling" ride is not a
-- track run), then the specific running kinds, then running, then on foot.
-- "trail" alone is a trail run; trail hiking or walking stays on foot.
create or replace function canonical_sport(raw text) returns text
  language sql immutable
  set search_path = public, pg_temp
  as $$
    select case
      when k is null or k = '' then 'other'
      when k ~ '(cycl|bik|ride|spin)' then 'other'
      when k ~ 'trail' and k !~ '(hik|walk|mountaineer)' then 'trail_run'
      when k ~ '(treadmill|virtualrun|indoorrun)' then 'treadmill_run'
      when k = 'track' or (k ~ 'track' and k ~ 'run') then 'track'
      when k ~ 'run' then 'run'
      when k ~ '(hik|mountaineer)' then 'hike'
      when k ~ 'walk' then 'walk'
      when k ~ '(strength|weight)' then 'strength'
      else 'other'
    end
    from (select lower(regexp_replace(coalesce(raw, ''), '[^A-Za-z]', '', 'g')) as k) s
  $$;

-- Backfill. The migration runs with no auth.uid(), so the measurement guard
-- lets it through, as it does the sync.
update activities set sport_raw = sport where sport_raw is null;
update activities set sport = canonical_sport(sport_raw);
update activities set origin = case source
    when 'intervals_icu' then 'intervals_icu'
    when 'strava'        then 'strava'
    when 'manual'        then 'manual'
    else 'athlete_file' end
  where origin is null;
update activities set fidelity = case source
    when 'fit_upload' then 40
    when 'manual'     then 0
    else 10 end;

-- Existing duplicate groups were ranked by arrival order. Re-rank them now that
-- fidelity exists: the highest-fidelity live member becomes canonical (ties
-- keep the row already canonical, then the oldest) and every other member
-- points at it. duplicate_of was always one level deep (the old matcher only
-- matched canonical rows), and a group never spans users (composite FK).
--
-- Chains first. The old insert path let a client name any row as
-- duplicate_of, so a chain C -> B -> A is possible; re-ranking it as two
-- groups could leave two live rows for one effort. Every member is pointed at
-- the top of its chain (depth-capped, so a cycle cannot loop), then grouped.
--
-- First the owner's annotations move to the new canonical row, by the same
-- rule as promote_higher_fidelity_activity below (the old canonical row's
-- value wins; the new one's fills only a gap), so a re-rank never hides an
-- RPE or a planned-day link on a row v_live_activities drops.
--
-- Sport: before this migration `sport` held the source's label, and the owner
-- could edit it. The old matcher grouped rows only when their labels matched
-- case-insensitively, so inside an existing group a label that differs from
-- the new canonical row's was changed after matching: the owner's correction.
-- That row's (canonical) sport is carried; an unchanged label is not.
-- backfill-rerank:begin (validate-db EB-28 runs this block against seeded rows)
with recursive walk as (
  select id, duplicate_of as up, 1 as depth
    from activities
   where duplicate_of is not null
  union all
  select w.id, a.duplicate_of, w.depth + 1
    from walk w
    join activities a on a.id = w.up
   where a.duplicate_of is not null
     and w.depth < 32
), top as (
  select distinct on (id) id, up as top_id
    from walk
   order by id, depth desc
)
update activities a
   set duplicate_of = t.top_id
  from top t
 where a.id = t.id
   and t.top_id <> a.id
   and a.duplicate_of is distinct from t.top_id;

with grp as (
  select coalesce(a.duplicate_of, a.id) as root, a.id, a.fidelity, a.created_at,
         a.duplicate_of is null as is_root, a.discarded_at is null as live
    from activities a
   where a.duplicate_of is not null
      or exists (select 1 from activities d where d.duplicate_of = a.id)
), best as (
  select distinct on (root) root, id as best_id
    from grp
   order by root, live desc, fidelity desc, is_root desc, created_at
)
update activities n
   set perceived_rpe      = coalesce(h.perceived_rpe, n.perceived_rpe),
       rpe_recorded_at    = case when h.perceived_rpe is not null then h.rpe_recorded_at else n.rpe_recorded_at end,
       planned_workout_id = coalesce(h.planned_workout_id, n.planned_workout_id),
       name               = coalesce(h.name, n.name),
       sport              = case when lower(h.sport_raw) is distinct from lower(n.sport_raw)
                                 then h.sport else n.sport end
  from best b
  join activities h on h.id = b.root
 where n.id = b.best_id
   and b.best_id <> b.root
   and h.user_id = n.user_id;

with grp as (
  select coalesce(a.duplicate_of, a.id) as root, a.id, a.fidelity, a.created_at,
         a.duplicate_of is null as is_root, a.discarded_at is null as live
    from activities a
   where a.duplicate_of is not null
      or exists (select 1 from activities d where d.duplicate_of = a.id)
), best as (
  select distinct on (root) root, id as best_id
    from grp
   order by root, live desc, fidelity desc, is_root desc, created_at
)
update activities a
   set duplicate_of = nullif(b.best_id, a.id)
  from grp g
  join best b on b.root = g.root
 where a.id = g.id
   and b.best_id <> b.root;
-- backfill-rerank:end

alter table activities alter column origin set not null;
alter table activities add constraint activities_sport_canonical
  check (sport in ('run','trail_run','treadmill_run','track','walk','hike','strength','other'));

create index idx_activities_fit_file on activities (user_id, fit_file_id)
  where fit_file_id is not null;

-- `select a.*` was expanded when the view was created, so the new columns are
-- not in it until it is re-created. Same filter; columns appended in order.
create or replace view v_live_activities with (security_invoker = true) as
select a.*
from activities a
where a.discarded_at is null
  and a.duplicate_of is null;

-- Fill what the writer left out, and keep a client from claiming more than it
-- is. Named so it fires before activities_dedup (triggers fire in name order),
-- because the matcher reads the canonical sport.
create or replace function activities_fill_ingest_fields() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if tg_op = 'INSERT' then
      if new.sport_raw is null then
        new.sport_raw := new.sport;
      end if;
      new.sport := canonical_sport(new.sport_raw);
      -- A signed-in client writes only manual and fit_upload rows (RLS). It
      -- does not get to pick a fidelity that would make its row canonical over
      -- a synced one, nor an origin.
      if auth.uid() is not null then
        new.origin := case new.source when 'manual' then 'manual' else 'athlete_file' end;
        new.fidelity := 0;
      elsif new.origin is null then
        new.origin := case new.source
          when 'garmin'        then 'garmin_api'
          when 'intervals_icu' then 'intervals_icu'
          when 'strava'        then 'strava'
          when 'manual'        then 'manual'
          else 'athlete_file' end;
      end if;
    elsif new.sport_raw is distinct from old.sport_raw then
      -- The source renamed it upstream (a corrected type re-synced). The owner's
      -- own correction of `sport` is kept when sport_raw did not move.
      new.sport := canonical_sport(new.sport_raw);
    end if;
    return new;
  end
  $$;

create trigger activities_a_fill_ingest
  before insert or update on activities
  for each row execute function activities_fill_ingest_fields();

-- Measurements belong to the sync, annotations to the owner. Widened to every
-- new measurement column. `sport` (canonical) stays correctable: mapping a
-- source's label is a guess, and the athlete knows whether it was a treadmill.
create or replace function refuse_activity_measurement_edits() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if auth.uid() is null then
      return new;
    end if;
    if new.source           is distinct from old.source
    or new.external_id      is distinct from old.external_id
    or new.started_at       is distinct from old.started_at
    or new.elapsed_s        is distinct from old.elapsed_s
    or new.moving_s         is distinct from old.moving_s
    or new.distance_m       is distinct from old.distance_m
    or new.ascent_m         is distinct from old.ascent_m
    or new.descent_m        is distinct from old.descent_m
    or new.avg_hr           is distinct from old.avg_hr
    or new.max_hr           is distinct from old.max_hr
    or new.avg_power_w      is distinct from old.avg_power_w
    or new.avg_cadence      is distinct from old.avg_cadence
    or new.duplicate_of     is distinct from old.duplicate_of
    or new.sport_raw        is distinct from old.sport_raw
    or new.origin           is distinct from old.origin
    or new.source_device    is distinct from old.source_device
    or new.power_source     is distinct from old.power_source
    or new.fit_file_id      is distinct from old.fit_file_id
    or new.fidelity         is distinct from old.fidelity
    or new.raw_file_path    is distinct from old.raw_file_path
    or new.raw_sha256       is distinct from old.raw_sha256
    or new.details_written_at is distinct from old.details_written_at
    then
      raise exception using
        errcode = 'insufficient_privilege',
        message = 'measurements come from the sync and are not editable',
        hint = 'A user may set sport, perceived_rpe, rpe_recorded_at, name, '
               'planned_workout_id and discarded_at. To correct a measurement, '
               'fix it upstream and re-sync.';
    end if;
    return new;
  end
  $$;

-- Which held CANONICAL row is the same effort as `a`, if any.
--
-- Two ways to be the same effort, strongest first:
--   1. the same FIT file_id: one recording, whatever path each copy took
--      (Garmin API and the watch original share it; any source);
--   2. the conservative cross-source window from 20260907030000, now on the
--      canonical sport: different source, within two minutes, durations
--      within the greater of 60 s or 5%.
-- Same-source rows without a shared file_id are never matched: a split "Part 1
-- / Part 2" run is a real pair.
--
-- A match may be a row already marked duplicate (after a promotion, the copy
-- that carries this file_id or this start time can be the hidden one). It is
-- resolved to its canonical root, so a later copy joins the group instead of
-- starting a second live row. Groups are one level deep, so one hop is the root.
create or replace function find_activity_match(a activities) returns uuid
  language plpgsql stable
  set search_path = public, pg_temp
  as $$
  declare
    match_id uuid;
    dur int := coalesce(a.moving_s, a.elapsed_s);
  begin
    if a.fit_file_id is not null then
      select coalesce(x.duplicate_of, x.id) into match_id
        from activities x
        left join activities r on r.id = x.duplicate_of and r.user_id = x.user_id
       where x.user_id = a.user_id
         and x.fit_file_id = a.fit_file_id
         and x.id <> a.id
         and coalesce(x.duplicate_of, x.id) <> a.id
         and x.discarded_at is null
         and r.discarded_at is null
       order by (x.duplicate_of is null) desc, coalesce(r.fidelity, x.fidelity) desc, x.created_at
       limit 1;
      if match_id is not null then
        return match_id;
      end if;
    end if;
    select coalesce(x.duplicate_of, x.id) into match_id
      from activities x
      left join activities r on r.id = x.duplicate_of and r.user_id = x.user_id
     where x.user_id = a.user_id
       and x.id <> a.id
       and coalesce(x.duplicate_of, x.id) <> a.id
       and x.source <> a.source
       -- and the group's canonical row is another source too: never pair two
       -- same-source rows through a third copy.
       and coalesce(r.source, x.source) <> a.source
       -- nor join a group that already holds a live copy from this source: a
       -- second same-source row in one window is a split (Part 1 / Part 2),
       -- and grouping it would hide a real effort.
       and not exists (
         select 1 from activities y
          where y.user_id = a.user_id
            and coalesce(y.duplicate_of, y.id) = coalesce(x.duplicate_of, x.id)
            and y.source = a.source
            and y.discarded_at is null
            and y.id <> a.id)
       and x.sport = a.sport
       and x.discarded_at is null
       and r.discarded_at is null
       and x.started_at between a.started_at - interval '2 minutes'
                            and a.started_at + interval '2 minutes'
       and abs(coalesce(x.moving_s, x.elapsed_s) - dur) <= greatest(60, dur * 0.05)
     order by (x.duplicate_of is null) desc, abs(extract(epoch from (x.started_at - a.started_at)))
     limit 1;
    return match_id;
  end
  $$;

-- Before insert: a match of EQUAL or higher fidelity keeps its place and the
-- newcomer is marked. A lower-fidelity match is left alone here and demoted
-- after the insert (below), because duplicate_of must point at a row that
-- exists. Equal fidelity keeps the held row, so a re-sync never flips it.
create or replace function mark_duplicate_activity() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  declare
    match_id uuid;
    match_fidelity smallint;
  begin
    if new.duplicate_of is not null then
      return new;
    end if;
    -- One import at a time per athlete: two copies of one effort arriving
    -- together (an upload during a poll) would otherwise each miss the other's
    -- uncommitted row and both stay canonical. Held to commit; the matcher's
    -- query below takes its snapshot after the lock, so it sees the first.
    perform pg_advisory_xact_lock(hashtextextended('activities_dedup:' || new.user_id::text, 0));
    match_id := find_activity_match(new);
    if match_id is null then
      return new;
    end if;
    select fidelity into match_fidelity from activities where id = match_id;
    if match_fidelity >= new.fidelity then
      new.duplicate_of := match_id;
    end if;
    return new;
  end
  $$;

-- After insert: the newcomer outranked a held row, so it becomes canonical and
-- the held row, with everything already marked against it, points here.
-- Laps and streams stay on whichever row their own file produced; readers take
-- the canonical row's.
create or replace function promote_higher_fidelity_activity() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  declare
    match_id uuid;
    match_fidelity smallint;
    match_discarded timestamptz;
  begin
    if new.duplicate_of is not null or new.discarded_at is not null then
      return null;
    end if;
    match_id := find_activity_match(new);
    if match_id is null then
      return null;
    end if;
    -- Re-read the match under a row lock rather than trust the before-insert
    -- trigger's view: the matcher ran again and may have chosen another row,
    -- and an owner's discard can land in between. Only a live, strictly lower
    -- copy is demoted; an equal or higher one makes the newcomer the duplicate.
    select fidelity, discarded_at into match_fidelity, match_discarded
      from activities
     where id = match_id and user_id = new.user_id
       for update;
    if not found or match_discarded is not null then
      return null;
    end if;
    if match_fidelity >= new.fidelity then
      update activities set duplicate_of = match_id
       where id = new.id and user_id = new.user_id;
      return null;
    end if;
    --
    -- The owner's annotations belong to the EFFORT, not to a copy: RPE, the
    -- planned day it fulfilled, a name, a corrected sport. They move to the new
    -- canonical row. Conflict rule: what the owner already set on the held row
    -- wins; the newcomer's value fills only a gap. Measurements are the
    -- newcomer's own and are not touched.
    update activities n
       set perceived_rpe      = coalesce(h.perceived_rpe, n.perceived_rpe),
           rpe_recorded_at    = case when h.perceived_rpe is not null then h.rpe_recorded_at else n.rpe_recorded_at end,
           planned_workout_id = coalesce(h.planned_workout_id, n.planned_workout_id),
           name               = coalesce(h.name, n.name),
           sport              = case when h.sport is distinct from canonical_sport(h.sport_raw)
                                     then h.sport else n.sport end
      from activities h
     where n.id = new.id
       and h.id = match_id
       and h.user_id = new.user_id;
    -- The held row and everything already marked against it now point here.
    update activities
       set duplicate_of = new.id
     where user_id = new.user_id
       and (id = match_id or duplicate_of = match_id)
       and id <> new.id;
    return null;
  end
  $$;

create trigger activities_promote_fidelity
  after insert on activities
  for each row execute function promote_higher_fidelity_activity();

comment on column activities.duplicate_of is
  'Set when this row is the same real-world effort as the canonical row it '
  'points at. The canonical row is the HIGHEST-FIDELITY copy (ties keep the row '
  'already held), so the outcome does not depend on which sync ran first. '
  'v_live_activities drops these rows.';

comment on function mark_duplicate_activity() is
  'Marks an incoming activity duplicate_of a held canonical row of equal or '
  'higher fidelity: same FIT file_id, or the conservative cross-source window. '
  'A lower-fidelity held row is demoted by promote_higher_fidelity_activity().';

-- The weekly roll-up counts on-foot work only. Everything else (cycling,
-- strength sessions logged on the watch, "other") is a row, and session-RPE
-- load can read it, but it is not kilometres.
create or replace view v_weekly_endurance with (security_invoker = true) as
select
  user_id,
  (date_trunc('week', started_at at time zone app_tz(user_id)))::date as week_start,
  count(*)::int                as activities,
  sum(coalesce(moving_s, elapsed_s))::int as moving_s,
  sum(distance_m)              as distance_m,
  sum(ascent_m)                as ascent_m,
  sum(descent_m)               as descent_m,
  max(coalesce(moving_s, elapsed_s))::int as longest_moving_s,
  max(distance_m)              as longest_distance_m,
  count(*) filter (where sport in ('run','trail_run','treadmill_run','track'))::int as runs
from v_live_activities
where sport in ('run','trail_run','treadmill_run','track','walk','hike')
group by user_id, (date_trunc('week', started_at at time zone app_tz(user_id)))::date;

-- AI eligibility per EFFORT: the most restrictive origin among the canonical
-- row and every duplicate of it, discarded duplicates included (they are still
-- copies of the same run). Spec 3.3; the brief for ST-96 fixes "most
-- restrictive". Derived values inherit it: anything computed from this
-- activity's laps or streams is eligible only when this says so.
create or replace view v_activity_model_eligibility with (security_invoker = true) as
select
  c.id      as activity_id,
  c.user_id,
  bool_and(origin_model_eligible(c.user_id, m.origin)) as model_eligible,
  array_agg(distinct m.origin order by m.origin)      as origins,
  string_agg(distinct p.attribution, ', ' order by p.attribution) as attribution
from v_live_activities c
join activities m
  on m.user_id = c.user_id and (m.id = c.id or m.duplicate_of = c.id)
left join data_origin_policy p on p.origin = m.origin
group by c.id, c.user_id;

comment on view v_activity_model_eligibility is
  'One row per counted activity: whether the model may see it (every copy''s '
  'origin must be eligible for this athlete), which origins it has, and the '
  'attribution to show. MCP reads filter on this.';
