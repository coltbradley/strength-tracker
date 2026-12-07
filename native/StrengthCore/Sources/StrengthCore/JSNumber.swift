// JavaScript number semantics the TypeScript rules depend on.
//
// The PWA's rules are written against JavaScript's `Math.round`, `String(n)`,
// `Number(s)`, `Math.min` and `Math.max`, and the shared vectors compare
// outputs as exact text. Swift's nearest equivalents differ in ways that
// change answers:
//
//   Math.round(-2.5) is -2 (half rounds UP, toward +Infinity) and
//   Math.round(-0.4) is -0; Swift's `.rounded()` gives -3 and -0.0 for these
//   only by accident of the mode chosen.
//   String(1e21) is "1e+21" and String(100) is "100"; Swift prints
//   "1e+21" and "100.0".
//   Math.min(NaN, 1) is NaN; Swift's `min` returns 1.
//
// So every place a rule rounds, prints or compares a number goes through
// here, and these functions are the JavaScript definitions, not
// approximations of them.

import Foundation

public enum JSNumber {
    /// `Math.round`: the nearest integer, halves toward +Infinity, and the
    /// sign of zero kept (`Math.round(-0.4)` is `-0`).
    public static func round(_ x: Double) -> Double {
        if !x.isFinite || x == 0 { return x }
        // At or above 2^52 every double is already an integer.
        if Swift.abs(x) >= 4_503_599_627_370_496 { return x }
        let f = x.rounded(.down)
        // x - floor(x) is exact here (Sterbenz), so the tie test is exact.
        let r = (x - f >= 0.5) ? f + 1 : f
        if r == 0 && x < 0 { return -0.0 }
        return r
    }

    /// `Math.floor`.
    public static func floor(_ x: Double) -> Double { x.rounded(.down) }

    /// `Math.ceil`.
    public static func ceil(_ x: Double) -> Double { x.rounded(.up) }

    /// `Math.min(a, b)`: NaN if either is NaN, and -0 below +0.
    public static func min(_ a: Double, _ b: Double) -> Double {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return (a.sign == .minus || b.sign == .minus) ? -0.0 : 0.0 }
        return a < b ? a : b
    }

    /// `Math.max(a, b)`: NaN if either is NaN, and +0 above -0.
    public static func max(_ a: Double, _ b: Double) -> Double {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return (a.sign == .plus || b.sign == .plus) ? 0.0 : -0.0 }
        return a > b ? a : b
    }

    /// `String(x)` / template-literal interpolation of a number
    /// (ECMAScript Number::toString, radix 10): the shortest decimal that
    /// reads back as the same double, "-0" printed as "0", plain notation
    /// for exponents in [-6, 21), and "1e+21" / "1.5e-7" outside it.
    public static func string(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x == .infinity { return "Infinity" }
        if x == -.infinity { return "-Infinity" }
        if x == 0 { return "0" }
        let d = shortestDigits(x)
        let k = d.digits.count
        let n = d.pointPosition
        let ds = String(d.digits.map { Character(Unicode.Scalar($0 + 48)) })
        var out: String
        if k <= n && n <= 21 {
            out = ds + String(repeating: "0", count: n - k)
        } else if 0 < n && n <= 21 {
            let i = ds.index(ds.startIndex, offsetBy: n)
            out = String(ds[..<i]) + "." + String(ds[i...])
        } else if -6 < n && n <= 0 {
            out = "0." + String(repeating: "0", count: -n) + ds
        } else {
            let e = n - 1
            let sign = e < 0 ? "-" : "+"
            let head = String(ds.prefix(1))
            let tail = k == 1 ? "" : "." + String(ds.dropFirst())
            out = head + tail + "e" + sign + String(Swift.abs(e))
        }
        return d.negative ? "-" + out : out
    }

    /// `Number(s)` for the strings `string(_:)` produces (and ordinary
    /// decimal text). Not a general JavaScript string-to-number parser: hex,
    /// binary and octal literals are not read.
    public static func parse(_ s: String) -> Double {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        switch t {
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        // JavaScript does not accept "inf"/"nan" spellings that Swift does.
        let lower = t.lowercased()
        if lower.contains("inf") || lower.contains("nan") { return .nan }
        return Double(t) ?? .nan
    }

    /// The shortest round-trip decimal digits of a finite, non-zero double:
    /// |x| = 0.d1 d2 ... dk x 10^pointPosition, d1 != 0, dk != 0.
    ///
    /// Swift's `description` is the shortest round-trip representation
    /// (choosing the closest when several are shortest), which is exactly
    /// the digit string ECMAScript's Number::toString requires; only the
    /// layout differs, so the digits are read back out of it here.
    static func shortestDigits(_ x: Double) -> (negative: Bool, digits: [UInt8], pointPosition: Int) {
        precondition(x.isFinite && x != 0)
        let s = Swift.abs(x).description
        var mantissa = Substring(s)
        var exponent = 0
        if let e = s.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = s[..<e]
            exponent = Int(s[s.index(after: e)...])!
        }
        var digits: [UInt8] = []
        var point: Int? = nil
        for ch in mantissa {
            if ch == "." { point = digits.count } else { digits.append(ch.asciiValue! - 48) }
        }
        var n = (point ?? digits.count) + exponent
        while let f = digits.first, f == 0 {
            digits.removeFirst()
            n -= 1
        }
        while let l = digits.last, l == 0 { digits.removeLast() }
        return (x < 0, digits, n)
    }
}

/// `JSON.stringify` of a string: the quoting the database-wording messages
/// use ("invalid load_entry \"both\"").
func jsonStringify(_ s: String) -> String {
    var out = "\""
    for u in s.unicodeScalars {
        switch u {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if u.value < 0x20 {
                out += "\\u" + String(format: "%04x", u.value)
            } else {
                out.unicodeScalars.append(u)
            }
        }
    }
    return out + "\""
}

/// JavaScript `===` on strings compares UTF-16 code units; Swift `==`
/// compares canonical equivalence. Rules that branch on a string use this.
@inline(__always)
func jsStringEquals(_ a: String, _ b: String) -> Bool {
    a.utf16.elementsEqual(b.utf16)
}

/// `a.startsWith(b)` on UTF-16 code units.
@inline(__always)
func jsStartsWith(_ a: String, _ prefix: String) -> Bool {
    a.utf16.starts(with: prefix.utf16)
}
