// One planned run of a coach's plan, opened from Today or Program (ST-53).
// Pure and read-only: the coach's words as they wrote them, whose plan and which
// revision they come from, and the finished run the server matched to it.
// A run that was not done is never called missed.

import Foundation
import StrengthReads

public struct PlannedRunPage: Equatable, Sendable {
    /// "Tue 8 Dec".
    public var day: String
    public var title: String
    /// "About 50 min · your coach calls it key". nil when the plan gives neither.
    public var facts: String?
    public var steps: [PlanTodayStep]
    public var target: String?
    public var notes: String?
    /// Set when the plan gives the title and nothing more.
    public var bare: String?
    /// "From Hollis Running".
    public var source: String
    /// "Revision 2 · read from a screenshot · you confirmed it Sun 6 Dec". nil when not known.
    public var plan: String?

    /// Without the account's zone the day of the confirmation is left out.
    public static func build(_ r: PlannedRun, zone: TimeZone?) -> PlannedRunPage {
        let today = PlanToday.run(r), c = r.content
        func said(_ s: String?) -> String? {
            let s = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty ? nil : s
        }
        let target = said(c.target), notes = said(c.description)
        let plan = r.plan.map { p in
            let confirmed = zone.flatMap { z in Dates.instant(p.confirmedAt).map { "you confirmed it \(Dates.shortDay(Dates.localDate($0, z)))" } }
            return ["Revision \(p.revision)", readFrom(p.sourceKind), confirmed].compactMap { $0 }.joined(separator: " · ")
        }
        return PlannedRunPage(day: Dates.shortDay(c.plannedOn), title: c.title, facts: today.facts, steps: today.steps, target: target, notes: notes,
                              bare: today.steps.isEmpty && target == nil && notes == nil ? "The plan gives no steps, target or notes for this run." : nil,
                              source: today.source, plan: plan)
    }

    static func readFrom(_ kind: String) -> String? {
        switch kind {
        case "coach_screenshot": "read from a screenshot"
        case "coach_text": "read from your coach’s text"
        case "fit_workouts": "read from workout files"
        default: nil
        }
    }
}

/// The finished run beside the plan.
public enum PlannedRunDone: Equatable, Sendable {
    case run(id: String, title: String, facts: String, why: String)
    case note(String)

    /// nil when there is nothing to say: the run is today's or still to come.
    public static func build(_ answer: Cached<FinishedRun>?, plannedOn: String, today: String, zone: TimeZone?) -> PlannedRunDone? {
        guard let answer else { return plannedOn <= today ? .note("Could not check for a finished run.") : nil }
        guard let a = answer.value.activity else {
            return plannedOn < today ? .note("No finished run is matched to this one.") : nil
        }
        let day = zone.flatMap { z in Dates.instant(a.startedAt).map { Dates.shortDay(Dates.localDate($0, z)) } }
        let facts = [day, (a.elapsedS ?? a.movingS).map(EnduranceText.duration), a.distanceM.map(EnduranceText.distance)]
        return .run(id: a.id, title: ActivityListModel.title(a), facts: facts.compactMap { $0 }.joined(separator: " · "),
                    why: answer.value.matchedBy == "athlete" ? "You matched it to this plan." : "Matched because you ran it that day.")
    }
}
