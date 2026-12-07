// UI-test harness only (`-uitest`): a fixed plan and a transport that never
// reaches a server, so the smoke test proves logging works offline.

import Foundation
import StrengthStore
import StrengthSync

struct OfflineTransport: MutationTransport {
    func send(_ m: Mutation) async -> TransportError? {
        TransportError(message: "offline (UI test)", code: nil, status: nil)
    }
    func refreshAuth() async throws -> Bool { throw URLError(.notConnectedToInternet) }
}

struct FixtureReads: StrengthSync {
    static let workoutId = "pw-fixture-1"

    static func rx(_ id: String, _ ex: String, _ name: String, pos: Int, sets: Int, reps: Int, kg: Double?,
                   group: Int? = nil, rest: Int? = 90) -> ResolvedPrescription {
        var o: [String: Any] = [
            "id": id, "planned_workout_id": workoutId, "exercise_id": ex, "exercise_name": name, "position": pos,
            "sets": sets, "reps_min": reps, "reps_max": reps, "rest_seconds": rest as Any,
        ]
        if let kg {
            o["load_kg"] = kg
            o["resolved_load_kg"] = kg
            o["load_entry"] = "total"
            o["entered_load"] = kg
            o["entered_unit"] = "kg"
        }
        if let group { o["superset_group"] = group }
        let data = try! JSONSerialization.data(withJSONObject: o.compactMapValues { $0 is NSNull ? nil : $0 })
        return try! JSONDecoder().decode(ResolvedPrescription.self, from: data)
    }

    func today(_ localDate: String) async -> Cached<TodayPlan>? {
        let w = try! JSONDecoder().decode(PlannedWorkout.self, from: Data("""
        {"id":"\(Self.workoutId)","program_id":"p1","day_index":1,"label":"Lower A","scheduled_date":"\(localDate)","exercise_count":3}
        """.utf8))
        return Cached(value: TodayPlan(workouts: [w], doneWorkoutIds: []), fetchedAt: Date(), stale: nil)
    }

    func prescriptions(plannedWorkoutId: String) async -> Cached<[ResolvedPrescription]>? {
        Cached(value: [
            Self.rx("rx1", "ex-squat", "Back Squat", pos: 0, sets: 3, reps: 5, kg: 100),
            Self.rx("rx2", "ex-rdl", "Romanian Deadlift", pos: 1, sets: 3, reps: 8, kg: 80, group: 1),
            Self.rx("rx3", "ex-row", "Dumbbell Row", pos: 2, sets: 3, reps: 10, kg: nil, group: 1),
        ], fetchedAt: Date(), stale: nil)
    }

    func exercises(ids: [String]) async -> Cached<[ExerciseInfo]>? {
        let all = [
            ExerciseInfo(id: "ex-squat", name: "Back Squat", equipment: "barbell"),
            ExerciseInfo(id: "ex-rdl", name: "Romanian Deadlift", equipment: "barbell"),
            ExerciseInfo(id: "ex-row", name: "Dumbbell Row", equipment: "dumbbell"),
        ]
        return Cached(value: all.filter { ids.contains($0.id) }, fetchedAt: Date(), stale: nil)
    }

    func searchExercises(_ query: String) async -> [ExerciseInfo] {
        [ExerciseInfo(id: "ex-curl", name: "Dumbbell Curl", equipment: "dumbbell")]
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func sessionSets(sessionId: String) async -> Cached<[SetRow]>? { nil }
    func recentSessions() async -> Cached<[SessionSummary]>? { nil }
    func plannedWorkouts(ids: [String]) async -> Cached<[PlannedWorkout]>? { nil }
}
