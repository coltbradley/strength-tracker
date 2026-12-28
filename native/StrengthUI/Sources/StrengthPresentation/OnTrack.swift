// "Am I on track for my next race?" as a few facts, each beside what it is
// compared with: the plan, the person's own build before an earlier race, or
// their own weeks before these. Pure. No score, no colour, no finish time.
//
// Signal, not noise. Only the lines that matter for the race's kind are
// considered (the server's `coach_goal_lens` measures), and of those only the
// ones that differ from what they are compared with or that the race asks more
// of. At most four, the one furthest from what the race asks first.

import Foundation
import StrengthCore
import StrengthReads

/// How much slower the late part of a long run was than the early part, hills
/// allowed for: the measure behind a run's status (`run_efforts`), so the two
/// never disagree. Only set beside itself here.
public struct OnTrackHold: Hashable, Sendable {
    /// YYYY-MM-DD.
    public var day: String
    /// 4 is four percent slower late; below zero is faster.
    public var slowerLatePct: Double

    public init(day: String, slowerLatePct: Double) {
        self.day = day
        self.slowerLatePct = slowerLatePct
    }
}

public struct OnTrackFacts: Sendable {
    public var data: BuildUpData
    /// The account's day.
    public var today: String
    public var timeZone: TimeZone
    /// 0 = Sunday, as `SettingKeys.weekStartsOn`.
    public var weekStartsOn: Int
    /// The race of the page it stands on. nil: the next one.
    public var raceId: String?
    /// An `OnTrack.Option` id, `OnTrack.ownWeeks`, or "" for the app's own choice.
    public var choice: String
    public var hold: [OnTrackHold]

    public init(data: BuildUpData, today: String, timeZone: TimeZone, weekStartsOn: Int = 1, raceId: String? = nil, choice: String = "",
                hold: [OnTrackHold] = []) {
        self.data = data
        self.today = today
        self.timeZone = timeZone
        self.weekStartsOn = weekStartsOn
        self.raceId = raceId
        self.choice = choice
        self.hold = hold
    }
}

public struct OnTrack: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case longRun, descent, climb, fuel, hold, time, strength

        public var title: String {
            switch self {
            case .longRun: "Longest run"
            case .descent: "Downhill"
            case .climb: "Uphill"
            case .fuel: "Fuel on long runs"
            case .hold: "How well you hold on"
            case .time: "Running time"
            case .strength: "Strength"
            }
        }
        var word: String {
            switch self {
            case .longRun: "long run"
            case .descent: "downhill"
            case .climb: "uphill"
            case .fuel: "fuel"
            case .hold: "holding on"
            case .time: "running time"
            case .strength: "strength"
            }
        }
    }

    public enum Standing: Equatable, Sendable { case behind, same, ahead }

    /// The weeks up to the race: these solid, the ones they are compared with
    /// behind them, what the race asks at the end. Slots run left to right.
    public struct Picture: Equatable, Sendable {
        public struct Bar: Identifiable, Equatable, Sendable {
            public var slot: Int
            public var value: Double
            public var soFar: Bool
            public var id: Int { slot }
        }
        public struct Point: Equatable, Sendable {
            public var slot: Int
            public var value: Double
        }
        public var slots: Int
        public var now: [Bar]
        /// Weeks that follow each other; unknown ones break it.
        public var then: [[Point]]
        public var race: Double?
        public var top: Double
    }

    public struct Line: Identifiable, Equatable, Sendable {
        public var kind: Kind
        public var id: String { kind.rawValue }
        public var title: String { kind.title }
        /// "3 h 10 min, 24.6 km".
        public var now: String
        public var detail: String?
        public var standing: Standing?
        /// "Behind your last build: 4 h 5 min, 31.0 km."
        public var beside: String?
        /// "The race goes down 1,900 m."
        public var ask: String?
        public var picture: Picture?
        public var spoken: String { ([title, now, detail, beside, ask] as [String?]).compactMap { $0 }.map(OnTrackText.closed).joined(separator: " ") }
    }

    /// Something the weeks can be set beside.
    public struct Option: Identifiable, Equatable, Sendable {
        public var id: String
        /// "Old Mill 50, 9 May 2026", "50 km class run, 9 May 2026".
        public var title: String
        /// "Compare with your 50 km class run of 9 May 2026?"
        public var offer: String
    }

    /// "8 weeks to Pine Ridge 50"; without a race, "Your last 6 weeks".
    public var title: String
    public var raceId: String?
    /// The answer, first.
    public var headline: String
    /// What the lines are about: "Your last 6 weeks beside the same weeks before Old Mill 50."
    public var context: String
    public var lines: [Line]
    /// "About the same: strength, running time."
    public var same: String?
    public var note: String?
    /// The one thing Today says of it: where these weeks fall short most, or are ahead. nil: nothing of note.
    public var brief: String?
    /// "Next: Wed 9 Dec, Long run, 2:20."
    public var next: String?
    /// One line, when there is no race to look at.
    public var invite: String?
    /// Shown as a question until one is chosen.
    public var offer: Option?
    public var options: [Option]
    /// The option in use, `ownWeeks`, or "" when there is nothing to choose.
    public var chosen: String
    /// What the picture's line is: "your last build", "the plan". nil: no line in any.
    public var key: String?
    /// Today only has a line for a race that is within reach.
    public var isForToday: Bool

    public static let ownWeeks = "own"
    static let span = 42, weeks = 6, most = 4
    /// One long run moves the middle of them by some 3 points; fewer than this say nothing.
    static let holdRuns = 3
    /// Farther away than this, a build has not begun: own weeks only.
    static let reach = 112
    /// `taper`'s own three weeks: hours come down then, so own weeks say nothing there.
    static let taper = 21

    // MARK: How far apart is "about the same"

    /// Whichever is larger: a share of what it is compared with, or a floor.
    enum Tolerance {
        static func of(_ kind: Kind) -> (share: Double, floor: Double) {
            switch kind {
            // The spike cap's own step.
            case .longRun: (0.10, 10)
            // A watch's climb and descent are that far off between two runs of one trail.
            case .descent, .climb: (0.15, 100)
            // One missed easy run in six weeks is not a different build.
            case .time: (0.10, 15)
            case .strength: (0, 0.5)
            // One gel an hour is about 25 g.
            case .fuel: (0, 10)
            // The status's own bar for a change in it.
            case .hold: (0, 4)
            }
        }
        static func standing(_ now: Double, _ then: Double, _ kind: Kind) -> Standing {
            let t = of(kind), room = max(t.share * then, t.floor)
            return now < then - room ? .behind : now > then + room ? .ahead : .same
        }
    }

    /// What the race's kind is judged by, most telling first. The bands and the
    /// order are `coach_goal_lens` and `coach_state`'s own; what they name and
    /// no read here holds (critical speed, hard minutes) is left out.
    static func measures(_ race: BuildUpRace?) -> [Kind] {
        guard let race else { return [.longRun, .descent, .time, .strength] }
        func near(_ km: Double) -> Bool { race.distanceKm.map { abs($0 - km) <= 0.1 * km } ?? false }
        if near(5) || near(10) { return [.time, .strength] }
        if near(21.0975) { return [.longRun, .time, .strength] }
        if near(42.2) { return [.longRun, .fuel, .hold, .time, .strength] }
        if let km = race.distanceKm, km >= 42.2 { return [.longRun, .descent, .fuel, .hold, .time, .strength] }
        return [.longRun, .time, .strength]
    }
}

/// The words, apart from the arithmetic.
enum OnTrackText {
    /// "45 min", "3 h", "3 h 10 min".
    static func time(_ minutes: Double) -> String {
        let n = Int(minutes.rounded())
        if n < 60 { return "\(n) min" }
        return n % 60 == 0 ? "\(n / 60) h" : "\(n / 60) h \(n % 60) min"
    }

    static func closed(_ s: String) -> String { s.hasSuffix(".") || s.hasSuffix("?") ? s : s + "." }

    static func away(_ days: Int) -> String {
        switch days {
        case ...0: "Today"
        case 1: "1 day"
        case 2..<14: "\(days) days"
        default: "\(days / 7) weeks"
        }
    }

    /// "9 May 2026".
    static func date(_ day: String) -> String {
        Dates.longDay(day).split(separator: " ").dropFirst().joined(separator: " ")
    }

    /// "50 km class run", or its own distance when it is near none.
    static func size(_ metres: Double) -> String {
        for (m, name) in [(21_097.5, "half marathon"), (42_195.0, "marathon")] where abs(metres - m) <= 0.05 * m { return "\(name) distance run" }
        for m in [5_000.0, 10_000, 50_000, 80_000, 100_000, 160_000] where abs(metres - m) <= 0.1 * m {
            return "\(DistanceUnit.current.trimmedDistance(m, 0)) class run"
        }
        return "\(EnduranceText.distance(metres)) run"
    }
}
