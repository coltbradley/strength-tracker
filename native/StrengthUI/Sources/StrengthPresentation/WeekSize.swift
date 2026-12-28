// "How big was the week?": the last full week in words, twelve weeks of bars
// over the athlete's usual range, and what was lifted. The range is the
// server's and is only used where the view says the week's coverage is met.
// Lines, medians and estimates are in the longer view under it (LoadTrend).

import Foundation
import StrengthCore
import StrengthReads

public struct WeekSizeModel: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable, Identifiable {
        case lift, run, other
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .lift: "Lifting"
            case .run: "Running"
            case .other: "Other"
            }
        }
    }
    public struct Segment: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var part: Part
        public var low: Double
        public var high: Double
        /// The week still running: drawn faint.
        public var soFar: Bool
        public var id: String { "\(monday)-\(part.rawValue)" }
    }

    public var axis: WeekAxis
    public var segments: [Segment]
    public var bands: [WeekBand]
    /// Sessions, but no load to draw: "?", never a zero bar.
    public var unknown: [Int]
    public var parts: [Part]
    /// Every week of the chart, for a finger on it.
    public var weeks: [WeekText]
    public var sentence: String
    public var spoken: String

    public static let span = 12
    public static let empty = "No finished sessions in the last 12 weeks."

    public static func build(_ d: LoadTrendData) -> WeekSizeModel? {
        let axis = WeekAxis(d.window)
        let weeks = d.weeks.compactMap { w in Dates.dayNumber(w.weekStart).map { (monday: $0, row: w) } }
            .filter { axis.mondays.contains($0.monday) }.sorted { $0.monday < $1.monday }
        guard weeks.contains(where: { $0.row.sessions + $0.row.withheldSessions > 0 }) else { return nil }
        let sides = Dictionary(d.sides.map { ($0.weekStart + $0.modality, $0) }, uniquingKeysWith: { a, _ in a })
        var segments: [Segment] = []
        for (monday, w) in weeks {
            var top = 0.0
            for (part, name) in [(Part.lift, "strength"), (.run, "running"), (.other, "other")] {
                guard let side = sides[w.weekStart + name] else { continue }
                // The bar's full height, rated and estimated, is what the range is made of.
                let height = (side.loadAu ?? 0) + (side.loadAuEst ?? 0)
                guard height > 0 else { continue }
                segments.append(Segment(monday: monday, part: part, low: top, high: top + height, soFar: w.inProgress))
                top += height
            }
        }
        let drawn = Set(segments.map(\.monday))
        let said = sentence(weeks.last { !$0.row.inProgress }?.row)
        return WeekSizeModel(
            axis: axis, segments: segments,
            bands: weeks.compactMap { monday, w in
                guard let low = w.usualMinAu, let high = w.usualMaxAu else { return nil }
                return WeekBand(monday: monday, low: low, high: high)
            },
            unknown: weeks.filter { $0.row.sessions + $0.row.withheldSessions > 0 && !drawn.contains($0.monday) }.map(\.monday),
            parts: Part.allCases.filter { p in segments.contains { $0.part == p } },
            weeks: axis.mondays.map { monday in
                let row = weeks.first { $0.monday == monday }?.row
                return WeekText(monday: monday, title: TrendsText.week(monday, partialTo: row?.inProgress == true ? d.window.today : nil),
                                text: row.map { words($0, segments.filter { $0.monday == monday }) } ?? "nothing logged")
            },
            sentence: said,
            spoken: "Training load of the last \(d.window.weeks) weeks, lifting and running, over your usual range. \(said) Each week is listed under The longer view."
        )
    }

    /// "training load 790 (lifting 500, running 290)". Short: it takes the
    /// sentence's place under a finger.
    static func words(_ w: LoadWeek, _ parts: [Segment]) -> String {
        guard w.sessions + w.withheldSessions > 0 else { return "no sessions" }
        let left = w.sessions - w.ratedSessions - w.estimatedSessions + w.withheldSessions
        let out = left > 0 ? " · \(TrendsText.count(left, "session")) left out" : ""
        guard let top = parts.last?.high else { return "training load unknown" + out }
        let each = parts.map { "\($0.part.label.lowercased()) \(EnduranceText.whole($0.high - $0.low))" }.joined(separator: ", ")
        let total = "training load \(w.loadAuEst ?? 0 > 0 ? "about " : "")\(EnduranceText.whole(top))"
        return total + (parts.count > 1 ? " (\(each))" : ", all \(parts[0].part.label.lowercased())") + out
    }

    static func sentence(_ week: LoadWeek?) -> String {
        guard let w = week else { return "Your first full week is still running." }
        guard w.sessions + w.withheldSessions > 0 else { return "No sessions last week." }
        guard w.coverageMet else { return "Too few of last week's sessions have an effort rating to compare it with your usual." }
        guard let low = w.usualMinAu, let high = w.usualMaxAu else { return "Last week has no usual range to stand beside yet: that needs more rated weeks." }
        let height = (w.loadAu ?? 0) + (w.loadAuEst ?? 0)
        let place = height < low ? "below" : height > high ? "above" : "inside"
        var out = "Last week was \(place) your usual range, from \(TrendsText.count(w.usualWeeks, "week"))."
        let left = w.sessions - w.ratedSessions - w.estimatedSessions + w.withheldSessions
        if left > 0 {
            out += " \(TrendsText.count(left, "session")) \(left == 1 ? "is" : "are") left out, so it was bigger than drawn."
        } else if w.estimatedSessions > 0 {
            out += " Part of it is estimated."
        }
        return out
    }
}

/// What was lifted, from `v_weekly_summary`. Its own read, so the lifting side
/// never waits on the running one.
public enum LiftedText {
    /// "54 working sets · 18,400 kg moved last week", the last full one.
    public static func lastWeek(_ d: LiftingData, unit: LoadUnit) -> String {
        let last = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber).map { Dates.day(fromNumber: $0 - 7) }
        guard let w = d.weeks.first(where: { $0.weekStart == last }), w.workingSets > 0 else { return "No working sets last week" }
        return line(sets: w.workingSets, kg: w.tonnageKg, unit) + " last week"
    }

    static func line(sets: Int, kg: Double?, _ unit: LoadUnit) -> String {
        [TrendsText.count(sets, "working set"), kg.flatMap { $0 > 0 ? "\(TrendsText.moved($0, unit)) moved" : nil }].compactMap { $0 }.joined(separator: " · ")
    }
}
