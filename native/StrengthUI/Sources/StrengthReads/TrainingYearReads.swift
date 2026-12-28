// One calendar year of everything trained, for the Year page. Rows only: which
// of them count, on which day and in what words is `TrainingYear`.

import Foundation

public protocol TrainingYearReads: Sendable {
    /// Every workout and counted activity of `year`, and of a day either side of
    /// it: the page cuts at the account's own midnight. All of it, or the last
    /// whole answer. A year that is `finished` answers from its copy of today,
    /// unless it is asked for `again`.
    func trainingYear(_ year: Int, finished: Bool, again: Bool) async -> Cached<TrainingYearRecord>?
}

/// A workout with at least one set.
public struct YearSession: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Its planned day's name.
    public var label: String?
    public var startedAt: String
    /// nil: never finished.
    public var endedAt: String?
    public var workingSets: Int
    /// Load times reps over its working sets, summed from the server's rows.
    public var tonnageKg: Double

    public init(id: String, label: String? = nil, startedAt: String, endedAt: String?, workingSets: Int, tonnageKg: Double) {
        self.id = id
        self.label = label
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.workingSets = workingSets
        self.tonnageKg = tonnageKg
    }
}

/// One lift in one workout.
public struct YearLift: Codable, Equatable, Sendable {
    public var sessionId: String
    public var exerciseId: String
    /// nil: no set the estimate can be made from.
    public var e1rmKg: Double?
    /// The heaviest working load, and the most reps with it. nil where nothing was loaded.
    public var topKg: Double?
    public var topReps: Int?

    public init(sessionId: String, exerciseId: String, e1rmKg: Double? = nil, topKg: Double? = nil, topReps: Int? = nil) {
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.e1rmKg = e1rmKg
        self.topKg = topKg
        self.topReps = topReps
    }
}

public struct TrainingYearRecord: Codable, Equatable, Sendable {
    public var year: Int
    public var sessions: [YearSession]
    public var lifts: [YearLift]
    public var activities: [Activity]
    public var exercises: [ExerciseName]
    /// The server's main lifts of today, in their order.
    public var mainLifts: [String]
    /// When the first workout or activity of all began; nil when there is none.
    public var earliest: String?

    public init(year: Int, sessions: [YearSession] = [], lifts: [YearLift] = [], activities: [Activity] = [], exercises: [ExerciseName] = [],
                mainLifts: [String] = [], earliest: String? = nil) {
        self.year = year
        self.sessions = sessions
        self.lifts = lifts
        self.activities = activities
        self.exercises = exercises
        self.mainLifts = mainLifts
        self.earliest = earliest
    }
}
