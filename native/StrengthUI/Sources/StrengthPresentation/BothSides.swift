// "Lifting and running": what the two do to each other, from the person's own
// days. Easy runs after a leg day beside other easy runs, leg lifts after a
// long, hard or hilly run beside other leg lifts, the days before a good
// session beside those before a poor one, and the hours between the two kinds.
// When a difference may be said is `SideBySide`'s. No score, no advice, and a
// day that is not known (no rating, no heart rate, no night) is on neither side.

import Foundation
import StrengthReads

public struct BothSides: Equatable, Sendable {
    /// One question and its comparisons.
    public struct Card: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var about: String
        /// Drawn at once.
        public var shown: [SideComparison]
        /// "No clear difference in sleep and HRV.", over what is behind a tap.
        public var foldedLine: String?
        public var folded: [SideComparison]
        /// One line on what is still needed.
        public var waiting: String?
    }

    public var cards: [Card]
    public var spacing: SideSpacing
    /// Runs that could not be placed, and where the watch's part comes from.
    public var notes: [String]
    /// How the days were sorted, for whoever asks.
    public var counted: [String]

    public static let title = "Lifting and running"
    public static let weeks = 26
    public static let about = "Your last 26 weeks, side by side. It shows what came together, not what caused it."

    static var counted: [String] {
        let hilly = EnduranceText.height(Kinds.hillyMetres)
        return [
            "A leg day is a session with more than 3 working sets for the legs or hips.",
            "A hard run is one you rated 7 or more, one on a track, or one whose average heart rate was nearer your lactate threshold than your aerobic one. A long run is over 90 minutes. A hilly run has \(hilly) or more of climbing or descent.",
            "An easy run is none of these, and at least 20 minutes. A run with neither a rating nor a heart rate to go by is left out, and so is a missing rating or night.",
            "Pace at the same heart rate is every run's pace moved to your middle heart rate. Treadmill, trail and hillier runs are left out of it. A lower heart rate is not always good news: it can also drop in very hard training.",
            "A lift's recent level is the middle of its best sets over the 8 weeks before. A day planned lighter counts as weaker here.",
            "Days are only compared with days of the same four weeks. It takes 8 on each side, over 6 weeks. The bar is the middle day and the shading the middle half.",
            "A difference is put into words only when chance alone would seldom make it. On days dealt out at random, a part of this page would do so about once in 20 times, or less.",
        ]
    }

    /// Reads and works it out away from the main thread; a saved copy first, when asked for one.
    public static func read(_ reads: any BothSidesReads, today: String, timeZone: TimeZone) async -> Cached<BothSides>? {
        guard let got = await reads.bothSides(.ending(today, weeks: weeks)) else { return nil }
        return Cached(value: build(got.value, timeZone: timeZone), fetchedAt: got.fetchedAt, stale: got.stale)
    }

    public static func build(_ d: BothSidesData, timeZone: TimeZone) -> BothSides {
        let days = SideDays(d, timeZone)
        // Four questions of one after the other, then what came before: each group shares one chance of being wrong.
        let runs = days.runsAfterLegs(), legs = [days.legsAfterRuns()], good = days.beforeLifting(), felt = days.beforeRunning()
        let effects = compared(runs + legs), befores = compared(good + felt)
        let cards = [
            card("runs", "Easy runs after a leg day", "On the day itself, after lifting, or the day after.", runs, effects.prefix(runs.count), folds: false),
            card("legs", "Leg lifts after a big run", "The day after a hard, long or hilly run.", legs, effects.suffix(legs.count), folds: false),
            card("good", "Before a good lifting day", "The third of your sessions with the best sets for their recent level, beside the weakest third. Nights and check-ins are against your own usual.",
                 good, befores.prefix(good.count), folds: true),
            card("felt", "Before an easy run that felt easy", "Easy runs you rated below your usual, beside those you rated above it. Nights and check-ins are against your own usual.",
                 felt, befores.suffix(felt.count), folds: true),
        ]
        return BothSides(cards: cards, spacing: days.spacing(), notes: days.notes, counted: counted)
    }

    static func compared(_ drafts: [SideDraft]) -> [SideComparison?] {
        zip(drafts, SideBySide.standing(drafts.map(\.trial))).map { $0.needs == nil ? $0.compared(stands: $1) : nil }
    }

    static func card(_ id: String, _ title: String, _ about: String, _ drafts: [SideDraft], _ said: ArraySlice<SideComparison?>, folds: Bool) -> Card {
        let there = said.compactMap { $0 }, missing = drafts.filter { $0.needs != nil }
        let quiet = folds ? there.filter { $0.verdict == .alike } : []
        // With nothing to compare, what the first one needs is what the card needs.
        let waiting: String? = if there.isEmpty { missing.first?.needs } else if missing.isEmpty { nil } else {
            "Not enough days yet for \(TrendsText.list(missing.map { Self.plain($0.measure.title) }, shown: missing.count))."
        }
        return Card(id: id, title: title, about: about, shown: there.filter { c in !quiet.contains { $0.id == c.id } },
                    foldedLine: quiet.isEmpty ? nil : "No clear difference in \(TrendsText.list(quiet.map { Self.plain($0.title) }, shown: quiet.count)).",
                    folded: quiet, waiting: waiting)
    }

    /// Inside a sentence: "sleep", but "HRV".
    private static func plain(_ title: String) -> String { title.hasPrefix("HRV") ? title : title.prefix(1).lowercased() + title.dropFirst() }
}

/// The hours between a leg day and the big runs round it.
public struct SideSpacing: Equatable, Sendable {
    public static let title = "How you space them"
    public static let weeks = 8
    /// Hours to either side that are drawn.
    static let reach = 72.0
    /// What the app's own plan check asks for (`concurrent.interference`, `concurrent.separation`).
    public static let rule = "The app's plan check looks for about 24 hours between them, and at least 3 on a day with both. The 24 are a coaching habit, not proven."

    public var sentence: String
    public var detail: String?
    /// 0 is three days before the leg day, 1 three days after it.
    public var dots: [DrawnPoint]
    /// The 24 hours on either side.
    public var near: ClosedRange<Double> { (Self.reach - 24) / (2 * Self.reach)...(Self.reach + 24) / (2 * Self.reach) }
    public var spoken: String { [sentence, detail].compactMap { $0 }.joined(separator: " ") }
}

/// The app's own words for a kind of day, in one place.
enum Kinds {
    /// The guardrails' lower body and their floor (`guardrail_check_program`, `maintenance_max_sets`).
    static let legs: Set<String> = ["quadriceps", "hamstrings", "glutes", "calves", "adductors", "abductors"]
    static let legSets = 3
    /// `v_fuel_history`'s long run.
    static let longSeconds = 5_400.0
    /// Nothing in the app says "hilly" yet. About a thousand feet, up or down.
    static let hillyMetres = 300.0
    static let easySeconds = 1_200.0
    static let hardRating = 7
    /// Climb per metre run beyond which a pace says more about the hill.
    static let flat = 0.015

    enum Run { case easy, big, neither, unknown }

    /// The heart rate halfway between the two thresholds; one that is missing
    /// stands at the app's own share of the other (AeT 90% of LTHR).
    static func hardFrom(_ anchors: [RunAnchor]) -> Double? {
        func used(_ name: String) -> Double? { anchors.first { $0.anchor == name && $0.inUse }?.value }
        let aet = used("aet_hr"), lthr = used("lthr")
        guard let low = aet ?? lthr.map({ $0 * 0.9 }), let high = lthr ?? aet.map({ $0 / 0.9 }), low < high else { return nil }
        return (low + high) / 2
    }

    static func of(_ a: Activity, hardFrom: Double?) -> Run {
        let time = a.movingS ?? a.elapsedS
        if a.sport == "track" || (a.perceivedRpe ?? 0) >= hardRating || (time ?? 0) > longSeconds
            || max(a.ascentM ?? 0, a.descentM ?? 0) >= hillyMetres { return .big }
        if let hr = a.avgHr, let hardFrom, hr >= hardFrom { return .big }
        guard let time, a.perceivedRpe != nil || (a.avgHr != nil && hardFrom != nil) else { return .unknown }
        return time >= easySeconds ? .easy : .neither
    }
}

/// Both sides' days, once, on the account's calendar.
struct SideDays {
    struct Run {
        var day: Int
        var start: Date
        var end: Date
        var kind: Kinds.Run
        var of: Activity
    }
    struct Lift {
        var day: Int
        var start: Date
        var end: Date
        var isLegDay: Bool
        /// Best sets against their recent level, in percent: the middle lift's.
        var level: Double?
        var legLevel: Double?
    }

    private(set) var runs: [Run] = []
    private(set) var lifts: [Lift] = []
    private(set) var skiDays: Set<Int> = []
    /// Days the other side is known for: from its first record to its last.
    private var recorded: ClosedRange<Int>?
    private let today: Int
    private let nights: [String: [Int: Double]]
    private let energy: [(day: Int, at: Date, bucket: String, value: Double)]
    private(set) var notes: [String] = []

    init(_ d: BothSidesData, _ zone: TimeZone) {
        today = Dates.dayNumber(d.window.today) ?? 0
        let from = Dates.dayNumber(d.window.since) ?? 0, last = today
        func placed(_ instant: String) -> (day: Int, at: Date)? {
            guard let at = Dates.instant(instant), let day = Dates.dayNumber(Dates.localDate(at, zone)), day >= from, day <= last else { return nil }
            return (day, at)
        }

        // Runs and ski days.
        let hardFrom = Kinds.hardFrom(d.anchors)
        var known: [Int] = []
        for a in d.activities where a.sport != "strength" {
            guard let (day, start) = placed(a.startedAt) else { continue }
            known.append(day)
            if a.sport == "ski" { skiDays.insert(day) }
            guard Sport.isRun(a.sport) else { continue }
            runs.append(Run(day: day, start: start, end: start.addingTimeInterval(a.elapsedS ?? a.movingS ?? 0), kind: Kinds.of(a, hardFrom: hardFrom), of: a))
        }
        runs.sort { $0.start < $1.start }
        if let first = known.min(), let end = known.max() { recorded = first...end }

        // Lifting. A session left open for hours is believed for four of them, as the server does.
        let legs = Set(d.muscles.filter { !Kinds.legs.isDisjoint(with: $0.primary ?? []) }.map(\.id))
        let legSets = d.sets.filter { legs.contains($0.exerciseId) }.reduce(into: [String: Int]()) { $0[$1.sessionId, default: 0] += $1.sets }
        let levels = Self.levels(d.bests.compactMap { b in placed(b.performedAt).map { (b, $0.day) } })
        for s in d.sessions {
            guard let (day, start) = placed(s.startedAt), let end = s.endedAt.flatMap(Dates.instant) else { continue }
            let mine = levels[s.id] ?? [], legLifts = mine.filter { legs.contains($0.exercise) }
            lifts.append(Lift(day: day, start: start, end: min(max(end, start), start.addingTimeInterval(4 * 3_600)), isLegDay: legSets[s.id, default: 0] > Kinds.legSets,
                              level: mine.isEmpty ? nil : SideBySide.median(mine.map(\.percent)), legLevel: legLifts.isEmpty ? nil : SideBySide.median(legLifts.map(\.percent))))
        }
        lifts.sort { $0.start < $1.start }

        // Two watches are never one figure: the one with the most nights speaks.
        var nights: [String: [Int: Double]] = [:], origins: Set<String> = []
        for item in BodyInsights.items {
            let by = Dictionary(grouping: d.nights.filter { WellnessModel.value($0, item) != nil }) { "\($0.source):\($0.origin)" }
            guard let best = by.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) })?.value else { continue }
            origins.insert(Origin.label(origin: best[0].origin, source: best[0].source))
            nights[item] = Dictionary(best.compactMap { n in Dates.dayNumber(n.day).map { ($0, WellnessModel.value(n, item)!) } }, uniquingKeysWith: { a, _ in a })
        }
        self.nights = nights
        energy = d.energy.compactMap { e in
            guard let v = e.energy, let at = Dates.instant(e.recordedAt), let day = Dates.dayNumber(Dates.localDate(at, zone)) else { return nil }
            return (day, at, e.bucket, v)
        }.sorted { $0.at < $1.at }

        origins.formUnion(runs.map { Origin.label(origin: $0.of.origin, source: $0.of.source) })
        let unknown = runs.filter { $0.kind == .unknown }.count
        if unknown > 0 { notes.append("\(TrendsText.count(unknown, "run")) had neither a rating nor a heart rate to go by, so \(unknown == 1 ? "it is" : "they are") left out.") }
        if !origins.isEmpty { notes.append("Runs and nights from \(TrendsText.list(origins.sorted(), shown: origins.count)).") }
    }

    /// By session: each lift's best estimate in percent of the middle of its
    /// sessions in the 8 weeks before, from three of them.
    static func levels(_ bests: [(BestE1rmPoint, Int)]) -> [String: [(exercise: String, percent: Double)]] {
        var out: [String: [(exercise: String, percent: Double)]] = [:]
        for (exercise, rows) in Dictionary(grouping: bests, by: { $0.0.exerciseId }) {
            for (b, day) in rows {
                let before = rows.filter { $0.1 < day && $0.1 >= day - 56 }.map { $0.0.bestE1rmKg }
                guard before.count >= 3 else { continue }
                let level = SideBySide.median(before)
                if level > 0 { out[b.sessionId, default: []].append((exercise, (b.bestE1rmKg / level - 1) * 100)) }
            }
        }
        return out
    }

    // MARK: 1. One after the other

    private func bigRun(on day: Int) -> Bool { runs.contains { $0.day == day && $0.kind == .big } }

    func runsAfterLegs() -> [SideDraft] {
        // Before the first session there is no telling whether legs were trained.
        let first = lifts.first?.day ?? .max
        let easy = runs.filter { $0.kind == .easy && $0.day > first }
        func after(_ r: Run) -> Bool { lifts.contains { $0.isLegDay && ($0.day == r.day - 1 || ($0.day == r.day && $0.start < r.start)) } }
        func points(_ value: (Run) -> Double?) -> [SidePoint] {
            easy.compactMap { r in
                value(r).map { SidePoint(day: r.day, value: $0, isFirst: after(r), isTangled: bigRun(on: r.day - 1) || skiDays.contains(r.day - 1)) }
            }
        }

        // Each pace moved to the middle heart rate, along the line from rest: at
        // rest nobody runs, and in between speed and heart rate rise together.
        let paced = easy.filter { r in
            guard r.of.sport == "run", let m = r.of.distanceM, m > 0, let s = r.of.movingS, s > 0, r.of.avgHr != nil, let up = r.of.ascentM else { return false }
            return up / m <= Kinds.flat
        }
        let middle = SideBySide.median(paced.compactMap(\.of.avgHr))
        // Being ten beats off at rest moves a run by about 1%, so an ordinary 55 will do where nights are missing.
        let rest = nights["resting_hr_bpm"].map { SideBySide.median(Array($0.values)) } ?? 55
        let speeds: (Run) -> Double? = { r in
            guard paced.contains(where: { $0.of.id == r.of.id }), let hr = r.of.avgHr, abs(hr - middle) <= 15, hr > rest + 20 else { return nil }
            return r.of.distanceM! / r.of.movingS! * (middle - rest) / (hr - rest)
        }

        func groups(_ with: String) -> SideGroups {
            SideGroups(opening: "Easy runs after a leg day came with", other: "on other days", first: "After a leg day", second: "Other days", noun: "run",
                       firstNeeded: ("easy run after a leg day\(with)", "easy runs after a leg day\(with)"),
                       secondNeeded: ("easy run on another day\(with)", "easy runs on other days\(with)"),
                       tangle: "came the day after a hard, long or hilly run or a ski day")
        }
        return [
            SideDraft(SideMeasure(id: "pace", title: middle > 0 ? "Pace at \(Int(middle.rounded())) bpm" : "Pace at the same heart rate",
                                  more: "a faster pace at the same heart rate", less: "a slower pace at the same heart rate",
                                  low: "Slower", high: "Faster", text: { EnduranceText.pace($0) ?? "" }), groups(" on flat ground with a heart rate"), points(speeds)),
            SideDraft(SideMeasure(id: "hr", title: "Heart rate", more: "a higher heart rate", less: "a lower heart rate", low: "Lower", high: "Higher",
                                  text: { "\(Int($0.rounded())) bpm" }), groups(" with a heart rate"), points(\.of.avgHr)),
            SideDraft(SideMeasure(id: "felt", title: "How it felt", more: "a higher rating of effort", less: "a lower rating of effort", low: "Easier", high: "Harder",
                                  text: { "RPE \(TrendsText.short($0))" }), groups(" that you rated"), points { $0.of.perceivedRpe.map(Double.init) }),
        ]
    }

    func legsAfterRuns() -> SideDraft {
        let points = lifts.compactMap { l -> SidePoint? in
            let before = l.day - 1
            // The day before has to be known: inside the record, no run that could be either, no skiing.
            guard let level = l.legLevel, let recorded, recorded.contains(before), !skiDays.contains(before),
                  !runs.contains(where: { $0.day == before && $0.kind == .unknown }) else { return nil }
            let isAfter = bigRun(on: before)
            // A big run the same morning is a third kind of day.
            if !isAfter, runs.contains(where: { $0.day == l.day && $0.kind == .big && $0.start < l.start }) { return nil }
            return SidePoint(day: l.day, value: level, isFirst: isAfter, isTangled: lifts.contains { $0.isLegDay && (l.day - 2..<l.day).contains($0.day) })
        }
        return SideDraft(
            SideMeasure(id: "legs", title: "Best sets, against their recent level", more: "stronger best sets", less: "weaker best sets", low: "Weaker", high: "Stronger",
                        text: { Self.off($0, "%", "over", "under", "level") }, long: { Self.off($0, "%", "over their recent level", "under their recent level", "at their recent level") }),
            SideGroups(opening: "Leg lifts the day after a big run came with", other: "on other days", first: "Day after a big run", second: "Other days", noun: "session",
                       firstNeeded: ("leg session the day after a hard, long or hilly run", "leg sessions the day after a hard, long or hilly run"),
                       secondNeeded: ("leg session on another day", "leg sessions on other days"), tangle: "had a leg day in the two days before"),
            points)
    }

    /// "3% under", "25 min more"; `none` when it prints as zero.
    static func off(_ v: Double, _ unit: String, _ over: String, _ under: String, _ none: String) -> String {
        let n = TrendsText.short(abs(v))
        return n == "0" ? none : "\(n)\(unit) \(v > 0 ? over : under)"
    }

    // MARK: 2. What came before

    /// The best and the weakest third of the sessions.
    func beforeLifting() -> [SideDraft] {
        let ranked = lifts.filter { $0.level != nil }.sorted { ($0.level!, $0.start) < ($1.level!, $1.start) }
        let third = ranked.count / 3
        return befores("lift", ranked.suffix(third).map { ($0.day, $0.start) }, ranked.prefix(third).map { ($0.day, $0.start) },
                       SideGroups(opening: "Your best lifting days came with", other: "before your weakest", first: "Best third", second: "Weakest third", noun: "day",
                                  firstNeeded: ("day among your best", "days among your best"), secondNeeded: ("day among your weakest", "days among your weakest")))
    }

    /// Easy runs rated under and over the usual rating of an easy run. By how
    /// they felt and not by pace: faster at a heart rate can also be overreaching.
    func beforeRunning() -> [SideDraft] {
        let rated = runs.filter { $0.kind == .easy && $0.of.perceivedRpe != nil }
        let usual = SideBySide.median(rated.map { Double($0.of.perceivedRpe!) })
        func side(_ isEasier: Bool) -> [(Int, Date)] {
            rated.filter { isEasier ? Double($0.of.perceivedRpe!) < usual : Double($0.of.perceivedRpe!) > usual }.map { ($0.day, $0.start) }
        }
        return befores("run", side(true), side(false),
                       SideGroups(opening: "Easy runs that felt easier than usual came with", other: "before those that felt harder", first: "Felt easier", second: "Felt harder", noun: "run",
                                  firstNeeded: ("easy run rated below your usual", "easy runs rated below your usual"), secondNeeded: ("easy run rated above your usual", "easy runs rated above your usual")))
    }

    private func befores(_ id: String, _ good: [(Int, Date)], _ poor: [(Int, Date)], _ groups: SideGroups) -> [SideDraft] {
        func points(_ value: (Int, Date) -> Double?) -> [SidePoint] {
            good.compactMap { d in value(d.0, d.1).map { SidePoint(day: d.0, value: $0, isFirst: true) } }
                + poor.compactMap { d in value(d.0, d.1).map { SidePoint(day: d.0, value: $0, isFirst: false) } }
        }
        func night(_ item: String, _ scale: Double = 1) -> [SidePoint] { points { day, _ in fromUsual(item, day).map { ($0 * scale).rounded() } } }
        func measure(_ name: String, _ title: String, _ more: String, _ less: String, _ low: String, _ high: String, _ unit: String, _ over: String, _ under: String) -> SideMeasure {
            SideMeasure(id: "\(id)-\(name)", title: title, more: more, less: less, low: low, high: high, text: { Self.off($0, unit, over, under, "as usual") },
                        long: { Self.off($0, unit, "\(over) than usual", "\(under) than usual", "as usual") })
        }
        return [
            SideDraft(measure("sleep", "Sleep", "more sleep the night before", "less sleep the night before", "Less", "More", " min", "more", "less"), groups, night("sleep_h", 60)),
            SideDraft(measure("hrv", "HRV", "a higher HRV the night before", "a lower HRV the night before", "Lower", "Higher", " ms", "higher", "lower"), groups, night("hrv_overnight_ms")),
            SideDraft(measure("hr", "Resting heart rate", "a higher resting heart rate", "a lower resting heart rate", "Lower", "Higher", " bpm", "higher", "lower"), groups, night("resting_hr_bpm")),
            SideDraft(SideMeasure(id: "\(id)-rest", title: "Days since a hard session", more: "more days since the last hard session", less: "fewer days since the last hard session",
                                  low: "Fewer", high: "More", text: { $0 >= 7 ? "7 days or more" : TrendsText.short($0) + ($0 == 1 ? " day" : " days") }), groups, points(sinceHard)),
            SideDraft(measure("energy", "Energy at check-in", "more energy at check-in", "less energy at check-in", "Less", "More", "", "higher", "lower"), groups, points(energyBefore)),
        ]
    }

    /// A night against the middle of the 28 before it, from 14 of them. A night has its morning's date.
    func fromUsual(_ item: String, _ day: Int) -> Double? {
        guard let all = nights[item], let v = all[day] else { return nil }
        let before = (day - 28..<day).compactMap { all[$0] }
        return before.count >= 14 ? v - SideBySide.median(before) : nil
    }

    /// Days since the last leg day, big run or ski day that began before this
    /// one. nil when a run since then may have been hard, or nothing came before.
    func sinceHard(_ day: Int, _ start: Date) -> Double? {
        let last = [lifts.last { $0.isLegDay && $0.start < start }?.day, runs.last { $0.kind == .big && $0.start < start }?.day, skiDays.filter { $0 < day }.max()].compactMap { $0 }.max()
        guard let last, let recorded, recorded.lowerBound <= last, recorded.upperBound >= day - 1,
              !runs.contains(where: { $0.kind == .unknown && $0.start < start && $0.day >= last }) else { return nil }
        return Double(min(7, day - last))
    }

    /// The last answer of the day before the session, against the usual one for that part of the day.
    func energyBefore(_ day: Int, _ start: Date) -> Double? {
        guard let now = energy.last(where: { $0.day == day && $0.at < start }) else { return nil }
        let before = energy.filter { $0.bucket == now.bucket && $0.day < day && $0.day >= day - 28 }.map(\.value)
        return before.count >= 5 ? now.value - SideBySide.median(before) : nil
    }

    // MARK: 3. Hours between

    func spacing() -> SideSpacing {
        let monday = today - ((today + 3) % 7 + 7) % 7, from = monday - 7 * (SideSpacing.weeks - 1)
        let legs = lifts.filter { $0.isLegDay && $0.day >= from }, big = runs.filter { $0.kind == .big && $0.day >= from - 3 }
        let recent = big.filter { $0.day >= from }
        guard !legs.isEmpty, !recent.isEmpty else {
            let missing = legs.isEmpty && recent.isEmpty ? "leg day or hard, long or hilly run" : legs.isEmpty ? "leg day" : "hard, long or hilly run"
            return SideSpacing(sentence: "No \(missing) in the last \(SideSpacing.weeks) weeks, so there is nothing to space.", detail: nil, dots: [])
        }
        // The nearest on each side of every leg day; one that overlaps is 0 hours off.
        var hours: [Double] = [], near = 0
        for l in legs {
            let before = big.last { $0.start <= l.start }.map { -max(0, l.start.timeIntervalSince($0.end)) / 3_600 }
            let after = big.first { $0.start > l.start }.map { max(0, $0.start.timeIntervalSince(l.end)) / 3_600 }
            let mine = [before, after].compactMap { $0 }.filter { abs($0) <= SideSpacing.reach }
            if mine.contains(where: { abs($0) < 24 }) { near += 1 }
            hours += mine
        }
        let both = Set(legs.map(\.day)).intersection(recent.map(\.day)).count
        let sentence = "\(TrendsText.count(legs.count, "leg day")) and \(TrendsText.count(recent.count, "hard, long or hilly run", "hard, long or hilly runs")) in \(SideSpacing.weeks) weeks. "
            + (both == 0 ? "No day had both." : "\(TrendsText.count(both, "day")) had both.")
        let closest = hours.map(abs).min()
        let detail = "\(near) of \(TrendsText.count(legs.count, "leg day")) had such a run within 24 hours."
            + (closest.map { $0 < 1 ? " The closest were less than an hour apart." : " The closest were \(TrendsText.count(Int($0), "hour")) apart." } ?? "")
        let dots = SideDraft.swarm(hours.map { ($0 + SideSpacing.reach) / (2 * SideSpacing.reach) })
        return SideSpacing(sentence: sentence, detail: detail, dots: dots)
    }
}
