// "How it went" on a made-up long run in -demo mode: the sentence, a part of the
// run under a finger, and what is behind "More". Light, dark and large type;
// screenshots are attached.
import XCTest

final class RunStoryTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRunStoryLight() { walk("light") }
    func testRunStoryDark() { walk("dark") }
    func testRunStoryLargeType() { walk("light", large: true) }

    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        // Slowly, so nothing passes between two looks; and back up, should it have.
        for i in 0..<60 {
            guard !(e.exists && e.isHittable) else { break }
            if i < 30 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func walk(_ theme: String, large: Bool = false) {
        let name = large ? "large" : theme
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        app.launch()
        let record = app.buttons["tab-record"]
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        record.tap()
        let endurance = app.buttons["Endurance"]
        XCTAssertTrue(endurance.waitForExistence(timeout: 8))
        endurance.tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long day in the hills'")).firstMatch
        _ = row.waitForExistence(timeout: 8)
        reach(row, in: app)
        row.tapAtRest()

        let said = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'most of all downhill'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 15))
        shot(app, "run-story-\(name)")

        let picture = app.descendants(matching: .any)["run-story-picture"].firstMatch
        reach(picture, in: app)
        XCTAssertTrue(picture.label.contains("parts") && picture.label.contains("Stood still"), picture.label)
        let left = picture.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        left.press(forDuration: 0.4, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.5)
        shot(app, "run-story-part-\(name)")

        let more = app.descendants(matching: .any)["run-story-more"].firstMatch
        reach(more, in: app)
        app.buttons["More"].firstMatch.tap()
        let behind = app.staticTexts["Behind the sentence"]
        XCTAssertTrue(behind.waitForExistence(timeout: 5))
        shot(app, "run-story-more-\(name)")
        reach(app.staticTexts["Beside your other long runs"], in: app)
        shot(app, "run-story-beside-\(name)")
    }
}
