-- What a person answered when the app told them what the coach sends (ST-172).
--
-- The in-app coach sends a person's training, check-ins and injury text to
-- Anthropic, and whoever runs the deployment can read the conversation. The app
-- says so on one screen before the first coach turn. This is the answer, one
-- row per account, so a no on one device holds on every device.
--
-- Not coach_access, which looks close: that is the OPERATOR's switch, and the
-- person it is about must not be able to flip it. This one is the person's own,
-- so they write it. Both must allow a turn.
--
-- The coach function is the boundary (supabase/functions/coach/lib/consent.ts).
-- NO ROW is not a yes. The one exception is an account that already used the
-- coach before this table existed: it keeps working until it answers, because
-- the iPhone build in use has no such screen and would lose the coach mid-block.

create table public.coach_consent (
  user_id        uuid primary key references auth.users (id) on delete cascade,
  accepted       boolean not null,
  -- Which wording was answered. The app asks again when its text says something
  -- materially new; the coach function only reads the answer.
  notice_version smallint not null check (notice_version > 0),
  answered_at    timestamptz not null default now()
);

comment on table public.coach_consent is
  'ST-172: each person''s own answer to what the in-app coach sends to Anthropic and who can '
  'read it. Written by the person, never by the operator (that is coach_access). accepted = '
  'false: the coach function sends nothing for them. No row: not answered, which is not a yes.';

create or replace function public.guard_coach_consent()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' and new.user_id is distinct from old.user_id then
    raise exception 'whose answer this is, is fixed' using errcode = '23514';
  end if;
  -- The server's clock: a phone's may be wrong, and this is a record of when.
  new.answered_at := now();
  return new;
end;
$$;
revoke all on function public.guard_coach_consent() from public, anon, authenticated;

create trigger coach_consent_guard
  before insert or update on public.coach_consent
  for each row execute function public.guard_coach_consent();

alter table public.coach_consent enable row level security;
create policy coach_consent_select on public.coach_consent
  for select to authenticated using (user_id = (select auth.uid()));
create policy coach_consent_insert on public.coach_consent
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy coach_consent_update on public.coach_consent
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
-- No delete: taking a yes back is a no, not a missing row, which an older
-- account's exception above would read as still allowed.

revoke all on public.coach_consent from anon, authenticated;
grant select, insert, update on public.coach_consent to authenticated;
grant select, insert, update, delete on public.coach_consent to service_role;

insert into sync.never_sync (tbl, reason) values
  ('coach_consent', 'read online beside the coach, which only works online');

-- The person's own answer is theirs to export. The rest of the body is the live
-- one, from 20261209270000.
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
    (53, 'activity_routes',      array['activity_id'],             null,               (select count(*) from activity_routes)),
    -- ST-172: the answer to what the in-app coach sends
    (54, 'coach_consent',        array['user_id'],                 null,               (select count(*) from coach_consent))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;
