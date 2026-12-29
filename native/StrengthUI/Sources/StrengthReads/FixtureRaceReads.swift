// Made-up races for the demo, previews and tests: one to come, which is the
// season's own goal, and two that were run. No real person's data.

import Foundation

/// What was added, changed or taken away while the demo ran.
final class FixtureRaces: @unchecked Sendable {
    static let shared = FixtureRaces()
    private let lock = NSLock()
    /// nil is one that was taken away.
    private var changed: [String: RaceEvent?] = [:]
    /// The day "On track" was last asked for: its races are counted from it.
    private var asked = "2026-12-08"

    var today: String {
        get { lock.withLock { asked } }
        set { lock.withLock { asked = newValue } }
    }

    func set(_ id: String, _ event: RaceEvent?) { lock.withLock { changed[id] = .some(event) } }

    func all(_ made: [RaceEntry], runs: [Activity]) -> [RaceEntry] {
        let changed = lock.withLock { self.changed }
        let kept = made.compactMap { entry -> RaceEntry? in
            guard let change = changed[entry.id] else { return entry }
            return change.map { RaceEntry(event: $0, debrief: entry.debrief, run: entry.run) }
        }
        let new = changed.compactMap { id, event in made.contains { $0.id == id } ? nil : event }
        return (kept + new.map { e in RaceEntry(event: e, run: runs.first { $0.id == e.activityId }) }).sorted { ($0.event.eventOn, $0.id) < ($1.event.eventOn, $1.id) }
    }
}

extension FixtureReads: RaceWrites {
    public func saveRace(_ race: RaceEvent, was: RaceEvent?, isNew: Bool) async throws { FixtureRaces.shared.set(race.id, race) }
    public func removeRace(id: String) async throws { FixtureRaces.shared.set(id, nil) }
}

extension FixtureReads: RaceReads {
    public func races() async -> Cached<[RaceEntry]>? { wrap(FixtureRaces.shared.all(Self.raceEntries + Self.onTrackRaces, runs: Self.raceRuns)) }

    public func raceRecord(id: String) async -> Cached<RaceRecord>? {
        let record: RaceRecord
        switch id {
        case "race-next": record = RaceRecord(plan: Self.nextRacePlan)
        case "race-ridge": record = RaceRecord(plan: Self.ridgeRacePlan, laps: Self.ridgeLaps)
        default: record = RaceRecord()
        }
        return wrap(record)
    }

    private static var raceRuns: [Activity] {
        let ids = Set(["r-1", "r-2", "r-3", "r-4"])
        return (efforts + routeEfforts.filter { ids.contains($0.id) }).filter { ["run", "trail_run", "treadmill_run", "track"].contains($0.sport) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    private static func before(_ day: String) -> [Activity] {
        let since = PostgRESTAnalysisReads.day(day, minus: 7 * RaceBuild.weeks)
        return raceRuns.filter { $0.startedAt.prefix(10) >= since && $0.startedAt.prefix(10) <= day }
    }

    public func raceRunInQuestion(id: String) async -> Cached<RaceBuild?>? {
        wrap(Self.raceRuns.first { $0.id == id }.map { run in
            let day = String(run.startedAt.prefix(10))
            return RaceBuild(day: day, run: run, before: Self.before(day).filter { $0.id != id })
        })
    }

    public func longestRuns() async -> Cached<[Activity]>? {
        wrap(Array(Self.raceRuns.filter { $0.distanceM != nil }.sorted { $0.distanceM ?? 0 > $1.distanceM ?? 0 }.prefix(3)))
    }

    public func raceRuns(from: String, to: String) async -> Cached<[PlannedRun]>? {
        wrap([
            PlannedRun(id: "race-run-1", sourceLabel: "Hollis Running",
                       content: RunContent(plannedOn: "2026-12-10", title: "6 × 800 m", durationMin: 55, target: "at 5 km effort", sourceLabels: ["key"])),
            PlannedRun(id: "race-run-2", sourceLabel: "Hollis Running",
                       content: RunContent(plannedOn: "2026-12-11", title: "Easy", durationMin: 40, sourceLabels: ["easy"])),
            PlannedRun(id: "race-run-3", sourceLabel: "Hollis Running",
                       content: RunContent(plannedOn: "2026-12-13", title: "Long run", durationMin: 100, sourceLabels: ["long"])),
        ].filter { $0.content.plannedOn >= from && $0.content.plannedOn <= to })
    }

    static let raceEntries = [
        RaceEntry(
            event: RaceEvent(id: "race-spring", name: "Spring 5 km 2026", eventOn: "2026-03-29", priority: "B", distanceKm: 5, ascentM: 40, descentM: 40, terrain: "road"),
            debrief: RaceDebrief(eventId: "race-spring", finishS: 1_608, placeOverall: 112, placeCategory: 21, category: "M35",
                                 splits: [.init(label: "Turn at the bridge", elapsedS: 782, atKm: 2.5)], conditions: "Dry, a headwind on the way back",
                                 temperatureC: 9, problems: "First kilometre far too fast.", lessons: "Hold back until the bridge.")),
        RaceEntry(
            event: RaceEvent(id: "race-ridge", name: "Ridge Trail 13", eventOn: "2026-10-18", priority: "C", distanceKm: 13.1, ascentM: 690, descentM: 700,
                             terrain: "trail", activityId: "r-1"),
            debrief: RaceDebrief(eventId: "race-ridge", finishS: 5_352, placeOverall: 34, conditions: "Fog on top, wet roots", temperatureC: 11,
                                 lessons: "Walked the steepest climb and lost nothing by it."),
            run: routeEfforts.first { $0.id == "r-1" }),
        RaceEntry(event: RaceEvent(id: "race-next", name: "Spring 5 km", eventOn: "2027-03-28", distanceKm: 5, ascentM: 40, descentM: 40, terrain: "road",
                                   goalTimeS: 1_500)),
    ]

    static let nextRacePlan = RacePlan(pacing: [
        RacePlan.Section(fromKm: 0, toKm: 2.5, rpeLow: 7, rpeHigh: 8, note: "Hold back until the bridge."),
        RacePlan.Section(fromKm: 2.5, toKm: 5, hrLow: 168, hrHigh: 178, rpeLow: 9, rpeHigh: 10),
    ])

    static let ridgeRacePlan = RacePlan(pacing: [
        RacePlan.Section(fromKm: 0, toKm: 5, hrLow: 145, hrHigh: 155, note: "Walk what is too steep to run."),
        RacePlan.Section(fromKm: 5, toKm: 13.1, hrLow: 150, hrHigh: 165),
    ])

    static let ridgeLaps: [RaceLap] = {
        let laps: [(s: Double, heart: Double)] = [
            (398, 144), (455, 152), (512, 158), (470, 156), (421, 151), (395, 153), (402, 157), (388, 155), (371, 158), (380, 161), (365, 162), (372, 163), (381, 166),
        ]
        var clock = 0.0
        return laps.enumerated().map { i, l in
            clock += l.s
            return RaceLap(lapIndex: i, elapsedS: l.s, distanceM: 1_000, avgHr: l.heart, endS: clock, endM: Double(i + 1) * 1_000)
        }
    }()
}
