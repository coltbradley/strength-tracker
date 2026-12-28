// `TrainingYearReads` over PostgREST. Sets are never read one by one: the
// server's views give a row a load, and only for the year's own workouts, so a
// year is a few bounded pages however long the log is.

import Foundation

extension PostgRESTAnalysisReads: TrainingYearReads {
    /// How long a finished year's copy answers alone. A file from years ago or a
    /// set fixed today can still change that year, so not for ever.
    static let finishedYearKeeps: TimeInterval = 86_400

    public func trainingYear(_ year: Int, finished: Bool, again: Bool) async -> Cached<TrainingYearRecord>? {
        let key = "mac:year:\(year)"
        if finished, !again, let (data, at) = try? cache.get(key), Self.isWhole(year, at: at), now().timeIntervalSince(at) < Self.finishedYearKeeps,
           let saved = try? JSONDecoder().decode(TrainingYearRecord.self, from: data) {
            return Cached(value: saved, fetchedAt: at, stale: nil)
        }
        return await cached("training_year", key) {
            let from = "gte.\(year - 1)-12-31T00:00:00Z", to = "lt.\(year + 1)-01-02T00:00:00Z"
            async let firstLift = get([Began].self, "sessions", [
                ("select", "started_at"), ("discarded_at", "is.null"), ("order", "started_at.asc"), ("limit", "1"),
            ])
            async let firstActivity = get([Began].self, "v_live_activities", [
                ("select", "started_at"), ("order", "started_at.asc"), ("limit", "1"),
            ])
            async let main = get([MainLift].self, "v_primary_lifts", [
                ("select", "exercise_id"), ("slot", "not.is.null"), ("order", "slot.asc"),
            ])
            async let done = activities(from, to)
            // One saved while the pages were read shows up twice.
            var seen = Set<String>()
            let sessions = try await pages([HistorySession].self, "sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"), ("discarded_at", "is.null"),
                ("started_at", from), ("started_at", to), ("order", "started_at.asc,id.asc"),
            ]).filter { seen.insert($0.id).inserted }
            let ids = sessions.map(\.id)
            async let counts = getByIds(ids) { ids in
                try await self.get([SessionSetCount].self, "v_session_set_counts", [("select", "session_id,total_sets,working_sets"), ("session_id", ids)])
            }
            async let days = getByIds(Set(sessions.compactMap(\.plannedWorkoutId)).sorted()) { ids in
                try await self.get([PlannedDay].self, "v_plan_workouts", [("select", Self.dayColumns), ("id", ids)])
            }
            async let loads = getByIds(ids) { ids in
                try await self.pages([LoadRow].self, "v_strength_benchmark_points", [
                    ("select", "session_id,exercise_id,load_kg,best_value,total_value"), ("session_id", ids), ("measure", "eq.reps"),
                    ("order", "session_id.asc,exercise_id.asc,kind.asc,unilateral.asc,load_kg.asc"),
                ])
            }
            async let estimates = getByIds(ids) { ids in
                try await self.pages([BestE1rmPoint].self, "v_session_best_e1rm", [
                    ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("session_id", ids), ("order", "session_id.asc,exercise_id.asc"),
                ])
            }
            let rows = try await loads, lifts = Self.lifts(rows, try await estimates)
            let names = try await getByIds(Set(lifts.map(\.exerciseId)).sorted()) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            let sets = Dictionary(try await counts.map { ($0.sessionId, $0) }, uniquingKeysWith: { a, _ in a })
            let labels = Dictionary(try await days.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var tonnage: [String: Double] = [:]
            for r in rows { tonnage[r.sessionId, default: 0] += r.loadKg * r.reps }
            return TrainingYearRecord(
                year: year,
                sessions: sessions.compactMap { s in
                    guard let n = sets[s.id], n.totalSets > 0 else { return nil }
                    return YearSession(id: s.id, label: s.plannedWorkoutId.flatMap { labels[$0]?.label }, startedAt: s.startedAt, endedAt: s.endedAt,
                                       workingSets: n.workingSets, tonnageKg: tonnage[s.id] ?? 0)
                },
                lifts: lifts, activities: try await done, exercises: names, mainLifts: try await main.map(\.exerciseId),
                earliest: [try await firstLift.first?.startedAt, try await firstActivity.first?.startedAt].compactMap { $0 }.min())
        }
    }

    /// Read when the year was over everywhere.
    private static func isWhole(_ year: Int, at: Date) -> Bool { iso(at) >= "\(year + 1)-01-02" }

    private func activities(_ from: String, _ to: String) async throws -> [Activity] {
        var seen = Set<String>()
        return try await withSkiDays(try await pages([Activity].self, "v_live_activities", [
            ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
            ("started_at", from), ("started_at", to), ("order", "started_at.asc,id.asc"),
        ]).filter { seen.insert($0.id).inserted })
    }

    /// Each lift of each workout once, with its heaviest load and its estimate.
    private static func lifts(_ loads: [LoadRow], _ estimates: [BestE1rmPoint]) -> [YearLift] {
        var out: [String: YearLift] = [:]
        for e in estimates {
            out["\(e.sessionId)|\(e.exerciseId)"] = YearLift(sessionId: e.sessionId, exerciseId: e.exerciseId, e1rmKg: e.bestE1rmKg)
        }
        for r in loads where r.loadKg > 0 {
            var lift = out["\(r.sessionId)|\(r.exerciseId)"] ?? YearLift(sessionId: r.sessionId, exerciseId: r.exerciseId)
            if (r.loadKg, r.most) > (lift.topKg ?? 0, lift.topReps ?? 0) { (lift.topKg, lift.topReps) = (r.loadKg, r.most) }
            out["\(r.sessionId)|\(r.exerciseId)"] = lift
        }
        return out.values.sorted { ($0.sessionId, $0.exerciseId) < ($1.sessionId, $1.exerciseId) }
    }
}

private struct Began: Decodable, Sendable {
    var startedAt: String
    enum CodingKeys: String, CodingKey { case startedAt = "started_at" }
}

private struct MainLift: Decodable, Sendable {
    var exerciseId: String
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id" }
}

/// A lift's working sets at one load in one workout.
private struct LoadRow: Decodable, Sendable {
    var sessionId: String
    var exerciseId: String
    var loadKg: Double
    /// The most reps in one of them, and the reps of all.
    var most: Int
    var reps: Double

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id", exerciseId = "exercise_id", loadKg = "load_kg", most = "best_value", reps = "total_value"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        loadKg = try c.lossyDouble(.loadKg) ?? 0
        most = Int(try c.lossyDouble(.most) ?? 0)
        reps = try c.lossyDouble(.reps) ?? 0
    }
}
