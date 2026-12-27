-- ST-31 P1: one row per event-driven ask, from the ask to the answer.
-- Spec: docs/superpowers/specs/2026-12-09-subjective-prompt-flow.md, sections 3
-- and 10.
--
-- v_event_ask_today already chose the day's one ask. Nothing recorded that it was
-- asked, and an answer never said which ask it answered. This adds:
--
--   event_prompt_id       the id an ask gets, from who and what it is about, so
--                         the server and an offline phone create the same row
--   report_prompts        the subject, the athlete's day, when it expires, and
--                         who created it; synced in my_body
--   prompt_id             on the three tables an answer lands in
--   v_event_ask_today     now names the ask's id and expiry
--   v_prompt_counts       what happened to the asks, as counts, never a ratio
--   open_prompt, answer_prompt, record_pain_check    queued mutations
--
-- NOT HERE: the server creating asks and pushing them (arm_due_prompts). It asks
-- only athletes with a registered iPhone, and that table is ST-162's. Until then
-- the app creates the ask when it is opened. The two asks still without an
-- instrument mutation (OSTRC, red flags) are ST-32's.

-- 1. IDENTITY ------------------------------------------------------------------------

create function public.event_prompt_id(p_user uuid, p_kind text, p_subject text)
returns uuid
language sql
immutable
strict
set search_path = pg_catalog, pg_temp
as $$
  select encode(substring(sha256(convert_to(p_user::text || '|' || p_kind || '|' || p_subject, 'UTF8')) from 1 for 16), 'hex')::uuid
$$;
comment on function public.event_prompt_id(uuid, text, text) is
  'The id of an event-driven ask: the first 16 bytes of SHA-256 over user|kind|subject, lower-case '
  'uuids. Native computes the same (vectors/server/event_prompt_id.json).';

-- What an ask is about, as text. Null when the kind is missing its subject.
--   next_morning_pain   the pain check
--   ostrc_weekly        the episode, and the Monday of the week it was asked
--   red_flag            an episode or a pain check, never both
create function public.event_prompt_subject(p_kind text, p_episode uuid, p_pain_check uuid, p_local_date date)
returns text
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select case p_kind
    when 'next_morning_pain' then p_pain_check::text
    when 'ostrc_weekly' then case when p_pain_check is null then
      p_episode::text || '/' || to_char(p_local_date - (extract(isodow from p_local_date)::int - 1), 'YYYY-MM-DD') end
    when 'red_flag' then case
      when p_pain_check is null then 'episode:' || p_episode::text
      when p_episode is null then 'pain_check:' || p_pain_check::text end
  end
$$;
comment on function public.event_prompt_subject(text, uuid, uuid, date) is
  'The subject text event_prompt_id hashes. Null for a kind that is not an event-driven ask, or '
  'one missing what it is about.';

-- Decision 5: the morning after is only worth asking about until local noon; the
-- others stay open 72 hours. An ask made after noon is born expired, not refused.
create function public.event_prompt_expiry(p_user uuid, p_kind text, p_asked_at timestamptz)
returns timestamptz
language sql
stable
set search_path = public, pg_temp
as $$
  select case when p_kind = 'next_morning_pain'
    then greatest(p_asked_at,
      ((p_asked_at at time zone app_tz(p_user))::date + time '12:00') at time zone app_tz(p_user))
    else p_asked_at + interval '72 hours' end
$$;
comment on function public.event_prompt_expiry(uuid, text, timestamptz) is
  'When an ask closes: local noon for next_morning_pain, 72 hours for the rest. A later answer '
  'is still kept, and read as late.';

revoke all on function public.event_prompt_id(uuid, text, text) from public, anon;
revoke all on function public.event_prompt_subject(text, uuid, uuid, date) from public, anon;
revoke all on function public.event_prompt_expiry(uuid, text, timestamptz) from public, anon;
grant execute on function public.event_prompt_id(uuid, text, text) to authenticated, service_role;
grant execute on function public.event_prompt_subject(text, uuid, uuid, date) to authenticated, service_role;
grant execute on function public.event_prompt_expiry(uuid, text, timestamptz) to authenticated, service_role;

-- 2. COLUMNS --------------------------------------------------------------------------
-- All nullable with no default. created_by is null on every row that is not an ask
-- created here: offered prompts, and asks from before this.
alter table public.pain_checks add constraint pain_checks_id_user unique (id, user_id);
alter table public.report_prompts add constraint report_prompts_id_user unique (id, user_id);

alter table public.report_prompts
  add column local_date date,
  add column expires_at timestamptz,
  add column created_by text check (created_by in ('server', 'app')),
  add column episode_id uuid,
  add column pain_check_id uuid,
  add constraint report_prompts_episode_user_fkey
    foreign key (episode_id, user_id) references public.symptom_episodes (id, user_id),
  add constraint report_prompts_pain_check_user_fkey
    foreign key (pain_check_id, user_id) references public.pain_checks (id, user_id),
  -- An ask says its day, its expiry and its subject, and its id is that subject's.
  add constraint report_prompts_ask_is_its_subject check (
    created_by is null
    or (local_date is not null and expires_at is not null and expires_at >= scheduled_for
        and coalesce(id = public.event_prompt_id(user_id, kind,
              public.event_prompt_subject(kind, episode_id, pain_check_id, local_date)), false)));
create index idx_prompts_episode on public.report_prompts (episode_id, user_id) where episode_id is not null;
create index idx_prompts_pain_check on public.report_prompts (pain_check_id, user_id) where pain_check_id is not null;

comment on column public.report_prompts.created_by is
  'Who created an event-driven ask. Null: an offered prompt, or an ask from before 20261224040000.';
comment on column public.report_prompts.expires_at is
  'After this an unanswered ask reads as expired. An answer is still taken, and reads as late.';

alter table public.pain_checks add column prompt_id uuid,
  add constraint pain_checks_prompt_user_fkey foreign key (prompt_id, user_id) references public.report_prompts (id, user_id);
alter table public.symptom_reports add column prompt_id uuid,
  add constraint symptom_reports_prompt_user_fkey foreign key (prompt_id, user_id) references public.report_prompts (id, user_id);
alter table public.red_flags add column prompt_id uuid,
  add constraint red_flags_prompt_user_fkey foreign key (prompt_id, user_id) references public.report_prompts (id, user_id);
create index idx_pain_checks_prompt on public.pain_checks (prompt_id, user_id) where prompt_id is not null;
create index idx_symptom_reports_prompt on public.symptom_reports (prompt_id, user_id) where prompt_id is not null;
create index idx_red_flags_prompt on public.red_flags (prompt_id, user_id) where prompt_id is not null;
comment on column public.pain_checks.prompt_id is 'The ask this answered. Null: nobody asked.';
comment on column public.symptom_reports.prompt_id is 'The ask this answered. Null: nobody asked.';
comment on column public.red_flags.prompt_id is 'The ask this answered. Null: nobody asked.';

-- 3. THE DAY'S ASK ---------------------------------------------------------------------
-- 20261207080100's body. Two columns are appended, and an ask whose row already
-- exists is not chosen again: an OSTRC asked on Monday is the same ask on Sunday.
create or replace view public.v_event_ask_today with (security_invoker = true) as
with people as (
  select u.user_id, (now() at time zone app_tz(u.user_id))::date as today
    from (select user_id from pain_checks
          union select user_id from symptom_episodes) u
), not_yet_asked as (
  select p.*
    from people p
   where not exists (
     select 1 from report_prompts rp
      where rp.user_id = p.user_id
        and rp.kind in ('ostrc_weekly', 'next_morning_pain', 'followup', 'red_flag', 'stage_check')
        and (rp.scheduled_for at time zone app_tz(p.user_id))::date = p.today)
), candidates as (
  select n.user_id, n.today, 'next_morning_pain'::text as kind, 1 as priority,
         pc.episode_id, pc.id as because_of_pain_check_id
    from not_yet_asked n
    -- The latest of yesterday's pain checks still without an answer: a
    -- next-morning check for the same episode captured AFTER it. Filtered
    -- before the limit, so an answered later check never hides an unanswered
    -- earlier one; compared by time, so this morning's answer to an older
    -- check does not cover a newer one.
    join lateral (
      select c.id, c.episode_id
        from pain_checks c
       where c.user_id = n.user_id
         and c.phase in ('during', 'post')
         and (c.captured_at at time zone app_tz(n.user_id))::date = n.today - 1
         and not exists (
           select 1 from pain_checks m
            where m.user_id = c.user_id and m.phase = 'next_morning'
              and m.captured_at > c.captured_at
              and (m.episode_id is not distinct from c.episode_id))
       order by c.captured_at desc
       limit 1) pc on true
  union all
  select n.user_id, n.today, 'ostrc_weekly', 2, e.id, null::uuid
    from not_yet_asked n
    join symptom_episodes e
      on e.user_id = n.user_id and e.closed_on is null
     and e.confirmed_at is not null and e.dismissed_at is null
   where not exists (
     select 1 from symptom_reports sr
      where sr.episode_id = e.id and sr.user_id = n.user_id and sr.recall_end > n.today - 7)
     and not exists (
     select 1 from report_prompts rp
      where rp.user_id = n.user_id and rp.kind = 'ostrc_weekly'
        and (rp.scheduled_for at time zone app_tz(n.user_id))::date > n.today - 6)
), named as (
  select c.*, event_prompt_id(c.user_id, c.kind, event_prompt_subject(c.kind,
           case when c.kind = 'ostrc_weekly' then c.episode_id end, c.because_of_pain_check_id, c.today)) as prompt_id
    from candidates c
)
select distinct on (n.user_id) n.user_id, n.today, n.kind, n.episode_id, n.because_of_pain_check_id,
       n.prompt_id, event_prompt_expiry(n.user_id, n.kind, now()) as expires_at
  from named n
 where not exists (select 1 from report_prompts rp where rp.id = n.prompt_id and rp.user_id = n.user_id)
 order by n.user_id, n.priority, n.episode_id;

comment on view public.v_event_ask_today is
  'The ONE event-driven ask for the athlete''s today, or no row. None once any '
  'event-driven ask was scheduled today, and never the same ask twice. Session RPE is offered, '
  'not asked, and is not counted. prompt_id is the id open_prompt creates it with; the app does '
  'not open one whose expires_at has passed.';

-- 4. READBACK ---------------------------------------------------------------------------
create view public.v_prompt_counts with (security_invoker = true) as
select p.user_id, p.kind, date_trunc('week', p.local_date::timestamp)::date as week_start,
       count(*)::int as asked,
       (count(*) filter (where p.responded_at <= p.expires_at))::int as answered,
       (count(*) filter (where p.responded_at > p.expires_at))::int as answered_late,
       (count(*) filter (where p.responded_at is null and p.skipped))::int as skipped,
       (count(*) filter (where p.responded_at is null and not p.skipped and p.expires_at <= now()))::int as expired,
       (count(*) filter (where p.responded_at is null and not p.skipped and p.expires_at > now()))::int as open
  from public.report_prompts p
 where p.created_by is not null
 group by p.user_id, p.kind, date_trunc('week', p.local_date::timestamp)::date;
comment on view public.v_prompt_counts is
  'What happened to the event-driven asks, per kind and local week. Six counts: asked is the sum '
  'of the other five. Never divided into a rate.';
revoke all on public.v_prompt_counts from anon, authenticated, service_role;
grant select on public.v_prompt_counts to authenticated, service_role;

-- 5. MUTATIONS ----------------------------------------------------------------------------
-- Same contract as 20261224010000. The ledger outlives the rows, so a result
-- carries ids and status, never a pain score.
grant create on schema mutations to app_mutator;
grant select, insert, update on public.report_prompts to app_mutator;
grant select, insert on public.pain_checks to app_mutator;

-- args: {prompt_id, kind, asked_at, episode_id?, pain_check_id?}. The app's half of
-- creating an ask. If the server made it first, or it is replayed, nothing changes.
create function mutations.open_prompt_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_kind text;
  v_episode uuid;
  v_check uuid;
  v_at timestamptz;
  v_day date;
  v_n integer;
begin
  perform mutations.check_keys(p_args, array['prompt_id', 'kind', 'asked_at'], array['episode_id', 'pain_check_id']);
  v_id := mutations.arg_uuid(p_args, 'prompt_id');
  v_kind := mutations.arg_text(p_args, 'kind', 40);
  v_episode := mutations.arg_uuid(p_args, 'episode_id');
  v_check := mutations.arg_uuid(p_args, 'pain_check_id');
  v_at := mutations.arg_stamp(p_args, 'asked_at');
  v_day := (v_at at time zone public.app_tz(v_uid))::date;
  if v_id is distinct from public.event_prompt_id(v_uid, v_kind,
       public.event_prompt_subject(v_kind, v_episode, v_check, v_day)) or v_id is null then
    perform mutations.invalid_args('prompt_id is not the id of that ask');
  end if;
  if v_episode is not null and not exists (
    select 1 from public.symptom_episodes e where e.id = v_episode and e.user_id = v_uid
  ) then
    perform mutations.parent_missing('injury');
  end if;
  if v_check is not null and not exists (
    select 1 from public.pain_checks c where c.id = v_check and c.user_id = v_uid
  ) then
    perform mutations.parent_missing('pain check');
  end if;
  insert into public.report_prompts (id, user_id, kind, scheduled_for, channel, skipped,
    local_date, expires_at, created_by, episode_id, pain_check_id)
  values (v_id, v_uid, v_kind, v_at, 'in_app', false, v_day,
    public.event_prompt_expiry(v_uid, v_kind, v_at), 'app', v_episode, v_check)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('prompt_id', v_id, 'created', v_n = 1);
end
$$;

-- The first answer wins, and a later one changes nothing. A skip that came first
-- stays true: it happened. The ask must be here already: open_prompt is queued
-- ahead of its answer, and one the server made arrived by sync.
create function mutations.stamp_prompt(p_prompt_id uuid, p_at timestamptz)
returns void
language sql
set search_path = pg_catalog, pg_temp
as $$
  update public.report_prompts p set responded_at = p_at
   where p.id = p_prompt_id and p.user_id = auth.uid() and p.responded_at is null
$$;

-- args: {prompt_id, outcome, answered_at}. outcome 'skipped', or 'answered_none' for a
-- red-flag ask answered no to everything, which writes no red_flags row.
create function mutations.answer_prompt_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_outcome text;
  v_at timestamptz;
  v_kind text;
begin
  perform mutations.check_keys(p_args, array['prompt_id', 'outcome', 'answered_at'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'prompt_id');
  v_outcome := mutations.arg_text(p_args, 'outcome', 20);
  v_at := mutations.arg_stamp(p_args, 'answered_at');
  select p.kind into v_kind from public.report_prompts p
   where p.id = v_id and p.user_id = v_uid and p.created_by is not null for update;
  if not found then
    perform mutations.parent_missing('prompt');
  end if;
  if v_outcome = 'skipped' then
    update public.report_prompts p set skipped = true
     where p.id = v_id and p.user_id = v_uid and p.responded_at is null and not p.skipped;
  elsif v_outcome = 'answered_none' and v_kind = 'red_flag' then
    perform mutations.stamp_prompt(v_id, v_at);
  else
    perform mutations.invalid_args('outcome must be skipped, or answered_none for a red_flag ask');
  end if;
  return jsonb_build_object('prompt_id', v_id, 'outcome', v_outcome);
end
$$;

-- args: {id, phase, nrs_0_10, captured_at, episode_id?, session_id?, activity_id?,
-- prompt_id?}. With a prompt_id it answers that next-morning ask in one transaction.
create function mutations.record_pain_check_v1(p_mutation_id uuid, p_args jsonb)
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
    array['episode_id', 'session_id', 'activity_id', 'prompt_id']);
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

  insert into public.pain_checks (id, user_id, episode_id, session_id, activity_id, phase, nrs_0_10, captured_at, prompt_id)
  values (v_id, v_uid, v_episode, v_session, v_activity, v_phase, (p_args ->> 'nrs_0_10')::smallint, v_at, v_prompt)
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

do $$
declare
  f text;
begin
  foreach f in array array[
    'mutations.open_prompt_v1(uuid, jsonb)',
    'mutations.stamp_prompt(uuid, timestamptz)',
    'mutations.answer_prompt_v1(uuid, jsonb)',
    'mutations.record_pain_check_v1(uuid, jsonb)'
  ] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;

insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('open_prompt', 1, 1, 'queued'),
  ('answer_prompt', 1, 1, 'queued'),
  ('record_pain_check', 1, 1, 'queued');

revoke create on schema mutations from app_mutator;

-- 6. SYNC ------------------------------------------------------------------------------------
-- Decision 2: an ask answered on the iPhone closes on the Mac, and an offline phone
-- can show one the server made. sync.register backfills; nothing needs a re-pull.
delete from sync.never_sync where tbl = 'report_prompts';
select sync.register('report_prompts', 'my_body', 'owner', '{id}');
select sync.stream_changed('my_body', false,
  'ST-31: report_prompts registered (backfilled); pain_checks, symptom_reports and red_flags gain prompt_id, null on every existing row');
