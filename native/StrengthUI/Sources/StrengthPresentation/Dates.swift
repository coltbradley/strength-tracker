// Timestamps and calendar days. A calendar day belongs to the user's time
// zone (AGENTS.md, Offline: calendar days), so every function that turns an
// instant into a day takes the zone explicitly; nothing reads the device's.

import Foundation

public enum Dates {
    /// Made once and never changed after, so any thread may read with it (as `ISOTime` does).
    nonisolated(unsafe) private static let internet: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Parses a Postgres/PostgREST timestamptz ("2026-12-03T17:02:00.123456+00:00",
    /// "...Z", with or without fractional seconds). nil when unreadable.
    public static func instant(_ text: String) -> Date? {
        if let at = plain(text) { return at }
        var s = text.replacingOccurrences(of: " ", with: "T")
        var fraction = 0.0
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isASCII, s[end].isNumber { end = s.index(after: end) }
            fraction = Double("0" + s[dot..<end]) ?? 0
            s.removeSubrange(dot..<end)
        }
        return internet.date(from: s)?.addingTimeInterval(fraction)
    }

    /// The one shape the server writes, by arithmetic: a list reads thousands,
    /// and the formatter is many times slower. nil for any other shape and
    /// any impossible time, which are the formatter's to judge.
    static func plain(_ text: String) -> Date? {
        let b = Array(text.utf8)
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= b.count else { return nil }
            var n = 0
            for c in b[from..<from + count] {
                guard c >= 48, c <= 57 else { return nil }
                n = n * 10 + Int(c - 48)
            }
            return n
        }
        guard b.count >= 20, b[4] == 45, b[7] == 45, b[10] == 84 || b[10] == 32, b[13] == 58, b[16] == 58,
              let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
              // A 29 February is the formatter's to judge too.
              year >= 1900, (1...12).contains(month), day >= 1, day <= (month == 2 ? 28 : [4, 6, 9, 11].contains(month) ? 30 : 31),
              hour < 24, minute < 60, second < 60 else { return nil }
        var end = 19, fraction = 0.0
        if b[end] == 46 {
            end += 1
            while end < b.count, b[end] >= 48, b[end] <= 57 { end += 1 }
            guard end > 20, let part = Double("0" + String(decoding: b[19..<end], as: UTF8.self)) else { return nil }
            fraction = part
        }
        var offset = 0
        if end == b.count - 1, b[end] == 90 {
            // Z
        } else if end == b.count - 6, b[end] == 43 || b[end] == 45, b[end + 3] == 58,
                  let hours = number(end + 1, 2), let minutes = number(end + 4, 2), hours < 15, minutes < 60 {
            offset = (hours * 3_600 + minutes * 60) * (b[end] == 45 ? -1 : 1)
        } else { return nil }
        // Days since 1970, counting years from March so that a leap day is a year's last.
        let y = month > 2 ? year : year - 1, m = month > 2 ? month - 3 : month + 9
        let days = y * 365 + y / 4 - y / 100 + y / 400 + (m * 153 + 2) / 5 + day - 1 - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3_600 + minute * 60 + second - offset)).addingTimeInterval(fraction)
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

    /// The year, month and day `n` days after 1970-01-01, by arithmetic: a long list asks for thousands.
    static func civil(_ n: Int) -> (year: Int, month: Int, day: Int) {
        // Counted from 1 March of the year 0, so that a leap day is a year's last.
        let z = n + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097, inEra = z - era * 146_097
        let years = (inEra - inEra / 1_460 + inEra / 36_524 - inEra / 146_096) / 365
        let inYear = inEra - (365 * years + years / 4 - years / 100), m = (5 * inYear + 2) / 153
        let month = m < 10 ? m + 3 : m - 9
        return (years + era * 400 + (month <= 2 ? 1 : 0), month, inYear - (153 * m + 2) / 5 + 1)
    }

    /// The day an instant falls on in `tz`, in days since 1970: `localDate` without a calendar.
    static func localDay(_ date: Date, _ tz: TimeZone) -> Int {
        Int(((date.timeIntervalSince1970 + Double(tz.secondsFromGMT(for: date))) / 86_400).rounded(.down))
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
