// The zone a planned run is meant for, and after it how long it was held there.
// Only where the plan itself says so: the coach's own label "easy" or
// "recovery", or the word "threshold". Any figure of the coach's own comes
// first, and then nothing is added.

import Foundation
import StrengthCore
import StrengthReads

public struct PlannedRunZone: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case easy, threshold }
    public var kind: Kind
    /// "Easy: zone 2 or below".
    public var title: String
    /// "Under 146 bpm. On the flat, slower than 5:52 /km."
    public var text: String

    public static let source = "From the zones you have now. What your coach wrote comes first."

    static func kind(_ c: RunContent) -> Kind? {
        let labels = Set(c.sourceLabels)
        if labels.contains("race") { return nil }
        if !labels.isDisjoint(with: ["easy", "recovery"]) { return .easy }
        let words = ([c.title, c.target ?? ""] + (c.steps ?? []).flatMap { [$0.kind, $0.target ?? ""] }).joined(separator: " ").lowercased()
        return words.contains("threshold") ? .threshold : nil
    }

    /// Whether a pace from the athlete's runs would be shown.
    public static func wantsPace(_ c: RunContent) -> Bool { kind(c) == .easy && !hasFigures(c) }

    /// `lately`: the paces run at the zones' heart rates (`FitnessLoad.inZones`).
    /// nil when the plan names no zone, gives its own figures, or there are no zones to show.
    public static func build(_ c: RunContent, zones: AthleteZones?, lately: [Fitness.ZonePace] = []) -> PlannedRunZone? {
        guard let kind = kind(c), !hasFigures(c) else { return nil }
        func band(_ v: ZoneSetVerdict?, _ zone: Int) -> ZoneBand? { v.flatMap { $0.outcome == "ok" ? $0.zones : nil }?.first { $0.zone == zone } }
        let parts: [String?], title: String
        switch kind {
        case .easy:
            title = "Easy: zone 2 or below"
            let top = band(zones?.hr, 2)?.high
            // The pace really run there; shares of a critical speed only where no heart rate says anything.
            parts = [top.map { "Under \(Int($0.rounded())) bpm." },
                     top.map { t in lately.first { $0.zone == 2 && $0.bpm == t }.map { "Lately that is slower than about \($0.pace) on the flat." } }
                         ?? band(zones?.speed, 2)?.high.flatMap(EnduranceText.pace).map { "On the flat, slower than \($0)." }]
        case .threshold:
            title = "Threshold: zone 4"
            parts = [band(zones?.hr, 4).map { ZoneTimeModel.range(HRZone(zone: 4, low: $0.low, high: $0.high, seconds: 0)) + " once you are into it." },
                     band(zones?.speed, 4).map { "On the flat, \(RunningZonesModel.paceRange($0))." }]
        }
        let text = parts.compactMap { $0 }.joined(separator: " ")
        return text.isEmpty ? nil : PlannedRunZone(kind: kind, title: title, text: text)
    }

    /// A pace or a heart rate of the coach's own, anywhere in the target or the steps.
    private static func hasFigures(_ c: RunContent) -> Bool {
        let said = ([c.target ?? ""] + (c.steps ?? []).map { $0.target ?? "" }).joined(separator: " ").lowercased()
        return said.contains("bpm") || said.range(of: #"\d:\d\d"#, options: .regularExpression) != nil
    }

    /// The run matched to it, held against the zones of its own day.
    public static func held(_ c: RunContent, _ done: FinishedRun?) -> String? {
        guard let kind = kind(c), let done, done.activity != nil else { return nil }
        return held(kind, done.zones, isStrap: HeartSource.of(said: done.hrSource, beats: done.hasBeats ?? false, balance: done.hasBalance ?? false).isStrap)
    }

    /// "Under 146 bpm for 41 of 50 min." nil without a chest strap, or too little heart rate to say.
    public static func held(_ kind: Kind, _ z: HRZoneTime?, isStrap: Bool) -> String? {
        guard isStrap, let z, z.outcome == "ok", z.zones.count >= 2 else { return nil }
        let known = z.totalS - z.uncoveredS
        guard known >= 600, z.uncoveredS * 5 <= z.totalS else { return nil }
        func minutes(_ s: Int) -> Int { Int((Double(s) / 60).rounded()) }
        switch kind {
        case .easy:
            guard let top = z.zones.first(where: { $0.zone == 2 })?.high else { return nil }
            let under = z.zones.filter { $0.zone <= 2 }.reduce(0) { $0 + $1.seconds }
            return minutes(under) == minutes(known) ? "Under \(Int(top.rounded())) bpm all the way." : "Under \(Int(top.rounded())) bpm for \(minutes(under)) of \(minutes(known)) min."
        case .threshold:
            guard let four = z.zones.first(where: { $0.zone == 4 }) else { return nil }
            // Warming up belongs to it, so no share is made of it.
            let over = z.zones.filter { $0.zone > 4 }.reduce(0) { $0 + $1.seconds }
            return "\(minutes(four.seconds)) min in zone 4" + (minutes(over) > 0 ? ", and \(minutes(over)) min above it." : ".")
        }
    }
}
