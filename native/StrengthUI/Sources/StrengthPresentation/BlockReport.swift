// What a block of training did: how much was done, what moved lift by lift, and
// bodyweight. The account of the block is the server's (`block_review_evidence`).
// Below it, "Did it help?": what was measured once after each confirmed change,
// read as it was frozen and never worked out again (docs/rules/database.md).

import Foundation
import StrengthCore
import StrengthReads

/// A block in the list on the Strength page.
public struct BlockRow: Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// "Mon 12 Oct to Sun 29 Nov", "Since Mon 30 Nov".
    public var when: String
    public var choice: BlockChoice

    public init(id: String, name: String, when: String, choice: BlockChoice) {
        self.id = id
        self.name = name
        self.when = when
        self.choice = choice
    }

    public static let title = "Training blocks"
    public static let shown = 3
    public static let noSeason = "Blocks come from the phases of your season. Without one, this looks at the last 12 weeks."

    public static func build(_ runs: [BlockRun], today: String) -> [BlockRow] {
        guard !runs.isEmpty else {
            let from = Dates.day(fromNumber: (Dates.dayNumber(today) ?? 0) - 83)
            return [BlockRow(id: "last", name: "The last 12 weeks", when: "Since \(Dates.day(from, today: today))", choice: .days(from: from, to: today))]
        }
        return runs.filter { $0.startedOn <= today }.enumerated().map { i, run in
            // One that is confirmed to start later has not ended this. An older one
            // without an end belonged to a season that was replaced.
            let end = run.nextOn.flatMap { $0 <= today ? Dates.dayNumber($0) : nil }.map { Dates.day(Dates.day(fromNumber: $0 - 1), today: today) }
            let from = Dates.day(run.startedOn, today: today)
            return BlockRow(id: run.id, name: run.name, when: end.map { "\(from) to \($0)" } ?? "\(i == 0 ? "Since" : "Started") \(from)",
                            choice: .run(phaseId: run.phaseId, startedOn: run.startedOn))
        }
    }
}

public struct BlockReport: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// "42 sets".
        public var sets: String
        /// "Up 8 kg".
        public var change: String
        public var isSaid: Bool
        /// "140 kg, then 148 kg".
        public var levels: String?
        public var line: [DrawnPoint]
        public var spoken: String { [name, change, levels, sets].compactMap { $0 }.joined(separator: ". ") }
    }
    /// "Mon 12 Oct to Sun 22 Nov · 6 weeks".
    public var dates: String
    public var lead: String?
    /// "17 workouts, 236 working sets. 18 workouts were planned."
    public var done: String
    /// "Interrupted by travel, 3 to 9 Nov".
    public var breaks: [String]
    public var rows: [Row]
    public var more: String?
    public var bodyweight: Row?
    public var from: String
    public var to: String

    /// One result for a list of blocks: what moved, else how much was done.
    public var result: String { lead ?? done }

    public static let shown = 5
    public static let about = "Estimated max: the middle of the first three sessions, then of the last three. One session's own can be higher or lower."
    public static let counted = [
        "The first figure is the middle of the block's first sessions (up to three), the second of its last.",
        "“Up” or “down” takes more than 5% and more than that lift usually swings from one session to the next.",
        "The lines hold the best set of each session, all to one scale. It shows what came with the block, not what caused it.",
    ]

    public static func build(_ d: BlockReportData, unit: LoadUnit, today: String, timeZone: TimeZone) -> BlockReport {
        let w = d.evidence.window, from = Dates.dayNumber(w.from) ?? 0, to = Dates.dayNumber(w.to) ?? 0
        let bests = Dictionary(grouping: d.bests, by: \.exerciseId).mapValues { all in
            all.compactMap { p in Dates.instant(p.performedAt).map { (day: Dates.localDay($0, timeZone), value: p.bestE1rmKg) } }.sorted { $0.day < $1.day }
        }
        let sets = Dictionary(grouping: d.sets, by: \.exerciseId).mapValues { $0.reduce(0) { $0 + $1.sets } }
        struct Draft { var row: Row; var move: LiftMove; var series: [(day: Int, value: Double)] }
        let drafts = d.evidence.strength.lifts.map { lift -> Draft in
            let all = (bests[lift.exerciseId] ?? []).filter { $0.day <= to }, inside = all.filter { $0.day >= from }
            var row = Row(id: lift.exerciseId, name: lift.name, sets: TrendsText.count(sets[lift.exerciseId] ?? 0, "set"), change: "", isSaid: false, line: [])
            guard let a = lift.start?.medianKg else {
                row.change = marked(lift, unit)
                return Draft(row: row, move: .unknown, series: [])
            }
            let b = lift.end?.medianKg
            let move = LiftMove.judge(from: a, of: lift.start?.n ?? 0, to: b, of: lift.end?.n ?? 0, swing: LiftMove.swing(all.map(\.value)))
            row.isSaid = move.isSaid
            row.change = b == nil ? "One session" : LiftMove.words(move, from: a, to: b, unit: unit) ?? "Too few sessions to say"
            row.levels = b.map { "\(DisplayLoad.formatLoadWithUnit(a, unit)), then \(DisplayLoad.formatLoadWithUnit($0, unit))" }
                ?? DisplayLoad.formatLoadWithUnit(a, unit)
            return Draft(row: row, move: move, series: inside.count > 1 ? inside : [])
        }
        let lines = LiftRow.draw(drafts.map(\.series), from: from, to: to)
        let rows = zip(drafts, lines).map { d, line -> Row in
            var row = d.row
            row.line = line
            return row
        }
        let weeks = d.evidence.plan.weeks ?? [], done = weeks.reduce(0) { $0 + $1.sessions }, planned = weeks.reduce(0) { $0 + $1.planned }
        let total = d.sets.reduce(0) { $0 + $1.sets }
        let length = w.days >= 14 ? "\(TrendsText.count(Int((Double(w.days) / 7).rounded()), "week"))" : TrendsText.count(w.days, "day")
        return BlockReport(
            dates: "\(Dates.day(w.from, today: today)) to \(w.inProgress ? "today" : Dates.day(w.to, today: today)) · \(length)\(w.inProgress ? " so far" : "")",
            lead: LiftMove.lead(drafts.map { ($0.row.name, $0.move) }),
            // Two counts, never one over the other (AGENTS.md, Weekly summary).
            done: "\(TrendsText.count(done, "workout")), \(TrendsText.count(total, "working set"))." + (planned > 0 ? " \(TrendsText.count(planned, "workout was", "workouts were")) planned." : ""),
            breaks: (d.evidence.plan.disruptions ?? []).filter { $0.kind != "running_gap" }.map { interrupted($0, today) }, rows: rows,
            more: d.evidence.strength.moreLifts > 0 ? "\(TrendsText.count(d.evidence.strength.moreLifts, "other lift")) trained less often." : nil,
            bodyweight: weight(d.weighIns, unit, timeZone), from: w.from, to: w.to)
    }

    /// No estimate can be made: the first and the last at the weight done most.
    private static func marked(_ lift: BlockEvidence.Lift, _ unit: LoadUnit) -> String {
        guard let b = lift.benchmarks.first, let first = b.baseline?.value else { return lift.exposures == 0 ? "Not trained" : "No sets to compare" }
        func said(_ v: Double) -> String { TrendsText.short(v) + (b.measure == "seconds" ? " s" : " reps") }
        let load = b.loadKg.map { $0 == 0 ? "no added weight" : DisplayLoad.formatLoadWithUnit($0, unit) } ?? "one weight"
        return b.latest?.value.map { "\(said(first)), then \(said($0)), at \(load)" } ?? "\(said(first)) at \(load), once"
    }

    static func interrupted(_ d: BlockEvidence.Disruption, _ today: String) -> String {
        let what = d.kind == "total_inactivity" ? "a break" : d.kind
        let until = d.endsOn.map { $0 == d.startsOn ? "" : " to \(Dates.day($0, today: today))" } ?? ", still going on"
        return "Interrupted by \(what): \(Dates.day(d.startsOn, today: today))\(until)."
    }

    /// The middle of the first readings and of the last, up to three each, two weeks apart or more.
    static func weight(_ all: [WeighIn], _ unit: LoadUnit, _ zone: TimeZone) -> Row? {
        let known = all.compactMap { w in Dates.instant(w.measuredAt).map { (day: Dates.localDay($0, zone), value: w.weightKg) } }.sorted { $0.day < $1.day }
        guard let first = known.first, let last = known.last, last.day - first.day >= 14 else { return nil }
        let n = max(1, min(3, known.count / 2)), a = SideBySide.median(known.prefix(n).map(\.value)), b = SideBySide.median(known.suffix(n).map(\.value))
        let steps = zip(known, known.dropFirst()).map { abs($1.value - $0.value) }
        // Half a kilogram is water, whoever weighs in.
        let isClear = abs(b - a) > max(0.5, steps.count < 5 ? 1 : SideBySide.median(steps) / 0.954 * 2)
        return Row(id: "bodyweight", name: "Bodyweight", sets: TrendsText.count(known.count, "weigh-in"),
                   change: isClear ? "\(b > a ? "Up" : "Down") \(LiftMove.difference(a, b, unit))" : "About the same", isSaid: isClear,
                   levels: "\(DisplayLoad.formatLoadWithUnit(a, unit)), then \(DisplayLoad.formatLoadWithUnit(b, unit))", line: [])
    }
}

// MARK: Did it help?

/// A change the athlete agreed to, and what was measured once after it.
public struct ChangeRow: Identifiable, Equatable, Sendable {
    public var id: String
    /// "A deload · volume down 40%".
    public var title: String
    /// "Barbell Squat · Mon 2 Nov to Sun 8 Nov".
    public var when: String
    public var facts: [String]
    /// "Measured Mon 16 Nov.", "To be measured on Tue 12 Jan."
    public var state: String

    public static let title = "Did it help?"
    public static let about = "Each change you agreed to, measured once and kept as it was. It shows what came after, not what caused it."
    public static let empty = "No changes yet. When you agree to one, like a lighter week, what was measured before and after it stands here."
    public static let shown = 2

    /// `during`: only those that overlap these days.
    public static func build(_ d: StrengthChangesData, during days: (from: String, to: String)? = nil, unit: LoadUnit, today: String) -> [ChangeRow] {
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let outcomes = Dictionary(d.outcomes.map { ($0.proposalId, $0) }, uniquingKeysWith: { a, _ in a })
        return d.changes.filter { c in days.map { c.startsOn <= $0.to && c.endsOn >= $0.from } ?? true }.map { c in
            let scope = c.exerciseId.map { names[$0] ?? "One lift" } ?? (c.modality == "both" ? "Lifting and running" : "Lifting")
            let outcome = outcomes[c.id]
            let state: String = if let outcome { "Measured \(Dates.day(outcome.evaluatedOn, today: today))." } else if let on = c.checkBackOn {
                on > today ? "To be measured on \(Dates.day(on, today: today))." : "Not measured yet."
            } else { "Made before changes were measured." }
            return ChangeRow(id: c.id, title: "\(TodayLine.kind(c.kind)): \(TodayLine.change(c.change))",
                             when: "\(scope) · \(Dates.day(c.startsOn, today: today))" + (c.endsOn == c.startsOn ? "" : " to \(Dates.day(c.endsOn, today: today))"),
                             facts: outcome.map { facts($0.outcome, names, unit) } ?? [], state: state)
        }
    }

    static func facts(_ o: ChangeOutcome.Outcome, _ names: [String: String], _ unit: LoadUnit) -> [String] {
        let m = o.measures
        var out: [String] = []
        for lift in m.e1rm ?? [] {
            guard let a = lift.beforeKg, let b = lift.afterKg, let name = names[lift.exerciseId] else { continue }
            // The band is the outcome's own, frozen with it.
            let where_ = switch lift.vsBand { case "above": "higher"; case "below": "lower"; default: "about the same" }
            out.append("\(name): best estimate \(DisplayLoad.formatLoadWithUnit(a, unit)) in the \(TrendsText.count(o.windows.before.days, "day")) before, "
                + "\(DisplayLoad.formatLoadWithUnit(b, unit)) in the \(TrendsText.count(o.windows.after.days, "day")) after, \(where_).")
        }
        for lift in m.rpeAtLoad ?? [] {
            guard let kg = lift.loadKg, let a = lift.before?.hardest, let b = lift.since?.hardest, let name = names[lift.exerciseId] else { continue }
            out.append("\(name) at \(DisplayLoad.formatLoadWithUnit(kg, unit)): hardest set rated \(TrendsText.short(a)) before, \(TrendsText.short(b)) since.")
        }
        if let after = m.repFloor?.after, after.sets > 0 {
            out.append("Of \(TrendsText.count(after.sets, "set")) after it, \(after.reached) reached the planned reps.")
        }
        if let c = m.workingSets, let before = c.before, let during = c.during, let after = c.after {
            func over(_ n: Int, _ days: ChangeOutcome.Days) -> String { "\(TrendsText.count(n, "set")) in \(TrendsText.count(days.days, "day"))" }
            out.append("\(over(before, o.windows.before)) before, \(over(during, o.windows.during)) during, \(over(after, o.windows.after)) after.")
        }
        if out.isEmpty {
            if let c = m.liftingSessions, let before = c.before, let after = c.after {
                return ["\(TrendsText.count(before, "workout")) in the \(o.windows.before.days) days before, \(after) in the \(o.windows.after.days) days after. Too little else to compare."]
            }
            return ["Too little was logged before and after to compare."]
        }
        return out
    }
}
