-- REDs screening, the server half (ST-131, TP-12). Branch:
-- feat/tp12-reds-screening. Spec:
-- docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 1 (D4), 3.1 (verdict row 2), 5.2 (the coach's `safety` field),
-- 6.4 (screening) and 8 (screening_answers, athlete_training_prefs).
-- Decision: docs/decisions.md 2026-12-08 "REDs screening, server side
-- (TP-12, ST-131)".
--
-- STORED (new):
--   screening_answers  one row per ANSWER SET of one opt-in group: 'general'
--                      (unintended weight loss, recurrent illness, a bone
--                      stress injury ever, fatigue or a performance drop rest
--                      has not fixed) or 'sensitive' (menstrual change,
--                      libido change: their own opt-in). One boolean column
--                      per item; NULL is "not answered". Owner select, insert
--                      and update; the update may only stamp acknowledged_at
--                      and withdrawn_at, once each. No delete policy.
--
-- CHANGED:
--   athlete_training_prefs  (TP-6's row, whose two opt-ins this reads.)
--                      Turning an opt-in ON is the athlete's own act: only
--                      their session may do it. Turning one OFF withdraws
--                      that group's answer sets (stamps withdrawn_at); the
--                      rows stay, nothing is deleted.
--   training_picture_today  Row 2 now takes the athlete's own screening yes
--                      answers, not yet acknowledged, beside the data-derived
--                      REDs items it already read. "screening" leaves its
--                      `unknown` list.
--   report_prompts.kind  gains 'screening' (a skipped screen is recorded, so
--                      the offer never repeats; spec 6.4 and 8).
--
-- DERIVED (nothing stored):
--   screening_catalogue()   the closed item list with the questions, the
--                      referral copy and the privacy sheet: the one source the
--                      app renders and the reads below label items from.
--   v_screening_answers     the LIVE answer sets: not withdrawn, and only
--                      while the group's opt-in is on; is_current marks the
--                      latest set per group, screen_positive whether it holds
--                      a yes. Every read of answers goes through it.
--   screening_referral(uuid)  the yes items of the current, unacknowledged
--                      sets, labelled: what row 2 names and the card shows.
--   coach_safety(uuid)      the state document's `safety` field (spec 5.2):
--                      the guardrail engine's safety verdicts, open pain
--                      episodes, and the screening answers per group while
--                      the athlete is opted in. The in-app coach renders it
--                      into its per-turn context block.
--
-- RULES KEPT:
--   * Never a score. Nothing sums, counts, grades or stratifies the answers:
--     a screen is positive per group (a boolean: any yes), and a yes refers
--     to a sports physician naming the item (reds.screen, STRONG, IOC 2023).
--   * The answers do NOT enter guardrail_safety. guardrail_safety's `refer`
--     blocks phase gates and its verdicts are returned by MCP get_guardrails
--     and frozen into phase-change snapshots; a screening answer must never
--     gate a rule (the menstrual item is cycle data, which never gates), reach
--     an MCP client the athlete did not consent to, or outlive a withdrawal
--     in a frozen snapshot. The referral is the Today verdict's row 2 and the
--     coach's safety field, both read live.
--   * Withdrawn means gone from every read: v_screening_answers, the Today
--     verdict, the coach's safety field, and the sync (a withdrawn row is a
--     tombstone on every device). The row itself is kept, stamped: AGENTS.md
--     forbids hard deletes of user data without an explicit ask (open owner
--     question 7 in the spec).
--   * The service role (the MCP server, the coach) can neither write an
--     answer nor acknowledge a referral nor opt an athlete in: the triggers
--     accept those only from the owner's session (auth.uid()), as zone_sets
--     confirmations. It may withdraw (an operator honouring a request).
--   * Security invoker, nothing SECURITY DEFINER; every read filters p_user.

-- 1. THE ANSWERS ------------------------------------------------------------------
create table screening_answers (
  id                      uuid primary key default gen_random_uuid(),
  user_id                 uuid not null default auth.uid() references auth.users (id) on delete cascade,
  item_group              text not null
    constraint screening_answers_item_group check (item_group in ('general', 'sensitive')),
  -- general (screening_opt_in)
  unintended_weight_loss  boolean,
  recurrent_illness       boolean,
  bone_stress_injury_ever boolean,
  persistent_fatigue      boolean,
  -- sensitive (screening_sensitive_opt_in)
  menstrual_change        boolean,
  libido_change           boolean,
  -- When the athlete answered (the device's clock; an offline answer syncs later).
  asked_at                timestamptz not null default now(),
  acknowledged_at         timestamptz,
  withdrawn_at            timestamptz,
  created_at              timestamptz not null default now(),
  -- A set holds only its own group's items.
  constraint screening_answers_group_items check (case item_group
    when 'general' then menstrual_change is null and libido_change is null
    else unintended_weight_loss is null and recurrent_illness is null
         and bone_stress_injury_ever is null and persistent_fatigue is null end),
  -- Every item is optional, but a set says something: an all-blank screen is
  -- a skip, recorded in report_prompts (kind 'screening'), not an answer.
  constraint screening_answers_says_something check (coalesce(
    unintended_weight_loss, recurrent_illness, bone_stress_injury_ever, persistent_fatigue,
    menstrual_change, libido_change) is not null)
);

comment on table screening_answers is
  'REDs screening (TP-12): one row per answer set of one opt-in group (general; sensitive = '
  'menstrual and libido), one boolean per item, NULL = not answered. Never summed or scored. '
  'Opt-in, written only from the athlete''s session; withdrawal stamps withdrawn_at and every '
  'read (v_screening_answers) excludes the row. Owner select/insert/update (stamps only); no delete.';

-- Leading user_id covers the auth.users foreign key (advisor lint).
create index idx_screening_answers_user on screening_answers (user_id, item_group, asked_at desc);

create or replace function guard_screening_answers()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_opted boolean;
begin
  if tg_op = 'INSERT' then
    if auth.uid() is null or auth.uid() <> new.user_id then
      raise exception 'only the athlete records their own screening answers'
        using errcode = '42501',
              hint = 'Screening answers are entered by the athlete in the app; no service caller writes them.';
    end if;
    if new.acknowledged_at is not null or new.withdrawn_at is not null then
      raise exception 'a screening answer set is written live and unacknowledged; stamp it afterwards'
        using errcode = '23514';
    end if;
    if new.asked_at > now() + interval '5 minutes' then
      raise exception 'a screening answer set cannot be answered in the future (%)', new.asked_at
        using errcode = '23514';
    end if;
    select case new.item_group when 'general' then p.screening_opt_in else p.screening_sensitive_opt_in end
      into v_opted
      from athlete_training_prefs p
     where p.user_id = new.user_id;
    if not coalesce(v_opted, false) then
      raise exception 'the athlete has not opted in to the % screening items', new.item_group
        using errcode = '23514',
              hint = 'Record the opt-in in athlete_training_prefs first; capture is opt-in (spec 6.4).';
    end if;
    new.created_at := now();
    return new;
  end if;

  -- UPDATE: what was answered is fixed; answering again is a new set.
  if (new.id, new.user_id, new.item_group, new.unintended_weight_loss, new.recurrent_illness,
      new.bone_stress_injury_ever, new.persistent_fatigue, new.menstrual_change, new.libido_change,
      new.asked_at, new.created_at)
     is distinct from
     (old.id, old.user_id, old.item_group, old.unintended_weight_loss, old.recurrent_illness,
      old.bone_stress_injury_ever, old.persistent_fatigue, old.menstrual_change, old.libido_change,
      old.asked_at, old.created_at) then
    raise exception 'a screening answer set is fixed once written; answer again to revise it'
      using errcode = '23514';
  end if;
  if old.withdrawn_at is not null
     and (new.acknowledged_at, new.withdrawn_at) is distinct from (old.acknowledged_at, old.withdrawn_at) then
    raise exception 'a withdrawn screening answer set stays withdrawn' using errcode = '23514';
  end if;
  if old.acknowledged_at is not null and new.acknowledged_at is distinct from old.acknowledged_at then
    raise exception 'an acknowledged referral is not un-acknowledged' using errcode = '23514';
  end if;
  if new.acknowledged_at is distinct from old.acknowledged_at then
    -- Acknowledging takes the referral off Today: only the athlete may, so an
    -- injected instruction to the coach cannot silence it.
    if auth.uid() is null or auth.uid() <> new.user_id then
      raise exception 'only the athlete acknowledges a screening referral'
        using errcode = '42501', hint = 'The athlete acknowledges it on the screening card, in the app.';
    end if;
    new.acknowledged_at := now();
  end if;
  if new.withdrawn_at is distinct from old.withdrawn_at then
    -- The athlete, or an operator (no auth.uid()) acting on their request.
    -- Another athlete never reaches this row (RLS).
    if auth.uid() is not null and auth.uid() <> new.user_id then
      raise exception 'only the athlete withdraws their screening answers' using errcode = '42501';
    end if;
    new.withdrawn_at := now();
  end if;
  return new;
end;
$$;

revoke all on function guard_screening_answers() from public, anon, authenticated;

create trigger screening_answers_guard
  before insert or update on screening_answers
  for each row execute function guard_screening_answers();

alter table screening_answers enable row level security;
create policy screening_answers_select on screening_answers
  for select to authenticated using (user_id = (select auth.uid()));
create policy screening_answers_insert on screening_answers
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy screening_answers_update on screening_answers
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 2. THE OPT-INS (athlete_training_prefs, TP-6) -------------------------------------
--
-- From TP-6's definition (20261208161000, not replaced since), with the
-- consent check added: turning a screening opt-in on (or inserting the row
-- with one on) is accepted only from the owner's session.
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
  -- TP-12: consent is the athlete's own act. Off is accepted from anyone (it
  -- only ever withdraws); on only from the athlete's session.
  if (new.screening_opt_in and (tg_op = 'INSERT' or not old.screening_opt_in))
     or (new.screening_sensitive_opt_in and (tg_op = 'INSERT' or not old.screening_sensitive_opt_in)) then
    if auth.uid() is null or auth.uid() <> new.user_id then
      raise exception 'only the athlete opts in to screening, in their own session'
        using errcode = '42501', hint = 'The athlete opts in on the screening sheet, in the app.';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

revoke all on function guard_athlete_training_prefs() from public, anon, authenticated;

-- Opting out withdraws that group's answer sets. It runs as the caller: the
-- athlete (whose update policy on screening_answers lets the stamp through)
-- or the service role.
create or replace function withdraw_screening_on_opt_out()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if old.screening_opt_in and not new.screening_opt_in then
    update screening_answers set withdrawn_at = now()
     where user_id = new.user_id and item_group = 'general' and withdrawn_at is null;
  end if;
  if old.screening_sensitive_opt_in and not new.screening_sensitive_opt_in then
    update screening_answers set withdrawn_at = now()
     where user_id = new.user_id and item_group = 'sensitive' and withdrawn_at is null;
  end if;
  return null;
end;
$$;

revoke all on function withdraw_screening_on_opt_out() from public, anon, authenticated;

create trigger athlete_training_prefs_withdraw_screening
  after update of screening_opt_in, screening_sensitive_opt_in on athlete_training_prefs
  for each row execute function withdraw_screening_on_opt_out();

-- 3. A SKIPPED SCREEN IS RECORDED ---------------------------------------------------
--
-- From 20261207080000's list (not changed since), with 'screening' appended.
-- A skip is a fact and is never refused; the offer (onboarding, a season
-- start) is not an event-driven ask and does not count toward the one-a-day
-- cap (v_event_ask_today is unchanged).
alter table report_prompts drop constraint report_prompts_kind_check;
alter table report_prompts add constraint report_prompts_kind_check check (kind in (
  'daily_readiness', 'ostrc_weekly', 'next_morning_pain', 'followup',
  'session_rpe', 'red_flag', 'stage_check', 'screening'));

-- 4. THE CATALOGUE: items, referral copy, privacy sheet ---------------------------------
--
-- Pure. The app renders the sheet and the card from this, and every read
-- below labels an item from it, so the words the athlete answered and the
-- words a referral names cannot drift apart. `label` completes the referral
-- sentence ("Worth a word with a sports physician: {item}."), lower case.
create or replace function public.screening_catalogue()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'catalogue_version', 1,
    'rule', 'reds.screen',
    'items', jsonb_build_array(
      jsonb_build_object('item', 'unintended_weight_loss', 'group', 'general',
        'question', 'Have you lost weight without meaning to?',
        'label', 'unintended weight loss'),
      jsonb_build_object('item', 'recurrent_illness', 'group', 'general',
        'question', 'Do you keep getting ill, with colds or infections more often than usual?',
        'label', 'recurrent illness'),
      jsonb_build_object('item', 'bone_stress_injury_ever', 'group', 'general',
        'question', 'Have you ever had a bone stress injury, such as a stress fracture?',
        'label', 'a past bone stress injury'),
      jsonb_build_object('item', 'persistent_fatigue', 'group', 'general',
        'question', 'Are you tired, or performing worse, in a way that rest has not fixed?',
        'label', 'fatigue or a drop in performance that rest has not fixed'),
      jsonb_build_object('item', 'menstrual_change', 'group', 'sensitive',
        'question', 'Have your periods stopped or become irregular, other than through contraception, pregnancy or menopause?',
        'label', 'missed or irregular periods'),
      jsonb_build_object('item', 'libido_change', 'group', 'sensitive',
        'question', 'Has your sex drive dropped in a way that is new for you?',
        'label', 'a change in libido')),
    'groups', jsonb_build_object(
      'general', jsonb_build_object('opt_in', 'screening_opt_in',
        'title', 'Health screen',
        'offer', 'A few yes or no questions that sports physicians use to spot under-fuelling (REDs). Every question is optional.'),
      'sensitive', jsonb_build_object('opt_in', 'screening_sensitive_opt_in',
        'title', 'Periods and libido',
        'offer', 'Two more personal questions, with their own switch. Every question is optional.')),
    'referral', jsonb_build_object(
      'template', 'Worth a word with a sports physician: {item}.',
      'card', 'You answered yes to {items}. That is worth talking through with a sports physician, who can look at the whole picture. The app does not grade or diagnose it.',
      'acknowledge', 'Got it'),
    'privacy', jsonb_build_array(
      'While this is on, your answers are sent to the AI model provider (Anthropic) with every message you send the in-app coach, so the coach can take them into account.',
      'The app stores the coach''s replies with your conversation, so a reply that mentions an answer is kept on the server.',
      'Your answers do not go into the coach''s memory unless you type them in a message yourself.',
      'Only you can see your answers. They never reach another account, a shared record, or the evidence saved with a coach note.',
      'Each answer is a yes or a no. Nothing adds them up or turns them into a score, and the app never diagnoses. A yes suggests a word with a sports physician.'),
    'sensitive_privacy', jsonb_build_array(
      'These two questions have their own switch. Everything above applies to them too.'),
    'withdraw', 'Turning this off withdraws your answers: the coach, your Today screen and your other devices stop seeing them straight away. The server keeps the withdrawn answers, marked as withdrawn, in your account and your personal export until your account is deleted.')
$$;

comment on function public.screening_catalogue() is
  'TP-12: the REDs screening items (a closed list in two opt-in groups), the questions, the '
  'referral copy and the privacy sheet. Pure; the app renders it and every screening read '
  'labels items from it.';

revoke all on function public.screening_catalogue() from public, anon;
grant execute on function public.screening_catalogue() to authenticated, service_role;

-- 5. THE LIVE ANSWERS ---------------------------------------------------------------------
--
-- Every read of answers goes through here: not withdrawn, and only while the
-- group's opt-in is on (belt and braces: opting out also stamps the rows).
-- is_current: the latest live set of its group (a newer screen supersedes an
-- older one; an older yes no longer refers). screen_positive: the set holds a
-- yes. Each is a boolean per set, never a count.
create or replace view v_screening_answers with (security_invoker = true) as
select a.id as answer_set_id,
       a.user_id,
       a.item_group,
       a.unintended_weight_loss,
       a.recurrent_illness,
       a.bone_stress_injury_ever,
       a.persistent_fatigue,
       a.menstrual_change,
       a.libido_change,
       a.asked_at,
       (a.asked_at at time zone public.app_tz(a.user_id))::date as asked_on,
       a.acknowledged_at,
       row_number() over (partition by a.user_id, a.item_group
                          order by a.asked_at desc, a.created_at desc, a.id desc) = 1 as is_current,
       coalesce(a.unintended_weight_loss or a.recurrent_illness or a.bone_stress_injury_ever
                or a.persistent_fatigue or a.menstrual_change or a.libido_change, false) as screen_positive
  from screening_answers a
  join athlete_training_prefs p on p.user_id = a.user_id
 where a.withdrawn_at is null
   and case a.item_group when 'general' then p.screening_opt_in else p.screening_sensitive_opt_in end;

comment on view v_screening_answers is
  'TP-12: the athlete''s live REDs screening answer sets (not withdrawn, opt-in on), is_current '
  'per group and screen_positive (any yes). Never a count or a score.';

-- The yes items of the current, unacknowledged sets, labelled, in catalogue
-- order: what the Today verdict's row 2 names. Invoker; every read filters p_user.
create or replace function public.screening_referral(p_user uuid)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select case when count(*) > 0 then jsonb_build_object(
           'items', jsonb_agg(i.value ->> 'item' order by i.ordinality),
           'labels', jsonb_agg(i.value ->> 'label' order by i.ordinality),
           'answer_set_ids', (select jsonb_agg(distinct x.answer_set_id) from v_screening_answers x
                               where x.user_id = p_user and x.is_current and x.screen_positive
                                 and x.acknowledged_at is null),
           'asked_on', max(a.asked_on)) end
    from v_screening_answers a
    join lateral jsonb_array_elements(public.screening_catalogue() -> 'items') with ordinality i(value, ordinality)
      on i.value ->> 'group' = a.item_group
     and coalesce((to_jsonb(a) ->> (i.value ->> 'item'))::boolean, false)
   where a.user_id = p_user and a.is_current and a.acknowledged_at is null
$$;

comment on function public.screening_referral(uuid) is
  'TP-12: the yes items of the athlete''s current, unacknowledged screening answer sets, '
  'labelled from screening_catalogue(), with the sets to acknowledge; null when none. Invoker.';

revoke all on function public.screening_referral(uuid) from public, anon;
grant execute on function public.screening_referral(uuid) to authenticated, service_role;

-- 6. THE TODAY VERDICT: row 2 reads the answers ---------------------------------------------
--
-- From TP-5's definition (20261208170000, not replaced since). Two changes:
-- the screening facts (one entry naming every yes item, so the verdict's
-- `also` never counts answers) go to the precedence table, which already
-- takes them (facts.screening, vectors/server/training_picture_verdict.json),
-- and "screening" leaves `unknown`. Everything else is TP-5's, unchanged.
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
    -- and the phase that follows it on the same side.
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
$$;

comment on function public.training_picture_today(uuid) is
  'The Today glance (training-picture spec 3.1): the one-sentence verdict chosen by the '
  'precedence table (training_picture_verdict) and the five lines (today, load, legs, '
  'strength, feel), each with its counts and, where it states a rule, its evidence. Row 2 '
  'reads the data-derived REDs items and the athlete''s own screening answers (TP-12). The '
  'athlete''s complete read; model_eligible and the withheld counts say what a coach '
  'read must leave out. Computes on read, stores nothing.';

revoke all on function public.training_picture_today(uuid) from public, anon;
grant execute on function public.training_picture_today(uuid) to authenticated, service_role;

-- 7. THE COACH'S SAFETY FIELD (spec 5.2) ---------------------------------------------------
--
-- The state document's `safety` field, built now so the in-app coach reads it
-- every turn (coach/context.ts) and TP-8's coach_state embeds it unchanged:
--   verdicts         guardrail_safety's non-ok verdicts (red flags, illness,
--                    pain over its rule, the data-derived REDs items), each
--                    with its evidence, and whether they hold running or all
--                    training;
--   open_episodes    confirmed open pain episodes: site, since, the worst NRS
--                    in 14 days beside its count of checks, and the latest
--                    next-morning check against the day before;
--   screening        per group: 'not_shared' (opt-in off: no answer leaves
--                    the database), 'not_answered_yet', or the current live
--                    answer set with EVERY item as yes, no or not_answered
--                    (D4: the coach reads the full answers), whether it holds
--                    a yes, and whether the athlete acknowledged the referral.
-- Every input is the athlete's own entry, so nothing here is withheld by
-- data_origin_policy. Invoker; guardrail_assert_caller; every read filters p_user.
create or replace function public.coach_safety(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_tz text;
  v_today date;
  v_safety jsonb;
  v_episodes jsonb;
  v_general boolean;
  v_sensitive boolean;
  v_groups jsonb := '{}'::jsonb;
  v_g text;
  v_set v_screening_answers%rowtype;
  v_items jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_tz := public.app_tz(p_user);
  v_today := public.guardrail_today(p_user);
  v_safety := public.guardrail_safety(p_user, v_today);

  -- Open episodes, as TP-5's Feel line reads them.
  select coalesce(jsonb_agg(jsonb_build_object(
           'episode_id', i.episode_id, 'body_region', i.body_region, 'side', i.side,
           'opened_on', i.opened_on, 'state', i.state,
           'worst_nrs_14d', pc.worst, 'pain_checks_14d', pc.n,
           'next_morning', nm.trend)
           order by i.opened_on desc, i.episode_id), '[]'::jsonb)
    into v_episodes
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
   where i.user_id = p_user and i.closed_on is null;

  -- Screening: only what the athlete has opted in to share, and only live sets.
  select coalesce(p.screening_opt_in, false), coalesce(p.screening_sensitive_opt_in, false)
    into v_general, v_sensitive
    from (select 1) one
    left join athlete_training_prefs p on p.user_id = p_user;
  foreach v_g in array array['general', 'sensitive'] loop
    if not (case v_g when 'general' then v_general else v_sensitive end) then
      v_groups := v_groups || jsonb_build_object(v_g, jsonb_build_object('status', 'not_shared'));
      continue;
    end if;
    select a.* into v_set
      from v_screening_answers a
     where a.user_id = p_user and a.item_group = v_g and a.is_current;
    if not found then
      v_groups := v_groups || jsonb_build_object(v_g, jsonb_build_object('status', 'not_answered_yet'));
      continue;
    end if;
    select jsonb_agg(jsonb_build_object(
             'item', i.value ->> 'item', 'label', i.value ->> 'label',
             'answer', case (to_jsonb(v_set) ->> (i.value ->> 'item'))::boolean
                         when true then 'yes' when false then 'no' else 'not_answered' end)
             order by i.ordinality)
      into v_items
      from jsonb_array_elements(public.screening_catalogue() -> 'items') with ordinality i(value, ordinality)
     where i.value ->> 'group' = v_g;
    v_groups := v_groups || jsonb_build_object(v_g, jsonb_build_object(
      'status', 'answered',
      'answer_set_id', v_set.answer_set_id,
      'asked_on', v_set.asked_on,
      'screen_positive', v_set.screen_positive,
      'referral_acknowledged', v_set.acknowledged_at is not null,
      'items', v_items));
  end loop;

  return jsonb_build_object(
    'safety_version', 1,
    'as_of', v_today,
    'tz', v_tz,
    'blocks_running', coalesce((v_safety ->> 'blocks_running')::boolean, false),
    'blocks_training', coalesce((v_safety ->> 'blocks_training')::boolean, false),
    'refer', coalesce((v_safety ->> 'refer')::boolean, false),
    'verdicts', coalesce(v_safety -> 'verdicts', '[]'::jsonb),
    'open_episodes', v_episodes,
    'screening', v_groups);
end
$$;

comment on function public.coach_safety(uuid) is
  'The coach state document''s `safety` field (training-picture spec 5.2): guardrail_safety''s '
  'verdicts, open pain episodes, and the REDs screening answers per group while the athlete '
  'is opted in (TP-12, D4), never a count or a score. Read by the in-app coach every turn. '
  'SECURITY INVOKER; the signed-in athlete or the service role for one athlete.';

revoke all on function public.coach_safety(uuid) from public, anon;
grant execute on function public.coach_safety(uuid) to authenticated, service_role;

-- 8. SYNC (contract section 9) AND THE PERSONAL EXPORT ---------------------------------------
--
-- screening_answers syncs in my_body, beside red_flags and cycle_context: the
-- athlete's own health entries, which the app shows and writes offline. A
-- withdrawn set fails the stream predicate, so it arrives as a tombstone and
-- leaves every device. New table, backfilled by sync.register: no re-pull.
select sync.register('screening_answers', 'my_body', 'owner', array['id'], '{}', 't.withdrawn_at is null');
select sync.stream_changed('my_body', false,
  'TP-12: screening_answers registered (new table, backfilled; a withdrawn set is a tombstone)');

-- export_catalogue() from its live definition (20261208161000, not replaced
-- since), with screening_answers appended so every existing ordinal stays put.
-- The export is everything the server holds for the athlete, so it includes
-- withdrawn sets, which carry their withdrawn_at.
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
    (49, 'athlete_training_prefs', array['user_id'],               null,               (select count(*) from athlete_training_prefs)),
    -- TP-12: REDs screening answers, withdrawn sets included
    (50, 'screening_answers',    array['id'],                      null,               (select count(*) from screening_answers))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;
