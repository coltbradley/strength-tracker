// What stands beside the lifting in the month Program shows: the coach's runs,
// what was recorded, the races, and the season's blocks. One answer for the
// whole range, so a month costs a handful of requests and not one set a week.
// The lifting itself is read as any week is (`StrengthSync.week`), and never
// waits on this.

import Foundation

public struct MonthBeside: Codable, Equatable, Sendable {
    /// The coach's runs in force.
    public var runs: [PlannedRun]
    /// Recorded activities, from a day before the range to a day after it: which
    /// calendar day one belongs to is the account's zone's to say.
    public var done: [Activity]
    public var races: [RaceDay]
    /// Of the season in force, when it is confirmed.
    public var phases: [PlanPhase]

    public init(runs: [PlannedRun] = [], done: [Activity] = [], races: [RaceDay] = [], phases: [PlanPhase] = []) {
        self.runs = runs
        self.done = done
        self.races = races
        self.phases = phases
    }
}

/// One `events` row that is a race.
public struct RaceDay: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// YYYY-MM-DD.
    public var eventOn: String

    public init(id: String, name: String, eventOn: String) {
        self.id = id
        self.name = name
        self.eventOn = eventOn
    }

    enum CodingKeys: String, CodingKey { case id, name, eventOn = "event_on" }
}

public protocol ProgramMonthReads: Sendable {
    /// Between two days (YYYY-MM-DD, inclusive).
    func monthBeside(from: String, to: String) async -> Cached<MonthBeside>?
}

extension PostgRESTAnalysisReads: ProgramMonthReads {
    public func monthBeside(from: String, to: String) async -> Cached<MonthBeside>? {
        await cached("month_beside", "mac:month:\(planEpoch()):\(from):\(to)") {
            guard let since = Self.day(from, plus: -1), let until = Self.day(to, plus: 2) else { throw ReadError.refused("unreadable day") }
            async let runs = plannedRuns(from: from, to: to)
            async let phases = seasonPhases()
            async let races = get([RaceDay].self, "events", [
                ("select", "id,name,event_on"), ("kind", "eq.race"), ("discarded_at", "is.null"),
                ("event_on", "gte.\(from)"), ("event_on", "lte.\(to)"), ("order", "event_on.asc,id.asc"),
            ])
            let done = try await pages([Activity].self, "v_live_activities", [
                ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,source,origin"),
                ("started_at", "gte.\(since)T00:00:00Z"), ("started_at", "lt.\(until)T00:00:00Z"), ("order", "started_at.asc,id.asc"),
            ])
            return try await MonthBeside(runs: runs, done: withSkiDays(done), races: races, phases: phases)
        }
    }
}
