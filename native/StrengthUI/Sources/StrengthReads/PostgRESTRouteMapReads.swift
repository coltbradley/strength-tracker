// `RouteMapReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. An error report carries the read's name alone.

import Foundation

extension PostgRESTAnalysisReads: RouteMapReads {
    static let routesKey = "mac:recorded-routes"

    public func recordedRoutes() async -> Cached<[RecordedRoute]>? {
        await cached("recorded_routes", Self.routesKey) {
            let made = try await pages([RouteMade].self, "activity_routes", [
                ("select", "activity_id,derived_at"), ("order", "activity_id.asc"),
            ])
            guard !made.isEmpty else { return [] }
            let live = try await pages([RouteActivity].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,distance_m"), ("order", "started_at.desc,id.desc"),
            ])
            let madeAt = Dictionary(made.map { ($0.activityId, $0.derivedAt) }, uniquingKeysWith: { _, new in new })

            var lines: [String: RouteLine] = [:]
            if let (data, _) = try? cache.get(Self.routesKey), let saved = try? JSONDecoder().decode([RecordedRoute].self, from: data) {
                for r in saved where madeAt[r.id] == r.derivedAt {
                    lines[r.id] = RouteLine(activityId: r.id, derivedAt: r.derivedAt, light: r.segments)
                }
            }
            // An activity saved while the pages were read shows up twice.
            var seen = Set<String>()
            let wanted = live.filter { madeAt[$0.id] != nil && seen.insert($0.id).inserted }
            for line in try await lightLines(wanted.map(\.id).filter { lines[$0] == nil }) { lines[line.activityId] = line }
            return wanted.compactMap { a in
                lines[a.id].map { line in
                    RecordedRoute(id: a.id, sport: a.sport, name: a.name, startedAt: a.startedAt, distanceM: a.distanceM,
                                  derivedAt: line.derivedAt, segments: line.light ?? line.segments ?? [])
                }
            }
        }
    }

    /// Hundreds of lines on one map need few points each: the server keeps such
    /// a line beside the whole one. The whole one stands in where there is none
    /// yet, or the server is older than the app.
    private func lightLines(_ ids: [String]) async throws -> [RouteLine] {
        @Sendable func lines(_ column: String, _ ids: [String]) async throws -> [RouteLine] {
            try await getByIds(ids) { ids in
                try await self.get([RouteLine].self, "activity_routes", [("select", "activity_id,derived_at,\(column)"), ("activity_id", ids)])
            }
        }
        let light: [RouteLine]
        do {
            light = try await lines("light_segments", ids)
        } catch let ReadError.refused(_, _, code, _) where code == "42703" {
            return try await lines("segments", ids)
        }
        let found = Set(light.filter { $0.light != nil }.map(\.activityId)), bare = ids.filter { !found.contains($0) }
        return try await light.filter { $0.light != nil } + (bare.isEmpty ? [] : lines("segments", bare))
    }
}

private struct RouteMade: Decodable, Sendable {
    var activityId: String
    var derivedAt: String
    enum CodingKeys: String, CodingKey { case activityId = "activity_id", derivedAt = "derived_at" }
}

private struct RouteLine: Decodable, Sendable {
    var activityId: String
    var derivedAt: String
    var light: [String]?
    var segments: [String]?
    enum CodingKeys: String, CodingKey { case segments, light = "light_segments", activityId = "activity_id", derivedAt = "derived_at" }
}

private struct RouteActivity: Decodable, Sendable {
    var id: String
    var sport: String
    var name: String?
    var startedAt: String
    var distanceM: Double?

    enum CodingKeys: String, CodingKey { case id, sport, name, startedAt = "started_at", distanceM = "distance_m" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sport = try c.decode(String.self, forKey: .sport)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        distanceM = try c.lossyDouble(.distanceM)
    }
}
