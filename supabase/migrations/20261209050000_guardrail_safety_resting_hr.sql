-- guardrail_safety reads resting HR, so illness.resting_hr can flag (#132).
-- Branch: fix/guardrail-resting-hr. Decision: docs/decisions.md 2026-12-08
-- "guardrail_safety reads resting HR (#132)".
--
-- 20261207060200 passed a NULL resting HR to gr_illness ("nothing records
-- resting HR now"), so the CONVENTION rule illness.resting_hr (more than
-- bpm_above_baseline above the athlete's baseline is a FLAG, never a stop on
-- its own) could never fire. wellness_daily (20261207020300) records it, and
-- v_wellness_signals (20261208150000, TP-4) gives, per athlete, item and
-- origin, the newest night (latest_day, latest_value), its 28-day baseline
-- (baseline_mean), whether that baseline is evaluable, and model_eligible.
--
-- Which night feeds the rule. A row of v_wellness_signals for item
-- resting_hr_bpm qualifies only when ALL of:
--   * model_eligible: guardrail_safety's verdicts reach the model (MCP
--     get_guardrails, the season / program / phase-change checks and their
--     frozen snapshots, the listening loop, coach_safety), and a Garmin-origin
--     value may reach it only when data_origin_policy (or the athlete's
--     data_origin_overrides row) clears it. Withheld origins are never read
--     here, so nothing downstream has to withhold the verdict.
--   * evaluable: TP-4's rule (6 weeks of history, 3 of the last 7 nights, 14
--     of the 28 before, a non-zero SD). A thinner baseline cannot say "above".
--   * fresh: the newest night is today or yesterday in the athlete's app_tz,
--     and p_on IS that today (the view's windows are anchored on the
--     athlete's today; a check for another day does not read this morning's
--     night). Yesterday is allowed because a watch dates a night by the
--     morning it ends and the pull may not have run yet this morning; anything
--     older says nothing about this morning.
-- Of the qualifying rows, the NEWEST night wins, whatever its origin, and it is
-- compared only with its own origin's baseline (origins never share a mean,
-- TP-4). On the same night, a watch-measured origin wins over a typed one
-- ('manual'): the watch measures the same way every night, asleep. With one
-- source (wellness_daily's key is user, day, source) a night has one origin,
-- so that tie-break waits for a second source. No qualifying row: NULL, no
-- flag, exactly the output before this change.
--
-- The flag is its OWN gr_illness call, so it only ever ADDS a verdict.
-- gr_illness returns one verdict and checks a raised resting HR before a past
-- fever's easy days, so feeding the delta into the fever call would have
-- swapped "N easy days after the fever" for the flag. The fever call keeps a
-- NULL resting HR, as before; during a fever the flag is not asked (the
-- fever's block already says no training, which is gr_illness's own order).
-- The threshold is guardrail_param('illness.resting_hr', 'bpm_above_baseline').
-- The verdict quotes the bpm delta (gr_illness's reason and
-- resting_hr_delta), never the raw resting HR or the baseline.
--
-- From pg_get_functiondef of the replayed chain: 20261207060200's body, not
-- replaced since (TP-5, TP-6, TP-7 and TP-12 call it and leave it as it was).
-- Only the resting-HR lines change. gr_illness and the catalogue are as they
-- were. SECURITY INVOKER, STABLE, every read filtered on p_user.

create or replace function public.guardrail_safety(p_user uuid, p_on date default null)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_on date;
  v_verdicts jsonb := '[]'::jsonb;
  v_flag record;
  v_v jsonb;
  v_bone boolean := false;
  v_fever boolean;
  v_fever_days int;
  v_recent_fever_days int;
  v_illness_today boolean;
  v_rhr numeric;
  v_rhr_base numeric;
  v_run_nrs numeric;
  v_lift_nrs numeric;
  v_lift_worse boolean;
  v_reds text[] := '{}';
  v_lifting jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  v_on := coalesce(p_on, public.guardrail_today(p_user));

  for v_flag in
    select f.* from red_flags f
      left join symptom_episodes e on e.id = f.episode_id and e.user_id = p_user
     where f.user_id = p_user
       and ((f.episode_id is not null and e.id is not null and e.closed_on is null)
            or (f.episode_id is null and f.reported_at >= now() - interval '28 days'))
     order by f.reported_at desc
  loop
    v_v := public.gr_red_flags(v_flag.focal_bone_tenderness, v_flag.night_or_rest_pain,
             v_flag.pain_on_single_leg_hop, v_flag.pain_in_daily_activity, v_flag.pain_earlier_in_run)
           || jsonb_build_object('red_flag_id', v_flag.id, 'reported_at', v_flag.reported_at);
    if v_v ->> 'outcome' = 'refer' then v_bone := true; end if;
    if v_v ->> 'outcome' <> 'ok' then v_verdicts := v_verdicts || v_v; end if;
  end loop;

  -- Illness: an ongoing confirmed illness with fever days is a fever; a
  -- recent one with fever days owes easy days. A 'sick' check-in tag
  -- is not a fever, so it asks rather than stops.
  select bool_or(coalesce(d.fever_days, 0) > 0 and (d.ends_on is null or d.ends_on >= v_on)),
         max(d.fever_days) filter (where d.ends_on is null or d.ends_on >= v_on),
         max(d.fever_days) filter (where d.ends_on < v_on
                                     and d.ends_on >= v_on - (d.fever_days
                                         * public.guardrail_param(p_user, 'illness.fever', 'easy_days_per_fever_day'))::int)
    into v_fever, v_fever_days, v_recent_fever_days
    from disruptions d
   where d.user_id = p_user and d.kind = 'illness'
     and d.confirmed_at is not null and d.dismissed_at is null
     and d.starts_on <= v_on;
  -- A 'sick' check-in today is not a fever, so it asks rather than stops.
  select coalesce(bool_or('sick' = any (c.tags)), false) into v_illness_today
    from v_checkins_local c where c.user_id = p_user and c.local_date = v_on;
  -- Resting HR (#132): the newest night the model may see, with an evaluable
  -- baseline, from today or yesterday, against its own origin's 28-day
  -- baseline; the watch before a typed night on the same night. None: NULL.
  select w.latest_value, w.baseline_mean into v_rhr, v_rhr_base
    from v_wellness_signals w
   where w.user_id = p_user and w.item = 'resting_hr_bpm'
     and w.model_eligible and w.evaluable
     and w.today = v_on and w.latest_day >= v_on - 1
   order by w.latest_day desc, w.origin = 'manual', w.origin
   limit 1;
  v_v := public.gr_illness(coalesce(v_fever, false), null, coalesce(v_fever_days, v_recent_fever_days),
           null,
           public.guardrail_param(p_user, 'illness.resting_hr', 'bpm_above_baseline'),
           public.guardrail_param(p_user, 'illness.fever', 'easy_days_per_fever_day'));
  if v_v ->> 'outcome' <> 'ok' or coalesce(v_recent_fever_days, 0) > 0 then
    v_verdicts := v_verdicts || v_v;
  end if;
  -- The flag on its own call, so it adds to a past fever's easy days rather
  -- than replacing them; not asked during a fever, whose block says more.
  if v_rhr is not null and v_rhr_base is not null and not coalesce(v_fever, false) then
    v_v := public.gr_illness(false, null, null, round(v_rhr - v_rhr_base, 1),
             public.guardrail_param(p_user, 'illness.resting_hr', 'bpm_above_baseline'),
             public.guardrail_param(p_user, 'illness.fever', 'easy_days_per_fever_day'));
    if v_v ->> 'outcome' <> 'ok' then v_verdicts := v_verdicts || v_v; end if;
  end if;
  if coalesce(v_illness_today, false) and not coalesce(v_fever, false) then
    v_verdicts := v_verdicts || public.gr_verdict('illness.fever', 'warn',
      'Illness ticked on this morning''s panel: ask about fever or chest symptoms, which mean no training.');
  end if;

  -- Pain in the last 14 days. Episode tissue is not recorded, so the stricter
  -- non-tendon threshold applies to running pain; nothing is inferred from a
  -- free-text body region.
  select max(p.nrs_0_10) into v_run_nrs
    from pain_checks p
   where p.user_id = p_user and p.session_id is null
     and p.captured_at >= now() - interval '14 days';
  v_v := public.gr_pain_running('other', v_run_nrs, null, null, v_bone,
           public.guardrail_param(p_user, 'pain.tendon', 'max_nrs'),
           public.guardrail_param(p_user, 'pain.other', 'max_nrs'));
  if v_v ->> 'outcome' not in ('ok', 'refer') then v_verdicts := v_verdicts || v_v; end if;

  select max(p.nrs_0_10) into v_lift_nrs
    from pain_checks p
   where p.user_id = p_user and p.session_id is not null and p.phase <> 'next_morning'
     and p.captured_at >= now() - interval '14 days';
  select bool_or(nm.nrs_0_10 > prior.nrs) into v_lift_worse
    from pain_checks nm
    cross join lateral (
      select max(p.nrs_0_10) as nrs from pain_checks p
       where p.user_id = p_user and p.phase <> 'next_morning'
         and p.captured_at between nm.captured_at - interval '36 hours' and nm.captured_at
         and (p.episode_id is not distinct from nm.episode_id)) prior
   where nm.user_id = p_user and nm.phase = 'next_morning'
     and nm.captured_at >= now() - interval '14 days';
  v_v := public.gr_pain_lifting(v_lift_nrs, null, v_lift_worse,
           public.guardrail_param(p_user, 'pain.lifting', 'max_nrs'));
  if v_v ->> 'outcome' <> 'ok' then
    v_verdicts := v_verdicts || v_v;
    v_lifting := v_v;
  end if;

  -- REDs: screen items the data can show. Recurrent bone stress: focal bone
  -- tenderness on two or more distinct episodes (or unattached flags) in two
  -- years. Nothing from cycle data or custom readiness items.
  if (select count(distinct coalesce(f.episode_id, f.id)) from red_flags f
       where f.user_id = p_user and f.focal_bone_tenderness
         and f.reported_at >= now() - interval '730 days') >= 2 then
    v_reds := v_reds || 'recurrent_bone_stress'::text;
  end if;
  v_v := public.gr_reds_screen(v_reds);
  if v_v ->> 'outcome' <> 'ok' then v_verdicts := v_verdicts || v_v; end if;

  return jsonb_build_object(
    'on', v_on,
    'blocks_running', exists (select 1 from jsonb_array_elements(v_verdicts) x
                               where x.value ->> 'outcome' in ('block', 'refer')
                                 and x.value ->> 'rule' in ('red_flag.bone_stress', 'pain.other', 'pain.tendon', 'illness.fever')),
    'blocks_training', exists (select 1 from jsonb_array_elements(v_verdicts) x
                                where x.value ->> 'outcome' = 'block' and x.value ->> 'rule' = 'illness.fever'),
    'refer', exists (select 1 from jsonb_array_elements(v_verdicts) x where x.value ->> 'outcome' = 'refer'),
    -- The pain.lifting verdict when it is not ok (null otherwise): a program
    -- check applies it to the lifting days it is about to schedule.
    'lifting', v_lifting,
    'verdicts', v_verdicts);
end
$$;

-- Unchanged from 20261207060200 (create or replace keeps them; restated so
-- this file stands alone): invoker, no anon, the athlete and the service role.
revoke all on function public.guardrail_safety(uuid, date) from public, anon;
grant execute on function public.guardrail_safety(uuid, date) to authenticated, service_role;
