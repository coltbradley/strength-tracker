// Exact decimal arithmetic, bit-for-bit the database's `numeric`.
//
// Port of the `Dec` helpers in pwa/src/lib/setLoad.ts. A value is
// sign x magnitude x 10^-scale with the magnitude held as decimal digits, so
// it is unbounded (the TypeScript uses BigInt for the same reason): a typed
// 1e300 or 1e-300 must reach the same verdict as in TypeScript and Postgres,
// not overflow. Division by a power of ten is then just cutting digits off,
// which makes Postgres's half-away-from-zero rounding exact by construction.

import Foundation

struct ExactDecimal: Equatable, Sendable {
    /// True only for a non-zero negative value (there is no -0, as in BigInt).
    var negative: Bool
    /// Big-endian decimal digits, no leading zeros; empty means zero.
    var magnitude: [UInt8]
    /// Number of decimal places: value = magnitude x 10^-scale.
    var scale: Int

    static let zero = ExactDecimal(negative: false, magnitude: [], scale: 0)

    var isZero: Bool { magnitude.isEmpty }

    /// The exact value a double denotes, read from its shortest round-trip
    /// text (`String(x)` in JavaScript, which is also the text Postgres is
    /// handed for a JSON number). Throws `not_finite` for NaN and +-Infinity.
    static func of(_ x: Double) throws(LoadIntegrityError) -> ExactDecimal {
        guard x.isFinite else {
            throw LoadIntegrityError(code: "not_finite", message: "load value \(JSNumber.string(x)) is not a number")
        }
        if x == 0 { return .zero }
        let d = JSNumber.shortestDigits(x)
        let e = d.pointPosition - d.digits.count
        if e >= 0 {
            return ExactDecimal(negative: d.negative, magnitude: d.digits + Array(repeating: 0, count: e), scale: 0)
        }
        return ExactDecimal(negative: d.negative, magnitude: d.digits, scale: -e)
    }

    /// Postgres numeric rounding to `places` decimals: half away from zero,
    /// exact.
    func rounded(_ places: Int) -> ExactDecimal {
        if scale <= places {
            if isZero { return ExactDecimal(negative: false, magnitude: [], scale: places) }
            return ExactDecimal(negative: negative, magnitude: magnitude + Array(repeating: 0, count: places - scale), scale: places)
        }
        let k = scale - places
        // The k discarded digits (left-padded) and what is kept.
        var kept: [UInt8]
        let firstDropped: UInt8
        if magnitude.count > k {
            kept = Array(magnitude[0..<(magnitude.count - k)])
            firstDropped = magnitude[magnitude.count - k]
        } else {
            kept = []
            // padded remainder: zeros then the magnitude; its leading digit
            // is the magnitude's first only when no padding is needed.
            firstDropped = magnitude.count == k ? magnitude[0] : 0
        }
        // 2r >= 10^k  <=>  the leading discarded digit is 5 or more.
        if firstDropped >= 5 { kept = ExactDecimal.increment(kept) }
        let norm = ExactDecimal.stripLeadingZeros(kept)
        return ExactDecimal(negative: negative && !norm.isEmpty, magnitude: norm, scale: places)
    }

    /// self x m for a small non-negative integer m (scale unchanged).
    func multiplied(by m: UInt64) -> ExactDecimal {
        if isZero || m == 0 { return ExactDecimal(negative: false, magnitude: [], scale: scale) }
        var out: [UInt8] = []
        out.reserveCapacity(magnitude.count + 20)
        var carry: UInt64 = 0
        for digit in magnitude.reversed() {
            // digit * m + carry: m < 10^10 here, so no overflow.
            let v = UInt64(digit) * m + carry
            out.append(UInt8(v % 10))
            carry = v / 10
        }
        while carry > 0 {
            out.append(UInt8(carry % 10))
            carry /= 10
        }
        return ExactDecimal(negative: negative, magnitude: ExactDecimal.stripLeadingZeros(out.reversed()), scale: scale)
    }

    /// Same scale assumed by callers: compares sign and magnitude.
    func sameValueAtScale(_ other: ExactDecimal) -> Bool {
        negative == other.negative && magnitude == other.magnitude
    }

    /// |magnitude| >= v (the unscaled integer, as `n >= v` on the BigInt).
    func magnitudeAtLeast(_ v: UInt64) -> Bool {
        let vd = ExactDecimal.digits(of: v)
        if magnitude.count != vd.count { return magnitude.count > vd.count }
        return !magnitude.lexicographicallyPrecedes(vd)
    }

    /// The nearest double to the exact value (`Number(\`${n}e-${s}\`)`).
    var doubleValue: Double {
        if isZero { return 0 }
        let text = (negative ? "-" : "") + String(magnitude.map { Character(Unicode.Scalar($0 + 48)) }) + "e-\(scale)"
        return Double(text)!
    }

    // MARK: digit helpers

    static func digits(of v: UInt64) -> [UInt8] {
        if v == 0 { return [] }
        var out: [UInt8] = []
        var x = v
        while x > 0 {
            out.append(UInt8(x % 10))
            x /= 10
        }
        return out.reversed()
    }

    static func increment(_ digits: [UInt8]) -> [UInt8] {
        var d = digits
        var i = d.count - 1
        while i >= 0 {
            if d[i] == 9 {
                d[i] = 0
                i -= 1
            } else {
                d[i] += 1
                return d
            }
        }
        return [1] + d
    }

    static func stripLeadingZeros<C: Collection>(_ c: C) -> [UInt8] where C.Element == UInt8 {
        Array(c.drop(while: { $0 == 0 }))
    }
}
