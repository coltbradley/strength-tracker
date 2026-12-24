-- ST-178: GPS route geometry, as the owner decided in ST-177 (docs/decisions.md,
-- "2026-12-09: Owner decisions, taken as recommended", GPS routes): one
-- simplified route per activity, owner-only by RLS, start and end trimmed for
-- privacy, never sent to the coach or any model.
-- Plan: docs/superpowers/plans/2026-12-09-route-geometry.md.
--
--   1. user_config.route_privacy_radius_m, the athlete's privacy radius.
--   2. activity_routes: one row per canonical activity whose raw file has a
--      GPS track that survives the trim. Derived by endurance-sync (route.ts)
--      from the raw file, written by the service role only, read by its owner.
--   3. Sync: never synced (fetched on demand, like activity_streams);
--      user_config gains a column with a default, so my_config re-pulls.
--   4. The personal export lists it (row 53).
--
-- Never exposed: no view and no SQL function but export_catalogue() reads it
-- (validate-db), and no Edge Function but endurance-sync names it
-- (scripts/check-invariants.mjs check 7), so no MCP tool, coach context block
-- or model ever sees a route.

-- 1. THE PRIVACY RADIUS ------------------------------------------------------------
--
-- Where per-user config lives, owner-editable through user_config_update. A
-- user with no user_config row reads as the default. The floor (100 m) is what
-- makes "never store the untrimmed track" a database rule: activity_routes
-- records the radius each row was trimmed with and refuses one below it.
alter table public.user_config
  add column route_privacy_radius_m integer not null default 200
    constraint user_config_route_privacy_radius_m_range
      check (route_privacy_radius_m between 100 and 2000);

comment on column public.user_config.route_privacy_radius_m is
  'ST-178: metres around a GPS track''s first and last point that are never stored in '
  'activity_routes, wherever in the activity the track passes them. Default 200 (endurance-sync '
  'route.ts DEFAULT_PRIVACY_RADIUS_M), 100 to 2000. A changed radius re-derives each route on '
  'the next route backfill (scripts/garmin-mac/run.sh routes).';

-- 2. THE ROUTE -------------------------------------------------------------------
--
-- DERIVED from the raw file in Storage, which stays the source of truth: a
-- better algorithm bumps derivation_version and the backfill re-derives. Not a
-- metric (nothing here is computed from it in SQL), and never in a view.
--
-- segments: encoded polylines (Google's algorithm, precision 5, so 1e-5 degree
-- steps), one per stretch of track outside the hidden circles. The trim drops
-- every point within trim_radius_m of the track's first point or of its last
-- point, and breaks the line there rather than draw across a circle.
-- km_markers: [[km, lat, lon], ...], where each whole kilometre from the TRUE
-- start falls, kept only where that spot is outside the circles.
-- No row: not derived yet, no GPS in the file, or nothing left after the trim.
-- An empty route is never stored.
create table public.activity_routes (
  activity_id        uuid primary key,
  user_id            uuid not null references auth.users (id) on delete cascade,
  segments           text[] not null,
  point_count        integer not null,
  min_lat            numeric(8,5) not null,
  max_lat            numeric(8,5) not null,
  min_lon            numeric(8,5) not null,
  max_lon            numeric(8,5) not null,
  km_markers         jsonb not null default '[]'::jsonb,
  source_points      integer not null,
  trim_radius_m      integer not null,
  source_sha256      text not null,
  derivation_version smallint not null,
  derived_at         timestamptz not null default now(),
  constraint activity_routes_activity_user_fkey
    foreign key (activity_id, user_id) references public.activities (id, user_id) on delete cascade,
  -- At most 50 stretches of at most 20 kB together, every one a non-empty run
  -- of polyline characters (ASCII 63 to 126).
  constraint activity_routes_segments check (
    cardinality(segments) between 1 and 50
    and array_position(segments, null) is null
    and '' <> all (segments)
    and octet_length(array_to_string(segments, '')) <= 20000
    and array_to_string(segments, '') ~ '^[?-~]+$'),
  constraint activity_routes_point_count check (point_count between 2 and 500),
  constraint activity_routes_lat check (
    min_lat between -90 and 90 and max_lat between -90 and 90 and min_lat <= max_lat),
  constraint activity_routes_lon check (
    min_lon between -180 and 180 and max_lon between -180 and 180 and min_lon <= max_lon),
  constraint activity_routes_km_markers check (
    jsonb_typeof(km_markers) = 'array' and jsonb_array_length(km_markers) <= 1000),
  constraint activity_routes_source_points check (source_points >= point_count),
  -- The same bounds as user_config.route_privacy_radius_m: no row is untrimmed.
  constraint activity_routes_trim_radius check (trim_radius_m between 100 and 2000),
  constraint activity_routes_source_sha256 check (source_sha256 ~ '^[0-9a-f]{64}$'),
  constraint activity_routes_version check (derivation_version >= 1)
);

comment on table public.activity_routes is
  'ST-178: one simplified, privacy-trimmed GPS route per canonical activity, derived by '
  'endurance-sync from the raw file (source_sha256) at derivation_version. Owner-only; '
  'written by the service role only. Never in a view, a sync stream, an MCP tool or the '
  'coach''s context (ST-177).';

-- The composite FK and the auth.users FK each get their index (advisor lint 0001).
create index activity_routes_activity_user_idx on public.activity_routes (activity_id, user_id);
create index activity_routes_user_idx on public.activity_routes (user_id);

alter table public.activity_routes enable row level security;

-- The owner reads; nobody else, anon included. No insert, update or delete
-- policy and no client grant for them: the sync derives a route from the file,
-- and a client has nothing to add. The service role re-derives (upsert) and
-- removes a row a re-derivation left empty (a larger radius hid it all).
revoke all on table public.activity_routes from public, anon, authenticated, service_role;
grant select on table public.activity_routes to authenticated;
grant select, insert, update, delete on table public.activity_routes to service_role;

create policy activity_routes_select on public.activity_routes
  for select to authenticated using (user_id = (select auth.uid()));

-- Canonical rows only. A higher-fidelity copy demotes the row that held the
-- route (promote_higher_fidelity_activity), and the backfill reads canonical
-- rows only, so a route left behind would keep an old, smaller radius for good.
-- Demotion removes it, and a derivation still running for that row writes
-- nothing. The share lock orders the two: a demotion under way is waited for
-- and then seen, and one that starts later deletes what this wrote.
create function public.activity_routes_canonical_only() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  declare
    v_duplicate_of uuid;
  begin
    select a.duplicate_of into v_duplicate_of
      from activities a
     where a.id = new.activity_id and a.user_id = new.user_id
       for share;
    if v_duplicate_of is not null then
      return null;
    end if;
    return new;
  end
  $$;

create trigger activity_routes_canonical_only
  before insert or update on public.activity_routes
  for each row execute function public.activity_routes_canonical_only();

create function public.activities_drop_demoted_route() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    delete from activity_routes where activity_id = new.id and user_id = new.user_id;
    return null;
  end
  $$;

create trigger activities_drop_demoted_route
  after update of duplicate_of on public.activities
  for each row when (new.duplicate_of is not null and old.duplicate_of is null)
  execute function public.activities_drop_demoted_route();

revoke all on function public.activity_routes_canonical_only() from public, anon, authenticated;
revoke all on function public.activities_drop_demoted_route() from public, anon, authenticated;

-- 3. SYNC (contract section 9) -------------------------------------------------------
--
-- Never synced. Routes are fetched on demand by the owner's activity detail
-- under RLS, as activity_streams' samples are (the native spec: "samples on
-- demand, not synced"), so a location trace is not copied onto every device
-- by default; a screen caches what it fetched. Decided with the owner's ST-177
-- choice in docs/decisions.md 2026-12-09 "GPS route geometry (ST-178)".
insert into sync.never_sync (tbl, reason) values
  ('activity_routes', 'GPS geometry (ST-177): fetched on demand by activity detail under RLS, like activity_streams');

-- user_config is in my_config. A column added with a default changes existing
-- rows without a change entry, so the stream re-pulls (contract section 9).
select sync.stream_changed('my_config', true,
  'ST-178: user_config.route_privacy_radius_m added with a default (200)');

-- 4. THE PERSONAL EXPORT ---------------------------------------------------------------
--
-- export_catalogue() from its replayed definition (TP-10's
-- 20261209100000_fuel_capture.sql, not replaced since; rows 1 to 52), with
-- activity_routes appended at 53 so every existing ordinal stays put. The route
-- is the athlete's own data; it reaches only the athlete, under their RLS.
create or replace function public.export_catalogue()
returns table (
  ordinal      int,      -- a stable reading order: the training record first
  table_name   text,     -- a table in public, readable through PostgREST
  key_columns  text[],   -- its primary key, the order to page it in
  rest_filter  text,     -- a PostgREST filter to apply, or null for none
  row_count    bigint    -- rows of it this caller can read, under RLS
)
language plpgsql
stable
security invoker
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'export_catalogue: a personal export needs a signed-in lifter'
      using errcode = '42501',
            hint = 'Call it with the lifter''s own access token, never the service role.';
  end if;

  return query
  select v.ordinal, v.table_name, v.key_columns, v.rest_filter, v.row_count
  from (values
    -- the training record
    ( 1, 'sessions',             array['id'],                      null::text,         (select count(*) from sessions)),
    ( 2, 'sets',                 array['id'],                      null,               (select count(*) from sets)),
    ( 3, 'set_voids',            array['set_id'],                  null,               (select count(*) from set_voids)),
    ( 4, 'set_notes',            array['set_id'],                  null,               (select count(*) from set_notes)),
    ( 5, 'session_skips',        array['id'],                      null,               (select count(*) from session_skips)),
    -- plans, programs and goals
    ( 6, 'training_plans',       array['id'],                      null,               (select count(*) from training_plans)),
    ( 7, 'plan_phases',          array['id'],                      null,               (select count(*) from plan_phases)),
    ( 8, 'phase_transitions',    array['id'],                      null,               (select count(*) from phase_transitions)),
    ( 9, 'programs',             array['id'],                      null,               (select count(*) from programs)),
    (10, 'planned_workouts',     array['id'],                      null,               (select count(*) from planned_workouts)),
    (11, 'prescriptions',        array['id'],                      null,               (select count(*) from prescriptions)),
    (12, 'training_maxes',       array['id'],                      null,               (select count(*) from training_maxes)),
    (13, 'goals',                array['id'],                      null,               (select count(*) from goals)),
    (14, 'weekly_minimums',      array['id'],                      null,               (select count(*) from weekly_minimums)),
    (15, 'guardrail_overrides',  array['id'],                      null,               (select count(*) from guardrail_overrides)),
    (16, 'season_proposals',     array['id'],                      null,               (select count(*) from season_proposals)),
    (17, 'adaptation_proposals', array['id'],                      null,               (select count(*) from adaptation_proposals)),
    (18, 'athlete_constraints',  array['id'],                      null,               (select count(*) from athlete_constraints)),
    (19, 'disruptions',          array['id'],                      null,               (select count(*) from disruptions)),
    (20, 'events',               array['id'],                      null,               (select count(*) from events)),
    (21, 'race_plans',           array['id'],                      null,               (select count(*) from race_plans)),
    (22, 'race_debriefs',        array['id'],                      null,               (select count(*) from race_debriefs)),
    -- exercises: the lifter's own custom ones, their notes and preferences
    (23, 'exercises',            array['id'],                      'source=eq.custom', (select count(*) from exercises where source = 'custom')),
    (24, 'exercise_owners',      array['exercise_id'],             null,               (select count(*) from exercise_owners)),
    (25, 'exercise_notes',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_notes)),
    (26, 'exercise_prefs',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_prefs)),
    -- body, check-ins and wellbeing
    (27, 'bodyweight_log',       array['id'],                      null,               (select count(*) from bodyweight_log)),
    (28, 'checkins',             array['id'],                      null,               (select count(*) from checkins)),
    (29, 'wellness_daily',       array['user_id', 'day', 'source'], null,              (select count(*) from wellness_daily)),
    (30, 'symptom_episodes',     array['id'],                      null,               (select count(*) from symptom_episodes)),
    (31, 'symptom_reports',      array['id'],                      null,               (select count(*) from symptom_reports)),
    (32, 'pain_checks',          array['id'],                      null,               (select count(*) from pain_checks)),
    (33, 'red_flags',            array['id'],                      null,               (select count(*) from red_flags)),
    (34, 'report_prompts',       array['id'],                      null,               (select count(*) from report_prompts)),
    (35, 'cycle_context',        array['user_id'],                 null,               (select count(*) from cycle_context)),
    (36, 'cycle_events',         array['id'],                      null,               (select count(*) from cycle_events)),
    -- endurance
    (37, 'activities',           array['id'],                      null,               (select count(*) from activities)),
    (38, 'activity_laps',        array['activity_id', 'lap_index'], null,              (select count(*) from activity_laps)),
    (39, 'activity_streams',     array['activity_id', 'channel'],  null,               (select count(*) from activity_streams)),
    (40, 'activity_annotations', array['id'],                      null,               (select count(*) from activity_annotations)),
    (41, 'gear',                 array['id'],                      null,               (select count(*) from gear)),
    (42, 'data_origin_overrides', array['user_id', 'origin'],      null,               (select count(*) from data_origin_overrides)),
    -- the coach and settings
    (43, 'coach_memory',         array['id'],                      null,               (select count(*) from coach_memory)),
    (44, 'coach_observations',   array['id'],                      null,               (select count(*) from coach_observations)),
    (45, 'coach_usage',          array['id'],                      null,               (select count(*) from coach_usage)),
    (46, 'feedback',             array['id'],                      null,               (select count(*) from feedback)),
    (47, 'user_config',          array['user_id'],                 null,               (select count(*) from user_config)),
    -- TP-6: running anchors and the athlete's training prefs
    (48, 'zone_sets',            array['id'],                      null,               (select count(*) from zone_sets)),
    (49, 'athlete_training_prefs', array['user_id'],               null,               (select count(*) from athlete_training_prefs)),
    -- TP-12: REDs screening answers, withdrawn sets included
    (50, 'screening_answers',    array['id'],                      null,               (select count(*) from screening_answers)),
    -- TP-9: the frozen outcomes of the athlete's adaptations
    (51, 'adaptation_outcomes',  array['id'],                      null,               (select count(*) from adaptation_outcomes)),
    -- TP-10: fuel presets, retired ones included
    (52, 'fuel_presets',         array['id'],                      null,               (select count(*) from fuel_presets)),
    -- ST-178: the athlete's GPS routes
    (53, 'activity_routes',      array['activity_id'],             null,               (select count(*) from activity_routes))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;
