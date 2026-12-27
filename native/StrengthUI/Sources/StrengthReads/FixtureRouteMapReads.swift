// Made-up runs over the demo's own invented route, so its map of every run has
// ground covered once and ground covered often. No real person's data.

import Foundation

extension FixtureReads: RouteMapReads {
    public func recordedRoutes() async -> Cached<[RecordedRoute]>? {
        wrap(Self.routeEfforts.map {
            RecordedRoute(id: $0.id, sport: $0.sport, name: $0.name, startedAt: $0.startedAt, distanceM: $0.distanceM, segments: [Self.line(of: $0.id)])
        } + [
            RecordedRoute(id: "r-away", sport: "run", name: "Lakeside loop", startedAt: "2026-08-02T08:00:00+00:00", distanceM: 8_000,
                          segments: ["_cidFt~oyU_@_@_@_@_@?_@^"]),
        ])
    }

    /// The long run itself, then shorter ones that turned back or stopped on it.
    static let routeEfforts: [Activity] = efforts.filter { $0.id == "a-trail" } + [
        Activity(id: "r-1", sport: "trail_run", name: "Ridge and back", startedAt: "2026-10-18T07:30:00+00:00", elapsedS: 5_400, movingS: 5_300, distanceM: 13_100),
        Activity(id: "r-2", sport: "trail_run", name: "Ridge, first half", startedAt: "2026-06-07T07:10:00+00:00", elapsedS: 3_300, movingS: 3_250, distanceM: 8_400),
        Activity(id: "r-3", sport: "run", startedAt: "2025-11-02T09:00:00+00:00", elapsedS: 3_100, movingS: 3_050, distanceM: 8_300),
        Activity(id: "r-4", sport: "run", name: "Before work", startedAt: "2025-05-14T06:20:00+00:00", elapsedS: 1_900, movingS: 1_880, distanceM: 4_900),
    ]

    /// The start of an encoded line is a shorter line.
    private static func line(of id: String) -> String {
        let shares: [String: Double] = ["r-1": 0.5, "r-2": 0.34, "r-3": 0.34, "r-4": 0.2]
        return String(demoRun.prefix(Int(Double(demoRun.count) * (shares[id] ?? 1))))
    }
}
