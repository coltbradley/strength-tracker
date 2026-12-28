// Smoke: start today's workout, log a set offline, see it On this phone
// (never Saved: the -uitest transport never answers), fix it, finish.
import XCTest

final class LogASetSmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLogASetOfflineThenFixAndFinish() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()

        let start = app.buttons["start-pw-fixture-1"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let log = app.buttons["log-set"]
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["load-field"].value as? String, "60")
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: log)], timeout: 10)
        log.tap()

        let line = app.staticTexts["last-set-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertTrue(line.label.contains("60 kg × 15"))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'On this phone'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Saved'")).firstMatch.exists)

        // The ramp's next bracket stages its own plan, not the warmup's numbers.
        XCTAssertEqual(app.textFields["load-field"].value as? String, "112.5")

        // Fix last: 60 -> 62.5 kg is a correction, not a new set.
        app.buttons["fix-last-card"].tap()
        let fixLoad = app.textFields["fix-load"]
        XCTAssertTrue(fixLoad.waitForExistence(timeout: 5))
        fixLoad.tap() // a load field selects its whole number on focus
        fixLoad.typeText("62.5")
        XCTAssertEqual(fixLoad.value as? String, "62.5")
        app.buttons["fix-save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '62.5 kg × 15'")).firstMatch.waitForExistence(timeout: 5))
        // A warmup is not one of the plan's sets: the count stays at 0 of the
        // 12 working sets (Session.tsx header; entries.ts targetSets).
        XCTAssertEqual(app.buttons["session-menu"].label.contains("0/12"), true)

        app.buttons["session-menu"].tap()
        app.buttons["Finish session"].tap()
        let finish = app.buttons["finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertEqual(finish.label, "Finish session", "one word for it, from the menu to the end")
        finish.tap()
        // The finished session's own page, then back to Today.
        let close = app.buttons["session-done"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["tab-train"].waitForExistence(timeout: 5))

        // Today says it is done, claims no more than this phone knows, and opens the session.
        let done = app.buttons["done-pw-fixture-1"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(done.label.contains("Done on this phone") && done.label.contains("1 warm-up"), done.label)
        XCTAssertFalse(app.buttons["start-pw-fixture-1"].exists)
        done.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '62.5 kg × 15'")).firstMatch.waitForExistence(timeout: 5))
        // A set of a finished session is fixed in the same editor.
        let fix = app.buttons["fix-set-ex-squat"]
        XCTAssertTrue(fix.waitForExistence(timeout: 5))
        fix.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Warm-up 1 · 62.5 kg'")).firstMatch.tap()
        XCTAssertTrue(app.textFields["fix-load"].waitForExistence(timeout: 5))
        app.buttons["More reps"].tap()
        app.buttons["fix-save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '62.5 kg × 16'")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()

        // A tab is as it was left, and its own button takes it back to its start.
        app.buttons["tab-record"].tap()
        let search = app.textFields["record-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Squat\n")
        XCTAssertTrue(app.buttons["lift-ex-squat"].waitForExistence(timeout: 5), "one search, whichever page is up")
        app.buttons["tab-train"].tap()
        XCTAssertFalse(search.exists, "a tab out of sight is out of reach")
        app.buttons["tab-record"].tap()
        XCTAssertEqual(search.value as? String, "Squat")
        app.buttons["tab-record"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertNotEqual(search.value as? String, "Squat")
        // The one search finds a run too, and opens it.
        search.tap()
        search.typeText("Long trail")
        let run = app.buttons["found-a-trail"]
        XCTAssertTrue(run.waitForExistence(timeout: 8))
        run.tap()
        XCTAssertTrue(app.staticTexts["Long trail run"].firstMatch.waitForExistence(timeout: 8))
    }
}
