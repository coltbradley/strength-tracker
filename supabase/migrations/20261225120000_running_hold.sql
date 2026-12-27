-- Today says that running is held, whatever its one sentence says (ST-53, frame P4).
--
-- training_picture_today names one verdict. When a screening answer or lifting pain
-- outranks running pain, the hold on running was nowhere in the answer, so the phone
-- could show a planned run with nothing over it. running_hold carries it: the winning
-- verdict's shape, chosen by the same table from the same guardrail_safety verdicts,
-- and NULL when nothing holds running. Every other field is as it was, and
-- today_version stays 1.
--
-- The body is 20261225080000's, the latest. Only the v_holds and v_hold lines are new.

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
  v_holds jsonb;
  v_hold jsonb;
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

  -- Whether running is held today, whichever row won above: the same table over
  -- only the verdicts guardrail_safety counts as blocks_running, in the same shape,
  -- plus the engine's own reason. NULL: nothing holds running.
  if coalesce((v_safety ->> 'blocks_running')::boolean, false) then
    select jsonb_agg(x.value) into v_holds
      from jsonb_array_elements(v_verdicts) x
     where x.value ->> 'outcome' in ('block', 'refer')
       and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever');
    v_hold := public.training_picture_verdict(jsonb_build_object('today', v_today, 'safety', v_holds));
    v_hold := v_hold || jsonb_build_object('reason', (
      select x.value ->> 'reason' from jsonb_array_elements(v_holds) x
       where x.value ->> 'rule' = v_hold ->> 'rule'
         and x.value ->> 'red_flag_id' is not distinct from v_hold -> 'params' ->> 'red_flag_id'
       limit 1));
  end if;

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
    'running_hold', v_hold,
    'season', v_season,
    'lines', jsonb_build_array(v_today_line, v_load, v_legs, v_strength, v_feel),
    'unknown', v_unknown);
end
$function$;

-- Unchanged: invoker, no anon, the athlete and the service role.
revoke all on function public.training_picture_today(uuid) from public, anon;
grant execute on function public.training_picture_today(uuid) to authenticated, service_role;

comment on function public.training_picture_today(uuid) is
  'The Today glance (training-picture spec 3.1): the one-sentence verdict chosen by the '
  'precedence table (training_picture_verdict), running_hold (whether and why running is '
  'held today, whichever verdict won; null when it is not) and the five lines (today, load, '
  'legs, strength, feel), each with its counts and, where it states a rule, its evidence. The '
  'athlete''s complete read; model_eligible and the withheld counts say what a coach '
  'read must leave out. Computes on read, stores nothing.';
