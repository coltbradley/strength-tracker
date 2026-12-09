-- Today verdict row 7 stays quiet after "Not yet" (#156; native-focus X4,
-- decision 6). Branch: fix/row7-not-yet-quiet. Decision: docs/decisions.md
-- 2026-12-09 "Row 7 stays quiet after Not yet (#156)". Approved by the owner
-- in "Native focus and Garmin frames approved" (2026-12-09), decision 6.
--
-- Row 7 ("Ready to move to {next phase}.") fired whenever a current phase's
-- exit gates said ready, a gate passed and a next phase existed
-- (training_picture_today, TP-5). After the athlete answered "Not yet" it kept
-- firing: a coach's proposal has a row to dismiss (phase_transitions.
-- dismissed_at), but nothing read the dismissal, and a card that fires from
-- the gates alone had nowhere to record the answer.
--
-- STORED:
--   report_prompts  kind gains 'phase_advance': the athlete's "Not yet" to a
--                   row-7 card, recorded as a skip (skipped = true). A new
--                   column phase_id names the phase the card was about (the
--                   athlete's own, by a composite key); only a phase_advance
--                   prompt names one, and it must. A column, because two
--                   tracks can each have a phase ready on the same day and
--                   the card names one of them; the time alone cannot say
--                   which. Nullable with no default, so a bulk insert of any
--                   other kind that omits it is still right (NULL).
--                   Written only from the athlete's own session (a guard, as
--                   for a dismissal): the service role, so the coach, cannot
--                   answer "Not yet" for them. No new table, no per-user
--                   setting.
--
-- CHANGED (pg_get_functiondef of the replayed chain, only row 7 edited):
--   training_picture_verdict(jsonb)  #155's body (20261209060000, not replaced
--                   since). A phase fact with not_yet_on set (the day the
--                   athlete said it) never matches row 7: the phase is quiet,
--                   not ranked lower.
--   training_picture_today(uuid)     #175's body (20261209040000, not replaced
--                   since; TP-12 and #132 changed the verdict path before
--                   it). Each current phase's fact gains not_yet_on, set when
--                   the athlete's Not yet still stands.
--
-- "SOMETHING CHANGES", precisely. A Not yet is a phase_advance prompt the
-- athlete skipped (said at responded_at, else scheduled_for, never later than
-- now) or a coach advance from the phase they dismissed (said at dismissed_at).
-- It counts for a current phase when it names that phase and was said in the
-- phase's current run: after the confirmation of the transition that began
-- the run (the confirmed transition into the phase, other than an extension,
-- effective on v_phase_state's phase_started_on), and on or after that day.
-- The newest such Not yet stands, and row 7 stays quiet for the phase, until:
--   1. a new phase starts: the phase is no longer current (an advance, a skip,
--      a drop back, a new season), or a new run of it is confirmed and in
--      effect (repeat, restart, drop back into it); or
--   2. a new gate passes: a gate of the phase passes today that did not pass
--      on the day the Not yet was said, as evaluate_phase_gates measures that
--      day (the same gates, matched by list and position, from the same run
--      start). Gates are measured by the day, so a gate that first passes
--      later that same day is not new.
-- Not a change: time passing, the same gates still passing, a gate that
-- passed then failing and passing again, an extension of the phase, a
-- deadline (at_max). Another Not yet after row 7 returns starts the count
-- again from its own day.
--
-- Rows 1-6, 8 and 9 read nothing new. The season sub-line is unchanged: the
-- phase stays on it, quietly, and the season card still reads
-- evaluate_phase_gates. The Today JSON gains nothing; only row 7's firing
-- changes, and only for an athlete who said Not yet.
--
-- SYNC: none. report_prompts is in sync.never_sync (20261208010000,
-- "server-side prompt scheduling"; TP-10 kept it there), so no stream's shape
-- changes and there is no sync.stream_changed call. The device that wrote the
-- Not yet holds it in its outbox; every device reads the quiet through
-- training_picture_today. phase_transitions (my_plan) is read, not changed.
--
-- PERFORMANCE: two index probes per current phase on every read (the run's
-- confirmation, the newest Not yet), timed by view-perf's existing
-- training_picture_today probes with and without statistics; one more
-- evaluate_phase_gates only when row 7 would fire and a Not yet stands.

-- 1. THE "NOT YET" IN report_prompts ------------------------------------------------
--
-- From 20261209100000's list (TP-10, not changed since), with 'phase_advance'
-- appended. TP-10's rule that only a fuel prompt names a run
-- (report_prompts_fuel_names_its_run) is not touched: it already keeps
-- activity_id null on a phase_advance prompt.
alter table report_prompts drop constraint report_prompts_kind_check;
alter table report_prompts add constraint report_prompts_kind_check check (kind in (
  'daily_readiness', 'ostrc_weekly', 'next_morning_pain', 'followup',
  'session_rpe', 'red_flag', 'stage_check', 'screening', 'fuel', 'phase_advance'));

-- A phase_advance prompt is about one phase, and only it names one. The
-- composite key keeps it to the athlete's own phase.
alter table report_prompts add column phase_id uuid;
alter table report_prompts add constraint report_prompts_phase_user_fkey
  foreign key (phase_id, user_id) references plan_phases (id, user_id) on delete cascade;
alter table report_prompts add constraint report_prompts_phase_advance_names_its_phase
  check ((kind = 'phase_advance') = (phase_id is not null));
-- Covers the foreign key (advisor lint) and the verdict's per-phase probe.
create index idx_prompts_phase on report_prompts (phase_id, user_id) where phase_id is not null;

comment on column report_prompts.phase_id is
  'The phase a phase_advance prompt was about (kind = ''phase_advance'' only, #156). '
  'Skipped, it is the athlete''s "Not yet" to moving on: Today''s row 7 stays quiet for '
  'that phase until a new gate passes or a new phase run starts.';

-- Only the athlete answers "Not yet", as only the athlete dismisses a coach's
-- phase change (guard_phase_transition). The service role has no auth.uid(),
-- so the MCP server and the coach cannot silence row 7 for them.
create or replace function guard_phase_advance_prompt()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if new.kind = 'phase_advance' or (tg_op = 'UPDATE' and old.kind = 'phase_advance') then
    if auth.uid() is null or auth.uid() <> new.user_id
       or (tg_op = 'UPDATE' and auth.uid() <> old.user_id) then
      raise exception 'only the athlete answers "Not yet" to moving on from a phase'
        using errcode = '42501', hint = 'The app records it from the athlete''s own session.';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function guard_phase_advance_prompt() from public, anon, authenticated;

create trigger report_prompts_phase_advance_guard
  before insert or update on report_prompts
  for each row execute function guard_phase_advance_prompt();

-- 2. THE PURE TABLE: ROW 7 SKIPS A QUIET PHASE ----------------------------------------
--
-- #155's body; only row 7's condition and comment change.
CREATE OR REPLACE FUNCTION public.training_picture_verdict(p_facts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_today date;
  v_lead_side text;
  v_c jsonb := '[]'::jsonb;
  v_x jsonb;
  v_rule text;
  v_out text;
  v_side text;
  v_rank int;
  v_item text;
  v_win jsonb;
  v_rows jsonb;
  v_also int;
  v_watch jsonb;
  v_template text;
  v_fill jsonb;
  v_params jsonb;
  v_day date;
  v_since text;
begin
  if p_facts is null or jsonb_typeof(p_facts) <> 'object' or nullif(p_facts ->> 'today', '') is null then
    raise exception 'facts.today is required' using errcode = '22023';
  end if;
  v_today := (p_facts ->> 'today')::date;
  if coalesce(p_facts ->> 'lead', 'balanced') not in ('strength', 'endurance', 'balanced') then
    raise exception 'facts.lead is strength, endurance, balanced or null' using errcode = '22023';
  end if;
  v_lead_side := case p_facts ->> 'lead' when 'strength' then 'lifting' when 'endurance' then 'running' end;

  -- Safety: rows 1-4 by the engine's rule and outcome; the rest are watch items.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'safety', '[]'::jsonb)) loop
    v_rule := v_x ->> 'rule';
    v_out := v_x ->> 'outcome';
    if v_rule = 'red_flag.bone_stress' and v_out = 'refer' then
      v_item := coalesce(nullif((select string_agg(s, ', ') from jsonb_array_elements_text(
                         case when jsonb_typeof(v_x -> 'signs') = 'array' then v_x -> 'signs' else '[]'::jsonb end) s), ''),
                         'a bone-stress sign');
      v_c := v_c || jsonb_build_object('row', 1, 'key', 'red_flag', 'rule', v_rule, 'side', 'running',
        'points_at', 'safety',
        'sort', jsonb_build_array(-coalesce(extract(epoch from (v_x ->> 'reported_at')::timestamptz), 0)),
        'tie', coalesce(v_x ->> 'red_flag_id', ''),
        'template', 'Stop running: {flag}. See a clinician.',
        'fill', jsonb_build_object('flag', v_item),
        'params', jsonb_build_object('flag', v_item, 'signs', coalesce(v_x -> 'signs', '[]'::jsonb),
                                     'red_flag_id', v_x -> 'red_flag_id', 'reported_at', v_x -> 'reported_at'));
    elsif v_rule = 'reds.screen' and v_out = 'refer' then
      v_item := (select string_agg(case s
                    when 'recurrent_bone_stress' then 'recurrent bone stress'
                    when 'athlete_reported_low_energy' then 'low energy you reported'
                    when 'unintended_weight_loss' then 'unintended weight loss'
                    when 'disordered_eating_concern' then 'a concern about eating'
                    when 'coach_concern' then 'a concern your coach raised'
                    else replace(s, '_', ' ') end, ', ')
                   from jsonb_array_elements_text(
                     case when jsonb_typeof(v_x -> 'signs') = 'array' then v_x -> 'signs' else '[]'::jsonb end) s);
      v_item := coalesce(nullif(v_item, ''), 'a REDs screen item');
      v_c := v_c || jsonb_build_object('row', 2, 'key', 'screening', 'rule', v_rule, 'side', null,
        'points_at', 'screening', 'sort', jsonb_build_array(1), 'tie', v_item,
        'template', 'Worth a word with a sports physician: {item}.',
        'fill', jsonb_build_object('item', v_item),
        'params', jsonb_build_object('item', v_item, 'signs', coalesce(v_x -> 'signs', '[]'::jsonb), 'from', 'data'));
    elsif v_rule = 'illness.fever' and v_out = 'block' then
      v_day := nullif(v_x -> 'context' ->> 'since', '')::date;
      v_item := coalesce(nullif(v_x -> 'context' ->> 'symptom', ''), 'fever');
      v_c := v_c || jsonb_build_object('row', 3, 'key', 'illness', 'rule', v_rule, 'side', null,
        'points_at', 'feel', 'sort', jsonb_build_array(coalesce(v_day - date '2000-01-01', 0)), 'tie', v_item,
        -- An unknown start is left out, never guessed.
        'template', case when v_day is null then 'Rest today: {symptom}.' else 'Rest today: {symptom} since {day}.' end,
        'fill', jsonb_build_object('symptom', v_item, 'day', public.training_picture_day(v_day, v_today)),
        'params', jsonb_build_object('symptom', v_item, 'day', v_day));
    elsif (v_rule in ('pain.other', 'pain.tendon') and v_out = 'block')
          or (v_rule = 'pain.lifting' and v_out in ('block', 'warn')) then
      v_side := case when v_rule = 'pain.lifting' then 'lifting' else 'running' end;
      v_rank := case when v_side = v_lead_side then 0 when v_side = 'running' then 1 else 2 end;
      v_day := nullif(v_x -> 'context' ->> 'on', '')::date;
      v_item := coalesce(nullif(v_x -> 'context' ->> 'site', ''), 'pain');
      v_c := v_c || jsonb_build_object('row', 4, 'key', 'pain', 'rule', v_rule, 'side', v_side,
        'points_at', 'feel',
        'sort', jsonb_build_array(case v_out when 'block' then 0 else 1 end,
                                  -coalesce((v_x ->> 'nrs')::numeric, 0), v_rank),
        'tie', v_side,
        'template', case when v_day is null then 'Hold {side}: {site} {nrs}/10.'
                         else 'Hold {side}: {site} {nrs}/10 since {day}.' end,
        'fill', jsonb_build_object('side', v_side, 'site', v_item, 'nrs', coalesce(v_x ->> 'nrs', '?'),
                                   'day', public.training_picture_day(v_day, v_today)),
        'params', jsonb_build_object('side', v_side, 'site', v_item, 'nrs', v_x -> 'nrs', 'day', v_day,
                                     'outcome', v_out));
    elsif v_out <> 'ok' or (v_rule = 'illness.fever' and coalesce((v_x ->> 'easy_days_after')::numeric, 0) > 0) then
      v_item := case
        when v_rule = 'red_flag.bone_stress' then 'pain arriving earlier in each run'
        when v_rule = 'illness.fever' and v_out = 'warn' then 'sick today (fever or chest symptoms mean rest)'
        when v_rule = 'illness.fever' then format('%s easy days after the fever', (v_x ->> 'easy_days_after')::numeric)
        when v_rule = 'illness.resting_hr' then 'resting HR above your baseline'
        else rtrim(coalesce(v_x ->> 'reason', v_rule), '.') end;
      v_c := v_c || jsonb_build_object('row', 9, 'key', 'on_plan', 'rule', v_rule, 'side', null,
        'points_at', 'feel', 'sort', jsonb_build_array(0, 0, 0), 'tie', v_item,
        'template', 'On plan. One thing to watch: {item}.',
        'fill', jsonb_build_object('item', v_item), 'params', jsonb_build_object('item', v_item, 'outcome', v_out));
    end if;
  end loop;

  -- Row 2 also takes screening answers (TP-12) once they exist.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'screening', '[]'::jsonb)) loop
    v_item := coalesce(nullif(v_x ->> 'item', ''), 'a screening answer');
    v_c := v_c || jsonb_build_object('row', 2, 'key', 'screening', 'rule', 'reds.screen', 'side', null,
      'points_at', 'screening', 'sort', jsonb_build_array(0), 'tie', v_item,
      'template', 'Worth a word with a sports physician: {item}.',
      'fill', jsonb_build_object('item', v_item),
      'params', jsonb_build_object('item', v_item, 'from', 'screening', 'asked_on', v_x -> 'asked_on'));
  end loop;

  -- Row 5: a logged gap of 15+ days on a side in play.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'gaps', '[]'::jsonb)) loop
    continue when coalesce((v_x ->> 'days')::int, 0) < 15 or not coalesce((v_x ->> 'in_play')::boolean, false);
    v_side := v_x ->> 'side';
    v_item := public.training_picture_detraining_action(coalesce(v_x -> 'detraining', '{}'::jsonb));
    v_c := v_c || jsonb_build_object('row', 5, 'key', 'returning', 'rule', 'detraining', 'side', v_side,
      'points_at', 'today',
      'sort', jsonb_build_array(case when v_side = v_lead_side then 0 else 1 end, -(v_x ->> 'days')::int,
                                case when v_side = 'running' then 0 else 1 end),
      'tie', v_side,
      'model_eligible', coalesce((v_x ->> 'model_eligible')::boolean, true),
      'template', 'Returning after {n} days off {side}: {action}.',
      'fill', jsonb_build_object('n', (v_x ->> 'days')::int, 'side', v_side, 'action', v_item),
      'params', jsonb_build_object('n', (v_x ->> 'days')::int, 'side', v_side, 'action', v_item,
                                   'last_on', v_x -> 'last_on', 'band', v_x -> 'detraining' -> 'band',
                                   'detraining_action', v_x -> 'detraining' -> 'action'));
  end loop;

  -- Row 6: a decision waiting.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'proposals', '[]'::jsonb)) loop
    v_item := coalesce(nullif(v_x ->> 'summary', ''), 'a proposal');
    v_c := v_c || jsonb_build_object('row', 6, 'key', 'decision_waiting', 'rule', null, 'side', null,
      'points_at', 'proposal',
      'sort', jsonb_build_array(coalesce(extract(epoch from (v_x ->> 'proposed_at')::timestamptz), 0)),
      'tie', coalesce(v_x ->> 'id', ''),
      'template', 'Decision waiting: {summary}.',
      'fill', jsonb_build_object('summary', v_item),
      'params', jsonb_build_object('summary', v_item, 'source', v_x -> 'source', 'id', v_x -> 'id'));
  end loop;

  -- Row 7: the engine says ready, something was measured as passing, and
  -- there is somewhere to move to. #156: not while the athlete's "Not yet"
  -- stands (not_yet_on, the day they said it; training_picture_today decides
  -- that nothing has changed since). The phase is quiet, not ranked lower.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'phases', '[]'::jsonb)) loop
    continue when not coalesce((v_x ->> 'ready')::boolean, false)
               or coalesce((v_x ->> 'passed')::int, 0) < 1
               or nullif(v_x ->> 'next_phase', '') is null
               or nullif(v_x ->> 'not_yet_on', '') is not null;
    v_rank := case when (v_x ->> 'track') = 'strength' and v_lead_side = 'lifting' then 0
                   when (v_x ->> 'track') = 'running' and v_lead_side = 'running' then 0
                   when (v_x ->> 'track') = 'running' then 1
                   when (v_x ->> 'track') = 'strength' then 2 else 3 end;
    v_c := v_c || jsonb_build_object('row', 7, 'key', 'ready_to_move', 'rule', 'phase_gates',
      'side', case v_x ->> 'track' when 'strength' then 'lifting' when 'running' then 'running' end,
      'points_at', 'season', 'sort', jsonb_build_array(v_rank), 'tie', coalesce(v_x ->> 'phase', ''),
      'model_eligible', coalesce((v_x ->> 'model_eligible')::boolean, true),
      'template', 'Ready to move to {next_phase}.',
      'fill', jsonb_build_object('next_phase', v_x ->> 'next_phase'),
      'params', jsonb_build_object('next_phase', v_x ->> 'next_phase', 'phase', v_x -> 'phase',
                                   'phase_id', v_x -> 'phase_id', 'track', v_x -> 'track',
                                   'passed', v_x -> 'passed'));
  end loop;

  -- Row 8: a strength fatigue flag (strength.fatigue_flags). Flags propose; they never act.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'fatigue_flags', '[]'::jsonb)) loop
    v_item := case v_x ->> 'flag'
      when 'e1rm_down' then 'e1RM down two sessions in a row'
      when 'rpe_up_at_load' then 'RPE up at the same load and reps, two sessions in a row'
      when 'missed_reps' then 'missed prescribed reps two sessions in a row'
      else replace(coalesce(v_x ->> 'flag', 'a fatigue flag'), '_', ' ') end;
    v_day := nullif(v_x ->> 'latest_on', '')::date;
    v_c := v_c || jsonb_build_object('row', 8, 'key', 'watch_lift', 'rule', 'strength.fatigue_flags', 'side', 'lifting',
      'points_at', 'strength',
      'sort', jsonb_build_array(case when coalesce((v_x ->> 'on_strength_line')::boolean, false) then 0 else 1 end,
                                coalesce((v_x ->> 'slot')::int, 99),
                                -coalesce(v_day - date '2000-01-01', 0)),
      'tie', coalesce(v_x ->> 'exercise_id', '') || ':' || coalesce(v_x ->> 'flag', ''),
      'template', 'Watch {lift}: {flag}.',
      'fill', jsonb_build_object('lift', coalesce(v_x ->> 'lift', v_x ->> 'exercise_id'), 'flag', v_item),
      'params', jsonb_build_object('lift', coalesce(v_x ->> 'lift', v_x ->> 'exercise_id'), 'flag', v_item,
                                   'exercise_id', v_x -> 'exercise_id', 'flag_kind', v_x -> 'flag',
                                   'latest_on', v_day, 'load_kg', v_x -> 'load_kg', 'reps', v_x -> 'reps'));
  end loop;

  -- Row 9's watch items: pain readings under the rule.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'pain', '[]'::jsonb)) loop
    continue when coalesce((v_x ->> 'nrs')::numeric, 0) <= 0;
    v_day := nullif(v_x ->> 'on', '')::date;
    v_item := coalesce(nullif(v_x ->> 'site', ''), 'pain') || ' ' || (v_x ->> 'nrs') || '/10';
    v_c := v_c || jsonb_build_object('row', 9, 'key', 'on_plan',
      'rule', case when v_x ->> 'side' = 'lifting' then 'pain.lifting' else 'pain.other' end,
      'side', v_x ->> 'side', 'points_at', 'feel',
      'sort', jsonb_build_array(1, -(v_x ->> 'nrs')::numeric, -coalesce(v_day - date '2000-01-01', 0)),
      'tie', v_item,
      'template', 'On plan. One thing to watch: {item}.',
      'fill', jsonb_build_object('item', v_item),
      'params', jsonb_build_object('item', v_item, 'site', v_x -> 'site', 'nrs', v_x -> 'nrs', 'day', v_day,
                                   'side', v_x -> 'side'));
  end loop;

  select x.value into v_win
    from jsonb_array_elements(v_c) x
   order by (x.value ->> 'row')::int, x.value -> 'sort', x.value ->> 'tie'
   limit 1;
  -- Every row that matched, so a caller can see what the winner outranked.
  select coalesce(jsonb_agg(r order by r), '[]'::jsonb) into v_rows
    from (select distinct (x.value ->> 'row')::int as r from jsonb_array_elements(v_c) x) d;

  if v_win is null then
    v_win := jsonb_build_object('row', 9, 'key', 'on_plan', 'rule', null, 'side', null, 'points_at', null,
      'template', 'On plan. Nothing flagged.', 'fill', '{}'::jsonb, 'params', '{}'::jsonb);
  end if;
  select count(*)::int - 1 into v_also
    from jsonb_array_elements(v_c) x where (x.value ->> 'row')::int = (v_win ->> 'row')::int;

  return jsonb_build_object(
    'row', (v_win ->> 'row')::int,
    'key', v_win ->> 'key',
    'sentence', public.training_picture_fill(v_win ->> 'template', v_win -> 'fill'),
    'template', v_win ->> 'template',
    'params', v_win -> 'params',
    'points_at', v_win -> 'points_at',
    'side', v_win -> 'side',
    'rule', v_win -> 'rule',
    'evidence', case when v_win ->> 'rule' is null then null
                     else public.guardrail_evidence(v_win ->> 'rule') end,
    'model_eligible', coalesce((v_win ->> 'model_eligible')::boolean, true),
    'also', greatest(coalesce(v_also, 0), 0),
    'rows', v_rows);
end
$function$;

revoke all on function public.training_picture_verdict(jsonb) from public, anon;
grant execute on function public.training_picture_verdict(jsonb) to authenticated, service_role;

-- 3. THE READ: WHETHER THE ATHLETE'S "NOT YET" STANDS ---------------------------------
--
-- #175's body; only the ROW 7 loop (and four declarations) change. The two
-- statements #175 fenced (v_ineligible_runs, v_origin) are unchanged, as
-- scripts/view-perf.test.mjs reads them.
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
  v_run_at timestamptz;
  v_not_yet timestamptz;
  v_then jsonb;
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
      -- #156: the athlete's "Not yet" to moving on from this phase: a
      -- phase_advance prompt they skipped (a card that fired from the gates
      -- alone), or a coach's advance from this phase they dismissed. Only one
      -- said in the phase's current run counts. The run began with the
      -- confirmed transition into the phase, other than an extension,
      -- effective on the day v_phase_state says it started; a Not yet said
      -- before that confirmation answered an earlier run. The newest stands.
      select max(pt.confirmed_at) into v_run_at
        from phase_transitions pt
       where pt.user_id = p_user and pt.plan_id = v_ph.plan_id and pt.to_phase_id = v_ph.phase_id
         and pt.confirmed_at is not null and pt.kind <> 'extend' and pt.effective_on = v_ph.started_on;
      select max(n.said_at) into v_not_yet
        from (select least(coalesce(rp.responded_at, rp.scheduled_for), now()) as said_at
                from report_prompts rp
               where rp.user_id = p_user and rp.kind = 'phase_advance' and rp.phase_id = v_ph.phase_id
                 and rp.skipped
              union all
              select pt.dismissed_at
                from phase_transitions pt
               where pt.user_id = p_user and pt.plan_id = v_ph.plan_id and pt.from_phase_id = v_ph.phase_id
                 and pt.kind = 'advance' and pt.dismissed_at is not null) n
       where n.said_at > coalesce(v_run_at, '-infinity'::timestamptz)
         and (n.said_at at time zone v_tz)::date >= v_ph.started_on;
      -- It stands until a gate passes that did not pass on the day it was
      -- said, as evaluate_phase_gates measures that day (the same gates, by
      -- list and position, from the same run start). Asked only when row 7
      -- would otherwise fire.
      v_quiet := null;
      if v_not_yet is not null and coalesce((v_eval ->> 'ready')::boolean, false)
         and v_passed > 0 and v_next is not null then
        v_then := public.evaluate_phase_gates(p_user, v_ph.phase_id, (v_not_yet at time zone v_tz)::date);
        if not exists (
             select 1
               from (values ('all'), ('any')) l(list)
               cross join lateral jsonb_array_elements(coalesce(v_eval -> l.list, '[]'::jsonb)) with ordinality g(gate, i)
              where g.gate ->> 'status' = 'pass'
                and (v_then -> l.list -> (g.i::int - 1) ->> 'status') is distinct from 'pass') then
          v_quiet := (v_not_yet at time zone v_tz)::date;
        end if;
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
