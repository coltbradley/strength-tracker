// Everything the card and the page about a run's form draw and say, made once
// and away from the main thread: a finger on the charts only looks things up.

import Foundation
import StrengthCore
import StrengthReads

/// Where this run is beside a quiet range: the picture every row shares.
public struct FormDot: Equatable, Sendable {
    /// -1 to 1 from the middle, which is the usual, or the start of the run.
    public var at: Double
    /// Half the width of the range, 0 to 1.
    public var half: Double

    /// The range takes about a third of the line, unless the dot would fall off.
    init(by: Double, half: Double) {
        let reach = max(half * 3, abs(by) * 1.1, .leastNonzeroMagnitude)
        at = by / reach
        self.half = half / reach
    }
}

public struct RunFormPage: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var measure: FormMeasure
        /// "236 → 247 ms", or "247 ms".
        public var value: String?
        public var words: String
        /// Under it, where there is more to say.
        public var detail: String?
        public var dot: FormDot?
        public var isOff: Bool
        public var id: String { measure.rawValue }
        public var spoken: String { [measure.title, value?.replacingOccurrences(of: " → ", with: " to "), words, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ") }
    }

    /// One measure from start to end.
    public struct Line: Equatable, Sendable, Identifiable {
        public struct Point: Equatable, Sendable, Identifiable {
            public var id: Int
            public var t: Double
            public var metres: Double?
            /// In the shown unit.
            public var value: Double
            /// A pause or a walk starts another run of points.
            public var run: Int
            public var isAlone = false
        }
        public var measure: FormMeasure
        public var points: [Point]
        public var low: Double
        public var high: Double
        public var average: String
        /// "162 to 178 spm": the bottom and the top of the picture's line.
        public var span: String
        public var id: String { measure.rawValue }
    }

    public struct Ground: Equatable, Sendable, Identifiable {
        public var id: Int
        public var t: Double
        public var metres: Double?
        /// 0 at the lowest, 1 at the highest.
        public var height: Double
    }

    /// Under the finger.
    public struct Moment: Equatable, Sendable {
        public var place: String
        public var facts: String
        /// By `FormMeasure`; nil where there is none.
        public var values: [String?]
        public subscript(_ m: FormMeasure) -> String? { values[m.index] }
    }

    public struct SpeedChart: Equatable, Sendable {
        public struct Tick: Equatable, Sendable, Identifiable {
            public var speed: Double
            public var label: String
            public var id: Double { speed }
        }
        public var points: [RunFormUsual.Point]
        public var speeds: ClosedRange<Double>
        public var values: ClosedRange<Double>
        public var ticks: [Tick]
        public var hasUsual: Bool
        public var spoken: String
    }

    public let leftOut: String?
    public let late: RunFormLate
    /// Early against late; empty where nothing can be said of any.
    public let lateRows: [Row]
    /// Beside the usual. `usualRows` has all of them, `cardRows` the few that lead.
    public let usualRows: [Row]
    public let cardRows: [Row]
    public let basis: String
    public let isUsualRead: Bool
    public let lines: [Line]
    public let ground: [Ground]
    public let end: Double
    public let length: Double?
    public let measures: [FormMeasure]
    public let run: FormRun

    private let charts: [String: SpeedChart]
    private let slopes: [String: [RunFormUsual.Slope]]
    private let notes: [String: String]
    private let blocks: [FormBlock]

    /// `history` nil: the other runs are still on their way, or could not be read.
    public static func build(_ form: RunForm, _ history: RunFormHistory?) -> RunFormPage { RunFormPage(form, history) }

    private init(_ form: RunForm, _ history: RunFormHistory?) {
        run = form.run
        leftOut = form.leftOut
        blocks = form.blocks
        end = form.end
        measures = FormMeasure.form.filter(form.recorded.contains)
        // Half of the blocks with a distance is a run that can be laid out by it.
        length = form.blocks.filter { $0.metres != nil }.count * 2 > form.blocks.count ? form.length : nil

        let late = RunFormLate(form)
        self.late = late
        lateRows = !late.changes.contains(where: \.hasEnough) ? [] : late.changes.map { c in
            var row = Row(measure: c.measure, words: late.words(c), isOff: c.state == .changed)
            if let a = c.early, let b = c.late, c.hasEnough {
                row.value = RunFormUsual.range(c.measure, a, b, isChange: true)
                row.dot = FormDot(by: b - a, half: c.half)
            }
            return row
        }

        let usual = RunFormUsual(form, history ?? RunFormHistory(digests: []))
        isUsualRead = history != nil
        basis = usual.basis
        func row(_ m: FormMeasure) -> Row {
            let r = usual.row(m)
            let waits = history == nil && form.recorded.contains(m)
            // Inside the usual the range is the whole answer.
            let inside = r.usual?.isUsual == true ? r.usualSpan.map { "Within your usual \($0)" } : nil
            return Row(measure: m, value: r.value, words: waits ? "" : inside ?? r.words, detail: [inside == nil ? r.range : nil, form.coverage(m)].compactMap { $0 }.joined(separator: " ").nonEmpty,
                       dot: r.usual.map { FormDot(by: $0.by, half: $0.half) }, isOff: r.usual?.isUsual == false)
        }
        usualRows = FormMeasure.form.map(row)
        cardRows = usualRows.filter { [.cadence, .step, .contact, .ratio].contains($0.measure) }

        lines = measures.compactMap { Self.line($0, form) }
        ground = Self.ground(form.blocks)
        var charts: [String: SpeedChart] = [:], slopes: [String: [RunFormUsual.Slope]] = [:], notes: [String: String] = [:]
        for m in measures {
            notes[m.rawValue] = usual.sensorNote(m)
            slopes[m.rawValue] = usual.slopes(m)
            for slope in FormSlope.allCases {
                if let chart = Self.chart(m, usual.points(m, on: slope)) { charts[m.rawValue + slope.rawValue] = chart }
            }
        }
        (self.charts, self.slopes, self.notes) = (charts, slopes, notes)
    }

    public func chart(_ m: FormMeasure, _ slope: FormSlope) -> SpeedChart? { charts[m.rawValue + slope.rawValue] }
    /// The slopes there is a chart of this measure for.
    public func slopesDrawn(_ m: FormMeasure) -> [FormSlope] { FormSlope.allCases.filter { chart(m, $0) != nil } }
    public func slopes(_ m: FormMeasure) -> [RunFormUsual.Slope] { slopes[m.rawValue] ?? [] }
    public func note(_ m: FormMeasure) -> String? { notes[m.rawValue] }
    /// Said once under the rows, whichever measures it is about.
    public var sensorNote: String? { measures.lazy.compactMap(note).first }

    // MARK: from start to end

    /// About as many points as a phone is wide enough for.
    static let maxPoints = 150

    static func line(_ m: FormMeasure, _ form: RunForm) -> Line? {
        let used = form.blocks.reduce(0) { $0 + ($1.state == .running && $1[m] != nil ? 1 : 0) }
        guard used > 1, let mean = form.mean(m) else { return nil }
        let size = max(1, (used + maxPoints - 1) / maxPoints)
        var points: [Line.Point] = [], held: [FormBlock] = [], run = 0
        func close() {
            guard !held.isEmpty else { return }
            let n = held.reduce(0) { $0 + $1.seconds }, middle = held[held.count / 2]
            points.append(.init(id: points.count, t: middle.t, metres: middle.metres, value: m.shown(held.reduce(0) { $0 + $1[m]! * $1.seconds } / n), run: run))
            held = []
        }
        for (i, b) in form.blocks.enumerated() {
            if i > 0, b.part != form.blocks[i - 1].part || form.blocks[i - 1].state != .running {
                close()
                run += 1
            }
            guard b.state == .running, b[m] != nil else { close(); continue }
            held.append(b)
            if held.count == size { close() }
        }
        close()
        for i in points.indices {
            points[i].isAlone = !(i > 0 && points[i - 1].run == points[i].run) && !(i + 1 < points.count && points[i + 1].run == points[i].run)
        }
        // A measure that hardly moves is drawn hardly moving.
        let values = points.map(\.value), least = abs(m.shown(m.smallest)) * 6
        var low = values.min()!, high = values.max()!
        if high - low < least { (low, high) = ((low + high - least) / 2, (low + high + least) / 2) }
        return Line(measure: m, points: points, low: low, high: high, average: m.word(mean), span: RunFormUsual.span(m, low, high))
    }

    static func ground(_ blocks: [FormBlock]) -> [Ground] {
        let known = blocks.filter { $0.altitude != nil }
        guard let low = known.compactMap(\.altitude).min(), let high = known.compactMap(\.altitude).max(), high - low >= 5 else { return [] }
        let size = max(1, known.count / maxPoints)
        return stride(from: 0, to: known.count, by: size).map { i in
            // Little hills are little: 50 m fills the picture, less does not.
            Ground(id: i, t: known[i].t, metres: known[i].metres, height: (known[i].altitude! - low) / max(50, high - low))
        }
    }

    // MARK: the finger

    /// The nearest moment to a distance, and the other way round.
    public func time(atMetres m: Double) -> Double? {
        blocks.filter { $0.metres != nil }.min { abs($0.metres! - m) < abs($1.metres! - m) }?.t
    }
    public func metres(at t: Double) -> Double? { nearest(t).flatMap { blocks[$0].metres } }

    private func nearest(_ t: Double) -> Int? {
        guard !blocks.isEmpty else { return nil }
        var low = 0, high = blocks.count - 1
        while low < high {
            let mid = (low + high) / 2
            if blocks[mid].t < t { low = mid + 1 } else { high = mid }
        }
        return low > 0 && t - blocks[low - 1].t < blocks[low].t - t ? low - 1 : low
    }

    public func moment(at t: Double) -> Moment {
        let none = [String?](repeating: nil, count: FormMeasure.allCases.count)
        let when = EnduranceText.duration(min(max(0, t), end))
        guard let i = nearest(t), abs(blocks[i].t - t) <= max(blocks[i].seconds, 15) else { return Moment(place: when, facts: "Paused", values: none) }
        let b = blocks[i], place = [b.metres.map(EnduranceText.distance), when].compactMap { $0 }.joined(separator: " · ")
        switch b.state {
        case .stopped: return Moment(place: place, facts: "Standing still", values: none)
        case .walking: return Moment(place: place, facts: "Walking", values: none)
        case .running: break
        }
        // Half a minute, so a value can be read while the finger moves.
        let around = blocks[max(0, i - 1)...min(blocks.count - 1, i + 1)].filter { $0.state == .running && $0.part == b.part }
        let values = FormMeasure.allCases.map { m -> String? in
            let known = around.compactMap { $0[m] }
            return known.isEmpty ? nil : m.word(known.reduce(0, +) / Double(known.count))
        }
        let slope = run.sport == "treadmill_run" ? nil : b.grade.map { g -> String in
            let percent = Int((g * 100).rounded())
            return percent == 0 ? "flat" : "\(abs(percent))% \(percent > 0 ? "up" : "down")"
        }
        return Moment(place: place, facts: [EnduranceText.pace(b.speed), slope, values[FormMeasure.heart.index]].compactMap { $0 }.joined(separator: " · "), values: values)
    }

    // MARK: against speed

    static func chart(_ m: FormMeasure, _ all: [RunFormUsual.Point]) -> SpeedChart? {
        guard all.count >= 2 else { return nil }
        let points = all.map { p -> RunFormUsual.Point in
            .init(speed: p.speed, value: m.shown(p.value), low: p.low.map(m.shown), high: p.high.map(m.shown))
        }
        let values = points.flatMap { [$0.value, $0.low, $0.high].compactMap { $0 } }, least = m.shown(m.smallest) * 6
        var low = values.min()!, high = values.max()!
        if high - low < least { (low, high) = ((low + high - least) / 2, (low + high + least) / 2) }
        let pad = (high - low) * 0.08, first = points[0].speed - 0.08, last = points[points.count - 1].speed + 0.08
        let banded = points.filter { $0.low != nil }
        let inside = banded.filter { $0.value >= $0.low! && $0.value <= $0.high! }.count
        let ends = "\(EnduranceText.pace(points[0].speed) ?? ""), \(m.word(shown: points[0].value)); \(EnduranceText.pace(points[points.count - 1].speed) ?? ""), \(m.word(shown: points[points.count - 1].value))"
        return SpeedChart(points: points, speeds: first...last, values: (low - pad)...(high + pad), ticks: ticks(first...last), hasUsual: banded.count >= 2,
                          spoken: "\(m.title) from slow to fast. \(ends)." + (banded.isEmpty ? "" : " Inside your usual range at \(inside) of \(banded.count) speeds."))
    }

    /// Whole or half minutes to the kilometre or mile, at most five.
    static func ticks(_ speeds: ClosedRange<Double>) -> [SpeedChart.Tick] {
        let unit = DistanceUnit.current, slow = unit.seconds(speeds.lowerBound), fast = unit.seconds(speeds.upperBound)
        for size in [10.0, 15, 30, 60, 120, 300] {
            let all = stride(from: (fast / size).rounded(.up) * size, through: slow, by: size).map { s in
                SpeedChart.Tick(speed: unit.metres / s, label: EnduranceText.duration(s))
            }
            if all.count <= 5 { return all.reversed() }
        }
        return []
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
