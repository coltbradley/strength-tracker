// The load chart (training-picture spec 3.4). Weekly bars, the athlete's usual
// range behind them, and the 6-week and 7-day lines, all from the server's
// views. Never drawn or worded: the gap between the lines, a ratio, a zone, or
// rated and estimated load as one figure.

import Foundation
import StrengthReads

public struct LoadTrendModel: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable, Identifiable {
        case lift, run, other, estimate
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .lift: "Lifting"
            case .run: "Running"
            case .other: "Other"
            case .estimate: "Estimate for unrated"
            }
        }
    }
    /// One block of a week's bar, already stacked.
    public struct Segment: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var part: Part
        public var low: Double
        public var high: Double
        public var id: String { "\(monday)-\(part.rawValue)" }
    }
    public enum Line: String, CaseIterable, Sendable { case sixWeek, sevenDay }
    public struct LinePoint: Equatable, Sendable, Identifiable {
        public var line: Line
        public var day: Int
        /// Load per week.
        public var value: Double
        /// False where fewer sessions were rated than the line needs: dashed.
        public var solid: Bool
        /// Points of one unbroken stroke share a stretch.
        public var stretch: Int
        public var id: String { "\(line.rawValue)-\(stretch)-\(day)" }
    }
    public struct Gap: Equatable, Sendable, Identifiable {
        public var from: Int
        public var to: Int
        /// "26-day gap".
        public var label: String
        public var text: String
        public var id: Int { from }
    }

    public var axis: WeekAxis
    public var segments: [Segment]
    public var bands: [WeekBand]
    public var lines: [LinePoint]
    public var gaps: [Gap]
    /// Weeks with sessions but no load to draw. Marked, never a zero bar.
    public var unknown: [Int]
    /// Weeks whose bar leaves a session out. Marked "+".
    public var floors: [Int]
    /// The week still running, if it is in the span.
    public var partial: Int?
    /// The parts that appear, bottom to top.
    public var parts: [Part]
    public var headline: String
    public var notes: [String]
    /// Newest first.
    public var weeks: [WeekText]
    public var spoken: String

    public static let explainer = "This is how much you've trained, smoothed. It isn't fitness, and it can't tell you you're ready. Use it to see whether you're building, holding or backing off."
    public static let formula = "Training load is a session's minutes times the effort (RPE) you gave it. A session you did not rate is left out, or estimated from how hard your recent ones were and shown apart."
    public static let formulaInShort = "Minutes times the effort (RPE) you gave them"
    public static let empty = "No finished sessions in this window."

    /// nil when there is nothing in the window.
    public static func build(_ d: LoadTrendData) -> LoadTrendModel? {
        let axis = WeekAxis(d.window)
        let weeks = d.weeks.compactMap { w in Dates.dayNumber(w.weekStart).map { (monday: $0, row: w) } }
            .filter { axis.mondays.contains($0.monday) }
            .sorted { $0.monday < $1.monday }
        guard weeks.contains(where: { $0.row.sessions + $0.row.withheldSessions > 0 }), let last = weeks.last else { return nil }

        var side: [String: Double] = [:]
        for s in d.sides { side[s.weekStart + s.modality] = s.loadAu }
        var segments: [Segment] = []
        for (monday, w) in weeks {
            var top = 0.0
            let parts: [(Part, Double?)] = [
                (.lift, side[w.weekStart + "strength"]), (.run, side[w.weekStart + "running"]),
                (.other, side[w.weekStart + "other"]), (.estimate, w.loadAuEst),
            ]
            for case let (part, value?) in parts where value > 0 {
                segments.append(Segment(monday: monday, part: part, low: top, high: top + value))
                top += value
            }
        }
        let drawn = Set(segments.map(\.monday))
        let gaps = gaps(d.days)
        let texts = weeks.map { WeekText(monday: $0.monday, title: title($0.monday, $0.row, d.window.today), text: text($0.row)) }
        var notes: [String] = gaps.map(\.text)
        if weeks.contains(where: { $0.row.withheldSessions > 0 }) {
            notes.append("Some sessions come from a source whose load is not counted here. Their weeks say how many.")
        }
        if d.days.contains(where: { !$0.coverage42dMet || !$0.coverage7dMet }) {
            notes.append("A line is dashed where too few of its sessions were rated.")
        }
        let present = Part.allCases.filter { p in segments.contains { $0.part == p } }
        return LoadTrendModel(
            axis: axis, segments: segments,
            bands: weeks.compactMap { monday, w in
                guard let low = w.usualMinAu, let high = w.usualMaxAu else { return nil }
                return WeekBand(monday: monday, low: low, high: high, median: w.usualMedianAu)
            },
            lines: Line.allCases.flatMap { line($0, d.days) }, gaps: gaps,
            unknown: weeks.filter { $0.row.sessions + $0.row.withheldSessions > 0 && !drawn.contains($0.monday) && $0.row.loadAu == nil }.map(\.monday),
            floors: weeks.filter { drawn.contains($0.monday) && ($0.row.withheldSessions > 0 || $0.row.sessions > $0.row.ratedSessions + $0.row.estimatedSessions) }.map(\.monday),
            partial: weeks.first { $0.row.inProgress }?.monday, parts: present,
            headline: "\(texts.last!.title): \(texts.last!.text)", notes: notes, weeks: texts.reversed(),
            spoken: "Weekly training load over \(TrendsText.count(d.window.weeks, "week")), with your usual range and two smoothed lines. \(title(last.monday, last.row, d.window.today)): \(text(last.row)). Each week is listed under the chart."
        )
    }

    static func title(_ monday: Int, _ w: LoadWeek, _ today: String) -> String {
        TrendsText.week(monday, partialTo: w.inProgress ? today : nil)
    }

    /// "Training load 1,640, plus about 210 estimated · 6 of 7 sessions rated ·
    /// your usual week 1,500 to 2,100, from 6 weeks".
    static func text(_ w: LoadWeek) -> String {
        var out: [String] = []
        if w.sessions == 0 {
            out.append(w.withheldSessions == 0 ? "no sessions" : "no session whose load counts here")
        } else {
            let figures = [w.loadAu.map { EnduranceText.whole($0) }, w.loadAuEst.map { "about \(EnduranceText.whole($0)) estimated" }].compactMap { $0 }
            out.append("training load \(figures.isEmpty ? "unknown" : figures.joined(separator: ", plus "))")
            out.append("\(w.ratedSessions) of \(TrendsText.count(w.sessions, "session")) rated")
            let unknown = w.sessions - w.ratedSessions - w.estimatedSessions
            if unknown > 0 { out.append("\(unknown) unrated with no estimate, so there was more than this") }
        }
        if w.withheldSessions > 0 { out.append("\(w.withheldSessions) more not counted because of where \(w.withheldSessions == 1 ? "it" : "they") came from") }
        if !w.coverageMet {
            out.append("too few sessions rated to compare with your usual")
        } else if let low = w.usualMinAu, let high = w.usualMaxAu {
            out.append("your usual \(w.inProgress ? "full " : "")week \(TrendsText.range(low, high)), from \(TrendsText.count(w.usualWeeks, "week"))")
        } else {
            out.append("no usual range yet, only \(TrendsText.count(w.usualWeeks, "rated week"))")
        }
        return out.joined(separator: " · ")
    }

    /// The server's daily value per week, as spec 3.4 plots it. A missing
    /// day breaks the line; so does a change between solid and dashed.
    static func line(_ line: Line, _ days: [LoadDay]) -> [LinePoint] {
        var out: [LinePoint] = [], stretch = 0
        for d in days {
            guard let day = Dates.dayNumber(d.localDate), let v = line == .sixWeek ? d.au42PerDay : d.au7PerDay else { continue }
            let solid = line == .sixWeek ? d.coverage42dMet : d.coverage7dMet
            if let last = out.last {
                if last.day != day - 1 {
                    stretch += 1
                } else if last.solid != solid {
                    stretch += 1
                    // The new stroke starts where the old one ended.
                    out.append(LinePoint(line: line, day: last.day, value: last.value, solid: solid, stretch: stretch))
                }
            }
            out.append(LinePoint(line: line, day: day, value: v * 7, solid: solid, stretch: stretch))
        }
        return out
    }

    /// Stretches of 14 or more days without a session of any kind, read off the
    /// server's own 7-day session count: it is zero from the 7th empty day.
    static func gaps(_ days: [LoadDay]) -> [Gap] {
        let dated = days.compactMap { d in Dates.dayNumber(d.localDate).map { (day: $0, empty: d.sessions7d + d.withheldSessions7d == 0) } }
        var out: [Gap] = [], start: Int?
        func close(_ end: Int) {
            defer { start = nil }
            guard let start else { return }
            let cut = start == dated.first?.day
            // Empty since six days before the count reached zero. Already zero on
            // the first day read: it began earlier than is known here.
            let from = start - 6, days = end - from + 1
            guard days >= 14 else { return }
            let label = cut ? "gap of \(days)+ days" : "\(days)-day gap"
            out.append(Gap(from: max(from, dated[0].day), to: end, label: label,
                           text: "\(cut ? "Gap of \(days) or more days" : "\(days)-day gap") to \(Dates.shortDay(Dates.day(fromNumber: end))): tendons and bone recover more slowly than this line suggests."))
        }
        for (i, d) in dated.enumerated() {
            if d.empty {
                if start == nil { start = d.day }
            } else if i > 0 {
                close(dated[i - 1].day)
            }
        }
        if let last = dated.last { close(last.day) }
        return out
    }
}
