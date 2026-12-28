// A number and its unit stay on one line, wherever they are shown.

import Foundation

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
