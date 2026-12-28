// "Is this week big?": one Monday week beside the same days of the six before
// it, in running time, downhill and training load, and beside the plan so far.
// The load range and the spike cap are the server's, and a rule that holds
// running back is said in its own words. No limit of this file's own.

import Foundation
import StrengthReads

public struct BigWeek: Equatable, Sendable {
    /// "Is this week big?", or "Was this week big?" once it is over.
    public var title: String
    /// "Bigger than usual so far."
    public var answer: String
    /// Only what is out of the usual, off the plan or held by a rule.
    public var lines: [String]

    public struct Facts: Sendable {
        /// The Monday of the week shown.
        public var monday: String
        public var today: String
        public var timeZone: TimeZone
        public var data: BuildUpData
        public var load: LoadTrendData?
        public var legs: LegsTrendData?
        /// Why running is held, when this page does not say it already.
        public var hold: String?

        public init(monday: String, today: String, timeZone: TimeZone, data: BuildUpData, load: LoadTrendData? = nil, legs: LegsTrendData? = nil,
                    hold: String? = nil) {
            self.monday = monday
            self.today = today
            self.timeZone = timeZone
            self.data = data
            self.load = load
            self.legs = legs
            self.hold = hold
        }
    }

    /// All parts at once; only the runs have to be there.
    public static func read(_ reads: any OnTrackReads, monday: String, today: String, timeZone: TimeZone, saysHold: Bool) async -> Cached<BigWeek>? {
        let window = TrendWindow.ending(today, weeks: WeekSizeModel.span), trends = reads as? any TrainingTrendsReads
        async let data = reads.buildUp(today: today)
        async let load = trends?.loadTrend(window)
        async let legs = trends?.legsTrend(window)
        async let picture = saysHold ? (reads as? any TrainingWeekReads)?.picture() : nil
        guard let runs = await data else { return nil }
        // A hold belongs to the day it was made for.
        let held = await picture.flatMap { p -> String? in
            guard p.value.asOf.hasPrefix(today), case .held(let why) = p.value.runningHold else { return nil }
            return why.sentence
        }
        let facts = Facts(monday: monday, today: today, timeZone: timeZone, data: runs.value, load: await load?.value, legs: await legs?.value, hold: held)
        return build(facts).map { Cached(value: $0, fetchedAt: runs.fetchedAt, stale: runs.stale) }
    }

    /// nil: a week to come, too little before it, or nothing run in any of them.
    public static func build(_ f: Facts) -> BigWeek? {
        guard let monday = Dates.dayNumber(f.monday), let today = Dates.dayNumber(f.today), today >= monday else { return nil }
        let runs = TrackDay.all(f.data.runs, f.timeZone)
        guard let first = runs.first?.day else { return nil }
        let isNow = today <= monday + 6
        let title = isNow ? "Is this week big?" : "Was this week big?"
        // Today counts once something was run on it.
        let end = !isNow ? monday + 6 : runs.contains { $0.day == today } ? today : today - 1
        let days = end - monday
        let hold = isNow ? f.hold : nil
        guard days >= 0 else { return hold.map { BigWeek(title: title, answer: "The week has only begun.", lines: [$0]) } }
        let soFar = days < 6, back = (1...6).map { monday - 7 * $0 }.filter { $0 >= first - 6 }
        // The server's own least for "your usual" is three weeks.
        guard back.count >= 3 else { return hold.map { BigWeek(title: title, answer: "Too few weeks before this one to say.", lines: [$0]) } }

        var over: [String] = [], under: [String] = [], lines: [String] = [], more: [String] = []
        func week(_ start: Int) -> [TrackDay] { runs.filter { (start...start + days).contains($0.day) } }
        func beside(_ kind: OnTrack.Kind, _ name: String, _ words: (Double) -> String, _ of: ([TrackDay]) -> (value: Double, unknown: Int)?) {
            let before = back.compactMap { of(week($0)) }
            guard let now = of(week(monday)), before.count >= 3, let low = before.map(\.value).min(), let high = before.map(\.value).max() else { return }
            let usual = low == high ? words(low) : "\(words(low)) to \(words(high))"
            let of = "\(TrendsText.count(before.count, "week")) before"
            // What nobody measured can only make a week bigger.
            // Past the range by more than "about the same" is.
            if OnTrack.Tolerance.standing(now.value, high, kind) == .ahead, !before.contains(where: { $0.unknown > 0 }) {
                over.append(name)
                lines.append("\(name) \(words(now.value)): more than in any of the \(of)\(soFar ? " by this day" : "") (\(usual)).")
            } else if OnTrack.Tolerance.standing(now.value, low, kind) == .behind, now.unknown == 0 {
                under.append(name)
                lines.append("\(name) \(words(now.value)): less than in any of the \(of)\(soFar ? " by this day" : "") (\(usual)).")
            }
        }
        beside(.time, "Running time", OnTrackText.time) { days in
            let known = days.compactMap(\.moving)
            return days.isEmpty || !known.isEmpty ? (known.reduce(0, +), days.count - known.count) : nil
        }
        beside(.descent, "Downhill", { EnduranceText.height($0) }) { days in
            let hilly = days.filter { !$0.isFlat }, known = hilly.compactMap(\.down)
            return hilly.isEmpty || !known.isEmpty ? (known.reduce(0, +), hilly.count - known.count) : nil
        }

        if let w = f.load?.weeks.first(where: { $0.weekStart == f.monday }), w.coverageMet, let low = w.usualMinAu, let high = w.usualMaxAu {
            let au = (w.loadAu ?? 0) + (w.loadAuEst ?? 0)
            if au > high {
                over.append("Training load")
                lines.append("Training load \(EnduranceText.whole(au)), lifting and running: \(soFar ? "already " : "")above your usual week (\(TrendsText.range(low, high))).")
            } else if !soFar, au < low, w.ratedSessions + w.estimatedSessions == w.sessions, w.withheldSessions == 0 {
                under.append("Training load")
                lines.append("Training load \(EnduranceText.whole(au)), lifting and running: below your usual week (\(TrendsText.range(low, high))).")
            }
        }
        if let w = f.legs?.weeks.first(where: { $0.weekStart == f.monday }), let long = w.longRunMin, let cap = w.longRunMinCap, long > cap {
            more.append("Longest run \(OnTrackText.time(long)): past the \(OnTrackText.time(cap)) the spike cap allowed that day.")
        }
        if let plan = plan(f, monday: monday, end: end, soFar: soFar, mine: week(monday)) { more.append(plan) }

        let answer = over.isEmpty ? under.isEmpty ? "No, about your usual" : "No, smaller than usual"
            : under.isEmpty ? "Yes, bigger than usual" : "Bigger in some ways, smaller in others"
        // A rule comes first, then the plan, then what is unusual.
        return BigWeek(title: title, answer: answer + (soFar ? " so far." : "."), lines: Array(([hold].compactMap { $0 } + more + lines).prefix(OnTrack.most)))
    }

    /// The plan's hours up to the same day, only when they are apart.
    private static func plan(_ f: Facts, monday: Int, end: Int, soFar: Bool, mine: [TrackDay]) -> String? {
        let due = f.data.planned.map(\.content).filter { p in Dates.dayNumber(p.plannedOn).map { (monday...end).contains($0) } ?? false }
        let minutes = due.compactMap(\.durationMin), known = mine.compactMap(\.moving)
        let isPartial = f.data.planUnread.contains { $0.isEmpty || Dates.dayNumber($0).map { (monday...end).contains($0) } ?? true }
        // The plan is read for so many days back, and part of a week is not the week.
        guard let today = Dates.dayNumber(f.today), monday >= today - BuildUpData.planBefore else { return nil }
        guard !due.isEmpty, minutes.count == due.count, !isPartial, known.count == mine.count else { return nil }
        let its = minutes.reduce(0, +), ours = known.reduce(0, +)
        let when = soFar ? " so far" : ""
        switch OnTrack.Tolerance.standing(ours, its, .time) {
        case .same: return nil
        case .behind: return "Behind the plan\(when): it had \(OnTrackText.time(its)) of running, you ran \(ours == 0 ? "none" : OnTrackText.time(ours))."
        case .ahead: return "Ahead of the plan\(when): it had \(OnTrackText.time(its)) of running, you ran \(OnTrackText.time(ours))."
        }
    }
}
