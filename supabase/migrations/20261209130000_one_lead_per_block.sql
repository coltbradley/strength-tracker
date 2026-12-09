-- One lead per block (#199). Branch: fix/block-lead-conflict.
--
-- The approved native frames (docs/decisions.md 2026-12-09, "Native focus and
-- Garmin frames approved", decision 8) read a block whose phases carry
-- different block leads as balanced, and the season card says so. That is the
-- app explaining a state the database can refuse, so from here it refuses it.
--
-- A BLOCK is the phases of one plan that run at the same time (adaptive spec
-- section 5: "a block runs one strength phase and one running phase
-- concurrently"). Nothing stores a block id, so "one block" is "share at least
-- one planned day", the inclusive daterange test refuse_overlapping_phases
-- uses. Phases on one side may not share a day, so every pair this can match
-- is a strength phase and a running phase: the two leads the app compares
-- (frames spec section 2, "Two tracks disagree").
--
-- A CONFLICT is two different NON-NULL block_lead values. NULL means "inherit
-- training_plans.lead" and never conflicts here; 'strength' beside 'balanced'
-- does. As an exclusion constraint the rule would read
--   exclude using gist (plan_id with =, daterange(starts_on, ends_on, '[]') with &&,
--                       block_lead with <>)
-- (an exclusion constraint skips NULLs, which is the NULL rule above). PGlite
-- has no btree_gist (20260905060000), so it is stated in SQL the way the
-- overlap rule is, and raises that constraint's SQLSTATE, 23P01.
--
-- Where it is checked: every writer of plan_phases / training_plans in the
-- replayed chain, and the one door into them from a draft.
--   1. guard_season_proposal, on INSERT. A coach draft (propose_season, the
--      service role) with two leads in one block is refused when it is
--      written, as season_phases_valid refuses an overlap.
--   2. confirm_season_proposal, under its per-user plan lock and before it
--      writes anything, so a draft stored before this migration cannot become
--      a plan. The refusal leaves the draft pending and the live plan live.
--   3. plan_phases_one_lead_per_block, AFTER ROW on plan_phases, for every
--      other path: the owner's RLS insert and update policies and the service
--      role. It also runs inside confirm_season_proposal and
--      replace_training_plan, in their transaction and under their lock.
--      replace_training_plan (set_training_plan) writes no block_lead and no
--      concurrent phases, so it cannot meet the rule and is not replaced.
--   Phase transitions write neither table (state is derived from
--   phase_transitions, 20261207030100). A confirmed extend that leaves one
--   block's strength phase running beside the next block's running phase is
--   the athlete's real state and is not refused; the app's balanced reading
--   is the honest one there.
--   Like the overlap trigger, the row trigger takes no lock of its own. The
--   functions above hold the per-user training_plan lock; two bare owner
--   writes racing on one plan is the race 20260905060000 already accepts for
--   overlaps.
--
-- NEW WRITES ONLY. Nothing here rewrites or validates existing rows:
--   * the row trigger judges only the row being written, and only when its
--     plan, dates or lead change, so an older conflicting pair can still be
--     renamed or annotated;
--   * the proposal guard fires on INSERT only (a CHECK constraint would re-run
--     on every UPDATE and stop an athlete dismissing an old draft);
--   * the DO block at the end COUNTS what already conflicts and warns. It
--     prints counts only, never ids: deploy logs of a public repo are public.
--     The SQL that lists them is CONFLICTING_PHASES_SQL and
--     CONFLICTING_DRAFTS_SQL in scripts/validate-db.mjs (#199), also in the
--     pull request that fixes #199.
--
-- No column changes, so no sync.stream_changed. Nothing is SECURITY DEFINER.

-- 1. THE RULE ------------------------------------------------------------------
--
-- Over a JSON array of phases in the shape season_proposals.phases stores
-- ({name, modality, starts_on, ends_on, block_lead, ...}). Returns the
-- refusal for the first pair, in array order, that shares a day with two
-- different non-null leads, or NULL. The row trigger asks it about
-- jsonb_build_array(to_jsonb(other), to_jsonb(new)), so the rule and its words
-- live here once.
create or replace function public.block_lead_conflict(p_phases jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  with ph as (
    select e.ord,
           e.value ->> 'name'                         as name,
           e.value ->> 'modality'                     as modality,
           public.iso_date_or_null(e.value -> 'starts_on') as starts_on,
           public.iso_date_or_null(e.value -> 'ends_on')   as ends_on,
           e.value ->> 'block_lead'                   as block_lead
      from jsonb_array_elements(
             case when jsonb_typeof(p_phases) = 'array' then p_phases else '[]'::jsonb end)
           with ordinality as e(value, ord)
     where jsonb_typeof(e.value) = 'object'
  )
  select format(
           'phases "%s" (%s, %s to %s) and "%s" (%s, %s to %s) share days, so they are one '
           'block, and a block has one lead: they name two (%s and %s)',
           a.name, a.modality, a.starts_on, a.ends_on,
           b.name, b.modality, b.starts_on, b.ends_on,
           a.block_lead, b.block_lead)
    from ph a
    join ph b on b.ord > a.ord
   where a.block_lead is not null
     and b.block_lead is not null
     and a.block_lead <> b.block_lead
     and a.starts_on <= b.ends_on
     and b.starts_on <= a.ends_on
   order by a.ord, b.ord
   limit 1
$$;

comment on function public.block_lead_conflict(jsonb) is
  'One lead per block (#199): the refusal for the first pair of phases that share a day '
  'with two different non-null block_lead values, or NULL. Read by guard_season_proposal, '
  'confirm_season_proposal and the plan_phases_one_lead_per_block trigger.';

-- Pure and harmless, but nothing anonymous calls it.
revoke all on function public.block_lead_conflict(jsonb) from public, anon;
grant execute on function public.block_lead_conflict(jsonb) to authenticated, service_role;

-- 2. LIVE PHASES: EVERY PATH --------------------------------------------------
--
-- AFTER ROW, like refuse_overlapping_phases, so phases arriving in one bulk
-- insert (confirm_season_proposal writes a season's phases in one statement)
-- are all visible. Ordered after plan_phases_no_overlap by name, so a same-side
-- overlap is reported as the overlap it is.
create or replace function public.refuse_conflicting_block_leads()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_conflict text;
begin
  if new.block_lead is null then
    return new;  -- NULL inherits the season's lead and never conflicts
  end if;
  select c.msg into v_conflict
    from plan_phases p
   cross join lateral (
     select public.block_lead_conflict(
              case when (p.position, p.id::text) < (new.position, new.id::text)
                   then jsonb_build_array(to_jsonb(p), to_jsonb(new))
                   else jsonb_build_array(to_jsonb(new), to_jsonb(p)) end) as msg
   ) c
   where p.plan_id = new.plan_id
     and p.id <> new.id
     and p.block_lead is not null
     and c.msg is not null
   order by p.position, p.id
   limit 1;
  if v_conflict is not null then
    raise exception using
      errcode = 'exclusion_violation',
      message = v_conflict,
      hint = 'Give the phases that share days the same block_lead (strength, endurance '
             'or balanced), or leave block_lead unset on both to use the season''s lead.';
  end if;
  return new;
end
$$;

revoke all on function public.refuse_conflicting_block_leads() from public, anon, authenticated;

create trigger plan_phases_one_lead_per_block
  after insert or update of plan_id, starts_on, ends_on, block_lead on plan_phases
  for each row execute function public.refuse_conflicting_block_leads();

-- 3. DRAFTS: REFUSED WHEN WRITTEN ---------------------------------------------
--
-- From pg_get_functiondef of the replayed chain (last defined in
-- 20261207030300). The only change is the one-lead-per-block check in the
-- INSERT branch.
create or replace function public.guard_season_proposal()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_live uuid;
  v_conflict text;
begin
  if tg_op = 'INSERT' then
    if new.confirmed_at is not null or new.confirmed_plan_id is not null or new.dismissed_at is not null then
      raise exception 'a season proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a season, in the app.';
    end if;
    -- The diff base is the real live plan, whatever the writer claimed.
    select id into v_live from training_plans
     where user_id = new.user_id and superseded_at is null;
    if new.live_plan_id is distinct from v_live then
      raise exception 'live_plan_id must name the current live plan (%)', coalesce(v_live::text, 'none')
        using errcode = '23514';
    end if;
    -- One lead per block (#199). On INSERT only: a stored draft is dismissed
    -- as written, and confirm_season_proposal refuses to confirm it.
    v_conflict := public.block_lead_conflict(new.phases);
    if v_conflict is not null then
      raise exception using
        errcode = 'exclusion_violation',
        message = v_conflict,
        hint = 'Give the phases that share days the same block_lead (strength, endurance '
               'or balanced), or leave block_lead unset on both to use the season''s lead.';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.objective, new.starts_on, new.ends_on, new.lead, new.goals,
      new.phases, new.events, new.rationale, new.source_note, new.live_plan_id, new.created_at)
     is distinct from
     (old.id, old.user_id, old.objective, old.starts_on, old.ends_on, old.lead, old.goals,
      old.phases, old.events, old.rationale, old.source_note, old.live_plan_id, old.created_at) then
    raise exception 'a season proposal is confirmed or dismissed as written'
      using errcode = '23514', hint = 'Draft a new proposal to change it.';
  end if;
  if old.confirmed_at is not null or old.dismissed_at is not null then
    raise exception 'a decided season proposal is not edited' using errcode = '23514';
  end if;
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a season'
        using errcode = '42501';
    end if;
  end if;
  if new.confirmed_at is not null then
    -- Confirmed means a plan exists that came from THIS proposal, which only
    -- confirm_season_proposal writes.
    if new.confirmed_plan_id is null or not exists (
         select 1 from training_plans t
          where t.id = new.confirmed_plan_id and t.user_id = old.user_id
            and t.proposal_id = old.id) then
      raise exception 'confirm a season with confirm_season_proposal()'
        using errcode = '23514';
    end if;
    new.confirmed_at := now();
  elsif new.confirmed_plan_id is not null then
    raise exception 'confirmed_plan_id is set by confirming' using errcode = '23514';
  end if;
  if new.dismissed_at is not null then
    new.dismissed_at := now();
  end if;
  return new;
end;
$$;

revoke all on function public.guard_season_proposal() from public, anon, authenticated;

-- 4. CONFIRMING: NOT FROM A DRAFT THAT HAS TWO LEADS IN ONE BLOCK ---------------
--
-- From pg_get_functiondef of the replayed chain (last defined in
-- 20261207030300). The only change is the check after the stale-plan check:
-- under the per-user plan lock, before any event, plan or phase is written.
create or replace function public.confirm_season_proposal(p_proposal_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_prop public.season_proposals%rowtype;
  v_prev_id uuid;
  v_plan_id uuid := gen_random_uuid();
  v_event_ids uuid[] := '{}';
  v_event_id uuid;
  v_goals jsonb;
  v_today date;
  v_started uuid[];
  v_conflict text;
  r record;
begin
  if v_uid is null then
    raise exception using errcode = '42501',
      message = 'confirming a season is the athlete''s own act';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('training_plan:' || v_uid::text, 0));

  select * into v_prop from public.season_proposals
   where id = p_proposal_id and user_id = v_uid
   for update;
  if not found then
    raise exception using errcode = '42501', message = 'season proposal not found';
  end if;
  if v_prop.confirmed_at is not null or v_prop.dismissed_at is not null then
    raise exception using errcode = '23514',
      message = format('season proposal %s was already %s', p_proposal_id,
                       case when v_prop.confirmed_at is not null then 'confirmed' else 'dismissed' end);
  end if;

  select id into v_prev_id from public.training_plans
   where user_id = v_uid and superseded_at is null
   for update;
  if v_prev_id is distinct from v_prop.live_plan_id then
    raise exception using errcode = '23514',
      message = 'the live plan changed after this season was drafted',
      hint = 'Dismiss it and ask the coach to draft the season again against the current plan.';
  end if;

  -- One lead per block (#199). A draft stored before 20261209130000 was not
  -- checked when it landed. The phase insert below would be refused by
  -- plan_phases_one_lead_per_block as well; this refuses it first, about the
  -- draft, before anything is written.
  v_conflict := public.block_lead_conflict(v_prop.phases);
  if v_conflict is not null then
    raise exception using
      errcode = 'exclusion_violation',
      message = v_conflict,
      hint = 'Dismiss it and ask the coach to draft the season again with one lead per block.';
  end if;

  for r in
    select ev.*
      from jsonb_array_elements(v_prop.events) with ordinality as e(value, ord)
     cross join lateral jsonb_to_record(e.value) as ev(
       kind text, name text, event_on date, priority text, distance_km numeric,
       ascent_m int, descent_m int, terrain text, exercise_id text, attempts int, notes text)
     order by e.ord
  loop
    insert into public.events
      (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m,
       terrain, exercise_id, attempts, notes)
    values
      (v_uid, r.kind, btrim(r.name), r.event_on, r.priority, r.distance_km, r.ascent_m,
       r.descent_m, r.terrain, r.exercise_id, r.attempts, r.notes)
    returning id into v_event_id;
    v_event_ids := v_event_ids || v_event_id;
  end loop;

  if exists (
    select 1 from jsonb_array_elements(v_prop.goals) g
     where g.value ? 'event_index'
       and (g.value ->> 'event_index')::int >= cardinality(v_event_ids)) then
    raise exception using errcode = '23514',
      message = 'a goal names an event_index the proposal does not have';
  end if;
  select coalesce(jsonb_agg(
           case when g.value ? 'event_index'
                then (g.value - 'event_index')
                     || jsonb_build_object('event_id', v_event_ids[(g.value ->> 'event_index')::int + 1])
                else g.value end
           order by g.ord), '[]'::jsonb)
    into v_goals
    from jsonb_array_elements(v_prop.goals) with ordinality as g(value, ord);

  if v_prev_id is not null then
    update public.training_plans set superseded_at = now() where id = v_prev_id;
  end if;

  insert into public.training_plans
    (id, user_id, objective, starts_on, ends_on, source_note, goals, lead, confirmed_at, proposal_id)
  values
    (v_plan_id, v_uid, v_prop.objective, v_prop.starts_on, v_prop.ends_on, v_prop.source_note,
     v_goals, v_prop.lead, now(), v_prop.id);

  -- One statement, so the AFTER ROW overlap trigger sees every phase.
  insert into public.plan_phases
    (user_id, plan_id, position, name, kind, modality, starts_on, ends_on, focus, progression,
     sessions_per_week, primary_exercise_ids, notes, exit_gates, rules, periodization_model,
     block_lead)
  select v_uid, v_plan_id, (e.ord - 1)::int, btrim(ph.name), ph.kind, ph.modality, ph.starts_on,
         ph.ends_on, ph.focus, ph.progression, ph.sessions_per_week,
         coalesce(ph.primary_exercise_ids, '{}'), ph.notes,
         coalesce(ph.exit_gates, '{"all": [], "any": []}'::jsonb),
         coalesce(ph.rules, '{}'::jsonb), ph.periodization_model, ph.block_lead
    from jsonb_array_elements(v_prop.phases) with ordinality as e(value, ord)
   cross join lateral jsonb_to_record(e.value) as ph(
     name text, kind text, modality text, starts_on date, ends_on date, focus text,
     progression text, sessions_per_week int, primary_exercise_ids text[], notes text,
     exit_gates jsonb, rules jsonb, periodization_model text, block_lead text);

  update public.season_proposals
     set confirmed_at = now(), confirmed_plan_id = v_plan_id
   where id = v_prop.id;

  v_today := (now() at time zone app_tz(v_uid))::date;
  select array_agg(distinct s.id) into v_started
    from (
      select distinct on (t.track) p.id
        from public.plan_phases p
        join (values ('strength'), ('running')) as t(track)
          on p.modality = t.track or p.modality = 'both'
       where p.plan_id = v_plan_id and p.ends_on >= v_today
       order by t.track, p.starts_on, p.position
    ) s;

  insert into public.phase_transitions
    (user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, reason, snapshot, proposed_by)
  select v_uid, v_plan_id, null, p.id, 'start', p.starts_on, 'season confirmed',
         jsonb_build_object('source', 'season_confirmed', 'proposal_id', v_prop.id),
         'athlete'
    from public.plan_phases p
   where p.id = any(coalesce(v_started, '{}'));

  return jsonb_build_object(
    'plan_id', v_plan_id,
    'superseded_plan_id', v_prev_id,
    'event_ids', to_jsonb(v_event_ids),
    'started_phase_ids', to_jsonb(coalesce(v_started, '{}')));
end
$$;

revoke all on function public.confirm_season_proposal(uuid) from public, anon, service_role;
grant execute on function public.confirm_season_proposal(uuid) to authenticated;

-- 5. WHAT ALREADY CONFLICTS: COUNTED, NEVER CHANGED -------------------------------
--
-- Existing rows stay as they are (#199: report, do not fail). Counts only;
-- the listing SQL is in scripts/validate-db.mjs (#199).
do $$
declare
  v_pairs int;
  v_drafts int;
begin
  select count(*) into v_pairs
    from plan_phases a
    join plan_phases b on b.plan_id = a.plan_id and a.id < b.id
   where public.block_lead_conflict(jsonb_build_array(to_jsonb(a), to_jsonb(b))) is not null;
  select count(*) into v_drafts
    from season_proposals sp
   where sp.confirmed_at is null and sp.dismissed_at is null
     and public.block_lead_conflict(sp.phases) is not null;
  if v_pairs > 0 or v_drafts > 0 then
    raise warning '#199: % existing phase pair(s) share days with two block leads and % pending '
                  'season draft(s) would be refused at confirm. Left as they are; list them with '
                  'CONFLICTING_PHASES_SQL and CONFLICTING_DRAFTS_SQL in scripts/validate-db.mjs.',
                  v_pairs, v_drafts;
  end if;
end
$$;
