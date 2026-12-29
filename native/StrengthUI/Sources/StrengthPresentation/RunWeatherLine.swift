// The weather in words: one line on a run it mattered to, one before a run it
// changes, and nothing at all on a cool, calm day. The sums are the server's
// (`heat_slower`); this file only says them, in the athlete's own pace.

import Foundation
import StrengthCore
import StrengthReads

/// Degrees as this device shows them.
public enum DegreeUnit: Sendable {
    case celsius, fahrenheit

    /// For one test.
    @TaskLocal public static var override: DegreeUnit?

    public static var current: DegreeUnit {
        if let override { return override }
        #if canImport(Darwin)
        // Also the person's own choice in the system settings.
        return UnitTemperature(forLocale: .current) == .fahrenheit ? .fahrenheit : .celsius
        #else
        return .celsius
        #endif
    }

    /// "24 °C", "75 °F".
    public func text(_ celsius: Double) -> String {
        let v = Int((self == .celsius ? celsius : celsius * 9 / 5 + 32).rounded())
        return "\(v < 0 ? "−" : "")\(abs(v)) °\(self == .celsius ? "C" : "F")"
    }
}

/// What heat takes from a run, as a share of its speed: the one way in for every comparison on a device.
public enum RunHeat {
    /// The server's figure where the weather is known, else the watch's thermometer, else nil.
    public static func share(_ cost: RunHeatCost?, watch: Double?) -> Double? { cost?.slower ?? watch.map(byWatch) }
    /// `heat_slower_by_watch`: 0.3% a degree over 18 on the watch, which sits on a warm wrist (vectors/server/run_heat.json).
    static func byWatch(_ degrees: Double) -> Double { 0.003 * max(0, degrees - 18) }
}

/// How this athlete takes heat beside the usual runner, from their own runs.
public struct OwnHeat: Equatable, Sendable {
    /// 1.3: a third more than usual.
    public var times: Double
    /// Its standard error. 0.5 is nothing learned.
    public var error: Double
    public init(times: Double, error: Double) {
        self.times = times
        self.error = error
    }
    /// Enough hot and cool runs to know better than the published figure.
    var isKnown: Bool { error <= 0.3 }
}

public struct RunWeatherLine: Equatable, Sendable {
    /// "24 °C and humid: about 12 s/km slower than on a cool day."
    public var text: String
    /// Under it, once opened.
    public var facts: [Fact]
    public var basis: String

    /// Under 2% of pace nobody would notice, and the figure is not that sure.
    static let least = 0.02
    static let poorAir = 101.0
    /// Hot days in two weeks before they are spoken of: a fifth off the cost.
    static let usedToIt = 4
    public static let missing = "Without one its weather is not known."

    /// nil when conditions did not matter. `speed`: metres a second over the run.
    public static func build(_ c: RunConditions, speed: Double?, own: OwnHeat? = nil) -> RunWeatherLine? {
        let known = own?.isKnown == true ? own : nil, times = min(2, max(0, known?.times ?? 1)), cost = c.slower * times
        let isHot = cost >= least, isPoor = (c.aqi ?? 0) >= poorAir
        guard isHot || isPoor else { return nil }
        let air = c.aqi.map { "\(word($0)) (AQI \(Int($0.rounded())))" }
        var lines: [String] = []
        if isHot { lines.append("\(DegreeUnit.current.text(c.tempC))\(feel(c)): about \(lost(cost, speed)) than on a cool day.") }
        if isPoor, let air { lines.append("Air quality was \(air).") }

        var facts = [Fact(label: "Air", value: DegreeUnit.current.text(c.tempC), detail: c.maxTempC >= c.tempC + 1.5 ? "up to \(DegreeUnit.current.text(c.maxTempC))" : nil),
                     Fact(label: "Dew point", value: DegreeUnit.current.text(c.dewC), detail: c.dewC >= humid ? "humid: sweat dries slowly" : nil)]
        if isHot {
            let off = min(0.5, known?.error ?? 0.5) * c.slower
            facts.append(Fact(label: "What the heat cost", value: "about \(percent(cost))", detail: "between \(percent(max(0, cost - off))) and \(percent(cost + off)) at the same effort"))
            if c.heatDays >= usedToIt { facts.append(Fact(label: "Used to heat", value: "\(c.heatDays) hot days", detail: "in the two weeks before, so it cost less")) }
        }
        if let air { facts.append(Fact(label: "Air quality", value: air, detail: nil)) }
        let whose = !isHot ? "" : known == nil ? "What heat costs is the average of many runners, until your own runs tell more. "
            : "What heat costs is from your own runs, starting from the average of many runners. "
        return RunWeatherLine(text: lines.joined(separator: " "), facts: facts, basis: "\(whose)\(source(c.source))")
    }

    static let humid = 17.0
    private static func feel(_ c: RunConditions) -> String { c.dewC >= humid ? " and humid" : (c.sunWm2 ?? 0) >= 500 ? " in the sun" : "" }

    /// "12 s/km slower"; without a pace, "3% slower".
    private static func lost(_ share: Double, _ speed: Double?) -> String {
        guard let speed, speed > 0.5 else { return "\(percent(share)) slower" }
        let unit = DistanceUnit.current
        return "\(Int((unit.seconds(speed) * share).rounded())) s\(unit.paceSymbol) slower"
    }
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// The US index's own classes, in short.
    static func word(_ aqi: Double) -> String {
        switch aqi {
        case ..<51: "good"
        case ..<101: "moderate"
        case ..<151: "poor"
        case ..<201: "unhealthy"
        default: "very unhealthy"
        }
    }

    /// The licence asks for the name.
    static func source(_ s: String) -> String {
        switch s {
        case "nasa_power": "Weather for the area of the run, not its exact place, from NASA POWER."
        default: "Weather for the area of the run, not its exact place, from Open-Meteo.com."
        }
    }

    /// The figure among the run's others, whatever the day was like.
    public static func fact(_ c: RunConditions) -> Fact {
        Fact(label: "Weather", value: DegreeUnit.current.text(c.tempC), detail: "\((c.rainMm ?? 0) >= 0.5 ? "rain · " : "")\(c.source == "nasa_power" ? "NASA POWER" : "Open-Meteo.com")")
    }
}

/// One line before a planned run.
public enum RunOutlookLine {
    public typealias Reads = ConditionsReads & PlannedRunReads & TrainingWeekReads

    /// What the forecast changes about this run. nil once it is done, and while running is on
    /// hold: there is no hour left to choose. Both are asked only when there is something to say.
    public static func read(_ reads: any Reads, run: PlannedRun, today: String) async -> String? {
        let day = run.content.plannedOn
        // Only of today and tomorrow is anything ever said.
        guard let a = Dates.dayNumber(day), let b = Dates.dayNumber(today), (0...1).contains(a - b),
              let said = text(await reads.runOutlook()?.value ?? [], day: day, today: today) else { return nil }
        if await reads.finishedRun(for: run.id)?.value.activity != nil { return nil }
        if day == today, PlanToday.hold(PlanToday.picture(await reads.picture()), day: day, titles: [run.content.title]) != nil { return nil }
        return said
    }

    /// nil unless the forecast changes something about running on `day`.
    public static func text(_ outlook: [RunOutlook], day: String, today: String) -> String? {
        guard let o = outlook.first(where: { $0.on == day }) else { return nil }
        let isToday = day == today, hour = clock(o.hour)
        if o.kind == "air" {
            // AirNow's advice for sensitive groups, for everyone: a runner breathes many times as much air.
            let aqi = o.aqi ?? 101, what = aqi > 150 ? "run inside" : "keep it short and easy"
            let other = o.otherDayOk ? ", or run \(isToday ? "tomorrow" : "today"), when it is better" : ""
            return "Air quality \(isToday ? "is" : "will be") \(RunWeatherLine.word(aqi)) (AQI \(Int(aqi.rounded()))): \(what)\(other)."
        }
        guard o.kind == "heat" else { return nil }
        let way = o.before.map { "or start by \(clock($0))" } ?? o.after.map { "or start after \(clock($0))" } ?? "not by pace"
        return "Hot at \(hour), \(DegreeUnit.current.text(o.tempC)): run by heart rate, \(way)."
    }

    private static func clock(_ hour: Int) -> String { "\(hour):00" }
}
