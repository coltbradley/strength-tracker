// One race, before it and after it: `events`, `race_plans`, `v_race_debriefs`
// and `v_race_lap_splits`, and the runs it is read beside. Each part is a read
// of its own, so a slow or refused one never takes the page. The one table
// written here is `events`: a race is the athlete's own to add, change and take
// away (`RaceWrites`).
//
// The fuelling of a plan and of a debrief is not read: this page leaves it out.

import Foundation

public protocol RaceReads: Sendable {
    /// Every race that was not discarded, soonest first, with how it went.
    func races() async -> Cached<[RaceEntry]>?
    /// The live race plan and the laps of the run that was the race.
    func raceRecord(id: String) async -> Cached<RaceRecord>?
    /// One activity by its totals, and the runs of the 12 weeks before it. nil inside when it no longer counts.
    func raceRunInQuestion(id: String) async -> Cached<RaceBuild?>?
    /// The longest runs there are, longest first.
    func longestRuns() async -> Cached<[Activity]>?
    /// The running coach's runs in force between two days, both included.
    func raceRuns(from: String, to: String) async -> Cached<[PlannedRun]>?
}

public protocol RaceWrites: Sendable {
    /// Adds the race, or changes it. Sent twice it is still one race: the id is
    /// the sender's own, made once when the form opens.
    /// `was` is the race as the form opened with it: only what differs from it is
    /// sent, so a change made meanwhile somewhere else (the agent) stays.
    func saveRace(_ race: RaceEvent, was: RaceEvent?, isNew: Bool) async throws
    /// Takes it away (`discarded_at`). Taken away already is done.
    func removeRace(id: String) async throws
}

public extension RaceWrites {
    /// The whole race, whatever stood there.
    func saveRace(_ race: RaceEvent, isNew: Bool) async throws { try await saveRace(race, was: nil, isNew: isNew) }
}

/// Why a race was not saved, in a sentence for the athlete.
public struct RaceWriteError: Error, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// One `events` row that is a race. nil is "not entered", never flat.
public struct RaceEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var eventOn: String
    /// A, B or C.
    public var priority: String
    @LossyNumber public var distanceKm: Double?
    @LossyNumber public var ascentM: Double?
    @LossyNumber public var descentM: Double?
    /// road, trail, track, mixed or treadmill.
    public var terrain: String?
    public var notes: String?
    /// Their own goal time, whole seconds. nil is "not said".
    /// Not every saved copy has it: it is younger than the rest, so a missing one is none.
    public var goalTimeS: Double?
    /// The run that was the race. It may be a copy that no longer counts:
    /// `RaceEntry.run` is the one that does.
    public var activityId: String?

    public init(id: String, name: String, eventOn: String, priority: String = "A", distanceKm: Double? = nil, ascentM: Double? = nil,
                descentM: Double? = nil, terrain: String? = nil, notes: String? = nil, goalTimeS: Double? = nil, activityId: String? = nil) {
        self.id = id
        self.name = name
        self.eventOn = eventOn
        self.priority = priority
        self.distanceKm = distanceKm
        self.ascentM = ascentM
        self.descentM = descentM
        self.terrain = terrain
        self.notes = notes
        self.goalTimeS = goalTimeS
        self.activityId = activityId
    }

    enum CodingKeys: String, CodingKey {
        case id, name, priority, terrain, notes
        case eventOn = "event_on", distanceKm = "distance_km", ascentM = "ascent_m", descentM = "descent_m", goalTimeS = "goal_time_s", activityId = "activity_id"
    }

    /// Every column, empty ones as null: an update must be able to clear one.
    public func encode(to encoder: Encoder) throws { try encode(to: encoder, unlike: nil) }

    /// The columns that differ from `was`, or all of them.
    func encode(to encoder: Encoder, unlike was: RaceEvent?) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func put<V: Encodable & Equatable>(_ value: V, _ old: V?, _ key: CodingKeys) throws {
            if was == nil || value != old { try c.encode(value, forKey: key) }
        }
        try put(id, was?.id, .id)
        try put(name, was?.name, .name)
        try put(eventOn, was?.eventOn, .eventOn)
        try put(priority, was?.priority, .priority)
        try put(distanceKm, was?.distanceKm, .distanceKm)
        try put(ascentM, was?.ascentM, .ascentM)
        try put(descentM, was?.descentM, .descentM)
        try put(terrain, was?.terrain, .terrain)
        try put(notes, was?.notes, .notes)
        try put(goalTimeS, was?.goalTimeS, .goalTimeS)
        try put(activityId, was?.activityId, .activityId)
    }
}

/// One `v_race_debriefs` row: what the athlete confirmed about a race.
public struct RaceDebrief: Codable, Hashable, Sendable {
    /// A time at a named place, counted from the start.
    public struct Split: Codable, Hashable, Sendable {
        public var label: String
        public var elapsedS: Double
        public var atKm: Double?
        public var note: String?

        public init(label: String, elapsedS: Double, atKm: Double? = nil, note: String? = nil) {
            self.label = label
            self.elapsedS = elapsedS
            self.atKm = atKm
            self.note = note
        }

        enum CodingKeys: String, CodingKey { case label, note, elapsedS = "elapsed_s", atKm = "at_km" }
    }

    public var eventId: String
    /// finished, dnf or dns.
    public var outcome: String
    public var finishS: Int?
    public var placeOverall: Int?
    public var placeCategory: Int?
    public var category: String?
    @LossyNumber public var stoppedAtKm: Double?
    public var splits: [Split]
    public var conditions: String?
    @LossyNumber public var temperatureC: Double?
    public var problems: String?
    public var lessons: String?

    public init(eventId: String, outcome: String = "finished", finishS: Int? = nil, placeOverall: Int? = nil, placeCategory: Int? = nil,
                category: String? = nil, stoppedAtKm: Double? = nil, splits: [Split] = [], conditions: String? = nil,
                temperatureC: Double? = nil, problems: String? = nil, lessons: String? = nil) {
        self.eventId = eventId
        self.outcome = outcome
        self.finishS = finishS
        self.placeOverall = placeOverall
        self.placeCategory = placeCategory
        self.category = category
        self.stoppedAtKm = stoppedAtKm
        self.splits = splits
        self.conditions = conditions
        self.temperatureC = temperatureC
        self.problems = problems
        self.lessons = lessons
    }

    enum CodingKeys: String, CodingKey {
        case outcome, category, splits, conditions, problems, lessons
        case eventId = "event_id", finishS = "finish_s", placeOverall = "place_overall", placeCategory = "place_category"
        case stoppedAtKm = "stopped_at_km", temperatureC = "temperature_c"
    }
}

public struct RaceEntry: Codable, Hashable, Sendable, Identifiable {
    public var event: RaceEvent
    public var debrief: RaceDebrief?
    /// The counted run that was the race, when one is linked.
    public var run: Activity?
    public var id: String { event.id }

    public init(event: RaceEvent, debrief: RaceDebrief? = nil, run: Activity? = nil) {
        self.event = event
        self.debrief = debrief
        self.run = run
    }
}

/// The live `race_plans` row of a race.
public struct RacePlan: Codable, Hashable, Sendable {
    /// A stretch and the effort meant for it: heart rate, RPE or both. The
    /// server takes no pace here.
    public struct Section: Codable, Hashable, Sendable {
        public var fromKm: Double
        public var toKm: Double
        public var hrLow: Double?
        public var hrHigh: Double?
        public var rpeLow: Double?
        public var rpeHigh: Double?
        public var note: String?

        public init(fromKm: Double, toKm: Double, hrLow: Double? = nil, hrHigh: Double? = nil, rpeLow: Double? = nil, rpeHigh: Double? = nil,
                    note: String? = nil) {
            self.fromKm = fromKm
            self.toKm = toKm
            self.hrLow = hrLow
            self.hrHigh = hrHigh
            self.rpeLow = rpeLow
            self.rpeHigh = rpeHigh
            self.note = note
        }

        enum CodingKeys: String, CodingKey {
            case note, fromKm = "from_km", toKm = "to_km", hrLow = "hr_low", hrHigh = "hr_high", rpeLow = "rpe_low", rpeHigh = "rpe_high"
        }
    }

    public var pacing: [Section]
    public var notes: String?

    public init(pacing: [Section], notes: String? = nil) {
        self.pacing = pacing
        self.notes = notes
    }
}

/// One `v_race_lap_splits` row: a lap, and where and when it ended.
public struct RaceLap: Codable, Hashable, Sendable {
    public var lapIndex: Int
    @LossyNumber public var elapsedS: Double?
    @LossyNumber public var distanceM: Double?
    @LossyNumber public var ascentM: Double?
    @LossyNumber public var descentM: Double?
    @LossyNumber public var avgHr: Double?
    @LossyNumber public var endS: Double?
    @LossyNumber public var endM: Double?

    public init(lapIndex: Int, elapsedS: Double?, distanceM: Double?, ascentM: Double? = nil, descentM: Double? = nil, avgHr: Double? = nil,
                endS: Double?, endM: Double?) {
        self.lapIndex = lapIndex
        self.elapsedS = elapsedS
        self.distanceM = distanceM
        self.ascentM = ascentM
        self.descentM = descentM
        self.avgHr = avgHr
        self.endS = endS
        self.endM = endM
    }

    enum CodingKeys: String, CodingKey {
        case lapIndex = "lap_index", elapsedS = "lap_elapsed_s", distanceM = "lap_distance_m", ascentM = "lap_ascent_m"
        case descentM = "lap_descent_m", avgHr = "lap_avg_hr", endS = "cumulative_elapsed_s", endM = "cumulative_distance_m"
    }
}

public struct RaceRecord: Codable, Hashable, Sendable {
    public var plan: RacePlan?
    public var laps: [RaceLap]

    public init(plan: RacePlan? = nil, laps: [RaceLap] = []) {
        self.plan = plan
        self.laps = laps
    }
}

/// The runs of the weeks up to a day.
public struct RaceBuild: Codable, Hashable, Sendable {
    /// The day it was read for. Kept, so an old copy is never read as reaching today.
    public var day: String
    /// The run asked about. nil when a day was.
    public var run: Activity?
    /// Newest first.
    public var before: [Activity]

    public init(day: String, run: Activity? = nil, before: [Activity]) {
        self.day = day
        self.run = run
        self.before = before
    }

    public static let weeks = 12
}
