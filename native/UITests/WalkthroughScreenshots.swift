// Walks the main flows in -demo mode and saves a screenshot of each screen,
// in light and dark, for side-by-side review with the PWA. Writes PNGs to
// $SCREENSHOT_DIR (pass TEST_RUNNER_SCREENSHOT_DIR to xcodebuild); without it
// the screenshots are only attached to the test result.
import XCTest

final class WalkthroughScreenshots: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testWalkthroughLight() throws { try walk(.light) }
    func testWalkthroughDark() throws { try walk(.dark) }

    func shot(_ app: XCUIApplication, _ name: String, _ mode: XCUIDevice.Appearance) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = "\(name)-\(mode == .dark ? "dark" : "light")"
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(a.name!).png"))
        }
    }

    func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    func walk(_ mode: XCUIDevice.Appearance) throws {
        XCUIDevice.shared.appearance = mode

        let login = XCUIApplication()
        login.launchArguments = ["-login"]
        login.launch()
        XCTAssertTrue(login.textFields["login-email"].waitForExistence(timeout: 8))
        shot(login, "01-sign-in", mode)
        login.terminate()

        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        shot(app, "02-today", mode)

        tapWhenReady(app.buttons["start-pw-fixture-1"])
        XCTAssertTrue(app.buttons["log-set"].waitForExistence(timeout: 8))
        shot(app, "03-focus", mode)

        app.buttons["log-set"].tap()
        sleep(2) // the demo transport acknowledges after a moment: On this phone -> Saved
        shot(app, "04-rest-last-set", mode)

        tapWhenReady(app.buttons["mode-list"])
        shot(app, "05-list", mode)

        // Superset: Romanian Deadlift (A1) then Face Pull (A2), member by member.
        tapWhenReady(app.otherElements["entry-ex-rdl"].firstMatch.exists ? app.otherElements["entry-ex-rdl"].firstMatch
                     : app.descendants(matching: .any)["entry-ex-rdl"].firstMatch)
        XCTAssertTrue(app.staticTexts["focus-title"].waitForExistence(timeout: 5))
        shot(app, "06-superset-a1", mode)
        app.buttons["log-set"].tap()
        sleep(1)
        shot(app, "07-superset-a2", mode)
        app.buttons["log-set"].tap()
        sleep(1)

        // Per-hand dumbbells in lb.
        tapWhenReady(app.buttons["mode-list"])
        let row = app.descendants(matching: .any)["entry-ex-row"].firstMatch
        if !row.isHittable { app.swipeUp() }
        tapWhenReady(row)
        tapWhenReady(app.buttons["unit-toggle"])
        shot(app, "08-per-hand-lb", mode)
        app.buttons["log-set"].tap()
        sleep(2)
        shot(app, "09-per-hand-logged", mode)

        tapWhenReady(app.buttons["fix-last"])
        XCTAssertTrue(app.textFields["fix-load"].waitForExistence(timeout: 5))
        shot(app, "10-fix-last", mode)
        app.buttons["Cancel"].tap()

        tapWhenReady(app.buttons["session-menu"])
        tapWhenReady(app.buttons["Finish workout"])
        XCTAssertTrue(app.buttons["finish"].waitForExistence(timeout: 5))
        shot(app, "11-finish", mode)
        app.buttons["finish"].tap()

        tapWhenReady(app.buttons["tab-record"])
        sleep(1)
        shot(app, "12-record", mode)
        app.terminate()
    }
}
