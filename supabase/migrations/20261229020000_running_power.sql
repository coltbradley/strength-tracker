-- Running power: critical power an ordinary runner can trust, and a way to
-- choose it. Branch: feat/running-power. Decision: docs/decisions.md 2026-12-28
-- "Running power".
--
-- What was wrong. v_anchor_candidates fitted CP over the best 3-12 minutes of
-- the last 8 weeks whatever they were. From easy runs alone that gave a CP some
-- 22% too low, as "medium confidence"; and it gave nothing at all until the
-- athlete had chosen a power source, which no screen offers. So power zones
-- were always empty, and would have been wrong.
--
-- What this does:
--   1. zone_sets gains the method cp_floor: a lower bound, low confidence (the
--      generated column's else). zone_set_resolve computes it.
--   2. v_run_best_efforts gains best_power_end_bpm: the heart rate in the last
--      minute of the best power, the only sign of how hard it was.
--   3. v_anchor_candidates: CP is cp_bests only when the best efforts were hard
--      to the end; else cp_floor from firm ones; else nothing. The source is the
--      chosen one, or the only one there is. Everything else is unchanged.
--   4. Confirming a CP chooses its power source when none is chosen, in the
--      athlete's own session. Never from a proposal, never over a choice.
--
-- Nothing is stored that can be worked out. Sync: no column and no stream
-- changes (a check constraint and a new method word only), so there is no
-- sync.stream_changed; no table is added.

-- 1. A LOWER BOUND ------------------------------------------------------------
alter table public.zone_sets drop constraint zone_sets_method;
alter table public.zone_sets add constraint zone_sets_method check (
     (anchor = 'critical_speed' and method in ('time_trials', 'training_bests', 'race'))
  or (anchor = 'aet_hr' and method in ('lab', 'dfa_a1', 'hr_drift', 'maf'))
  or (anchor = 'lthr' and method in ('tt_30min', 'race_effort'))
  or (anchor = 'critical_power' and method in ('cp_efforts', 'cp_bests', 'cp_floor')));

-- The live body (20261208161000), with one method added.
create or replace function public.zone_set_resolve(p_anchor text, p_method text, p_input jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_cs jsonb := public.guardrail_catalogue() -> 'zones.critical_speed' -> 'params';
  v_short_min numeric := (v_cs -> 'short_min_s' ->> 'default')::numeric;
  v_short_max numeric := (v_cs -> 'short_max_s' ->> 'default')::numeric;
  v_long_min numeric := (v_cs -> 'long_min_s' ->> 'default')::numeric;
  v_long_max numeric := (v_cs -> 'long_max_s' ->> 'default')::numeric;
  v_rule text;
  v_fit jsonb;
  v_value numeric;
  v_d_prime numeric;
  v_w_prime numeric;
  v_list jsonb;
  v_n int;
  v_x numeric;
begin
  p_input := coalesce(p_input, '{}'::jsonb);
  v_rule := case p_anchor
    when 'critical_speed' then 'zones.critical_speed'
    when 'lthr' then 'zones.lthr'
    when 'critical_power' then 'zones.power'
    when 'aet_hr' then 'zones.aet_bands'
  end;
  if v_rule is null then
    raise exception 'anchor is critical_speed, aet_hr, lthr or critical_power' using errcode = '22023';
  end if;

  case p_anchor || '/' || coalesce(p_method, '')
    when 'critical_speed/time_trials' then
      v_list := p_input -> 'trials';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from time trials needs 2 or 3 trials.');
      end if;
      if not exists (select 1 from jsonb_array_elements(v_list) e
                      where (e ->> 'seconds')::numeric between v_short_min and v_short_max)
         or not exists (select 1 from jsonb_array_elements(v_list) e
                         where (e ->> 'seconds')::numeric between v_long_min and v_long_max) then
        return public.gr_verdict(v_rule, 'block',
          format('Time trials need one of %s-%s s and one of %s-%s s.', v_short_min, v_short_max, v_long_min, v_long_max));
      end if;
      v_fit := public.gr_cs_fit(v_list, v_short_min, v_long_max);
    when 'critical_speed/race' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from a race needs the race and a second effort (2 or 3 efforts).');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 3600);
    when 'critical_speed/training_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical speed from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cs_fit(v_list, 120, 900);
    when 'lthr/tt_30min' then
      v_fit := public.gr_lthr((p_input ->> 'tt_minutes')::numeric, (p_input ->> 'avg_hr_last_20')::numeric);
      if v_fit ->> 'outcome' = 'ok' then v_value := (v_fit ->> 'lthr')::numeric; end if;
    when 'lthr/race_effort' then
      v_list := p_input -> 'races';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'minutes')::numeric is null or (e ->> 'minutes')::numeric not between 30 and 60
                        or (e ->> 'avg_hr')::numeric is null or (e ->> 'avg_hr')::numeric not between 100 and 230) then
        return public.gr_verdict(v_rule, 'block', 'LTHR from racing needs races of 30-60 minutes with their average HR.');
      end if;
      select round((percentile_cont(0.5) within group (order by (e ->> 'avg_hr')::numeric))::numeric)
        into v_value from jsonb_array_elements(v_list) e;
    when 'aet_hr/lab' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A lab AeT (VT1 or LT1) needs its heart rate, 80-220 bpm.');
      end if;
    when 'aet_hr/dfa_a1' then
      v_value := round((p_input ->> 'bpm')::numeric);
      if v_value is null or v_value not between 80 and 220 then
        return public.gr_verdict(v_rule, 'block', 'A DFA-alpha1 AeT needs the heart rate where alpha1 crossed 0.75, 80-220 bpm.');
      end if;
    when 'aet_hr/hr_drift' then
      v_list := p_input -> 'runs';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'start_hr')::numeric is null or (e ->> 'start_hr')::numeric not between 80 and 220
                        or (e ->> 'drift')::numeric is null or (e ->> 'minutes')::numeric is null) then
        return public.gr_verdict(v_rule, 'block', 'A drift test needs each run''s starting HR, its Pa:Hr drift and its minutes.');
      end if;
      select max(round((e ->> 'start_hr')::numeric)) into v_value
        from jsonb_array_elements(v_list) e
       where (e ->> 'drift')::numeric < 5 and (e ->> 'minutes')::numeric >= 40;
      if v_value is null then
        return public.gr_verdict(v_rule, 'block',
          'No run of 40+ minutes drifted under 5%: the starting HR was above AeT. Repeat the test a few beats lower.');
      end if;
    when 'aet_hr/maf' then
      v_x := (p_input ->> 'age')::numeric;
      if v_x is null or v_x not between 14 and 90 then
        return public.gr_verdict(v_rule, 'block', 'MAF needs the athlete''s age (14-90).');
      end if;
      v_value := 180 - round(v_x);
    when 'critical_power/cp_efforts' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) not between 2 and 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power needs 2 or 3 efforts of 3-12 minutes from one power source.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    when 'critical_power/cp_bests' then
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 3 then
        return public.gr_verdict(v_rule, 'block', 'Critical power from training needs best efforts at 3 or more durations.');
      end if;
      v_fit := public.gr_cp_fit(v_list, 180, 720);
    when 'critical_power/cp_floor' then
      -- What a firm but not all-out 12 to 15 minutes proves at the least: its watts less the share
      -- a modest reserve above CP (10 kJ) could have paid for.
      v_list := p_input -> 'efforts';
      if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) < 1
         or exists (select 1 from jsonb_array_elements(v_list) e
                     where (e ->> 'watts')::numeric is null or (e ->> 'seconds')::numeric is null
                        or (e ->> 'seconds')::numeric not between 720 and 900) then
        return public.gr_verdict(v_rule, 'block', 'A lower bound of critical power needs the average watts of 12 to 15 minutes.');
      end if;
      select round(max((e ->> 'watts')::numeric - 10000 / (e ->> 'seconds')::numeric), 1) into v_value
        from jsonb_array_elements(v_list) e;
      if v_value not between 50 and 800 then
        return public.gr_verdict(v_rule, 'block', 'That is outside 50-800 W; check the efforts.');
      end if;
    else
      raise exception 'method % is not a method for %', p_method, p_anchor using errcode = '22023';
  end case;

  if v_fit is not null then
    if v_fit ->> 'outcome' <> 'ok' then
      return v_fit;
    end if;
    if p_anchor = 'critical_speed' then
      v_value := (v_fit ->> 'cs_m_per_s')::numeric;
      v_d_prime := (v_fit ->> 'd_prime_m')::numeric;
    elsif p_anchor = 'critical_power' then
      v_value := (v_fit ->> 'cp_watts')::numeric;
      v_w_prime := (v_fit ->> 'w_prime_j')::numeric;
    end if;
  end if;
  v_n := case when v_list is null then null else jsonb_array_length(v_list) end;

  return public.gr_verdict(v_rule, 'ok',
    format('%s from %s%s.', p_anchor, replace(p_method, '_', ' '),
           case when v_n is null then '' else format(' (%s)', v_n) end),
    jsonb_build_object(
      'anchor', p_anchor,
      'method', p_method,
      'value', v_value,
      'd_prime_m', v_d_prime,
      'w_prime_j', v_w_prime,
      'confidence', case p_method
        when 'time_trials' then 'high' when 'lab' then 'high' when 'tt_30min' then 'high' when 'cp_efforts' then 'high'
        when 'race' then 'low' when 'maf' then 'low' when 'cp_floor' then 'low'
        else 'medium' end,
      'inputs', p_input));
end
$$;

-- 2. HOW HARD A BEST POWER WAS --------------------------------------------------
-- The live definition (20261209020000) with one column at its end.
create or replace view public.v_run_best_efforts with (security_invoker = true) as
SELECT r.user_id,
    r.id AS activity_id,
    r.started_at,
    r.sport,
    e.duration_s,
    e.best_speed_mps,
    e.best_power_w,
    e.power_source,
    COALESCE(m.model_eligible, false) AS model_eligible,
    NULLIF(e.end_bpm, 0::numeric)::integer AS best_power_end_bpm
   FROM v_live_activities r
     -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
     LEFT JOIN LATERAL ( SELECT me.model_eligible
           FROM v_activity_model_eligibility me
          WHERE me.activity_id = r.id AND me.user_id = r.user_id
         OFFSET 0) m ON true
     CROSS JOIN LATERAL ( WITH buckets AS (
                 SELECT floor(x.t / 5::double precision)::integer AS b,
                    max(x.t) AS t_end,
                    max(x.d) AS d_end,
                    avg(x.p) AS p_mean,
                    avg(x.h) FILTER (WHERE x.h >= 30::double precision AND x.h <= 250::double precision) AS h_mean,
                    max(sp.power_source) AS power_source
                   FROM activity_streams st
                     LEFT JOIN activity_streams sd ON sd.activity_id = st.activity_id AND sd.user_id = st.user_id AND sd.channel = 'distance'::text
                     LEFT JOIN activity_streams sp ON sp.activity_id = st.activity_id AND sp.user_id = st.user_id AND sp.channel = 'power'::text
                     LEFT JOIN activity_streams sh ON sh.activity_id = sp.activity_id AND sh.user_id = sp.user_id AND sh.channel = 'heart_rate'::text
                     CROSS JOIN LATERAL UNNEST(st.samples, sd.samples, sp.samples, sh.samples) x(t, d, p, h)
                  WHERE st.activity_id = r.id AND st.user_id = r.user_id AND st.channel = 'time'::text AND (sd.activity_id IS NOT NULL OR sp.activity_id IS NOT NULL) AND x.t IS NOT NULL
                  GROUP BY (floor(x.t / 5::double precision)::integer)
                ), cumulative AS (
                 SELECT c.b,
                    c.t_end,
                    c.d_end,
                    c.power_source,
                    COALESCE(sum(c.p_mean * 5::double precision) OVER (ORDER BY c.b), 0::double precision) AS work_end,
                    COALESCE(sum(
                        CASE
                            WHEN c.p_mean IS NOT NULL THEN 5
                            ELSE NULL::integer
                        END) OVER (ORDER BY c.b), 0::bigint) AS powered_end,
                    -- The last minute: twelve buckets.
                    avg(c.h_mean) OVER (ORDER BY c.b RANGE BETWEEN 11 PRECEDING AND CURRENT ROW) AS end_bpm
                   FROM buckets c
                )
         SELECT w.duration_s,
            round(max(w.speed) FILTER (WHERE w.speed > 0::double precision AND w.speed <= 7.5::double precision)::numeric, 3) AS best_speed_mps,
            round(max(w.power) FILTER (WHERE w.power > 0::double precision AND w.power <= 1500::double precision)::numeric, 1) AS best_power_w,
            max(w.power_source) AS power_source,
            -- The greatest pair is the greatest power with its own heart rate: no sort.
            round((max(ARRAY[w.power, COALESCE(w.end_bpm, 0::double precision)]) FILTER (WHERE w.power > 0::double precision AND w.power <= 1500::double precision))[2]::numeric) AS end_bpm
           FROM ( SELECT k.duration_s,
                    b1.power_source,
                    b2.end_bpm,
                    (b2.d_end - b1.d_end) / NULLIF(b2.t_end - b1.t_end, 0::double precision) AS speed,
                        CASE
                            WHEN (b2.powered_end - b1.powered_end)::numeric >= (0.9 * k.duration_s::numeric) THEN (b2.work_end - b1.work_end) / NULLIF(b2.powered_end - b1.powered_end, 0)::double precision
                            ELSE NULL::double precision
                        END AS power
                   FROM cumulative b1
                     CROSS JOIN ( VALUES (120), (180), (300), (600), (720), (900)) k(duration_s)
                     JOIN cumulative b2 ON b2.b = (b1.b + k.duration_s / 5)) w
          GROUP BY w.duration_s
         HAVING max(w.speed) FILTER (WHERE w.speed > 0::double precision AND w.speed <= 7.5::double precision) IS NOT NULL OR max(w.power) FILTER (WHERE w.power > 0::double precision AND w.power <= 1500::double precision) IS NOT NULL) e
  WHERE is_running_sport(r.sport) AND r.started_at >= (now() - '56 days'::interval);

comment on view public.v_run_best_efforts is
  'TP-6: per counted run of the last 56 days, the best average speed (m/s) and power (W, with the '
  'run''s power source) over 120, 180, 300, 600, 720 and 900 s, from the streams in 5 s buckets; '
  'pauses count as time, so speed is never inflated. best_power_end_bpm: the heart rate over the last '
  'minute of the best power, the sign of how hard it was. model_eligible per effort (data_origin_policy). '
  'An endurance view (EB-19 allowlist).';

-- 3. THE CANDIDATE ----------------------------------------------------------------
--
-- top_bpm   the third highest maximum heart rate of the last year's runs: one or
--           two false peaks of a wrist sensor do not set it.
-- hard      the last minute at 93% of top_bpm or more.
-- firm      87% or more, and 1.2 times the watts of an ordinary run (the median
--           average of the last 8 weeks, four runs or more), so that easy running
--           never becomes an anchor.
-- cp_bests  the best 3-5 and the best 10-12 minutes were both hard, in two runs or
--           more, and the reserve they give is a human one (5-30 kJ).
-- cp_floor  else, the second best firm 12 or 15 minutes less 10 kJ over their time.
-- A treadmill's watts are left out: the watch knows neither belt slope nor air.
-- The noise of a CP is twice cs_pct: a wrist's watts repeat to 4-8%, a speed to 2-3%.
create or replace view public.v_anchor_candidates with (security_invoker = true) as
WITH fits AS (
         SELECT u.user_id,
            f.anchor,
            f.method,
            f.power_source,
            f.supporting_runs,
            f.withheld_runs,
            f.last_effort_at,
            f.drift_hrs,
            f.inputs
           FROM ( SELECT DISTINCT a.user_id
                   FROM v_live_activities a
                  WHERE is_running_sport(a.sport) AND a.started_at >= (now() - '56 days'::interval)) u
             CROSS JOIN LATERAL ( WITH bests AS (
                         SELECT e.user_id,
                            e.activity_id,
                            e.started_at,
                            e.sport,
                            e.duration_s,
                            e.best_speed_mps,
                            e.best_power_w,
                            e.power_source,
                            e.model_eligible,
                            e.best_power_end_bpm
                           FROM v_run_best_efforts e
                          WHERE e.user_id = u.user_id
                        ), cs_bests AS (
                         SELECT e.user_id,
                            e.duration_s,
                            (array_agg(e.best_speed_mps ORDER BY e.best_speed_mps DESC, e.started_at DESC, e.activity_id))[1] AS speed,
                            (array_agg(e.activity_id ORDER BY e.best_speed_mps DESC, e.started_at DESC, e.activity_id))[1] AS activity_id,
                            (array_agg(e.started_at ORDER BY e.best_speed_mps DESC, e.started_at DESC, e.activity_id))[1] AS started_at,
                            (array_agg(e.model_eligible ORDER BY e.best_speed_mps DESC, e.started_at DESC, e.activity_id))[1] AS model_eligible
                           FROM bests e
                          WHERE (e.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND e.best_speed_mps IS NOT NULL
                          GROUP BY e.user_id, e.duration_s
                        ), cs AS (
                         SELECT b.user_id,
                            'critical_speed'::text AS anchor,
                            'training_bests'::text AS method,
                            NULL::text AS power_source,
                            count(DISTINCT b.activity_id)::integer AS supporting_runs,
                            count(DISTINCT b.activity_id) FILTER (WHERE NOT b.model_eligible)::integer AS withheld_runs,
                            max(b.started_at) AS last_effort_at,
                            NULL::numeric[] AS drift_hrs,
                            jsonb_build_object('efforts', jsonb_agg(jsonb_build_object('seconds', b.duration_s, 'distance_m', round(b.speed * b.duration_s::numeric, 1), 'activity_id', b.activity_id, 'started_at', b.started_at) ORDER BY b.duration_s)) AS inputs
                           FROM cs_bests b
                          GROUP BY b.user_id
                         HAVING count(*) >= 3 AND count(DISTINCT b.activity_id) >= 2
                        ), cp_basis AS (
                         -- Which watts, what is ordinary for this athlete and how high the heart goes.
                         SELECT s.source,
                            o.usual_w,
                            h.top_bpm
                           FROM ( SELECT COALESCE(( SELECT p_1.power_source
                                           FROM athlete_training_prefs p_1
                                          WHERE p_1.user_id = u.user_id), ( SELECT
                                                CASE
                                                    WHEN min(b.power_source) = max(b.power_source) THEN min(b.power_source)
                                                    ELSE NULL::text
                                                END
                                           FROM bests b
                                          WHERE b.best_power_w IS NOT NULL)) AS source) s
                             CROSS JOIN LATERAL ( SELECT CASE WHEN count(*) >= 4 THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY a.avg_power_w::double precision)::numeric END AS usual_w
                                   FROM v_live_activities a
                                  WHERE a.user_id = u.user_id AND is_running_sport(a.sport) AND a.sport <> 'treadmill_run' AND a.power_source = s.source AND a.avg_power_w > 0 AND a.started_at >= (now() - '56 days'::interval)) o
                             CROSS JOIN LATERAL ( SELECT (array_agg(a.max_hr ORDER BY a.max_hr DESC))[LEAST(3::bigint, count(*))] AS top_bpm
                                   FROM v_live_activities a
                                  WHERE a.user_id = u.user_id AND is_running_sport(a.sport) AND a.max_hr >= 120 AND a.max_hr <= 230 AND a.started_at >= (now() - '365 days'::interval)) h
                        ), cp_runs AS (
                         SELECT e.activity_id,
                            e.started_at,
                            e.model_eligible,
                            e.duration_s,
                            e.best_power_w AS watts,
                            e.best_power_end_bpm AS end_bpm,
                            x.source,
                            e.best_power_end_bpm >= 0.93 * x.top_bpm AS is_hard,
                            e.best_power_w >= 1.2 * x.usual_w AND e.best_power_end_bpm >= 0.87 * x.top_bpm AS is_firm,
                            row_number() OVER (PARTITION BY e.duration_s ORDER BY e.best_power_w DESC, e.started_at DESC, e.activity_id) AS place
                           FROM bests e
                             JOIN cp_basis x ON x.source = e.power_source
                          WHERE e.sport <> 'treadmill_run' AND e.best_power_w IS NOT NULL AND e.duration_s >= 180
                        ), cp_hard AS (
                         -- Hard to the end, short and long, in two runs at least: the work-time line means something.
                         SELECT jsonb_agg(jsonb_build_object('seconds', r.duration_s, 'watts', r.watts, 'end_bpm', r.end_bpm, 'activity_id', r.activity_id, 'started_at', r.started_at) ORDER BY r.duration_s) AS efforts
                           FROM cp_runs r
                          WHERE r.place = 1 AND r.duration_s <= 720
                         HAVING count(DISTINCT r.activity_id) >= 2 AND bool_or(r.is_hard AND r.duration_s <= 300) AND bool_or(r.is_hard AND r.duration_s >= 600) AND bool_or(r.is_firm AND r.duration_s = 720)
                        ), cp_fit AS (
                         SELECT h.efforts
                           FROM cp_hard h
                             CROSS JOIN LATERAL ( SELECT gr_cp_fit(h.efforts, 180::numeric, 720::numeric) AS v OFFSET 0) f
                          WHERE (f.v ->> 'outcome'::text) = 'ok'::text AND (f.v ->> 'w_prime_j'::text)::numeric >= 5000 AND (f.v ->> 'w_prime_j'::text)::numeric <= 30000
                        ), cp_firm AS (
                         -- The second best of each length: one odd reading decides nothing.
                         SELECT f.*, row_number() OVER (PARTITION BY f.duration_s ORDER BY f.watts DESC, f.started_at DESC, f.activity_id) AS firm_place
                           FROM cp_runs f
                          WHERE f.is_firm AND f.duration_s >= 720
                        ), cp_used AS (
                         SELECT 'cp_bests'::text AS method,
                            r.source, r.activity_id, r.started_at, r.model_eligible,
                            f.efforts
                           FROM cp_fit f
                             JOIN cp_runs r ON r.place = 1 AND r.duration_s <= 720
                        UNION ALL
                         SELECT 'cp_floor'::text, r.source, r.activity_id, r.started_at, r.model_eligible,
                            ( SELECT jsonb_agg(jsonb_build_object('seconds', g.duration_s, 'watts', g.watts, 'end_bpm', g.end_bpm, 'activity_id', g.activity_id, 'started_at', g.started_at) ORDER BY g.duration_s)
                                   FROM cp_firm g
                                  WHERE g.firm_place = 2)
                           FROM cp_firm r
                          WHERE r.firm_place <= 2 AND NOT (EXISTS ( SELECT 1 FROM cp_fit)) AND (EXISTS ( SELECT 1 FROM cp_firm g WHERE g.firm_place = 2 AND g.duration_s = r.duration_s))
                        ), cp AS (
                         SELECT u.user_id,
                            'critical_power'::text AS text,
                            b.method AS text_1,
                            b.source AS power_source,
                            count(DISTINCT b.activity_id)::integer AS count,
                            count(DISTINCT b.activity_id) FILTER (WHERE NOT b.model_eligible)::integer AS count_1,
                            max(b.started_at) AS max,
                            NULL::numeric[] AS "numeric",
                            jsonb_build_object('power_source', b.source, 'efforts', b.efforts) AS jsonb_build_object
                           FROM cp_used b
                          GROUP BY b.method, b.source, b.efforts
                        )
                 SELECT cs.user_id,
                    cs.anchor,
                    cs.method,
                    cs.power_source,
                    cs.supporting_runs,
                    cs.withheld_runs,
                    cs.last_effort_at,
                    cs.drift_hrs,
                    cs.inputs
                   FROM cs
                UNION ALL
                 SELECT cp.user_id,
                    cp.text,
                    cp.text_1 AS text,
                    cp.power_source,
                    cp.count,
                    cp.count_1 AS count,
                    cp.max,
                    cp."numeric",
                    cp.jsonb_build_object
                   FROM cp) f
        ), drift_runs AS (
         SELECT r.user_id,
            r.id AS activity_id,
            r.started_at,
            round(COALESCE(r.moving_s, r.elapsed_s)::numeric / 60.0) AS minutes,
            d.start_hr,
            d.drift,
            COALESCE(m.model_eligible, false) AS model_eligible
           FROM v_live_activities r
             -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
             LEFT JOIN LATERAL ( SELECT me.model_eligible
                   FROM v_activity_model_eligibility me
                  WHERE me.activity_id = r.id AND me.user_id = r.user_id
                 OFFSET 0) m ON true
             CROSS JOIN LATERAL ( SELECT round(avg(q.h) FILTER (WHERE q.first_half)) AS start_hr,
                    round((avg(q.v) FILTER (WHERE q.first_half) / avg(q.h) FILTER (WHERE q.first_half) - avg(q.v) FILTER (WHERE NOT q.first_half) / avg(q.h) FILTER (WHERE NOT q.first_half)) / (avg(q.v) FILTER (WHERE q.first_half) / avg(q.h) FILTER (WHERE q.first_half)) * 100::numeric, 1) AS drift,
                    count(*) AS minutes_used,
                    stddev_samp(q.v) / NULLIF(avg(q.v), 0::numeric) AS speed_spread
                   FROM ( SELECT mm.minute,
                            mm.minute::numeric < ((min(mm.minute) OVER () + max(mm.minute) OVER () + 1)::numeric / 2.0) AS first_half,
                            mm.h,
                            mm.v
                           FROM ( SELECT floor(x.t / 60::double precision)::integer AS minute,
                                    avg(x.h)::numeric AS h,
                                    avg(x.v)::numeric AS v
                                   FROM activity_streams st
                                     JOIN activity_streams sh ON sh.activity_id = st.activity_id AND sh.user_id = st.user_id AND sh.channel = 'heart_rate'::text
                                     JOIN activity_streams sv ON sv.activity_id = st.activity_id AND sv.user_id = st.user_id AND sv.channel = 'speed'::text
                                     CROSS JOIN LATERAL UNNEST(st.samples, sh.samples, sv.samples) x(t, h, v)
                                  WHERE st.activity_id = r.id AND st.user_id = r.user_id AND st.channel = 'time'::text AND x.t >= 600::double precision AND x.t < 4200::double precision AND x.h >= 30::double precision AND x.h <= 250::double precision AND x.v > 0.5::double precision
                                  GROUP BY (floor(x.t / 60::double precision)::integer)) mm) q) d
          WHERE (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND r.started_at >= (now() - '56 days'::interval) AND COALESCE(r.moving_s, r.elapsed_s) >= 2400 AND ((r.sport = ANY (ARRAY['track'::text, 'treadmill_run'::text])) OR r.ascent_m IS NOT NULL AND r.distance_m > 0::numeric AND r.ascent_m <= (r.distance_m / 100::numeric)) AND NOT (EXISTS ( SELECT 1
                   FROM events ev
                  WHERE ev.user_id = r.user_id AND ev.activity_id = r.id AND ev.discarded_at IS NULL)) AND d.minutes_used >= 30 AND d.speed_spread <= 0.10
        ), aet AS (
         SELECT d.user_id,
            'aet_hr'::text AS text,
            'hr_drift'::text AS text,
            NULL::text AS text,
            count(*)::integer AS count,
            count(*) FILTER (WHERE NOT d.model_eligible)::integer AS count,
            max(d.started_at) AS max,
            array_agg(d.start_hr ORDER BY d.start_hr DESC) AS array_agg,
            jsonb_build_object('runs', jsonb_agg(jsonb_build_object('start_hr', d.start_hr, 'drift', d.drift, 'minutes', d.minutes, 'activity_id', d.activity_id, 'started_at', d.started_at) ORDER BY d.started_at)) AS jsonb_build_object
           FROM drift_runs d
          WHERE d.drift < 5::numeric
          GROUP BY d.user_id
        ), lthr AS (
         SELECT r.user_id,
            'lthr'::text AS text,
            'race_effort'::text AS text,
            NULL::text AS text,
            count(*)::integer AS count,
            count(*) FILTER (WHERE NOT COALESCE(m.model_eligible, false))::integer AS count,
            max(r.started_at) AS max,
            NULL::numeric[] AS "numeric",
            jsonb_build_object('races', jsonb_agg(jsonb_build_object('minutes', round(r.elapsed_s::numeric / 60.0, 1), 'avg_hr', r.avg_hr, 'activity_id', r.id, 'started_at', r.started_at) ORDER BY r.started_at)) AS jsonb_build_object
           FROM v_live_activities r
             -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
             LEFT JOIN LATERAL ( SELECT me.model_eligible
                   FROM v_activity_model_eligibility me
                  WHERE me.activity_id = r.id AND me.user_id = r.user_id
                 OFFSET 0) m ON true
          WHERE is_running_sport(r.sport) AND r.started_at >= (now() - '56 days'::interval) AND r.elapsed_s >= 1800 AND r.elapsed_s <= 3600 AND r.avg_hr >= 100 AND r.avg_hr <= 230 AND (EXISTS ( SELECT 1
                   FROM events ev
                  WHERE ev.user_id = r.user_id AND ev.activity_id = r.id AND ev.kind = 'race'::text AND ev.discarded_at IS NULL))
          GROUP BY r.user_id
        ), candidates(user_id, anchor, method, power_source, supporting_runs, withheld_runs, last_effort_at, drift_hrs, inputs) AS (
         SELECT fits.user_id,
            fits.anchor,
            fits.method,
            fits.power_source,
            fits.supporting_runs,
            fits.withheld_runs,
            fits.last_effort_at,
            fits.drift_hrs,
            fits.inputs
           FROM fits
        UNION ALL
         SELECT aet.user_id,
            aet.text,
            aet.text_1 AS text,
            aet.text_2 AS text,
            aet.count,
            aet.count_1 AS count,
            aet.max,
            aet.array_agg,
            aet.jsonb_build_object
           FROM aet aet(user_id, text, text_1, text_2, count, count_1, max, array_agg, jsonb_build_object)
        UNION ALL
         SELECT lthr.user_id,
            lthr.text,
            lthr.text_1 AS text,
            lthr.text_2 AS text,
            lthr.count,
            lthr.count_1 AS count,
            lthr.max,
            lthr."numeric",
            lthr.jsonb_build_object
           FROM lthr lthr(user_id, text, text_1, text_2, count, count_1, max, "numeric", jsonb_build_object)
        )
 SELECT c.user_id,
    c.anchor,
    c.method,
    v.verdict ->> 'confidence'::text AS confidence,
    (v.verdict ->> 'value'::text)::numeric AS value,
    (v.verdict ->> 'd_prime_m'::text)::numeric AS d_prime_m,
    (v.verdict ->> 'w_prime_j'::text)::numeric AS w_prime_j,
    c.power_source,
    n.supporting_runs,
    c.withheld_runs,
    (c.last_effort_at AT TIME ZONE app_tz(c.user_id))::date AS measured_on,
    c.inputs,
    cur.id AS current_zone_set_id,
    cur.value AS current_value,
    n.noise_band,
    n.exceeds_noise,
    n.exceeds_noise AND n.supporting_runs >= p.min_runs
        -- A lower bound under a live value is no news, unless that value is stale (v_zone_sets: 12 weeks).
        AND (c.method <> 'cp_floor' OR cur.id IS NULL OR (v.verdict ->> 'value'::text)::numeric > cur.value OR cur.measured_on < ((now() AT TIME ZONE app_tz(c.user_id))::date - 84)) AS proposable,
    pend.id AS pending_zone_set_id
   FROM candidates c
     CROSS JOIN LATERAL ( SELECT zone_set_resolve(c.anchor, c.method, c.inputs) AS verdict) v
     CROSS JOIN LATERAL ( SELECT guardrail_param(c.user_id, 'zones.change_threshold'::text, 'cs_pct'::text) AS cs_pct,
            guardrail_param(c.user_id, 'zones.change_threshold'::text, 'hr_bpm'::text) AS hr_bpm,
            guardrail_param(c.user_id, 'zones.change_threshold'::text, 'min_runs'::text)::integer AS min_runs
         OFFSET 0) p
     LEFT JOIN zone_sets cur ON cur.user_id = c.user_id AND cur.anchor = c.anchor AND NOT cur.power_source IS DISTINCT FROM c.power_source AND cur.confirmed_at IS NOT NULL AND cur.superseded_at IS NULL
     CROSS JOIN LATERAL ( SELECT x.noise_band,
            cur.id IS NULL OR abs(((v.verdict ->> 'value'::text)::numeric) - cur.value) > x.noise_band AS exceeds_noise,
                CASE
                    WHEN c.method = 'hr_drift'::text THEN (( SELECT count(*) AS count
                       FROM unnest(c.drift_hrs) h(h)
                      WHERE h.h >= (((v.verdict ->> 'value'::text)::numeric) - p.hr_bpm)))::integer
                    ELSE c.supporting_runs
                END AS supporting_runs
           FROM ( SELECT
                        CASE
                            WHEN c.anchor = ANY (ARRAY['aet_hr'::text, 'lthr'::text]) THEN p.hr_bpm
                            ELSE round(COALESCE(cur.value, (v.verdict ->> 'value'::text)::numeric) * p.cs_pct * CASE WHEN c.anchor = 'critical_power' THEN 2 ELSE 1 END / 100::numeric, 3)
                        END AS noise_band) x) n
     LEFT JOIN LATERAL ( SELECT z.id
           FROM zone_sets z
          WHERE z.user_id = c.user_id AND z.anchor = c.anchor AND NOT z.power_source IS DISTINCT FROM c.power_source AND z.confirmed_at IS NULL AND z.dismissed_at IS NULL
          ORDER BY z.created_at DESC, z.id
         LIMIT 1) pend ON true
  WHERE (v.verdict ->> 'outcome'::text) = 'ok'::text;

comment on view public.v_anchor_candidates is
  'TP-6 (spec 4.3): per athlete and anchor, what the last 56 days say it is (CS from training bests, '
  'CP from one power source: cp_bests from efforts that were hard to the end, else cp_floor, a lower '
  'bound from firm ones, else none; AeT HR from drift-test runs, LTHR from 30-60 min '
  'races), through zone_set_resolve; the live anchor and the change threshold (zones.change_threshold, '
  'twice as wide for CP); proposable when it differs by more than the noise and enough independent runs '
  'support it. withheld_runs: supporting runs the model may not see. An endurance view (EB-19 allowlist).';

-- 4. CONFIRMING CHOOSES THE SOURCE -------------------------------------------------
--
-- Runs as the athlete, under their own RLS, in the statement that confirms.
create or replace function public.choose_power_source_with_cp()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() = new.user_id then
    insert into athlete_training_prefs (user_id, power_source) values (new.user_id, new.power_source)
    on conflict (user_id) do update set power_source = excluded.power_source
      where athlete_training_prefs.power_source is null;
  end if;
  return null;
end;
$$;

revoke all on function public.choose_power_source_with_cp() from public, anon, authenticated;

create trigger zone_sets_choose_power_source
  after insert or update of confirmed_at on public.zone_sets
  for each row when (new.anchor = 'critical_power' and new.confirmed_at is not null and new.superseded_at is null)
  execute function public.choose_power_source_with_cp();

comment on function public.choose_power_source_with_cp() is
  'Confirming a critical power chooses its power source for an athlete who has chosen none. Never over a choice.';
