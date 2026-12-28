// The record's pages over PostgREST (`RecordReads`). A page is all of it or the
// last whole answer: a part that fails fails the read, so nothing is shown as
// the whole lift or the whole session that is not.

import Foundation

extension PostgRESTAnalysisReads: RecordReads {
    static let liftSetsLimit = 400

    public func lift(id: String, chartedFrom: String, weeksFrom: String) async -> Cached<LiftRecord>? {
        await cached("lift_record", "mac:lift:\(id)") {
            struct Week: Decodable, Sendable { var week_start: String; var working_sets: Int }
            async let best = get([BestE1rmPoint].self, "v_session_best_e1rm", [
                ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("exercise_id", "eq.\(id)"),
                ("order", "best_e1rm_kg.desc,performed_at.asc"), ("limit", "1"),
            ])
            // Counted, not cut by date, so a lift left alone for long still has its newest.
            async let recent = get([BestE1rmPoint].self, "v_session_best_e1rm", [
                ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("exercise_id", "eq.\(id)"),
                ("order", "performed_at.desc"), ("limit", "200"),
            ])
            async let points = pages([RepRecord].self, "v_strength_benchmark_points", [
                ("select", "kind,load_kg,measure,session_id,performed_at,best_value"), ("exercise_id", "eq.\(id)"),
                ("order", "performed_at.desc,session_id.asc,kind.asc,load_kg.asc"),
            ])
            async let sets = get([LoggedRow].self, "v_live_sets", [
                ("select", "id,session_id,exercise_id,set_type,load_kg,reps,performed_at,load_entry,entered_load,entered_unit,rpe,duration_seconds"),
                ("exercise_id", "eq.\(id)"), ("order", "performed_at.desc,id.desc"), ("limit", String(Self.liftSetsLimit)),
            ])
            async let weeks = get([Week].self, "v_weekly_volume", [
                ("select", "week_start,working_sets"), ("exercise_id", "eq.\(id)"), ("week_start", "gte.\(weeksFrom)"), ("order", "week_start"),
            ])
            async let goals = get([GoalProgress].self, "v_goal_progress", [
                ("select", "goal_id,exercise_id,exercise_name,target_e1rm_kg,target_date,recent_best_e1rm_kg,alltime_best_e1rm_kg,pct_of_target"),
                ("exercise_id", "eq.\(id)"),
            ])
            async let names = get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", "eq.\(id)")])
            let all = try await points, rows = try await sets
            return LiftRecord(
                name: try await names.first?.name, best: try await best.first, recent: try await recent, records: RepRecord.best(all),
                // The page itself draws the exact window.
                points: all.filter { $0.performedAt.prefix(10) >= chartedFrom }, sets: rows, hasOlderSets: rows.count >= Self.liftSetsLimit,
                weeks: Dictionary(try await weeks.map { ($0.week_start, $0.working_sets) }, uniquingKeysWith: +), goal: try await goals.first)
        }
    }

    public func session(id: String) async -> Cached<SessionRecord>? {
        await cached("session_record", "mac:session:\(id)") {
            let found = try await get([SessionRow].self, "sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe,notes"), ("id", "eq.\(id)"), ("discarded_at", "is.null"),
            ])
            guard let session = found.first else { return SessionRecord(session: nil) }
            async let sets = pages([LoggedRow].self, "v_live_sets", [
                ("select", "id,session_id,exercise_id,set_type,load_kg,reps,performed_at,load_entry,entered_load,entered_unit,rpe,duration_seconds"),
                ("session_id", "eq.\(id)"), ("order", "performed_at.asc,id.asc"),
            ])
            async let skips = get([SkippedRow].self, "session_skips", [
                ("select", "id,exercise_id,scope,reason"), ("session_id", "eq.\(id)"), ("order", "created_at.asc,id.asc"),
            ])
            async let planned = plannedRows(session: id)
            async let day = plannedDay(session.plannedWorkoutId)
            let done = try await sets, skipped = try await skips
            let notes = try await getByIds(done.map(\.id)) { ids in
                try await self.get([SetNote].self, "set_notes", [("select", "set_id,note"), ("set_id", ids)])
            }
            let names = try await getByIds(Set(done.map(\.exerciseId) + skipped.map(\.exerciseId)).sorted()) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            return SessionRecord(session: session, day: try await day, sets: done, notes: notes, skips: skipped, planned: try await planned, exercises: names)
        }
    }

    public func sessionLifts() async -> Cached<SessionLifts>? {
        await cached("session_lifts", "mac:session-lifts") {
            struct Row: Decodable, Sendable { var session_id: String; var exercise_id: String }
            let rows = try await pages([Row].self, "v_live_sets", [("select", "session_id,exercise_id"), ("order", "performed_at.desc,id.desc")])
            // Newest first, so a lift's first row here is the set that finished it.
            var lifts: [String: [String]] = [:]
            for r in rows where lifts[r.session_id]?.contains(r.exercise_id) != true { lifts[r.session_id, default: []].append(r.exercise_id) }
            let names = try await getByIds(Set(rows.map(\.exercise_id)).sorted()) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            return SessionLifts(lifts: lifts.mapValues { $0.reversed() }, exercises: names)
        }
    }

    private func plannedDay(_ id: String?) async throws -> PlannedDay? {
        guard let id else { return nil }
        return try await get([PlannedDay].self, "v_plan_workouts", [("select", Self.dayColumns), ("id", "eq.\(id)")]).first
    }

    /// The prescription's own sets and tracking are laid over the view's rows, which lack them.
    private func plannedRows(session: String) async throws -> [PlannedRow] {
        var rows = try await get([PlannedRow].self, "v_adherence", [
            ("select", "prescription_id,exercise_id,reps_min,reps_max,prescribed_load_kg,prescribed_load_entry,prescribed_entered_load,prescribed_entered_unit,actual_load_entry"),
            ("session_id", "eq.\(session)"), ("order", "performed_at.asc,set_id.asc"),
        ])
        struct Asked: Decodable, Sendable { var id: String; var sets: Int; var tracking: String? }
        let asked = try await getByIds(Set(rows.map(\.prescriptionId)).sorted()) { ids in
            try await self.get([Asked].self, "prescriptions", [("select", "id,sets,tracking"), ("id", ids)])
        }
        let by = Dictionary(asked.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in rows.indices {
            rows[i].sets = by[rows[i].prescriptionId]?.sets
            rows[i].tracking = by[rows[i].prescriptionId]?.tracking
        }
        return rows
    }
}
