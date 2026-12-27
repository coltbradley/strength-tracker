import CoreBridge
import Foundation
import Testing

@Suite struct BuildExpiryTests {
    private func on(_ iso: String, built: String? = "2026-10-01", unsent: Int = 0) -> (days: Int?, warning: String?) {
        let e = BuildExpiry(buildDate: built, now: ISO8601DateFormatter().date(from: iso)!)
        return (e?.daysLeft, e?.warning(unsent: unsent))
    }

    @Test func countsNinetyDaysAndWarnsInTheLastFourteen() {
        #expect(on("2026-10-01T23:59:00Z").days == 90)
        #expect(on("2026-12-15T12:00:00Z").days == 15)
        #expect(on("2026-12-15T12:00:00Z").warning == nil)
        #expect(on("2026-12-16T00:00:00Z").warning == "This version stops opening in 14 days. Update Strength in TestFlight.")
        #expect(on("2026-12-29T00:00:00Z").warning?.contains("in 1 day.") == true)
        #expect(on("2026-12-30T00:00:00Z").warning?.contains("at any time") == true)
        #expect(on("2027-03-01T00:00:00Z").warning?.contains("at any time") == true)
    }

    @Test func saysWhatWouldBeLost() {
        #expect(on("2026-12-20T00:00:00Z", unsent: 1).warning?.contains("1 change hasn’t synced yet.") == true)
        #expect(on("2026-12-20T00:00:00Z", unsent: 3).warning?.contains("3 changes haven’t synced yet.") == true)
    }

    @Test func aBuildWithoutAReadableDateNeverWarns() {
        for bad in [nil, "", "$(BUILD_DATE)", "2026-13-01", "20261001", "2026-10-01T00"] {
            #expect(on("2027-01-01T00:00:00Z", built: bad).days == nil)
        }
    }
}
