// The athlete's own changes to their zones: an edit is a new set of thresholds
// from a day, never an overwrite (`set_zone_sets`), and a waiting proposal is
// taken or left by its owner alone. No tool and no coach can do either.

import Foundation

public protocol RunningZonesWrites: Sendable {
    /// All of `edits` or none, from `day` (YYYY-MM-DD, today at the latest).
    /// Sent twice it is still one change: the ids are the sender's own.
    func setZones(_ edits: [ZoneEdit], from day: String) async throws
    /// Takes a proposal, from today, or leaves it. The same answer again is done already.
    /// Refused in words when the zones would contradict each other; they stay as they are.
    func answerZoneProposal(id: String, takes: Bool) async throws
}

/// Why zones were not saved, in a sentence for the athlete.
public struct ZoneWriteError: Error, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// One threshold the athlete gives: a number of their own, or a share of their highest heart rate.
public struct ZoneEdit: Codable, Hashable, Sendable {
    public var id: String
    /// aet_hr, lthr or critical_speed.
    public var anchor: String
    /// by_hand or max_hr.
    public var method: String
    /// bpm and zone_floor, max_bpm, or speed_mps.
    public var input: [String: Double]

    public init(id: String, anchor: String, method: String, input: [String: Double]) {
        self.id = id
        self.anchor = anchor
        self.method = method
        self.input = input
    }
}

/// One entry of `zone_set_timeline`: the zones from one day on, and what was new.
public struct ZoneChange: Codable, Hashable, Sendable {
    public var from: String
    public var isFirst: Bool
    public var hr: ZoneSetVerdict?
    public var speed: ZoneSetVerdict?
    public var power: ZoneSetVerdict?
    /// The zone sets that were new that day, by id.
    public var changed: [String]
    /// Every threshold in force from then on.
    public var anchors: [ZoneChangeAnchor]

    public init(from: String, isFirst: Bool, hr: ZoneSetVerdict?, speed: ZoneSetVerdict?, power: ZoneSetVerdict? = nil, changed: [String], anchors: [ZoneChangeAnchor]) {
        self.from = from
        self.isFirst = isFirst
        self.hr = hr
        self.speed = speed
        self.power = power
        self.changed = changed
        self.anchors = anchors
    }

    enum CodingKeys: String, CodingKey { case from, hr, speed, power, changed, anchors, isFirst = "is_first" }
}

public struct ZoneChangeAnchor: Codable, Hashable, Sendable {
    public var id: String
    public var anchor: String
    public var method: String
    public var value: Double?
    public var proposedBy: String?

    public init(id: String, anchor: String, method: String, value: Double?, proposedBy: String?) {
        self.id = id
        self.anchor = anchor
        self.method = method
        self.value = value
        self.proposedBy = proposedBy
    }

    enum CodingKeys: String, CodingKey { case id = "zone_set_id", anchor, method, value, proposedBy = "proposed_by" }
}

// MARK: the demo

/// Zones changed while the demo ran.
final class FixtureZones: @unchecked Sendable {
    static let shared = FixtureZones()
    private let lock = NSLock()
    private var kept = FixtureReads.zones
    var now: RunningZones { lock.withLock { kept } }

    func set(_ edits: [ZoneEdit], from day: String) {
        lock.withLock {
            for e in edits {
                if e.method == "from_runs" {
                    guard let ours = kept.opinions?.ours else { continue }
                    put(ZoneChangeAnchor(id: e.id, anchor: e.anchor, method: ours.method, value: ours.value, proposedBy: "athlete"), floor: nil)
                    kept.opinions?.ours?.inUse = true
                    kept.opinions?.watch?.inUse = false
                    // Their own is the answer to the watch's.
                    kept.opinions?.watch?.waiting = false
                    continue
                }
                if e.anchor == "lthr" {
                    kept.opinions?.ours?.inUse = false
                    kept.opinions?.watch?.inUse = false
                }
                let max = e.input["max_bpm"], easy = e.anchor == "aet_hr"
                let share = { (n: Int) in max.map { ($0 * Double(n) / 100).rounded() } }
                let value = e.input["bpm"] ?? e.input["speed_mps"] ?? share(easy ? 82 : 92) ?? 0
                put(ZoneChangeAnchor(id: e.id, anchor: e.anchor, method: e.method, value: value, proposedBy: "athlete"),
                    floor: e.input["zone_floor"] ?? share(easy ? 72 : 87))
            }
            note(edits.map(\.id), day)
        }
    }

    func answer(_ id: String, takes: Bool) {
        lock.withLock {
            if let w = kept.opinions?.watch, w.id == id {
                kept.opinions?.watch?.waiting = false
                guard takes else { return }
                put(ZoneChangeAnchor(id: id, anchor: "lthr", method: "watch_estimate", value: w.value, proposedBy: "engine"), floor: nil)
                kept.opinions?.watch?.inUse = true
                kept.opinions?.ours?.inUse = false
                return note([id], "2026-12-08")
            }
            guard let p = kept.proposals.first(where: { $0.id == id }) else { return }
            kept.proposals.removeAll { $0.id == id }
            guard takes else { return }
            put(ZoneChangeAnchor(id: p.id, anchor: p.anchor, method: p.method, value: p.value, proposedBy: p.proposedBy), floor: nil)
            note([p.id], "2026-12-08")
        }
    }

    private func put(_ a: ZoneChangeAnchor, floor: Double?) {
        let byHand = kept.anchors.contains { $0.anchor == a.anchor && $0.method == "by_hand" }
        kept.anchors.removeAll { $0.anchor == a.anchor }
        kept.anchors.append(ZoneAnchor(id: a.id, anchor: a.anchor, method: a.method, confidence: "low", value: a.value, dPrimeM: nil, wPrimeJ: nil, powerSource: nil, inUse: true,
                                       measuredOn: "2026-12-08", ageDays: 0, longestGapDays: nil, stale: false, staleReason: nil, note: nil, proposedBy: a.proposedBy ?? "athlete",
                                       confirmedAt: "2026-12-08T12:00:00+00:00"))
        guard let v = a.value else { return }
        if a.anchor == "critical_speed" {
            kept.zones.speed = Self.bands([0, 0.8, 0.88, 0.95, 1.02].map { $0 * v })
            return
        }
        var e = kept.zones.hr?.zones?.map(\.low) ?? [0, 126, 140, 157, 165]
        // A start set by hand outlives a new number.
        let floor = floor ?? (byHand ? e[a.anchor == "aet_hr" ? 1 : 3] : nil)
        if a.anchor == "aet_hr" { (e[1], e[2]) = (floor ?? (v * 0.9).rounded(), v) } else { (e[3], e[4]) = (floor ?? (v * 0.95).rounded(), v) }
        kept.zones.hr = Self.bands(e, estimated: a.anchor == "aet_hr" ? false : kept.zones.hr?.estimated)
    }

    private func note(_ ids: [String], _ day: String) {
        let anchors = kept.anchors.map { ZoneChangeAnchor(id: $0.id, anchor: $0.anchor, method: $0.method, value: $0.value, proposedBy: $0.proposedBy) }
        kept.timeline = (kept.timeline ?? []).filter { $0.from < day } + [ZoneChange(from: day, isFirst: false, hr: kept.zones.hr, speed: kept.zones.speed, changed: ids, anchors: anchors)]
    }

    static func bands(_ low: [Double], estimated: Bool? = nil) -> ZoneSetVerdict {
        ZoneSetVerdict(outcome: "ok", zones: low.indices.map { ZoneBand(zone: $0 + 1, low: low[$0], high: $0 + 1 < low.count ? low[$0 + 1] : nil) }, estimated: estimated)
    }
}

extension FixtureReads: RunningZonesWrites {
    public func setZones(_ edits: [ZoneEdit], from day: String) async throws { FixtureZones.shared.set(edits, from: day) }
    public func answerZoneProposal(id: String, takes: Bool) async throws { FixtureZones.shared.answer(id, takes: takes) }

    static let zoneTimeline: [ZoneChange] = {
        func anchor(_ id: String, _ kind: String, _ method: String, _ v: Double, _ by: String) -> ZoneChangeAnchor { ZoneChangeAnchor(id: id, anchor: kind, method: method, value: v, proposedBy: by) }
        let guess = anchor("z-a", "lthr", "max_hr", 163, "athlete"), race = anchor("z-b", "critical_speed", "race", 3.65, "athlete")
        let trial = anchor("z-2", "lthr", "tt_30min", 168, "coach"), track = anchor("z-1", "critical_speed", "time_trials", 3.9, "athlete")
        func speed(_ v: Double) -> ZoneSetVerdict { FixtureZones.bands([0, 0.8, 0.88, 0.95, 1.02].map { $0 * v }) }
        let first = FixtureZones.bands([0, 139, 147, 155, 163], estimated: true), later = FixtureZones.bands([0, 143, 151, 160, 168], estimated: true)
        return [
            ZoneChange(from: "2026-04-12", isFirst: true, hr: first, speed: speed(3.65), changed: ["z-a", "z-b"], anchors: [guess, race]),
            ZoneChange(from: "2026-08-31", isFirst: false, hr: later, speed: speed(3.65), changed: ["z-2"], anchors: [trial, race]),
            ZoneChange(from: "2026-11-01", isFirst: false, hr: later, speed: speed(3.9), changed: ["z-1"], anchors: [trial, track]),
        ]
    }()
}
