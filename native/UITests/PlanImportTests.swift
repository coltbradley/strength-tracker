// A running coach's draft in -demo mode (ST-53, frames P1b and P1c): open it
// from Program, correct one run, which writes a new draft, and confirm it.
import XCTest

final class PlanImportTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCheckCorrectConfirmLight() throws { try walk(.light) }
    func testCheckCorrectConfirmDark() throws { try walk(.dark) }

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

    func tap(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        for _ in 0..<4 {
            guard !e.isHittable else { break }
            app.swipeUp()
        }
        e.tapAtRest()
    }

    func walk(_ mode: XCUIDevice.Appearance) throws {
        XCUIDevice.shared.appearance = mode
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-plan-draft", mode == .dark ? "-dark" : "-light"]
        app.launch()
        tap(app.buttons["tab-program"], app)
        let waiting = app.descendants(matching: .any)["running-plan-draft"].firstMatch
        tap(waiting, app)

        // The draft: what was not read first, then the runs, then the questions.
        XCTAssertTrue(app.staticTexts["Is this your coach’s plan?"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["running-plan-unread-0"].exists, "the unread day is listed")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Worth asking your coach'")).firstMatch.exists)
        shot(app, "plan-import-01-check", mode)

        // Correct the first run's name. Saving writes a new draft and reads it back.
        tap(app.buttons["running-plan-run-0"], app)
        let title = app.textFields["running-run-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        shot(app, "plan-import-02-correct", mode)
        title.tap()
        title.typeText("Zz\n")
        tap(app.buttons["running-run-save"], app)
        let corrected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'running-plan-run-' AND label CONTAINS 'Zz'")).firstMatch
        XCTAssertTrue(corrected.waitForExistence(timeout: 8), "the new draft carries the correction")
        shot(app, "plan-import-03-corrected", mode)
        app.swipeUp()
        shot(app, "plan-import-04-check-end", mode)

        // "Not this" asks first, and keeping it changes nothing.
        tap(app.buttons["running-plan-not-this"], app)
        XCTAssertTrue(app.buttons["running-plan-throw-away"].waitForExistence(timeout: 5))
        shot(app, "plan-import-05-not-this", mode)
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["running-plan-throw-away"].waitForNonExistence(timeout: 5))

        tap(app.buttons["running-plan-confirm"], app)
        XCTAssertTrue(app.buttons["running-plan-confirm"].waitForNonExistence(timeout: 8), "confirming closes the check")
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 8), "no draft is waiting any more")
        shot(app, "plan-import-06-confirmed", mode)
        app.terminate()
    }
}
