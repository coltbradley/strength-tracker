-- Which run answered which planned session (ST-53 P0, the rest). Spec:
-- docs/superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md 3.2.
--
-- Matching is computed: a day's sessions and its runs, in order. The athlete's own
-- word wins and is all that is stored. Done and planned are two counts; nothing
-- divides them, and no session is ever "missed".

alter table public.planned_efforts add constraint planned_efforts_id_user unique (id, user_id);

create table public.effort_matches (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users (id) on delete cascade,
  planned_effort_id  uuid not null,
  -- Null: none of my runs was this one.
  activity_id        uuid,
  decided_at         timestamptz not null,
  created_at         timestamptz not null default now(),
  constraint effort_matches_effort_fkey foreign key (planned_effort_id, user_id) references public.planned_efforts (id, user_id) on delete cascade,
  constraint effort_matches_activity_fkey foreign key (activity_id, user_id) references public.activities (id, user_id) on delete cascade
);
create index effort_matches_effort on public.effort_matches (planned_effort_id, user_id, decided_at desc);
create index effort_matches_activity on public.effort_matches (activity_id, user_id);
create index effort_matches_user on public.effort_matches (user_id);
comment on table public.effort_matches is
  'ST-53: the athlete''s word on which run answered a planned session. Append-only, the newest decided_at wins. '
  'Read v_planned_run_matches, which adds the automatic same-day match.';
alter table public.effort_matches enable row level security;
create policy effort_matches_select on public.effort_matches for select to authenticated using (user_id = (select auth.uid()));
create policy effort_matches_insert on public.effort_matches for insert to app_mutator with check (user_id = (select auth.uid()));
revoke all on public.effort_matches from anon, authenticated, service_role;
grant select on public.effort_matches to authenticated, service_role;

-- One row per planned session that a run answers. A stored match may name a hidden
-- duplicate: it means the run that stands for it. A run answers one session: where the
-- athlete gave it to two, the later word holds.
create view public.v_planned_run_matches with (security_invoker = true) as
with said as (
  select distinct on (m.planned_effort_id) m.user_id, m.planned_effort_id, coalesce(a.duplicate_of, a.id) as activity_id, m.decided_at, m.id
    from public.effort_matches m
    left join public.activities a on a.id = m.activity_id and a.user_id = m.user_id
   order by m.planned_effort_id, m.decided_at desc, m.id desc
), chosen as (
  select distinct on (s.activity_id) s.user_id, s.planned_effort_id, s.activity_id
    from said s
    join public.v_external_plan_sessions e on e.planned_effort_id = s.planned_effort_id and e.user_id = s.user_id
    join public.v_live_activities a on a.id = s.activity_id and a.user_id = s.user_id and public.is_run_sport(a.sport)
   order by s.activity_id, s.decided_at desc, s.id desc
), sessions as (
  select e.user_id, e.planned_effort_id, e.planned_on,
         row_number() over (partition by e.user_id, e.planned_on order by e.position) as n
    from public.v_external_plan_sessions e
   where not exists (select 1 from said s where s.planned_effort_id = e.planned_effort_id)
), runs as (
  select a.user_id, a.id, x.run_on, row_number() over (partition by a.user_id, x.run_on order by a.started_at, a.id) as n
    from public.v_live_activities a
    cross join lateral (select (a.started_at at time zone public.app_tz(a.user_id))::date as run_on) x
   where public.is_run_sport(a.sport) and not exists (select 1 from chosen c where c.activity_id = a.id)
     and exists (select 1 from public.planned_efforts p where p.user_id = a.user_id)
)
select c.user_id, c.planned_effort_id, c.activity_id, 'athlete'::text as matched_by from chosen c
union all
select s.user_id, s.planned_effort_id, r.id, 'day' from sessions s
  join runs r on r.user_id = s.user_id and r.run_on = s.planned_on and r.n = s.n;

-- Two counts and the runs beside them, for each week the plan has sessions in.
create view public.v_weekly_planned_runs with (security_invoker = true) as
with matched as materialized (
  select user_id, planned_effort_id, activity_id from public.v_planned_run_matches
), added as (
  select a.user_id, date_trunc('week', a.started_at at time zone public.app_tz(a.user_id))::date as week_start, count(*)::int as n
    from public.v_live_activities a
    left join matched m on m.activity_id = a.id and m.user_id = a.user_id
   where public.is_run_sport(a.sport) and m.activity_id is null
     and exists (select 1 from public.planned_efforts p where p.user_id = a.user_id)
   group by 1, 2
), planned as (
  select e.user_id, date_trunc('week', e.planned_on)::date as week_start, count(*)::int as planned, count(m.activity_id)::int as done
    from public.v_external_plan_sessions e
    left join matched m on m.planned_effort_id = e.planned_effort_id and m.user_id = e.user_id
   group by 1, 2
)
select p.user_id, p.week_start, p.planned, p.done, coalesce(a.n, 0) as added
  from planned p left join added a on a.user_id = p.user_id and a.week_start = p.week_start;
comment on view public.v_weekly_planned_runs is
  'ST-53: planned and done are two counts, never a ratio; added is runs that answer no session.';
revoke all on public.v_planned_run_matches, public.v_weekly_planned_runs from public, anon, authenticated, service_role;
grant select on public.v_planned_run_matches, public.v_weekly_planned_runs to authenticated, service_role;

grant create on schema mutations to app_mutator;
grant select, insert on public.effort_matches to app_mutator;
-- args: {id, planned_effort_id, activity_id (null: none of them), decided_at}
create function mutations.match_effort_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp
as $$
declare
  v_id uuid;
  v_effort uuid;
  v_activity uuid;
begin
  perform mutations.check_keys(p_args, array['id', 'planned_effort_id', 'decided_at'], array['activity_id']);
  if not p_args ? 'activity_id' then
    -- Left out is a mistake; null is an answer.
    perform mutations.invalid_args('activity_id is required (null: none of my runs)');
  end if;
  v_id := mutations.arg_uuid(p_args, 'id');
  v_effort := mutations.arg_uuid(p_args, 'planned_effort_id');
  v_activity := mutations.arg_uuid(p_args, 'activity_id');
  if not exists (select 1 from public.planned_efforts e where e.id = v_effort and e.user_id = auth.uid()) then
    perform mutations.parent_missing('planned session');
  end if;
  if v_activity is not null and not exists (select 1 from public.activities a where a.id = v_activity and a.user_id = auth.uid()) then
    perform mutations.parent_missing('activity');
  end if;
  insert into public.effort_matches (id, user_id, planned_effort_id, activity_id, decided_at)
  values (v_id, auth.uid(), v_effort, v_activity, mutations.arg_stamp(p_args, 'decided_at'))
  on conflict (id) do nothing;
  return jsonb_build_object('id', v_id);
end
$$;
alter function mutations.match_effort_v1(uuid, jsonb) owner to app_mutator;
revoke all on function mutations.match_effort_v1(uuid, jsonb) from public;
insert into public.mutation_versions (name, min_version, max_version, mode) values ('match_effort', 1, 1, 'queued');
revoke create on schema mutations from app_mutator;

select sync.register('effort_matches', 'my_endurance', 'owner', '{id}');
select sync.stream_changed('my_endurance', false, 'ST-53: effort_matches joins the stream; it is new, so nothing is missing from a device');

-- The live body (20261224030000) plus the Today line's run.
CREATE OR REPLACE FUNCTION public.training_picture_today(p_user uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tz text;
  v_today date;
  v_week date;
  v_bucket text;
  v_plan_id uuid;
  v_plan_lead text;
  v_leads text[];
  v_lead text;
  v_safety jsonb;
  v_verdicts jsonb := '[]'::jsonb;
  v_v jsonb;
  v_ctx jsonb;
  v_verdict jsonb;
  v_ph record;
  v_eval jsonb;
  v_next text;
  v_passed int;
  v_phases jsonb := '[]'::jsonb;
  v_season_phases jsonb := '[]'::jsonb;
  v_tracks text[];
  v_today_days jsonb;
  v_lift_planned boolean;
  v_last_lift date;
  v_last_run date;
  v_last_run_id uuid;
  v_last_run_ok boolean;
  v_gaps jsonb := '[]'::jsonb;
  v_side text;
  v_last date;
  v_kind text;
  v_fever int;
  v_proposals jsonb;
  v_flags jsonb;
  v_pain jsonb;
  v_line_ex text;
  v_line_src text;
  v_ineligible_runs date[];
  v_load jsonb;
  v_legs jsonb;
  v_base jsonb;
  v_strength jsonb;
  v_feel jsonb;
  v_today_line jsonb;
  v_run_plan boolean;
  v_runs_today jsonb;
  v_season jsonb;
  v_goal jsonb;
  v_panel jsonb;
  v_origin jsonb;
  v_unknown jsonb := '[]'::jsonb;
  v_referral jsonb;
  v_screening jsonb := '[]'::jsonb;
  v_quiet date;
begin
  perform public.guardrail_assert_caller(p_user);
  v_tz := public.app_tz(p_user);
  v_today := public.guardrail_today(p_user);
  v_week := date_trunc('week', v_today::timestamp)::date;
  v_bucket := case when extract(hour from now() at time zone v_tz) < 11 then 'morning'
                   when extract(hour from now() at time zone v_tz) < 16 then 'midday'
                   else 'evening' end;

  -- The season: the live plan, its current phases, the block lead. A phase
  -- that trains both sides appears once.
  select tp.id, tp.lead into v_plan_id, v_plan_lead
    from training_plans tp where tp.user_id = p_user and tp.superseded_at is null limit 1;
  for v_ph in
    select s.phase_id, s.plan_id, min(s.phase_name) as phase_name, min(s.phase_kind) as phase_kind,
           min(s.modality) as modality, array_agg(s.track order by s.track) as tracks,
           min(s.phase_started_on) as started_on, min(s.current_ends_on) as ends_on,
           min(s.days_in_phase) as days_in_phase, min(p.position) as position, min(p.block_lead) as block_lead
      from v_phase_state s
      join plan_phases p on p.id = s.phase_id and p.user_id = p_user
     where s.user_id = p_user
     group by s.phase_id, s.plan_id
     order by min(s.track)
  loop
    v_tracks := coalesce(v_tracks, '{}') || v_ph.tracks;
    if v_ph.block_lead is not null then v_leads := coalesce(v_leads, '{}') || v_ph.block_lead; end if;
    v_season_phases := v_season_phases || jsonb_build_object(
      'phase_id', v_ph.phase_id, 'phase', v_ph.phase_name, 'kind', v_ph.phase_kind,
      'track', v_ph.modality, 'started_on', v_ph.started_on, 'ends_on', v_ph.ends_on,
      'week', v_ph.days_in_phase / 7 + 1,
      'of_weeks', case when v_ph.ends_on is not null
                       then ceil((v_ph.ends_on - v_ph.started_on + 1) / 7.0)::int end);
  end loop;
  -- The phases of one block share a lead; if they disagree, the season's.
  v_lead := case when (select count(distinct l) from unnest(v_leads) l) = 1 then v_leads[1] else v_plan_lead end;

  -- ROWS 1-4 and the safety watch items: the engine's own verdicts, with the
  -- reading each one quotes for the sentence.
  v_safety := public.guardrail_safety(p_user, v_today);
  for v_v in select value from jsonb_array_elements(coalesce(v_safety -> 'verdicts', '[]'::jsonb)) loop
    v_ctx := null;
    if v_v ->> 'rule' = 'illness.fever' and v_v ->> 'outcome' = 'block' then
      select jsonb_build_object('symptom', 'fever', 'since', min(d.starts_on)) into v_ctx
        from disruptions d
       where d.user_id = p_user and d.kind = 'illness' and d.confirmed_at is not null and d.dismissed_at is null
         and coalesce(d.fever_days, 0) > 0 and d.starts_on <= v_today and (d.ends_on is null or d.ends_on >= v_today);
    elsif v_v ->> 'rule' in ('pain.other', 'pain.tendon', 'pain.lifting') and v_v ? 'nrs' then
      -- The reading the verdict quotes: the most recent check at its NRS, of
      -- the same kind guardrail_safety read (running: no session; lifting: a
      -- session, not the next-morning check). Its site only when the athlete
      -- confirmed the episode.
      select jsonb_build_object(
               'on', (p.captured_at at time zone v_tz)::date,
               'site', case when e.id is null then null
                            else btrim(case e.side when 'left' then 'left ' when 'right' then 'right ' else '' end
                                       || e.body_region
                                       || case e.side when 'bilateral' then ' (both sides)' else '' end) end)
        into v_ctx
        from pain_checks p
        left join symptom_episodes e on e.id = p.episode_id and e.user_id = p_user and e.confirmed_at is not null
       where p.user_id = p_user and p.captured_at >= now() - interval '14 days'
         and p.nrs_0_10 = (v_v ->> 'nrs')::numeric
         and case when v_v ->> 'rule' = 'pain.lifting' then p.session_id is not null and p.phase <> 'next_morning'
                  else p.session_id is null end
       order by p.captured_at desc
       limit 1;
    end if;
    v_verdicts := v_verdicts || (case when v_ctx is null then v_v else v_v || jsonb_build_object('context', v_ctx) end);
  end loop;

  -- Today's planned days and the last session on each side (row 5 and the
  -- Today line).
  select coalesce(jsonb_agg(jsonb_build_object(
           'planned_workout_id', w.id, 'label', w.label, 'exercise_count', w.exercise_count,
           'draft', w.exercise_count = 0, 'skipped', w.skipped_at is not null,
           'done', exists (select 1 from sessions s where s.user_id = p_user and s.planned_workout_id = w.id
                             and s.ended_at is not null and s.discarded_at is null))
           order by w.day_index, w.id), '[]'::jsonb)
    into v_today_days
    from v_plan_workouts w
   where w.user_id = p_user and w.scheduled_date = v_today
     and exists (select 1 from programs p where p.id = w.program_id and p.confirmed_at is not null); -- #248
  v_lift_planned := exists (select 1 from jsonb_array_elements(v_today_days) d
                             where (d.value ->> 'exercise_count')::int > 0
                               and not (d.value ->> 'skipped')::boolean and not (d.value ->> 'done')::boolean);
  -- v_strength_session_load's rule: a finished, undiscarded session with a live set.
  select (s.started_at at time zone v_tz)::date into v_last_lift
    from sessions s
   where s.user_id = p_user and s.ended_at is not null and s.discarded_at is null
     and exists (select 1 from v_live_sets ls where ls.user_id = p_user and ls.session_id = s.id)
   order by s.started_at desc
   limit 1;
  select (a.started_at at time zone v_tz)::date, a.id into v_last_run, v_last_run_id
    from v_live_activities a
   where a.user_id = p_user and public.is_run_sport(a.sport)
   order by a.started_at desc
   limit 1;

  -- ROW 5: the gap on each side, as gr_detraining reads it.
  begin
    foreach v_side in array array['running', 'lifting'] loop
      v_last := case v_side when 'running' then v_last_run else v_last_lift end;
      continue when v_last is null;
      -- What stopped (gr_detraining's gap kinds), as guardrail_check_phase_change
      -- reads it: a confirmed illness or injury overlapping the gap names it;
      -- else running stopped while lifting went on, or everything did.
      select d.kind, coalesce(d.fever_days, 0) into v_kind, v_fever
        from disruptions d
       where d.user_id = p_user and d.confirmed_at is not null and d.kind in ('illness', 'injury')
         and d.starts_on <= v_today and coalesce(d.ends_on, v_today) >= v_last
       order by d.starts_on desc
       limit 1;
      v_kind := coalesce(v_kind, case when v_side = 'running' and v_last_lift > v_last_run then 'running_gap'
                                      else 'total_inactivity' end);
      if v_side = 'running' then
        select m.model_eligible into v_last_run_ok
          from v_activity_model_eligibility m where m.user_id = p_user and m.activity_id = v_last_run_id;
      end if;
      v_gaps := v_gaps || jsonb_build_object(
        'side', v_side, 'last_on', v_last, 'days', v_today - v_last,
        'in_play', (v_side = 'running' and 'running' = any (coalesce(v_tracks, '{}')))
                   or (v_side = 'lifting' and ('strength' = any (coalesce(v_tracks, '{}')) or v_lift_planned)),
        'detraining', case when v_today - v_last > 0
                           then public.gr_detraining(v_today - v_last, v_kind,
                                  case v_side when 'running' then 'running' else 'strength' end, coalesce(v_fever, 0)) end,
        'model_eligible', case when v_side = 'running' then coalesce(v_last_run_ok, false) else true end);
      v_kind := null;
    end loop;

    -- ROW 6: every coach proposal waiting for the athlete (the proposal cap's set).
    select coalesce(jsonb_agg(x.p order by x.proposed_at, x.id), '[]'::jsonb) into v_proposals
      from (
        select a.proposal_id::text as id, a.proposed_at, jsonb_build_object(
                 'source', 'adaptation_proposals', 'id', a.proposal_id, 'proposed_at', a.proposed_at,
                 'summary', format('%s for %s, %s to %s',
                   case a.kind when 'deload' then 'a deload' when 'load_adjustment' then 'a load change'
                               when 'volume_adjustment' then 'a volume change'
                               when 'detraining_replan' then 'a return after a gap'
                               when 'illness_swap' then 'an illness swap' when 'stress_swap' then 'a stress swap'
                               else replace(a.kind, '_', ' ') end,
                   case a.modality when 'strength' then 'lifting' when 'running' then 'running'
                                   else 'lifting and running' end,
                   to_char(a.starts_on, 'Mon FMDD'), to_char(a.ends_on, 'Mon FMDD'))) as p
          from v_adaptation_proposals a where a.user_id = p_user and not a.stale
        union all
        select t.transition_id::text, t.proposed_at, jsonb_build_object(
                 'source', 'phase_transitions', 'id', t.transition_id, 'proposed_at', t.proposed_at,
                 'summary', case t.kind when 'start' then 'start ' || p.name
                                        when 'advance' then 'move to ' || p.name
                                        when 'skip' then 'skip to ' || p.name
                                        when 'extend' then format('extend %s to %s', p.name, to_char(t.revised_ends_on, 'Mon FMDD'))
                                        when 'repeat' then 'repeat ' || p.name
                                        when 'drop_back' then 'drop back to ' || p.name
                                        when 'restart' then 'restart ' || p.name
                                        else t.kind || ' ' || p.name end)
          from v_phase_transition_proposals t
          join plan_phases p on p.id = t.to_phase_id and p.user_id = p_user
         where t.user_id = p_user
        union all
        select sp.id::text, sp.created_at, jsonb_build_object(
                 'source', 'season_proposals', 'id', sp.id, 'proposed_at', sp.created_at,
                 'summary', 'a season draft: ' || case when char_length(sp.objective) > 80
                                                      then left(sp.objective, 79) || '…' else sp.objective end)
          from season_proposals sp
         where sp.user_id = p_user and sp.confirmed_at is null and sp.dismissed_at is null
           and sp.live_plan_id is not distinct from v_plan_id
        union all
        select d.disruption_id::text, d.proposed_at, jsonb_build_object(
                 'source', 'disruptions', 'id', d.disruption_id, 'proposed_at', d.proposed_at,
                 'summary', format('%s from %s', replace(d.kind, '_', ' '), to_char(d.starts_on, 'Mon FMDD')))
          from v_disruption_proposals d where d.user_id = p_user
        union all
        select i.episode_id::text, i.proposed_at, jsonb_build_object(
                 'source', 'symptom_episodes', 'id', i.episode_id, 'proposed_at', i.proposed_at,
                 'summary', 'an injury: ' || btrim(case i.side when 'left' then 'left ' when 'right' then 'right ' else '' end
                                                   || i.body_region))
          from v_injury_proposals i where i.user_id = p_user
        union all
        select n.annotation_id::text, n.proposed_at, jsonb_build_object(
                 'source', 'activity_annotations', 'id', n.annotation_id, 'proposed_at', n.proposed_at,
                 'summary', 'a note on an activity')
          from v_activity_annotation_proposals n where n.user_id = p_user
        union all
        select r.debrief_id::text, r.proposed_at, jsonb_build_object(
                 'source', 'race_debriefs', 'id', r.debrief_id, 'proposed_at', r.proposed_at,
                 'summary', 'a race debrief: ' || coalesce(e.name, 'a race'))
          from v_race_debrief_proposals r
          left join events e on e.id = r.event_id and e.user_id = p_user
         where r.user_id = p_user
      ) x;

    -- ROW 7: each current phase's exit gates, as the engine evaluates them,
    -- the phase that follows it on the same side, and (#156) whether the
    -- athlete's "Not yet" to moving on from it still stands.
    for v_ph in
      select s.phase_id, s.plan_id, min(s.phase_name) as phase_name, min(s.modality) as modality,
             min(s.phase_started_on) as started_on, min(p.position) as position
        from v_phase_state s
        join plan_phases p on p.id = s.phase_id and p.user_id = p_user
       where s.user_id = p_user
       group by s.phase_id, s.plan_id
    loop
      v_eval := public.evaluate_phase_gates(p_user, v_ph.phase_id, v_today);
      select count(*)::int into v_passed
        from jsonb_array_elements(coalesce(v_eval -> 'all', '[]'::jsonb) || coalesce(v_eval -> 'any', '[]'::jsonb)) g
       where g.value ->> 'status' = 'pass';
      select n.name into v_next
        from plan_phases n
       where n.user_id = p_user and n.plan_id = v_ph.plan_id and n.position > v_ph.position
         and (v_ph.modality = 'both' or n.modality in (v_ph.modality, 'both'))
       order by n.position
       limit 1;
      if v_ineligible_runs is null and v_ph.modality in ('running', 'both') then
        select coalesce(array_agg((a.started_at at time zone v_tz)::date), '{}') into v_ineligible_runs
          from v_live_activities a
          join lateral (select me.model_eligible
                          from v_activity_model_eligibility me
                         where me.activity_id = a.id and me.user_id = a.user_id
                        offset 0) m on true
         where a.user_id = p_user and public.is_run_sport(a.sport) and not m.model_eligible
           and a.started_at >= (v_today - 400)::timestamp at time zone v_tz;
      end if;
      -- #156: the athlete's "Not yet" to moving on from this phase, while it
      -- stands (#206: phase_not_yet_on, the one rule coach_state reads too).
      -- Asked only when row 7 would otherwise fire.
      v_quiet := null;
      if coalesce((v_eval ->> 'ready')::boolean, false) and v_passed > 0 and v_next is not null then
        v_quiet := public.phase_not_yet_on(p_user, v_ph.phase_id, v_eval);
      end if;
      v_phases := v_phases || jsonb_build_object(
        'phase_id', v_ph.phase_id, 'phase', v_ph.phase_name, 'track', v_ph.modality,
        'ready', coalesce((v_eval ->> 'ready')::boolean, false), 'passed', v_passed,
        'gates', jsonb_array_length(coalesce(v_eval -> 'all', '[]'::jsonb) || coalesce(v_eval -> 'any', '[]'::jsonb)),
        'next_phase', v_next, 'not_yet_on', v_quiet,
        -- A running gate measured over a run the model may not see.
        'model_eligible', v_ph.modality = 'strength'
                          or not exists (select 1 from unnest(v_ineligible_runs) d where d >= v_ph.started_on));
      v_next := null;
    end loop;
  end;

  -- The Strength panel, read once (v_primary_lifts), and the Strength line's
  -- lift: today's first primary prescription if it is on the panel, else the
  -- panel's first slot.
  select coalesce(jsonb_agg(jsonb_build_object(
           'exercise_id', l.exercise_id, 'lift', l.exercise_name, 'pattern', l.pattern, 'slot', l.slot,
           'pinned', l.pinned, 'chart', l.chart, 'fixed_kind', l.fixed_kind, 'fixed_load_kg', l.fixed_load_kg)
           order by l.slot nulls last, l.exercise_id), '[]'::jsonb)
    into v_panel
    from v_primary_lifts l
   where l.user_id = p_user;
  select l.value ->> 'exercise_id', case when t.position is not null then 'today' else 'panel' end
    into v_line_ex, v_line_src
    from jsonb_array_elements(v_panel) l
    left join lateral (
      select w.day_index, rx.position
        from prescriptions rx
        join v_plan_workouts w on w.id = rx.planned_workout_id and w.user_id = p_user
       where rx.user_id = p_user and w.scheduled_date = v_today and rx.role = 'primary'
         and exists (select 1 from programs p where p.id = w.program_id and p.confirmed_at is not null) -- #248
         and rx.exercise_id = l.value ->> 'exercise_id'
       order by w.day_index, rx.position
       limit 1) t on true
   where t.position is not null or l.value ->> 'slot' is not null
   order by (t.position is null), t.day_index, t.position, (l.value ->> 'slot')::int
   limit 1;

  -- ROW 8: fatigue flags on lifts trained in the last 8 weeks.
  begin
    select coalesce(jsonb_agg(jsonb_build_object(
             'exercise_id', f.exercise_id, 'lift', x.name, 'flag', f.flag,
             'latest_on', (f.latest_performed_at at time zone v_tz)::date,
             'on_strength_line', f.exercise_id is not distinct from v_line_ex,
             'slot', (select (l.value ->> 'slot')::int from jsonb_array_elements(v_panel) l
                       where l.value ->> 'exercise_id' = f.exercise_id),
             'load_kg', f.load_kg, 'reps', f.reps)
             order by f.latest_performed_at desc, f.exercise_id, f.flag), '[]'::jsonb)
      into v_flags
      from v_strength_fatigue_flags f
      join exercises x on x.id = f.exercise_id
                      and (x.source <> 'custom'
                           or exists (select 1 from exercise_owners o where o.exercise_id = x.id and o.user_id = p_user))
     where f.user_id = p_user
       and (f.latest_performed_at at time zone v_tz)::date >= v_today - 56;

    -- Row 9's pain watch item: the highest reading in 14 days.
    select coalesce(jsonb_agg(jsonb_build_object(
             'side', case when p.session_id is null then 'running' else 'lifting' end,
             'nrs', p.nrs_0_10, 'on', (p.captured_at at time zone v_tz)::date,
             'site', case when e.id is null then null
                          else btrim(case e.side when 'left' then 'left ' when 'right' then 'right ' else '' end
                                     || e.body_region
                                     || case e.side when 'bilateral' then ' (both sides)' else '' end) end)), '[]'::jsonb)
      into v_pain
      from (select * from pain_checks p
             where p.user_id = p_user and p.captured_at >= now() - interval '14 days' and p.nrs_0_10 > 0
             order by p.nrs_0_10 desc, p.captured_at desc
             limit 1) p
      left join symptom_episodes e on e.id = p.episode_id and e.user_id = p_user and e.confirmed_at is not null;
  end;

  -- ROW 2 (TP-12): the athlete's own screening yes answers, current and not
  -- yet acknowledged, while they are opted in (v_screening_answers). ONE fact
  -- naming every yes item, so the verdict's `also` never counts answers.
  v_referral := public.screening_referral(p_user);
  if v_referral is not null then
    v_screening := jsonb_build_array(jsonb_build_object(
      'item', (select string_agg(l, ', ' order by n)
                 from jsonb_array_elements_text(v_referral -> 'labels') with ordinality x(l, n)),
      'asked_on', v_referral -> 'asked_on'));
  end if;

  -- The precedence table, once, over every fact.
  v_verdict := public.training_picture_verdict(jsonb_build_object(
    'today', v_today, 'lead', v_lead, 'safety', v_verdicts, 'screening', v_screening, 'gaps', v_gaps,
    'proposals', v_proposals, 'phases', v_phases, 'fatigue_flags', v_flags, 'pain', v_pain));

  -- THE FIVE LINES ---------------------------------------------------------------

  -- Today: planned lift (v_plan_workouts), the last session on each side.
  -- Planned runs and Garmin delivery receipts (adaptive section 12) do not
  -- exist yet: unknown, never "none".
  -- ST-53: a running coach's plan in force today. Its sessions as they wrote them,
  -- and whether a run answers each. Without one a planned run is unknown.
  v_run_plan := exists (select 1 from v_external_plans p where p.user_id = p_user and p.modality = 'running' and p.state = 'live'
                           and v_today between p.effective_from and p.covers_to);
  select coalesce(jsonb_agg(jsonb_build_object('planned_effort_id', s.planned_effort_id, 'title', s.title, 'distance_km', s.distance_km,
                              'duration_min', s.duration_min, 'target', s.target, 'labels', to_jsonb(s.source_labels),
                              'source', s.source_label, 'activity_id', m.activity_id, 'done', m.activity_id is not null) order by s.position), '[]'::jsonb)
    into v_runs_today
    from v_external_plan_sessions s
    left join v_planned_run_matches m on m.planned_effort_id = s.planned_effort_id and m.user_id = p_user
   where s.user_id = p_user and s.planned_on = v_today;
  v_run_plan := v_run_plan or jsonb_array_length(v_runs_today) > 0;
  v_today_line := jsonb_build_object(
    'line', 'today',
    'lift', v_today_days,
    'run', case when v_run_plan then v_runs_today end,
    'run_state', case when not v_run_plan then 'unknown' when v_runs_today = '[]'::jsonb then 'none' else 'planned' end,
    'delivery', null,
    'last_lift_on', v_last_lift, 'days_since_lift', v_today - v_last_lift,
    'last_run_on', v_last_run, 'days_since_run', v_today - v_last_run,
    'missing', case when jsonb_array_length(v_today_days) = 0 and v_runs_today = '[]'::jsonb then 'Nothing planned' end);

  -- Load: this week beside the usual band (v_weekly_load_vs_usual).
  select jsonb_build_object(
           'week_start', w.week_start,
           'load_au', w.load_au, 'load_au_est', w.load_au_est,
           'sessions', w.sessions, 'rated_sessions', w.rated_sessions,
           'estimated_sessions', w.estimated_sessions,
           'unrated_no_estimate', w.sessions - w.rated_sessions - w.estimated_sessions,
           'withheld_sessions', w.withheld_sessions,
           'coverage_met', w.coverage_met,
           'usual', case when w.coverage_met and w.usual_min_au is not null then jsonb_build_object(
                           'min_au', w.usual_min_au, 'median_au', w.usual_median_au,
                           'max_au', w.usual_max_au, 'weeks', w.usual_weeks) end,
           'usual_weeks', w.usual_weeks,
           'usual_missing', case when not w.coverage_met then 'vs usual: not enough rated sessions'
                                 when w.usual_min_au is null then 'vs usual: not enough data' end)
    into v_load
    from v_weekly_load_vs_usual w
   where w.user_id = p_user and w.week_start = v_week;
  v_load := jsonb_build_object('line', 'load')
    || coalesce(v_load, jsonb_build_object('week_start', v_week, 'sessions', 0, 'rated_sessions', 0,
                                           'estimated_sessions', 0, 'withheld_sessions', 0))
    || jsonb_build_object(
         'missing', case when v_load is null then 'No sessions yet' end,
         'evidence', public.guardrail_rules_evidence(array['load.coverage', 'load.usual', 'load.estimate']));

  -- Legs: this week's long run against the next one allowed today, and
  -- descent against its usual band. Unknown descent is counted, never zero.
  v_base := public.guardrail_run_baseline(p_user, v_today);
  select jsonb_build_object(
           'runs', l.runs, 'event_runs', l.event_runs,
           'long_run_km', l.long_run_km, 'long_run_elapsed_min', l.long_run_elapsed_min,
           'run_km', l.run_km, 'runs_without_distance', l.runs_without_distance,
           'descent_m', l.descent_m, 'runs_without_descent', l.runs_without_descent,
           'descent_usual', case when l.descent_usual_min is not null then jsonb_build_object(
                                   'min_m', l.descent_usual_min, 'median_m', l.descent_usual_median,
                                   'max_m', l.descent_usual_max, 'weeks', l.descent_usual_weeks) end,
           'descent_usual_weeks', l.descent_usual_weeks,
           'withheld_runs', l.withheld_runs, 'basis_withheld_runs', l.basis_withheld_runs)
    into v_legs
    from v_legs_weekly l
   where l.user_id = p_user and l.week_start = v_week;
  -- Where this week's runs came from (data_origin_policy attribution, shown
  -- wherever a value appears), and how many runs in the window the next
  -- allowed run rests on the model may not see.
  select jsonb_build_object(
           'attribution', coalesce(jsonb_agg(distinct m.attribution)
                                     filter (where m.attribution is not null
                                               and (a.started_at at time zone v_tz)::date >= v_week), '[]'::jsonb),
           'baseline_withheld_runs', count(*) filter (
                                       where not m.model_eligible
                                         and (a.started_at at time zone v_tz)::date
                                             between (v_base ->> 'window_from')::date and (v_base ->> 'window_to')::date))
    into v_origin
    from v_live_activities a
    join lateral (select me.model_eligible, me.attribution
                    from v_activity_model_eligibility me
                   where me.activity_id = a.id and me.user_id = a.user_id
                  offset 0) m on true
   where a.user_id = p_user and public.is_run_sport(a.sport)
     and a.started_at >= (least(v_week, (v_base ->> 'window_from')::date))::timestamp at time zone v_tz;
  v_legs := jsonb_build_object('line', 'legs', 'week_start', v_week)
    || coalesce(v_legs, jsonb_build_object('runs', 0, 'withheld_runs', 0, 'basis_withheld_runs', 0))
    || jsonb_build_object(
         'next_allowed_km', v_base -> 'next_allowed_km', 'next_allowed_min', v_base -> 'next_allowed_min',
         'baseline_runs', v_base -> 'runs', 'baseline_max_km', v_base -> 'max_km',
         'baseline_max_min', v_base -> 'max_min')
    || v_origin
    || jsonb_build_object(
         'missing', case when coalesce((v_legs ->> 'runs')::int, 0) = 0 then 'no runs this week' end,
         'evidence', public.guardrail_rules_evidence(array['spike_cap', 'spike_cap.duration', 'load.usual']));
  v_legs := v_legs || jsonb_build_object('model_eligible',
    coalesce((v_legs ->> 'withheld_runs')::int, 0) = 0 and coalesce((v_legs ->> 'basis_withheld_runs')::int, 0) = 0
    and coalesce((v_legs ->> 'baseline_withheld_runs')::int, 0) = 0);

  -- Strength: e1RM median and its status (v_primary_lift_trend's newest
  -- week). Loads are kg; the client formats them. A fixed-load lift has no
  -- e1RM row and names its benchmark series instead.
  select l.value - 'slot' - 'pinned' || jsonb_build_object('source', v_line_src, 'slot', l.value -> 'slot')
    into v_strength
    from jsonb_array_elements(v_panel) l
   where l.value ->> 'exercise_id' = v_line_ex;
  if v_strength is not null then
    select v_strength || jsonb_build_object(
             'week_start', t.week_start, 'best_e1rm_kg', t.best_e1rm_kg, 'median_e1rm_kg', t.median_e1rm_kg,
             'median_points', t.median_points, 'band_low_kg', t.band_low_kg, 'band_high_kg', t.band_high_kg,
             'compare_median_kg', t.compare_median_kg, 'status', t.status, 'e1rm_sets', t.e1rm_sets,
             'sessions', t.sessions)
      into v_strength
      from (select 1) one
      left join v_primary_lift_trend t on t.user_id = p_user and t.exercise_id = v_line_ex and t.is_latest;
  end if;
  v_strength := jsonb_build_object('line', 'strength') || coalesce(v_strength, '{}'::jsonb)
    || jsonb_build_object('missing', case when v_strength is null then 'no primary lift yet' end);

  -- Feel: energy in this time-of-day bucket, mean (n); open episodes.
  select jsonb_build_object('mean', s.recent_mean, 'n', s.recent_n, 'evaluable', s.evaluable,
                            'lower', s.lower, 'baseline_n', s.baseline_n)
    into v_feel
    from v_wellbeing_signals s
   where s.user_id = p_user and s.item = 'energy_' || v_bucket and s.recent_n > 0;
  v_feel := jsonb_build_object('line', 'feel', 'bucket', v_bucket, 'energy', v_feel,
    'missing', case when v_feel is null then 'not enough check-ins' end,
    'episodes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'episode_id', i.episode_id, 'body_region', i.body_region, 'side', i.side,
               'opened_on', i.opened_on, 'state', i.state,
               'worst_nrs_14d', pc.worst, 'pain_checks_14d', pc.n,
               'next_morning', nm.trend)
               order by i.opened_on desc, i.episode_id)
        from v_injury_state i
        left join lateral (
          select max(p.nrs_0_10) as worst, count(*)::int as n from pain_checks p
           where p.user_id = p_user and p.episode_id = i.episode_id and p.captured_at >= now() - interval '14 days') pc on true
        left join lateral (
          select case when x.nrs > x.prior then 'worse' when x.nrs < x.prior then 'better' when x.nrs = x.prior then 'same' end as trend
            from (select nm.nrs_0_10 as nrs,
                         (select max(p.nrs_0_10) from pain_checks p
                           where p.user_id = p_user and p.episode_id = i.episode_id and p.phase <> 'next_morning'
                             and p.captured_at between nm.captured_at - interval '36 hours' and nm.captured_at) as prior
                    from pain_checks nm
                   where nm.user_id = p_user and nm.episode_id = i.episode_id and nm.phase = 'next_morning'
                     and nm.captured_at >= now() - interval '14 days'
                   order by nm.captured_at desc limit 1) x) nm on true
       where i.user_id = p_user and i.closed_on is null), '[]'::jsonb));

  -- The season sub-line: each current phase, week n of m, and the next A race.
  select jsonb_build_object('name', e.name, 'event_on', e.event_on, 'days_to_go', e.event_on - v_today,
                            'weeks_to_go', (e.event_on - v_today) / 7)
    into v_goal
    from events e
   where e.user_id = p_user and e.discarded_at is null and e.priority = 'A' and e.event_on >= v_today
   order by e.event_on, e.id
   limit 1;
  v_season := case when v_plan_id is null then null else jsonb_build_object(
    'plan_id', v_plan_id, 'lead', v_lead, 'phases', v_season_phases, 'goal', v_goal) end;

  -- Spelled out, never blank.
  v_unknown := case when v_run_plan then '[]'::jsonb else '["planned_runs"]'::jsonb end || '["deliveries"]'::jsonb;

  return jsonb_build_object(
    'today_version', 1,
    'as_of', v_today,
    'tz', v_tz,
    'verdict', v_verdict,
    'season', v_season,
    'lines', jsonb_build_array(v_today_line, v_load, v_legs, v_strength, v_feel),
    'unknown', v_unknown);
end
$function$;

-- The live body (20261225070000) plus done on each session a run answers.
CREATE OR REPLACE FUNCTION public.coach_state(p_user uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c_version constant int := 1;
  -- Spec 5.2: target 2 KB, hard cap 4 KB.
  c_cap_bytes constant int := 4096;
  -- A race within 10% of a lens's distance takes that lens; an ultra is a
  -- race at or above ultra.descent's min_race_km (the catalogue's own line)
  -- and past the marathon's band (#179).
  c_lens_tolerance constant numeric := 0.10;
  c_marathon_km constant numeric := 42.2;
  c_lifts_cap constant int := 4;
  c_allowed_lifts_cap constant int := 4;
  c_flags_cap constant int := 4;
  c_adaptations_cap constant int := 4;
  -- #188: spec 5.2's "last 3".
  c_outcomes_cap constant int := 3;
  c_benchmarks_cap constant int := 3;
  c_tags_cap constant int := 6;
  c_phases_cap constant int := 4;
  c_goals_cap constant int := 6;
  v_tz text;
  v_today date;
  v_week date;
  -- #205: fuel is built (coach_fuel). planned_runs is known only from a running
  -- coach's live plan (ST-53); the engine drafts no runs yet.
  v_unknown text[] := array[]::text[];
  c_plan_sessions_cap constant int := 12;
  v_running jsonb;
  v_rules text[] := array[]::text[];
  -- Weeks holding a run the model may not see (v_legs_weekly.withheld_runs).
  v_withheld_weeks date[] := array[]::date[];
  v_plan record;
  v_season jsonb;
  v_lens jsonb;
  v_goal jsonb;
  v_ultra_km numeric;
  v_km numeric;
  v_lens_name text;
  v_safety jsonb;
  v_load_week jsonb;
  v_load_trend jsonb;
  v_lw v_legs_weekly%rowtype;
  v_row v_legs_weekly%rowtype;
  v_base jsonb;
  v_base_withheld int;
  v_run jsonb;
  v_legs jsonb;
  v_domains jsonb;
  v_anchors jsonb;
  v_strength jsonb;
  v_flags jsonb;
  v_gates jsonb;
  v_not_yet jsonb;
  v_feel jsonb;
  v_fuel jsonb;
  v_gaps jsonb;
  v_sources jsonb;
  v_incomplete boolean;
  v_adapt jsonb;
  v_outcomes jsonb;
  v_allowed jsonb;
  v_aa jsonb;
  v_lift_rules text[];
  v_more_lifts int;
  v_evidence jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_tz := public.app_tz(p_user);
  v_today := public.guardrail_today(p_user);
  v_week := date_trunc('week', v_today::timestamp)::date;

  -- RUNS THE MODEL MAY NOT SEE. Composed from v_legs_weekly, which reads each
  -- run's eligibility through its per-activity probe (#140): one pass gives
  -- this week's row and every week that holds a withheld run. A window is
  -- withheld when any week overlapping it holds one (whole weeks: the
  -- conservative side). Never a per-activity join of
  -- v_activity_model_eligibility here.
  for v_row in select * from v_legs_weekly l where l.user_id = p_user loop
    if v_row.week_start = v_week then v_lw := v_row; end if;
    if coalesce(v_row.withheld_runs, 0) > 0 then v_withheld_weeks := v_withheld_weeks || v_row.week_start; end if;
  end loop;

  -- SEASON: the confirmed live plan, its goals, the current phases. ---------------
  select tp.id, tp.lead, tp.goals, tp.confirmed_at into v_plan
    from training_plans tp
   where tp.user_id = p_user and tp.superseded_at is null
   limit 1;
  if v_plan.id is null then
    v_season := to_jsonb('none'::text);
  elsif v_plan.confirmed_at is null then
    v_season := to_jsonb('unconfirmed'::text);
  else
    v_season := jsonb_build_object(
      'plan_id', v_plan.id,
      'lead', coalesce(v_plan.lead, 'unknown'),
      'goals', coalesce((
        select jsonb_agg(jsonb_build_object('kind', g.value ->> 'kind', 'priority', g.value ->> 'priority')
                 || case when e.id is not null then jsonb_build_object('on', e.event_on, 'km', e.distance_km)
                         else '{}'::jsonb end
                 order by g.ord)
          from jsonb_array_elements(coalesce(v_plan.goals, '[]'::jsonb)) with ordinality g(value, ord)
          left join events e on e.user_id = p_user and e.discarded_at is null
                            and e.id::text = g.value ->> 'event_id'
         where g.ord <= c_goals_cap), '[]'::jsonb),
      -- One entry per phase; a phase that trains both sides lists both tracks.
      'phases', coalesce((
        select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'phase_id', x.phase_id, 'tracks', x.tracks, 'name', x.name, 'kind', x.kind,
                 'started_on', x.started_on, 'week', x.days / 7 + 1,
                 'of_weeks', case when x.ends_on is not null then ceil((x.ends_on - x.started_on + 1) / 7.0)::int end,
                 'block_lead', x.block_lead))
                 order by x.tracks[1])
          from (select s.phase_id, array_agg(s.track order by s.track) as tracks, min(left(s.phase_name, 60)) as name,
                       min(s.phase_kind) as kind, min(s.phase_started_on) as started_on, min(s.current_ends_on) as ends_on,
                       min(s.days_in_phase) as days, min(p.block_lead) as block_lead
                  from v_phase_state s
                  join plan_phases p on p.id = s.phase_id and p.user_id = p_user
                 where s.user_id = p_user and s.plan_id = v_plan.id
                 group by s.phase_id) x), '[]'::jsonb));
  end if;

  -- GOAL LENS: the season's A goal (the earliest upcoming A race first, then
  -- an A strength goal); with no confirmed season, the next A event. ------------
  v_ultra_km := public.guardrail_param(p_user, 'ultra.descent', 'min_race_km');
  if v_plan.confirmed_at is not null then
    select x.g into v_goal
      from (
        select jsonb_strip_nulls(jsonb_build_object('kind', g.value ->> 'kind', 'on', e.event_on,
                                                    'km', e.distance_km, 'from', 'season')) as g,
               case when g.value ->> 'kind' = 'race' then 0 else 1 end as k, e.event_on, g.ord
          from jsonb_array_elements(coalesce(v_plan.goals, '[]'::jsonb)) with ordinality g(value, ord)
          left join events e on e.user_id = p_user and e.discarded_at is null
                            and e.id::text = g.value ->> 'event_id'
         where g.value ->> 'priority' = 'A'
           and (g.value ->> 'kind' <> 'race' or e.event_on >= v_today)
      ) x
     order by x.k, x.event_on nulls last, x.ord
     limit 1;
  end if;
  if v_goal is null then
    select jsonb_strip_nulls(jsonb_build_object('kind', e.kind, 'on', e.event_on, 'km', e.distance_km, 'from', 'events'))
      into v_goal
      from events e
     where e.user_id = p_user and e.discarded_at is null and e.priority = 'A' and e.event_on >= v_today
     order by e.event_on, e.id
     limit 1;
  end if;
  if v_goal is null then
    v_lens := to_jsonb('none'::text);
  else
    v_km := (v_goal ->> 'km')::numeric;
    v_lens_name := case
      when v_goal ->> 'kind' in ('strength_test', 'hypertrophy') then 'strength'
      when v_goal ->> 'kind' <> 'race' then null
      when v_km is null then null
      when abs(v_km - 5) <= 5 * c_lens_tolerance then '5k'
      when abs(v_km - 10) <= 10 * c_lens_tolerance then '10k'
      when abs(v_km - 21.0975) <= 21.0975 * c_lens_tolerance then 'half'
      -- Before the ultra: a marathon entered as 42.2 km is a marathon.
      when abs(v_km - c_marathon_km) <= c_marathon_km * c_lens_tolerance then 'marathon'
      when v_km >= v_ultra_km then 'ultra'
    end;
    if v_lens_name is null then
      v_lens := jsonb_build_object('goal', v_goal, 'lens', 'not_evaluable',
        'reason', case when v_goal ->> 'kind' = 'general' then 'a general goal has no lens'
                       when v_km is null then 'the race distance is unknown'
                       else format('no lens for a %s km race yet (5k, 10k, half, marathon, ultra and strength exist)', v_km) end);
    else
      v_lens := jsonb_build_object('goal', v_goal) || public.coach_goal_lens(v_lens_name);
      v_rules := v_rules || coalesce(array(select jsonb_array_elements_text(v_lens -> 'rules')), '{}');
    end if;
  end if;

  -- SAFETY: TP-12's coach_safety, embedded WITHOUT its screening answers.
  -- Screening reaches the model only through coach_safety in the in-app
  -- coach's own block (TP-12, check-invariants check 6), so get_training_state
  -- never carries it and the privacy sheet's list of clients stays true. Each
  -- verdict keeps its rule, outcome, reason and figures; its tag and sources
  -- are in `evidence`, once.
  v_safety := public.coach_safety(p_user);
  v_rules := v_rules || coalesce(array(select x.value ->> 'rule'
                                         from jsonb_array_elements(coalesce(v_safety -> 'verdicts', '[]'::jsonb)) x), '{}');
  v_safety := jsonb_build_object(
    'blocks_running', coalesce((v_safety ->> 'blocks_running')::boolean, false),
    'blocks_training', coalesce((v_safety ->> 'blocks_training')::boolean, false),
    'refer', coalesce((v_safety ->> 'refer')::boolean, false),
    'verdicts', coalesce((select jsonb_agg(x.value - 'evidence' - 'tag' - 'precedence' order by x.n)
                            from jsonb_array_elements(coalesce(v_safety -> 'verdicts', '[]'::jsonb))
                                 with ordinality x(value, n)), '[]'::jsonb),
    'open_episodes', coalesce(v_safety -> 'open_episodes', '[]'::jsonb),
    'screening', 'not_carried');

  -- LOAD: this week per modality beside the usual band; the two lines. ----------
  -- Rated AU and the estimate stay apart, never one summed figure (spec 3.4).
  select coalesce(jsonb_object_agg(s.modality, jsonb_build_object(
           'load_au', round(s.load_au, 1), 'load_au_est', round(s.load_au_est, 1),
           'sessions', s.sessions, 'rated', s.rated_sessions, 'estimated', s.estimated_sessions,
           'withheld', s.withheld_sessions)), '{}'::jsonb)
    into v_load_week
    from v_weekly_session_load s
   where s.user_id = p_user and s.week_start = v_week;
  v_load_week := jsonb_build_object('week_start', v_week, 'by_modality', v_load_week)
    || coalesce((
      select jsonb_build_object(
               'load_au', round(w.load_au, 1), 'load_au_est', round(w.load_au_est, 1),
               'sessions', w.sessions, 'rated', w.rated_sessions, 'estimated', w.estimated_sessions,
               'withheld', w.withheld_sessions,
               'usual', case when not w.coverage_met then to_jsonb('hidden_low_coverage'::text)
                             when w.usual_min_au is null
                               then jsonb_build_object('weeks', w.usual_weeks, 'band', 'not_enough_data')
                             else jsonb_build_object('min_au', round(w.usual_min_au, 1),
                                                     'median_au', round(w.usual_median_au, 1),
                                                     'max_au', round(w.usual_max_au, 1), 'weeks', w.usual_weeks) end)
        from v_weekly_load_vs_usual w
       where w.user_id = p_user and w.week_start = v_week),
      jsonb_build_object('sessions', 0, 'rated', 0, 'estimated', 0, 'withheld', 0, 'usual', 'unknown'));

  -- The two lines today, and the 6-week line 28 days ago: its 4-week change
  -- as two ends, described, never a target (one read of the view).
  with t as (
    select * from v_load_trend t
     where t.user_id = p_user and t.local_date in (v_today, v_today - 28)
  )
  select jsonb_build_object(
           'au42_per_day', round(t.au42_per_day, 1), 'au7_per_day', round(t.au7_per_day, 1),
           'au42_per_day_28d_ago', (select round(p.au42_per_day, 1) from t p where p.local_date = v_today - 28),
           'sessions_42d', t.sessions_42d, 'rated_42d', t.rated_sessions_42d,
           'estimated_42d', t.estimated_sessions_42d, 'withheld_42d', t.withheld_sessions_42d,
           'sessions_7d', t.sessions_7d, 'rated_7d', t.rated_sessions_7d,
           'coverage_42d_met', t.coverage_42d_met, 'coverage_7d_met', t.coverage_7d_met)
    into v_load_trend
    from t
   where t.local_date = v_today;
  v_load_trend := coalesce(v_load_trend, to_jsonb('unknown'::text));

  -- RUN and LEGS: this week (v_legs_weekly), the next long run allowed. ----------
  v_base := public.guardrail_run_baseline(p_user, v_today);
  select count(*)::int into v_base_withheld
    from unnest(v_withheld_weeks) w
   where w between (v_base ->> 'window_from')::date - 6 and (v_base ->> 'window_to')::date;
  v_run := jsonb_build_object('runs', coalesce(v_lw.runs, 0), 'withheld_runs', coalesce(v_lw.withheld_runs, 0));
  if coalesce(v_lw.runs, 0) = 0 then
    v_run := v_run || jsonb_build_object('moving_min', 0, 'km', 0);
  elsif v_lw.withheld_runs > 0 then
    v_run := v_run || jsonb_build_object('measurements', 'withheld');
  else
    v_run := v_run || jsonb_build_object(
      'moving_min', round(v_lw.run_moving_min, 1), 'km', round(v_lw.run_km, 2),
      'runs_without_distance', v_lw.runs_without_distance,
      'longest_km', round(v_lw.long_run_km, 2), 'longest_min', round(v_lw.long_run_elapsed_min, 1),
      'ascent_m', round(v_lw.ascent_m), 'descent_m', round(v_lw.descent_m),
      'runs_without_descent', v_lw.runs_without_descent);
  end if;
  v_run := v_run || jsonb_build_object(
    'descent_usual', case when coalesce(v_lw.basis_withheld_runs, 0) > 0 then to_jsonb('withheld'::text)
                          when v_lw.descent_usual_min is null then to_jsonb('not_enough_data'::text)
                          else jsonb_build_object('min_m', round(v_lw.descent_usual_min), 'median_m', round(v_lw.descent_usual_median),
                                                  'max_m', round(v_lw.descent_usual_max), 'weeks', v_lw.descent_usual_weeks) end,
    'next_allowed_long_km', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else v_base -> 'next_allowed_km' end,
    'next_allowed_long_min', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else v_base -> 'next_allowed_min' end,
    'baseline_runs', v_base -> 'runs');

  v_legs := case when v_lw.user_id is null then to_jsonb('none_this_week'::text)
                 else jsonb_build_object(
                   'hard_sets', jsonb_build_object(
                     'quadriceps', round(v_lw.quadriceps_sets, 1), 'glutes', round(v_lw.glutes_sets, 1),
                     'hamstrings', round(v_lw.hamstrings_sets, 1), 'calves', round(v_lw.calves_sets, 1),
                     'adductors', round(v_lw.adductors_sets, 1)),
                   'min_dose_sets', v_lw.min_dose_sets) end;

  -- RUN DOMAINS, last 7 local days: model-eligible runs only, the rest counted.
  select jsonb_build_object(
           'runs', count(*) filter (where d.model_eligible),
           'withheld_runs', count(*) filter (where not d.model_eligible),
           'moderate_min', round(coalesce(sum(d.moderate_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'heavy_min', round(coalesce(sum(d.heavy_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'severe_min', round(coalesce(sum(d.severe_s) filter (where d.model_eligible), 0) / 60.0, 1),
           'not_evaluable_min', round(coalesce(sum(d.not_evaluable_s) filter (where d.model_eligible), 0) / 60.0, 1))
    into v_domains
    from v_run_domain_time d
   where d.user_id = p_user and d.started_at >= (v_today - 6)::timestamp at time zone v_tz;

  -- ANCHORS: the live ones, value in its unit; never their inputs. ---------------
  select jsonb_object_agg(z.anchor, jsonb_build_object(
           case z.anchor when 'critical_speed' then 'm_per_s' when 'critical_power' then 'w' else 'bpm' end, z.value,
           'method', z.method, 'confidence', z.confidence, 'measured_on', z.measured_on, 'stale', z.stale)
           || case when z.anchor = 'critical_speed' then jsonb_build_object('d_prime_m', z.d_prime_m)
                   when z.anchor = 'critical_power' then jsonb_build_object('w_prime_j', z.w_prime_j, 'power_source', z.power_source)
                   else '{}'::jsonb end)
    into v_anchors
    from v_zone_sets z
   where z.user_id = p_user and (z.anchor <> 'critical_power' or z.in_use);
  v_anchors := coalesce(v_anchors, '{}'::jsonb);
  if not v_anchors ? 'aet_hr' then
    v_anchors := v_anchors || jsonb_build_object('aet_hr', case when v_anchors ? 'lthr'
      then 'unknown (zones use 0.90 x LTHR, estimated)' else 'unknown' end);
  end if;
  if not v_anchors ? 'critical_speed' then v_anchors := v_anchors || '{"critical_speed": "unknown"}'::jsonb; end if;
  if not v_anchors ? 'lthr' then v_anchors := v_anchors || '{"lthr": "unknown"}'::jsonb; end if;
  if not v_anchors ? 'critical_power' then v_anchors := v_anchors || '{"critical_power": "unknown"}'::jsonb; end if;

  -- STRENGTH: the panel (v_primary_lifts handles name visibility), its newest
  -- e1RM week, and recent benchmarks of visible lifts. ---------------------------
  -- The first c_lifts_cap panel lifts in panel order (slots, then pins), the
  -- same order allowed_today lists them in; the rest are counted. An e1RM lift
  -- carries its newest week's median (n points), band and the median 4 weeks
  -- earlier; a fixed-load lift its kind and load.
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'exercise_id', l.exercise_id, 'lift', l.exercise_name,
           'pinned', case when l.pinned then true end,
           'fixed_kind', l.fixed_kind, 'fixed_load_kg', l.fixed_load_kg,
           'week_start', t.week_start, 'median_e1rm_kg', round(t.median_e1rm_kg, 1), 'n', t.median_points,
           'band_kg', case when t.band_low_kg is not null then jsonb_build_array(round(t.band_low_kg, 1), round(t.band_high_kg, 1)) end,
           'median_4w_ago_kg', round(t.compare_median_kg, 1),
           'status', coalesce(t.status, case when l.chart = 'e1rm' then 'not_enough_data' end)))
           order by l.k) filter (where l.k <= c_lifts_cap), '[]'::jsonb),
         count(*) filter (where l.k > c_lifts_cap)
    into v_strength, v_more_lifts
    from (select pl.*, row_number() over (order by pl.slot nulls last, pl.exercise_id) as k
            from v_primary_lifts pl where pl.user_id = p_user) l
    left join v_primary_lift_trend t on t.user_id = p_user and t.exercise_id = l.exercise_id and t.is_latest
                                    and l.k <= c_lifts_cap;
  v_strength := jsonb_build_object(
    'lifts', v_strength,
    'more_lifts', coalesce(v_more_lifts, 0),
    'benchmarks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'exercise_id', b.exercise_id, 'kind', b.kind, 'load_kg', b.load_kg, 'measure', b.measure,
               'baseline', b.baseline_value, 'latest', b.latest_value, 'latest_on', b.latest_date,
               'sessions', b.sessions_after_baseline + 1)
               order by b.latest_date desc, b.exercise_id)
        from (select b.* from v_strength_benchmarks b
                join exercises e on e.id = b.exercise_id
               where b.user_id = p_user and b.latest_date >= v_today - 84 and b.sessions_after_baseline >= 1
                 and (e.source <> 'custom'
                      or exists (select 1 from exercise_owners o where o.exercise_id = e.id and o.user_id = p_user))
               order by b.latest_date desc, b.exercise_id
               limit c_benchmarks_cap) b), '[]'::jsonb));

  -- FLAGS and GATES. Fatigue flags on visible lifts trained in the last 8
  -- weeks (TP-5's row 8 window); gate results as counts per current phase. ------
  select coalesce(jsonb_agg(jsonb_build_object(
           'exercise_id', f.exercise_id, 'lift', f.name, 'flag', f.flag, 'latest_on', f.latest_on)
           order by f.latest_on desc, f.exercise_id, f.flag), '[]'::jsonb)
    into v_flags
    from (select f.exercise_id, x.name, f.flag, (f.latest_performed_at at time zone v_tz)::date as latest_on
            from v_strength_fatigue_flags f
            join exercises x on x.id = f.exercise_id
                            and (x.source <> 'custom'
                                 or exists (select 1 from exercise_owners o where o.exercise_id = x.id and o.user_id = p_user))
           where f.user_id = p_user
             and (f.latest_performed_at at time zone v_tz)::date >= v_today - 56
           order by f.latest_performed_at desc, f.exercise_id, f.flag
           limit c_flags_cap) f;

  -- #206: and each phase's standing "Not yet" to moving on from it
  -- (phase_not_yet_on, the rule Today's row 7 reads), from the evaluation the
  -- gates line shows. Where the gate results are withheld, "a new gate
  -- passed" would be read from them, so the entry carries the Not yet said in
  -- the phase's current run (phase_not_yet_said_on), marked so.
  select coalesce(jsonb_agg(g.r order by g.track), '[]'::jsonb),
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'phase_id', g.phase_id, 'track', g.track, 'on', g.not_yet_on,
           'gates_since', case when g.withheld then 'withheld' end)) order by g.track)
           filter (where g.not_yet_on is not null)
    into v_gates, v_not_yet
    from (
      select ph.modality as track, ph.phase_id, wh.withheld,
             case when wh.withheld then public.phase_not_yet_said_on(p_user, ph.phase_id)
                  else public.phase_not_yet_on(p_user, ph.phase_id, ev.e) end as not_yet_on,
             case when wh.withheld
                  then jsonb_build_object('phase_id', ph.phase_id, 'track', ph.modality, 'results', 'withheld')
                  else jsonb_build_object('phase_id', ph.phase_id, 'track', ph.modality,
                         'ready', coalesce((ev.e ->> 'ready')::boolean, false),
                         'gates', jsonb_array_length(coalesce(ev.e -> 'all', '[]'::jsonb) || coalesce(ev.e -> 'any', '[]'::jsonb)),
                         'by_status', coalesce((
                           select jsonb_object_agg(st.status, st.n)
                             from (select gg.value ->> 'status' as status, count(*)::int as n
                                     from jsonb_array_elements(coalesce(ev.e -> 'all', '[]'::jsonb) || coalesce(ev.e -> 'any', '[]'::jsonb)) gg
                                    group by 1) st), '{}'::jsonb)) end as r
        from (select s.phase_id, min(s.modality) as modality, min(s.phase_started_on) as started_on
                from v_phase_state s
               where s.user_id = p_user and v_plan.confirmed_at is not null and s.plan_id = v_plan.id
               group by s.phase_id
               order by min(s.modality)
               limit c_phases_cap) ph
        cross join lateral (select ph.modality in ('running', 'both')
                                   and exists (select 1 from unnest(v_withheld_weeks) w where w >= ph.started_on - 6)
                                   as withheld) wh
        cross join lateral (select public.evaluate_phase_gates(p_user, ph.phase_id, v_today) as e) ev
    ) g;
  -- None standing is "none", as season and outcomes say it, never [].
  v_not_yet := coalesce(v_not_yet, to_jsonb('none'::text));

  -- FEEL: energy per bucket (n), tag counts, wellness vs its band (eligible
  -- origins only, the rest counted). Each signal its own line; never combined.
  v_feel := jsonb_build_object(
    'energy', coalesce((
      select jsonb_object_agg(s.item, jsonb_build_object(
               'mean_7d', round(s.recent_mean, 2), 'n_7d', s.recent_n, 'baseline_n', s.baseline_n,
               'lower_than_usual', case when s.lower is null then to_jsonb('not_evaluable'::text) else to_jsonb(s.lower) end))
        from v_wellbeing_signals s where s.user_id = p_user and s.recent_n > 0), '{}'::jsonb),
    'tags', coalesce((
      select jsonb_object_agg(t.tag, jsonb_build_object('last_7d', t.last_7d, 'prior_8w', t.prior_8w))
        from (select * from v_checkin_tag_counts t where t.user_id = p_user and t.last_7d > 0
               order by t.last_7d desc, t.tag limit c_tags_cap) t), '{}'::jsonb),
    'wellness', coalesce((
      select jsonb_object_agg(w.item || ':' || w.source, jsonb_build_object(
               'mean_7d', round(w.recent_mean, 1), 'n_7d', w.recent_n,
               'band_28d', case when w.band_low is not null then jsonb_build_array(round(w.band_low, 1), round(w.band_high, 1)) end,
               'baseline_n', w.baseline_n, 'position', coalesce(w.position, 'not_evaluable')))
        from v_wellness_signals w where w.user_id = p_user and w.model_eligible and w.recent_n > 0), '{}'::jsonb),
    'wellness_withheld', (select count(*)::int from v_wellness_signals w where w.user_id = p_user and not w.model_eligible));

  -- GAPS: v_training_gaps (it already withholds the running side). ---------------
  select jsonb_build_object(
           'lifting', case when g.last_lift_on is null then to_jsonb('unknown'::text)
                           else jsonb_build_object('last_on', g.last_lift_on, 'days', g.days_since_lift, 'band', g.strength_band) end,
           'running', case when g.running_withheld then to_jsonb('withheld'::text)
                           when g.last_run_on is null then to_jsonb('unknown'::text)
                           else jsonb_build_object('last_on', g.last_run_on, 'days', g.days_since_run, 'band', g.running_band) end)
    into v_gaps
    from v_training_gaps g where g.user_id = p_user;
  v_gaps := coalesce(v_gaps, jsonb_build_object('lifting', 'unknown', 'running', 'unknown'));

  -- SOURCES (ST-48): each connection's state and the local day through which
  -- its activities are all in. Runs after that day may be missing, so where a
  -- connection stops before today the run fields say so. No connection is
  -- 'none', and marks nothing: nothing is known to be missing.
  select jsonb_agg(jsonb_build_object(
           'provider', h.provider, 'state', h.state,
           'last_success_on', (h.last_success_at at time zone v_tz)::date,
           'complete_through', (h.complete_through at time zone v_tz)::date) order by h.provider),
         bool_or(h.complete_through is null or (h.complete_through at time zone v_tz)::date < v_today)
    into v_sources, v_incomplete
    from v_integration_health h where h.user_id = p_user;
  v_sources := coalesce(v_sources, to_jsonb('none'::text));
  if v_incomplete then
    v_run := v_run || '{"possibly_incomplete": true}'::jsonb;
    v_domains := v_domains || '{"possibly_incomplete": true}'::jsonb;
    if jsonb_typeof(v_gaps -> 'running') = 'object' then
      v_gaps := jsonb_set(v_gaps, '{running,possibly_incomplete}', 'true'::jsonb);
    end if;
  end if;

  -- ADAPTATIONS: in effect or upcoming (confirmed), and waiting (not stale). ----
  select coalesce(jsonb_agg(a.j order by a.ord, a.starts_on, a.id), '[]'::jsonb) into v_adapt
    from (
      select x.id, x.starts_on, x.ord,
             jsonb_strip_nulls(jsonb_build_object('id', x.id, 'kind', x.kind, 'modality', x.modality,
               'exercise_id', case when x.exercise_id is null then null
                                   when exists (select 1 from exercises e where e.id = x.exercise_id
                                                  and (e.source <> 'custom'
                                                       or exists (select 1 from exercise_owners o
                                                                   where o.exercise_id = e.id and o.user_id = p_user)))
                                   then x.exercise_id end,
               'starts_on', x.starts_on, 'ends_on', x.ends_on, 'status', x.status)) as j
        from (
          select aa.adaptation_id as id, aa.kind, aa.modality, aa.exercise_id, aa.starts_on, aa.ends_on,
                 case when aa.in_effect then 'in_effect' else 'upcoming' end as status, 0 as ord
            from v_active_adaptations aa where aa.user_id = p_user
          union all
          select ap.proposal_id, ap.kind, ap.modality, ap.exercise_id, ap.starts_on, ap.ends_on, 'pending', 1
            from v_adaptation_proposals ap where ap.user_id = p_user and not ap.stale
        ) x
       order by x.ord, x.starts_on, x.id
       limit c_adaptations_cap
    ) a;

  -- OUTCOMES (TP-9, #188): the last three outcomes the check-back job froze,
  -- newest evaluated_on first. Each is its proposal id, kind, modality, the
  -- date it was measured and the measurements AS STORED: what the log showed
  -- then, never recomputed here and never a current metric. A run the model
  -- may not read was counted, never measured, when the job froze it, and
  -- nothing here unmasks it. An outcome naming an exercise the athlete may not
  -- see (the one visibility rule, anywhere in it) is left out whole, so a
  -- frozen row is never edited on its way to the model. None measured yet is
  -- 'none', never an empty list.
  select jsonb_agg(jsonb_build_object(
           'proposal_id', o.proposal_id, 'kind', o.outcome -> 'kind', 'modality', o.outcome -> 'modality',
           'evaluated_on', o.evaluated_on, 'measures', o.outcome -> 'measures')
           order by o.evaluated_on desc, o.created_at desc, o.id)
    into v_outcomes
    from (select ao.id, ao.proposal_id, ao.evaluated_on, ao.outcome, ao.created_at
            from adaptation_outcomes ao
           where ao.user_id = p_user
             and not exists (
               select 1 from jsonb_path_query(ao.outcome, 'lax $.**.exercise_id') x(id)
                where jsonb_typeof(x.id) = 'string'
                  and not exists (select 1 from exercises e
                                   where e.id = x.id #>> '{}'
                                     and (e.source <> 'custom'
                                          or exists (select 1 from exercise_owners eo
                                                      where eo.exercise_id = e.id and eo.user_id = p_user))))
           order by ao.evaluated_on desc, ao.created_at desc, ao.id
           limit c_outcomes_cap) o;
  v_outcomes := coalesce(v_outcomes, to_jsonb('none'::text));

  -- ALLOWED TODAY: the engine's closed lists, compacted (spec 5.3). An action
  -- is its id, its range (load_kg on the step, and load_pct, the figure
  -- propose_adjustment checks), whether it is the lift's default, and the rule
  -- ids that bound it (the first is the rule that decided it). The first
  -- c_allowed_lifts_cap lifts in panel order are listed; the rest are named
  -- in not_shown (propose_adjustment still checks them, and its refusal lists
  -- their allowed loads).
  v_aa := public.guardrail_allowed_actions(p_user, 'strength', '{}'::jsonb);
  with lifts as (
    select a.value ->> 'exercise_id' as exercise_id,
           min((a.value ->> 'from_load_kg')::numeric) as from_kg, min(a.n) as first,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'id', a.value ->> 'id',
             'load_kg', a.value -> 'load_kg', 'load_pct', a.value -> 'load_pct',
             'default', case when (a.value ->> 'default')::boolean then true end,
             'bounded_by', a.value -> 'bounded_by')) order by a.n) as actions
      from jsonb_array_elements(coalesce(v_aa -> 'actions', '[]'::jsonb)) with ordinality a(value, n)
     group by a.value ->> 'exercise_id'
  ), ranked as (
    select l.*, row_number() over (order by l.first) as k from lifts l
  )
  select jsonb_build_object(
           'step_kg', v_aa -> 'params' -> 'step_kg',
           'lifts', coalesce(jsonb_agg(jsonb_build_object(
                      'exercise_id', r.exercise_id, 'from_load_kg', r.from_kg, 'actions', r.actions) order by r.first)
                      filter (where r.k <= c_allowed_lifts_cap), '[]'::jsonb),
           'not_shown', coalesce(jsonb_agg(r.exercise_id order by r.first) filter (where r.k > c_allowed_lifts_cap), '[]'::jsonb)),
         (select coalesce(array_agg(b.rule), '{}')
            from ranked s
            cross join lateral jsonb_array_elements(s.actions) x
            cross join lateral jsonb_array_elements_text(coalesce(x.value -> 'bounded_by', '[]'::jsonb)) b(rule)
           where s.k <= c_allowed_lifts_cap)
    into v_allowed, v_lift_rules
    from ranked r;
  v_allowed := jsonb_build_object('strength', coalesce(v_allowed,
                 jsonb_build_object('step_kg', v_aa -> 'params' -> 'step_kg', 'lifts', '[]'::jsonb, 'not_shown', '[]'::jsonb))
    || jsonb_build_object(
         'held', coalesce((select jsonb_agg(jsonb_build_object('rule', h.value ->> 'rule', 'outcome', h.value ->> 'outcome'))
                             from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '[]'::jsonb),
         'not_evaluable', coalesce((select jsonb_agg(jsonb_build_object('exercise_id', ne.value ->> 'exercise_id',
                                                                         'rule', ne.value ->> 'rule'))
                                      from jsonb_array_elements(coalesce(v_aa -> 'not_evaluable', '[]'::jsonb)) ne), '[]'::jsonb)));
  v_rules := v_rules || coalesce(v_lift_rules, '{}')
    || coalesce(array(select h.value ->> 'rule' from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '{}')
    || coalesce(array(select ne.value ->> 'rule' from jsonb_array_elements(coalesce(v_aa -> 'not_evaluable', '[]'::jsonb)) ne), '{}');
  v_aa := public.guardrail_allowed_actions(p_user, 'running', '{}'::jsonb);
  v_allowed := v_allowed || jsonb_build_object('running', jsonb_build_object(
    'actions', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'id', a.value ->> 'id',
               'max_km', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else a.value -> 'max_km' end,
               'max_min', case when v_base_withheld > 0 then to_jsonb('withheld'::text) else a.value -> 'max_min' end,
               'default', case when (a.value ->> 'default')::boolean then true end,
               'bounded_by', a.value -> 'bounded_by')) order by a.n)
        from jsonb_array_elements(coalesce(v_aa -> 'actions', '[]'::jsonb)) with ordinality a(value, n)), '[]'::jsonb),
    'held', coalesce((select jsonb_agg(jsonb_build_object('rule', h.value ->> 'rule', 'outcome', h.value ->> 'outcome'))
                        from jsonb_array_elements(coalesce(v_aa -> 'held', '[]'::jsonb)) h), '[]'::jsonb)));
  v_rules := v_rules || coalesce(array(select ev.value ->> 'rule'
                                         from jsonb_array_elements(coalesce(v_aa -> 'evidence', '[]'::jsonb)) ev), '{}');

  -- FUEL (#205): coach_fuel(p_user), whole, never recomputed here (TP-11,
  -- spec 5.2). It is a model read: a run the model may not read keeps its
  -- total and gut tap and withholds its g/h, and the gut-training figures are
  -- withheld unless every run in the median may be read. Its actions are
  -- guardrail_allowed_actions' kind 'fuel', so the rules that bound them, and
  -- any safety rule holding them, join the evidence after the strength and
  -- running ones.
  v_fuel := public.coach_fuel(p_user);
  v_rules := v_rules
    || coalesce(array(select b.rule
                        from jsonb_array_elements(case when jsonb_typeof(v_fuel -> 'gut_training' -> 'actions') = 'array'
                                                       then v_fuel -> 'gut_training' -> 'actions' else '[]'::jsonb end)
                             with ordinality x(value, n)
                       cross join lateral jsonb_array_elements_text(coalesce(x.value -> 'bounded_by', '[]'::jsonb))
                             with ordinality b(rule, m)
                       order by x.n, b.m), '{}')
    || coalesce(array(select h.value ->> 'rule'
                        from jsonb_array_elements(case when jsonb_typeof(v_fuel -> 'gut_training' -> 'held') = 'array'
                                                       then v_fuel -> 'gut_training' -> 'held' else '[]'::jsonb end)
                             with ordinality h(value, n)
                       order by h.n), '{}');

  -- RUNNING PLAN (ST-53): the running coach's plan in force, as names and dates,
  -- from this week's Monday to a week from today. 'none': no such plan. It is the
  -- athlete's own supplied text, so no origin policy withholds it.
  select jsonb_build_object('source', p.source_label, 'revision', p.revision,
           'imported_on', (p.confirmed_at at time zone v_tz)::date, 'covers_to', p.covers_to,
           'sessions', (select coalesce(jsonb_agg(jsonb_build_object('on', x.planned_on, 'title', x.title)
                                 || case when x.source_labels = '{}' then '{}'::jsonb else jsonb_build_object('labels', to_jsonb(x.source_labels)) end
                                 || case when x.done then '{"done": true}'::jsonb else '{}'::jsonb end
                                 order by x.planned_on, x.position), '[]'::jsonb)
                          from (select s.planned_on, s.position, s.title, s.source_labels,
                                       exists (select 1 from v_planned_run_matches m where m.user_id = p_user and m.planned_effort_id = s.planned_effort_id) as done
                                  from v_external_plan_sessions s
                                 where s.user_id = p_user and s.planned_on between date_trunc('week', v_today)::date and v_today + 7
                                 order by s.planned_on, s.position limit c_plan_sessions_cap) x))
    into v_running
    from v_external_plans p
   where p.user_id = p_user and p.modality = 'running' and p.state = 'live' and p.covers_to >= v_today;
  if v_running is null then
    v_running := to_jsonb('none'::text);
    v_unknown := v_unknown || 'planned_runs'::text;
  end if;

  -- EVIDENCE: every rule a proposal can stand on (the shown actions' bounds,
  -- the safety verdicts, the lens's rules), once, as {id, tag, source,
  -- population, risk} (TP-13). The model cites these ids.
  select coalesce(jsonb_agg(jsonb_build_object('id', e.value ->> 'rule') || (e.value - 'rule') order by e.n), '[]'::jsonb)
    into v_evidence
    from jsonb_array_elements(public.guardrail_rules_evidence(v_rules)) with ordinality e(value, n);

  if v_load_trend = to_jsonb('unknown'::text) then v_unknown := v_unknown || 'load_trend'::text; end if;
  if v_lens = to_jsonb('none'::text) then v_unknown := v_unknown || 'goal_lens'::text; end if;
  v_unknown := v_unknown || coalesce(array(select 'anchors.' || k from jsonb_each(v_anchors) a(k, v)
                                            where jsonb_typeof(v) = 'string' order by k), '{}');

  return public.coach_state_capped(jsonb_build_object(
    'state_version', c_version,
    'as_of', v_today,
    'tz', v_tz,
    'season', v_season,
    'goal_lens', v_lens,
    'safety', v_safety,
    'load_week', v_load_week,
    'load_trend', v_load_trend,
    'sources', v_sources,
    'running_plan', v_running,
    'run', v_run,
    'run_domains_7d', v_domains,
    'anchors', v_anchors,
    'legs', v_legs,
    'strength', v_strength,
    'flags', v_flags,
    'gates', v_gates,
    'not_yet', v_not_yet,
    'feel_14d', v_feel,
    'fuel', v_fuel,
    'gaps', v_gaps,
    'adaptations', v_adapt,
    'outcomes', v_outcomes,
    'allowed_today', v_allowed,
    'evidence', v_evidence,
    'unknown', to_jsonb(v_unknown),
    'truncated', '[]'::jsonb), c_cap_bytes);
end
$function$;

-- The live body (20261225060000) plus effort_matches.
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
    (58, 'planned_efforts',      array['id'],                      null,               (select count(*) from planned_efforts)),
    -- ST-53: the athlete's word on which run answered which session
    (59, 'effort_matches',       array['id'],                      null,               (select count(*) from effort_matches))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$function$;
