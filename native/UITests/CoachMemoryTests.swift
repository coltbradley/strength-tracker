// What the coach remembers (#94) and "Connect an assistant" (ST-79), both from
// Settings, on made-up data. `-memory` chooses how the fixture's server behaves.
import XCTest

final class CoachMemoryTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCorrectAndDeleteLight() { correctAndDelete("light") }
    func testCorrectAndDeleteDark() { correctAndDelete("dark") }
    func testAssistantLight() { assistant("light") }
    func testAssistantDark() { assistant("dark") }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    private func open(_ row: String, title: String, _ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 5))
        scrollTo(app.buttons[row].firstMatch, app).tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
        return app
    }

    @discardableResult
    private func scrollTo(_ e: XCUIElement, _ app: XCUIApplication) -> XCUIElement {
        for _ in 0..<6 {
            guard !(e.exists && e.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.exists, "\(e) missing")
        return e
    }

    private func openMemory(_ arguments: [String]) -> XCUIApplication {
        open("settings-coach-memory", title: "What the coach remembers", arguments)
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func correctAndDelete(_ theme: String) {
        let app = openMemory(["-\(theme)"])
        let shoulder = app.buttons["memory-demo-shoulder"]
        XCTAssertTrue(shoulder.waitForExistence(timeout: 5))
        XCTAssertTrue(shoulder.label.contains("Picked up from a message to the coach"))
        // Markup is text here, not formatting.
        XCTAssertTrue(app.buttons["memory-demo-short"].label.contains("**short**"))
        shot(app, "coach-memory-\(theme)")

        shoulder.tap()
        let fact = element("memory-fact", app)
        XCTAssertTrue(fact.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["memory-save"].isEnabled, "nothing has changed yet")
        fact.tap()
        fact.typeText("Zercher")
        shot(app, "coach-memory-edit-\(theme)")
        app.buttons["memory-save"].tap()
        XCTAssertTrue(app.buttons["memory-save"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(shoulder.waitForExistence(timeout: 5))
        XCTAssertTrue(shoulder.label.contains("Zercher"))

        shoulder.tap()
        let delete = app.buttons["memory-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(app.staticTexts["Delete this memory?"].waitForExistence(timeout: 5), "it asks first")
        shot(app, "coach-memory-delete-\(theme)")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(shoulder.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["memory-demo-gym"].waitForExistence(timeout: 5))
    }

    func testAReadThatFailsIsNotNothingRemembered() {
        let app = openMemory(["-memory", "offline"])
        let problem = app.staticTexts["memory-problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.contains("You need a connection"))
        XCTAssertTrue(app.buttons["memory-retry"].exists)
        XCTAssertFalse(app.staticTexts["memory-empty"].exists)
        shot(app, "coach-memory-offline")
    }

    func testNothingRemembered() {
        let app = openMemory(["-memory", "empty"])
        XCTAssertTrue(app.staticTexts["memory-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["memory-problem"].exists)
    }

    func testAChangeWithoutAConnectionSaysSoAndIsNotKept() {
        let app = openMemory(["-memory", "readonly"])
        let shoulder = app.buttons["memory-demo-shoulder"]
        XCTAssertTrue(shoulder.waitForExistence(timeout: 5))
        shoulder.tap()
        let fact = element("memory-fact", app)
        XCTAssertTrue(fact.waitForExistence(timeout: 5))
        fact.tap()
        fact.typeText("Zercher")
        app.buttons["memory-save"].tap()
        let problem = app.staticTexts["memory-write-problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.contains("nothing is kept to send later"))
        shot(app, "coach-memory-not-saved")
        app.buttons["memory-cancel"].tap()
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))
        XCTAssertFalse(shoulder.label.contains("Zercher"))
    }

    private func assistant(_ theme: String) {
        let app = open("settings-assistant", title: "Connect an assistant", ["-\(theme)"])
        let address = app.staticTexts["assistant-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertEqual(address.label, "https://example.supabase.co/functions/v1/mcp-server")
        shot(app, "connect-assistant-\(theme)")
        app.buttons["assistant-copy"].tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5))
    }
}
