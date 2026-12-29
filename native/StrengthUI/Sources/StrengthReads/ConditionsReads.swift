// The weather a run was run in, and what the forecast changes about the next
// (docs/decisions.md, 2026-12-28, "Weather of a run, and one correction for heat").
// The server asks a weather service for the rounded area of a run and answers
// here without any place. What the heat cost is worked out there, once, for
// everyone who needs it: nothing on a device works it out again.

import Foundation

public protocol ConditionsReads: Sendable {
    /// nil inside the answer: the weather of this run is not known, or not yet. Never "mild".
    func runConditions(id: String) async -> Cached<RunConditions?>?
    /// What the forecast changes about running today or tomorrow, a line a day at most. Empty: nothing to say.
    func runOutlook() async -> Cached<[RunOutlook]>?
}

/// A `v_activity_conditions` row: at the run's own height, over its own hours.
public struct RunConditions: Codable, Sendable, Equatable {
    public var activityId: String
    public var tempC: Double
    public var dewC: Double
    public var maxTempC: Double
    public var windMps: Double?
    public var sunWm2: Double?
    public var rainMm: Double?
    /// US air quality index.
    public var aqi: Double?
    /// Days with a hot run in the two weeks before.
    public var heatDays: Int
    /// Share of speed the heat cost a usual runner: 0.03 is 3%.
    public var slower: Double
    /// How much more of it in the last third than in the first.
    public var lateSlower: Double
    public var source: String

    public init(activityId: String, tempC: Double, dewC: Double, maxTempC: Double, windMps: Double? = nil, sunWm2: Double? = nil, rainMm: Double? = nil,
                aqi: Double? = nil, heatDays: Int = 0, slower: Double, lateSlower: Double = 0, source: String = "open_meteo_forecast") {
        self.activityId = activityId
        self.tempC = tempC
        self.dewC = dewC
        self.maxTempC = maxTempC
        self.windMps = windMps
        self.sunWm2 = sunWm2
        self.rainMm = rainMm
        self.aqi = aqi
        self.heatDays = heatDays
        self.slower = slower
        self.lateSlower = lateSlower
        self.source = source
    }
}

/// One line of `run_outlook`, in the athlete's own hours.
public struct RunOutlook: Codable, Sendable, Equatable {
    /// YYYY-MM-DD.
    public var on: String
    /// heat or air.
    public var kind: String
    /// The hour they usually start, or now when that has passed.
    public var hour: Int
    public var tempC: Double
    public var slower: Double
    public var aqi: Double?
    public var otherDayOk: Bool
    /// The last start hour before it, and the first after it, that halves the cost.
    public var before: Int?
    public var after: Int?

    public init(on: String, kind: String, hour: Int, tempC: Double, slower: Double, aqi: Double? = nil, otherDayOk: Bool = false, before: Int? = nil, after: Int? = nil) {
        self.on = on
        self.kind = kind
        self.hour = hour
        self.tempC = tempC
        self.slower = slower
        self.aqi = aqi
        self.otherDayOk = otherDayOk
        self.before = before
        self.after = after
    }
}

/// What a list of runs carries of it.
public struct RunHeatCost: Codable, Sendable, Equatable {
    public var slower: Double
    public var lateSlower: Double
    /// The mean height it was run at, metres.
    public var height: Double?
    public init(slower: Double, lateSlower: Double = 0, height: Double? = nil) {
        self.slower = slower
        self.lateSlower = lateSlower
        self.height = height
    }
}

// MARK: PostgREST

/// Numbers come as numbers or, from a numeric column, as text.
private struct ConditionsRow: Decodable, Sendable {
    var activityId: String
    @LossyNumber var tempC: Double?
    @LossyNumber var dewC: Double?
    @LossyNumber var maxTempC: Double?
    @LossyNumber var windMps: Double?
    @LossyNumber var sunWm2: Double?
    @LossyNumber var rainMm: Double?
    @LossyNumber var aqi: Double?
    @LossyNumber var heatDays: Double?
    @LossyNumber var slower: Double?
    @LossyNumber var lateSlower: Double?
    var source: String

    enum CodingKeys: String, CodingKey {
        case activityId = "activity_id", tempC = "temp_c", dewC = "dew_c", maxTempC = "max_temp_c", windMps = "wind_mps", sunWm2 = "sun_wm2", rainMm = "rain_mm"
        case aqi, heatDays = "heat_days", slower, lateSlower = "late_slower", source
    }

    var row: RunConditions? {
        guard let tempC, let dewC, let slower else { return nil }
        return RunConditions(activityId: activityId, tempC: tempC, dewC: dewC, maxTempC: maxTempC ?? tempC, windMps: windMps, sunWm2: sunWm2, rainMm: rainMm,
                             aqi: aqi, heatDays: Int(heatDays ?? 0), slower: slower, lateSlower: lateSlower ?? 0, source: source)
    }
}

private struct HeatRow: Decodable, Sendable {
    var activityId: String
    @LossyNumber var slower: Double?
    @LossyNumber var lateSlower: Double?
    @LossyNumber var height: Double?
    enum CodingKeys: String, CodingKey { case activityId = "activity_id", slower, lateSlower = "late_slower", height = "mean_height_m" }
}

private struct OutlookRow: Decodable, Sendable {
    var on: String
    var kind: String
    var hour: Int
    @LossyNumber var tempC: Double?
    @LossyNumber var slower: Double?
    @LossyNumber var aqi: Double?
    var otherDayOk: Bool?
    var before: Int?
    var after: Int?
    enum CodingKeys: String, CodingKey { case on, kind, hour, tempC = "temp_c", slower, aqi, otherDayOk = "other_day_ok", before, after }

    var row: RunOutlook? {
        guard let tempC, let slower else { return nil }
        return RunOutlook(on: on, kind: kind, hour: hour, tempC: tempC, slower: slower, aqi: aqi, otherDayOk: otherDayOk ?? false, before: before, after: after)
    }
}

extension PostgRESTAnalysisReads: ConditionsReads {
    public func runConditions(id: String) async -> Cached<RunConditions?>? {
        await cached("run conditions", "mac:run-conditions:\(id)") {
            do {
                return try await get([ConditionsRow].self, "v_activity_conditions", [
                    ("select", "activity_id,temp_c,dew_c,max_temp_c,wind_mps,sun_wm2,rain_mm,aqi,heat_days,slower,late_slower,source"), ("activity_id", "eq.\(id)"),
                ]).first?.row
            } catch let error where Self.isMissing(error) {
                return nil // a server from before it knew any
            }
        }
    }

    public func runOutlook() async -> Cached<[RunOutlook]>? {
        await cached("run outlook", "mac:run-outlook") {
            do {
                return try await get([OutlookRow]?.self, "rpc/run_outlook", [])?.compactMap(\.row) ?? []
            } catch let error where Self.isMissing(error) {
                return []
            }
        }
    }

    /// What the heat cost each of these runs; one that is not in it is not known. From a server without the view, none.
    func heatCosts(_ runs: [String]) async throws -> [String: RunHeatCost] {
        guard !runs.isEmpty else { return [:] }
        do {
            let rows = try await getByIds(runs) { ids in
                try await self.get([HeatRow].self, "v_activity_conditions", [("select", "activity_id,slower,late_slower,mean_height_m"), ("activity_id", ids)])
            }
            return Dictionary(rows.compactMap { r in r.slower.map { (r.activityId, RunHeatCost(slower: $0, lateSlower: r.lateSlower ?? 0, height: r.height)) } }, uniquingKeysWith: { a, _ in a })
        } catch let error where Self.isMissing(error) {
            return [:]
        }
    }
}

// MARK: The demo

extension FixtureReads: ConditionsReads {
    public func runConditions(id: String) async -> Cached<RunConditions?>? {
        wrap(id == Self.longDay.id ? RunConditions(activityId: id, tempC: 23.6, dewC: 18.4, maxTempC: 27.1, windMps: 1.8, sunWm2: 520, rainMm: 0, aqi: 44, heatDays: 1,
                                                   slower: 0.034, lateSlower: 0.012) : nil)
    }

    public func runOutlook() async -> Cached<[RunOutlook]>? {
        wrap([RunOutlook(on: "2026-12-08", kind: "heat", hour: 16, tempC: 29.2, slower: 0.043, aqi: 38, before: 8, after: 20)])
    }
}
