// The arithmetic of "On track". One window for every line: the 42 days that end
// today when a run was recorded today, else yesterday, so a day still running is
// never read as a day off. An earlier build is the same 42 days the same number
// of days before its race; each holds six of every weekday. Weeks are only
// counted for the pictures and for weeks without a run, from the chosen start.

import Foundation
import StrengthReads

extension OnTrack {
    /// Off the main thread: a view awaits this, never calls `build` in `body`.
    public static func make(_ f: OnTrackFacts) async -> OnTrack? { build(f) }

    /// nil when there is no run to say anything about.
    public static func build(_ f: OnTrackFacts) -> OnTrack? {
        guard let work = OnTrackWork(f), !work.runs.isEmpty else { return nil }
        return work.model()
    }

    /// The same facts with how the long runs of both stretches held late. Asked for once the
    /// weeks are known, and only for a race that is decided late. nil: nothing to add.
    public static func held(_ f: OnTrackFacts, _ reads: any OnTrackReads) async -> OnTrackFacts? {
        guard let work = OnTrackWork(f), measures(work.race).contains(.hold) else { return nil }
        let runs = work.testing()
        guard !runs.isEmpty, let answer = await reads.held(runs.map(\.id)) else { return nil }
        let days = Dictionary(runs.map { ($0.id, $0.day) }, uniquingKeysWith: { a, _ in a })
        var out = f
        out.hold = answer.value.compactMap { x in
            days[x.activityId].flatMap { day in x.latePct.map { OnTrackHold(day: Dates.day(fromNumber: day), slowerLatePct: -$0) } }
        }
        return out
    }
}

/// One run, its day counted.
struct TrackDay {
    var id: String
    var day: Int
    /// Start to finish, as the app's longest run is.
    var minutes: Double?
    /// Moving, as the app's weekly running time is.
    var moving: Double?
    var metres: Double?
    var up: Double?
    var down: Double?
    /// No hills to know about.
    var isFlat: Bool
    var isTreadmill = false

    static func all(_ runs: [BuildUpRun], _ zone: TimeZone) -> [TrackDay] {
        runs.compactMap { r in
            guard let at = Dates.instant(r.startedAt), let day = Dates.dayNumber(Dates.localDate(at, zone)) else { return nil }
            return TrackDay(id: r.id, day: day, minutes: (r.elapsedS ?? r.movingS).map { $0 / 60 }, moving: (r.movingS ?? r.elapsedS).map { $0 / 60 },
                            metres: r.distanceM, up: r.ascentM, down: r.descentM, isFlat: r.sport == "treadmill_run" || r.sport == "track", isTreadmill: r.sport == "treadmill_run")
        }.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }
}

struct OnTrackWork {
    let f: OnTrackFacts
    let today: Int
    let runs: [TrackDay]
    let lifts: [Int]
    let race: BuildUpRace?
    /// Days since 1970.
    let raceDay: Int?
    /// The last day that counts.
    let end: Int

    init?(_ f: OnTrackFacts) {
        guard let today = Dates.dayNumber(f.today) else { return nil }
        self.f = f
        self.today = today
        runs = TrackDay.all(f.data.runs, f.timeZone).filter { $0.day <= today }
        lifts = f.data.lifts.compactMap { Dates.instant($0).flatMap { Dates.dayNumber(Dates.localDate($0, f.timeZone)) } }
        let ahead = f.data.races.filter { $0.eventOn >= f.today }.sorted { ($0.eventOn, $0.id) < ($1.eventOn, $1.id) }
        // The page's own race, else the next A race, else the next one.
        race = f.raceId.map { id in ahead.first { $0.id == id } } ?? (ahead.first { $0.priority == "A" } ?? ahead.first)
        raceDay = race.flatMap { Dates.dayNumber($0.eventOn) }
        let ranToday = runs.last?.day == today && raceDay != today
        end = ranToday ? today : today - 1
    }

    var start: Int { end - OnTrack.span + 1 }
    var daysTo: Int? { raceDay.map { $0 - today } }
    /// Near enough for a build and for what the race asks.
    var isNear: Bool { daysTo.map { $0 <= OnTrack.reach } ?? false }

    // MARK: Beside what

    struct Earlier {
        var id: String
        var raceDay: Int
        var name: String
        var isLast: Bool
        var run: TrackDay?
    }

    /// Every earlier race and stand-out effort whose weeks were all recorded.
    var earlier: [Earlier] {
        guard isNear, let raceDay, let first = runs.first?.day else { return [] }
        var out: [Earlier] = []
        for r in f.data.races where r.eventOn < f.today {
            guard let day = Dates.dayNumber(r.eventOn) else { continue }
            let run = runs.first { $0.id == r.activityId } ?? runs.filter { $0.day == day }.max { ($0.minutes ?? 0) < ($1.minutes ?? 0) }
            guard isBig(r.distanceKm.map { $0 * 1000 } ?? run?.metres) else { continue }
            out.append(Earlier(id: run?.id ?? r.id, raceDay: day, name: r.name, isLast: false, run: run))
        }
        let raced = Set(out.map(\.raceDay))
        for run in standOuts where !raced.contains(run.day) {
            guard let metres = run.metres, isBig(metres) else { continue }
            out.append(Earlier(id: run.id, raceDay: run.day, name: OnTrackText.size(metres), isLast: false, run: run))
        }
        out = out.filter { raceDay - $0.raceDay >= OnTrack.span && first <= start - (raceDay - $0.raceDay) }.sorted { $0.raceDay > $1.raceDay }
        if !out.isEmpty { out[0].isLast = true }
        return out
    }

    /// Half the race ahead or more: a 10 km is no build for a 50.
    private func isBig(_ metres: Double?) -> Bool {
        guard let metres, let km = race?.distanceKm else { return true }
        return metres >= km * 500
    }

    /// Efforts that stand out: 90 minutes or more, a quarter longer than any run
    /// of the eight weeks before, and not of these weeks. The longest three.
    var standOuts: [TrackDay] {
        let long = runs.filter { r in
            guard let m = r.minutes, m >= 90, r.day < start else { return false }
            let before = runs.filter { (r.day - 56..<r.day).contains($0.day) }.compactMap(\.minutes).max()
            return before.map { m >= 1.25 * $0 } ?? false
        }
        return Array(long.sorted { ($0.minutes ?? 0, $0.day) > ($1.minutes ?? 0, $1.day) }.prefix(3))
    }

    static func option(_ e: Earlier) -> OnTrack.Option {
        let date = OnTrackText.date(Dates.day(fromNumber: e.raceDay))
        return OnTrack.Option(id: e.id, title: "\(e.name), \(date)", offer: "Compare with your \(e.name) of \(date)?")
    }

    /// What the weeks are set beside when no plan speaks.
    struct Beside {
        /// Days back to it.
        var shift: Int
        /// "your last build".
        var name: String
        var context: String
        var earlier: Earlier?
    }

    func beside(_ options: [Earlier]) -> Beside? {
        // An earlier race is used without asking. An effort nobody called a race is only offered.
        let races = Set(f.data.races.map(\.eventOn))
        let chosen = f.choice == OnTrack.ownWeeks ? nil
            : options.first { $0.id == f.choice } ?? options.first { races.contains(Dates.day(fromNumber: $0.raceDay)) }
        if let chosen, let raceDay {
            let date = OnTrackText.date(Dates.day(fromNumber: chosen.raceDay))
            return Beside(shift: raceDay - chosen.raceDay, name: chosen.isLast ? "your last build" : "your build for \(date)",
                          context: "the same weeks before \(chosen.name), \(date)", earlier: chosen)
        }
        guard let first = runs.first?.day, first <= start - OnTrack.span else { return nil }
        return Beside(shift: OnTrack.span, name: "your 6 weeks before", context: "the 6 weeks before them", earlier: nil)
    }

    /// The long runs of these weeks and of those they stand beside, as `race_readiness` picks
    /// them: 90 minutes moving, no race, no treadmill, the newest 12 of each. Too few of either: none.
    func testing() -> [TrackDay] {
        guard let beside = beside(earlier) else { return [] }
        let races = Set(f.data.races.compactMap(\.activityId))
        func long(_ from: Int, _ to: Int) -> [TrackDay] {
            Array(runs.filter { (from...to).contains($0.day) && ($0.moving ?? 0) >= 90 && !$0.isTreadmill && !races.contains($0.id) }.suffix(12))
        }
        let now = long(start, end), then = long(start - beside.shift, end - beside.shift)
        return min(now.count, then.count) >= OnTrack.holdRuns ? now + then : []
    }

    // MARK: The model

    func model() -> OnTrack {
        let options = earlier, beside = beside(options), days = daysTo
        // Close to a race, fewer hours than one's own usual are what should be there.
        let isTaper = (days ?? .max) <= OnTrack.taper && beside?.earlier == nil
        var all: [Fact] = []
        let kinds = OnTrack.measures(race)
        for kind in OnTrack.Kind.allCases {
            let isNamed = kinds.contains(kind)
            // Hills count for any longer race that has more of them than any one run so far.
            guard isNamed || (isNear && kinds.contains(.longRun) && (kind == .descent || kind == .climb)) else { continue }
            guard let fact = fact(kind, beside: isTaper ? nil : beside, own: beside) else { continue }
            if !isNamed, (fact.covered ?? 1) >= 1 { continue }
            all.append(fact)
        }
        var telling = all.filter { $0.standing == .behind || $0.standing == .ahead || ($0.covered ?? 1) < 1 || $0.isWorthSaying }
        // Down says it for both, unless the race goes up a good deal more than down.
        let isUphill = race.map { ($0.ascentM ?? 0) > 1.25 * ($0.descentM ?? .infinity) } ?? false
        if !isUphill, telling.contains(where: { $0.line.kind == .descent }) { telling.removeAll { $0.line.kind == .climb } }
        func rank(_ x: Fact) -> Int { kinds.firstIndex(of: x.line.kind) ?? kinds.count }
        let sorted = telling.sorted { a, b in
            switch (a.covered.flatMap { $0 < 1 ? $0 : nil }, b.covered.flatMap { $0 < 1 ? $0 : nil }) {
            case let (x?, y?): x != y ? x < y : rank(a) < rank(b)
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil):
                (a.standing == .behind) != (b.standing == .behind) ? a.standing == .behind : rank(a) < rank(b)
            }
        }
        let shown = Array(sorted.prefix(OnTrack.most))
        let same = all.filter { x in x.standing == .same && x.line.kind != .climb && !shown.contains { $0.line.kind == x.line.kind } }.map(\.line.kind.word)
        let isPlanned = all.contains { $0.isPlan }
        let offers = options.map(Self.option)

        var context = "Your last 6 weeks, to \(Dates.day(Dates.day(fromNumber: end), today: f.today))"
        if isPlanned { context += ", beside the plan" }
        if let beside, !isTaper, all.contains(where: { $0.standing != nil && !$0.isPlan }) { context += "\(isPlanned ? " and " : ", beside ")\(beside.context)" }
        var note: String?
        if let race, let days, !isNear {
            note = "\(race.name) is \(OnTrackText.away(days)) away. From \(OnTrack.reach / 7) weeks out, these weeks stand beside an earlier build and what the race asks."
        } else if isTaper {
            note = "Fewer hours are normal in the last 3 weeks before a race, so these weeks are not set beside your own usual."
        }
        return OnTrack(
            title: race.flatMap { r in isNear ? days.map { $0 == 0 ? "\(r.name) is today" : "\(OnTrackText.away($0)) to \(r.name)" } : nil } ?? "Your last 6 weeks",
            raceId: isNear ? race?.id : nil,
            headline: headline(all, shown), context: context + ".", lines: shown.map(\.line),
            same: same.isEmpty || shown.isEmpty ? nil : "About the same: \(same.joined(separator: ", ")).",
            note: note, brief: brief(shown), next: next,
            invite: race == nil ? "Add your next race to see these weeks beside what it asks." : nil,
            offer: isNear && f.choice.isEmpty && beside?.earlier == nil ? offers.first : nil, options: offers,
            chosen: offers.isEmpty ? "" : beside?.earlier?.id ?? OnTrack.ownWeeks, key: key(shown, beside), isForToday: isNear)
    }

    /// How to read the pictures, of what is in them.
    private func key(_ shown: [Fact], _ beside: Beside?) -> String? {
        let drawn = shown.filter { $0.line.picture != nil }
        guard !drawn.isEmpty else { return nil }
        let lined = drawn.filter { !($0.line.picture?.then.isEmpty ?? true) }
        var names: [String] = []
        if lined.contains(where: \.isPlan) { names.append("the plan") }
        if lined.contains(where: { !$0.isPlan }), let beside { names.append(beside.name) }
        var out = ["Bars: your weeks"]
        if !names.isEmpty { out.append("line: \(names.joined(separator: " or "))") }
        if drawn.contains(where: { $0.line.picture?.race != nil }) { out.append("ring: the race") }
        return out.joined(separator: ", ") + "."
    }

    private func brief(_ shown: [Fact]) -> String? {
        for (standing, words) in [(OnTrack.Standing.behind, "Behind"), (.ahead, "Ahead of")] {
            if let most = shown.first(where: { $0.standing == standing }), let name = most.name { return "\(words) \(name) on \(most.line.kind.word)." }
        }
        return nil
    }

    private func headline(_ all: [Fact], _ shown: [Fact]) -> String {
        func said(_ word: String, _ standing: OnTrack.Standing) -> [String] {
            var names: [String] = []
            for x in shown where x.standing == standing { if let n = x.name, !names.contains(n) { names.append(n) } }
            return names.map { n in
                "\(word) \(n) on \(TrendsText.list(shown.filter { $0.standing == standing && $0.name == n }.map(\.line.kind.word), shown: OnTrack.most))."
            }
        }
        let parts = said("Behind", .behind) + said("Ahead of", .ahead)
        if !parts.isEmpty { return parts.joined(separator: " ") }
        if let same = all.first(where: { $0.standing == .same })?.name { return "About the same as \(same)." }
        if let most = shown.first(where: { ($0.covered ?? 1) < 1 }) { return "Furthest from what the race asks: \(most.line.kind.word)." }
        return "No earlier weeks to set these beside yet."
    }

    /// The next run the plan names.
    private var next: String? {
        let ran = Set(runs.filter { $0.day == today }.map(\.day))
        let ahead = f.data.planned.filter { $0.content.plannedOn > f.today || ($0.content.plannedOn == f.today && ran.isEmpty) }
        guard let run = ahead.min(by: { ($0.content.plannedOn, $0.position) < ($1.content.plannedOn, $1.position) }) else { return nil }
        let c = run.content
        return "Next: \(([Dates.day(c.plannedOn, today: f.today), c.title, PlanWeekText.amount(c)] as [String?]).compactMap { $0 }.joined(separator: ", "))."
    }
}
