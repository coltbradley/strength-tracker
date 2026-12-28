// A made-up year of running for "On track", counted back from the day asked for.
// `-on-track-race`: a 50 km race ahead and one behind. `-on-track-plan`: the same
// race with a coach's plan and a season. Else no race at all. No real person's data.

import Foundation

extension FixtureReads: OnTrackReads {
    public func buildUp(today: String) async -> Cached<BuildUpData>? {
        FixtureRaces.shared.today = today
        let asked = Self.asked
        return wrap(Self.buildUp(today: today, race: asked.race, plan: asked.plan))
    }

    private static var asked: (race: Bool, plan: Bool) {
        let all = ProcessInfo.processInfo.arguments, plan = all.contains("-on-track-plan")
        return (plan || all.contains("-on-track-race"), plan)
    }

    /// The same races for the race pages, so each has a page behind it.
    static var onTrackRaces: [RaceEntry] { asked.race ? raceEntries(of: buildUp(today: FixtureRaces.shared.today, race: true, plan: false)) : [] }

    static func raceEntries(of data: BuildUpData) -> [RaceEntry] {
        data.races.map { r in
            RaceEntry(event: RaceEvent(id: r.id, name: r.name, eventOn: r.eventOn, priority: "A", distanceKm: r.distanceKm, ascentM: r.ascentM, descentM: r.descentM, terrain: "trail"),
                      debrief: data.runs.first { $0.id == r.activityId }.map { RaceDebrief(eventId: r.id, finishS: $0.elapsedS.map { Int($0) }) })
        }
    }

    public func held(_ ids: [String]) async -> Cached<[HeldRun]>? {
        wrap(ids.enumerated().map { HeldRun(activityId: $1, latePct: -4 - Double($0 % 3)) })
    }

    /// The race is 59 days ahead, the earlier one 28 weeks before it.
    public static func buildUp(today: String, race: Bool, plan: Bool) -> BuildUpData {
        func day(_ n: Int) -> String { n < 0 ? PostgRESTAnalysisReads.day(today, minus: -n) : PostgRESTAnalysisReads.day(today, plus: n) ?? today }
        let ahead = 59, behind = ahead - 196
        var out = BuildUpData()
        // Four runs a week for 40 weeks: 3, 5 and 7 days before each week's long one.
        for week in stride(from: 40, through: 0, by: -1) {
            let last = -2 - 7 * week, toEarlier = behind - last
            let build = (0...112).contains(toEarlier)
            // The weeks after the earlier race were off.
            if (-28..<0).contains(toEarlier) { continue }
            let step = Double(build ? 16 - toEarlier / 7 : max(0, 6 - week))
            // The earlier race itself stands in place of its week's long run.
            let long = build ? 100 + step * 11 : 95 + step * 13
            let down = build ? 500 + step * 62 : 380 + step * 55
            if !(0..<7).contains(toEarlier) {
                out.runs.append(run("long-\(week)", day(last), long, down, trail: true))
            }
            for (i, before) in [3, 5].enumerated() { out.runs.append(run("easy-\(week)-\(i)", day(last - before), 48 + Double(i * 9), 40)) }
            if build { out.runs.append(run("mid-\(week)", day(last - 1), 62, 120)) }
            for before in [2, 4] where before == 2 || week % 2 == 0 { out.lifts.append("\(day(last - before))T17:00:00+00:00") }
            if week % 2 == 0 { out.fuel.append(BuildUpFuel(localDate: day(last), carbsGPerH: build ? 55 : 38)) }
        }
        guard race else { return sorted(out) }
        out.runs.append(BuildUpRun(id: "earlier-race", sport: "trail_run", startedAt: "\(day(behind))T06:00:00+00:00", elapsedS: 25_800, movingS: 24_600,
                                   distanceM: 49_600, ascentM: 2_050, descentM: 2_060))
        out.races = [
            BuildUpRace(id: "race-0", name: "Old Mill 50", eventOn: day(behind), distanceKm: 50, ascentM: 2_000, descentM: 2_000, activityId: "earlier-race"),
            BuildUpRace(id: "race-1", name: "Pine Ridge 50", eventOn: day(ahead), distanceKm: 50, ascentM: 2_100, descentM: 1_900),
        ]
        guard plan else { return sorted(out) }
        let origin = PlannedRun.Origin(revision: 1, sourceKind: "coach_text", confirmedAt: "\(day(-40))T08:00:00+00:00")
        for week in -5...8 where 7 * week - 2 < ahead {
            for (i, (offset, minutes, title)) in [(-3, 50.0, "Easy"), (0, week > 5 ? 100 : 170 + Double(week) * 12, "Long run")].enumerated() {
                out.planned.append(PlannedRun(id: "plan-\(week)-\(i)", sourceLabel: "Hollis Running", position: i,
                                              content: RunContent(plannedOn: day(7 * week - 2 + offset), title: title, durationMin: minutes), plan: origin))
            }
        }
        out.phases = [PlanPhase(id: "phase-1", position: 0, name: "Build", kind: "build", modality: "both", startsOn: day(-30), endsOn: day(30),
                                focus: nil, sessionsPerWeek: 2)]
        return sorted(out)
    }

    private static func sorted(_ d: BuildUpData) -> BuildUpData {
        var d = d
        d.runs.sort { $0.startedAt < $1.startedAt }
        d.lifts.sort()
        return d
    }

    private static func run(_ id: String, _ day: String, _ minutes: Double, _ down: Double, trail: Bool = false) -> BuildUpRun {
        BuildUpRun(id: "track-\(id)", sport: trail ? "trail_run" : "run", startedAt: "\(day)T07:00:00+00:00", elapsedS: minutes * 60, movingS: minutes * 57,
                   distanceM: minutes * (trail ? 125 : 165), ascentM: down * 1.02, descentM: down)
    }
}
