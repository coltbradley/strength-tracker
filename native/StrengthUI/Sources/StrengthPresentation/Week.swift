// Week (ST-133; frames W1 to W3): a row per day, then the server's totals.

import Foundation
import StrengthCore
import StrengthReads

public struct WeekDay: Identifiable, Equatable, Sendable {
    public var id: String
    /// "Mon 7 Dec".
    public var title: String
    public var isToday: Bool
    public var items: [TrainingItem]
    public var empty: String
}

public struct WeekModel: Equatable, Sendable {
    /// "This week", "Last week" or "Week of Mon 30 Nov".
    public var title: String
    public var range: String
    public var outOfDate: String?
    public var focus: FocusLine
    public var days: [WeekDay]
    public var totals: [GlanceLine]
    public var note: String

    public static func build(_ w: TrainingWeek, now: Date, unit: LoadUnit) -> WeekModel {
        let days = TrainingDays(w)
        let current = w.picture.lines.load.weekStart
        let gap = (Dates.dayNumber(w.weekStart) ?? 0) - (Dates.dayNumber(current) ?? 0)
        return WeekModel(
            title: name(w.weekStart, days: gap), range: [days.dates.first, days.dates.last].compactMap { $0.map(Dates.shortDay) }.joined(separator: " to "),
            outOfDate: TodayModel.outOfDate(w, now: now), focus: days.focus,
            days: days.dates.map { day in
                WeekDay(id: day, title: Dates.shortDay(day), isToday: day == days.today, items: days.items(on: day),
                        empty: day < days.today ? "Nothing planned or recorded" : "Nothing planned")
            },
            totals: gap > 0 ? [plan(w, days)] : totals(w, days, unit), note: days.plannedRuns
        )
    }

    /// `days`: how far its Monday is from the current one.
    static func name(_ monday: String, days: Int) -> String {
        switch days { case 0: "This week"; case -7: "Last week"; case 7: "Next week"; default: "Week of \(Dates.shortDay(monday))" }
    }

    /// What was lifted, the load, then the lead's row, the other side's, and the plan's two counts.
    static func totals(_ w: TrainingWeek, _ days: TrainingDays, _ unit: LoadUnit) -> [GlanceLine] {
        let load = w.totals?.load.map { LoadText.line($0.line) } ?? GlanceLine(label: "Load", value: "No sessions this week")
        let run = running(w), legs = legs(w.totals?.legs)
        return [lifting(w.totals?.plan, unit), load] + (days.lead == .strength ? [legs, run] : [run, legs]) + [plan(w, days)]
    }

    static func lifting(_ p: WeekPlan?, _ unit: LoadUnit) -> GlanceLine {
        guard let p, let sets = p.workingSets, sets > 0 || (p.sessions ?? 0) > 0 else { return GlanceLine(label: "Lifting", value: "No sets this week") }
        return GlanceLine(label: "Lifting", value: [p.sessions.map { TrendsText.count($0, "session") }, LiftedText.line(sets: sets, kg: p.tonnageKg, unit)]
            .compactMap { $0 }.joined(separator: " · "))
    }

    static func running(_ w: TrainingWeek) -> GlanceLine {
        let walks = w.counts?.walksHikes ?? 0
        let also = walks > 0 ? "\(walks) \(walks == 1 ? "walk or hike" : "walks or hikes") not in these sums" : nil
        guard let l = w.totals?.legs, l.runs > 0 else { return GlanceLine(label: "Run", value: "No runs this week", detail: also) }
        func sum(_ value: String?, _ missing: Int, _ name: String) -> String {
            guard let value else { return "\(name) unknown" }
            return missing > 0 ? "\(value) + \(missing) unknown" : value
        }
        let value = [
            "\(l.runs) \(l.runs == 1 ? "run" : "runs")",
            l.runMovingMin.map { "\(EnduranceText.whole($0)) min" } ?? "time unknown",
            sum(l.runKm.map { EnduranceText.distance($0 * 1000) }, l.runsWithoutDistance, "distance"),
            sum(l.ascentM.map { "↑\(EnduranceText.height($0))" }, l.runsWithoutAscent, "ascent"),
            sum(l.descentM.map { "↓\(EnduranceText.height($0))" }, l.runsWithoutDescent, "descent"),
        ]
        return GlanceLine(label: "Run", value: value.joined(separator: " · "), detail: also)
    }

    static func legs(_ l: WeekLegs?) -> GlanceLine {
        let muscles = l.map { [("quads", $0.quadricepsSets), ("glutes", $0.glutesSets), ("hamstrings", $0.hamstringsSets),
                               ("calves", $0.calvesSets), ("adductors", $0.adductorsSets)] } ?? []
        guard muscles.contains(where: { $0.1 > 0 }) else { return GlanceLine(label: "Legs", value: "No lower-body working sets logged this week") }
        return GlanceLine(label: "Legs", value: muscles.map { "\($0.0) \(TrainingDays.trimmed($0.1))" }.joined(separator: " · "),
                          detail: "lower-body working sets")
    }

    /// Planned and done, side by side and never divided.
    static func plan(_ w: TrainingWeek, _ days: TrainingDays) -> GlanceLine {
        var value = "No lifting days planned"
        var detail: [String] = []
        if let p = w.totals?.plan, p.plannedDays > 0 {
            value = "Lifting days planned \(p.plannedDays) · done \(p.plannedDaysDone)"
        }
        if let c = w.counts {
            detail.append("sessions done: \(c.lifts) \(c.lifts == 1 ? "lift" : "lifts"), \(c.runs) \(c.runs == 1 ? "run" : "runs")")
            let least = [c.minLifts.map { "\($0) \($0 == 1 ? "lift" : "lifts")" }, c.minRuns.map { "\($0) \($0 == 1 ? "run" : "runs")" }].compactMap { $0 }
            detail.append(least.isEmpty ? "no minimum set" : "your minimum: \(least.joined(separator: ", "))")
            if let kinds = c.disruptionKinds, !kinds.isEmpty {
                detail.append("this week: \(kinds.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "))")
            }
        }
        return GlanceLine(label: "Plan", value: value, detail: detail.isEmpty ? nil : detail.joined(separator: " · "))
    }
}
