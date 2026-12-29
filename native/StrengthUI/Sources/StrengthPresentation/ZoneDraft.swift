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

    /// As they are now; nil where zone edges cannot be told.
    private let was: [Int]?
    private let wasPace: Int?
    private let has: Set<String>
    /// Edges 1 and 3 moved by themselves.
    private var held: Set<Int> = []
    private var shares: (Double, Double)
    /// Made once, so a second try sends the same change.
    private let ids: [String: String]

    public static func == (a: ZoneDraft, b: ZoneDraft) -> Bool { a.edges == b.edges && a.highest == b.highest && a.pace == b.pace && a.from == b.from }

    public static let beats = 60...230
    /// Shares of the highest heart rate, in hundredths (`zone_set_resolve`).
    static let shares = [72, 82, 87, 92]

    public init(_ z: RunningZones, today: String, id: () -> String = { UUID().uuidString.lowercased() }) {
        let bands = z.zones.hr.flatMap { $0.outcome == "ok" ? $0.zones : nil } ?? [], highs = bands.sorted { $0.zone < $1.zone }.compactMap { $0.high.map { Int($0.rounded()) } }
        was = highs.count == 4 ? highs : nil
        // One threshold alone gives two edges; the other two are filled in beside them.
        let easy = highs.count == 2 ? highs[1] : 151
        edges = was ?? [highs.first ?? 134, easy, easy + 10, easy + 19]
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

    /// Moves the end of a zone, 1 to 4, to a stored edge. The two between follow the two that are measured.
    public mutating func move(_ zone: Int, to bpm: Int) {
        let i = zone - 1
        guard edges.indices.contains(i), Self.beats.contains(bpm) else { return }
        highest = nil
        edges[i] = bpm
        switch i {
        case 1 where !held.contains(0): edges[0] = Int((Double(bpm) * shares.0).rounded())
        case 3 where !held.contains(2): edges[2] = Int((Double(bpm) * shares.1).rounded())
        case 0, 2: held.insert(i)
        default: break
        }
    }

    public mutating func fill(highest bpm: Int) {
        guard (120...230).contains(bpm) else { return }
        edges = Self.shares.map { (bpm * $0 + 50) / 100 }
        held = []
        shares = (72.0 / 82, 87.0 / 92)
        highest = bpm
    }

    public var movesHeart: Bool { edges != was || highest != nil }
    public var movesPace: Bool { pace != wasPace }

    /// Why it cannot be saved; nil when it can.
    public var problem: String? {
        if !movesHeart && !movesPace { return "Nothing is changed yet." }
        for i in 1..<4 where edges[i] <= edges[i - 1] {
            return "There is no zone \(i + 1) left: zone \(i) ends at \(end(i)) bpm, and \(i == 3 ? "your threshold is" : "zone \(i + 1) at") \(end(i + 1)) bpm."
        }
        return nil
    }

    public var edits: [ZoneEdit] {
        var out: [ZoneEdit] = []
        func add(_ anchor: String, _ method: String, _ input: [String: Double]) { out.append(ZoneEdit(id: ids[anchor]!, anchor: anchor, method: method, input: input)) }
        if movesHeart {
            // A threshold that was tested and is not touched stays the tested one.
            for (anchor, end) in [("aet_hr", 1), ("lthr", 3)] where highest != nil || !has.contains(anchor) || was.map({ $0[end] != edges[end] || $0[end - 1] != edges[end - 1] }) ?? true {
                if let highest { add(anchor, "max_hr", ["max_bpm": Double(highest)]) } else { add(anchor, "by_hand", ["bpm": Double(edges[end]), "zone_floor": Double(edges[end - 1])]) }
            }
        }
        if movesPace, let pace, pace > 0 { add("critical_speed", "by_hand", ["speed_mps": (DistanceUnit.current.metres / Double(pace) * 1_000).rounded() / 1_000]) }
        return out
    }

    /// "Zone 2", "134 to 150 bpm".
    public var rows: [ZoneTable.Row] {
        (1...5).map { z in
            ZoneTable.Row(id: z, label: "Zone \(z)", range: ZoneTimeModel.range(HRZone(zone: z, low: z == 1 ? 0 : Double(edges[z - 2]), high: z == 5 ? nil : Double(edges[z - 1]), seconds: 0)))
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
