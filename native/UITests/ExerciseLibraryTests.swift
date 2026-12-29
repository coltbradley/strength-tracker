// Mid-workout (ST-156): see how a movement is done, add one the library lacks,
// and report a problem.
import XCTest

final class ExerciseLibraryTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func tap(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e)")
        e.tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testDemoCustomExerciseAndReport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        tap(app.buttons["start-pw-fixture-1"])

        tap(app.buttons["show-demo"])
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Stand up.'")).firstMatch
            .waitForExistence(timeout: 5))
        shot(app, "exercise-demo")
        tap(app.buttons["demo-done"])

        let menu = app.buttons.matching(NSPredicate(format: "label CONTAINS '0/'")).firstMatch
        tap(menu)
        tap(app.buttons["Add exercise"].firstMatch)
        tap(app.textFields["exercise-search"])
        app.textFields["exercise-search"].typeText("Dumbell Curls")
        tap(app.buttons["new-exercise"])
        XCTAssertTrue(app.textFields["new-exercise-name"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the search field below still has the keyboard")
        XCTAssertFalse(app.buttons["new-exercise-save"].isEnabled, "what it uses and its muscle are not guessed")
        tap(app.buttons["new-exercise-equipment"])
        tap(app.buttons["Dumbbell"])
        tap(app.buttons["new-exercise-muscle"])
        tap(app.buttons["Biceps"])
        shot(app, "new-exercise")
        for _ in 0..<3 {
            guard !app.buttons["new-exercise-save"].isHittable else { break }
            app.swipeUp()
        }
        tap(app.buttons["new-exercise-save"])
        let title = app.staticTexts["focus-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == 'Dumbell Curls'"), evaluatedWith: title)
        waitForExpectations(timeout: 5)

        tap(app.buttons["bug-button-workout"])
        tap(app.descendants(matching: .any)["report-text"].firstMatch)
        app.typeText("The rest clock stopped")
        shot(app, "report-a-problem")
        tap(app.buttons["report-send"])
        XCTAssertTrue(app.staticTexts["report-sent"].waitForExistence(timeout: 5))
    }

    func testBugButtonAsksOnTheScreenItIsOn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        tap(app.buttons["bug-button-train"])
        XCTAssertTrue(app.descendants(matching: .any)["report-text"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Train'")).firstMatch.exists)
        tap(app.buttons["Close"])
    }
}
