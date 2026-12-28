// One day's lifting and running as the Today and Week screens list them
// (ST-133; training-picture 3.1 and 3.2, native-focus 2 and 3). Pure. The
// server decides the load, the bands, the counts and the lead; this file says
// them in words and puts them in the lead's order.

import Foundation
import StrengthReads

public enum Modality: String, Sendable, CaseIterable { case lift, run }

/// Who leads the block. Read from the server, never inferred from training.
public enum Lead: Equatable, Sendable {
    case strength, endurance, balanced
    /// No confirmed season, or one that names no lead: laid out as balanced.
    case unset

    static func of(_ w: TrainingWeek) -> Lead {
        guard w.seasonConfirmed else { return .unset }
        switch w.picture.season?.lead {
        case "strength": return .strength
        case "endurance": return .endurance
        case "balanced": return .balanced
        default: return .unset
        }
    }

    var title: String {
        switch self {
        case .strength: "Strength focus"
        case .endurance: "Endurance focus"
        case .balanced: "Balanced"
        case .unset: "No focus set"
        }
    }

    /// Lift first unless running leads. A balanced day with no planned times
    /// is lift first too (native-focus decision 5).
    var order: [Modality] { self == .endurance ? [.run, .lift] : [.lift, .run] }
    func leads(_ m: Modality) -> Bool { self != (m == .lift ? .endurance : .strength) }
}

/// A session, planned or done.
public struct TrainingItem: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case done, open, planned, notDone, skipped, draft }
    public var id: String
    public var modality: Modality
    /// What a voice calls it in the week strip: "lift", "run", "ski".
    public var noun: String
    public var state: State
    public var stateText: String
    public var title: String
    /// "Added", or the planned day it came from when that was another date.
    public var tag: String?
    /// Time, distance, sets, effort and source, joined with dots.
    public var facts: String?
    /// "load 364", "load about 210, estimated", or "load unknown".
    public var load: String?
    /// What was recorded, to open; nil for a day that is only planned.
    public var page: DeskPage?
    /// The lifts of a planned day, each once, in its order.
    public var lifts: [ExerciseName]

    init(id: String, modality: Modality, noun: String? = nil, state: State, stateText: String, title: String,
         tag: String? = nil, facts: String? = nil, load: String? = nil, page: DeskPage? = nil, lifts: [ExerciseName] = []) {
        self.id = id
        self.modality = modality
        self.noun = noun ?? modality.rawValue
        self.state = state
        self.stateText = stateText
        self.title = title
        self.tag = tag
        self.facts = facts
        self.load = load
        self.page = page
        self.lifts = lifts
    }

    /// Filled means done, an outline means planned (native-focus 3.3). A draft
    /// and a skipped day draw no mark in the week strip.
    public var filled: Bool { state == .done }
}

struct TrainingDays {
    let week: TrainingWeek
    let zone: TimeZone
    let today: String
    let lead: Lead
    private let loads: [String: SessionLoad]

    init(_ week: TrainingWeek) {
        self.week = week
        zone = TimeZone(identifier: week.picture.tz) ?? TimeZone(identifier: "UTC")!
        today = week.picture.asOf
        lead = Lead.of(week)
        loads = Dictionary(week.loads.map { ($0.sourceId, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Monday to Sunday.
    var dates: [String] {
        guard let monday = Dates.dayNumber(week.weekStart) else { return [] }
        return (0..<7).map { Dates.day(fromNumber: monday + $0) }
    }

    /// A day's sessions, the lead's modality first.
    func items(on day: String) -> [TrainingItem] {
        let all = lifts(on: day) + runs(on: day)
        return lead.order.flatMap { m in all.filter { $0.modality == m } }
    }

    // MARK: Lifts

    func lifts(on day: String) -> [TrainingItem] {
        let planned = week.days.filter { $0.scheduledDate == day }
        var merged: Set<String> = []
        var out = planned.map { d -> TrainingItem in
            let mine = week.sessions.filter { $0.plannedWorkoutId == d.id }
            // The session that finished it; else one still open.
            let session = mine.first { $0.endedAt != nil && date($0) == day } ?? mine.first { $0.endedAt != nil }
                ?? mine.first { date($0) == day } ?? mine.first
            guard let session else { return plannedItem(d, day) }
            let on = date(session)
            if on == day {
                merged.insert(session.id)
                return item(session, title: Self.title(d), tag: nil)
            }
            let when = on.map(Dates.shortDay) ?? "another day"
            let done = session.endedAt != nil
            return TrainingItem(id: d.id, modality: .lift, state: done ? .done : .open,
                                stateText: done ? "Done on \(when)" : "Started \(when), not finished", title: Self.title(d), page: .session(session.id))
        }
        for s in week.sessions where date(s) == day && !merged.contains(s.id) {
            let from = s.plannedWorkoutId.flatMap { id in (week.days + week.otherDays).first { $0.id == id } }
            let tag = s.plannedWorkoutId == nil ? "Added"
                : from?.scheduledDate == day ? "Same plan again"
                : from?.scheduledDate.map { "Planned for \(Dates.shortDay($0))" }
            out.append(item(s, title: from.map(Self.title) ?? "Lift", tag: tag))
        }
        return out
    }

    func plannedItem(_ d: PlannedDay, _ day: String) -> TrainingItem {
        let state: TrainingItem.State, text: String
        if d.skippedAt != nil {
            (state, text) = (.skipped, "Skipped")
        } else if d.exerciseCount == 0 {
            (state, text) = (.draft, "Draft, no exercises yet")
        } else if day < today {
            (state, text) = (.notDone, "Planned, no session")
        } else {
            (state, text) = (.planned, "Planned")
        }
        return TrainingItem(id: d.id, modality: .lift, state: state, stateText: text, title: Self.title(d),
                            facts: exercises(d.id).map { $0.map(\.name).joined(separator: ", ") }, lifts: exercises(d.id) ?? [])
    }

    func item(_ s: HistorySession, title: String, tag: String?) -> TrainingItem {
        guard s.endedAt != nil else {
            return TrainingItem(id: s.id, modality: .lift, state: .open, stateText: "Started, not finished", title: title, tag: tag, page: .session(s.id))
        }
        let load = loads[s.id]
        let sets = week.setCounts.first { $0.sessionId == s.id }?.totalSets
        let minutes = load?.durationMin.map { m in
            load?.durationOver4h == true ? "\(EnduranceText.whole(m)) min (over 4 h, so it may have been left open)" : "\(EnduranceText.whole(m)) min"
        }
        let facts = [minutes, sets.map { $0 == 1 ? "1 set" : "\($0) sets" } ?? "no sets logged",
                     s.sessionRpe.map { "RPE \(Self.trimmed($0))" } ?? "unrated"]
        return TrainingItem(id: s.id, modality: .lift, state: .done, stateText: "Done", title: title, tag: tag,
                            facts: facts.compactMap { $0 }.joined(separator: " · "), load: Self.load(load), page: .session(s.id))
    }

    /// Each exercise once, in plan order; nil when none were read.
    func exercises(_ day: String) -> [ExerciseName]? {
        let names = Dictionary(week.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var seen: Set<String> = []
        let rows = week.lifts.filter { $0.plannedWorkoutId == day }.sorted { $0.position < $1.position }
            .filter { seen.insert($0.exerciseId).inserted }
        return rows.isEmpty ? nil : rows.map { ExerciseName(id: $0.exerciseId, name: names[$0.exerciseId] ?? "an exercise") }
    }

    // MARK: Runs

    /// A lift the watch recorded beside the logged one.
    static let watchCopy = "Watch copy, not counted"

    /// Everything a watch or file recorded that day. Walks, hikes
    /// and ski days sit on the running side by name and are never counted as runs.
    func runs(on day: String) -> [TrainingItem] {
        week.activities.compactMap { a in
            guard let started = Dates.instant(a.startedAt), Dates.localDate(started, zone) == day else { return nil }
            let row = ActivityListModel.row(a, day, [])
            let watchLift = a.sport == "strength"
            let hr = a.avgHr.map { "\(EnduranceText.whole($0)) bpm avg" } ?? "no heart rate"
            return TrainingItem(
                id: a.id, modality: .run, noun: watchLift ? nil : Sport.noun(a.sport), state: .done, stateText: "Done \(EnduranceText.clock(started, zone))", title: row.title,
                tag: watchLift ? Self.watchCopy : nil,
                facts: [row.facts.isEmpty ? nil : row.facts, hr, row.rating, row.source == "entered by you" ? row.source : "from \(row.source)"].compactMap { $0 }.joined(separator: " · "),
                load: watchLift ? nil : Self.load(loads[a.id]), page: .activity(a.id)
            )
        }
    }

    // MARK: Words

    func date(_ s: HistorySession) -> String? { Dates.instant(s.startedAt).map { Dates.localDate($0, zone) } }

    static func title(_ d: PlannedDay) -> String {
        DayTitle.of(d.label, index: d.dayIndex)
    }

    /// Rated load, or an estimate named as one, or neither.
    static func load(_ l: SessionLoad?) -> String {
        if let au = l?.loadAu { return "load \(EnduranceText.whole(au))" }
        if let est = l?.loadAuEst { return "load about \(EnduranceText.whole(est)), estimated" }
        return "load unknown"
    }

    static func trimmed(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// "Lifts this week 1 · your minimum 3". Two counts, never a ratio.
    func counts(_ m: Modality) -> String {
        guard let c = week.counts else { return "Nothing recorded yet" }
        let (name, n, least) = m == .lift ? ("Lifts", c.lifts, c.minLifts) : ("Runs", c.runs, c.minRuns)
        return ["\(name) this week \(n)", least.map { "your minimum \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Focus" and the phases under it.
    var focus: FocusLine {
        let p = week.picture
        guard let season = p.season else {
            return FocusLine(title: lead.title, detail: "No season yet. Shown as balanced.")
        }
        guard week.seasonConfirmed else {
            return FocusLine(title: lead.title, detail: "Your season is a draft you have not confirmed. Shown as balanced.")
        }
        var parts = season.phases.map { ph in
            let side = switch ph.track { case "strength": "Strength"; case "running": "Running"; default: "Both" }
            return "\(side): \(ph.phase), week \(ph.week)\(ph.ofWeeks.map { " of \($0)" } ?? "")"
        }
        if parts.isEmpty { parts.append("No phase confirmed") }
        if let g = season.goal { parts.append(g.daysToGo == 0 ? "\(g.name) is today" : "\(g.name) in \(g.daysToGo) \(g.daysToGo == 1 ? "day" : "days")") }
        if lead == .unset { parts.append("This season names no lead, so it is shown as balanced") }
        return FocusLine(title: lead.title, detail: parts.joined(separator: " · "), race: season.goal?.name)
    }

    /// The server's picture leaves planned runs out, and these two screens do
    /// not read a coach's plan yet (`RunningPlanReads`), so they say so.
    var plannedRuns: String {
        week.picture.unknown.contains("planned_runs")
            ? "Planned runs are not shown on this screen yet."
            : "This version of the app cannot show planned runs."
    }
}

public struct FocusLine: Equatable, Sendable {
    public var title: String
    public var detail: String
    /// The next main race where it is named, which has a page of its own.
    public var race: String?
}

/// A label, its value and what qualifies it.
public struct GlanceLine: Identifiable, Equatable, Sendable {
    public var id: String { label }
    public var label: String
    public var value: String
    public var detail: String?
    /// The verdict points here.
    public var flagged = false
}

enum LoadText {
    /// Rated and estimated load are printed apart, never as one figure, and
    /// what neither covers is said.
    static func line(_ l: LoadLine) -> GlanceLine {
        guard l.sessions > 0 || l.withheldSessions > 0 else {
            return GlanceLine(label: "Load", value: "No sessions this week", detail: usual(l))
        }
        var value: [String] = []
        if let au = l.loadAu { value.append(EnduranceText.whole(au)) }
        if let est = l.loadAuEst { value.append("about \(EnduranceText.whole(est)) estimated") }
        let figures = value.isEmpty ? "Load unknown" : value.joined(separator: ", plus ")
        let left = l.sessions - l.ratedSessions - l.estimatedSessions
        let missing = [
            left > 0 ? "\(left) unrated and left out" : nil,
            l.withheldSessions > 0 ? "\(l.withheldSessions) more left out because of where \(l.withheldSessions == 1 ? "it" : "they") came from" : nil,
            usual(l),
        ]
        return GlanceLine(label: "Load", value: "\(figures) · \(l.ratedSessions) of \(l.sessions) sessions rated",
                          detail: missing.compactMap { $0 }.joined(separator: " · "))
    }

    static func usual(_ l: LoadLine) -> String {
        guard let u = l.usual else { return l.usualMissing ?? "vs usual: not enough data" }
        return "your usual week \(EnduranceText.whole(u.minAu)) to \(EnduranceText.whole(u.maxAu)), from \(TrendsText.count(u.weeks, "week"))"
    }
}
