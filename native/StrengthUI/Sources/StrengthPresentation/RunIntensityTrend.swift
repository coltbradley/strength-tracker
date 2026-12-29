// Running intensity (training-picture spec 4): each run's minutes by
// intensity and the confirmed anchors. The server reads the last
// 56 days of runs, so this card does not follow the window. Minutes stay per
// run: no view sums them by week, and this file does not either.

import Foundation
import StrengthCore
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

    public var segments: [Segment]
    public var runs: [Run]
    public var domains: [Domain]
    public var headline: String
    public var notes: [String]
    public var anchors: [Fact]
    public var anchorNote: String?
    /// The zones changed within these runs, so the same runs by today's zones look different.
    public var canCompare = false
    public static let compare = "Show all in today's zones"
    public static let noRuns = "No runs in the last 8 weeks."
    public static let span = "The last 8 weeks, whichever time you chose above."

    public static func build(_ d: RunIntensityData, timeZone: TimeZone, inTodays: Bool = false) -> RunIntensityModel {
        func bare(_ runs: [RunDomains]) -> Set<RunDomains> { Set(runs.map { var r = $0; r.zonesOf = nil; return r }) }
        let canCompare = d.inTodays.map { !$0.isEmpty && bare($0) != bare(d.runs) } ?? false
        var d = d
        if canCompare, inTodays { d.runs = d.inTodays ?? d.runs }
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
        if canCompare {
            notes.append(inTodays ? "Every run is counted in the zones you have today." : "Your zones changed in this time. Each run is counted in the zones you had that day.")
        }
        if unplaced > 0 {
            notes.append("\(unplaced) of \(TrendsText.count(d.runs.count, "run")) \(unplaced == 1 ? "has" : "have") time that could not be placed. It is never counted as easy.")
        }
        if let newest { notes.append("Newest run. \(basis(newest))") }
        let (anchors, anchorNote) = anchorFacts(d.anchors)
        return RunIntensityModel(
            segments: segments, runs: runs, domains: Domain.allCases.filter { x in segments.contains { $0.domain == x } },
            headline: runs.last.map { "\($0.title): \($0.text)" } ?? noRuns, notes: notes,
            anchors: anchors, anchorNote: anchorNote, canCompare: canCompare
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

    static func anchorFacts(_ all: [RunAnchor]) -> ([Fact], String?) {
        let order = ["critical_speed", "aet_hr", "lthr", "critical_power"]
        let used = all.filter(\.inUse).sorted { (order.firstIndex(of: $0.anchor) ?? 9) < (order.firstIndex(of: $1.anchor) ?? 9) }
        let facts = used.map { a -> Fact in
            let value = RunningZonesModel.value(a.anchor, a.value)
            let stale = !a.stale ? nil : a.staleReason == "running_gap_since"
                ? "stale: a break of 14 or more days since" : "stale: more than 12 weeks old"
            let source = a.anchor == "critical_power" ? ActivityDetailModel.powerSource(a.powerSource) : nil
            return Fact(label: anchorNames[a.anchor] ?? a.anchor, value: value,
                        detail: [sureness(a.method, a.confidence), source, methods[a.method] ?? a.method, "\(a.method == "watch_estimate" ? "read" : "measured") \(Dates.shortDay(a.measuredOn))", stale]
                            .compactMap { $0 }.joined(separator: " · "))
        }
        let unused = all.count - used.count
        if facts.isEmpty { return ([], "No thresholds confirmed yet, so runs can't be split by intensity until one is.") }
        return (facts, unused > 0 ? "Critical power from your other power source is kept but not used." : nil)
    }

    /// Runs in training are seldom all out, so what they show is under what could be done.
    static func sureness(_ method: String, _ confidence: String) -> String {
        (method == "training_bests" && confidence != "low") || method == "cp_floor" ? "Probably a little low" : "\(confidence.prefix(1).uppercased() + confidence.dropFirst()) confidence"
    }

    static let anchorNames = [
        "critical_speed": "Critical speed", "aet_hr": "Aerobic threshold", "lthr": "Lactate threshold", "critical_power": "Critical power",
    ]
    static let methods = [
        "time_trials": "from time trials", "training_bests": "from training bests", "race": "from a race",
        "lab": "from a lab test", "dfa_a1": "from heart rate variability on a run", "hr_drift": "from a drift test",
        "maf": "from 180 minus age", "tt_30min": "from a 30-minute time trial", "race_effort": "from a race effort", "watch_estimate": "estimated by your Garmin watch",
        "cp_efforts": "from hard 3 to 12 minute efforts", "cp_bests": "from training bests", "cp_floor": "from firm stretches of 12 to 15 minutes",
        "by_hand": "by hand", "max_hr": "from your highest heart rate",
    ]
}
