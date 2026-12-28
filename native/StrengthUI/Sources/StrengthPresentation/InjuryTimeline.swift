// The injury page: each confirmed injury week by week, under the training load
// of the same weeks. Only what was stored: what was said at check-ins, pain,
// the weekly questionnaire as the server scored it, and red flags on their own.
// No advice, no cause, nothing added up, and a week nobody said anything about
// is said to be that.

import Foundation
import StrengthReads

public struct InjuryTimeline: Equatable, Sendable {
    /// What a week's check-ins said of training; the most serious one speaks.
    public enum Impact: Int, CaseIterable, Comparable, Sendable, Identifiable {
        case unsaid, normal, changed, stopped
        public var id: Int { rawValue }
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        public var label: String {
            switch self {
            case .unsaid: "Nothing said"
            case .normal: "Trained as planned"
            case .changed: "Changed training"
            case .stopped: "Stopped training"
            }
        }
        init(_ stored: String?) {
            switch stored {
            case "none": self = .normal
            case "modified": self = .changed
            case "stopped": self = .stopped
            default: self = .unsaid
            }
        }
    }

    public struct Week: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var impact: Impact
        public var id: Int { monday }
    }

    public struct Episode: Equatable, Sendable, Identifiable {
        public var id: String
        /// "Left calf".
        public var title: String
        /// "Mon 5 Oct to Wed 25 Nov", "Since Mon 5 Oct".
        public var dates: String
        /// Every week of it inside the window.
        public var weeks: [Week]
        /// Newest first: only the weeks something was said in.
        public var rows: [WeekText]
        /// That two versions of the questionnaire were used, where they were.
        public var note: String?
        public var spoken: String
    }

    public struct Bar: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var rated: Double
        public var estimated: Double
        public var id: Int { monday }
    }

    public struct Flag: Equatable, Sendable, Identifiable {
        public var id: String
        /// "Mon 12 Oct · Left calf".
        public var when: String
        /// The questions answered yes.
        public var answers: [String]
    }

    public var axis: WeekAxis
    public var bars: [Bar]
    public var loadTop: Double
    /// Those that touch the window, newest first.
    public var episodes: [Episode]
    /// "Right knee, Mon 4 May to Sun 17 May": the ones before it.
    public var earlier: [WeekText]
    public var flags: [Flag]
    /// The kinds of week that are drawn.
    public var impacts: [Impact]
    public var hasEstimates: Bool
    /// "How this is made". The weekly questions are only told of where an answer to them is shown.
    public var meaning: [String]
    /// Which way a pain number goes, where one is shown.
    public var painScale: String?

    public static let title = "Injuries, week by week"
    public static let empty = "No injuries saved. One you name at a check-in is kept here, week by week."
    public static let none = "No injury in this time."
    public static let loadTitle = "Training load each week, this one so far"
    public static let flagsTitle = "Red flags you reported"
    public static let beside = "Load is here so you can look back. Side by side does not say one caused the other."
    static func meaning(hasScores: Bool) -> [String] { [
        "Each injury has a mark for every week it was open. A week with several check-ins shows the most serious answer.",
        LoadTrendModel.formula + " A week without a bar had none to show.",
        hasScores ? "The weekly questions make a score from 0 to 100, and more is worse. It is counted by the rules of the version you answered, and scores of two versions are not compared." : nil,
        "An injury your coach suggested is only here once you have said it is one.",
    ].compactMap { $0 } }

    /// `all` is what the page's own range asks for.
    public static func build(_ d: InjuryTimelineData, timeZone: TimeZone) -> InjuryTimeline {
        let axis = WeekAxis(d.window), first = axis.mondays.first ?? 0, today = Dates.dayNumber(d.window.today) ?? 0
        func monday(_ day: String) -> Int? { Dates.weekStart(day).flatMap(Dates.dayNumber) }
        func when(_ at: String) -> String? { Dates.instant(at).map { Dates.localDate($0, timeZone) } }
        func dates(_ e: InjuryEpisode) -> String {
            let from = Dates.day(e.openedOn, today: d.window.today)
            return e.closedOn.map { "\(from) to \(Dates.day($0, today: d.window.today))" } ?? "Since \(from)"
        }
        // Once more, whatever was read: only an episode that is listed has anything said about it.
        let known = Dictionary(d.episodes.map { ($0.id, name($0)) }, uniquingKeysWith: { a, _ in a })
        let (inside, before) = d.episodes.reduce(into: ([InjuryEpisode](), [InjuryEpisode]())) { all, e in
            if (e.closedOn.flatMap(Dates.dayNumber) ?? today) >= first { all.0.append(e) } else { all.1.append(e) }
        }
        let shown = Set(inside.map(\.id))
        let hasScores = d.scores.contains { s in shown.contains(s.episodeId) && (monday(s.recallEnd).map(axis.mondays.contains) ?? false) }
        let hasPain = d.pains.contains { p in shown.contains(p.episodeId) && (when(p.capturedAt).flatMap(monday).map(axis.mondays.contains) ?? false) }
        let episodes = inside.map { e -> Episode in
            let from = monday(e.openedOn) ?? first, to = e.closedOn.flatMap(monday) ?? axis.mondays.last ?? first
            let said = Dictionary(grouping: d.checkins.filter { $0.episodeId == e.id }) { monday($0.localDate) ?? 0 }
            let scored = Dictionary(grouping: d.scores.filter { $0.episodeId == e.id }) { monday($0.recallEnd) ?? 0 }
            let pains = Dictionary(grouping: d.pains.filter { $0.episodeId == e.id }) { when($0.capturedAt).flatMap(monday) ?? 0 }
            func worst(_ w: Int) -> Impact { said[w]?.map { Impact($0.impact) }.max() ?? .unsaid }
            let versions = Set(d.scores.filter { $0.episodeId == e.id }.map(\.instrument))
            let rows = axis.mondays.reversed().compactMap { w -> WeekText? in
                var parts: [String] = []
                if let c = said[w] {
                    let i = worst(w), n = c.filter { Impact($0.impact) == i }.count
                    if i != .unsaid { parts.append(i == .normal || c.count == 1 ? i.label : "\(i.label) at \(n) of \(c.count) check-ins") }
                }
                if let p = pains[w]?.map(\.pain).max() { parts.append("worst pain \(p) of 10") }
                // The latest of a week speaks for it, as on the server.
                if let s = scored[w]?.max(by: { $0.recallEnd < $1.recallEnd }) {
                    parts.append("weekly questions \(s.severity) of 100" + (versions.count > 1 ? " (\(version(s.instrument)))" : ""))
                }
                guard let head = parts.first else { return nil }
                parts[0] = head.prefix(1).uppercased() + head.dropFirst()
                return WeekText(monday: w, title: TrendsText.week(w, partialTo: w == axis.mondays.last ? d.window.today : nil), text: parts.joined(separator: ", "))
            }
            let weeks = axis.mondays.filter { $0 >= from && $0 <= to }.map { Week(monday: $0, impact: worst($0)) }
            let counts = Impact.allCases.reversed().compactMap { i -> String? in
                let n = weeks.filter { $0.impact == i }.count
                return n == 0 ? nil : "\(i.label.lowercased()) in \(TrendsText.count(n, "week"))"
            }
            return Episode(id: e.id, title: name(e), dates: dates(e), weeks: weeks, rows: rows,
                           note: versions.count > 1 ? "Two versions of the weekly questions were used here. Their scores are not compared." : nil,
                           spoken: "\(name(e)), \(dates(e)): \(counts.joined(separator: ", ")).")
        }
        let bars = d.load.compactMap { w in monday(w.weekStart).map { Bar(monday: $0, rated: w.loadAu ?? 0, estimated: w.loadAuEst ?? 0) } }
            .filter { axis.mondays.contains($0.monday) && $0.rated + $0.estimated > 0 }
        let flags = d.flags.compactMap { f -> Flag? in
            guard f.episodeId.map({ known[$0] != nil }) ?? true, let day = when(f.reportedAt), day >= d.window.since else { return nil }
            return Flag(id: f.id, when: [Dates.day(day, today: d.window.today), f.episodeId.flatMap { known[$0] }].compactMap { $0 }.joined(separator: " · "), answers: answers(f))
        }
        let drawn = Set(episodes.flatMap(\.weeks).map(\.impact))
        return InjuryTimeline(axis: axis, bars: bars, loadTop: max(1, bars.map { $0.rated + $0.estimated }.max() ?? 1), episodes: episodes,
                              earlier: before.enumerated().map { WeekText(monday: $0, title: name($1), text: dates($1)) },
                              flags: flags, impacts: Impact.allCases.filter(drawn.contains), hasEstimates: bars.contains { $0.estimated > 0 }, meaning: meaning(hasScores: hasScores),
                              painScale: hasPain ? "Pain is as you gave it: 0 is no pain, 10 is the worst pain." : nil)
    }

    /// "Open injury: Left calf, since Mon 5 Oct", for the top of Body; nil when none is.
    public static func open(_ d: InjuryTimelineData) -> String? {
        let open = d.episodes.filter { $0.closedOn == nil }.sorted { $0.openedOn > $1.openedOn }
        guard !open.isEmpty else { return nil }
        return "Open \(open.count == 1 ? "injury" : "injuries"): "
            + open.map { "\(name($0)), since \(Dates.day($0.openedOn, today: d.window.today))" }.joined(separator: "; ")
    }

    static func name(_ e: InjuryEpisode) -> String {
        let region = e.bodyRegion.trimmingCharacters(in: .whitespaces)
        switch e.side {
        case "left": return "Left \(region.lowercased())"
        case "right": return "Right \(region.lowercased())"
        case "bilateral": return "\(region), both sides"
        default: return region
        }
    }

    private static func version(_ instrument: String) -> String {
        switch instrument {
        case "ostrc_o1": "OSTRC-O, first version"
        case "ostrc_o2": "OSTRC-O2"
        case "ostrc_h2": "OSTRC-H2"
        default: instrument
        }
    }

    /// The questions of `health_instrument_catalogue()`, as statements.
    private static func answers(_ f: InjuryFlag) -> [String] {
        [(f.focalBoneTenderness, "One spot on the bone was sore to press"), (f.nightOrRestPain, "It hurt at night or at rest"),
         (f.painOnSingleLegHop, "It hurt to hop on that leg"), (f.painInDailyActivity, "It hurt in daily life, such as walking"),
         (f.painEarlierInRun, "It started earlier in each run than before")].filter(\.0).map(\.1)
    }
}
