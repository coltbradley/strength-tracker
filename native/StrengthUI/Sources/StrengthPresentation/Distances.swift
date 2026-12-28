// The one place that turns metres and metres per second into words. Everything
// stored, read and sent stays metric; a screen, a map, a film or a widget asks
// here, always with the unrounded metric value (docs/decisions.md, 2026-12-28).
// `DistanceSweepTests` fails when a unit is written by hand anywhere else.

import Foundation
import StrengthCore

extension DistanceUnit {
    // MARK: which one

    /// For one test, or for work that began in another unit (a film).
    @TaskLocal public static var override: DistanceUnit?

    /// What this device shows. The app sets it from its settings before it
    /// draws anything, and draws every kept page again when it changes. Static
    /// formatters have hundreds of callers, most of them far below a view.
    public static var current: DistanceUnit {
        get { override ?? shared.value }
        set { shared.value = newValue }
    }

    /// Read from any thread: pages and pictures are made off the main one.
    private final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var unit = DistanceUnit.km
        var value: DistanceUnit {
            get { lock.withLock { unit } }
            set { lock.withLock { unit = newValue } }
        }
    }
    private static let shared = Shared()

    // MARK: what it is

    /// Metres in a kilometre or a mile.
    public var metres: Double { self == .km ? 1000 : 1609.344 }
    /// Metres in what heights are given in.
    var heightMetres: Double { self == .km ? 1 : 0.3048 }

    /// "km", "mi".
    public var symbol: String { self == .km ? "km" : "mi" }
    /// "m", "ft".
    public var heightSymbol: String { self == .km ? "m" : "ft" }
    /// "/km", "/mi".
    public var paceSymbol: String { "/" + symbol }
    /// "km/h", "mph".
    public var speedSymbol: String { self == .km ? "km/h" : "mph" }
    /// "metres", "feet".
    var heightWord: String { self == .km ? "metres" : "feet" }
    /// "km", "mile": "From km 4.2".
    var placeWord: String { self == .km ? "km" : "mile" }
    /// "Kilometres", "Miles": the setting's own words.
    public var label: String { self == .km ? "Kilometres" : "Miles" }

    // MARK: numbers for a chart or a tile

    /// Kilometres or miles.
    public func far(_ metres: Double) -> Double { metres / self.metres }
    /// Metres or feet.
    public func high(_ metres: Double) -> Double { metres / heightMetres }
    /// Seconds to the kilometre or the mile.
    public func seconds(_ metresPerSecond: Double) -> Double { metres / metresPerSecond }
    /// km/h or mph.
    public func fast(_ metresPerSecond: Double) -> Double { metresPerSecond * 3600 / metres }
    /// And back.
    func metresPerSecond(_ speed: Double) -> Double { speed * metres / 3600 }

    // MARK: words

    /// "24.6 km", "15.3 mi".
    public func distance(_ metres: Double) -> String { "\(distanceNumber(metres)) \(symbol)" }
    /// "24.6".
    public func distanceNumber(_ metres: Double) -> String { String(format: "%.1f", far(metres)) }
    /// "2,840 km": many of them added up.
    func wholeDistance(_ metres: Double) -> String { "\(EnduranceText.whole(far(metres))) \(symbol)" }
    /// "16 km", "12.25 km": at most `places` decimals and no trailing zeros.
    func trimmedDistance(_ metres: Double, _ places: Int) -> String { "\(PlanImportText.number(far(metres), places)) \(symbol)" }

    /// "1,330 m", "4,364 ft".
    public func height(_ metres: Double) -> String { "\(heightNumber(metres)) \(heightSymbol)" }
    /// "1,330".
    public func heightNumber(_ metres: Double) -> String { EnduranceText.whole(high(metres)) }

    /// "1234 m", "4049 ft": a summit's sign, without the comma.
    func summit(_ metres: Double) -> String { "\(Int(high(metres).rounded())) \(heightSymbol)" }

    /// "100 m", "330 ft": a length that is only about right, so the feet are round as well.
    func about(_ metres: Double) -> String {
        "\(EnduranceText.whole(self == .km ? metres : (high(metres) / 10).rounded() * 10)) \(heightSymbol)"
    }

    /// "6:31 /km" for a speed; nil when standing still.
    public func pace(_ metresPerSecond: Double) -> String? { paceNumber(metresPerSecond).map { "\($0) \(paceSymbol)" } }
    /// "6:31".
    public func paceNumber(_ metresPerSecond: Double) -> String? {
        guard metresPerSecond >= 0.2 else { return nil }
        let s = Int(seconds(metresPerSecond).rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "6:20 /km" for a chart's axis, which counts in seconds to the kilometre or mile.
    public func pace(seconds s: Double) -> String { pace(metres / s) ?? "" }

    /// "57 km/h", "35 mph".
    public func speed(_ metresPerSecond: Double) -> String { "\(EnduranceText.whole(fast(metresPerSecond))) \(speedSymbol)" }

    /// "400 m": a step of a plan. Intervals are run on a track or by the watch
    /// in metres in both, so only from `from` metres on it is a distance like any
    /// other; with miles, so is a step that is just one mile or half of one.
    func step(_ metres: Double, from: Double) -> String {
        guard self == .mi else { return metres < from ? Self.track(metres) : distance(metres) }
        let halves = (far(metres) * 2).rounded()
        if halves > 0, abs(metres - halves * self.metres / 2) <= 1 { return trimmedDistance(metres, 1) }
        return metres < 5000 ? Self.track(metres) : distance(metres)
    }

    /// "400 m", whatever is chosen: what a rep, a race or a step on a track is called.
    public static func track(_ metres: Double) -> String { "\(EnduranceText.whole(metres)) \(DistanceUnit.km.heightSymbol)" }

    /// Millimetres of one step or of its bounce, in what they are drawn in: a
    /// step in metres and a bounce in centimetres, or both in inches. A
    /// difference is centimetres or inches in both.
    func step(shown mm: Double) -> Double { self == .km ? mm / 1000 : mm / 25.4 }
    func bounce(shown mm: Double) -> Double { self == .km ? mm / 10 : mm / 25.4 }
    /// "1.12 m", "44.1 in".
    func stepWord(shown: Double) -> String { self == .km ? String(format: "%.2f m", shown) : String(format: "%.1f in", shown) }
    /// "8.4 cm", "3.3 in".
    func bounceWord(shown: Double) -> String { String(format: "%.1f ", shown) + (self == .km ? "cm" : "in") }
    /// "2 cm", "0.8 in": how much a step changed.
    func stepChange(_ mm: Double) -> String { self == .km ? String(format: "%.0f cm", mm / 10) : String(format: "%.1f in", mm / 25.4) }

    /// The longest run a plan takes, 500 km, as a round number.
    var mostPlanned: String { self == .km ? "500 \(symbol)" : "310 \(symbol)" }

    // MARK: a legend

    /// Four round speeds between five colours, slow to fast, in metres a second.
    var skiSpeeds: (edges: [Double], names: [String]) {
        let e = self == .km ? [15, 30, 45, 60] : [10, 20, 30, 40]
        return (e.map { metresPerSecond(Double($0)) },
                ["under \(e[0]) \(speedSymbol)", "\(e[0]) to \(e[1])", "\(e[1]) to \(e[2])", "\(e[2]) to \(e[3])", "over \(e[3])"])
    }
}

/// In the unit this device shows.
extension EnduranceText {
    /// To hold on to, for work that ends after the setting may have changed.
    public static var unit: DistanceUnit { .current }

    /// "24.6 km", "15.3 mi".
    public static func distance(_ metres: Double) -> String { unit.distance(metres) }
    /// "1,330 m", "4,364 ft".
    public static func height(_ metres: Double) -> String { unit.height(metres) }
    /// "6:31 /km", "10:29 /mi"; nil when standing still.
    public static func pace(_ metresPerSecond: Double) -> String? { unit.pace(metresPerSecond) }
    /// "57 km/h", "35 mph".
    public static func speed(_ metresPerSecond: Double) -> String { unit.speed(metresPerSecond) }
}

/// The shipped map style in feet and miles. The packs on the phone hold metres:
/// contours every 10 m, which cannot be moved, so their labels are the same
/// lines in whole feet; and a trail's length to a tenth of a kilometre.
public enum MapUnits {
    public static func worn(_ style: [String: Any], _ unit: DistanceUnit = .current) -> [String: Any] {
        guard unit != .km, let layers = style["layers"] as? [[String: Any]] else { return style }
        func high(_ tag: String) -> [Any] { ["to-string", ["round", ["/", ["to-number", ["get", tag]], unit.heightMetres] as [Any]] as [Any]] }
        var out = style
        out["layers"] = layers.map { layer -> [String: Any] in
            guard let id = layer["id"] as? String, var layout = layer["layout"] as? [String: Any], let text = layout["text-field"] as? [Any] else { return layer }
            switch id {
            case "contour-height": layout["text-field"] = high("ele")
            case "peak": layout["text-field"] = replaced(text, high("elevation"), " \(unit.heightSymbol)")
            case "leg":
                let tenths: [Any] = ["round", ["*", ["to-number", ["get", "km"]], 10_000 / unit.metres] as [Any]]
                layout["text-field"] = ["concat", ["to-string", ["/", tenths, 10] as [Any]] as [Any], " \(unit.symbol)"] as [Any]
            default: return layer
            }
            var new = layer
            new["layout"] = layout
            return new
        }
        return out
    }

    /// `["to-string", ...]` and the " m" after it, however deep they are.
    private static func replaced(_ part: [Any], _ number: [Any], _ symbol: String) -> [Any] {
        part.map { p -> Any in
            if let p = p as? String { return p == " \(DistanceUnit.km.heightSymbol)" ? symbol : p }
            guard let p = p as? [Any] else { return p }
            return p.first as? String == "to-string" ? number : replaced(p, number, symbol)
        }
    }
}

// MARK: A number and its unit on one line

extension String {
    private static let units: Set<String> = [
        "km", "mi", "m", "ft", "kg", "lb", "h", "min", "s", "ms", "bpm", "W", "g", "g/h", "/km", "/mi", "km/h", "mph", "reps", "sets",
    ]

    /// "13.1 km" with a space no line breaks at. For the eye alone: what is spoken or compared keeps its own spaces.
    public var unbroken: String {
        var out = "", last: Substring = ""
        for (i, word) in split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if i > 0 {
                let isUnit = last.last?.isNumber == true && Self.units.contains(word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)")))
                out += isUnit ? "\u{00A0}" : " "
            }
            out += word
            last = word
        }
        return out
    }
}
