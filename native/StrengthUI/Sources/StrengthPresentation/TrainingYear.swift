// "Year": every day trained in one picture, and the year in plain numbers
// beside the same point of the year before. Pure. It counts and adds up what
// was recorded; what is not known is said beside the figure it is missing from
// and never taken as zero. No streak, no ratio, no score.

import Foundation
import StrengthCore
import StrengthReads

/// What a mark stands for. Each has a shape of its own.
public enum YearKind: Int, CaseIterable, Sendable, Identifiable {
    case lift, run, ski, other
    public var id: Int { rawValue }

    static func of(_ sport: String) -> YearKind {
        sport == "strength" ? .lift : sport == "ski" ? .ski : Sport.isRun(sport) ? .run : .other
    }

    public var name: String {
        switch self {
        case .lift: "Lifting"
        case .run: "Running"
        case .ski: "Skiing"
        case .other: "Walks, hikes and other"
        }
    }

    /// Where there is room for one word.
    public var word: String {
        switch self {
        case .lift: "Lift"
        case .run: "Run"
        case .ski: "Ski"
        case .other: "Other"
        }
    }

    /// "2 days of lifting".
    var activity: String { self == .other ? "other training" : name.lowercased() }
}

/// What one reading of the page holds.
public struct TrainingYearFacts: Sendable {
    public var year: TrainingYearRecord
    /// nil: not read, which is not the same as nothing in it.
    public var before: TrainingYearRecord?
    /// Saved copies only, while the server is asked.
    public var isFirstLook: Bool
    /// The account's day.
    public var today: String

    public init(year: TrainingYearRecord, before: TrainingYearRecord?, isFirstLook: Bool = false, today: String) {
        self.year = year
        self.before = before
        self.isFirstLook = isFirstLook
        self.today = today
    }

    /// Both years at once. The year itself has to be there; the one before may fail alone.
    public static func read(_ reads: any TrainingYearReads, year: Int, today: String, again: Bool) async -> Cached<TrainingYearFacts>? {
        let now = Int(today.prefix(4)) ?? year
        async let mine = reads.trainingYear(year, finished: year < now, again: again)
        async let last = reads.trainingYear(year - 1, finished: year - 1 < now, again: again)
        guard let this = await mine else { return nil }
        let before = await last
        let old = [(this.fetchedAt, this.stale), before.map { ($0.fetchedAt, $0.stale) }].compactMap { $0 }.filter { $0.1 != nil }.min { $0.0 < $1.0 }
        return Cached(value: TrainingYearFacts(year: this.value, before: before?.value, isFirstLook: SavedCopy.isOn, today: today),
                      fetchedAt: old?.0 ?? this.fetchedAt, stale: old?.1)
    }
}

public struct TrainingYear: Equatable, Sendable {
    /// How much there was of one kind on a day.
    public struct Mark: Equatable, Sendable {
        public var kind: YearKind
        /// 1 to 3: under 45 minutes, under an hour and a half, more.
        public var size: Int
        /// Nothing of it has a time: an outline.
        public var isUntimed: Bool
    }

    /// One workout or activity. It opens its own page.
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String
        public var kind: YearKind
        public var title: String
        public var facts: String
        public var page: DeskPage
    }

    public struct Day: Identifiable, Equatable, Sendable {
        /// YYYY-MM-DD.
        public var id: String
        /// Its place in the month's weeks.
        public var column: Int
        public var row: Int
        public var isToday: Bool
        public var isAhead: Bool
        /// The most of a day first.
        public var marks: [Mark]
        public var items: [Item]
        /// "Sat 5 Dec".
        public var title: String
        /// "Sat 5 Dec, lifting 1 h 10 min, running 40 min".
        public var spoken: String
        public var number: String { String(Int(id.suffix(2)) ?? 0) }
    }

    /// One kind's time in a month, against the most any kind has in any month.
    public struct Bar: Identifiable, Equatable, Sendable {
        public var kind: YearKind
        public var share: Double
        public var id: Int { kind.rawValue }
    }

    public struct Month: Identifiable, Equatable, Sendable {
        /// 1 to 12.
        public var id: Int
        /// "Mar", "March 2026".
        public var short: String
        public var title: String
        public var days: [Day]
        public var isAhead: Bool
        /// "24 h", "none", or nothing for a month still to come.
        public var time: String
        public var bars: [Bar]
        /// "March 2026: 18 days trained. 12 h lifting, 9 h running".
        public var spoken: String
        public var isEmpty: Bool { days.allSatisfy(\.marks.isEmpty) }

        /// The trained day nearest to a place in the picture, counted in cells
        /// from its corner: a cell is smaller than a finger.
        public func nearest(column: Double, row: Double) -> Day? {
            func far(_ d: Day) -> Double { pow(Double(d.column) + 0.5 - column, 2) + pow(Double(d.row) + 0.5 - row, 2) }
            return days.filter { !$0.marks.isEmpty }.min { far($0) < far($1) }
        }
    }

    /// One figure, and what it was at the same point of the year before.
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String
        public var label: String
        public var value: String
        /// nil when the year before has nothing to compare with.
        public var before: String?
        /// "3 without a distance".
        public var note: String?
    }

    public struct Block: Identifiable, Equatable, Sendable {
        /// nil: all of them together.
        public var kind: YearKind?
        public var rows: [Row]
        public var id: Int { kind?.rawValue ?? -1 }
    }

    /// A first or a best. It opens the day it is from.
    public struct Best: Identifiable, Equatable, Sendable {
        public var id: String
        public var kind: YearKind
        public var title: String
        public var value: String
        /// Its day and name, and the year before's.
        public var detail: String
        public var before: String?
        public var page: DeskPage
        public var spoken: String { [title, value, detail, before].compactMap { $0 }.joined(separator: ", ") }
    }

    public struct Lift: Identifiable, Equatable, Sendable {
        public var id: String
        /// Another user's words may be in it: shown plain.
        public var name: String
        public var bests: [Best]
    }

    public var year: Int
    /// The first year with anything in it.
    public var firstYear: Int
    /// The letters over a month's days.
    public var weekdays: [String]
    /// Those there are any of this year, in their fixed order.
    public var kinds: [YearKind]
    public var months: [Month]
    public var blocks: [Block]
    /// "2026", and "2025 to 8 Dec" when there is one to stand beside it.
    public var head: String
    public var beforeHead: String?
    /// What to know of the comparison.
    public var note: String?
    public var monthsNote: String?
    public var bests: [Best]
    public var lifts: [Lift]

    public static let sizes = "A small mark is under 45 min, a middle one under 1 h 30 min, a large one more."
    public static let untimed = "An outline has no time recorded."
    public static let unsent = "This phone still has something to send. It is not counted here yet."
    public static let estimated = "Estimated max is worked out from a set of 1 to 8 reps."
    public var isEmpty: Bool { months.allSatisfy(\.isEmpty) }
    public var hasUntimed: Bool { months.contains { $0.days.contains { $0.marks.contains(where: \.isUntimed) } } }

    // MARK: Build

    public static func build(_ f: TrainingYearFacts, unit: LoadUnit, timeZone: TimeZone, startsOn: Int) -> TrainingYear {
        let year = f.year.year, isNow = f.today.prefix(4) == String(format: "%04d", year)
        let mine = Tally(f.year, timeZone, through: isNow ? f.today : nil)
        // The same point of the year before. 29 February stands beside 28.
        let same = String(format: "%04d", year - 1) + f.today.dropFirst(4)
        let cut = Dates.dayNumber(same) == nil ? "\(year - 1)-02-28" : same
        let last = f.before.map { Tally($0, timeZone, through: isNow ? cut : nil) }
        let before = last.flatMap { $0.done.isEmpty ? nil : $0 }
        let first = f.year.earliest.flatMap(Dates.instant).map { Dates.localDate($0, timeZone) }

        let kinds = YearKind.allCases.filter { k in mine.done.contains { $0.kind == k } }
        var note: String?
        if f.before == nil {
            note = f.isFirstLook ? nil : "\(year - 1) could not be read, so nothing stands beside \(year). Pull down to try again."
        } else if before != nil, let first, first.prefix(4) == String(format: "%04d", year - 1), first.dropFirst(5) > "01-31" {
            note = "Your record begins on \(Dates.longDay(first)), so \(year - 1) is not a whole year."
        }
        let untimed = mine.done.filter { $0.minutes == nil }.count
        return TrainingYear(
            year: year, firstYear: min(year, first.flatMap { Int($0.prefix(4)) } ?? year),
            weekdays: PlanBoard.weekdays(startsOn: startsOn).map { String($0.prefix(1)) }, kinds: kinds,
            months: months(mine, year, isNow ? f.today : nil, startsOn), blocks: blocks(mine, before, unit),
            head: String(year), beforeHead: before.map { _ in isNow ? "\(year - 1) to \(Dates.shortDay(cut).dropFirst(4))" : String(year - 1) },
            note: note, monthsNote: untimed == 0 ? nil : "\(untimed) without a time \(untimed == 1 ? "is" : "are") not in the bars.",
            bests: bests(mine, before), lifts: lifts(mine, before, unit))
    }

    /// "45 min", "3 h 20 min", and whole hours from ten on.
    static func time(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m >= 600 { return "\(EnduranceText.whole(minutes / 60)) h" }
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    // MARK: What was done

    /// One year's workouts and activities on their days.
    struct Tally {
        struct Done {
            var kind: YearKind
            var day: String
            /// nil: not recorded, or not to be believed.
            var minutes: Double?
            var session: YearSession?
            var activity: Activity?
            var id: String { session?.id ?? activity?.id ?? "" }
        }

        var done: [Done] = []
        var record: TrainingYearRecord

        /// Only up to and with the day `through`.
        init(_ record: TrainingYearRecord, _ zone: TimeZone, through: String?) {
            self.record = record
            let year = String(format: "%04d-", record.year)
            func day(_ at: String) -> String? {
                guard let d = Dates.instant(at).map({ Dates.localDate($0, zone) }), d.hasPrefix(year), d <= through ?? d else { return nil }
                return d
            }
            var logged = Set<String>()
            for s in record.sessions {
                guard let d = day(s.startedAt) else { continue }
                logged.insert(d)
                done.append(Done(kind: .lift, day: d, minutes: Self.minutes(s), session: s))
            }
            for a in record.activities {
                guard let d = day(a.startedAt) else { continue }
                // Beside a logged workout, the watch's is its copy. On a day without one it is all there is.
                if a.sport == "strength", logged.contains(d) { continue }
                done.append(Done(kind: .of(a.sport), day: d, minutes: (a.movingS ?? a.elapsedS).map { $0 / 60 }, activity: a))
            }
            done.sort { ($0.day, $0.session?.startedAt ?? $0.activity?.startedAt ?? "", $0.id) < ($1.day, $1.session?.startedAt ?? $1.activity?.startedAt ?? "", $1.id) }
        }

        /// Over four hours it was left open, as the server's load has it.
        private static func minutes(_ s: YearSession) -> Double? {
            guard let from = Dates.instant(s.startedAt), let to = s.endedAt.flatMap(Dates.instant) else { return nil }
            let m = to.timeIntervalSince(from) / 60
            return m >= 0 && m <= 240 ? m : nil
        }

        func of(_ kind: YearKind) -> [Done] { done.filter { $0.kind == kind } }
        func activities(_ kind: YearKind) -> [Done] { done.filter { $0.kind == kind && $0.activity != nil } }
    }

    // MARK: The picture

    private static func months(_ t: Tally, _ year: Int, _ today: String?, _ startsOn: Int) -> [Month] {
        let byDay = Dictionary(grouping: t.done, by: \.day)
        // Minutes by kind; a kind with none timed is not in it.
        let times = (1...12).map { m in
            Dictionary(grouping: t.done.filter { Int($0.day.dropFirst(5).prefix(2)) == m && $0.minutes != nil }, by: \.kind)
                .mapValues { $0.compactMap(\.minutes).reduce(0, +) }
        }
        let most = max(1, times.flatMap(\.values).max() ?? 1)
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return (1...12).map { m in
            let first = String(format: "%04d-%02d-01", year, m)
            let next = m == 12 ? String(format: "%04d-01-01", year + 1) : String(format: "%04d-%02d-01", year, m + 1)
            guard let from = Dates.dayNumber(first), let to = Dates.dayNumber(next), let week = PlanBoard.weekStart(first, startsOn) else {
                return Month(id: m, short: names[m - 1], title: names[m - 1], days: [], isAhead: false, time: "", bars: [], spoken: names[m - 1])
            }
            let days = (from..<to).map { n -> Day in
                let id = Dates.day(fromNumber: n), place = n - week, all = byDay[id] ?? []
                let marks = marks(all), title = Dates.shortDay(id)
                let words = marks.map { mark in
                    let minutes = all.filter { $0.kind == mark.kind }.compactMap(\.minutes).reduce(0, +)
                    return "\(mark.kind.activity) \(mark.isUntimed ? "without a time" : time(minutes))"
                }
                return Day(id: id, column: place % 7, row: place / 7, isToday: id == today, isAhead: today.map { id > $0 } ?? false, marks: marks,
                           items: all.map(item), title: title, spoken: ([title] + (words.isEmpty ? ["nothing recorded"] : words)).joined(separator: ", "))
            }
            let trained = days.filter { !$0.marks.isEmpty }.count, title = "\(names[m - 1]) \(year)", mine = times[m - 1]
            let isAhead = days.first?.isAhead == true
            let sum = mine.values.reduce(0, +)
            let kinds = YearKind.allCases.compactMap { k in mine[k].map { "\(time($0)) of \(k.activity)" } }
            let said = trained == 0 ? (isAhead ? "still to come" : "nothing recorded")
                : "\(TrendsText.count(trained, "day")) trained" + (kinds.isEmpty ? ", no time recorded" : ". " + kinds.joined(separator: ", "))
            return Month(id: m, short: String(names[m - 1].prefix(3)), title: title, days: days, isAhead: isAhead,
                         time: isAhead ? "" : trained == 0 ? "none" : mine.isEmpty ? "unknown" : time(sum),
                         bars: YearKind.allCases.compactMap { k in mine[k].map { Bar(kind: k, share: $0 / most) } }, spoken: "\(title): \(said)")
        }
    }

    static func marks(_ all: [Tally.Done]) -> [Mark] {
        YearKind.allCases.compactMap { kind -> (Mark, Double)? in
            let mine = all.filter { $0.kind == kind }, timed = mine.compactMap(\.minutes), sum = timed.reduce(0, +)
            guard !mine.isEmpty else { return nil }
            let size = timed.isEmpty ? 2 : sum < 45 ? 1 : sum < 90 ? 2 : 3
            return (Mark(kind: kind, size: size, isUntimed: timed.isEmpty), timed.isEmpty ? 0 : sum)
        }
        .sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func item(_ d: Tally.Done) -> Item {
        if let s = d.session {
            let time = d.minutes.map(time) ?? (s.endedAt == nil ? "not finished" : "time unknown")
            return Item(id: s.id, kind: .lift, title: s.label.map { $0.isEmpty ? "Workout" : $0 } ?? "Workout",
                        facts: "\(time) · \(TrendsText.count(s.workingSets, "working set"))", page: .session(s.id))
        }
        let a = d.activity!, row = ActivityListModel.row(a, d.day, [])
        // The watch counts no sets, and has no distance to be without.
        let facts = d.kind == .lift ? d.minutes.map(time) ?? "time unknown" : row.facts
        return Item(id: a.id, kind: d.kind, title: row.title, facts: facts.isEmpty ? "nothing more recorded" : facts, page: .activity(a.id))
    }

    /// Where the marks of a day sit in its square, as parts of its side: from
    /// the left, from the top, and how large. One is in the middle; more start
    /// in corners. The fourth of a day has no room, and is said.
    public static func places(_ marks: [Mark]) -> [(x: Double, y: Double, side: Double)] {
        zip(marks, marks.count == 1 ? [(0.5, 0.5)] : [(0.0, 0.0), (1.0, 1.0), (1.0, 0.0)]).map { mark, corner in
            // Smaller beside another, so that both stay clear.
            let side = [0.42, 0.62, 0.82][mark.size - 1] * (marks.count == 1 ? 1 : 0.75)
            return ((1 - side) * corner.0, (1 - side) * corner.1, side)
        }
    }

    // MARK: The numbers

    private static func blocks(_ mine: Tally, _ last: Tally?, _ unit: LoadUnit) -> [Block] {
        /// A count: zero is one.
        func count(_ id: String, _ label: String, _ of: (Tally) -> Int, note: String? = nil) -> Row {
            Row(id: id, label: label, value: EnduranceText.whole(Double(of(mine))), before: last.map { EnduranceText.whole(Double(of($0))) }, note: note)
        }
        /// A sum over things of which some may lack it. `of` gives one value for each.
        func sum(_ id: String, _ label: String, _ without: String, _ of: (Tally) -> [Double?], _ text: (Double) -> String) -> Row {
            func words(_ v: [Double?]) -> String {
                let known = v.compactMap { $0 }
                return v.isEmpty ? "none" : known.isEmpty ? "unknown" : text(known.reduce(0, +))
            }
            let this = of(mine), then = last.map(of), gone = this.filter { $0 == nil }.count, before = then?.filter { $0 == nil }.count ?? 0
            let year = mine.record.year
            let note = gone > 0 && before > 0 ? "\(gone) \(without), \(before) in \(year - 1)" : gone > 0 ? "\(gone) \(without)" : before > 0 ? "\(before) \(without) in \(year - 1)" : nil
            return Row(id: id, label: label, value: words(this), before: then.map(words), note: note)
        }
        func minutes(_ kind: YearKind?) -> (Tally) -> [Double?] { { t in t.done.filter { kind == nil || $0.kind == kind }.map(\.minutes) } }
        func days(_ t: Tally) -> Int { Set(t.done.map(\.day)).count }

        var out = [Block(kind: nil, rows: [
            count("days", "Days trained", days),
            sum("time", "Time in all", "without a time", minutes(nil), time),
        ])]
        for kind in YearKind.allCases where !mine.of(kind).isEmpty || last?.of(kind).isEmpty == false {
            let id = kind.word.lowercased()
            let hours = sum("\(id)-time", kind == .ski ? "Time, lifts included" : "Time", "without a time", minutes(kind), time)
            switch kind {
            case .lift:
                // The watch has no sets: said once, under them.
                let bare = mine.activities(.lift).count
                func logged(_ t: Tally) -> [YearSession] { t.done.compactMap(\.session) }
                out.append(Block(kind: kind, rows: [
                    count("lift-count", "Workouts", { $0.of(.lift).count }), hours,
                    count("lift-sets", "Working sets", { logged($0).map(\.workingSets).reduce(0, +) },
                          note: bare == 0 ? nil : "\(TrendsText.count(bare, "workout")) from the watch alone, sets unknown"),
                    Row(id: "lift-tonnage", label: "Weight lifted", value: moved(logged(mine).map(\.tonnageKg).reduce(0, +), unit),
                        before: last.map { moved(logged($0).map(\.tonnageKg).reduce(0, +), unit) }),
                ]))
            case .run:
                out.append(Block(kind: kind, rows: [
                    count("run-count", "Runs", { $0.of(.run).count }), hours,
                    sum("run-distance", "Distance", "without a distance", { $0.of(.run).map { $0.activity?.distanceM } }, EnduranceText.unit.wholeDistance),
                    // A treadmill has no climb, rather than an unknown one.
                    sum("run-climb", "Climb", "without a climb", { $0.of(.run).filter { !Sport.isIndoor($0.activity?.sport ?? "") }.map { $0.activity?.ascentM } }, EnduranceText.height),
                ]))
            case .ski:
                out.append(Block(kind: kind, rows: [
                    count("ski-count", "Ski days", { Set($0.of(.ski).map(\.day)).count }), hours,
                    sum("ski-descent", "Descent", "without a descent", { $0.of(.ski).map { $0.activity.flatMap(SkiDay.down) } }, EnduranceText.height),
                ]))
            case .other:
                out.append(Block(kind: kind, rows: [count("other-count", "Activities", { $0.of(.other).count }), hours]))
            }
        }
        return out
    }

    /// "612,400 kg": a year of sets, to the whole unit.
    static func moved(_ kg: Double, _ unit: LoadUnit) -> String { "\(EnduranceText.whole(DisplayLoad.displayLoadNumber(kg, unit))) \(unit.rawValue)" }

    // MARK: Firsts and bests

    private static func most(_ done: [Tally.Done], _ of: (Activity) -> Double?) -> (Tally.Done, Double)? {
        // Of two alike, `max` keeps the first.
        done.compactMap { d in d.activity.flatMap(of).flatMap { $0 > 0 ? (d, $0) : nil } }.max { $0.1 < $1.1 }
    }

    /// Climbed on foot, or on skis without a lift.
    private static func climbed(_ a: Activity) -> Double? { a.sport != "ski" ? a.ascentM : SkiDay.isTouring(a) ? SkiDay.up(a) : nil }

    private static func bests(_ mine: Tally, _ last: Tally?) -> [Best] {
        func best(_ id: String, _ title: String, _ of: @escaping (Activity) -> Double?, _ kind: YearKind?, _ text: (Double) -> String) -> Best? {
            func pick(_ t: Tally) -> [Tally.Done] { kind.map(t.of) ?? t.done }
            guard let (d, v) = most(pick(mine), of), let a = d.activity else { return nil }
            return Best(id: id, kind: d.kind, title: title, value: text(v), detail: "\(Dates.shortDay(d.day)) · \(ActivityListModel.title(a))",
                        before: last.flatMap { most(pick($0), of) }.map { "\(mine.record.year - 1): \(text($0.1))" }, page: .activity(a.id))
        }
        func first(_ id: String, _ title: String, _ kind: YearKind, _ fits: (Activity) -> Bool, _ value: (Activity) -> String?) -> Best? {
            guard let d = mine.of(kind).first(where: { $0.activity.map(fits) ?? false }), let a = d.activity else { return nil }
            return Best(id: id, kind: kind, title: title, value: value(a) ?? Dates.shortDay(d.day), detail: "\(Dates.shortDay(d.day)) · \(ActivityListModel.title(a))",
                        page: .activity(a.id))
        }
        let far = { (a: Activity) in a.distanceM.map(EnduranceText.distance) }
        let marathon = first("first-marathon", "First run of a marathon or more", .run, { ($0.distanceM ?? 0) >= 42_195 }, far)
        return [
            best("longest-run", "Longest run", \.distanceM, .run, EnduranceText.distance),
            best("biggest-climb", "Biggest climb", climbed, nil, EnduranceText.height),
            best("ski-descent", "Most descent in a ski day", SkiDay.down, .ski, EnduranceText.height),
            marathon ?? first("first-half", "First run of a half marathon or more", .run, { ($0.distanceM ?? 0) >= 21_097.5 }, far),
            first("first-ski", "First ski day", .ski, { _ in true }, { SkiDay.down($0).map(EnduranceText.height) }),
        ].compactMap { $0 }
    }

    /// The server's main lifts, then the ones trained most often, five in all.
    private static func lifts(_ mine: Tally, _ last: Tally?, _ unit: LoadUnit) -> [Lift] {
        struct Try { var day: String; var lift: YearLift }
        func tries(_ t: Tally) -> [String: [Try]] {
            let days = Dictionary(t.done.compactMap { d in d.session.map { ($0.id, d.day) } }, uniquingKeysWith: { a, _ in a })
            let all = t.record.lifts.compactMap { l in days[l.sessionId].map { Try(day: $0, lift: l) } }
            return Dictionary(grouping: all, by: \.lift.exerciseId).mapValues { $0.sorted { ($0.day, $0.lift.sessionId) < ($1.day, $1.lift.sessionId) } }
        }
        func estimate(_ t: [Try]) -> (Try, Double)? { t.compactMap { x in x.lift.e1rmKg.map { (x, $0) } }.max { $0.1 < $1.1 } }
        func heaviest(_ t: [Try]) -> Try? {
            t.filter { $0.lift.topKg != nil }.max { ($0.lift.topKg ?? 0, $0.lift.topReps ?? 0) < ($1.lift.topKg ?? 0, $1.lift.topReps ?? 0) }
        }
        func set(_ t: Try) -> String { "\(DisplayLoad.formatLoadWithUnit(t.lift.topKg ?? 0, unit)) × \(t.lift.topReps ?? 0)" }

        let this = tries(mine), then = last.map(tries) ?? [:], year = mine.record.year - 1
        // One the estimate can be made from: a lift, not a plank or a band.
        let real = this.filter { estimate($0.value) != nil }
        let often = real.keys.sorted { (-(real[$0]?.count ?? 0), $0) < (-(real[$1]?.count ?? 0), $1) }
        let main = mine.record.mainLifts.filter { real[$0] != nil }
        let names = Dictionary(mine.record.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return (main + often.filter { !main.contains($0) }).prefix(5).compactMap { id in
            guard let mine = real[id], let e = estimate(mine) else { return nil }
            let old = then[id] ?? []
            var bests = [Best(id: "e1rm-\(id)", kind: .lift, title: "Best estimated max", value: DisplayLoad.formatLoadWithUnit(e.1, unit), detail: Dates.shortDay(e.0.day),
                              before: estimate(old).map { "\(year): \(DisplayLoad.formatLoadWithUnit($0.1, unit))" }, page: .session(e.0.lift.sessionId))]
            if let h = heaviest(mine) {
                bests.append(Best(id: "top-\(id)", kind: .lift, title: "Heaviest set", value: set(h), detail: Dates.shortDay(h.day),
                                  before: heaviest(old).map { "\(year): \(set($0))" }, page: .session(h.lift.sessionId)))
            }
            return Lift(id: id, name: names[id] ?? "An exercise", bests: bests)
        }
    }
}
