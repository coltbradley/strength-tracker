-- ST-189: a lifter's personal export, read with the lifter's own identity.
--
-- export_catalogue() is the server half of "give me everything of mine". It
-- names every table that holds a lifter's own data, the columns to page it by,
-- and how many rows THIS caller can see in each. A client (the CLI
-- scripts/export/personal-export.mjs today, the native apps' export button in
-- ST-91 later) then reads each table through PostgREST with the same user JWT
-- and checks it received exactly that many rows.
--
-- RLS is the boundary, not this function:
--   * SECURITY INVOKER, so every count below runs under the caller's RLS
--     policies, exactly as the PostgREST reads that follow it do. No SECURITY
--     DEFINER, no service role (AGENTS.md, "Database").
--   * It refuses a caller with no auth.uid() (anon, the service role, a bare
--     database session): with RLS bypassed or absent, a count would be
--     everyone's rows, and an export is only ever one lifter's.
--
-- What is NOT here, on purpose (scripts/export/personal-export.test.mjs fails
-- when a new table with a user_id column is neither listed below nor excluded
-- there with a reason): credentials and their digests (mcp_tokens,
-- integration_credentials, integration_tokens, ingest_devices), push endpoint
-- capability URLs (push_subscriptions and their revocations), and operational
-- state that is not training data (rest_alerts and deliveries, the
-- client_mutations ledger, plan_creation_receipts, integration_status,
-- coach_access). Shared reference tables (app_config, data_origin_policy,
-- mutation_versions, valid_time_zones, the public exercise library) are not
-- the lifter's; their own custom exercises are, hence the one rest_filter.
--
-- Raw activity files live in Storage, not here: the client lists the
-- activity-files bucket under the lifter's own folder with the same JWT
-- (policy activity_files_owner_read).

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
    (47, 'user_config',          array['user_id'],                 null,               (select count(*) from user_config))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;

comment on function public.export_catalogue() is
  'ST-189 personal export: every table holding the caller''s own data, its page key, '
  'an optional PostgREST filter, and the rows the caller can read under RLS. '
  'SECURITY INVOKER; refuses a caller without auth.uid(). Read each table through '
  'PostgREST with the same user token and compare against row_count.';

-- Supabase's default privileges grant EXECUTE on a new public function to anon,
-- authenticated and service_role. An export is for a signed-in lifter only.
revoke execute on function public.export_catalogue() from public, anon;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    grant execute on function public.export_catalogue() to authenticated;
  end if;
end
$$;
