// "Strength", opened from Trends in -demo mode, and a block's report behind it,
// with a screenshot of every part in light, dark and large text. Made-up data only.
import XCTest

final class StrengthPageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLight() { page("light") }
    func testDark() { page("dark") }
    func testLargeText() { page("light", name: "large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL") }

    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication) {
        _ = e.waitForExistence(timeout: 2)
        for _ in 0..<45 {
            guard !(e.exists && e.isHittable && e.frame.maxY < app.frame.maxY - 90) else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
        XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX + 0.5)
    }

    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func page(_ theme: String, name: String? = nil, _ more: String...) {
        let name = name ?? theme, isLarge = !more.isEmpty
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        app.launch()
        XCTAssertTrue(app.buttons["tab-trends"].waitForExistence(timeout: 10))
        app.buttons["tab-trends"].tap()
        let link = app.buttons["open-strength"]
        reveal(link, app)
        XCTAssertGreaterThanOrEqual(link.frame.height, 43.9)
        link.tap()

        // Read as one sentence: the lift, where it stands, what changed, its best.
        let lift = app.buttons["main-lift"].firstMatch
        XCTAssertTrue(lift.waitForExistence(timeout: 10))
        XCTAssertTrue(lift.label.contains(" kg") && lift.label.localizedCaseInsensitiveContains("best"), lift.label)
        shot(app, "strength-top-\(name)")
        if !isLarge {
            app.buttons["4 weeks"].tap()
            shot(app, "strength-4-weeks-\(name)")
            app.buttons["3 months"].tap()
            lift.tap()
            XCTAssertTrue(app.navigationBars["Strength"].waitForNonExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Strength"].waitForExistence(timeout: 5))
        }
        let push = any("balance-push", app)
        reveal(push, app)
        XCTAssertTrue(push.label.contains("usually"), push.label)
        shot(app, "strength-balance-\(name)")
        reveal(any("pacing-row", app), app)
        shot(app, "strength-rest-\(name)")
        reveal(any("change-row", app), app)
        shot(app, "strength-changes-\(name)")
        let rules = app.buttons["strength-rules"]
        reveal(rules, app)
        rules.tap()
        app.swipeUp()
        shot(app, "strength-rules-\(name)")

        let block = app.buttons.matching(identifier: "open-block").element(boundBy: 1)
        for _ in 0..<30 {
            guard !(block.exists && block.isHittable) else { break }
            app.swipeDown(velocity: .slow)
        }
        XCTAssertGreaterThanOrEqual(block.frame.height, 43.9)
        // From when to when, and one result.
        XCTAssertTrue(block.label.contains(" to ") && block.label.contains("Up"), block.label)
        block.tap()
        XCTAssertTrue(app.navigationBars["Accumulation"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["block-lift"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "block-top-\(name)")
        reveal(any("change-row", app), app)
        shot(app, "block-changes-\(name)")
    }
}
