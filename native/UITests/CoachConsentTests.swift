// The coach notice (ST-172): asked before the first turn, a no closes the
// coach and leaves the rest of the app alone, a yes opens it, and the answer
// can be changed from the coach screen. `-coach-ask` starts it unanswered.
import XCTest

final class CoachConsentTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testDeclineThenAgreeLight() throws { try declineThenAgree("light") }
    func testDeclineThenAgreeDark() throws { try declineThenAgree("dark") }

    func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    /// The answers come after the text, so a small screen may need a scroll.
    func answer(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            guard !button.isHittable else { break }
            app.swipeUp()
        }
        button.tap()
    }

    func declineThenAgree(_ theme: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-coach-ask", "-\(theme)"]
        app.launch()

        // Closing the notice is not an answer: it asks again.
        tapWhenReady(app.buttons["open-coach"])
        XCTAssertTrue(app.staticTexts["coach-notice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["coach-send"].exists, "nothing can be sent before an answer")
        shot(app, "coach-notice-\(theme)")
        tapWhenReady(app.buttons["Close"])
        XCTAssertTrue(app.staticTexts["coach-notice"].waitForNonExistence(timeout: 5))
        tapWhenReady(app.buttons["open-coach"])

        answer("coach-decline", app)
        XCTAssertTrue(app.staticTexts["coach-off"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["coach-send"].exists)
        shot(app, "coach-off-\(theme)")

        // The no holds the next time, and the workout is still there to start.
        tapWhenReady(app.buttons["Close"])
        XCTAssertTrue(app.staticTexts["coach-off"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["open-coach"])
        XCTAssertTrue(app.staticTexts["coach-off"].waitForExistence(timeout: 5))

        // Changed later, from the coach itself.
        tapWhenReady(app.buttons["coach-change-answer"])
        answer("coach-accept", app)
        XCTAssertTrue(app.buttons["coach-send"].waitForExistence(timeout: 5))
        shot(app, "coach-open-\(theme)")

        // And read again after a yes; Back changes nothing.
        tapWhenReady(app.buttons["coach-about"])
        XCTAssertTrue(app.staticTexts["coach-notice"].waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["Back"])
        XCTAssertTrue(app.buttons["coach-send"].waitForExistence(timeout: 5))
        app.terminate()
    }
}
