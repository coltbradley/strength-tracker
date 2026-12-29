// The Strength page: each main lift now, against some weeks ago and against its
// own best; push beside pull and squat beside hinge; and rest (StrengthPacing.swift).
// Estimates and counts are the server's. What is decided here is when a change
// is big enough to put into words: `LiftMove`, for this page and a block's report.

import Foundation
import StrengthCore
import StrengthReads

/// Whether a lift moved. Up and down are the app's own 5% (`v_primary_lift_trend`),
/// which the coach says too, and more than the lift swings by itself.
public enum LiftMove: Equatable, Sendable {
    case up, down
    /// Real, by its own swings, but under 5%.
    case small
    /// No more than it swings from one time to the next.
    case same
    case unknown

    static let band = 0.05

    public var isSaid: Bool { self == .up || self == .down }

    /// How far one best set lies from the lift's level, as a share of it: from
    /// the middle step between neighbours, so steady progress hardly counts.
    static func swing(_ values: [Double]) -> Double? {
        let steps = zip(values, values.dropFirst()).filter { $0.0 > 0 }.map { abs($0.1 / $0.0 - 1) }
        // Under five steps is a guess. 1% is about one plate on a heavy lift.
        return steps.count < 5 ? nil : max(0.01, SideBySide.median(steps) / 0.954)
    }

    /// The middle of `n` bests is surer than one of them.
    private static func spread(_ n: Int) -> Double { n >= 3 ? 0.45 : n == 2 ? 0.5 : 1 }

    static func judge(from: Double?, of n: Int, to: Double?, of m: Int, swing: Double?) -> LiftMove {
        guard let from, let to, let swing, from > 0, n > 0, m > 0 else { return .unknown }
        let change = to / from - 1
        if abs(change) <= 2 * swing * (spread(n) + spread(m)).squareRoot() { return .same }
        // Exactly 5% is still steady, as in the view.
        return change > band + 1e-9 ? .up : change < -band - 1e-9 ? .down : .small
    }

    /// "Up 6 kg since mid-September", "About the same as in mid-September".
    /// Without `since`, what surrounds it says when.
    static func words(_ move: LiftMove, from: Double?, to: Double?, since: String? = nil, unit: LoadUnit) -> String? {
        guard let from, let to else { return nil }
        let by = difference(from, to, unit), signed = (to < from ? "−" : "+") + by
        let when = since.map { " since \($0)" } ?? ""
        switch move {
        case .up: return "Up \(by)\(when)"
        case .down: return "Down \(by)\(when)"
        case .small: return signed + when
        case .same: return abs(to / from - 1) > band ? "\(signed)\(when), but it often swings that much" : "About the same" + (since.map { " as in \($0)" } ?? "")
        case .unknown: return nil
        }
    }

    /// Between the two figures as they are shown, so the page never contradicts itself.
    static func difference(_ a: Double, _ b: Double, _ unit: LoadUnit) -> String {
        func shown(_ kg: Double) -> Double { DisplayLoad.displayLoadNumber(kg, unit) }
        return DisplayLoad.formatTyped(abs(shown(b) - shown(a)), unit)
    }

    /// "Up over 3 months: Back Squat. Down over 3 months: Bench Press."; nil when
    /// nothing can be said to have moved. Without `over`, what surrounds it says when.
    static func lead(_ moves: [(name: String, move: LiftMove)], over: String? = nil) -> String? {
        let time = over.map { " over \($0)" } ?? ""
        let said = [("Up", LiftMove.up), ("Down", .down)].compactMap { word, move -> String? in
            let names = moves.filter { $0.move == move }.map(\.name)
            return names.isEmpty ? nil : "\(word)\(time): \(TrendsText.list(names, shown: 5))."
        }
        if !said.isEmpty { return said.joined(separator: " ") }
        return moves.contains { $0.move != .unknown } ? "No big change in any lift\(time)." : nil
    }
}

// MARK: Main lifts

public struct MainLifts: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// "150 kg", from the newest session, as on the lift's own page.
        public var value: String
        /// "Up 6 kg since mid-September".
        public var change: String
        public var isSaid: Bool
        /// "Best 158 kg"; "Your best".
        public var best: String?
        /// The chosen weeks; every lift drawn to one scale.
        public var line: [DrawnPoint]
        /// Where the best stands in the same drawing.
        public var bestAt: Double?
        public var spoken: String { [name, value, change, best].compactMap { $0 }.joined(separator: ". ") }
    }
    public var lead: String?
    public var rows: [Row]
    public var hasLines: Bool { rows.contains { !$0.line.isEmpty } }
    /// All of it in a line, for a closed card.
    public var line: String { lead ?? (rows.isEmpty ? Self.empty : rows.map { "\($0.name) \($0.value)" }.joined(separator: " · ")) }

    public static let title = "Main lifts"
    public static let about = "Estimated max from your newest session, from sets of 1 to 8 reps."
    public static let empty = "No main lifts yet. They come from the main lifts in your plan, or the ones you train most in sets of 1 to 8."
    public static let counted = [
        "Each comparison is between the middle of three weeks' best sets, now and then, so one good or bad day doesn't decide it.",
        "“Up” or “down” takes more than 5% and more than that lift usually swings from week to week.",
        "The lines share one scale: the same height is the same percentage.",
    ]

    /// All there is of the lifts: the best can be from any year.
    public static func window(_ today: String) -> TrendWindow { .ending(today, weeks: 1040) }

    /// One answer for Trends and the Strength page: both pass the range chosen for either.
    public static func build(_ d: StrengthPanelData, range: LookBack, unit: LoadUnit) -> MainLifts {
        let weeks = range.weeks
        let today = d.window.today, now = Dates.weekStart(today).flatMap(Dates.dayNumber) ?? 0, from = now - 7 * weeks
        let by = Dictionary(grouping: d.weeks, by: \.exerciseId)
        let sessions = Dictionary(grouping: d.newest ?? [], by: \.exerciseId).compactMapValues { all in all.max { $0.performedAt < $1.performedAt }?.bestE1rmKg }
        struct Drawn { var row: Row; var series: [(day: Int, value: Double)]; var move: LiftMove }
        let all = d.lifts.map { lift -> Drawn in
            guard lift.chart == "e1rm" else { return Drawn(row: fixed(lift, d.fixed, from, today, unit), series: [], move: .unknown) }
            let known = (by[lift.exerciseId] ?? []).compactMap { r in
                Dates.dayNumber(r.weekStart).flatMap { day in r.bestE1rmKg.map { (day: day, kg: $0, row: r) } }
            }.sorted { $0.day < $1.day }
            guard let last = known.last, let best = known.max(by: { $0.kg < $1.kg }) else {
                return Drawn(row: Row(id: lift.exerciseId, name: lift.exerciseName, value: "No estimate", change: "No sets of 1 to 8 reps with weight", isSaid: false, line: []),
                             series: [], move: .unknown)
            }
            // Without its sessions (an older saved copy), the best of the newest week.
            let newest = sessions[lift.exerciseId] ?? last.kg, top = max(best.kg, newest)
            // The view's own comparison, with the chosen weeks in place of its four.
            let then = known.last { $0.day <= last.day - 7 * weeks }
            let isOld = now - last.day >= 28
            let a = then.flatMap { $0.row.medianPoints >= 3 ? $0.row.medianE1rmKg : nil }, b = last.row.medianPoints >= 3 ? last.row.medianE1rmKg : nil
            let move = isOld ? .unknown : LiftMove.judge(from: a, of: 3, to: b, of: 3, swing: LiftMove.swing(known.filter { $0.day > now - 7 * 26 }.map(\.kg)))
            let since = then.map { TrendsText.partOfMonth($0.row.weekStart, today: today) }
            let change = isOld ? "Last in \(TrendsText.partOfMonth(last.row.weekStart, today: today))"
                : LiftMove.words(move, from: a, to: b, since: since, unit: unit) ?? "Too few weeks to compare"
            let row = Row(id: lift.exerciseId, name: lift.exerciseName, value: DisplayLoad.formatLoadWithUnit(newest, unit), change: change, isSaid: move.isSaid,
                          best: newest >= top ? "Your best" : "Best \(DisplayLoad.formatLoadWithUnit(top, unit))", line: [])
            var shown = known.filter { $0.day >= from }.map { (day: $0.day, value: $0.kg) }
            // One week alone at the start, before a gap, is no line: it looked like a stray full stop.
            if shown.count > 2, shown[1].day - shown[0].day > 7, zip(shown, shown.dropFirst()).contains(where: { $1.day - $0.day <= 7 }) { shown.removeFirst() }
            // The best goes last, only to share the scale.
            return Drawn(row: row, series: shown.count > 1 ? shown + [(day: now, value: top)] : [], move: move)
        }
        let lines = LiftRow.draw(all.map(\.series), from: from, to: now)
        let rows = zip(all, lines).map { drawn, line -> Row in
            var row = drawn.row
            guard let best = line.last else { return row }
            row.bestAt = best.y
            // Broken where a week is missing.
            var stretch = 0
            row.line = line.dropLast().enumerated().map { i, p in
                if i > 0, drawn.series[i].day - drawn.series[i - 1].day > 7 { stretch += 1 }
                return DrawnPoint(id: p.id, x: p.x, y: p.y, stretch: stretch)
            }
            return row
        }
        return MainLifts(lead: LiftMove.lead(all.map { ($0.row.name, $0.move) }, over: range.title), rows: rows)
    }

    /// A lift without an estimate: the most reps or seconds at the weight it is done at.
    private static func fixed(_ lift: PrimaryLift, _ all: [BenchmarkPoint], _ from: Int, _ today: String, _ unit: LoadUnit) -> Row {
        let points = all.filter { $0.exerciseId == lift.exerciseId && $0.kind == lift.fixedKind && $0.loadKg == lift.fixedLoadKg }
        let recent = points.filter { (Dates.dayNumber($0.localDate) ?? 0) >= from }
        guard let row = OneWeight.series(recent, name: lift.exerciseName, today, unit) else {
            return Row(id: lift.exerciseId, name: lift.exerciseName, value: "No sets", change: "None at its usual weight in this time", isSaid: false, line: [])
        }
        let best = points.max { ($0.bestValue ?? 0) < ($1.bestValue ?? 0) }, last = recent.max { ($0.localDate, $0.bestValue ?? 0) < ($1.localDate, $1.bestValue ?? 0) }
        let words = best.flatMap { OneWeight.series([$0], name: "", today, unit)?.value }
        return Row(id: lift.exerciseId, name: lift.exerciseName, value: row.value,
                   change: [row.status, row.was.map { "was \($0)" }].compactMap { $0 }.joined(separator: " · "), isSaid: false,
                   best: (best?.bestValue ?? 0) <= (last?.bestValue ?? 0) ? "Your best" : words.map { "Best \($0)" }, line: [])
    }
}

// MARK: Balance

/// Two kinds of work beside each other, and beside the person's own earlier
/// weeks. No ideal is known for either pair, so none is named.
public struct SetBalance: Equatable, Sendable {
    public struct Half: Equatable, Sendable {
        /// "Push".
        public var name: String
        /// "14 sets".
        public var now: String
        /// "usually 9 to 13".
        public var usual: String?
    }
    public struct Week: Identifiable, Equatable, Sendable {
        /// Its Monday.
        public var id: Int
        /// 0 to 1 of the tallest bar of either pair.
        public var over: Double
        public var under: Double
        /// In the weeks chosen; the others are the usual.
        public var isRecent: Bool
    }
    public struct Pair: Identifiable, Equatable, Sendable {
        public var id: String
        public var sentence: String
        public var isSaid: Bool
        public var first: Half
        public var second: Half
        public var weeks: [Week]
        public var spoken: String {
            [sentence, "\(first.name) \(first.now) a week", first.usual, "\(second.name) \(second.now) a week", second.usual].compactMap { $0 }.joined(separator: ". ")
        }
    }
    public var pairs: [Pair]

    public static let title = "Balance"
    public static let about = "Sets in a typical week, beside your own earlier weeks. Nobody knows one right balance."
    public static let empty = "This needs three weeks of lifting in this time, and six before it."
    public static let counted = [
        "Working sets of the last 26 weeks, sorted by the movement: a row, a pull-up or a curl is a pull, a press or a dip is a push. Holds, and one-leg, calf and core work are in neither.",
        "“Usually” is the weeks before the ones you chose, without the highest and the lowest. This week waits until it is over, and weeks without lifting are left out.",
        "Left and right can't be shown: a set is logged without saying which side it was.",
    ]
    static let weeks = 26

    public static func window(_ today: String) -> TrendWindow { .ending(today, weeks: weeks) }

    public static func build(_ d: PatternSetsData, weeks: Int) -> SetBalance? {
        guard let now = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber) else { return nil }
        var sets: [Int: [String: Int]] = [:]
        for row in d.weeks { if let day = Dates.dayNumber(row.weekStart), day < now { sets[day, default: [:]][row.pattern, default: 0] += row.workingSets } }
        let all = sets.filter { $0.value.values.reduce(0, +) > 0 }.sorted { $0.key < $1.key }
        let recent = all.filter { $0.key >= now - 7 * weeks }, before = all.filter { $0.key < now - 7 * weeks }
        guard recent.count >= 3, before.count >= 6 else { return nil }
        let kinds = [("push", "Push", "pull", "Pull"), ("squat", "Squat", "hinge", "Hinge")]
        let top = Double(max(1, all.flatMap { w in kinds.flatMap { [w.value[$0.0] ?? 0, w.value[$0.2] ?? 0] } }.max() ?? 1))
        let pairs = kinds.compactMap { a, first, b, second -> Pair? in
            func counts(_ of: [(key: Int, value: [String: Int])], _ p: String) -> [Double] { of.map { Double($0.value[p] ?? 0) } }
            guard all.contains(where: { ($0.value[a] ?? 0) + ($0.value[b] ?? 0) > 0 }) else { return nil }
            let lean = SideBySide.median(zip(counts(recent, a), counts(recent, b)).map { $0 - $1 })
            let usual = usually(zip(counts(before, a), counts(before, b)).map { $0 - $1 })
            // Past the usual, and by more than one set more or less makes.
            let isUp = lean >= usual.upperBound + 2, isDown = lean <= usual.lowerBound - 2
            func half(_ p: String, _ name: String) -> Half {
                let range = usually(counts(before, p)), low = Int(range.lowerBound), high = Int(range.upperBound)
                return Half(name: name, now: TrendsText.short(SideBySide.median(counts(recent, p))) + " sets", usual: "usually \(low == high ? "\(low)" : "\(low) to \(high)")")
            }
            return Pair(id: a, sentence: isUp ? "More \(a) beside \(b) than is usual for you" : isDown ? "More \(b) beside \(a) than is usual for you" : "\(first) and \(b): as usual for you",
                        isSaid: isUp || isDown, first: half(a, first), second: half(b, second),
                        weeks: all.map { Week(id: $0.key, over: Double($0.value[a] ?? 0) / top, under: Double($0.value[b] ?? 0) / top, isRecent: $0.key >= now - 7 * weeks) })
        }
        guard !pairs.isEmpty else { return nil }
        return SetBalance(pairs: pairs)
    }

    /// The weeks without the highest and the lowest.
    static func usually(_ values: [Double]) -> ClosedRange<Double> {
        let s = values.sorted()
        guard s.count > 2 else { return (s.first ?? 0)...(s.last ?? 0) }
        return s[1]...s[s.count - 2]
    }
}
