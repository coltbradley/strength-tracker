// The athlete's runs, each with its time, distance and climb and nothing else:
// what the running card adds up (RunTotals). The weekly views cannot say "the
// same days of last week", nor a year that begins on a Thursday, so the runs
// themselves are asked for: `v_live_activities`, the rows those views count.

import Foundation

public protocol RunTotalsReads: Sendable {
    /// Every counted run since the 1st of January before the one `today` is in.
    /// `today` is the athlete's local date (YYYY-MM-DD).
    func runHistory(today: String) async -> Cached<RunHistory>?
}

/// One run. nil is "unknown", never zero.
public struct RunRecord: Codable, Hashable, Sendable {
    public var id: String
    public var sport: String
    public var startedAt: String
    @LossyNumber public var movingS: Double?
    @LossyNumber public var elapsedS: Double?
    @LossyNumber public var distanceM: Double?
    @LossyNumber public var ascentM: Double?

    public init(id: String, sport: String = "run", startedAt: String, movingS: Double?, elapsedS: Double? = nil, distanceM: Double?, ascentM: Double? = nil) {
        self.id = id
        self.sport = sport
        self.startedAt = startedAt
        self.movingS = movingS
        self.elapsedS = elapsedS
        self.distanceM = distanceM
        self.ascentM = ascentM
    }

    enum CodingKeys: String, CodingKey {
        case id, sport, startedAt = "started_at", movingS = "moving_s", elapsedS = "elapsed_s", distanceM = "distance_m", ascentM = "ascent_m"
    }
}

public struct RunHistory: Codable, Sendable, Equatable {
    /// The local date it was asked on, so a saved copy never counts days it does not have.
    public var today: String
    public var runs: [RunRecord]

    public init(today: String, runs: [RunRecord]) {
        self.today = today
        self.runs = runs
    }

    /// The year before `today`'s, from its first day.
    static func since(_ today: String) -> String { "\((Int(today.prefix(4)) ?? 1970) - 1)-01-01" }
}

extension PostgRESTAnalysisReads {
    public func runHistory(today: String) async -> Cached<RunHistory>? {
        await cached("run_history", "phone:run-history") {
            // A day earlier in UTC holds the first local day in every zone.
            let since = Self.day(RunHistory.since(today), minus: 1)
            let rows = try await pages([RunRecord].self, "v_live_activities", [
                ("select", "id,sport,started_at,moving_s,elapsed_s,distance_m,ascent_m"),
                ("sport", "in.(run,trail_run,treadmill_run,track)"), ("started_at", "gte.\(since)T00:00:00Z"), ("order", "started_at.asc,id.asc"),
            ])
            // One saved while the pages were read can come twice.
            var seen = Set<String>()
            return RunHistory(today: today, runs: rows.filter { seen.insert($0.id).inserted })
        }
    }
}

extension FixtureReads {
    /// The weeks of `legsTrend`, run by run, so the pages agree; before them an
    /// even year and a half, with one run of unknown distance in it.
    public func runHistory(today: String) async -> Cached<RunHistory>? {
        var runs: [RunRecord] = []
        func add(_ monday: String, _ day: Int, _ minutes: Double, _ km: Double?, _ climb: Double?) {
            let date = PostgRESTAnalysisReads.day(monday, minus: -day)
            runs.append(RunRecord(id: "h-\(date)", startedAt: "\(date)T06:40:00+00:00", movingS: minutes * 60, distanceM: km.map { $0 * 1000 }, ascentM: climb))
        }
        for i in stride(from: 101, to: Self.trainedWeeks - 1, by: -1) {
            let monday = PostgRESTAnalysisReads.day("2026-12-07", minus: 7 * i)
            for (n, day) in [1, 3, 5].enumerated() {
                let minutes = 34 + Double((i * 7 + n * 11) % 24)
                add(monday, day, minutes, i == 40 && n == 1 ? nil : minutes / 6, 60 + Double((i * 13 + n * 29) % 90))
            }
        }
        for w in await legsTrend(TrendWindow(weeks: 26, since: "", today: today))?.value.weeks ?? [] {
            let minutes = w.runMovingMin ?? 0, km = w.runKm ?? 0
            let parts = w.runs == 2 ? [(0, 35.0), (1, 37.0)] : [(0, 55.0), (2, 55.0), (4, 60.0), (6, minutes - 170)]
            for (day, length) in parts {
                add(w.weekStart, day, length, w.runs == 2 ? (day == 0 ? 5.8 : 6.5) : km * length / minutes,
                    w.runs == 2 ? (day == 0 ? 24 : nil) : w.ascentM.map { $0 * length / minutes })
            }
        }
        return wrap(RunHistory(today: "2026-12-08", runs: runs.filter { $0.startedAt >= "2025" }))
    }
}
