// Finding something done by its words or its day: "upper", "squat", "22 dec",
// "tuesday", "december 2025", "2026-12-22". Only over what the phone already
// holds; nothing is asked of the server for a search.

import Foundation

public enum FindSessions {
    /// Letters or digits were typed: anything else asks for nothing.
    public static func isAsking(_ query: String) -> Bool { query.contains { $0.isLetter || $0.isNumber } }

    struct Asked {
        /// Each as " word", to find the start of one.
        var words: [String] = []
        var numbers: [Int] = []

        /// nil when nothing is asked for.
        init?(_ query: String) {
            for w in FindSessions.words(query) {
                if let n = FindSessions.number(w) { numbers.append(n) } else { words.append(" " + w) }
            }
            if words.isEmpty, numbers.isEmpty { return nil }
        }

        /// `key`: what it goes by, from `FindSessions.key`. `day`: days since 1970.
        func matches(_ key: String, day: Int) -> Bool {
            let unknown = words.filter { !key.contains($0) }
            let unread = numbers.filter { n in !FindSessions.words(key).contains { FindSessions.number($0) == n } }
            if unknown.isEmpty, unread.isEmpty { return true }
            let (year, month, date) = Dates.civil(day)
            let names = [FindSessions.weekdays[((day + 3) % 7 + 7) % 7], FindSessions.months[month - 1]]
            // Three letters make it a day: "ma" is still on its way to a word.
            guard unknown.allSatisfy({ w in w.count >= 4 && names.contains { (" " + $0).hasPrefix(w) } || (w == " sept" && month == 9) }) else { return false }
            if unread.isEmpty { return true }
            // "22 dec 2026", "22/12", "12/22", "2026-12-22"; a number alone is the day, never the month.
            let small = numbers.filter { $0 < 1000 }
            guard numbers.allSatisfy({ $0 < 1000 || $0 == year }) else { return false }
            switch small.count {
            case 0: return true
            case 1: return small[0] == date
            case 2: return small == [date, month] || small == [month, date]
            default: return false
            }
        }
    }

    static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// "22", and "22nd" as it is said.
    static func number(_ word: some StringProtocol) -> Int? {
        for end in ["st", "nd", "rd", "th"] where word.hasSuffix(end) { if let n = Int(word.dropLast(2)) { return n } }
        return Int(word)
    }

    /// Lowercase words without accents or punctuation, as the lifts are searched.
    static func words(_ s: String) -> [String] { SearchWords.key(s).split(separator: " ").map(String.init) }

    /// Those words, each after a space.
    static func key(_ parts: [String]) -> String { " " + SearchWords.key(parts.joined(separator: " ")) }
}
