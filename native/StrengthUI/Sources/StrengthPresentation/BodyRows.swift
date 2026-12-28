// The Body block: each signal on its own row with its count, beside the
// athlete's own usual range. Nothing is combined and nothing is called good or
// bad (training-picture spec 3.6). The watch's signals are worded by
// `WellnessModel`, the same as on the page behind.

import Foundation
import StrengthCore
import StrengthReads

public struct BodyRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var value: String
    /// "average of 7 nights".
    public var note: String
    /// "in your usual range".
    public var judged: String?
    /// 28 days across, a dot for each day with a value.
    public var dots: [DrawnPoint]
    /// The usual range, 0 to 1 up.
    public var band: ClosedRange<Double>?
    public var spoken: String { [title, value, note, judged].compactMap { $0 }.joined(separator: ", ") }
}

public struct BodyModel: Equatable, Sendable {
    public var rows: [BodyRow]
    /// "Nights from Garmin."
    public var source: String?
    public static let empty = "Sleep, resting heart rate, HRV, energy and weight show here once a watch, a check-in or a weigh-in has them."

    /// nil when nothing has been measured or answered.
    public static func build(_ d: BodyData, unit: LoadUnit, timeZone: TimeZone) -> BodyModel? {
        guard let end = Dates.dayNumber(d.window.today) else { return nil }
        let days = (end - 27)...end
        let tiles = WellnessModel.tiles(WellnessSnapshot(signals: d.signals, nights: d.nights, weighIns: d.weighIns), today: d.window.today, unit: unit, timeZone: timeZone)
        let doubled = Dictionary(grouping: tiles, by: \.title).filter { $0.value.count > 1 }
        // The words of the Body page, from the same comparison.
        let places = Dictionary(d.signals.map { ("\($0.item):\($0.source):\($0.origin)", $0.position == nil ? nil : BodyInsights.weekPlace($0)) }, uniquingKeysWith: { a, _ in a })
        func row(_ t: WellnessTile) -> BodyRow {
            let (dots, band) = draw(t.points.map { ($0.day, $0.value) }, t.band, days)
            let judged: String? = switch places[t.id] ?? nil {
            case .within?: "in your usual range"
            case .below?, .above?: "outside your usual range"
            case nil: t.id == "weight" ? nil : "too few nights to compare"
            }
            return BodyRow(id: t.id, title: doubled[t.title] == nil ? t.title : "\(t.title) (\(t.attribution))", value: t.value,
                           note: t.valueNote, judged: judged, dots: dots, band: band)
        }
        let nights = tiles.filter { $0.id != "weight" }
        let weight = tiles.filter { $0.id == "weight" && !$0.points.isEmpty }
        let rows = nights.map(row) + energy(d, days) + weight.map(row)
        let sources = Set(nights.map(\.attribution)).sorted()
        return rows.isEmpty ? nil : BodyModel(rows: rows, source: sources.isEmpty ? nil : "Nights from \(TrendsText.list(sources)).")
    }

    /// A row for each part of the day that was answered; never averaged
    /// together (`v_wellbeing_signals`).
    static func energy(_ d: BodyData, _ days: ClosedRange<Int>) -> [BodyRow] {
        ["morning", "midday", "evening"].compactMap { part in
            guard let e = d.energy.first(where: { $0.item == "energy_\(part)" }) else { return nil }
            let answers = d.checkIns.filter { $0.bucket == part }.compactMap { c in
                Dates.dayNumber(c.localDate).flatMap { day in c.energy.map { (day, $0) } }
            }.filter { days.contains($0.0) }
            guard e.recentN > 0 || !answers.isEmpty else { return nil }
            let judged = switch e.lower {
            case true?: "below your usual range"
            case false?: "not below your usual range"
            case nil: "too few check-ins to compare"
            }
            return BodyRow(
                id: e.item, title: "Energy, \(part)", value: e.recentMean.map { "\(TrendsText.short($0)) of 5" } ?? "No recent check-ins",
                note: e.recentN == 0 ? "in the last 7 days" : "average of \(TrendsText.count(e.recentN, "check-in"))", judged: judged,
                dots: answers.enumerated().map { i, a in DrawnPoint(id: i, x: across(a.0, days), y: (a.1 - 1) / 4) }, band: nil
            )
        }
    }

    static func across(_ day: Int, _ days: ClosedRange<Int>) -> Double { Double(day - days.lowerBound) / Double(max(1, days.count - 1)) }

    /// The dots and the range on one scale, the row's own.
    static func draw(_ points: [(Int, Double)], _ band: ClosedRange<Double>?, _ days: ClosedRange<Int>) -> ([DrawnPoint], ClosedRange<Double>?) {
        let values = points.map(\.1) + (band.map { [$0.lowerBound, $0.upperBound] } ?? [])
        guard let low = values.min(), let high = values.max() else { return ([], nil) }
        func up(_ v: Double) -> Double { high > low ? (v - low) / (high - low) : 0.5 }
        return (points.enumerated().map { i, p in DrawnPoint(id: i, x: across(p.0, days), y: up(p.1)) }, band.map { up($0.lowerBound)...up($0.upperBound) })
    }
}
