-- ST-32 P1, first part: what the injury and health sheets need from the server.
-- Spec: docs/superpowers/specs/2026-12-09-injury-and-health-instruments.md,
-- sections 3 and 10.
--
--   v_symptom_episode_state      weeks in a row are calendar weeks
--   health_instrument_catalogue  the words the sheets show, with a version
--   catalogue_version            stored with each answer
--   record_red_flags, confirm_injury_proposal, dismiss_injury_proposal,
--   set_cycle_context, log_cycle_event, delete_cycle_event,
--   stop_cycle_tracking          queued mutations
--
-- NOT HERE, on purpose:
--   * the OSTRC sheet's words and its mutation. Decision 1: the item text is
--     checked against Clarsen 2020 first. The catalogue says nothing about it.
--   * what arms a red-flag ask, and what Today says once a referral is
--     acknowledged. Both change a safety read and come together.

-- 1. PERSISTENCE BY CALENDAR WEEK -----------------------------------------------------
-- A run needed reports exactly seven days apart, so three weeks answered on
-- a Sunday, a Tuesday and a Sunday counted as one. Now each report belongs to the ISO week of
-- its recall_end, the latest report of a week speaks for it, and a run is weeks
-- with no gap. recall_end is already the athlete's own date. Columns unchanged.
create or replace view public.v_symptom_episode_state with (security_invoker = true) as
with weeks as (
  select distinct on (s.episode_id, date_trunc('week', s.recall_end::timestamp))
         s.episode_id, date_trunc('week', s.recall_end::timestamp)::date as week_start,
         s.recall_end, s.severity, s.is_substantial
    from v_ostrc_severity s
   order by s.episode_id, date_trunc('week', s.recall_end::timestamp), s.recall_end desc
),
runs as (
  -- Weeks in a row share this date: each step back in time is also one row back.
  select w.*, w.week_start + 7 * (row_number() over (partition by w.episode_id order by w.week_start desc))::int as run_key,
         row_number() over (partition by w.episode_id order by w.week_start desc) as rn
    from weeks w
)
select
  e.id as episode_id, e.user_id, e.body_region, e.side, e.opened_on, e.closed_on,
  (e.closed_on is null) as is_open,
  latest.severity        as latest_severity,
  latest.recall_end      as latest_recall_end,
  latest.is_substantial  as latest_is_substantial,
  coalesce(streak.weeks, 0)::int as consecutive_weeks,
  (coalesce(streak.weeks, 0) >= 3) as persistent
from symptom_episodes e
left join lateral (
  select r.severity, r.recall_end, r.is_substantial, r.run_key
    from runs r where r.episode_id = e.id and r.rn = 1
) latest on true
left join lateral (
  select count(*) as weeks from runs r where r.episode_id = e.id and r.run_key = latest.run_key
) streak on true
where e.confirmed_at is not null;

-- 2. THE WORDS ---------------------------------------------------------------------------
-- The screening_catalogue() pattern. A change of words is a new version, never an
-- edit: an answer keeps the version it was given to.
create function public.health_instrument_catalogue()
returns jsonb
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select jsonb_build_object(
    'catalogue_version', 1,
    'pain', jsonb_build_object(
      'offer', 'Anything hurt?',
      'questions', jsonb_build_object(
        'post', 'How much does it hurt?',
        'during', 'How much did it hurt?',
        'next_morning', 'How does it feel this morning?'),
      'scale', jsonb_build_object('min', 0, 'max', 10, 'min_label', 'No pain', 'max_label', 'Worst pain')),
    'red_flags', jsonb_build_object(
      'title', 'A few checks about this pain',
      'none', 'None of these',
      -- outcome mirrors gr_red_flags; validate-db holds the two together.
      'items', jsonb_build_array(
        jsonb_build_object('item', 'focal_bone_tenderness', 'outcome', 'refer',
          'question', 'Is there one spot on the bone that is sore to press?'),
        jsonb_build_object('item', 'night_or_rest_pain', 'outcome', 'refer',
          'question', 'Does it hurt at night, or when you are resting?'),
        jsonb_build_object('item', 'pain_on_single_leg_hop', 'outcome', 'refer',
          'question', 'Does it hurt to hop on that leg?'),
        jsonb_build_object('item', 'pain_in_daily_activity', 'outcome', 'refer',
          'question', 'Does it hurt in daily life, such as walking?'),
        jsonb_build_object('item', 'pain_earlier_in_run', 'outcome', 'warn',
          'question', 'Does it start earlier in each run than it used to?')),
      'refer', 'Stop running and see a clinician about this. These can be signs of a bone stress injury. The app does not diagnose it.',
      'warn', 'Watch this one. Pain that starts earlier each run is a sign it is getting worse.'))
$$;
comment on function public.health_instrument_catalogue() is
  'ST-32: the words of the pain and red-flag sheets, and their version. Pure; the app renders it. '
  'OSTRC is left out until its item text is checked against Clarsen 2020.';
revoke all on function public.health_instrument_catalogue() from public, anon;
grant execute on function public.health_instrument_catalogue() to authenticated, service_role;

alter table public.pain_checks add column catalogue_version smallint check (catalogue_version > 0);
alter table public.symptom_reports add column catalogue_version smallint check (catalogue_version > 0);
alter table public.red_flags add column catalogue_version smallint check (catalogue_version > 0);
comment on column public.pain_checks.catalogue_version is 'The health_instrument_catalogue() version answered. Null: not known.';
comment on column public.symptom_reports.catalogue_version is 'The health_instrument_catalogue() version answered. Null: not known.';
comment on column public.red_flags.catalogue_version is 'The health_instrument_catalogue() version answered. Null: not known.';

-- 3. MUTATIONS -------------------------------------------------------------------------------
grant create on schema mutations to app_mutator;
grant select, insert on public.red_flags to app_mutator;
grant select, insert, update, delete on public.cycle_context, public.cycle_events to app_mutator;

create function mutations.arg_catalogue_version(p_args jsonb)
returns smallint
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if p_args -> 'catalogue_version' is null or jsonb_typeof(p_args -> 'catalogue_version') = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_args -> 'catalogue_version') <> 'number'
     or (p_args ->> 'catalogue_version') !~ '^\d{1,4}$' then
    perform mutations.invalid_args('catalogue_version must be a whole number');
  end if;
  return (p_args ->> 'catalogue_version')::smallint;
end
$$;

-- 20261224040000's body, which now keeps the version of the words. The argument is
-- optional, so v1 stays v1.
create or replace function mutations.record_pain_check_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_phase text;
  v_at timestamptz;
  v_episode uuid;
  v_session uuid;
  v_activity uuid;
  v_prompt uuid;
  v_kind text;
  v_about uuid;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['id', 'phase', 'nrs_0_10', 'captured_at'],
    array['episode_id', 'session_id', 'activity_id', 'prompt_id', 'catalogue_version']);
  v_id := mutations.arg_uuid(p_args, 'id');
  v_phase := mutations.arg_text(p_args, 'phase', 20);
  v_at := mutations.arg_stamp(p_args, 'captured_at');
  v_episode := mutations.arg_uuid(p_args, 'episode_id');
  v_session := mutations.arg_uuid(p_args, 'session_id');
  v_activity := mutations.arg_uuid(p_args, 'activity_id');
  v_prompt := mutations.arg_uuid(p_args, 'prompt_id');
  if jsonb_typeof(p_args -> 'nrs_0_10') <> 'number' or (p_args ->> 'nrs_0_10') !~ '^\d{1,2}$' then
    perform mutations.invalid_args('nrs_0_10 must be a whole number from 0 to 10');
  end if;
  if v_episode is not null and not exists (
    select 1 from public.symptom_episodes e where e.id = v_episode and e.user_id = v_uid
  ) then
    perform mutations.parent_missing('injury');
  end if;
  if v_session is not null and not exists (
    select 1 from public.sessions s where s.id = v_session and s.user_id = v_uid
  ) then
    perform mutations.parent_missing('session');
  end if;
  if v_activity is not null and not exists (
    select 1 from public.activities a where a.id = v_activity and a.user_id = v_uid
  ) then
    perform mutations.parent_missing('activity');
  end if;
  if v_prompt is not null then
    select p.kind, c.episode_id into v_kind, v_about
      from public.report_prompts p
      left join public.pain_checks c on c.id = p.pain_check_id and c.user_id = p.user_id
     where p.id = v_prompt and p.user_id = v_uid and p.created_by is not null;
    if not found then
      perform mutations.parent_missing('prompt');
    end if;
    if v_kind <> 'next_morning_pain' or v_phase is distinct from 'next_morning'
       or v_episode is distinct from v_about then
      perform mutations.invalid_args('that pain check does not answer that ask');
    end if;
  end if;

  insert into public.pain_checks (id, user_id, episode_id, session_id, activity_id, phase, nrs_0_10, captured_at, prompt_id, catalogue_version)
  values (v_id, v_uid, v_episode, v_session, v_activity, v_phase, (p_args ->> 'nrs_0_10')::smallint, v_at, v_prompt,
    mutations.arg_catalogue_version(p_args))
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists (select 1 from public.pain_checks c where c.id = v_id and c.user_id = v_uid) then
    raise exception using errcode = 'MRREJ', message = 'pain_check_id_taken',
      detail = 'Another account already holds this pain check id.';
  end if;
  if v_n = 1 and v_prompt is not null then
    perform mutations.stamp_prompt(v_prompt, v_at);
  end if;
  return jsonb_build_object('id', v_id, 'created', v_n = 1);
end
$$;

-- args: {id, reported_at, five optional booleans, episode_id?, prompt_id?,
-- catalogue_version?}. At least one yes: all no is answer_prompt's 'answered_none'.
create function mutations.record_red_flags_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  c_items constant text[] := array['focal_bone_tenderness', 'night_or_rest_pain', 'pain_on_single_leg_hop',
                                   'pain_earlier_in_run', 'pain_in_daily_activity'];
  v_uid uuid := auth.uid();
  v_id uuid;
  v_at timestamptz;
  v_episode uuid;
  v_prompt uuid;
  v_item text;
  v_any boolean := false;
  v_kind text;
  v_about uuid;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['id', 'reported_at'],
    c_items || array['episode_id', 'prompt_id', 'catalogue_version']);
  v_id := mutations.arg_uuid(p_args, 'id');
  v_at := mutations.arg_stamp(p_args, 'reported_at');
  v_episode := mutations.arg_uuid(p_args, 'episode_id');
  v_prompt := mutations.arg_uuid(p_args, 'prompt_id');
  foreach v_item in array c_items loop
    if coalesce(jsonb_typeof(p_args -> v_item), 'null') not in ('boolean', 'null') then
      perform mutations.invalid_args(format('%s must be true or false', v_item));
    end if;
    v_any := v_any or coalesce((p_args ->> v_item)::boolean, false);
  end loop;
  if not v_any then
    perform mutations.invalid_args('at least one red flag must be true');
  end if;
  if v_episode is not null and not exists (
    select 1 from public.symptom_episodes e where e.id = v_episode and e.user_id = v_uid
  ) then
    perform mutations.parent_missing('injury');
  end if;
  if v_prompt is not null then
    select p.kind, coalesce(p.episode_id, c.episode_id) into v_kind, v_about
      from public.report_prompts p
      left join public.pain_checks c on c.id = p.pain_check_id and c.user_id = p.user_id
     where p.id = v_prompt and p.user_id = v_uid and p.created_by is not null;
    if not found then
      perform mutations.parent_missing('prompt');
    end if;
    if v_kind <> 'red_flag' or v_episode is distinct from v_about then
      perform mutations.invalid_args('those red flags do not answer that ask');
    end if;
  end if;

  insert into public.red_flags (id, user_id, episode_id, focal_bone_tenderness, night_or_rest_pain,
    pain_on_single_leg_hop, pain_earlier_in_run, pain_in_daily_activity, reported_at, prompt_id, catalogue_version)
  values (v_id, v_uid, v_episode,
    coalesce((p_args ->> 'focal_bone_tenderness')::boolean, false),
    coalesce((p_args ->> 'night_or_rest_pain')::boolean, false),
    coalesce((p_args ->> 'pain_on_single_leg_hop')::boolean, false),
    coalesce((p_args ->> 'pain_earlier_in_run')::boolean, false),
    coalesce((p_args ->> 'pain_in_daily_activity')::boolean, false),
    v_at, v_prompt, mutations.arg_catalogue_version(p_args))
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists (select 1 from public.red_flags f where f.id = v_id and f.user_id = v_uid) then
    raise exception using errcode = 'MRREJ', message = 'red_flag_id_taken',
      detail = 'Another account already holds this report id.';
  end if;
  if v_n = 1 and v_prompt is not null then
    perform mutations.stamp_prompt(v_prompt, v_at);
  end if;
  return jsonb_build_object('id', v_id, 'created', v_n = 1);
end
$$;

-- The athlete's yes or no to an injury the coach proposed. The table's guard
-- (ST-108) still decides who may, and stamps the time. Saying the same thing twice
-- is accepted; changing a decision is not.
create function mutations.decide_injury_proposal(p_args jsonb, p_yes boolean)
returns jsonb
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_row public.symptom_episodes%rowtype;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  select * into v_row from public.symptom_episodes e
   where e.id = v_id and e.user_id = auth.uid() and e.proposed_by = 'coach' for update;
  if not found then
    perform mutations.parent_missing('injury');
  end if;
  if v_row.confirmed_at is null and v_row.dismissed_at is null then
    if p_yes then
      update public.symptom_episodes e set confirmed_at = now() where e.id = v_id;
    else
      update public.symptom_episodes e set dismissed_at = now() where e.id = v_id;
    end if;
  elsif (v_row.confirmed_at is not null) <> p_yes then
    raise exception using errcode = 'MRREJ', message = 'proposal_already_decided',
      detail = 'That suggested injury was already answered the other way.';
  end if;
  return jsonb_build_object('id', v_id, 'confirmed', p_yes);
end
$$;

create function mutations.confirm_injury_proposal_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_injury_proposal(p_args, true) $$;

create function mutations.dismiss_injury_proposal_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_injury_proposal(p_args, false) $$;

-- Cycle tracking: opt-in, and the athlete's to erase. Results carry no status,
-- kind or date, because the ledger outlives the rows.
-- args: {status, updated_at, typical_length_days?, notes?}. The later edit wins.
create function mutations.set_cycle_context_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_at timestamptz;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['status', 'updated_at'], array['typical_length_days', 'notes']);
  v_at := mutations.arg_stamp(p_args, 'updated_at');
  if coalesce(jsonb_typeof(p_args -> 'typical_length_days'), 'null') not in ('number', 'null')
     or (p_args ->> 'typical_length_days') !~ '^\d{1,3}$' then
    perform mutations.invalid_args('typical_length_days must be a whole number of days');
  end if;
  insert into public.cycle_context as c (user_id, status, typical_length_days, notes, updated_at)
  values (auth.uid(), mutations.arg_text(p_args, 'status', 40), (p_args ->> 'typical_length_days')::smallint,
          mutations.arg_text(p_args, 'notes', 500), v_at)
  on conflict (user_id) do update
    set status = excluded.status, typical_length_days = excluded.typical_length_days,
        notes = excluded.notes, updated_at = excluded.updated_at
    where excluded.updated_at >= c.updated_at;
  get diagnostics v_n = row_count;
  return jsonb_build_object('applied', v_n = 1);
end
$$;

-- args: {id, kind, local_date, recorded_at?, note?}. One event of a kind per day.
create function mutations.log_cycle_event_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['id', 'kind', 'local_date'], array['recorded_at', 'note']);
  v_id := mutations.arg_uuid(p_args, 'id');
  insert into public.cycle_events (id, user_id, kind, local_date, note, recorded_at)
  values (v_id, auth.uid(), mutations.arg_text(p_args, 'kind', 20), mutations.arg_date(p_args, 'local_date'),
          mutations.arg_text(p_args, 'note', 300), coalesce(mutations.arg_timestamptz(p_args, 'recorded_at'), now()))
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('id', v_id, 'created', v_n = 1);
end
$$;

create function mutations.delete_cycle_event_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  delete from public.cycle_events e where e.id = v_id and e.user_id = auth.uid();
  return jsonb_build_object('id', v_id, 'deleted', true);
end
$$;

-- args: {}. Everything, from the server and by tombstone from every device.
create function mutations.stop_cycle_tracking_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  perform mutations.check_keys(p_args, array[]::text[], array[]::text[]);
  delete from public.cycle_events e where e.user_id = auth.uid();
  delete from public.cycle_context c where c.user_id = auth.uid();
  return jsonb_build_object('stopped', true);
end
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.arg_catalogue_version(jsonb)',
    'mutations.record_red_flags_v1(uuid, jsonb)',
    'mutations.decide_injury_proposal(jsonb, boolean)',
    'mutations.confirm_injury_proposal_v1(uuid, jsonb)',
    'mutations.dismiss_injury_proposal_v1(uuid, jsonb)',
    'mutations.set_cycle_context_v1(uuid, jsonb)',
    'mutations.log_cycle_event_v1(uuid, jsonb)',
    'mutations.delete_cycle_event_v1(uuid, jsonb)',
    'mutations.stop_cycle_tracking_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('record_red_flags', 1, 1, 'queued'),
  ('confirm_injury_proposal', 1, 1, 'queued'),
  ('dismiss_injury_proposal', 1, 1, 'queued'),
  ('set_cycle_context', 1, 1, 'queued'),
  ('log_cycle_event', 1, 1, 'queued'),
  ('delete_cycle_event', 1, 1, 'queued'),
  ('stop_cycle_tracking', 1, 1, 'queued');

revoke create on schema mutations from app_mutator;

select sync.stream_changed('my_body', false,
  'ST-32: pain_checks, symptom_reports and red_flags gain catalogue_version, null on every existing row');
