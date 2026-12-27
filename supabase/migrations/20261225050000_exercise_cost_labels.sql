-- What an exercise costs this athlete, in words (ST-52 P3). Spec:
-- docs/superpowers/specs/2026-12-09-block-review-and-proposals.md 3.5.
--
-- local, systemic and eccentric, each low, moderate or high, per athlete and
-- exercise. CONTEXT, NEVER A NUMBER: nothing maps a label to a load, a recovery
-- time, a score or a sort order, and validate-db holds the list of functions and
-- views that may name this table. Never on `exercises`, which is shared.
--
-- The proposal pattern: a coach row lands unconfirmed and no read shows it until
-- the athlete confirms it in their own session. Content is fixed, a revision
-- supersedes, nothing is deleted.

create table public.exercise_cost_labels (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users (id) on delete cascade,
  exercise_id        text not null references public.exercises (id),
  -- Null: not said. Never read as low.
  local_cost         text constraint exercise_cost_labels_local check (local_cost in ('low', 'moderate', 'high')),
  systemic_cost      text constraint exercise_cost_labels_systemic check (systemic_cost in ('low', 'moderate', 'high')),
  eccentric_cost     text constraint exercise_cost_labels_eccentric check (eccentric_cost in ('low', 'moderate', 'high')),
  note               text constraint exercise_cost_labels_note_len check (note is null or char_length(btrim(note)) between 1 and 300),
  state_doc_sha256   text,
  state_version      int,
  prompt_version     text,
  model_id           text,
  proposed_by        text not null constraint exercise_cost_labels_proposed_by check (proposed_by in ('athlete', 'coach')),
  created_at         timestamptz not null default now(),
  confirmed_at       timestamptz,
  dismissed_at       timestamptz,
  superseded_at      timestamptz,
  constraint exercise_cost_labels_says_something check (num_nonnulls(local_cost, systemic_cost, eccentric_cost) > 0),
  constraint exercise_cost_labels_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null),
  constraint exercise_cost_labels_superseded_confirmed check (superseded_at is null or confirmed_at is not null),
  constraint exercise_cost_labels_athlete_confirmed check (proposed_by <> 'athlete' or confirmed_at is not null),
  constraint exercise_cost_labels_athlete_provenance check (
    proposed_by <> 'athlete' or num_nonnulls(state_doc_sha256, state_version, prompt_version, model_id) = 0),
  constraint exercise_cost_labels_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  constraint exercise_cost_labels_prompt_version check (prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  constraint exercise_cost_labels_model_id check (model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$')
);
create index exercise_cost_labels_user on public.exercise_cost_labels (user_id, exercise_id);
create index exercise_cost_labels_exercise on public.exercise_cost_labels (exercise_id);
create unique index exercise_cost_labels_live on public.exercise_cost_labels (user_id, exercise_id)
  where confirmed_at is not null and superseded_at is null;
create unique index exercise_cost_labels_waiting on public.exercise_cost_labels (user_id, exercise_id)
  where confirmed_at is null and dismissed_at is null;
comment on table public.exercise_cost_labels is
  'ST-52: how costly an exercise is for this athlete, in words. Context for a conversation, never turned into a number. '
  'A coach row is a proposal until the athlete confirms it; read through v_exercise_cost_labels.';

create function public.guard_exercise_cost_label()
returns trigger language plpgsql set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if not public.exercise_visible_to(new.exercise_id, new.user_id) then
      raise exception 'no such exercise' using errcode = '23503';
    end if;
    if new.dismissed_at is not null or new.superseded_at is not null then
      raise exception 'a cost label is written live or waiting' using errcode = '23514';
    end if;
    new.created_at := now();
    if new.confirmed_at is null then
      return new;
    end if;
    if new.proposed_by <> 'athlete' or auth.uid() is null or auth.uid() <> new.user_id then
      raise exception 'only the athlete records a confirmed cost label' using errcode = '42501';
    end if;
  else
    if to_jsonb(new) - 'confirmed_at' - 'dismissed_at' - 'superseded_at'
       is distinct from to_jsonb(old) - 'confirmed_at' - 'dismissed_at' - 'superseded_at' then
      raise exception 'a cost label is fixed as written; write a new one' using errcode = '23514';
    end if;
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete decides a cost label' using errcode = '42501';
    end if;
    if old.dismissed_at is not null or old.superseded_at is not null
       or (old.confirmed_at is not null and (new.confirmed_at is distinct from old.confirmed_at or new.dismissed_at is not null)) then
      raise exception 'that cost label was already decided' using errcode = '23514';
    end if;
    if old.confirmed_at is not null then
      new.superseded_at := case when new.superseded_at is not null then now() end;
      return new;
    end if;
    if new.dismissed_at is not null and new.confirmed_at is null then
      new.dismissed_at := now();
      return new;
    end if;
    if new.confirmed_at is null or new.dismissed_at is not null or new.superseded_at is not null then
      raise exception 'a waiting cost label is confirmed or dismissed' using errcode = '23514';
    end if;
  end if;
  -- Going live: it replaces the live one. Locked, so two devices cannot both.
  perform pg_advisory_xact_lock(hashtextextended('exercise_cost_labels:' || new.user_id::text, 0));
  new.confirmed_at := now();
  update exercise_cost_labels o set superseded_at = now()
   where o.user_id = new.user_id and o.exercise_id = new.exercise_id and o.id <> new.id
     and o.confirmed_at is not null and o.superseded_at is null;
  return new;
end
$$;
revoke all on function public.guard_exercise_cost_label() from public, anon, authenticated;
create trigger exercise_cost_labels_guard before insert or update on public.exercise_cost_labels
  for each row execute function public.guard_exercise_cost_label();

-- Clients read; they write through the mutations below, which run as app_mutator.
alter table public.exercise_cost_labels enable row level security;
create policy exercise_cost_labels_select on public.exercise_cost_labels
  for select to authenticated using (user_id = (select auth.uid()));
create policy exercise_cost_labels_insert on public.exercise_cost_labels
  for insert to app_mutator with check (user_id = (select auth.uid())
    and exists (select 1 from public.exercises e where e.id = exercise_cost_labels.exercise_id));
create policy exercise_cost_labels_update on public.exercise_cost_labels
  for update to app_mutator using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid())
    and exists (select 1 from public.exercises e where e.id = exercise_cost_labels.exercise_id));
revoke all on public.exercise_cost_labels from anon, authenticated, service_role;
grant select on public.exercise_cost_labels to authenticated;
grant select, insert on public.exercise_cost_labels to service_role;

-- The labels in force. The service role bypasses RLS, so the view asks whether
-- the exercise may be named.
create view public.v_exercise_cost_labels with (security_invoker = true) as
select l.id as label_id, l.user_id, l.exercise_id, e.name as exercise_name, l.local_cost, l.systemic_cost, l.eccentric_cost, l.note,
       l.proposed_by, l.confirmed_at
  from public.exercise_cost_labels l
  join public.exercises e on e.id = l.exercise_id
 where l.confirmed_at is not null and l.superseded_at is null
   and public.exercise_visible_to(l.exercise_id, l.user_id);
revoke all on public.v_exercise_cost_labels from public, anon, authenticated, service_role;
grant select on public.v_exercise_cost_labels to authenticated, service_role;

-- THE CAP: at most ten waiting. The live body (20261225040000) plus one branch. --------
CREATE OR REPLACE FUNCTION public.cap_open_proposals()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_cap  int;
  v_open int;
  v_live uuid;
  v_what text;
begin
  -- ST-52: a review is read, never confirmed, so it has no confirmed_at.
  if tg_table_name = 'block_reviews' then
    if new.read_at is not null or new.dismissed_at is not null then
      return new;
    end if;
  elsif new.confirmed_at is not null or new.dismissed_at is not null then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    hashtextextended('open_proposals:' || tg_table_name || ':' || new.user_id::text, 0));

  if tg_table_name = 'season_proposals' then
    v_cap := 5;
    v_what := 'season drafts';
    select id into v_live from training_plans
     where user_id = new.user_id and superseded_at is null;
    select count(*) into v_open from season_proposals
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null
       and live_plan_id is not distinct from v_live;
  elsif tg_table_name = 'symptom_episodes' then
    v_cap := 10;
    v_what := 'injury proposals';
    select count(*) into v_open from symptom_episodes
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'disruptions' then
    v_cap := 10;
    v_what := 'disruption proposals';
    select count(*) into v_open from disruptions
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'zone_sets' then
    v_cap := 8;
    v_what := 'zone set proposals';
    select count(*) into v_open from zone_sets
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'adaptation_proposals' then
    if exists (
         select 1 from adaptation_proposals a
          where a.user_id = new.user_id and a.kind = new.kind and a.modality = new.modality
            and coalesce(a.exercise_id, '') = coalesce(new.exercise_id, '')
            and a.starts_on = new.starts_on and a.ends_on = new.ends_on
            and a.confirmed_at is null and a.dismissed_at is null) then
      return new; -- uq_adaptation_proposals_pending refuses it (23505)
    end if;
    v_cap := 8;
    v_what := 'adaptation proposals';
    select count(*) into v_open from adaptation_proposals
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'phase_transitions' then
    v_cap := 6;
    v_what := 'phase change proposals';
    select count(*) into v_open
      from phase_transitions pt
      join training_plans tp on tp.id = pt.plan_id and tp.user_id = pt.user_id
     where pt.user_id = new.user_id and pt.confirmed_at is null and pt.dismissed_at is null
       and tp.superseded_at is null;
  elsif tg_table_name = 'activity_annotations' then
    v_cap := 10;
    v_what := 'annotation proposals';
    select count(*) into v_open from activity_annotations
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'race_debriefs' then
    v_cap := 5;
    v_what := 'race debrief proposals';
    select count(*) into v_open
      from race_debriefs d
      join events e on e.id = d.event_id and e.user_id = d.user_id
     where d.user_id = new.user_id and d.confirmed_at is null and d.dismissed_at is null
       and e.discarded_at is null;
  elsif tg_table_name = 'block_reviews' then
    v_cap := 2;
    v_what := 'block reviews';
    select count(*) into v_open from block_reviews
     where user_id = new.user_id and read_at is null and dismissed_at is null;
  elsif tg_table_name = 'exercise_cost_labels' then
    v_cap := 10;
    v_what := 'cost label proposals';
    select count(*) into v_open from exercise_cost_labels
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  else
    raise exception 'cap_open_proposals() is not defined for %', tg_table_name
      using errcode = '0A000';
  end if;

  if v_open >= v_cap then
    raise exception 'the athlete already has % % waiting, the most allowed at once', v_open, v_what
      using errcode = '54000',
            hint = 'Nothing was written. Ask them to confirm or dismiss the waiting ones in the app, then propose again.';
  end if;
  return new;
end;
$function$;
revoke all on function public.cap_open_proposals() from public, anon, authenticated;
create trigger exercise_cost_labels_open_cap before insert on public.exercise_cost_labels
  for each row execute function public.cap_open_proposals();

-- MUTATIONS ------------------------------------------------------------------------------
grant create on schema mutations to app_mutator;
grant select, insert, update on public.exercise_cost_labels to app_mutator;

-- args: {id, exercise_id, local?, systemic?, eccentric?, note?}. The athlete's own label; it replaces the live one.
create function mutations.set_cost_label_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_ex text;
  v_k text;
begin
  perform mutations.check_keys(p_args, array['id', 'exercise_id'], array['local', 'systemic', 'eccentric', 'note']);
  v_id := mutations.arg_uuid(p_args, 'id');
  v_ex := mutations.arg_text(p_args, 'exercise_id', 200);
  foreach v_k in array array['local', 'systemic', 'eccentric'] loop
    if coalesce(p_args ->> v_k, 'low') not in ('low', 'moderate', 'high') then
      raise exception using errcode = 'MRREJ', message = 'invalid_args', detail = v_k || ' is low, moderate or high.';
    end if;
  end loop;
  if num_nonnulls(p_args ->> 'local', p_args ->> 'systemic', p_args ->> 'eccentric') = 0 then
    raise exception using errcode = 'MRREJ', message = 'invalid_args', detail = 'Say at least one of local, systemic and eccentric.';
  end if;
  if not exists (select 1 from public.exercises e where e.id = v_ex) then
    raise exception using errcode = 'MRREJ', message = 'exercise_not_found',
      detail = 'The exercise does not exist or is not visible to you.';
  end if;
  if exists (select 1 from public.exercise_cost_labels l where l.id = v_id) then
    return jsonb_build_object('id', v_id, 'created', false);
  end if;
  insert into public.exercise_cost_labels (id, user_id, exercise_id, local_cost, systemic_cost, eccentric_cost, note, proposed_by, confirmed_at)
  values (v_id, auth.uid(), v_ex, p_args ->> 'local', p_args ->> 'systemic', p_args ->> 'eccentric',
          case when p_args ->> 'note' is not null then nullif(btrim(mutations.arg_text(p_args, 'note', 300)), '') end, 'athlete', now());
  return jsonb_build_object('id', v_id, 'created', true);
end
$$;

-- args: {id}. Saying the same thing twice is accepted; changing an answer is not.
create function mutations.decide_cost_label(p_args jsonb, p_to text)
returns jsonb language plpgsql set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_row public.exercise_cost_labels%rowtype;
  v_now text;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  select * into v_row from public.exercise_cost_labels l where l.id = v_id and l.user_id = auth.uid() for update;
  if not found then
    perform mutations.parent_missing('cost label');
  end if;
  v_now := case when v_row.superseded_at is not null then 'removed' when v_row.confirmed_at is not null then 'confirmed'
                when v_row.dismissed_at is not null then 'dismissed' else 'waiting' end;
  if v_now = p_to then
    return jsonb_build_object('id', v_id, 'state', p_to);
  end if;
  if v_now = 'waiting' and p_to = 'confirmed' then
    update public.exercise_cost_labels l set confirmed_at = now() where l.id = v_id;
  elsif v_now = 'waiting' and p_to = 'dismissed' then
    update public.exercise_cost_labels l set dismissed_at = now() where l.id = v_id;
  elsif v_now = 'confirmed' and p_to = 'removed' then
    update public.exercise_cost_labels l set superseded_at = now() where l.id = v_id;
  else
    raise exception using errcode = 'MRREJ', message = 'proposal_already_decided', detail = 'That label is ' || v_now || '.';
  end if;
  return jsonb_build_object('id', v_id, 'state', p_to);
end
$$;
create function mutations.confirm_cost_label_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_cost_label(p_args, 'confirmed') $$;
create function mutations.dismiss_cost_label_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_cost_label(p_args, 'dismissed') $$;
create function mutations.remove_cost_label_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_cost_label(p_args, 'removed') $$;

do $$
declare
  f text;
begin
  foreach f in array array['mutations.set_cost_label_v1(uuid, jsonb)', 'mutations.decide_cost_label(jsonb, text)',
      'mutations.confirm_cost_label_v1(uuid, jsonb)', 'mutations.dismiss_cost_label_v1(uuid, jsonb)',
      'mutations.remove_cost_label_v1(uuid, jsonb)'] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;
insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('set_cost_label', 1, 1, 'queued'), ('confirm_cost_label', 1, 1, 'queued'),
  ('dismiss_cost_label', 1, 1, 'queued'), ('remove_cost_label', 1, 1, 'queued');
revoke create on schema mutations from app_mutator;

-- SYNC AND EXPORT ------------------------------------------------------------------------
select sync.register('exercise_cost_labels', 'my_prefs', 'owner', '{id}');
select sync.stream_changed('my_prefs', false, 'ST-52: exercise_cost_labels joins the stream; it is new, so nothing is missing from a device');

-- The live body (20261225040000) plus exercise_cost_labels.
CREATE OR REPLACE FUNCTION public.export_catalogue()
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
    (56, 'exercise_cost_labels', array['id'],                      null,               (select count(*) from exercise_cost_labels))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
