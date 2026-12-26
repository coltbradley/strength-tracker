-- An unconfirmed program plans no sets and names no main lift (#273).
--
-- 20261224030000 (#248) decided it: unconfirmed is not planned. Three strength
-- reads still counted a draft's days. A phase could be held back by sets the
-- athlete had never agreed to do, and a draft could choose the Strength panel.
--
-- Each is its live body (pg_get_viewdef, pg_get_functiondef) plus the lines
-- marked #273. Columns, security_invoker and grants are kept by create or replace.
--   v_strength_gate_inputs  planned_working_sets and working_sets_done_vs_plan, so
--                           the two counts stay about the same days.
--   evaluate_gate           working_sets_done against the phase's own plan.
--   v_primary_lifts         the primary role, which picks the panel.
-- Sets themselves still count everywhere: working_sets_done, volume, e1RM.

create or replace view public.v_strength_gate_inputs with (security_invoker = true) as
WITH lift_sessions AS (
         SELECT s.user_id,
            s.exercise_id,
            s.session_id,
            min(s.performed_at) AS performed_at,
            count(*)::integer AS working_sets
           FROM v_live_sets s
          WHERE s.set_type = 'working'::set_type AND s.reps > 0
          GROUP BY s.user_id, s.exercise_id, s.session_id
        ), seq AS (
         SELECT d.user_id,
            d.exercise_id,
            d.session_id,
            d.performed_at,
            d.local_date,
            sum(d.working_sets) OVER (w ROWS BETWEEN CURRENT ROW AND UNBOUNDED FOLLOWING)::integer AS working_sets_done,
            (count(*) OVER wall - row_number() OVER w)::integer AS sessions_after_baseline,
            last_value(d.session_id) OVER wall AS latest_session_id,
            last_value(d.performed_at) OVER wall AS latest_performed_at,
            last_value(d.local_date) OVER wall AS latest_local_date
           FROM ( SELECT ls.user_id,
                    ls.exercise_id,
                    ls.session_id,
                    ls.performed_at,
                    ls.working_sets,
                    (ls.performed_at AT TIME ZONE app_tz(ls.user_id))::date AS local_date
                   FROM lift_sessions ls) d
          WINDOW w AS (PARTITION BY d.user_id, d.exercise_id ORDER BY d.performed_at, d.session_id), wall AS (w ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
        ), e1rm_rolled AS (
         SELECT e.user_id,
            e.exercise_id,
            e.session_id,
            e.performed_at,
            max(e.best_e1rm_kg) OVER w AS best3_kg,
            count(*) OVER w AS best3_n
           FROM ( SELECT v_e1rm.user_id,
                    v_e1rm.exercise_id,
                    v_e1rm.session_id,
                    min(v_e1rm.performed_at) AS performed_at,
                    max(v_e1rm.e1rm_kg) AS best_e1rm_kg
                   FROM v_e1rm
                  GROUP BY v_e1rm.user_id, v_e1rm.exercise_id, v_e1rm.session_id) e
          WINDOW w AS (PARTITION BY e.user_id, e.exercise_id ORDER BY e.performed_at, e.session_id ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
        ), s1 AS (
         SELECT m.user_id,
            m.exercise_id,
            m.session_id,
            m.performed_at,
            m.local_date,
            m.working_sets_done,
            m.sessions_after_baseline,
            m.latest_session_id,
            m.latest_performed_at,
            m.latest_local_date,
            m.e_kg,
            m.e_n,
            m.kind,
            m.grp,
            max(m.e_kg) OVER g AS best3_baseline_kg,
            max(m.e_n) OVER g AS best3_baseline_n,
            first_value(m.e_kg) OVER newest AS best3_latest_kg,
            first_value(m.e_n) OVER newest AS best3_latest_n
           FROM ( SELECT x.user_id,
                    x.exercise_id,
                    x.session_id,
                    x.performed_at,
                    x.local_date,
                    x.working_sets_done,
                    x.sessions_after_baseline,
                    x.latest_session_id,
                    x.latest_performed_at,
                    x.latest_local_date,
                    x.e_kg,
                    x.e_n,
                    x.kind,
                    count(*) FILTER (WHERE x.kind = 0) OVER (PARTITION BY x.user_id, x.exercise_id ORDER BY x.performed_at, x.session_id, x.kind ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS grp
                   FROM ( SELECT seq.user_id,
                            seq.exercise_id,
                            seq.session_id,
                            seq.performed_at,
                            seq.local_date,
                            seq.working_sets_done,
                            seq.sessions_after_baseline,
                            seq.latest_session_id,
                            seq.latest_performed_at,
                            seq.latest_local_date,
                            NULL::numeric AS e_kg,
                            NULL::bigint AS e_n,
                            1 AS kind
                           FROM seq
                        UNION ALL
                         SELECT e1rm_rolled.user_id,
                            e1rm_rolled.exercise_id,
                            e1rm_rolled.session_id,
                            e1rm_rolled.performed_at,
                            NULL::date,
                            NULL::integer,
                            NULL::integer,
                            NULL::uuid,
                            NULL::timestamp with time zone,
                            NULL::date,
                            e1rm_rolled.best3_kg,
                            e1rm_rolled.best3_n,
                            0
                           FROM e1rm_rolled) x) m
          WINDOW g AS (PARTITION BY m.user_id, m.exercise_id, m.grp), newest AS (PARTITION BY m.user_id, m.exercise_id ORDER BY m.kind, m.performed_at DESC, m.session_id DESC)
        ), done_events AS (
         SELECT g_1.user_id,
            g_1.exercise_id,
            g_1.session_id,
            g_1.sess_at,
            g_1.scheduled_date,
            g_1.sets,
            g_1.scheduled_date < (g_1.sess_at AT TIME ZONE app_tz(g_1.user_id))::date AS late
           FROM ( SELECT v.user_id,
                    v.exercise_id,
                    v.session_id,
                    w.scheduled_date,
                    min(v.sess_at) AS sess_at,
                    count(*)::integer AS sets
                   FROM ( SELECT s.user_id,
                            s.exercise_id,
                            s.session_id,
                            s.prescription_id,
                            min(s.performed_at) OVER (PARTITION BY s.user_id, s.exercise_id, s.session_id) AS sess_at
                           FROM v_live_sets s
                          WHERE s.set_type = 'working'::set_type AND s.reps > 0) v
                     JOIN prescriptions p ON p.id = v.prescription_id
                     JOIN v_plan_workouts w ON w.id = p.planned_workout_id
                  WHERE p.set_type = 'working'::set_type AND p.tracking = 'reps'::tracking_mode
                    AND (EXISTS ( SELECT 1 FROM programs pr WHERE pr.id = w.program_id AND pr.confirmed_at IS NOT NULL)) -- #273
                  GROUP BY v.user_id, v.exercise_id, v.session_id, w.scheduled_date) g_1
          WHERE g_1.scheduled_date <= (now() AT TIME ZONE app_tz(g_1.user_id))::date
        ), planned_events AS (
         SELECT g_1.user_id,
            g_1.exercise_id,
            g_1.scheduled_date,
            g_1.sets
           FROM ( SELECT w.user_id,
                    p.exercise_id,
                    w.scheduled_date,
                    sum(p.sets) AS sets
                   FROM prescriptions p
                     JOIN v_plan_workouts w ON w.id = p.planned_workout_id
                  WHERE p.set_type = 'working'::set_type AND p.tracking = 'reps'::tracking_mode
                    AND (EXISTS ( SELECT 1 FROM programs pr WHERE pr.id = w.program_id AND pr.confirmed_at IS NOT NULL)) -- #273
                  GROUP BY w.user_id, p.exercise_id, w.scheduled_date) g_1
          WHERE g_1.scheduled_date <= (now() AT TIME ZONE app_tz(g_1.user_id))::date
        ), s2 AS (
         SELECT y.user_id,
            y.exercise_id,
            y.session_id,
            y.performed_at,
            y.d,
            y.working_sets_done,
            y.sessions_after_baseline,
            y.latest_session_id,
            y.latest_performed_at,
            y.latest_local_date,
            y.best3_baseline_kg,
            y.best3_baseline_n,
            y.best3_latest_kg,
            y.best3_latest_n,
            y.done,
            y.late,
            y.planned,
            y.kind,
            y.done_after,
            y.late_after,
            y.late_total,
            y.late_before_date,
            y.planned_after
           FROM ( SELECT x.user_id,
                    x.exercise_id,
                    x.session_id,
                    x.performed_at,
                    x.d,
                    x.working_sets_done,
                    x.sessions_after_baseline,
                    x.latest_session_id,
                    x.latest_performed_at,
                    x.latest_local_date,
                    x.best3_baseline_kg,
                    x.best3_baseline_n,
                    x.best3_latest_kg,
                    x.best3_latest_n,
                    x.done,
                    x.late,
                    x.planned,
                    x.kind,
                    sum(x.done) OVER by_time_desc AS done_after,
                    sum(x.late) OVER by_time_desc AS late_after,
                    sum(x.late) OVER lift AS late_total,
                    sum(x.late) OVER by_date_asc AS late_before_date,
                    sum(x.planned) OVER by_date_desc AS planned_after
                   FROM ( SELECT s1.user_id,
                            s1.exercise_id,
                            s1.session_id,
                            s1.performed_at,
                            s1.local_date AS d,
                            s1.working_sets_done,
                            s1.sessions_after_baseline,
                            s1.latest_session_id,
                            s1.latest_performed_at,
                            s1.latest_local_date,
                            s1.best3_baseline_kg,
                            s1.best3_baseline_n,
                            s1.best3_latest_kg,
                            s1.best3_latest_n,
                            0 AS done,
                            0 AS late,
                            0::numeric AS planned,
                            1 AS kind
                           FROM s1
                          WHERE s1.kind = 1
                        UNION ALL
                         SELECT done_events.user_id,
                            done_events.exercise_id,
                            done_events.session_id,
                            done_events.sess_at,
                            done_events.scheduled_date,
                            NULL::integer,
                            NULL::integer,
                            NULL::uuid,
                            NULL::timestamp with time zone,
                            NULL::date,
                            NULL::numeric,
                            NULL::bigint,
                            NULL::numeric,
                            NULL::bigint,
                            done_events.sets,
                                CASE
                                    WHEN done_events.late THEN done_events.sets
                                    ELSE 0
                                END AS "case",
                            0,
                            0
                           FROM done_events
                        UNION ALL
                         SELECT planned_events.user_id,
                            planned_events.exercise_id,
                            NULL::uuid,
                            NULL::timestamp with time zone,
                            planned_events.scheduled_date,
                            NULL::integer,
                            NULL::integer,
                            NULL::uuid,
                            NULL::timestamp with time zone,
                            NULL::date,
                            NULL::numeric,
                            NULL::bigint,
                            NULL::numeric,
                            NULL::bigint,
                            0,
                            0,
                            planned_events.sets,
                            0
                           FROM planned_events) x
                  WINDOW lift AS (PARTITION BY x.user_id, x.exercise_id), by_time_desc AS (lift ORDER BY x.performed_at DESC, x.session_id DESC, x.kind ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), by_date_asc AS (lift ORDER BY x.d, x.kind DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), by_date_desc AS (lift ORDER BY x.d DESC, x.kind ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) y
          WHERE y.kind = 1
        ), at_load_reps AS NOT MATERIALIZED (
         SELECT g_1.user_id,
            g_1.exercise_id,
            g_1.session_id,
            g_1.load_kg,
            g_1.reps,
            g_1.performed_at,
            g_1.rpe,
            min(g_1.performed_at) OVER (PARTITION BY g_1.user_id, g_1.exercise_id, g_1.session_id) AS sess_at
           FROM ( SELECT v_live_sets.user_id,
                    v_live_sets.exercise_id,
                    v_live_sets.session_id,
                    v_live_sets.load_kg,
                    v_live_sets.reps,
                    min(v_live_sets.performed_at) AS performed_at,
                    max(v_live_sets.rpe) AS rpe
                   FROM v_live_sets
                  WHERE v_live_sets.set_type = 'working'::set_type AND v_live_sets.reps > 0
                  GROUP BY v_live_sets.user_id, v_live_sets.exercise_id, v_live_sets.session_id, v_live_sets.load_kg, v_live_sets.reps) g_1
        ), rep_prs AS (
         SELECT a.user_id,
            a.exercise_id,
            a.session_id,
            count(*)::integer AS n,
            jsonb_agg(jsonb_build_object('load_kg', a.load_kg, 'baseline_reps', a.max_reps, 'best_reps_after', a.best_after) ORDER BY a.load_kg DESC) AS evidence
           FROM ( SELECT al.user_id,
                    al.exercise_id,
                    al.session_id,
                    al.sess_at,
                    al.load_kg,
                    al.max_reps,
                    max(al.max_reps) OVER (PARTITION BY al.user_id, al.exercise_id, al.load_kg ORDER BY al.sess_at, al.session_id ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING) AS best_after
                   FROM ( SELECT at_load_reps.user_id,
                            at_load_reps.exercise_id,
                            at_load_reps.session_id,
                            at_load_reps.sess_at,
                            at_load_reps.load_kg,
                            max(at_load_reps.reps) AS max_reps
                           FROM at_load_reps
                          GROUP BY at_load_reps.user_id, at_load_reps.exercise_id, at_load_reps.session_id, at_load_reps.sess_at, at_load_reps.load_kg) al) a
          WHERE a.best_after > a.max_reps
          GROUP BY a.user_id, a.exercise_id, a.session_id
        ), rpe_cmp AS (
         SELECT r.user_id,
            r.exercise_id,
            r.session_id,
            count(*)::integer AS n,
            bool_or((r.rpe - r.later_rpe) >= 1::numeric) AS any_drop,
            jsonb_agg(jsonb_build_object('load_kg', r.load_kg, 'reps', r.reps, 'baseline_rpe', r.rpe, 'later_rpe', r.later_rpe, 'later_session_id', r.later_session_id) ORDER BY r.load_kg DESC, r.reps) AS evidence
           FROM ( SELECT x.user_id,
                    x.exercise_id,
                    x.session_id,
                    x.load_kg,
                    x.reps,
                    x.performed_at,
                    x.rpe,
                    x.sess_at,
                    last_value(x.rpe) OVER w AS later_rpe,
                    last_value(x.session_id) OVER w AS later_session_id
                   FROM at_load_reps x
                  WHERE x.rpe IS NOT NULL
                  WINDOW w AS (PARTITION BY x.user_id, x.exercise_id, x.load_kg, x.reps ORDER BY x.sess_at, x.session_id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)) r
          WHERE r.later_session_id <> r.session_id
          GROUP BY r.user_id, r.exercise_id, r.session_id
        )
 SELECT user_id,
    exercise_id,
    session_id AS baseline_session_id,
    baseline_performed_at,
    baseline_date,
    latest_session_id,
    latest_performed_at,
    latest_date,
    sessions_after_baseline,
    eb_kg AS e1rm_best3_baseline_kg,
    eb_n::integer AS e1rm_best3_baseline_n,
    el_kg AS e1rm_best3_latest_kg,
    el_n::integer AS e1rm_best3_latest_n,
        CASE
            WHEN eb_kg > 0::numeric AND el_kg IS NOT NULL THEN round((el_kg - eb_kg) / eb_kg * 100::numeric, 1)
            ELSE NULL::numeric
        END AS e1rm_change_pct,
    COALESCE(rp_n, 0) > 0 AS rep_pr_at_load,
    COALESCE(rp_evidence, '[]'::jsonb) AS rep_pr_evidence,
    COALESCE(rr_n, 0) AS rpe_comparable_n,
        CASE
            WHEN COALESCE(rr_n, 0) = 0 THEN NULL::boolean
            ELSE rr_any_drop
        END AS rpe_drop_at_load,
    COALESCE(rr_evidence, '[]'::jsonb) AS rpe_evidence,
    working_sets_done,
    COALESCE(done_vs_plan, 0) AS working_sets_done_vs_plan,
    COALESCE(planned, 0) AS planned_working_sets
   FROM ( SELECT u.user_id,
            u.exercise_id,
            u.session_id,
            max(u.performed_at) AS baseline_performed_at,
            max(u.local_date) AS baseline_date,
            (array_agg(u.latest_session_id) FILTER (WHERE u.src = 1))[1] AS latest_session_id,
            max(u.latest_performed_at) AS latest_performed_at,
            max(u.latest_local_date) AS latest_date,
            max(u.sessions_after_baseline) AS sessions_after_baseline,
            max(u.working_sets_done) AS working_sets_done,
            max(u.eb_kg) AS eb_kg,
            max(u.eb_n) AS eb_n,
            max(u.el_kg) AS el_kg,
            max(u.el_n) AS el_n,
            max(u.done_vs_plan) AS done_vs_plan,
            max(u.planned) AS planned,
            max(u.n) FILTER (WHERE u.src = 2) AS rp_n,
            (array_agg(u.evidence) FILTER (WHERE u.src = 2))[1] AS rp_evidence,
            max(u.n) FILTER (WHERE u.src = 3) AS rr_n,
            bool_or(u.any_drop) AS rr_any_drop,
            (array_agg(u.evidence) FILTER (WHERE u.src = 3))[1] AS rr_evidence
           FROM ( SELECT s2.user_id,
                    s2.exercise_id,
                    s2.session_id,
                    1 AS src,
                    s2.performed_at,
                    s2.d AS local_date,
                    s2.latest_session_id,
                    s2.latest_performed_at,
                    s2.latest_local_date,
                    s2.sessions_after_baseline,
                    s2.working_sets_done,
                    s2.best3_baseline_kg AS eb_kg,
                    s2.best3_baseline_n AS eb_n,
                    s2.best3_latest_kg AS el_kg,
                    s2.best3_latest_n AS el_n,
                    (s2.done_after - s2.late_before_date + s2.late_total - s2.late_after)::integer AS done_vs_plan,
                    s2.planned_after::integer AS planned,
                    NULL::integer AS n,
                    NULL::boolean AS any_drop,
                    NULL::jsonb AS evidence
                   FROM s2
                UNION ALL
                 SELECT rep_prs.user_id,
                    rep_prs.exercise_id,
                    rep_prs.session_id,
                    2,
                    NULL::timestamp with time zone,
                    NULL::date,
                    NULL::uuid,
                    NULL::timestamp with time zone,
                    NULL::date,
                    NULL::integer,
                    NULL::integer,
                    NULL::numeric,
                    NULL::bigint,
                    NULL::numeric,
                    NULL::bigint,
                    NULL::integer,
                    NULL::integer,
                    rep_prs.n,
                    NULL::boolean,
                    rep_prs.evidence
                   FROM rep_prs
                UNION ALL
                 SELECT rpe_cmp.user_id,
                    rpe_cmp.exercise_id,
                    rpe_cmp.session_id,
                    3,
                    NULL::timestamp with time zone,
                    NULL::date,
                    NULL::uuid,
                    NULL::timestamp with time zone,
                    NULL::date,
                    NULL::integer,
                    NULL::integer,
                    NULL::numeric,
                    NULL::bigint,
                    NULL::numeric,
                    NULL::bigint,
                    NULL::integer,
                    NULL::integer,
                    rpe_cmp.n,
                    rpe_cmp.any_drop,
                    rpe_cmp.evidence
                   FROM rpe_cmp) u
          GROUP BY u.user_id, u.exercise_id, u.session_id) g;

create or replace view public.v_primary_lifts with (security_invoker = true) as
WITH stream AS (
         SELECT p_1.user_id,
            p_1.exercise_id,
            true AS role_primary,
            false AS pinned,
            NULL::uuid AS session_id,
            false AS low_rep,
            false AS e1rm
           FROM v_resolved_prescriptions p_1
             JOIN planned_workouts w ON w.id = p_1.planned_workout_id
          WHERE p_1.role = 'primary'::text
            AND (EXISTS ( SELECT 1 FROM programs pr WHERE pr.id = w.program_id AND pr.confirmed_at IS NOT NULL)) -- #273
            AND w.scheduled_date >= (CURRENT_DATE - 57) AND w.scheduled_date <= (CURRENT_DATE + 1) AND w.scheduled_date <= (now() AT TIME ZONE app_tz(p_1.user_id))::date AND w.scheduled_date > ((now() AT TIME ZONE app_tz(p_1.user_id))::date - 56)
        UNION ALL
         SELECT g.user_id,
            g.exercise_id,
            false,
            true,
            NULL::uuid AS uuid,
            false,
            false
           FROM goals g
        UNION ALL
         SELECT s.user_id,
            s.exercise_id,
            false,
            false,
            s.session_id,
            s.reps >= 1 AND s.reps <= 8,
            s.reps >= 1 AND s.reps <= 8 AND s.load_kg > 0::numeric
           FROM v_live_sets s
          WHERE s.set_type = 'working'::set_type AND (s.reps > 0 OR s.duration_seconds IS NOT NULL) AND s.performed_at > (now() - '56 days'::interval)
        ), per_lift AS (
         SELECT st.user_id,
            st.exercise_id,
            bool_or(st.role_primary) AS role_primary,
            bool_or(st.pinned) AS pinned,
            count(DISTINCT st.session_id)::integer AS exposures,
            count(DISTINCT st.session_id) FILTER (WHERE st.low_rep)::integer AS low_rep_exposures,
            count(*) FILTER (WHERE st.e1rm)::integer AS e1rm_sets
           FROM stream st
          GROUP BY st.user_id, st.exercise_id
        ), visible AS (
         SELECT l.user_id,
            l.exercise_id,
            l.role_primary,
            l.pinned,
            l.exposures,
            l.low_rep_exposures,
            l.e1rm_sets,
            e.name AS exercise_name,
            exercise_pattern(e.name, e.primary_muscles, e.category) AS pattern,
            bool_or(l.role_primary) OVER (PARTITION BY l.user_id) AS user_has_role
           FROM per_lift l
             JOIN exercises e ON e.id = l.exercise_id
          WHERE e.source <> 'custom'::text OR (EXISTS ( SELECT 1
                   FROM exercise_owners o
                  WHERE o.exercise_id = e.id AND o.user_id = l.user_id))
        ), ranked AS (
         SELECT v.user_id,
            v.exercise_id,
            v.role_primary,
            v.pinned,
            v.exposures,
            v.low_rep_exposures,
            v.e1rm_sets,
            v.exercise_name,
            v.pattern,
            v.user_has_role,
                CASE
                    WHEN v.user_has_role THEN v.role_primary
                    ELSE v.low_rep_exposures > 0
                END AS candidate,
                CASE
                    WHEN v.user_has_role THEN v.exposures
                    ELSE v.low_rep_exposures
                END AS rank_exposures,
                CASE
                    WHEN v.user_has_role THEN v.low_rep_exposures
                    ELSE v.exposures
                END AS rank_tiebreak
           FROM visible v
        ), per_pattern AS (
         SELECT r.user_id,
            r.exercise_id,
            r.role_primary,
            r.pinned,
            r.exposures,
            r.low_rep_exposures,
            r.e1rm_sets,
            r.exercise_name,
            r.pattern,
            r.user_has_role,
            r.candidate,
            r.rank_exposures,
            r.rank_tiebreak,
            row_number() OVER (PARTITION BY r.user_id, r.pattern, r.candidate ORDER BY r.rank_exposures DESC, r.rank_tiebreak DESC, r.exercise_id) AS pattern_rank
           FROM ranked r
        ), eligible AS (
         SELECT p_1.user_id,
            p_1.exercise_id,
            p_1.role_primary,
            p_1.pinned,
            p_1.exposures,
            p_1.low_rep_exposures,
            p_1.e1rm_sets,
            p_1.exercise_name,
            p_1.pattern,
            p_1.user_has_role,
            p_1.candidate,
            p_1.rank_exposures,
            p_1.rank_tiebreak,
            p_1.pattern_rank,
            p_1.candidate AND p_1.pattern_rank = 1 AND (p_1.pattern = ANY (ARRAY['squat'::text, 'hinge'::text, 'single_leg'::text, 'calf'::text, 'push'::text, 'pull'::text])) AS takes_slot
           FROM per_pattern p_1
        ), slotted AS (
         SELECT e.user_id,
            e.exercise_id,
            e.role_primary,
            e.pinned,
            e.exposures,
            e.low_rep_exposures,
            e.e1rm_sets,
            e.exercise_name,
            e.pattern,
            e.user_has_role,
            e.candidate,
            e.rank_exposures,
            e.rank_tiebreak,
            e.pattern_rank,
            e.takes_slot,
                CASE
                    WHEN e.takes_slot THEN row_number() OVER (PARTITION BY e.user_id, e.takes_slot ORDER BY (
                    CASE e.pattern
                        WHEN 'squat'::text THEN 1
                        WHEN 'hinge'::text THEN 2
                        WHEN 'single_leg'::text THEN 3
                        WHEN 'calf'::text THEN 4
                        ELSE 5
                    END), e.rank_exposures DESC, e.rank_tiebreak DESC, e.pattern)
                    ELSE NULL::bigint
                END AS slot_order
           FROM eligible e
        ), panel AS (
         SELECT s.user_id,
            s.exercise_id,
            s.exercise_name,
            s.pattern,
                CASE
                    WHEN s.slot_order <= 4 THEN s.slot_order::integer
                    ELSE NULL::integer
                END AS slot,
                CASE
                    WHEN s.slot_order <= 4 THEN
                    CASE
                        WHEN s.user_has_role THEN 'role'::text
                        ELSE 'most_trained'::text
                    END
                    ELSE 'pinned'::text
                END AS source,
            s.pinned,
            s.exposures,
            s.low_rep_exposures,
            s.e1rm_sets
           FROM slotted s
          WHERE s.slot_order <= 4 OR s.pinned
        )
 SELECT p.user_id,
    p.exercise_id,
    p.exercise_name,
    p.pattern,
    p.slot,
    p.source,
    p.pinned,
    p.exposures,
    p.low_rep_exposures,
    p.e1rm_sets,
    c.chart,
    fx.kind AS fixed_kind,
    fx.load_kg AS fixed_load_kg
   FROM panel p
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN p.e1rm_sets > 0 THEN 'e1rm'::text
                    WHEN p.exposures > 0 THEN 'fixed_load'::text
                    WHEN (EXISTS ( SELECT 1
                       FROM v_e1rm v
                      WHERE v.user_id = p.user_id AND v.exercise_id = p.exercise_id)) THEN 'e1rm'::text
                    WHEN (EXISTS ( SELECT 1
                       FROM v_live_sets s
                      WHERE s.user_id = p.user_id AND s.exercise_id = p.exercise_id AND s.set_type = 'working'::set_type AND (s.reps > 0 OR s.duration_seconds IS NOT NULL))) THEN 'fixed_load'::text
                    ELSE 'no_data'::text
                END AS chart) c
     LEFT JOIN LATERAL ( SELECT b.kind,
            b.load_kg
           FROM v_strength_benchmark_points b
          WHERE c.chart = 'fixed_load'::text AND b.user_id = p.user_id AND b.exercise_id = p.exercise_id
          GROUP BY b.kind, b.load_kg
          ORDER BY (count(*) FILTER (WHERE b.performed_at > (now() - '56 days'::interval))) DESC, (count(*)) DESC, (max(b.performed_at)) DESC, b.kind, b.load_kg
         LIMIT 1) fx ON true;

CREATE OR REPLACE FUNCTION public.evaluate_gate(p_user uuid, p_gate jsonb, p_modality text, p_started_on date, p_on date, p_phase_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_name text := p_gate ->> 'gate';
  v_n numeric;
  v_m numeric;
  v_a numeric;
  v_b numeric;
  v_from date;
  v_event record;
  v_ex text := p_gate ->> 'exercise_id';
  v_ratio numeric;
  v_floor numeric;
  v_max_reps int;
  v_win int;
  v_load numeric;
  v_reps int;
  v_before numeric[];
  v_in_asc numeric[];
  v_in_desc numeric[];
begin
  perform public.guardrail_assert_caller(p_user);
  case v_name
  when 'sessions_done' then
    v_m := (p_gate ->> 'count')::numeric;
    v_from := greatest(p_started_on, p_on - coalesce((p_gate ->> 'window_weeks')::int, 3) * 7 + 1);
    v_n := 0;
    if p_modality in ('strength', 'both') then
      v_n := v_n + (select count(*) from sessions s
                     where s.user_id = p_user and s.discarded_at is null and s.ended_at is not null
                       and (s.started_at at time zone app_tz(p_user))::date between v_from and p_on);
    end if;
    if p_modality in ('running', 'both') then
      v_n := v_n + (select count(*) from public.guardrail_runs(p_user, v_from, p_on));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('%s of %s sessions', v_n, v_m), 'done', v_n, 'of', v_m, 'since', v_from);

  when 'stage_completed' then
    if exists (select 1 from pain_checks p
                where p.user_id = p_user and p.nrs_0_10 > 3
                  and (p.captured_at at time zone app_tz(p_user))::date between p_started_on and p_on) then
      return jsonb_build_object('gate', v_name, 'status', 'blocked', 'shown', 'pain reported during the stage');
    end if;
    -- Nothing links a planned stage to the runs that did it, so no data can
    -- ever pass this gate. 'waiting' here would refuse every advance out of a
    -- c25k_stage phase for ever; not_evaluable is never a failure, and the
    -- athlete's confirmation of the advance is the stage confirmation.
    return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
      'shown', 'athlete confirms in app');

  when 'long_run_reached' then
    v_win := public.guardrail_param(p_user, 'spike_cap', 'window_days', p_phase_id)::int;
    v_ratio := public.guardrail_param(p_user, case when p_gate ? 'distance_km' then 'spike_cap' else 'spike_cap.duration' end, 'ratio', p_phase_id);
    v_floor := public.guardrail_param(p_user, 'spike_cap.floor', case when p_gate ? 'distance_km' then 'km' else 'min' end, p_phase_id);
    v_m := coalesce((p_gate ->> 'distance_km')::numeric, (p_gate ->> 'duration_min')::numeric);
    select max(case when p_gate ? 'distance_km' then r.km else r.minutes end)
             filter (where (case when p_gate ? 'distance_km' then r.km else r.minutes end)
                           <= public.gr_spike_cap_allowed(base.top, v_ratio, v_floor)),
           max(case when p_gate ? 'distance_km' then r.km else r.minutes end)
      into v_n, v_a
      from public.guardrail_runs(p_user, p_started_on, p_on) r
      cross join lateral (
        select max(case when p_gate ? 'distance_km' then b.km else b.minutes end) as top
          from public.guardrail_runs(p_user, r.run_on - v_win, r.run_on - 1) b) base;
    if coalesce(v_n, 0) >= v_m then
      return jsonb_build_object('gate', v_name, 'status', 'pass',
        'shown', format('longest %s %s of %s, within the spike cap', v_n, case when p_gate ? 'distance_km' then 'km' else 'min' end, v_m));
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'not_met',
      'shown', case when coalesce(v_a, 0) >= v_m
                    then format('reached %s only by a run over the spike cap; longest within it %s', v_m, coalesce(v_n, 0))
                    else format('longest %s of %s %s', coalesce(v_a, 0), v_m, case when p_gate ? 'distance_km' then 'km' else 'min' end) end);

  when 'no_reported_pain' then
    v_m := coalesce((p_gate ->> 'max_pain')::numeric, 3);
    v_from := p_on - coalesce((p_gate ->> 'days')::int, 14) + 1;
    select max(p.nrs_0_10) into v_n from pain_checks p
     where p.user_id = p_user and (p.captured_at at time zone app_tz(p_user))::date between v_from and p_on;
    if coalesce(v_n, 0) > v_m
       or exists (select 1 from pain_checks nm
                   where nm.user_id = p_user and nm.phase = 'next_morning'
                     and (nm.captured_at at time zone app_tz(p_user))::date between v_from and p_on
                     and nm.nrs_0_10 > (select max(p.nrs_0_10) from pain_checks p
                                         where p.user_id = p_user and p.phase <> 'next_morning'
                                           and p.episode_id is not distinct from nm.episode_id
                                           and p.captured_at between nm.captured_at - interval '36 hours' and nm.captured_at))
       or (public.guardrail_safety(p_user, p_on) ->> 'refer')::boolean then
      return jsonb_build_object('gate', v_name, 'status', 'blocked',
        'shown', format('pain above %s/10, worse next-morning pain, or an open red flag in the last %s days',
                        v_m, p_on - v_from + 1));
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass',
      'shown', case when v_n is null then 'no pain reported (not reported counts as not blocking)'
                    else format('highest reported %s/10', v_n) end);

  when 'retest_not_regressed' then
    -- No benchmark efforts are linked to a phase, so this can never pass on
    -- data; not_evaluable rather than a gate that blocks every advance.
    return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
      'shown', 'athlete confirms in app');

  when 'e1rm_gain' then
    v_max_reps := coalesce((p_gate ->> 'max_reps')::int, 8);
    v_m := coalesce((p_gate ->> 'min_gain_pct')::numeric, 5);
    -- Best e1RM per session, from this athlete's own sets of the exercise.
    -- Block start: the best of the last 3 sessions before the phase began; with
    -- no history before it, the best of the first 3 in the phase once there
    -- are 6 (so start and now are different sessions). Now: the best of the
    -- latest 3 in the phase.
    select array_agg(ps.best order by ps.at desc) filter (where not ps.in_phase),
           array_agg(ps.best order by ps.at asc) filter (where ps.in_phase),
           array_agg(ps.best order by ps.at desc) filter (where ps.in_phase)
      into v_before, v_in_asc, v_in_desc
      from (
        select min(s.performed_at) as at, max(s.e1rm_kg) as best,
               (min(s.performed_at) at time zone app_tz(p_user))::date >= p_started_on as in_phase
          from v_e1rm s
         where s.user_id = p_user and s.exercise_id = v_ex
           and s.reps <= v_max_reps
           and (s.performed_at at time zone app_tz(p_user))::date <= p_on
         group by s.session_id) ps;
    v_a := (select max(x) from unnest(v_before[1:3]) x);
    if v_a is null and coalesce(cardinality(v_in_asc), 0) >= 6 then
      v_a := (select max(x) from unnest(v_in_asc[1:3]) x);
    end if;
    v_b := (select max(x) from unnest(v_in_desc[1:3]) x);
    if v_a is null or v_b is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting',
        'shown', 'not enough sessions of this lift to compare best-of-3 at block start and now');
    end if;
    v_n := round((v_b / v_a - 1) * 100, 1);
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('best-of-3 e1RM %s to %s kg (%s%%; needs %s%%)', v_a, v_b, v_n, v_m),
      'start_kg', v_a, 'now_kg', v_b, 'gain_pct', v_n);

  when 'rep_pr_at_load' then
    v_load := (p_gate ->> 'load_kg')::numeric;
    select max(s.reps) filter (where (s.performed_at at time zone app_tz(p_user))::date < p_started_on),
           max(s.reps) filter (where (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on)
      into v_a, v_b
      from v_live_sets s
     where s.user_id = p_user and s.exercise_id = v_ex and abs(s.load_kg - v_load) <= 0.05 and s.reps is not null;
    if v_a is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', format('no set at %s kg before the block to beat', v_load));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when coalesce(v_b, 0) > v_a then 'pass' else 'not_met' end,
      'shown', format('%s reps at %s kg now; %s at block start', coalesce(v_b, 0), v_load, v_a));

  when 'rpe_drop_at_load' then
    v_load := (p_gate ->> 'load_kg')::numeric;
    v_reps := (p_gate ->> 'reps')::int;
    v_m := coalesce((p_gate ->> 'min_drop')::numeric, 1);
    select (array_agg(s.rpe order by s.performed_at desc) filter (where (s.performed_at at time zone app_tz(p_user))::date < p_started_on))[1],
           (array_agg(s.rpe order by s.performed_at desc) filter (where (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on))[1]
      into v_a, v_b
      from v_live_sets s
     where s.user_id = p_user and s.exercise_id = v_ex and abs(s.load_kg - v_load) <= 0.05
       and s.reps = v_reps and s.rpe is not null;
    if v_a is null or v_b is null then
      return jsonb_build_object('gate', v_name, 'status', 'not_evaluable',
        'shown', 'RPE missing at this load and reps: not evaluable, never failed');
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_a - v_b >= v_m then 'pass' else 'not_met' end,
      'shown', format('RPE %s at block start, %s now, at %s kg x %s (needs a drop of %s)', v_a, v_b, v_load, v_reps, v_m));

  when 'working_sets_done' then
    select count(*) into v_n from v_live_sets s
     where s.user_id = p_user and s.set_type = 'working'
       and (s.performed_at at time zone app_tz(p_user))::date between p_started_on and p_on;
    if p_gate ? 'min_sets' then
      v_m := (p_gate ->> 'min_sets')::numeric;
    else
      -- Prescribed working sets on this phase's dated days up to today, and
      -- what was logged on them.
      select coalesce(sum(rx.sets), 0) into v_m
        from prescriptions rx
        join planned_workouts w on w.id = rx.planned_workout_id and w.user_id = p_user
        join programs pr on pr.id = w.program_id and pr.user_id = p_user
       where rx.user_id = p_user and pr.phase_id = p_phase_id and pr.discarded_at is null and pr.confirmed_at is not null -- #273
         and w.discarded_at is null and coalesce(rx.set_type, 'working') = 'working'
         and w.scheduled_date between p_started_on and p_on;
      select count(*) into v_n
        from v_live_sets s
        join sessions se on se.id = s.session_id and se.user_id = p_user
        join planned_workouts w on w.id = se.planned_workout_id and w.user_id = p_user
        join programs pr on pr.id = w.program_id and pr.user_id = p_user
       where s.user_id = p_user and s.set_type = 'working' and pr.phase_id = p_phase_id and pr.confirmed_at is not null -- #273
         and w.scheduled_date between p_started_on and p_on;
      if v_m = 0 then
        return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', 'no prescribed working sets on this phase''s days yet');
      end if;
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_n >= v_m then 'pass' else 'not_met' end,
      'shown', format('%s of %s working sets', v_n, v_m), 'done', v_n, 'of', v_m);

  when 'key_session_done' then
    -- No event to look for: nothing can show it was done, so the gate waits.
    -- not_evaluable would let it pass without anything having happened.
    if not (p_gate ? 'event_id') then
      return jsonb_build_object('gate', v_name, 'status', 'waiting',
        'shown', format('"%s": no event is linked, so nothing can show it was done', p_gate ->> 'label'));
    end if;
    -- Owner-scoped: another athlete's event id finds nothing.
    select e.* into v_event from events e
     where e.id = (p_gate ->> 'event_id')::uuid and e.user_id = p_user and e.discarded_at is null;
    if v_event.id is null then
      return jsonb_build_object('gate', v_name, 'status', 'waiting', 'shown', 'no such event for this athlete');
    end if;
    -- #203: done as of p_on, so only a key session on or before it counts. A
    -- race linked or a test logged later does not pass for an earlier day.
    if v_event.event_on <= p_on and (
       (v_event.kind = 'race' and v_event.activity_id is not null)
       or (v_event.kind = 'strength_test' and exists (
             select 1 from v_live_sets s
              where s.user_id = p_user and s.exercise_id = v_event.exercise_id
                and (s.performed_at at time zone app_tz(p_user))::date = v_event.event_on))) then
      return jsonb_build_object('gate', v_name, 'status', 'pass', 'shown', format('%s done', v_event.name));
    end if;
    return jsonb_build_object('gate', v_name, 'status', case when v_event.event_on < p_on then 'not_met' else 'waiting' end,
      'shown', format('%s on %s not logged', v_event.name, v_event.event_on));

  when 'no_red_flags' then
    if (public.guardrail_safety(p_user, p_on) ->> 'refer')::boolean then
      return jsonb_build_object('gate', v_name, 'status', 'blocked', 'shown', 'an open red flag');
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass', 'shown', 'no open red flag (not reported counts as not blocking)');

  when 'time_in_phase' then
    v_n := p_on - p_started_on;
    if p_gate ? 'min_weeks' and v_n < (p_gate ->> 'min_weeks')::int * 7 then
      return jsonb_build_object('gate', v_name, 'status', 'not_met',
        'shown', format('%s of at least %s days in phase', v_n, (p_gate ->> 'min_weeks')::int * 7), 'days', v_n);
    end if;
    return jsonb_build_object('gate', v_name, 'status', 'pass',
      'shown', format('%s days in phase', v_n), 'days', v_n,
      'at_max', p_gate ? 'max_weeks' and v_n >= (p_gate ->> 'max_weeks')::int * 7);
  else
    raise exception 'unknown gate %', v_name using errcode = '22023';
  end case;
end
$function$;
