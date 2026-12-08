-- The training picture, part 5: the Today verdict (ST-124, TP-5). Branch:
-- feat/tp5-today-verdict. Spec:
-- docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 2, 3.1 (the precedence table and the five lines), 3.7 (mockups),
-- 7 (evidence), 8 (training_picture_today) and 9 (TP-5). Decision:
-- docs/decisions.md 2026-12-08 "The Today verdict (TP-5, ST-124)".
--
-- Two halves, nothing stored:
--
--   training_picture_verdict(facts jsonb)   PURE (immutable, reads no table).
--       The precedence table: facts in, one sentence out. Replayed from
--       vectors/server/training_picture_verdict.json by
--       scripts/guardrail-vectors.test.mjs, so the native Today (TP-14) can be
--       held to the same answers. The first matching row wins:
--
--         1  open red flag              "Stop running: {flag}. See a clinician."
--         2  screening referral         "Worth a word with a sports physician: {item}."
--         3  fever reported             "Rest today: {symptom} since {day}."
--         4  pain over the rule, or     "Hold {side}: {site} {nrs}/10 since {day}."
--            worse next morning
--         5  logged gap of 15+ days     "Returning after {n} days off {side}: {action}."
--            on a side in play
--         6  pending proposal           "Decision waiting: {summary}."
--         7  a phase's exit gates pass  "Ready to move to {next_phase}."
--         8  strength fatigue flag      "Watch {lift}: {flag}."
--         9  otherwise                  "On plan. Nothing flagged." or
--                                       "On plan. One thing to watch: {item}."
--
--       Rows 1-4 are the guardrail engine's own safety verdicts
--       (guardrail_safety), classified by rule and outcome; nothing here
--       re-judges a threshold. They come from either side and the block lead
--       never demotes one: the lead only breaks a tie INSIDE a row.
--
--   training_picture_today(p_user uuid)   INVOKER, guardrail_assert_caller.
--       Gathers the facts from the existing reads (guardrail_safety,
--       evaluate_phase_gates, gr_detraining, the proposal views,
--       v_strength_fatigue_flags), asks the pure function, and returns the
--       verdict with the five lines (Today, Load, Legs, Strength, Feel), the
--       season sub-line and the list of what is not known. Later rows are
--       gathered only when no earlier row has matched: a row can never be
--       outranked by a later one, so the answer is the same and the
--       expensive reads (the fatigue flags read v_adherence in full) are
--       skipped on a day a safety row already answers.
--
-- What each row reads, and the choices the spec left open (each in the
-- decision entry; the conservative option every time):
--   1  red_flag.bone_stress with outcome refer. The worsening sign alone
--      (pain earlier in each run) is the engine's warn, not a stop: a watch
--      item.
--   2  reds.screen with outcome refer (the data-derived REDs items). The
--      screening answers (TP-12, screening_answers) do not exist yet; the
--      pure function takes them as facts.screening and the read lists
--      "screening" under unknown.
--   3  illness.fever with outcome block. A 'sick' tag without a fever is the
--      engine's warn ("ask about fever"): a watch item. So are the easy days
--      owed after a fever.
--   4  pain.other / pain.tendon block (running), pain.lifting block or warn
--      (lifting; warn is "worse next morning"). The NRS is the verdict's; the
--      site and day are the reading it quotes (the most recent check at that
--      NRS), shown, never judged.
--   5  "in play": the side has a current phase in the live season, or (the
--      lifting side) a planned day today. Without either, a side the athlete
--      simply does not train is not "returning". Gap kind and action are
--      gr_detraining's (what stopped; a confirmed illness or injury
--      overlapping the gap names it), as guardrail_check_phase_change does.
--   6  every coach proposal waiting for the athlete, the same set the
--      proposal cap counts (adaptations not yet stale, phase changes and
--      season drafts against the live plan, disruptions, injury episodes,
--      post-run notes, race debriefs). The oldest is named; `also` counts
--      the rest.
--   7  evaluate_phase_gates' ready, AND at least one gate measured as pass
--      (a phase with no gates, or only athlete-confirmed gates, is never
--      "ready" on nothing), AND a next phase to move to.
--   8  v_strength_fatigue_flags on lifts trained in the last 8 weeks (the
--      Strength panel's window): a flag on a lift nobody trains is stale.
--      Fatigue flags are not a catalogue rule, so this row carries no
--      evidence object (TP-13's reading); see the decision entry.
--   9  watch items: the safety verdicts above that are not stops, then the
--      highest pain reading under its threshold in the last 14 days.
--
-- Rules kept (AGENTS.md; spec section 2):
--   * No composite, no score, no ratio. Counts beside every mean and sum; a
--     missing value is spelled out ("not rated", "not enough check-ins"),
--     never a blank that reads as zero.
--   * RPE nulls are permanent: nothing here requires or averages a rating.
--     Unrated sessions are counted as unrated; the fatigue flag over RPE
--     reads rated sets only (its own view's rule).
--   * Unknown stays unknown: a run with no descent is counted as
--     runs_without_descent, a lift with no rating as unrated, planned runs
--     and deliveries (adaptive section 12, not built) as unknown.
--   * Every rule the verdict or a line states carries {rule, tag, source,
--     population, risk} from guardrail_evidence() (TP-13).
--   * Loads are never written into a sentence: kg is converted client-side
--     (AGENTS.md, units), so a load is a param the client formats.
--   * Origins (data_origin_policy). This is the athlete's own complete read
--     (spec 3.6: Garmin-origin values are SHOWN, with attribution), the way
--     v_legs_weekly is. It carries what a coach read (TP-8) needs to
--     withhold: the Legs line's withheld counts and attribution, and a
--     model_eligible flag on the verdict, false when it rests on an effort
--     the model may not see. The guardrail engine itself judges every
--     effort, whatever its origin.
--   * Security invoker, nothing SECURITY DEFINER, nothing stored. Every read
--     is filtered on p_user (the service role bypasses RLS); an exercise
--     name is read only when the athlete may see it.
--   * Strength never waits on endurance: no strength view reads this; it is
--     a read surface over both halves, like v_weekly_continuity.

-- 1. SMALL PURE HELPERS ---------------------------------------------------------

-- A day as the sentence says it: today, yesterday, a weekday within the
-- week, else "Dec 4". English, fixed (to_char without TM); the client may
-- re-render from the ISO date in params.
create or replace function public.training_picture_day(p_day date, p_today date)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_day is null or p_today is null then null
    when p_day = p_today then 'today'
    when p_day = p_today - 1 then 'yesterday'
    when p_day between p_today - 6 and p_today - 2 then to_char(p_day, 'Dy')
    else to_char(p_day, 'Mon FMDD') end
$$;

-- A number or a [low, high] pair from a verdict, as "90" or "85-90".
create or replace function public.training_picture_range(p jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case jsonb_typeof(p)
    when 'array' then (p ->> 0) || '-' || (p ->> 1)
    when 'number' then p #>> '{}'
  end
$$;

-- gr_detraining's action in words, from its own numbers.
create or replace function public.training_picture_detraining_action(p_verdict jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_verdict ->> 'action'
           when 'continue' then
             case when p_verdict ? 'load_pct'
                  then format('continue at about %s%%', public.training_picture_range(p_verdict -> 'load_pct'))
                  else 'continue' end
           when 'repeat_last_week' then
             format('repeat the last completed week at %s%% volume', public.training_picture_range(p_verdict -> 'volume_pct'))
           when 'drop_back' then
             format('drop back %s weeks', public.training_picture_range(p_verdict -> 'weeks'))
           when 'first_session_reduced' then
             format('first session at about %s%% of the previous load', public.training_picture_range(p_verdict -> 'load_pct'))
           when 'restart_phase' then
             case when p_verdict ? 'load_pct'
                  then format('restart the phase at about %s%%', public.training_picture_range(p_verdict -> 'load_pct'))
                  else 'restart the phase' end
           when 'return_phase' then
             format('come back through a %s phase, gated on pain', replace(p_verdict ->> 'phase_kind', '_', '-'))
           else replace(coalesce(p_verdict ->> 'action', 'see the detraining rule'), '_', ' ')
         end
         || case when coalesce((p_verdict ->> 'easy_days_first')::int, 0) > 0
                 then format(', after %s easy days', (p_verdict ->> 'easy_days_first')::int) else '' end
$$;

-- {placeholder} -> value. Values are display text; a missing one leaves the
-- placeholder visible, which the vectors would catch.
create or replace function public.training_picture_fill(p_template text, p_fill jsonb)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_out text := p_template;
  v_k text;
  v_v text;
begin
  for v_k, v_v in select key, value from jsonb_each_text(coalesce(p_fill, '{}'::jsonb)) loop
    v_out := replace(v_out, '{' || v_k || '}', coalesce(v_v, ''));
  end loop;
  return v_out;
end
$$;

-- 2. THE PRECEDENCE TABLE (pure) ---------------------------------------------------
--
-- facts (every key optional except today; an absent list is "not evaluated",
-- which can only ever leave a LATER row unexamined):
--   today          'YYYY-MM-DD', the athlete's local date
--   lead           strength | endurance | balanced | null (the block lead)
--   safety         guardrail_safety's verdicts, each with an optional
--                  context: {site, on} for pain, {symptom, since} for fever
--   screening      [{item, asked_on}]: yes answers not yet acknowledged (TP-12)
--   gaps           [{side: running|lifting, days, last_on, in_play,
--                    detraining: gr_detraining verdict, model_eligible}]
--   proposals      [{source, id, summary, proposed_at}]
--   phases         [{phase_id, phase, track, ready, passed, next_phase,
--                    model_eligible}]
--   fatigue_flags  [{exercise_id, lift, flag, latest_on, on_strength_line,
--                    slot, load_kg, reps}]
--   pain           [{side, site, nrs, on}]: readings under the rule, for row 9
-- Within a row: rows 1 newest flag; 4 block before warn, higher NRS, the lead
-- side, then running before lifting; 5 the lead side, the longer gap, then
-- running; 6 oldest first; 7 the lead's track, then running, strength, both;
-- 8 the Strength line's lift, panel slot, newest; 9 safety watch items before
-- pain, higher NRS, newest. The lead never moves a candidate between rows.
create or replace function public.training_picture_verdict(p_facts jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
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
  -- there is somewhere to move to.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'phases', '[]'::jsonb)) loop
    continue when not coalesce((v_x ->> 'ready')::boolean, false)
               or coalesce((v_x ->> 'passed')::int, 0) < 1
               or nullif(v_x ->> 'next_phase', '') is null;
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

  -- Row 8: a strength fatigue flag. Flags propose; they never act.
  for v_x in select value from jsonb_array_elements(coalesce(p_facts -> 'fatigue_flags', '[]'::jsonb)) loop
    v_item := case v_x ->> 'flag'
      when 'e1rm_down' then 'e1RM down two sessions in a row'
      when 'rpe_up_at_load' then 'RPE up at the same load and reps, two sessions in a row'
      when 'missed_reps' then 'missed prescribed reps two sessions in a row'
      else replace(coalesce(v_x ->> 'flag', 'a fatigue flag'), '_', ' ') end;
    v_day := nullif(v_x ->> 'latest_on', '')::date;
    v_c := v_c || jsonb_build_object('row', 8, 'key', 'watch_lift', 'rule', null, 'side', 'lifting',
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
$$;

comment on function public.training_picture_verdict(jsonb) is
  'The Today verdict''s precedence table (training-picture spec 3.1), pure: facts in, one '
  'sentence out. First matching row wins; the block lead breaks ties inside a row only. '
  'Replayed from vectors/server/training_picture_verdict.json.';

-- 3. THE READ ----------------------------------------------------------------------

create or replace function public.training_picture_today(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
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
  v_facts jsonb;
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
  v_facts := jsonb_build_object('today', v_today, 'lead', v_lead, 'safety', v_verdicts);
  v_verdict := public.training_picture_verdict(v_facts);

  -- The facts the lines need whatever the verdict: today's planned days, the
  -- last session on each side.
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

  -- ROWS 5-7, only when no earlier row answered.
  if (v_verdict ->> 'row')::int > 4 then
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

    -- Every coach proposal waiting for the athlete (the proposal cap's set).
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

    -- Each current phase's exit gates, as the engine evaluates them, and the
    -- phase that follows it on the same side.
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
          join v_activity_model_eligibility m on m.activity_id = a.id and m.user_id = p_user
         where a.user_id = p_user and public.is_run_sport(a.sport) and not m.model_eligible
           and a.started_at >= (v_today - 400)::timestamp at time zone v_tz;
      end if;
      v_phases := v_phases || jsonb_build_object(
        'phase_id', v_ph.phase_id, 'phase', v_ph.phase_name, 'track', v_ph.modality,
        'ready', coalesce((v_eval ->> 'ready')::boolean, false), 'passed', v_passed,
        'gates', jsonb_array_length(coalesce(v_eval -> 'all', '[]'::jsonb) || coalesce(v_eval -> 'any', '[]'::jsonb)),
        'next_phase', v_next,
        -- A running gate measured over a run the model may not see.
        'model_eligible', v_ph.modality = 'strength'
                          or not exists (select 1 from unnest(v_ineligible_runs) d where d >= v_ph.started_on));
      v_next := null;
    end loop;

    v_facts := v_facts || jsonb_build_object('gaps', v_gaps, 'proposals', v_proposals, 'phases', v_phases);
    v_verdict := public.training_picture_verdict(v_facts);
  end if;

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

  -- ROW 8, only when nothing above answered.
  if (v_verdict ->> 'row')::int > 7 then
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

    v_facts := v_facts || jsonb_build_object('fatigue_flags', v_flags, 'pain', v_pain);
    v_verdict := public.training_picture_verdict(v_facts);
  end if;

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
    join v_activity_model_eligibility m on m.activity_id = a.id and m.user_id = p_user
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
  v_unknown := jsonb_build_array('screening', 'planned_runs', 'deliveries');

  return jsonb_build_object(
    'today_version', 1,
    'as_of', v_today,
    'tz', v_tz,
    'verdict', v_verdict,
    'season', v_season,
    'lines', jsonb_build_array(v_today_line, v_load, v_legs, v_strength, v_feel),
    'unknown', v_unknown);
end
$$;

comment on function public.training_picture_today(uuid) is
  'The Today glance (training-picture spec 3.1): the one-sentence verdict chosen by the '
  'precedence table (training_picture_verdict) and the five lines (today, load, legs, '
  'strength, feel), each with its counts and, where it states a rule, its evidence. The '
  'athlete''s complete read; model_eligible and the withheld counts say what a coach '
  'read must leave out. Computes on read, stores nothing.';

-- 4. GRANTS --------------------------------------------------------------------------
--
-- SECURITY INVOKER throughout. anon gets nothing: an anonymous answer would be
-- computed over no rows and read as "On plan".
do $$
declare
  f text;
begin
  foreach f in array array[
    'training_picture_day(date, date)', 'training_picture_range(jsonb)',
    'training_picture_detraining_action(jsonb)', 'training_picture_fill(text, jsonb)',
    'training_picture_verdict(jsonb)', 'training_picture_today(uuid)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end
$$;
