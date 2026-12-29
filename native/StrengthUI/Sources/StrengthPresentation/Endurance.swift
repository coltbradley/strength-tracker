// The activity list and one activity (ST-179; frames G1 to G3d and M4). Pure:
// the screens print what is decided here. Totals come from the server's views;
// this file only words them. Unknown is said, never printed as zero.

import Foundation
import StrengthCore
import StrengthReads

/// Times and plain numbers. Distances, heights, paces and speeds: Distances.swift.
public enum EnduranceText {
    /// "40:00", "2:40:12".
    public static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "1,330".
    public static func whole(_ value: Double) -> String {
        let n = Int(value.rounded())
        var out = "", digits = String(abs(n))
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits = String(digits.dropLast(3))
        }
        return (n < 0 ? "-" : "") + digits + out
    }

    static func minutes(_ seconds: Int) -> String { "\(Int((Double(seconds) / 60).rounded())) min" }

    static func clock(_ date: Date, _ tz: TimeZone) -> String {
        let p = Dates.gregorian(tz).dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
    }
}

public enum Sport {
    public static func label(_ sport: String) -> String {
        switch sport {
        case "run": "Run"
        case "trail_run": "Trail run"
        case "treadmill_run": "Treadmill run"
        case "track": "Track run"
        case "walk": "Walk"
        case "hike": "Hike"
        case "ski": "Ski day"
        case "strength": "Strength (watch)"
        default: "Other"
        }
    }

    /// One word for a day's strip and its voice. Skiing is never called a run.
    static func noun(_ sport: String) -> String {
        switch sport {
        case "walk", "hike", "ski": sport
        default: isRun(sport) ? "run" : "other"
        }
    }

    /// Its SF Symbol.
    static func symbol(_ sport: String) -> String {
        switch sport {
        case "walk": "figure.walk"
        case "hike": "figure.hiking"
        case "ski": "figure.skiing.downhill"
        case "strength": "figure.strengthtraining.traditional"
        default: isRun(sport) ? "figure.run" : "figure.mixed.cardio"
        }
    }

    static func isIndoor(_ sport: String) -> Bool { sport == "treadmill_run" }
    static func isRun(_ sport: String) -> Bool { ["run", "trail_run", "treadmill_run", "track"].contains(sport) }
    static func isOnFoot(_ sport: String) -> Bool { isRun(sport) || sport == "walk" || sport == "hike" }
}

/// Where a row came from, in words.
public enum Origin {
    public static func label(origin: String?, source: String) -> String {
        switch origin {
        case "garmin_api": "Garmin"
        case "athlete_file": "your file"
        case "manual": "entered by you"
        case "intervals_icu": "intervals.icu"
        case "strava": "Strava"
        default:
            switch source {
            case "garmin": "Garmin"
            case "fit_upload", "archive": "your file"
            case "manual": "entered by you"
            case "intervals_icu": "intervals.icu"
            case "strava": "Strava"
            default: source
            }
        }
    }

    /// "Garmin", or "your file (counts) + Garmin" when more than one source
    /// holds the effort: the copy that counts is named first.
    static func line(_ a: Activity, _ copies: [ActivityCopy]) -> String {
        let own = label(origin: a.origin, source: a.source)
        guard !copies.isEmpty else { return own }
        return ([own + " (counts)"] + copies.map { label(origin: $0.origin, source: $0.source) }).joined(separator: " + ")
    }
}

// MARK: List

public struct ActivityRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var localDate: String
    public var title: String
    public var symbol: String
    /// "40:00 · 7.1 km · ↑35 ↓ unknown". A ski day has its time and descent,
    /// and leaves out what is not known.
    public var facts: String
    /// "RPE 5" or "unrated": an unrated effort is never read as an easy one.
    public var rating: String
    public var source: String
    /// "2 copies" when more than one source holds the effort.
    public var copies: String?
}

public struct ActivityWeek: Identifiable, Equatable, Sendable {
    public var id: String
    /// The server's totals for the whole week, or nil when it has none (a week
    /// with nothing on foot).
    public var summary: String?
    public var rows: [ActivityRow]
}

/// What the list of activities shows.
public enum ActivityKind: String, CaseIterable, Identifiable, Sendable {
    case all = "All", runs = "Runs", ski = "Ski", walks = "Walks"
    public var id: String { rawValue }

    func includes(_ sport: String) -> Bool {
        switch self {
        case .all: true
        case .runs: Sport.isRun(sport)
        case .ski: sport == "ski"
        case .walks: sport == "walk" || sport == "hike"
        }
    }
}

public enum ActivityListModel {
    /// How many to ask for after `asked`: all of several years in two more steps.
    public static func more(than asked: Int) -> Int { asked < 800 ? 800 : asked < reach ? reach : asked + reach }
    /// As far back as the list goes by itself.
    public static let reach = 3_000

    /// One kind only has no totals: the server's are for everything in the week.
    public static func weeks(_ page: ActivityPage, only kind: ActivityKind = .all, timeZone: TimeZone) -> [ActivityWeek] {
        guard kind != .all else { return weeks(of: page, timeZone: timeZone) }
        var some = page
        some.activities.removeAll { !kind.includes($0.sport) }
        some.weeks = []
        return weeks(of: some, timeZone: timeZone)
    }

    private static func weeks(of page: ActivityPage, timeZone: TimeZone) -> [ActivityWeek] {
        let copies = Dictionary(grouping: page.copies, by: \.duplicateOf)
        let totals = Dictionary(page.weeks.map { ($0.weekStart, $0) }, uniquingKeysWith: { a, _ in a })
        var order: [String] = []
        var rows: [String: [ActivityRow]] = [:]
        for a in page.activities {
            guard let started = Dates.instant(a.startedAt) else { continue }
            let day = Dates.localDate(started, timeZone)
            guard let week = Dates.weekStart(day) else { continue }
            if rows[week] == nil { order.append(week) }
            rows[week, default: []].append(row(a, day, copies[a.id] ?? []))
        }
        // The last week of a page that stops part-way is only partly here: its totals would not match its rows.
        let partial = page.hasOlder == true ? order.last : nil
        return order.map { ActivityWeek(id: $0, summary: $0 == partial ? nil : totals[$0].map(summary), rows: rows[$0]!) }
    }

    static func row(_ a: Activity, _ day: String, _ copies: [ActivityCopy]) -> ActivityRow {
        let time = (a.elapsedS ?? a.movingS).map(EnduranceText.duration)
        // The distance of a ski day is half lifts, and reads as if it were run.
        let facts = a.sport == "ski"
            ? [time, SkiDay.short(a)].compactMap { $0 }
            : [time ?? "time unknown", a.distanceM.map(EnduranceText.distance) ?? "distance unknown", elevation(a)]
        return ActivityRow(
            id: a.id, localDate: day, title: title(a), symbol: Sport.symbol(a.sport), facts: facts.joined(separator: " · "),
            rating: a.perceivedRpe.map { "RPE \($0)" } ?? "unrated", source: Origin.line(a, copies),
            copies: copies.isEmpty ? nil : "\(copies.count + 1) copies"
        )
    }

    static func title(_ a: Activity) -> String { title(id: a.id, name: a.name, sport: a.sport) }

    /// What an activity is called wherever it is shown.
    static func title(id: String, name: String?, sport: String) -> String {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GivenNames.current.title(ofActivity: id, name.isEmpty ? Sport.label(sport) : name)
    }

    static func elevation(_ a: Activity) -> String {
        if a.ascentM == nil, a.descentM == nil {
            return Sport.isIndoor(a.sport) ? "no elevation (indoor)" : "elevation unknown"
        }
        let up = a.ascentM.map { "↑\(DistanceUnit.current.heightNumber($0))" } ?? "↑ unknown"
        let down = a.descentM.map { "↓\(EnduranceText.height($0))" } ?? "↓ unknown"
        return "\(up) \(down)"
    }

    /// "4 runs · 1 walk or hike · 5:47:00 · 55.9 km · ↑1,960 m · ↓1,981 m + 1 unknown".
    static func summary(_ w: EnduranceWeek) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? one : many)" }
        func total(_ value: String?, _ missing: Int) -> String? {
            guard let value else { return nil }
            return missing == 0 ? value : "\(value) + \(missing) unknown"
        }
        return [
            count(w.runs, "run", "runs"),
            count(w.activities - w.runs, "walk or hike", "walks or hikes"),
            w.movingS.map(EnduranceText.duration),
            total(w.distanceM.map(EnduranceText.distance), w.withoutDistance),
            total(w.ascentM.map { "↑\(EnduranceText.height($0))" }, w.withoutAscent),
            total(w.descentM.map { "↓\(EnduranceText.height($0))" }, w.withoutDescent),
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: Detail

/// One figure and the line under it that says where it comes from.
public struct Fact: Identifiable, Equatable, Sendable {
    public var id: String { label }
    public var label: String
    public var value: String
    public var detail: String?

    public init(label: String, value: String, detail: String? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
    }
}

public struct LapRow: Identifiable, Equatable, Sendable {
    /// Over the columns. The laps stay the watch's own, whatever unit they are shown in.
    public static var heads: [String] {
        let unit = DistanceUnit.current
        return ["Lap", "Time", unit.symbol, unit.paceSymbol, "bpm", "↑ \(unit.heightSymbol)", "↓ \(unit.heightSymbol)"]
    }


    public var id: Int
    public var time: String
    /// Kilometres or miles, as this device shows them; so are pace and heights.
    public var km: String
    public var pace: String
    public var hr: String
    public var ascent: String
    public var descent: String
}

public struct ChartPoint: Equatable, Sendable, Identifiable {
    /// Seconds since the start.
    public var t: Double
    public var value: Double
    /// Points either side of a gap have different runs, so no line is drawn
    /// across samples the watch never recorded.
    public var run: Int
    public var id: Double { t }
}

public struct ChannelChart: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case heartRate, pace, elevation, power }
    public var kind: Kind
    public var title: String
    public var points: [ChartPoint]
    /// "112 to 168 bpm", or why there is nothing to draw.
    public var caption: String
    public var id: String { kind.rawValue }
}

/// One zone's row: "Zone 2", "126 to 139 bpm", "38:12".
public struct ZoneRow: Identifiable, Equatable, Sendable {
    public var id: Int
    public var label: String
    public var range: String
    public var time: String
    /// The bar's length against the longest zone, 0 to 1. A length, not a score.
    public var fill: Double
}

/// Time in heart-rate zone. No rows is always explained by `lines`, never
/// shown as zeros.
public struct ZoneTimeModel: Equatable, Sendable {
    public var rows: [ZoneRow]
    public var lines: [String]

    static func build(_ z: HRZoneTime?, isRun: Bool) -> ZoneTimeModel {
        func only(_ line: String) -> ZoneTimeModel { ZoneTimeModel(rows: [], lines: [line]) }
        guard let z else { return only("Not in this saved copy. It appears when the activity is next read.") }
        switch z.outcome {
        case "ok": break
        case "no_heart_rate": return only("Not evaluable: no heart rate was recorded through this activity.")
        case "no_anchor": return only("Not evaluable: you have no confirmed top of zone 2 or threshold heart rate to set zones from.")
        case "blocked":
            guard let aet = z.aetBpm, let lthr = z.lthrBpm else { fallthrough }
            return only("Not evaluable. \(tooClose(aet, lthr))")
        default: return only("Not evaluable: zones could not be set from your thresholds.")
        }
        let longest = Double(max(1, z.zones.map(\.seconds).max() ?? 1))
        let rows = z.zones.map { zone in
            ZoneRow(id: zone.zone, label: "Zone \(zone.zone)", range: range(zone),
                    time: EnduranceText.duration(Double(zone.seconds)), fill: Double(zone.seconds) / longest)
        }
        var lines: [String] = []
        if z.uncoveredS > 0 {
            lines.append("\(EnduranceText.duration(Double(z.uncoveredS))) of \(EnduranceText.duration(Double(z.totalS))) had no usable heart rate and is in no zone.")
        }
        lines.append(basis(z, isRun: isRun))
        return ZoneTimeModel(rows: rows, lines: lines)
    }

    static let estimatedLine = "The line between zones 2 and 3 is estimated at 90% of your threshold heart rate until the top of zone 2 is set."
    static let noUpperZones = "There is no zone 4 or 5 until a threshold heart rate is set."
    static func tooClose(_ aet: Int, _ lthr: Int) -> String {
        "Zone 2 would end at \(Int(HeartZone.top(2, Double(aet)))) bpm, too close to your threshold heart rate (\(lthr) bpm) to set zones between them. Check both."
    }

    /// The upper bound belongs to the next zone, so the last beat shown is one below it.
    static func range(_ z: HRZone) -> String {
        guard let high = z.high else { return "\(EnduranceText.whole(z.low)) bpm and up" }
        return z.low <= 0 ? "under \(EnduranceText.whole(high)) bpm" : "\(EnduranceText.whole(z.low)) to \(EnduranceText.whole(high - 1)) bpm"
    }

    static func basis(_ z: HRZoneTime, isRun: Bool) -> String {
        func how(_ method: String?, _ day: String?) -> String {
            let said = RunningZonesModel.how(method, day.map { "\(Dates.shortDay($0)) \($0.prefix(4))" })
            return said.prefix(1).lowercased() + said.dropFirst()
        }
        let anchors = [
            z.aetBpm.map { "top of zone 2 \(Int(HeartZone.top(2, Double($0)))) bpm (\(how(z.aetMethod, z.aetMeasuredOn)))" },
            z.lthrBpm.map { "threshold heart rate \($0) bpm (\(how(z.lthrMethod, z.lthrMeasuredOn)))" },
        ].compactMap { $0 }
        var out = ["In the zones for that day: \(anchors.joined(separator: ", "))."]
        if z.zonesDiffer == true { out.append("They have changed since.") }
        if z.boundaryEstimated == true {
            out.append(estimatedLine)
        }
        if z.lthrBpm == nil { out.append(noUpperZones) }
        if !isRun { out.append("The thresholds are your running ones.") }
        return out.joined(separator: " ")
    }
}

public struct ActivityDetailModel: Equatable, Sendable {
    public var id: String
    public var title: String
    /// "Sat 5 Dec · 07:12 to 09:52 · fenix 7 Pro Solar".
    public var subtitle: String
    public var origin: String
    public var rating: String
    /// Time, distance and, where the source has it, climb: the three under the title.
    public var lead: [Fact] = []
    /// The rest of the figures; none of `lead` again.
    public var facts: [Fact]
    public var charts: [ChannelChart]
    /// The biggest climbs, in the order they were run. Empty when there was
    /// none, or no altitude to tell.
    public var climbs: [Fact] = []
    /// Seconds the shared time axis runs to.
    public var chartEnd: Double
    /// The watch's own; empty where the splits say the same.
    public var laps: [LapRow]
    /// By the kilometre or mile; nil when they cannot be told, or the run is read as a track session.
    public var splits: RunSplits?
    public var zoneTime: ZoneTimeModel
    public var intensity: [Fact]
    public var intensityBasis: String
    public var notes: [Fact]
    public var route: RouteDrawing?
    /// Where on the route the athlete was, by time. Empty when it cannot be told.
    var track: [RouteTrackPoint] = []
    /// Every moment of the route, to drag through; nil without one.
    public var timeline: RouteTimeline?
    /// Under the line when there is one, in its place when there is not.
    public var routeCaption: String
    /// A ski day has a page of its own; nil for every other sport.
    public var ski: SkiDay?
    /// The workout read out of the pace; nil when it does not look like one.
    public var reps: RepSession?
    public var isTrack = false
    /// What the Fuel card is about; nil when it is not a run.
    public var fuel: FuelSubject?
    public var isRun = false
    /// Metres a second over the whole of it, on the move where that is known.
    public var speed: Double?

    /// nil when the activity no longer counts.
    public static func build(_ d: ActivityDetail, timeZone: TimeZone) -> ActivityDetailModel? {
        guard let a = d.activity else { return nil }
        let charts = ActivityCharts.build(d.streams, indoor: Sport.isIndoor(a.sport))
        var route = d.route.flatMap(RouteDrawing.init)
        // The bands and the climbs are a runner's: 5% is where a run feels uphill.
        let skis = a.sport == "ski", profile = GradeProfile(skis ? [] : d.streams, distanceM: a.distanceM)
        if let line = route {
            if skis {
                route?.legs = line.placed(d.skiLegs ?? [])
                // Half of a ski day's kilometres are lifts, so counting them says nothing.
                route?.markers = []
            } else {
                route?.grades = RouteGrades.build(line, profile)
            }
        }
        // Distance and climb are partly lifts on a ski day, so its film counts what was skied.
        let day = Dates.instant(a.startedAt).map { Dates.shortDay(Dates.localDate($0, timeZone)) }
        route?.card = skis ? RunCard(activity: a.id, title: ActivityListModel.title(a), day: day, figures: SkiDay.filmed(a, d))
            : RunCard(activity: a.id, title: ActivityListModel.title(a), day: day, metres: a.distanceM, climbed: a.ascentM)
        var model = ActivityDetailModel(
            id: a.id, title: ActivityListModel.title(a), subtitle: subtitle(a, timeZone),
            origin: "From \(Origin.line(a, d.copies))", rating: rating(a, timeZone),
            lead: lead(a), facts: facts(a, d), charts: charts.charts, chartEnd: charts.end, laps: d.laps.map(lap),
            zoneTime: .build(d.hrZones, isRun: Sport.isRun(a.sport)),
            intensity: intensity(d.domains), intensityBasis: basis(a, d.domains), notes: notes(d),
            route: route, routeCaption: routeCaption(a, route, d.route)
        )
        model.climbs = profile.biggestClimbs()
        model.reps = RepSession.build(d)
        model.isTrack = a.sport == "track"
        if !model.isTrack || model.reps == nil { model.splits = .build(d) }
        if model.splits != nil, RunSplits.replace(d.laps) { model.laps = [] }
        model.fuel = FuelSubject(a)
        model.isRun = Sport.isRun(a.sport)
        if let m = a.distanceM, let s = a.movingS ?? a.elapsedS, s > 0 { model.speed = m / s }
        if skis { model.ski = .build(a, d, route: route, charts: charts.charts) }
        if let route {
            model.track = RouteTrack.build(route, d.streams, distanceM: a.distanceM)
            model.timeline = RouteTimeline(a, d, route: route, charts: charts.charts, timeZone: timeZone)
            model.route?.tints = model.timeline?.tints(grades: route.grades, zones: d.hrZones) ?? [RouteTint(route.grades)].compactMap { $0 }
            model.route?.strands = route.passes()
            let long = Dates.instant(a.startedAt).map { Dates.localDate($0, timeZone) }.map { "\(Dates.shortDay($0)) \($0.prefix(4))" }
            model.route?.picture = RoutePicture(a, day: long, card: route.card?.figures ?? [])
            model.route?.picture?.add(model.timeline, model.splits)
        }
        return model
    }

    static func subtitle(_ a: Activity, _ tz: TimeZone) -> String {
        var parts = [Sport.label(a.sport)]
        if let started = Dates.instant(a.startedAt) {
            parts.append(Dates.shortDay(Dates.localDate(started, tz)))
            let from = EnduranceText.clock(started, tz)
            parts.append(a.elapsedS.map { "\(from) to \(EnduranceText.clock(started.addingTimeInterval($0), tz))" } ?? from)
        }
        if let device = a.sourceDevice, !device.isEmpty { parts.append(device) }
        return parts.joined(separator: " · ")
    }

    /// The rating with the time it was recorded, so a late one reads as late.
    static func rating(_ a: Activity, _ tz: TimeZone) -> String {
        guard let rpe = a.perceivedRpe else { return "Not rated" }
        guard let at = a.rpeRecordedAt.flatMap(Dates.instant) else { return "RPE \(rpe)" }
        let when = "\(Dates.shortDay(Dates.localDate(at, tz))) \(EnduranceText.clock(at, tz))"
        guard let started = Dates.instant(a.startedAt), let elapsed = a.elapsedS else { return "RPE \(rpe) · recorded \(when)" }
        let after = Int((at.timeIntervalSince(started) - elapsed) / 60)
        guard after >= 0 else { return "RPE \(rpe) · recorded \(when)" }
        let gap = after < 60 ? "\(after) min" : after < 48 * 60 ? "\(after / 60) h" : "\(after / 1440) days"
        return "RPE \(rpe) · recorded \(when), \(gap) after"
    }

    static func lead(_ a: Activity) -> [Fact] {
        let indoor = Sport.isIndoor(a.sport)
        var out: [Fact] = []
        let time = a.elapsedS ?? a.movingS
        out.append(Fact(label: "Time", value: time.map(EnduranceText.duration) ?? "unknown",
                        detail: a.elapsedS == nil ? nil : a.movingS.map { "moving \(EnduranceText.duration($0))" }))
        out.append(Fact(label: "Distance", value: a.distanceM.map(EnduranceText.distance) ?? "unknown",
                        detail: indoor && a.distanceM != nil ? "indoor, estimated by the watch" : nil))
        if let up = a.ascentM { out.append(Fact(label: "Ascent", value: "↑\(EnduranceText.height(up))", detail: nil)) }
        return out
    }

    static func facts(_ a: Activity, _ d: ActivityDetail) -> [Fact] {
        let indoor = Sport.isIndoor(a.sport)
        var out: [Fact] = []
        if Sport.isOnFoot(a.sport), let m = a.distanceM, let s = a.movingS ?? a.elapsedS, s > 0, let pace = EnduranceText.pace(m / s) {
            let moving = a.movingS != nil ? "average, moving" : "average, stops included"
            out.append(Fact(label: "Pace", value: pace,
                            detail: indoor ? "\(moving); indoor estimate" : a.sport == "trail_run" ? "\(moving); hills not adjusted for" : moving))
        }
        let hrSource = d.note?.hrSource.flatMap { hrSources[$0] }
        out.append(a.avgHr.map { hr in
            let under = [a.maxHr.map { "max \(EnduranceText.whole($0))" }, hrSource].compactMap { $0 }
            return Fact(label: "Heart rate", value: "\(EnduranceText.whole(hr)) bpm avg", detail: under.isEmpty ? nil : under.joined(separator: " · "))
        } ?? Fact(label: "Heart rate", value: "none", detail: "no heart rate in this activity"))
        if let w = a.avgPowerW {
            out.append(Fact(label: "Power", value: "\(EnduranceText.whole(w)) W avg", detail: powerSource(a.powerSource)))
        }
        // Garmin's own figure and the one from the altitude stream, side by
        // side; neither replaces the other.
        if a.ascentM == nil {
            out.append(climb("Ascent", "↑", nil, d.descent?.computedAscentM, indoor))
        } else if let smoothed = d.descent?.computedAscentM {
            out.append(Fact(label: "Ascent, smoothed", value: "↑\(EnduranceText.height(smoothed))", detail: "worked out from altitude"))
        }
        out.append(climb("Descent", "↓", a.descentM, d.descent?.computedDescentM, indoor))
        return out
    }

    static func climb(_ label: String, _ arrow: String, _ source: Double?, _ computed: Double?, _ indoor: Bool) -> Fact {
        let smoothed = computed.map { "from altitude, smoothed: \(EnduranceText.height($0))" }
        if let source { return Fact(label: label, value: "\(arrow)\(EnduranceText.height(source))", detail: smoothed ?? "as the source measured it") }
        if indoor { return Fact(label: label, value: "not recorded", detail: "indoors; this is not zero") }
        return Fact(label: label, value: "unknown", detail: smoothed ?? "the source has none; this is not zero")
    }

    static func powerSource(_ s: String?) -> String? {
        switch s {
        case "developer": "Stryd or another footpod"
        case "native": "the watch's own estimate"
        default: nil
        }
    }

    static func lap(_ l: ActivityLap) -> LapRow {
        let unit = DistanceUnit.current
        func or(_ v: Double?, _ text: (Double) -> String = EnduranceText.whole) -> String { v.map(text) ?? "–" }
        return LapRow(
            id: l.lapIndex, time: (l.elapsedS ?? l.movingS).map(EnduranceText.duration) ?? "–",
            km: or(l.distanceM, unit.distanceNumber), pace: l.avgSpeedMps.flatMap(unit.paceNumber) ?? "–",
            hr: or(l.avgHr), ascent: or(l.ascentM, unit.heightNumber), descent: or(l.descentM, unit.heightNumber)
        )
    }

    static func intensity(_ d: RunDomainTime?) -> [Fact] {
        guard let d else { return [] }
        // A domain with no boundary has no seconds to show; it is not zero.
        let below = d.lowerBasis != nil, above = d.upperBasis != nil
        var out: [Fact] = []
        out.append(Fact(label: "Moderate", value: below ? EnduranceText.minutes(d.moderateS ?? 0) : "not evaluable", detail: nil))
        out.append(Fact(label: "Heavy", value: below && above ? EnduranceText.minutes(d.heavyS ?? 0) : "not evaluable", detail: nil))
        out.append(Fact(label: "Severe", value: above ? EnduranceText.minutes(d.severeS ?? 0) : "not evaluable", detail: nil))
        if let n = d.notEvaluableS, n >= 30 {
            out.append(Fact(label: "Could not be placed", value: EnduranceText.minutes(n), detail: "never counted as easy"))
        }
        return out
    }

    static func basis(_ a: Activity, _ d: RunDomainTime?) -> String {
        guard Sport.isRun(a.sport) else { return "Read for runs only." }
        guard let d else { return "Read for runs of the last 56 days with recorded samples." }
        let lower = switch d.lowerBasis {
        case "aet_hr": "Lower edge: the top of your zone 2."
        case "lthr_default": "Lower edge: 90% of your threshold heart rate, until the top of zone 2 is set."
        default: "Lower edge: no heart rate or no threshold set."
        }
        let upper = switch d.upperBasis {
        case "power": "Upper edge: power against your critical power."
        case "speed": "Upper edge: speed against your threshold pace."
        case "hr_proxy": "Upper edge: heart rate, a stand-in for critical power or threshold pace."
        default: "Upper edge: no threshold set."
        }
        return "\(lower) \(upper)"
    }

    static let hrSources = ["chest_strap": "chest strap", "wrist": "wrist", "arm_band": "arm band", "none": "no sensor"]
    static let gut = ["no gut trouble", "mild gut trouble", "moderate gut trouble", "severe gut trouble"]

    static func notes(_ d: ActivityDetail) -> [Fact] {
        guard let n = d.note else { return [] }
        var out: [Fact] = []
        let fuel = [
            n.carbsG.map { "\(EnduranceText.whole($0)) g carbs" }, n.carbsGPerH.map { "\(EnduranceText.whole($0)) g/h" },
            n.sodiumMg.map { "sodium \(EnduranceText.whole($0)) mg" }, n.fluidMl.map { "fluid \(EnduranceText.whole($0)) ml" },
            n.giSymptoms.flatMap { gut.indices.contains($0) ? gut[$0] : nil },
        ].compactMap { $0 }
        // A run has its own Fuel card.
        if !fuel.isEmpty, !Sport.isRun(d.activity?.sport ?? "") { out.append(Fact(label: "Fuel", value: fuel.joined(separator: " · "), detail: n.carbsGPerH == nil ? nil : "per hour over moving time")) }
        if let gear = n.gearName {
            let missing = d.gear?.withoutDistance ?? 0
            let far = d.gear?.distanceKm.map { "\(DistanceUnit.current.wholeDistance($0 * 1000)) in total\(missing > 0 ? " + \(missing) of unknown distance" : "")" }
            out.append(Fact(label: "Shoes", value: gear, detail: far))
        }
        if let hr = n.hrSource.flatMap({ hrSources[$0] }) { out.append(Fact(label: "Heart rate from", value: hr, detail: nil)) }
        if let note = n.note { out.append(Fact(label: "Note", value: note, detail: nil)) }
        return out
    }

    static func routeCaption(_ a: Activity, _ drawing: RouteDrawing?, _ route: ActivityRoute?) -> String {
        if drawing != nil, let r = route { return "The first and last \(DistanceUnit.current.about(Double(r.trimRadiusM))) are left off. Only you can see this." }
        if Sport.isIndoor(a.sport) { return "No route: indoors, no GPS." }
        // Hidden, not lost: the server leaves off everything near the start.
        if a.sport == "track" { return "No route: a track lies wholly within the part near the start that is left off." }
        return "No route for this activity.\(a.sport == "run" || a.sport == "trail_run" ? " \(RunWeatherLine.missing)" : "")"
    }
}

// MARK: Charts

enum ActivityCharts {
    /// Enough for a wide window; the full samples stay in the read.
    static let maxPoints = 400

    static func build(_ streams: [ActivityStream], indoor: Bool) -> (charts: [ChannelChart], end: Double) {
        let by = Dictionary(streams.map { ($0.channel, $0) }, uniquingKeysWith: { a, _ in a })
        guard let time = by["time"]?.samples, let end = time.compactMap({ $0 }).max(), end > 0 else { return ([], 0) }
        let charts = ChannelChart.Kind.allCases.map { kind -> ChannelChart in
            let stream = by[channel(kind)]
            // Standing still has no pace; drawn as a gap, not as infinitely slow.
            let floor = kind == .pace ? 0.5 : -.infinity
            let points = stream.map { thin(time, $0.samples, end, floor) } ?? []
            return ChannelChart(kind: kind, title: title(kind), points: points,
                                caption: caption(kind, points, stream?.powerSource, indoor))
        }
        return (charts, end)
    }

    static func channel(_ k: ChannelChart.Kind) -> String {
        switch k {
        case .heartRate: "heart_rate"
        case .pace: "speed"
        case .elevation: "altitude"
        case .power: "power"
        }
    }

    static func title(_ k: ChannelChart.Kind) -> String {
        switch k {
        case .heartRate: "Heart rate"
        case .pace: "Pace"
        case .elevation: "Elevation"
        case .power: "Power"
        }
    }

    /// Means of equal time buckets. An empty bucket ends the line.
    static func thin(_ time: [Double?], _ samples: [Double?], _ end: Double, _ floor: Double) -> [ChartPoint] {
        let recorded = zip(time, samples).reduce(0) { $0 + ($1.0 != nil && $1.1 != nil ? 1 : 0) }
        guard recorded > 0 else { return [] }
        let buckets = max(1, min(maxPoints, time.count))
        var sum = [Double](repeating: 0, count: buckets), n = [Int](repeating: 0, count: buckets)
        // Buckets no sample of any kind falls in (a coarse or uneven stride)
        // are not gaps in this channel.
        var seen = [Bool](repeating: false, count: buckets)
        for (t, v) in zip(time, samples) {
            guard let t, t >= 0 else { continue }
            let b = min(buckets - 1, Int(t / end * Double(buckets)))
            seen[b] = true
            guard let v, v.isFinite, v >= floor else { continue }
            sum[b] += v
            n[b] += 1
        }
        var out: [ChartPoint] = [], run = 0, open = false
        for b in 0..<buckets {
            if n[b] > 0 {
                out.append(ChartPoint(t: (Double(b) + 0.5) * end / Double(buckets), value: sum[b] / Double(n[b]), run: run))
                open = true
            } else if seen[b], open {
                run += 1
                open = false
            }
        }
        return out
    }

    static func caption(_ k: ChannelChart.Kind, _ points: [ChartPoint], _ source: String?, _ indoor: Bool) -> String {
        guard let low = points.map(\.value).min(), let high = points.map(\.value).max() else {
            switch k {
            case .heartRate: return "No heart rate in this activity"
            case .pace: return "No pace in this activity"
            case .elevation: return indoor ? "No elevation indoors" : "No elevation in this activity"
            case .power: return "No power in this activity"
            }
        }
        switch k {
        case .heartRate: return "\(EnduranceText.whole(low)) to \(EnduranceText.whole(high)) bpm"
        case .pace: return "\(EnduranceText.pace(low) ?? "") to \(EnduranceText.pace(high) ?? ""), faster is higher"
        case .elevation: return "\(DistanceUnit.current.heightNumber(low)) to \(EnduranceText.height(high))"
        case .power:
            let range = "\(EnduranceText.whole(low)) to \(EnduranceText.whole(high)) W"
            return ActivityDetailModel.powerSource(source).map { "\(range), \($0)" } ?? range
        }
    }
}

extension ActivityDetailModel {
    /// What every charted channel read at `t`: "1:12:00 · 152 bpm · 7:48 /km · 812 m".
    public func readout(at t: Double) -> String {
        guard chartEnd > 0 else { return "" }
        let near = chartEnd / Double(ActivityCharts.maxPoints) * 2
        let values = charts.compactMap { chart -> String? in
            guard let p = chart.points.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(p.t - t) <= near else { return nil }
            switch chart.kind {
            case .heartRate: return "\(EnduranceText.whole(p.value)) bpm"
            case .pace: return EnduranceText.pace(p.value)
            case .elevation: return EnduranceText.height(p.value)
            case .power: return "\(EnduranceText.whole(p.value)) W"
            }
        }
        return ([EnduranceText.duration(min(max(t, 0), chartEnd))] + values).joined(separator: " · ")
    }
}

// MARK: Route

struct RouteTrackPoint: Equatable, Sendable {
    var t: Double
    var at: RouteDrawing.Point
}

/// Ties the charts' time axis to the drawn line. The stored route has no times
/// (ST-177), so distance run by time `t` (`RunDistance`) is looked up along the line, held to the kilometre
/// markers on both sides. No answer beats a wrong one: a stretch with no marker,
/// across a gap in the GPS or inside the trimmed ends has no point.
enum RouteTrack {
    static func build(_ route: RouteDrawing, _ streams: [ActivityStream], distanceM: Double?) -> [RouteTrackPoint] {
        guard let run = RunDistance(streams, distanceM: distanceM), let end = run.time.compactMap({ $0 }).max(), end > 0 else { return [] }
        let step = end / Double(ActivityCharts.maxPoints)
        var out: [RouteTrackPoint] = []
        for (t, m) in zip(run.time, run.metres) {
            guard let t, let m, out.last.map({ t - $0.t >= step }) ?? true else { continue }
            if let at = route.point(atMetres: m) { out.append(RouteTrackPoint(t: t, at: at)) }
        }
        return out
    }
}

extension ActivityDetailModel {
    /// Where on the route the athlete was at `t`, or nil when it is not known.
    public func routePoint(at t: Double) -> RouteDrawing.Point? {
        let near = chartEnd / Double(ActivityCharts.maxPoints) * 2
        guard let p = track.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(p.t - t) <= near else { return nil }
        return p.at
    }
}

/// The route as lines in a unit square, north up, in true proportion. Any map
/// under it comes from a region already on the device: fetching map tiles would
/// tell a third party where the athlete runs (ST-177).
public struct RouteDrawing: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
    }
    public struct Marker: Equatable, Sendable, Identifiable {
        /// How many kilometres or miles had been run there.
        public var number: Int
        public var at: Point
        public var id: Int { number }
    }

    public let lines: [[Point]]
    /// Metres along its line at every point, so that a place is found without walking there.
    let lengths: [[Double]]
    public var markers: [Marker]
    /// How steep each part was, or nil when it is not known.
    public internal(set) var grades: RouteGrades?
    /// The ways to colour it that this activity has the samples for.
    public internal(set) var tints: [RouteTint] = []
    /// A ski day's runs and lifts, those that can be placed; empty otherwise.
    public internal(set) var legs: [RouteLeg] = []
    /// How ground gone over more than once is drawn; nil when there is none.
    public internal(set) var strands: RouteStrands?
    /// What a film of this run says about it.
    public internal(set) var card: RunCard?
    /// What a still picture of it can say.
    public internal(set) var picture: RoutePicture?
    /// Metres in one unit of the square.
    var metresPerUnit: Double
    /// Every kilometre marker the server gave, in both units, found on the line, in order: metres run, which
    /// line, and metres along it.
    var anchors: [Anchor]
    /// Where the square sits on the earth, for a map drawn under the line.
    private let square: Square

    private struct Square: Equatable, Sendable {
        var west, north, refLon, shrink, size, padX, padY: Double
    }

    /// Degrees. Read only on this device (ST-177).
    public struct Place: Equatable, Sendable {
        public var lat: Double
        public var lon: Double
    }

    /// The place on the earth of a point of this drawing.
    public func place(_ p: Point) -> Place {
        let lon = (p.x * square.size - square.padX + square.west) / square.shrink + square.refLon
        return Place(lat: square.north - (p.y * square.size - square.padY), lon: lon > 180 ? lon - 360 : lon < -180 ? lon + 360 : lon)
    }

    /// The corners of the smallest box holding the whole line.
    public var corners: (southWest: Place, northEast: Place) {
        let all = lines.flatMap { $0 }
        return (place(Point(x: all.map(\.x).min()!, y: all.map(\.y).max()!)), place(Point(x: all.map(\.x).max()!, y: all.map(\.y).min()!)))
    }

    struct Anchor: Equatable, Sendable {
        var metres: Double
        var line: Int
        var along: Double
    }

    init?(_ route: ActivityRoute) {
        let decoded = route.segments.map(Self.decode).filter { $0.count > 1 }
        let all = decoded.flatMap { $0 }
        guard let south = all.map(\.lat).min(), let north = all.map(\.lat).max() else { return nil }
        // Longitudes relative to the first point, so a line over the
        // antimeridian stays short.
        let ref = all[0].lon
        func rel(_ lon: Double) -> Double {
            let d = lon - ref
            return d > 180 ? d - 360 : d < -180 ? d + 360 : d
        }
        let shrink = cos((south + north) / 2 * .pi / 180)
        let xs = all.map { rel($0.lon) * shrink }
        let west = xs.min()!, width = xs.max()! - west, height = north - south
        let size = max(width, height)
        guard size > 0 else { return nil }
        func place(_ lat: Double, _ lon: Double) -> Point {
            Point(x: (rel(lon) * shrink - west + (size - width) / 2) / size, y: (north - lat + (size - height) / 2) / size)
        }
        square = Square(west: west, north: north, refLon: ref, shrink: shrink, size: size,
                        padX: (size - width) / 2, padY: (size - height) / 2)
        lines = decoded.map { $0.map { place($0.lat, $0.lon) } }
        func every(_ count: Int) -> Int { count > 12 ? (count > 60 ? 20 : 5) : 1 }
        markers = route.kmMarkers.compactMap { m in
            guard m.count == 3, let km = Int(exactly: m[0].rounded()), km % every(route.kmMarkers.count) == 0 else { return nil }
            return Marker(number: km, at: place(m[1], m[2]))
        }
        let unitM = size * 6_371_008.8 * .pi / 180
        metresPerUnit = unitM
        lengths = lines.map { line in
            var along = 0.0
            return line.indices.map { i in
                if i > 0 { along += hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y) * unitM }
                return along
            }
        }
        anchors = []
        for m in route.kmMarkers where m.count == 3 {
            if let a = anchor(metres: m[0] * 1000, at: place(m[1], m[2])) { anchors.append(a) }
        }
        let unit = DistanceUnit.current
        if unit != .km, let last = anchors.last {
            // The server marks kilometres only; the others lie between them.
            let most = Int(unit.far(last.metres + 1000)), step = every(most)
            markers = Swift.stride(from: step, through: most, by: step).compactMap { n in
                point(atMetres: Double(n) * unit.metres).map { Marker(number: n, at: $0) }
            }
        }
    }

    /// A route can pass one place twice (out and back, laps), so of the passes
    /// close to the marker the one nearest the distance expected since the last
    /// marker is meant.
    private func anchor(metres: Double, at p: Point) -> Anchor? {
        let last = anchors.last
        var best: (Anchor, off: Double)?
        for (l, line) in lines.enumerated() where l >= last?.line ?? 0 {
            // Across a gap the distance along the line says nothing: the first pass.
            var expected = l == 0 ? metres : 0, slack = Double.infinity
            if let last, l == last.line {
                expected = last.along + metres - last.metres
                slack = (metres - last.metres) * 0.35
            }
            var along = 0.0
            for (a, b) in zip(line, line.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
                defer { along += length * metresPerUnit }
                guard length > 0 else { continue }
                let f = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / (length * length)))
                // The simplified line stays within a few metres of the run.
                guard hypot(a.x + dx * f - p.x, a.y + dy * f - p.y) * metresPerUnit <= 25 else { continue }
                let here = along + length * f * metresPerUnit
                if let last, l == last.line, here <= last.along { continue }
                let off = abs(here - expected)
                // Nobody is further along the line than the distance they ran.
                guard off <= slack, here <= metres * 1.05 else { continue }
                if best == nil || (best!.0.line == l && off < best!.off) {
                    best = (Anchor(metres: metres, line: l, along: here), off)
                }
            }
        }
        return best?.0
    }

    /// Where the line is after `metres` run, or nil when it cannot be told.
    func point(atMetres metres: Double) -> Point? {
        guard let at = position(atMetres: metres), at.along <= lengths[at.line].last ?? 0 else { return nil }
        return point(at.line, at.along)
    }

    /// The first point of a line that is at least so many metres along it, never the very first.
    private func after(_ line: Int, _ along: Double) -> Int {
        var low = 1, high = lengths[line].count - 1
        while low < high {
            let middle = (low + high) / 2
            if lengths[line][middle] < along { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Where a line is after so many metres of its own, held to its ends.
    func point(_ line: Int, _ along: Double) -> Point {
        let i = after(line, along), from = lengths[line][i - 1], long = lengths[line][i] - from
        return Self.between(lines[line][i - 1], lines[line][i], long > 0 ? min(1, max(0, (along - from) / long)) : 0)
    }

    private static func between(_ a: Point, _ b: Point, _ f: Double) -> Point {
        Point(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    /// A line's length in metres.
    func metres(_ line: [Point]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } * metresPerUnit
    }

    /// The part of a line between two distances along it.
    func piece(_ line: Int, _ from: Double, _ to: Double) -> [Point] {
        guard to >= from, from <= lengths[line].last ?? 0, to >= 0 else { return [] }
        var out = [point(line, from)], i = after(line, from)
        while i < lines[line].count, lengths[line][i] < to {
            if lengths[line][i] > from { out.append(lines[line][i]) }
            i += 1
        }
        return out + [point(line, to)]
    }

    /// Which line and how many metres along it, which can be past its end.
    func position(atMetres metres: Double) -> (line: Int, along: Double)? {
        let after = anchors.first { $0.metres >= metres }, before = anchors.last { $0.metres <= metres }
        let line: Int, along: Double
        switch (before, after) {
        case let (b?, a?):
            guard a.line == b.line else { return nil }
            line = a.line
            along = a.metres > b.metres ? b.along + (a.along - b.along) * (metres - b.metres) / (a.metres - b.metres) : b.along
        // Before the first marker and past the last, at most a kilometre from it.
        case let (b?, nil):
            guard metres - b.metres <= 1_050 else { return nil }
            line = b.line
            along = b.along + metres - b.metres
        case let (nil, a?):
            guard a.metres - metres <= 1_050 else { return nil }
            line = a.line
            along = a.along - (a.metres - metres)
        case (nil, nil): return nil
        }
        guard along >= 0 else { return nil }
        return (line, along)
    }

    /// Google's encoded polyline, precision 5 (`encodePolyline` in
    /// supabase/functions/endurance-sync/route.ts writes it). A malformed tail
    /// is dropped.
    static func decode(_ s: String) -> [(lat: Double, lon: Double)] {
        var out: [(lat: Double, lon: Double)] = []
        var bytes = s.utf8.makeIterator()
        func one() -> Int? {
            var shift = 0, result = 0
            while let b = bytes.next() {
                let c = Int(b) - 63
                guard c >= 0, c < 64, shift <= 30 else { return nil }
                result |= (c & 0x1f) << shift
                shift += 5
                if c < 0x20 { return result & 1 == 1 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }
        var lat = 0, lon = 0
        while let dLat = one(), let dLon = one() {
            lat += dLat
            lon += dLon
            out.append((Double(lat) / 1e5, Double(lon) / 1e5))
        }
        return out
    }
}
