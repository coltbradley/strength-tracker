-- Block reviews (ST-52 P2). Spec:
-- docs/superpowers/specs/2026-12-09-block-review-and-proposals.md 3.3, 3.4, 3.7,
-- and its corrections in section 10.
--
-- A review is a frozen document: the evidence block_review_evidence computed
-- when it was filed, and the coach's explanation of it. It applies nothing.
-- What it suggests was filed first through the paths that already confirm, and
-- the review only names those proposals.
--
-- THE SERVER BUILDS THE EVIDENCE. file_block_review is the one writer: it
-- computes the document itself, and refuses unless it is the one the coach read
-- (by hash), so the text cannot describe numbers the review does not hold.

-- 1. WHAT A REVIEW MAY CITE --------------------------------------------------------
create function public.block_review_evidence_ids(p_evidence jsonb)
returns text[] language sql immutable set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct x.id order by x.id), array[]::text[])
    from (select k as id from unnest(array['plan', 'rpe', 'notes', 'running', 'feel', 'adaptations', 'gates']) k
           where p_evidence ? k
          union all
          select 'strength.' || (l.value ->> 'exercise_id') from jsonb_path_query(p_evidence, '$.strength.lifts[*]') l(value)
          union all
          select 'strength.' || k from unnest(array['hard_sets_per_week', 'fatigue_flags']) k where p_evidence -> 'strength' ? k
          union all
          select 'missing.' || (m.value ->> 'what') from jsonb_path_query(p_evidence, '$.missing[*]') m(value)) x
   where x.id is not null
$$;
comment on function public.block_review_evidence_ids(jsonb) is
  'ST-52: the ids a review may cite: each section, strength.<exercise_id>, and missing.<what>.';

create function public.block_review_cites(p_evidence jsonb, p_cited text[])
returns boolean language sql immutable set search_path = public, pg_temp
as $$
  select coalesce(cardinality(p_cited) between 1 and 20 and array_position(p_cited, null) is null
                  and p_cited <@ public.block_review_evidence_ids(p_evidence), false)
$$;

create function public.block_review_refs_valid(p_refs jsonb)
returns boolean language sql immutable set search_path = public, pg_temp
as $$
  select coalesce(jsonb_typeof(p_refs) = 'array', false)
     and case when jsonb_typeof(p_refs) = 'array' then jsonb_array_length(p_refs) <= 10
       and not exists (
         select 1 from jsonb_array_elements(p_refs) r
          where jsonb_typeof(r.value) is distinct from 'object'
             or r.value - 'kind' - 'id' <> '{}'::jsonb
             or coalesce(r.value ->> 'kind' not in ('phase_change', 'season', 'adjustment', 'program'), true)
             or coalesce((r.value ->> 'id') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', true)) else false end
$$;

-- 2. THE TABLE ----------------------------------------------------------------------
create table public.block_reviews (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users (id) on delete cascade,
  -- Null for a custom window.
  phase_id           uuid,
  window_from        date not null,
  window_to          date not null,
  evidence           jsonb not null,
  missing            jsonb not null,
  explanation        text not null constraint block_reviews_explanation_len
                       check (char_length(btrim(explanation)) between 1 and 2000),
  cited_evidence_ids text[] not null,
  proposal_refs      jsonb not null default '[]'::jsonb
                       constraint block_reviews_refs check (public.block_review_refs_valid(proposal_refs)),
  state_doc_sha256   text,
  state_version      int,
  prompt_version     text,
  model_id           text,
  proposed_by        text not null default 'coach' constraint block_reviews_proposed_by check (proposed_by = 'coach'),
  created_at         timestamptz not null default now(),
  read_at            timestamptz,
  dismissed_at       timestamptz,
  constraint block_reviews_phase_owner foreign key (phase_id, user_id) references public.plan_phases (id, user_id) on delete cascade,
  constraint block_reviews_window check (window_to >= window_from),
  constraint block_reviews_evidence_shape check (coalesce(
    jsonb_typeof(evidence) = 'object' and jsonb_typeof(evidence -> 'evidence_version') = 'number'
    and evidence -> 'missing' = missing and jsonb_typeof(missing) = 'array'
    and evidence #>> '{window,from}' = window_from::text and evidence #>> '{window,to}' = window_to::text
    and pg_column_size(evidence) <= 131072, false)),
  constraint block_reviews_cites check (public.block_review_cites(evidence, cited_evidence_ids)),
  constraint block_reviews_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  constraint block_reviews_prompt_version check (prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  constraint block_reviews_model_id check (model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$')
);
create index block_reviews_user_created on public.block_reviews (user_id, created_at desc);
create index block_reviews_phase on public.block_reviews (phase_id, user_id) where phase_id is not null;
comment on table public.block_reviews is
  'ST-52: a block review as filed: the server''s evidence, frozen, and the coach''s explanation of it. Never a current '
  'metric, and it applies nothing. Written only by file_block_review; the athlete may only mark it read or dismiss it.';
comment on column public.block_reviews.proposal_refs is
  '[{kind, id}] of the proposals filed with it, each waiting for the athlete when the review was filed. Their live state is in their own tables.';
comment on column public.block_reviews.state_doc_sha256 is
  'The training state''s fingerprint when it was filed (TP-9), with state_version. Null: not known.';

create function public.guard_block_review()
returns trigger language plpgsql set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if new.read_at is not null or new.dismissed_at is not null then
      raise exception 'a review lands unread' using errcode = '23514';
    end if;
    new.created_at := now();
    return new;
  end if;
  if to_jsonb(new) - 'read_at' - 'dismissed_at' is distinct from to_jsonb(old) - 'read_at' - 'dismissed_at' then
    raise exception 'a block review is fixed as written; file a new one' using errcode = '23514';
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete reads or dismisses a block review' using errcode = '42501';
  end if;
  -- Each stamp is set once, at the server's time.
  new.read_at := case when old.read_at is not null then old.read_at when new.read_at is not null then now() end;
  new.dismissed_at := case when old.dismissed_at is not null then old.dismissed_at when new.dismissed_at is not null then now() end;
  return new;
end
$$;
revoke all on function public.guard_block_review() from public, anon, authenticated;
create trigger block_reviews_guard before insert or update on public.block_reviews
  for each row execute function public.guard_block_review();

alter table public.block_reviews enable row level security;
create policy block_reviews_select on public.block_reviews
  for select to authenticated using (user_id = (select auth.uid()));
-- For the mutations below, which run as app_mutator. A client session holds no
-- update privilege. No insert and no delete policy.
create policy block_reviews_update on public.block_reviews
  for update to app_mutator using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke all on public.block_reviews from anon, authenticated, service_role;
grant select on public.block_reviews to authenticated;
grant select, insert on public.block_reviews to service_role;

-- 3. THE CAP: at most two unread. The live body (20261208161000) plus one branch. ----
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
-- After block_reviews_guard by name, so the guard's refusals come first.
create trigger block_reviews_open_cap before insert on public.block_reviews
  for each row execute function public.cap_open_proposals();

-- 4. READING AND FILING -----------------------------------------------------------
-- What the coach reads before it writes: the document, the ids it may cite and
-- its hash.
create function public.block_review_draft(p_user uuid, p_phase_id uuid default null, p_from date default null, p_to date default null)
returns jsonb language sql stable set search_path = public, pg_temp
as $$
  select jsonb_build_object('evidence', e.doc, 'evidence_ids', to_jsonb(public.block_review_evidence_ids(e.doc)),
                            'evidence_sha256', encode(sha256(convert_to(e.doc::text, 'UTF8')), 'hex'))
    from (select public.block_review_evidence(p_user, p_phase_id, p_from, p_to) as doc) e
$$;
comment on function public.block_review_draft(uuid, uuid, date, date) is
  'ST-52: block_review_evidence, the ids a review of it may cite, and the hash file_block_review requires.';

create function public.file_block_review(
  p_user uuid, p_phase_id uuid, p_from date, p_to date, p_evidence_sha256 text, p_explanation text, p_cited text[],
  p_proposal_refs jsonb, p_state_doc_sha256 text, p_state_version int, p_prompt_version text, p_model_id text)
returns jsonb language plpgsql set search_path = public, pg_temp
as $$
declare
  v_draft jsonb;
  v_doc jsonb;
  v_refs jsonb := coalesce(p_proposal_refs, '[]'::jsonb);
  v_bad text;
  v_id uuid;
begin
  -- The cap takes the same lock; taken first, one retry cannot race another.
  perform pg_advisory_xact_lock(hashtextextended('open_proposals:block_reviews:' || p_user::text, 0));
  v_draft := public.block_review_draft(p_user, p_phase_id, p_from, p_to);
  v_doc := v_draft -> 'evidence';

  -- The same review sent again is the same review, even if the log has moved on.
  select r.id into v_id from block_reviews r
   where r.user_id = p_user and r.phase_id is not distinct from p_phase_id and r.explanation = p_explanation
     and r.window_from = (v_doc #>> '{window,from}')::date and r.read_at is null and r.dismissed_at is null
     and encode(sha256(convert_to(r.evidence::text, 'UTF8')), 'hex') = p_evidence_sha256
   order by r.created_at limit 1;
  if v_id is not null then
    return jsonb_build_object('review_id', v_id, 'already_filed', true);
  end if;

  if p_evidence_sha256 is distinct from v_draft ->> 'evidence_sha256' then
    raise exception 'the evidence changed since it was read' using errcode = '55000',
      hint = 'Nothing was written. Read the evidence again, check the explanation against it, then file it.';
  end if;
  if not public.block_review_cites(v_doc, p_cited) then
    raise exception 'a review cites 1 to 20 ids from its evidence' using errcode = '22023',
      hint = 'Citable: ' || array_to_string(public.block_review_evidence_ids(v_doc), ', ');
  end if;
  if not public.block_review_refs_valid(v_refs) then
    raise exception 'proposals are at most 10 {kind, id}, kind one of phase_change, season, adjustment, program' using errcode = '22023';
  end if;
  -- Each is this athlete's and still waiting: a review never points at something
  -- already decided as if it were a suggestion.
  select string_agg((r.value ->> 'kind') || ' ' || (r.value ->> 'id'), ', ') into v_bad
    from jsonb_array_elements(v_refs) r
   where not case r.value ->> 'kind'
     when 'phase_change' then exists (select 1 from phase_transitions x where x.id = (r.value ->> 'id')::uuid and x.user_id = p_user
                                       and x.proposed_by = 'coach' and x.confirmed_at is null and x.dismissed_at is null)
     when 'season' then exists (select 1 from season_proposals x where x.id = (r.value ->> 'id')::uuid and x.user_id = p_user
                                 and x.confirmed_at is null and x.dismissed_at is null)
     when 'adjustment' then exists (select 1 from adaptation_proposals x where x.id = (r.value ->> 'id')::uuid and x.user_id = p_user
                                     and x.proposed_by = 'coach' and x.confirmed_at is null and x.dismissed_at is null)
     else exists (select 1 from programs x where x.id = (r.value ->> 'id')::uuid and x.user_id = p_user
                   and x.confirmed_at is null and x.discarded_at is null) end;
  if v_bad is not null then
    raise exception 'not a proposal of this athlete''s that is still waiting: %', v_bad using errcode = '22023';
  end if;

  insert into block_reviews (user_id, phase_id, window_from, window_to, evidence, missing, explanation, cited_evidence_ids,
                             proposal_refs, state_doc_sha256, state_version, prompt_version, model_id)
  values (p_user, p_phase_id, (v_doc #>> '{window,from}')::date, (v_doc #>> '{window,to}')::date, v_doc, v_doc -> 'missing',
          p_explanation, p_cited, v_refs, p_state_doc_sha256, p_state_version, p_prompt_version, p_model_id)
  returning id into v_id;
  return jsonb_build_object('review_id', v_id, 'already_filed', false);
end
$$;
comment on function public.file_block_review(uuid, uuid, date, date, text, text, text[], jsonb, text, int, text, text) is
  'ST-52: files a block review: computes the evidence, refuses when it is not the document the caller read (55000), and '
  'freezes it. Service role only. Changes no plan, goal, phase or proposal.';

do $$
declare
  f text;
begin
  foreach f in array array['block_review_evidence_ids(jsonb)', 'block_review_cites(jsonb, text[])', 'block_review_refs_valid(jsonb)',
      'block_review_draft(uuid, uuid, date, date)',
      'file_block_review(uuid, uuid, date, date, text, text, text[], jsonb, text, int, text, text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end
$$;

-- 5. THE ATHLETE'S TWO STAMPS -------------------------------------------------------
grant create on schema mutations to app_mutator;
grant select, update on public.block_reviews to app_mutator; -- the guard pins everything but the two stamps
-- An update evaluates the table's CHECKs as the role that runs it.
grant execute on function public.block_review_evidence_ids(jsonb), public.block_review_cites(jsonb, text[]),
  public.block_review_refs_valid(jsonb) to app_mutator;

-- args: {id}. Sending it twice changes nothing.
create function mutations.stamp_block_review(p_args jsonb, p_dismiss boolean)
returns jsonb language plpgsql set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  if p_dismiss then
    update public.block_reviews r set dismissed_at = coalesce(r.dismissed_at, now()) where r.id = v_id and r.user_id = auth.uid();
  else
    update public.block_reviews r set read_at = coalesce(r.read_at, now()) where r.id = v_id and r.user_id = auth.uid();
  end if;
  if not found then
    perform mutations.parent_missing('block review');
  end if;
  return jsonb_build_object('id', v_id);
end
$$;
create function mutations.read_block_review_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.stamp_block_review(p_args, false) $$;
create function mutations.dismiss_block_review_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.stamp_block_review(p_args, true) $$;

do $$
declare
  f text;
begin
  foreach f in array array['mutations.stamp_block_review(jsonb, boolean)', 'mutations.read_block_review_v1(uuid, jsonb)',
                           'mutations.dismiss_block_review_v1(uuid, jsonb)'] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;
insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('read_block_review', 1, 1, 'queued'), ('dismiss_block_review', 1, 1, 'queued');
revoke create on schema mutations from app_mutator;

-- 6. SYNC AND EXPORT ------------------------------------------------------------------
select sync.register('block_reviews', 'my_plan', 'owner', '{id}');
select sync.stream_changed('my_plan', false, 'ST-52: block_reviews joins the stream; it is new, so nothing is missing from a device');

-- The live body (20261224000000) plus block_reviews.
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
    (55, 'block_reviews',        array['id'],                      null,               (select count(*) from block_reviews))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
