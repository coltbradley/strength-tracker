// Running, the climbs, and injuries week by week in -demo mode, from Trends:
// each is reached, says its sentence, and a run opens from it. Light, dark and
// very large text; screenshots are attached.
import XCTest

final class FitnessTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFitnessLight() { walk("light") }
    func testFitnessDark() { walk("dark") }
    func testFitnessLargeText() { walk("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL") }

    private func walk(_ theme: String, _ more: String...) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", theme == "dark" ? "-dark" : "-light"] + more
        app.launch()
        tapWhenReady(app.buttons["tab-trends"])
        open("open-running", in: app)
        let speed = app.staticTexts["fitness-speed"]
        XCTAssertTrue(speed.waitForExistence(timeout: 20))
        XCTAssertTrue(speed.label.contains("bpm"), speed.label)
        fits(speed, app)
        shot(app, "fitness", theme)
        reach(app.staticTexts["fitness-drift"], in: app)
        shot(app, "fitness-drift", theme)
        let five = app.buttons["effort-5 km"]
        reach(five, in: app)
        fits(five, app)
        shot(app, "fitness-efforts", theme)

        open("open-climbs", in: app)
        let climb = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'climb-fit'")).firstMatch
        XCTAssertTrue(climb.waitForExistence(timeout: 20))
        XCTAssertTrue(climb.label.contains("Best"), climb.label)
        fits(climb, app)
        shot(app, "climbs", theme)
        climb.tap()
        let pass = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'climb-pass-'")).firstMatch
        reach(pass, in: app)
        XCTAssertGreaterThanOrEqual(pass.frame.height, 44)
        shot(app, "climb-open", theme)
        pass.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Ridge'")).firstMatch.waitForExistence(timeout: 8))

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        open("open-body", in: app)
        open("open-injuries", in: app)
        let calf = app.descendants(matching: .any)["injury-demo-calf"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["injury-weeks-demo-calf"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "injuries", theme)
        reach(calf, in: app)
        reach(app.staticTexts["injury-pain-scale"], in: app)
        reach(app.descendants(matching: .any)["injury-flags"].firstMatch, in: app)
        shot(app, "injuries-flags", theme)
        app.terminate()
    }

    private func open(_ id: String, in app: XCUIApplication) {
        let e = app.buttons[id]
        reach(e, in: app)
        XCTAssertGreaterThanOrEqual(e.frame.height, 44)
        e.tapAtRest()
    }

    private func fits(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(e.frame.minX, 0)
        XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX + 1, "\(e) runs off the side")
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        // Down the page, then back up: what is looked for can stand above where the page was left.
        for i in 0..<72 {
            guard !(e.waitForExistence(timeout: 1) && e.isHittable) else { break }
            if i < 36 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }
}
