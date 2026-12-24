-- One lead per block compares EFFECTIVE leads (#199 follow-up). Branch:
-- feat/owner-decision-followups. Decision: docs/decisions.md 2026-12-09
-- "Owner decisions, taken as recommended" ("One lead per block (#199
-- follow-up): the conflict check compares effective leads,
-- coalesce(block_lead, training_plans.lead)").
--
-- 20261209130000 refused two different NON-NULL block_lead values on phases
-- that share a day, and let NULL ("inherit the season's lead") pass beside
-- anything. That left one way to hold two leads in one block: a strength
-- phase with block_lead 'strength' beside a running phase with no block_lead
-- in an 'endurance' season. The frames read that block as led by both, which
-- is the state the rule exists to refuse. From here a phase's lead is
-- coalesce(block_lead, the season's lead), and two phases that share a day
-- may not have two different ones. A phase with neither (a plan written
-- before seasons, lead NULL, and no block_lead) still has no lead and never
-- conflicts, as an exclusion constraint skips NULLs.
--
-- The season's lead is training_plans.lead for a live plan and
-- season_proposals.lead for a draft (confirm_season_proposal copies the
-- second into the first).
--
-- What changes, each body from pg_get_functiondef of the replayed chain:
--   1. block_lead_conflict(phases, season_lead) replaces block_lead_conflict
--      (phases), which is dropped once nothing calls it, so the rule still
--      lives once and no caller can reach the old reading by forgetting an
--      argument. Its refusal names an inherited lead as the season's.
--   2. refuse_conflicting_block_leads() (the plan_phases trigger,
--      20261209130000, never replaced) reads its plan's lead and judges the
--      row's effective lead; it no longer returns early for a NULL block_lead.
--      The trigger itself (columns plan_id, starts_on, ends_on, block_lead)
--      is unchanged.
--   3. NEW: training_plans_one_lead_per_block, AFTER UPDATE OF lead on
--      training_plans. Changing a season's lead changes the effective lead of
--      every phase that inherits it, so the owner's RLS update of `lead` is a
--      new write the rule judges: it is refused when a phase that inherits
--      the new lead shares a day with a phase that names another. Pairs of
--      two named leads are not the season lead's doing and are not judged
--      here (new writes only, below). Inserts need no check: phases come
--      after their plan.
--   4. guard_season_proposal() (last replaced by 20261209160000, #189) checks
--      a draft's phases against the draft's own lead.
--   5. confirm_season_proposal() (20261209130000, never replaced) checks the
--      stored draft against its lead before anything is written.
-- replace_training_plan (set_training_plan) writes no block_lead, so every
-- phase it writes inherits the one season lead and none can conflict.
--
-- NEW WRITES ONLY, as in 20261209130000. Nothing rewrites or re-validates
-- existing rows: the row trigger still fires only when a phase's plan, dates
-- or lead change; the plan trigger only when a plan's lead changes; the draft
-- guard only on INSERT. The DO block at the end COUNTS what conflicts under
-- the effective rule and warns, counts only (deploy logs of a public repo are
-- public). The SQL that lists the rows is CONFLICTING_PHASES_SQL and
-- CONFLICTING_DRAFTS_SQL in scripts/validate-db.mjs, also in the pull request.
--
-- SQLSTATE stays 23P01 (exclusion_violation). No column changes, so no
-- sync.stream_changed. Nothing is SECURITY DEFINER.

-- 1. THE RULE, ON EFFECTIVE LEADS -----------------------------------------------
create or replace function public.block_lead_conflict(p_phases jsonb, p_season_lead text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  with ph as (
    select e.ord,
           e.value ->> 'name'                              as name,
           e.value ->> 'modality'                          as modality,
           public.iso_date_or_null(e.value -> 'starts_on') as starts_on,
           public.iso_date_or_null(e.value -> 'ends_on')   as ends_on,
           coalesce(e.value ->> 'block_lead', p_season_lead) as lead,
           case when e.value ->> 'block_lead' is null and p_season_lead is not null
                then 'the season''s ' || p_season_lead
                else e.value ->> 'block_lead' end          as lead_said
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
           a.lead_said, b.lead_said)
    from ph a
    join ph b on b.ord > a.ord
   where a.lead is not null
     and b.lead is not null
     and a.lead <> b.lead
     and a.starts_on <= b.ends_on
     and b.starts_on <= a.ends_on
   order by a.ord, b.ord
   limit 1
$$;

comment on function public.block_lead_conflict(jsonb, text) is
  'One lead per block (#199, effective leads): the refusal for the first pair of phases that '
  'share a day with two different effective leads, coalesce(block_lead, the season''s lead), '
  'or NULL. Read by guard_season_proposal, confirm_season_proposal and the '
  'plan_phases_one_lead_per_block and training_plans_one_lead_per_block triggers.';

revoke all on function public.block_lead_conflict(jsonb, text) from public, anon;
grant execute on function public.block_lead_conflict(jsonb, text) to authenticated, service_role;

-- 2. LIVE PHASES: EVERY PATH, ON THE PHASE'S EFFECTIVE LEAD ----------------------
create or replace function public.refuse_conflicting_block_leads()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_season_lead text;
  v_conflict text;
begin
  select tp.lead into v_season_lead from training_plans tp where tp.id = new.plan_id;
  if coalesce(new.block_lead, v_season_lead) is null then
    return new;  -- no lead of its own and none to inherit: nothing to conflict with
  end if;
  select c.msg into v_conflict
    from plan_phases p
   cross join lateral (
     select public.block_lead_conflict(
              case when (p.position, p.id::text) < (new.position, new.id::text)
                   then jsonb_build_array(to_jsonb(p), to_jsonb(new))
                   else jsonb_build_array(to_jsonb(new), to_jsonb(p)) end,
              v_season_lead) as msg
   ) c
   where p.plan_id = new.plan_id
     and p.id <> new.id
     and coalesce(p.block_lead, v_season_lead) is not null
     and c.msg is not null
   order by p.position, p.id
   limit 1;
  if v_conflict is not null then
    raise exception using
      errcode = 'exclusion_violation',
      message = v_conflict,
      hint = format('Give the phases that share days the same block_lead (strength, endurance '
                    'or balanced), or leave block_lead unset on each: unset means the season''s '
                    'lead (%s).', coalesce(v_season_lead, 'none'));
  end if;
  return new;
end
$$;

revoke all on function public.refuse_conflicting_block_leads() from public, anon, authenticated;

-- 3. THE SEASON'S LEAD: A CHANGE IS JUDGED FOR THE PHASES THAT INHERIT IT ----------
create or replace function public.refuse_season_lead_conflicts()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_conflict text;
begin
  if new.lead is null then
    return new;  -- inheriting phases have no lead now, so none can conflict
  end if;
  -- Only pairs where at least one phase inherits: two named leads are not
  -- this write's doing (and the row trigger judged them when they were set).
  select c.msg into v_conflict
    from plan_phases a
    join plan_phases b
      on b.plan_id = a.plan_id and (a.position, a.id::text) < (b.position, b.id::text)
   cross join lateral (
     select public.block_lead_conflict(jsonb_build_array(to_jsonb(a), to_jsonb(b)), new.lead) as msg
   ) c
   where a.plan_id = new.id
     and (a.block_lead is null or b.block_lead is null)
     and c.msg is not null
   order by a.position, a.id, b.position, b.id
   limit 1;
  if v_conflict is not null then
    raise exception using
      errcode = 'exclusion_violation',
      message = v_conflict,
      hint = 'A phase with no block_lead takes the season''s lead. Set block_lead on the phase '
             'that should keep its own lead first, or choose a season lead that matches it.';
  end if;
  return new;
end
$$;

revoke all on function public.refuse_season_lead_conflicts() from public, anon, authenticated;

create trigger training_plans_one_lead_per_block
  after update of lead on training_plans
  for each row
  when (old.lead is distinct from new.lead)
  execute function public.refuse_season_lead_conflicts();

-- 4. DRAFTS: AGAINST THE DRAFT'S OWN LEAD ---------------------------------------
--
-- From pg_get_functiondef of the replayed chain (last defined in
-- 20261209160000). The only change is the block_lead_conflict call and its hint.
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
    -- One lead per block (#199), on effective leads: an unset block_lead is
    -- the draft's own lead. On INSERT only: a stored draft is dismissed as
    -- written, and confirm_season_proposal refuses to confirm it.
    v_conflict := public.block_lead_conflict(new.phases, new.lead);
    if v_conflict is not null then
      raise exception using
        errcode = 'exclusion_violation',
        message = v_conflict,
        hint = format('Give the phases that share days the same block_lead (strength, endurance '
                      'or balanced), or leave block_lead unset on each: unset means the season''s '
                      'lead (%s).', coalesce(new.lead, 'none'));
    end if;
    return new;
  end if;

  -- #189: the provenance columns are part of the draft as written.
  if (new.id, new.user_id, new.objective, new.starts_on, new.ends_on, new.lead, new.goals,
      new.phases, new.events, new.rationale, new.source_note, new.live_plan_id, new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id)
     is distinct from
     (old.id, old.user_id, old.objective, old.starts_on, old.ends_on, old.lead, old.goals,
      old.phases, old.events, old.rationale, old.source_note, old.live_plan_id, old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id) then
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

-- 5. CONFIRMING: THE STORED DRAFT AGAINST ITS OWN LEAD ------------------------------
--
-- From pg_get_functiondef of the replayed chain (last defined in
-- 20261209130000). The only change is the block_lead_conflict call.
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

  -- One lead per block (#199), on effective leads (an unset block_lead is the
  -- draft's lead, which the plan below takes). A draft stored before
  -- 20261209230000 was checked only on named leads when it landed. The phase
  -- insert below would be refused by plan_phases_one_lead_per_block as well;
  -- this refuses it first, about the draft, before anything is written.
  v_conflict := public.block_lead_conflict(v_prop.phases, v_prop.lead);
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

-- 6. THE OLD READING IS GONE ---------------------------------------------------
--
-- Every caller above now passes the season's lead. Nothing else calls the
-- one-argument form (MCP mirrors the rule in TypeScript, lib/seasons.ts).
drop function public.block_lead_conflict(jsonb);

-- 7. WHAT ALREADY CONFLICTS UNDER THE EFFECTIVE RULE: COUNTED, NEVER CHANGED --------
--
-- Counts only; the listing SQL is in scripts/validate-db.mjs (#199) and the
-- pull request. "Newly" counts the pairs and drafts the named-lead rule of
-- 20261209130000 let through: those that conflict only through an inherited
-- season lead.
do $$
declare
  v_pairs int;
  v_new_pairs int;
  v_drafts int;
  v_new_drafts int;
begin
  select count(*),
         count(*) filter (where a.block_lead is null or b.block_lead is null)
    into v_pairs, v_new_pairs
    from plan_phases a
    join plan_phases b on b.plan_id = a.plan_id and a.id < b.id
    join training_plans tp on tp.id = a.plan_id
   where public.block_lead_conflict(jsonb_build_array(to_jsonb(a), to_jsonb(b)), tp.lead) is not null;
  select count(*),
         count(*) filter (where public.block_lead_conflict(sp.phases, null) is null)
    into v_drafts, v_new_drafts
    from season_proposals sp
   where sp.confirmed_at is null and sp.dismissed_at is null
     and public.block_lead_conflict(sp.phases, sp.lead) is not null;
  if v_pairs > 0 or v_drafts > 0 then
    raise warning '#199 effective lead: % existing phase pair(s) share days with two effective leads '
                  '(% of them only through an inherited season lead) and % pending season draft(s) '
                  'would be refused at confirm (% only through an inherited lead). Left as they are; '
                  'list them with CONFLICTING_PHASES_SQL and CONFLICTING_DRAFTS_SQL in '
                  'scripts/validate-db.mjs.',
                  v_pairs, v_new_pairs, v_drafts, v_new_drafts;
  end if;
end
$$;
