// Fresh and tired: the first third of a run's running against the last third, at
// the same speeds and on the same slopes. Said only when it is more than the
// watch and an even run would give by themselves; `RunFormTests` holds how often
// a run without a change is said to have one.

import Foundation
import StrengthReads

public struct RunFormLate: Equatable, Sendable {
    public struct Change: Equatable, Sendable, Identifiable {
        public enum State: Sendable, Equatable {
            /// More than chance and more than the watch's own error.
            case changed
            case same
            /// Fewer than `needed` seconds at a speed and slope that both parts have.
            case tooFew
            case notRecorded
            /// Heart rate that was not known to come from a strap.
            case noStrap
        }

        public var measure: FormMeasure
        public var state: State
        /// Over the seconds that match, in the watch's unit. nil without enough of them.
        public var early: Double?
        public var late: Double?
        /// Less than this is no clear change.
        public var half = 0.0
        /// Seconds of like running in each part.
        public var seconds: Double
        public var id: String { measure.rawValue }

        public var by: Double? { early.flatMap { a in late.map { $0 - a } } }
        /// The difference between the two as they are written: "168 → 165" is 3 fewer, not 3.6.
        var said: Double? { early.flatMap { a in late.map { measure.asWritten($0) - measure.asWritten(a) } } }
        /// There was enough like running to say whether it changed.
        public var hasEnough: Bool { state == .changed || state == .same }
    }

    /// The run is too short for an early and a late part.
    public var isTooShort: Bool
    public var changes: [Change]
    public var heart: HeartSource

    /// What a page about the whole run needs.
    public var contact: Change { self[.contact] }
    public var cadence: Change { self[.cadence] }
    public subscript(_ m: FormMeasure) -> Change {
        changes.first { $0.measure == m } ?? Change(measure: m, state: isTooShort ? .tooFew : .notRecorded, seconds: 0)
    }

    /// The start is left out: a body warming up runs, and beats, unlike itself.
    static let warmUp = 600.0
    static let shortest = 1_440.0
    static let needed = 300.0
    /// How many times its own error a change has to be.
    static let sure = 3.5
    /// Neighbouring seconds are not separate readings; about this long is.
    static let chunk = 300.0
    /// Few pieces say little about how much it wanders.
    static let few = 4.0

    /// From the samples alone, for a page that has no other use for the form.
    public static func build(_ data: RunFormData) -> RunFormLate? { RunForm.build(data).map(RunFormLate.init) }

    public init(_ form: RunForm) {
        heart = form.heart
        var done = 0.0
        let after = form.blocks.filter { b in
            guard b.state == .running else { return false }
            done += b.seconds
            return done > Self.warmUp
        }
        let all = after.reduce(0) { $0 + $1.seconds }
        guard all >= Self.shortest else {
            isTooShort = true
            changes = []
            return
        }
        isTooShort = false
        var sum = 0.0
        let thirds = after.map { b -> Int in
            defer { sum += b.seconds }
            return min(2, Int(sum / all * 3))
        }
        changes = FormMeasure.allCases.map { m in
            guard form.recorded.contains(m) else { return Change(measure: m, state: .notRecorded, seconds: 0) }
            if m == .heart, !form.heart.isStrap { return Change(measure: m, state: .noStrap, seconds: 0) }
            return Self.compare(m, after, thirds, form.slopes(m))
        }
    }

    private static func compare(_ m: FormMeasure, _ blocks: [FormBlock], _ thirds: [Int], _ slopes: [Double]) -> Change {
        struct Cell {
            var n = [0.0, 0, 0], sum = [0.0, 0, 0]
            /// The mean of the whole cell, whichever part.
            var mean: Double { sum.reduce(0, +) / n.reduce(0, +) }
        }
        let width = FormCell.width
        /// As it would be in the middle of its cell.
        func levelled(_ b: FormBlock, _ c: FormCell) -> Double? {
            b[m].map { $0 - slopes[0] * (b.speed - (Double(c.speed) + 0.5) * width) - slopes[1] * ((b.grade ?? 0) - middle(c.grade)) }
        }
        var cells: [FormCell: Cell] = [:]
        for (b, third) in zip(blocks, thirds) where b.counts(m) {
            guard let c = b.bin, let y = levelled(b, c) else { continue }
            cells[c, default: Cell()].n[third] += b.seconds
            cells[c]!.sum[third] += b.seconds * y
        }
        let shared = cells.filter { $0.value.n[0] >= 30 && $0.value.n[2] >= 30 }
        let weight = shared.mapValues { min($0.n[0], $0.n[2]) }, total = weight.values.reduce(0, +)
        guard total >= needed else { return Change(measure: m, state: .tooFew, seconds: total) }
        var early = 0.0, late = 0.0
        for (c, s) in shared {
            early += weight[c]! * s.sum[0] / s.n[0] / total
            late += weight[c]! * s.sum[2] / s.n[2] / total
        }
        // How far the run wanders from its own mean by itself, a few minutes at a time.
        var pieces: [(third: Int, sum: Double, n: Double)] = [], start = -Double.infinity
        for (b, third) in zip(blocks, thirds) where b.counts(m) {
            guard let c = b.bin, let s = shared[c], let y = levelled(b, c) else { continue }
            if b.t - start >= chunk || pieces.last?.third != third {
                pieces.append((third, 0, 0))
                start = b.t
            }
            pieces[pieces.count - 1].sum += b.seconds * (y - s.mean)
            pieces[pieces.count - 1].n += b.seconds
        }
        let full = pieces.filter { $0.n >= chunk / 4 }.map { (third: $0.third, mean: $0.sum / $0.n, n: $0.n) }
        var spread = 0.0, free = 0.0
        for third in 0..<3 {
            let own = full.filter { $0.third == third }
            guard own.count > 1 else { continue }
            let n = own.reduce(0) { $0 + $1.n }, mean = own.reduce(0) { $0 + $1.mean * $1.n } / n
            spread += own.reduce(0) { $0 + ($1.mean - mean) * ($1.mean - mean) }
            free += Double(own.count - 1)
        }
        guard free >= 3 else { return Change(measure: m, state: .tooFew, early: nil, late: nil, seconds: total) }
        let parts = max(1, total / chunk), error = (spread / free * 2 / parts).squareRoot()
        let sure = Self.sure * (1 + Self.few / free)
        let half = max(m.smallest, sure * error)
        return Change(measure: m, state: abs(late - early) >= half ? .changed : .same, early: early, late: late, half: half, seconds: total)
    }

    /// The middle of a slope's bin; the open ones are taken as wide as their neighbours.
    static func middle(_ bin: Int) -> Double {
        let e = FormSlope.edges
        return bin == 0 ? e[0] - 0.025 : bin == e.count ? e[e.count - 1] + 0.025 : (e[bin - 1] + e[bin]) / 2
    }

    // MARK: words

    /// "Late in this run: 9 ms longer on the ground and 4 steps a minute fewer, at the same speed and slope."
    /// nil when nothing changed, or it cannot be told.
    public var line: String? {
        // The three that say most; steps are shorter at one speed because there are more of them.
        // Heart rate is no form: its row says it, and on a long run "How it went" does.
        let said = [FormMeasure.contact, .cadence, .balance, .ratio, .bounce, .step].map { self[$0] }
            .filter { $0.state == .changed }.prefix(3).compactMap { c in c.said.map { c.measure.clause($0) } }
        guard let last = said.last else { return nil }
        let list = said.count == 1 ? last : said.dropLast().joined(separator: ", ") + " and " + last
        return "Late in this run: \(list), at the same speed and slope."
    }

    /// Over the rows.
    public var headline: String {
        if isTooShort { return "Too short to tell. It takes about 35 minutes of running to have an early and a late part." }
        if let line { return line }
        if !changes.contains(where: \.hasEnough) { return Self.notEnough }
        // Of the form alone: how the pace held is said elsewhere.
        return "Your form late in this run was much as it was early on."
    }

    public static let notEnough = "Too little of the early and the late part was at the same speed and slope to compare them."
    public static let how = "The first third of the running against the last third, after ten minutes to warm up, only where speed and slope were alike."

    public func words(_ c: Change) -> String {
        switch c.state {
        case .changed: c.measure.change(c.said ?? 0)
        case .same: "No clear change"
        case .tooFew: "Too little like running to compare"
        case .notRecorded: "Not recorded by the watch"
        case .noStrap: heart == .probablyWrist ? "Left out: probably from the wrist, which is not steady enough for this" : "Left out: only a chest strap is steady enough for this"
        }
    }
}
