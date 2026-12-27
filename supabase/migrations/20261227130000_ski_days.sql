-- Skiing is an activity of its own, and a ski day has runs and lifts.
--
--   1. canonical_sport() maps downhill skiing and snowboarding to 'ski'.
--   2. activity_routes may hold a ski day: up to 3,000 points instead of 500.
--   3. activity_ski_legs: the runs, lifts and climbs of a day, in order.
--   4. v_ski_legs and v_ski_days, what the owner's phone reads.
--   5. Sync and the personal export.
--
-- Decided in docs/decisions.md, 2026-12-27 "A ski day is an activity".

-- 1. THE SPORT ---------------------------------------------------------------------
--
-- 'ski' is skiing or riding DOWN: resort and backcountry, skis or snowboard.
-- Cross-country, skate and roller skiing stay 'other', as cycling does: their
-- work is distance, and a day told by its descent would misreport them. So do
-- water skis, jet skis and the indoor ski machine.
--
-- No list of running or on-foot sports gains it (is_running_sport, is_run_sport,
-- v_weekly_endurance, v_weekly_continuity), so a ski day is in no running
-- volume, ramp, plan match or safety hold. v_endurance_session_load keeps
-- counting it as it counted 'other': by the athlete's own RPE, never as running.
alter table public.activities drop constraint activities_sport_canonical;
alter table public.activities add constraint activities_sport_canonical
  check (sport in ('run','trail_run','treadmill_run','track','walk','hike','ski','strength','other'));

-- Rows already held. A correction is `sport is distinct from
-- canonical_sport(sport_raw)` (20261222400000), so the rows that still agree with
-- the OLD mapping move first and the mapping changes after: a sport the owner
-- chose stays, and no mapped row turns into a correction. The pattern is the new
-- branch below. validate-db runs this block over rows of both kinds.
-- ski-remap:begin
update public.activities a
   set sport = 'ski'
  from (select id, lower(regexp_replace(coalesce(sport_raw, ''), '[^A-Za-z]', '', 'g')) as k
          from public.activities) s
 where s.id = a.id
   and s.k !~ '(cycl|bik|ride|spin)'
   and s.k ~ '(skiing|ski$|skitour|skimo|snowboard)'
   and s.k !~ '(crosscountry|nordic|skate|roller|water|jet|indoor)'
   and a.sport is not distinct from canonical_sport(a.sport_raw);
-- ski-remap:end

-- Before 'trail' and 'mountaineer', so ski mountaineering is not a hike.
create or replace function public.canonical_sport(raw text) returns text
  language sql immutable
  set search_path = public, pg_temp
  as $$
    select case
      when k is null or k = '' then 'other'
      when k ~ '(cycl|bik|ride|spin)' then 'other'
      when k ~ '(skiing|ski$|skitour|skimo|snowboard)'
        and k !~ '(crosscountry|nordic|skate|roller|water|jet|indoor)' then 'ski'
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

comment on column public.activities.sport is
  'Canonical sport: run, trail_run, treadmill_run, track, walk, hike, ski (downhill skiing '
  'and snowboarding, resort or backcountry), strength, other. Mapped from sport_raw by '
  'canonical_sport() at ingest; the owner may correct it. Cycling, cross-country skiing and '
  'everything else is ingested as other. ski and other are in no endurance or running view.';

-- 2. THE ROUTE OF A DAY ----------------------------------------------------------------
--
-- A day of 40 km and hundreds of turns is a scribble at 500 points. 3,000 points
-- fit the 20 kB the segments may take (a point costs at most six characters until
-- two of them are 18 km apart); every other sport still gets 500 (route.ts).
alter table public.activity_routes drop constraint activity_routes_point_count;
alter table public.activity_routes add constraint activity_routes_point_count
  check (point_count between 2 and 3000);

-- 3. RUNS AND LIFTS ----------------------------------------------------------------------
--
-- DERIVED by endurance-sync (ski.ts) from the raw file, beside the route and from
-- the same file: the watch's own ski runs and lifts when the file names them, else
-- the ups and downs in its elevation. A climb is going up slower than a lift does:
-- on skins or on foot. Written by the service role only.
--
-- start_fraction and end_fraction say which stretch of the STORED route a leg
-- covers, from 0 to 1 along its drawn length (the gaps between segments count
-- nothing). Null when none of the leg is drawn: no GPS, or all of it inside the
-- privacy circles. Without the route they place nothing. No row holds a position
-- or a name: the phone finds a lift's name on the map it already has.
create table public.activity_ski_legs (
  activity_id    uuid not null,
  user_id        uuid not null references auth.users (id) on delete cascade,
  leg_index      smallint not null,
  kind           text not null,
  started_at     timestamptz not null,
  ended_at       timestamptz not null,
  vertical_m     numeric(6,1) not null,
  distance_m     numeric(8,1),
  max_speed_mps  numeric(5,2),
  start_fraction numeric(7,6),
  end_fraction   numeric(7,6),
  primary key (activity_id, leg_index),
  constraint activity_ski_legs_activity_user_fkey
    foreign key (activity_id, user_id) references public.activities (id, user_id) on delete cascade,
  constraint activity_ski_legs_index check (leg_index between 0 and 499),
  constraint activity_ski_legs_kind check (kind in ('run', 'lift', 'climb')),
  constraint activity_ski_legs_times check (ended_at > started_at),
  constraint activity_ski_legs_vertical check (vertical_m > 0),
  constraint activity_ski_legs_distance check (distance_m >= 0),
  constraint activity_ski_legs_speed check (max_speed_mps > 0),
  constraint activity_ski_legs_stretch check (
    (start_fraction is null and end_fraction is null)
    or (start_fraction is not null and end_fraction is not null
        and start_fraction >= 0 and start_fraction < end_fraction and end_fraction <= 1))
);

comment on table public.activity_ski_legs is
  'The runs, lifts and climbs of a ski day, in order, derived by endurance-sync from the raw file. '
  'vertical_m is positive; its direction is the kind. Owner-only, like activity_routes: '
  'never in an MCP tool, the coach''s context or a sync stream. The one view family that '
  'reads it is v_ski_legs and v_ski_days, granted to the owner''s session alone.';

create index activity_ski_legs_activity_user_idx on public.activity_ski_legs (activity_id, user_id);
create index activity_ski_legs_user_idx on public.activity_ski_legs (user_id);

alter table public.activity_ski_legs enable row level security;

revoke all on table public.activity_ski_legs from public, anon, authenticated, service_role;
grant select on table public.activity_ski_legs to authenticated;
grant select, insert, update, delete on table public.activity_ski_legs to service_role;

create policy activity_ski_legs_select on public.activity_ski_legs
  for select to authenticated using (user_id = (select auth.uid()));

-- Canonical rows only, by the route's own two rules (20261209270000).
create trigger activity_ski_legs_canonical_only
  before insert or update on public.activity_ski_legs
  for each row execute function public.activity_routes_canonical_only();

create or replace function public.activities_drop_demoted_route() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    delete from activity_routes where activity_id = new.id and user_id = new.user_id;
    delete from activity_ski_legs where activity_id = new.id and user_id = new.user_id;
    return null;
  end
  $$;

-- 4. WHAT THE PHONE READS -------------------------------------------------------------------
--
-- A leg shows only while its activity counts and is still called skiing: the owner
-- may correct the sport.
create view public.v_ski_legs with (security_invoker = true) as
select l.activity_id, l.leg_index, l.kind, l.started_at, l.ended_at, l.vertical_m, l.distance_m,
       l.max_speed_mps, l.start_fraction, l.end_fraction, l.user_id
  from public.activity_ski_legs l
  join public.v_live_activities a on a.id = l.activity_id and a.user_id = l.user_id
 where a.sport = 'ski';

comment on view public.v_ski_legs is
  'The runs, lifts and climbs of the athlete''s ski days. start_fraction and end_fraction are along the '
  'drawn length of the whole activity_routes line.';

-- One row a ski day, with or without a file behind it. The descent is the watch's
-- own figure when it gave one. The runs add up to something else, always: a watch
-- also counts the drops between runs, and its own filter differs. Both are here,
-- and descent_disagrees says when they are too far apart to be that.
--
-- ascent_m is what the athlete climbed, never what a lift carried them. The
-- watch's own figure cannot tell the two apart, so it is used only on a
-- backcountry or touring day without a lift; any other day has its climbs' sum.
-- Null is unknown or none found, never flat.
create view public.v_ski_days with (security_invoker = true) as
select a.id as activity_id, a.user_id, a.started_at, a.name, a.elapsed_s,
       coalesce(a.descent_m, g.runs_descent_m) as descent_m,
       case when a.descent_m is not null then 'watch' when g.runs_descent_m is not null then 'runs' end as descent_source,
       g.runs_descent_m,
       abs(a.descent_m - g.runs_descent_m) > greatest(100, 0.15 * a.descent_m) as descent_disagrees,
       coalesce(w.climbed, g.climbs_ascent_m) as ascent_m,
       case when w.climbed is not null then 'watch' when g.climbs_ascent_m is not null then 'climbs' end as ascent_source,
       g.climbs_ascent_m,
       abs(w.climbed - g.climbs_ascent_m) > greatest(100, 0.15 * w.climbed) as ascent_disagrees,
       g.runs, g.lifts, g.climbs, g.ski_s, g.lift_s, g.climb_s, g.max_speed_mps
  from public.v_live_activities a
  left join lateral (
    select sum(l.vertical_m) filter (where l.kind = 'run') as runs_descent_m,
           sum(l.vertical_m) filter (where l.kind = 'climb') as climbs_ascent_m,
           (count(*) filter (where l.kind = 'climb'))::int as climbs,
           round(extract(epoch from sum(l.ended_at - l.started_at) filter (where l.kind = 'climb')))::int as climb_s,
           (count(*) filter (where l.kind = 'run'))::int as runs,
           (count(*) filter (where l.kind = 'lift'))::int as lifts,
           round(extract(epoch from sum(l.ended_at - l.started_at) filter (where l.kind = 'run')))::int as ski_s,
           round(extract(epoch from sum(l.ended_at - l.started_at) filter (where l.kind = 'lift')))::int as lift_s,
           max(l.max_speed_mps) filter (where l.kind = 'run') as max_speed_mps
      from public.activity_ski_legs l
     where l.activity_id = a.id and l.user_id = a.user_id
    having count(*) > 0) g on true
  cross join lateral (
    select case when a.sport_raw ~* '(backcountry|tour|skimo|mountaineer)' and coalesce(g.lifts, 0) = 0
                then a.ascent_m end as climbed) w
 where a.sport = 'ski';

comment on view public.v_ski_days is
  'A ski day. runs, lifts, ski_s and the rest are null, never zero, when no legs were derived '
  '(a summary without its file). ski_s is time on runs, stops on the way included. '
  'descent_source: watch, or runs when the watch gave no figure. ascent_m is climbed on skins '
  'or on foot, never by lift; ascent_source: watch, or climbs.';

-- The owner's session only. The service role gets neither view, so the MCP server
-- and the coach cannot read a leg by mistake (scripts/check-invariants.mjs check 7
-- refuses the names there too).
revoke all on table public.v_ski_legs, public.v_ski_days from public, anon, authenticated, service_role;
grant select on table public.v_ski_legs, public.v_ski_days to authenticated;

-- 5. SYNC AND EXPORT ----------------------------------------------------------------------------
insert into sync.never_sync (tbl, reason) values
  ('activity_ski_legs', 'Placed on the GPS route: fetched on demand with it by activity detail under RLS, like activity_routes');

-- export_catalogue() from its live definition (20261225080000's rows 1 to 59), one row added.
create or replace function public.export_catalogue()
 RETURNS TABLE(ordinal integer, table_name text, key_columns text[], rest_filter text, row_count bigint)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    (53, 'activity_routes',      array['activity_id'],             null,               (select count(*) from activity_routes)),
    -- ST-172: the answer to what the in-app coach sends
    (54, 'coach_consent',        array['user_id'],                 null,               (select count(*) from coach_consent)),
    -- ST-52: the frozen block reviews, dismissed ones included
    (55, 'block_reviews',        array['id'],                      null,               (select count(*) from block_reviews)),
    -- ST-52: what each exercise costs this athlete, superseded labels included
    (56, 'exercise_cost_labels', array['id'],                      null,               (select count(*) from exercise_cost_labels)),
    -- ST-53: a running coach's plan, every revision, and its sessions
    (57, 'external_plans',       array['id'],                      null,               (select count(*) from external_plans)),
    (58, 'planned_efforts',      array['id'],                      null,               (select count(*) from planned_efforts)),
    -- ST-53: the athlete's word on which run answered which session
    (59, 'effort_matches',       array['id'],                      null,               (select count(*) from effort_matches)),
    -- the runs and lifts of a ski day
    (60, 'activity_ski_legs',    array['activity_id', 'leg_index'], null,              (select count(*) from activity_ski_legs))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
