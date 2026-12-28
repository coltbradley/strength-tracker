// Which finished run answers one of a coach's planned runs (ST-53). The server
// decides (`v_planned_run_matches`); nothing here changes the plan.

import Foundation

public protocol PlannedRunReads: Sendable {
    /// `id` is a `PlannedRun`'s. An answer without an activity means none is matched.
    func finishedRun(for id: String) async -> Cached<FinishedRun>?
}

public struct FinishedRun: Codable, Sendable, Equatable {
    public var activity: Activity?
    /// athlete (they said so) or day (the run on that day).
    public var matchedBy: String?
    /// Time in the zones of that day, and what is known of where the heart rate came from. nil when it could not be read.
    public var zones: HRZoneTime?
    public var hrSource: String?
    public var hasBeats: Bool?
    public var hasBalance: Bool?

    public init(activity: Activity? = nil, matchedBy: String? = nil, zones: HRZoneTime? = nil, hrSource: String? = nil, hasBeats: Bool? = nil, hasBalance: Bool? = nil) {
        self.activity = activity
        self.matchedBy = matchedBy
        self.zones = zones
        self.hrSource = hrSource
        self.hasBeats = hasBeats
        self.hasBalance = hasBalance
    }
}

extension FixtureReads: PlannedRunReads {
    /// Every demo run up to today was done.
    public func finishedRun(for id: String) async -> Cached<FinishedRun>? {
        let week = await FixtureRunningPlan.shared.state(week: 0)
        guard let run = week.runs.first(where: { $0.id == id }), run.content.plannedOn <= week.today,
              var done = Self.efforts.first(where: { $0.id == "a-file" }) else { return wrap(FinishedRun()) }
        done.startedAt = "\(run.content.plannedOn)T06:40:00+00:00"
        return wrap(FinishedRun(activity: done, matchedBy: "day", zones: Self.zoneTime(3_735, 75, [2_460, 960, 240, 0, 0]), hrSource: "chest_strap"))
    }
}
