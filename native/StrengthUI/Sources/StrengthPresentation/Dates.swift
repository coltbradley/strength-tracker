// Timestamps and calendar days. A calendar day belongs to the user's time
// zone (AGENTS.md, Offline: calendar days), so every function that turns an
// instant into a day takes the zone explicitly; nothing reads the device's.

import Foundation

public enum Dates {
    /// Parses a Postgres/PostgREST timestamptz ("2026-12-03T17:02:00.123456+00:00",
    /// "...Z", with or without fractional seconds). nil when unreadable.
    public static func instant(_ text: String) -> Date? {
        var s = text.replacingOccurrences(of: " ", with: "T")
        var fraction = 0.0
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isASCII, s[end].isNumber { end = s.index(after: end) }
            fraction = Double("0" + s[dot..<end]) ?? 0
            s.removeSubrange(dot..<end)
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        guard let base = f.date(from: s) else { return nil }
        return base.addingTimeInterval(fraction)
    }

    static func gregorian(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    /// The calendar day ("YYYY-MM-DD") an instant falls on in `tz`.
    public static func localDate(_ date: Date, _ tz: TimeZone) -> String {
        let p = gregorian(tz).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// Days since 1970-01-01 for a "YYYY-MM-DD" day, or nil when malformed.
    public static func dayNumber(_ day: String) -> Int? {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        // Calendar.date(from:) is lenient ("2026-02-30" becomes March 2): refuse impossible days.
        let calendar = gregorian(TimeZone(identifier: "UTC")!)
        let components = DateComponents(year: y, month: m, day: d)
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// The "YYYY-MM-DD" day `n` days after 1970-01-01.
    public static func day(fromNumber n: Int) -> String {
        localDate(Date(timeIntervalSince1970: Double(n) * 86_400), TimeZone(identifier: "UTC")!)
    }

    /// The Monday on or before `day`.
    public static func weekStart(_ day: String) -> String? {
        guard let n = dayNumber(day) else { return nil }
        // 1970-01-01 was a Thursday: (n + 3) mod 7 is 0 on Mondays.
        let offset = ((n + 3) % 7 + 7) % 7
        return Self.day(fromNumber: n - offset)
    }

    /// "Wed 3 Dec 2026": `shortDay` for a day that may be in another year.
    public static func longDay(_ day: String) -> String {
        dayNumber(day) == nil ? day : "\(shortDay(day)) \(day.prefix(4))"
    }

    /// "Wed 3 Dec", with the year only where it is not this one: "Wed 3 Dec 2025".
    public static func day(_ day: String, today: String) -> String {
        day.prefix(4) == today.prefix(4) ? shortDay(day) : longDay(day)
    }

    /// "Wed 3 Dec" for a "YYYY-MM-DD" day, in English, independent of locale.
    public static func shortDay(_ day: String) -> String {
        guard let n = dayNumber(day) else { return day }
        let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = day.split(separator: "-")
        let weekday = weekdays[((n + 3) % 7 + 7) % 7]
        guard let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m) else { return day }
        return "\(weekday) \(d) \(months[m - 1])"
    }
}
