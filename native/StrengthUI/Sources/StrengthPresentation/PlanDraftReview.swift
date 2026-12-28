// A coach's draft, reviewed: what a yes adds, date by date, what is already on
// those dates and stays, and how each day differs from the planned day most
// like it. Confirming only ever adds, and the page says so first.

import Foundation
import StrengthCore
import StrengthReads

public struct PlanDraftChange: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case same, changed, added, missing }
    public var id: String
    public var name: String
    public var kind: Kind
    /// In the planned day it is set beside.
    public var before: String?
    public var after: String?
    /// "Changed", "New", "Not in the draft", "Same".
    public var word: String {
        switch kind {
        case .same: "Same"
        case .changed: "Changed"
        case .added: "New"
        case .missing: "Not in the draft"
        }
    }
}

public struct PlanDraftDayPage: Equatable, Sendable, Identifiable {
    public var id: String
    public var when: String
    public var title: String
    public var notes: String?
    public var lifts: [PlanCardLift]
    /// "Lower A is already on this date and stays."
    public var already: [String]
    /// "Beside Lower A, Tue 5 Jan"; nil when nothing planned is like it.
    public var beside: String?
    public var changes: [PlanDraftChange]
}

public struct PlanDraftPage: Equatable, Sendable, Identifiable {
    public var id: String
    public var revision: Int
    public var name: String
    /// "Adds 3 days, 4 to 8 Jan."
    public var lead: String
    public var warnings: [String]
    public var days: [PlanDraftDayPage]
    /// The coach says the lifter's own coach wrote it, which only the lifter can know.
    public var needsAttest: Bool
    public var guardrails: [String]

    public static let rule = "A yes adds these days. It changes and removes nothing that is already on your plan."
    public static let claim = "The coach says this is a program your own coach wrote. It cannot check that, so it kept the program as written and is showing you what the safety rules say. Confirm only if it is your coach’s."
    public static let attest = "This is the program my coach wrote"
}

public enum PlanDraftReview {
    public static func page(_ draft: PlanDraftContent, live: [PlanBoardDay], today: String, unit: LoadUnit) -> PlanDraftPage {
        let s = draft.summary
        var warnings: [String] = []
        if let same = s.sameNameAs { warnings.append("You already have a program called \(same). Confirming adds a second one.") }
        let days = draft.days.map { day($0, live: live, today: today, unit: unit) }
        if draft.days.isEmpty { warnings.append("This draft has no days yet.") }
        return PlanDraftPage(
            id: s.id, revision: s.revision, name: s.name, lead: lead(draft.days), warnings: warnings, days: days,
            needsAttest: s.review?.authoredBy == .humanCoach,
            guardrails: (s.review?.warnings ?? []).map { n in
                (n.scheduledDate.map { Dates.shortDay($0) + ": " } ?? "") + n.reason
                    + (n.downgradedFrom != nil ? " (would have been refused as the coach’s own plan)" : "")
            })
    }

    static func lead(_ days: [PlanBoardDay]) -> String {
        let dates = days.compactMap(\.scheduledDate).sorted()
        let n = "Adds \(PlanWords.count(days.count, "day"))"
        guard let a = dates.first, let b = dates.last else { return n + "." }
        let undated = days.count - dates.count
        return n + ", \(PlanWeekText.range(a, b))" + (undated > 0 ? ", \(undated) with no date" : "") + "."
    }

    static func day(_ d: PlanBoardDay, live: [PlanBoardDay], today: String, unit: LoadUnit) -> PlanDraftDayPage {
        let lifts = PlanDayPage.lifts(d.rows, unit: unit)
        let there = live.filter { $0.scheduledDate != nil && $0.scheduledDate == d.scheduledDate }
        let like = closest(d, live)
        return PlanDraftDayPage(
            id: d.id, when: d.scheduledDate.map { Dates.day($0, today: today) } ?? "Day \(d.dayIndex + 1)", title: DayTitle.of(d.label, index: d.dayIndex),
            notes: PlanWords.notes([d.notes]).first, lifts: lifts,
            already: there.map { "\(DayTitle.of($0.label, index: $0.dayIndex)) is already on this date and stays." },
            beside: like.map { "Beside \(DayTitle.of($0.label, index: $0.dayIndex))" + ($0.scheduledDate.map { ", \(Dates.shortDay($0))" } ?? "") },
            changes: like.map { changes(from: $0, to: d, unit: unit) } ?? [])
    }

    /// The most alike planned day at the coach drafts' own threshold; a tie goes to the nearest date.
    static func closest(_ d: PlanBoardDay, _ live: [PlanBoardDay]) -> PlanBoardDay? {
        let mine = d.rows.map(\.exerciseId), on = d.scheduledDate.flatMap(Dates.dayNumber)
        func far(_ o: PlanBoardDay) -> Int { on.flatMap { a in o.scheduledDate.flatMap(Dates.dayNumber).map { abs($0 - a) } } ?? .max }
        return live.map { ($0, CoachDrafts.jaccard(mine, $0.rows.map(\.exerciseId))) }.filter { $0.1 >= CoachDrafts.similarityThreshold }
            .min { a, b in a.1 != b.1 ? a.1 > b.1 : (far(a.0), a.0.id) < (far(b.0), b.0.id) }?.0
    }

    /// Lift by lift, warm-ups included, in the draft's order and then what it leaves out.
    static func changes(from old: PlanBoardDay, to new: PlanBoardDay, unit: LoadUnit) -> [PlanDraftChange] {
        func whole(_ day: PlanBoardDay) -> [(id: String, name: String, text: String)] {
            var seen: [String] = []
            for r in day.rows where !seen.contains(r.exerciseId) { seen.append(r.exerciseId) }
            return seen.map { id in
                let rows = day.rows.filter { $0.exerciseId == id }
                return (id, rows[0].exerciseName, rows.map { row($0, unit: unit) }.joined(separator: " · "))
            }
        }
        let before = whole(old), after = whole(new)
        return after.map { a in
            let was = before.first { $0.id == a.id }?.text
            return PlanDraftChange(id: a.id, name: a.name, kind: was == nil ? .added : was == a.text ? .same : .changed, before: was, after: a.text)
        } + before.filter { b in !after.contains { $0.id == b.id } }.map {
            PlanDraftChange(id: $0.id, name: $0.name, kind: .missing, before: $0.text, after: nil)
        }
    }

    /// Everything a yes would change about how the row is done.
    static func row(_ r: PlanBoardRow, unit: LoadUnit) -> String {
        [(r.setType == .warmup ? "warm-up " : "") + PlanDayPage.scheme(r, unit: unit), r.targetRpe.map { "RPE \(JSNumber.string($0))" },
         r.restSeconds.map { "rest \(PlanCells.clock($0))" }].compactMap { $0 }.joined(separator: ", ")
    }
}
