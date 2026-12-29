// Changing the zones: two numbers most people know, the top of zone 2 and
// threshold, and the two edges between, which follow until they are moved
// themselves. Or all four from the highest heart rate. What is seen is what is
// sent; the server makes new thresholds from it, from the day chosen.

import Foundation
import StrengthCore
import StrengthReads

public struct ZoneDraft: Equatable, Sendable {
    /// The first beat past zones 1 to 4, as they are stored; `end` is what is shown.
    public private(set) var edges: [Int]
    /// The highest heart rate the edges were filled in from; nil once one is moved by hand.
    public private(set) var highest: Int?
    /// Seconds to a kilometre or mile at critical speed; nil when none is set.
    public var pace: Int?
    /// The first day they count for.
    public var from: String
    public let today: String

    /// The edges the sheet opened with, one by one.
    private let start: [Int]
    private let wasPace: Int?
    /// The thresholds the athlete has.
    private let has: Set<String>
    /// Those given a number here.
    private var touched: Set<String> = []
    /// Edges 1 and 3 moved by themselves.
    private var held: Set<Int> = []
    private var shares: (Double, Double)
    /// Made once, so a second try sends the same change.
    private let ids: [String: String]

    public static func == (a: ZoneDraft, b: ZoneDraft) -> Bool { a.edges == b.edges && a.touched == b.touched && a.highest == b.highest && a.pace == b.pace && a.from == b.from }

    public static let beats = 60...230
    /// Shares of the highest heart rate, in hundredths (`zone_set_resolve`).
    static let shares = [72, 82, 87, 92]

    public init(_ z: RunningZones, today: String, id: () -> String = { UUID().uuidString.lowercased() }) {
        let bands = z.zones.hr.flatMap { $0.outcome == "ok" ? $0.zones : nil } ?? []
        let high = Dictionary(bands.compactMap { b in b.high.map { (b.zone, Int($0.rounded())) } }, uniquingKeysWith: { a, _ in a })
        func value(_ anchor: String) -> Int? { z.anchors.first { $0.anchor == anchor && $0.inUse }?.value.map { Int($0.rounded()) } }
        func share(_ of: Int, _ n: Double) -> Int { Int((Double(of) * n / 100).rounded()) }
        // What the athlete has is the server's; the rest is filled in beside it, and is an estimate until it is moved.
        let easy = value("aet_hr"), hard = value("lthr"), top = hard ?? easy.map { $0 + 19 } ?? 170
        let four = hard.map { high[3] ?? share($0, 95) } ?? easy.map { $0 + 10 } ?? share(top, 95)
        let three = easy ?? high[2] ?? min(share(top, 90), four - 1)
        edges = [high[1] ?? easy.map { share($0, 90) } ?? share(top, 85), three, four, top]
        start = edges
        has = Set(z.anchors.filter(\.inUse).map(\.anchor))
        wasPace = z.anchors.first { $0.anchor == "critical_speed" && $0.inUse }?.value.map { Int(DistanceUnit.current.seconds($0).rounded()) }
        pace = wasPace
        from = today
        self.today = today
        shares = (Double(edges[0]) / Double(edges[1]), Double(edges[2]) / Double(edges[3]))
        ids = Dictionary(uniqueKeysWithValues: ["aet_hr", "lthr", "critical_speed"].map { ($0, id()) })
    }

    /// The last beat still in zone 1, 2 or 3; for 4 the threshold.
    public func end(_ zone: Int) -> Int { Int(HeartZone.top(zone, Double(edges[zone - 1]))) }

    private static func anchor(_ zone: Int) -> String { zone <= 2 ? "aet_hr" : "lthr" }
    private func isKnown(_ anchor: String) -> Bool { has.contains(anchor) || touched.contains(anchor) }
    /// Only filled in, never written: the athlete has no such threshold and has not moved it.
    public func isEstimate(_ zone: Int) -> Bool { !isKnown(Self.anchor(zone)) }
    /// Edges 1 and 3 are moved once the threshold they belong to is there.
    public func canMove(_ zone: Int) -> Bool { zone == 2 || zone == 4 || !isEstimate(zone) }
    /// "150 bpm", "about 169 bpm, not set".
    public func label(_ zone: Int) -> String { isEstimate(zone) ? "about \(end(zone)) bpm, not set" : "\(end(zone)) bpm" }

    /// Moves the end of a zone, 1 to 4, to a stored edge. The two between follow the two that are measured.
    public mutating func move(_ zone: Int, to bpm: Int) {
        let i = zone - 1
        guard edges.indices.contains(i), Self.beats.contains(bpm), canMove(zone) else { return }
        highest = nil
        touched.insert(Self.anchor(zone))
        edges[i] = bpm
        switch i {
        case 1 where !held.contains(0): edges[0] = Int((Double(bpm) * shares.0).rounded())
        case 3 where !held.contains(2): edges[2] = Int((Double(bpm) * shares.1).rounded())
        case 0, 2: held.insert(i)
        default: break
        }
        // An estimate follows what is known, as the server's own does.
        if isEstimate(4) {
            (edges[2], edges[3]) = (edges[1] + 10, edges[1] + 19)
        } else if isEstimate(2) {
            edges[0] = Int((Double(edges[3]) * 0.85).rounded())
            edges[1] = min(Int((Double(edges[3]) * 0.9).rounded()), edges[2] - 1)
        }
    }

    public mutating func fill(highest bpm: Int) {
        guard (120...230).contains(bpm) else { return }
        edges = Self.shares.map { (bpm * $0 + 50) / 100 }
        held = []
        shares = (72.0 / 82, 87.0 / 92)
        highest = bpm
        touched = ["aet_hr", "lthr"]
    }

    /// A threshold that is there and ends where it did is not a change: a tested one stays the tested one.
    private func moves(_ anchor: String) -> Bool {
        let i = anchor == "aet_hr" ? 0 : 2
        return touched.contains(anchor) && (highest != nil || !has.contains(anchor) || edges[i] != start[i] || edges[i + 1] != start[i + 1])
    }
    public var movesHeart: Bool { moves("aet_hr") || moves("lthr") }
    public var movesPace: Bool { pace != wasPace }

    /// Why it cannot be saved; nil when it can.
    public var problem: String? {
        if !movesHeart && !movesPace { return "Nothing is changed yet." }
        guard movesHeart else { return nil }
        for i in 1..<4 where edges[i] <= edges[i - 1] && (i == 1 || !isEstimate(4)) {
            return "There is no zone \(i + 1) left: zone \(i) ends at \(end(i)) bpm, and \(i == 3 ? "your threshold heart rate is" : "zone \(i + 1) at") \(end(i + 1)) bpm."
        }
        return nil
    }

    /// Only what the athlete changed; an estimate is never sent.
    public var edits: [ZoneEdit] {
        var out: [ZoneEdit] = []
        func add(_ anchor: String, _ method: String, _ input: [String: Double]) { out.append(ZoneEdit(id: ids[anchor]!, anchor: anchor, method: method, input: input)) }
        for (anchor, end) in [("aet_hr", 1), ("lthr", 3)] where moves(anchor) {
            if let highest { add(anchor, "max_hr", ["max_bpm": Double(highest)]) } else { add(anchor, "by_hand", ["bpm": Double(edges[end]), "zone_floor": Double(edges[end - 1])]) }
        }
        if movesPace, let pace, pace > 0 { add("critical_speed", "by_hand", ["speed_mps": (DistanceUnit.current.metres / Double(pace) * 1_000).rounded() / 1_000]) }
        return out
    }

    /// "Zone 2", "134 to 150 bpm": the zones there will be. Without a threshold heart rate zone 3 has no end.
    public var rows: [ZoneTable.Row] {
        let last = !isEstimate(4) ? 5 : !isEstimate(2) ? 3 : 0
        return (1...5).prefix(last).map { z in
            ZoneTable.Row(id: z, label: "Zone \(z)", range: ZoneTimeModel.range(HRZone(zone: z, low: z == 1 ? 0 : Double(edges[z - 2]), high: z == last ? nil : Double(edges[z - 1]), seconds: 0)))
        }
    }

    /// What is only filled in.
    public var estimates: String? {
        switch (isEstimate(2), isEstimate(4)) {
        case (true, true): "None of these are set yet. Only what you move is saved."
        case (true, false): "Where zones 1 and 2 end is estimated from your threshold heart rate, until you set the end of zone 2."
        case (false, true): "You have no threshold heart rate, so there is no zone 4 or 5 until you set one."
        case (false, false): nil
        }
    }

    /// What it changes, said before it is saved.
    public var counts: String {
        if has.isEmpty { return "You had no zones, so all your runs count in these." }
        let since = from == today ? "Runs from today" : "Runs from \(Dates.longDay(from))"
        return "\(since) count in these zones. Earlier runs keep the zones they had, and “How hard the runs were” can show them all in the new ones. Nothing is deleted."
    }
    /// Only what was tested is lost sight of, so only that is said.
    public var warns: String? { movesHeart && highest != nil ? "Shares of your highest heart rate are a rough guide: people differ by 10 bpm and more. A test is better." : nil }
}
