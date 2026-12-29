// Made-up sets behind the sample sessions and the sample lifts' estimates, so
// every row of the sample record opens a whole page. No real person's data.

import Foundation

extension FixtureReads: RecordReads {
    /// (exercise, first top set, kg a session).
    private static let climb: [(id: String, kg: Double, step: Double)] = [
        ("Barbell_Squat", 114.5, 1.75), ("Barbell_Bench_Press", 85, 0.5), ("Barbell_Deadlift", 155, 1.25), ("Romanian_Deadlift", 100, 0.75),
    ]

    /// The day of every sample session that has sets, oldest first.
    private static let trained: [(id: String, day: String)] =
        points.filter { $0.exerciseId == "Barbell_Squat" }.map { ($0.sessionId, String($0.performedAt.prefix(10))) }
        + [("s-0", "2026-11-27"), ("s-1", "2026-12-01"), ("s-2", "2026-12-03"), ("ts-1", "2026-12-07")]

    /// Each lift's best estimate of each session, half a year of them: the one history that every
    /// page of the sample is made from, so a lift never has two answers. Three weeks off in
    /// between, and a squat that came back a little lower.
    static let lifted: [BestE1rmPoint] = {
        let before: [(id: String, kg: Double, step: Double)] = [
            ("Barbell_Squat", 133, 0.4), ("Barbell_Bench_Press", 104, 0.1), ("Barbell_Deadlift", 172, 0.6), ("Romanian_Deadlift", 112, 0.4),
        ]
        let early = (0..<10).flatMap { i in
            before.map { lift in
                BestE1rmPoint(exerciseId: lift.id, sessionId: "fx-early-\(i)", performedAt: "\(PostgRESTAnalysisReads.day(monday(i), minus: -1))T17:00:00+00:00",
                              bestE1rmKg: lift.kg + lift.step * Double(i) + [0, 1.5, 0.5][i % 3])
            }
        }
        let hinges = trained.enumerated().map { i, s in
            BestE1rmPoint(exerciseId: "Romanian_Deadlift", sessionId: s.id, performedAt: "\(s.day)T17:40:00+00:00", bestE1rmKg: 116 + 0.9 * Double(i))
        }
        return (early + points + hinges).sorted { $0.performedAt < $1.performedAt }
    }()

    private static func sets(of session: String) -> [LoggedRow] {
        guard let i = trained.firstIndex(where: { $0.id == session }) else { return [] }
        let day = trained[i].day
        var out: [LoggedRow] = []
        for (n, lift) in climb.enumerated() {
            // Three lifts a day after the twelve weeks that hold all four.
            if i >= 12, n == i % 4 { continue }
            let top = ((lift.kg + lift.step * Double(min(i, 11))) / 2.5).rounded() * 2.5
            let plan: [(String, Double, Int, Double?)] = [("warmup", 60, 8, nil), ("working", top, 5, 7), ("working", top, 5, 8), ("working", top, 4, i == 13 ? nil : 9),
                                                           ("backoff", top - 15, 8, nil)]
            for (k, s) in plan.enumerated() {
                out.append(LoggedRow(id: "\(session)-\(n)-\(k)", sessionId: session, exerciseId: lift.id, setType: s.0, loadKg: s.1, reps: s.2,
                                     performedAt: "\(day)T17:\(10 + n * 10 + k * 2):00+00:00", rpe: s.3))
            }
        }
        if i >= 12 {
            for k in 0..<3 {
                out.append(LoggedRow(id: "\(session)-row-\(k)", sessionId: session, exerciseId: "Split_Squat", loadKg: 48, reps: 12 - k,
                                     performedAt: "\(day)T17:5\(4 + k):00+00:00", loadEntry: "per_side", enteredLoad: 24, enteredUnit: "kg"))
            }
            out.append(LoggedRow(id: "\(session)-plank", sessionId: session, exerciseId: "Plank", loadKg: 0, reps: 0,
                                 performedAt: "\(day)T17:58:00+00:00", durationSeconds: 45 + i))
        }
        return out
    }

    private static let recordNames = exercises + [
        ExerciseName(id: "Split_Squat", name: "Dumbbell Split Squat"), ExerciseName(id: "Romanian_Deadlift", name: "Romanian Deadlift"),
        ExerciseName(id: "Plank", name: "Plank"), ExerciseName(id: "Face_Pull", name: "Face Pull"),
    ]

    public func lift(id: String, chartedFrom: String, weeksFrom: String) async -> Cached<LiftRecord>? {
        let sets = Self.trained.flatMap { Self.sets(of: $0.id) }.filter { $0.exerciseId == id }.sorted { $0.performedAt > $1.performedAt }
        let recent = Self.lifted.filter { $0.exerciseId == id && $0.performedAt >= chartedFrom }.sorted { $0.performedAt > $1.performedAt }
        var weeks: [String: Int] = [:]
        let monday = PostgRESTAnalysisReads.day("2026-12-07", minus: 7 * 11)
        for w in 0..<12 {
            let from = PostgRESTAnalysisReads.day(monday, minus: -7 * w), to = PostgRESTAnalysisReads.day(from, minus: -7)
            weeks[from] = sets.count { $0.setType == "working" && $0.performedAt >= from && $0.performedAt < to }
        }
        let bests = Dictionary(grouping: sets.filter { $0.setType != "warmup" }) { "\($0.sessionId)|\($0.loadKg)" }.values.compactMap { same in
            same.max { $0.reps < $1.reps }.map { set in
                RepRecord(kind: id == "Plank" ? "hold_time" : id == "Split_Squat" ? "unilateral" : "rep_capacity", loadKg: set.loadKg,
                          measure: set.durationSeconds == nil ? "reps" : "seconds", sessionId: set.sessionId, performedAt: set.performedAt,
                          bestValue: Double(set.durationSeconds ?? set.reps))
            }
        }
        return wrap(LiftRecord(
            name: Self.recordNames.first { $0.id == id }?.name, best: recent.max { $0.bestE1rmKg < $1.bestE1rmKg }, recent: recent,
            records: RepRecord.best(bests), points: bests, sets: sets, hasOlderSets: false, weeks: weeks,
            goal: id == "Barbell_Squat" ? GoalProgress(goalId: "g-1", exerciseId: id, targetE1rmKg: 165, targetDate: "2027-03-28",
                                                       recentBestE1rmKg: 153.75, alltimeBestE1rmKg: 153.75, pctOfTarget: 93.2) : nil))
    }

    public func session(id: String) async -> Cached<SessionRecord>? {
        let known = (Self.sessions + Self.trainingWeek.sessions).first { $0.id == id }
        guard let day = Self.trained.first(where: { $0.id == id })?.day else { return wrap(SessionRecord(session: nil)) }
        let sets = Self.sets(of: id)
        let planned = known?.plannedWorkoutId.flatMap { d in (Self.days + Self.trainingWeek.days).first { $0.id == d } }
        return wrap(SessionRecord(
            session: SessionRow(id: id, plannedWorkoutId: known?.plannedWorkoutId, startedAt: known?.startedAt ?? "\(day)T17:00:00+00:00",
                                endedAt: known == nil ? "\(day)T18:10:00+00:00" : known?.endedAt, sessionRpe: known?.sessionRpe,
                                notes: id == "s-1" ? "Slept badly, moved well once warm." : nil),
            day: planned, sets: sets,
            notes: id == "s-1" ? [SetNote(setId: "s-1-0-3", note: "Stopped a rep early, left knee felt fine.")] : [],
            skips: id == "s-1" ? [SkippedRow(id: "k-1", exerciseId: "Face_Pull", reason: "Out of time")] : [],
            planned: planned == nil ? [] : Set(sets.map(\.exerciseId)).sorted().filter { $0 != "Plank" && $0 != "Split_Squat" }.map { lift in
                PlannedRow(prescriptionId: "rx-\(id)-\(lift)", exerciseId: lift, repsMin: 3, repsMax: 5,
                           loadKg: sets.first { $0.exerciseId == lift && $0.setType == "working" }?.loadKg, loadEntry: "total", loggedEntry: "total",
                           sets: 3, tracking: "reps")
            },
            exercises: Self.recordNames))
    }

    public func sessionLifts() async -> Cached<SessionLifts>? {
        var lifts: [String: [String]] = [:]
        for s in Self.trained {
            for row in Self.sets(of: s.id) where lifts[s.id]?.contains(row.exerciseId) != true { lifts[s.id, default: []].append(row.exerciseId) }
        }
        return wrap(SessionLifts(lifts: lifts, exercises: Self.recordNames))
    }
}
