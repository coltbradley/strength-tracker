// The whole of Trends down and up again, a few times: it once stood still for
// good as a card came into view (docs/decisions.md, 2026-12-29).
import XCTest

final class TrendsScrollTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTrendsNeverStandsStill() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-demo", "-\(theme)"]
            app.launch()
            let tab = app.buttons["tab-trends"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            XCTAssertTrue(app.buttons["open-strength"].waitForExistence(timeout: 10))
            let began = Date()
            for _ in 0..<3 {
                for _ in 0..<9 { app.swipeUp(velocity: .slow) }
                for _ in 0..<9 { app.swipeDown(velocity: .slow) }
            }
            // A page that hangs is waited for a minute at each swipe.
            XCTAssertLessThan(Date().timeIntervalSince(began), 420, theme)
            XCTAssertTrue(app.buttons["open-strength"].exists)
            app.terminate()
        }
    }
}
