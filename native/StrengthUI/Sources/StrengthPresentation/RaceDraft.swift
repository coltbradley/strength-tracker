// A race as it is typed in: added for a day to come, or made from a run that
// was one. What is not typed stays empty, and a figure nobody touched keeps
// every digit it came with, whatever unit it is shown in.

import Foundation
import StrengthCore
import StrengthReads

/// What the athlete wants of the day. A time is `events.goal_time_s`; "just
/// finish" has no column and is the first line of the race's notes, as the
/// server reads it too (`race_readiness`).
public enum RaceGoal: Equatable, Sendable {
    case finish
    case time(Int)

    static let mark = "Goal: "
    static let finishWords = "just finish"

    /// "Just finish", "9:30:00".
    public var words: String {
        switch self {
        case .finish: Self.finishWords.capitalizedFirst
        case .time(let s): EnduranceText.duration(Double(s))
        }
    }

    /// A race's goal, and its notes without it. The column wins over a line.
    static func of(_ e: RaceEvent) -> (goal: RaceGoal?, rest: String?) {
        let (said, rest) = split(e.notes)
        return (e.goalTimeS.map { .time(Int($0)) } ?? said, rest)
    }

    /// Notes from before the column hold a time as "Goal: 9:30:00"; the next save
    /// moves it. A line written any other way stays a note.
    static func split(_ notes: String?) -> (goal: RaceGoal?, rest: String?) {
        guard let notes else { return (nil, nil) }
        let lines = notes.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = lines.first, first.hasPrefix(mark) else { return (nil, notes) }
        let text = first.dropFirst(mark.count), parts = text.split(separator: ":").map { Int($0) }
        let goal: RaceGoal
        if text == finishWords { goal = .finish }
        else if parts.count == 3, let h = parts[0], let m = parts[1], let s = parts[2], h >= 0, (0..<60).contains(m), (0..<60).contains(s) { goal = .time(h * 3600 + m * 60 + s) }
        else { return (nil, notes) }
        let rest = lines.count > 1 ? String(lines[1]) : ""
        return (goal, rest.isEmpty ? nil : rest)
    }
}

public struct RaceDraft: Equatable, Sendable {
    public enum GoalKind: String, CaseIterable, Identifiable, Sendable {
        case none, finish, time
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none: "None"
            case .finish: "Just finish"
            case .time: "A time"
            }
        }
    }

    /// The three importances, as a season reads them.
    public static let priorities = [("A", "The one I train for"), ("B", "Matters, but is not the main one"), ("C", "For training or for fun")]
    public static let terrains = [("trail", "Trail"), ("road", "Road"), ("mixed", "Mixed"), ("track", "Track")]

    public let id: String
    public let isNew: Bool
    /// Opened from a run, to say that it was this race.
    public private(set) var isFromRun = false
    public var name: String
    public var day: String
    /// In the unit chosen when the form opened.
    public var distance: String
    public var climb: String
    public var descent: String
    public var terrain: String?
    public var priority: String
    public var goal: GoalKind
    public var hours: String
    public var minutes: String
    public var seconds: String
    /// The run that was the race.
    public let activityId: String?
    public let unit: DistanceUnit
    /// The race as it stands in the record; nil for a new one.
    public private(set) var was: RaceEvent?
    /// What each field stood at, and the figure behind it.
    private let given: RaceEvent
    private let shown: [String]
    private let rest: String?

    init(_ e: RaceEvent, isNew: Bool, unit: DistanceUnit) {
        id = e.id
        self.isNew = isNew
        self.unit = unit
        given = e
        was = isNew ? nil : e
        name = e.name
        day = e.eventOn
        func whole(_ metres: Double?) -> String { metres.map { "\(Int(($0 / unit.heightMetres).rounded()))" } ?? "" }
        distance = e.distanceKm.map { PlanImportText.number($0 * 1000 / unit.metres, 1) } ?? ""
        climb = whole(e.ascentM)
        descent = whole(e.descentM)
        shown = [distance, climb, descent]
        terrain = e.terrain
        priority = e.priority
        activityId = e.activityId
        (hours, minutes, seconds) = ("", "", "")
        let said = RaceGoal.of(e)
        rest = said.rest
        switch said.goal {
        case nil: goal = .none
        case .finish: goal = .finish
        case .time(let s):
            goal = .time
            (hours, minutes, seconds) = ("\(s / 3600)", String(format: "%02d", s / 60 % 60), String(format: "%02d", s % 60))
        }
    }

    /// The next race: the main one, unless there is a main one to come already.
    public static func next(id: String, today: String, races: [RaceEntry], unit: DistanceUnit = .current) -> RaceDraft {
        let hasMain = races.contains { $0.event.priority == "A" && RaceFacts.isAhead($0, today) }
        let day = Dates.dayNumber(today).map { Dates.day(fromNumber: $0 + 84) } ?? today
        return RaceDraft(RaceEvent(id: id, name: "", eventOn: day, priority: hasMain ? "B" : "A"), isNew: true, unit: unit)
    }

    public static func change(_ event: RaceEvent, unit: DistanceUnit = .current) -> RaceDraft { RaceDraft(event, isNew: false, unit: unit) }

    /// A race from the run that was one. A race already entered for that day,
    /// with no run yet, gets this run; what was typed for it stays.
    public static func from(_ run: Activity, id: String, races: [RaceEntry], timeZone: TimeZone, unit: DistanceUnit = .current) -> RaceDraft {
        let day = RunIntensityModel.day(run.startedAt, timeZone) ?? String(run.startedAt.prefix(10))
        let terrain = switch run.sport { case "trail_run": "trail"; case "track": "track"; case "treadmill_run": "treadmill"; default: "road" }
        let km = run.distanceM.flatMap { $0 > 0 ? ($0.rounded() / 1000) : nil }
        if var e = races.first(where: { $0.event.eventOn == day && $0.event.activityId == nil })?.event {
            let before = e
            e.activityId = run.id
            e.distanceKm = e.distanceKm ?? km
            e.ascentM = e.ascentM ?? run.ascentM
            e.descentM = e.descentM ?? run.descentM
            e.terrain = e.terrain ?? terrain
            var draft = RaceDraft(e, isNew: false, unit: unit)
            draft.was = before
            draft.isFromRun = true
            return draft
        }
        var draft = RaceDraft(RaceEvent(id: id, name: clean(run.name ?? ""), eventOn: day, priority: "B", distanceKm: km, ascentM: run.ascentM,
                                   descentM: run.descentM, terrain: terrain, activityId: run.id), isNew: true, unit: unit)
        draft.isFromRun = true
        return draft
    }

    /// One line of at most 120 characters, as the table takes it.
    static func clean(_ name: String) -> String {
        let line = name.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : String($0) }.joined()
        var out = line.trimmingCharacters(in: .whitespaces)
        while out.unicodeScalars.count > 120 { out.removeLast() }
        return out.trimmingCharacters(in: .whitespaces)
    }

    static func number(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        return Double(t)
    }

    /// A height is whole, so a comma or a point in it only groups its digits.
    static func height(_ text: String) -> Double? {
        let t = text.filter { !$0.isWhitespace && $0 != "," && $0 != "." }
        guard !t.isEmpty, t.count < 7, t.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Double(t)
    }

    public var title: String { isFromRun ? RaceOffer.action : isNew ? "Add a race" : "Edit race" }

    /// The race to save, or what stands in the way.
    public func event() -> Result<RaceEvent, RaceWriteError> {
        func no(_ why: String) -> Result<RaceEvent, RaceWriteError> { .failure(RaceWriteError(why)) }
        var e = given
        e.name = Self.clean(name)
        guard !e.name.isEmpty else { return no("Give the race a name.") }
        e.eventOn = day
        e.priority = priority
        e.terrain = terrain
        if distance != shown[0] {
            guard !distance.trimmingCharacters(in: .whitespaces).isEmpty else { e.distanceKm = nil; return rest(e) }
            guard let n = Self.number(distance), n > 0, n * unit.metres <= 1_000_000 else { return no("Check the distance.") }
            e.distanceKm = (n * unit.metres).rounded() / 1000
        }
        return rest(e)
    }

    private func rest(_ given: RaceEvent) -> Result<RaceEvent, RaceWriteError> {
        var e = given
        func metres(_ text: String, _ was: String, _ value: Double?, _ name: String) throws(RaceWriteError) -> Double? {
            if text == was { return value.map { $0.rounded() } }
            if text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            guard let n = Self.height(text), n * unit.heightMetres <= 30_000 else { throw RaceWriteError("Check the \(name).") }
            return (n * unit.heightMetres).rounded()
        }
        do {
            e.ascentM = try metres(climb, shown[1], e.ascentM, "climb")
            e.descentM = try metres(descent, shown[2], e.descentM, "descent")
        } catch { return .failure(error) }
        var line: String?
        e.goalTimeS = nil
        switch goal {
        case .none: break
        case .finish: line = RaceGoal.mark + RaceGoal.finishWords
        case .time:
            func part(_ t: String, below top: Int) -> Int? { t.isEmpty ? 0 : Int(t).flatMap { (0..<top).contains($0) ? $0 : nil } }
            guard let h = part(hours, below: 200), let m = part(minutes, below: 60), let s = part(seconds, below: 60), h + m > 0 else {
                return .failure(RaceWriteError("Check the goal time."))
            }
            e.goalTimeS = Double(h * 3600 + m * 60 + s)
        }
        let notes = [line, rest].compactMap { $0 }.joined(separator: "\n")
        guard notes.unicodeScalars.count <= 500 else { return .failure(RaceWriteError("The notes of this race are too long to add a goal.")) }
        e.notes = notes.isEmpty ? nil : notes
        return .success(e)
    }
}

/// The offer on a run's own page.
public enum RaceOffer: Equatable, Sendable {
    /// It is one already.
    case race(id: String, name: String)
    /// `why` where it stands out, in words; nil for any other run.
    case ask(why: String?)

    public static let action = "This was a race"

    /// nil for anything that is not a run.
    public static func build(_ b: RaceBuild?, races: [RaceEntry]) -> RaceOffer? {
        guard let b, let run = b.run, Sport.isRun(run.sport) else { return nil }
        if let race = races.first(where: { $0.event.activityId == run.id || $0.run?.id == run.id }) { return .race(id: race.id, name: race.event.name) }
        return .ask(why: why(run, b.before))
    }

    /// Only to offer the button in plain sight: nothing is decided or saved by
    /// it. Longer by a third than anything in the weeks before, a marathon or
    /// more and the longest, or a higher average heart rate than on any of them.
    static func why(_ run: Activity, _ before: [Activity]) -> String? {
        // Too few to say what is usual.
        guard before.count >= 6 else { return run.distanceM ?? 0 >= 42_000 ? "A marathon or longer." : nil }
        let weeks = "in the \(RaceBuild.weeks) weeks before it"
        if let far = run.distanceM, let most = before.compactMap(\.distanceM).max(), far >= most * 1.33 || (far >= 42_000 && far > most) {
            return "Much longer than any run \(weeks)."
        }
        let hearts = before.filter { $0.elapsedS ?? 0 >= 1_200 }.compactMap(\.avgHr)
        if let heart = run.avgHr, run.elapsedS ?? 0 >= 900, hearts.count >= 6, let most = hearts.max(), heart > most {
            return "A higher average heart rate than on any run \(weeks)."
        }
        return nil
    }
}

/// A run that may have been a race, in the list a record without races starts from.
public struct RaceGuess: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String

    public static let title = "Was one of these a race?"

    /// Only while no race that was run is known.
    public static func build(_ longest: [Activity], races: [RaceEntry], today: String, timeZone: TimeZone) -> [RaceGuess] {
        guard !races.contains(where: { !RaceFacts.isAhead($0, today) }) else { return [] }
        return longest.map { a in
            let day = RunIntensityModel.day(a.startedAt, timeZone).map { Dates.day($0, today: today) }
            return RaceGuess(id: a.id, title: a.name ?? Sport.label(a.sport), detail: [a.distanceM.map { EnduranceText.distance($0) }, day].compactMap { $0 }.joined(separator: " · "))
        }
    }
}
