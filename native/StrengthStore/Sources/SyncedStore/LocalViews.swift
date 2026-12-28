// The server's views that a screen reads offline, asked of the synced rows
// (ST-167). Which ones: contract section 4 "Views" and the native spec section
// 6. Everything else a screen shows (load, guardrails, capacity, zones, every
// derived metric) stays an RPC, cached with its "as of".
//
// Each is written from the view's latest definition and held to it: the tests
// compare every column of every row with what the real view answered the same
// account (native/fixtures/local-views.json), and then break each rule below
// and require that comparison to fail.
//
// Where the text differs from the server's on purpose:
//  - No owner conditions. The file holds one account's rows; LocalStore refuses
//    a page with anybody else's.
//  - `:today` is the account's day (LocalReads.today), where SQL asks app_tz.
//  - Postgres prints every timestamp here in UTC and every date as YYYY-MM-DD,
//    so comparing their text compares the times.
//  - Hundredths are multiplied as integers. SQL rounds exact decimals half away
//    from zero; a Double does not always.

import Foundation

struct LocalView: Sendable {
    /// The server's name for it.
    let name: String
    /// One JSON object per row, with the server's column names. `/*and*/` is
    /// where a read narrows it.
    var sql: String

    func sql(and condition: String) -> String {
        sql.replacingOccurrences(of: "/*and*/", with: "AND " + condition)
    }

    static let all: [LocalView] = [
        liveSets, sessionSetCounts, bodyweight, planWorkouts, resolvedPrescriptions, liveActivities,
        phaseState, phaseTransitionProposals, disruptions, disruptionProposals, injuryProposals,
        adaptationProposals, activeAdaptations, activeGuardrailOverrides, cycleScreen,
        annotations, annotationProposals, raceDebriefs, raceDebriefProposals,
    ]

    // MARK: The training record

    /// Not voided, and none of a discarded session.
    private static let liveSetRows = """
          FROM synced_rows s JOIN synced_rows ss ON ss.tbl = 'sessions' AND ss.k = \(col("s.session_id"))
         WHERE s.tbl = 'sets' AND \(col("ss.discarded_at")) IS NULL
           AND NOT EXISTS (SELECT 1 FROM synced_rows v WHERE v.tbl = 'set_voids' AND v.k = s.k) /*and*/
        """

    static let liveSets = LocalView(name: "v_live_sets", sql: """
        SELECT json_object(\(keep("s", "id user_id session_id exercise_id prescription_id set_index set_type load_kg reps rest_seconds_actual performed_at created_at load_entry rpe duration_seconds entered_load entered_unit")))
        \(liveSetRows)
        """)

    /// `v_live_sets` again, as four plain columns: a list of every lift reads
    /// every set there is, and an object for each is most of the cost.
    static let liveSetRefs = """
        SELECT s.k id, \(col("s.exercise_id")) exercise_id, \(col("s.session_id")) session_id, \(col("s.performed_at")) performed_at
        \(liveSetRows)
        """

    /// A session without live sets has no row, as on the server.
    static let sessionSetCounts = LocalView(name: "v_session_set_counts", sql: """
        SELECT json_object(\(keep("s", "user_id session_id")), 'total_sets', count(*),
                 'working_sets', count(*) FILTER (WHERE \(col("s.set_type")) = 'working' AND \(col("s.reps")) > 0))
        \(liveSetRows)
         GROUP BY \(col("s.session_id"))
        """)

    static let bodyweight = LocalView(name: "v_bodyweight", sql: """
        SELECT reading FROM (
          SELECT json_object(\(keep("b", "user_id measured_at weight_kg")), 'source', 'log',
                             \(keep("b", "source_id=id origin source_device"))) reading
            FROM synced_rows b WHERE b.tbl = 'bodyweight_log'
          UNION ALL
          SELECT json_object(\(keep("s", "user_id")), 'measured_at', coalesce(\(col("s.ended_at")), \(col("s.started_at"))),
                             \(keep("s", "weight_kg=bodyweight_kg")), 'source', 'session', \(keep("s", "source_id=id")),
                             'origin', 'manual', 'source_device', NULL)
            FROM synced_rows s
           WHERE s.tbl = 'sessions' AND \(col("s.bodyweight_kg")) IS NOT NULL AND \(col("s.discarded_at")) IS NULL
        ) WHERE true /*and*/
        """)

    // MARK: The plan

    /// `+w.k`: a bare column brings its text affinity to the comparison, and
    /// SQLite then leaves the index on the other side alone.
    static let planWorkouts = LocalView(name: "v_plan_workouts", sql: """
        SELECT json_object(\(keep("w", "id user_id program_id day_index label notes scheduled_date plan_note skipped_at")), 'exercise_count',
                 (SELECT count(*) FROM synced_rows p WHERE p.tbl = 'prescriptions' AND \(col("p.planned_workout_id")) = +w.k))
          FROM synced_rows w JOIN synced_rows pr ON pr.tbl = 'programs' AND pr.k = \(col("w.program_id"))
         WHERE w.tbl = 'planned_workouts' AND NOT \(col("w.is_template"))
           AND \(col("pr.discarded_at")) IS NULL AND \(col("w.discarded_at")) IS NULL /*and*/
        """)

    /// A percentage of a max nobody set stays without a load. `h` is the load
    /// in hundredths of a kilogram.
    static let resolvedPrescriptions = LocalView(name: "v_resolved_prescriptions", sql: """
        SELECT json_object(\(keep("x", "id user_id planned_workout_id exercise_id")), 'exercise_name', name,
                 \(keep("x", "position sets reps_min reps_max rest_seconds notes load_kg load_pct_tm")), 'tm_kg', tm,
                 'resolved_load_kg', h / 100.0, 'plate_load_kg', (h + 125) / 250 * 2.5,
                 \(keep("x", "superset_group load_entry set_type section tracking entered_load entered_unit role target_rpe")))
          FROM (SELECT r, name, tm, coalesce(CAST(round(\(col("y.load_kg")) * 100) AS INTEGER),
                         (CAST(round(\(col("y.load_pct_tm")) * 100) AS INTEGER) * CAST(round(tm * 100) AS INTEGER) + 50000) / 100000 * 10) h
                  FROM (SELECT p.r, \(col("e.name")) name,
                               (SELECT \(col("t.value_kg")) FROM synced_rows t
                                 WHERE t.tbl = 'training_maxes' AND \(col("t.exercise_id")) = \(col("p.exercise_id"))
                                   AND \(col("t.effective_date")) <= :today
                                 ORDER BY \(col("t.effective_date")) DESC LIMIT 1) tm
                          FROM synced_rows p
                          JOIN synced_rows e ON e.tbl = 'exercises' AND e.k = \(col("p.exercise_id"))
                          JOIN synced_rows w ON w.tbl = 'planned_workouts' AND w.k = \(col("p.planned_workout_id"))
                          JOIN synced_rows pr ON pr.tbl = 'programs' AND pr.k = \(col("w.program_id"))
                         WHERE p.tbl = 'prescriptions' AND \(col("w.discarded_at")) IS NULL
                           AND \(col("pr.discarded_at")) IS NULL /*and*/) y) x
        """)

    // MARK: Endurance

    /// The activities that count. The pull also sends the hidden copies of one
    /// (each says which in `duplicate_of`), and a discarded one only if it is a
    /// hidden copy, so nothing else needs leaving out.
    static let liveActivities = LocalView(name: "v_live_activities", sql: """
        SELECT json_object(\(keep("a", "id user_id source external_id sport started_at elapsed_s moving_s distance_m ascent_m descent_m avg_hr max_hr avg_power_w avg_cadence perceived_rpe rpe_recorded_at name planned_workout_id discarded_at duplicate_of created_at sport_raw origin source_device power_source fit_file_id fidelity raw_file_path raw_sha256 details_written_at measurement_conflicts source_name")))
          FROM synced_rows a WHERE a.tbl = 'activities' AND \(col("a.duplicate_of")) IS NULL /*and*/
        """)

    /// What the athlete said about each run, wherever they said it: a note on a
    /// copy that was hidden later counts for the run that took its place. Two
    /// can be live when both copies had one; the last confirmed is the answer.
    static let annotations = LocalView(name: "v_activity_annotations", sql: """
        SELECT json_object(\(keep("n", "annotation_id=id")), 'activity_id', c.k, \(keep("n", "user_id")), \(keep("c", "started_at sport")),
                 \(keep("n", "carbs_g sodium_mg fluid_ml")), \(perHour("n", seconds: "coalesce(\(col("c.moving_s")), \(col("c.elapsed_s")))")),
                 \(keep("n", "gear_id")), 'gear_name', \(col("g.name")), \(keep("n", "hr_source note proposed_by confirmed_at gi_symptoms")))
          FROM (SELECT n.k note, c.k run, row_number() OVER (PARTITION BY c.k ORDER BY \(col("n.confirmed_at")) DESC) nth
                  FROM synced_rows n
                  JOIN synced_rows a ON a.tbl = 'activities' AND a.k = \(col("n.activity_id"))
                  JOIN synced_rows c ON c.tbl = 'activities' AND c.k = coalesce(\(col("a.duplicate_of")), a.k)
                 WHERE n.tbl = 'activity_annotations' AND \(col("n.confirmed_at")) IS NOT NULL AND \(col("n.superseded_at")) IS NULL
                   AND \(col("c.duplicate_of")) IS NULL /*and*/) x
          JOIN synced_rows n ON n.tbl = 'activity_annotations' AND n.k = x.note
          JOIN synced_rows c ON c.tbl = 'activities' AND c.k = x.run
          LEFT JOIN synced_rows g ON g.tbl = 'gear' AND g.k = \(col("n.gear_id"))
         WHERE nth = 1
        """)

    /// The activity itself is not here when it was discarded; it is then no
    /// copy of another, so it stands for itself, as on the server.
    static let annotationProposals = LocalView(name: "v_activity_annotation_proposals", sql: """
        SELECT json_object(\(keep("n", "annotation_id=id user_id activity_id")),
                 'canonical_activity_id', coalesce(\(col("a.duplicate_of")), \(col("n.activity_id"))),
                 \(keep("n", "carbs_g sodium_mg fluid_ml gear_id hr_source note proposed_by proposed_at=created_at gi_symptoms")))
          FROM synced_rows n LEFT JOIN synced_rows a ON a.tbl = 'activities' AND a.k = \(col("n.activity_id"))
         WHERE n.tbl = 'activity_annotations' AND \(pending("n"))
        """)

    /// The race's activity is the run that counts, or null: none was linked,
    /// or it was discarded.
    static let raceDebriefs = LocalView(name: "v_race_debriefs", sql: """
        SELECT json_object(\(keep("d", "debrief_id=id user_id event_id")), \(keep("e", "event_name=name event_on priority distance_km ascent_m descent_m terrain")),
                 'activity_id', c.k, \(keep("d", "outcome finish_s place_overall place_category category stopped_at_km splits conditions temperature_c carbs_g sodium_mg fluid_ml")),
                 \(perHour("d", seconds: col("d.finish_s"))), \(keep("d", "fuelling_notes problems lessons proposed_by confirmed_at")))
          FROM synced_rows d JOIN synced_rows e ON e.tbl = 'events' AND e.k = \(col("d.event_id"))
          LEFT JOIN synced_rows a ON a.tbl = 'activities' AND a.k = \(col("e.activity_id"))
          LEFT JOIN synced_rows c ON c.tbl = 'activities' AND c.k = coalesce(\(col("a.duplicate_of")), a.k) AND \(col("c.duplicate_of")) IS NULL
         WHERE d.tbl = 'race_debriefs' AND \(col("d.confirmed_at")) IS NOT NULL AND \(col("d.superseded_at")) IS NULL
           AND \(col("e.kind")) = 'race' AND \(col("e.discarded_at")) IS NULL AND \(col("e.event_on")) <= :today
        """)

    static let raceDebriefProposals = LocalView(name: "v_race_debrief_proposals", sql: """
        SELECT json_object(\(keep("d", "debrief_id=id user_id event_id")), \(keep("e", "event_on")),
                 \(keep("d", "outcome finish_s place_overall place_category category stopped_at_km splits conditions temperature_c carbs_g sodium_mg fluid_ml fuelling_notes problems lessons proposed_by proposed_at=created_at")))
          FROM synced_rows d JOIN synced_rows e ON e.tbl = 'events' AND e.k = \(col("d.event_id"))
         WHERE d.tbl = 'race_debriefs' AND \(pending("d")) AND \(col("e.discarded_at")) IS NULL
        """)

    // MARK: The season

    /// Where the athlete is on each side: only transitions they confirmed, in
    /// the season that was not replaced, and only from the day they take effect.
    static let phaseState = LocalView(name: "v_phase_state", sql: """
        WITH taken AS (
          SELECT pt.k id, tr.track, \(col("pt.user_id")) user_id, \(col("pt.plan_id")) plan_id, \(col("pt.to_phase_id")) phase_id,
                 \(col("pt.kind")) kind, \(col("pt.effective_on")) effective_on, \(col("pt.revised_ends_on")) revised_ends_on,
                 \(col("pt.confirmed_at")) confirmed_at, \(col("pt.created_at")) created_at,
                 \(col("p.name")) phase_name, \(col("p.kind")) phase_kind, \(col("p.modality")) modality,
                 \(col("p.starts_on")) starts_on, \(col("p.ends_on")) ends_on
            FROM synced_rows pt
            JOIN synced_rows tp ON tp.tbl = 'training_plans' AND tp.k = \(col("pt.plan_id"))
            JOIN synced_rows p ON p.tbl = 'plan_phases' AND p.k = \(col("pt.to_phase_id"))
            JOIN (SELECT 'strength' track UNION ALL SELECT 'running') tr ON \(col("p.modality")) IN (tr.track, 'both')
           WHERE pt.tbl = 'phase_transitions' AND \(col("pt.confirmed_at")) IS NOT NULL
             AND \(col("tp.superseded_at")) IS NULL AND \(col("pt.effective_on")) <= :today
        ), latest AS (
          SELECT *, row_number() OVER (PARTITION BY plan_id, track ORDER BY effective_on DESC, confirmed_at DESC, created_at DESC, id DESC) n
            FROM taken
        ), here AS (
          SELECT l.*, coalesce((SELECT max(b.effective_on) FROM taken b
                                 WHERE b.plan_id = l.plan_id AND b.track = l.track AND b.phase_id = l.phase_id
                                   AND b.kind <> 'extend'), l.effective_on) started_on
            FROM latest l WHERE n = 1
        )
        SELECT json_object('user_id', user_id, 'plan_id', plan_id, 'track', track, 'phase_id', phase_id, 'phase_name', phase_name,
                 'phase_kind', phase_kind, 'modality', modality, 'transition_id', id, 'transition_kind', kind,
                 'transition_on', effective_on, 'phase_started_on', started_on,
                 'planned_starts_on', starts_on, 'planned_ends_on', ends_on,
                 'current_ends_on', coalesce(
                    (SELECT b.revised_ends_on FROM taken b
                      WHERE b.plan_id = c.plan_id AND b.track = c.track AND b.phase_id = c.phase_id
                        AND b.revised_ends_on IS NOT NULL AND b.effective_on >= c.started_on
                      ORDER BY b.effective_on DESC, b.confirmed_at DESC, b.created_at DESC LIMIT 1),
                    date(started_on, \(days("starts_on", "ends_on")) || ' days')),
                 'days_in_phase', \(days("started_on", ":today")))
          FROM here c
        """)

    static let phaseTransitionProposals = LocalView(name: "v_phase_transition_proposals", sql: """
        SELECT json_object(\(keep("pt", "transition_id=id user_id plan_id from_phase_id to_phase_id kind effective_on revised_ends_on reason snapshot proposed_by proposed_at=created_at")))
          FROM synced_rows pt JOIN synced_rows tp ON tp.tbl = 'training_plans' AND tp.k = \(col("pt.plan_id"))
         WHERE pt.tbl = 'phase_transitions' AND \(pending("pt")) AND \(col("tp.superseded_at")) IS NULL
        """)

    static let disruptions = LocalView(name: "v_disruptions", sql: """
        SELECT json_object(\(keep("d", "disruption_id=id user_id kind starts_on ends_on")), 'ongoing', \(bool("\(col("d.ends_on")) IS NULL")),
                 'days', \(days(col("d.starts_on"), "coalesce(\(col("d.ends_on")), :today)")) + 1,
                 \(keep("d", "fever_days episode_id note proposed_by confirmed_at")))
          FROM synced_rows d WHERE d.tbl = 'disruptions' AND \(col("d.confirmed_at")) IS NOT NULL
        """)

    static let disruptionProposals = LocalView(name: "v_disruption_proposals", sql: """
        SELECT json_object(\(keep("d", "disruption_id=id user_id kind starts_on ends_on fever_days episode_id note proposed_by proposed_at=created_at")))
          FROM synced_rows d WHERE d.tbl = 'disruptions' AND \(pending("d"))
        """)

    static let injuryProposals = LocalView(name: "v_injury_proposals", sql: """
        SELECT json_object(\(keep("e", "episode_id=id user_id body_region side opened_on closed_on")),
                 'status', iif(\(col("e.closed_on")) IS NULL, 'active', 'resolved'), \(keep("e", "note proposed_by proposed_at=created_at")))
          FROM synced_rows e WHERE e.tbl = 'symptom_episodes' AND \(pending("e"))
        """)

    static let adaptationProposals = LocalView(name: "v_adaptation_proposals", sql: """
        SELECT json_object(\(keep("a", "proposal_id=id user_id kind modality exercise_id phase_id disruption_id starts_on ends_on change explanation evidence guardrail proposed_by proposed_at=created_at")),
                 'stale', \(bool("\(col("a.ends_on")) < :today")))
          FROM synced_rows a WHERE a.tbl = 'adaptation_proposals' AND \(pending("a"))
        """)

    static let activeAdaptations = LocalView(name: "v_active_adaptations", sql: """
        SELECT json_object(\(keep("a", "adaptation_id=id user_id kind modality exercise_id phase_id disruption_id starts_on ends_on change explanation proposed_by confirmed_at")),
                 'in_effect', \(bool("\(col("a.starts_on")) <= :today")))
          FROM synced_rows a WHERE a.tbl = 'adaptation_proposals' AND \(col("a.confirmed_at")) IS NOT NULL
           AND \(col("a.ends_on")) >= :today AND \(col("a.starts_on")) <= date(:today, '+14 days')
        """)

    static let activeGuardrailOverrides = LocalView(name: "v_active_guardrail_overrides", sql: """
        SELECT json_object(\(keep("o", "override_id=id user_id rule_key phase_id value reason created_at basis")))
          FROM synced_rows o WHERE o.tbl = 'guardrail_overrides' AND \(col("o.revokes_id")) IS NULL
           AND NOT EXISTS (SELECT 1 FROM synced_rows x WHERE x.tbl = 'guardrail_overrides' AND \(col("x.revokes_id")) = o.k)
        """)

    // MARK: The body

    static let cycleScreen = LocalView(name: "v_cycle_screen", sql: """
        SELECT json_object(\(keep("c", "user_id status typical_length_days")), 'last_period_start', last, 'days_since_period', since,
                 'refer_for_amenorrhoea', \(bool("\(col("c.status")) IN ('natural', 'irregular_known') AND since > max(90, 2 * coalesce(\(col("c.typical_length_days")), 0))")))
          FROM (SELECT r, last, \(days("last", ":today")) since
                  FROM (SELECT x.r, (SELECT max(\(col("e.local_date"))) FROM synced_rows e
                                      WHERE e.tbl = 'cycle_events' AND \(col("e.kind")) = 'period_start') last
                          FROM synced_rows x WHERE x.tbl = 'cycle_context')) c
         WHERE \(col("c.status")) <> 'not_tracking'
        """)

    // MARK: Pieces

    /// A column's value: `s.reps` is `json_extract(s.r, '$.reps')`. The indexes
    /// are on this expression.
    private static func col(_ path: String) -> String {
        let at = path.split(separator: ".")
        return "json_extract(\(at[0]).r, '$.\(at[1])')"
    }

    /// Columns answered as the server sent them (a number keeps its digits, null
    /// stays null, `true` stays `true`). `new=old` renames one.
    private static func keep(_ alias: String, _ columns: String) -> String {
        columns.split(separator: " ").map {
            let name = $0.split(separator: "=")
            return "'\(name[0])', \(alias).r -> '$.\(name[name.count - 1])'"
        }.joined(separator: ", ")
    }

    /// Waiting for the athlete: neither confirmed nor dismissed.
    private static func pending(_ alias: String) -> String {
        "\(col(alias + ".confirmed_at")) IS NULL AND \(col(alias + ".dismissed_at")) IS NULL"
    }

    /// Whole days from one date to another.
    private static func days(_ from: String, _ to: String) -> String {
        "CAST(julianday(\(to)) - julianday(\(from)) AS INTEGER)"
    }

    /// Fuelling per hour: carbohydrate to a tenth, sodium and fluid whole. An
    /// amount nobody gave, or no duration, is null.
    ///
    /// SQL divides by `seconds / 3600.0`, a decimal it has already rounded, and
    /// then rounds half up. So an exact half comes out lower when that decimal
    /// was rounded up (seven times the seconds leaves more than 4 over 9) by
    /// enough to show in the second quotient. The last term is that test, in
    /// integers; docs/decisions.md (2026-12-22, hidden duplicates) has the proof.
    private static func perHour(_ alias: String, seconds: String) -> String {
        [("carbs_g", 10), ("sodium_mg", 1), ("fluid_ml", 1)].map { column, parts in
            """
            '\(column)_per_h', (SELECT (7200 * \(parts) * q + s - (7 * s % 9 > 4 AND (q <= s / 3600 OR 2880000 * q * (9 - 7 * s % 9) > s * s)))
                                  / (2 * s)\(parts == 1 ? "" : " / \(parts).0") FROM (SELECT \(col("\(alias).\(column)")) q, \(seconds) s))
            """
        }.joined(separator: ", ")
    }

    private static func bool(_ condition: String) -> String {
        "json(iif(\(condition), 'true', 'false'))"
    }
}
