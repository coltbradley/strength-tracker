// Running intensity (training-picture spec 4): each run's minutes by
// intensity, best efforts and the confirmed anchors. The server reads the last
// 56 days of runs, so this card does not follow the window. Minutes stay per
// run: no view sums them by week, and this file does not either.

import Foundation
import StrengthReads

public struct RunIntensityModel: Equatable, Sendable {
    public enum Domain: String, CaseIterable, Sendable, Identifiable {
        case moderate, heavy, severe, unplaced
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .moderate: "Moderate"
            case .heavy: "Heavy"
            case .severe: "Severe"
            case .unplaced: "Could not be placed"
            }
        }
    }
    public struct Segment: Equatable, Sendable, Identifiable {
        /// Position in the row of runs, oldest first.
        public var index: Int
        public var domain: Domain
        /// Minutes, already stacked.
        public var low: Double
        public var high: Double
        public var id: String { "\(index)-\(domain.rawValue)" }
    }
    public struct Run: Equatable, Sendable, Identifiable {
        public var index: Int
        /// "Sat 5 Dec · Trail run".
        public var title: String
        public var text: String
        public var id: Int { index }
    }
    public struct Effort: Equatable, Sendable, Identifiable {
        public var id: String
        public var day: Int
        /// Seconds per km: lower is faster.
        public var pace: Double
        public var title: String
        public var text: String
    }
    public struct Duration: Equatable, Sendable, Identifiable {
        public var id: Int
        /// "10 min".
        public var label: String
        public var efforts: [Effort]
        /// "Fastest 4:05 /km, Sat 5 Dec · Run · 6 runs".
        public var headline: String
    }

    public var segments: [Segment]
    public var runs: [Run]
    public var domains: [Domain]
    public var headline: String
    public var notes: [String]
    public var durations: [Duration]
    public var anchors: [Fact]
    public var anchorNote: String?
    /// The 8 weeks the efforts are drawn on.
    public var axis: WeekAxis
    public static let noRuns = "No runs in the last 8 weeks."
    public static let noEfforts = "No run of the last 8 weeks has recorded pace to read best efforts from."
    public static let effortsNote = "Best average pace inside each run. Stops count as time and hills are not adjusted for."
    public static let span = "Last 8 weeks, whatever the window above."

    public static func build(_ d: RunIntensityData, timeZone: TimeZone) -> RunIntensityModel {
        var segments: [Segment] = [], runs: [Run] = []
        for r in d.runs.sorted(by: { ($0.startedAt, $0.activityId) < ($1.startedAt, $1.activityId) }) {
            guard let day = day(r.startedAt, timeZone) else { continue }
            let index = runs.count
            var top = 0.0
            for (domain, seconds) in placed(r) {
                guard let seconds, seconds > 0 else { continue }
                let minutes = Double(seconds) / 60
                segments.append(Segment(index: index, domain: domain, low: top, high: top + minutes))
                top += minutes
            }
            runs.append(Run(index: index, title: "\(Dates.shortDay(day)) · \(Sport.label(r.sport))", text: text(r)))
        }
        let newest = d.runs.max { ($0.startedAt, $0.activityId) < ($1.startedAt, $1.activityId) }
        let unplaced = d.runs.filter { ($0.notEvaluableS ?? 30) >= 30 }.count
        var notes: [String] = []
        if unplaced > 0 {
            notes.append("\(unplaced) of \(TrendsText.count(d.runs.count, "run")) \(unplaced == 1 ? "has" : "have") time that could not be placed. It is never counted as easy.")
        }
        if let newest { notes.append("Newest run. \(basis(newest))") }
        let (anchors, anchorNote) = anchorFacts(d.anchors)
        return RunIntensityModel(
            segments: segments, runs: runs, domains: Domain.allCases.filter { x in segments.contains { $0.domain == x } },
            headline: runs.last.map { "\($0.title): \($0.text)" } ?? noRuns, notes: notes,
            durations: durations(d.efforts, timeZone), anchors: anchors, anchorNote: anchorNote,
            axis: WeekAxis(.ending(d.window.today, weeks: 9))
        )
    }

    static func day(_ instant: String, _ tz: TimeZone) -> String? { Dates.instant(instant).map { Dates.localDate($0, tz) } }

    /// A domain without its boundary has no seconds: nil, not zero.
    static func placed(_ r: RunDomains) -> [(Domain, Int?)] {
        let below = r.lowerBasis != nil, above = r.upperBasis != nil
        return [(.moderate, below ? r.moderateS : nil), (.heavy, below && above ? r.heavyS : nil),
                (.severe, above ? r.severeS : nil), (.unplaced, r.notEvaluableS)]
    }

    static func text(_ r: RunDomains) -> String {
        let parts = placed(r).compactMap { domain, seconds -> String? in
            switch (domain, seconds) {
            case (.unplaced, nil): "time unknown"
            case (.unplaced, let s?): s >= 30 ? "\(EnduranceText.minutes(s)) could not be placed" : nil
            case (_, nil): "\(domain.label.lowercased()) not evaluable"
            case (_, let s?): "\(domain.label.lowercased()) \(EnduranceText.minutes(s))"
            }
        }
        return parts.joined(separator: " · ")
    }

    static func basis(_ r: RunDomains) -> String {
        ActivityDetailModel.basis(
            Activity(id: r.activityId, sport: r.sport, startedAt: r.startedAt),
            RunDomainTime(moderateS: r.moderateS, heavyS: r.heavyS, severeS: r.severeS, notEvaluableS: r.notEvaluableS,
                          lowerBasis: r.lowerBasis, upperBasis: r.upperBasis)
        )
    }

    static func durations(_ all: [RunBestEffort], _ tz: TimeZone) -> [Duration] {
        Dictionary(grouping: all, by: \.durationS).sorted { $0.key < $1.key }.compactMap { seconds, rows in
            let known = rows.compactMap { r -> (speed: Double, effort: Effort)? in
                guard let speed = r.bestSpeedMps, let pace = EnduranceText.pace(speed), let day = day(r.startedAt, tz), let n = Dates.dayNumber(day)
                else { return nil }
                return (speed, Effort(id: r.activityId, day: n, pace: 1000 / speed,
                                      title: "\(Dates.shortDay(day)) · \(Sport.label(r.sport))", text: pace))
            }
            guard let best = known.max(by: { $0.speed < $1.speed })?.effort else { return nil }
            return Duration(id: seconds, label: EnduranceText.minutes(seconds), efforts: known.map(\.effort).sorted { ($0.day, $0.id) < ($1.day, $1.id) },
                            headline: "Fastest \(best.text), \(best.title) · \(TrendsText.count(known.count, "run"))")
        }
    }

    static func anchorFacts(_ all: [RunAnchor]) -> ([Fact], String?) {
        let order = ["critical_speed", "aet_hr", "lthr", "critical_power"]
        let used = all.filter(\.inUse).sorted { (order.firstIndex(of: $0.anchor) ?? 9) < (order.firstIndex(of: $1.anchor) ?? 9) }
        let facts = used.map { a -> Fact in
            let value = a.value.map { v -> String in
                switch a.anchor {
                case "critical_speed": EnduranceText.pace(v) ?? "unknown"
                case "critical_power": "\(EnduranceText.whole(v)) W"
                default: "\(EnduranceText.whole(v)) bpm"
                }
            } ?? "unknown"
            let stale = !a.stale ? nil : a.staleReason == "running_gap_since"
                ? "stale: a break of 14 or more days since" : "stale: more than 12 weeks old"
            let source = a.anchor == "critical_power" ? ActivityDetailModel.powerSource(a.powerSource) : nil
            return Fact(label: anchorNames[a.anchor] ?? a.anchor, value: value,
                        detail: [source, methods[a.method] ?? a.method, "\(a.confidence) confidence", "measured \(Dates.shortDay(a.measuredOn))", stale]
                            .compactMap { $0 }.joined(separator: " · "))
        }
        let unused = all.count - used.count
        if facts.isEmpty { return ([], "No thresholds confirmed yet, so runs can't be split by intensity until one is.") }
        return (facts, unused > 0 ? "Critical power from your other power source is kept but not used." : nil)
    }

    static let anchorNames = [
        "critical_speed": "Critical speed", "aet_hr": "Aerobic threshold", "lthr": "Lactate threshold", "critical_power": "Critical power",
    ]
    static let methods = [
        "time_trials": "from time trials", "training_bests": "from training bests, may be conservative", "race": "from a race",
        "lab": "from a lab test", "dfa_a1": "from heart rate variability on a run", "hr_drift": "from a drift test",
        "maf": "from 180 minus age", "tt_30min": "from a 30-minute time trial", "race_effort": "from a race effort",
        "cp_efforts": "from hard 3 to 12 minute efforts", "cp_bests": "from training bests",
    ]
}
