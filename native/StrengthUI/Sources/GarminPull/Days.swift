// Calendar days as "YYYY-MM-DD" in UTC, and instants as JavaScript's
// toISOString writes them, which is how the server and the Mac keep both.

import Foundation

enum Days {
    static let length: TimeInterval = 86_400

    static func of(_ date: Date) -> String { String(stamp(date).prefix(10)) }

    static func start(_ day: String) -> Date { instant("\(day)T00:00:00.000Z") ?? .distantPast }

    static func add(_ day: String, _ n: Int) -> String { of(start(day).addingTimeInterval(Double(n) * length)) }

    static func between(_ a: String, _ b: String) -> Int { Int((start(b).timeIntervalSince(start(a)) / length).rounded()) }

    static func stamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func instant(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
    }

    /// Garmin's "2026-01-15 07:00:00", which is UTC without saying so.
    static func garminStart(_ text: String?) -> Date? {
        guard var t = text?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T") else { return nil }
        if t.range(of: #"(Z|[+-]\d{2}:?\d{2})$"#, options: .regularExpression) == nil { t += "Z" }
        // Garmin sometimes adds a fraction: ".0".
        t = t.replacingOccurrences(of: #"\.\d+(?=Z|[+-]\d{2}:?\d{2}$)"#, with: "", options: .regularExpression)
        return instant(t)
    }
}
