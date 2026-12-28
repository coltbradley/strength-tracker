// A made-up month beside the demo's lifting. No real person's data.

import Foundation

extension FixtureReads: ProgramMonthReads {
    public func monthBeside(from: String, to: String) async -> Cached<MonthBeside>? {
        var runs: [PlannedRun] = []
        for week in -6...6 {
            runs += await FixtureRunningPlan.shared.state(week: week).runs.filter { $0.content.plannedOn >= from && $0.content.plannedOn <= to }
        }
        let race = RaceDay(id: "race-1", name: "Ridge Loop 25 km", eventOn: PostgRESTAnalysisReads.day(skiDay, plus: 9) ?? skiDay)
        return wrap(MonthBeside(runs: runs, done: Self.efforts + [skiEffort],
                                races: [race].filter { $0.eventOn >= from && $0.eventOn <= to }, phases: Self.phases))
    }
}
