// "How it went": what a long run or a race was like, found by the run itself.
// One sentence, one picture of the whole run in pieces of its own terrain, and
// the numbers under them. The measuring is RunLikeSlope.swift's.
//
// A sentence is only said when the change is larger than this run's own ups and
// downs and than what the runner's other long runs differ by. Causes are named
// as possibilities, never as fact. No score. Rules: docs/decisions.md, 2026-12-28.

import Foundation
import StrengthCore
import StrengthReads

// MARK: Whose heartbeats

/// Where the heart rate came from. Only a strap's is compared or spoken of:
/// a watch's wanders with the arm, and most of all downhill.
public enum HeartSource: Equatable, Sendable {
    case strap(said: Bool), other(String), probablyWrist, none

    public var isStrap: Bool { if case .strap = self { true } else { false } }

    /// What the athlete said wins. Else beat-to-beat times through the run, or left
    /// against right on the ground, mean a strap: a sign, not a proof, for a few
    /// watches write beat times of their own and a pod at the waist has the balance.
    /// Without either it was probably the wrist, or a strap with its beat times switched off.
    static func of(_ run: LongRun) -> HeartSource {
        switch run.hrSource {
        case "chest_strap": return .strap(said: true)
        case "none": return .none
        case let said?: return .other(ActivityDetailModel.hrSources[said] ?? said)
        case nil: break
        }
        guard run.streams.isEmpty || run.streams.contains(where: { $0.channel == "heart_rate" }) else { return .none }
        // A series that stops after a while proves little; the store keeps 20,000 beats at most.
        let enough = min(19_000, (run.elapsedS ?? run.movingS ?? .infinity) / 2)
        return Double(run.beats ?? 0) >= enough || run.hasBalance ? .strap(said: false) : .probablyWrist
    }

    var note: String? {
        switch self {
        case .strap(said: true), .none: nil
        case .strap(said: false): "Heart rate probably from a chest strap, going by what is in the file."
        case .other(let what): "Heart rate from the \(what), so it is drawn faintly and nothing is made of it."
        case .probablyWrist: "Heart rate probably from the wrist, so it is drawn faintly and nothing is made of it."
        }
    }
}

// MARK: One run in a few numbers

/// What a past long run is remembered by. Small, and kept.
public struct RunStorySummary: Codable, Equatable, Sendable, Identifiable {
    /// Another way of measuring makes them all again.
    static let version = 1
    public var id: String
    public var startedAt: String
    public var metres: Double
    var version = Self.version
    var seconds: Double
    var stood: Double
    /// Late over early at like slopes: 1.1 took a tenth longer. nil where it could not be told.
    var all: Double?
    var up: Double?
    var flat: Double?
    var down: Double?
    /// How much less far each heartbeat took one, as a share of early. Whether it may be compared is asked afresh.
    var perBeat: Double?
    /// From the file alone; what the athlete says later wins over it.
    var hasStrap: Bool

    static func key(_ id: String) -> String { "\(version):\(id)" }

    /// nil for a run that cannot be told anything about.
    static func build(_ run: LongRun) -> RunStorySummary? {
        RunPieces(run).map { RunStorySummary(run, $0) }
    }

    init(_ run: LongRun, _ p: RunPieces) {
        id = run.id
        startedAt = run.startedAt
        metres = run.distanceM ?? p.metres
        seconds = p.seconds
        stood = p.stood
        all = p.change(.pace)?.ratio
        up = p.change(.pace, .up)?.ratio
        flat = p.change(.pace, .flat)?.ratio
        down = p.change(.pace, .down)?.ratio
        perBeat = p.change(.beats).map { 1 - 1 / $0.ratio }
        var file = run
        file.hrSource = nil
        hasStrap = HeartSource.of(file).isStrap
    }

    func share(_ slope: RunPieces.Slope?) -> Double? {
        switch slope {
        case nil: all
        case .up: up
        case .flat: flat
        case .down: down
        }
    }
}

/// How much this runner's long runs differ from each other anyway.
struct UsualSpread: Sendable {
    /// A change under this is never spoken of: it is what one run's ground, footing and mood do.
    static let least = 0.1, leastOfOne = 0.15
    /// Runs it takes to know a runner's own spread.
    static let runs = 4
    var past: [RunStorySummary] = []

    /// The least change worth a word, as a share.
    func bar(_ slope: RunPieces.Slope?) -> Double {
        max(slope == nil ? Self.least : Self.leastOfOne, spread(past.compactMap { $0.share(slope) }.map(log)).map { 2 * $0 } ?? 0)
    }

    /// As a share of early, for strap runs alone.
    var beatBar: Double { max(0.05, spread(past.filter(\.hasStrap).compactMap(\.perBeat)).map { 2 * $0 } ?? 0) }

    /// By the middle of the differences from the middle one, so one bad day does not widen it.
    private func spread(_ values: [Double]) -> Double? {
        guard values.count >= Self.runs else { return nil }
        func middle(_ v: [Double]) -> Double {
            let s = v.sorted(), n = s.count
            return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
        }
        let centre = middle(values)
        return 1.4826 * middle(values.map { abs($0 - centre) })
    }
}

// MARK: The story

public struct RunStory: Equatable, Sendable {
    /// A sentence and the numbers it rests on.
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String { text }
        public var text: String
        public var facts: [Fact]
    }

    /// A climb, a descent, or what lies between them.
    public struct Section: Equatable, Sendable, Identifiable {
        public var id: Int
        /// "Climb", "Descent", "Rolling", "Flat", or "Part 3" where the ground is not known.
        public var title: String
        /// "km 12.1 to 15.4".
        public var place: String
        /// Kilometres or miles, as this device shows them.
        public var from: Double
        public var to: Double
        /// Percent longer for the same ground than in the first third, slopes evened out; under 0 is quicker.
        /// nil where nothing else in the run is as steep.
        public var slower: Double?
        /// Percent above the first third's heart rate, or below it.
        public var heart: Double?
        public var facts: [Fact]
    }

    /// One row of early, middle and late.
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String { label }
        public var label: String
        public var early: String
        public var middle: String
        public var late: String
        /// "12% slower", "held".
        public var change: String
    }

    public struct Mark: Equatable, Sendable, Identifiable {
        public var at: Double
        public var text: String
        public var id: Double { at }
    }

    /// A figure of this run beside the same one of the long runs before it, oldest first.
    public struct Beside: Equatable, Sendable, Identifiable {
        public struct Dot: Equatable, Sendable, Identifiable {
            public var id: String
            /// Its place in the row of runs.
            public var index: Int
            public var value: Double
            public var isThis: Bool
        }
        public var id: String { title }
        public var title: String
        public var dots: [Dot]
        /// "This run 14%. The 6 before it 2% to 19%."
        public var line: String
    }

    /// One sentence, or two.
    public var lines: [Line]
    /// What it fits, when it slowed. Never a finding.
    public var maybe: String?
    public var sections: [Section]
    /// Heights in the device's unit over distance in the device's unit; empty where there are none.
    public var ground: [Mark2D]
    /// The whole distance in the device's unit.
    public var end: Double
    public var stopMarks: [Mark]
    /// "On the move 4:52:10. Stood still 12:40, 9:10 of it in the second half."
    public var timeLine: String
    /// Whether heart rate is drawn, and whether it is a strap's.
    public var heart: HeartSource

    // Under "More".
    public var rows: [Row]
    public var form: String?
    public var time: [Fact]
    public var stops: [Fact]
    public var beside: [Beside]
    /// What each run of `beside` was, newest first: day, distance, figures.
    public var runs: [WeekText]
    public var notes: [String]

    /// The parts as text, for the finger and for anyone the drawing does not serve.
    public var parts: [WeekText] {
        sections.map { s in
            WeekText(monday: s.id, title: "\(s.title), \(s.place)",
                     text: s.facts.filter { $0.value != RouteTimeline.unknown }.map { f in
                         f.label == "Hill-adjusted" ? f.detail ?? f.value : [f.label == "Pace" ? nil : f.label, f.value, f.label == "Pace" ? f.detail : nil].compactMap { $0 }.joined(separator: " ")
                     }.joined(separator: " · "))
        }
    }
    public func part(at x: Double) -> Section? { sections.last { $0.from <= x } ?? sections.first }

    /// The picture in words.
    public var spoken: String {
        let slowest = sections.filter { ($0.slower ?? 0) >= 5 }.max { $0.slower! < $1.slower! }
        return (["The run in \(sections.count) parts, over its heights."] + lines.map(\.text)
            + [slowest.map { "Slowest for its slope: \($0.title), \($0.place), \(Self.percent($0.slower! / 100)) slower than the first third." }, timeLine].compactMap { $0 }).joined(separator: " ")
    }

    public struct Mark2D: Equatable, Sendable, Identifiable {
        public var x: Double
        public var y: Double
        public var id: Double { x }
    }

    public static let compared = "Early, middle and late are thirds of the distance after the first ten minutes. Paces are compared at like slopes only, without the time stood still. How rough the ground was is not known."

    // MARK: build

    /// nil when there is nothing to tell a story from, as with laps alone. `past` are the long runs
    /// before this one; `headline` is a sentence from elsewhere to lead with.
    public static func build(_ run: LongRun, past: [RunStorySummary] = [], headline: String? = nil, timeZone: TimeZone) -> RunStory? {
        guard run.isLong, let p = RunPieces(run) else { return nil }
        return RunStory(run, p, past, headline, timeZone)
    }

    private init(_ run: LongRun, _ p: RunPieces, _ past: [RunStorySummary], _ headline: String?, _ zone: TimeZone) {
        let unit = DistanceUnit.current, usual = UsualSpread(past: past), along = p.along
        heart = HeartSource.of(run)
        let found = Finding(p, usual, along, isStrap: heart.isStrap)
        end = unit.far(p.metres)

        // The sentences.
        lines = [Line(text: headline ?? found.sentence, facts: Self.evidence(p, found))]
        // Beside a sentence from elsewhere nothing more is claimed: it may see the run otherwise.
        if headline == nil, let beat = found.beatSentence { lines.append(Line(text: beat.text, facts: beat.facts)) }
        maybe = headline == nil && found.isSlower ? Self.maybe(run, found) : nil

        sections = Self.sections(p, along, heart)
        ground = Self.ground(p)
        stopMarks = p.stops.filter { $0.seconds >= 60 }.map { Mark(at: unit.far($0.metres), text: EnduranceText.duration($0.seconds)) }

        // Time.
        let moving = p.seconds - p.stood, walked = p.pieces.reduce(0) { $0 + $1.walked }
        let half = p.metres / 2, late = p.stops.filter { $0.metres >= half }.reduce(0) { $0 + $1.seconds }
        timeLine = p.stood < 60 ? "On the move \(EnduranceText.duration(moving)), with hardly a stop."
            : "On the move \(EnduranceText.duration(moving)). Stood still \(EnduranceText.duration(p.stood))\(late >= 60 ? ", \(EnduranceText.duration(min(late, p.stood))) of it in the second half" : "")."
        let hiked = p.pieces.filter { $0.kind == .up }.reduce(0) { $0 + $1.walked }
        time = [Fact(label: "Running", value: EnduranceText.duration(max(0, moving - walked - p.unrecorded)), detail: nil),
                Fact(label: "Walking", value: EnduranceText.duration(walked),
                     detail: [hiked >= 60 ? "\(EnduranceText.duration(hiked)) of it hiking uphill" : nil, p.hasCadence ? "read from your steps" : "read from pace alone"].compactMap { $0 }.joined(separator: "; ")),
                Fact(label: "Standing still", value: EnduranceText.duration(p.stood), detail: nil)]
        if p.unrecorded >= 60 { time.append(Fact(label: "Not recorded", value: EnduranceText.duration(p.unrecorded), detail: "moving while the watch had no signal")) }
        if found.isSlower, let lost = Self.lost(p) { time.append(lost) }
        let longest = p.stops.sorted { $0.seconds > $1.seconds }.prefix(5).sorted { $0.metres < $1.metres }
        stops = longest.map { Fact(label: "At \(unit.placeWord) \(unit.distanceNumber($0.metres))", value: EnduranceText.duration($0.seconds), detail: nil) }
        let rest = p.stops.count - longest.count
        if rest > 0 {
            let seconds = p.stops.reduce(0) { $0 + $1.seconds } - longest.reduce(0) { $0 + $1.seconds }
            stops.append(Fact(label: rest == 1 ? "One shorter stop" : "\(rest) shorter stops", value: EnduranceText.duration(seconds), detail: nil))
        }

        rows = Self.rows(p, found, heart)
        form = Self.form(p)
        (beside, runs) = Self.beside(RunStorySummary(run, p), past, heart.isStrap, zone)

        var said: [String] = []
        if !p.knowsSlope { said.append("Heights were not recorded, so slowing cannot be told from hills.") }
        if Sport.isIndoor(run.sport) { said.append("On a treadmill: the belt's slope is not known, and the pace is the watch's estimate.") }
        if let q = p.queue {
            said.append("From \(unit.placeWord) \(unit.distanceNumber(q.from)) to \(unit.distanceNumber(q.to)) it was slow going for \(EnduranceText.duration(q.seconds)), as in a line of people. That is left out of the comparison.")
        }
        if let note = heart.note { said.append(note) }
        if p.knowsSlope { said.append(Self.compared) }
        notes = said
    }

    // MARK: what is said

    static func percent(_ share: Double) -> String { "\(Int((abs(share) * 100).rounded()))%" }

    /// What the numbers allow to be said.
    struct Finding {
        var all: RunPieces.Change?
        var parts: [(slope: RunPieces.Slope, change: RunPieces.Change)] = []
        var isSlower = false
        /// The part that changed most, where one stands out.
        var most: RunPieces.Slope?
        /// Metres into the run.
        var turn: Double?
        var sentence = "You held steady."
        var beatSentence: Line?

        static func word(_ s: RunPieces.Slope) -> String { s == .up ? "uphill" : s == .flat ? "on the flat" : "downhill" }

        init(_ p: RunPieces, _ usual: UsualSpread, _ along: RunPieces.Along?, isStrap: Bool) {
            all = p.change(.pace)
            parts = RunPieces.Slope.allCases.compactMap { s in p.change(.pace, s).map { (s, $0) } }
            guard let all else {
                sentence = p.knowsSlope ? "The ground late was too unlike the ground early to say whether you slowed."
                    : "Without heights, slowing cannot be told from hills."
                return
            }
            func isReal(_ c: RunPieces.Change, _ s: RunPieces.Slope?) -> Bool { c.isClear && abs(c.ratio - 1) >= usual.bar(s) }
            // A stricter look at one part alone: with three of them, one is easily off by chance.
            let odd = parts.filter { isReal($0.change, $0.slope) && abs(log($0.change.ratio)) >= 4 * $0.change.error }
            if isReal(all, nil) {
                if all.ratio < 1 {
                    sentence = "You finished faster than you began."
                } else {
                    isSlower = true
                    slower(p, along)
                }
            } else if let one = odd.max(by: { $0.change.ratio < $1.change.ratio }), one.change.ratio > 1 {
                isSlower = true
                most = one.slope
                sentence = "You held steady, except \(Self.word(one.slope)), where you slowed."
            } else if all.ratio - 1 >= usual.bar(nil) {
                sentence = "Your pace went up and down too much to say whether you slowed."
            }
            if isStrap { beats(p, usual) }
        }

        private mutating func slower(_ p: RunPieces, _ along: RunPieces.Along?) {
            let ranked = parts.sorted { $0.change.ratio > $1.change.ratio }
            var tail = ""
            // Nearly all that could be compared was of one kind: no word about the rest.
            if ranked.count == 1, ranked[0].change.metres >= 0.6 * (all?.metres ?? .infinity) {
                most = ranked[0].slope
                tail = " \(Self.word(ranked[0].slope)), the only part that can be compared"
            }
            if ranked.count >= 2 {
                let a = ranked[0], b = ranked[1], last = ranked[ranked.count - 1]
                let apart = (a.change.error * a.change.error + b.change.error * b.change.error).squareRoot()
                if a.change.ratio - b.change.ratio >= 0.08, log(a.change.ratio / b.change.ratio) >= 2 * apart, a.change.isClear {
                    most = a.slope
                    tail = ", most of all \(Self.word(a.slope))"
                } else if last.change.ratio < 1.04, b.change.ratio - last.change.ratio >= 0.06 {
                    tail = ", though not \(Self.word(last.slope))"
                }
            }
            turn = along.flatMap(RunPieces.turn)
            let unit = DistanceUnit.current
            guard let turn else { sentence = "You were slower late than early\(tail)."; return }
            if turn < p.metres * 0.15 {
                sentence = "You slowed little by little from early on\(tail)."
            } else {
                // No finer than it can be found.
                let step = unit.far(p.metres) >= 25 ? 5.0 : 2.0
                sentence = "Steady for about \(unit.trimmedDistance(max(step, (unit.far(turn) / step).rounded() * step) * unit.metres, 0)), then slower\(tail)."
            }
        }

        /// The app's one measure of this: the fall in ground per beat, as a share of the
        /// first (`v_anchor_candidates` has it for its flat, steady test runs), here at like slopes.
        private mutating func beats(_ p: RunPieces, _ usual: UsualSpread) {
            guard let c = p.change(.beats), let h = p.change(.heart), c.isClear else { return }
            let less = 1 - 1 / c.ratio, moved = h.late - h.early
            guard less >= usual.beatBar else { return }
            let how = RunStory.percent(less)
            let text = moved <= -4 ? "Your heart rate fell too, but each beat still took you \(how) less far."
                : moved < 4 ? "Same heartbeats, less ground: each beat took you \(how) less far."
                : "Your heart rate rose, and each beat took you \(how) less far."
            beatSentence = Line(text: text, facts: [RunStory.beatFact(c), RunStory.heartFact(h)])
        }
    }

    static func perBeat(_ beatsPerMetre: Double) -> String {
        let unit = DistanceUnit.current
        return "\(String(format: "%.2f", unit.high(1 / beatsPerMetre))) \(unit.heightSymbol)"
    }

    private static func beatFact(_ c: RunPieces.Change) -> Fact {
        Fact(label: "Ground per heartbeat", value: "\(perBeat(c.early)) early, \(perBeat(c.late)) late", detail: "at like slopes")
    }

    private static func heartFact(_ h: RunPieces.Change) -> Fact {
        Fact(label: "Heart rate", value: "\(EnduranceText.whole(h.early)) bpm early, \(EnduranceText.whole(h.late)) late", detail: "at like slopes")
    }

    private static func pace(_ secondsPerMetre: Double) -> String { EnduranceText.pace(1 / secondsPerMetre) ?? RouteTimeline.unknown }

    /// "12% slower", "held", "4% quicker".
    static func said(_ c: RunPieces.Change) -> String {
        let share = c.ratio - 1
        return abs(share) < 0.015 ? "held" : "\(percent(share)) \(share > 0 ? "slower" : "quicker")"
    }

    private static func evidence(_ p: RunPieces, _ f: Finding) -> [Fact] {
        var out: [Fact] = []
        if let c = f.all {
            out.append(Fact(label: "Pace, last third against first", value: said(c),
                            detail: "\(pace(c.early)) early, \(pace(c.late)) late, over \(EnduranceText.distance(c.metres)) of each at like slopes\(f.isSlower || c.ratio < 1 && c.isClear ? "" : "; no more than runs differ anyway")"))
        }
        // The plain halves, with the climbing that may explain them.
        let half = p.metres / 2, first = halfTime(p, 0..<half), second = halfTime(p, half..<(.infinity))
        if first > 0, second > 0 {
            let climb = p.profile.steps.isEmpty ? nil : (p.profile.climbed(0..<half), p.profile.climbed(half..<(.infinity)))
            out.append(Fact(label: "First half", value: EnduranceText.duration(first), detail: climb.map { "↑\(EnduranceText.height($0.0)), stops included" } ?? "stops included"))
            out.append(Fact(label: "Second half", value: EnduranceText.duration(second), detail: climb.map { "↑\(EnduranceText.height($0.1)), stops included" } ?? "stops included"))
        }
        return out
    }

    private static func halfTime(_ p: RunPieces, _ range: Range<Double>) -> Double {
        p.pieces.filter { range.contains($0.at) }.reduce(0) { $0 + $1.seconds + $1.stood }
    }

    /// Only what docs/endurance-research.md and the fuelling notes support: late in long
    /// runs muscle damage limits, descents do the most of it, and carbohydrate helps.
    private static func maybe(_ run: LongRun, _ f: Finding) -> String {
        let legs = f.most == .down ? "legs tired by the descents" : "tired legs"
        let fuel = run.carbsG.map { g in
            "You wrote down \(EnduranceText.whole(g)) g of carbs\(run.carbsGPerH.map { ", \(EnduranceText.whole($0)) an hour" } ?? "")."
        } ?? "No fuel is written down for it."
        return "That fits \(legs) or low fuel. The run alone can't say which. \(fuel)"
    }

    // MARK: the picture

    private static func ground(_ p: RunPieces) -> [Mark2D] {
        let steps = p.profile.steps, unit = DistanceUnit.current
        guard !steps.isEmpty else { return [] }
        let size = max(1, steps.count / 240)
        return stride(from: 0, to: steps.count, by: size).map { i in
            let some = steps[i..<min(steps.count, i + size)]
            return Mark2D(x: unit.far(some.reduce(0) { $0 + $1.metres } / Double(some.count)), y: unit.high(some.reduce(0) { $0 + $1.altitude } / Double(some.count)))
        }
    }

    private static func sections(_ p: RunPieces, _ along: RunPieces.Along?, _ heart: HeartSource) -> [Section] {
        let unit = DistanceUnit.current
        let spans = p.terrain()
        func usual(_ x: RunPieces.Piece) -> Double? { x.bin.flatMap { along?.slopes[$0] } }
        func ratio(_ some: [RunPieces.Piece]) -> Double? {
            var t = 0.0, u = 0.0
            for x in some where !x.isLeftOut { if let pace = usual(x) { t += x.seconds; u += pace * x.metres } }
            return u > 200 * (along?.flat ?? 1) ? t / u : nil
        }
        func beats(_ some: [RunPieces.Piece]) -> Double? {
            let n = some.reduce(0) { $0 + $1.heart.n }
            return n >= 60 ? some.reduce(0) { $0 + $1.heart.sum } / n : nil
        }
        let first = p.pieces.filter { $0.at < p.thirds.first && !$0.isLeftOut }
        let early = ratio(first), earlyHeart = beats(first)
        var metresIn: [Int: Double] = [:]
        for x in p.pieces where !x.isLeftOut { if let b = x.bin { metresIn[b, default: 0] += x.metres } }
        return spans.enumerated().map { i, span in
            let some = p.pieces.filter { span.contains($0.at) }
            // As steep somewhere else in the run, or there is nothing to hold it against.
            var own: [Int: Double] = [:], known = 0.0, all = 0.0
            for x in some where !x.isLeftOut { if let b = x.bin { own[b, default: 0] += x.metres }; all += x.metres }
            for (b, m) in own where (metresIn[b] ?? 0) - m >= 200 { known += m }
            let here = all > 0 && known >= all / 2 ? ratio(some) : nil
            let more = here.flatMap { h in early.map { 100 * (h / $0 - 1) } }
            let bpm = heart == .none ? nil : beats(some)
            let metres = some.reduce(0) { $0 + $1.metres }, moving = some.reduce(0) { $0 + $1.seconds }, stood = some.reduce(0) { $0 + $1.stood }
            let rise = p.profile.rise(span)
            let title: String
            if let rise {
                let slope = rise / (span.upperBound - span.lowerBound)
                title = slope >= 0.03 ? "Climb" : slope <= -0.03 ? "Descent" : p.profile.climbed(span) / (span.upperBound - span.lowerBound) >= 0.015 ? "Rolling" : "Flat"
            } else { title = "Part \(i + 1)" }
            let place = "\(unit.placeWord) \(unit.distanceNumber(span.lowerBound)) to \(unit.distanceNumber(min(span.upperBound, p.metres)))"
            var facts = [Fact(label: "Pace", value: metres > 0 && moving > 0 ? pace(moving / metres) : RouteTimeline.unknown,
                              detail: rise.map { "\($0 >= 0 ? "↑" : "↓")\(EnduranceText.height(abs($0)))" })]
            facts.append(Fact(label: "Hill-adjusted", value: here.flatMap { h in along.map { pace($0.flat * h) } } ?? RouteTimeline.unknown,
                              detail: here == nil ? (p.knowsSlope ? "nothing else here was as steep" : "heights unknown")
                                  : more.map { abs($0) < 1.5 ? "as in the first third" : "\(percent($0 / 100)) \($0 > 0 ? "slower" : "quicker") than the first third" }))
            if heart != .none { facts.append(Fact(label: "Heart rate", value: bpm.map { "\(EnduranceText.whole($0)) bpm" } ?? RouteTimeline.unknown, detail: heart.isStrap ? nil : "a rough guide")) }
            if stood >= 60 { facts.append(Fact(label: "Stood still", value: EnduranceText.duration(stood), detail: nil)) }
            return Section(id: i, title: title, place: place, from: unit.far(span.lowerBound), to: unit.far(min(span.upperBound, p.metres)),
                           slower: more, heart: bpm.flatMap { b in earlyHeart.map { 100 * (b / $0 - 1) } }, facts: facts)
        }
    }

    // MARK: more

    private static func rows(_ p: RunPieces, _ f: Finding, _ heart: HeartSource) -> [Row] {
        var out = f.parts.map { part in
            Row(label: Finding.word(part.slope).capitalizedFirst, early: paceNumber(part.change.early), middle: part.change.middle.map(paceNumber) ?? RouteTimeline.unknown,
                late: paceNumber(part.change.late), change: said(part.change))
        }
        guard heart.isStrap else { return out }
        if let h = p.change(.heart) {
            let moved = Int(h.late.rounded()) - Int(h.early.rounded())
            out.append(Row(label: "Heart rate", early: EnduranceText.whole(h.early), middle: h.middle.map(EnduranceText.whole) ?? RouteTimeline.unknown, late: EnduranceText.whole(h.late),
                           change: abs(moved) < 2 ? "held" : "\(abs(moved)) bpm \(moved > 0 ? "higher" : "lower")"))
        }
        if let c = p.change(.beats) {
            func n(_ v: Double) -> String { String(format: "%.2f", DistanceUnit.current.high(1 / v)) }
            let less = 1 - 1 / c.ratio
            out.append(Row(label: "Ground per beat", early: n(c.early), middle: c.middle.map(n) ?? RouteTimeline.unknown, late: n(c.late),
                           change: abs(less) < 0.015 ? "held" : "\(percent(less)) \(less > 0 ? "less" : "more")"))
        }
        return out
    }

    private static func paceNumber(_ secondsPerMetre: Double) -> String { DistanceUnit.current.paceNumber(1 / secondsPerMetre) ?? RouteTimeline.unknown }

    /// One line; the running form page has the rest. Only what clearly moved.
    private static func form(_ p: RunPieces) -> String? {
        let steps = p.change(.cadence, .flat), ground = p.change(.contact, .flat), power = p.change(.power, .flat)
        func moved(_ c: RunPieces.Change?, _ least: Double) -> RunPieces.Change? { c.flatMap { $0.isClear && abs($0.late - $0.early) >= least ? $0 : nil } }
        let parts = [
            moved(steps, 3).map { "\(EnduranceText.whole($0.early)) steps a minute became \(EnduranceText.whole($0.late))" },
            moved(ground, 6).map { "\(EnduranceText.whole($0.early)) ms on the ground became \(EnduranceText.whole($0.late))" },
            moved(power, max(5, (power?.early ?? 0) * 0.05)).map { "\(EnduranceText.whole($0.early)) W became \(EnduranceText.whole($0.late))" },
        ].compactMap { $0 }
        if !parts.isEmpty { return "Running on the flat, \(parts.joined(separator: ", ")), early to late." }
        let held = [steps.map { _ in "steps" }, ground.map { _ in "ground contact" }, power.map { _ in "power" }].compactMap { $0 }
        return held.isEmpty ? nil : "Running on the flat, \(held.joined(separator: ", ")) hardly changed from early to late."
    }

    /// A plain difference, not a "should have".
    private static func lost(_ p: RunPieces) -> Fact? {
        var early: [Int: (t: Double, m: Double)] = [:]
        for x in p.pieces where !x.isLeftOut && x.at < p.thirds.first {
            guard let b = x.bin else { continue }
            early[b, default: (0, 0)].t += x.seconds
            early[b, default: (0, 0)].m += x.metres
        }
        var more = 0.0, metres = 0.0, after = 0.0
        for x in p.pieces where x.at >= p.thirds.first {
            after += x.metres
            guard let b = x.bin, let e = early[b], e.m >= 100 else { continue }
            more += x.seconds - x.metres * e.t / e.m
            metres += x.metres
        }
        guard more >= 60, metres >= after / 2 else { return nil }
        return Fact(label: "Later on, against your early pace at like slopes", value: "\(EnduranceText.duration(more)) more",
                    detail: "over the \(EnduranceText.distance(metres)) that can be compared")
    }

    private static func beside(_ this: RunStorySummary, _ past: [RunStorySummary], _ isStrap: Bool, _ zone: TimeZone) -> ([Beside], [WeekText]) {
        let all = past.filter { $0.id != this.id }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) } + [this]
        guard all.count >= 3 else { return ([], []) }
        func made(_ title: String, _ value: (RunStorySummary) -> Double?, _ text: (Double) -> String) -> Beside? {
            let dots = all.enumerated().compactMap { i, r in value(r).map { Beside.Dot(id: r.id, index: i, value: $0 * 100, isThis: r.id == this.id) } }
            let older = dots.filter { !$0.isThis }.map { $0.value / 100 }
            guard older.count >= 2, let mine = dots.first(where: \.isThis) else { return nil }
            let low = text(older.min()!), high = text(older.max()!)
            return Beside(title: title, dots: dots, line: "This run \(text(mine.value / 100)). The \(older.count) before it \(low == high ? low : "\(low) to \(high)").")
        }
        func slower(_ share: Double) -> String { abs(share) < 0.005 ? "no change" : "\(percent(share)) \(share > 0 ? "slower" : "quicker")" }
        func less(_ share: Double) -> String { abs(share) < 0.005 ? "no change" : "\(percent(share)) \(share > 0 ? "less" : "more")" }
        let charts = [
            made("Late against early", { $0.all.map { $0 - 1 } }, slower),
            made("Downhill, late against early", { $0.down.map { $0 - 1 } }, slower),
            made("Time stood still", { $0.stood / max(1, $0.seconds) }, percent),
            // Strap runs beside strap runs, and never another's.
            isStrap ? made("Ground per heartbeat, late against early", { $0.hasStrap || $0.id == this.id ? $0.perBeat : nil }, less) : nil,
        ].compactMap { $0 }
        guard !charts.isEmpty else { return ([], []) }
        let list = all.enumerated().reversed().map { i, r in
            let day = Dates.instant(r.startedAt).map { Dates.shortDay(Dates.localDate($0, zone)) } ?? ""
            return WeekText(monday: i, title: "\(day) · \(EnduranceText.distance(r.metres))\(r.id == this.id ? " · this run" : "")",
                            text: [r.all.map { "late \(slower($0 - 1))" } ?? "not comparable", r.down.map { "downhill \(slower($0 - 1))" }, "stood still \(EnduranceText.duration(r.stood))"]
                                .compactMap { $0 }.joined(separator: " · "))
        }
        return (charts, list)
    }
}

// MARK: Terrain

extension GradeProfile {
    /// The altitude nearest to a distance, evened out over the 100 m around it.
    private func level(at metres: Double) -> Double? {
        var low = 0, high = steps.count
        while low < high {
            let mid = (low + high) / 2
            if steps[mid].metres < metres - Self.reach { low = mid + 1 } else { high = mid }
        }
        var sum = 0.0, n = 0.0
        while low < steps.count, steps[low].metres <= metres + Self.reach {
            sum += steps[low].altitude
            n += 1
            low += 1
        }
        return n > 0 ? sum / n : nil
    }

    /// From one end to the other.
    func rise(_ span: Range<Double>) -> Double? {
        guard let first = steps.first, let last = steps.last, let a = level(at: max(span.lowerBound, first.metres)), let b = level(at: min(span.upperBound, last.metres)) else { return nil }
        return b - a
    }

    /// All the ups, those of three metres and more.
    func climbed(_ span: Range<Double>) -> Double {
        var up = 0.0, low = Double.infinity, high = -Double.infinity
        for s in steps where span.contains(s.metres) {
            if high - s.altitude >= 3 || s.altitude < low, high - low >= 3 || s.altitude < low {
                if high - low >= 3 { up += high - low }
                (low, high) = (s.altitude, s.altitude)
            }
            high = max(high, s.altitude)
            low = min(low, s.altitude)
        }
        return up + (high - low >= 3 ? high - low : 0)
    }
}

extension RunPieces {
    /// The run in 6 to 14 pieces that the ground itself makes: neighbours are joined
    /// while one straight slope still fits both. None is longer than a fifth of the run,
    /// or a long flat one would hide where it turned.
    func terrain() -> [Range<Double>] {
        let whole = metres, levels = 96
        func equal(_ n: Int) -> [Range<Double>] { (0..<n).map { whole * Double($0) / Double(n)..<whole * Double($0 + 1) / Double(n) } }
        guard let first = profile.steps.first, let last = profile.steps.last, last.metres - first.metres > whole / 2 else { return equal(8) }

        // The ground at even distances, with sums that give any straight line's misfit at once.
        var x: [Double] = [], y: [Double] = [], s = 0
        for i in 0...levels * 4 {
            let m = whole * Double(i) / Double(levels * 4)
            while s + 1 < profile.steps.count, profile.steps[s + 1].metres <= m { s += 1 }
            x.append(m)
            y.append(profile.steps[s].altitude)
        }
        var sums = [(x: 0.0, y: 0.0, xx: 0.0, xy: 0.0, yy: 0.0)]
        let y0 = y[0]
        for i in x.indices {
            let l = sums[i], a = x[i] / 1_000, b = y[i] - y0
            sums.append((l.x + a, l.y + b, l.xx + a * a, l.xy + a * b, l.yy + b * b))
        }
        func misfit(_ a: Int, _ b: Int) -> Double {
            let n = Double(b - a + 1), p = sums[a], q = sums[b + 1]
            let sx = q.x - p.x, sy = q.y - p.y, xx = q.xx - p.xx - sx * sx / n, xy = q.xy - p.xy - sx * sy / n, yy = q.yy - p.yy - sy * sy / n
            return max(0, xx > 0 ? yy - xy * xy / xx : yy)
        }
        var cuts = (0...24).map { $0 * levels / 6 }
        while cuts.count - 1 > 6 {
            var best: (i: Int, cost: Double)?
            for i in 1..<(cuts.count - 1) where x[cuts[i + 1]] - x[cuts[i - 1]] <= whole / 5 + 1 {
                let cost = misfit(cuts[i - 1], cuts[i + 1]) - misfit(cuts[i - 1], cuts[i]) - misfit(cuts[i], cuts[i + 1])
                if cost < best?.cost ?? .infinity { best = (i, cost) }
            }
            // Ten metres off the straight line, on average, is a slope of its own.
            guard let best, cuts.count - 1 > 14 || best.cost < 100 * Double(cuts[best.i + 1] - cuts[best.i - 1]) else { break }
            cuts.remove(at: best.i)
        }
        return zip(cuts, cuts.dropFirst()).map { x[$0]..<x[$1] }
    }
}
