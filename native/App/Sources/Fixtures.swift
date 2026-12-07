// Offline fixture modes, never touching a server or an account:
//   -uitest  the smoke test: a transport that never answers (receipts stay "On this phone")
//   -demo    a walkthrough: the PWA demo's day, and a transport that acknowledges after a moment
// Both run on a throwaway log in the temporary directory.

import Foundation
import StrengthStore
import StrengthSync

struct OfflineTransport: MutationTransport {
    func send(_ m: Mutation) async -> TransportError? {
        TransportError(message: "offline (UI test)", code: nil, status: nil)
    }
    func refreshAuth() async throws -> Bool { throw URLError(.notConnectedToInternet) }
}

/// Demo only: acknowledges every write after a short delay, so the receipts
/// can be seen moving from On this phone to Saved.
struct DemoAckTransport: MutationTransport {
    func send(_ m: Mutation) async -> TransportError? {
        try? await Task.sleep(for: .milliseconds(900))
        return nil
    }
    func refreshAuth() async throws -> Bool { true }
}

struct DemoReads: StrengthSync {
    static let workoutId = "pw-fixture-1"

    static func iso(_ offsetDays: Int) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: offsetDays, to: Date())!)
    }

    static func rx(_ id: String, _ ex: String, _ name: String, pos: Int, sets: Int, reps: (Int, Int), kg: Double?,
                   group: Int? = nil, rest: Int? = 90, entry: String = "total", unit: String = "kg",
                   typed: Double? = nil, setType: String = "working", notes: String? = nil) -> ResolvedPrescription {
        var o: [String: Any] = [
            "id": id, "planned_workout_id": workoutId, "exercise_id": ex, "exercise_name": name, "position": pos,
            "sets": sets, "reps_min": reps.0, "reps_max": reps.1, "set_type": setType,
        ]
        if let rest { o["rest_seconds"] = rest }
        if let notes { o["notes"] = notes }
        if let kg {
            o["load_kg"] = kg
            o["resolved_load_kg"] = kg
            o["load_entry"] = entry
            o["entered_load"] = typed ?? (entry == "per_side" ? kg / 2 : kg)
            o["entered_unit"] = unit
        }
        if let group { o["superset_group"] = group }
        let data = try! JSONSerialization.data(withJSONObject: o)
        return try! JSONDecoder().decode(ResolvedPrescription.self, from: data)
    }

    static func day(_ id: String, _ offset: Int, _ label: String, count: Int = 6, skipped: Bool = false) -> PlannedWorkout {
        var o: [String: Any] = ["id": id, "program_id": "p1", "day_index": offset + 10, "label": label,
                                "scheduled_date": iso(offset), "exercise_count": count]
        if skipped { o["skipped_at"] = iso(offset) + "T09:00:00Z" }
        if id == workoutId { o["notes"] = "Bar speed is the readout today. If the top set grinds, cut the last one." }
        return try! JSONDecoder().decode(PlannedWorkout.self, from: JSONSerialization.data(withJSONObject: o))
    }

    func week(from: String, to: String) async -> Cached<TodayPlan>? {
        let days = [
            Self.day("pw-a", -6, "Upper A"), Self.day("pw-b", -5, "Lower B"), Self.day("pw-c", -4, "Upper B", skipped: true),
            Self.day(Self.workoutId, 0, "Full Body · Squat Focus", count: 5),
        ].filter { ($0.scheduledDate ?? "") >= from && ($0.scheduledDate ?? "") <= to }
        return Cached(value: TodayPlan(workouts: days, doneWorkoutIds: ["pw-a"], programNames: ["p1": "Off-season block 2"]),
                      fetchedAt: Date(), stale: nil)
    }

    func prescriptions(plannedWorkoutId: String) async -> Cached<[ResolvedPrescription]>? {
        Cached(value: [
            Self.rx("rx1", "ex-squat", "Barbell Squat", pos: 0, sets: 1, reps: (8, 15), kg: 60, rest: 120, setType: "warmup",
                    notes: "Top set is the session. Stop at a hard 3 if speed drops."),
            Self.rx("rx2", "ex-squat", "Barbell Squat", pos: 1, sets: 3, reps: (3, 5), kg: 112.5, rest: 180),
            Self.rx("rx3", "ex-rdl", "Romanian Deadlift", pos: 2, sets: 3, reps: (8, 10), kg: 100, group: 1),
            Self.rx("rx4", "ex-facepull", "Face Pull", pos: 3, sets: 3, reps: (12, 15), kg: 25, group: 1),
            Self.rx("rx5", "ex-row", "Dumbbell Row", pos: 4, sets: 3, reps: (10, 12), kg: 58.97, rest: 90,
                    entry: "per_side", unit: "lb", typed: 65),
        ], fetchedAt: Date(), stale: nil)
    }

    func exercises(ids: [String]) async -> Cached<[ExerciseInfo]>? {
        let all = [
            ExerciseInfo(id: "ex-squat", name: "Barbell Squat", equipment: "barbell"),
            ExerciseInfo(id: "ex-rdl", name: "Romanian Deadlift", equipment: "barbell"),
            ExerciseInfo(id: "ex-facepull", name: "Face Pull", equipment: "cable"),
            ExerciseInfo(id: "ex-row", name: "Dumbbell Row", equipment: "dumbbell"),
        ]
        return Cached(value: all.filter { ids.contains($0.id) }, fetchedAt: Date(), stale: nil)
    }

    func searchExercises(_ query: String) async -> [ExerciseInfo] {
        [ExerciseInfo(id: "ex-curl", name: "Dumbbell Curl", equipment: "dumbbell")]
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func sessionSets(sessionId: String) async -> Cached<[SetRow]>? {
        sessionId.hasPrefix("past-") ? Cached(value: [], fetchedAt: Date(), stale: nil) : nil
    }

    func recentSessions() async -> Cached<[SessionSummary]>? {
        let s = [SessionSummary(id: "past-1", plannedWorkoutId: "pw-a", startedAt: Self.iso(-6) + "T17:30:00.000Z",
                                endedAt: Self.iso(-6) + "T18:40:00.000Z", sessionRpe: 7)]
        return Cached(value: s, fetchedAt: Date(), stale: nil)
    }

    func lastActuals(exerciseIds: [String], excludingSession: String?) async -> Cached<[String: LastActual]>? {
        func set(_ ex: String, _ kg: Double, _ reps: Int, _ i: Int, typed: Double? = nil, unit: String? = nil,
                 entry: String = "total") -> SetRow {
            SetRow(id: "past-\(ex)-\(i)", sessionId: "past-1", exerciseId: ex, prescriptionId: nil, setIndex: i, setType: .working,
                   loadKg: kg, reps: reps, performedAt: Self.iso(-6) + "T17:5\(i):00.000Z", restSecondsActual: nil,
                   loadEntry: entry, enteredLoad: typed, enteredUnit: unit, rpe: nil, durationSeconds: nil)
        }
        let squat = [set("ex-squat", 110, 5, 0, typed: 110, unit: "kg"), set("ex-squat", 110, 5, 1, typed: 110, unit: "kg"),
                     set("ex-squat", 110, 4, 2, typed: 110, unit: "kg")]
        let row = [set("ex-row", 54.43, 12, 0, typed: 60, unit: "lb", entry: "per_side"),
                   set("ex-row", 54.43, 10, 1, typed: 60, unit: "lb", entry: "per_side")]
        var out: [String: LastActual] = [:]
        out["ex-squat"] = LastActual(top: squat.last!, run: squat)
        out["ex-row"] = LastActual(top: row.last!, run: row)
        return Cached(value: out.filter { exerciseIds.contains($0.key) }, fetchedAt: Date(), stale: nil)
    }

    func injuries(ownerId: String) async -> Cached<[InjuryState]>? {
        Cached(value: [InjuryState(episodeId: "ep-1", bodyRegion: "Knee", side: .left, openedOn: Self.iso(-9), closedOn: nil,
                                   lastReportedAt: nil, lastReportedOn: Self.iso(-3), reports: 2, state: "active")],
               fetchedAt: Date(), stale: nil)
    }

    func plannedWorkouts(ids: [String]) async -> Cached<[PlannedWorkout]>? {
        Cached(value: [Self.day("pw-a", -6, "Upper A")].filter { ids.contains($0.id) }, fetchedAt: Date(), stale: nil)
    }
}

/// Demo coach draft: a deload week the lifter can confirm or discard.
final class FixtureDrafts: DraftSource, @unchecked Sendable {
    private var pending = true

    func drafts(ownerId: String, today: String) async throws -> [CoachDraft] {
        guard pending else { return [] }
        let day = DraftDay(id: "draft-day-1", dayIndex: 0, label: "Deload · Lower", scheduledDate: DemoReads.iso(8),
                           exerciseCount: 3, rows: ["r1:ex-squat", "r2:ex-rdl", "r3:ex-row"],
                           exercises: [DraftExercise(exerciseId: "ex-squat", name: "Barbell Squat"),
                                       DraftExercise(exerciseId: "ex-rdl", name: "Romanian Deadlift"),
                                       DraftExercise(exerciseId: "ex-row", name: "Dumbbell Row")])
        let review = GuardrailReview.parse([
            "authored_by": "human_coach",
            "warnings": [["rule": "volume_jump", "reason": "Squat volume is 40% above the last two weeks",
                          "scheduled_date": DemoReads.iso(8)]],
        ])
        return [CoachDraft(id: "draft-1", name: "Deload week", createdAt: ISOTime.string(Date()), days: [day],
                           sameNameAs: nil, overlaps: [], review: review)]
    }

    func confirm(_ draft: CoachDraft, now: Date) async throws { pending = false }
    func discard(_ draft: CoachDraft, now: Date) async throws { pending = false }
}

/// Demo coach-proposed injury: one shoulder strain the coach heard about in chat.
final class FixtureProposals: ProposalSource, @unchecked Sendable {
    private var pending = true
    func proposals(ownerId: String) async throws -> [InjuryProposal] {
        pending ? [InjuryProposal(episodeId: "prop-1", bodyRegion: "Shoulder", side: .right, openedOn: "2025-03-01",
                                  closedOn: "2025-05-01", status: "resolved", note: "Rotator cuff strain",
                                  proposedAt: ISOTime.string(Date()))] : []
    }
    func confirm(_ id: String) async throws { pending = false }
    func dismiss(_ id: String) async throws { pending = false }
}
