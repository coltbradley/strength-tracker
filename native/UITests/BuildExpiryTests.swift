// A TestFlight build near its 90th day says so on Today (ST-190).
import XCTest

final class BuildExpiryTests: XCTestCase {
    private func launch(builtDaysAgo days: Int) -> XCUIApplication {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-build-date", f.string(from: Date().addingTimeInterval(-86_400 * Double(days)))]
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        return app
    }

    func testWarnsOnlyNearTheEnd() {
        let warning = launch(builtDaysAgo: 80).staticTexts["build-expiry"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(warning.label.contains("Update Strength in TestFlight"), warning.label)
        XCTAssertFalse(launch(builtDaysAgo: 5).staticTexts["build-expiry"].exists)
    }
}
