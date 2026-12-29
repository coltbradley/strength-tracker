// The endurance and wellness reads (ST-179, ST-180): the activity list, one
// activity in full, and the wellness signals. Same shape as `AnalysisReads`:
// one method per screen-sized read, each answering `Cached<T>?`.
//
// A separate protocol on purpose: endurance is never a dependency of the
// strength half (AGENTS.md, Endurance and wellbeing).

import Foundation

public protocol EnduranceReads: Sendable {
    /// The most recent `limit` counted activities, newest first, the other
    /// copies of them, and the server's totals for the weeks they fall in.
    func activities(limit: Int) async -> Cached<ActivityPage>?
    /// One activity with its laps, charted channels, route and notes.
    func activity(id: String) async -> Cached<ActivityDetail>?
    /// What a run says, or the latest run's when none is named. A read of its
    /// own: a run's page never waits for it.
    func runStatus(id: String?) async -> Cached<RunStatus?>?
    /// Every counted ski day, newest first. All of them, or the last whole answer.
    func skiDays() async -> Cached<[SkiDayRecord]>?
    /// The runs of some ski days with their lines, to name them on this device.
    /// `season` is what the answer is kept under.
    func skiLines(season: String, days: [String]) async -> Cached<[SkiDayLine]>?
    /// The wellness signals, their nights from `since` (YYYY-MM-DD) and the
    /// weigh-ins from `weighedSince` (ISO 8601).
    func wellness(since: String, weighedSince: String) async -> Cached<WellnessSnapshot>?
    /// What was logged on the local days from `since` on, to lay beside the
    /// nights. A read of its own: the nights show without it.
    func bodyContext(since: String) async -> Cached<BodyContext>?
}

// MARK: What a run says

/// `run_status`: one headline and at most one line under it, the same words the
/// coach is given. Heights and distances are `{m:1240}` and `{km:28.1}`, for
/// this phone to word in its own unit (RunStatusLine in StrengthPresentation).
public struct RunStatus: Codable, Hashable, Sendable {
    public var activityId: String
    /// The account's own day, YYYY-MM-DD.
    public var on: String
    /// What the headline is about: quiet, race, spike, longest, faded, held, height, ...
    public var code: String
    public var headline: String
    public var support: String?
    /// The other findings, the most telling first.
    public var also: [String]
    /// Why nothing was said of how the pace held late: within_usual, too_few_like_runs, ... nil when it was.
    public var held: String?

    enum CodingKeys: String, CodingKey { case activityId = "activity_id", on, code, headline, support, also, checked }
    private enum Checked: String, CodingKey { case held }

    public init(activityId: String, on: String, code: String = "quiet", headline: String, support: String? = nil, also: [String] = [], held: String? = nil) {
        self.activityId = activityId
        self.on = on
        self.code = code
        self.headline = headline
        self.support = support
        self.also = also
        self.held = held
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activityId = try c.decode(String.self, forKey: .activityId)
        on = try c.decode(String.self, forKey: .on)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? "quiet"
        headline = try c.decode(String.self, forKey: .headline)
        support = try c.decodeIfPresent(String.self, forKey: .support)
        also = try c.decodeIfPresent([String].self, forKey: .also) ?? []
        // Counts and words side by side: only the one this app reads.
        held = try? c.nestedContainer(keyedBy: Checked.self, forKey: .checked).decodeIfPresent(String.self, forKey: .held)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activityId, forKey: .activityId)
        try c.encode(on, forKey: .on)
        try c.encode(code, forKey: .code)
        try c.encode(headline, forKey: .headline)
        try c.encodeIfPresent(support, forKey: .support)
        try c.encode(also, forKey: .also)
        var checked = c.nestedContainer(keyedBy: Checked.self, forKey: .checked)
        try checked.encodeIfPresent(held, forKey: .held)
    }
}

// MARK: Activities

/// One row of `v_live_activities`. nil is "unknown", never zero: a file with
/// gain only has no descent, and an unrated effort is not an easy one.
public struct Activity: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sport: String
    /// What the source itself called it ("alpineSkiing:backcountry"). nil in an older saved copy.
    public var sportRaw: String?
    public var name: String?
    public var startedAt: String
    public var elapsedS: Double?
    public var movingS: Double?
    public var distanceM: Double?
    public var ascentM: Double?
    public var descentM: Double?
    public var avgHr: Double?
    public var maxHr: Double?
    public var avgPowerW: Double?
    /// native (the watch's own algorithm) or developer (Stryd's field).
    public var powerSource: String?
    public var perceivedRpe: Int?
    public var rpeRecordedAt: String?
    public var source: String
    public var origin: String?
    public var sourceDevice: String?
    /// A ski day's own figures. nil for every other sport, from a server without them, and in an older saved copy.
    public var ski: SkiTotals?

    public init(
        id: String, sport: String, sportRaw: String? = nil, name: String? = nil, startedAt: String,
        elapsedS: Double? = nil, movingS: Double? = nil, distanceM: Double? = nil,
        ascentM: Double? = nil, descentM: Double? = nil, avgHr: Double? = nil, maxHr: Double? = nil,
        avgPowerW: Double? = nil, powerSource: String? = nil, perceivedRpe: Int? = nil,
        rpeRecordedAt: String? = nil, source: String = "garmin", origin: String? = nil, sourceDevice: String? = nil, ski: SkiTotals? = nil
    ) {
        self.id = id
        self.sport = sport
        self.sportRaw = sportRaw
        self.name = name
        self.startedAt = startedAt
        self.elapsedS = elapsedS
        self.movingS = movingS
        self.distanceM = distanceM
        self.ascentM = ascentM
        self.descentM = descentM
        self.avgHr = avgHr
        self.maxHr = maxHr
        self.avgPowerW = avgPowerW
        self.powerSource = powerSource
        self.perceivedRpe = perceivedRpe
        self.rpeRecordedAt = rpeRecordedAt
        self.source = source
        self.origin = origin
        self.sourceDevice = sourceDevice
        self.ski = ski
    }

    enum CodingKeys: String, CodingKey {
        case id, sport, name, source, origin, ski
        case sportRaw = "sport_raw", startedAt = "started_at", elapsedS = "elapsed_s", movingS = "moving_s", distanceM = "distance_m"
        case ascentM = "ascent_m", descentM = "descent_m", avgHr = "avg_hr", maxHr = "max_hr"
        case avgPowerW = "avg_power_w", powerSource = "power_source", perceivedRpe = "perceived_rpe"
        case rpeRecordedAt = "rpe_recorded_at", sourceDevice = "source_device"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sport = try c.decode(String.self, forKey: .sport)
        sportRaw = try c.decodeIfPresent(String.self, forKey: .sportRaw)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        elapsedS = try c.lossyDouble(.elapsedS)
        movingS = try c.lossyDouble(.movingS)
        distanceM = try c.lossyDouble(.distanceM)
        ascentM = try c.lossyDouble(.ascentM)
        descentM = try c.lossyDouble(.descentM)
        avgHr = try c.lossyDouble(.avgHr)
        maxHr = try c.lossyDouble(.maxHr)
        avgPowerW = try c.lossyDouble(.avgPowerW)
        powerSource = try c.decodeIfPresent(String.self, forKey: .powerSource)
        perceivedRpe = try c.decodeIfPresent(Int.self, forKey: .perceivedRpe)
        rpeRecordedAt = try c.decodeIfPresent(String.self, forKey: .rpeRecordedAt)
        source = try c.decode(String.self, forKey: .source)
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        sourceDevice = try c.decodeIfPresent(String.self, forKey: .sourceDevice)
        ski = try c.decodeIfPresent(SkiTotals.self, forKey: .ski)
    }
}

/// A lower-fidelity copy of a counted activity (`duplicate_of` names it).
public struct ActivityCopy: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var duplicateOf: String
    public var source: String
    public var origin: String?

    public init(id: String, duplicateOf: String, source: String, origin: String?) {
        self.id = id
        self.duplicateOf = duplicateOf
        self.source = source
        self.origin = origin
    }

    enum CodingKeys: String, CodingKey { case id, source, origin, duplicateOf = "duplicate_of" }
}

/// One `v_weekly_endurance` row: a week's on-foot totals as the server sums
/// them, with how many activities each sum could not include.
public struct EnduranceWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    public var activities: Int
    public var runs: Int
    public var movingS: Double?
    public var distanceM: Double?
    public var ascentM: Double?
    public var descentM: Double?
    public var withoutDistance: Int
    public var withoutAscent: Int
    public var withoutDescent: Int

    public init(
        weekStart: String, activities: Int, runs: Int, movingS: Double?, distanceM: Double?,
        ascentM: Double?, descentM: Double?, withoutDistance: Int = 0, withoutAscent: Int = 0, withoutDescent: Int = 0
    ) {
        self.weekStart = weekStart
        self.activities = activities
        self.runs = runs
        self.movingS = movingS
        self.distanceM = distanceM
        self.ascentM = ascentM
        self.descentM = descentM
        self.withoutDistance = withoutDistance
        self.withoutAscent = withoutAscent
        self.withoutDescent = withoutDescent
    }

    enum CodingKeys: String, CodingKey {
        case activities, runs
        case weekStart = "week_start", movingS = "moving_s", distanceM = "distance_m"
        case ascentM = "ascent_m", descentM = "descent_m"
        case withoutDistance = "activities_without_distance"
        case withoutAscent = "activities_without_ascent"
        case withoutDescent = "activities_without_descent"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekStart = try c.decode(String.self, forKey: .weekStart)
        activities = try c.decode(Int.self, forKey: .activities)
        runs = try c.decode(Int.self, forKey: .runs)
        movingS = try c.lossyDouble(.movingS)
        distanceM = try c.lossyDouble(.distanceM)
        ascentM = try c.lossyDouble(.ascentM)
        descentM = try c.lossyDouble(.descentM)
        withoutDistance = try c.decode(Int.self, forKey: .withoutDistance)
        withoutAscent = try c.decode(Int.self, forKey: .withoutAscent)
        withoutDescent = try c.decode(Int.self, forKey: .withoutDescent)
    }
}

public struct ActivityPage: Codable, Sendable, Equatable {
    public var activities: [Activity]
    public var copies: [ActivityCopy]
    public var weeks: [EnduranceWeek]
    /// There are older ones than these. nil in a copy saved before it was asked.
    public var hasOlder: Bool?
    public init(activities: [Activity], copies: [ActivityCopy], weeks: [EnduranceWeek], hasOlder: Bool? = nil) {
        self.activities = activities
        self.copies = copies
        self.weeks = weeks
        self.hasOlder = hasOlder
    }
}

// MARK: One activity

/// One `activity_laps` row.
public struct ActivityLap: Codable, Hashable, Sendable {
    public var lapIndex: Int
    public var elapsedS: Double?
    public var movingS: Double?
    public var distanceM: Double?
    public var ascentM: Double?
    public var descentM: Double?
    public var avgHr: Double?
    public var avgSpeedMps: Double?
    /// What ended it, in FIT's words: manual, distance, time, sessionEnd.
    public var lapTrigger: String?
    /// The step of a guided workout: warmup, active, rest, recovery, interval, cooldown.
    public var intensity: String?

    public init(lapIndex: Int, elapsedS: Double?, movingS: Double?, distanceM: Double?, ascentM: Double?,
                descentM: Double?, avgHr: Double?, avgSpeedMps: Double?, lapTrigger: String? = nil, intensity: String? = nil) {
        self.lapTrigger = lapTrigger
        self.intensity = intensity
        self.lapIndex = lapIndex
        self.elapsedS = elapsedS
        self.movingS = movingS
        self.distanceM = distanceM
        self.ascentM = ascentM
        self.descentM = descentM
        self.avgHr = avgHr
        self.avgSpeedMps = avgSpeedMps
    }

    enum CodingKeys: String, CodingKey {
        case lapIndex = "lap_index", elapsedS = "elapsed_s", movingS = "moving_s", distanceM = "distance_m"
        case ascentM = "ascent_m", descentM = "descent_m", avgHr = "avg_hr", avgSpeedMps = "avg_speed_mps"
        case lapTrigger = "lap_trigger", intensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lapTrigger = try c.decodeIfPresent(String.self, forKey: .lapTrigger)
        intensity = try c.decodeIfPresent(String.self, forKey: .intensity)
        lapIndex = try c.decode(Int.self, forKey: .lapIndex)
        elapsedS = try c.lossyDouble(.elapsedS)
        movingS = try c.lossyDouble(.movingS)
        distanceM = try c.lossyDouble(.distanceM)
        ascentM = try c.lossyDouble(.ascentM)
        descentM = try c.lossyDouble(.descentM)
        avgHr = try c.lossyDouble(.avgHr)
        avgSpeedMps = try c.lossyDouble(.avgSpeedMps)
    }
}

/// One `activity_streams` channel. Samples line up by index with the `time`
/// channel; a missing sample is nil, never zero.
public struct ActivityStream: Codable, Hashable, Sendable {
    public var channel: String
    public var samples: [Double?]
    public var powerSource: String?

    public init(channel: String, samples: [Double?], powerSource: String? = nil) {
        self.channel = channel
        self.samples = samples
        self.powerSource = powerSource
    }

    enum CodingKeys: String, CodingKey { case channel, samples, powerSource = "power_source" }
}

/// One `v_activity_descent` row: the source's figures beside the ones
/// computed from the altitude stream.
public struct ActivityDescent: Codable, Hashable, Sendable {
    public var computedAscentM: Double?
    public var computedDescentM: Double?

    public init(computedAscentM: Double?, computedDescentM: Double?) {
        self.computedAscentM = computedAscentM
        self.computedDescentM = computedDescentM
    }

    enum CodingKeys: String, CodingKey { case computedAscentM = "computed_ascent_m", computedDescentM = "computed_descent_m" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        computedAscentM = try c.lossyDouble(.computedAscentM)
        computedDescentM = try c.lossyDouble(.computedDescentM)
    }
}

/// One `v_run_domain_time` row (runs of the last 56 days only). What could
/// not be placed in a domain is `notEvaluableS`, never folded into moderate.
public struct RunDomainTime: Codable, Hashable, Sendable {
    public var moderateS: Int?
    public var heavyS: Int?
    public var severeS: Int?
    public var notEvaluableS: Int?
    /// aet_hr, lthr_default or nil (no anchor).
    public var lowerBasis: String?
    /// power, speed, hr_proxy or nil (no anchor).
    public var upperBasis: String?

    public init(moderateS: Int?, heavyS: Int?, severeS: Int?, notEvaluableS: Int?, lowerBasis: String?, upperBasis: String?) {
        self.moderateS = moderateS
        self.heavyS = heavyS
        self.severeS = severeS
        self.notEvaluableS = notEvaluableS
        self.lowerBasis = lowerBasis
        self.upperBasis = upperBasis
    }

    enum CodingKeys: String, CodingKey {
        case moderateS = "moderate_s", heavyS = "heavy_s", severeS = "severe_s", notEvaluableS = "not_evaluable_s"
        case lowerBasis = "lower_basis", upperBasis = "upper_basis"
    }
}

/// One heart-rate zone and the seconds spent in it. `low` is inside the zone,
/// `high` is not; nil is no upper bound.
public struct HRZone: Codable, Hashable, Sendable {
    public var zone: Int
    public var low: Double
    public var high: Double?
    public var seconds: Int

    public init(zone: Int, low: Double, high: Double?, seconds: Int) {
        self.zone = zone
        self.low = low
        self.high = high
        self.seconds = seconds
    }
}

/// The `activity_hr_zone_time` row: time in zone from the thresholds in force
/// on the day of the activity, and what they are. `zones` is empty unless `outcome` is ok.
public struct HRZoneTime: Codable, Hashable, Sendable {
    /// ok, no_heart_rate, no_anchor or blocked.
    public var outcome: String
    public var totalS: Int
    /// No usable heart rate, or a gap over 15 s (over the stride, for a coarser recording).
    public var uncoveredS: Int
    public var zones: [HRZone]
    /// The line between zones 2 and 3 is a share of the LTHR, not an AeT.
    public var boundaryEstimated: Bool?
    public var aetBpm: Int?
    public var aetMethod: String?
    public var aetMeasuredOn: String?
    public var lthrBpm: Int?
    public var lthrMethod: String?
    public var lthrMeasuredOn: String?
    /// The zones of today have other edges; nil in an older saved copy.
    public var zonesDiffer: Bool?

    public init(outcome: String, totalS: Int, uncoveredS: Int, zones: [HRZone] = [], boundaryEstimated: Bool? = nil,
                aetBpm: Int? = nil, aetMethod: String? = nil, aetMeasuredOn: String? = nil,
                lthrBpm: Int? = nil, lthrMethod: String? = nil, lthrMeasuredOn: String? = nil) {
        self.outcome = outcome
        self.totalS = totalS
        self.uncoveredS = uncoveredS
        self.zones = zones
        self.boundaryEstimated = boundaryEstimated
        self.aetBpm = aetBpm
        self.aetMethod = aetMethod
        self.aetMeasuredOn = aetMeasuredOn
        self.lthrBpm = lthrBpm
        self.lthrMethod = lthrMethod
        self.lthrMeasuredOn = lthrMeasuredOn
    }

    enum CodingKeys: String, CodingKey {
        case outcome, zones
        case totalS = "total_s", uncoveredS = "uncovered_s", boundaryEstimated = "boundary_estimated"
        case aetBpm = "aet_bpm", aetMethod = "aet_method", aetMeasuredOn = "aet_measured_on"
        case lthrBpm = "lthr_bpm", lthrMethod = "lthr_method", lthrMeasuredOn = "lthr_measured_on", zonesDiffer = "zones_differ"
    }
}

/// The athlete's confirmed note on the activity (`v_activity_annotations`).
public struct ActivityNote: Codable, Hashable, Sendable {
    public var carbsG: Double?
    public var carbsGPerH: Double?
    public var sodiumMg: Double?
    public var fluidMl: Double?
    /// 0 none to 3 severe; nil is "not reported".
    public var giSymptoms: Int?
    public var gearId: String?
    public var gearName: String?
    public var hrSource: String?
    public var note: String?

    public init(carbsG: Double? = nil, carbsGPerH: Double? = nil, sodiumMg: Double? = nil, fluidMl: Double? = nil,
                giSymptoms: Int? = nil, gearId: String? = nil, gearName: String? = nil, hrSource: String? = nil, note: String? = nil) {
        self.carbsG = carbsG
        self.carbsGPerH = carbsGPerH
        self.sodiumMg = sodiumMg
        self.fluidMl = fluidMl
        self.giSymptoms = giSymptoms
        self.gearId = gearId
        self.gearName = gearName
        self.hrSource = hrSource
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case note
        case carbsG = "carbs_g", carbsGPerH = "carbs_g_per_h", sodiumMg = "sodium_mg", fluidMl = "fluid_ml"
        case giSymptoms = "gi_symptoms", gearId = "gear_id", gearName = "gear_name", hrSource = "hr_source"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        carbsG = try c.lossyDouble(.carbsG)
        carbsGPerH = try c.lossyDouble(.carbsGPerH)
        sodiumMg = try c.lossyDouble(.sodiumMg)
        fluidMl = try c.lossyDouble(.fluidMl)
        giSymptoms = try c.decodeIfPresent(Int.self, forKey: .giSymptoms)
        gearId = try c.decodeIfPresent(String.self, forKey: .gearId)
        gearName = try c.decodeIfPresent(String.self, forKey: .gearName)
        hrSource = try c.decodeIfPresent(String.self, forKey: .hrSource)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// One `v_gear_mileage` row. `withoutDistance` above 0 makes the total a floor.
public struct GearMileage: Codable, Hashable, Sendable {
    public var distanceKm: Double?
    public var withoutDistance: Int

    public init(distanceKm: Double?, withoutDistance: Int) {
        self.distanceKm = distanceKm
        self.withoutDistance = withoutDistance
    }

    enum CodingKeys: String, CodingKey { case distanceKm = "distance_km", withoutDistance = "activities_without_distance" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distanceKm = try c.lossyDouble(.distanceKm)
        withoutDistance = try c.decode(Int.self, forKey: .withoutDistance)
    }
}

/// One `activity_routes` row: the simplified line with its start and finish
/// trimmed. The athlete's own and nobody else's (ST-177).
public struct ActivityRoute: Codable, Hashable, Sendable {
    /// Encoded polylines, precision 5; a gap in the GPS starts a new one.
    public var segments: [String]
    /// [km, lat, lon] each.
    public var kmMarkers: [[Double]]
    public var trimRadiusM: Int

    public init(segments: [String], kmMarkers: [[Double]], trimRadiusM: Int) {
        self.segments = segments
        self.kmMarkers = kmMarkers
        self.trimRadiusM = trimRadiusM
    }

    enum CodingKeys: String, CodingKey { case segments, kmMarkers = "km_markers", trimRadiusM = "trim_radius_m" }
}

/// One `v_ski_days` row, the server's figures for a ski day. nil is unknown,
/// never zero: a day whose file was never read has no count of anything.
public struct SkiTotals: Codable, Hashable, Sendable {
    public var activityId: String
    public var descentM: Double?
    /// watch, or runs: the runs added up.
    public var descentSource: String?
    /// Climbed on skins or on foot, never by lift, unlike the activity's own `ascentM`.
    public var ascentM: Double?
    /// watch, or climbs: the climbs added up.
    public var ascentSource: String?
    public var runs: Int?
    public var lifts: Int?
    public var climbs: Int?
    public var skiS: Double?
    public var liftS: Double?
    public var climbS: Double?
    public var maxSpeedMps: Double?

    public init(activityId: String, descentM: Double? = nil, descentSource: String? = nil, ascentM: Double? = nil, ascentSource: String? = nil,
                runs: Int? = nil, lifts: Int? = nil, climbs: Int? = nil, skiS: Double? = nil, liftS: Double? = nil, climbS: Double? = nil,
                maxSpeedMps: Double? = nil) {
        self.activityId = activityId
        self.descentM = descentM
        self.descentSource = descentSource
        self.ascentM = ascentM
        self.ascentSource = ascentSource
        self.runs = runs
        self.lifts = lifts
        self.climbs = climbs
        self.skiS = skiS
        self.liftS = liftS
        self.climbS = climbS
        self.maxSpeedMps = maxSpeedMps
    }

    enum CodingKeys: String, CodingKey {
        case runs, lifts, climbs
        case activityId = "activity_id", descentM = "descent_m", descentSource = "descent_source", ascentM = "ascent_m", ascentSource = "ascent_source"
        case skiS = "ski_s", liftS = "lift_s", climbS = "climb_s", maxSpeedMps = "max_speed_mps"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activityId = try c.decode(String.self, forKey: .activityId)
        descentM = try c.lossyDouble(.descentM)
        descentSource = try c.decodeIfPresent(String.self, forKey: .descentSource)
        ascentM = try c.lossyDouble(.ascentM)
        ascentSource = try c.decodeIfPresent(String.self, forKey: .ascentSource)
        runs = try c.decodeIfPresent(Int.self, forKey: .runs)
        lifts = try c.decodeIfPresent(Int.self, forKey: .lifts)
        climbs = try c.decodeIfPresent(Int.self, forKey: .climbs)
        skiS = try c.lossyDouble(.skiS)
        liftS = try c.lossyDouble(.liftS)
        climbS = try c.lossyDouble(.climbS)
        maxSpeedMps = try c.lossyDouble(.maxSpeedMps)
    }
}

/// One `v_ski_legs` row: a run down, a lift up or a climb without one on a ski day. The athlete's
/// own and nobody else's, like the route it is a part of (ST-177).
public struct SkiLeg: Codable, Hashable, Sendable {
    /// 0 is the first.
    public var legIndex: Int
    /// run, lift or climb.
    public var kind: String
    public var startedAt: String
    public var endedAt: String?
    /// Metres down for a run, up for a lift or a climb; never negative.
    public var verticalM: Double?
    public var distanceM: Double?
    public var maxSpeedMps: Double?
    /// Where it starts and ends along the whole stored route, 0 to 1 by
    /// length; nil when that is not known.
    public var startFraction: Double?
    public var endFraction: Double?

    public init(legIndex: Int, kind: String, startedAt: String, endedAt: String?, verticalM: Double?, distanceM: Double?,
                maxSpeedMps: Double? = nil, startFraction: Double? = nil, endFraction: Double? = nil) {
        self.legIndex = legIndex
        self.kind = kind
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.verticalM = verticalM
        self.distanceM = distanceM
        self.maxSpeedMps = maxSpeedMps
        self.startFraction = startFraction
        self.endFraction = endFraction
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case legIndex = "leg_index", startedAt = "started_at", endedAt = "ended_at", verticalM = "vertical_m"
        case distanceM = "distance_m", maxSpeedMps = "max_speed_mps", startFraction = "start_fraction", endFraction = "end_fraction"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        legIndex = try c.decode(Int.self, forKey: .legIndex)
        kind = try c.decode(String.self, forKey: .kind)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(String.self, forKey: .endedAt)
        verticalM = try c.lossyDouble(.verticalM)
        distanceM = try c.lossyDouble(.distanceM)
        maxSpeedMps = try c.lossyDouble(.maxSpeedMps)
        startFraction = try c.lossyDouble(.startFraction)
        endFraction = try c.lossyDouble(.endFraction)
    }
}

/// One ski day of a season.
public struct SkiDayRecord: Codable, Hashable, Sendable {
    public var activity: Activity
    /// It was skied south of the equator. nil when no place is known. The place
    /// itself is not kept here.
    public var isSouthern: Bool?

    public init(activity: Activity, isSouthern: Bool? = nil) {
        self.activity = activity
        self.isSouthern = isSouthern
    }
}

/// One ski day's line with its runs and lifts, without its climbs. Only days with a line. The athlete's
/// own and nobody else's, like the route it is (ST-177).
public struct SkiDayLine: Codable, Hashable, Sendable {
    public var activityId: String
    /// When the server made the line; nil in a copy saved by an older build.
    public var derivedAt: String?
    /// Encoded polylines, as in `ActivityRoute`.
    public var segments: [String]
    public var legs: [SkiLeg]

    public init(activityId: String, derivedAt: String? = nil, segments: [String], legs: [SkiLeg]) {
        self.activityId = activityId
        self.derivedAt = derivedAt
        self.segments = segments
        self.legs = legs
    }
}

public struct ActivityDetail: Codable, Sendable, Equatable {
    /// nil when the activity no longer counts (discarded, or another copy of
    /// the same effort now does): an answer, not a failure.
    public var activity: Activity?
    public var copies: [ActivityCopy]
    public var laps: [ActivityLap]
    public var streams: [ActivityStream]
    public var descent: ActivityDescent?
    public var domains: RunDomainTime?
    /// nil in a copy saved before the app read zones.
    public var hrZones: HRZoneTime?
    public var note: ActivityNote?
    public var gear: GearMileage?
    public var route: ActivityRoute?
    /// A ski day's runs and lifts, in order. nil for every other sport, in a
    /// copy saved before the app read them, and from a server without them.
    public var skiLegs: [SkiLeg]?

    public init(activity: Activity?, copies: [ActivityCopy] = [], laps: [ActivityLap] = [], streams: [ActivityStream] = [],
                descent: ActivityDescent? = nil, domains: RunDomainTime? = nil, hrZones: HRZoneTime? = nil, note: ActivityNote? = nil,
                gear: GearMileage? = nil, route: ActivityRoute? = nil, skiLegs: [SkiLeg]? = nil) {
        self.activity = activity
        self.copies = copies
        self.laps = laps
        self.streams = streams
        self.descent = descent
        self.domains = domains
        self.hrZones = hrZones
        self.note = note
        self.gear = gear
        self.route = route
        self.skiLegs = skiLegs
    }
}

// MARK: Wellness

/// One `v_wellness_signals` row: a signal's 7-day mean and the athlete's own
/// 28-day band, each with its count. No composite exists, on purpose.
public struct WellnessSignal: Codable, Hashable, Sendable {
    /// resting_hr_bpm, hrv_overnight_ms or sleep_h.
    public var item: String
    public var source: String
    public var origin: String
    public var attribution: String?
    public var today: String
    public var recentMean: Double?
    public var recentN: Int
    public var baselineN: Int
    public var bandLow: Double?
    public var bandHigh: Double?
    public var historyDays: Int
    public var evaluable: Bool
    /// Where the 7-day mean sits against the band: below, within or above. nil
    /// when the server cannot say, or this read did not ask.
    public var position: String?

    public init(item: String, source: String = "garmin", origin: String, attribution: String?, today: String, recentMean: Double?,
                recentN: Int, baselineN: Int, bandLow: Double?, bandHigh: Double?, historyDays: Int, evaluable: Bool,
                position: String? = nil) {
        self.item = item
        self.source = source
        self.origin = origin
        self.attribution = attribution
        self.today = today
        self.recentMean = recentMean
        self.recentN = recentN
        self.baselineN = baselineN
        self.bandLow = bandLow
        self.bandHigh = bandHigh
        self.historyDays = historyDays
        self.evaluable = evaluable
        self.position = position
    }

    enum CodingKeys: String, CodingKey {
        case item, source, origin, attribution, today, evaluable, position
        case recentMean = "recent_mean", recentN = "recent_n", baselineN = "baseline_n"
        case bandLow = "band_low", bandHigh = "band_high", historyDays = "history_days"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(String.self, forKey: .item)
        source = try c.decode(String.self, forKey: .source)
        origin = try c.decode(String.self, forKey: .origin)
        attribution = try c.decodeIfPresent(String.self, forKey: .attribution)
        today = try c.decode(String.self, forKey: .today)
        recentMean = try c.lossyDouble(.recentMean)
        recentN = try c.decode(Int.self, forKey: .recentN)
        baselineN = try c.decode(Int.self, forKey: .baselineN)
        bandLow = try c.lossyDouble(.bandLow)
        bandHigh = try c.lossyDouble(.bandHigh)
        historyDays = try c.decode(Int.self, forKey: .historyDays)
        evaluable = try c.decodeIfPresent(Bool.self, forKey: .evaluable) ?? false
        position = try c.decodeIfPresent(String.self, forKey: .position)
    }
}

/// One `wellness_daily` row. Each value is nil when the watch has none.
public struct WellnessNight: Codable, Hashable, Sendable {
    public var day: String
    public var source: String
    public var origin: String
    public var restingHr: Double?
    public var hrvOvernightMs: Double?
    public var sleepS: Double?

    public init(day: String, source: String = "garmin", origin: String, restingHr: Double?, hrvOvernightMs: Double?, sleepS: Double?) {
        self.day = day
        self.source = source
        self.origin = origin
        self.restingHr = restingHr
        self.hrvOvernightMs = hrvOvernightMs
        self.sleepS = sleepS
    }

    enum CodingKeys: String, CodingKey {
        case day, source, origin
        case restingHr = "resting_hr", hrvOvernightMs = "hrv_overnight_ms", sleepS = "sleep_s"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        source = try c.decode(String.self, forKey: .source)
        origin = try c.decode(String.self, forKey: .origin)
        restingHr = try c.lossyDouble(.restingHr)
        hrvOvernightMs = try c.lossyDouble(.hrvOvernightMs)
        sleepS = try c.lossyDouble(.sleepS)
    }
}

/// One `v_bodyweight` row. `origin` 'manual' was typed; anything else came
/// from a scale.
public struct WeighIn: Codable, Hashable, Sendable {
    public var measuredAt: String
    public var weightKg: Double
    public var origin: String

    public init(measuredAt: String, weightKg: Double, origin: String) {
        self.measuredAt = measuredAt
        self.weightKg = weightKg
        self.origin = origin
    }

    enum CodingKeys: String, CodingKey { case origin, measuredAt = "measured_at", weightKg = "weight_kg" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        measuredAt = try c.decode(String.self, forKey: .measuredAt)
        origin = try c.decode(String.self, forKey: .origin)
        guard let kg = try c.lossyDouble(.weightKg) else {
            throw DecodingError.valueNotFound(Double.self, .init(codingPath: [CodingKeys.weightKg], debugDescription: "weight_kg"))
        }
        weightKg = kg
    }
}

/// A check-in's tags on its local day.
public struct DayTags: Codable, Hashable, Sendable {
    public var localDate: String
    public var tags: [String]
    public init(localDate: String, tags: [String]) {
        self.localDate = localDate
        self.tags = tags
    }
    enum CodingKeys: String, CodingKey { case tags, localDate = "local_date" }
}

/// One `v_daily_session_load` row: a day's training on one side.
public struct DayLoad: Codable, Hashable, Sendable {
    public var localDate: String
    public var sessions: Int
    public var ratedSessions: Int
    public var estimatedSessions: Int
    public var withheldSessions: Int
    public var loadAu: Double?
    public var loadAuEst: Double?

    public init(localDate: String, sessions: Int, ratedSessions: Int, estimatedSessions: Int = 0, withheldSessions: Int = 0,
                loadAu: Double?, loadAuEst: Double? = nil) {
        self.localDate = localDate
        self.sessions = sessions
        self.ratedSessions = ratedSessions
        self.estimatedSessions = estimatedSessions
        self.withheldSessions = withheldSessions
        self.loadAu = loadAu
        self.loadAuEst = loadAuEst
    }

    enum CodingKeys: String, CodingKey {
        case sessions, localDate = "local_date", ratedSessions = "rated_sessions", estimatedSessions = "estimated_sessions"
        case withheldSessions = "withheld_sessions", loadAu = "load_au", loadAuEst = "load_au_est"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        localDate = try c.decode(String.self, forKey: .localDate)
        sessions = try c.decode(Int.self, forKey: .sessions)
        ratedSessions = try c.decode(Int.self, forKey: .ratedSessions)
        estimatedSessions = try c.decode(Int.self, forKey: .estimatedSessions)
        withheldSessions = try c.decode(Int.self, forKey: .withheldSessions)
        loadAu = try c.lossyDouble(.loadAu)
        loadAuEst = try c.lossyDouble(.loadAuEst)
    }

    /// The day's load, or nil when some of it is unknown. Unrated is not easy.
    public var whole: Double? {
        guard withheldSessions == 0, ratedSessions + estimatedSessions >= sessions, loadAu != nil || loadAuEst != nil else { return nil }
        return (loadAu ?? 0) + (loadAuEst ?? 0)
    }
}

public struct BodyContext: Codable, Sendable, Equatable {
    public var checkIns: [DayTags]
    public var load: [DayLoad]
    public init(checkIns: [DayTags], load: [DayLoad]) {
        self.checkIns = checkIns
        self.load = load
    }
}

public struct WellnessSnapshot: Codable, Sendable, Equatable {
    public var signals: [WellnessSignal]
    public var nights: [WellnessNight]
    public var weighIns: [WeighIn]
    public init(signals: [WellnessSignal], nights: [WellnessNight], weighIns: [WeighIn]) {
        self.signals = signals
        self.nights = nights
        self.weighIns = weighIns
    }
}
