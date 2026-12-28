// Rest and pacing: the rest taken between sets beside the one planned, how the
// reps and the effort go from the first set to the last, and how long a session
// takes. A set without a timed rest, or without a rating, is left out and never
// guessed (AGENTS.md, RPE).

import Foundation
import StrengthCore
import StrengthReads

public struct Pacing: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// "2 min 20 s rest", the middle one.
        public var rest: String?
        /// "planned 3 min".
        public var planned: String?
        /// Where the middle half of the rests and the plan are, 0 to 1 of the longest drawn.
        public var half: ClosedRange<Double>?
        public var plan: Double?
        /// "Reps 5, 5, 4".
        public var reps: String?
        /// "Effort 7 to 9".
        public var effort: String?
        public var spoken: String {
            [name, rest, planned, reps.map { $0 + " from set to set" }, effort.map { $0 + " from the first set to the last" }].compactMap { $0 }.joined(separator: ". ")
        }
    }
    public var lead: String?
    /// What is said first, then the lifts done most often.
    public var rows: [Row]
    /// "A session usually takes 64 min, most of them 55 to 72."
    public var length: String?

    public static let title = "Rest and pacing"
    public static let empty = "This needs three sessions of a lift with two or more sets at one weight."
    public static let shown = 4
    public static let counted = [
        "Rest is timed from one set logged to the next, so doing the set is in it. It is compared with the plan where the plan had one, but not inside a superset.",
        "“Shorter” is when three in four rests were under the plan, “longer” when three in four were over it by a minute or more.",
        "Reps are the usual ones of the first set, the second and so on, at one weight. Effort is only from sessions where you rated both the first and the last of them.",
    ]
    /// Rests needed, over how many sessions.
    static let fewest = (rests: 8, sessions: 3)

    public static func window(_ today: String) -> TrendWindow { .ending(today, weeks: 13) }

    /// Consecutive working sets of one lift in one session.
    private struct Bout {
        var sets: [PacedSet]
        /// The longest row of sets at one weight.
        var straight: [PacedSet] {
            var best: [PacedSet] = [], now: [PacedSet] = []
            for set in sets {
                if let last = now.last, last.loadKg != set.loadKg { now = [] }
                now.append(set)
                if now.count > best.count { best = now }
            }
            return best
        }
    }

    public static func build(_ d: PacingData, weeks: Int, timeZone: TimeZone) -> Pacing? {
        let from = (Dates.dayNumber(d.window.today) ?? 0) - 7 * weeks
        func isIn(_ day: Int?) -> Bool { day.map { $0 > from } ?? false }
        let sets = d.sets.filter { isIn(Dates.instant($0.performedAt).map { Dates.localDay($0, timeZone) }) }
        let planned = Dictionary(d.planned.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        struct Draft { var row: Row; var sessions: Int; var middle: Double?; var half: ClosedRange<Double>?; var plan: Double?; var isShort = false; var isLong = false; var lost = 0 }

        let drafts = Dictionary(grouping: sets, by: \.exerciseId).compactMap { id, sets -> Draft? in
            let bouts = Dictionary(grouping: sets, by: \.sessionId).values.map { Bout(sets: $0) }
            let straight = bouts.map(\.straight).filter { $0.count >= 2 }
            guard straight.count >= fewest.sessions else { return nil }
            var draft = Draft(row: Row(id: id, name: names[id] ?? "Unknown exercise"), sessions: bouts.count)

            // The first set's rest was before another lift, or a warm-up.
            let after = bouts.flatMap { $0.sets.dropFirst() }
            var rests: [(session: String, rest: Double, plan: Double)] = [], isSuperset = false
            for set in after {
                guard let rx = set.prescriptionId.flatMap({ planned[$0] }) else { continue }
                if rx.supersetGroup != nil { isSuperset = true } else if let rest = set.restSeconds, let plan = rx.restSeconds, plan > 0 {
                    rests.append((set.sessionId, Double(rest), Double(plan)))
                }
            }
            if rests.count >= fewest.rests, Set(rests.map(\.session)).count >= fewest.sessions {
                let taken = rests.map(\.rest), gap = rests.map { $0.rest - $0.plan }, plans = rests.map(\.plan)
                let plan = SideBySide.median(plans), low = plans.min()!, high = plans.max()!
                draft.middle = SideBySide.median(taken)
                draft.half = SideBySide.quantile(taken, 0.25)...SideBySide.quantile(taken, 0.75)
                draft.plan = plan
                draft.isShort = SideBySide.quantile(gap, 0.75) < 0 && SideBySide.median(gap) <= -max(15, 0.15 * plan)
                draft.isLong = SideBySide.quantile(gap, 0.25) >= 60
                draft.row.planned = low == high ? "planned \(time(low))" : "planned \(time(low)) to \(time(high))"
            } else {
                let taken = after.compactMap(\.restSeconds).map(Double.init)
                if isSuperset { draft.row.planned = "in a superset" } else if taken.count >= fewest.rests {
                    draft.middle = SideBySide.median(taken)
                    draft.half = SideBySide.quantile(taken, 0.25)...SideBySide.quantile(taken, 0.75)
                    draft.row.planned = "no planned rest to compare"
                }
            }
            draft.row.rest = draft.middle.map { "\(time($0)) rest" }

            // The usual number of sets, and the usual reps of each.
            let counts = Dictionary(grouping: straight, by: \.count).mapValues(\.count)
            let k = counts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 2, whole = straight.filter { $0.count >= k }
            let reps = (0..<k).map { i in middle(whole.map { $0[i].reps }) }
            if whole.count >= fewest.sessions { draft.row.reps = "Reps " + reps.map(String.init).joined(separator: ", ") }
            let rated = whole.compactMap { s in s[0].rpe.flatMap { a in s[k - 1].rpe.map { (a, $0) } } }
            if rated.count >= fewest.sessions {
                let a = TrendsText.short(SideBySide.median(rated.map(\.0))), b = TrendsText.short(SideBySide.median(rated.map(\.1)))
                draft.row.effort = a == b ? "effort \(a) throughout" : "effort \(a) to \(b)"
            }
            draft.lost = whole.count >= fewest.sessions ? reps[0] - reps[k - 1] : 0
            return draft.row.rest == nil && draft.row.reps == nil ? nil : draft
        }
        .sorted { a, b in
            let x = a.isShort || a.isLong, y = b.isShort || b.isLong
            return x != y ? x : a.sessions != b.sessions ? a.sessions > b.sessions : (a.row.name, a.row.id) < (b.row.name, b.row.id)
        }

        // One scale, so a longer bar is a longer rest.
        let longest = max(60, drafts.flatMap { [$0.half?.upperBound, $0.plan].compactMap { $0 } }.max() ?? 0) * 1.1
        let rows = drafts.map { d -> Row in
            var row = d.row
            row.half = d.half.map { $0.lowerBound / longest...$0.upperBound / longest }
            row.plan = d.plan.map { $0 / longest }
            return row
        }
        let minutes = d.lengths.filter { !$0.isOver4h && isIn(Dates.dayNumber($0.localDate)) }.compactMap(\.minutes)
        let length: String? = minutes.count < 3 ? nil : {
            let low = Int(SideBySide.quantile(minutes, 0.25).rounded()), high = Int(SideBySide.quantile(minutes, 0.75).rounded())
            return "A session usually takes \(Int(SideBySide.median(minutes).rounded())) min" + (low == high ? "." : ", half of them \(low) to \(high).")
        }()
        guard !rows.isEmpty || length != nil else { return nil }
        let short = drafts.filter(\.isShort).map(\.row.name), long = drafts.filter(\.isLong).map(\.row.name)
        let lost = short.count == 1 ? drafts.first(where: \.isShort)?.lost ?? 0 : 0
        let said = [short.isEmpty ? nil : "You rest less than planned on \(TrendsText.list(short))." + (lost > 0 ? " Its last set is usually \(TrendsText.count(lost, "rep")) short of the first." : ""), long.isEmpty ? nil : "You rest longer than planned on \(TrendsText.list(long))."]
            .compactMap { $0 }.joined(separator: " ")
        return Pacing(lead: !said.isEmpty ? said : drafts.contains { $0.plan != nil } ? "Your rest is about as planned." : nil, rows: rows, length: length)
    }

    /// One that was really done: never 4.5 reps.
    private static func middle(_ v: [Int]) -> Int { v.sorted()[(v.count - 1) / 2] }

    /// "90 s", "2 min 20 s", "3 min": to five seconds, which is as sure as it is.
    static func time(_ seconds: Double) -> String {
        let s = Int((seconds / 5).rounded()) * 5
        if s < 120 { return "\(s) s" }
        return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s"
    }
}
