// The iPhone's Record: everything done in one list, newest first, by week.
//
// The two sides are read apart, and each goes back as far as it has been read.
// The list stops where the shorter one does: a week that shows workouts alone
// because its runs are not read yet would be taken for a week without a run.
// Sums are of the rows in the list, and only of weeks that are wholly read.
// Counts and amounts, never a ratio or a score.

import Foundation
import StrengthCore
import StrengthReads

public struct RecordList: Equatable, Sendable {
    /// How far one side has been read.
    public enum Reach: Equatable, Sendable {
        /// Not answered yet.
        case reading
        /// No answer, and nothing saved.
        case failed
        /// Back to this moment; nil: all there is.
        case back(Date?)

        var isMissing: Bool { self == .reading || self == .failed }
        var until: Date? { if case .back(let at) = self { at } else { nil } }
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        enum What: Equatable, Sendable {
            case session(PastSession)
            case activity(Activity)
        }

        var what: What
        var at: Date
        /// Days since 1970, on the account's calendar.
        var day: Int
        /// What a search looks in.
        var key: String
        /// "session:…" or "activity:…": the two never share one.
        public var id: String
        /// The session's or the activity's own id.
        public var source: String

        public var isSession: Bool { if case .session = what { true } else { false } }
        var isUnsent: Bool { if case .session(let s) = what { s.isUnsent } else { false } }
        var sport: String? { if case .activity(let a) = what { a.sport } else { nil } }
    }

    public struct Week: Equatable, Sendable, Identifiable {
        /// Its first day, in days since 1970.
        public var id: Int
        public var title: String
        /// "Run 165 min, 24.6 km · 2 workouts, 38 sets"; nil while part of the week is not read.
        public var sums: String?
        public var entries: [Entry]
        public var spoken: String { [title, sums.map(RecordList.spoken) ?? RecordList.partial].joined(separator: ", ") }
    }

    /// What one choice and one search show.
    public struct Shown: Equatable, Sendable {
        public var weeks: [Week] = []
        /// The sides to read further back for more of this list.
        public var wants: Set<RecordChoice.Side> = []
        /// The grounds there are runs on, once there are two kinds.
        public var grounds: [RecordChoice.Ground] = []
        /// The names of the planned days done, the latest first.
        public var workouts: [String] = []
        /// To choose from, newest first.
        public var years: [Int] = []
        public init() {}
    }

    /// Newest first.
    private(set) var entries: [Entry]
    public private(set) var strength: Reach
    public private(set) var endurance: Reach
    public private(set) var today: String
    private var startsOn: Int
    private var now: Int

    /// Beside a week that is not wholly read, in place of its sums.
    public static let partial = "Not all loaded yet"

    /// - Parameter startsOn: 0 is Sunday.
    public static func build(sessions: [PastSession], strength: Reach, activities: [Activity], endurance: Reach,
                             today: String, timeZone: TimeZone, startsOn: Int = 1) -> RecordList {
        var seen = Set<String>(), all: [Entry] = []
        all.reserveCapacity(sessions.count + activities.count)
        func add(_ what: Entry.What, _ at: Date, _ kind: String, _ source: String, _ words: [String]) {
            let id = "\(kind):\(source)"
            // A page read again may hold a row of the page before it.
            guard seen.insert(id).inserted else { return }
            all.append(Entry(what: what, at: at, day: Dates.localDay(at, timeZone), key: FindSessions.key(words), id: id, source: source))
        }
        for s in sessions { add(.session(s), s.started, "session", s.id, [GivenNames.current.sessions[s.id] ?? "", s.label ?? ""] + s.lifts + ["workout"]) }
        // The watch's own copy of a lifting session is that session again.
        for a in activities where a.sport != "strength" {
            guard let at = Dates.instant(a.startedAt) else { continue }
            add(.activity(a), at, "activity", a.id, [ActivityListModel.title(a), Sport.label(a.sport)])
        }
        all.sort { $0.at != $1.at ? $0.at > $1.at : $0.id > $1.id }
        return RecordList(entries: all, strength: strength, endurance: endurance, today: today, startsOn: startsOn, now: Dates.dayNumber(today) ?? 0)
    }

    // MARK: What a choice shows

    public func shown(_ choice: RecordChoice, search: String = "", timeZone: TimeZone) -> Shown {
        let sides = [(RecordChoice.Side.strength, strength), (.endurance, endurance)].filter { choice.side == .all || choice.side == $0.0 }
        let asked = FindSessions.Asked(search)
        let days = choice.span?.days(today: now)
        // Where the list of every side stops.
        let edge = sides.compactMap(\.1.until).max()
        let edgeDay = edge.map { Dates.localDay($0, timeZone) }
        let isMissing = sides.contains { $0.1.isMissing }

        var out = Shown()
        // A part that the choice does not reach back to is not waited for. A search is for whatever there is.
        out.wants = Set(sides.filter { side in
            guard let until = side.1.until, days.map({ Dates.localDay(until, timeZone) >= $0.lowerBound }) ?? true else { return false }
            return asked != nil || until == edge
        }.map(\.0))

        let current = PastWeek.start(now, startsOn)
        for e in entries where holds(e, choice) && days?.contains(e.day) ?? true && asked?.matches(e.key, day: e.day) ?? true {
            // What is only on this phone is never left out.
            if asked == nil, let edge, e.at < edge, !e.isUnsent { continue }
            let week = PastWeek.start(e.day, startsOn)
            if out.weeks.last?.id != week { out.weeks.append(Week(id: week, title: PastWeek.title(week, current, today), entries: [])) }
            var e = e
            if let lift = choice.lift, case .session(var s) = e.what, let sets = s.liftSets[lift.id] {
                s.only = .init(name: lift.name, sets: sets)
                e.what = .session(s)
            }
            out.weeks[out.weeks.count - 1].entries.append(e)
        }
        for i in out.weeks.indices {
            // Read past its first day, or past the first of its days that were asked for.
            let first = max(out.weeks[i].id, days?.lowerBound ?? .min)
            if !isMissing, edgeDay.map({ $0 < first }) ?? true { out.weeks[i].sums = Self.sums(out.weeks[i].entries) }
        }

        let sports = Set(entries.compactMap(\.sport).filter(Sport.isRun))
        if sports.count > 1 { out.grounds = RecordChoice.Ground.allCases.filter { sports.contains($0.rawValue) } }
        var named = Set<String>()
        out.workouts = entries.compactMap { e in
            guard case .session(let s) = e.what, let label = s.label, !label.isEmpty, named.insert(label).inserted else { return nil }
            return label
        }
        let newest = Dates.civil(now).year
        var oldest = entries.last.map { Dates.civil($0.day).year } ?? newest
        // There may be more than was read: a few years to ask for.
        if strength.until != nil || endurance.until != nil { oldest = min(oldest, newest - 5) }
        out.years = Array((min(oldest, newest)...newest).reversed())
        return out
    }

    private func holds(_ e: Entry, _ choice: RecordChoice) -> Bool {
        switch e.what {
        case .session(let s):
            guard choice.side != .endurance else { return false }
            return choice.lift.map { s.liftSets[$0.id] != nil } ?? true && (choice.workout == nil || s.label == choice.workout)
        case .activity(let a):
            guard choice.side != .strength else { return false }
            return choice.kind.map { $0 == .of(a.sport) } ?? true && (choice.ground == nil || a.sport == choice.ground?.rawValue)
        }
    }

    // MARK: A week in numbers

    /// "Run 165 min, 24.6 km · 1 ski day, ↓2,280 m · 2 workouts, 38 sets".
    static func sums(_ entries: [Entry]) -> String {
        var by: [RecordChoice.Kind: [(day: Int, activity: Activity)]] = [:], sessions: [PastSession] = []
        for e in entries {
            switch e.what {
            case .session(let s): sessions.append(s)
            case .activity(let a): by[.of(a.sport), default: []].append((e.day, a))
            }
        }
        /// What is not known is said, and never added in as zero.
        func total<T: AdditiveArithmetic>(_ values: [T?], _ words: (T) -> String) -> String? {
            let known = values.compactMap { $0 }
            guard !known.isEmpty else { return nil }
            return words(known.reduce(.zero, +)) + (known.count == values.count ? "" : " + \(values.count - known.count) unknown")
        }
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        func time(_ all: [(day: Int, activity: Activity)]) -> String? {
            total(all.map(\.activity.moved)) { "\(EnduranceText.whole($0 / 60)) min" }
        }
        func far(_ all: [(day: Int, activity: Activity)]) -> String? { total(all.map(\.activity.distanceM), EnduranceText.distance) }

        var parts: [[String?]] = []
        if let runs = by[.runs] {
            let known = [time(runs), far(runs)].compactMap { $0 }
            parts.append(known.isEmpty ? [count(runs.count, "run", "runs")] : ["Run " + known.joined(separator: ", ")])
        }
        if let foot = by[.foot] {
            let hikes = foot.count { $0.activity.sport == "hike" }
            let name = hikes == foot.count ? count(hikes, "hike", "hikes") : hikes == 0 ? count(foot.count, "walk", "walks") : "\(foot.count) hikes and walks"
            parts.append([name, time(foot), far(foot)])
        }
        if let ski = by[.ski] {
            parts.append([count(Set(ski.map(\.day)).count, "ski day", "ski days"), total(ski.map { SkiDay.down($0.activity) }) { "↓\(EnduranceText.height($0))" }])
        }
        if let other = by[.other] { parts.append(["\(other.count) other", time(other)]) }
        if !sessions.isEmpty {
            parts.append([count(sessions.count, "workout", "workouts"), total(sessions.map { $0.only?.sets ?? $0.sets }) { SessionWords.counts(sets: $0, warmups: 0) }])
        }
        return parts.map { $0.compactMap { $0 }.joined(separator: ", ") }.joined(separator: " · ")
    }

    /// The same words for a voice: an arrow is a word, and a dot is a pause.
    static func spoken(_ words: String) -> String {
        [("↓ ", "down "), ("↑ ", "up "), ("↓", "down "), ("↑", "up "), (" · ", ", "), (" /", " per "), (" + ", " and ")]
            .reduce(words) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

extension Activity {
    /// Seconds on the move, as the server's own weeks count them.
    var moved: Double? { movingS ?? elapsedS }
}

// MARK: - A row in words

/// Asked for by the rows on screen only.
extension RecordList.Entry {
    public var title: String {
        switch what {
        case .session(let s): SessionPage.title(session: s.id, label: s.label, lifts: s.lifts)
        case .activity(let a): ActivityListModel.title(a)
        }
    }

    public var symbol: String {
        switch what {
        case .session: "dumbbell"
        case .activity(let a): Sport.symbol(a.sport)
        }
    }

    /// "Tue 22 Dec", with the year where it is not this one.
    public func date(today: String) -> String { Dates.day(Dates.day(fromNumber: day), today: today) }

    /// What matters for its kind, the first things first: the end may not fit.
    public var facts: String {
        switch what {
        case .session(let s): Self.facts(s)
        case .activity(let a): Self.facts(a)
        }
    }

    public func spoken(today: String) -> String {
        [title, date(today: today), RecordList.spoken(facts)].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "18 sets · Barbell Squat, Bench Press".
    private static func facts(_ s: PastSession) -> String {
        // The title of a workout without a name is its first two lifts.
        let isNamed = s.label?.isEmpty == false || GivenNames.current.sessions[s.id] != nil
        let lifts = isNamed ? s.lifts : Array(s.lifts.dropFirst(2))
        let length = s.ended.map { SessionWords.duration($0.timeIntervalSince(s.started)) }
        return [
            s.isUnsent ? "Not sent yet" : nil, s.ended == nil ? "Open" : nil,
            s.only.map { "\(SessionWords.counts(sets: $0.sets, warmups: 0)) of \($0.name)" }
                ?? s.sets.map { $0 == 0 ? "No sets" : SessionWords.counts(sets: $0, warmups: 0) } ?? "Workout",
            lifts.isEmpty || s.only != nil ? length : lifts.joined(separator: ", "),
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private static func facts(_ a: Activity) -> String {
        let title = ActivityListModel.title(a).lowercased()
        /// Its kind, where its name does not say it.
        func kind(_ said: String...) -> String? { said.contains { title.contains($0) } ? nil : Sport.label(a.sport) }
        let time = a.moved.map(EnduranceText.duration)
        var facts: [String?]
        switch RecordChoice.Kind.of(a.sport) {
        case .ski:
            facts = [kind("ski"), SkiDay.short(a) ?? "descent unknown", a.ski?.runs.map { "\($0) \($0 == 1 ? "run" : "runs")" }, a.elapsedS.map(EnduranceText.duration)]
        case .runs, .foot:
            let pace = Sport.isRun(a.sport) ? a.distanceM.flatMap { m in a.moved.flatMap { $0 > 0 ? EnduranceText.pace(m / $0) : nil } } : nil
            // Indoors there is no climb to know.
            let climb = a.ascentM.map { "↑\(EnduranceText.height($0))" } ?? (Sport.isIndoor(a.sport) || a.sport == "track" ? nil : "climb unknown")
            facts = [Sport.isRun(a.sport) ? kind("run") : kind(a.sport), a.distanceM.map(EnduranceText.distance) ?? "distance unknown", time ?? "time unknown", pace, climb]
        case .other:
            facts = [a.distanceM.flatMap { $0 > 0 ? EnduranceText.distance($0) : nil }, time ?? "time unknown"]
        }
        return facts.compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - The pages of activities

extension RecordList.Reach {
    /// How far back a page of activities goes. nil: not answered, and `failed` says whether it was asked.
    public static func of(_ page: ActivityPage?, failed: Bool) -> Self {
        guard let page else { return failed ? .failed : .reading }
        // Copies saved by an older version do not say; an empty page is all there is.
        guard page.hasOlder ?? !page.activities.isEmpty else { return .back(nil) }
        return .back(page.activities.compactMap { Dates.instant($0.startedAt) }.min())
    }
}

extension Cached where T == ActivityPage {
    /// A longer page in place of the one held. A saved copy that is older than
    /// what is held only adds what is further back: its newest part is missing
    /// what was done since, and has what was taken away.
    public func laid(over held: Cached<ActivityPage>?) -> Cached<ActivityPage> {
        guard let held, stale != nil, held.fetchedAt > fetchedAt else { return self }
        var out = held
        out.stale = stale
        guard held.value.hasOlder == true, let edge = held.value.activities.compactMap({ Dates.instant($0.startedAt) }).min() else { return out }
        let known = Set(held.value.activities.map(\.id))
        out.value.activities += value.activities.filter { a in !known.contains(a.id) && Dates.instant(a.startedAt).map { $0 <= edge } ?? false }
        // Nothing further back in it: what is held stays as far as it goes.
        if out.value.activities.count > held.value.activities.count { out.value.hasOlder = value.hasOlder }
        return out
    }
}
