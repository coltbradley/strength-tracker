-- ST-100 review fixes (CodeRabbit on PR #62), after 080000/080100 merged.
--
-- 1. data_origin_policy (CWE-200): the listening views fed the coach
--    activities whose origin may not reach the model. Endurance session load
--    now carries model_eligible (v_activity_model_eligibility, the most
--    restrictive origin across an effort's copies); the weekly rollup sums
--    eligible efforts only and counts the rest in withheld_sessions; the gap
--    view reads the last ELIGIBLE run, and when a withheld run is newer it
--    says running_withheld and leaves the running side and logged_gap null.
--    Not evaluable, never a fabricated gap. New columns are appended so
--    create or replace keeps the existing ones.
-- 2. guard_adaptation_proposal: a confirmed INSERT whose window has already
--    ended is refused, the same rule as confirming by UPDATE.

create or replace function guard_adaptation_proposal()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_today date;
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms an adaptation, in the app.';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed adaptation'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'', confirmed_at null) instead.';
      end if;
      -- The same rule as confirming later: a window already over cannot be
      -- confirmed into force, whether by UPDATE or by a confirmed INSERT.
      v_today := (now() at time zone app_tz(new.user_id))::date;
      if new.ends_on < v_today then
        raise exception 'this adaptation''s window ended on %; it cannot be confirmed', new.ends_on
          using errcode = '23514';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    -- The scope belongs to the same athlete. phase_id is pinned by its
    -- composite key; a disruption is checked here (its table has no
    -- (id, user_id) key to point at).
    if new.disruption_id is not null and not exists (
         select 1 from disruptions d where d.id = new.disruption_id and d.user_id = new.user_id) then
      raise exception 'disruption % is not this athlete''s', new.disruption_id using errcode = '23514';
    end if;
    return new;
  end if;

  if (new.id, new.user_id, new.kind, new.modality, new.exercise_id, new.phase_id, new.disruption_id,
      new.starts_on, new.ends_on, new.change, new.explanation, new.evidence, new.guardrail,
      new.proposed_by, new.created_at)
     is distinct from
     (old.id, old.user_id, old.kind, old.modality, old.exercise_id, old.phase_id, old.disruption_id,
      old.starts_on, old.ends_on, old.change, old.explanation, old.evidence, old.guardrail,
      old.proposed_by, old.created_at) then
    raise exception 'an adaptation proposal is decided as written; propose a new one'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed adaptation stays confirmed' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses an adaptation'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
      -- A proposal whose window has passed describes a week that is over.
      v_today := (now() at time zone app_tz(old.user_id))::date;
      if old.ends_on < v_today then
        raise exception 'this proposal''s window ended on %; it can only be dismissed', old.ends_on
          using errcode = '23514', hint = 'Ask the coach for a fresh proposal from today''s data.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    else
      new.dismissed_at := now();
      new.confirmed_by := null;
    end if;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace view v_endurance_session_load with (security_invoker = true) as
select a.user_id,
       case when public.is_running_sport(a.sport) then 'running' else 'other' end as modality,
       'activity'::text                                     as source,
       a.id                                                 as source_id,
       (a.started_at at time zone app_tz(a.user_id))::date  as local_date,
       round((coalesce(a.moving_s, a.elapsed_s) / 60.0)::numeric, 1) as duration_min,
       a.perceived_rpe                                      as rpe,
       a.rpe_recorded_at                                    as rpe_recorded_at,
       case when a.perceived_rpe is null then null
            else round((a.perceived_rpe * coalesce(a.moving_s, a.elapsed_s) / 60.0)::numeric, 0)
       end                                                  as load_au,
       false                                                as duration_over_4h,
       -- data_origin_policy: whether this effort may reach the model (every
       -- copy's origin eligible for this athlete). These views feed the coach,
       -- so the rollups below count a withheld effort and show nothing of it.
       coalesce(e.model_eligible, false)                    as model_eligible
  from v_live_activities a
  left join v_activity_model_eligibility e on e.activity_id = a.id and e.user_id = a.user_id
 where not public.is_strength_activity_sport(a.sport);

create or replace view v_weekly_session_load with (security_invoker = true) as
with l as (
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h,
         true as model_eligible
    from v_strength_session_load
  union all
  select user_id, modality, local_date, rpe, load_au, duration_min, duration_over_4h,
         model_eligible
    from v_endurance_session_load
)
select l.user_id,
       date_trunc('week', l.local_date)::date as week_start,
       l.modality,
       (count(*) filter (where l.model_eligible))::int                 as sessions,
       (count(l.rpe) filter (where l.model_eligible))::int             as rated_sessions,
       sum(l.load_au) filter (where l.model_eligible)                  as load_au,
       sum(l.duration_min) filter (where l.model_eligible)             as duration_min,
       (count(*) filter (where l.model_eligible and l.duration_over_4h))::int as over_4h_sessions,
       -- Efforts data_origin_policy keeps from the model: counted, never summed.
       (count(*) filter (where not l.model_eligible))::int             as withheld_sessions
  from l
 group by l.user_id, date_trunc('week', l.local_date)::date, l.modality;

comment on view v_weekly_session_load is
  'Weekly session load per side. rated_sessions is the count the load_au sum rests on; '
  'NULL load_au means nothing was rated, not a rest week. over_4h_sessions counts lifts '
  'whose clock ran past four hours. Endurance sums are model-eligible activities only '
  '(data_origin_policy); withheld_sessions counts the rest and is never summed.';

create or replace view v_training_gaps with (security_invoker = true) as
-- One grouped pass per side (not a correlated subquery per user): the
-- endurance side carries data_origin_policy eligibility, which is an
-- aggregate itself, and must be read once.
with s as (
  select user_id, max(local_date) as last_lift_on
    from v_strength_session_load
   group by user_id
), e as (
  select user_id,
         max(local_date) filter (where modality = 'running' and model_eligible) as last_run_on,
         max(local_date) filter (where modality = 'running')                    as last_any_run_on
    from v_endurance_session_load
   group by user_id
), last_by_side as (
  select coalesce(s.user_id, e.user_id) as user_id,
         (now() at time zone app_tz(coalesce(s.user_id, e.user_id)))::date as today,
         s.last_lift_on, e.last_run_on, e.last_any_run_on
    from s full join e on e.user_id = s.user_id
), days as (
  -- A run newer than every eligible one is withheld (data_origin_policy): the
  -- running side is then NOT evaluable, never a gap. Reading it as a gap would
  -- tell the coach a runner stopped when they did not.
  select b.user_id, b.today, b.last_lift_on,
         (b.last_any_run_on is distinct from b.last_run_on) as running_withheld,
         case when b.last_any_run_on is distinct from b.last_run_on then null else b.last_run_on end as last_run_on,
         (b.today - b.last_lift_on)::int as days_since_lift,
         case when b.last_any_run_on is distinct from b.last_run_on then null
              else (b.today - b.last_run_on)::int end as days_since_run
    from last_by_side b
)
select d.user_id, d.today, d.last_lift_on, d.days_since_lift,
       case when d.days_since_lift is null then null
            when d.days_since_lift <= 7 then 'up_to_7'
            when d.days_since_lift <= 14 then '8_14'
            when d.days_since_lift <= 28 then '15_28'
            else 'over_28' end as strength_band,
       d.last_run_on, d.days_since_run,
       case when d.days_since_run is null then null
            when d.days_since_run <= 7 then 'up_to_7'
            when d.days_since_run <= 14 then '8_14'
            when d.days_since_run <= 28 then '15_28'
            else 'over_28' end as running_band,
       case
         -- With the running side withheld, what stopped cannot be told.
         when d.running_withheld then null
         when d.days_since_run > 7 and d.days_since_lift > 7 then 'total_inactivity'
         when d.days_since_run > 7 and d.days_since_lift <= 7 then 'running_gap'
         when d.days_since_lift > 7 and d.days_since_run <= 7 then 'lifting_gap'
         when d.days_since_run is null and d.days_since_lift > 7 then 'lifting_gap'
         when d.days_since_lift is null and d.days_since_run > 7 then 'running_gap'
         else 'none'
       end as logged_gap,
       d.running_withheld
  from days d;

comment on view v_training_gaps is
  'Days since the last finished lift and the last logged run, with the spec section 7 '
  'detraining band per side. logged_gap describes the log, not the reason; the reason is '
  'a confirmed disruption. Runs are model-eligible ones only (data_origin_policy); when a '
  'withheld run is newer than every eligible one, running_withheld is true and the running '
  'side and logged_gap are null: not evaluable, never a gap.';
