// Matching an exercise by what someone actually types: a port of
// pwa/src/lib/fuzzy.ts, held to it by vectors/fuzzy.json. "rdl" finds
// Romanian Deadlift, "bulg split" finds Barbell Bulgarian Split Squat, and one
// typo is forgiven. Why each tier exists is written there.
//
// Text is compared as UTF-16 code units, as JavaScript does.

import Foundation

public enum Fuzzy {
    typealias Units = [UInt16]

    static func lower(_ s: String) -> Units { Array(s.lowercased().utf16) }

    /// JavaScript's `trim()`: whitespace, line ends and the byte-order mark.
    static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.subtracting(["\u{85}", "\u{200B}"]).union(["\u{FEFF}"]))
    }

    /// Words, lowercased, everything but a-z and 0-9 dropped.
    static func words(_ s: String) -> [Units] {
        lower(s).split { !((97...122).contains($0) || (48...57).contains($0)) }.map(Array.init)
    }

    /// A name or a query taken apart once, for a list searched at every letter typed.
    public struct Prepared: Sendable {
        let full: Units
        let words: [Units]
        public init(name: String) { (full, words) = (lower(name), Fuzzy.words(name)) }
        public init(query: String) { (full, words) = (lower(trimmed(query)), Fuzzy.words(query)) }
    }

    /// Higher is better; 0 means no match.
    public static func score(_ name: String, _ query: String) -> Int { score(Prepared(name: name), Prepared(query: query)) }

    public static func score(_ name: Prepared, _ query: Prepared) -> Int {
        let q = query.full
        if q.isEmpty { return 1 }
        let full = name.full
        let nameWords = name.words
        let queryWords = query.words

        if full == q { return 1000 }
        if full.starts(with: q) { return 900 - full.count }
        if nameWords.contains(where: { $0.starts(with: q) }) { return 800 - full.count }
        if contains(full, q) { return 700 - full.count }

        // A query with no a-z or 0-9 in it matches literally or not at all.
        if queryWords.isEmpty { return 0 }

        let initials = nameWords.map { $0[0] }
        if initials == q { return 650 }
        if initials.starts(with: q) { return 600 - full.count }

        if (2...5).contains(q.count), nameWords.contains(where: { $0[0] == q[0] }),
           isSubsequence(nameWords.flatMap { $0 }, q) {
            return 550 - full.count
        }
        if queryWords.count > 1,
           queryWords.allSatisfy({ w in nameWords.contains { $0.starts(with: w) } }) {
            return 500 - full.count
        }
        let oneTypo = queryWords.allSatisfy { w in
            nameWords.contains { w.count < 4 ? $0.starts(with: w) : withinOneEdit($0, w) }
        }
        return oneTypo ? 300 - full.count : 0
    }

    /// By relevance, non-matches dropped, ties in their own order.
    public static func rank<T>(_ items: [T], _ query: String, name: (T) -> String) -> [T] {
        rank(items, query) { Prepared(name: name($0)) }
    }

    public static func rank<T>(_ items: [T], _ query: String, prepared: (T) -> Prepared) -> [T] {
        if trimmed(query).isEmpty { return items }
        let asked = Prepared(query: query)
        let scored: [(offset: Int, item: T, score: Int)] = items.enumerated().compactMap { i, item in
            let s = score(prepared(item), asked)
            return s > 0 ? (offset: i, item: item, score: s) : nil
        }
        let ordered = scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.offset < b.offset
        }
        return ordered.map { $0.item }
    }

    static func contains(_ hay: Units, _ needle: Units) -> Bool {
        guard hay.count >= needle.count else { return false }
        return (0...(hay.count - needle.count)).contains { hay[$0...].starts(with: needle) }
    }

    static func isSubsequence(_ hay: Units, _ q: Units) -> Bool {
        var i = 0
        for c in hay {
            if c == q[i] { i += 1 }
            if i == q.count { return true }
        }
        return false
    }

    /// Is `b` one edit from a prefix of `a`?
    static func withinOneEdit(_ a: Units, _ b: Units) -> Bool {
        if a.starts(with: b) { return true }
        if abs(a.count - b.count) > 1, !a.starts(with: b.dropLast()) { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                i += 1
                j += 1
                continue
            }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count {
                i += 1
            } else if b.count > a.count {
                j += 1
            } else {
                i += 1
                j += 1
            }
        }
        return edits + (b.count - j) <= 1
    }
}
