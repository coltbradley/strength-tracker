-- What the watch works out from runs: VO2 max per day, and its lactate
-- threshold heart rate as a PROPOSED anchor. Branch feat/vo2max. Decision:
-- docs/decisions.md 2026-12-28 "VO2 max and threshold heart rate from the watch".
--
-- STORED (new):
--   wellness_daily.vo2max_running   a third-party estimate, stored beside the
--                                   other readings of the watch's day, with the
--                                   row's source and origin. NULL on a day the
--                                   watch made none: never zero, never carried
--                                   forward here.
--   integration_status.vo2max_through, vo2max_ask_after, threshold_ask_after
--                                   how far the pull has read, and when to ask
--                                   again after a refusal.
--   zone_sets.method 'watch_estimate' (lthr only, confidence 'low').
--
-- Nothing about RLS changes: wellness_daily and integration_status are the
-- owner's to read and the sync's to write, zone_sets as TP-6 made it.

alter table public.wellness_daily
  add column vo2max_running numeric(4,1)
    constraint wellness_daily_vo2max_running check (vo2max_running between 10 and 99.9);

comment on column public.wellness_daily.vo2max_running is
  'The watch''s own VO2 max estimate from running (ml/kg/min), on a day it made a new one. An estimate of '
  'the vendor''s, read as a change over months, never as a level. NULL: none that day.';
comment on table public.wellness_daily is
  'Resting HR, overnight HRV and sleep duration per day, and the watch''s running VO2 max estimate on days it '
  'made one. Each nullable (unknown, never zero). Never a composite score.';

alter table public.integration_status
  add column vo2max_through date,
  add column vo2max_ask_after timestamptz,
  add column threshold_ask_after timestamptz;

comment on column public.integration_status.vo2max_through is
  'Last day VO2 max was asked for with an answer, an empty one included. NULL: never.';
comment on column public.integration_status.vo2max_ask_after is
  'Garmin refused VO2 max, or its answer could not be read: not asked again before this. Not an error of the run.';
comment on column public.integration_status.threshold_ask_after is
  'The threshold heart rate is asked for about once a week, and not before this.';

-- The method, for LTHR alone. confidence is generated from the method and gives
-- 'low'. Added to the rule as it stands: 20261229210000 (another branch) adds
-- methods of its own, and neither may take the other's away.
do $$
declare
  v_rule text := (select pg_get_expr(conbin, conrelid) from pg_constraint
                   where conrelid = 'public.zone_sets'::regclass and conname = 'zone_sets_method');
begin
  alter table public.zone_sets drop constraint zone_sets_method;
  execute format('alter table public.zone_sets add constraint zone_sets_method check '
                 '(%s or (anchor = ''lthr'' and method = ''watch_estimate''))', v_rule);
end
$$;

-- The watch's threshold becomes a proposal, on the nightly engine's rules:
-- nothing while one waits for this anchor, nothing within the noise of the
-- value in use or of one dismissed in the last 56 days. Two more of its own: a
-- tested value (medium or high confidence), or one set by hand, outranks the
-- watch until it is stale, and only the athlete's own session can confirm it (guard_zone_set).
create function public.propose_watch_threshold(p_user uuid, p_bpm int)
returns boolean
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_today date := (now() at time zone public.app_tz(p_user))::date;
  v_noise numeric := public.guardrail_param(p_user, 'zones.change_threshold', 'hr_bpm');
  v_live  record;
  v_state jsonb;
begin
  if auth.uid() is not null then
    raise exception 'the watch''s threshold is proposed by the sync, not by an athlete' using errcode = '42501';
  end if;
  if p_bpm is null or p_bpm not between 80 and 230 then
    raise exception 'a threshold heart rate of % is outside 80-230 bpm', p_bpm using errcode = '22023';
  end if;
  -- Two pulls at once propose once.
  perform pg_advisory_xact_lock(hashtextextended('watch_threshold:' || p_user::text, 0));

  if exists (select 1 from zone_sets z
              where z.user_id = p_user and z.anchor = 'lthr' and z.dismissed_at is null and z.confirmed_at is null)
     or exists (select 1 from zone_sets z
                 where z.user_id = p_user and z.anchor = 'lthr' and z.dismissed_at > now() - interval '56 days'
                   and abs(z.value - p_bpm) <= v_noise) then
    return false;
  end if;
  select z.zone_set_id, z.value, z.method, z.confidence, z.stale into v_live
    from v_zone_sets z where z.user_id = p_user and z.anchor = 'lthr' limit 1;
  if found and (abs(v_live.value - p_bpm) <= v_noise
                or ((v_live.confidence <> 'low' or v_live.method = 'by_hand') and not coalesce(v_live.stale, false))) then
    return false;
  end if;

  -- #189: how it was made, as the engine stores it. Not a model, so no prompt and no model.
  v_state := public.coach_state(p_user);
  begin
    insert into zone_sets (user_id, anchor, method, value, measured_on, inputs, note, proposed_by, confirmed_at,
                           state_doc_sha256, state_version, prompt_version, model_id)
    values (p_user, 'lthr', 'watch_estimate', p_bpm, v_today,
            jsonb_build_object('source', 'garmin', 'origin', 'garmin_api', 'field', 'lactateThresholdHeartRateUsed',
                               'read_on', v_today, 'current_zone_set_id', v_live.zone_set_id,
                               'current_value', v_live.value, 'noise_band', v_noise),
            'The threshold heart rate your Garmin uses for its own zones: what the watch estimated, or a number typed '
            'into Garmin Connect. Read on this day; Garmin does not say when it was measured. In one study it was '
            '11 bpm out on average, so a 30-minute time trial is better.',
            'engine', null,
            public.state_doc_sha256(v_state), (v_state ->> 'state_version')::int, null, null);
  exception when sqlstate '54000' then
    return false; -- eight proposals wait already; asked again next time
  end;
  return true;
end
$$;

comment on function public.propose_watch_threshold(uuid, int) is
  'The watch''s lactate threshold heart rate as an unconfirmed zone_sets row (lthr, watch_estimate, engine). True '
  'when one was written. Not while a proposal waits, not within the noise of the live or a lately dismissed value, '
  'not over a tested or hand-set value that is not stale. Service role only: endurance-sync calls it.';
revoke all on function public.propose_watch_threshold(uuid, int) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.propose_watch_threshold(uuid, int) to service_role;
  end if;
end
$$;

-- Nullable columns with no default and no backfill: no row a device holds is
-- wrong, so nothing is pulled again. A build that does not know them ignores them.
select sync.stream_changed('my_body', false, 'wellness_daily gains vo2max_running (nullable, not backfilled)');
select sync.stream_changed('my_config', false, 'integration_status gains vo2max_through, vo2max_ask_after and threshold_ask_after');
