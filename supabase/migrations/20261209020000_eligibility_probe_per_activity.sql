-- #140: the views that read one activity's model eligibility keep a sane plan
-- without planner statistics. Branch: fix/eligibility-join-plans.
--
-- Without statistics on activities (a fresh bulk load, which is what the first
-- all-history Garmin backfill is until autovacuum analyzes it), the planner
-- takes v_live_activities' filter (discarded_at is null and duplicate_of is
-- null) at the default IS NULL selectivity and expects about one row. Joined
-- to v_activity_model_eligibility on the activity, it then nests a loop that
-- re-aggregates the athlete's whole eligibility view once per activity, which
-- is quadratic in their activities. On the view-perf dataset without ANALYZE
-- (PGlite, nice 5): v_endurance_session_load 7.5 s through RLS and 10.8 s as
-- the service role, v_training_gaps 7.5 s and 44 s, v_legs_weekly 11.3 s and
-- 8.2 s, against tenths of a second with statistics. The eligibility view
-- alone was fast either way (20 to 40 ms), so audit C-3's OR join was not the
-- cause.
--
-- Each reader now takes the activity's eligibility from a LATERAL subquery
-- with OFFSET 0. The OFFSET keeps the planner from pulling the subquery up
-- into a join, so the activity's id and owner reach the view's GROUP BY as
-- parameters: one probe of activities_id_user for the effort and one of
-- activities_pkey and activities_duplicate_of_user_id_fk_idx for its copies,
-- per activity, whatever the statistics say. Without statistics the same
-- reads take 0.06 to 0.45 s; with them, what they took before.
--
-- What does not change:
-- - The rule. It is still v_activity_model_eligibility's, read through it:
--   the most restrictive origin over every copy, discarded copies included
--   (ST-185, audit C-7). The view has one row per activity (grouped by its
--   id), so the left join lateral returns exactly the rows the left join did.
-- - The shape. Same columns, names and types (create or replace refuses
--   anything else), security_invoker as before, comments and grants kept.
--   v_training_gaps, v_weekly_session_load, v_daily_session_load,
--   v_load_trend and v_weekly_load_vs_usual read v_endurance_session_load and
--   are fixed through it; v_anchor_candidates also reads v_run_best_efforts.
--
-- These are every view that read v_activity_model_eligibility in the replayed
-- chain (pg_depend): v_endurance_session_load (20261208140000), v_legs_weekly
-- (20261208150000), and v_run_best_efforts, v_run_domain_time and
-- v_anchor_candidates (20261208162000). The three TP-6 views already used a
-- LATERAL subquery, but without the fence the planner flattened it into the
-- same join (0.5 to 1.2 s here, for eight weeks of runs). Each body below is
-- pg_get_viewdef of the replayed chain with only that join changed.
--
-- training_picture_today (20261208170000) has the same join in two of its
-- statements (4.7 of its 6 s without statistics here). It is a function, and
-- TP-12 replaces it in 20261209010000, so it is a follow-up on top of that
-- (#175), not part of this change.
--
-- scripts/view-perf.test.mjs compares these definitions with the ones they
-- replace, with and without statistics, and times every view that reads
-- v_activity_model_eligibility, directly or through another view, on the
-- dataset without statistics.

create or replace view public.v_endurance_session_load with (security_invoker = true) as
WITH efforts AS (
         SELECT a.user_id,
            a.id,
            a.started_at,
            a.moving_s,
            a.elapsed_s,
            a.perceived_rpe,
            a.rpe_recorded_at,
            (a.started_at AT TIME ZONE app_tz(a.user_id))::date AS local_date,
            is_running_sport(a.sport) AS running
           FROM v_live_activities a
          WHERE NOT is_strength_activity_sport(a.sport)
        ), framed AS (
         SELECT e.user_id,
            e.id,
            e.started_at,
            e.moving_s,
            e.elapsed_s,
            e.perceived_rpe,
            e.rpe_recorded_at,
            e.local_date,
            e.running,
            array_agg(e.local_date) FILTER (WHERE e.perceived_rpe IS NOT NULL) OVER before AS prior_days,
            array_agg(e.perceived_rpe) FILTER (WHERE e.perceived_rpe IS NOT NULL) OVER before AS prior_rpes
           FROM efforts e
          WINDOW before AS (PARTITION BY e.user_id, e.running ORDER BY e.local_date RANGE BETWEEN '56 days'::interval PRECEDING AND '1 day'::interval PRECEDING)
        )
 SELECT f.user_id,
        CASE
            WHEN f.running THEN 'running'::text
            ELSE 'other'::text
        END AS modality,
    'activity'::text AS source,
    f.id AS source_id,
    f.local_date,
    round(COALESCE(f.moving_s, f.elapsed_s)::numeric / 60.0, 1) AS duration_min,
    f.perceived_rpe AS rpe,
    f.rpe_recorded_at,
        CASE
            WHEN f.perceived_rpe IS NULL THEN NULL::numeric
            ELSE round((f.perceived_rpe * COALESCE(f.moving_s, f.elapsed_s))::numeric / 60.0, 0)
        END AS load_au,
    false AS duration_over_4h,
    COALESCE(el.model_eligible, false) AS model_eligible,
    round(est.rpe * COALESCE(f.moving_s, f.elapsed_s)::numeric / 60.0, 0) AS load_au_est,
    est.rpe AS est_rpe,
    est.rated_sessions AS est_rated_sessions
   FROM framed f
     -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
     LEFT JOIN LATERAL ( SELECT me.model_eligible
           FROM v_activity_model_eligibility me
          WHERE me.activity_id = f.id AND me.user_id = f.user_id
         OFFSET 0) el ON true
     LEFT JOIN ( SELECT x.user_id,
            guardrail_param(x.user_id, 'load.estimate'::text, 'window_days'::text)::integer AS window_days,
            guardrail_param(x.user_id, 'load.estimate'::text, 'min_rated_sessions'::text) AS min_rated
           FROM v_live_activities x
          GROUP BY x.user_id) p ON p.user_id = f.user_id
     LEFT JOIN LATERAL ( SELECT
                CASE
                    WHEN count(*)::numeric >= p.min_rated THEN percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (r.rpe::double precision))::numeric
                    ELSE NULL::numeric
                END AS rpe,
                CASE
                    WHEN f.perceived_rpe IS NULL THEN count(*)::integer
                    ELSE NULL::integer
                END AS rated_sessions
           FROM UNNEST(f.prior_days, f.prior_rpes) r(day, rpe)
          WHERE f.perceived_rpe IS NULL AND r.day >= (f.local_date - p.window_days)) est ON true;;

create or replace view public.v_legs_weekly with (security_invoker = true) as
WITH zone AS (
         SELECT a.user_id,
            app_tz(a.user_id) AS tz
           FROM v_live_activities a
          GROUP BY a.user_id
        ), run_rows AS (
         SELECT a.user_id,
            a.id AS activity_id,
            a.started_at,
            (a.started_at AT TIME ZONE z.tz)::date AS run_on,
            COALESCE(a.moving_s, a.elapsed_s) AS moving_s,
            round(a.elapsed_s::numeric / 60.0, 1) AS elapsed_min,
            round(a.distance_m / 1000.0, 3) AS km,
            a.distance_m,
            a.ascent_m,
            a.descent_m,
            ev.activity_id IS NOT NULL AS is_event,
            COALESCE(m.model_eligible, false) AS model_eligible
           FROM v_live_activities a
             JOIN zone z ON z.user_id = a.user_id
             -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
             LEFT JOIN LATERAL ( SELECT me.model_eligible
                   FROM v_activity_model_eligibility me
                  WHERE me.activity_id = a.id AND me.user_id = a.user_id
                 OFFSET 0) m ON true
             LEFT JOIN LATERAL ( SELECT e.activity_id
                   FROM events e
                  WHERE e.user_id = a.user_id AND e.activity_id = a.id AND e.discarded_at IS NULL
                 LIMIT 1) ev ON true
          WHERE is_running_sport(a.sport)
        ), run_base AS (
         SELECT r.user_id,
            r.activity_id,
            r.started_at,
            r.run_on,
            r.moving_s,
            r.elapsed_min,
            r.km,
            r.distance_m,
            r.ascent_m,
            r.descent_m,
            r.is_event,
            r.model_eligible,
            r.run_on - (EXTRACT(isodow FROM r.run_on)::integer - 1) AS week_start,
            max(r.km) FILTER (WHERE NOT r.is_event) OVER cap_window AS base_km,
            max(r.elapsed_min) FILTER (WHERE NOT r.is_event) OVER cap_window AS base_min
           FROM run_rows r
          WINDOW cap_window AS (PARTITION BY r.user_id ORDER BY r.run_on RANGE BETWEEN make_interval(days => (guardrail_catalogue() #>> '{spike_cap,params,window_days,default}'::text[])::integer) PRECEDING AND '1 day'::interval PRECEDING)
        ), run_weeks AS (
         SELECT b_1.user_id,
            b_1.week_start,
            count(*)::integer AS runs,
            count(*) FILTER (WHERE b_1.is_event)::integer AS event_runs,
            count(*) FILTER (WHERE NOT b_1.model_eligible)::integer AS withheld_runs,
            round(sum(b_1.moving_s)::numeric / 60.0, 1) AS run_moving_min,
            round(sum(b_1.distance_m) / 1000.0, 2) AS run_km,
            (count(*) - count(b_1.distance_m))::integer AS runs_without_distance,
            max(b_1.km) FILTER (WHERE NOT b_1.is_event) AS long_run_km,
            (array_agg(b_1.base_km ORDER BY b_1.km DESC, b_1.started_at, b_1.activity_id) FILTER (WHERE NOT b_1.is_event AND b_1.km IS NOT NULL))[1] AS long_run_km_base,
            max(b_1.elapsed_min) FILTER (WHERE NOT b_1.is_event) AS long_run_elapsed_min,
            (array_agg(b_1.base_min ORDER BY b_1.elapsed_min DESC, b_1.started_at, b_1.activity_id) FILTER (WHERE NOT b_1.is_event))[1] AS long_run_min_base,
            sum(b_1.ascent_m) AS ascent_m,
            (count(*) - count(b_1.ascent_m))::integer AS runs_without_ascent,
            sum(b_1.descent_m) AS descent_m,
            (count(*) - count(b_1.descent_m))::integer AS runs_without_descent
           FROM run_base b_1
          GROUP BY b_1.user_id, b_1.week_start
        ), leg_sets AS (
         SELECT f.user_id,
            f.week_start,
            sum(f.fractional_sets) FILTER (WHERE f.muscle = 'quadriceps'::text) AS quadriceps_sets,
            sum(f.fractional_sets) FILTER (WHERE f.muscle = 'glutes'::text) AS glutes_sets,
            sum(f.fractional_sets) FILTER (WHERE f.muscle = 'hamstrings'::text) AS hamstrings_sets,
            sum(f.fractional_sets) FILTER (WHERE f.muscle = 'calves'::text) AS calves_sets,
            sum(f.fractional_sets) FILTER (WHERE f.muscle = 'adductors'::text) AS adductors_sets
           FROM v_weekly_fractional_sets f
          WHERE f.muscle = ANY (ARRAY['quadriceps'::text, 'glutes'::text, 'hamstrings'::text, 'calves'::text, 'adductors'::text])
          GROUP BY f.user_id, f.week_start
        ), keyed AS (
         SELECT r.user_id,
            r.week_start,
            r.runs,
            r.event_runs,
            r.withheld_runs,
            r.run_moving_min,
            r.run_km,
            r.runs_without_distance,
            r.long_run_km,
            r.long_run_km_base,
            r.long_run_elapsed_min,
            r.long_run_min_base,
            r.ascent_m,
            r.runs_without_ascent,
            r.descent_m,
            r.runs_without_descent,
            NULL::numeric AS quadriceps_sets,
            NULL::numeric AS glutes_sets,
            NULL::numeric AS hamstrings_sets,
            NULL::numeric AS calves_sets,
            NULL::numeric AS adductors_sets
           FROM run_weeks r
        UNION ALL
         SELECT l.user_id,
            l.week_start,
            NULL::integer AS int4,
            NULL::integer AS int4,
            NULL::integer AS int4,
            NULL::numeric AS "numeric",
            NULL::numeric AS "numeric",
            NULL::integer AS int4,
            NULL::numeric AS "numeric",
            NULL::numeric AS "numeric",
            NULL::numeric AS "numeric",
            NULL::numeric AS "numeric",
            NULL::numeric AS "numeric",
            NULL::integer AS int4,
            NULL::numeric AS "numeric",
            NULL::integer AS int4,
            l.quadriceps_sets,
            l.glutes_sets,
            l.hamstrings_sets,
            l.calves_sets,
            l.adductors_sets
           FROM leg_sets l
        ), merged AS (
         SELECT k.user_id,
            k.week_start,
            COALESCE(max(k.runs), 0) AS runs,
            COALESCE(max(k.event_runs), 0) AS event_runs,
            COALESCE(max(k.withheld_runs), 0) AS withheld_runs,
            COALESCE(max(k.run_moving_min), 0::numeric) AS run_moving_min,
                CASE
                    WHEN COALESCE(max(k.runs), 0) = 0 THEN 0::numeric
                    ELSE max(k.run_km)
                END AS run_km,
            COALESCE(max(k.runs_without_distance), 0) AS runs_without_distance,
            max(k.long_run_km) AS long_run_km,
            max(k.long_run_km_base) AS long_run_km_base,
            max(k.long_run_elapsed_min) AS long_run_elapsed_min,
            max(k.long_run_min_base) AS long_run_min_base,
                CASE
                    WHEN COALESCE(max(k.runs), 0) = 0 THEN 0::numeric
                    ELSE max(k.ascent_m)
                END AS ascent_m,
            COALESCE(max(k.runs_without_ascent), 0) AS runs_without_ascent,
                CASE
                    WHEN COALESCE(max(k.runs), 0) = 0 THEN 0::numeric
                    ELSE max(k.descent_m)
                END AS descent_m,
            COALESCE(max(k.runs_without_descent), 0) AS runs_without_descent,
            COALESCE(max(k.quadriceps_sets), 0::numeric) AS quadriceps_sets,
            COALESCE(max(k.glutes_sets), 0::numeric) AS glutes_sets,
            COALESCE(max(k.hamstrings_sets), 0::numeric) AS hamstrings_sets,
            COALESCE(max(k.calves_sets), 0::numeric) AS calves_sets,
            COALESCE(max(k.adductors_sets), 0::numeric) AS adductors_sets
           FROM keyed k
          GROUP BY k.user_id, k.week_start
        ), banded AS (
         SELECT m.user_id,
            m.week_start,
            m.runs,
            m.event_runs,
            m.withheld_runs,
            m.run_moving_min,
            m.run_km,
            m.runs_without_distance,
            m.long_run_km,
            m.long_run_km_base,
            m.long_run_elapsed_min,
            m.long_run_min_base,
            m.ascent_m,
            m.runs_without_ascent,
            m.descent_m,
            m.runs_without_descent,
            m.quadriceps_sets,
            m.glutes_sets,
            m.hamstrings_sets,
            m.calves_sets,
            m.adductors_sets,
            array_agg(m.week_start) OVER prior AS prior_week,
            array_agg(m.ascent_m) OVER prior AS prior_ascent,
            array_agg(m.runs > 0 AND m.runs_without_ascent = 0) OVER prior AS prior_ascent_known,
            array_agg(m.descent_m) OVER prior AS prior_descent,
            array_agg(m.runs > 0 AND m.runs_without_descent = 0) OVER prior AS prior_descent_known,
            array_agg(m.withheld_runs) OVER prior AS prior_withheld
           FROM merged m
          WINDOW prior AS (PARTITION BY m.user_id ORDER BY m.week_start RANGE BETWEEN make_interval(days => 7 * ((guardrail_catalogue() #>> '{load.usual,params,weeks,max}'::text[])::integer)) PRECEDING AND '7 days'::interval PRECEDING)
        )
 SELECT b.user_id,
    b.week_start,
    b.week_start = date_trunc('week'::text, (now() AT TIME ZONE app_tz(b.user_id)))::date AS in_progress,
    b.runs,
    b.event_runs,
    b.withheld_runs,
    u.basis_withheld_runs,
    b.run_moving_min,
    b.run_km,
    b.runs_without_distance,
    b.long_run_km,
        CASE
            WHEN b.long_run_km IS NOT NULL THEN gr_spike_cap_allowed(b.long_run_km_base, p.km_ratio, p.km_floor)
            ELSE NULL::numeric
        END AS long_run_km_cap,
    b.long_run_elapsed_min,
        CASE
            WHEN b.long_run_elapsed_min IS NOT NULL THEN gr_spike_cap_allowed(b.long_run_min_base, p.min_ratio, p.min_floor)
            ELSE NULL::numeric
        END AS long_run_elapsed_min_cap,
    b.ascent_m,
    b.runs_without_ascent,
        CASE
            WHEN u.ascent_weeks >= p.usual_min_weeks THEN u.ascent_min
            ELSE NULL::numeric
        END AS ascent_usual_min,
        CASE
            WHEN u.ascent_weeks >= p.usual_min_weeks THEN u.ascent_median
            ELSE NULL::numeric
        END AS ascent_usual_median,
        CASE
            WHEN u.ascent_weeks >= p.usual_min_weeks THEN u.ascent_max
            ELSE NULL::numeric
        END AS ascent_usual_max,
    u.ascent_weeks AS ascent_usual_weeks,
    b.descent_m,
    b.runs_without_descent,
        CASE
            WHEN u.descent_weeks >= p.usual_min_weeks THEN u.descent_min
            ELSE NULL::numeric
        END AS descent_usual_min,
        CASE
            WHEN u.descent_weeks >= p.usual_min_weeks THEN u.descent_median
            ELSE NULL::numeric
        END AS descent_usual_median,
        CASE
            WHEN u.descent_weeks >= p.usual_min_weeks THEN u.descent_max
            ELSE NULL::numeric
        END AS descent_usual_max,
    u.descent_weeks AS descent_usual_weeks,
    b.quadriceps_sets,
    b.glutes_sets,
    b.hamstrings_sets,
    b.calves_sets,
    b.adductors_sets,
    4::numeric AS min_dose_sets
   FROM banded b
     CROSS JOIN LATERAL ( SELECT guardrail_param(b.user_id, 'spike_cap'::text, 'ratio'::text) AS km_ratio,
            guardrail_param(b.user_id, 'spike_cap.floor'::text, 'km'::text) AS km_floor,
            guardrail_param(b.user_id, 'spike_cap.duration'::text, 'ratio'::text) AS min_ratio,
            guardrail_param(b.user_id, 'spike_cap.floor'::text, 'min'::text) AS min_floor,
            guardrail_param(b.user_id, 'spike_cap'::text, 'window_days'::text)::integer AS window_days,
            guardrail_param(b.user_id, 'load.usual'::text, 'weeks'::text)::integer AS usual_weeks,
            guardrail_param(b.user_id, 'load.usual'::text, 'min_weeks'::text)::integer AS usual_min_weeks
         OFFSET 0) p
     CROSS JOIN LATERAL ( SELECT count(*) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.ascent_known)::integer AS ascent_weeks,
            min(q.ascent) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.ascent_known) AS ascent_min,
            round(percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (q.ascent::double precision)) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.ascent_known)::numeric, 1) AS ascent_median,
            max(q.ascent) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.ascent_known) AS ascent_max,
            count(*) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.descent_known)::integer AS descent_weeks,
            min(q.descent) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.descent_known) AS descent_min,
            round(percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (q.descent::double precision)) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.descent_known)::numeric, 1) AS descent_median,
            max(q.descent) FILTER (WHERE q.wk >= (b.week_start - 7 * p.usual_weeks) AND q.descent_known) AS descent_max,
            COALESCE(sum(q.withheld) FILTER (WHERE q.wk >= (b.week_start - 7 * GREATEST(p.usual_weeks, ceil(p.window_days::numeric / 7.0)::integer))), 0::bigint)::integer AS basis_withheld_runs
           FROM UNNEST(b.prior_week, b.prior_ascent, b.prior_ascent_known, b.prior_descent, b.prior_descent_known, b.prior_withheld) q(wk, ascent, ascent_known, descent, descent_known, withheld)) u;;

create or replace view public.v_run_best_efforts with (security_invoker = true) as
SELECT r.user_id,
    r.id AS activity_id,
    r.started_at,
    r.sport,
    e.duration_s,
    e.best_speed_mps,
    e.best_power_w,
    e.power_source,
    COALESCE(m.model_eligible, false) AS model_eligible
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
                    max(sp.power_source) AS power_source
                   FROM activity_streams st
                     LEFT JOIN activity_streams sd ON sd.activity_id = st.activity_id AND sd.user_id = st.user_id AND sd.channel = 'distance'::text
                     LEFT JOIN activity_streams sp ON sp.activity_id = st.activity_id AND sp.user_id = st.user_id AND sp.channel = 'power'::text
                     CROSS JOIN LATERAL UNNEST(st.samples, sd.samples, sp.samples) x(t, d, p)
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
                        END) OVER (ORDER BY c.b), 0::bigint) AS powered_end
                   FROM buckets c
                )
         SELECT w.duration_s,
            round(max(w.speed) FILTER (WHERE w.speed > 0::double precision AND w.speed <= 7.5::double precision)::numeric, 3) AS best_speed_mps,
            round(max(w.power) FILTER (WHERE w.power > 0::double precision AND w.power <= 1500::double precision)::numeric, 1) AS best_power_w,
            max(w.power_source) AS power_source
           FROM ( SELECT k.duration_s,
                    b1.power_source,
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
  WHERE is_running_sport(r.sport) AND r.started_at >= (now() - '56 days'::interval);;

create or replace view public.v_run_domain_time with (security_invoker = true) as
SELECT r.user_id,
    r.id AS activity_id,
    r.started_at,
    r.sport,
    COALESCE(r.moving_s, r.elapsed_s) AS moving_s,
    COALESCE(s.samples, 0::bigint)::integer AS samples,
    COALESCE(round(s.moderate_s), 0::double precision)::integer AS moderate_s,
    COALESCE(round(s.heavy_s), 0::double precision)::integer AS heavy_s,
    COALESCE(round(s.severe_s), 0::double precision)::integer AS severe_s,
        CASE
            WHEN COALESCE(s.samples, 0::bigint) = 0 THEN COALESCE(r.moving_s, r.elapsed_s)::double precision
            ELSE COALESCE(round(s.not_evaluable_s), 0::double precision)
        END::integer AS not_evaluable_s,
    b.lower_basis,
    b.aet_bpm,
    b.aet_zone_set_id,
    b.upper_basis,
    b.upper_anchor,
    b.upper_zone_set_id,
        CASE
            WHEN b.upper_basis = 'power'::text THEN b.power_source
            ELSE NULL::text
        END AS power_source,
    COALESCE(m.model_eligible, false) AS model_eligible
   FROM v_live_activities r
     -- #140: this activity's eligibility, probed by its id (OFFSET 0: see the header).
     LEFT JOIN LATERAL ( SELECT me.model_eligible
           FROM v_activity_model_eligibility me
          WHERE me.activity_id = r.id AND me.user_id = r.user_id
         OFFSET 0) m ON true
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN aet.value IS NOT NULL THEN aet.value
                    WHEN lthr.value IS NOT NULL THEN round(0.90 * lthr.value)
                    ELSE NULL::numeric
                END AS aet_bpm,
                CASE
                    WHEN aet.value IS NOT NULL THEN 'aet_hr'::text
                    WHEN lthr.value IS NOT NULL THEN 'lthr_default'::text
                    ELSE NULL::text
                END AS lower_basis,
            COALESCE(aet.id, lthr.id) AS aet_zone_set_id,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN 'power'::text
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN 'speed'::text
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN 'hr_proxy'::text
                    ELSE NULL::text
                END AS upper_basis,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN cp.value
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN cs.value
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN lthr.value
                    ELSE NULL::numeric
                END AS upper_anchor,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN cp.id
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN cs.id
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN lthr.id
                    ELSE NULL::uuid
                END AS upper_zone_set_id,
                CASE
                    WHEN cp.value IS NOT NULL AND pw.activity_id IS NOT NULL THEN 'power'::text
                    WHEN cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL THEN 'speed'::text
                    WHEN lthr.value IS NOT NULL AND hr.activity_id IS NOT NULL THEN 'heart_rate'::text
                    ELSE NULL::text
                END AS upper_channel,
            NOT (cp.value IS NOT NULL AND pw.activity_id IS NOT NULL) AND NOT (cs.value IS NOT NULL AND (r.sport = ANY (ARRAY['run'::text, 'track'::text, 'treadmill_run'::text])) AND spd.activity_id IS NOT NULL) AS upper_hr,
            pref.power_source
           FROM ( SELECT 1 AS "?column?") one
             LEFT JOIN athlete_training_prefs pref ON pref.user_id = r.user_id
             LEFT JOIN zone_sets aet ON aet.user_id = r.user_id AND aet.anchor = 'aet_hr'::text AND aet.confirmed_at IS NOT NULL AND aet.superseded_at IS NULL
             LEFT JOIN zone_sets lthr ON lthr.user_id = r.user_id AND lthr.anchor = 'lthr'::text AND lthr.confirmed_at IS NOT NULL AND lthr.superseded_at IS NULL
             LEFT JOIN zone_sets cs ON cs.user_id = r.user_id AND cs.anchor = 'critical_speed'::text AND cs.confirmed_at IS NOT NULL AND cs.superseded_at IS NULL
             LEFT JOIN zone_sets cp ON cp.user_id = r.user_id AND cp.anchor = 'critical_power'::text AND cp.power_source = pref.power_source AND cp.confirmed_at IS NOT NULL AND cp.superseded_at IS NULL
             LEFT JOIN activity_streams pw ON pw.activity_id = r.id AND pw.user_id = r.user_id AND pw.channel = 'power'::text AND pw.power_source = pref.power_source
             LEFT JOIN activity_streams spd ON spd.activity_id = r.id AND spd.user_id = r.user_id AND spd.channel = 'speed'::text
             LEFT JOIN activity_streams hr ON hr.activity_id = r.id AND hr.user_id = r.user_id AND hr.channel = 'heart_rate'::text
         OFFSET 0) b
     LEFT JOIN LATERAL ( SELECT count(*) AS samples,
            sum(x.dt) FILTER (WHERE NOT x.severe AND x.lower_ok AND x.h < b.aet_bpm::double precision) AS moderate_s,
            sum(x.dt) FILTER (WHERE NOT x.severe AND x.upper_ok AND x.lower_ok AND x.h >= b.aet_bpm::double precision) AS heavy_s,
            sum(x.dt) FILTER (WHERE x.severe) AS severe_s,
            sum(x.dt) FILTER (WHERE NOT x.severe AND NOT (x.lower_ok AND x.h < b.aet_bpm::double precision) AND NOT (x.upper_ok AND x.lower_ok)) AS not_evaluable_s
           FROM ( SELECT v.t_next - v.t AS dt,
                    v.h,
                    COALESCE(v.h >= 30::double precision AND v.h <= 250::double precision, false) AND b.aet_bpm IS NOT NULL AS lower_ok,
                    COALESCE(v.u IS NOT NULL AND (NOT b.upper_hr OR v.u >= 30::double precision AND v.u <= 250::double precision), false) AND b.upper_basis IS NOT NULL AS upper_ok,
                    COALESCE(v.u IS NOT NULL AND (NOT b.upper_hr OR v.u >= 30::double precision AND v.u <= 250::double precision) AND v.u >= b.upper_anchor::double precision, false) AS severe
                   FROM activity_streams st
                     LEFT JOIN activity_streams sh ON sh.activity_id = st.activity_id AND sh.user_id = st.user_id AND sh.channel = 'heart_rate'::text
                     LEFT JOIN activity_streams su ON su.activity_id = st.activity_id AND su.user_id = st.user_id AND su.channel = b.upper_channel AND (b.upper_basis <> 'power'::text OR su.power_source = b.power_source)
                     CROSS JOIN LATERAL UNNEST(st.samples, st.samples[2:], sh.samples, su.samples) v(t, t_next, h, u)
                  WHERE st.activity_id = r.id AND st.user_id = r.user_id AND st.channel = 'time'::text AND (v.t_next - v.t) > 0::double precision AND (v.t_next - v.t) <= 15::double precision) x) s ON true
  WHERE is_running_sport(r.sport) AND r.started_at >= (now() - '56 days'::interval);;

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
                            e.model_eligible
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
                        ), cp_bests AS (
                         SELECT e.user_id,
                            e.power_source,
                            e.duration_s,
                            (array_agg(e.best_power_w ORDER BY e.best_power_w DESC, e.started_at DESC, e.activity_id))[1] AS watts,
                            (array_agg(e.activity_id ORDER BY e.best_power_w DESC, e.started_at DESC, e.activity_id))[1] AS activity_id,
                            (array_agg(e.started_at ORDER BY e.best_power_w DESC, e.started_at DESC, e.activity_id))[1] AS started_at,
                            (array_agg(e.model_eligible ORDER BY e.best_power_w DESC, e.started_at DESC, e.activity_id))[1] AS model_eligible
                           FROM bests e
                             JOIN athlete_training_prefs p_1 ON p_1.user_id = e.user_id AND p_1.power_source = e.power_source
                          WHERE e.best_power_w IS NOT NULL AND e.duration_s >= 180 AND e.duration_s <= 720
                          GROUP BY e.user_id, e.power_source, e.duration_s
                        ), cp AS (
                         SELECT b.user_id,
                            'critical_power'::text AS text,
                            'cp_bests'::text AS text,
                            b.power_source,
                            count(DISTINCT b.activity_id)::integer AS count,
                            count(DISTINCT b.activity_id) FILTER (WHERE NOT b.model_eligible)::integer AS count,
                            max(b.started_at) AS max,
                            NULL::numeric[] AS "numeric",
                            jsonb_build_object('power_source', b.power_source, 'efforts', jsonb_agg(jsonb_build_object('seconds', b.duration_s, 'watts', b.watts, 'activity_id', b.activity_id, 'started_at', b.started_at) ORDER BY b.duration_s)) AS jsonb_build_object
                           FROM cp_bests b
                          GROUP BY b.user_id, b.power_source
                         HAVING count(*) >= 3 AND count(DISTINCT b.activity_id) >= 2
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
                   FROM cp cp(user_id, text, text_1, power_source, count, count_1, max, "numeric", jsonb_build_object)) f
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
    n.exceeds_noise AND n.supporting_runs >= p.min_runs AS proposable,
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
                            ELSE round(COALESCE(cur.value, (v.verdict ->> 'value'::text)::numeric) * p.cs_pct / 100::numeric, 3)
                        END AS noise_band) x) n
     LEFT JOIN LATERAL ( SELECT z.id
           FROM zone_sets z
          WHERE z.user_id = c.user_id AND z.anchor = c.anchor AND NOT z.power_source IS DISTINCT FROM c.power_source AND z.confirmed_at IS NULL AND z.dismissed_at IS NULL
          ORDER BY z.created_at DESC, z.id
         LIMIT 1) pend ON true
  WHERE (v.verdict ->> 'outcome'::text) = 'ok'::text;;
