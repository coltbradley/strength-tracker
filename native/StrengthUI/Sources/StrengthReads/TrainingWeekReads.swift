// The Today and Week reads (ST-133): lifting and running side by side. One
// week of planned lifts, sessions and activities, with the server's own counts
// and sums. Running is never a dependency of strength: this is a read for two
// screens that show both, and no strength read goes through it.

import Foundation

public protocol TrainingWeekReads: Sendable {
    /// The server's answer for today alone, for a screen that has its own week.
    func picture() async -> Cached<TrainingPicture>?
    /// The Today glance and the account's current week.
    func today() async -> Cached<TrainingWeek>?
    /// A whole week with its totals: 0 is the account's current week, -1 the
    /// one before. The server says which week that is, not the device.
    func week(offset: Int) async -> Cached<TrainingWeek>?
}

public struct TrainingWeek: Codable, Sendable, Equatable {
    public var picture: TrainingPicture
    /// The athlete confirmed the season. A draft leads nothing.
    public var seasonConfirmed: Bool
    /// The Monday.
    public var weekStart: String
    /// Dated days of confirmed programs in the week.
    public var days: [PlannedDay]
    /// Days outside the week that a session in it was started from.
    public var otherDays: [PlannedDay]
    /// Sessions of the week, with those of the days either side, and every
    /// session started from one of `days`. The screens keep the local day.
    public var sessions: [HistorySession]
    public var setCounts: [SessionSetCount]
    public var activities: [Activity]
    public var loads: [SessionLoad]
    /// What today's planned lifts hold, in order. Empty for a Week read.
    public var lifts: [PlannedLift]
    public var exercises: [ExerciseName]
    public var counts: WeekCounts?
    /// Read for Week only.
    public var totals: WeekTotals?

    public init(picture: TrainingPicture, seasonConfirmed: Bool, weekStart: String, days: [PlannedDay] = [], otherDays: [PlannedDay] = [],
                sessions: [HistorySession] = [], setCounts: [SessionSetCount] = [], activities: [Activity] = [], loads: [SessionLoad] = [],
                lifts: [PlannedLift] = [], exercises: [ExerciseName] = [], counts: WeekCounts? = nil, totals: WeekTotals? = nil) {
        self.picture = picture
        self.seasonConfirmed = seasonConfirmed
        self.weekStart = weekStart
        self.days = days
        self.otherDays = otherDays
        self.sessions = sessions
        self.setCounts = setCounts
        self.activities = activities
        self.loads = loads
        self.lifts = lifts
        self.exercises = exercises
        self.counts = counts
        self.totals = totals
    }
}

/// One row of `v_strength_session_load` or `v_endurance_session_load`. An
/// unrated session has no `loadAu`, and an estimate only when the rule allows.
public struct SessionLoad: Codable, Hashable, Sendable {
    public var sourceId: String
    public var durationMin: Double?
    public var durationOver4h: Bool?
    public var loadAu: Double?
    public var loadAuEst: Double?

    public init(sourceId: String, durationMin: Double?, durationOver4h: Bool? = false, loadAu: Double?, loadAuEst: Double? = nil) {
        self.sourceId = sourceId
        self.durationMin = durationMin
        self.durationOver4h = durationOver4h
        self.loadAu = loadAu
        self.loadAuEst = loadAuEst
    }

    enum CodingKeys: String, CodingKey {
        case sourceId = "source_id", durationMin = "duration_min", durationOver4h = "duration_over_4h"
        case loadAu = "load_au", loadAuEst = "load_au_est"
    }
}

/// One `prescriptions` row, without its load: planned loads need the staging
/// rules in docs/rules/loads.md, which have no Swift port yet.
public struct PlannedLift: Codable, Hashable, Sendable {
    public var plannedWorkoutId: String
    public var exerciseId: String
    public var position: Int

    public init(plannedWorkoutId: String, exerciseId: String, position: Int) {
        self.plannedWorkoutId = plannedWorkoutId
        self.exerciseId = exerciseId
        self.position = position
    }

    enum CodingKeys: String, CodingKey { case position, plannedWorkoutId = "planned_workout_id", exerciseId = "exercise_id" }
}

/// One `v_weekly_continuity` row: counts beside the athlete's own minimums.
public struct WeekCounts: Codable, Hashable, Sendable {
    public var lifts: Int
    public var runs: Int
    public var walksHikes: Int
    public var minLifts: Int?
    public var minRuns: Int?
    /// Confirmed disruptions that overlap the week.
    public var disruptionKinds: [String]?

    public init(lifts: Int, runs: Int, walksHikes: Int = 0, minLifts: Int? = nil, minRuns: Int? = nil, disruptionKinds: [String]? = nil) {
        self.lifts = lifts
        self.runs = runs
        self.walksHikes = walksHikes
        self.minLifts = minLifts
        self.minRuns = minRuns
        self.disruptionKinds = disruptionKinds
    }

    enum CodingKeys: String, CodingKey {
        case lifts, runs, walksHikes = "walks_hikes", minLifts = "min_lifts", minRuns = "min_runs", disruptionKinds = "disruption_kinds"
    }
}

/// The week's sums. A nil row is a week the server has nothing for.
public struct WeekTotals: Codable, Sendable, Equatable {
    public var load: WeekLoad?
    public var legs: WeekLegs?
    public var plan: WeekPlan?

    public init(load: WeekLoad? = nil, legs: WeekLegs? = nil, plan: WeekPlan? = nil) {
        self.load = load
        self.legs = legs
        self.plan = plan
    }
}

/// One `v_weekly_load_vs_usual` row.
public struct WeekLoad: Codable, Sendable, Equatable {
    public var weekStart: String
    public var loadAu: Double?
    public var loadAuEst: Double?
    public var sessions: Int
    public var ratedSessions: Int
    public var estimatedSessions: Int
    public var withheldSessions: Int
    public var coverageMet: Bool
    public var usualMinAu: Double?
    public var usualMaxAu: Double?
    public var usualWeeks: Int?

    enum CodingKeys: String, CodingKey {
        case sessions, weekStart = "week_start", loadAu = "load_au", loadAuEst = "load_au_est"
        case ratedSessions = "rated_sessions", estimatedSessions = "estimated_sessions", withheldSessions = "withheld_sessions"
        case coverageMet = "coverage_met", usualMinAu = "usual_min_au", usualMaxAu = "usual_max_au", usualWeeks = "usual_weeks"
    }

    /// The same shape as Today's line, by the rule `training_picture_today`
    /// applies to this row: no usual range unless the week's coverage is met.
    public var line: LoadLine {
        var usual: LoadBand?
        if coverageMet, let low = usualMinAu, let high = usualMaxAu { usual = LoadBand(minAu: low, maxAu: high, weeks: usualWeeks ?? 0) }
        return LoadLine(
            weekStart: weekStart, loadAu: loadAu, loadAuEst: loadAuEst, sessions: sessions, ratedSessions: ratedSessions,
            estimatedSessions: estimatedSessions, withheldSessions: withheldSessions, usual: usual,
            usualMissing: usual != nil ? nil : coverageMet ? "vs usual: not enough data" : "vs usual: not enough rated sessions"
        )
    }

    public init(weekStart: String, loadAu: Double?, loadAuEst: Double? = nil, sessions: Int, ratedSessions: Int, estimatedSessions: Int = 0,
                withheldSessions: Int = 0, coverageMet: Bool, usualMinAu: Double? = nil, usualMaxAu: Double? = nil, usualWeeks: Int? = nil) {
        self.weekStart = weekStart
        self.loadAu = loadAu
        self.loadAuEst = loadAuEst
        self.sessions = sessions
        self.ratedSessions = ratedSessions
        self.estimatedSessions = estimatedSessions
        self.withheldSessions = withheldSessions
        self.coverageMet = coverageMet
        self.usualMinAu = usualMinAu
        self.usualMaxAu = usualMaxAu
        self.usualWeeks = usualWeeks
    }
}

/// One `v_legs_weekly` row: the week's running and its lower-body working sets.
public struct WeekLegs: Codable, Sendable, Equatable {
    public var runs: Int
    public var runMovingMin: Double?
    public var runKm: Double?
    public var runsWithoutDistance: Int
    public var ascentM: Double?
    public var runsWithoutAscent: Int
    public var descentM: Double?
    public var runsWithoutDescent: Int
    public var quadricepsSets: Double
    public var glutesSets: Double
    public var hamstringsSets: Double
    public var calvesSets: Double
    public var adductorsSets: Double

    public init(runs: Int, runMovingMin: Double?, runKm: Double?, runsWithoutDistance: Int = 0, ascentM: Double?, runsWithoutAscent: Int = 0,
                descentM: Double?, runsWithoutDescent: Int = 0, quadricepsSets: Double = 0, glutesSets: Double = 0,
                hamstringsSets: Double = 0, calvesSets: Double = 0, adductorsSets: Double = 0) {
        self.runs = runs
        self.runMovingMin = runMovingMin
        self.runKm = runKm
        self.runsWithoutDistance = runsWithoutDistance
        self.ascentM = ascentM
        self.runsWithoutAscent = runsWithoutAscent
        self.descentM = descentM
        self.runsWithoutDescent = runsWithoutDescent
        self.quadricepsSets = quadricepsSets
        self.glutesSets = glutesSets
        self.hamstringsSets = hamstringsSets
        self.calvesSets = calvesSets
        self.adductorsSets = adductorsSets
    }

    enum CodingKeys: String, CodingKey {
        case runs, runMovingMin = "run_moving_min", runKm = "run_km", runsWithoutDistance = "runs_without_distance"
        case ascentM = "ascent_m", runsWithoutAscent = "runs_without_ascent", descentM = "descent_m", runsWithoutDescent = "runs_without_descent"
        case quadricepsSets = "quadriceps_sets", glutesSets = "glutes_sets", hamstringsSets = "hamstrings_sets"
        case calvesSets = "calves_sets", adductorsSets = "adductors_sets"
    }
}

/// One `v_weekly_summary` row: the week's lifting, and its two plan counts,
/// which are never divided (AGENTS.md, Plans: weekly summary). They include days of programs not yet confirmed.
public struct WeekPlan: Codable, Sendable, Equatable {
    public var plannedDays: Int
    public var plannedDaysDone: Int
    public var sessions: Int?
    public var workingSets: Int?
    public var tonnageKg: Double?

    public init(plannedDays: Int, plannedDaysDone: Int, sessions: Int? = nil, workingSets: Int? = nil, tonnageKg: Double? = nil) {
        self.plannedDays = plannedDays
        self.plannedDaysDone = plannedDaysDone
        self.sessions = sessions
        self.workingSets = workingSets
        self.tonnageKg = tonnageKg
    }

    enum CodingKeys: String, CodingKey {
        case sessions, plannedDays = "planned_days", plannedDaysDone = "planned_days_done", workingSets = "working_sets", tonnageKg = "tonnage_kg"
    }
}
