// The running zones screen (ST-101; training-picture spec 4.3): the confirmed
// thresholds, the zones they give, how each was measured, when it goes stale,
// and the proposed updates waiting. Every value, zone edge and stale flag is
// the server's. A proposal is only ever in `proposals`, and no zone is drawn
// from one. Answering a proposal is the one thing written here, and it is the athlete's.

import Foundation
import StrengthCore
import StrengthReads

/// Zones are kept half open: `high` is the first beat of the next one. What is
/// said, charted or proposed is the beat a runner keeps to: the last one still
/// in the zone. Zone 4 ends at the threshold, which keeps its own number.
public enum HeartZone {
    public static func top(_ zone: Int, _ high: Double) -> Double { zone == 4 ? high.rounded() : high.rounded() - 1 }
    static func tops(_ v: ZoneSetVerdict?) -> [Int: Double] {
        guard let v, v.outcome == "ok" else { return [:] }
        return Dictionary((v.zones ?? []).compactMap { z in z.high.map { (z.zone, top(z.zone, $0)) } }, uniquingKeysWith: { a, _ in a })
    }
}

public struct ThresholdCard: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// "your lactate threshold", "the top of your zone 2".
    var said: String
    /// "168 bpm", "Not set".
    public var value: String
    public var isSet: Bool
    public var isStale: Bool
    /// How it was measured and who confirmed it.
    public var lines: [String]
    /// Why it is stale, or what would make it so.
    public var staleness: String?
}

public struct ZoneTable: Identifiable, Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: Int
        public var label: String
        public var range: String
    }
    public var id: String { title }
    public var title: String
    public var rows: [Row]
    /// What the zones rest on. With no rows, why there are none.
    public var lines: [String]
}

public struct ZoneProposalCard: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var proposed: String
    /// The confirmed value it would replace.
    public var current: String
    public var lines: [String]
}

public struct RunningZonesModel: Equatable, Sendable {
    public var proposals: [ZoneProposalCard]
    public var thresholds: [ThresholdCard]
    public var tables: [ZoneTable]

    /// One zone by everything the athlete has a threshold for.
    public struct Zone: Identifiable, Equatable, Sendable {
        public var id: Int
        /// "143 to 150 bpm", "about 6:01 /km lately": heart rate first.
        public var ranges: [String]

        public init(id: Int, ranges: [String]) {
            self.id = id
            self.ranges = ranges
        }
    }
    /// The pace run lately at the top of each zone (`FitnessLoad.inZones`).
    var lately: [Fitness.ZonePace] = []
    private var byHeart: Bool { tables.contains { $0.id == Self.heartTitle && !$0.rows.isEmpty } }
    /// With heart-rate zones, a pace beside one is what was really run there, or nothing. Shares of a critical speed or power are zones only without them.
    public var zones: [Zone] {
        (1...5).compactMap { n in
            var ranges = tables.compactMap { t in byHeart && t.id != Self.heartTitle ? nil : t.rows.first { $0.id == n }?.range }
            if byHeart, let p = lately.first(where: { $0.zone == n }), !ranges.isEmpty { ranges.insert("about \(p.pace) lately", at: 1) }
            return ranges.isEmpty ? nil : Zone(id: n, ranges: ranges)
        }
    }
    public var latelyNote: String? {
        guard byHeart, let p = lately.first else { return nil }
        return "The pace is what your \(p.isTrail ? "trail runs" : "runs") lately show at the top of the zone, on level ground."
    }
    /// What the critical speed and the critical power give, beside heart-rate zones: threshold and harder.
    public var hard: [ZoneTable] {
        guard byHeart else { return [] }
        return [(Self.paceTitle, "Paces for hard running", "Faster than threshold"), (Self.powerTitle, "Power for hard running", "Harder than threshold")].compactMap { id, title, over in
            guard let t = tables.first(where: { $0.id == id }) else { return nil }
            let rows = t.rows.filter { $0.id >= 4 }.map { ZoneTable.Row(id: $0.id, label: $0.id == 4 ? "Threshold" : over, range: $0.range) }
            return rows.isEmpty ? nil : ZoneTable(title: title, rows: rows, lines: t.lines)
        }
    }
    static let heartTitle = "Heart rate zones", paceTitle = "Pace zones", powerTitle = "Power zones"
    /// What they rest on, each thing said once.
    public var basis: [String] {
        var seen = Set<String>()
        return tables.filter { !$0.rows.isEmpty && !(byHeart && $0.id != Self.heartTitle) || $0.id == Self.heartTitle && !zones.isEmpty }.flatMap(\.lines).filter { seen.insert($0).inserted }
    }
    /// The one thing about them to see at once: which threshold is out of date.
    public var stale: String? {
        let old = thresholds.filter(\.isStale).map(\.said)
        return old.isEmpty || zones.isEmpty ? nil : "\(Self.sentence(old)) \(old.count == 1 ? "is" : "are") out of date, so these may be too. Worth a retest."
    }
    public static let none = "No zones yet. Set them from your highest heart rate or your own numbers, or confirm a threshold your runs suggest."

    /// One line for the Running page when the newest proposal is waiting; the numbers are on the zones page.
    static func suggestion(_ d: RunningZones) -> String? {
        guard let p = d.proposals.first else { return nil }
        let by = p.proposedBy == "coach" ? "Your coach suggests" : p.method == "watch_estimate" ? "Your watch suggests" : "Your recent runs suggest", v = value(p.anchor, p.value), now = p.currentValue.map { ", not \(value(p.anchor, $0))" } ?? ""
        return switch p.anchor {
        case "aet_hr": "\(by) that your zone 2 ends at \(v)\(now)."
        case "lthr": "\(by) a threshold heart rate of \(v)\(now)."
        case "critical_speed": "\(by) a threshold pace of \(v)\(now)."
        case "critical_power": "\(by) a threshold of \(v)\(now)."
        default: nil
        }
    }

    public static let proposalLabel = "Proposal, not in use"
    public static let proposalNote = "Your zones stay as they are until you confirm one. If you say not now, about the same value is not proposed again for 8 weeks."

    static let order = ["critical_speed", "aet_hr", "lthr", "critical_power"]

    public static func build(_ d: RunningZones, timeZone: TimeZone, lately: [Fitness.ZonePace] = []) -> RunningZonesModel {
        func rank(_ anchor: String) -> Int { order.firstIndex(of: anchor) ?? order.count }
        let live = d.anchors.sorted { (rank($0.anchor), $0.inUse ? 0 : 1, $0.id) < (rank($1.anchor), $1.inUse ? 0 : 1, $1.id) }
        let missing = order.filter { kind in !live.contains { $0.anchor == kind } }
        let cards = (live.map { (rank($0.anchor), card($0, timeZone)) } + missing.map { (rank($0), unset($0, d)) })
            .enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
        return RunningZonesModel(
            // The watch's threshold is answered beside ours, once.
            proposals: d.proposals.filter { $0.id != d.opinions?.watch?.id }.map { proposal($0, timeZone) }, thresholds: cards,
            tables: [heartRate(d), pace(d), power(d)],
            // Of the edges as they are: one moved a moment ago has no pace yet.
            lately: lately.filter { p in HeartZone.tops(d.zones.hr)[p.zone] == p.bpm }
        )
    }

    // MARK: Thresholds

    static func name(_ anchor: String) -> String { RunIntensityModel.anchorNames[anchor] ?? "A threshold this version does not know" }

    static func said(_ anchor: String) -> String { anchor == "aet_hr" ? "the top of your zone 2" : "your \(name(anchor).lowercased())" }

    static func sentence(_ some: [String]) -> String { some.joined(separator: " and ").capitalizedFirst }

    static func value(_ anchor: String, _ v: Double?) -> String {
        guard let v else { return "unknown" }
        return switch anchor {
        case "critical_speed": EnduranceText.pace(v) ?? "unknown"
        case "critical_power": "\(EnduranceText.whole(v)) W"
        case "aet_hr": "\(EnduranceText.whole(HeartZone.top(2, v))) bpm"
        case "lthr": "\(EnduranceText.whole(v)) bpm"
        default: "unknown"
        }
    }

    /// "Measured from a race, Sun 1 Nov 2026", "Set by hand, ...": the one place that says how a threshold
    /// was come by. An age, a share or a number typed in is never a measurement. nil: an older saved copy.
    static func how(_ method: String?, _ day: String?) -> String {
        let words: String? = switch method {
        case nil: nil
        case "maf": "Estimated from your age (180 minus age)"
        case "by_hand": "Set by hand"
        case "max_hr": "Estimated from your highest heart rate"
        case "watch_estimate": "Estimated by your Garmin watch"
        case let m?: RunIntensityModel.methods[m].map { "Measured \($0)" } ?? "Found in a way this version does not know"
        }
        guard let day else { return words ?? "Not dated" }
        return words.map { "\($0), \(method == "watch_estimate" ? "read " : "")\(day)" } ?? "From \(day)"
    }

    static func how(_ method: String, _ confidence: String, _ day: String) -> String { "\(how(method, Dates.longDay(day))). \(RunIntensityModel.sureness(method, confidence))." }

    static func reserve(_ dPrimeM: Double?, _ wPrimeJ: Double?) -> String? {
        dPrimeM.map { "Reserve above it (D′): \(EnduranceText.height($0))." } ?? wPrimeJ.map { "Reserve above it (W′): \(EnduranceText.whole($0)) J." }
    }

    static func source(_ anchor: String, _ power: String?) -> String? {
        guard anchor == "critical_power" else { return nil }
        return "Power from \(ActivityDetailModel.powerSource(power) ?? "a source this version does not know")."
    }

    static func card(_ a: ZoneAnchor, _ tz: TimeZone) -> ThresholdCard {
        let confirmed = Dates.instant(a.confirmedAt).map { " \(Dates.longDay(Dates.localDate($0, tz)))" } ?? ""
        let origin = switch a.proposedBy {
        case "coach": "Proposed by the coach, confirmed by you\(confirmed)."
        case "engine" where a.method == "watch_estimate": "Taken from your watch, confirmed by you\(confirmed)."
        case "engine": "Worked out from your runs, confirmed by you\(confirmed)."
        default: "Entered by you\(confirmed)."
        }
        return ThresholdCard(
            id: a.id, name: name(a.anchor), said: said(a.anchor), value: value(a.anchor, a.value), isSet: true, isStale: a.stale,
            lines: [
                a.inUse ? nil : "Kept but not used: it is not from the power source you chose.",
                how(a.method, a.confidence, a.measuredOn), source(a.anchor, a.powerSource), reserve(a.dPrimeM, a.wPrimeJ), origin,
                a.note.map { "Note: \($0)" },
            ].compactMap { $0 },
            staleness: staleness(a)
        )
    }

    /// The server's rule in words (`v_zone_sets`): over 12 weeks old, or 14
    /// days or more without a run. scripts/check-selects.mjs fails if the view
    /// stops using those numbers.
    static func staleness(_ a: ZoneAnchor) -> String {
        let gap = a.longestGapDays
        if a.stale {
            return switch a.staleReason {
            case "older_than_12_weeks": "Stale: it is \(TrendsText.count(a.ageDays, "day")) old, and goes stale after 12 weeks. Worth a retest."
            case "running_gap_since": "Stale: \(gap.map { "\($0) days" } ?? "14 days or more") without a run since then. Worth a retest."
            default: "Stale. Worth a retest."
            }
        }
        return "\(TrendsText.count(a.ageDays, "day")) old. It goes stale after 12 weeks, or after 14 days without a run."
            + (gap.map { " Longest break since: \(TrendsText.count($0, "day"))." } ?? "")
    }

    static func unset(_ anchor: String, _ d: RunningZones) -> ThresholdCard {
        let line = anchor == "critical_power" && d.zones.powerSource == nil
            ? noPower
            : "No value is confirmed."
        let waiting = d.proposals.contains { $0.anchor == anchor } ? "A proposed value is waiting. It is not used." : nil
        return ThresholdCard(id: anchor, name: name(anchor), said: said(anchor), value: "Not set", isSet: false, isStale: false,
                             lines: [line, waiting].compactMap { $0 }, staleness: nil)
    }

    // MARK: Zones

    static func table(_ title: String, _ v: ZoneSetVerdict?, none: String, range: (ZoneBand) -> String, lines: [String?]) -> ZoneTable {
        guard let v else { return ZoneTable(title: title, rows: [], lines: [none]) }
        guard v.outcome == "ok", let zones = v.zones, !zones.isEmpty else {
            return ZoneTable(title: title, rows: [], lines: ["Zones could not be set from your thresholds."])
        }
        return ZoneTable(title: title, rows: zones.map { ZoneTable.Row(id: $0.zone, label: "Zone \($0.zone)", range: range($0)) },
                         lines: lines.compactMap { $0 })
    }

    /// A stale threshold still sets the zones; the zones say so.
    static func warning(_ used: [ZoneAnchor]) -> String? {
        let stale = used.filter(\.stale).map { said($0.anchor) }
        if stale.isEmpty { return nil }
        return "\(sentence(stale)) \(stale.count == 1 ? "is" : "are") stale, so these zones may be out of date."
    }

    static func waiting(_ d: RunningZones, _ anchors: [String]) -> String {
        d.proposals.contains { anchors.contains($0.anchor) } ? " A proposed value is waiting, and sets no zones." : ""
    }

    static func heartRate(_ d: RunningZones) -> ZoneTable {
        let title = heartTitle
        let aet = d.anchors.first { $0.anchor == "aet_hr" }, lthr = d.anchors.first { $0.anchor == "lthr" }
        if let v = d.zones.hr, v.outcome != "ok", let low = aet?.value, let high = lthr?.value {
            return ZoneTable(title: title, rows: [], lines: [ZoneTimeModel.tooClose(Int(low.rounded()), Int(high.rounded()))])
        }
        let basis = [aet, lthr].compactMap { $0 }.map { "\(said($0.anchor)), \(value($0.anchor, $0.value))" }
        return table(
            title, d.zones.hr,
            none: "None until the top of zone 2 or a threshold heart rate is confirmed.\(waiting(d, ["aet_hr", "lthr"]))",
            range: { ZoneTimeModel.range(HRZone(zone: $0.zone, low: $0.low, high: $0.high, seconds: 0)) },
            lines: [
                basis.isEmpty ? nil : "From \(basis.joined(separator: ", and ")).",
                aet?.method == "maf" ? "The top of your zone 2 is estimated from your age, not measured." : nil,
                d.zones.hr?.estimated == true ? ZoneTimeModel.estimatedLine : nil,
                lthr == nil ? ZoneTimeModel.noUpperZones : nil,
                warning([aet, lthr].compactMap { $0 }),
                d.zones.noise?.hrBpm.map { "The edges are soft: \(TrainingDays.trimmed($0)) bpm either way is ordinary variation." },
            ]
        )
    }

    static func pace(_ d: RunningZones) -> ZoneTable {
        let cs = d.anchors.first { $0.anchor == "critical_speed" }
        return table(
            paceTitle, d.zones.speed, none: "None until a threshold pace is confirmed.\(waiting(d, ["critical_speed"]))", range: paceRange,
            lines: [cs.map { "From your threshold pace, \(value($0.anchor, $0.value)). For flat ground: hills are not adjusted for." },
                    warning([cs].compactMap { $0 }), soft(d)]
        )
    }

    /// Slower to faster, as the zones go. `low` is the slower edge.
    static func paceRange(_ z: ZoneBand) -> String {
        let slow = EnduranceText.pace(z.low), fast = z.high.flatMap(EnduranceText.pace)
        return switch (slow, fast) {
        case (nil, let fast?): "slower than \(fast)"
        case (let slow?, nil): "\(slow) and faster"
        case (_?, let fast?): "\(DistanceUnit.current.paceNumber(z.low) ?? "") to \(fast)"
        case (nil, nil): "unknown"
        }
    }

    /// Confirming one chooses its source, so nobody has to know what that is.
    static let noPower = "It takes two runs with a hard quarter of an hour in them, with power from one watch. Then one is proposed, and you confirm it or not."
    static let powerUse = "For climbs and wind, where pace says little. Not for downhill, walking or a treadmill."

    static func power(_ d: RunningZones) -> ZoneTable {
        let all = d.anchors.filter { $0.anchor == "critical_power" }, cp = all.first(where: \.inUse)
        let none = d.zones.powerSource == nil ? "None. \(noPower)"
            : "None until a critical power from \(ActivityDetailModel.powerSource(d.zones.powerSource) ?? "your power source") is confirmed."
        return table(
            powerTitle, d.zones.power, none: none + (all.isEmpty ? waiting(d, ["critical_power"]) : ""),
            range: { z in
                guard let high = z.high else { return "\(EnduranceText.whole(z.low)) W and up" }
                return z.low <= 0 ? "under \(EnduranceText.whole(high)) W" : "\(EnduranceText.whole(z.low)) to \(EnduranceText.whole(high - 1)) W"
            },
            lines: [cp.map { "From your critical power, \(value($0.anchor, $0.value)). \(source($0.anchor, $0.powerSource) ?? "")" },
                    powerUse, warning([cp].compactMap { $0 }), soft(d, 2)]
        )
    }

    /// A watch's watts vary about twice as much as a speed does (`v_anchor_candidates`).
    static func soft(_ d: RunningZones, _ times: Double = 1) -> String? {
        d.zones.noise?.csPct.map { "The edges are soft: \(TrainingDays.trimmed($0 * times))% either way is ordinary variation." }
    }

    // MARK: Proposals

    static func proposal(_ p: ZoneProposal, _ tz: TimeZone) -> ZoneProposalCard {
        let day = Dates.instant(p.proposedAt).map { " \(Dates.longDay(Dates.localDate($0, tz)))" } ?? ""
        let current = p.currentValue.map { v in
            "Now: \(value(p.anchor, v))" + (p.currentMeasuredOn.map { ", from \(Dates.longDay($0))" } ?? "")
        } ?? "Now: not set"
        return ZoneProposalCard(
            id: p.id, name: name(p.anchor), proposed: "Proposed: \(value(p.anchor, p.value))", current: current,
            lines: [
                how(p.method, p.confidence, p.measuredOn), source(p.anchor, p.powerSource), reserve(p.dPrimeM, p.wPrimeJ),
                p.proposedBy == "coach" ? "Proposed by the coach\(day)." : p.method == "watch_estimate" ? "Taken from your watch\(day)." : "Worked out from your runs\(day).",
                p.note.map { "Note: \($0)" },
            ].compactMap { $0 }
        )
    }
}
