-- A human running coach's plan, kept as they wrote it (ST-53 P0/P1). Spec:
-- docs/superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md
-- 3.1, 3.2 and its corrections in section 10.
--
--   external_plans    one row per imported revision
--   planned_efforts   its sessions: the planned-run table (adaptive 12), of which
--                     only the external plan's part exists yet
--
-- PROTECTED HERE, not by tool behaviour: both are fixed once written, and only the
-- athlete's own session confirms, dismisses or withdraws. The server may write a
-- draft for them to look at. A correction is a new draft that supersedes the one it
-- corrects. No delete policy.

-- 1. SHAPES ----------------------------------------------------------------------------
-- One line of text another person wrote (the exercises.name rule).
create function public.plain_line(p_text text, p_max int)
returns boolean language sql immutable set search_path = public, pg_temp
as $$
  select char_length(btrim(p_text)) between 1 and p_max
     and p_text !~ '[\u0001-\u001f\u007f-\u009f\u2028\u2029\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff\ufff9-\ufffb]'
$$;

-- What the import could not read: [{item, on?}], never a guess.
create function public.external_plan_unreadable_valid(p jsonb)
returns boolean language plpgsql immutable set search_path = public, pg_temp
as $$
declare
  v jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 50 then return false; end if;
  for v in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v) <> 'object' or v - 'item' - 'on' <> '{}'::jsonb
       or jsonb_typeof(v -> 'item') is distinct from 'string' or not public.plain_line(v ->> 'item', 200)
       or (coalesce(v -> 'on', 'null'::jsonb) <> 'null'::jsonb and public.iso_date_or_null(v -> 'on') is null) then
      return false;
    end if;
  end loop;
  return true;
end
$$;

-- Structured steps, when the source has them: [{kind, repeats?, distance_m?, duration_s?, target?}].
create function public.planned_effort_steps_valid(p jsonb)
returns boolean language plpgsql immutable set search_path = public, pg_temp
as $$
declare
  v jsonb;
  k text;
begin
  if p is null then return true; end if;
  if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between 1 and 60 then return false; end if;
  for v in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(v) <> 'object' or v - 'kind' - 'repeats' - 'distance_m' - 'duration_s' - 'target' <> '{}'::jsonb
       or coalesce(v ->> 'kind', '') not in ('warm_up', 'work', 'recovery', 'cool_down', 'strides', 'other') then
      return false;
    end if;
    foreach k in array array['repeats', 'distance_m', 'duration_s'] loop
      if coalesce(v -> k, 'null'::jsonb) <> 'null'::jsonb
         and (jsonb_typeof(v -> k) <> 'number' or (v ->> k)::numeric <= 0 or (v ->> k)::numeric > 200000) then
        return false;
      end if;
    end loop;
    if coalesce(v -> 'target', 'null'::jsonb) <> 'null'::jsonb
       and (jsonb_typeof(v -> 'target') <> 'string' or not public.plain_line(v ->> 'target', 200)) then
      return false;
    end if;
  end loop;
  return true;
end
$$;

-- 2. TABLES ----------------------------------------------------------------------------
create table public.external_plans (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  modality          text not null default 'running' constraint external_plans_modality check (modality in ('running')),
  source_kind       text not null constraint external_plans_source_kind check (source_kind in ('coach_screenshot', 'coach_text', 'fit_workouts')),
  source_label      text not null constraint external_plans_source_label check (public.plain_line(source_label, 80)),
  covers_from       date not null,
  covers_to         date not null,
  -- Set by the trigger: 1, 2, 3 per athlete and modality.
  revision          int not null,
  -- The draft this one corrects. Only ever a draft: what a CONFIRMED revision
  -- replaces follows from revision and effective_from.
  supersedes        uuid,
  source_ref        text constraint external_plans_source_ref check (source_ref is null or source_ref ~ '^[0-9a-f]{64}$'),
  unreadable        jsonb not null default '[]'::jsonb constraint external_plans_unreadable check (public.external_plan_unreadable_valid(unreadable)),
  proposed_by       text not null constraint external_plans_proposed_by check (proposed_by in ('athlete', 'coach')),
  state_doc_sha256  text,
  state_version     int,
  prompt_version    text,
  model_id          text,
  created_at        timestamptz not null default now(),
  confirmed_at      timestamptz,
  -- Set on confirming: the first day this revision speaks for.
  effective_from    date,
  dismissed_at      timestamptz,
  withdrawn_at      timestamptz,
  -- The athlete's day of withdrawing: sessions from it on are hidden.
  withdrawn_on      date,
  constraint external_plans_id_user unique (id, user_id),
  constraint external_plans_revision unique (user_id, modality, revision),
  constraint external_plans_one_successor unique (supersedes),
  constraint external_plans_supersedes_fkey foreign key (supersedes, user_id) references public.external_plans (id, user_id),
  constraint external_plans_window check (covers_to between covers_from and covers_from + 370),
  constraint external_plans_states check (
    (confirmed_at is null) = (effective_from is null) and (withdrawn_at is null) = (withdrawn_on is null)
    and (confirmed_at is null or dismissed_at is null) and (withdrawn_at is null or confirmed_at is not null)),
  constraint external_plans_athlete_provenance check (
    proposed_by <> 'athlete' or num_nonnulls(state_doc_sha256, state_version, prompt_version, model_id) = 0),
  constraint external_plans_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  constraint external_plans_prompt_version check (prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  constraint external_plans_model_id check (model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$')
);
comment on table public.external_plans is
  'ST-53: a human running coach''s plan, one row per imported revision. Fixed once written; a server-written row is a draft '
  'until the athlete confirms it in their own session. Read what is in force through v_external_plan_sessions.';

create table public.planned_efforts (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  -- Not null until the engine drafts runs of its own.
  external_plan_id  uuid not null,
  planned_on        date not null,
  position          smallint not null constraint planned_efforts_position check (position between 0 and 9),
  title             text not null constraint planned_efforts_title check (public.plain_line(title, 80)),
  description       text constraint planned_efforts_description check (description is null or char_length(btrim(description)) between 1 and 1000),
  distance_km       numeric(6, 2) constraint planned_efforts_distance check (distance_km is null or (distance_km > 0 and distance_km <= 500)),
  duration_min      numeric(6, 1) constraint planned_efforts_duration check (duration_min is null or (duration_min > 0 and duration_min <= 6000)),
  -- The target as the source gives it ("4:30/km", "RPE 7"), never converted.
  target            text constraint planned_efforts_target check (target is null or public.plain_line(target, 200)),
  steps             jsonb constraint planned_efforts_steps check (public.planned_effort_steps_valid(steps)),
  -- Only what the source calls it. Empty: it did not say.
  source_labels     text[] not null default '{}' constraint planned_efforts_source_labels check (
                      source_labels <@ array['key', 'long', 'easy', 'recovery', 'race'] and cardinality(source_labels) <= 5
                      and array_position(source_labels, null) is null),
  created_at        timestamptz not null default now(),
  constraint planned_efforts_plan_fkey foreign key (external_plan_id, user_id) references public.external_plans (id, user_id) on delete cascade,
  constraint planned_efforts_place unique (external_plan_id, planned_on, position)
);
create index planned_efforts_user_day on public.planned_efforts (user_id, planned_on);
create index planned_efforts_plan_user on public.planned_efforts (external_plan_id, user_id);
create index external_plans_supersedes_user on public.external_plans (supersedes, user_id);
comment on table public.planned_efforts is
  'Planned runs. Each belongs to an external_plans revision and is fixed with it (ST-53). Read v_external_plan_sessions: '
  'a row here may be a draft''s, a replaced revision''s or a withdrawn plan''s.';

create function public.guard_external_plan()
returns trigger language plpgsql set search_path = public, pg_temp
as $$
declare
  v_waiting public.external_plans%rowtype;
  v_today date := (now() at time zone public.app_tz(new.user_id))::date;
begin
  perform pg_advisory_xact_lock(hashtextextended('external_plans:' || new.user_id::text, 0));
  if tg_op = 'INSERT' then
    if num_nonnulls(new.confirmed_at, new.dismissed_at, new.withdrawn_at, new.effective_from, new.withdrawn_on) > 0 then
      raise exception 'an external plan lands as a draft' using errcode = '23514';
    end if;
    if new.proposed_by = 'athlete' and (auth.uid() is null or auth.uid() <> new.user_id) then
      raise exception 'only the athlete writes as the athlete' using errcode = '42501';
    end if;
    select * into v_waiting from external_plans p
     where p.user_id = new.user_id and p.modality = new.modality and p.confirmed_at is null and p.dismissed_at is null
       and not exists (select 1 from external_plans n where n.supersedes = p.id);
    if new.supersedes is distinct from v_waiting.id then
      raise exception '%', case when v_waiting.id is null then 'that draft is no longer waiting' else 'a draft plan is already waiting for the athlete' end
        using errcode = '23514';
    end if;
    if new.proposed_by <> 'athlete' and v_waiting.proposed_by = 'athlete' then
      raise exception 'the athlete corrected that draft; it is theirs to confirm or dismiss' using errcode = '23514';
    end if;
    new.created_at := now();
    select coalesce(max(p.revision), 0) + 1 into new.revision from external_plans p where p.user_id = new.user_id and p.modality = new.modality;
    return new;
  end if;

  if to_jsonb(new) - array['confirmed_at', 'effective_from', 'dismissed_at', 'withdrawn_at', 'withdrawn_on']
     is distinct from to_jsonb(old) - array['confirmed_at', 'effective_from', 'dismissed_at', 'withdrawn_at', 'withdrawn_on'] then
    raise exception 'an external plan is fixed as written; import a new revision' using errcode = '23514';
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws an external plan' using errcode = '42501';
  end if;
  if old.confirmed_at is null and old.dismissed_at is null and new.withdrawn_at is null
     and num_nonnulls(new.confirmed_at, new.dismissed_at) = 1 then
    if exists (select 1 from external_plans n where n.supersedes = old.id) then
      raise exception 'that draft was replaced by a newer one' using errcode = '23514';
    end if;
    if new.dismissed_at is not null then
      new.dismissed_at := now();
      return new;
    end if;
    if new.covers_to < v_today then
      raise exception 'that plan is already over' using errcode = '23514';
    end if;
    new.confirmed_at := now();
    -- From today when an earlier revision spoke for its first days, so what was
    -- planned then stays; otherwise all of it.
    new.effective_from := case when new.covers_from < v_today and exists (
        select 1 from external_plans p where p.user_id = new.user_id and p.modality = new.modality
           and p.confirmed_at is not null and p.covers_to >= new.covers_from)
      then v_today else new.covers_from end;
    return new;
  end if;
  if old.confirmed_at is not null and old.withdrawn_at is null and new.withdrawn_at is not null
     and (new.confirmed_at, new.effective_from, new.dismissed_at) is not distinct from (old.confirmed_at, old.effective_from, old.dismissed_at) then
    if exists (select 1 from external_plans p where p.user_id = old.user_id and p.modality = old.modality
                  and p.confirmed_at is not null and p.revision > old.revision) then
      raise exception 'a newer revision is live; withdraw that one' using errcode = '23514';
    end if;
    new.withdrawn_at := now();
    new.withdrawn_on := v_today;
    return new;
  end if;
  raise exception 'that external plan was already decided' using errcode = '23514';
end
$$;

-- A session is written with its plan and never after: same transaction, which is
-- what created_at = now() says (the plan's own trigger stamps it).
create function public.guard_planned_effort()
returns trigger language plpgsql set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    raise exception 'a planned session is fixed as written; import a new revision' using errcode = '23514';
  end if;
  new.created_at := now();
  if not exists (select 1 from external_plans p where p.id = new.external_plan_id and p.user_id = new.user_id
                    and p.created_at = now() and p.confirmed_at is null and new.planned_on between p.covers_from and p.covers_to) then
    raise exception 'a session is written with its plan, on a day the plan covers' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger external_plans_guard before insert or update on public.external_plans
  for each row execute function public.guard_external_plan();
create trigger planned_efforts_guard before insert or update on public.planned_efforts
  for each row execute function public.guard_planned_effort();
revoke all on function public.guard_external_plan(), public.guard_planned_effort() from public, anon, authenticated;

alter table public.external_plans enable row level security;
alter table public.planned_efforts enable row level security;
create policy external_plans_select on public.external_plans for select to authenticated using (user_id = (select auth.uid()));
create policy external_plans_insert on public.external_plans for insert to app_mutator with check (user_id = (select auth.uid()));
create policy external_plans_update on public.external_plans for update to app_mutator
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy planned_efforts_select on public.planned_efforts for select to authenticated using (user_id = (select auth.uid()));
create policy planned_efforts_insert on public.planned_efforts for insert to app_mutator with check (user_id = (select auth.uid()));
revoke all on public.external_plans, public.planned_efforts from anon, authenticated, service_role;
grant select on public.external_plans, public.planned_efforts to authenticated;
grant select, insert on public.external_plans, public.planned_efforts to service_role;

-- 3. WHAT IS IN FORCE ------------------------------------------------------------------
-- For each day, the newest confirmed revision that speaks for it. Withdrawing hides
-- every session from that day on, whichever revision it came from, and keeps the past.
create view public.v_external_plan_sessions with (security_invoker = true) as
select e.id as planned_effort_id, e.user_id, p.id as external_plan_id, p.modality, p.source_label, p.source_kind, p.revision,
       p.confirmed_at, e.planned_on, e.position, e.title, e.description, e.distance_km, e.duration_min, e.target, e.steps, e.source_labels
  from public.planned_efforts e
  join public.external_plans p on p.id = e.external_plan_id and p.user_id = e.user_id
 where p.confirmed_at is not null and e.planned_on >= p.effective_from
   and not exists (select 1 from public.external_plans n
                    where n.user_id = p.user_id and n.modality = p.modality and n.confirmed_at is not null
                      and n.revision > p.revision and n.effective_from <= e.planned_on)
   and not exists (select 1 from public.external_plans w
                    where w.user_id = p.user_id and w.modality = p.modality and w.withdrawn_on is not null
                      and w.revision >= p.revision and w.withdrawn_on <= e.planned_on);
revoke all on public.v_external_plan_sessions from public, anon, authenticated, service_role;
grant select on public.v_external_plan_sessions to authenticated, service_role;

-- 4. WHAT THE RULES SAY ABOUT IT -------------------------------------------------------
-- Warnings only, computed on read: the plan is the coach's, and tomorrow's longest run
-- changes the answer. Races are outside the spike cap, as everywhere.
create function public.external_plan_warnings(p_plan_id uuid)
returns jsonb language plpgsql stable set search_path = public, pg_temp
as $$
declare
  v_plan public.external_plans%rowtype;
  v_today date;
  v_days int;
  v_out jsonb := '[]'::jsonb;
  v_v jsonb;
  s record;
  c_ask constant text := ' It is your coach''s plan and stays as written; talk to them about it.';
begin
  select * into v_plan from external_plans where id = p_plan_id;
  if not found then
    raise exception 'no such external plan' using errcode = 'P0002';
  end if;
  perform public.guardrail_assert_caller(v_plan.user_id);
  v_today := public.guardrail_today(v_plan.user_id);
  v_days := public.guardrail_param(v_plan.user_id, 'spike_cap', 'window_days')::int;
  for v_v in select x.value from jsonb_array_elements(public.guardrail_safety(v_plan.user_id, v_today) -> 'verdicts') x
              where x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever') loop
    v_out := v_out || (v_v || jsonb_build_object('outcome', 'warn', 'reason', (v_v ->> 'reason') || ' Talk to your running coach before the next run.'));
  end loop;
  for s in
    with run as (
      select r.run_on as on_day, r.km, r.minutes from public.guardrail_runs(v_plan.user_id, v_today - v_days, v_today) r
      union all
      select e.planned_on, e.distance_km, e.duration_min from planned_efforts e
       where e.external_plan_id = p_plan_id and e.planned_on >= v_today and not e.source_labels && array['race']
    )
    select e.planned_on, e.title, e.distance_km, e.duration_min, b.km, b.minutes
      from planned_efforts e
      cross join lateral (select max(r.km) as km, max(r.minutes) as minutes from run r
                           where r.on_day >= e.planned_on - v_days and r.on_day < e.planned_on) b
     where e.external_plan_id = p_plan_id and e.planned_on >= v_today and not e.source_labels && array['race']
     order by e.planned_on, e.position
  loop
    foreach v_v in array array[
      public.gr_spike_cap('distance', s.distance_km, s.km, public.guardrail_param(v_plan.user_id, 'spike_cap', 'ratio'),
                          public.guardrail_param(v_plan.user_id, 'spike_cap.floor', 'km')),
      public.gr_spike_cap('duration', s.duration_min, s.minutes, public.guardrail_param(v_plan.user_id, 'spike_cap.duration', 'ratio'),
                          public.guardrail_param(v_plan.user_id, 'spike_cap.floor', 'min'))] loop
      if v_v ->> 'outcome' <> 'ok' then
        v_out := v_out || (v_v || jsonb_build_object('outcome', 'warn', 'downgraded_from', v_v ->> 'outcome',
          'reason', (v_v ->> 'reason') || c_ask, 'planned_on', s.planned_on, 'title', s.title));
      end if;
    end loop;
  end loop;
  return v_out;
end
$$;
comment on function public.external_plan_warnings(uuid) is
  'ST-53: what the guardrails say about a running coach''s plan, now. Every outcome is warn: the plan is never refused or changed.';

-- 5. WRITING A DRAFT -------------------------------------------------------------------
-- p_plan: {source_kind, source_label, covers_from, covers_to, source_ref?, unreadable?, supersedes?}
-- p_sessions: [{planned_on, title, description?, distance_km?, duration_min?, target?, steps?, source_labels?}], in order.
create function public.write_external_plan(p_id uuid, p_user uuid, p_by text, p_plan jsonb, p_sessions jsonb,
  p_state_doc_sha256 text, p_state_version int, p_prompt_version text, p_model_id text)
returns jsonb language plpgsql set search_path = public, pg_temp
as $$
declare
  v_key text;
  v_rev int;
begin
  if jsonb_typeof(p_plan) is distinct from 'object' or jsonb_typeof(p_sessions) is distinct from 'array'
     or jsonb_array_length(p_sessions) not between 1 and 400 then
    raise exception 'a plan is an object with 1 to 400 sessions' using errcode = '22023';
  end if;
  select k into v_key from jsonb_object_keys(p_plan) k
   where k <> all (array['source_kind', 'source_label', 'covers_from', 'covers_to', 'source_ref', 'unreadable', 'supersedes']) limit 1;
  if v_key is null then
    select k into v_key from jsonb_array_elements(p_sessions) s, lateral jsonb_object_keys(s.value) k
     where k <> all (array['planned_on', 'title', 'description', 'distance_km', 'duration_min', 'target', 'steps', 'source_labels']) limit 1;
  end if;
  if v_key is not null then
    raise exception 'unknown field %', v_key using errcode = '22023';
  end if;
  if public.iso_date_or_null(p_plan -> 'covers_from') is null or public.iso_date_or_null(p_plan -> 'covers_to') is null
     or exists (select 1 from jsonb_array_elements(p_sessions) s where public.iso_date_or_null(s.value -> 'planned_on') is null) then
    raise exception 'dates are YYYY-MM-DD' using errcode = '22023';
  end if;
  insert into external_plans (id, user_id, source_kind, source_label, covers_from, covers_to, supersedes, source_ref, unreadable,
                              proposed_by, state_doc_sha256, state_version, prompt_version, model_id)
  values (p_id, p_user, p_plan ->> 'source_kind', btrim(p_plan ->> 'source_label'), (p_plan ->> 'covers_from')::date, (p_plan ->> 'covers_to')::date,
          (p_plan ->> 'supersedes')::uuid, p_plan ->> 'source_ref', coalesce(nullif(p_plan -> 'unreadable', 'null'::jsonb), '[]'::jsonb),
          p_by, p_state_doc_sha256, p_state_version, p_prompt_version, p_model_id)
  returning revision into v_rev;
  insert into planned_efforts (user_id, external_plan_id, planned_on, position, title, description, distance_km, duration_min, target, steps, source_labels)
  select p_user, p_id, (s.value ->> 'planned_on')::date,
         row_number() over (partition by s.value ->> 'planned_on' order by s.n) - 1,
         btrim(s.value ->> 'title'), nullif(btrim(s.value ->> 'description'), ''), (s.value ->> 'distance_km')::numeric, (s.value ->> 'duration_min')::numeric,
         nullif(btrim(s.value ->> 'target'), ''), nullif(s.value -> 'steps', 'null'::jsonb),
         case when jsonb_typeof(s.value -> 'source_labels') = 'array'
              then array(select distinct l from jsonb_array_elements_text(s.value -> 'source_labels') l order by l) else '{}' end
    from jsonb_array_elements(p_sessions) with ordinality s(value, n);
  return jsonb_build_object('id', p_id, 'revision', v_rev, 'sessions', jsonb_array_length(p_sessions));
end
$$;
comment on function public.write_external_plan(uuid, uuid, text, jsonb, jsonb, text, int, text, text) is
  'ST-53: writes one draft revision and its sessions, or nothing. Confirms nothing.';

do $$
declare
  f text;
begin
  foreach f in array array['plain_line(text, int)', 'external_plan_unreadable_valid(jsonb)', 'planned_effort_steps_valid(jsonb)',
      'write_external_plan(uuid, uuid, text, jsonb, jsonb, text, int, text, text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role, app_mutator', f);
  end loop;
end
$$;
revoke all on function public.external_plan_warnings(uuid) from public, anon;
grant execute on function public.external_plan_warnings(uuid) to authenticated, service_role;

-- 6. THE ATHLETE'S MUTATIONS -----------------------------------------------------------
-- All online: each changes what is planned from "today", so an answer given offline and
-- applied next week would mean something else.
grant create on schema mutations to app_mutator;
grant select, insert, update on public.external_plans to app_mutator;
grant select, insert on public.planned_efforts to app_mutator;

-- args: {id, supersedes, source_label, covers_from, covers_to, sessions, unreadable?}
create function mutations.correct_external_plan_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_old public.external_plans%rowtype;
begin
  perform mutations.check_keys(p_args, array['id', 'supersedes', 'source_label', 'covers_from', 'covers_to', 'sessions'], array['unreadable']);
  v_id := mutations.arg_uuid(p_args, 'id');
  if exists (select 1 from public.external_plans p where p.id = v_id and p.user_id = auth.uid()) then
    return jsonb_build_object('id', v_id, 'created', false);
  end if;
  select * into v_old from public.external_plans p where p.id = mutations.arg_uuid(p_args, 'supersedes') and p.user_id = auth.uid();
  if not found then
    perform mutations.parent_missing('external plan');
  end if;
  begin
    return public.write_external_plan(v_id, auth.uid(), 'athlete',
      jsonb_strip_nulls(jsonb_build_object('source_kind', v_old.source_kind, 'source_ref', v_old.source_ref, 'supersedes', v_old.id))
        || (p_args - 'id' - 'supersedes' - 'sessions'), p_args -> 'sessions', null, null, null, null)
      || jsonb_build_object('created', true);
  exception
    when check_violation or invalid_parameter_value or not_null_violation or invalid_text_representation
         or numeric_value_out_of_range or unique_violation then
      raise exception using errcode = 'MRREJ', message = 'external_plan_refused', detail = sqlerrm;
  end;
end
$$;

create function mutations.decide_external_plan(p_args jsonb, p_to text)
returns jsonb language plpgsql set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_row public.external_plans%rowtype;
begin
  perform mutations.check_keys(p_args, array['id'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  select * into v_row from public.external_plans p where p.id = v_id and p.user_id = auth.uid() for update;
  if not found then
    perform mutations.parent_missing('external plan');
  end if;
  -- Said twice is said once.
  if (p_to = 'confirmed' and v_row.confirmed_at is not null and v_row.withdrawn_at is null)
     or (p_to = 'dismissed' and v_row.dismissed_at is not null) or (p_to = 'withdrawn' and v_row.withdrawn_at is not null) then
    return jsonb_build_object('id', v_id, 'state', p_to);
  end if;
  begin
    if p_to = 'withdrawn' and v_row.confirmed_at is null then
      raise exception 'that plan was never confirmed' using errcode = '23514';
    elsif p_to = 'withdrawn' then
      update public.external_plans p set withdrawn_at = now() where p.id = v_id;
    elsif v_row.confirmed_at is not null or v_row.dismissed_at is not null then
      raise exception 'that external plan was already decided' using errcode = '23514';
    elsif p_to = 'confirmed' then
      update public.external_plans p set confirmed_at = now() where p.id = v_id;
    else
      update public.external_plans p set dismissed_at = now() where p.id = v_id;
    end if;
  exception when check_violation then
    raise exception using errcode = 'MRREJ', message = 'external_plan_refused', detail = sqlerrm;
  end;
  return jsonb_build_object('id', v_id, 'state', p_to);
end
$$;
create function mutations.confirm_external_plan_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_external_plan(p_args, 'confirmed') $$;
create function mutations.dismiss_external_plan_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_external_plan(p_args, 'dismissed') $$;
create function mutations.withdraw_external_plan_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language sql security definer set search_path = pg_catalog, pg_temp
as $$ select mutations.decide_external_plan(p_args, 'withdrawn') $$;

do $$
declare
  f text;
begin
  foreach f in array array['mutations.correct_external_plan_v1(uuid, jsonb)', 'mutations.decide_external_plan(jsonb, text)',
      'mutations.confirm_external_plan_v1(uuid, jsonb)', 'mutations.dismiss_external_plan_v1(uuid, jsonb)',
      'mutations.withdraw_external_plan_v1(uuid, jsonb)'] loop
    execute format('alter function %s owner to app_mutator', f);
    execute format('revoke all on function %s from public', f);
  end loop;
end
$$;
insert into public.mutation_versions (name, min_version, max_version, mode) values
  ('correct_external_plan', 1, 1, 'online'), ('confirm_external_plan', 1, 1, 'online'),
  ('dismiss_external_plan', 1, 1, 'online'), ('withdraw_external_plan', 1, 1, 'online');
revoke create on schema mutations from app_mutator;

-- 7. STRENGTH IS DRAFTED AROUND IT -----------------------------------------------------
-- The live body (20261207060200) plus the plan's key, long and race sessions beside races.
CREATE OR REPLACE FUNCTION public.guardrail_check_program(p_user uuid, p_days jsonb, p_human_coach boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_today date;
  v_day jsonb;
  v_date date;
  v_race record;
  v_near record;
  v_sets numeric;
  v_work numeric;
  v_out jsonb := '[]'::jsonb;
  v_one jsonb[];
  v_v jsonb;
  v_lead text;
  v_safety jsonb;
  v_lifting jsonb;
  v_gap int;
  v_max numeric;
begin
  perform public.guardrail_assert_caller(p_user);
  v_today := public.guardrail_today(p_user);
  select tp.lead into v_lead from training_plans tp
   where tp.user_id = p_user and tp.superseded_at is null limit 1;
  v_lead := coalesce(v_lead, 'balanced');
  v_max := public.guardrail_param(p_user, 'concurrent.race_week', 'maintenance_max_sets');
  for v_day in select value from jsonb_array_elements(coalesce(p_days, '[]')) loop
    v_date := public.iso_date_or_null(v_day -> 'scheduled_date');
    continue when v_date is null or v_date < v_today;
    v_one := '{}';

    select coalesce(sum(coalesce((rx.value ->> 'sets')::numeric, 1)), 0),
           coalesce(sum(coalesce((rx.value ->> 'sets')::numeric, 1)) filter (
             where x.primary_muscles && array['quadriceps', 'hamstrings', 'glutes', 'calves', 'adductors', 'abductors']), 0)
      into v_work, v_sets
      from jsonb_array_elements(coalesce(v_day -> 'prescriptions', '[]')) rx
      join exercises x on x.id = rx.value ->> 'exercise_id'
     where (x.source <> 'custom'
            or exists (select 1 from exercise_owners o where o.exercise_id = x.id and o.user_id = p_user))
       and coalesce(rx.value ->> 'set_type', 'working') = 'working';

    -- Race week.
    select e.name, e.event_on into v_race from events e
     where e.user_id = p_user and e.kind = 'race' and e.priority = 'A' and e.discarded_at is null
       and e.event_on >= v_date
     order by e.event_on limit 1;
    if v_race.event_on is not null then
      v_one := v_one || (public.gr_race_week_lower_body(v_race.event_on - v_date, v_sets,
               public.guardrail_param(p_user, 'concurrent.race_week', 'lower_body_free_days'),
               public.guardrail_param(p_user, 'concurrent.race_week', 'maintenance_max_sets'))
             || jsonb_build_object('scheduled_date', v_date, 'event', v_race.name));
    end if;

    -- Pain in lifting, on a lifting day soon enough for the report to matter.
    if v_work > 0 and v_date <= v_today + 7 then
      if v_safety is null then v_safety := public.guardrail_safety(p_user, v_today); end if;
      v_lifting := v_safety -> 'lifting';
      if v_lifting is not null and v_lifting <> 'null'::jsonb and v_lifting ->> 'outcome' in ('block', 'warn') then
        v_one := v_one || (v_lifting || jsonb_build_object('scheduled_date', v_date));
      end if;
    end if;

    -- Concurrent training around races (a race is a key run).
    if v_sets > v_max then
      for v_near in
        select e.name::text as name, e.event_on, true as race from events e
         where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null
           and e.event_on between v_date - 2 and v_date + 2
        union all
        -- ST-53: a key, long or race session of the running coach's plan is a key
        -- run too, and the fixed point: the lifting moves, never the run.
        select format('"%s" in the running plan from %s', s.title, s.source_label), s.planned_on, false
          from v_external_plan_sessions s
         where s.user_id = p_user and s.source_labels && array['key', 'long', 'race']
           and s.planned_on between v_date - 2 and v_date + 2
           and not exists (select 1 from events e where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null
                              and e.event_on = s.planned_on)
         order by 2, 1
      loop
        v_gap := v_date - v_near.event_on;
        if v_gap = 0 and not v_near.race then
          -- Neither has a time of day, and lifting hours after a key run is a
          -- normal day: say the rule, do not refuse the day.
          v_one := v_one || public.gr_verdict('concurrent.separation', 'warn',
            format('%s lower-body sets on the same day as %s: keep at least %s h between them.', v_sets, v_near.name,
                   public.guardrail_param(p_user, 'concurrent.separation', 'min_hours')),
            jsonb_build_object('scheduled_date', v_date, 'event', v_near.name));
        elsif v_gap = 0 then
          v_one := v_one || public.gr_verdict('concurrent.separation', 'block',
            format('%s lower-body sets planned on the day of %s: a planned day carries no time of day, so the 3 h separation from the race cannot be shown. Move the lower-body work.', v_sets, v_near.name),
            jsonb_build_object('scheduled_date', v_date, 'event', v_near.name));
        else
          v_one := v_one || (public.gr_concurrent_interference(v_lead, 'key'::text, true,
            (sign(v_gap) * (abs(v_gap) * 24 - 12))::numeric,
            public.guardrail_param(p_user, 'concurrent.interference', 'hours'))
            || jsonb_build_object('scheduled_date', v_date, 'event', v_near.name));
        end if;
      end loop;
    end if;

    foreach v_v in array v_one loop
      if v_v ->> 'outcome' = 'ok' then continue; end if;
      if p_human_coach and v_v ->> 'outcome' = 'block' then
        v_v := v_v || jsonb_build_object('outcome', 'warn', 'downgraded_from', 'block',
          'reason', (v_v ->> 'reason') || ' (Your coach''s program: a warning, not a change.)');
      end if;
      v_out := v_out || v_v;
    end loop;
  end loop;
  return public.guardrail_sorted(v_out);
end
$function$;

-- 8. SYNC AND EXPORT --------------------------------------------------------------------
select sync.register('external_plans', 'my_endurance', 'owner', '{id}');
select sync.register('planned_efforts', 'my_endurance', 'owner', '{id}');
select sync.stream_changed('my_endurance', false, 'ST-53: external_plans and planned_efforts join the stream; both are new, so nothing is missing from a device');

-- The live body (20261225050000) plus the two tables.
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
    (56, 'exercise_cost_labels', array['id'],                      null,               (select count(*) from exercise_cost_labels)),
    -- ST-53: a running coach's plan, every revision, and its sessions
    (57, 'external_plans',       array['id'],                      null,               (select count(*) from external_plans)),
    (58, 'planned_efforts',      array['id'],                      null,               (select count(*) from planned_efforts))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
