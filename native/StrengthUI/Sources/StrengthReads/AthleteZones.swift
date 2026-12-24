// `zone_set_zones`: the athlete's zones, worked out by the server from the
// thresholds they confirmed. A proposal is never in here.
//
// scripts/check-selects.mjs checks every coding key in this file against the
// functions that write them.

import Foundation

public struct AthleteZones: Codable, Hashable, Sendable {
    /// native or developer; nil when the athlete has chosen none.
    public var powerSource: String?
    /// nil without an aerobic or a lactate threshold.
    public var hr: ZoneSetVerdict?
    /// nil without a critical speed.
    public var speed: ZoneSetVerdict?
    /// nil without a critical power from the chosen source.
    public var power: ZoneSetVerdict?
    public var noise: ZoneNoise?

    public init(powerSource: String?, hr: ZoneSetVerdict?, speed: ZoneSetVerdict?, power: ZoneSetVerdict?, noise: ZoneNoise?) {
        self.powerSource = powerSource
        self.hr = hr
        self.speed = speed
        self.power = power
        self.noise = noise
    }

    enum CodingKeys: String, CodingKey { case hr, speed, power, noise, powerSource = "power_source" }
}

public struct ZoneSetVerdict: Codable, Hashable, Sendable {
    /// ok, or block when the thresholds do not allow zones.
    public var outcome: String
    public var zones: [ZoneBand]?
    /// Heart rate only: the line between zones 2 and 3 is not a measured one.
    public var estimated: Bool?

    public init(outcome: String, zones: [ZoneBand]?, estimated: Bool? = nil) {
        self.outcome = outcome
        self.zones = zones
        self.estimated = estimated
    }

    enum CodingKeys: String, CodingKey { case outcome, zones, estimated }
}

/// bpm, m/s or W. `high` is where the next zone starts; nil when none does.
public struct ZoneBand: Codable, Hashable, Sendable {
    public var zone: Int
    public var low: Double
    public var high: Double?

    public init(zone: Int, low: Double, high: Double?) {
        self.zone = zone
        self.low = low
        self.high = high
    }

    enum CodingKeys: String, CodingKey { case zone, low, high }
}

/// How far a threshold moves without having changed.
public struct ZoneNoise: Codable, Hashable, Sendable {
    public var hrBpm: Double?
    public var csPct: Double?

    public init(hrBpm: Double?, csPct: Double?) {
        self.hrBpm = hrBpm
        self.csPct = csPct
    }

    enum CodingKeys: String, CodingKey { case hrBpm = "hr_bpm", csPct = "cs_pct" }
}
