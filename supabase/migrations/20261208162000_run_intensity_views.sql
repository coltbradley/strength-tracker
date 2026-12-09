-- Running intensity, part 3: best efforts, domain time, anchor candidates and
-- the nightly proposals (ST-125, TP-6). Branch: feat/tp6-running-intensity.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 4.1, 4.3, 5.2 (`run_domains_7d`, `anchors`) and 8. Decision:
-- docs/decisions.md 2026-12-08 "Running intensity (TP-6, ST-125)".
--
-- Three security_invoker ENDURANCE views (EB-19 allowlist; no strength view
-- reads them) and one job. Nothing is stored except the proposals the job
-- writes, which land unconfirmed.
--
--   v_run_best_efforts   per counted run of the last 8 weeks: the best
--                        average speed and power over 2, 3, 5, 10, 12 and 15
--                        minutes, from the streams.
--   v_run_domain_time    per counted run of the last 8 weeks: seconds in the
--                        moderate, heavy and severe domains, and the seconds
--                        that could not be placed, with the basis of each
--                        boundary.
--   v_anchor_candidates  per athlete and anchor: what the last 8 weeks say
--                        the anchor is, whether it differs from the live one
--                        by more than the method's noise, and whether enough
--                        independent runs support it to propose it.
--   propose_zone_set_candidates()   the nightly job: each proposable
--                        candidate becomes an UNCONFIRMED zone_sets row,
--                        proposed_by 'engine'. Never a silent change.
--
-- Bounds (spec 8: "the stream scans ... are the risks: bound them"). Every
-- stream read is of a run started in the last 56 days, so the work is the
-- athlete's last 8 weeks of runs, whatever their history. Each run's streams
-- are read in a LATERAL subquery, so a caller's user_id filter reaches the run
-- before any array is unnested (scripts/view-perf.mjs times both paths).
--
-- Origin (data_origin_policy): these are the athlete's complete reads. Each
-- run row carries model_eligible (v_activity_model_eligibility: every copy of
-- the effort must be eligible) and each candidate withheld_runs, the
-- supporting runs the model may not see. A coach read withholds a run's
-- numbers when model_eligible is false and a candidate's when withheld_runs
-- > 0; counts reach the model whatever the source (the get_weekly_continuity
-- rule). The nightly engine is not the model: it reads every run.
--
-- Unknown is never easy. A run with no anchor for a boundary reports that
-- boundary as not evaluable (lower_basis / upper_basis NULL) and its seconds
-- as not_evaluable_s; a run without streams is all not_evaluable_s; a sample
-- without a heart rate is never placed in moderate.

-- 1. BEST EFFORTS -----------------------------------------------------------------
--
-- From the time, distance and power streams of one run (index-aligned):
--   * the run is cut into 5-second buckets by elapsed time, each holding the
--     cumulative distance at its end and its mean power; work and powered
--     seconds accumulate over the buckets that hold a power sample (a bucket
--     with no sample, a pause, adds neither);
--   * an effort of D seconds runs from the end of bucket b to the end of
--     bucket b + D/5, so a pause inside it counts as time and speed is
--     conservative, never inflated;
--   * speed = metres covered / seconds elapsed; power = work / powered
--     seconds, only when power was recorded for at least 90% of D (so a
--     pause cannot lift it much).
-- A best speed over 7.5 m/s (a GPS jump, not a run) or power over 1,500 W is
-- not a best. power_source is the run's power stream's: this view does not
-- choose a source; v_anchor_candidates uses only the athlete's designated one.
create or replace view v_run_best_efforts with (security_invoker = true) as
select r.user_id,
       r.id                                  as activity_id,
       r.started_at,
       r.sport,
       e.duration_s,
       e.best_speed_mps,
       e.best_power_w,
       e.power_source,
       coalesce(m.model_eligible, false)     as model_eligible
  from v_live_activities r
  left join lateral (
    select me.model_eligible
      from v_activity_model_eligibility me
     where me.activity_id = r.id and me.user_id = r.user_id) m on true
  cross join lateral (
    with buckets as (
      -- One row per 5 s of the run: where it ended, the cumulative distance
      -- there, and the mean power over the bucket's samples.
      select floor(x.t / 5)::int  as b,
             max(x.t)              as t_end,
             max(x.d)              as d_end,
             avg(x.p)              as p_mean,
             max(sp.power_source)  as power_source
        from activity_streams st
        left join activity_streams sd
          on sd.activity_id = st.activity_id and sd.user_id = st.user_id and sd.channel = 'distance'
        left join activity_streams sp
          on sp.activity_id = st.activity_id and sp.user_id = st.user_id and sp.channel = 'power'
       cross join lateral unnest(st.samples, sd.samples, sp.samples) as x(t, d, p)
       where st.activity_id = r.id and st.user_id = r.user_id and st.channel = 'time'
         and (sd.activity_id is not null or sp.activity_id is not null)
         and x.t is not null
       group by floor(x.t / 5)::int
    ), cumulative as (
      -- Work and powered seconds to the end of each bucket. A bucket with no
      -- sample (a pause, or a gap in the recording) adds neither.
      select c.b, c.t_end, c.d_end, c.power_source,
             coalesce(sum(c.p_mean * 5) over (order by c.b), 0)                              as work_end,
             coalesce(sum(case when c.p_mean is not null then 5 end) over (order by c.b), 0) as powered_end
        from buckets c
    )
    select w.duration_s,
           round(max(w.speed) filter (where w.speed > 0 and w.speed <= 7.5)::numeric, 3)  as best_speed_mps,
           round(max(w.power) filter (where w.power > 0 and w.power <= 1500)::numeric, 1) as best_power_w,
           max(w.power_source)                                                             as power_source
      from (
        select k.duration_s,
               b1.power_source,
               (b2.d_end - b1.d_end) / nullif(b2.t_end - b1.t_end, 0) as speed,
               case when b2.powered_end - b1.powered_end >= 0.9 * k.duration_s
                    then (b2.work_end - b1.work_end) / nullif(b2.powered_end - b1.powered_end, 0) end as power
          from cumulative b1
         cross join (values (120), (180), (300), (600), (720), (900)) as k(duration_s)
          join cumulative b2 on b2.b = b1.b + k.duration_s / 5
      ) w
     group by w.duration_s
    having max(w.speed) filter (where w.speed > 0 and w.speed <= 7.5) is not null
        or max(w.power) filter (where w.power > 0 and w.power <= 1500) is not null
  ) e
 where public.is_running_sport(r.sport)
   and r.started_at >= now() - interval '56 days';

comment on view v_run_best_efforts is
  'TP-6: per counted run of the last 56 days, the best average speed (m/s) and power (W, with the '
  'run''s power source) over 120, 180, 300, 600, 720 and 900 s, from the streams in 5 s buckets; '
  'pauses count as time, so speed is never inflated. model_eligible per effort (data_origin_policy). '
  'An endurance view (EB-19 allowlist).';

-- 2. DOMAIN TIME (spec 4.1) ---------------------------------------------------------
--
-- Two boundaries, each with its basis, resolved from the anchors live NOW
-- (the basis names the zone set, so a re-read after a confirmation is
-- traceable):
--   lower (moderate | heavy): heart rate against AeT HR. A confirmed AeT
--     (lower_basis 'aet_hr'), else 0.90 x the live LTHR, the spec's labelled
--     default ('lthr_default'), else NULL: not evaluable.
--   upper (heavy | severe), ONE channel per run, in this order:
--     'power'    the run's power from the athlete's designated source, against
--                that source's live CP;
--     'speed'    on road, track and treadmill only, against the live CS;
--     'hr_proxy' heart rate against the live LTHR;
--     NULL       not evaluable.
-- Per sample (the interval to the next sample; a gap over 15 s is a pause and
-- counts nowhere):
--   upper evaluable and at or above its anchor            -> severe
--   heart rate below AeT                                  -> moderate
--   upper evaluable (below) and heart rate at/above AeT   -> heavy
--   anything else                                         -> not evaluable
-- A run with no streams is all not_evaluable_s (its moving time).
create or replace view v_run_domain_time with (security_invoker = true) as
select r.user_id,
       r.id                                                     as activity_id,
       r.started_at,
       r.sport,
       coalesce(r.moving_s, r.elapsed_s)                        as moving_s,
       coalesce(s.samples, 0)::int                              as samples,
       coalesce(round(s.moderate_s), 0)::int                    as moderate_s,
       coalesce(round(s.heavy_s), 0)::int                       as heavy_s,
       coalesce(round(s.severe_s), 0)::int                      as severe_s,
       case when coalesce(s.samples, 0) = 0 then coalesce(r.moving_s, r.elapsed_s)
            else coalesce(round(s.not_evaluable_s), 0) end::int as not_evaluable_s,
       b.lower_basis,
       b.aet_bpm,
       b.aet_zone_set_id,
       b.upper_basis,
       b.upper_anchor,
       b.upper_zone_set_id,
       case when b.upper_basis = 'power' then b.power_source end as power_source,
       coalesce(m.model_eligible, false)                        as model_eligible
  from v_live_activities r
  left join lateral (
    select me.model_eligible
      from v_activity_model_eligibility me
     where me.activity_id = r.id and me.user_id = r.user_id) m on true
  cross join lateral (
    select case when aet.value is not null then aet.value
                when lthr.value is not null then round(0.90 * lthr.value) end           as aet_bpm,
           case when aet.value is not null then 'aet_hr'
                when lthr.value is not null then 'lthr_default' end                     as lower_basis,
           coalesce(aet.id, lthr.id)                                                    as aet_zone_set_id,
           case when cp.value is not null and pw.activity_id is not null then 'power'
                when cs.value is not null and r.sport in ('run', 'track', 'treadmill_run')
                     and spd.activity_id is not null then 'speed'
                when lthr.value is not null and hr.activity_id is not null then 'hr_proxy' end as upper_basis,
           case when cp.value is not null and pw.activity_id is not null then cp.value
                when cs.value is not null and r.sport in ('run', 'track', 'treadmill_run')
                     and spd.activity_id is not null then cs.value
                when lthr.value is not null and hr.activity_id is not null then lthr.value end as upper_anchor,
           case when cp.value is not null and pw.activity_id is not null then cp.id
                when cs.value is not null and r.sport in ('run', 'track', 'treadmill_run')
                     and spd.activity_id is not null then cs.id
                when lthr.value is not null and hr.activity_id is not null then lthr.id end as upper_zone_set_id,
           -- The stream the upper boundary reads, and whether it is a heart rate.
           case when cp.value is not null and pw.activity_id is not null then 'power'
                when cs.value is not null and r.sport in ('run', 'track', 'treadmill_run')
                     and spd.activity_id is not null then 'speed'
                when lthr.value is not null and hr.activity_id is not null then 'heart_rate' end as upper_channel,
           not (cp.value is not null and pw.activity_id is not null)
             and not (cs.value is not null and r.sport in ('run', 'track', 'treadmill_run')
                      and spd.activity_id is not null)                                  as upper_hr,
           pref.power_source
      from (select 1) one
      left join athlete_training_prefs pref on pref.user_id = r.user_id
      left join zone_sets aet
        on aet.user_id = r.user_id and aet.anchor = 'aet_hr'
       and aet.confirmed_at is not null and aet.superseded_at is null
      left join zone_sets lthr
        on lthr.user_id = r.user_id and lthr.anchor = 'lthr'
       and lthr.confirmed_at is not null and lthr.superseded_at is null
      left join zone_sets cs
        on cs.user_id = r.user_id and cs.anchor = 'critical_speed'
       and cs.confirmed_at is not null and cs.superseded_at is null
      left join zone_sets cp
        on cp.user_id = r.user_id and cp.anchor = 'critical_power'
       and cp.power_source = pref.power_source
       and cp.confirmed_at is not null and cp.superseded_at is null
      left join activity_streams pw
        on pw.activity_id = r.id and pw.user_id = r.user_id and pw.channel = 'power'
       and pw.power_source = pref.power_source
      left join activity_streams spd
        on spd.activity_id = r.id and spd.user_id = r.user_id and spd.channel = 'speed'
      left join activity_streams hr
        on hr.activity_id = r.id and hr.user_id = r.user_id and hr.channel = 'heart_rate'
    -- Resolved once per run: without the fence the planner inlines these CASE
    -- expressions into every sample's classification below.
    offset 0
  ) b
  left join lateral (
    -- Each sample's interval runs to the next sample: the time array beside
    -- itself shifted by one (no per-sample window). An upper-channel sample is
    -- a reading when present (and, for the HR proxy, a heart rate); a heart
    -- rate is 30-250 bpm.
    select count(*)                                                                          as samples,
           sum(x.dt) filter (where not x.severe and x.lower_ok and x.h < b.aet_bpm)          as moderate_s,
           sum(x.dt) filter (where not x.severe and x.upper_ok and x.lower_ok
                                   and x.h >= b.aet_bpm)                                      as heavy_s,
           sum(x.dt) filter (where x.severe)                                                 as severe_s,
           sum(x.dt) filter (where not x.severe and not (x.lower_ok and x.h < b.aet_bpm)
                                   and not (x.upper_ok and x.lower_ok))                       as not_evaluable_s
      from (
        select v.t_next - v.t                                                   as dt,
               v.h,
               coalesce(v.h between 30 and 250, false) and b.aet_bpm is not null as lower_ok,
               coalesce(v.u is not null and (not b.upper_hr or v.u between 30 and 250), false)
                 and b.upper_basis is not null                                  as upper_ok,
               coalesce(v.u is not null and (not b.upper_hr or v.u between 30 and 250)
                        and v.u >= b.upper_anchor, false)                       as severe
          from activity_streams st
          left join activity_streams sh
            on sh.activity_id = st.activity_id and sh.user_id = st.user_id and sh.channel = 'heart_rate'
          left join activity_streams su
            on su.activity_id = st.activity_id and su.user_id = st.user_id and su.channel = b.upper_channel
           and (b.upper_basis <> 'power' or su.power_source = b.power_source)
         cross join lateral unnest(st.samples, st.samples[2:], sh.samples, su.samples) as v(t, t_next, h, u)
         where st.activity_id = r.id and st.user_id = r.user_id and st.channel = 'time'
           and v.t_next - v.t > 0 and v.t_next - v.t <= 15
      ) x
  ) s on true
 where public.is_running_sport(r.sport)
   and r.started_at >= now() - interval '56 days';

comment on view v_run_domain_time is
  'TP-6 (spec 4.1): per counted run of the last 56 days, seconds in the moderate (below AeT), heavy '
  '(AeT to CS) and severe (above CS) domains, and not_evaluable_s, with each boundary''s basis: '
  'lower aet_hr | lthr_default (0.90 x LTHR) | NULL; upper power (designated source vs CP) | speed '
  '(road, track, treadmill vs CS) | hr_proxy (vs LTHR) | NULL. Anchors live now. Never folded into '
  'moderate. model_eligible per effort. An endurance view (EB-19 allowlist).';

-- 3. ANCHOR CANDIDATES (spec 4.3) ------------------------------------------------------
--
-- What the last 8 weeks of runs say each anchor is, computed through
-- zone_set_resolve (the same arithmetic the coach's and the athlete's entries
-- use):
--   critical_speed / training_bests   the best effort at each duration, road,
--       track and treadmill runs only, fitted when there are 3+ durations
--       from 2+ runs (medium confidence: "may be conservative", a lower bound).
--   critical_power / cp_bests         the same over 3-12 min, from the
--       athlete's designated power source only; never mixed.
--   aet_hr / hr_drift                 road, track and treadmill runs of 40+
--       moving minutes, flat (track or treadmill, or a KNOWN ascent of at most
--       10 m per km: unknown is not flat), steady (per-minute speed varying
--       by at most 10% of its mean), not a race (a hard effort can drift
--       little far above AeT). After a 10-minute warm-up, up to 60
--       minutes split in two halves: Pa:Hr drift = the fall in speed per beat
--       from the first half to the second, as a percent of the first. Under 5%
--       (Uphill Athlete's drift test, PRACTICE-ONLY) the first half's HR is at
--       or below AeT. The candidate is the highest such HR; the runs that
--       support it are those within the HR noise of it.
--   lthr / race_effort                races of 30-60 minutes (an `events`
--       race linked to the run), their average HR: the median.
-- DFA-alpha1 is not computed here: the rr channel is stored for it, and its
-- computation is a follow-up (docs/decisions.md, TP-6). An AeT the athlete
-- brings from a DFA analysis is entered as method dfa_a1.
--
-- zones.change_threshold (guardrail_param, so an override reaches it):
--   noise_band     CS and CP: cs_pct of the live value (of the candidate when
--                  there is none); HR: hr_bpm.
--   exceeds_noise  no live anchor, or |value - live| > noise_band.
--   proposable     exceeds_noise and supporting_runs >= min_runs.
create or replace view v_anchor_candidates with (security_invoker = true) as
with fits as (
  -- user_id is u's, not the lateral's: a caller's user_id filter then reaches
  -- u (and so the runs) instead of every athlete's fits being built first.
  select u.user_id, f.anchor, f.method, f.power_source, f.supporting_runs, f.withheld_runs,
         f.last_effort_at, f.drift_hrs, f.inputs
    from (select distinct a.user_id
            from v_live_activities a
           where public.is_running_sport(a.sport)
             and a.started_at >= now() - interval '56 days') u
   cross join lateral (
      with bests as (
        -- This athlete's best efforts, read once for both fits (a CTE named
        -- twice is materialized), inside a LATERAL so a caller's user_id filter
        -- reaches the runs first.
        select e.user_id, e.activity_id, e.started_at, e.sport, e.duration_s, e.best_speed_mps,
               e.best_power_w, e.power_source, e.model_eligible
          from v_run_best_efforts e
         where e.user_id = u.user_id
      ), cs_bests as (
        select e.user_id,
               e.duration_s,
               (array_agg(e.best_speed_mps order by e.best_speed_mps desc, e.started_at desc, e.activity_id))[1] as speed,
               (array_agg(e.activity_id order by e.best_speed_mps desc, e.started_at desc, e.activity_id))[1]    as activity_id,
               (array_agg(e.started_at order by e.best_speed_mps desc, e.started_at desc, e.activity_id))[1]     as started_at,
               (array_agg(e.model_eligible order by e.best_speed_mps desc, e.started_at desc, e.activity_id))[1] as model_eligible
          from bests e
         where e.sport in ('run', 'track', 'treadmill_run') and e.best_speed_mps is not null
         group by e.user_id, e.duration_s
      ), cs as (
        select b.user_id,
               'critical_speed'::text                                            as anchor,
               'training_bests'::text                                            as method,
               null::text                                                        as power_source,
               count(distinct b.activity_id)::int                                as supporting_runs,
               (count(distinct b.activity_id) filter (where not b.model_eligible))::int as withheld_runs,
               max(b.started_at)                                                 as last_effort_at,
               null::numeric[]                                                   as drift_hrs,
               jsonb_build_object('efforts', jsonb_agg(jsonb_build_object(
                 'seconds', b.duration_s, 'distance_m', round(b.speed * b.duration_s, 1),
                 'activity_id', b.activity_id, 'started_at', b.started_at) order by b.duration_s)) as inputs
          from cs_bests b
         group by b.user_id
        having count(*) >= 3 and count(distinct b.activity_id) >= 2
      ), cp_bests as (
        select e.user_id,
               e.power_source,
               e.duration_s,
               (array_agg(e.best_power_w order by e.best_power_w desc, e.started_at desc, e.activity_id))[1]     as watts,
               (array_agg(e.activity_id order by e.best_power_w desc, e.started_at desc, e.activity_id))[1]      as activity_id,
               (array_agg(e.started_at order by e.best_power_w desc, e.started_at desc, e.activity_id))[1]       as started_at,
               (array_agg(e.model_eligible order by e.best_power_w desc, e.started_at desc, e.activity_id))[1]   as model_eligible
          from bests e
          join athlete_training_prefs p on p.user_id = e.user_id and p.power_source = e.power_source
         where e.best_power_w is not null and e.duration_s between 180 and 720
         group by e.user_id, e.power_source, e.duration_s
      ), cp as (
        select b.user_id,
               'critical_power'::text,
               'cp_bests'::text,
               b.power_source,
               count(distinct b.activity_id)::int,
               (count(distinct b.activity_id) filter (where not b.model_eligible))::int,
               max(b.started_at),
               null::numeric[],
               jsonb_build_object('power_source', b.power_source, 'efforts', jsonb_agg(jsonb_build_object(
                 'seconds', b.duration_s, 'watts', b.watts,
                 'activity_id', b.activity_id, 'started_at', b.started_at) order by b.duration_s))
          from cp_bests b
         group by b.user_id, b.power_source
        having count(*) >= 3 and count(distinct b.activity_id) >= 2
      )
      select * from cs
      union all
      select * from cp
   ) f
), drift_runs as (
  select r.user_id,
         r.id                                as activity_id,
         r.started_at,
         round(coalesce(r.moving_s, r.elapsed_s) / 60.0) as minutes,
         d.start_hr,
         d.drift,
         coalesce(m.model_eligible, false)   as model_eligible
    from v_live_activities r
    left join lateral (
      select me.model_eligible
        from v_activity_model_eligibility me
       where me.activity_id = r.id and me.user_id = r.user_id) m on true
    cross join lateral (
      select round(avg(q.h) filter (where q.first_half))                                        as start_hr,
             round(((avg(q.v) filter (where q.first_half) / avg(q.h) filter (where q.first_half))
                    - (avg(q.v) filter (where not q.first_half) / avg(q.h) filter (where not q.first_half)))
                   / (avg(q.v) filter (where q.first_half) / avg(q.h) filter (where q.first_half))
                   * 100, 1)                                                                     as drift,
             count(*)                                                                            as minutes_used,
             stddev_samp(q.v) / nullif(avg(q.v), 0)                                              as speed_spread
        from (
          -- per minute of the segment: mean HR and speed over its valid samples
          select mm.minute,
                 mm.minute < (min(mm.minute) over () + max(mm.minute) over () + 1) / 2.0 as first_half,
                 mm.h, mm.v
            from (
              select floor(x.t / 60)::int as minute, avg(x.h)::numeric as h, avg(x.v)::numeric as v
                from activity_streams st
                join activity_streams sh
                  on sh.activity_id = st.activity_id and sh.user_id = st.user_id and sh.channel = 'heart_rate'
                join activity_streams sv
                  on sv.activity_id = st.activity_id and sv.user_id = st.user_id and sv.channel = 'speed'
               cross join lateral unnest(st.samples, sh.samples, sv.samples) as x(t, h, v)
               where st.activity_id = r.id and st.user_id = r.user_id and st.channel = 'time'
                 and x.t >= 600 and x.t < 4200
                 and x.h between 30 and 250 and x.v > 0.5
               group by floor(x.t / 60)::int
            ) mm
        ) q
    ) d
   where r.sport in ('run', 'track', 'treadmill_run')
     and r.started_at >= now() - interval '56 days'
     and coalesce(r.moving_s, r.elapsed_s) >= 2400
     and (r.sport in ('track', 'treadmill_run')
          or (r.ascent_m is not null and r.distance_m > 0 and r.ascent_m <= r.distance_m / 100))
     -- A race is not a drift test: a hard 40 minutes can drift little at an
     -- HR far above AeT.
     and not exists (select 1 from events ev
                      where ev.user_id = r.user_id and ev.activity_id = r.id and ev.discarded_at is null)
     and d.minutes_used >= 30
     and d.speed_spread <= 0.10
), aet as (
  select d.user_id,
         'aet_hr'::text,
         'hr_drift'::text,
         null::text,
         count(*)::int,
         (count(*) filter (where not d.model_eligible))::int,
         max(d.started_at),
         array_agg(d.start_hr order by d.start_hr desc),
         jsonb_build_object('runs', jsonb_agg(jsonb_build_object(
           'start_hr', d.start_hr, 'drift', d.drift, 'minutes', d.minutes,
           'activity_id', d.activity_id, 'started_at', d.started_at) order by d.started_at))
    from drift_runs d
   where d.drift < 5
   group by d.user_id
), lthr as (
  select r.user_id,
         'lthr'::text,
         'race_effort'::text,
         null::text,
         count(*)::int,
         (count(*) filter (where not coalesce(m.model_eligible, false)))::int,
         max(r.started_at),
         null::numeric[],
         jsonb_build_object('races', jsonb_agg(jsonb_build_object(
           'minutes', round(r.elapsed_s / 60.0, 1), 'avg_hr', r.avg_hr,
           'activity_id', r.id, 'started_at', r.started_at) order by r.started_at))
    from v_live_activities r
    left join lateral (
      select me.model_eligible
        from v_activity_model_eligibility me
       where me.activity_id = r.id and me.user_id = r.user_id) m on true
   where public.is_running_sport(r.sport)
     and r.started_at >= now() - interval '56 days'
     and r.elapsed_s between 1800 and 3600
     and r.avg_hr between 100 and 230
     and exists (select 1 from events ev
                  where ev.user_id = r.user_id and ev.activity_id = r.id
                    and ev.kind = 'race' and ev.discarded_at is null)
   group by r.user_id
), candidates (user_id, anchor, method, power_source, supporting_runs, withheld_runs, last_effort_at, drift_hrs, inputs) as (
  select * from fits
  union all select * from aet
  union all select * from lthr
)
select c.user_id,
       c.anchor,
       c.method,
       v.verdict ->> 'confidence'                                    as confidence,
       (v.verdict ->> 'value')::numeric                              as value,
       (v.verdict ->> 'd_prime_m')::numeric                          as d_prime_m,
       (v.verdict ->> 'w_prime_j')::numeric                          as w_prime_j,
       c.power_source,
       n.supporting_runs,
       c.withheld_runs,
       (c.last_effort_at at time zone public.app_tz(c.user_id))::date as measured_on,
       c.inputs,
       cur.id                                                        as current_zone_set_id,
       cur.value                                                     as current_value,
       n.noise_band,
       n.exceeds_noise,
       (n.exceeds_noise and n.supporting_runs >= p.min_runs)         as proposable,
       pend.id                                                       as pending_zone_set_id
  from candidates c
 cross join lateral (select public.zone_set_resolve(c.anchor, c.method, c.inputs) as verdict) v
 -- The athlete's effective thresholds, asked only for rows the caller sees.
 cross join lateral (
   select public.guardrail_param(c.user_id, 'zones.change_threshold', 'cs_pct')        as cs_pct,
          public.guardrail_param(c.user_id, 'zones.change_threshold', 'hr_bpm')        as hr_bpm,
          public.guardrail_param(c.user_id, 'zones.change_threshold', 'min_runs')::int as min_runs
    offset 0
 ) p
  left join zone_sets cur
    on cur.user_id = c.user_id and cur.anchor = c.anchor
   and cur.power_source is not distinct from c.power_source
   and cur.confirmed_at is not null and cur.superseded_at is null
 cross join lateral (
   select x.noise_band,
          (cur.id is null or abs((v.verdict ->> 'value')::numeric - cur.value) > x.noise_band) as exceeds_noise,
          case when c.method = 'hr_drift'
               then (select count(*) from unnest(c.drift_hrs) h
                      where h >= (v.verdict ->> 'value')::numeric - p.hr_bpm)::int
               else c.supporting_runs end                                                   as supporting_runs
     from (select case when c.anchor in ('aet_hr', 'lthr') then p.hr_bpm
                       else round(coalesce(cur.value, (v.verdict ->> 'value')::numeric) * p.cs_pct / 100, 3)
                  end as noise_band) x
 ) n
  left join lateral (
    select z.id from zone_sets z
     where z.user_id = c.user_id and z.anchor = c.anchor
       and z.power_source is not distinct from c.power_source
       and z.confirmed_at is null and z.dismissed_at is null
     order by z.created_at desc, z.id
     limit 1) pend on true
 where v.verdict ->> 'outcome' = 'ok';

comment on view v_anchor_candidates is
  'TP-6 (spec 4.3): per athlete and anchor, what the last 56 days say it is (CS from training bests, '
  'CP from the designated power source''s bests, AeT HR from drift-test runs, LTHR from 30-60 min '
  'races), through zone_set_resolve; the live anchor and the change threshold (zones.change_threshold); '
  'proposable when it differs by more than the noise and enough independent runs support it. '
  'withheld_runs: supporting runs the model may not see. An endurance view (EB-19 allowlist).';

-- 4. THE NIGHTLY PROPOSALS ----------------------------------------------------------
--
-- Each proposable candidate becomes an UNCONFIRMED zone_sets row, proposed_by
-- 'engine', with the candidate's evidence frozen in `inputs`. Never twice:
--   * not while a proposal for that anchor (and power source) is waiting,
--     whoever made it;
--   * not a value within the noise of one the athlete dismissed in the last 8
--     weeks (the same runs would only propose it again).
-- The open-proposal cap (cap_open_proposals, 8 waiting) still binds: at the
-- cap the row is skipped, and tried again the next night. Any other error
-- fails the run, visibly, rather than being swallowed.
-- Runs as the scheduler (pg_cron's owner, no auth.uid(), RLS not in its way);
-- refused from a signed-in session.
create or replace function public.propose_zone_set_candidates()
returns int
language plpgsql
set search_path = public, pg_temp
as $$
declare
  c record;
  n int := 0;
begin
  if auth.uid() is not null then
    raise exception 'the nightly zone set proposals run as the scheduler, not as an athlete'
      using errcode = '42501';
  end if;
  for c in
    select * from v_anchor_candidates a
     where a.proposable and a.pending_zone_set_id is null
     order by a.user_id, a.anchor, a.power_source
  loop
    if exists (
         select 1 from zone_sets d
          where d.user_id = c.user_id and d.anchor = c.anchor
            and d.power_source is not distinct from c.power_source
            and d.dismissed_at is not null and d.dismissed_at > now() - interval '56 days'
            and abs(d.value - c.value) <= c.noise_band) then
      continue;
    end if;
    begin
      insert into zone_sets (user_id, anchor, method, value, d_prime_m, w_prime_j, power_source,
                             measured_on, inputs, note, proposed_by, confirmed_at)
      values (c.user_id, c.anchor, c.method, c.value, c.d_prime_m, c.w_prime_j, c.power_source,
              c.measured_on,
              c.inputs || jsonb_build_object('supporting_runs', c.supporting_runs,
                                             'current_zone_set_id', c.current_zone_set_id,
                                             'current_value', c.current_value,
                                             'noise_band', c.noise_band),
              null, 'engine', null);
      n := n + 1;
    exception when sqlstate '54000' then
      null; -- the athlete has 8 proposals waiting: nothing written, tried again tomorrow
    end;
  end loop;
  return n;
end;
$$;

comment on function public.propose_zone_set_candidates() is
  'TP-6 nightly job: every proposable v_anchor_candidates row with nothing waiting for its anchor, '
  'and not within the noise of a value dismissed in the last 56 days, becomes an unconfirmed '
  'zone_sets row (proposed_by engine). Returns the number written. Scheduled by pg_cron as '
  '"zone-set-proposals"; refused from a signed-in session.';

revoke all on function public.propose_zone_set_candidates() from public, anon, authenticated;
grant execute on function public.propose_zone_set_candidates() to service_role;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('zone-set-proposals')
      where exists (select 1 from cron.job where jobname = 'zone-set-proposals');
    -- 09:23 UTC: the small hours across the Americas, after the hourly
    -- endurance sweep (:17) has pulled the evening's runs.
    perform cron.schedule('zone-set-proposals', '23 9 * * *', 'select public.propose_zone_set_candidates()');
  end if;
end
$$;
