-- Running intensity, part 2: anchors and the athlete's training prefs (ST-125,
-- TP-6). Branch: feat/tp6-running-intensity. Spec:
-- docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 4.2-4.5 and 8. Decision: docs/decisions.md 2026-12-08 "Running
-- intensity (TP-6, ST-125)".
--
-- STORED (new):
--   athlete_training_prefs  one row per athlete: the ONE power source CP,
--                           power zones and power domains use (spec 4.5),
--                           and the two screening opt-ins spec 8 puts in the
--                           same row (TP-12 reads them; nothing does yet).
--                           Owner select, insert and update; no delete.
--   zone_sets               the athlete's running anchors (CS with D', AeT HR,
--                           LTHR, CP with W' per power source): value, method,
--                           confidence (a function of the method), the inputs
--                           it came from, when it was measured, and who
--                           proposed it (athlete, coach or the nightly
--                           engine). The disruptions pattern: a coach or
--                           engine row is a PROPOSAL, invisible to every read
--                           of current anchors until the athlete confirms it
--                           in their own session; a row's content is fixed
--                           once written; confirming supersedes the previous
--                           live anchor of that kind (and power source);
--                           nothing is deleted.
--
-- DERIVED (views and functions, nothing stored):
--   v_zone_sets             the live confirmed anchors, with in_use (a CP of
--                           the athlete's designated source) and stale (older
--                           than 12 weeks, or a 14+ day running gap since).
--   v_zone_set_proposals    pending proposals beside the anchor they would
--                           replace.
--   gr_cs_fit, gr_cp_fit    the distance-time and work-time models over 2+
--                           efforts (least squares), pure.
--   zone_set_resolve        one entry point: an anchor, a method and its
--                           inputs -> the value, D'/W' and confidence, or a
--                           block with the reason. The MCP tool, the app and
--                           the nightly job all compute through it, so no
--                           caller copies a protocol window.
--   gr_hr_zones             HR zones with the Z2/Z3 boundary at a confirmed
--                           AeT (zones.aet_bands), else the LTHR fractions,
--                           labelled estimated.
--   zone_set_zones(uuid)    the athlete's zones from their live anchors, with
--                           the change thresholds as the soft edge.
--
-- confirm_zone_set is NOT an MCP tool. Spec 4.3 turns it off for the in-app
-- coach at the connector; here no service-role caller can confirm at all,
-- because the trigger accepts a confirmation only from the owner's own
-- session (auth.uid()), and the MCP server has none. That is stronger than a
-- connector switch and it covers Claude Desktop too: the athlete confirms in
-- the app.

-- 1. ATHLETE TRAINING PREFS ---------------------------------------------------
create table athlete_training_prefs (
  user_id                    uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  -- NULL: no power. 'native' (the watch's own running power) or 'developer'
  -- (a Connect IQ field, e.g. Stryd): activity_streams.power_source's words.
  power_source               text
    constraint athlete_training_prefs_power_source check (power_source in ('native', 'developer')),
  -- Spec 6.4 (TP-12): the screening items, and separately the menstrual and
  -- libido items. Opt-in: false until the athlete says yes.
  screening_opt_in           boolean not null default false,
  screening_sensitive_opt_in boolean not null default false,
  created_at                 timestamptz not null default now(),
  updated_at                 timestamptz not null default now()
);

comment on table athlete_training_prefs is
  'One row per athlete: the one power source CP and power zones use (NULL: no power), and the '
  'screening opt-ins (TP-12). Owner select, insert and update; no delete. Server views and the '
  'coach read it, so it is a synced server row, not a device setting.';

create or replace function guard_athlete_training_prefs()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    if (new.user_id, new.created_at) is distinct from (old.user_id, old.created_at) then
      raise exception 'whose prefs these are, and since when, is fixed' using errcode = '23514';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

revoke all on function guard_athlete_training_prefs() from public, anon, authenticated;

create trigger athlete_training_prefs_guard
  before insert or update on athlete_training_prefs
  for each row execute function guard_athlete_training_prefs();

alter table athlete_training_prefs enable row level security;
create policy athlete_training_prefs_select on athlete_training_prefs
  for select to authenticated using (user_id = (select auth.uid()));
create policy athlete_training_prefs_insert on athlete_training_prefs
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy athlete_training_prefs_update on athlete_training_prefs
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 2. ZONE SETS ----------------------------------------------------------------
--
-- One row per anchor value. Methods and their confidence are spec 4.3's table:
--
--   anchor          high            medium                    low
--   critical_speed  time_trials     training_bests            race
--   aet_hr          lab             dfa_a1, hr_drift          maf
--   lthr            tt_30min        race_effort               (none: no upper HR zones)
--   critical_power  cp_efforts      cp_bests                  (never converted between sources)
--
-- 0.90 x LTHR, the other low-confidence AeT, is not stored: it is what the
-- zones and domain reads fall back to, labelled as a default, when there is no
-- AeT row. MAF (180 - age) is a day-one AeT only, refused once an LTHR is live.
--
-- value units: m/s (critical_speed), bpm (aet_hr, lthr), W (critical_power).
create table zone_sets (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  anchor        text not null
    constraint zone_sets_anchor check (anchor in ('critical_speed', 'aet_hr', 'lthr', 'critical_power')),
  method        text not null,
  confidence    text generated always as (case method
                  when 'time_trials' then 'high' when 'lab' then 'high'
                  when 'tt_30min' then 'high' when 'cp_efforts' then 'high'
                  when 'training_bests' then 'medium' when 'dfa_a1' then 'medium'
                  when 'hr_drift' then 'medium' when 'race_effort' then 'medium'
                  when 'cp_bests' then 'medium'
                  else 'low' end) stored,
  value         numeric(7, 3) not null,
  d_prime_m     numeric(7, 1) constraint zone_sets_d_prime_range check (d_prime_m is null or d_prime_m between 0 and 2000),
  w_prime_j     numeric(8, 0) constraint zone_sets_w_prime_range check (w_prime_j is null or w_prime_j between 0 and 100000),
  -- critical_power only: whose watts. Never two sources in one CP.
  power_source  text constraint zone_sets_power_source_word check (power_source in ('native', 'developer')),
  -- The day of the test, or of the latest effort the value rests on (the
  -- athlete's local date). Staleness is counted from it.
  measured_on   date not null,
  -- What the value came from: trials, efforts, the protocol, supporting runs.
  -- A frozen snapshot, never a current metric.
  inputs        jsonb not null default '{}'::jsonb
    constraint zone_sets_inputs_shape check (jsonb_typeof(inputs) = 'object' and pg_column_size(inputs) <= 16384),
  note          text constraint zone_sets_note_len check (note is null or char_length(note) between 1 and 500),
  proposed_by   text not null default 'athlete'
    constraint zone_sets_proposed_by check (proposed_by in ('athlete', 'coach', 'engine')),
  created_at    timestamptz not null default now(),
  confirmed_at  timestamptz default now(),
  confirmed_by  uuid,
  dismissed_at  timestamptz,
  superseded_at timestamptz,
  constraint zone_sets_method check (
       (anchor = 'critical_speed' and method in ('time_trials', 'training_bests', 'race'))
    or (anchor = 'aet_hr' and method in ('lab', 'dfa_a1', 'hr_drift', 'maf'))
    or (anchor = 'lthr' and method in ('tt_30min', 'race_effort'))
    or (anchor = 'critical_power' and method in ('cp_efforts', 'cp_bests'))),
  constraint zone_sets_value_range check (case anchor
    when 'critical_speed' then value between 1 and 8
    when 'critical_power' then value between 50 and 800
    else value between 80 and 230 end),
  constraint zone_sets_power_source check ((anchor = 'critical_power') = (power_source is not null)),
  constraint zone_sets_d_prime check (d_prime_m is null or anchor = 'critical_speed'),
  constraint zone_sets_w_prime check (w_prime_j is null or anchor = 'critical_power'),
  constraint zone_sets_athlete_confirmed check (proposed_by <> 'athlete' or confirmed_at is not null),
  constraint zone_sets_confirmed_xor_dismissed check (confirmed_at is null or dismissed_at is null),
  constraint zone_sets_superseded_confirmed check (superseded_at is null or confirmed_at is not null)
);

comment on table zone_sets is
  'Running anchors (CS and D'', AeT HR, LTHR, CP and W'' per power source) with method, '
  'confidence, inputs and when measured. A coach or engine row is a PROPOSAL until the '
  'athlete confirms it in their own session; v_zone_sets reads live confirmed rows only. '
  'Content fixed once written; confirming supersedes; no delete policy.';

-- Leading user_id covers the auth.users foreign key (advisor lint).
create index idx_zone_sets_user on zone_sets (user_id, anchor, created_at desc);
-- One live anchor per kind, and per power source for CP.
create unique index idx_zone_sets_live on zone_sets (user_id, anchor, coalesce(power_source, ''))
  where confirmed_at is not null and superseded_at is null;

-- Is a live LTHR on record? MAF is for day one, when none exists.
create or replace function zone_set_refuse_maf_after_lthr(p_user uuid, p_method text)
returns void
language plpgsql
stable
set search_path = public, pg_temp
as $$
begin
  if p_method = 'maf' and exists (
       select 1 from zone_sets z
        where z.user_id = p_user and z.anchor = 'lthr'
          and z.confirmed_at is not null and z.superseded_at is null) then
    raise exception 'MAF (180 - age) is a day-one AeT, for when there is no LTHR; this athlete has one'
      using errcode = '23514',
            hint = 'Use the LTHR-based default (0.90 x LTHR, shown as estimated) or a measured AeT.';
  end if;
end;
$$;

-- Called from the guard below, which runs as the writer (the athlete, or the
-- service role proposing), so both execute it. It only reads zone_sets.
revoke all on function zone_set_refuse_maf_after_lthr(uuid, text) from public, anon;
grant execute on function zone_set_refuse_maf_after_lthr(uuid, text) to authenticated, service_role;

create or replace function guard_zone_set()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by <> 'athlete' and (new.confirmed_at is not null or new.dismissed_at is not null
                                         or new.superseded_at is not null) then
      raise exception 'a % proposal lands unconfirmed', new.proposed_by
        using errcode = '23514', hint = 'Only the athlete confirms a zone set, in the app.';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'a zone set is written live or pending; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    if new.measured_on > (now() at time zone public.app_tz(new.user_id))::date then
      raise exception 'a zone set cannot be measured in the future (%)', new.measured_on
        using errcode = '23514';
    end if;
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed zone set'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
      -- The new anchor replaces the live one of its kind (and power source).
      -- One confirmation at a time per athlete: held to commit, and the
      -- update takes its snapshot after the lock, so it sees the first.
      perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
      update zone_sets o
         set superseded_at = now()
       where o.user_id = new.user_id and o.anchor = new.anchor
         and o.power_source is not distinct from new.power_source
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  -- UPDATE. What was proposed or recorded is fixed: a revision is a new row.
  if (new.id, new.user_id, new.anchor, new.method, new.value, new.d_prime_m, new.w_prime_j,
      new.power_source, new.measured_on, new.inputs, new.note, new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.anchor, old.method, old.value, old.d_prime_m, old.w_prime_j,
      old.power_source, old.measured_on, old.inputs, old.note, old.proposed_by, old.created_at) then
    raise exception 'a zone set is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded zone set is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws a zone set'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    -- Live: the only move is to withdraw it (superseded with no successor) or
    -- to be superseded by the athlete's next confirmation.
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed zone set stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
    end if;
    return new;
  end if;

  -- Pending proposal: confirmed or dismissed as written.
  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    new.confirmed_at := now();
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
    update zone_sets o
       set superseded_at = now()
     where o.user_id = new.user_id and o.anchor = new.anchor
       and o.power_source is not distinct from new.power_source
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

revoke all on function guard_zone_set() from public, anon, authenticated;

create trigger zone_sets_guard
  before insert or update on zone_sets
  for each row execute function guard_zone_set();

-- Lock order (the activity_annotations reasoning): a confirmation of a
-- pending row is an UPDATE, so its row is locked before the row trigger runs;
-- taking the athlete lock once per statement, before any row is touched, puts
-- every athlete write in one order (athlete lock, then rows). The service role
-- only ever inserts proposals, which supersede nothing, so it takes no lock.
create or replace function lock_zone_set_writer()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || auth.uid()::text, 0));
  end if;
  return null;
end;
$$;

revoke all on function lock_zone_set_writer() from public, anon, authenticated;

create trigger zone_sets_writer_lock
  before insert or update on zone_sets
  for each statement execute function lock_zone_set_writer();

alter table zone_sets enable row level security;
create policy zone_sets_select on zone_sets
  for select to authenticated using (user_id = (select auth.uid()));
create policy zone_sets_insert on zone_sets
  for insert to authenticated with check (user_id = (select auth.uid()) and proposed_by = 'athlete');
create policy zone_sets_update on zone_sets
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 3. THE OPEN-PROPOSAL CAP (ST-183) GAINS zone_sets ----------------------------
--
-- A coach steered by injected text, or a nightly job gone wrong, could
-- otherwise leave cards without end. Eight waiting per athlete: the four
-- anchors, a proposal and a revision each. The nightly job never adds a
-- second waiting proposal for an anchor (section 4 of the next migration), so
-- it alone stays at four. Body from the live definition (20261208080000,
-- not replaced since), with one branch added.
create or replace function public.cap_open_proposals()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_cap  int;
  v_open int;
  v_live uuid;
  v_what text;
begin
  if new.confirmed_at is not null or new.dismissed_at is not null then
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
$$;

revoke all on function public.cap_open_proposals() from public, anon, authenticated;

comment on function public.cap_open_proposals() is
  'BEFORE INSERT on season_proposals, symptom_episodes, disruptions and zone_sets: refuses a new '
  'PENDING row (54000) once the athlete has 5 season drafts against the live plan, 10 injury or '
  'disruption proposals, or 8 zone set proposals waiting. Confirmed rows are never counted or '
  'refused. ST-183; zone_sets TP-6.';

create trigger zone_sets_open_cap
  before insert on zone_sets
  for each row execute function public.cap_open_proposals();

-- 4. THE MODELS: CS FROM DISTANCE-TIME, CP FROM WORK-TIME ----------------------
--
-- Least squares over two or more efforts (the 2-point case is the line through
-- both, as gr_critical_speed computes it). distance = CS x t + D' and
-- work = CP x t + W'. A fit with a non-positive slope or a negative intercept
-- does not describe an athlete (the longer effort must be the slower one) and
-- is refused, never clamped.
create or replace function public.gr_cs_fit(p_efforts jsonb, p_min_s numeric, p_max_s numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_n int;
  v_durations int;
  v_bad int;
  v_cs numeric;
  v_dp numeric;
begin
  if jsonb_typeof(p_efforts) is distinct from 'array' or jsonb_array_length(p_efforts) < 2 then
    return public.gr_verdict('zones.critical_speed', 'block', 'Critical speed needs at least two efforts.');
  end if;
  select count(*),
         count(distinct (e ->> 'seconds')::numeric),
         count(*) filter (where (e ->> 'seconds')::numeric is null or (e ->> 'distance_m')::numeric is null
                            or (e ->> 'seconds')::numeric not between p_min_s and p_max_s
                            or (e ->> 'distance_m')::numeric <= 0)
    into v_n, v_durations, v_bad
    from jsonb_array_elements(p_efforts) e;
  if v_bad > 0 then
    return public.gr_verdict('zones.critical_speed', 'block',
      format('Every effort needs a distance and a duration of %s-%s s.', p_min_s, p_max_s));
  end if;
  if v_durations < 2 then
    return public.gr_verdict('zones.critical_speed', 'block', 'The efforts need at least two different durations.');
  end if;
  select regr_slope(d, t)::numeric, regr_intercept(d, t)::numeric into v_cs, v_dp
    from (select (e ->> 'distance_m')::numeric as d, (e ->> 'seconds')::numeric as t
            from jsonb_array_elements(p_efforts) e) x;
  if v_cs is null or v_cs <= 0 or v_dp < 0 then
    return public.gr_verdict('zones.critical_speed', 'block',
      'The efforts do not fit the distance-time model (a longer effort must be at a slower pace).');
  end if;
  if v_cs < 1 or v_cs > 8 then
    return public.gr_verdict('zones.critical_speed', 'block',
      format('A critical speed of %s m/s is outside 1-8 m/s; check the efforts.', round(v_cs, 3)));
  end if;
  return public.gr_verdict('zones.critical_speed', 'ok',
    format('Critical speed from %s efforts (distance-time model).', v_n),
    jsonb_build_object('cs_m_per_s', round(v_cs, 3), 'd_prime_m', round(least(v_dp, 2000), 1),
                       'cs_pace_s_per_km', round(1000 / v_cs, 1), 'efforts', v_n));
end
$$;

create or replace function public.gr_cp_fit(p_efforts jsonb, p_min_s numeric, p_max_s numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_n int;
  v_durations int;
  v_bad int;
  v_cp numeric;
  v_wp numeric;
begin
  if jsonb_typeof(p_efforts) is distinct from 'array' or jsonb_array_length(p_efforts) < 2 then
    return public.gr_verdict('zones.power', 'block', 'Critical power needs at least two efforts.');
  end if;
  select count(*),
         count(distinct (e ->> 'seconds')::numeric),
         count(*) filter (where (e ->> 'seconds')::numeric is null or (e ->> 'watts')::numeric is null
                            or (e ->> 'seconds')::numeric not between p_min_s and p_max_s
                            or (e ->> 'watts')::numeric <= 0)
    into v_n, v_durations, v_bad
    from jsonb_array_elements(p_efforts) e;
  if v_bad > 0 then
    return public.gr_verdict('zones.power', 'block',
      format('Every effort needs its average watts and a duration of %s-%s s.', p_min_s, p_max_s));
  end if;
  if v_durations < 2 then
    return public.gr_verdict('zones.power', 'block', 'The efforts need at least two different durations.');
  end if;
  select regr_slope(w, t)::numeric, regr_intercept(w, t)::numeric into v_cp, v_wp
    from (select (e ->> 'watts')::numeric * (e ->> 'seconds')::numeric as w, (e ->> 'seconds')::numeric as t
            from jsonb_array_elements(p_efforts) e) x;
  if v_cp is null or v_cp <= 0 or v_wp < 0 then
    return public.gr_verdict('zones.power', 'block',
      'The efforts do not fit the work-time model (a longer effort must be at lower power).');
  end if;
  if v_cp < 50 or v_cp > 800 then
    return public.gr_verdict('zones.power', 'block',
      format('A critical power of %s W is outside 50-800 W; check the efforts.', round(v_cp)));
  end if;
  return public.gr_verdict('zones.power', 'ok',
    format('Critical power from %s efforts (work-time model).', v_n),
    jsonb_build_object('cp_watts', round(v_cp, 1), 'w_prime_j', round(least(v_wp, 100000)), 'efforts', v_n));
end
$$;

-- 5. ONE ENTRY POINT: ANCHOR + METHOD + INPUTS -> VALUE ---------------------------
--
-- Input shapes, by method (every number is the athlete's own measurement):
--   critical_speed time_trials     {"trials":[{"distance_m","seconds"} x2-3]}
--                                  one of short_min_s..short_max_s and one of
--                                  long_min_s..long_max_s (zones.critical_speed)
--   critical_speed race            {"efforts":[{"distance_m","seconds"} x2-3]}, 2-60 min
--   critical_speed training_bests  {"efforts":[... x3+]}, 2-15 min (the engine)
--   lthr tt_30min                  {"tt_minutes", "avg_hr_last_20"} (gr_lthr)
--   lthr race_effort               {"races":[{"minutes" 30-60, "avg_hr"} x1+]}: the median
--   aet_hr lab | dfa_a1            {"bpm"}
--   aet_hr hr_drift                {"runs":[{"start_hr","drift","minutes"} x1+]}: the
--                                  highest start HR of a run of 40+ min whose Pa:Hr
--                                  drift (percent) is under 5
--   aet_hr maf                     {"age"}: 180 - age
--   critical_power cp_efforts      {"efforts":[{"watts","seconds"} x2-3]}, 3-12 min
--   critical_power cp_bests        {"efforts":[... x3+]}, 3-12 min (the engine)
-- Returns a verdict (gr_verdict) with anchor, method, value, d_prime_m,
-- w_prime_j and confidence when ok; a block with the reason otherwise.
create or replace function public.zone_set_resolve(p_anchor text, p_method text, p_input jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_cs jsonb := public.guardrail_catalogue() -> 'zones.critical_speed' -> 'params';
  v_short_min numeric := (v_cs -> 'short_min_s' ->> 'default')::numeric;
  v_short_max numeric := (v_cs -> 'short_max_s' ->> 'default')::numeric;
  v_long_min numeric := (v_cs -> 'long_min_s' ->> 'default')::numeric;
  v_long_max numeric := (v_cs -> 'long_max_s' ->> 'default')::numeric;
  v_rule text;
  v_fit jsonb;
  v_value numeric;
  v_d_prime numeric;
  v_w_prime numeric;
  v_list jsonb;
  v_n int;
  v_x numeric;
begin
  p_input := coalesce(p_input, '{}'::jsonb);
  v_rule := case p_anchor
    when 'critical_speed' then 'zones.critical_speed'
    when 'lthr' then 'zones.lthr'
    when 'critical_power' then 'zones.power'
    when 'aet_hr' then 'zones.aet_bands'
  end;
  if v_rule is null then
    raise exception 'anchor is critical_speed, aet_hr, lthr or critical_power' using errcode = '22023';
  end if;

  case p_anchor || '/' || coalesce(p_method, '')
    when 'critical_speed/time_trials' then
      v_list := p_input -> 'trials';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from time trials needs 2 or 3 trials.');
      end if;
      if not exists (select 1 from jsonb_array_elements(v_list) e
                      where (e ->> 'seconds')::numeric between v_short_min and v_short_max)
         or not exists (select 1 from jsonb_array_elements(v_list) e
                         where (e ->> 'seconds')::numeric between v_long_min and v_long_max) then
        return public.gr_verdict(v_rule, 'block',
          format('Time trials need one of %s-%s s and one of %s-%s s.', v_short_min, v_short_max, v_long_min, v_long_max));
      end if;
      v_fit := public.gr_cs_fit(v_list, v_short_min, v_long_max);
    when 'critical_speed/race' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from a race needs the race and a second effort (2 or 3 efforts).');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 3600);
    when 'critical_speed/training_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 900);
    when 'lthr/tt_30min' then
      v_fit := public.gr_lthr((p_input ->> 'tt_minutes')::numeric, (p_input ->> 'avg_hr_last_20')::numeric);
      if v_fit ->> 'outcome' = 'ok' then v_value := (v_fit ->> 'lthr')::numeric; end if;
    when 'lthr/race_effort' then
      v_list := p_input -> 'races';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'minutes')::numeric is null or (e ->> 'minutes')::numeric not between 30 and 60
                        or (e ->> 'avg_hr')::numeric is null or (e ->> 'avg_hr')::numeric not between 100 and 230) then
        return public.gr_verdict(v_rule, 'block', 'LTHR from racing needs races of 30-60 minutes with their average HR.');
      end if;
      select round((percentile_cont(0.5) within group (order by (e ->> 'avg_hr')::numeric))::numeric)
        into v_value from jsonb_array_elements(v_list) e;
    when 'aet_hr/lab' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A lab AeT (VT1 or LT1) needs its heart rate, 80-220 bpm.');
      end if;
    when 'aet_hr/dfa_a1' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A DFA-alpha1 AeT needs the heart rate where alpha1 crossed 0.75, 80-220 bpm.');
      end if;
    when 'aet_hr/hr_drift' then
      v_list := p_input -> 'runs';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'start_hr')::numeric is null or (e ->> 'start_hr')::numeric not between 80 and 220
                        or (e ->> 'drift')::numeric is null or (e ->> 'minutes')::numeric is null) then
        return public.gr_verdict(v_rule, 'block', 'A drift test needs each run''s starting HR, its Pa:Hr drift and its minutes.');
      end if;
      select max(round((e ->> 'start_hr')::numeric)) into v_value
        from jsonb_array_elements(v_list) e
       where (e ->> 'drift')::numeric < 5 and (e ->> 'minutes')::numeric >= 40;
      if v_value is null then
        return public.gr_verdict(v_rule, 'block',
          'No run of 40+ minutes drifted under 5%: the starting HR was above AeT. Repeat the test a few beats lower.');
      end if;
    when 'aet_hr/maf' then
      v_x := (p_input ->> 'age')::numeric;
      if v_x is null or v_x not between 14 and 90 then
        return public.gr_verdict(v_rule, 'block', 'MAF needs the athlete''s age (14-90).');
      end if;
      v_value := 180 - round(v_x);
    when 'critical_power/cp_efforts' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power needs 2 or 3 efforts of 3-12 minutes from one power source.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    when 'critical_power/cp_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    else
      raise exception 'method % is not a method for %', p_method, p_anchor using errcode = '22023';
  end case;

  if v_fit is not null then
    if v_fit ->> 'outcome' <> 'ok' then
      return v_fit;
    end if;
    if p_anchor = 'critical_speed' then
      v_value := (v_fit ->> 'cs_m_per_s')::numeric;
      v_d_prime := (v_fit ->> 'd_prime_m')::numeric;
    elsif p_anchor = 'critical_power' then
      v_value := (v_fit ->> 'cp_watts')::numeric;
      v_w_prime := (v_fit ->> 'w_prime_j')::numeric;
    end if;
  end if;
  v_n := case when v_list is null then null else jsonb_array_length(v_list) end;

  return public.gr_verdict(v_rule, 'ok',
    format('%s from %s%s.', p_anchor, replace(p_method, '_', ' '),
           case when v_n is null then '' else format(' (%s)', v_n) end),
    jsonb_build_object(
      'anchor', p_anchor,
      'method', p_method,
      'value', v_value,
      'd_prime_m', v_d_prime,
      'w_prime_j', v_w_prime,
      'confidence', case p_method
        when 'time_trials' then 'high' when 'lab' then 'high' when 'tt_30min' then 'high' when 'cp_efforts' then 'high'
        when 'race' then 'low' when 'maf' then 'low'
        else 'medium' end,
      'inputs', p_input));
end
$$;

comment on function public.zone_set_resolve(text, text, jsonb) is
  'TP-6: an anchor (critical_speed, aet_hr, lthr, critical_power), a method (spec 4.3) and the '
  'athlete''s measurements -> a verdict with value, D''/W'' and confidence, or a block with the '
  'reason. Pure. The MCP propose_zone_set tool, the app and the nightly proposals compute through it.';

-- 6. HR ZONES WITH THE MEASURED AeT (zones.aet_bands, spec 4.2) ------------------
--
-- With a confirmed AeT: Z1 below AeT - w%, Z2 AeT - w% to AeT, Z3 AeT to
-- 0.95 x LTHR, Z4 0.95 x LTHR to LTHR, Z5 from LTHR (w = zones.aet_bands
-- z2_width_pct, the athlete's to override). Without an AeT: gr_zones' LTHR
-- fractions, labelled estimated. An AeT with no LTHR gives Z1-Z2 and the
-- start of Z3; there are no upper HR zones without an LTHR (spec 4.3).
create or replace function public.gr_hr_zones(p_lthr numeric, p_aet numeric, p_z2_width_pct numeric)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_z2_low numeric;
  v_z3_high numeric;
  v_zones jsonb;
begin
  if p_aet is null then
    if p_lthr is null or p_lthr <= 0 then
      return public.gr_verdict('zones.aet_bands', 'block', 'No HR anchor: HR zones need an AeT or an LTHR.');
    end if;
    return public.gr_verdict('zones.aet_bands', 'ok',
      'HR zones from LTHR fractions; the Z2/Z3 boundary is estimated (0.90 x LTHR) until an AeT is confirmed.',
      jsonb_build_object('basis', 'lthr_fractions', 'estimated', true, 'lthr', p_lthr, 'aet', null,
                         'zones', public.gr_zones('hr', p_lthr) -> 'zones'));
  end if;
  if p_z2_width_pct is null or p_z2_width_pct <= 0 or p_z2_width_pct >= 50 then
    raise exception 'z2_width_pct must be between 0 and 50' using errcode = '22023';
  end if;
  v_z2_low := round(p_aet * (1 - p_z2_width_pct / 100));
  if p_lthr is not null then
    v_z3_high := round(p_lthr * 0.95);
    if p_aet >= v_z3_high then
      return public.gr_verdict('zones.aet_bands', 'block',
        format('AeT %s bpm is at or above 0.95 x LTHR (%s bpm); check both anchors.', round(p_aet), v_z3_high));
    end if;
  end if;
  v_zones := jsonb_build_array(
    jsonb_build_object('zone', 1, 'low', 0, 'high', v_z2_low),
    jsonb_build_object('zone', 2, 'low', v_z2_low, 'high', round(p_aet)),
    jsonb_build_object('zone', 3, 'low', round(p_aet), 'high', v_z3_high));
  if p_lthr is not null then
    v_zones := v_zones
      || jsonb_build_array(jsonb_build_object('zone', 4, 'low', v_z3_high, 'high', round(p_lthr)),
                           jsonb_build_object('zone', 5, 'low', round(p_lthr), 'high', null));
  end if;
  return public.gr_verdict('zones.aet_bands', 'ok',
    case when p_lthr is null
         then 'Z1-Z2 from the measured AeT; no upper HR zones without an LTHR.'
         else 'Z2 ends at the measured AeT; Z3 runs to 0.95 x LTHR.' end,
    jsonb_build_object('basis', 'measured_aet', 'estimated', false, 'lthr', p_lthr, 'aet', round(p_aet),
                       'z2_width_pct', p_z2_width_pct, 'zones', v_zones));
end
$$;

-- 7. READS ----------------------------------------------------------------------
--
-- The live anchors. in_use: every anchor is, except a CP from a power source
-- that is not the athlete's designated one (shown on run detail, used nowhere
-- else, spec 4.5). stale (spec 4.3 display): measured more than 12 weeks ago,
-- or a 14+ day stretch without a counted run since it was measured (today
-- included). An endurance read (EB-19 allowlist): the gap reads
-- v_live_activities.
create or replace view v_zone_sets with (security_invoker = true) as
with live as (
  select z.*,
         public.app_tz(z.user_id) as tz
    from zone_sets z
   where z.confirmed_at is not null and z.superseded_at is null
), dated as (
  select l.*, (now() at time zone l.tz)::date as today
    from live l
)
select d.id                                       as zone_set_id,
       d.user_id,
       d.anchor,
       d.method,
       d.confidence,
       d.value,
       d.d_prime_m,
       d.w_prime_j,
       d.power_source,
       (d.anchor <> 'critical_power'
        or (p.power_source is not null and d.power_source = p.power_source)) as in_use,
       d.measured_on,
       (d.today - d.measured_on)                  as age_days,
       g.longest_gap_days,
       ((d.today - d.measured_on) > 84 or g.longest_gap_days >= 14) as stale,
       case when (d.today - d.measured_on) > 84 then 'older_than_12_weeks'
            when g.longest_gap_days >= 14 then 'running_gap_since' end as stale_reason,
       d.inputs,
       d.note,
       d.proposed_by,
       d.confirmed_at
  from dated d
  left join athlete_training_prefs p on p.user_id = d.user_id
  cross join lateral (
    select max(coalesce(n.next_on, d.today) - n.run_on)::int as longest_gap_days
      from (select r.run_on, lead(r.run_on) over (order by r.run_on) as next_on
              from (select d.measured_on as run_on
                    union
                    select (a.started_at at time zone d.tz)::date
                      from v_live_activities a
                     where a.user_id = d.user_id
                       and public.is_running_sport(a.sport)
                       and a.started_at >= d.measured_on::timestamp at time zone d.tz) r) n
  ) g;

comment on view v_zone_sets is
  'The athlete''s live confirmed running anchors (TP-6): value, method, confidence, D''/W'', power '
  'source, in_use (a CP counts only from the designated source), age, the longest running gap since, '
  'and stale (over 12 weeks, or a 14+ day gap). Proposals are in v_zone_set_proposals. An endurance '
  'read (EB-19 allowlist).';

create or replace view v_zone_set_proposals with (security_invoker = true) as
select z.id                as zone_set_id,
       z.user_id,
       z.anchor,
       z.method,
       z.confidence,
       z.value,
       z.d_prime_m,
       z.w_prime_j,
       z.power_source,
       z.measured_on,
       z.inputs,
       z.note,
       z.proposed_by,
       z.created_at        as proposed_at,
       c.id                as current_zone_set_id,
       c.value             as current_value,
       c.method            as current_method,
       c.measured_on       as current_measured_on
  from zone_sets z
  left join zone_sets c
    on c.user_id = z.user_id and c.anchor = z.anchor
   and c.power_source is not distinct from z.power_source
   and c.confirmed_at is not null and c.superseded_at is null
 where z.confirmed_at is null and z.dismissed_at is null;

comment on view v_zone_set_proposals is
  'Zone set proposals (coach or nightly engine) awaiting the athlete, beside the live anchor each '
  'would replace. NOT anchors until confirmed.';

-- The athlete's zones from their live anchors: HR (with the measured AeT
-- when there is one), speed from CS, power from the designated source's CP.
-- noise is zones.change_threshold, the band each zone edge is drawn soft by.
create or replace function public.zone_set_zones(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_src text;
  v_aet numeric;
  v_lthr numeric;
  v_cs numeric;
  v_cp numeric;
  v_anchors jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  select p.power_source into v_src from athlete_training_prefs p where p.user_id = p_user;
  select coalesce(jsonb_agg(jsonb_build_object(
           'zone_set_id', z.zone_set_id, 'anchor', z.anchor, 'method', z.method, 'confidence', z.confidence,
           'value', z.value, 'd_prime_m', z.d_prime_m, 'w_prime_j', z.w_prime_j, 'power_source', z.power_source,
           'in_use', z.in_use, 'measured_on', z.measured_on, 'stale', z.stale, 'stale_reason', z.stale_reason)
           order by z.anchor, z.power_source), '[]'::jsonb),
         max(z.value) filter (where z.anchor = 'aet_hr'),
         max(z.value) filter (where z.anchor = 'lthr'),
         max(z.value) filter (where z.anchor = 'critical_speed'),
         max(z.value) filter (where z.anchor = 'critical_power' and z.in_use)
    into v_anchors, v_aet, v_lthr, v_cs, v_cp
    from v_zone_sets z
   where z.user_id = p_user;
  return jsonb_build_object(
    'power_source', v_src,
    'anchors', v_anchors,
    'hr', case when v_aet is not null or v_lthr is not null
               then public.gr_hr_zones(v_lthr, v_aet, public.guardrail_param(p_user, 'zones.aet_bands', 'z2_width_pct')) end,
    'speed', case when v_cs is not null then public.gr_zones('speed', v_cs) end,
    'power', case when v_cp is not null then public.gr_zones('power', v_cp, array[v_src]) end,
    'noise', jsonb_build_object(
      'hr_bpm', public.guardrail_param(p_user, 'zones.change_threshold', 'hr_bpm'),
      'cs_pct', public.guardrail_param(p_user, 'zones.change_threshold', 'cs_pct')));
end
$$;

comment on function public.zone_set_zones(uuid) is
  'TP-6: the athlete''s HR, speed and power zones from their live anchors (v_zone_sets), the HR '
  'zones with the Z2/Z3 boundary at a confirmed AeT (zones.aet_bands via guardrail_param), and the '
  'change thresholds as each edge''s soft band. SECURITY INVOKER; the signed-in athlete only.';

revoke all on function public.zone_set_zones(uuid) from public, anon;
grant execute on function public.zone_set_zones(uuid) to authenticated, service_role;

-- 8. SYNC (contract section 9) AND THE PERSONAL EXPORT ---------------------------
--
-- zone_sets is endurance (my_endurance: the strength app never needs it);
-- athlete_training_prefs is one config row per athlete (my_config, beside
-- user_config). New tables, backfilled by sync.register: no re-pull.
select sync.register('athlete_training_prefs', 'my_config', 'owner', array['user_id']);
select sync.register('zone_sets', 'my_endurance', 'owner', array['id']);
select sync.stream_changed('my_config', false, 'TP-6: athlete_training_prefs registered (new table, backfilled)');
select sync.stream_changed('my_endurance', false, 'TP-6: zone_sets registered (new table, backfilled)');

-- export_catalogue() from its live definition (20261208060000, not replaced
-- since), with the two tables appended so every existing ordinal stays put.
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
    (49, 'athlete_training_prefs', array['user_id'],               null,               (select count(*) from athlete_training_prefs))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;
