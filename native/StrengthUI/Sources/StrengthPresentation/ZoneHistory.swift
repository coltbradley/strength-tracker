// How the zones themselves changed (`zone_set_timeline`): each edge as a step
// over time, by heart rate, with what moved it. The edges are the server's for
// each day. By pace it is the pace really run at the top of zone 2
// (`Fitness.Held`, the Running page's own); a critical speed's shares are drawn
// only where there are no heart-rate zones.

import Foundation
import StrengthCore
import StrengthReads

public struct ZoneHistory: Equatable, Sendable {
    /// One edge between two zones, from one change to the next.
    public struct Step: Equatable, Sendable, Identifiable {
        public var id: String { "\(edge)-\(from)" }
        /// Where zone `edge` ends, 1 to 4.
        public var edge: Int
        public var from: Int
        public var to: Int
        /// bpm, or seconds to a kilometre or mile.
        public var value: Double
    }
    /// Heart rate or pace.
    public struct Chart: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case heart, pace }
        public var kind: Kind
        public var id: String { kind.rawValue }
        public var title: String
        public var steps: [Step]
        /// Days on which one of these edges moved.
        public var moved: [Int]
        /// "Zone 2 ends", for the newest of the edges that carry a name.
        public var names: [Step.ID: String]
        public var spoken: String
        public func label(_ v: Double) -> String { kind == .heart ? "\(Int(v.rounded()))" : DistanceUnit.current.pace(seconds: v) }
    }
    /// Newest first.
    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        /// "Mon 31 Aug 2026".
        public var day: String
        /// "Lactate threshold 163 to 168 bpm, from a 30-minute time trial."
        public var lines: [String]
    }

    public var charts: [Chart]
    public var axis: MonthAxis
    public var entries: [Entry]
    /// How far the top of zone 2 has moved since the first.
    public var sentence: String

    public static let title = "How your zones have changed"
    public static let note = "Zones also move when they are measured better. Whether you are fitter shows in your pace at one heart rate."

    /// nil while there is only the first: nothing has changed yet.
    public static func build(_ all: [ZoneChange], today: String) -> ZoneHistory? {
        let all = all.sorted { $0.from < $1.from }, days = all.compactMap { Dates.dayNumber($0.from) }
        guard all.count > 1, days.count == all.count, let end = Dates.dayNumber(today), let first = days.first else { return nil }
        let unit = DistanceUnit.current, axis = MonthAxis([first, end])
        func chart(_ kind: Chart.Kind, _ of: (ZoneChange) -> ZoneSetVerdict?) -> Chart? {
            let edges = all.map { c -> [Int: Double] in
                guard let v = of(c), v.outcome == "ok" else { return [:] }
                if kind == .heart { return HeartZone.tops(v) }
                return Dictionary((v.zones ?? []).compactMap { z in z.high.map { (z.zone, unit.seconds($0)) } }, uniquingKeysWith: { a, _ in a })
            }
            var steps: [Step] = [], moved: [Int] = []
            for i in all.indices {
                let to = i + 1 < days.count ? days[i + 1] : end + 1
                for (edge, v) in edges[i].sorted(by: { $0.key < $1.key }) {
                    // The same edge carried on is one line.
                    if let j = steps.lastIndex(where: { $0.edge == edge }), steps[j].to == days[i], abs(steps[j].value - v) < 0.05 {
                        steps[j].to = to
                    } else {
                        steps.append(Step(edge: edge, from: days[i], to: to, value: v))
                    }
                }
                if i > 0, edges[i] != edges[i - 1] { moved.append(days[i]) }
            }
            guard !steps.isEmpty else { return nil }
            var names: [Step.ID: String] = [:]
            for (edge, name) in [(2, "Zone 2 ends"), (4, "Threshold")] { if let s = steps.last(where: { $0.edge == edge && $0.to > end }) { names[s.id] = name } }
            func said(_ v: Double) -> String { kind == .heart ? "\(Int(v.rounded())) bpm" : unit.pace(seconds: v) }
            let two = steps.filter { $0.edge == 2 }.map { "\(said($0.value)) from \(Dates.shortDay(Dates.day(fromNumber: $0.from)))" }
            return Chart(kind: kind, title: kind == .heart ? "Heart rate" : "Pace", steps: steps, moved: moved, names: names,
                         spoken: "Zone edges by \(kind == .heart ? "heart rate" : "pace") over time. Zone 2 ends at \(two.joined(separator: ", then "))")
        }
        let charts = [chart(.heart) { $0.hr } ?? chart(.pace) { $0.speed }].compactMap { $0 }
        guard !charts.isEmpty else { return nil }

        var entries: [Entry] = []
        for (i, c) in all.enumerated() {
            let before = i > 0 ? all[i - 1].anchors : []
            var lines = c.changed.compactMap { id in c.anchors.first { $0.id == id } }.map { a -> String in
                let was = before.first { $0.anchor == a.anchor }, name = RunningZonesModel.name(a.anchor), v = RunningZonesModel.value(a.anchor, a.value)
                // "163 to 168 bpm", and the same number measured again is said once.
                let moved = was.map { RunningZonesModel.value($0.anchor, $0.value) }.flatMap { $0 == v ? nil : $0 }
                let short = moved.map { m in m.split(separator: " ").last == v.split(separator: " ").last ? String(m.split(separator: " ")[0]) : m }
                return "\(name) \(short.map { "\($0) to \(v)" } ?? v), \(why(a.method, a.proposedBy))."
            }
            if lines.isEmpty { lines = ["A threshold was taken back."] }
            entries.append(Entry(id: c.from, day: Dates.longDay(c.from), lines: lines))
        }
        return ZoneHistory(charts: charts, axis: axis, entries: entries.reversed(), sentence: sentence(charts, all))
    }

    static func why(_ method: String, _ by: String?) -> String {
        switch (method, by) {
        case ("by_hand", "coach"): "suggested by your coach"
        case ("by_hand", _): "set by you"
        case ("watch_estimate", _): "from your watch"
        case ("max_hr", _): "from your highest heart rate"
        case ("training_bests", "engine"), ("cp_bests", "engine"): "worked out from your runs"
        default: RunIntensityModel.methods[method] ?? "in a way this version does not know"
        }
    }

    private static func sentence(_ charts: [Chart], _ all: [ZoneChange]) -> String {
        let parts = charts.compactMap { c -> String? in
            let two = c.steps.filter { $0.edge == 2 }
            guard let a = two.first, let b = two.last, c.label(a.value) != c.label(b.value) else { return nil }
            return c.kind == .heart ? "from \(c.label(a.value)) to \(c.label(b.value)) bpm" : "from \(c.label(a.value)) to \(c.label(b.value))"
        }
        return parts.isEmpty ? "The top of your zone 2 is where it was." : "The top of your zone 2 went \(parts.joined(separator: ", and ")) since \(Dates.longDay(all[0].from))."
    }
}
