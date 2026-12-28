// Offline fixture modes, never touching a server or an account:
//   -uitest  the smoke test: a transport that never answers (receipts stay "On this phone")
//   -coach-ask  with either: the coach notice is not answered yet (otherwise it is a yes)
//   -demo    a walkthrough: the PWA demo's day, and a transport that acknowledges after a moment
// Both run on a throwaway log in the temporary directory.
// Debug builds only (ST-174); archive.sh refuses a Release app that holds them.

#if DEBUG

import CoreBridge
import Foundation
import StrengthPresentation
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
        let days = ([
            Self.day("pw-a", -6, "Upper A"), Self.day("pw-b", -5, "Lower B"), Self.day("pw-c", -4, "Upper B", skipped: true),
            Self.day(Self.workoutId, 0, "Full Body · Squat Focus", count: 5),
        ] + FixturePlans.shared.extraDays).filter { ($0.scheduledDate ?? "") >= from && ($0.scheduledDate ?? "") <= to }
        // Read before anything the demo logs, as recentSessions is: it never gains a finished day.
        return Cached(value: TodayPlan(workouts: days, doneWorkoutIds: ["pw-a"], programNames: ["p1": "Off-season block 2"]),
                      fetchedAt: .distantPast, stale: nil)
    }

    func prescriptions(plannedWorkoutId: String) async -> Cached<[ResolvedPrescription]>? {
        Cached(value: FixturePlans.shared.rows[plannedWorkoutId] ?? [], fetchedAt: Date(), stale: nil)
    }

    static let squatFocus: [ResolvedPrescription] = [
        rx("rx1", "ex-squat", "Barbell Squat", pos: 0, sets: 1, reps: (8, 15), kg: 60, rest: 120, setType: "warmup",
           notes: "Top set is the session. Stop at a hard 3 if speed drops."),
        rx("rx2", "ex-squat", "Barbell Squat", pos: 1, sets: 3, reps: (3, 5), kg: 112.5, rest: 180,
           notes: "Pause the first rep of each set."),
        rx("rx3", "ex-rdl", "Romanian Deadlift", pos: 2, sets: 3, reps: (8, 10), kg: 100, group: 1),
        rx("rx4", "ex-facepull", "Face Pull", pos: 3, sets: 3, reps: (12, 15), kg: 25, group: 1),
        rx("rx5", "ex-row", "Dumbbell Row", pos: 4, sets: 3, reps: (10, 12), kg: 58.97, rest: 90,
           entry: "per_side", unit: "lb", typed: 65),
    ]

    func exercises(ids: [String]) async -> Cached<[ExerciseInfo]>? {
        let all = [
            ExerciseInfo(id: "ex-squat", name: "Barbell Squat", equipment: "barbell"),
            ExerciseInfo(id: "ex-rdl", name: "Romanian Deadlift", equipment: "barbell"),
            ExerciseInfo(id: "ex-facepull", name: "Face Pull", equipment: "cable"),
            ExerciseInfo(id: "ex-row", name: "Dumbbell Row", equipment: "dumbbell"),
        ]
        return Cached(value: all.filter { ids.contains($0.id) }, fetchedAt: Date(), stale: nil)
    }

    func exerciseLibrary() async -> Cached<[ExerciseInfo]>? {
        func x(_ id: String, _ name: String, _ kit: String, _ muscle: String, _ force: String, _ mechanic: String = "compound") -> ExerciseInfo {
            ExerciseInfo(id: id, name: name, equipment: kit, primaryMuscles: [muscle], mechanic: mechanic, force: force,
                         category: "strength", level: "beginner")
        }
        return Cached(value: [
            x("ex-dip", "Dips", "body only", "triceps", "push"), x("ex-curl", "Dumbbell Curl", "dumbbell", "biceps", "pull", "isolation"),
            x("ex-plank", "Plank", "body only", "abdominals", "static", "isolation"),
            x("ex-squat", "Barbell Squat", "barbell", "quadriceps", "push"), x("ex-legpress", "Leg Press", "machine", "quadriceps", "push"),
            x("ex-hack", "Hack Squat", "machine", "quadriceps", "push"), x("ex-goblet", "Goblet Squat", "dumbbell", "quadriceps", "push"),
            x("ex-rdl", "Romanian Deadlift", "barbell", "hamstrings", "pull"),
            x("ex-legcurl", "Seated Leg Curl", "machine", "hamstrings", "pull", "isolation"),
            x("ex-row", "Dumbbell Row", "dumbbell", "middle back", "pull"), x("ex-facepull", "Face Pull", "cable", "shoulders", "pull"),
        ], fetchedAt: Date(), stale: nil)
    }

    func exerciseDemo(id: String) async -> Cached<ExerciseDemo>? {
        let steps = id == "ex-squat" ? ["Set the bar on your upper back. Keep your elbows under it.", "Sit down between your heels.", "Stand up."] : []
        return Cached(value: ExerciseDemo(images: [], instructions: steps, secondaryMuscles: id == "ex-squat" ? ["glutes", "hamstrings"] : nil),
                      fetchedAt: Date(), stale: nil)
    }

    func addExercise(_ new: NewExercise, ownerId: String) async throws -> ExerciseInfo {
        ExerciseInfo(id: "ex-custom-0123456789abcdef", name: new.trimmedName, equipment: new.equipment)
    }

    func sessionSets(sessionId: String) async -> Cached<[SetRow]>? {
        guard sessionId.hasPrefix("past-") else { return nil }
        let last = await lastActuals(exerciseIds: ["ex-squat", "ex-row"], excludingSession: nil)?.value ?? [:]
        return Cached(value: (last["ex-squat"]?.run ?? []) + (last["ex-row"]?.run ?? []), fetchedAt: Date(), stale: nil)
    }

    func recentSessions() async -> Cached<[SessionSummary]>? {
        let s = [SessionSummary(id: "past-1", plannedWorkoutId: "pw-a", startedAt: Self.iso(-6) + "T17:30:00.000Z",
                                endedAt: Self.iso(-6) + "T18:40:00.000Z", sessionRpe: 7, notes: "Slept badly, moved well anyway."),
                 SessionSummary(id: "past-2", plannedWorkoutId: nil, startedAt: Self.iso(-13) + "T17:30:00.000Z",
                                endedAt: Self.iso(-13) + "T18:22:00.000Z", sessionRpe: nil)]
        // Read before anything the demo logs: this list never gains it.
        return Cached(value: s, fetchedAt: .distantPast, stale: nil)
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
        let press = [set("ex-legpress", 160, 10, 0, typed: 160, unit: "kg"), set("ex-legpress", 160, 10, 1, typed: 160, unit: "kg")]
        out["ex-legpress"] = LastActual(top: press.last!, run: press)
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
                           exerciseCount: 3,
                           exercises: [DraftExercise(exerciseId: "ex-squat", name: "Barbell Squat"),
                                       DraftExercise(exerciseId: "ex-rdl", name: "Romanian Deadlift"),
                                       DraftExercise(exerciseId: "ex-row", name: "Dumbbell Row")])
        let review = GuardrailReview.parse([
            "authored_by": "human_coach",
            "warnings": [["rule": "volume_jump", "reason": "Squat volume is 40% above the last two weeks",
                          "scheduled_date": DemoReads.iso(8)]],
        ])
        return [CoachDraft(id: "draft-1", name: "Deload week", createdAt: ISOTime.string(Date()), days: [day],
                           sameNameAs: nil, overlaps: [], review: review, revision: 0)]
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

/// The demo's plan, edited in memory the way the server applies each call:
/// one edit at a time, the stored order exactly the ordered ids, a day the
/// demo's earlier session points at locked.
final class FixturePlans: PlanSource, @unchecked Sendable {
    static let shared = FixturePlans()
    var rows: [String: [ResolvedPrescription]] = [DemoReads.workoutId: DemoReads.squatFocus]
    var extraDays: [PlannedWorkout] = []
    var saved: [(id: String, label: String?)] = []
    let names = ["ex-squat": "Barbell Squat", "ex-rdl": "Romanian Deadlift", "ex-facepull": "Face Pull", "ex-row": "Dumbbell Row",
                 "ex-curl": "Dumbbell Curl", "ex-dip": "Dips", "ex-plank": "Plank"]

    func isDayLocked(_ id: String) async -> Bool? { id == "pw-a" || id == DemoReads.workoutId }

    func apply(_ e: PlanEdit, to day: String) async throws {
        if await isDayLocked(day) == true { throw PlanEditError.from(code: "55000", message: "a session references this planned workout") }
        var list = rows[day] ?? []
        if let d = e.deleteId {
            list.removeAll { $0.id == d }
            rows[day] = list.enumerated().map { var r = $1; r.position = $0; return r }
            return
        }
        if e.applySection { for i in list.indices where e.sectionIds.contains(list[i].id) { list[i].section = e.section } }
        if let t = e.targetId, let i = list.firstIndex(where: { $0.id == t }) {
            var o = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PrescriptionInsert.copy(list[i], id: t, plannedWorkoutId: day))) as! [String: Any]
            for (k, v) in e.patch {
                switch v {
                case .int(let x): o[k] = x
                case .number(let x): o[k] = x
                case .string(let x): o[k] = x
                case .null: o[k] = NSNull()
                }
            }
            o["exercise_name"] = list[i].exerciseName
            o["resolved_load_kg"] = o["load_kg"]
            o["section"] = list[i].section ?? NSNull()
            list[i] = try JSONDecoder().decode(ResolvedPrescription.self, from: JSONSerialization.data(withJSONObject: o))
        }
        let byId = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        rows[day] = e.orderedIds.compactMap { byId[$0] }.enumerated().map { var r = $1; r.position = $0; return r }
    }

    func resolved(_ r: PrescriptionInsert) -> ResolvedPrescription {
        var o = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as! [String: Any]
        o["exercise_name"] = names[r.exerciseId] ?? r.exerciseId
        o["resolved_load_kg"] = o["load_kg"]
        return try! JSONDecoder().decode(ResolvedPrescription.self, from: JSONSerialization.data(withJSONObject: o))
    }

    func insert(_ new: [PrescriptionInsert]) async throws {
        guard let day = new.first?.plannedWorkoutId else { return }
        if await isDayLocked(day) == true { throw PlanEditError.from(code: "55000", message: "a session references this planned workout") }
        rows[day, default: []] += new.map(resolved)
    }

    func swapOrder(_ first: String, _ second: String) async throws {}
    func rename(_ plannedWorkoutId: String, to name: String?) async throws {
        if let i = extraDays.firstIndex(where: { $0.id == plannedWorkoutId }) { extraDays[i].label = name }
    }

    func createDay(ownerId: String, operationId: String, programId: String?, label: String?, scheduledDate: String?,
                   isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay {
        if rows[operationId] != nil { return CreatedDay(plannedWorkoutId: operationId, programId: "p1", dayIndex: 0, replayed: true) }
        rows[operationId] = prescriptions.map(resolved)
        if isTemplate {
            saved.insert((operationId, label), at: 0)
        } else {
            let o: [String: Any] = ["id": operationId, "program_id": "p1", "day_index": 40 + extraDays.count, "label": label ?? NSNull(),
                                    "scheduled_date": scheduledDate ?? NSNull(), "exercise_count": prescriptions.count]
            extraDays.append(try JSONDecoder().decode(PlannedWorkout.self, from: JSONSerialization.data(withJSONObject: o)))
        }
        return CreatedDay(plannedWorkoutId: operationId, programId: "p1", dayIndex: 0, replayed: false)
    }

    func templates() async throws -> [TemplateSummary] {
        saved.map { TemplateSummary(id: $0.id, label: $0.label, exerciseCount: rows[$0.id]?.count ?? 0) }
    }

    func rows(of id: String) async throws -> [ResolvedPrescription] { rows[id] ?? [] }

    func deleteTemplate(_ id: String) async throws {
        saved.removeAll { $0.id == id }
        rows[id] = nil
    }
}

/// Demo records: a pinned squat, a row with no goal, and one old session.
final class FixtureRecords: RecordSource, @unchecked Sendable {
    private let lock = NSLock()
    private var pinned = [GoalProgress(goalId: "goal-1", exerciseId: "ex-squat", exerciseName: "Barbell Squat", targetE1rmKg: 135,
                                       recentBestE1rmKg: 128.3, alltimeBestE1rmKg: 131, pctOfTarget: 95)]

    private func fresh<T>(_ v: T) -> Cached<T> { Cached(value: v, fetchedAt: Date(), stale: nil) }
    private func at(_ offset: Int) -> String { DemoReads.iso(offset) + "T17:50:00.000Z" }

    func sessions(before last: SessionSummary) async -> Cached<[SessionSummary]>? { fresh([]) }

    func skips(sessionId: String) async -> Cached<[SessionSkipInsert]>? {
        fresh([SessionSkipInsert(id: "skip-1", sessionId: sessionId, prescriptionId: nil, exerciseId: "ex-facepull",
                                 scope: .exercise, reason: "Cable station busy")])
    }

    func setNotes(sessionId: String, setIds: [String]) async -> Cached<[SetNote]>? {
        fresh([SetNote(setId: "past-ex-squat-2", note: "Left knee felt fine, stopped a rep early.")])
    }

    func recordIndex() async -> Cached<RecordIndex>? {
        let rows = [("ex-squat", 128.3, 3), ("ex-row", 73.9, 2)]
        return fresh(RecordIndex(entries: rows.map { id, kg, sets in
            RecordIndexEntry(exerciseId: id, sessions: [.init(id: "past-1", sets: sets, at: at(-6)), .init(id: "past-2", sets: sets, at: at(-13))], setIds: [],
                             e1rms: [SessionE1rm(exerciseId: id, sessionId: "past-1", performedAt: at(-6), bestE1rmKg: kg)])
        }, truncated: false))
    }

    func lift(exerciseId: String) async -> Cached<LiftRecords>? {
        func e1(_ s: String, _ day: Int, _ kg: Double) -> SessionE1rm {
            SessionE1rm(exerciseId: exerciseId, sessionId: s, performedAt: at(day), bestE1rmKg: kg)
        }
        func reps(_ kg: Double, _ n: Double, _ day: Int) -> RepRecord {
            RepRecord(kind: "rep_capacity", loadKg: kg, measure: "reps", sessionId: "past-1", performedAt: at(day), bestValue: n)
        }
        if exerciseId != "ex-squat" {
            return fresh(LiftRecords(bestE1rm: e1("past-1", -6, 73.9), recentE1rms: [e1("past-1", -6, 73.9)], reps: [reps(54.43, 12, -6)]))
        }
        let weekly: [(Int, Double)] = [(-6, 128.3), (-13, 126), (-20, 127.1), (-34, 122.5), (-41, 124), (-55, 121.8), (-62, 125.4), (-80, 131),
                                       (-94, 119.6), (-108, 121), (-122, 117.2), (-143, 114.9), (-164, 116.1), (-171, 112)]
        return fresh(LiftRecords(bestE1rm: e1("past-8", -80, 131),
                                 recentE1rms: weekly.enumerated().map { i, w in e1("past-\(i + 1)", w.0, w.1) },
                                 reps: [reps(120, 3, -80), reps(110, 5, -6), reps(102.06, 8, -13), reps(100, 5, -34), reps(90, 8, -62)]))
    }

    func liftSets(exerciseId: String) async -> Cached<LiftSets>? {
        let last = await DemoReads().lastActuals(exerciseIds: [exerciseId], excludingSession: nil)?.value[exerciseId]?.run ?? []
        // The same work a week earlier, one rep short.
        let before = last.map { s in
            var s = s
            s.id += "-before"
            s.sessionId = "past-2"
            s.reps -= 1
            s.performedAt = at(-13)
            return s
        }
        return fresh(LiftSets(rows: last + before, hasOlder: false))
    }

    func liftWeeks(exerciseId: String, from: String) async -> Cached<[String: Int]>? {
        guard exerciseId == "ex-squat", let first = Dates.dayNumber(from) else { return fresh([:]) }
        let counts = [6, 8, 9, 0, 9, 10, 6, 8, 9, 11, 9, 3]
        return fresh(Dictionary(uniqueKeysWithValues: counts.enumerated().map { (Dates.day(fromNumber: first + 7 * $0), $1) }))
    }

    func session(id: String) async -> Cached<[SessionSummary]>? {
        fresh((await DemoReads().recentSessions()?.value ?? []).filter { $0.id == id })
    }

    func planned(sessionId: String) async -> Cached<[AskedLift]>? {
        guard sessionId == "past-1" else { return fresh([]) }
        return fresh([AskedLift(id: "rx-past", exerciseId: "ex-squat", sets: 3, repsMin: 3, repsMax: 5, tracking: "reps",
                                load: WrittenSet(kg: 110, entry: "total", reps: 0), isLoadUnclear: false)])
    }

    func goals() async -> Cached<[GoalProgress]>? { fresh(lock.withLock { pinned }) }
    func setGoal(exerciseId: String, targetKg: Double) async throws {
        lock.withLock {
            var g = pinned.first { $0.exerciseId == exerciseId } ?? GoalProgress(goalId: "goal-\(exerciseId)", exerciseId: exerciseId, targetE1rmKg: targetKg)
            g.targetE1rmKg = targetKg
            g.pctOfTarget = Records.optimisticPct(recentBestKg: g.recentBestE1rmKg, targetKg: targetKg)
            pinned.removeAll { $0.exerciseId == exerciseId }
            pinned.append(g)
        }
    }
    func restoreGoal(_ goal: GoalProgress) async throws { lock.withLock { pinned.append(goal) } }
    func removeGoal(exerciseId: String) async throws { lock.withLock { pinned.removeAll { $0.exerciseId == exerciseId } } }
}

/// The demo's answer to what the coach sends: already yes, or not asked yet with `-coach-ask`.
final class FixtureConsent: @unchecked Sendable {
    private let lock = NSLock()
    private var value: CoachConsent = ProcessInfo.processInfo.arguments.contains("-coach-ask") ? .unanswered : .accepted

    var answer: CoachConsent { lock.withLock { value } }
    func save(_ accepted: Bool) { lock.withLock { value = accepted ? .accepted : .declined } }
}

/// The demo coach: one canned answer, streamed.
struct FixtureCoach: CoachSource {
    let given = FixtureConsent()

    func ask(_ turns: [CoachTurn], unit: String, weekStartsOn: Int, turnId: String,
             onEvent: @escaping @Sendable (CoachEvent) -> Void, onInterrupted: @escaping @Sendable () -> Void) async {
        guard given.answer == .accepted else {
            onEvent(.consentNeeded(given.answer))
            return
        }
        onEvent(.thinking)
        try? await Task.sleep(for: .milliseconds(300))
        onEvent(.tool("get_recent_sessions"))
        try? await Task.sleep(for: .milliseconds(300))
        onEvent(.toolResult(name: "get_recent_sessions", isError: false))
        if let files = turns.last?.attachments, !files.isEmpty {
            for word in "I can see \(files.count == 1 ? "the screenshot" : "\(files.count) files"). ".split(separator: " ") {
                onEvent(.text(word + " "))
            }
        }
        for word in "Squat moved well last week: 110 × 5, 5, 4. Keep 112.5 for the top sets today and stop at a hard 3 if bar speed drops.".split(separator: " ") {
            onEvent(.text(word + " "))
            try? await Task.sleep(for: .milliseconds(25))
        }
        // One of each block, so the walkthrough shows how they are drawn.
        onEvent(.text("""


        ## Today
        | Lift | Sets | Load |
        | --- | --- | --- |
        | **Squat** | 3 × 5 | 112.5 kg |
        | Press | 3*5 | 50 kg |

        1. Warm up to *one* easy single
        2. Rest the full time

        - More on bracing: [this guide](https://example.com/bracing)
        """))
        onEvent(.done)
    }
    func recover(turnId: String) async -> String? { nil }
    func enabled(userId: String) async -> (enabled: Bool, reason: String?) { (true, nil) }
    func consent(userId: String) async -> CoachConsent { given.answer }
    func saveConsent(userId: String, accepted: Bool) async -> Bool {
        given.save(accepted)
        return true
    }
}
#endif
