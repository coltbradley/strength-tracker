// Today (ST-133; frames T1 to T8 and M1 to M3): the verdict, the focus, each
// side's sessions in the lead's order, and the lines at a glance.

import Foundation
import StrengthCore
import StrengthReads

/// One modality's place on Today. It is always there, whatever leads.
public struct TodaySide: Identifiable, Equatable, Sendable {
    public var id: Modality { modality }
    public var modality: Modality
    public var title: String
    /// Drawn as the main card: the lead, or both sides when neither leads.
    public var leads: Bool
    public var items: [TrainingItem]
    /// What to say when there is nothing in `items`, unless a run is planned.
    public var empty: String?
    /// What the list cannot show.
    public var note: String?
    public var counts: String
}

public struct StripDay: Identifiable, Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        public var modality: Modality
        public var filled: Bool
    }
    public var id: String
    public var letter: String
    public var number: String
    public var isToday: Bool
    public var marks: [Mark]
    /// "Mon 7 Dec: lift done, run done".
    public var spoken: String
}

public struct TodayModel: Equatable, Sendable {
    /// The account's day, "Tue 8 Dec".
    public var date: String
    /// When the saved answer is for a day that is over.
    public var outOfDate: String?
    public var verdict: String
    public var isSafety: Bool
    /// "About: Feel", or that more matched than the sentence names.
    public var verdictDetail: String?
    public var focus: FocusLine
    public var strip: [StripDay]
    public var sides: [TodaySide]
    /// Today's run from the coach's plan; nil when none is planned.
    public var plan: PlanToday?
    public var glance: [GlanceLine]

    /// `now` only tells an old answer from a current one. The day shown is the
    /// server's. `planFailed`: the plan was asked for and nothing answered.
    public static func build(_ w: TrainingWeek, unit: LoadUnit, now: Date, plan: PlanToday? = nil, planFailed: Bool = false) -> TodayModel {
        let days = TrainingDays(w)
        let v = w.picture.verdict
        let detail = [v.pointsAt.flatMap { points[$0] }.map { "About: \($0)" }, v.also > 0 ? "\(v.also) more like it" : nil].compactMap { $0 }
        return TodayModel(
            date: Dates.shortDay(days.today), outOfDate: outOfDate(w, now: now),
            // The hold is the same sentence, with the planned run it is about.
            verdict: plan?.hold?.sentence ?? v.sentence, isSafety: v.row <= 4 || plan?.hold != nil,
            verdictDetail: detail.isEmpty ? nil : detail.joined(separator: " · "), focus: days.focus, strip: strip(days),
            sides: days.lead.order.map { m in
                var side = side(m, days)
                if m == .run {
                    if plan != nil { side.empty = nil }
                    if planFailed { side.note = "Could not check for a planned run." }
                }
                return side
            }, plan: plan, glance: glance(w.picture, days.lead, unit)
        )
    }

    /// The account's day at `now`, from the zone the server named.
    public static func accountDay(_ w: TrainingWeek, now: Date) -> String { Dates.localDate(now, TrainingDays(w).zone) }

    static func outOfDate(_ w: TrainingWeek, now: Date) -> String? {
        accountDay(w, now: now) == w.picture.asOf ? nil : "This is \(Dates.shortDay(w.picture.asOf)), not today. Refresh to see today."
    }

    static let points = [
        "safety": "Safety", "screening": "Screening", "feel": "Feel", "today": "Today", "proposal": "A proposal",
        "season": "Season", "strength": "Strength",
    ]

    static func side(_ m: Modality, _ days: TrainingDays) -> TodaySide {
        let items = days.items(on: days.today).filter { $0.modality == m }
        var counts = days.counts(m)
        // Only the rest of this week is read, so only that is named.
        if m == .lift, let next = days.dates.filter({ $0 > days.today }).lazy.flatMap({ d in days.lifts(on: d).filter { $0.state == .planned }.map { (d, $0) } }).first {
            counts += " · next: \(Dates.shortDay(next.0)), \(next.1.title)"
        }
        return TodaySide(
            modality: m, title: m == .lift ? "Lifting" : "Running", leads: days.lead.leads(m), items: items,
            empty: m == .lift ? "Nothing planned today" : "No run recorded today",
            note: nil, counts: counts
        )
    }

    static func strip(_ days: TrainingDays) -> [StripDay] {
        zip(days.dates, ["M", "T", "W", "T", "F", "S", "S"]).map { day, letter in
            let shown = days.items(on: day).filter { $0.state != .draft && $0.state != .skipped }
            let words = shown.map { "\($0.noun) \($0.filled ? "done" : $0.state == .open ? "not finished" : $0.state == .notDone ? "planned, no session" : "planned")" }
            return StripDay(
                id: day, letter: letter, number: String(Int(day.suffix(2)) ?? 0), isToday: day == days.today,
                marks: shown.map { StripDay.Mark(modality: $0.modality, filled: $0.filled) },
                spoken: "\(Dates.shortDay(day)): \(words.isEmpty ? "nothing planned or recorded" : words.joined(separator: ", "))"
            )
        }
    }

    // MARK: At a glance

    /// Load first in every lead. Strength and Legs swap for the strength lead
    /// (native-focus decision 2).
    static func glance(_ p: TrainingPicture, _ lead: Lead, _ unit: LoadUnit) -> [GlanceLine] {
        let load = LoadText.line(p.lines.load), legs = legs(p.lines.legs), strength = strength(p.lines.strength, unit), feel = feel(p.lines.feel)
        return ((lead == .strength ? [load, strength, legs, feel] : [load, legs, strength, feel])).map {
            var line = $0
            line.flagged = p.verdict.pointsAt == line.label.lowercased()
            return line
        }
    }

    static func legs(_ l: LegsLine) -> GlanceLine {
        var value = "No runs in the recent window"
        if let n = l.baselineRuns, n > 0 {
            value = l.baselineMaxMin.map { "Longest recent run \(EnduranceText.whole($0)) min (n=\(n))" } ?? "Longest recent run unknown (n=\(n))"
            if let next = l.nextAllowedMin { value += " · next allowed up to \(EnduranceText.whole(next)) min" }
        }
        var detail: [String] = []
        if l.runs == 0 {
            detail.append(l.missing ?? "no runs this week")
        } else {
            let without = l.runsWithoutDescent ?? 0
            detail.append(l.descentM.map { "descent this week \(EnduranceText.height($0))\(without > 0 ? " + \(without) unknown" : "")" } ?? "descent this week unknown")
            if let u = l.descentUsual { detail.append("your usual \(DistanceUnit.current.heightNumber(u.minM)) to \(EnduranceText.height(u.maxM)) (\(u.weeks) weeks)") }
        }
        // One entry can name two sources ("Garmin, Your own file").
        let from = Set((l.attribution ?? []).flatMap { $0.components(separatedBy: ", ") }).sorted()
        if !from.isEmpty { detail.append("source: \(from.joined(separator: ", "))") }
        return GlanceLine(label: "Legs", value: value, detail: detail.joined(separator: " · "))
    }

    static func strength(_ s: StrengthLine, _ unit: LoadUnit) -> GlanceLine {
        guard let lift = s.lift else {
            return GlanceLine(label: "Strength", value: (s.missing ?? "no primary lift yet").capitalizedFirst)
        }
        guard let kg = s.medianE1rmKg else { return GlanceLine(label: "Strength", value: lift, detail: "no estimated 1RM for this lift") }
        let status = switch s.status {
        case "steady": "steady: inside 5% of 4 weeks ago"
        case "up": "up: more than 5% above 4 weeks ago"
        case "down": "down: more than 5% below 4 weeks ago"
        default: "not enough weeks to compare"
        }
        let n = s.medianPoints.map { "median of \($0) \($0 == 1 ? "week" : "weeks")" }
        return GlanceLine(label: "Strength", value: "\(lift) · \(DisplayLoad.formatLoadWithUnit(kg, unit)) estimated 1RM",
                          detail: [n, status].compactMap { $0 }.joined(separator: " · "))
    }

    static func feel(_ f: FeelLine) -> GlanceLine {
        let energy = f.energy.map { "Energy, \(f.bucket) \(String(format: "%.1f", $0.mean)) of 5 (n=\($0.n))\($0.lower == true ? ", lower than your usual" : "")" }
        let episodes = f.episodes.map { e -> String in
            let side = switch e.side { case "left": "left "; case "right": "right "; default: "" }
            let both = e.side == "bilateral" ? " (both sides)" : ""
            let worst = e.worstNrs14d.map { "worst \(TrainingDays.trimmed($0))/10 in 14 days (n=\(e.painChecks14d))" } ?? "no pain check in 14 days"
            let morning = e.nextMorning.map { ", \($0 == "same" ? "the same" : $0) next morning" } ?? ""
            return "\(side)\(e.bodyRegion)\(both) since \(Dates.shortDay(e.openedOn)): \(worst)\(morning)"
        }
        return GlanceLine(label: "Feel", value: energy ?? (f.missing ?? "not enough check-ins").capitalizedFirst,
                          detail: episodes.isEmpty ? "no open injury" : episodes.joined(separator: " · "))
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
