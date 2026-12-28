// "Your week": one page that closes a week and opens the next. Pure, over reads
// the other screens already make. Every sum, status, range and flag is the
// server's or another screen's model; this file only picks the week, puts the
// words in order and leaves out what has nothing to say. Planned and done stand
// side by side and are never divided. What was not read is named, never zero.

import Foundation
import StrengthCore
import StrengthReads

public typealias WeekReviewReads = TrainingWeekReads & TrainingTrendsReads & RunningPlanReads

/// What one reading of the page holds. nil is "not read", never "none".
public struct WeekReviewFacts: Sendable {
    /// The Monday of the week shown, and the account's day.
    public var monday: String
    public var today: String
    public var week: TrainingWeek?
    public var next: TrainingWeek?
    public var runs: RunningPlanState?
    public var lifts: StrengthPanelData?
    public var noticing: NoticingData?
    public var body: BodyData?
    /// Saved copies only, while the server is asked: what is missing is on its way.
    public var isFirstLook = false

    public init(monday: String, today: String) {
        self.monday = monday
        self.today = today
    }

    /// The parts that are asked for. Body signals are only known for the last
    /// seven days, and a week whose next one is over opens nothing.
    var gap: Int { (Dates.dayNumber(monday) ?? 0) - (Dates.weekStart(today).flatMap(Dates.dayNumber) ?? 0) }
    var asksNext: Bool { gap >= -7 }
    var asksBody: Bool { isNear(today) }

    /// In the week shown, or the Monday after it.
    func isNear(_ day: String) -> Bool {
        guard let first = Dates.dayNumber(monday), let n = Dates.dayNumber(day) else { return false }
        return (first...first + 7).contains(n)
    }

    /// All parts at once, each allowed to fail alone. The age is the oldest saved part's.
    public static func read(_ reads: any WeekReviewReads, monday: String, today: String) async -> Cached<WeekReviewFacts>? {
        var facts = WeekReviewFacts(monday: monday, today: today)
        facts.isFirstLook = SavedCopy.isOn
        let away = facts.gap / 7, asksNext = facts.asksNext, asksBody = facts.asksBody
        let after = Dates.dayNumber(monday).map { Dates.day(fromNumber: $0 + 7) } ?? monday
        async let week = part(true, away, monday, { await reads.week(offset: $0) }, { $0.weekStart })
        async let next = part(asksNext, away + 1, after, { await reads.week(offset: $0) }, { $0.weekStart })
        async let runs = part(asksNext, away + 1, after, { await reads.runningPlan(week: $0) }, { $0.weekStart })
        async let lifts = reads.strengthPanel(TrendWindow.ending(today, weeks: WeekReview.reach))
        async let noticing = reads.noticing(TrendWindow.ending(today, weeks: 8))
        async let body = body(asksBody, reads, today)

        var ages: [(at: Date, stale: StaleReason?)] = []
        func keep<T>(_ answer: Cached<T>?) -> T? {
            guard let answer else { return nil }
            ages.append((answer.fetchedAt, answer.stale))
            return answer.value
        }
        facts.week = keep(await week)
        facts.next = keep(await next)
        facts.runs = keep(await runs)
        facts.lifts = keep(await lifts)
        facts.noticing = keep(await noticing)
        facts.body = keep(await body)
        let old = ages.filter { $0.stale != nil }
        guard let age = (old.isEmpty ? ages : old).min(by: { $0.at < $1.at }) else { return nil }
        return Cached(value: facts, fetchedAt: age.at, stale: age.stale)
    }

    private static func body(_ wanted: Bool, _ reads: any WeekReviewReads, _ today: String) async -> Cached<BodyData>? {
        wanted ? await reads.body(TrendWindow.ending(today, weeks: 4)) : nil
    }

    /// A week is asked for, and saved, by its distance from the current one. A
    /// copy saved last week therefore stands under another distance today: an
    /// answer for another week is not shown, and the right one is looked for.
    static func part<T: Sendable>(_ wanted: Bool, _ offset: Int, _ monday: String, _ read: @escaping @Sendable (Int) async -> Cached<T>?,
                                  _ weekStart: @Sendable (T) -> String) async -> Cached<T>? {
        guard wanted else { return nil }
        let answer = await read(offset)
        if let answer, weekStart(answer.value) == monday { return answer }
        for saved in 1...4 {
            guard var copy = await SavedCopy.of({ await read(offset + saved) }), weekStart(copy.value) == monday else { continue }
            if !SavedCopy.isOn { copy.stale = answer?.stale ?? .offline }
            return copy
        }
        return nil
    }
}

public struct WeekReview: Equatable, Sendable {
    /// What was done of one kind.
    public struct Done: Identifiable, Equatable, Sendable {
        public var id: String { title }
        public var title: String
        /// The mark it has in the week's picture. nil for what has none of its own.
        public var modality: Modality?
        public var value: String
        public var detail: String?
    }

    /// The one thing worth noticing, in another screen's words.
    public struct Remark: Equatable, Sendable {
        /// The flag of a lift, as Trends has it. nil: a safety sentence.
        public var lift: Notice?
        public var text: String
        /// Beside a safety sentence: the hold on running, when that says something else.
        public var detail: String?
        public var isSafety: Bool
    }

    public struct Coming: Identifiable, Equatable, Sendable {
        public struct Item: Identifiable, Equatable, Sendable {
            public var id: String
            /// nil: a race.
            public var modality: Modality?
            public var isDone: Bool
            public var text: String
            public var spoken: String
        }
        /// YYYY-MM-DD.
        public var id: String
        public var title: String
        public var items: [Item]
    }

    /// Seven days with what was done on each. Empty when nothing was.
    public var days: [StripDay]
    public var done: [Done]
    /// Said when the week was read and holds nothing.
    public var nothing: String?
    public var lifts: [Notice]
    public var remark: Remark?
    public var bodyTitle: String
    public var body: BodyModel?
    public var comingTitle: String
    public var coming: [Coming]
    /// The parts nobody answered for.
    public var unread: String?

    public static let doneTitle = "What you did"
    public static let liftsTitle = "Went up, or a new best"
    public static let unsent = "This phone still has something to send. It is not counted here yet."

    // MARK: Which week

    /// How many weeks the lifts are read for, and so how far back the page goes.
    public static let reach = 26

    /// The week the page opens on: the one that ends today, else the last full one.
    public static func opensOn(_ today: String) -> Int { Dates.dayNumber(today).map(isSunday) == true ? 0 : -1 }

    /// The Monday `away` weeks from the one `today` is in.
    public static func monday(_ away: Int, today: String) -> String {
        Dates.weekStart(today).flatMap(Dates.dayNumber).map { Dates.day(fromNumber: $0 + 7 * away) } ?? today
    }

    /// "Last week".
    public static func title(_ away: Int, today: String) -> String { WeekModel.name(monday(away, today: today), days: 7 * away) }

    /// "7 to 13 Dec".
    public static func range(_ monday: String) -> String {
        Dates.dayNumber(monday).map { PlanWeekText.range(monday, Dates.day(fromNumber: $0 + 6)) } ?? monday
    }

    /// The Monday of the week Today offers to look back on: on Sunday from 17:00,
    /// and on Monday, by the account's own clock.
    public static func offered(_ now: Date, _ zone: TimeZone) -> String? {
        let today = Dates.localDate(now, zone)
        guard let n = Dates.dayNumber(today) else { return nil }
        if isSunday(n) { return Dates.gregorian(zone).component(.hour, from: now) >= 17 ? monday(0, today: today) : nil }
        return monday(0, today: today) == today ? monday(-1, today: today) : nil
    }

    /// 1970-01-01 was a Thursday.
    private static func isSunday(_ n: Int) -> Bool { ((n + 3) % 7 + 7) % 7 == 6 }

    // MARK: Build

    public static func build(_ f: WeekReviewFacts, unit: LoadUnit, timeZone: TimeZone) -> WeekReview {
        let days = f.week.map(TrainingDays.init)
        let done = f.week.map { doneLines($0, unit) } ?? []
        let bodyIsOfWeek = f.body.map { f.isNear($0.window.today) } ?? false
        let bodyDay = f.body?.window.today ?? f.today
        let coming = coming(f)
        let strip = days.map { picture($0, f.today) } ?? []
        let hasMarks = strip.contains { !$0.marks.isEmpty }
        return WeekReview(
            days: hasMarks ? strip : [], done: done,
            nothing: f.week != nil && done.isEmpty && !hasMarks ? (f.gap == 0 ? "Nothing recorded so far this week." : "Nothing recorded in this week.") : nil,
            lifts: lifts(f, unit), remark: remark(f, timeZone),
            bodyTitle: "Your body, 7 days to \(Dates.shortDay(bodyDay))",
            body: bodyIsOfWeek ? f.body.flatMap { BodyModel.build($0, unit: unit, timeZone: timeZone) } : nil,
            comingTitle: f.gap == 0 ? "Next week" : Dates.weekStart(f.today) == f.today ? "This week" : "The rest of this week",
            coming: coming, unread: unread(f, bodyIsOfWeek)
        )
    }

    private static func unread(_ f: WeekReviewFacts, _ bodyIsOfWeek: Bool) -> String? {
        if f.isFirstLook { return nil }
        let missing = [
            f.week == nil ? "what you did" : nil, liftsAreRead(f) ? nil : "how your lifts moved", f.noticing == nil ? "what is worth noticing" : nil,
            f.asksBody && !bodyIsOfWeek ? "your body signals" : nil, f.asksNext && f.next == nil ? "the lifting to come" : nil,
            f.asksNext && f.runs == nil ? "the runs to come" : nil,
        ].compactMap { $0 }
        return missing.isEmpty ? nil : "Couldn’t read \(TrendsText.list(missing, shown: 6)). Pull down to try again."
    }

    // MARK: What was done

    /// The session's own day, so a workout done late stands once, where it was done.
    private static func recorded(_ days: TrainingDays, _ day: String) -> [TrainingItem] {
        let sessions = Set(days.week.sessions.map(\.id))
        return days.lifts(on: day).filter { $0.state == .done && sessions.contains($0.id) } + days.runs(on: day).filter { $0.tag != TrainingDays.watchCopy }
    }

    static func picture(_ days: TrainingDays, _ today: String) -> [StripDay] {
        zip(days.dates, ["M", "T", "W", "T", "F", "S", "S"]).map { day, letter in
            let items = recorded(days, day), names = items.map { $0.noun == "other" ? "other activity" : $0.noun }
            return StripDay(id: day, letter: letter, number: String(Int(day.suffix(2)) ?? 0), isToday: day == today,
                            marks: items.map { StripDay.Mark(modality: $0.modality, filled: true) },
                            spoken: "\(Dates.shortDay(day)): \(names.isEmpty ? day > today ? "still to come" : "nothing recorded" : names.joined(separator: ", "))")
        }
    }

    static func doneLines(_ w: TrainingWeek, _ unit: LoadUnit) -> [Done] {
        let days = TrainingDays(w), dates = Set(days.dates)
        let mine = w.activities.filter { a in Dates.instant(a.startedAt).map { dates.contains(Dates.localDate($0, days.zone)) } ?? false }
        var out: [Done] = []

        let plan = w.totals?.plan
        let planned = (plan?.plannedDays ?? 0) > 0 ? WeekModel.plan(w, days).value : nil
        if let plan, (plan.sessions ?? 0) > 0 || (plan.workingSets ?? 0) > 0 {
            out.append(Done(title: "Lifting", modality: .lift, value: WeekModel.lifting(plan, unit).value, detail: planned))
        } else if let planned {
            out.append(Done(title: "Lifting", modality: .lift, value: planned))
        }
        if let legs = w.totals?.legs, legs.runs > 0 { out.append(Done(title: "Running", modality: .run, value: WeekModel.running(w).value)) }
        // The season's own sums, over the week's days.
        if let ski = SkiSeason.build(mine.map { SkiDayRecord(activity: $0) }, timeZone: days.zone).first {
            let sums = ski.headlines.map { $0.value == "Unknown" ? "\($0.label.lowercased()) unknown" : "\($0.label.lowercased()) \($0.value)" }
            let gaps = ski.headlines.compactMap { h in h.detail.map { "\(h.label): \($0)" } }
            out.append(Done(title: "Skiing", modality: .run, value: ([ski.count] + sums).joined(separator: " · "), detail: gaps.isEmpty ? nil : gaps.joined(separator: " · ")))
        }
        func count(_ noun: String, _ one: String, _ many: String) -> String? {
            let n = mine.filter { $0.sport != "strength" && Sport.noun($0.sport) == noun }.count
            return n == 0 ? nil : TrendsText.count(n, one, many)
        }
        let also = [count("walk", "walk", "walks"), count("hike", "hike", "hikes"), count("other", "other activity", "other activities")].compactMap { $0 }
        if !also.isEmpty { out.append(Done(title: "Also", modality: .run, value: also.joined(separator: " · "))) }
        return out
    }

    // MARK: What moved

    private static func liftsAreRead(_ f: WeekReviewFacts) -> Bool { f.lifts.map { $0.window.since <= f.monday && f.monday <= $0.window.today } ?? false }

    /// The panel's lifts the server calls up in this week, or with a rep record in it.
    static func lifts(_ f: WeekReviewFacts, _ unit: LoadUnit) -> [Notice] {
        guard let d = f.lifts, liftsAreRead(f) else { return [] }
        return d.lifts.compactMap { lift in
            guard let w = d.weeks.first(where: { $0.exerciseId == lift.exerciseId && $0.weekStart == f.monday }) else { return nil }
            let up = w.status == "up" ? "Estimated max \(w.bestE1rmKg.map { "\(DisplayLoad.formatLoadWithUnit($0, unit)), " } ?? "")up against 4 or more weeks ago" : nil
            let said = [w.repPrs > 0 ? NoticingModel.recordWords(w.repPrs) : nil, up].compactMap { $0 }
            return said.isEmpty ? nil : Notice(id: lift.exerciseId, exerciseId: lift.exerciseId, name: lift.exerciseName, text: said.joined(separator: ". "))
        }
    }

    /// Today's safety sentence first, as Today has it, and only on its own day.
    /// Else the newest of the server's flags about a set of this week.
    static func remark(_ f: WeekReviewFacts, _ zone: TimeZone) -> Remark? {
        if let p = f.week?.picture ?? f.next?.picture, p.asOf == f.today, f.isNear(f.today) {
            let hold: String? = if case .held(let v) = p.runningHold { v.sentence } else { nil }
            if (1...4).contains(p.verdict.row) {
                return Remark(text: p.verdict.sentence, detail: hold == p.verdict.sentence ? nil : hold, isSafety: true)
            }
            if let hold { return Remark(text: hold, isSafety: true) }
        }
        guard var d = f.noticing else { return nil }
        d.records = []
        d.flags = d.flags.filter { flag in Dates.instant(flag.latestPerformedAt).flatMap { Dates.weekStart(Dates.localDate($0, zone)) } == f.monday }
        return NoticingModel.build(d, timeZone: zone)?.lines.first.map {
            Remark(lift: $0, text: $0.text, isSafety: false)
        }
    }

    // MARK: What comes

    /// From today on, or the whole of next week: lifting, then the coach's runs, then a race.
    static func coming(_ f: WeekReviewFacts) -> [Coming] {
        guard f.asksNext, let first = Dates.dayNumber(f.monday) else { return [] }
        let dates = (7..<14).map { Dates.day(fromNumber: first + $0) }.filter { $0 >= f.today }
        let runs = f.runs.map { ShownRuns.build(dates, from: [$0], today: f.today).days } ?? []
        let race = [f.next, f.week].compactMap { $0 }.first { $0.seasonConfirmed }?.picture.season?.goal
        return dates.compactMap { day in
            var items = f.next.map { lifting($0, day, f.today) } ?? []
            if let run = runs.first(where: { $0.id == day }) {
                items += run.runs.map { r in
                    let text = [r.planned.content.title, PlanWeekText.amount(r.planned.content)].compactMap { $0 }.joined(separator: " · ")
                    return Coming.Item(id: "run-\(r.id)", modality: .run, isDone: false, text: text, spoken: "Run, \(text)")
                }
                if run.unread != nil {
                    let text = "A run that could not be read from the plan"
                    items.append(Coming.Item(id: "unread-\(day)", modality: .run, isDone: false, text: text, spoken: text))
                }
            }
            if let race, race.eventOn == day { items.append(Coming.Item(id: "race", modality: nil, isDone: false, text: race.name, spoken: "Race, \(race.name)")) }
            return items.isEmpty ? nil : Coming(id: day, title: Dates.shortDay(day), items: items)
        }
    }

    private static func lifting(_ w: TrainingWeek, _ day: String, _ today: String) -> [Coming.Item] {
        let done = Set(w.sessions.filter { $0.endedAt != nil }.compactMap(\.plannedWorkoutId))
        return w.days.filter { $0.scheduledDate == day }.compactMap { d in
            let state = DayState.of(d, done: done, today: today)
            let note: String? = switch state { case .done: "done"; case .draft: "draft, no exercises yet"; default: nil }
            guard state != .skipped else { return nil }
            let text = [DayTitle.of(d.label, index: d.dayIndex), note].compactMap { $0 }.joined(separator: " · ")
            return Coming.Item(id: "lift-\(d.id)", modality: .lift, isDone: state == .done, text: text, spoken: "Lifting, \(text)")
        }
    }
}
