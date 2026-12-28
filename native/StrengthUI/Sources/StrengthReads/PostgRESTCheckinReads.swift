// Recent check-ins, for the strip and the line the check-in sheet gives back.
// The note is not read: neither shows it. `scripts/check-selects.mjs` checks
// the select list against the migrated schema.

import Foundation

/// One `v_checkins_local` row: when, energy 1 to 5 if given, and tags.
public struct CheckinRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var recordedAt: String
    public var energy: Int?
    public var tags: [String]
    enum CodingKeys: String, CodingKey { case id, energy, tags, recordedAt = "recorded_at" }

    public init(id: String, recordedAt: String, energy: Int?, tags: [String]) {
        self.id = id
        self.recordedAt = recordedAt
        self.energy = energy
        self.tags = tags
    }
}

public protocol CheckinReads: Sendable {
    /// Every check-in of `ownerId` from the local day `since` on, oldest first.
    func checkins(ownerId: String, since: String) async -> Cached<[CheckinRow]>?
}

extension PostgRESTAnalysisReads: CheckinReads {
    public func checkins(ownerId: String, since: String) async -> Cached<[CheckinRow]>? {
        await cached("checkins", "phone:checkins") {
            try await pages([CheckinRow].self, "v_checkins_local", [
                ("select", "id,recorded_at,energy,tags"), ("user_id", "eq.\(ownerId)"),
                ("local_date", "gte.\(since)"), ("order", "recorded_at.asc,id.asc"),
            ])
        }
    }
}

extension FixtureReads: CheckinReads {
    /// Made up, on the days before `skiDay` (the demo's today).
    public func checkins(ownerId: String, since: String) async -> Cached<[CheckinRow]>? {
        let made: [(before: Int, time: String, energy: Int?, tags: [String])] = [
            (12, "07:10", 4, []), (11, "18:40", 3, ["unusually_sore"]), (9, "07:30", 3, []), (9, "13:05", nil, ["pain"]),
            (7, "07:20", 4, ["great"]), (5, "07:45", 2, ["slept_badly"]), (4, "20:10", 3, []), (3, "07:15", 2, ["slept_badly", "pain"]),
            (3, "12:50", 3, []), (1, "07:35", 4, []),
        ]
        return wrap(made.enumerated().map { i, c in
            CheckinRow(id: "demo-checkin-\(i)", recordedAt: "\(PostgRESTAnalysisReads.day(skiDay, minus: c.before))T\(c.time):00+00:00",
                       energy: c.energy, tags: c.tags)
        }.filter { $0.recordedAt.prefix(10) >= since })
    }
}
