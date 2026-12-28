// What "On track" is made from: every run by its totals, the races, the lifting
// days, what a coach planned, the confirmed season's phases and what was eaten
// on long runs. Existing tables and views only; the arithmetic is in
// StrengthPresentation (OnTrack.swift).

import Foundation

public protocol OnTrackReads: Sendable {
    /// `today` is the account's day (YYYY-MM-DD).
    func buildUp(today: String) async -> Cached<BuildUpData>?
    /// How the pace of some long runs held late, as the server measures it. A run whose samples cannot say is left out.
    func held(_ ids: [String]) async -> Cached<[HeldRun]>?
}

/// One long run of `runs_held`.
public struct HeldRun: Codable, Hashable, Sendable {
    public var activityId: String
    /// Late against early on like slopes, hills allowed for, in percent. Minus is slower.
    @LossyNumber public var latePct: Double?

    public init(activityId: String, latePct: Double?) {
        self.activityId = activityId
        self.latePct = latePct
    }

    enum CodingKeys: String, CodingKey { case activityId = "activity_id", latePct = "late_pct" }
}

/// One counted run. nil is "not known", never zero.
public struct BuildUpRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sport: String
    public var startedAt: String
    @LossyNumber public var elapsedS: Double?
    @LossyNumber public var movingS: Double?
    @LossyNumber public var distanceM: Double?
    @LossyNumber public var ascentM: Double?
    @LossyNumber public var descentM: Double?

    public init(id: String, sport: String = "run", startedAt: String, elapsedS: Double?, movingS: Double? = nil, distanceM: Double? = nil,
                ascentM: Double? = nil, descentM: Double? = nil) {
        self.id = id
        self.sport = sport
        self.startedAt = startedAt
        self.elapsedS = elapsedS
        self.movingS = movingS
        self.distanceM = distanceM
        self.ascentM = ascentM
        self.descentM = descentM
    }

    enum CodingKeys: String, CodingKey {
        case id, sport
        case startedAt = "started_at", elapsedS = "elapsed_s", movingS = "moving_s", distanceM = "distance_m"
        case ascentM = "ascent_m", descentM = "descent_m"
    }
}

/// One `events` row that is a race. nil is "not entered".
public struct BuildUpRace: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var eventOn: String
    /// A, B or C.
    public var priority: String
    @LossyNumber public var distanceKm: Double?
    @LossyNumber public var ascentM: Double?
    @LossyNumber public var descentM: Double?
    /// It may be a copy that no longer counts.
    public var activityId: String?

    public init(id: String, name: String, eventOn: String, priority: String = "A", distanceKm: Double? = nil, ascentM: Double? = nil,
                descentM: Double? = nil, activityId: String? = nil) {
        self.id = id
        self.name = name
        self.eventOn = eventOn
        self.priority = priority
        self.distanceKm = distanceKm
        self.ascentM = ascentM
        self.descentM = descentM
        self.activityId = activityId
    }

    enum CodingKeys: String, CodingKey {
        case id, name, priority
        case eventOn = "event_on", distanceKm = "distance_km", ascentM = "ascent_m", descentM = "descent_m", activityId = "activity_id"
    }
}

/// What was eaten on one run of over 90 minutes, where the athlete said.
public struct BuildUpFuel: Codable, Hashable, Sendable {
    public var localDate: String
    public var race: Bool
    @LossyNumber public var carbsGPerH: Double?

    public init(localDate: String, race: Bool = false, carbsGPerH: Double?) {
        self.localDate = localDate
        self.race = race
        self.carbsGPerH = carbsGPerH
    }

    enum CodingKeys: String, CodingKey { case race, localDate = "local_date", carbsGPerH = "carbs_g_per_h" }
}

public struct BuildUpData: Codable, Sendable, Equatable {
    /// Oldest first, all there are.
    public var runs: [BuildUpRun]
    public var races: [BuildUpRace]
    /// When each finished lifting session began, oldest first.
    public var lifts: [String]
    /// The running coach's runs in force around today.
    public var planned: [PlannedRun]
    /// Days a plan in force could not be read for; "" for one with no day.
    public var planUnread: [String]
    /// The confirmed season's phases.
    public var phases: [PlanPhase]
    public var fuel: [BuildUpFuel]

    public init(runs: [BuildUpRun] = [], races: [BuildUpRace] = [], lifts: [String] = [], planned: [PlannedRun] = [], planUnread: [String] = [],
                phases: [PlanPhase] = [], fuel: [BuildUpFuel] = []) {
        self.runs = runs
        self.races = races
        self.lifts = lifts
        self.planned = planned
        self.planUnread = planUnread
        self.phases = phases
        self.fuel = fuel
    }

    /// How far back and ahead a plan is read.
    public static let planBefore = 42, planAfter = 112
}

extension PostgRESTAnalysisReads: OnTrackReads {
    public func held(_ ids: [String]) async -> Cached<[HeldRun]>? {
        await cached("on_track_held", "both:on_track_held") {
            try await get([HeldRun].self, "rpc/runs_held", [("p_activities", "{\(ids.joined(separator: ","))}")])
        }
    }

    public func buildUp(today: String) async -> Cached<BuildUpData>? {
        await cached("on_track", "both:on_track:\(planEpoch())") {
            struct Started: Decodable, Sendable { var started_at: String }
            struct PlanId: Decodable { var id: String }
            struct Gaps: Decodable, Sendable { var unreadable: [RunningPlan.Unread] }

            async let runs = pages([BuildUpRun].self, "v_live_activities", [
                ("select", "id,sport,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m"),
                ("sport", "in.(run,trail_run,treadmill_run,track)"), ("order", "started_at.asc,id.asc"),
            ])
            async let races = pages([BuildUpRace].self, "events", [
                ("select", "id,name,event_on,priority,distance_km,ascent_m,descent_m,activity_id"),
                ("kind", "eq.race"), ("discarded_at", "is.null"), ("order", "event_on.asc,id.asc"),
            ])
            async let lifts = pages([Started].self, "sessions", [
                ("select", "started_at"), ("discarded_at", "is.null"), ("ended_at", "not.is.null"), ("order", "started_at.asc,id.asc"),
            ])
            async let planned = plannedRuns(from: Self.day(today, minus: BuildUpData.planBefore),
                                            to: Self.day(today, plus: BuildUpData.planAfter) ?? today)
            async let gaps = get([Gaps].self, "external_plans", [
                ("select", "unreadable"), ("confirmed_at", "not.is.null"), ("withdrawn_at", "is.null"),
                ("covers_to", "gte.\(Self.day(today, minus: BuildUpData.planBefore))"),
            ])
            async let fuel = pages([BuildUpFuel].self, "v_fuel_history", [
                ("select", "local_date,race,carbs_g_per_h"), ("carbs_g_per_h", "not.is.null"), ("order", "started_at.asc,activity_id.asc"),
            ])
            let season = try await get([PlanId].self, "training_plans", [
                ("select", "id"), ("superseded_at", "is.null"), ("confirmed_at", "not.is.null"), ("limit", "1"),
            ]).first
            var phases: [PlanPhase] = []
            if let season {
                phases = try await get([PlanPhase].self, "plan_phases", [
                    ("select", "id,position,name,kind,modality,starts_on,ends_on,focus,sessions_per_week,block_lead,exit_gates"),
                    ("plan_id", "eq.\(season.id)"), ("order", "position.asc"),
                ])
            }
            return BuildUpData(runs: try await runs, races: try await races, lifts: try await lifts.map(\.started_at), planned: try await planned,
                               planUnread: try await gaps.flatMap { $0.unreadable.map { $0.on ?? "" } }, phases: phases, fuel: try await fuel)
        }
    }
}
