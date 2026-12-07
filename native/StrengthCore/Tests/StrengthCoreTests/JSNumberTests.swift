// Direct tests of the JavaScript number semantics the port rests on. The
// vectors exercise these indirectly; these pin the edge cases by name.

import Foundation
import Testing
@testable import StrengthCore

@Suite("JavaScript number semantics")
struct JSNumberTests {
    @Test("Math.round: halves toward +Infinity, sign of zero kept")
    func round() {
        #expect(JSNumber.round(2.5) == 3)
        #expect(JSNumber.round(-2.5) == -2)
        #expect(JSNumber.round(-0.5).sign == .minus && JSNumber.round(-0.5) == 0)
        #expect(JSNumber.round(-0.4).sign == .minus)
        #expect(JSNumber.round(0.49999999999999994) == 0)
        #expect(JSNumber.round(4503599627370497) == 4503599627370497)
        #expect(JSNumber.round(.nan).isNaN)
        #expect(JSNumber.round(-.infinity) == -.infinity)
    }

    @Test("String(n): ECMAScript Number::toString layout",
          arguments: [
              (0.0, "0"), (-0.0, "0"), (100, "100"), (102.06, "102.06"), (0.1 + 0.2, "0.30000000000000004"),
              (1e21, "1e+21"), (1e20, "100000000000000000000"), (1e-7, "1e-7"), (1.5e-7, "1.5e-7"),
              (0.000001, "0.000001"), (-45.5, "-45.5"), (Double.leastNonzeroMagnitude, "5e-324"), (1.7976931348623157e308, "1.7976931348623157e+308"),
              (Double.nan, "NaN"), (Double.infinity, "Infinity"), (-Double.infinity, "-Infinity"),
          ])
    func string(_ x: Double, _ text: String) {
        #expect(JSNumber.string(x) == text)
    }

    @Test("Math.min / Math.max: NaN wins, -0 below +0")
    func minMax() {
        #expect(JSNumber.min(.nan, 1).isNaN)
        #expect(JSNumber.max(1, .nan).isNaN)
        #expect(JSNumber.min(0, -0.0).sign == .minus)
        #expect(JSNumber.max(-0.0, 0).sign == .plus)
    }

    @Test("exact decimals round half away from zero, as Postgres numeric does")
    func exactDecimal() throws {
        #expect(try ExactDecimal.of(2.345).rounded(2).doubleValue == 2.35)
        #expect(try ExactDecimal.of(-2.345).rounded(2).doubleValue == -2.35)
        #expect(try ExactDecimal.of(1e-300).rounded(3).isZero)
        #expect(try ExactDecimal.of(1e300).rounded(2).magnitudeAtLeast(1_000_000))
        // 225 lb: round(225 * 0.45359237, 2) = 102.06, where float maths gives 102.05828325
        let lb = try ExactDecimal.of(225)
        #expect(SetLoad.expectedTotal(lb.rounded(3), .lb, .total).doubleValue == 102.06)
        #expect(throws: LoadIntegrityError.self) { try ExactDecimal.of(.nan) }
    }
}
