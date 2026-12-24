-- #227: training_picture_today inside its budget without planner statistics.
-- Branch: fix/today-params-once. Follows #175 (20261209040000).
--
-- Without statistics on activities the function ran 1.02 to 1.10 times over
-- its 3000 ms budget through RLS. auto_explain (nested statements, the
-- view-perf dataset before ANALYZE) puts the time in three statements, and in
-- each of them in a per-athlete value worked out once per row:
--
-- 1. v_weekly_load_vs_usual, through v_endurance_session_load and
--    v_strength_session_load: the athlete's load.estimate parameters came from
--    a joined subquery grouped over all their activities (or sessions). The
--    planner expects one row, so it nests the join and re-aggregates the whole
--    history once per activity: 1,270 times 1,380 rows.
-- 2. v_legs_weekly: its zone CTE (the athlete's time zone, grouped the same
--    way) is re-aggregated once per run: 943 times 1,380 rows.
-- 3. v_strength_fatigue_flags, through v_adherence: the training-max lookup
--    ran for every logged set, whether or not its prescription is a % of the
--    training max, and called app_tz() once per training-max row it read.
--    This one cost the same with statistics.
--
-- Now:
-- - 1 and 2 work the value out on the athlete's first row and spread it with a
--   window over user_id, as v_weekly_load_vs_usual already does for its own
--   parameters. No join is left for the planner to nest, and a user_id filter
--   still reaches below the windows (a MATERIALIZED CTE would stop it).
-- - 3 looks a training max up only where it is used (load_kg null and
--   load_pct_tm set), and works the set's local day out once per set, in a
--   scalar subquery.
--
-- What does not change:
-- - The rows. The parameters and the zone depend on user_id alone. Every row
--   the old joins kept has an owner with at least that row, so neither join
--   dropped one. tm.value_kg is read only as coalesce's second argument, times
--   load_pct_tm, so where the lookup is skipped the result was the same
--   without it.
-- - The shape. Same columns, names and types (create or replace refuses
--   anything else), security_invoker as before, comments and grants kept.
-- - training_picture_today itself, and every other reader of these views.
--
-- Each body is pg_get_viewdef of the replayed chain with only the above
-- changed. scripts/view-perf.test.mjs compares every row of the four views,
-- and the Today JSON of every perf user with and without statistics, with the
-- definitions these replace.

create or replace view public.v_strength_session_load with (security_invoker = true) as
 WITH lifts AS (
         SELECT s.user_id,
            s.id,
            s.started_at,
            s.ended_at,
            s.session_rpe,
            s.session_rpe_updated_at,
            (s.started_at AT TIME ZONE app_tz(s.user_id))::date AS local_date
           FROM sessions s
          WHERE s.ended_at IS NOT NULL AND s.discarded_at IS NULL AND (EXISTS ( SELECT 1
                   FROM v_live_sets ls
                  WHERE ls.session_id = s.id AND ls.user_id = s.user_id))
        ), framed AS (
         SELECT l.user_id,
            l.id,
            l.started_at,
            l.ended_at,
            l.session_rpe,
            l.session_rpe_updated_at,
            l.local_date,
            array_agg(l.local_date) FILTER (WHERE l.session_rpe IS NOT NULL) OVER before AS prior_days,
            array_agg(l.session_rpe) FILTER (WHERE l.session_rpe IS NOT NULL) OVER before AS prior_rpes,
            row_number() OVER (PARTITION BY l.user_id) AS nth
           FROM lifts l
          WINDOW before AS (PARTITION BY l.user_id ORDER BY l.local_date RANGE BETWEEN '56 days'::interval PRECEDING AND '1 day'::interval PRECEDING)
        ), params AS (
         SELECT g.*,
            max(
                CASE
                    WHEN g.nth = 1 THEN guardrail_param(g.user_id, 'load.estimate'::text, 'window_days'::text)::integer
                    ELSE NULL::integer
                END) OVER by_user AS window_days,
            max(
                CASE
                    WHEN g.nth = 1 THEN guardrail_param(g.user_id, 'load.estimate'::text, 'min_rated_sessions'::text)
                    ELSE NULL::numeric
                END) OVER by_user AS min_rated
           FROM framed g
          WINDOW by_user AS (PARTITION BY g.user_id)
        )
 SELECT f.user_id,
    'strength'::text AS modality,
    'session'::text AS source,
    f.id AS source_id,
    f.local_date,
    round(EXTRACT(epoch FROM f.ended_at - f.started_at) / 60.0, 1) AS duration_min,
    f.session_rpe AS rpe,
    f.session_rpe_updated_at AS rpe_recorded_at,
        CASE
            WHEN f.session_rpe IS NULL THEN NULL::numeric
            ELSE round(f.session_rpe::numeric * EXTRACT(epoch FROM f.ended_at - f.started_at) / 60.0, 0)
        END AS load_au,
    (f.ended_at - f.started_at) > '04:00:00'::interval AS duration_over_4h,
    round(est.rpe * EXTRACT(epoch FROM f.ended_at - f.started_at) / 60.0, 0) AS load_au_est,
    est.rpe AS est_rpe,
    est.rated_sessions AS est_rated_sessions
   FROM params f
     LEFT JOIN LATERAL ( SELECT
                CASE
                    WHEN count(*)::numeric >= f.min_rated THEN percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (r.rpe::double precision))::numeric
                    ELSE NULL::numeric
                END AS rpe,
                CASE
                    WHEN f.session_rpe IS NULL THEN count(*)::integer
                    ELSE NULL::integer
                END AS rated_sessions
           FROM UNNEST(f.prior_days, f.prior_rpes) r(day, rpe)
          WHERE f.session_rpe IS NULL AND r.day >= (f.local_date - f.window_days)) est ON true;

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
            array_agg(e.perceived_rpe) FILTER (WHERE e.perceived_rpe IS NOT NULL) OVER before AS prior_rpes,
            row_number() OVER (PARTITION BY e.user_id) AS nth
           FROM efforts e
          WINDOW before AS (PARTITION BY e.user_id, e.running ORDER BY e.local_date RANGE BETWEEN '56 days'::interval PRECEDING AND '1 day'::interval PRECEDING)
        ), params AS (
         SELECT g.*,
            max(
                CASE
                    WHEN g.nth = 1 THEN guardrail_param(g.user_id, 'load.estimate'::text, 'window_days'::text)::integer
                    ELSE NULL::integer
                END) OVER by_user AS window_days,
            max(
                CASE
                    WHEN g.nth = 1 THEN guardrail_param(g.user_id, 'load.estimate'::text, 'min_rated_sessions'::text)
                    ELSE NULL::numeric
                END) OVER by_user AS min_rated
           FROM framed g
          WINDOW by_user AS (PARTITION BY g.user_id)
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
   FROM params f
     LEFT JOIN LATERAL ( SELECT me.model_eligible
           FROM v_activity_model_eligibility me
          WHERE me.activity_id = f.id AND me.user_id = f.user_id
         OFFSET 0) el ON true
     LEFT JOIN LATERAL ( SELECT
                CASE
                    WHEN count(*)::numeric >= f.min_rated THEN percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (r.rpe::double precision))::numeric
                    ELSE NULL::numeric
                END AS rpe,
                CASE
                    WHEN f.perceived_rpe IS NULL THEN count(*)::integer
                    ELSE NULL::integer
                END AS rated_sessions
           FROM UNNEST(f.prior_days, f.prior_rpes) r(day, rpe)
          WHERE f.perceived_rpe IS NULL AND r.day >= (f.local_date - f.window_days)) est ON true;

create or replace view public.v_legs_weekly with (security_invoker = true) as
 WITH runs AS (
         SELECT a.id,
            a.user_id,
            a.started_at,
            a.moving_s,
            a.elapsed_s,
            a.distance_m,
            a.ascent_m,
            a.descent_m,
            row_number() OVER (PARTITION BY a.user_id) AS nth
           FROM v_live_activities a
          WHERE is_running_sport(a.sport)
        ), zoned AS (
         SELECT r.*,
            max(
                CASE
                    WHEN r.nth = 1 THEN app_tz(r.user_id)
                    ELSE NULL::text
                END) OVER (PARTITION BY r.user_id) AS tz
           FROM runs r
        ), run_rows AS (
         SELECT a.user_id,
            a.id AS activity_id,
            a.started_at,
            (a.started_at AT TIME ZONE a.tz)::date AS run_on,
            COALESCE(a.moving_s, a.elapsed_s) AS moving_s,
            round(a.elapsed_s::numeric / 60.0, 1) AS elapsed_min,
            round(a.distance_m / 1000.0, 3) AS km,
            a.distance_m,
            a.ascent_m,
            a.descent_m,
            ev.activity_id IS NOT NULL AS is_event,
            COALESCE(m.model_eligible, false) AS model_eligible
           FROM zoned a
             LEFT JOIN LATERAL ( SELECT me.model_eligible
                   FROM v_activity_model_eligibility me
                  WHERE me.activity_id = a.id AND me.user_id = a.user_id
                 OFFSET 0) m ON true
             LEFT JOIN LATERAL ( SELECT e.activity_id
                   FROM events e
                  WHERE e.user_id = a.user_id AND e.activity_id = a.id AND e.discarded_at IS NULL
                 LIMIT 1) ev ON true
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
           FROM UNNEST(b.prior_week, b.prior_ascent, b.prior_ascent_known, b.prior_descent, b.prior_descent_known, b.prior_withheld) q(wk, ascent, ascent_known, descent, descent_known, withheld)) u;

create or replace view public.v_adherence with (security_invoker = true) as
 SELECT s.id AS set_id,
    s.user_id,
    s.session_id,
    s.exercise_id,
    s.prescription_id,
    s.set_index,
    s.performed_at,
    s.load_kg AS actual_load_kg,
    s.reps AS actual_reps,
    p.reps_min,
    p.reps_max,
    COALESCE(p.load_kg, round(p.load_pct_tm / 100.0 * tm.value_kg, 1)) AS prescribed_load_kg,
    s.load_kg - COALESCE(p.load_kg, round(p.load_pct_tm / 100.0 * tm.value_kg, 1)) AS load_delta_kg,
        CASE
            WHEN p.tracking <> 'reps'::tracking_mode THEN NULL::text
            WHEN s.reps < p.reps_min THEN 'missed'::text
            WHEN s.reps > p.reps_max THEN 'exceeded'::text
            ELSE 'hit'::text
        END AS rep_outcome,
    s.load_entry AS actual_load_entry,
    p.load_entry AS prescribed_load_entry,
    s.entered_load AS actual_entered_load,
    s.entered_unit AS actual_entered_unit,
    p.entered_load AS prescribed_entered_load,
    p.entered_unit AS prescribed_entered_unit
   FROM v_live_sets s
     JOIN prescriptions p ON p.id = s.prescription_id
     LEFT JOIN LATERAL ( SELECT t.value_kg
           FROM training_maxes t
          WHERE p.load_kg IS NULL AND p.load_pct_tm IS NOT NULL AND t.user_id = s.user_id AND t.exercise_id = s.exercise_id AND t.effective_date <= (( SELECT (s.performed_at AT TIME ZONE app_tz(s.user_id))::date AS local_date))
          ORDER BY t.effective_date DESC
         LIMIT 1) tm ON true
  WHERE s.set_type = ANY (ARRAY['working'::set_type, 'backoff'::set_type]);
