// The Trends reads (ST-134, TP-15; training-picture spec 3.3 to 3.6 and 4):
// one method per block, so each block loads, fails and goes stale on its own and
// the strength ones never wait on a running one (AGENTS.md, Endurance and
// wellbeing). Every figure is a server view's: nothing here is computed.

import Foundation

public protocol TrainingTrendsReads: TrainingYearReads, RunTotalsReads {
    /// The season's lead and the leads of the confirmed current phases.
    func trendsLead() async -> Cached<LeadSnapshot>?
    /// Weekly load beside the athlete's usual range, and the two load lines.
    func loadTrend(_ window: TrendWindow) async -> Cached<LoadTrendData>?
    /// The panel lifts, their weekly e1RM, and benchmarks at a fixed load.
    func strengthPanel(_ window: TrendWindow) async -> Cached<StrengthPanelData>?
    /// Weekly running and lower-body sets.
    func legsTrend(_ window: TrendWindow) async -> Cached<LegsTrendData>?
    /// Minutes by intensity and best efforts per run (the server keeps the last
    /// 56 days), and the confirmed anchors.
    func runIntensity(_ window: TrendWindow) async -> Cached<RunIntensityData>?
    /// The server's fatigue flags, and this week's rep records on the panel lifts.
    func noticing(_ window: TrendWindow) async -> Cached<NoticingData>?
    /// Weekly sets per muscle.
    func muscleSets(_ window: TrendWindow) async -> Cached<MuscleData>?
    /// Working sets and weight moved per week.
    func lifting(_ window: TrendWindow) async -> Cached<LiftingData>?
    /// Check-in energy, the watch's signals and weight, each on its own, with
    /// the last 28 days of each.
    func body(_ window: TrendWindow) async -> Cached<BodyData>?
}

/// Whole weeks ending with the one `today` is in.
public struct TrendWindow: Codable, Hashable, Sendable {
    public var weeks: Int
    /// The Monday the window starts on (YYYY-MM-DD).
    public var since: String
    /// The athlete's local date when this was asked. Kept in each answer, so a
    /// saved one is never read as covering days it does not.
    public var today: String
    public init(weeks: Int, since: String, today: String) {
        self.weeks = weeks
        self.since = since
        self.today = today
    }
}

/// A nullable Postgres `numeric`, which can reach JSON as a number or a
/// string. nil is "unknown", never zero.
@propertyWrapper
public struct LossyNumber: Codable, Hashable, Sendable {
    public var wrappedValue: Double?
    public init(wrappedValue: Double?) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            wrappedValue = nil
        } else if let d = try? c.decode(Double.self) {
            wrappedValue = d
        } else if let d = Double(try c.decode(String.self)) {
            wrappedValue = d
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a number")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if let wrappedValue { try c.encode(wrappedValue) } else { try c.encodeNil() }
    }
}

// MARK: Lead

/// `block_lead` of one `plan_phases` row; nil inherits the season's lead.
public struct PhaseLead: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var blockLead: String?
    enum CodingKeys: String, CodingKey { case id, name, blockLead = "block_lead" }
}

public struct LeadSnapshot: Codable, Sendable, Equatable {
    /// strength, endurance or balanced; nil when the season names none.
    public var seasonLead: String?
    public var hasSeason: Bool
    /// The confirmed current phases (`v_phase_state`), each once.
    public var current: [PhaseLead]
}

// MARK: Load

/// One `v_weekly_load_vs_usual` row.
public struct LoadWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    public var inProgress: Bool
    public var sessions: Int
    public var ratedSessions: Int
    public var estimatedSessions: Int
    /// Sessions whose source keeps their load out of these sums.
    public var withheldSessions: Int
    @LossyNumber public var loadAu: Double?
    @LossyNumber public var loadAuEst: Double?
    public var coverageMet: Bool
    public var usualWeeks: Int
    @LossyNumber public var usualMinAu: Double?
    @LossyNumber public var usualMedianAu: Double?
    @LossyNumber public var usualMaxAu: Double?

    enum CodingKeys: String, CodingKey {
        case sessions
        case weekStart = "week_start", inProgress = "in_progress", ratedSessions = "rated_sessions"
        case estimatedSessions = "estimated_sessions", withheldSessions = "withheld_sessions"
        case loadAu = "load_au", loadAuEst = "load_au_est", coverageMet = "coverage_met", usualWeeks = "usual_weeks"
        case usualMinAu = "usual_min_au", usualMedianAu = "usual_median_au", usualMaxAu = "usual_max_au"
    }
}

/// One `v_weekly_session_load` row: a week's load on one side, the estimates
/// for its unrated sessions apart.
public struct LoadSide: Codable, Hashable, Sendable {
    public var weekStart: String
    /// strength, running or other.
    public var modality: String
    @LossyNumber public var loadAu: Double?
    @LossyNumber public var loadAuEst: Double?
    enum CodingKeys: String, CodingKey { case modality, weekStart = "week_start", loadAu = "load_au", loadAuEst = "load_au_est" }
}

/// One `v_load_trend` row: a day on the 6-week and 7-day load lines.
public struct LoadDay: Codable, Hashable, Sendable {
    public var localDate: String
    @LossyNumber public var au42PerDay: Double?
    @LossyNumber public var au7PerDay: Double?
    public var sessions7d: Int
    public var withheldSessions7d: Int
    public var coverage42dMet: Bool
    public var coverage7dMet: Bool

    enum CodingKeys: String, CodingKey {
        case localDate = "local_date", au42PerDay = "au42_per_day", au7PerDay = "au7_per_day"
        case sessions7d = "sessions_7d", withheldSessions7d = "withheld_sessions_7d"
        case coverage42dMet = "coverage_42d_met", coverage7dMet = "coverage_7d_met"
    }
}

public struct LoadTrendData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var weeks: [LoadWeek]
    public var sides: [LoadSide]
    public var days: [LoadDay]
}

// MARK: Strength

/// One `v_primary_lifts` row. `exerciseName` is untrusted text: shown plain.
public struct PrimaryLift: Codable, Hashable, Sendable {
    public var exerciseId: String
    public var exerciseName: String
    public var slot: Int?
    public var pinned: Bool
    /// e1rm, fixed_load or no_data.
    public var chart: String
    public var fixedKind: String?
    @LossyNumber public var fixedLoadKg: Double?

    enum CodingKeys: String, CodingKey {
        case slot, pinned, chart
        case exerciseId = "exercise_id", exerciseName = "exercise_name"
        case fixedKind = "fixed_kind", fixedLoadKg = "fixed_load_kg"
    }
}

/// One `v_primary_lift_trend` row: a week with an e1RM set of a panel lift.
public struct PrimaryLiftWeek: Codable, Hashable, Sendable {
    public var exerciseId: String
    public var weekStart: String
    @LossyNumber public var bestE1rmKg: Double?
    public var e1rmSets: Int
    public var sessions: Int
    public var repPrs: Int
    @LossyNumber public var medianE1rmKg: Double?
    public var medianPoints: Int
    @LossyNumber public var bandLowKg: Double?
    @LossyNumber public var bandHighKg: Double?
    public var compareWeekStart: String?
    /// steady, up, down or not_enough_data.
    public var status: String

    enum CodingKeys: String, CodingKey {
        case sessions, status
        case exerciseId = "exercise_id", weekStart = "week_start", bestE1rmKg = "best_e1rm_kg", e1rmSets = "e1rm_sets"
        case repPrs = "rep_prs", medianE1rmKg = "median_e1rm_kg", medianPoints = "median_points"
        case bandLowKg = "band_low_kg", bandHighKg = "band_high_kg", compareWeekStart = "compare_week_start"
    }
}

/// One `v_strength_benchmark_points` row: a session's best set at one load.
public struct BenchmarkPoint: Codable, Hashable, Sendable {
    public var exerciseId: String
    /// rep_capacity, hold_time, unilateral or hop_test.
    public var kind: String
    @LossyNumber public var loadKg: Double?
    /// reps or seconds.
    public var measure: String
    public var sessionId: String
    public var localDate: String
    @LossyNumber public var bestValue: Double?

    enum CodingKeys: String, CodingKey {
        case kind, measure
        case exerciseId = "exercise_id", loadKg = "load_kg", sessionId = "session_id"
        case localDate = "local_date", bestValue = "best_value"
    }
}

public struct StrengthPanelData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var lifts: [PrimaryLift]
    public var weeks: [PrimaryLiftWeek]
    /// The series the panel's fixed-load lifts are drawn from.
    public var fixed: [BenchmarkPoint]
    /// Holds, one-limb reps and hops of the last 12 weeks, for any exercise.
    public var benchmarks: [BenchmarkPoint]
    /// Names of the benchmarks' exercises.
    public var names: [ExerciseName]
}

// MARK: Worth noticing

/// One `v_strength_fatigue_flags` row. It stands until the lift is trained
/// again, so its date matters.
public struct FatigueFlag: Codable, Hashable, Sendable {
    public var exerciseId: String
    /// e1rm_down, rpe_up_at_load (rated sets only) or missed_reps.
    public var flag: String
    public var latestPerformedAt: String
    enum CodingKeys: String, CodingKey { case flag, exerciseId = "exercise_id", latestPerformedAt = "latest_performed_at" }
}

/// The rep records of one `v_primary_lift_trend` week.
public struct RepRecords: Codable, Hashable, Sendable {
    public var exerciseId: String
    public var weekStart: String
    public var repPrs: Int
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", weekStart = "week_start", repPrs = "rep_prs" }
}

public struct NoticingData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var flags: [FatigueFlag]
    public var records: [RepRecords]
    public var names: [ExerciseName]
}

// MARK: Muscles

/// One `v_weekly_fractional_sets` row. A muscle not trained that week has none.
public struct MuscleWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    public var muscle: String
    @LossyNumber public var sets: Double?
    public var belowMinimum: Bool
    enum CodingKeys: String, CodingKey {
        case muscle, weekStart = "week_start", sets = "fractional_sets", belowMinimum = "below_minimum_dose"
    }
}

public struct MuscleData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var weeks: [MuscleWeek]
}

// MARK: Lifting

/// The lifting of one `v_weekly_summary` row.
public struct LiftingWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    public var workingSets: Int
    @LossyNumber public var tonnageKg: Double?
    enum CodingKeys: String, CodingKey { case weekStart = "week_start", workingSets = "working_sets", tonnageKg = "tonnage_kg" }
}

public struct LiftingData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var weeks: [LiftingWeek]
}

// MARK: Legs

/// One `v_legs_weekly` row. Only weeks with a run or a lower-body set have one.
public struct LegsWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    public var inProgress: Bool
    public var runs: Int
    public var eventRuns: Int
    @LossyNumber public var runMovingMin: Double?
    @LossyNumber public var runKm: Double?
    public var runsWithoutDistance: Int
    @LossyNumber public var longRunMin: Double?
    /// The spike cap in force on the day of that run.
    @LossyNumber public var longRunMinCap: Double?
    @LossyNumber public var ascentM: Double?
    public var runsWithoutAscent: Int
    @LossyNumber public var ascentUsualMin: Double?
    @LossyNumber public var ascentUsualMax: Double?
    public var ascentUsualWeeks: Int
    @LossyNumber public var descentM: Double?
    public var runsWithoutDescent: Int
    @LossyNumber public var descentUsualMin: Double?
    @LossyNumber public var descentUsualMax: Double?
    public var descentUsualWeeks: Int
    @LossyNumber public var quadricepsSets: Double?
    @LossyNumber public var glutesSets: Double?
    @LossyNumber public var hamstringsSets: Double?
    @LossyNumber public var calvesSets: Double?
    @LossyNumber public var adductorsSets: Double?
    @LossyNumber public var minDoseSets: Double?

    enum CodingKeys: String, CodingKey {
        case runs
        case weekStart = "week_start", inProgress = "in_progress", eventRuns = "event_runs"
        case runMovingMin = "run_moving_min", runKm = "run_km", runsWithoutDistance = "runs_without_distance"
        case longRunMin = "long_run_elapsed_min", longRunMinCap = "long_run_elapsed_min_cap"
        case ascentM = "ascent_m", runsWithoutAscent = "runs_without_ascent"
        case ascentUsualMin = "ascent_usual_min", ascentUsualMax = "ascent_usual_max", ascentUsualWeeks = "ascent_usual_weeks"
        case descentM = "descent_m", runsWithoutDescent = "runs_without_descent"
        case descentUsualMin = "descent_usual_min", descentUsualMax = "descent_usual_max", descentUsualWeeks = "descent_usual_weeks"
        case quadricepsSets = "quadriceps_sets", glutesSets = "glutes_sets", hamstringsSets = "hamstrings_sets"
        case calvesSets = "calves_sets", adductorsSets = "adductors_sets", minDoseSets = "min_dose_sets"
    }
}

public struct LegsTrendData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var weeks: [LegsWeek]
}

// MARK: Running intensity

/// One `v_run_domain_time` row, dated. What could not be placed in a domain is
/// `notEvaluableS`, never moderate.
public struct RunDomains: Codable, Hashable, Sendable {
    public var activityId: String
    public var startedAt: String
    public var sport: String
    public var moderateS: Int
    public var heavyS: Int
    public var severeS: Int
    public var notEvaluableS: Int?
    /// aet_hr, lthr_default or nil (no anchor).
    public var lowerBasis: String?
    /// power, speed, hr_proxy or nil (no anchor).
    public var upperBasis: String?

    enum CodingKeys: String, CodingKey {
        case sport
        case activityId = "activity_id", startedAt = "started_at", moderateS = "moderate_s", heavyS = "heavy_s"
        case severeS = "severe_s", notEvaluableS = "not_evaluable_s", lowerBasis = "lower_basis", upperBasis = "upper_basis"
    }
}

/// One `v_run_best_efforts` row: a run's best average speed over a duration.
public struct RunBestEffort: Codable, Hashable, Sendable {
    public var activityId: String
    public var startedAt: String
    public var sport: String
    public var durationS: Int
    @LossyNumber public var bestSpeedMps: Double?

    enum CodingKeys: String, CodingKey {
        case sport
        case activityId = "activity_id", startedAt = "started_at", durationS = "duration_s", bestSpeedMps = "best_speed_mps"
    }
}

/// One `v_zone_sets` row: a live anchor the athlete confirmed.
public struct RunAnchor: Codable, Hashable, Sendable {
    /// critical_speed (m/s), aet_hr, lthr (bpm) or critical_power (W).
    public var anchor: String
    public var method: String
    public var confidence: String
    @LossyNumber public var value: Double?
    public var powerSource: String?
    public var inUse: Bool
    public var measuredOn: String
    public var stale: Bool
    public var staleReason: String?

    enum CodingKeys: String, CodingKey {
        case anchor, method, confidence, value, stale
        case powerSource = "power_source", inUse = "in_use", measuredOn = "measured_on", staleReason = "stale_reason"
    }
}

public struct RunIntensityData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var runs: [RunDomains]
    public var efforts: [RunBestEffort]
    public var anchors: [RunAnchor]
}

// MARK: Body

/// One `v_wellbeing_signals` row: check-in energy in one part of the day.
public struct EnergySignal: Codable, Hashable, Sendable {
    /// energy_morning and so on; never averaged across parts of the day.
    public var item: String
    @LossyNumber public var recentMean: Double?
    public var recentN: Int
    public var baselineN: Int
    /// nil when the server says it cannot be judged yet.
    public var lower: Bool?
    enum CodingKeys: String, CodingKey {
        case item, lower, recentMean = "recent_mean", recentN = "recent_n", baselineN = "baseline_n"
    }
}

/// One `v_checkins_local` row with an energy answer, 1 to 5.
public struct EnergyCheckIn: Codable, Hashable, Sendable {
    public var localDate: String
    /// morning, midday or evening.
    public var bucket: String
    @LossyNumber public var energy: Double?
    enum CodingKeys: String, CodingKey { case bucket, energy, localDate = "local_date" }
}

public struct BodyData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var energy: [EnergySignal]
    public var checkIns: [EnergyCheckIn]
    public var signals: [WellnessSignal]
    public var nights: [WellnessNight]
    public var weighIns: [WeighIn]
}
