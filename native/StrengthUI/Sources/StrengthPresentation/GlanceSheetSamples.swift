// What the widget gallery shows before the app has written anything. Made up, and
// built by the same functions, so the distances follow the chosen unit.

import Foundation
import StrengthReads

private let sampleDay = "2026-12-24"
private let zone = TimeZone(identifier: "UTC") ?? .current

extension GlanceWeek {
    public static var sample: GlanceSheet<GlanceWeek> {
        let all: [(String, Double, Double)] = [("14", 40, 6), ("16", 44, 6.5), ("17", 40, 5.7), ("19", 95, 14), ("21", 35, 5.4), ("23", 48, 7), ("24", 59, 9)]
        let runs = all.map { RunRecord(id: $0.0, startedAt: "2026-12-\($0.0)T07:00:00Z", movingS: $0.1 * 60, distanceM: $0.2 * 1000) }
        let week = build(RunHistory(today: sampleDay, runs: runs), workouts: 2, ski: nil, timeZone: zone, startsOn: 1)
        return GlanceSheet(owner: "", readOn: sampleDay, zone: zone, part: week ?? GlanceWeek(monday: 0, figures: [], counts: "", workouts: nil, days: [], ski: nil, spoken: ""))
    }
}

extension GlanceRaces {
    public static var sample: GlanceSheet<GlanceRaces> {
        let race = RaceEvent(id: "sample", name: "Granite Ridge 50", eventOn: "2027-02-27", priority: "A", distanceKm: 50, ascentM: 2_400, notes: "Goal: 9:30:00")
        return GlanceSheet(owner: "", readOn: sampleDay, zone: zone, part: build([RaceEntry(event: race)], today: sampleDay))
    }
}

extension GlanceNight {
    public static var sample: GlanceSheet<GlanceNight> {
        func row(_ id: String, _ title: String, _ value: String, _ at: Double, _ low: String, _ high: String) -> Row {
            let words = Nights.capital(BodyInsights.words(.within))
            return Row(id: id, title: title, value: value, at: at, low: low, high: high, words: words, spoken: "\(title), \(value). \(words).")
        }
        return GlanceSheet(owner: "", readOn: sampleDay, zone: zone, part: GlanceNight(night: sampleDay, rows: [
            row("hrv", "HRV", "61 ms", 0.55, "50 ms", "70 ms"), row("hr", "Resting HR", "47 bpm", 0.44, "43 bpm", "50 bpm"),
        ]))
    }
}

extension GlanceRoute {
    /// A loop that is nowhere.
    public static var sample: GlanceSheet<GlanceRoute> {
        let points = (0...120).flatMap { k -> [Int] in
            let t = Double(k) / 124 * 2 * .pi, r = 1 + 0.24 * sin(2 * t + 0.6) + 0.13 * sin(5 * t + 1.2) + 0.05 * sin(11 * t)
            return [min(1000, max(0, Int(500 + 345 * r * cos(t)))), min(700, max(0, Int(350 + 240 * r * sin(t))))]
        }
        return GlanceSheet(owner: "", readOn: sampleDay, zone: zone, part: GlanceRoute(
            id: "sample", title: "Long trail run", day: "Sat 19 Dec", width: 1000, height: 700, lines: [Line(points: points, isLift: false)],
            figures: [Figure(label: "Distance", value: EnduranceText.distance(18_200)), Figure(label: "Time", value: "1:52:10"), Figure(label: "Climb", value: EnduranceText.height(640))]))
    }
}
