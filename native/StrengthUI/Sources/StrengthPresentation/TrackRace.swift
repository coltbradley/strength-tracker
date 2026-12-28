// The reps of one set run against each other: all leave one line at the same
// moment, and the clock says where each was. The best of the last time can run
// along. Worked out from each rep's own pace, not from GPS.

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import StrengthCore

public struct TrackRace: Hashable, Sendable {
    public struct Runner: Hashable, Sendable, Identifiable {
        /// The rep's id; the older session's runner has -1.
        public var id: Int
        /// "1", or the older session's day.
        public var name: String
        public var seconds: Double
        /// Seconds taken to each of the even slices of the distance; the first is 0.
        var clock: [Double]
        public var isBefore: Bool { id < 0 }
    }

    public var metres: Double
    /// In the order they were run; the older one last.
    public var runners: [Runner]

    static let lap = 400.0
    static let most = 16

    public static func build(_ g: RepSession.Group, before: (day: String, session: RepSession)? = nil) -> TrackRace? {
        guard g.reps.first?.isTimed == false, let length = g.reps.first?.nominal, length <= 5_000, (2...most).contains(g.reps.count),
              g.reps.allSatisfy({ $0.nominal == length }) else { return nil }
        var all = g.reps.enumerated().map { runner($1, id: $1.id, name: "\($0 + 1)") }
        if let before, let best = before.session.groups.first(where: { $0.label == g.label })?.reps.min(by: { $0.shownSeconds < $1.shownSeconds }) {
            all.append(runner(best, id: -1, name: before.day))
        }
        return TrackRace(metres: Double(length), runners: all)
    }

    private static func runner(_ r: RepSession.Rep, id: Int, name: String) -> Runner {
        let known = r.speeds.compactMap { $0 }.filter { $0 > 0.5 }
        let usual = known.isEmpty ? r.speed : known.reduce(0, +) / Double(known.count)
        var clock = [0.0]
        for v in r.speeds.isEmpty ? [usual] : r.speeds { clock.append(clock[clock.count - 1] + 1 / max(0.5, v ?? usual)) }
        let whole = clock[clock.count - 1]
        return Runner(id: id, name: name, seconds: r.shownSeconds, clock: clock.map { $0 / whole * r.shownSeconds })
    }

    /// The first of today's to finish.
    public var best: Runner { runners.filter { !$0.isBefore }.min { $0.seconds < $1.seconds }! }
    /// When the last has finished.
    public var length: Double { runners.map(\.seconds).max() ?? 1 }

    /// Metres done `t` seconds in.
    public func done(_ r: Runner, at t: Double) -> Double {
        guard t < r.seconds else { return metres }
        guard t > 0, let i = r.clock.firstIndex(where: { $0 > t }) else { return 0 }
        let slice = metres / Double(r.clock.count - 1)
        return slice * (Double(i - 1) + (t - r.clock[i - 1]) / (r.clock[i] - r.clock[i - 1]))
    }

    /// Metres past the finish line at `done`: every rep ends at that line, so a
    /// 200 starts on the far side.
    public func place(_ done: Double) -> Double {
        let laps = (metres / Self.lap).rounded(.up)
        return laps * Self.lap - metres + done
    }

    /// What the clock shows, in words. `of` is the one being looked at.
    public func words(at t: Double, of: Int? = nil) -> String {
        let best = best
        func gap(_ r: Runner) -> Int { Int((done(best, at: min(t, best.seconds)) - done(r, at: min(t, best.seconds))).rounded()) }
        func name(_ r: Runner) -> String { r.isBefore ? "Your best on \(r.name)" : "Rep \(r.name)" }
        let others = runners.filter { $0.id != best.id }
        let looked = others.first { $0.id == of } ?? others.max { gap($0) < gap($1) }
        guard let r = looked else { return "" }
        let start = t >= best.seconds ? "Rep \(best.name) is home in \(RepSession.clock(best.seconds))." : "Rep \(best.name) was the fastest."
        let g = gap(r)
        if t <= 0 { return "All of them from one start. Drag, or press play." }
        return "\(start) \(name(r)) is \(g == 0 ? "level with it" : g > 0 ? "\(DistanceUnit.track(Double(g))) back" : "\(DistanceUnit.track(Double(-g))) ahead")."
    }

    /// Where one lost most of its time to the best, when one part stands out:
    /// "Most of the 5 s went in the last 100 m."
    public func lost(_ id: Int) -> String? {
        let best = best
        guard let r = runners.first(where: { $0.id == id }), r.seconds - best.seconds >= 2 else { return nil }
        func at(_ r: Runner, _ share: Double) -> Double {
            let x = share * Double(r.clock.count - 1), i = min(r.clock.count - 2, Int(x))
            return r.clock[i] + (r.clock[i + 1] - r.clock[i]) * (x - Double(i))
        }
        let parts = (0..<4).map { k in
            let a = Double(k) / 4, b = Double(k + 1) / 4
            return (at(r, b) - at(r, a)) - (at(best, b) - at(best, a))
        }
        let whole = r.seconds - best.seconds
        guard let k = parts.indices.max(by: { parts[$0] < parts[$1] }), parts[k] >= whole * 0.5 else { return nil }
        let quarter = DistanceUnit.track((metres / 4).rounded(.down))
        let place = ["first \(quarter)", "second \(quarter)", "third \(quarter)", "last \(quarter)"][k]
        return "Most of the \(Int(whole.rounded())) s went in the \(place)."
    }
}

/// The shape of a 400 m track in a box, run anticlockwise, with the finish at
/// the right end of the straight at the bottom.
public struct TrackShape: Equatable, Sendable {
    // The real lap: two straights of 84.39 m and two half circles.
    static let straight = 84.39, bend = (TrackRace.lap - 2 * straight) / 2

    public var centre: CGPoint
    /// Half a straight.
    public var half: Double
    /// Of the inside of the inner lane.
    public var radius: Double

    /// `width` is that of all lanes together.
    public init(_ size: CGSize, width: Double) {
        let r = Self.bend / .pi
        let scale = max(0, min((Double(size.width) - 2 * width) / (Self.straight + 2 * r), (Double(size.height) - 2 * width) / (2 * r)))
        (centre, half, radius) = (CGPoint(x: size.width / 2, y: size.height / 2), Self.straight * scale / 2, r * scale)
    }

    public func point(_ metres: Double, out: Double) -> CGPoint {
        let r = radius + out, cx = Double(centre.x), cy = Double(centre.y), bend = Self.bend, straight = Self.straight
        var m = metres.truncatingRemainder(dividingBy: TrackRace.lap)
        if m < 0 { m += TrackRace.lap }
        func arc(_ x: Double, _ from: Double, _ along: Double) -> CGPoint {
            let a = from - along / bend * .pi
            return CGPoint(x: x + r * cos(a), y: cy + r * sin(a))
        }
        if m < bend { return arc(cx + half, .pi / 2, m) }
        if m < bend + straight { return CGPoint(x: cx + half - (m - bend) / straight * 2 * half, y: cy - r) }
        if m < 2 * bend + straight { return arc(cx - half, -.pi / 2, m - bend - straight) }
        return CGPoint(x: cx - half + (m - 2 * bend - straight) / straight * 2 * half, y: cy + r)
    }
}
