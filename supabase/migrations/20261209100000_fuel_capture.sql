-- Fuel capture, the server half (ST-129, TP-10). Branch: feat/tp10-fuel-capture.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 1 (D3), 3.6, 6.1 and 8. Decision: docs/decisions.md 2026-12-09
-- "Fuel capture, server side (TP-10, ST-129)". The post-run prompt itself is
-- native UI (ST-101's run detail); this is what it reads and writes.
--
-- STORED (new):
--   fuel_presets        the athlete's tap targets ("Gel", 25 g): a label of
--                       at most 40 characters on one line and 1 to 200 g of
--                       carbohydrate. Owner select, insert and update, only
--                       from the athlete's own session; no delete policy. A
--                       row is fixed once written: an edit is a retire plus a
--                       new preset, and retired stays retired, so two devices
--                       can never disagree about a preset. Synced (my_endurance):
--                       the SECOND exception to "settings are device-local",
--                       after ExercisePref (AGENTS.md; docs/rules/offline.md).
--
-- CHANGED:
--   activity_annotations.gi_symptoms  0 none, 1 mild, 2 moderate, 3 severe;
--                       NULL is not reported. ST-111's rules: it joins the
--                       "says something" CHECK, and the guard keeps it fixed
--                       once written, like every other field.
--   v_activity_annotations, v_activity_annotation_proposals  gain gi_symptoms
--                       (appended; pg_get_viewdef of the replayed chain).
--   report_prompts      kind gains 'fuel', and a fuel prompt names its run
--                       (activity_id, the athlete's own, by a composite key).
--                       A skip is recorded so the prompt never repeats. It is
--                       not an event-driven ask: v_event_ask_today and its
--                       one-a-day cap are unchanged and never see it.
--
-- DERIVED (nothing stored):
--   v_fuel_history      one row per run the prompt is for: a counted run of
--                       more than 90 minutes, or a race. Its live annotation's
--                       carbs_g, carbs_g_per_h (ST-111's, read from
--                       v_activity_annotations, never recomputed) and
--                       gi_symptoms; whether the prompt is due; and the run's
--                       model eligibility for a coach read. This view is what
--                       decides that a run qualifies.
--
-- RULES KEPT:
--   * A blank is "not reported", never zero: carbs_g and gi_symptoms are NULL
--     until the athlete says something, and so is g/h. A reported 0 g is a
--     real answer (they took nothing) and reads 0 g/h.
--   * g/h is a view column only (v_activity_annotations.carbs_g_per_h); no
--     table stores a rate. No mean here, so no count: TP-11's gut-training
--     median and under-fuelling observation will carry theirs.
--   * Annotations stay the athlete's own table, never columns on activities;
--     every read of runs goes through v_live_activities.
--   * Security invoker, nothing SECURITY DEFINER, no delete policy.

-- 1. FUEL PRESETS -------------------------------------------------------------------
create table fuel_presets (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  label       text not null
    constraint fuel_presets_label_shape check (
      char_length(label) <= 40 and btrim(label) <> '' and label !~ '[[:cntrl:]]'),
  carbs_g     int not null
    constraint fuel_presets_carbs check (carbs_g between 1 and 200),
  created_at  timestamptz not null default now(),
  retired_at  timestamptz
);

comment on table fuel_presets is
  'The athlete''s fuel presets (TP-10): a label (<= 40 chars, one line) and grams of '
  'carbohydrate (1-200), tapped to build a run''s carbs_g total. Owner-written from the '
  'athlete''s own session; fixed once written (an edit is retire + new); retired, never '
  'deleted. Synced (my_endurance): the second exception to device-local settings.';

-- Leading user_id covers the auth.users foreign key (advisor lint).
create index idx_fuel_presets_user on fuel_presets (user_id, created_at);

-- The athlete's own session writes a preset, as with screening answers: the
-- service role (the MCP server, the coach) has no reason to, and a label it
-- wrote from injected text would sit on the athlete's prompt.
create or replace function guard_fuel_preset()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or auth.uid() <> new.user_id then
    raise exception 'only the athlete writes their own fuel presets'
      using errcode = '42501', hint = 'Presets are made in the app; no service caller writes them.';
  end if;

  if tg_op = 'INSERT' then
    if new.retired_at is not null then
      raise exception 'a preset is written live; retire it afterwards' using errcode = '23514';
    end if;
    new.created_at := now();
    return new;
  end if;

  -- UPDATE. What a preset says is fixed: an annotation stores the total that
  -- was built from it, never a reference, so editing one would change nothing
  -- already logged, and a device holding the old row would show it wrongly.
  if (new.id, new.user_id, new.label, new.carbs_g) is distinct from
     (old.id, old.user_id, old.label, old.carbs_g) then
    raise exception 'a fuel preset is fixed once written; retire it and add a new one'
      using errcode = '23514';
  end if;
  new.created_at := old.created_at;
  -- Retired stays retired, at the first instant: a stale copy replayed from
  -- another device (retired_at null) or a second retire is a no-op, never an
  -- error a queue would hold forever.
  if old.retired_at is not null then
    new.retired_at := old.retired_at;
  elsif new.retired_at is not null then
    new.retired_at := now();
  end if;
  return new;
end;
$$;

revoke all on function guard_fuel_preset() from public, anon, authenticated;

create trigger fuel_presets_guard
  before insert or update on fuel_presets
  for each row execute function guard_fuel_preset();

alter table fuel_presets enable row level security;
create policy fuel_presets_select on fuel_presets
  for select to authenticated using (user_id = (select auth.uid()));
create policy fuel_presets_insert on fuel_presets
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy fuel_presets_update on fuel_presets
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 2. GUT SYMPTOMS ON THE ANNOTATION ---------------------------------------------------
alter table activity_annotations
  add column gi_symptoms smallint
    constraint activity_annotations_gi_symptoms check (gi_symptoms between 0 and 3);

comment on column activity_annotations.gi_symptoms is
  'Gut symptoms during the activity, one optional tap: 0 none, 1 mild, 2 moderate, '
  '3 severe. NULL is not reported, never none (TP-10).';

-- The 20261207100100 CHECK with gi_symptoms added: a gut tap alone says something.
alter table activity_annotations drop constraint activity_annotations_says_something;
alter table activity_annotations add constraint activity_annotations_says_something check (
  carbs_g is not null or sodium_mg is not null or fluid_ml is not null
  or gear_id is not null or hr_source is not null or note is not null or gi_symptoms is not null);

-- guard_activity_annotation() from pg_get_functiondef of the replayed chain
-- (20261207100100, not replaced since). One change: gi_symptoms joins the
-- tuple that is fixed once written.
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
      new.gear_id, new.hr_source, new.note, new.proposed_by, new.created_at, new.gi_symptoms)
     is distinct from
     (old.id, old.user_id, old.activity_id, old.carbs_g, old.sodium_mg, old.fluid_ml,
      old.gear_id, old.hr_source, old.note, old.proposed_by, old.created_at, old.gi_symptoms) then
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

-- Both reads from pg_get_viewdef of the replayed chain (20261207100100, not
-- replaced since), with gi_symptoms appended.
create or replace view v_activity_annotations with (security_invoker = true) as
 SELECT DISTINCT ON (c.id) n.id AS annotation_id,
    c.id AS activity_id,
    n.user_id,
    c.started_at,
    c.sport,
    n.carbs_g,
    n.sodium_mg,
    n.fluid_ml,
    round(n.carbs_g::numeric / NULLIF(COALESCE(c.moving_s, c.elapsed_s)::numeric / 3600.0, 0::numeric), 1) AS carbs_g_per_h,
    round(n.sodium_mg::numeric / NULLIF(COALESCE(c.moving_s, c.elapsed_s)::numeric / 3600.0, 0::numeric), 0) AS sodium_mg_per_h,
    round(n.fluid_ml::numeric / NULLIF(COALESCE(c.moving_s, c.elapsed_s)::numeric / 3600.0, 0::numeric), 0) AS fluid_ml_per_h,
    n.gear_id,
    g.name AS gear_name,
    n.hr_source,
    n.note,
    n.proposed_by,
    n.confirmed_at,
    n.gi_symptoms
   FROM activity_annotations n
     JOIN activities a ON a.id = n.activity_id AND a.user_id = n.user_id
     JOIN v_live_activities c ON c.id = COALESCE(a.duplicate_of, a.id) AND c.user_id = n.user_id
     LEFT JOIN gear g ON g.id = n.gear_id AND g.user_id = n.user_id
  WHERE n.confirmed_at IS NOT NULL AND n.superseded_at IS NULL
  ORDER BY c.id, n.confirmed_at DESC;

comment on view v_activity_annotations is
  'The live confirmed annotation per counted activity (canonical row), with fuelling '
  'per hour derived from the activity''s duration and the gut-symptom tap (0-3, NULL '
  'not reported). Proposals are not here.';

create or replace view v_activity_annotation_proposals with (security_invoker = true) as
 SELECT n.id AS annotation_id,
    n.user_id,
    n.activity_id,
    COALESCE(a.duplicate_of, a.id) AS canonical_activity_id,
    n.carbs_g,
    n.sodium_mg,
    n.fluid_ml,
    n.gear_id,
    n.hr_source,
    n.note,
    n.proposed_by,
    n.created_at AS proposed_at,
    n.gi_symptoms
   FROM activity_annotations n
     JOIN activities a ON a.id = n.activity_id AND a.user_id = n.user_id
  WHERE n.confirmed_at IS NULL AND n.dismissed_at IS NULL;

-- 3. THE FUEL PROMPT IN report_prompts -------------------------------------------------
--
-- From 20261209010000's list (not changed since), with 'fuel' appended.
alter table report_prompts drop constraint report_prompts_kind_check;
alter table report_prompts add constraint report_prompts_kind_check check (kind in (
  'daily_readiness', 'ostrc_weekly', 'next_morning_pain', 'followup',
  'session_rpe', 'red_flag', 'stage_check', 'screening', 'fuel'));

-- A fuel prompt is about one run, and only a fuel prompt names one. The
-- composite key keeps it to the athlete's own activity; the run it names may
-- later become a duplicate of a better copy, and v_fuel_history follows
-- duplicate_of, as the annotation reads do.
alter table report_prompts add column activity_id uuid;
alter table report_prompts add constraint report_prompts_activity_user_fkey
  foreign key (activity_id, user_id) references activities (id, user_id) on delete cascade;
alter table report_prompts add constraint report_prompts_fuel_names_its_run
  check ((kind = 'fuel') = (activity_id is not null));
create index idx_prompts_activity on report_prompts (activity_id, user_id) where activity_id is not null;

comment on column report_prompts.activity_id is
  'The run a fuel prompt was shown for (kind = ''fuel'' only, TP-10). A skip recorded '
  'here keeps the prompt from repeating.';

-- 4. v_fuel_history: WHICH RUNS ARE ASKED, AND WHAT WAS SAID ----------------------------
--
-- Qualifies: a counted run (v_live_activities, a running sport) of more than
-- 90 minutes, or a race (a live race event linked to it, on or before the
-- athlete's today; events.activity_id followed to the counted copy, as
-- v_race_debriefs does). Duration is moving time, or elapsed time when the
-- watch gave none: the denominator g/h already uses, so the run asked about
-- and the rate shown agree. Elapsed time is never shorter than moving time,
-- so the fallback can only ask about a run that was a little shorter, never
-- miss one that was longer.
--
-- prompt_status, first match wins:
--   answered   an annotation the athlete confirmed (live, revised or
--              withdrawn, on any copy) reported carbs_g or gi_symptoms;
--   skipped    a fuel prompt for the run was recorded as skipped;
--   asked      a fuel prompt was recorded and neither answered nor skipped;
--   due        none of those, and the run started within the last 7 days:
--              the app shows the prompt once, in the post-run annotation;
--   not_asked  older and never asked (history imported before the prompt).
-- A pending coach proposal is not an answer: the prompt stays due until the
-- athlete confirms one. A save with only gear or a note is not an answer
-- either; the app records a skip when the fuel question was left blank.
--
-- carbs_g, carbs_g_per_h and gi_symptoms are the live annotation's, from
-- v_activity_annotations: NULL is not reported. It is read per run in a
-- LATERAL subquery with OFFSET 0, keyed on activity_id (its DISTINCT ON
-- column, so the key reaches inside): joined whole, the view is built for
-- every athlete before the join, and without planner statistics that took 2 s
-- on the view-perf dataset against 50 ms this way. model_eligible is the run's
-- (v_activity_model_eligibility, read in the fenced LATERAL probe of #140):
-- a coach read withholds what this run's file measured (its duration and the
-- rate built on it) when it is false, never the athlete's own words.
create or replace view v_fuel_history with (security_invoker = true) as
with runs as (
  select c.user_id, c.id, c.started_at, c.sport, c.moving_s,
         coalesce(c.moving_s, c.elapsed_s) as duration_s,
         is_running_sport(c.sport) and coalesce(c.moving_s, c.elapsed_s) > 5400 as long_run,
         c.id in (
           select coalesce(ra.duplicate_of, ra.id)
             from events e
             join activities ra on ra.id = e.activity_id and ra.user_id = e.user_id
            where e.kind = 'race' and e.discarded_at is null
              and e.event_on <= (now() at time zone app_tz(e.user_id))::date) as race
    from v_live_activities c
)
select r.user_id,
       r.id as activity_id,
       r.started_at,
       (r.started_at at time zone app_tz(r.user_id))::date as local_date,
       r.sport,
       r.duration_s,
       case when r.moving_s is not null then 'moving' else 'elapsed' end as duration_basis,
       r.long_run,
       r.race,
       n.annotation_id,
       n.carbs_g,
       n.carbs_g_per_h,
       n.gi_symptoms,
       case when said.activity_id is not null then 'answered'
            when asked.skipped then 'skipped'
            when asked.activity_id is not null then 'asked'
            when r.started_at > now() - interval '7 days' then 'due'
            else 'not_asked' end as prompt_status,
       coalesce(m.model_eligible, false) as model_eligible
  from runs r
  left join lateral (
    select me.model_eligible
      from v_activity_model_eligibility me
     where me.activity_id = r.id and me.user_id = r.user_id
    offset 0) m on true
  left join lateral (
    select v.annotation_id, v.carbs_g, v.carbs_g_per_h, v.gi_symptoms
      from v_activity_annotations v
     where v.activity_id = r.id and v.user_id = r.user_id
    offset 0) n on true
  left join (
    select coalesce(sa.duplicate_of, sa.id) as activity_id, x.user_id
      from activity_annotations x
      join activities sa on sa.id = x.activity_id and sa.user_id = x.user_id
     where x.confirmed_at is not null and (x.carbs_g is not null or x.gi_symptoms is not null)
     group by 1, 2) said on said.activity_id = r.id and said.user_id = r.user_id
  left join (
    select coalesce(pa.duplicate_of, pa.id) as activity_id, p.user_id, bool_or(p.skipped) as skipped
      from report_prompts p
      join activities pa on pa.id = p.activity_id and pa.user_id = p.user_id
     where p.kind = 'fuel'
     group by 1, 2) asked on asked.activity_id = r.id and asked.user_id = r.user_id
 where r.long_run or r.race;

comment on view v_fuel_history is
  'One row per run the fuel prompt is for (a counted run over 90 min, or a race): the live '
  'annotation''s carbs_g, carbs_g_per_h and gi_symptoms (NULL = not reported, never zero), '
  'prompt_status (answered, skipped, asked, due, not_asked) and the run''s model '
  'eligibility. Decides which runs are asked. No mean, nothing stored (TP-10).';

-- 5. SYNC (contract section 9) AND THE PERSONAL EXPORT -----------------------------------
--
-- fuel_presets syncs in my_endurance beside gear, the other kit the post-run
-- sheet offers: the strength app never pulls it. New table, backfilled by
-- sync.register; gi_symptoms is nullable with no default, so an incremental
-- pull delivers it as rows change and nothing re-pulls. report_prompts stays
-- never-synced (20261208010000).
select sync.register('fuel_presets', 'my_endurance', 'owner', '{id}');
select sync.stream_changed('my_endurance', false,
  'TP-10: fuel_presets registered (new table, backfilled); activity_annotations.gi_symptoms (nullable, no default)');

-- export_catalogue() from its replayed definition (TP-9's
-- 20261209080000_proposal_provenance_outcomes.sql, not replaced since; row 51
-- is its adaptation_outcomes), with fuel_presets appended at 52 so every
-- existing ordinal stays put. This file applies after TP-9's, so a body
-- without row 51 would drop adaptation_outcomes from the personal export.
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
    (52, 'fuel_presets',         array['id'],                      null,               (select count(*) from fuel_presets))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;
