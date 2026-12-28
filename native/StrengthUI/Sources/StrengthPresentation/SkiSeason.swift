// A winter of ski days: how far down, how many runs and lifts, the top speed
// and its day, and every day in it. Facts and counts only: no score, no ratio.
// A day whose figure is not known is in the list and counted as unknown beside
// each total, never added in as zero.

import Foundation
import StrengthCore
import StrengthReads

/// Which winter a day belongs to. A season starts with autumn: 1 September
/// north of the equator, 1 March south of it (docs/decisions.md, 2026-12-27
/// "A ski season starts with autumn").
public struct SkiWinter: Hashable, Sendable {
    public var isSouthern: Bool
    /// The year it starts in.
    public var year: Int

    /// `day` is the account's own "YYYY-MM-DD". Where the day was skied is not
    /// always known; then June to October is a southern winter, which is when
    /// the south has snow and most of the north has none.
    init?(day: String, isSouthern: Bool?) {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard Dates.dayNumber(day) != nil, parts.count == 3 else { return nil }
        let month = parts[1], south = isSouthern ?? (6...10).contains(month)
        self.isSouthern = south
        year = month >= (south ? 3 : 9) ? parts[0] : parts[0] - 1
    }

    public var id: String { "\(isSouthern ? "south" : "north")-\(year)" }

    /// "2026/27", or "2026 southern winter".
    public var title: String { isSouthern ? "\(year) southern winter" : "\(year)/\(String(format: "%02d", (year + 1) % 100))" }

    /// "1 Sep 2026 to 31 Aug 2027".
    public var dates: String {
        guard isSouthern else { return "1 Sep \(year) to 31 Aug \(year + 1)" }
        let last = Dates.dayNumber("\(year + 1)-03-01").map { Dates.day(fromNumber: $0 - 1).suffix(2) } ?? "28"
        return "1 Mar \(year) to \(last) Feb \(year + 1)"
    }
}

/// One day in the season's list. It opens the day's own page.
public struct SkiSeasonDay: Identifiable, Equatable, Sendable {
    /// The activity's id.
    public var id: String
    /// "Sat 28 Nov 2026".
    public var date: String
    public var title: String
    /// "↓2,280 m", "↑900 m ↓910 m" for a touring day, or "↓ unknown".
    public var height: String
    /// "6 runs · 5 lifts · top 63 km/h", or "runs and lifts unknown".
    public var detail: String
    public var spoken: String
}

public struct SkiSeason: Identifiable, Equatable, Sendable {
    /// The fastest run, or the day with the most descent, and where to see it.
    public struct Top: Equatable, Sendable {
        /// "63 km/h", "2,840 m down".
        public var value: String
        /// "Sat 28 Nov 2026".
        public var date: String
        /// "from 3 of 4 days, 1 unknown"; nil when every day's is known.
        public var coverage: String?
        public var activityId: String
    }

    public var winter: SkiWinter
    /// "4 ski days", or "4 ski days in 5 recordings".
    public var count: String
    /// Descent, or climb first when most days were tours.
    public var headlines: [Fact]
    public var facts: [Fact]
    /// nil when no day's speed is known.
    public var top: Top?
    /// The day with the most descent; nil with one day, or where it is not known.
    public var best: Top?
    /// Newest first.
    public var days: [SkiSeasonDay]
    /// The runs found on the days where somebody looked.
    var runs: Int
    /// "day", or "recording" where one day holds two.
    var noun: String

    public var id: String { winter.id }

    /// Newest first; a season without a ski day is not one.
    public static func build(_ records: [SkiDayRecord], timeZone: TimeZone) -> [SkiSeason] {
        var winters: [SkiWinter: [(day: String, activity: Activity)]] = [:]
        for r in records where r.activity.sport == "ski" {
            guard let started = Dates.instant(r.activity.startedAt) else { continue }
            let day = Dates.localDate(started, timeZone)
            guard let winter = SkiWinter(day: day, isSouthern: r.isSouthern) else { continue }
            winters[winter, default: []].append((day, r.activity))
        }
        func order(_ a: (day: String, activity: Activity), _ b: (day: String, activity: Activity)) -> Bool {
            (a.day, a.activity.startedAt, a.activity.id) > (b.day, b.activity.startedAt, b.activity.id)
        }
        return winters.map { ($0.key, $0.value.sorted(by: order)) }
            .sorted { ($0.1[0].day, $0.0.id) > ($1.1[0].day, $1.0.id) }
            .map { SkiSeason($0.0, $0.1) }
    }

    private init(_ winter: SkiWinter, _ all: [(day: String, activity: Activity)]) {
        let activities = all.map(\.activity), days = Set(all.map(\.day)).count
        // One day can hold two recordings, and a figure can be missing from one of them.
        let noun = days == all.count ? "day" : "recording"

        /// How much of the season a figure covers; nil when it is all of it.
        func coverage(_ known: Int) -> String? {
            known == all.count ? nil : "from \(known) of \(all.count) \(noun)s, \(all.count - known) unknown"
        }
        func total(_ label: String, _ values: [Double?], _ text: (Double) -> String = EnduranceText.whole) -> Fact {
            let known = values.compactMap { $0 }
            return Fact(label: label, value: known.isEmpty ? "Unknown" : text(known.reduce(0, +)),
                        detail: known.isEmpty ? nil : coverage(known.count))
        }

        let down = total("Total descent", activities.map(SkiDay.down), EnduranceText.height)
        let climbs = activities.map(Self.climbed), tours = activities.filter(SkiDay.isTouring).count
        let touring = tours * 2 > all.count
        let up = tours > 0 || climbs.contains { ($0 ?? 0) > 0 }
            ? total(touring ? "Total climb" : "Climbed without a lift", climbs, EnduranceText.height) : nil

        self.winter = winter
        self.noun = noun
        count = "\(days) ski \(days == 1 ? "day" : "days")" + (days == all.count ? "" : " in \(all.count) recordings")
        headlines = touring ? [up, down].compactMap { $0 } : [down]
        facts = [
            total("Runs found", activities.map { $0.ski?.runs.map(Double.init) }),
            total("Lifts", activities.map { $0.ski?.lifts.map(Double.init) }),
            touring ? nil : up,
        ].compactMap { $0 }
        runs = activities.compactMap { $0.ski?.runs }.reduce(0, +)

        let speeds = all.compactMap { d in d.activity.ski?.maxSpeedMps.map { (d, $0) } }
        // Of two alike, the first time it was reached.
        top = speeds.reversed().max { $0.1 < $1.1 }.map { d, speed in
            Top(value: EnduranceText.speed(speed), date: Dates.longDay(d.day), coverage: coverage(speeds.count), activityId: d.activity.id)
        }
        let downs = all.compactMap { d in SkiDay.down(d.activity).map { (d, $0) } }
        best = downs.count < 2 ? nil : downs.reversed().max { $0.1 < $1.1 }.map { d, metres in
            Top(value: "\(EnduranceText.height(metres)) down", date: Dates.longDay(d.day), coverage: coverage(downs.count), activityId: d.activity.id)
        }
        self.days = all.map { Self.row($0.day, $0.activity) }
    }

    /// Metres climbed without a lift. 0 only where somebody looked and there was no climb.
    private static func climbed(_ a: Activity) -> Double? {
        if SkiDay.isTouring(a) { return SkiDay.up(a) }
        return a.ski?.climbs == 0 ? 0 : a.ski?.ascentM
    }

    private static func row(_ day: String, _ a: Activity) -> SkiSeasonDay {
        func some(_ n: Int?, _ one: String) -> String? { n.flatMap { $0 == 0 ? nil : "\($0) \(one)\($0 == 1 ? "" : "s")" } }
        let runs = a.ski?.runs.map { $0 == 0 ? "no runs found" : "\($0) \($0 == 1 ? "run" : "runs")" }
        let detail = [runs ?? "runs and lifts unknown", some(a.ski?.lifts, "lift"), some(a.ski?.climbs, "climb"),
                      a.ski?.maxSpeedMps.map { "top \(EnduranceText.speed($0))" }].compactMap { $0 }
        func metres(_ value: Double?, _ way: String) -> String { value.map { "\(EnduranceText.height($0)) \(way)" } ?? "\(DistanceUnit.current.heightWord) \(way) unknown" }
        let title = ActivityListModel.title(a), date = Dates.longDay(day)
        let height = (SkiDay.isTouring(a) ? [metres(SkiDay.up(a), "up")] : []) + [metres(SkiDay.down(a), "down")]
        return SkiSeasonDay(id: a.id, date: date, title: title, height: SkiDay.short(a) ?? "↓ unknown", detail: detail.joined(separator: " · "),
                            spoken: ([title, date] + height + detail).joined(separator: ", "))
    }
}
