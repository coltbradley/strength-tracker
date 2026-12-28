// The one line at the top of the phone's Today: today's plan beside the
// strongest reason to change it or keep it. Pure: what is read comes in, one
// line or nothing goes out.
//
// The judgements are the server's (`training_picture_today`, whose rows keep
// their order here) or the coach's (`v_adaptation_proposals`). This file adds no
// threshold of its own, never says "easy" or "well" of what was not recorded,
// and says nothing about what was not read. Nothing here changes a plan.

import Foundation
import StrengthReads

/// What Today knows. nil is "not read", which is never the same as none.
public struct TodayFacts: Sendable {
    /// A lifting day of the plan.
    public struct Lift: Equatable, Sendable {
        public var id: String
        public var title: String
        public var date: String
        /// The exercises it holds, as far as this phone has them.
        public var exercises: [String: String]

        public init(id: String, title: String, date: String, exercises: [String: String] = [:]) {
            self.id = id
            self.title = title
            self.date = date
            self.exercises = exercises
        }
    }

    /// An open injury the athlete confirmed.
    public struct Injury: Equatable, Sendable {
        public var id: String
        /// "left knee".
        public var label: String
        public var openedOn: String
        public var lastOn: String?
        public var reports: Int

        public init(id: String, label: String, openedOn: String, lastOn: String?, reports: Int) {
            self.id = id
            self.label = label
            self.openedOn = openedOn
            self.lastOn = lastOn
            self.reports = reports
        }
    }

    public var today: String
    /// False when the week on screen is a saved copy.
    public var isPlanFresh: Bool
    /// Today's workouts still to do.
    public var lifts: [Lift] = []
    /// A workout was already done today.
    public var hasLifted = false
    /// Today holds a day of the plan: to do, done, skipped or still empty.
    public var hasDay = false
    /// This week's days before today that were not done or skipped.
    public var missed: [Lift] = []
    public var run: PlanToday?
    /// Whether the coach's running plan was read at all.
    public var isRunRead = false
    /// Yesterday's planned runs and what was recorded that day.
    public var yesterdayPlanned: [PlannedRun] = []
    public var yesterdayDone: [DoneActivity] = []
    public var picture: Cached<TrainingPicture>?
    public var adaptations: Cached<[Adaptation]>?
    public var injuries: [Injury]?
    /// A long run whose fuel nobody has said yet (FuelHistory.toAsk).
    public var fuelRun: FuelRun?

    public init(today: String, isPlanFresh: Bool) {
        self.today = today
        self.isPlanFresh = isPlanFresh
    }
}

public struct TodayLine: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Yes or no to the coach's proposal of this id.
        case decide(String)
        /// The planned day's own page, where the person edits it.
        case openDay(id: String, title: String)
        case start(id: String, title: String)
        case checkIn
        /// The fuel sheet for a long run just done.
        case addFuel(FuelSubject)
        /// Never ask about this run again.
        case skipFuel(String)
    }

    /// The reason, the same all day while its evidence is the same.
    public var id: String
    public var what: String
    public var why: String
    public var isSafety = false
    /// On the page behind the line.
    public var details: [String] = []
    public var actions: [Action] = []

    public var opens: Bool { !details.isEmpty || !actions.isEmpty }
    /// Safety is not put away, and there is nothing in an all-clear to ignore.
    public var canIgnore: Bool { !isSafety && opens }

    public static let accepted = "Your yes is saved. The plan is as it was. Open a day to change it, or ask Coach to."
    public static let declined = "Your no is saved. The plan is as it was."

    /// The strongest reason first. `ignored` are the ids put away today.
    public static func decide(_ f: TodayFacts, ignored: Set<String> = []) -> TodayLine? {
        // The picture of another day says nothing about this one.
        let read = ofToday(f)
        if let line = safety(f, read) { return line }
        // The hold is above this line already, and nothing is put beside it.
        if f.run?.hold != nil { return nil }
        if case .held? = read?.value.runningHold { return nil }
        // An answer saved earlier may have been answered since.
        let picture = read?.stale == nil ? read?.value : nil

        var reasons: [TodayLine?] = [returning(f, picture), proposal(f)]
        if !f.lifts.isEmpty || f.run?.runs.isEmpty == false {
            reasons += [watchLift(f, picture), watch(f, picture), injury(f), yesterday(f)]
        } else {
            reasons.append(missed(f))
        }
        // It changes nothing about today, so everything else is said first.
        reasons.append(fuel(f))
        let said = reasons.compactMap { $0 }
        // One put away makes room for the next, never for an all-clear.
        return said.isEmpty ? clear(f, picture) : said.first { !ignored.contains($0.id) }
    }

    /// The safety line alone. It waits for nothing but the picture itself.
    public static func safety(_ f: TodayFacts) -> TodayLine? { safety(f, ofToday(f)) }

    private static func ofToday(_ f: TodayFacts) -> Cached<TrainingPicture>? {
        f.picture.flatMap { $0.value.asOf == f.today ? $0 : nil }
    }

    // MARK: Reasons, strongest first

    /// Rows 1 to 4, in the server's own words.
    static func safety(_ f: TodayFacts, _ read: Cached<TrainingPicture>?) -> TodayLine? {
        guard let read, (1...4).contains(read.value.verdict.row) else { return nil }
        let v = read.value.verdict
        // Said already, with the planned run it is about.
        let hasOthers = (v.rows ?? []).contains { (1...4).contains($0) && $0 != v.row }
        if let hold = f.run?.hold, hold.sentence.hasPrefix(v.sentence) {
            // That speaks for one flag. The others must not go unsaid.
            guard v.also > 0 || hasOthers else { return nil }
            return TodayLine(id: "safety", what: "More than one safety flag is open today",
                             why: f.lifts.isEmpty ? "The hold on your run is only one of them."
                                 : "The hold on your run is only one of them. \(names(f)) \(are(f)) still in today’s plan.",
                             isSafety: true, details: ["Check in to see what you recorded, or ask Coach what is open."],
                             actions: [.checkIn] + f.lifts.map(open))
        }
        var line = TodayLine(id: "safety", what: v.sentence, why: "", isSafety: true)
        if !f.lifts.isEmpty {
            let plan = "\(names(f)) \(are(f)) still in today’s plan. Only you can change that."
            line.why = v.side == "running" ? "This is about running. \(plan)" : plan
            if v.row >= 3, v.side != "running" { line.actions = f.lifts.map(open) }
        }
        // A screening answer outranks a hold and must not hide it.
        if case .held(let hold) = read.value.runningHold, hold.sentence != v.sentence, f.run?.hold == nil {
            line.why = "\(hold.sentence) \(line.why)".trimmingCharacters(in: .whitespaces)
        }
        if v.also > 0 { line.details.append("\(v.also) more like it.") }
        if hasOthers { line.details.append("Another safety flag is open as well.") }
        if read.stale != nil { line.details.append("This is what this phone saved earlier today.") }
        return line
    }

    /// Row 5, for the side that has work today.
    static func returning(_ f: TodayFacts, _ p: TrainingPicture?) -> TodayLine? {
        guard let v = p?.verdict, v.row == 5 else { return nil }
        let isRun = v.side == "running"
        guard isRun ? f.run?.runs.isEmpty == false : !f.lifts.isEmpty else { return nil }
        // "Returning after 18 days off lifting: first session at about 90% of the previous load."
        let parts = v.sentence.components(separatedBy: ": ")
        let advice = parts.dropFirst().joined(separator: ": ").capitalizedFirst
        return TodayLine(
            id: "returning:\(v.side ?? "")", what: parts[0], why: advice.isEmpty ? "Today’s plan is not changed for it." : advice,
            details: ["Counted from the last session that was recorded. Today’s plan is not changed for it."],
            actions: isRun ? [] : f.lifts.map(open))
    }

    static func proposal(_ f: TodayFacts) -> TodayLine? {
        guard let read = f.adaptations, read.stale == nil else { return nil }
        // A window that is over can no longer be agreed to.
        let waiting = read.value.filter { $0.endsOn >= f.today }
        guard let a = waiting.first else { return nil }
        var details = ["Coach: \(a.explanation)"]
        if let note = a.change.note, !note.isEmpty { details.append(note) }
        if let e = a.evidence {
            details.append("Written from \(e.count) \(e.count == 1 ? "entry" : "entries") in your record, up to \(Dates.day(e.asOf, today: f.today)).")
        }
        if a.guardrail?.status == "warned" { details.append("The training rules gave a warning about this change.") }
        if a.guardrail?.status == "not_evaluated" { details.append("The training rules did not check this change.") }
        details.append("Your answer is saved. It does not edit the plan\(f.lifts.isEmpty ? "" : ": \(names(f)) \(stay(f)) until you change \(f.lifts.count == 1 ? "it" : "them")").")
        if waiting.count > 1 { details.append("\(waiting.count - 1) more \(waiting.count == 2 ? "waits" : "wait") after this one.") }
        let window = PlanWeekText.range(a.startsOn, a.endsOn)
        return TodayLine(id: "adaptation:\(a.id)", what: "\(kind(a.kind)) is waiting for your answer",
                         why: "\(scope(a, f)): \(change(a.change)), \(window)", details: details, actions: [.decide(a.id)])
    }

    /// Row 8, only when the lift is in today's plan.
    static func watchLift(_ f: TodayFacts, _ p: TrainingPicture?) -> TodayLine? {
        guard let v = p?.verdict, v.row == 8, let facts = v.params, let id = facts.exerciseId,
              let day = f.lifts.first(where: { $0.exercises[id] != nil }) else { return nil }
        let flag: String
        switch facts.flagKind {
        case "e1rm_down": flag = "Estimated max down two sessions in a row"
        case "rpe_up_at_load": flag = "RPE up at the same load and reps, two sessions in a row"
        case "missed_reps": flag = "Missed the planned reps two sessions in a row"
        default: return nil
        }
        let last = facts.latestOn.map { ", last on \(Dates.day($0, today: f.today))" } ?? ""
        return TodayLine(id: "lift:\(id):\(facts.latestOn ?? "")", what: "Watch \(day.exercises[id] ?? "this lift") in \(day.title)",
                         why: "\(flag)\(last).", details: ["\(day.title) is not changed for it. What to do about it is your decision."],
                         actions: [open(day)])
    }

    /// Row 9's one thing to watch: a pain under the rule, or the server's sentence.
    static func watch(_ f: TodayFacts, _ p: TrainingPicture?) -> TodayLine? {
        guard let v = p?.verdict, v.row == 9, v.pointsAt != nil else { return nil }
        if let facts = v.params, let nrs = facts.nrs, let day = facts.day {
            let place = (facts.site ?? "pain").capitalizedFirst
            return TodayLine(id: "pain:\(place):\(day)", what: asPlanned(f),
                             why: "\(place) was \(TrainingDays.trimmed(nrs))/10, \(on(day, f.today)). Check in if it has changed.",
                             details: ["This is the highest pain you recorded in the last 14 days. It is under the level at which the app says to hold."],
                             actions: [.checkIn])
        }
        return TodayLine(id: "watch:\(v.sentence)", what: asPlanned(f), why: v.sentence.replacingOccurrences(of: "On plan. ", with: ""),
                         details: ["Today’s plan is not changed for it."], actions: [.checkIn])
    }

    /// An open injury heard of in the last 14 days, the window the server reads pain in.
    static func injury(_ f: TodayFacts) -> TodayLine? {
        guard let today = Dates.dayNumber(f.today) else { return nil }
        func last(_ i: TodayFacts.Injury) -> String { max(i.lastOn ?? i.openedOn, i.openedOn) }
        let recent = (f.injuries ?? []).filter { i in Dates.dayNumber(last(i)).map { today - $0 <= 14 } ?? false }
        guard let i = recent.max(by: { (last($0), $0.id) < (last($1), $1.id) }) else { return nil }
        let told = i.lastOn != nil && i.reports > 0
            ? "\(i.reports) \(i.reports == 1 ? "report" : "reports"), the last \(on(last(i), f.today))" : "tracked since \(Dates.day(i.openedOn, today: f.today))"
        var details = ["You have been tracking this since \(Dates.day(i.openedOn, today: f.today)). Today’s plan is not changed for it."]
        if recent.count > 1 { details.append("\(recent.count - 1) more \(recent.count == 2 ? "injury is" : "injuries are") being tracked.") }
        return TodayLine(id: "injury:\(i.id):\(last(i))", what: asPlanned(f), why: "\(i.label.capitalizedFirst): \(told). Check in if it has changed.",
                         details: details, actions: [.checkIn])
    }

    /// Yesterday's run that the running coach calls key or long, once one was
    /// recorded, beside today's lifting. Whether it was hard is not known here.
    static func yesterday(_ f: TodayFacts) -> TodayLine? {
        guard !f.lifts.isEmpty, let done = f.yesterdayDone.first(where: { $0.word == "Run" }) else { return nil }
        let labels = f.yesterdayPlanned.flatMap { PlanWeekText.labels($0.content) }
        guard let label = labels.first(where: { $0 == "long" }) ?? labels.first else { return nil }
        return TodayLine(id: "yesterday:\(done.id)", what: asPlanned(f),
                         why: "Yesterday had your coach’s \(label) run. Recorded: \(done.facts ?? "a run").",
                         details: ["Your plans put these days next to each other. Nothing here was moved."], actions: f.lifts.map(open))
    }

    /// Only on a day with nothing else to do, and only the latest.
    static func missed(_ f: TodayFacts) -> TodayLine? {
        // A running plan that was not read may hold a run for today.
        guard f.isPlanFresh, f.isRunRead, f.run == nil, !f.hasLifted, !f.hasDay, let day = f.missed.max(by: { $0.date < $1.date }) else { return nil }
        return TodayLine(id: "missed:\(day.id)", what: "\(day.title) can still be done",
                         why: "It was planned for \(Dates.day(day.date, today: f.today)). Nothing is planned today.",
                         details: ["You do not have to make it up. If you leave it, the rest of the plan stays as it is."],
                         actions: [.start(id: day.id, title: day.title), open(day)])
    }

    /// The server's own ask (v_fuel_history): a run over 90 minutes, or a race.
    static func fuel(_ f: TodayFacts) -> TodayLine? {
        guard let run = f.fuelRun else { return nil }
        let day = on(run.localDate, f.today).capitalizedFirst
        return TodayLine(id: "fuel:\(run.id)", what: "What did you take on your \(run.isRace ? "race" : "long run")?",
                         why: "\(day), \(EnduranceText.duration(Double(run.durationS))). A few taps give your carbs per hour.",
                         details: ["Nothing taken is an answer too. You can always add it later on the run’s own page."],
                         actions: [.addFuel(FuelSubject(run)), .skipFuel(run.id)])
    }

    /// Said only when everything that could speak against it was read, today.
    static func clear(_ f: TodayFacts, _ p: TrainingPicture?) -> TodayLine? {
        guard f.isPlanFresh, !f.hasLifted, !f.lifts.isEmpty || f.run?.runs.isEmpty == false, f.run?.unread == nil, let p, let rows = p.verdict.rows,
              // Row 7 is about the season, not about today.
              Set(rows).isSubset(of: [7]), p.runningHold == .clear,
              let waiting = f.adaptations, waiting.stale == nil, let injuries = f.injuries, injuries.isEmpty else { return nil }
        return TodayLine(id: "clear", what: asPlanned(f), why: "Nothing you have recorded says to change \(count(f) == 1 ? "it" : "them").")
    }

    // MARK: Words

    static func open(_ d: TodayFacts.Lift) -> Action { .openDay(id: d.id, title: d.title) }

    static func names(_ f: TodayFacts) -> String { list(f.lifts.map(\.title)) }
    static func are(_ f: TodayFacts) -> String { f.lifts.count == 1 ? "is" : "are" }
    static func stay(_ f: TodayFacts) -> String { f.lifts.count == 1 ? "stays" : "stay" }
    static func count(_ f: TodayFacts) -> Int { f.lifts.count + (f.run?.runs.count ?? 0) }

    /// "Lower B stays as planned", "Lower B and Easy stay as planned".
    static func asPlanned(_ f: TodayFacts) -> String {
        "\(list(f.lifts.map(\.title) + (f.run?.runs.map(\.title) ?? []))) \(count(f) == 1 ? "stays" : "stay") as planned"
    }

    static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return "\(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    /// "today", "yesterday", "on Tue 22 Dec".
    static func on(_ day: String, _ today: String) -> String {
        guard let d = Dates.dayNumber(day), let t = Dates.dayNumber(today) else { return day }
        return d == t ? "today" : d == t - 1 ? "yesterday" : "on \(Dates.day(day, today: today))"
    }

    static func kind(_ kind: String) -> String {
        switch kind {
        case "deload": "A deload"
        case "load_adjustment": "A load change"
        case "volume_adjustment": "A volume change"
        case "detraining_replan": "A return after a gap"
        case "illness_swap": "A change for illness"
        case "stress_swap": "A change for stress"
        default: "A change"
        }
    }

    static func scope(_ a: Adaptation, _ f: TodayFacts) -> String {
        if let id = a.exerciseId { return f.lifts.lazy.compactMap { $0.exercises[id] }.first ?? "One lift" }
        return a.modality == "running" ? "Running" : a.modality == "both" ? "Lifting and running" : "Lifting"
    }

    static func change(_ c: Adaptation.Change) -> String {
        func moved(_ what: String, _ pct: Double) -> String {
            pct == 0 ? "\(what) unchanged" : "\(what) \(pct < 0 ? "down" : "up") \(TrainingDays.trimmed(abs(pct)))%"
        }
        func counted(_ n: Double, _ one: String) -> String { "\(TrainingDays.trimmed(n)) \(one)\(n == 1 ? "" : "s")" }
        let swaps = ["easy_for_quality": "an easy session in place of a hard one", "rest_for_session": "rest in place of a session",
                     "shorter_session": "a shorter session", "lower_body_for_upper": "a swap between lower and upper body",
                     "run_for_cross_training": "a swap between running and cross-training"]
        let parts: [String?] = [
            c.repeatLastWeek == true ? "repeat last week" : nil, c.restartPhase == true ? "restart the phase" : nil,
            c.dropBackWeeks.map { "drop back \(counted($0, "week"))" }, c.easyDays.map { counted($0, "easy day") }, c.swap.flatMap { swaps[$0] },
            c.firstSessionPct.map { "first session at \(TrainingDays.trimmed($0))% of the last load" }, c.volumePct.map { moved("volume", $0) },
            c.loadPct.map { moved("load", $0) }, c.intensity.map { "intensity \($0)" },
        ]
        let said = parts.compactMap { $0 }
        return said.isEmpty ? "see the coach’s words" : said.joined(separator: ", ")
    }
}

/// The reasons put away on this phone, for one account's one day. Tomorrow asks again.
public enum TodayIgnored {
    public static func ids(_ stored: String, owner: String, day: String) -> Set<String> {
        let mark = "\(owner)|\(day)|"
        return Set(stored.components(separatedBy: "\n").filter { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)) })
    }

    /// With one more, and without what belongs to another day or account.
    public static func adding(_ id: String, to stored: String, owner: String, day: String) -> String {
        ids(stored, owner: owner, day: day).union([id.replacingOccurrences(of: "\n", with: " ")]).sorted()
            .map { "\(owner)|\(day)|\($0)" }.joined(separator: "\n")
    }
}
