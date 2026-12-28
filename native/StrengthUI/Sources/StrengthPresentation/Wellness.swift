// The wellness tiles (ST-180; frames G4a, G4b and M5): each signal on its own
// with its count, against the athlete's own band. There is no composite and
// no judgement of a value as good or bad, on purpose (AGENTS.md, Endurance and
// wellbeing).

import Foundation
import StrengthCore
import StrengthReads

public struct WellnessPoint: Equatable, Sendable, Identifiable {
    /// Days since 1970-01-01 in the athlete's calendar.
    public var day: Int
    public var value: Double
    /// Typed by the athlete rather than read by a device (weight only).
    public var typed: Bool
    public var id: String
}

public struct WellnessTile: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var attribution: String
    public var value: String
    public var valueNote: String
    public var bandText: String
    public var band: ClosedRange<Double>?
    public var points: [WellnessPoint]
    /// The days the chart spans, so an empty stretch looks empty.
    public var days: ClosedRange<Int>
}

public enum WellnessModel {
    public static let footer = "Each signal on its own, with its count. No readiness score, sleep stages, Body Battery or training status, on purpose."

    /// The weigh-ins of the last `span` days on their own.
    public static func weight(_ s: WellnessSnapshot, span: Int, today: String, unit: LoadUnit, timeZone: TimeZone) -> WellnessTile? {
        Dates.dayNumber(today).map { weight(s.weighIns, ($0 - span + 1)...$0, unit, timeZone) }
    }

    public static func tiles(_ s: WellnessSnapshot, today: String, unit: LoadUnit, timeZone: TimeZone) -> [WellnessTile] {
        guard let end = Dates.dayNumber(today) else { return [] }
        let days = (end - 27)...end
        let order = ["sleep_h", "resting_hr_bpm", "hrv_overnight_ms"]
        let signals = s.signals.filter { order.contains($0.item) }.sorted {
            (order.firstIndex(of: $0.item)!, $0.origin) < (order.firstIndex(of: $1.item)!, $1.origin)
        }
        return signals.map { tile($0, s.nights, days) } + [weight(s.weighIns, days, unit, timeZone)]
    }

    static func tile(_ s: WellnessSignal, _ nights: [WellnessNight], _ days: ClosedRange<Int>) -> WellnessTile {
        // Two origins for one signal are two tiles, never averaged together.
        let points = nights.filter { $0.origin == s.origin && $0.source == s.source }.compactMap { n -> WellnessPoint? in
            guard let day = Dates.dayNumber(n.day), days.contains(day), let v = value(n, s.item) else { return nil }
            return WellnessPoint(day: day, value: v, typed: false, id: n.day)
        }
        let enough = s.recentN >= 3
        var band: ClosedRange<Double>?
        var bandText: String
        if s.evaluable, let low = s.bandLow, let high = s.bandHigh, low <= high {
            band = low...high
            bandText = "Your usual range \(text(low, s.item)) to \(text(high, s.item)), from \(TrendsText.count(s.baselineN, "night"))"
        } else if s.historyDays < 42 || s.baselineN < 14 {
            bandText = "No usual range yet, only \(TrendsText.count(s.baselineN, "night"))"
        } else if !enough {
            bandText = "The usual range needs 3 nights in the last 7 days"
        } else {
            bandText = "No usual range: \(TrendsText.count(s.baselineN, "night")) that did not vary"
        }
        return WellnessTile(
            id: "\(s.item):\(s.source):\(s.origin)", title: title(s.item), attribution: s.attribution ?? Origin.label(origin: s.origin, source: s.source),
            value: enough ? s.recentMean.map { text($0, s.item) } ?? "No recent nights" : s.recentN == 0 ? "No recent nights" : "Not enough data",
            valueNote: enough ? "average of \(TrendsText.count(s.recentN, "night"))"
                : s.recentN == 0 ? "in the last 7 days" : "\(TrendsText.count(s.recentN, "night")) in the last 7 days; an average needs 3",
            bandText: bandText, band: band, points: points, days: days
        )
    }

    static func value(_ n: WellnessNight, _ item: String) -> Double? {
        switch item {
        case "sleep_h": n.sleepS.map { $0 / 3600 }
        case "resting_hr_bpm": n.restingHr
        default: n.hrvOvernightMs
        }
    }

    static func title(_ item: String) -> String {
        switch item {
        case "sleep_h": "Sleep"
        case "resting_hr_bpm": "Resting heart rate"
        default: "HRV, overnight"
        }
    }

    static func text(_ v: Double, _ item: String) -> String {
        switch item {
        case "sleep_h":
            let m = Int((v * 60).rounded())
            return "\(m / 60) h \(m % 60) min"
        case "resting_hr_bpm": return "\(Int(v.rounded())) bpm"
        default: return "\(Int(v.rounded())) ms"
        }
    }

    static func weight(_ all: [WeighIn], _ days: ClosedRange<Int>, _ unit: LoadUnit, _ tz: TimeZone) -> WellnessTile {
        let dated = all.compactMap { w in Dates.instant(w.measuredAt).map { (at: $0, row: w) } }
            .filter { days.contains(Dates.dayNumber(Dates.localDate($0.at, tz)) ?? .min) }
            .sorted { $0.at < $1.at }
        let points = dated.enumerated().map { i, w in
            WellnessPoint(day: Dates.dayNumber(Dates.localDate(w.at, tz))!, value: DisplayLoad.convertedLoadValue(w.row.weightKg, unit),
                          typed: w.row.origin == "manual", id: "\(i)")
        }
        guard let latest = dated.last else {
            return WellnessTile(id: "weight", title: "Weight", attribution: "", value: "No weigh-ins",
                                valueNote: "in the last \(days.count) days", bandText: "From your scale when it syncs, or typed in the app.",
                                band: nil, points: [], days: days)
        }
        let typed = points.filter(\.typed).count, scale = points.count - typed
        let counts = [scale > 0 ? "\(scale) from a scale" : nil, typed > 0 ? "\(typed) typed by you" : nil].compactMap { $0 }
        let origins = Set(dated.map { $0.row.origin == "manual" ? "you" : Origin.label(origin: $0.row.origin, source: "") })
        return WellnessTile(
            id: "weight", title: "Weight", attribution: origins.sorted().joined(separator: " + "),
            value: DisplayLoad.formatLoadWithUnit(latest.row.weightKg, unit),
            valueNote: "latest, \(Dates.shortDay(Dates.localDate(latest.at, tz)))",
            bandText: "\(points.count) in \(days.count) days: \(counts.joined(separator: ", "))", band: nil, points: points, days: days
        )
    }
}
