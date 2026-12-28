import Foundation
import Testing
@testable import StrengthPresentation

/// `Dates.plain` reads the server's own shape without the formatter, and must
/// never say anything the formatter would not.
@Suite struct ServerTimeTests {
    private func formatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    @Test func theServersTimesAreReadAsTheFormatterReadsThem() throws {
        let f = formatter()
        // 137 days and a prime number of seconds, through 1900 to 2100: every month, and both sides of leap days.
        for i in stride(from: -2_200_000_000, through: 4_100_000_000, by: 137 * 86_400 + 7_919) {
            let at = Date(timeIntervalSince1970: Double(i)), text = f.string(from: at)
            #expect(Dates.instant(text) == at)
            if !text.contains("-02-29") { #expect(Dates.plain(text) == at, "\(text) needed the formatter") }
        }
        for day in ["2024-02-28", "2024-02-29", "2024-03-01", "2100-02-28", "2100-03-01", "2000-02-29", "2026-12-31", "2027-01-01"] {
            for zone in ["Z", "+00:00", "+05:45", "-08:00", "+14:00"] {
                let text = "\(day)T23:59:59\(zone)"
                #expect(Dates.instant(text) == f.date(from: text), "\(text)")
            }
        }
    }

    @Test func fractionsAndTheSpaceOfPostgres() throws {
        let whole = try #require(Dates.instant("2026-12-03T17:02:00+00:00"))
        #expect(Dates.instant("2026-12-03T17:02:00.123456+00:00") == whole.addingTimeInterval(0.123456))
        #expect(Dates.instant("2026-12-03 18:02:00.5+01:00") == whole.addingTimeInterval(0.5))
        #expect(Dates.plain("2026-12-03T17:02:00.123Z") == whole.addingTimeInterval(0.123))
    }

    @Test func whatIsNotThatShapeIsTheFormattersToJudge() {
        for text in ["", "2026-12-03", "2026-02-30T10:00:00Z", "2026-02-29T10:00:00Z", "2026-13-01T10:00:00Z", "2026-04-31T10:00:00Z",
                     "2026-12-03T24:00:00Z", "2026-12-03T10:60:00Z", "2026-12-03T10:00:60Z", "2026-12-03T10:00:00", "2026-12-03T10:00:00.Z",
                     "2026-12-03T10:00:00+0000", "2026-12-03T10:00:00+00", "2026-12-03T1٠:00:00Z", "2026-12-03T10:00:00+00:00x"] {
            #expect(Dates.plain(text) == nil, "\(text)")
        }
        #expect(Dates.instant("yesterday") == nil && Dates.instant("2026-12-03") == nil)
    }
}
