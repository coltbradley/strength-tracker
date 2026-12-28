// What a widget or Siri's answer says on one day, from the snapshot alone.
// Pure: the widgets print what is decided here.
//
// Today's lifting first, then today's run, then the next day with either. "Done"
// is only a state the snapshot holds. A planned day that went by is never called
// missed here: the phone may know better than the file.

import Foundation
import StrengthCore

/// One day of the week's row: lifting above, running below.
public struct GlanceMark: Identifiable, Equatable, Sendable {
    /// Filled means done, an outline means planned.
    public enum Tone: Equatable, Sendable { case done, planned }

    public var id: String
    public var letter: String
    public var isToday: Bool
    public var lifting: Tone?
    public var running: Tone?
    /// "Tue 29 Dec, lift done, run planned".
    public var spoken: String
}

public struct GlanceFace: Equatable, Sendable {
    public enum Sport: Equatable, Sendable { case lift, run }

    /// "Today", "Next · Wed 30 Dec", "In progress", "Done".
    public var eyebrow: String
    public var title: String
    /// nil where nothing is to do: the words then take no colour.
    public var sport: Sport?
    public var lifts: [GlanceLift] = []
    public var liftCount = 0
    /// Under the title when there are no lifts to list.
    public var detail: String?
    /// The day's other session, or what comes after a finished one.
    public var also: String?
    public var symbol: String
    /// One word for the round widget: "Today", "Wed", "Done".
    public var word: String
    /// The one line above the clock.
    public var inline: String
    /// Whole sentences, for Siri and VoiceOver.
    public var spoken: String
    public var place: GlancePlace
    public var week: [GlanceMark] = []

    /// The first `n` lifts, and "2 more" when some are left out.
    public func shown(_ n: Int) -> (lifts: [GlanceLift], more: String?) {
        let some = Array(lifts.prefix(max(0, n)))
        let left = liftCount - some.count
        return (some, left > 0 && !some.isEmpty ? "\(left) more" : nil)
    }

    static let ask = GlanceFace(eyebrow: "Next workout", title: "Open the app", sport: nil, detail: "It shows what is next once it has read your plan.",
                                symbol: "arrow.clockwise", word: "Open", inline: "Open the app", spoken: "Open the app to see what is next.",
                                place: .today)

    /// `day`: YYYY-MM-DD where the phone is.
    public static func build(_ snapshot: GlanceSnapshot?, on day: String) -> GlanceFace {
        guard let s = snapshot, day >= s.from, day <= s.through else { return ask }
        var face = says(s, day)
        face.week = week(s, day)
        // In the room under the day's own words. Today is where it is answered.
        if let fuel = s.fuel, day <= fuel.through, face.also == nil, face.place != .session {
            face.also = fuel.ask
            face.spoken = "\(face.spoken) \(fuel.ask)"
            face.place = .today
        }
        return face
    }

    private static func says(_ s: GlanceSnapshot, _ day: String) -> GlanceFace {
        let today = s.day(day)
        if let open = s.open, open.day == day {
            return GlanceFace(eyebrow: "In progress", title: open.title, sport: .lift, detail: "Tap to resume", symbol: "dumbbell.fill", word: "Open",
                              inline: open.title, spoken: "\(open.title) is in progress.", place: .session)
        }
        if let lift = lift(today) {
            var face = work(lift, "Today", .today)
            face.also = run(today).map { "Also: \($0.title)" } ?? unread(today)
            face.word = "Today"
            face.inline = lift.title
            face.spoken = sentences(["Today is \(lift.title).", starts(lift), run(today).map { "Also a run: \($0.title)." }])
            return face
        }
        let done = today.lifting.first(where: \.isDone)
        if let run = run(today) {
            var face = work(run, "Today", .today)
            face.also = done.map { "\($0.title): \(finished($0).lowercasedFirst)" }
            face.word = "Today"
            face.inline = run.title
            face.spoken = sentences([done.map { "\($0.title) is done." }, "Today’s run is \(run.title).", run.asksFirst ? askFirst : nil])
            return face
        }
        let next = next(s, after: day)
        if let done {
            let after = next.map { "Next: \($0.title), \(Dates.shortDay($0.day))" }
            return GlanceFace(eyebrow: finished(done), title: done.title, sport: .lift, detail: unread(today) ?? after, symbol: "checkmark", word: "Done",
                              inline: "Done: \(done.title)",
                              spoken: sentences(["\(done.title) is done.", next.map { "Next is \($0.title) on \(Dates.shortDay($0.day))." }]), place: .today)
        }
        if today.isRunUnread, let words = unread(today) {
            return GlanceFace(eyebrow: "Today", title: "Check today’s run", sport: .run, detail: words, symbol: "figure.run", word: "Today",
                              inline: "Check today’s run", spoken: words, place: .today)
        }
        if let next {
            let name = Dates.shortDay(next.day), place = GlancePlace.program(next.day)
            var face = next.lift.map { work($0, "Next · \(name)", place) } ?? next.run.map { work($0, "Next · \(name)", place) } ?? ask
            face.word = String(name.prefix(3))
            face.inline = "\(name.prefix(3)): \(next.title)"
            face.spoken = sentences(["Next is \(next.title) on \(name).", next.lift.flatMap(starts)])
            return face
        }
        guard s.hasProgram || !s.days.isEmpty else {
            return GlanceFace(eyebrow: "Next workout", title: "No program yet", sport: nil, symbol: "calendar", word: "None",
                              inline: "No program yet", spoken: "There is no program yet.", place: .program(day))
        }
        let until = "Nothing is planned up to \(Dates.shortDay(s.through))"
        return GlanceFace(eyebrow: "Next workout", title: "Nothing planned", sport: nil, detail: "Up to \(Dates.shortDay(s.through))", symbol: "calendar",
                          word: "None", inline: "Nothing planned", spoken: "\(until).", place: .program(day))
    }

    // MARK: What is on a day

    private struct Next {
        var day: String
        var lift: GlanceWorkout?
        var run: GlanceRun?
        var title: String { lift?.title ?? run?.title ?? "" }
    }

    private static func next(_ s: GlanceSnapshot, after day: String) -> Next? {
        s.days.lazy.filter { $0.day > day }.map { Next(day: $0.day, lift: lift($0), run: run($0)) }.first { $0.lift != nil || $0.run != nil }
    }

    private static func lift(_ d: GlanceDay) -> GlanceWorkout? { d.lifting.first { $0.state == .planned } }

    /// A planned run, while none is recorded: which one it was is the app's to say.
    private static func run(_ d: GlanceDay) -> GlanceRun? { d.recorded.contains("run") ? nil : d.runs.first }

    private static func work(_ w: GlanceWorkout, _ eyebrow: String, _ place: GlancePlace) -> GlanceFace {
        GlanceFace(eyebrow: eyebrow, title: w.title, sport: .lift, lifts: w.lifts, liftCount: w.liftCount, symbol: "dumbbell.fill",
                   word: "", inline: "", spoken: "", place: place)
    }

    private static func work(_ r: GlanceRun, _ eyebrow: String, _ place: GlancePlace) -> GlanceFace {
        GlanceFace(eyebrow: "\(eyebrow) · Run", title: r.title, sport: .run, detail: r.asksFirst ? askFirst : r.facts, symbol: "figure.run",
                   word: "", inline: "", spoken: "", place: place)
    }

    // MARK: Words

    static let askFirst = "Open the app before this run."

    private static func finished(_ w: GlanceWorkout) -> String {
        PlanWords.finished(minutes: nil, sets: nil, onPhone: w.state == .doneOnPhone)
    }

    private static func unread(_ d: GlanceDay) -> String? { d.isRunUnread ? "A run today could not be read from the plan." : nil }

    /// "It starts with Barbell Squat, Romanian Deadlift and Face Pull."
    private static func starts(_ w: GlanceWorkout) -> String? {
        let names = w.lifts.prefix(3).map(\.name)
        guard let last = names.last else { return nil }
        let verb = w.liftCount > names.count ? "It starts with" : "It has"
        return "\(verb) \(names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last)."
    }

    private static func sentences(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: " ") }

    // MARK: The week

    static func week(_ s: GlanceSnapshot, _ day: String) -> [GlanceMark] {
        guard let n = Dates.dayNumber(day) else { return [] }
        let start = ProgramWeek.start(n, s.weekStartsOn)
        return (0..<7).map { i in
            let id = Dates.day(fromNumber: start + i), d = s.day(id), name = Dates.shortDay(id)
            let lifting: GlanceMark.Tone? = d.lifting.contains(where: \.isDone) ? .done : d.lifting.contains { $0.state == .planned } ? .planned : nil
            let running: GlanceMark.Tone? = d.recorded.isEmpty ? (d.runs.isEmpty ? nil : .planned) : .done
            let said = [lifting.map { $0 == .done ? "lift done" : "lift planned" },
                        running.map { $0 == .planned ? "run planned" : d.recorded.map { "\($0) done" }.joined(separator: ", ") }].compactMap { $0 }
            return GlanceMark(id: id, letter: String(name.prefix(1)), isToday: id == day, lifting: lifting, running: running,
                              spoken: ([name] + said).joined(separator: ", "))
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// When a widget's words change by themselves: at each midnight, where the phone is.
public enum GlanceTimeline {
    /// `now`, each day the snapshot knows as it begins, and the first it does not.
    public static func moments(_ s: GlanceSnapshot?, now: Date, zone: TimeZone) -> [Date] {
        guard let s else { return [now] }
        let calendar = Dates.gregorian(zone)
        var out = [now], at = now
        while out.count < 16, Dates.localDate(at, zone) <= s.through,
              let next = calendar.nextDate(after: at, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) {
            out.append(next)
            at = next
        }
        return out
    }
}

/// Where a tap goes. The app registers no scheme for these: only its own
/// widgets can open one, and none of them starts or changes anything.
public enum GlancePlace: Equatable, Sendable {
    case today
    /// The open workout, or Today when there is none.
    case session
    case program(String)
    case checkIn
    /// The record, all of it, with this week at its top; and the ski season.
    case runs, skiSeason
    /// One run or ski day.
    case activity(String)
    case race(String)
    /// Every race, with "Add a race".
    case races
    /// Last night on the Body page.
    case body

    private static let scheme = "set-glance"

    public var url: URL {
        let path = switch self {
        case .today: "today"
        case .session: "session"
        case .program(let day): "program/\(day)"
        case .checkIn: "check-in"
        case .runs: "runs"
        case .skiSeason: "ski-season"
        case .activity(let id): "activity/\(id)"
        case .race(let id): "race/\(id)"
        case .races: "races"
        case .body: "body"
        }
        return URL(string: "\(Self.scheme)://\(path)") ?? URL(fileURLWithPath: "/")
    }

    public init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        switch url.host {
        case "today": self = .today
        case "session": self = .session
        case "check-in": self = .checkIn
        case "runs": self = .runs
        case "ski-season": self = .skiSeason
        case "races": self = .races
        case "body": self = .body
        case "activity", "race":
            let id = url.lastPathComponent
            guard (1...64).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
            self = url.host == "race" ? .race(id) : .activity(id)
        case "program":
            let day = url.lastPathComponent
            guard Dates.dayNumber(day) != nil else { return nil }
            self = .program(day)
        default: return nil
        }
    }
}

/// "Start today's workout", asked from outside the app: what Today does with it.
public enum GlanceStart: Equatable, Sendable {
    case resume
    case start(String)
    /// Today is on screen, and the choice is the lifter's.
    case leave

    /// An ask older than this is not acted on: the app was not opened by it.
    public static let lasts: TimeInterval = 60

    /// `ready`: today's workouts that Today itself offers to start.
    /// `checked`: whether a session is open elsewhere has been asked, as far as this phone can.
    public static func decide(asked: Date, now: Date, hasOpen: Bool, hasOrphan: Bool, checked: Bool, ready: [String]) -> GlanceStart {
        let age = now.timeIntervalSince(asked)
        guard age >= 0, age <= lasts else { return .leave }
        if hasOpen { return .resume }
        guard checked, !hasOrphan, ready.count == 1 else { return .leave }
        return .start(ready[0])
    }
}

extension GlanceFace {
    /// For the widget gallery, before there is anything of the lifter's own.
    public static let sample: GlanceFace = {
        func lift(_ name: String, _ plan: String) -> GlanceLift { GlanceLift(name: name, rows: [(words: plan, isWarmup: false)]) }
        let days = [
            GlanceDay(day: "2026-12-07", lifting: [GlanceWorkout(id: "a", title: "Upper", state: .done)]),
            GlanceDay(day: "2026-12-08", recorded: ["run"]),
            GlanceDay(day: "2026-12-09", lifting: [GlanceWorkout(id: "b", title: "Lower", state: .planned, lifts: [
                lift("Barbell Squat", "3×5 @ 100 kg"), lift("Romanian Deadlift", "3×8 @ 80 kg"), lift("Leg Curl", "3×12 @ 40 kg"),
            ])]),
            GlanceDay(day: "2026-12-10", runs: [GlanceRun(title: "Easy run", facts: nil)]),
            GlanceDay(day: "2026-12-11", lifting: [GlanceWorkout(id: "c", title: "Upper", state: .planned)]),
        ]
        return build(GlanceSnapshot(owner: "", savedAt: .distantPast, from: "2026-12-07", through: "2026-12-13", weekStartsOn: 1, hasProgram: true, days: days),
                     on: "2026-12-09")
    }()
}
