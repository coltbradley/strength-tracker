// A running coach's plan in the week and on Today (ST-53; frames P2a, P2b, P3
// and P4). Pure: the screens print what is decided here.
//
// The plan is the coach's. A planned run is never called missed, planned and
// done are never divided, and a day the import could not read says so. The
// words "key" and "long" come only from the coach's own labels.

import Foundation
import StrengthCore
import StrengthReads

/// One planned run in the week list.
public struct PlanWeekRun: Identifiable, Equatable, Sendable {
    public var id: String
    /// "key · Hill repeats · 50 min · today". Holds the coach's words.
    public var detail: String
    /// "From Hollis Running".
    public var source: String
    /// What its page is made of.
    public var planned: PlannedRun
}

public struct PlanWeekDay: Identifiable, Equatable, Sendable {
    /// YYYY-MM-DD.
    public var id: String
    /// "Tue 8 Dec".
    public var title: String
    public var isToday: Bool
    public var runs: [PlanWeekRun]
    /// Set when the import could not read something on this day.
    public var unread: String?
}

/// The live plan's card.
public struct PlanWeekCard: Equatable, Sendable {
    public var source: String
    /// "Revision 2 · 7 to 20 Dec · imported Sun 6 Dec".
    public var facts: String
    /// What the import could not read and could not date.
    public var unread: [String]
    public static let rule = "Only your coach changes these runs. Neither the app nor Claude can edit them."
}

/// The draft that waits for the athlete's answer.
public struct PlanWeekDraft: Equatable, Sendable {
    public var source: String
    /// "7 to 13 Dec · 5 runs read · 1 not read".
    public var facts: String
}

/// The question before a withdrawal.
public struct PlanWithdrawal: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public var title: String
    public static let lines = [
        "Planned runs from today on leave Today and Week.",
        "Runs you did stay, and so do earlier planned days.",
        "Lifts do not change.",
        "To use it again, import it again.",
    ]

    public init(sourceLabel: String) { title = "Stop using \(sourceLabel)’s plan?" }
}

public struct PlanWeekModel: Equatable, Sendable {
    /// Only the days the plan says something about, in order. A day left out
    /// is not called rest: the plan may say nothing about it.
    public var days: [PlanWeekDay]
    public var card: PlanWeekCard?
    public var draft: PlanWeekDraft?

    /// The label under a day of the week strip that has no lifting.
    public var strip: [String: String] {
        Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0.runs.isEmpty ? "Unread" : "Run") })
    }

    /// `today` is the day marked in the list; `zone` is the account's, and
    /// without it the import date is left out, never guessed.
    public static func build(_ s: RunningPlanState, today: String, zone: TimeZone?) -> PlanWeekModel {
        let monday = Dates.dayNumber(s.weekStart)
        let days = (0..<7).compactMap { i -> PlanWeekDay? in
            monday.flatMap { day(s, Dates.day(fromNumber: $0 + i), today: today) }
        }
        return PlanWeekModel(days: days, card: s.live.map { card($0, zone) }, draft: s.draft.map { draft($0, s.draftRuns.count) })
    }

    /// What the plan says about one day of the week `s` is, or nil.
    static func day(_ s: RunningPlanState, _ day: String, today: String) -> PlanWeekDay? {
        let runs = PlanWeekText.runs(s, on: day), unread = PlanWeekText.unread(s, on: day)
        guard !runs.isEmpty || unread else { return nil }
        return PlanWeekDay(id: day, title: Dates.shortDay(day), isToday: day == today,
                           runs: runs.map { row($0, today: today) }, unread: unread ? "not read from the plan" : nil)
    }

    /// What this phone shows between a withdrawal and the next answer.
    public static func withdrawn(_ s: RunningPlanState) -> RunningPlanState {
        var s = s
        s.live = nil
        s.runs = s.runs.filter { $0.content.plannedOn < s.today }
        return s
    }

    static func row(_ r: PlannedRun, today: String) -> PlanWeekRun {
        let c = r.content
        let labels = PlanWeekText.labels(c).filter { !PlanWeekText.names(c.title, $0) }
        let parts: [String?] = [labels.isEmpty ? nil : labels.joined(separator: " and "), c.title, PlanWeekText.amount(c),
                                c.plannedOn == today ? "today" : "planned"]
        return PlanWeekRun(id: r.id, detail: parts.compactMap { $0 }.joined(separator: " · "), source: PlanWeekText.from(r.sourceLabel), planned: r)
    }

    static func card(_ p: RunningPlan, _ zone: TimeZone?) -> PlanWeekCard {
        let imported = zone.flatMap { z in Dates.instant(p.createdAt).map { "imported \(Dates.shortDay(Dates.localDate($0, z)))" } }
        return PlanWeekCard(
            source: PlanWeekText.from(p.sourceLabel),
            facts: ["Revision \(p.revision)", PlanWeekText.range(p.coversFrom, p.coversTo), imported].compactMap { $0 }.joined(separator: " · "),
            unread: p.unreadable.filter { $0.on == nil }.map(\.item)
        )
    }

    static func draft(_ p: RunningPlan, _ runs: Int) -> PlanWeekDraft {
        let read = "\(runs) \(runs == 1 ? "run" : "runs") read"
        let unread = p.unreadable.isEmpty ? nil : "\(p.unreadable.count) not read"
        return PlanWeekDraft(source: PlanWeekText.from(p.sourceLabel),
                             facts: [PlanWeekText.range(p.coversFrom, p.coversTo), read, unread].compactMap { $0 }.joined(separator: " · "))
    }
}

/// One step of a planned run: "Work", "6 × 4 min uphill".
public struct PlanTodayStep: Identifiable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var detail: String
}

public struct PlanTodayRun: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// "About 50 min · your coach calls it key". nil when the plan gives neither.
    public var facts: String?
    public var steps: [PlanTodayStep]
    /// The coach's own target and description, as written.
    public var words: [String]
    public var source: String
    /// What its page is made of.
    public var planned: PlannedRun
}

/// Advice against today's run: the server's own `running_hold`, never a rule here.
public struct PlanHold: Equatable, Sendable {
    /// The server's sentence, and who to ask.
    public var sentence: String
    /// For the athlete to send. Only facts the server gave.
    public var message: String
    public static let rule = "The plan is not changed. You and your coach decide."
    /// Neither held nor clear: the server did not say.
    public static let unknown = "Could not check whether running is held today."
}

/// Today's side of the plan. nil from `build` when it says nothing about today.
public struct PlanToday: Equatable, Sendable {
    public var runs: [PlanTodayRun]
    /// Set when today could not be read from the plan.
    public var unread: String?
    public var source: String?
    public var hold: PlanHold?
    /// Set when a run is planned and whether running is held is not known.
    public var holdUnknown: String?

    /// The account's day from a fresh answer. A saved answer may be from a day
    /// that is over, so then the phone's day picks the runs.
    public static func day(_ s: RunningPlanState, saved: Bool, device: String) -> String { saved ? device : s.today }

    /// `asked`: the server was asked about the hold, so no answer is worth saying.
    public static func build(_ s: RunningPlanState, day: String, picture: TrainingPicture?, asked: Bool = false) -> PlanToday? {
        let runs = PlanWeekText.runs(s, on: day), unread = PlanWeekText.unread(s, on: day)
        guard !runs.isEmpty || unread else { return nil }
        return PlanToday(
            runs: runs.map(run), unread: unread ? "Not read from the plan. Check what your coach sent for today." : nil,
            source: runs.isEmpty ? s.live.map { PlanWeekText.from($0.sourceLabel) } : nil,
            hold: runs.isEmpty ? nil : hold(picture, day: day, titles: runs.map(\.content.title)),
            holdUnknown: asked && !runs.isEmpty && holdIsUnknown(picture, day: day) ? PlanHold.unknown : nil
        )
    }

    static func run(_ r: PlannedRun) -> PlanTodayRun {
        let c = r.content
        let labels = PlanWeekText.labels(c)
        let facts = [PlanWeekText.about(c), labels.isEmpty ? nil : "your coach calls it \(labels.joined(separator: " and "))"].compactMap { $0 }
        return PlanTodayRun(
            id: r.id, title: c.title, facts: facts.isEmpty ? nil : facts.joined(separator: " · ").capitalizedFirst,
            steps: (c.steps ?? []).enumerated().map { i, s in PlanTodayStep(id: i, name: PlanWeekText.stepName(s.kind), detail: PlanWeekText.step(s)) },
            words: [c.target, c.description].compactMap { $0 }.filter { !$0.isEmpty }, source: PlanWeekText.from(r.sourceLabel), planned: r
        )
    }

    // MARK: The safety hold

    /// What the server said about running on this day. A picture of another
    /// day says nothing about this one.
    static func status(_ picture: TrainingPicture?, day: String) -> RunningHold {
        guard let picture, picture.asOf == day else { return .unknown }
        return picture.runningHold
    }

    public static func holdIsUnknown(_ picture: TrainingPicture?, day: String) -> Bool { status(picture, day: day) == .unknown }

    /// The picture to judge by. A saved one still holds what it held, but
    /// "clear" may since have changed.
    public static func picture(_ answer: Cached<TrainingWeek>?) -> TrainingPicture? {
        picture(answer.map { Cached(value: $0.value.picture, fetchedAt: $0.fetchedAt, stale: $0.stale) })
    }

    public static func picture(_ answer: Cached<TrainingPicture>?) -> TrainingPicture? {
        guard var picture = answer?.value else { return nil }
        if answer?.stale != nil, picture.runningHold == .clear { picture.runningHold = .unknown }
        return picture
    }

    /// The server's sentence. The row only picks the words of the message.
    public static func hold(_ picture: TrainingPicture?, day: String, titles: [String]) -> PlanHold? {
        guard case .held(let v) = status(picture, day: day) else { return nil }
        let facts = v.params ?? VerdictFacts()
        let names = titles.joined(separator: " and ")
        let weekday = weekday(day)
        let which = titles.count == 1 ? "\(weekday)’s run, \(names)" : "\(weekday)’s runs, \(names)"
        let skip = "Should I skip \(which), or swap \(titles.count == 1 ? "it" : "them")?"
        let message: String
        switch v.row {
        case 1:
            let sign = facts.flag.map { ": \($0)" } ?? ""
            message = "My training app says to stop running and see a clinician\(sign). Can we talk about \(which)?"
        case 3:
            let since = facts.day.map { " since \(when($0, day))" } ?? ""
            message = "I have been ill\(since), with a fever. \(skip)"
        case 4:
            message = "\(pain(facts, day)) \(skip)"
        default:
            message = "My training app says to hold running. \(skip)"
        }
        return PlanHold(sentence: "\(v.sentence) Talk to your running coach before \(names).", message: message)
    }

    /// The day is the reading's own, so this says "was", not "has been since".
    static func pain(_ f: VerdictFacts, _ today: String) -> String {
        guard let nrs = f.nrs else { return "I have pain, and my training app says to hold running." }
        // The server says plain "pain" when it does not know the place.
        let place = f.site.flatMap { $0 == "pain" ? nil : $0 }
        let on = f.day.map { d in d == today ? " today" : " on \(when(d, today))" } ?? ""
        return "\(place.map { "Pain in my \($0)" } ?? "My pain") was \(TrainingDays.trimmed(nrs))/10\(on)."
    }

    /// "today", "Saturday" within the week, else "Fri 4 Dec".
    static func when(_ day: String, _ today: String) -> String {
        guard let d = Dates.dayNumber(day), let t = Dates.dayNumber(today) else { return day }
        return d == t ? "today" : (1...6).contains(t - d) ? weekday(day) : Dates.shortDay(day)
    }

    static func weekday(_ day: String) -> String {
        guard let n = Dates.dayNumber(day) else { return day }
        return ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][((n + 3) % 7 + 7) % 7]
    }
}

/// The words the week, the card and the errors share.
public enum PlanWeekText {
    public static func from(_ label: String) -> String { "From \(label)" }

    static func runs(_ s: RunningPlanState, on day: String) -> [PlannedRun] {
        s.runs.filter { $0.content.plannedOn == day }.sorted { $0.position < $1.position }
    }

    static func unread(_ s: RunningPlanState, on day: String) -> Bool {
        s.live?.unreadable.contains { $0.on == day } ?? false
    }

    /// Only what the coach's own words call it.
    static func labels(_ c: RunContent) -> [String] { ["key", "long"].filter { c.sourceLabels.contains($0) } }

    /// "Long run" already says long.
    static func names(_ title: String, _ label: String) -> Bool {
        title.lowercased().split { !$0.isLetter }.contains { $0 == label }
    }

    /// "45 min", "2:50", "12.0 km", or nothing when the plan gives neither.
    static func amount(_ c: RunContent) -> String? {
        join([c.durationMin.map { m in
            let n = Int(m.rounded())
            return n < 60 ? EnduranceText.minutes(n * 60) : String(format: "%d:%02d", n / 60, n % 60)
        }, c.distanceKm.map { EnduranceText.distance($0 * 1000) }])
    }

    /// "about 50 min", "about 2 h 50 min", "12.0 km".
    static func about(_ c: RunContent) -> String? {
        join([c.durationMin.map { m in
            let n = Int(m.rounded())
            if n < 60 { return "about \(n) min" }
            return n % 60 == 0 ? "about \(n / 60) h" : "about \(n / 60) h \(n % 60) min"
        }, c.distanceKm.map { EnduranceText.distance($0 * 1000) }])
    }

    static func stepName(_ kind: String) -> String {
        switch kind {
        case "warm_up": "Warm-up"
        case "work": "Work"
        case "recovery": "Recovery"
        case "cool_down": "Cool-down"
        case "strides": "Strides"
        default: "Step"
        }
    }

    /// "6 × 4 min uphill", "400 m", "15 min easy".
    static func step(_ s: PlanStep) -> String {
        let size = join([s.distanceM.map { DistanceUnit.current.step($0, from: 1000) }, s.durationS.map(time)])
        let times = s.repeats.flatMap { $0 == 1 ? nil : TrainingDays.trimmed($0) }
        let head = size.map { size in times.map { "\($0) × \(size)" } ?? size } ?? times.map { "\($0) times" }
        let words = [head, s.target].compactMap { $0 }.filter { !$0.isEmpty }
        return words.isEmpty ? "no detail in the plan" : words.joined(separator: " ")
    }

    /// "30 s", "1:30", "15 min".
    static func time(_ seconds: Double) -> String {
        let n = Int(seconds.rounded())
        return n < 60 ? "\(n) s" : n % 60 == 0 && n < 3600 ? EnduranceText.minutes(n) : EnduranceText.duration(seconds)
    }

    /// "7 to 20 Dec", "28 Nov to 4 Dec".
    static func range(_ from: String, _ to: String) -> String {
        let a = Dates.shortDay(from).split(separator: " "), b = Dates.shortDay(to).split(separator: " ")
        guard a.count == 3, b.count == 3 else { return "\(from) to \(to)" }
        if from == to { return "\(a[1]) \(a[2])" }
        return a[2] == b[2] && from.prefix(4) == to.prefix(4) ? "\(a[1]) to \(b[1]) \(b[2])" : "\(a[1]) \(a[2]) to \(b[1]) \(b[2])"
    }

    /// Why a withdrawal did not happen.
    public static func failure(_ error: any Error) -> String {
        switch error as? RunningPlanError {
        case .offline: "No answer from the server, so nothing changed here. Try again when you are online."
        case .signedOut: "You are signed out, so nothing changed. Sign in and try again."
        case .refused(let why): why
        case nil: "That did not work, and nothing changed here. Try again."
        }
    }

    private static func join(_ parts: [String?]) -> String? {
        let said = parts.compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: " · ")
    }
}
