// What the record's pages read: one lift, one past session, and the lifts of
// every session. The rows are shared with the iPhone's own reads (StrengthSync),
// which lay the phone's log over them; the Mac has no log, so these are the whole answer.

import Foundation

public protocol RecordReads: Sendable {
    /// One lift: its estimates, records, newest sets, weekly sets and goal.
    /// `chartedFrom` is the first day of the chart, `weeksFrom` a Monday (YYYY-MM-DD).
    func lift(id: String, chartedFrom: String, weeksFrom: String) async -> Cached<LiftRecord>?
    /// One session with its sets, notes, skips and what its plan asked for.
    func session(id: String) async -> Cached<SessionRecord>?
    /// Which lifts every session holds, in the order they were finished.
    func sessionLifts() async -> Cached<SessionLifts>?
}

// MARK: Rows

/// `v_strength_benchmark_points`: the best single set at one load in one session.
public struct RepRecord: Codable, Equatable, Sendable, Identifiable {
    public var kind: String
    public var loadKg: Double
    /// "reps" or "seconds".
    public var measure: String
    public var sessionId: String
    public var performedAt: String
    public var bestValue: Double
    public var id: String { "\(kind)|\(loadKg)|\(sessionId)" }
    enum CodingKeys: String, CodingKey {
        case kind, measure
        case loadKg = "load_kg", sessionId = "session_id", performedAt = "performed_at", bestValue = "best_value"
    }
    public init(kind: String, loadKg: Double, measure: String, sessionId: String, performedAt: String, bestValue: Double) {
        self.kind = kind
        self.loadKg = loadKg
        self.measure = measure
        self.sessionId = sessionId
        self.performedAt = performedAt
        self.bestValue = bestValue
    }

    /// The record at each load, heaviest first: the view's row with the most
    /// reps (or seconds), the earliest one when it was only equalled since.
    public static func best(_ points: [RepRecord]) -> [RepRecord] {
        var by: [String: RepRecord] = [:]
        for p in points {
            let key = "\(p.kind)|\(p.loadKg)"
            if let held = by[key], held.bestValue > p.bestValue
                || (held.bestValue == p.bestValue && held.performedAt <= p.performedAt) { continue }
            by[key] = p
        }
        return by.values.sorted { $0.loadKg != $1.loadKg ? $0.loadKg > $1.loadKg : $0.kind < $1.kind }
    }
}

/// `v_goal_progress`.
public struct GoalProgress: Codable, Equatable, Sendable, Identifiable {
    /// nil while the pin is on its way to the server.
    public var goalId: String?
    public var exerciseId: String
    public var exerciseName: String?
    public var targetE1rmKg: Double
    public var targetDate: String?
    /// Best of the last 45 days.
    public var recentBestE1rmKg: Double?
    public var alltimeBestE1rmKg: Double?
    public var pctOfTarget: Double?
    public var id: String { exerciseId }
    enum CodingKeys: String, CodingKey {
        case goalId = "goal_id", exerciseId = "exercise_id", exerciseName = "exercise_name"
        case targetE1rmKg = "target_e1rm_kg", targetDate = "target_date", recentBestE1rmKg = "recent_best_e1rm_kg"
        case alltimeBestE1rmKg = "alltime_best_e1rm_kg", pctOfTarget = "pct_of_target"
    }
    public init(goalId: String?, exerciseId: String, exerciseName: String? = nil, targetE1rmKg: Double,
                targetDate: String? = nil, recentBestE1rmKg: Double? = nil, alltimeBestE1rmKg: Double? = nil,
                pctOfTarget: Double? = nil) {
        self.goalId = goalId
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.targetE1rmKg = targetE1rmKg
        self.targetDate = targetDate
        self.recentBestE1rmKg = recentBestE1rmKg
        self.alltimeBestE1rmKg = alltimeBestE1rmKg
        self.pctOfTarget = pctOfTarget
    }
}

public struct SetNote: Codable, Equatable, Sendable {
    public var setId: String
    public var note: String
    enum CodingKeys: String, CodingKey { case note, setId = "set_id" }
    public init(setId: String, note: String) {
        self.setId = setId
        self.note = note
    }
}

/// One prescription as a session answered it, from `v_adherence`: the load is
/// the one planned for that day, a percentage of that day's training max included.
public struct PlannedRow: Codable, Equatable, Sendable {
    public var prescriptionId: String
    public var exerciseId: String
    public var repsMin: Int
    public var repsMax: Int
    public var loadKg: Double?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var loggedEntry: String?
    /// From the prescription itself; the view does not carry them.
    public var sets: Int?
    public var tracking: String?
    enum CodingKeys: String, CodingKey {
        case sets, tracking
        case prescriptionId = "prescription_id", exerciseId = "exercise_id", repsMin = "reps_min", repsMax = "reps_max"
        case loadKg = "prescribed_load_kg", loadEntry = "prescribed_load_entry", enteredLoad = "prescribed_entered_load"
        case enteredUnit = "prescribed_entered_unit", loggedEntry = "actual_load_entry"
    }
    public init(prescriptionId: String, exerciseId: String, repsMin: Int, repsMax: Int, loadKg: Double? = nil, loadEntry: String? = nil,
                enteredLoad: Double? = nil, enteredUnit: String? = nil, loggedEntry: String? = nil, sets: Int? = nil, tracking: String? = nil) {
        self.prescriptionId = prescriptionId
        self.exerciseId = exerciseId
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.loadKg = loadKg
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.loggedEntry = loggedEntry
        self.sets = sets
        self.tracking = tracking
    }
}

/// One row of `v_live_sets`, as a page of the record needs it.
public struct LoggedRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionId: String
    public var exerciseId: String
    /// "warmup", "working" or "backoff".
    public var setType: String
    public var loadKg: Double
    public var reps: Int
    public var performedAt: String
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    /// Optional and never filled in: nil is not easy (AGENTS.md, RPE).
    public var rpe: Double?
    public var durationSeconds: Int?
    enum CodingKeys: String, CodingKey {
        case id, reps, rpe
        case sessionId = "session_id", exerciseId = "exercise_id", setType = "set_type", loadKg = "load_kg", performedAt = "performed_at"
        case loadEntry = "load_entry", enteredLoad = "entered_load", enteredUnit = "entered_unit", durationSeconds = "duration_seconds"
    }
    public init(id: String, sessionId: String, exerciseId: String, setType: String = "working", loadKg: Double, reps: Int, performedAt: String,
                loadEntry: String? = "total", enteredLoad: Double? = nil, enteredUnit: String? = nil, rpe: Double? = nil, durationSeconds: Int? = nil) {
        self.id = id
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.setType = setType
        self.loadKg = loadKg
        self.reps = reps
        self.performedAt = performedAt
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.rpe = rpe
        self.durationSeconds = durationSeconds
    }
}

/// `session_skips`: what was left out, as written at Finish.
public struct SkippedRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var exerciseId: String
    /// "exercise" or "warmups".
    public var scope: String
    public var reason: String?
    enum CodingKeys: String, CodingKey { case id, scope, reason, exerciseId = "exercise_id" }
    public init(id: String, exerciseId: String, scope: String = "exercise", reason: String? = nil) {
        self.id = id
        self.exerciseId = exerciseId
        self.scope = scope
        self.reason = reason
    }
}

/// One session's own row, with the note written about it.
public struct SessionRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var plannedWorkoutId: String?
    public var startedAt: String
    public var endedAt: String?
    public var sessionRpe: Double?
    public var notes: String?
    enum CodingKeys: String, CodingKey {
        case id, notes
        case plannedWorkoutId = "planned_workout_id", startedAt = "started_at", endedAt = "ended_at", sessionRpe = "session_rpe"
    }
    public init(id: String, plannedWorkoutId: String? = nil, startedAt: String, endedAt: String? = nil, sessionRpe: Double? = nil, notes: String? = nil) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sessionRpe = sessionRpe
        self.notes = notes
    }
}

// MARK: Answers

public struct LiftRecord: Codable, Equatable, Sendable {
    /// nil when the lift is not this account's to see.
    public var name: String?
    /// The highest session estimate ever.
    public var best: BestE1rmPoint?
    /// Newest first: 26 weeks of them and more.
    public var recent: [BestE1rmPoint]
    /// The best at each load, over the whole log.
    public var records: [RepRecord]
    /// Every session's best at every load, over the weeks the page charts.
    public var points: [RepRecord]
    /// Newest first, warm-ups included.
    public var sets: [LoggedRow]
    public var hasOlderSets: Bool
    /// Working sets by the Monday of their week.
    public var weeks: [String: Int]
    public var goal: GoalProgress?
    public init(name: String?, best: BestE1rmPoint?, recent: [BestE1rmPoint], records: [RepRecord], points: [RepRecord], sets: [LoggedRow],
                hasOlderSets: Bool, weeks: [String: Int], goal: GoalProgress?) {
        self.name = name
        self.best = best
        self.recent = recent
        self.records = records
        self.points = points
        self.sets = sets
        self.hasOlderSets = hasOlderSets
        self.weeks = weeks
        self.goal = goal
    }
}

public struct SessionRecord: Codable, Equatable, Sendable {
    /// nil when there is no such session, or it was discarded.
    public var session: SessionRow?
    /// Its planned day, when it had one that still exists.
    public var day: PlannedDay?
    /// In the order they were done.
    public var sets: [LoggedRow]
    public var notes: [SetNote]
    public var skips: [SkippedRow]
    public var planned: [PlannedRow]
    public var exercises: [ExerciseName]
    public init(session: SessionRow?, day: PlannedDay? = nil, sets: [LoggedRow] = [], notes: [SetNote] = [], skips: [SkippedRow] = [],
                planned: [PlannedRow] = [], exercises: [ExerciseName] = []) {
        self.session = session
        self.day = day
        self.sets = sets
        self.notes = notes
        self.skips = skips
        self.planned = planned
        self.exercises = exercises
    }
}

public struct SessionLifts: Codable, Equatable, Sendable {
    /// Exercise ids by session, in the order they were finished.
    public var lifts: [String: [String]]
    public var exercises: [ExerciseName]
    public init(lifts: [String: [String]], exercises: [ExerciseName]) {
        self.lifts = lifts
        self.exercises = exercises
    }
}
