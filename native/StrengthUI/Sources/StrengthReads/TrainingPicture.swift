// `training_picture_today`, the server's one answer for the Today glance
// (training-picture spec 3.1): the verdict, the season line and the five
// lines. Every number, band and flag in it was worked out by the server.
// nil is "the server does not know", never zero.
//
// scripts/check-selects.mjs checks every coding key in this file against the
// function's body, so a key renamed there fails here and not on a screen.

import Foundation

public struct TrainingPicture: Codable, Sendable, Equatable {
    /// The account's local day and time zone, never the device's.
    public var asOf: String
    public var tz: String
    public var verdict: Verdict
    /// nil without a live season.
    public var season: PictureSeason?
    public var lines: PictureLines
    /// What the server says it cannot answer yet, such as `planned_runs`.
    public var unknown: [String]
    /// Whether running is held today, whichever row the verdict named.
    public var runningHold: RunningHold

    public init(asOf: String, tz: String, verdict: Verdict, season: PictureSeason?, lines: PictureLines, unknown: [String],
                runningHold: RunningHold = .unknown) {
        self.asOf = asOf
        self.tz = tz
        self.verdict = verdict
        self.season = season
        self.lines = lines
        self.unknown = unknown
        self.runningHold = runningHold
    }

    enum CodingKeys: String, CodingKey { case tz, verdict, season, lines, unknown, asOf = "as_of", runningHold = "running_hold" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asOf = try c.decode(String.self, forKey: .asOf)
        tz = try c.decode(String.self, forKey: .tz)
        verdict = try c.decode(Verdict.self, forKey: .verdict)
        season = try c.decodeIfPresent(PictureSeason.self, forKey: .season)
        lines = try c.decode(PictureLines.self, forKey: .lines)
        unknown = try c.decode([String].self, forKey: .unknown)
        // null says nothing holds running; no key at all says nothing.
        if !c.contains(.runningHold) {
            runningHold = .unknown
        } else if try c.decodeNil(forKey: .runningHold) {
            runningHold = .clear
        } else {
            runningHold = .held(try c.decode(Verdict.self, forKey: .runningHold))
        }
    }

    /// As the server writes it, so a saved answer reads back the same.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(asOf, forKey: .asOf)
        try c.encode(tz, forKey: .tz)
        try c.encode(verdict, forKey: .verdict)
        try c.encodeIfPresent(season, forKey: .season)
        try c.encode(lines, forKey: .lines)
        try c.encode(unknown, forKey: .unknown)
        switch runningHold {
        case .unknown: break
        case .clear: try c.encodeNil(forKey: .runningHold)
        case .held(let why): try c.encode(why, forKey: .runningHold)
        }
    }
}

public enum RunningHold: Sendable, Equatable {
    /// The server did not say: an older one, or an answer saved from one.
    case unknown
    case clear
    /// Why, in the verdict's own shape.
    case held(Verdict)
}

public struct Verdict: Codable, Sendable, Equatable {
    /// The precedence row: 1 to 4 are safety.
    public var row: Int
    public var sentence: String
    /// safety, screening, feel, today, proposal, season or strength.
    public var pointsAt: String?
    /// How many more facts matched the same row.
    public var also: Int
    /// running or lifting, when the row is about one side.
    public var side: String?
    /// What the sentence was filled from.
    public var params: VerdictFacts?
    /// Every row that matched, not only the one named.
    public var rows: [Int]?

    public init(row: Int, sentence: String, pointsAt: String? = nil, also: Int = 0, side: String? = nil,
                params: VerdictFacts? = nil, rows: [Int]? = nil) {
        self.row = row
        self.sentence = sentence
        self.pointsAt = pointsAt
        self.also = also
        self.side = side
        self.params = params
        self.rows = rows
    }

    enum CodingKeys: String, CodingKey { case row, sentence, also, side, params, rows, pointsAt = "points_at" }
}

/// The facts of a safety row. Each row of the table writes its own, so a key
/// that is absent, or holds something else for another row, is nil and never
/// fails the read.
public struct VerdictFacts: Codable, Sendable, Equatable {
    /// "left shin", or "pain" when no confirmed injury says where.
    public var site: String?
    public var nrs: Double?
    /// The day of the reading, or the day an illness began.
    public var day: String?
    /// The bone stress signs, or a lift's fatigue flag, in words.
    public var flag: String?
    /// e1rm_down, rpe_up_at_load or missed_reps, the last of them on `latestOn`.
    public var flagKind: String?
    public var latestOn: String?
    /// `exercises.name`: untrusted text, shown plain.
    public var lift: String?
    public var exerciseId: String?
    /// The table a waiting proposal is in.
    public var source: String?

    public init(site: String? = nil, nrs: Double? = nil, day: String? = nil, flag: String? = nil, flagKind: String? = nil,
                latestOn: String? = nil, lift: String? = nil, exerciseId: String? = nil, source: String? = nil) {
        self.site = site
        self.nrs = nrs
        self.day = day
        self.flag = flag
        self.flagKind = flagKind
        self.latestOn = latestOn
        self.lift = lift
        self.exerciseId = exerciseId
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { try? c?.decode(String.self, forKey: key) }
        site = text(.site)
        nrs = try? c?.decode(Double.self, forKey: .nrs)
        day = text(.day)
        flag = text(.flag)
        flagKind = text(.flagKind)
        latestOn = text(.latestOn)
        lift = text(.lift)
        exerciseId = text(.exerciseId)
        source = text(.source)
    }

    enum CodingKeys: String, CodingKey {
        case site, nrs, day, flag, lift, source
        case flagKind = "flag_kind", latestOn = "latest_on", exerciseId = "exercise_id"
    }
}

public struct PictureSeason: Codable, Sendable, Equatable {
    public var planId: String
    /// strength, endurance, balanced, or nil when the season names none.
    public var lead: String?
    public var phases: [PicturePhase]
    public var goal: PictureGoal?

    public init(planId: String, lead: String?, phases: [PicturePhase], goal: PictureGoal? = nil) {
        self.planId = planId
        self.lead = lead
        self.phases = phases
        self.goal = goal
    }

    enum CodingKeys: String, CodingKey { case lead, phases, goal, planId = "plan_id" }
}

public struct PicturePhase: Codable, Sendable, Equatable {
    public var phase: String
    /// strength, running or both.
    public var track: String
    public var week: Int
    public var ofWeeks: Int?

    public init(phase: String, track: String, week: Int, ofWeeks: Int?) {
        self.phase = phase
        self.track = track
        self.week = week
        self.ofWeeks = ofWeeks
    }

    enum CodingKeys: String, CodingKey { case phase, track, week, ofWeeks = "of_weeks" }
}

/// The next A race.
public struct PictureGoal: Codable, Sendable, Equatable {
    public var name: String
    public var eventOn: String
    public var daysToGo: Int

    public init(name: String, eventOn: String, daysToGo: Int) {
        self.name = name
        self.eventOn = eventOn
        self.daysToGo = daysToGo
    }

    enum CodingKeys: String, CodingKey { case name, eventOn = "event_on", daysToGo = "days_to_go" }
}

/// The lines, which the server sends as a list of objects told apart by
/// `line`. The `today` line is not kept: the screens list today's days from the
/// calendar, which has more about each one. Both leave out programs the athlete
/// has not confirmed (#248).
public struct PictureLines: Codable, Sendable, Equatable {
    public var load: LoadLine
    public var legs: LegsLine
    public var strength: StrengthLine
    public var feel: FeelLine

    public init(load: LoadLine, legs: LegsLine, strength: StrengthLine, feel: FeelLine) {
        self.load = load
        self.legs = legs
        self.strength = strength
        self.feel = feel
    }

    private struct Name: Decodable { var line: String }

    public init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var load: LoadLine?, legs: LegsLine?, strength: StrengthLine?, feel: FeelLine?
        while !list.isAtEnd {
            let item = try list.superDecoder()
            switch try Name(from: item).line {
            case "load": load = try LoadLine(from: item)
            case "legs": legs = try LegsLine(from: item)
            case "strength": strength = try StrengthLine(from: item)
            case "feel": feel = try FeelLine(from: item)
            default: break
            }
        }
        guard let load, let legs, let strength, let feel else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a line is missing"))
        }
        self.init(load: load, legs: legs, strength: strength, feel: feel)
    }

    public func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(load)
        try list.encode(legs)
        try list.encode(strength)
        try list.encode(feel)
    }
}

/// This week's load beside the athlete's usual range.
public struct LoadLine: Codable, Sendable, Equatable {
    public var line = "load"
    public var weekStart: String
    public var loadAu: Double?
    public var loadAuEst: Double?
    public var sessions: Int
    public var ratedSessions: Int
    public var estimatedSessions: Int
    /// Sessions outside every figure above (`data_origin_policy`).
    public var withheldSessions: Int
    public var usual: LoadBand?
    /// Why there is no usual range, in the server's words.
    public var usualMissing: String?

    public init(weekStart: String, loadAu: Double? = nil, loadAuEst: Double? = nil, sessions: Int = 0, ratedSessions: Int = 0,
                estimatedSessions: Int = 0, withheldSessions: Int = 0, usual: LoadBand? = nil, usualMissing: String? = nil) {
        self.weekStart = weekStart
        self.loadAu = loadAu
        self.loadAuEst = loadAuEst
        self.sessions = sessions
        self.ratedSessions = ratedSessions
        self.estimatedSessions = estimatedSessions
        self.withheldSessions = withheldSessions
        self.usual = usual
        self.usualMissing = usualMissing
    }

    enum CodingKeys: String, CodingKey {
        case line, sessions, usual
        case weekStart = "week_start", loadAu = "load_au", loadAuEst = "load_au_est"
        case ratedSessions = "rated_sessions", estimatedSessions = "estimated_sessions"
        case withheldSessions = "withheld_sessions", usualMissing = "usual_missing"
    }
}

public struct LoadBand: Codable, Sendable, Equatable {
    public var minAu: Double
    public var maxAu: Double
    public var weeks: Int

    public init(minAu: Double, maxAu: Double, weeks: Int) {
        self.minAu = minAu
        self.maxAu = maxAu
        self.weeks = weeks
    }

    enum CodingKeys: String, CodingKey { case weeks, minAu = "min_au", maxAu = "max_au" }
}

public struct LegsLine: Codable, Sendable, Equatable {
    public var line = "legs"
    public var runs: Int
    public var descentM: Double?
    public var runsWithoutDescent: Int?
    public var descentUsual: DescentBand?
    /// Runs in the recent window the next allowed run rests on.
    public var baselineRuns: Int?
    public var baselineMaxMin: Double?
    public var nextAllowedMin: Double?
    /// Who the week's runs came from, such as "Garmin".
    public var attribution: [String]?
    public var missing: String?

    public init(runs: Int, descentM: Double? = nil, runsWithoutDescent: Int? = nil, descentUsual: DescentBand? = nil,
                baselineRuns: Int? = nil, baselineMaxMin: Double? = nil, nextAllowedMin: Double? = nil,
                attribution: [String]? = nil, missing: String? = nil) {
        self.runs = runs
        self.descentM = descentM
        self.runsWithoutDescent = runsWithoutDescent
        self.descentUsual = descentUsual
        self.baselineRuns = baselineRuns
        self.baselineMaxMin = baselineMaxMin
        self.nextAllowedMin = nextAllowedMin
        self.attribution = attribution
        self.missing = missing
    }

    enum CodingKeys: String, CodingKey {
        case line, runs, attribution, missing
        case descentM = "descent_m", runsWithoutDescent = "runs_without_descent", descentUsual = "descent_usual"
        case baselineRuns = "baseline_runs", baselineMaxMin = "baseline_max_min", nextAllowedMin = "next_allowed_min"
    }
}

public struct DescentBand: Codable, Sendable, Equatable {
    public var minM: Double
    public var maxM: Double
    public var weeks: Int

    public init(minM: Double, maxM: Double, weeks: Int) {
        self.minM = minM
        self.maxM = maxM
        self.weeks = weeks
    }

    enum CodingKeys: String, CodingKey { case weeks, minM = "min_m", maxM = "max_m" }
}

public struct StrengthLine: Codable, Sendable, Equatable {
    public var line = "strength"
    /// `exercises.name`: untrusted text, shown plain.
    public var lift: String?
    public var medianE1rmKg: Double?
    public var medianPoints: Int?
    /// steady, up, down or not_enough_data.
    public var status: String?
    public var missing: String?

    public init(lift: String? = nil, medianE1rmKg: Double? = nil, medianPoints: Int? = nil, status: String? = nil, missing: String? = nil) {
        self.lift = lift
        self.medianE1rmKg = medianE1rmKg
        self.medianPoints = medianPoints
        self.status = status
        self.missing = missing
    }

    enum CodingKeys: String, CodingKey {
        case line, lift, status, missing, medianE1rmKg = "median_e1rm_kg", medianPoints = "median_points"
    }
}

public struct FeelLine: Codable, Sendable, Equatable {
    public var line = "feel"
    /// morning, midday or evening.
    public var bucket: String
    public var energy: EnergyMean?
    public var missing: String?
    public var episodes: [PictureEpisode]

    public init(bucket: String, energy: EnergyMean? = nil, missing: String? = nil, episodes: [PictureEpisode] = []) {
        self.bucket = bucket
        self.energy = energy
        self.missing = missing
        self.episodes = episodes
    }

    enum CodingKeys: String, CodingKey { case line, bucket, energy, missing, episodes }
}

public struct EnergyMean: Codable, Sendable, Equatable {
    public var mean: Double
    public var n: Int
    public var lower: Bool?

    public init(mean: Double, n: Int, lower: Bool? = nil) {
        self.mean = mean
        self.n = n
        self.lower = lower
    }

    enum CodingKeys: String, CodingKey { case mean, n, lower }
}

/// An open injury episode the athlete confirmed.
public struct PictureEpisode: Codable, Sendable, Equatable {
    public var bodyRegion: String
    public var side: String?
    public var openedOn: String
    public var worstNrs14d: Double?
    public var painChecks14d: Int
    /// better, worse, same, or nil when it was not answered.
    public var nextMorning: String?

    public init(bodyRegion: String, side: String?, openedOn: String, worstNrs14d: Double?, painChecks14d: Int, nextMorning: String?) {
        self.bodyRegion = bodyRegion
        self.side = side
        self.openedOn = openedOn
        self.worstNrs14d = worstNrs14d
        self.painChecks14d = painChecks14d
        self.nextMorning = nextMorning
    }

    enum CodingKeys: String, CodingKey {
        case side, bodyRegion = "body_region", openedOn = "opened_on"
        case worstNrs14d = "worst_nrs_14d", painChecks14d = "pain_checks_14d", nextMorning = "next_morning"
    }
}
