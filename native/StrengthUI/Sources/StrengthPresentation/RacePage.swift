// One race on one page. Before it: how far off it is, what it asks beside what
// the last weeks show, the plan, the key runs and the phases until then. After
// it: the result, the splits, how it went against the plan and the debrief.
//
// "Asks" and "you have" are two facts next to each other. Nothing here scores
// them, and nothing predicts a time: an estimate must be the server's own, with
// its basis and range (docs/decisions.md), and it has none.

import Foundation
import StrengthCore
import StrengthReads

public typealias RacePageReads = RaceReads & AnalysisReads

/// Everything the page is made from. A part that could not be read is nil.
public struct RaceFacts: Sendable {
    public var today: String
    public var races: [RaceEntry]
    /// nil: the race was taken away, or there is no next one.
    public var race: RaceEntry?
    public var record: RaceRecord?
    public var build: RaceBuild?
    public var season: SeasonSnapshot?
    public var runs: [PlannedRun]?
    /// Saved copies only, while the server is asked: what is missing is on its way.
    public var isFirstLook = false

    public init(today: String, races: [RaceEntry], race: RaceEntry?) {
        self.today = today
        self.races = races
        self.race = race
    }

    /// Still to come. On the day itself, until there is something to show of it.
    static func isAhead(_ e: RaceEntry, _ today: String) -> Bool {
        e.event.eventOn > today || (e.event.eventOn == today && e.debrief == nil && e.run == nil)
    }

    /// `id` nil: the next A race, which is the one a season's line names.
    static func find(_ id: String?, in races: [RaceEntry], today: String) -> RaceEntry? {
        if let id { return races.first { $0.id == id } }
        return races.filter { $0.event.priority == "A" && $0.event.eventOn >= today }.min { ($0.event.eventOn, $0.id) < ($1.event.eventOn, $1.id) }
    }

    /// The race first, for its day; then its parts at once, each allowed to
    /// fail alone. The age is the oldest saved part's.
    public static func read(_ reads: any RacePageReads, id: String?, today: String) async -> Cached<RaceFacts>? {
        guard let races = await reads.races() else { return nil }
        var facts = RaceFacts(today: today, races: races.value, race: find(id, in: races.value, today: today))
        facts.isFirstLook = SavedCopy.isOn
        var ages: [(at: Date, stale: StaleReason?)] = [(races.fetchedAt, races.stale)]
        func keep<T>(_ answer: Cached<T>?) -> T? {
            guard let answer else { return nil }
            ages.append((answer.fetchedAt, answer.stale))
            return answer.value
        }
        let race = facts.race
        let asksAhead = race.map { isAhead($0, today) } ?? false, day = race?.event.eventOn ?? today
        // All in one scope: Swift 6.0 aborts when an `async let` ends inside another's.
        async let record = part(race != nil) { await reads.raceRecord(id: race?.id ?? "") }
        async let build = part(asksAhead) { await reads.raceRunsBefore(today) }
        async let season = part(asksAhead) { await reads.season() }
        async let runs = part(asksAhead) { await reads.raceRuns(from: today, to: day) }
        facts.record = keep(await record)
        facts.build = keep(await build)
        facts.season = keep(await season)
        facts.runs = keep(await runs)
        let old = ages.filter { $0.stale != nil }
        guard let age = (old.isEmpty ? ages : old).min(by: { $0.at < $1.at }) else { return nil }
        return Cached(value: facts, fetchedAt: age.at, stale: age.stale)
    }

    private static func part<T: Sendable>(_ isAsked: Bool, _ read: @Sendable () async -> Cached<T>?) async -> Cached<T>? {
        isAsked ? await read() : nil
    }
}

public struct RacePage: Equatable, Sendable {
    /// Two facts next to each other, never a verdict.
    public struct Ask: Identifiable, Equatable, Sendable {
        public var id: String { title }
        public var title: String
        public var asks: String
        public var have: String
        public var detail: String?
        public var spoken: String { "\(title). The race asks: \(asks). You have: \(have)." + (detail.map { " \($0)" } ?? "") }
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public var id: Int
        public var title: String
        public var effort: String
        public var note: String?
        /// What the laps inside it say. nil before the race.
        public var went: String?
    }

    public struct Session: Identifiable, Equatable, Sendable {
        public var id: String
        public var day: String
        public var title: String
        public var detail: String?
    }

    public struct Split: Identifiable, Equatable, Sendable {
        public var id: Int
        public var title: String
        public var time: String
        public var note: String?
    }

    public struct Lap: Identifiable, Equatable, Sendable {
        public var id: Int
        /// How far into the race it ended.
        public var end: String
        public var time: String
        public var pace: String
        public var heart: String
        /// The race's clock at its end.
        public var clock: String
        public var spoken: String
    }

    /// What the page is of, to change it.
    public var event: RaceEvent
    public var id: String
    public var title: String
    public var day: String
    public var isAhead: Bool
    /// "110 days", "26:48".
    public var figure: String
    public var figureNote: String
    /// "Main race · Road".
    public var kind: String
    public var facts: [Fact]
    public var notes: String?
    public var asks: [Ask]
    public var sections: [Section]
    public var planNotes: String?
    public var planNote: String?
    public var sessions: [Session]
    public var season: [Fact]
    public var splits: [Split]
    public var laps: [Lap]
    public var debrief: [Fact]
    /// Why there is no debrief, splits or run to show.
    public var nothing: [String]
    public var runId: String?
    /// What was taken in it is asked and shown as on any run's page.
    public var fuel: FuelSubject?
    public var others: [RaceRow]
    /// Which parts could not be read.
    public var unread: String?

    public static let asksTitle = "What it asks, and what you have"
    public static let asksNote = "Your side is from the last \(RaceBuild.weeks) weeks of runs."
    public static let planTitle = "Race plan"
    public static let sessionsTitle = "Key runs until then"
    public static let seasonTitle = "Your season until then"
    public static let othersTitle = "The same race or distance"
    static let unknown = "–"

    /// nil when there is no such race.
    public static func build(_ f: RaceFacts, timeZone: TimeZone) -> RacePage? {
        guard let race = f.race else { return nil }
        let e = race.event, isAhead = RaceFacts.isAhead(race, f.today)
        let others = comparable(race, f.races, f.today)
        let result = RaceResult(race)
        var page = RacePage(
            event: e, id: race.id, title: e.name, day: Dates.longDay(e.eventOn), isAhead: isAhead,
            figure: isAhead ? RaceRow.wait(e.eventOn, f.today) : result.time ?? result.outcome ?? "No time",
            figureNote: isAhead ? (RaceRow.wait(e.eventOn, f.today).hasSuffix("days") ? "to go" : "") : result.time == nil ? "" : result.source,
            kind: kind(e), facts: facts(race, result, isAhead: isAhead), notes: RaceGoal.split(e.notes).rest,
            asks: [], sections: [], sessions: [], season: [], splits: [], laps: [], debrief: [], nothing: [],
            others: others.map { RaceRow($0, today: f.today) }
        )
        let laps = f.record?.laps ?? []
        if let plan = f.record?.plan {
            page.sections = plan.pacing.sorted { $0.fromKm < $1.fromKm }.enumerated().map { section($1, $0, isAhead ? nil : laps) }
            page.planNotes = plan.notes
            if page.sections.contains(where: { $0.went != nil }) { page.planNote = "Under each stretch: the laps your watch cut inside it." }
        }
        if isAhead {
            if let b = f.build { page.asks = asks(race, others, b, timeZone) }
            page.sessions = sessions(f.runs ?? [], e, f.today)
            page.season = f.season.map { season($0, e, f.today) } ?? []
        } else {
            page.splits = (race.debrief?.splits ?? []).enumerated().map { split($1, $0) }
            page.laps = laps.map(lap)
            page.debrief = debrief(race.debrief)
            page.runId = race.run?.id
            page.fuel = race.run.flatMap(FuelSubject.init)
            if race.debrief == nil { page.nothing.append("No debrief is written for this race.") }
            if race.run == nil, race.debrief?.outcome != "dns" { page.nothing.append("No run is linked to this race. Open the run in your record and choose “\(RaceOffer.action)”.") }
        }
        if !f.isFirstLook {
            let parts: [(String, Bool)] = [
                ("the race plan and laps", f.record == nil), ("your runs", isAhead && f.build == nil),
                ("your season", isAhead && f.season == nil),
                ("your coach’s runs", isAhead && f.runs == nil),
            ]
            let missing = parts.filter(\.1).map(\.0)
            if !missing.isEmpty { page.unread = "Couldn’t load \(TrendsText.list(missing, shown: missing.count)). Refresh to try again." }
        }
        return page
    }

    // MARK: The race itself

    static func kind(_ e: RaceEvent) -> String {
        let rank = e.priority == "A" ? "Main race" : e.priority == "B" ? "Matters, but not the main race" : "For training or fun"
        return [rank, e.terrain.map(\.capitalizedFirst)].compactMap { $0 }.joined(separator: " · ")
    }

    static func facts(_ r: RaceEntry, _ result: RaceResult, isAhead: Bool) -> [Fact] {
        let e = r.event, d = r.debrief
        var out: [Fact] = []
        func add(_ label: String, _ value: String?, _ detail: String? = nil) {
            if let value { out.append(Fact(label: label, value: value, detail: detail)) }
        }
        add("Distance", e.distanceKm.map { DistanceUnit.current.trimmedDistance($0 * 1000, 1) })
        add("Climb", e.ascentM.map { EnduranceText.height($0) })
        add("Descent", e.descentM.map { EnduranceText.height($0) })
        add("Goal", RaceGoal.split(e.notes).goal?.words)
        guard !isAhead else { return out }
        if result.time != nil { add("Pace", result.pace) }
        add("Place", d?.placeOverall.map { "\($0)" })
        add("Place in category", d?.placeCategory.map { "\($0)" }, d?.category)
        add("Stopped at", d?.stoppedAtKm.map { DistanceUnit.current.trimmedDistance($0 * 1000, 1) })
        // The official time leads the page; the watch's own stands here beside it.
        if d?.finishS != nil { add("Your watch", r.run?.elapsedS.map { EnduranceText.duration($0) }) }
        add("Average heart rate", r.run?.avgHr.map { "\(EnduranceText.whole($0)) bpm" })
        return out
    }

    /// The same race by name, or another over the same distance on the same
    /// kind of ground, that has been run. Newest first.
    static func comparable(_ race: RaceEntry, _ all: [RaceEntry], _ today: String) -> [RaceEntry] {
        let e = race.event
        return all.filter { o in
            guard o.id != race.id, !RaceFacts.isAhead(o, today), o.debrief?.outcome != "dns" else { return false }
            let isNear: Bool? = if let a = e.distanceKm, let b = o.event.distanceKm { abs(a - b) <= a * 0.1 } else { nil }
            if name(o.event.name) == name(e.name) { return isNear ?? true }
            let isSameGround = e.terrain == nil || o.event.terrain == nil || e.terrain == o.event.terrain
            return isNear == true && isSameGround
        }
        .sorted { ($0.event.eventOn, $0.id) > ($1.event.eventOn, $1.id) }
    }

    /// Without its year, its capitals and its punctuation.
    static func name(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !($0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) && Int($0) != nil) }
            .joined(separator: " ")
    }

    // MARK: Asks and have

    static func asks(_ race: RaceEntry, _ others: [RaceEntry], _ b: RaceBuild, _ tz: TimeZone) -> [Ask] {
        let e = race.event, since = Dates.dayNumber(b.day).map { Dates.day(fromNumber: $0 - 7 * RaceBuild.weeks + 1) } ?? b.day
        let runs = b.before.compactMap { a in RunIntensityModel.day(a.startedAt, tz).map { (day: $0, run: a) } }.filter { $0.day >= since && $0.day <= b.day }
        func most(_ value: (Activity) -> Double?) -> (day: String, run: Activity, value: Double)? {
            runs.compactMap { r in value(r.run).map { (day: r.day, run: r.run, value: $0) } }.max { ($0.value, $0.day) < ($1.value, $1.day) }
        }
        func on(_ day: String) -> String { Dates.day(day, today: b.day) }
        let none = "No run in the last \(RaceBuild.weeks) weeks"
        let before = others.first { RaceResult($0).seconds != nil }
        var out: [Ask] = []

        if let km = e.distanceKm {
            let far = most(\.distanceM)
            out.append(Ask(title: "Distance", asks: DistanceUnit.current.trimmedDistance(km * 1000, 1),
                           have: far.map { "Longest run \(EnduranceText.distance($0.value)), \(on($0.day))" } ?? none))
        }
        let long = most(\.elapsedS)
        out.append(Ask(title: "Time running",
                       asks: before.map { "\(RaceResult($0).time ?? "") at \($0.event.name), \(on($0.event.eventOn))" } ?? "Not known: no earlier race like it",
                       have: long.map { "Longest run \(EnduranceText.duration($0.value)), \(on($0.day))" } ?? none))
        // Indoors there is no height to miss.
        let outside = runs.filter { !Sport.isIndoor($0.run.sport) }
        func height(_ title: String, _ asked: Double?, _ value: @escaping (Activity) -> Double?) {
            // A flat race that says nothing of its hills has nothing to ask here.
            guard asked ?? 0 > 0 || (asked == nil && ["trail", "mixed"].contains(e.terrain)) else { return }
            let top = most(value), missing = outside.filter { value($0.run) == nil }.count
            out.append(Ask(title: title, asks: asked.map { "\(EnduranceText.height($0)) in one day" } ?? "Not entered for this race",
                           have: top.map { "Most in one run \(EnduranceText.height($0.value)), \(on($0.day))" }
                               ?? (runs.isEmpty ? none : "No run with a recorded height"),
                           detail: missing > 0 && top != nil ? "\(TrendsText.count(missing, "run")) without a recorded height \(missing == 1 ? "is" : "are") left out." : nil))
        }
        height("Climb", e.ascentM, \.ascentM)
        height("Descent", e.descentM, \.descentM)
        return out
    }

    // MARK: Plan

    static func section(_ s: RacePlan.Section, _ index: Int, _ laps: [RaceLap]?) -> Section {
        let unit = DistanceUnit.current
        func band(_ low: Double?, _ high: Double?) -> String? {
            guard let low, let high else { return nil }
            return low == high ? TrendsText.short(low) : "\(TrendsText.short(low)) to \(TrendsText.short(high))"
        }
        let effort = [band(s.hrLow, s.hrHigh).map { "Heart rate \($0)" }, band(s.rpeLow, s.rpeHigh).map { "RPE \($0)" }].compactMap { $0 }.joined(separator: " · ")
        return Section(id: index, title: "\(PlanImportText.number(unit.far(s.fromKm * 1000), 1)) to \(unit.trimmedDistance(s.toKm * 1000, 1))",
                       effort: effort, note: s.note, went: s.hrLow == nil ? nil : laps.flatMap { went(s, $0) })
    }

    /// The laps' own average heart rates, lowest to highest. A lap belongs to
    /// the stretch its middle is in; none is averaged with another.
    static func went(_ s: RacePlan.Section, _ laps: [RaceLap]) -> String? {
        let known = laps.compactMap { l -> (middle: Double, heart: Double)? in
            guard let end = l.endM, let long = l.distanceM, let heart = l.avgHr else { return nil }
            return (end - long / 2, heart)
        }
        guard !known.isEmpty else { return nil }
        let mine = known.filter { $0.middle >= s.fromKm * 1000 && $0.middle < s.toKm * 1000 }.map(\.heart)
        guard let low = mine.min(), let high = mine.max() else { return "No lap has its middle in this stretch" }
        let a = EnduranceText.whole(low), b = EnduranceText.whole(high)
        return "\(TrendsText.count(mine.count, "lap")), heart rate \(a == b ? a : "\(a) to \(b)")"
    }

    // MARK: Until then

    static func sessions(_ runs: [PlannedRun], _ e: RaceEvent, _ today: String) -> [Session] {
        runs.filter { r in
            r.content.plannedOn >= today && r.content.plannedOn < e.eventOn && r.content.sourceLabels.contains { ["key", "long", "race"].contains($0) }
        }
        .sorted { ($0.content.plannedOn, $0.position) < ($1.content.plannedOn, $1.position) }.prefix(4).map { r in
            let detail = [PlanWeekText.amount(r.content), r.content.target].compactMap { $0 }.joined(separator: " · ")
            return Session(id: r.id, day: Dates.day(r.content.plannedOn, today: today), title: r.content.title, detail: detail.isEmpty ? nil : detail)
        }
    }

    /// The confirmed phase on each side, and those that start before the race.
    static func season(_ s: SeasonSnapshot, _ e: RaceEvent, _ today: String) -> [Fact] {
        guard s.plan?.confirmedAt != nil else { return [] }
        return s.state.sorted { $0.track > $1.track }.map { now in
            let next = s.phases.filter { p in
                (p.modality == now.track || p.modality == "both") && p.id != now.phaseId && p.startsOn > today && p.startsOn <= e.eventOn
            }.sorted { ($0.startsOn, $0.position) < ($1.startsOn, $1.position) }
            let then = next.map { "\($0.name) from \(Dates.day($0.startsOn, today: today))" }
            return Fact(label: SeasonDetail.side(now.track), value: now.phaseName + (now.currentEndsOn.map { ", to \(Dates.day($0, today: today))" } ?? ""),
                        detail: then.isEmpty ? nil : "Then \(TrendsText.list(then, shown: then.count))")
        }
    }

    // MARK: After

    static func split(_ s: RaceDebrief.Split, _ index: Int) -> Split {
        Split(id: index, title: [s.label, s.atKm.map { DistanceUnit.current.trimmedDistance($0 * 1000, 1) }].compactMap { $0 }.joined(separator: " · "),
              time: EnduranceText.duration(s.elapsedS), note: s.note)
    }

    static func lap(_ l: RaceLap) -> Lap {
        let pace = l.distanceM.flatMap { m in l.elapsedS.flatMap { $0 > 0 ? EnduranceText.unit.paceNumber(m / $0) : nil } }
        let end = l.endM.map { EnduranceText.unit.distanceNumber($0) }, time = l.elapsedS.map { EnduranceText.duration($0) }
        let clock = l.endS.map { EnduranceText.duration($0) }, heart = l.avgHr.map { EnduranceText.whole($0) }
        let said = [l.endM.map { "to \(EnduranceText.distance($0))" }, time.map { "lap \($0)" }, pace.map { "\($0) \(EnduranceText.unit.paceSymbol)" },
                    heart.map { "heart rate \($0)" }, clock.map { "race clock \($0)" }]
        return Lap(id: l.lapIndex, end: end ?? unknown, time: time ?? unknown, pace: pace ?? unknown, heart: heart ?? unknown, clock: clock ?? unknown,
                   spoken: said.compactMap { $0 }.joined(separator: ", ").capitalizedFirst)
    }

    static func debrief(_ d: RaceDebrief?) -> [Fact] {
        guard let d else { return [] }
        let weather = [d.temperatureC.map { "\(TrendsText.short($0)) °C" }, d.conditions].compactMap { $0 }.joined(separator: ". ")
        return [("Conditions", weather.isEmpty ? nil : weather), ("Problems", d.problems), ("Lessons", d.lessons)]
            .compactMap { label, value in value.map { Fact(label: label, value: $0) } }
    }
}

/// How a race ended: the athlete's own time first, else the watch's.
struct RaceResult {
    /// nil when it was not finished, or nothing says how long it took.
    var seconds: Double?
    var source: String
    /// "Did not finish", "Did not start".
    var outcome: String?
    /// Over the race's own distance, else the run's.
    var pace: String?
    var time: String? { seconds.map { EnduranceText.duration($0) } }

    init(_ r: RaceEntry) {
        outcome = switch r.debrief?.outcome {
        case "dnf": "Did not finish"
        case "dns": "Did not start"
        default: nil
        }
        let own = r.debrief?.finishS.map(Double.init)
        seconds = outcome == nil ? own ?? r.run?.elapsedS : nil
        source = own != nil ? "finish time" : "from your watch, start to stop"
        let metres = r.event.distanceKm.map { $0 * 1000 } ?? r.run?.distanceM
        pace = seconds.flatMap { s in s > 0 ? metres.flatMap { EnduranceText.pace($0 / s) } : nil }
    }
}

/// A race in a list.
public struct RaceRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var day: String
    /// "110 days", "26:48".
    public var value: String
    public var detail: String?
    public var spoken: String { [title, day, value, detail].compactMap { $0 }.joined(separator: ", ") }

    init(_ r: RaceEntry, today: String) {
        let e = r.event, result = RaceResult(r), isAhead = RaceFacts.isAhead(r, today)
        id = r.id
        title = e.name
        day = Dates.day(e.eventOn, today: today)
        value = isAhead ? Self.wait(e.eventOn, today) : result.time ?? result.outcome ?? "No time"
        let parts = [e.distanceKm.map { DistanceUnit.current.trimmedDistance($0 * 1000, 1) }, e.ascentM.flatMap { $0 > 0 ? "↑ \(EnduranceText.height($0))" : nil },
                     isAhead ? nil : result.pace].compactMap { $0 }
        detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "110 days", "Tomorrow", "Today".
    static func wait(_ day: String, _ today: String) -> String {
        guard let a = Dates.dayNumber(day), let b = Dates.dayNumber(today) else { return "" }
        return a <= b ? "Today" : a == b + 1 ? "Tomorrow" : "\(a - b) days"
    }
}

/// Every race: those to come, soonest first, then those run, newest first.
public struct RaceList: Equatable, Sendable {
    public var ahead: [RaceRow]
    public var past: [RaceRow]
    /// How many of the past ones stand there before all are asked for.
    public static let shown = 3

    /// nil without a race, and then nothing is shown at all.
    public static func build(_ races: [RaceEntry], today: String) -> RaceList? {
        guard !races.isEmpty else { return nil }
        let ahead = races.filter { RaceFacts.isAhead($0, today) }.sorted { ($0.event.eventOn, $0.id) < ($1.event.eventOn, $1.id) }
        let past = races.filter { !RaceFacts.isAhead($0, today) }.sorted { ($0.event.eventOn, $0.id) > ($1.event.eventOn, $1.id) }
        return RaceList(ahead: ahead.map { RaceRow($0, today: today) }, past: past.map { RaceRow($0, today: today) })
    }
}
