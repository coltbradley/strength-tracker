// Finding a past session on the Record tab by its title or its day: "upper",
// "22 dec", "tuesday", "december 2025", "2026-12-22". Only over what the
// phone already holds; nothing is asked of the server for a search.

import Foundation

public enum FindSessions {
    /// The weeks with only the sessions that match every word; empty weeks are gone.
    public static func matching(_ query: String, in weeks: [PastWeek]) -> [PastWeek] {
        guard let asked = Asked(query) else { return [] }
        let calendar = Dates.gregorian(TimeZone(identifier: "UTC")!)
        return weeks.compactMap { week in
            var kept = week
            kept.rows = week.rows.filter { asked.matches($0, calendar) }
            return kept.rows.isEmpty ? nil : kept
        }
    }

    private struct Asked {
        var words: [String] = []
        var numbers: [Int] = []

        init?(_ query: String) {
            for w in FindSessions.words(query) {
                if let n = FindSessions.number(w) { numbers.append(n) } else { words.append(w) }
            }
            if words.isEmpty, numbers.isEmpty { return nil }
        }

        func matches(_ row: PastWeek.Row, _ calendar: Calendar) -> Bool {
            let title = FindSessions.words(row.title)
            let p = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(row.day) * 86_400))
            guard let year = p.year, let month = p.month, let day = p.day else { return false }
            let names = [FindSessions.weekdays[((row.day + 3) % 7 + 7) % 7], FindSessions.months[month - 1]]
            // Three letters make it a day: "ma" is still on its way to a word.
            guard words.allSatisfy({ w in title.contains { $0.hasPrefix(w) } || (w.count >= 3 && names.contains { $0.hasPrefix(w) }) || (w == "sept" && month == 9) })
            else { return false }
            if numbers.isEmpty || numbers.allSatisfy({ n in title.contains { FindSessions.number($0) == n } }) { return true }
            // "22 dec 2026", "22/12", "12/22", "2026-12-22"; a number alone is the day, never the month.
            let small = numbers.filter { $0 < 1000 }
            guard numbers.allSatisfy({ $0 < 1000 || $0 == year }) else { return false }
            switch small.count {
            case 0: return true
            case 1: return small[0] == day
            case 2: return small == [day, month] || small == [month, day]
            default: return false
            }
        }
    }

    static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// "22", and "22nd" as it is said.
    static func number(_ word: String) -> Int? {
        for end in ["st", "nd", "rd", "th"] where word.hasSuffix(end) { if let n = Int(word.dropLast(2)) { return n } }
        return Int(word)
    }

    /// Lowercase words without accents or punctuation, as the lifts are searched.
    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }
}
