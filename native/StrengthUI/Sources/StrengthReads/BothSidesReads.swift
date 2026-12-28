// The read behind "Lifting and running": the days of both sides, to lay beside
// each other. Rows only, nothing worked out here. A page of its own reads it, so
// the lifting screens never wait on a run (AGENTS.md, Endurance and wellbeing).

import Foundation

public protocol BothSidesReads: Sendable {
    /// Every finished lifting session, run and ski day of the window, and the
    /// nights and check-ins from four weeks before it.
    func bothSides(_ window: TrendWindow) async -> Cached<BothSidesData>?
}

/// The working sets of one lift in one session, counted from `v_live_sets`.
public struct LiftedSets: Codable, Hashable, Sendable {
    public var sessionId: String
    public var exerciseId: String
    public var sets: Int
    public init(sessionId: String, exerciseId: String, sets: Int) {
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.sets = sets
    }
}

/// `exercises.primary_muscles`.
public struct LiftMuscles: Codable, Hashable, Sendable {
    public var id: String
    public var primary: [String]?
    public init(id: String, primary: [String]?) {
        self.id = id
        self.primary = primary
    }
    enum CodingKeys: String, CodingKey { case id, primary = "primary_muscles" }
}

/// A `v_checkins_local` row with an energy answer, and when it was given.
public struct EnergyAnswer: Codable, Hashable, Sendable {
    public var recordedAt: String
    /// morning, midday or evening: energy is only compared within one.
    public var bucket: String
    @LossyNumber public var energy: Double?
    public init(recordedAt: String, bucket: String, energy: Double?) {
        self.recordedAt = recordedAt
        self.bucket = bucket
        _energy = LossyNumber(wrappedValue: energy)
    }
    enum CodingKeys: String, CodingKey { case bucket, energy, recordedAt = "recorded_at" }
}

public struct BothSidesData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var sessions: [HistorySession]
    public var sets: [LiftedSets]
    public var muscles: [LiftMuscles]
    /// Each lift's best estimate in each session.
    public var bests: [BestE1rmPoint]
    /// Runs, ski days and everything else but lifting.
    public var activities: [Activity]
    public var anchors: [RunAnchor]
    public var nights: [WellnessNight]
    public var energy: [EnergyAnswer]

    public init(window: TrendWindow, sessions: [HistorySession] = [], sets: [LiftedSets] = [], muscles: [LiftMuscles] = [],
                bests: [BestE1rmPoint] = [], activities: [Activity] = [], anchors: [RunAnchor] = [], nights: [WellnessNight] = [],
                energy: [EnergyAnswer] = []) {
        self.window = window
        self.sessions = sessions
        self.sets = sets
        self.muscles = muscles
        self.bests = bests
        self.activities = activities
        self.anchors = anchors
        self.nights = nights
        self.energy = energy
    }
}
