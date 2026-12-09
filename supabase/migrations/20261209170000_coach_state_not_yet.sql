-- coach_state carries a standing "Not yet" (#206, a #156 follow-up). Branch:
-- fix/coach-state-not-yet. Decision: docs/decisions.md 2026-12-09 "coach_state
-- carries a standing Not yet (#206)".
--
-- #156 (20261209140000) made Today's row 7 ("Ready to move to {next phase}")
-- stay quiet after the athlete's "Not yet". coach_state still reported the
-- phase's gates as ready with no word of it, so the in-app coach could propose
-- the same advance again, and Today then showed it as row 6, a decision
-- waiting, instead.
--
-- ONE RULE. #156 wrote "does the Not yet still stand" inline in
-- training_picture_today. It moves, unchanged, into two invoker functions,
-- and both readers call them:
--   phase_not_yet_said_on(user, phase)   the day of the newest Not yet said in
--                    the phase's CURRENT RUN, or null: none, or the phase is
--                    no longer current. A new phase, or a new run of this one,
--                    clears it here (#156's "a new phase starts").
--   phase_not_yet_on(user, phase, gates) the same day only while no gate passes
--                    in `gates` (the phase's evaluation today) that did not
--                    pass on that day, as evaluate_phase_gates measures it
--                    (#156's "a new gate passes"). The whole rule.
--
-- CHANGED (pg_get_functiondef of the replayed chain; only the edits named):
--   training_picture_today(uuid)  #156's body (20261209140000, not replaced
--                    since). Row 7's inline Not yet becomes one call to
--                    phase_not_yet_on, asked under the same condition as
--                    before (the phase is ready, a gate passed, a next phase
--                    exists). The JSON is unchanged: validate-db compares it
--                    with #156's body at every step of the #206 fixtures and
--                    for #156's athletes, and view-perf's #175 parity test
--                    compares it with TP-12's. #175's two fenced statements
--                    are untouched.
--   coach_state(uuid)  #188's body (20261209120000, not replaced since).
--                    It gains `not_yet`: each current phase of the confirmed
--                    season whose Not yet stands, {phase_id, track, on}, or
--                    "none". Computed in the gates statement from the same
--                    evaluation the gates line shows. Additive, so
--                    state_version stays 1 (TP-8's versioning rule).
--
-- A PHASE WHOSE GATE RESULTS ARE WITHHELD (a running phase with a run the
-- model may not read since it began, TP-8). "A new gate passed" is read from
-- those results, so the document cannot carry it either way. The entry
-- carries the Not yet said in the phase's current run, marked
-- `gates_since: "withheld"`: the first half of the rule alone. The coach holds
-- to the athlete's word until a new run; Today, the athlete's own read, still
-- applies the whole rule and brings row 7 back when a gate passes.
--
-- THE CAP. `not_yet` is never cut, like safety, load_week, run, gaps,
-- allowed_today and the evidence ids. It is what a proposal must respect, at
-- most one short entry per current phase (four, the gates line's cap) and
-- "none" otherwise. A rich athlete's document is cut down to the core (TP-8,
-- #179), gates included, and those are the athletes most likely to be in a
-- season; carried inside gates, their coach would lose the Not yet first.
-- coach_state_capped's body is unchanged: it cuts only the keys it names.
--
-- Security invoker, nothing SECURITY DEFINER, nothing stored. Every read is
-- behind guardrail_assert_caller (phase_not_yet_on's through
-- phase_not_yet_said_on) and filtered on p_user (the service role bypasses
-- RLS). anon executes none of them.

-- 1. THE RULE, ONCE ----------------------------------------------------------------
--
-- #156's statements, moved. A Not yet is a phase_advance prompt the athlete
-- skipped (said at responded_at, else scheduled_for, never later than now) or
-- a coach's advance from the phase they dismissed (said at dismissed_at). It
-- counts when it names the phase and was said in the phase's current run:
-- after the confirmation of the transition that began the run (the confirmed
-- transition into the phase, other than an extension, effective on
-- v_phase_state's phase_started_on), and on or after that day. The newest one.
create or replace function public.phase_not_yet_said_on(p_user uuid, p_phase_id uuid)
returns date
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_tz text;
  v_ph record;
  v_run_at timestamptz;
  v_not_yet timestamptz;
begin
  perform public.guardrail_assert_caller(p_user);
  -- The phase's current run, as training_picture_today and coach_state read
  -- it: no row means the phase is no longer current.
  select s.plan_id, min(s.phase_started_on) as started_on into v_ph
    from v_phase_state s
   where s.user_id = p_user and s.phase_id = p_phase_id
   group by s.phase_id, s.plan_id;
  if v_ph.plan_id is null then
    return null;
  end if;
  v_tz := public.app_tz(p_user);
  select max(pt.confirmed_at) into v_run_at
    from phase_transitions pt
   where pt.user_id = p_user and pt.plan_id = v_ph.plan_id and pt.to_phase_id = p_phase_id
     and pt.confirmed_at is not null and pt.kind <> 'extend' and pt.effective_on = v_ph.started_on;
  select max(n.said_at) into v_not_yet
    from (select least(coalesce(rp.responded_at, rp.scheduled_for), now()) as said_at
            from report_prompts rp
           where rp.user_id = p_user and rp.kind = 'phase_advance' and rp.phase_id = p_phase_id
             and rp.skipped
          union all
          select pt.dismissed_at
            from phase_transitions pt
           where pt.user_id = p_user and pt.plan_id = v_ph.plan_id and pt.from_phase_id = p_phase_id
             and pt.kind = 'advance' and pt.dismissed_at is not null) n
   where n.said_at > coalesce(v_run_at, '-infinity'::timestamptz)
     and (n.said_at at time zone v_tz)::date >= v_ph.started_on;
  return (v_not_yet at time zone v_tz)::date;
end
$$;

-- It stands until a gate passes that did not pass on the day it was said, as
-- evaluate_phase_gates measures that day (the same gates, by list and
-- position, from the same run start). p_gates is the caller's evaluation of
-- the phase today, which both readers already hold; one more evaluation, of
-- the day it was said, runs only when a Not yet was said in this run.
create or replace function public.phase_not_yet_on(p_user uuid, p_phase_id uuid, p_gates jsonb)
returns date
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_on date;
  v_then jsonb;
begin
  if p_gates is null or p_gates ->> 'phase_id' is distinct from p_phase_id::text then
    raise exception 'p_gates is evaluate_phase_gates for this phase, today' using errcode = '22023';
  end if;
  v_on := public.phase_not_yet_said_on(p_user, p_phase_id);
  if v_on is null then
    return null;
  end if;
  v_then := public.evaluate_phase_gates(p_user, p_phase_id, v_on);
  if exists (
       select 1
         from (values ('all'), ('any')) l(list)
         cross join lateral jsonb_array_elements(coalesce(p_gates -> l.list, '[]'::jsonb)) with ordinality g(gate, i)
        where g.gate ->> 'status' = 'pass'
          and (v_then -> l.list -> (g.i::int - 1) ->> 'status') is distinct from 'pass') then
    return null;
  end if;
  return v_on;
end
$$;

comment on function public.phase_not_yet_said_on(uuid, uuid) is
  'The day of the athlete''s newest "Not yet" to moving on from a current phase, said in its current run '
  '(a skipped phase_advance prompt, or a coach advance from it they dismissed); null when none, or when the '
  'phase is no longer current (#156, #206). The first half of phase_not_yet_on''s rule.';
comment on function public.phase_not_yet_on(uuid, uuid, jsonb) is
  'The day of the athlete''s standing "Not yet" to moving on from a current phase, or null: '
  'phase_not_yet_said_on, while no gate in p_gates (evaluate_phase_gates of the phase today) passes that '
  'did not pass on that day. The one rule Today''s row 7 and coach_state''s not_yet read (#156, #206).';

revoke all on function public.phase_not_yet_said_on(uuid, uuid) from public, anon;
revoke all on function public.phase_not_yet_on(uuid, uuid, jsonb) from public, anon;
grant execute on function public.phase_not_yet_said_on(uuid, uuid) to authenticated, service_role;
grant execute on function public.phase_not_yet_on(uuid, uuid, jsonb) to authenticated, service_role;

-- 2. TODAY'S ROW 7 CALLS THE RULE --------------------------------------------------
--
-- #156's body; the ROW 7 loop's Not yet statements become one call, and their
-- three declarations go. The two statements #175 fenced (v_ineligible_runs,
-- v_origin) are unchanged, as scripts/view-perf.test.mjs reads them.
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
   where w.user_id = p_user and w.scheduled_date = v_today;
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
  v_today_line := jsonb_build_object(
    'line', 'today',
    'lift', v_today_days,
    'run', null,
    'run_state', 'unknown',
    'delivery', null,
    'last_lift_on', v_last_lift, 'days_since_lift', v_today - v_last_lift,
    'last_run_on', v_last_run, 'days_since_run', v_today - v_last_run,
    'missing', case when jsonb_array_length(v_today_days) = 0 then 'Nothing planned' end);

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
  v_unknown := jsonb_build_array('planned_runs', 'deliveries');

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

revoke all on function public.training_picture_today(uuid) from public, anon;
grant execute on function public.training_picture_today(uuid) to authenticated, service_role;

-- 3. coach_state CARRIES THE STANDING NOT YET --------------------------------------
--
-- #188's body; the gates statement also returns `not_yet`, which joins the
-- document after `gates`. Nothing else in it changes.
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
  -- race at or above ultra.descent's min_race_km (the catalogue's own line).
  c_lens_tolerance constant numeric := 0.10;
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
  v_unknown text[] := array['fuel', 'planned_runs'];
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
  v_gaps jsonb;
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
      when abs(v_km - 21.0975) <= 21.0975 * c_lens_tolerance then 'half'
      when v_km >= v_ultra_km then 'ultra'
    end;
    if v_lens_name is null then
      v_lens := jsonb_build_object('goal', v_goal, 'lens', 'not_evaluable',
        'reason', case when v_goal ->> 'kind' = 'general' then 'a general goal has no lens'
                       when v_km is null then 'the race distance is unknown'
                       else format('no lens for a %s km race yet (5k, half, ultra and strength exist)', v_km) end);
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
    'run', v_run,
    'run_domains_7d', v_domains,
    'anchors', v_anchors,
    'legs', v_legs,
    'strength', v_strength,
    'flags', v_flags,
    'gates', v_gates,
    'not_yet', v_not_yet,
    'feel_14d', v_feel,
    'fuel', 'unknown',
    'gaps', v_gaps,
    'adaptations', v_adapt,
    'outcomes', v_outcomes,
    'allowed_today', v_allowed,
    'evidence', v_evidence,
    'unknown', to_jsonb(v_unknown),
    'truncated', '[]'::jsonb), c_cap_bytes);
end
$function$;

comment on function public.coach_state(uuid) is
  'The coach''s state document (training-picture spec 5.2): versioned JSON (state_version 1) of '
  'the season, goal lens, safety, load, running, anchors, legs, strength, flags, gates, the athlete''s '
  'standing "Not yet" to moving on from a current phase (not_yet, #206), feel, '
  'gaps, adaptations, the last three measured outcomes (frozen, as stored), the allowed actions '
  'with the rule ids that bound them, and their evidence. '
  'A model read: withholds what data_origin_policy keeps from the model, counts beside every '
  'mean, no ratio or score, capped at 4 KB. Rendered by coach/context.ts; returned by MCP '
  'get_training_state. Computes on read, stores nothing.';

-- The body is unchanged; its list of what is never cut now names not_yet,
-- which it never named among its steps.
comment on function public.coach_state_capped(jsonb, int) is
  'coach_state''s hard cap (spec 5.2: 4 KB): takes the lowest-priority steps, in a fixed order, until the '
  'JSON text fits (a section becomes "truncated"; evidence.detail drops each rule''s source and '
  'population; outcomes.older drops the older outcomes, oldest first; outcomes then cuts the list, never '
  '"none"); never safety, load_week, run, gaps, allowed_today, not_yet or the evidence ids.';

-- Grants as 20261209120000 left them (CREATE OR REPLACE keeps them; restated
-- so this file says what it relies on). anon gets nothing.
revoke all on function public.coach_state(uuid) from public, anon;
grant execute on function public.coach_state(uuid) to authenticated, service_role;
