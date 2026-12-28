// Bringing in a running coach's plan (ST-53, frames P1a to P1d). Pure: what
// each screen says, and the drafts it writes. Every draft built here already
// keeps the limits the server checks (external_plans, planned_efforts), so one
// is refused only for what happened elsewhere, never for its shape.

import Foundation
import StrengthCore
import StrengthReads

/// Why something cannot be written yet, in words the athlete can act on.
public struct PlanImportProblem: Error, Equatable, Sendable {
    public var text: String
    public init(_ text: String) { self.text = text }
}

// MARK: Words

public enum PlanImportText {
    public static let offline = "No answer from the server. Nothing is known to have changed. Try again when you are online."
    public static let signedOut = "You are signed out. Nothing changed. Sign in and try again."
    public static let failed = "That did not work. Nothing is known to have changed. Try again."
    public static let savedNotRead = "Saved. It could not be read back yet, so what is worth asking your coach is not shown."

    /// One line of text with nothing invisible in it: the server's `plain_line`.
    static func line(_ text: String, _ max: Int) -> String {
        let shown = String(String.UnicodeScalarView(text.unicodeScalars.map { (c: Unicode.Scalar) -> Unicode.Scalar in
            isHidden(c.value) ? Unicode.Scalar(0x20) : c
        }))
        let one = shown.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return cut(one, max)
    }

    /// Postgres counts characters by code point, so this does too.
    static func cut(_ text: String, _ max: Int) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(max))).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isHidden(_ v: UInt32) -> Bool {
        switch v {
        case 0...0x1f, 0x7f...0x9f, 0xad, 0x200b...0x200f, 0x2028, 0x2029, 0x202a...0x202e, 0x2060...0x2064, 0x2066...0x206f,
             0xfeff, 0xfff9...0xfffb: true
        default: false
        }
    }

    /// "12.25", "12.5", "12": at most `places` decimals and no trailing zeros.
    static func number(_ value: Double, _ places: Int) -> String {
        var s = String(format: "%.\(places)f", value)
        guard s.contains(".") else { return s }
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// "40 min", "2:50".
    static func time(minutes: Double) -> String {
        guard minutes >= 60 else { return "\(number(minutes, 1)) min" }
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    /// "4 min", "90 s", "4 min 30 s".
    static func stepTime(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s % 60 == 0, s > 0 { return "\(s / 60) min" }
        return s < 120 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }

    /// "400 m", "1,200 m", "12.0 km".
    static func stepDistance(_ metres: Double) -> String {
        DistanceUnit.current.step(metres, from: 5000)
    }

    /// The step's own name, as the correction sheet labels it.
    public static func kind(_ kind: String) -> String {
        switch kind {
        case "warm_up": "Warm-up"
        case "work": "Work"
        case "recovery": "Recovery"
        case "cool_down": "Cool-down"
        case "strides": "Strides"
        default: "Step"
        }
    }

    /// "6 × 4 min uphill", "15 min easy", "6 strides".
    public static func step(_ s: PlanStep) -> String {
        let times = s.repeats.flatMap { $0 > 1 ? number($0, 1) : nil }
        let length = s.distanceM.map(stepDistance) ?? s.durationS.map(stepTime)
        let name: [String]
        switch s.kind {
        case "recovery": name = ["recovery", s.target].compactMap { $0 }
        case "strides": name = ["strides", s.target].compactMap { $0 }
        case "warm_up": name = [s.target ?? "warm-up"]
        case "cool_down": name = [s.target ?? "cool-down"]
        default: name = [s.target].compactMap { $0 }
        }
        let what = name.joined(separator: " ")
        guard let length else {
            if let times { return s.kind == "strides" ? "\(times) \(what)" : "\(times) × \(what.isEmpty ? "no length given" : what)" }
            return what.isEmpty ? "No length given" : what
        }
        return [times.map { "\($0) × \(length)" } ?? length, what].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// One run's facts: "15 min easy · 6 × 4 min uphill · 10 min easy". A total
    /// is left out only when it is just the steps added up.
    static func facts(_ run: RunContent) -> String {
        let steps = run.steps ?? []
        var parts: [String] = []
        if let km = run.distanceKm, km != PlanStepTotals.km(steps) { parts.append(DistanceUnit.current.trimmedDistance(km * 1000, 2)) }
        if let min = run.durationMin, min != PlanStepTotals.minutes(steps) { parts.append(time(minutes: min)) }
        if let target = run.target { parts.append(target) }
        parts += steps.prefix(4).map(step)
        if steps.count > 4 { parts.append(steps.count == 5 ? "1 more step" : "\(steps.count - 4) more steps") }
        return parts.isEmpty ? "No length given" : parts.joined(separator: " · ")
    }

    /// "7–13 Dec", "30 Nov–6 Dec".
    static func span(_ from: String, _ to: String) -> String {
        let a = Dates.shortDay(from).split(separator: " "), b = Dates.shortDay(to).split(separator: " ")
        guard a.count == 3, b.count == 3 else { return "\(from) to \(to)" }
        if from == to { return "\(a[1]) \(a[2])" }
        return a[2] == b[2] ? "\(a[1])–\(b[1]) \(b[2])" : "\(a[1]) \(a[2])–\(b[1]) \(b[2])"
    }

    static func sentence(_ text: String) -> String {
        let one = line(text, 300).capitalizedFirst
        guard let last = one.last else { return "It gave no reason." }
        return ".!?".contains(last) ? one : one + "."
    }

    /// Why a file was not read. The server's words are for a log; these are for a person.
    static func rejection(_ why: String) -> String {
        let w = why.lowercased()
        if w.contains("or a zip of them") { return sentence(why) }
        if w.contains("recorded") { return "A recorded run, not a planned one." }
        if w.contains("not a running workout") { return "A workout, but not a run." }
        if w.contains("not a workout file") { return "A FIT file, but not a planned workout." }
        if w.contains("not a fit file") || w.contains("no fit workout file") { return notWorkouts }
        if w.contains("integrity") || w.contains("fit decode") { return "The file is damaged. Ask your coach to send it again." }
        if w.contains("could not read the zip") { return "This ZIP could not be opened. Send the FIT files on their own." }
        if w.contains("split the archive") { return "Too many files in one ZIP. Send them in smaller ones." }
        return sentence(why)
    }

    static let notWorkouts = "Not a workout file. Send a FIT file, or a ZIP of them."
    public static let tooBig = "Too big to be a workout file."
    public static let notOpened = "This file could not be opened."

    /// Why the server refused a write.
    static func refusal(_ why: String) -> String {
        let w = why.lowercased()
        if w.contains("already over") { return "The last day of this plan has passed, so there is nothing left to confirm." }
        if ["no longer waiting", "replaced by a newer", "already waiting", "already decided"].contains(where: { w.contains($0) }) {
            return "This draft was changed somewhere else. Nothing was changed here."
        }
        return sentence(why)
    }

    /// What to say once the plan was read again after a refusal. `shown` is the
    /// draft that was on screen; `now` is nil when it could not be read.
    /// `fromFiles`: the athlete was making a draft from files, not checking one.
    public static func afterRefusal(_ why: String, shown: String?, now: RunningPlanState?, fromFiles: Bool = false) -> String {
        guard let now, now.draft?.id != shown else { return refusal(why) }
        if fromFiles { return "The draft waiting for you changed somewhere else, so nothing was saved. Make the draft again to use these files." }
        return now.draft == nil
            ? "That draft is no longer waiting. Nothing was changed here."
            : "The draft changed somewhere else. This is the one waiting now."
    }
}

/// What a run's steps add up to, when every one of them says. The same rounding
/// as the file reader (endurance-sync/plan_file.ts).
enum PlanStepTotals {
    static func km(_ steps: [PlanStep]) -> Double? {
        sum(steps, \.distanceM).map { ($0 / 10).rounded() / 100 }
    }

    static func minutes(_ steps: [PlanStep]) -> Double? {
        sum(steps, \.durationS).map { ($0 / 6).rounded() / 10 }
    }

    private static func sum(_ steps: [PlanStep], _ length: KeyPath<PlanStep, Double?>) -> Double? {
        guard !steps.isEmpty else { return nil }
        var total = 0.0
        for s in steps {
            guard let one = s[keyPath: length] else { return nil }
            total += one * (s.repeats ?? 1)
        }
        return total
    }
}

// MARK: P1b, the draft check

public struct PlanCheckModel: Equatable, Sendable {
    public struct Unread: Identifiable, Equatable, Sendable {
        /// Its place in the draft's list.
        public var id: Int
        /// "Sat 12 Dec", when the day is known.
        public var day: String?
        /// The coach's plan's own words, then what can be done about it.
        public var text: String
        /// The run it is about, when that run was read. Otherwise a run is missing.
        public var runId: String?
    }

    public struct Run: Identifiable, Equatable, Sendable {
        public var id: String
        /// "Mon 7".
        public var day: String
        /// "Dec", when the draft spans more than one month.
        public var month: String?
        public var title: String
        /// Only what the coach's own words call it.
        public var tags: [String]
        public var facts: String
    }

    public struct Question: Identifiable, Equatable, Sendable {
        public var id: Int
        /// "Sun 13 Dec · Long run", when it is about one run.
        public var about: String?
        public var text: String
    }

    public var planId: String
    public var coach: String
    /// "7–13 Dec · 5 runs read · 1 not read".
    public var facts: String
    public var unread: [Unread]
    public var runs: [Run]
    public var questions: [Question]

    public init?(_ state: RunningPlanState) {
        guard let plan = state.draft else { return nil }
        let ordered = PlanImportEdit.ordered(state.draftRuns)
        let months = Set(ordered.map { $0.content.plannedOn.prefix(7) }).count
        planId = plan.id
        coach = plan.sourceLabel
        let n = ordered.count
        facts = ([PlanImportText.span(plan.coversFrom, plan.coversTo), n == 1 ? "1 run read" : "\(n) runs read"]
            + (plan.unreadable.isEmpty ? [] : ["\(plan.unreadable.count) not read"])).joined(separator: " · ")
        unread = plan.unreadable.enumerated().map { i, item in
            let run = ordered.first { PlanImportEdit.isAbout(item, $0.content) }
            var said = PlanImportText.line(item.item, 200)
            while said.hasSuffix(".") { said.removeLast() }
            return Unread(id: i, day: item.on.map(Dates.shortDay),
                          text: "\(said). \(run == nil ? "Add it, or confirm without it." : "Check the run, or confirm it as it is.")",
                          runId: run?.id)
        }
        runs = ordered.map { r in
            let day = Dates.shortDay(r.content.plannedOn).split(separator: " ")
            return Run(id: r.id, day: day.prefix(2).joined(separator: " "),
                       month: months > 1 && day.count == 3 ? String(day[2]) : nil,
                       title: r.content.title,
                       tags: ["key", "long", "race"].filter(r.content.sourceLabels.contains).map(\.capitalizedFirst),
                       facts: PlanImportText.facts(r.content))
        }
        questions = state.warnings.enumerated().map { i, w in
            let about = [w.plannedOn.map(Dates.shortDay), w.title].compactMap { $0 }
            return Question(id: i, about: about.isEmpty ? nil : about.joined(separator: " · "), text: w.reason)
        }
    }

    /// Frame P2b's shape, for "Not this": what goes and what stays.
    public static func notThis(_ state: RunningPlanState) -> [String] {
        ["Nothing from this draft was ever in Today or Week.",
         state.live.map { "The plan you use now, from \($0.sourceLabel), does not change." } ?? "Your lifts do not change.",
         "To use it after all, import it again."]
    }
}

// MARK: A correction is a new draft

public enum PlanImportEdit {
    public enum Change: Equatable, Sendable {
        /// `run` in place of the draft's run `replacing`, or beside the others.
        /// `answering`: the unread item it was opened from.
        case save(RunContent, replacing: String?, answering: Int?)
        case remove(String)
        case rename(String)
    }

    static func ordered(_ runs: [PlannedRun]) -> [PlannedRun] {
        runs.sorted { ($0.content.plannedOn, $0.position) < ($1.content.plannedOn, $1.position) }
    }

    /// What a file could not say about a run is kept as "Its name: what".
    static func isAbout(_ item: RunningPlan.Unread, _ run: RunContent) -> Bool {
        item.on == run.plannedOn && item.item.hasPrefix(run.title + ": ")
    }

    /// The new draft that takes this one's place. Everything not changed is
    /// carried over exactly, and what the change answered stops being unread.
    public static func draft(_ change: Change, of state: RunningPlanState) throws -> PlanDraft {
        guard let plan = state.draft else { throw PlanImportProblem("That draft is no longer waiting.") }
        let old = ordered(state.draftRuns)
        var runs = old.map(\.content)
        var unread = plan.unreadable
        var coach = plan.sourceLabel
        switch change {
        case .rename(let name):
            coach = name
        case .remove(let id):
            guard let i = old.firstIndex(where: { $0.id == id }) else { throw gone }
            guard runs.count > 1 else {
                throw PlanImportProblem("This is the only run, and a plan needs one. Choose Not this to drop the whole draft.")
            }
            let removed = runs.remove(at: i)
            unread.removeAll { isAbout($0, removed) }
        case .save(let run, let replacing, let answering):
            if let answering, unread.indices.contains(answering) { unread.remove(at: answering) }
            let new = try cleaned(run)
            var before: RunContent?
            if let replacing {
                guard let i = old.firstIndex(where: { $0.id == replacing }) else { throw gone }
                before = runs[i]
                runs[i] = new
            } else {
                runs.append(new)
            }
            unread = unread.compactMap { item in
                if let before, isAbout(item, before) {
                    let what = item.item.dropFirst(before.title.count + 2)
                    return RunningPlan.Unread(item: PlanImportText.line("\(new.title): \(what)", 200), on: new.plannedOn)
                }
                // A run now stands on a day that had none read for it.
                if before?.plannedOn != new.plannedOn, item.on == new.plannedOn, !old.contains(where: { isAbout(item, $0.content) }) { return nil }
                return item
            }
        }
        return try checked(PlanDraft(supersedes: plan.id, sourceLabel: coach, coversFrom: plan.coversFrom, coversTo: plan.coversTo,
                                     runs: runs, unreadable: unread))
    }

    private static let gone = PlanImportProblem("That run is no longer in the draft.")

    /// The run as the server will take it.
    static func cleaned(_ run: RunContent) throws -> RunContent {
        var r = run
        r.title = PlanImportText.line(run.title, 80)
        guard !r.title.isEmpty else { throw PlanImportProblem("Give the run a name.") }
        guard Dates.dayNumber(run.plannedOn) != nil else { throw PlanImportProblem("Choose a day for \(r.title).") }
        r.target = run.target.map { PlanImportText.line($0, 200) }.flatMap { $0.isEmpty ? nil : $0 }
        r.description = run.description.map { PlanImportText.cut($0, 1000) }.flatMap { $0.isEmpty ? nil : $0 }
        r.distanceKm = run.distanceKm.map { ($0 * 100).rounded() / 100 }
        r.durationMin = run.durationMin.map { ($0 * 10).rounded() / 10 }
        if let km = r.distanceKm, !(km > 0 && km <= 500) { throw PlanImportProblem("A distance is more than 0 and at most \(DistanceUnit.current.mostPlanned).") }
        if let min = r.durationMin, !(min > 0 && min <= 6000) { throw PlanImportProblem("A time is more than 0 and at most 100 hours.") }
        if let steps = run.steps, steps.isEmpty { r.steps = nil }
        r.sourceLabels = PlanRunForm.labels.filter(run.sourceLabels.contains)
        return r
    }

    /// The limits on a whole draft. Its window grows to hold every run and
    /// never shrinks: a day without one is the coach's rest day.
    static func checked(_ draft: PlanDraft) throws -> PlanDraft {
        var d = draft
        d.sourceLabel = PlanImportText.line(draft.sourceLabel, 80)
        guard !d.sourceLabel.isEmpty else { throw PlanImportProblem("Say whose plan it is.") }
        // Swift's sort does not promise to keep equals in order.
        d.runs = d.runs.enumerated().sorted { ($0.element.plannedOn, $0.offset) < ($1.element.plannedOn, $1.offset) }.map(\.element)
        guard let first = d.runs.first?.plannedOn, let last = d.runs.last?.plannedOn else { throw PlanImportProblem("A plan needs at least one run.") }
        guard d.runs.count <= 400 else { throw PlanImportProblem("A plan holds at most 400 runs. Bring it in as two.") }
        for (day, runs) in Dictionary(grouping: d.runs, by: \.plannedOn) where runs.count > 10 {
            throw PlanImportProblem("\(Dates.shortDay(day)) has \(runs.count) runs. A day holds at most 10.")
        }
        d.coversFrom = Swift.min(d.coversFrom, first)
        d.coversTo = Swift.max(d.coversTo, last)
        guard let from = Dates.dayNumber(d.coversFrom), let to = Dates.dayNumber(d.coversTo), to - from <= 370 else {
            throw PlanImportProblem("\(Dates.longDay(d.coversFrom)) to \(Dates.longDay(d.coversTo)) is more than a year. Check the days.")
        }
        if d.unreadable.count > 50 {
            d.unreadable = Array(d.unreadable.prefix(49)) + [RunningPlan.Unread(item: "\(d.unreadable.count - 49) more things")]
        }
        return d
    }

    /// A second try at the same draft keeps its id, so it is written once even
    /// when the first answer was lost on the way back.
    public static func retrying(_ last: PlanDraft?, _ new: PlanDraft) -> PlanDraft {
        guard let last else { return new }
        var same = new
        same.id = last.id
        return same == last ? last : new
    }

    /// The draft just written, for when it cannot be read back yet.
    public static func written(_ draft: PlanDraft, over state: RunningPlanState, fromFiles: Bool) -> RunningPlanState {
        var s = state
        s.draft = RunningPlan(id: draft.id, sourceKind: fromFiles ? "fit_workouts" : state.draft?.sourceKind ?? "fit_workouts",
                              sourceLabel: draft.sourceLabel, coversFrom: draft.coversFrom, coversTo: draft.coversTo,
                              revision: (state.draft?.revision ?? state.live?.revision ?? 0) + 1, unreadable: draft.unreadable,
                              proposedBy: "athlete", createdAt: state.draft?.createdAt ?? "")
        s.draftRuns = draft.runs.enumerated().map { i, r in
            PlannedRun(id: "\(draft.id)-\(i)", sourceLabel: draft.sourceLabel, position: i, content: r)
        }
        s.warnings = []
        return s
    }
}

// MARK: P1c, one run as it is typed

public struct PlanRunForm: Equatable, Sendable {
    /// The words a plan may use for a run, and the only ones.
    public static let labels = ["key", "long", "easy", "recovery", "race"]

    /// YYYY-MM-DD, or nil until it is chosen.
    public var day: String?
    public var title: String
    public var distance: String
    /// "45", or "2:50" for hours and minutes.
    public var time: String
    public var target: String
    public var called: Set<String>
    public private(set) var steps: [PlanStep]
    /// What `distance` is typed in. Kept by the form, so one that is open never changes its meaning.
    public let unit: DistanceUnit
    /// The run it started from. What the form does not show stays as it is here.
    public let original: RunContent?

    public init(day: String?, unit: DistanceUnit = .current) {
        self.unit = unit
        self.day = day
        title = ""
        distance = ""
        time = ""
        target = ""
        called = []
        steps = []
        original = nil
    }

    public init(_ run: RunContent, unit: DistanceUnit = .current) {
        self.unit = unit
        day = run.plannedOn
        title = run.title
        distance = Self.shown(km: run.distanceKm, unit)
        time = Self.shown(minutes: run.durationMin)
        target = run.target ?? ""
        called = Set(run.sourceLabels)
        steps = run.steps ?? []
        original = run
    }

    /// "Tue 8 Dec · Hill repeats", or what is being added.
    public var heading: String {
        if let original { return "\(Dates.shortDay(original.plannedOn)) · \(original.title)" }
        return day.map { "Add the run on \(Dates.shortDay($0))" } ?? "Add a run"
    }

    /// "Key", "Key, Long", or that the coach did not say.
    public var calledText: String {
        let said = Self.labels.filter(called.contains).map(\.capitalizedFirst)
        return said.isEmpty ? "Nothing" : said.joined(separator: ", ")
    }

    /// A run made of steps shows its totals only when the plan gave some.
    public var showsTotals: Bool { steps.isEmpty || original?.distanceKm != nil || original?.durationMin != nil || original?.target != nil }

    public mutating func call(_ label: String, _ on: Bool) {
        if on { _ = called.insert(label) } else { _ = called.remove(label) }
    }

    public mutating func setStep(_ index: Int, _ step: PlanStep) {
        guard steps.indices.contains(index) else { return }
        var new = steps
        new[index] = step
        replaceSteps(new)
    }

    public mutating func removeStep(_ index: Int) {
        guard steps.indices.contains(index) else { return }
        var new = steps
        new.remove(at: index)
        replaceSteps(new)
    }

    /// A total that was only the steps added up follows them. One the coach
    /// gave on its own stays.
    private mutating func replaceSteps(_ new: [PlanStep]) {
        if let km = PlanStepTotals.km(steps), distance == Self.shown(km: km, unit) { distance = Self.shown(km: PlanStepTotals.km(new), unit) }
        if let min = PlanStepTotals.minutes(steps), time == Self.shown(minutes: min) { time = Self.shown(minutes: PlanStepTotals.minutes(new)) }
        steps = new
    }

    public func content() throws -> RunContent {
        guard let day else { throw PlanImportProblem("Choose the day of this run.") }
        var r = original ?? RunContent(plannedOn: day, title: title)
        r.plannedOn = day
        r.title = title
        if distance != Self.shown(km: r.distanceKm, unit) {
            // The steps added up are saved as they are, not as they were rounded to be read.
            let added = PlanStepTotals.km(steps)
            r.distanceKm = added != nil && distance == Self.shown(km: added, unit) ? added : try Self.km(distance, unit)
        }
        if time != Self.shown(minutes: r.durationMin) { r.durationMin = try Self.minutes(time) }
        r.target = target.isEmpty ? nil : target
        r.sourceLabels = Self.labels.filter(called.contains)
        r.steps = steps.isEmpty ? nil : steps
        return try PlanImportEdit.cleaned(r)
    }

    /// Nothing typed over: saving would write the same draft again.
    public var isUnchanged: Bool {
        guard let original else { return false }
        return self == PlanRunForm(original, unit: unit)
    }

    /// "Distance, km": over what is typed.
    public var distanceLabel: String { "Distance, \(unit.symbol)" }

    /// Two decimals. A plan keeps a hundredth of a kilometre, finer than a
    /// hundredth of a mile, so what was typed comes back as it was typed.
    static func shown(km: Double?, _ unit: DistanceUnit = .km) -> String { km.map { PlanImportText.number(unit.far($0 * 1000), 2) } ?? "" }

    static func shown(minutes: Double?) -> String {
        guard let m = minutes else { return "" }
        guard m >= 60, m == m.rounded(), m <= 24 * 60 else { return PlanImportText.number(m, 1) }
        return String(format: "%d:%02d", Int(m) / 60, Int(m) % 60)
    }

    static func plain(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: ",", with: ".")
        // Double() also reads "inf", "nan" and "1e5".
        guard !t.isEmpty, t.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }) else { return nil }
        return Double(t)
    }

    static func km(_ text: String, _ unit: DistanceUnit = .km) throws -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        guard let v = plain(t), v > 0 else { throw PlanImportProblem("Write the distance in \(unit.symbol), like 12.5, or leave it empty.") }
        return unit == .km ? v : v * unit.metres / 1000
    }

    static func minutes(_ text: String) throws -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let wrong = PlanImportProblem("Write the time in minutes, like 45, or in hours and minutes, like 2:50.")
        guard t.contains(":") else {
            guard let v = plain(t), v > 0 else { throw wrong }
            return v
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        // "45:00" is more likely 45 minutes than 45 hours: ask, never guess.
        guard parts.count == 2, let h = parts[0], let m = parts[1], (0...24).contains(h), (0...59).contains(m), h + m > 0 else { throw wrong }
        return Double(h * 60 + m)
    }
}

/// One step of a run as it is typed. Its kind stays the coach's.
public struct PlanStepForm: Equatable, Sendable {
    public var repeats: String
    /// "4", or "4:30" for minutes and seconds.
    public var time: String
    public var metres: String
    public var target: String
    public let original: PlanStep

    public init(_ step: PlanStep) {
        original = step
        repeats = Self.shown(step.repeats)
        time = Self.shown(seconds: step.durationS)
        metres = Self.shown(step.distanceM)
        target = step.target ?? ""
    }

    public func step() throws -> PlanStep {
        var s = original
        if repeats != Self.shown(original.repeats) {
            s.repeats = try Self.value(repeats, "Write how many times as a whole number, like 6.")
            if let n = s.repeats, n != n.rounded() { throw PlanImportProblem("Write how many times as a whole number, like 6.") }
        }
        if metres != Self.shown(original.distanceM) { s.distanceM = try Self.value(metres, "Write the distance in metres, like 400, or leave it empty.") }
        if time != Self.shown(seconds: original.durationS) { s.durationS = try Self.seconds(time) }
        let said = PlanImportText.line(target, 200)
        s.target = said.isEmpty ? nil : said
        return s
    }

    static func shown(_ v: Double?) -> String { v.map { PlanImportText.number($0, 2) } ?? "" }

    static func shown(seconds: Double?) -> String {
        guard let v = seconds else { return "" }
        let s = Int(v.rounded())
        return s % 60 == 0 ? "\(s / 60)" : String(format: "%d:%02d", s / 60, s % 60)
    }

    private static func value(_ text: String, _ wrong: String) throws -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        guard let v = PlanRunForm.plain(t), v >= 0.01, v <= 200_000 else { throw PlanImportProblem(wrong) }
        return v
    }

    private static func seconds(_ text: String) throws -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let wrong = PlanImportProblem("Write the time in minutes, like 4, or in minutes and seconds, like 4:30.")
        guard t.contains(":") else {
            guard let v = PlanRunForm.plain(t), v >= 0.01, v * 60 <= 200_000 else { throw wrong }
            return v * 60
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2, let m = parts[0], let s = parts[1], (0...3000).contains(m), (0...59).contains(s), m + s > 0 else { throw wrong }
        return Double(m * 60 + s)
    }
}

// MARK: Workout files, and the day each run is for

public struct PlanFilesModel: Equatable, Sendable {
    public struct Run: Identifiable, Equatable, Sendable {
        public var id: Int
        public var file: String
        public var run: RunContent
        public var facts: String
        /// What the file says that could not be read, as one line.
        public var unread: String?
        /// The day from the file's name, or nil until the athlete picks one.
        public var day: String?
        var unreadable: [String]
    }

    public struct Rejected: Identifiable, Equatable, Sendable {
        public var id: Int
        public var file: String
        public var why: String
    }

    public private(set) var runs: [Run]
    public let rejected: [Rejected]

    public init(_ results: [PlanFileResult]) {
        var yes: [Run] = []
        var no: [Rejected] = []
        for (i, r) in results.enumerated() {
            switch r {
            case .read(let name, let run, let unreadable):
                yes.append(Run(id: i, file: name, run: run, facts: PlanImportText.facts(run),
                               unread: unreadable.isEmpty ? nil : "Could not read: \(unreadable.joined(separator: ", ")).",
                               day: Dates.dayNumber(run.plannedOn) == nil ? nil : run.plannedOn, unreadable: unreadable))
            case .rejected(let name, let why):
                no.append(Rejected(id: i, file: name, why: PlanImportText.rejection(why)))
            }
        }
        runs = yes
        rejected = no
    }

    /// Starts like a FIT file or a ZIP. Anything else is not sent at all.
    public static func looksLikeWorkouts(_ data: Data) -> Bool {
        let head = Array(data.prefix(12))
        guard head.count == 12 else { return false }
        return Array(head[8..<12]) == Array(".FIT".utf8) || Array(head[0..<4]) == [0x50, 0x4b, 0x03, 0x04]
    }

    public static func notWorkouts(_ name: String) -> PlanFileResult { .rejected(name: name, why: PlanImportText.notWorkouts) }

    public mutating func setDay(_ id: Int, _ day: String) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].day = day
    }

    /// A first guess for a run without a day: the one after the run above it.
    public func suggestedDay(_ id: Int, today: String) -> String {
        let above = runs.prefix { $0.id != id }.last { $0.day != nil }?.day
        return above.flatMap(Dates.dayNumber).map { Dates.day(fromNumber: $0 + 1) } ?? today
    }

    public mutating func leaveOut(_ id: Int) { runs.removeAll { $0.id == id } }

    /// The draft these make. It covers from the first day given to the last,
    /// and takes the place of a draft that is already waiting.
    public func draft(coach: String, state: RunningPlanState) throws -> PlanDraft {
        let missing = runs.filter { $0.day == nil }.count
        guard missing == 0 else { throw PlanImportProblem(missing == 1 ? "1 run still needs a day." : "\(missing) runs still need a day.") }
        var contents: [RunContent] = []
        var unread: [RunningPlan.Unread] = []
        for r in runs {
            var c = r.run
            c.plannedOn = r.day ?? ""
            c = try PlanImportEdit.cleaned(c)
            contents.append(c)
            unread += r.unreadable.map { RunningPlan.Unread(item: PlanImportText.line("\(c.title): \($0)", 200), on: c.plannedOn) }
        }
        let days = contents.map(\.plannedOn)
        guard let first = days.min(), let last = days.max() else { throw PlanImportProblem("A plan needs at least one run.") }
        guard last >= state.today else { throw PlanImportProblem("Every day here has passed. A plan needs a run today or later.") }
        return try PlanImportEdit.checked(PlanDraft(supersedes: state.draft?.id, sourceLabel: coach, coversFrom: first, coversTo: last,
                                                    runs: contents, unreadable: unread))
    }
}
