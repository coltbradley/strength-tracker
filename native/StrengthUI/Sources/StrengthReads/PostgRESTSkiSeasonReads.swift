// A ski season over PostgREST: the views, client, token, cache and error rules
// of the other endurance reads. Lines and runs are read under the owner's own
// RLS, kept in the account's folder on this device and sent nowhere (ST-177).

import Foundation

extension PostgRESTAnalysisReads {
    public func skiDays() async -> Cached<[SkiDayRecord]>? {
        await cached("ski_days", "mac:ski-days") {
            // An activity saved while the pages were read shows up twice.
            var seen = Set<String>()
            let found = try await pages([Activity].self, "v_live_activities", [
                ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
                ("sport", "eq.ski"), ("order", "started_at.desc,id.desc"),
            ]).filter { seen.insert($0.id).inserted }
            async let skied = withSkiDays(found)
            async let marks = getByIds(found.map(\.id)) { ids in
                try await self.get([SkiMarks].self, "activity_routes", [("select", "activity_id,km_markers"), ("activity_id", ids)])
            }
            // [km, lat, lon] each: only the side of the equator is kept.
            let south = Dictionary(try await marks.compactMap { m in
                m.kmMarkers.first { $0.count == 3 }.map { (m.activityId, $0[1] < 0) }
            }, uniquingKeysWith: { a, _ in a })
            return try await skied.map { SkiDayRecord(activity: $0, isSouthern: south[$0.id]) }
        }
    }

    public func skiLines(season: String, days: [String]) async -> Cached<[SkiDayLine]>? {
        await cached("ski_lines", "mac:ski-lines-2:\(season)") {
            async let lines = getByIds(days) { ids in
                try await self.get([SkiLine].self, "activity_routes", [("select", "activity_id,segments"), ("activity_id", ids)])
            }
            async let legs = skiRuns(of: days)
            let runs = Dictionary(grouping: try await legs, by: \.activityId)
            return try await lines.map { SkiDayLine(activityId: $0.activityId, segments: $0.segments, legs: (runs[$0.activityId] ?? []).map(\.leg)) }
        }
    }

    /// None from a server without the view: it is older than the app.
    private func skiRuns(of days: [String]) async throws -> [SkiRunOfDay] {
        do {
            // Fifty days of runs can be more than the server gives in one answer.
            return try await getByIds(days) { ids in
                try await self.pages([SkiRunOfDay].self, "v_ski_legs", [
                    ("select", "activity_id,leg_index,kind,started_at,ended_at,vertical_m,distance_m,max_speed_mps,start_fraction,end_fraction"),
                    ("activity_id", ids), ("kind", "in.(run,lift)"), ("order", "activity_id.asc,leg_index.asc"),
                ])
            }
        } catch let error where Self.isMissing(error) {
            return []
        }
    }
}

private struct SkiMarks: Decodable, Sendable {
    var activityId: String
    var kmMarkers: [[Double]]
    enum CodingKeys: String, CodingKey { case activityId = "activity_id", kmMarkers = "km_markers" }
}

private struct SkiLine: Decodable, Sendable {
    var activityId: String
    var segments: [String]
    enum CodingKeys: String, CodingKey { case segments, activityId = "activity_id" }
}

private struct SkiRunOfDay: Decodable, Sendable {
    var activityId: String
    var leg: SkiLeg
    enum CodingKeys: String, CodingKey { case activityId = "activity_id" }

    init(from decoder: Decoder) throws {
        activityId = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .activityId)
        leg = try SkiLeg(from: decoder)
    }
}
