// What the widgets beside "Next workout" may say while the app is closed. The
// app works each one out in words and writes it as a small file of its own; a
// widget reads its own file and draws. A file never goes stale unsaid: it
// carries the account's calendar and the day it was read, and past what it
// knows its widget asks for the app instead.
//
// `glance.json` (GlanceSnapshot) stays free of health and place. Last night and
// the last route have files of their own, and the route's holds a shape in a
// box, with no coordinates in it.

import Foundation
import StrengthReads

public protocol GlancePart: Codable, Equatable, Sendable {
    static var file: String { get }
    /// Made up, for the widget gallery.
    static var sample: GlanceSheet<Self> { get }
}

public struct GlanceSheet<Part: GlancePart>: Codable, Equatable, Sendable {
    /// A file of any other version is not read.
    static var current: Int { 1 }

    private(set) var version = 1
    public var owner: String
    /// The account's day it was read on.
    public var readOn: String
    /// The account's time zone, by name.
    public var zone: String
    public var part: Part

    public init(owner: String, readOn: String, zone: TimeZone, part: Part) {
        self.owner = owner
        self.readOn = readOn
        self.zone = zone.identifier
        self.part = part
    }

    /// "As of 24 Dec": short enough for the smallest widget.
    var age: String { "As of \(Dates.shortDay(readOn).split(separator: " ").dropFirst().joined(separator: " "))" }

    public var timeZone: TimeZone { TimeZone(identifier: zone) ?? .current }
}

/// The files. The app writes and deletes them; the widgets only read.
public struct GlanceShelf: Sendable {
    let directory: URL
    static let all = [GlanceWeek.file, GlanceRaces.file, GlanceNight.file, GlanceRoute.file]

    public init(directory: URL) { self.directory = directory }

    #if canImport(Darwin)
    /// nil in a process that does not hold the app group.
    public static var shared: GlanceShelf? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: GlanceFile.group).map(GlanceShelf.init(directory:))
    }
    #endif

    private func url(_ file: String) -> URL { directory.appendingPathComponent(file) }

    public func read<Part: GlancePart>(_: Part.Type) -> GlanceSheet<Part>? {
        guard let data = try? Data(contentsOf: url(Part.file)), let s = try? JSONDecoder().decode(GlanceSheet<Part>.self, from: data),
              s.version == GlanceSheet<Part>.current else { return nil }
        return s
    }

    /// False when the file already says this: nothing to draw again.
    public func write<Part: GlancePart>(_ sheet: GlanceSheet<Part>) throws -> Bool {
        if read(Part.self) == sheet { return false }
        try GlanceFile.write(JSONEncoder().encode(sheet), to: url(Part.file))
        return true
    }

    public func delete<Part: GlancePart>(_: Part.Type) throws { try GlanceFile.delete(url(Part.file)) }

    /// Sign-out and a change of account. All are tried, whichever fails.
    public func deleteAll() throws {
        let tried = Self.all.map { name in Result { try GlanceFile.delete(url(name)) } }
        for one in tried { try one.get() }
    }

    /// Another account's files go before this one's are made. True when there were any.
    @discardableResult public func keepOnly(owner: String) throws -> Bool {
        struct Whose: Decodable { var owner: String }
        let owners = Self.all.compactMap { try? Data(contentsOf: url($0)) }.map { try? JSONDecoder().decode(Whose.self, from: $0).owner }
        guard owners.contains(where: { $0 != owner }) else { return false }
        try deleteAll()
        return true
    }
}

/// A widget with nothing to show, in its own words: what is so, and what to do.
public struct GlanceNote: Equatable, Sendable {
    public var eyebrow: String
    public var title: String
    public var detail: String
    public var symbol: String
    public var place: GlancePlace
    public var spoken: String { "\(title). \(detail)" }
}

public enum GlanceShown<Face: Equatable & Sendable>: Equatable, Sendable {
    case face(Face)
    case note(GlanceNote)

    public var place: GlancePlace? {
        if case .note(let n) = self { return n.place }
        return nil
    }
}

extension GlanceTimeline {
    /// Now and the account's next midnights: the only moments its words can change by themselves.
    public static func days(now: Date, zone: TimeZone, count: Int = 4) -> [Date] {
        let calendar = Dates.gregorian(zone)
        var out = [now]
        while out.count < count, let next = calendar.nextDate(after: out[out.count - 1], matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) {
            out.append(next)
        }
        return out
    }
}

// MARK: This week

/// The running card's own week (`RunTotalsModel`), up to the day it was read,
/// beside the same days of last week; and in winter the ski season.
public struct GlanceWeek: GlancePart {
    public static let file = "glance-week.json"

    public struct Figure: Codable, Equatable, Sendable {
        public var pieces: [RunTotals.Piece]
        /// "18 min more", or what the number leaves out.
        public var note: String
        /// The same, with the day it is counted to: "18 min more by Thu". Last week's
        /// outline is the whole week, so beside it the day has to be said.
        public var noteByDay: String
        public var words: String { RunTotals.words(pieces) }
    }

    /// Minutes run on one day of the week, 0 to 1 of the most in either week.
    public struct Day: Codable, Equatable, Sendable, Identifiable {
        public var id: Int
        public var letter: String
        /// nil: still to come.
        public var now: Double?
        public var before: Double
        public var isLast: Bool
    }

    public struct Ski: Codable, Equatable, Sendable {
        /// "Ski season 2026/27".
        public var season: String
        /// "6 ski days".
        public var count: String
        /// "18,240 m down".
        public var height: String
        /// "Last: Sat 26 Dec".
        public var last: String
        public var line: String { "\(count) · \(height)" }
    }

    /// The first day of the week it is about, a Monday unless the settings say another.
    var monday: Int
    /// Time, then distance. Empty when neither week has a run.
    public var figures: [Figure]
    /// "3 runs · 2 workouts".
    public var counts: String
    var workouts: Int?
    public var days: [Day]
    /// While the season is on.
    public var ski: Ski?
    /// Set where it was read on an earlier day: "As of 24 Dec".
    public var age: String?
    public var spoken: String

    public var eyebrow: String { age ?? (isSkiOnly ? "Ski season" : "This week") }
    /// No run in either week, and a season under way.
    public var isSkiOnly: Bool { figures.isEmpty && ski != nil }
    public var place: GlancePlace { isSkiOnly ? .skiSeason : .runs }

    /// How long after its last day a season still counts as under way.
    static let skiDays = 30

    /// `workouts`: finished this week. nil: not known, and then not said.
    /// `startsOn`: the first day of a week, 0 for Sunday, the one the workouts were counted from.
    public static func build(_ history: RunHistory, workouts: Int?, ski records: [SkiDayRecord]?, timeZone: TimeZone, startsOn: Int) -> GlanceWeek? {
        guard let today = Dates.dayNumber(history.today) else { return nil }
        let first = ProgramWeek.start(today, startsOn)
        let runs = Dictionary(grouping: history.runs.compactMap { r in Dates.instant(r.startedAt).map { (day: Dates.localDay($0, timeZone), run: r) } }, by: \.day)
            .mapValues { RunTotals($0.map(\.run)) }
        let page = RunTotalsModel.build(history, timeZone: timeZone, startsOn: startsOn)?.page(.week)
        let hasRuns = (first - 7...today).contains { (runs[$0]?.runs ?? 0) > 0 }
        let count = page?.totals.runs ?? 0
        let isWhole = today == first + 6
        let day = String(Dates.shortDay(history.today).prefix(3))
        let words = [TrendsText.count(count, "run"), workouts.map { TrendsText.count($0, "workout") }].compactMap { $0 }.joined(separator: " · ")
        let most = max(1, (first - 7...today).compactMap { runs[$0]?.minutes }.max() ?? 0)
        let days = (0..<7).map { i in
            Day(id: i, letter: RunTotalsModel.letter(first + i), now: first + i > today ? nil : (runs[first + i]?.minutes ?? 0) / most,
                before: (runs[first - 7 + i]?.minutes ?? 0) / most, isLast: first + i == today)
        }
        let season = records.flatMap { under($0, today, timeZone) }
        let measures = hasRuns ? page.map { [$0.time, $0.distance] } ?? [] : []
        let skiing = season.map { "\($0.season): \($0.count), \($0.height). \($0.last)." }
        let lifted = workouts.map { "\(TrendsText.count($0, "workout")) finished." }
        return GlanceWeek(
            monday: first, figures: measures.map { m in
                let isBare = isWhole || m.missing != nil || m.change == "Not compared"
                return Figure(pieces: m.pieces, note: m.missing ?? m.change, noteByDay: isBare ? m.missing ?? m.change : "\(m.change) by \(day)")
            },
            counts: words, workouts: workouts, days: days, ski: season,
            spoken: (measures.map(\.spoken) + [hasRuns ? "\(TrendsText.count(count, "run")). Bars: minutes run each day; the outline behind them is last week." : nil, lifted, skiing].compactMap { $0 }).joined(separator: " "))
    }

    private static func under(_ records: [SkiDayRecord], _ today: Int, _ zone: TimeZone) -> Ski? {
        let last = records.filter { $0.activity.sport == "ski" }.compactMap { Dates.instant($0.activity.startedAt) }.map { Dates.localDay($0, zone) }.max()
        guard let last, (0...skiDays).contains(today - last), let s = SkiSeason.build(records, timeZone: zone).first, let fact = s.headlines.first else { return nil }
        let height = fact.value == "Unknown" ? "height unknown" : "\(fact.value) \(fact.label == "Total climb" ? "up" : "down")\(fact.detail == nil ? "" : "+")"
        return Ski(season: "Ski season \(s.winter.title)", count: s.count, height: height, last: "Last: \(Dates.shortDay(Dates.day(fromNumber: last)))")
    }

    /// `day`: the account's, now.
    public static func face(_ sheet: GlanceSheet<GlanceWeek>?, on day: String) -> GlanceShown<GlanceWeek> {
        func note(_ title: String, _ detail: String) -> GlanceShown<GlanceWeek> {
            .note(GlanceNote(eyebrow: "This week", title: title, detail: detail, symbol: "figure.run", place: .runs))
        }
        guard let sheet, let now = Dates.dayNumber(day) else { return note("Open the app", "It shows your week once it has read your runs.") }
        var week = sheet.part
        // The season outlives the week; the week's own numbers do not.
        if now >= week.monday + 7, !(week.isSkiOnly && now < week.monday + 7 + skiDays) { return note("Open the app", "This week has not been read yet.") }
        if sheet.readOn < day {
            week.age = sheet.age
            week.spoken = "\(week.age ?? ""). \(week.spoken)"
        }
        if week.figures.isEmpty, week.ski == nil { 
            switch week.workouts {
            case nil: return note("No runs yet", "None this week or last.")
            case 0?: return note("Nothing yet this week", "No runs last week either.")
            case let n?: return note("\(TrendsText.count(n, "workout")) this week", "No runs this week or last.")
            }
        }
        return .face(week)
    }

    /// "142 min · 21.4 km".
    public var short: String { isSkiOnly ? ski?.line ?? "" : figures.map(\.words).joined(separator: " · ") }
    /// "18 min more by Thu".
    public var shortNote: String { isSkiOnly ? ski?.last ?? "" : figures.first?.noteByDay ?? "" }
}

// MARK: The next race

public struct GlanceRaces: GlancePart {
    public static let file = "glance-race.json"

    public struct Race: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var day: String
        public var isMain: Bool
        /// "50 km · ↑ 2,400 m".
        public var facts: String?
        /// "9:30:00", "Just finish".
        public var goal: String?
        /// How the build goes: the headline of "On track", as Today and the race page say it. nil until it has one.
        public var onTrack: String?
    }

    public struct Face: Equatable, Sendable {
        public var eyebrow: String
        /// "61", "Tomorrow", "Today".
        public var figure: String
        /// "days to go"; nil under a word.
        public var unit: String?
        public var name: String
        public var day: String
        public var facts: String?
        public var goal: String?
        public var onTrack: String?
        public var inline: String
        public var spoken: String
        public var place: GlancePlace

        /// "61 days", "Tomorrow".
        public var wait: String
    }

    /// Those to come, soonest first.
    public var races: [Race]
    static let most = 8
    /// Read longer ago than this, it says when.
    static let fresh = 7

    /// `onTrack`: a line for a race, by its id.
    public static func build(_ entries: [RaceEntry], today: String, onTrack: [String: String] = [:]) -> GlanceRaces {
        let ahead = entries.filter { RaceFacts.isAhead($0, today) }.sorted { ($0.event.eventOn, $0.id) < ($1.event.eventOn, $1.id) }
        // The main one is kept however many come before it.
        let main = ahead.first { $0.event.priority == "A" }
        let kept = ahead.prefix(most) + (main.map { m in ahead.prefix(most).contains { $0.id == m.id } ? [] : [m] } ?? [])
        return GlanceRaces(races: kept.map { r in
            Race(id: r.id, name: GlanceSnapshot.line(r.event.name), day: r.event.eventOn, isMain: r.event.priority == "A", facts: RaceRow(r, today: today).detail,
                 goal: RaceGoal.split(r.event.notes).goal?.words, onTrack: onTrack[r.id].map(GlanceSnapshot.line))
        })
    }

    public static func face(_ sheet: GlanceSheet<GlanceRaces>?, on day: String) -> GlanceShown<Face> {
        func note(_ title: String, _ detail: String) -> GlanceShown<Face> {
            .note(GlanceNote(eyebrow: "Race", title: title, detail: detail, symbol: "flag.checkered", place: .races))
        }
        guard let sheet else { return note("Open the app", "It counts down once it has read your races.") }
        let ahead = sheet.part.races.filter { $0.day >= day }
        // The one trained for, as on the season's line; else the soonest.
        guard let race = ahead.first(where: \.isMain) ?? ahead.first else { return note("No race coming up", "Tap to add one.") }
        let wait = RaceRow.wait(race.day, day), parts = wait.split(separator: " "), isCount = parts.count == 2
        let old = (Dates.dayNumber(day) ?? 0) - (Dates.dayNumber(sheet.readOn) ?? 0) > fresh
        let when = Dates.day(race.day, today: day)
        return .face(Face(
            eyebrow: old ? sheet.age : race.isMain ? "Main race" : "Next race",
            figure: isCount ? String(parts[0]) : wait, unit: isCount ? "days to go" : nil, name: race.name, day: when, facts: race.facts, goal: race.goal,
            onTrack: old ? nil : race.onTrack, inline: "\(wait): \(race.name)",
            spoken: [race.name, isCount ? "in \(wait)" : wait.lowercased(), when, race.facts?.replacingOccurrences(of: "↑", with: "climb"), old ? nil : race.onTrack].compactMap { $0 }.joined(separator: ", ") + ".",
            place: .race(race.id), wait: wait))
    }
}

// MARK: Last night

/// The newest night's HRV and resting heart rate, each on its own usual range:
/// the Body page's day, in its words. Nothing is combined and nothing is advised.
public struct GlanceNight: GlancePart {
    public static let file = "glance-night.json"

    public struct Row: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        /// "HRV", "Resting HR".
        public var title: String
        /// "61 ms".
        public var value: String
        /// 0 to 1 across, the range in the middle third. nil without a range.
        public var at: Double?
        /// The ends of the range: "50 ms".
        public var low: String?
        public var high: String?
        /// "Within your usual range", "No usual range yet".
        public var words: String
        public var spoken: String
    }

    /// The date of its morning. nil: no night has come yet.
    public var night: String?
    public var rows: [Row]
    /// Set where the newest night is not last night: "Sun 27 Dec".
    public var older: String?

    public var eyebrow: String { older ?? "Last night" }
    public var spoken: String { "\(older.map { "The night to \($0)" } ?? "Last night"). " + rows.map(\.spoken).joined(separator: " ") }
    public static let band = BodyInsights.track
    /// An older night is shown under its date for this many days.
    static let kept = 2

    public static func build(_ s: WellnessSnapshot, today: String) -> GlanceNight {
        let nights = s.nights.filter { $0.day <= today && ($0.hrvOvernightMs != nil || $0.restingHr != nil) }
        // One watch's night, never two mixed: the newest, and of two the one with HRV.
        guard let newest = nights.max(by: { ($0.day, $0.hrvOvernightMs == nil ? 0 : 1, $1.source + $1.origin) < ($1.day, $1.hrvOvernightMs == nil ? 0 : 1, $0.source + $0.origin) }),
              let watch = BodyInsights.build(s, context: nil, today: newest.day).watches.first(where: { $0.id == "\(newest.source):\(newest.origin)" }) else {
            return GlanceNight(night: nil, rows: [])
        }
        return GlanceNight(night: newest.day, rows: watch[.today].hearts.compactMap { part in
            guard let value = part.reading, case .ruler(let ruler) = part.drawing else { return nil }
            let title = part.id.hasPrefix(BodyInsights.hrvItem) ? "HRV" : "Resting HR"
            let words = part.place.map { Nights.capital(BodyInsights.words($0)) } ?? "No usual range yet"
            return Row(id: part.id, title: title, value: value, at: ruler.at, low: ruler.low, high: ruler.high, words: words, spoken: "\(part.title), \(value). \(words).")
        })
    }

    public static func face(_ sheet: GlanceSheet<GlanceNight>?, on day: String) -> GlanceShown<GlanceNight> {
        func note(_ title: String, _ detail: String) -> GlanceShown<GlanceNight> {
            .note(GlanceNote(eyebrow: "Body", title: title, detail: detail, symbol: "heart", place: .body))
        }
        guard let sheet else { return note("Open the app", "It shows last night once it has read it.") }
        guard let night = sheet.part.night, let at = Dates.dayNumber(night), let now = Dates.dayNumber(day), !sheet.part.rows.isEmpty else {
            return note("No nights yet", "They show here once your watch syncs.")
        }
        guard now - at <= kept else { return note("No newer night", "The last one read is from \(Dates.shortDay(night)).") }
        var face = sheet.part
        if now > at { face.older = Dates.shortDay(night) }
        return .face(face)
    }
}

// MARK: The last route

/// The line of the newest run or ski day that has one, as a shape in a box.
/// Where on earth it is is not in here.
public struct GlanceRoute: GlancePart {
    public static let file = "glance-route.json"
    /// The box the points are in is this wide or this high, whichever is longer.
    public static let size = 1000.0
    static let mostPoints = 500

    public struct Line: Codable, Equatable, Sendable {
        /// x, y, x, y ... from the box's top left.
        public var points: [Int]
        /// A lift: drawn dotted.
        public var isLift: Bool
    }

    public struct Figure: Codable, Equatable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }
    }

    public var id: String
    public var title: String
    public var day: String
    public var width: Int
    public var height: Int
    public var lines: [Line]
    /// Distance and time; descent and runs on a ski day. The first leads.
    public var figures: [Figure]
    public var spoken: String { "\(title), \(day). " + figures.map { "\($0.label) \($0.value)" }.joined(separator: ", ") + "." }

    /// What may have a route, newest first.
    public static func candidates(_ page: ActivityPage) -> [Activity] {
        page.activities.filter { ($0.sport == "ski" || Sport.isRun($0.sport)) && !Sport.isIndoor($0.sport) }.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    /// nil without a line to draw.
    public static func build(_ d: ActivityDetail, today: String, timeZone: TimeZone) -> GlanceRoute? {
        guard let a = d.activity, let started = Dates.instant(a.startedAt), let drawing = d.route.flatMap(RouteDrawing.init) else { return nil }
        let legs = drawing.placed(d.skiLegs ?? [])
        let parts = legs.contains { $0.kind != .lift } ? legs.flatMap { l in l.lines.map { (line: $0, isLift: l.kind == .lift) } } : drawing.lines.map { (line: $0, isLift: false) }
        let all = parts.flatMap(\.line)
        guard let left = all.map(\.x).min(), let right = all.map(\.x).max(), let top = all.map(\.y).min(), let bottom = all.map(\.y).max(),
              max(right - left, bottom - top) > 0 else { return nil }
        let scale = size / max(right - left, bottom - top)
        let vectors = parts.map { p in p.line.map { SIMD2(($0.x - left) * scale, ($0.y - top) * scale) } }
        // A corner off by a two-hundredth is a point and a half in the largest widget.
        var slack = 2.0, simple = vectors.map { Polyline.simplified($0, slack) }
        while simple.reduce(0, { $0 + $1.count }) > mostPoints, slack < 40 {
            slack *= 1.5
            simple = vectors.map { Polyline.simplified($0, slack) }
        }
        let lines = zip(simple, parts).map { line, part in Line(points: line.flatMap { [Int($0.x.rounded()), Int($0.y.rounded())] }, isLift: part.isLift) }
        let time = (a.elapsedS ?? a.movingS).map { Figure(label: "Time", value: EnduranceText.duration($0)) }
        let figures = a.sport == "ski"
            ? [SkiDay.isTouring(a) ? SkiDay.up(a).map { Figure(label: "Climb", value: EnduranceText.height($0)) } : nil,
               SkiDay.down(a).map { Figure(label: "Descent", value: EnduranceText.height($0)) },
               a.ski?.runs.map { Figure(label: "Runs", value: "\($0)") }, time]
            : [a.distanceM.map { Figure(label: "Distance", value: EnduranceText.distance($0)) }, time,
               a.ascentM.map { Figure(label: "Climb", value: EnduranceText.height($0)) }]
        return GlanceRoute(id: a.id, title: GlanceSnapshot.line(ActivityListModel.title(a)), day: Dates.day(Dates.localDate(started, timeZone), today: today),
                           width: Int(((right - left) * scale).rounded()), height: Int(((bottom - top) * scale).rounded()), lines: lines,
                           figures: Array(figures.compactMap { $0 }.prefix(3)))
    }

    /// The day is written out, so no midnight changes it.
    public static func face(_ sheet: GlanceSheet<GlanceRoute>?) -> GlanceShown<GlanceRoute> {
        sheet.map { .face($0.part) } ?? .note(GlanceNote(eyebrow: "Last route", title: "No route yet", detail: "Your last run or ski day shows here once the app has read it.",
                                                        symbol: "map", place: .runs))
    }
}
