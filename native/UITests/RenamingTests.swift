// A person's own names, in -demo mode: a ski day renamed from its page is
// called that on Today and in the Endurance list, and can go back to the
// watch's name; a finished workout takes a name its plan does not. Light and
// dark; screenshots are attached. Made-up data only.
import XCTest

final class RenamingTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRenameLight() { walk("light") }
    func testRenameDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func ready(_ e: XCUIElement) -> XCUIElement {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) missing")
        return e
    }

    private func rename(_ app: XCUIApplication, _ button: String, to name: String, shot named: String, _ theme: String) {
        let pencil = ready(app.buttons[button].firstMatch)
        XCTAssertGreaterThanOrEqual(pencil.frame.height, 44)
        pencil.tap()
        let field = ready(app.textFields["rename-name"])
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + name)
        shot(app, named, theme)
        app.buttons["rename-save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    private func called(_ app: XCUIApplication, _ id: String, _ name: String) {
        let title = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@", id, name)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8), "\(id) is not called \(name)")
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()

        let today = ready(app.buttons["done-activity-a-ski"])
        for _ in 0..<8 {
            guard !today.isHittable else { break }
            app.swipeUp()
        }
        today.tap()
        let was = ready(app.staticTexts["activity-title"].firstMatch).label
        rename(app, "activity-rename", to: "First tracks", shot: "rename-activity", theme)
        called(app, "activity-title", "First tracks")
        shot(app, "renamed-activity", theme)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'done-activity-a-ski' AND label CONTAINS 'First tracks'"))
            .firstMatch.waitForExistence(timeout: 8), "Today has it too")

        ready(app.buttons["tab-record"]).tap()
        ready(app.buttons["Endurance"]).tap()
        ready(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'First tracks'")).firstMatch).tap()
        ready(app.buttons["activity-rename"].firstMatch).tap()
        ready(app.buttons["rename-back"]).tap()
        called(app, "activity-title", was)
        app.navigationBars.buttons.firstMatch.tap()

        ready(app.buttons["Strength"]).tap()
        ready(app.buttons["history-row"].firstMatch).tap()
        rename(app, "session-rename", to: "Heavy day", shot: "rename-session", theme)
        called(app, "session-title", "Heavy day")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'history-row' AND label CONTAINS 'Heavy day'"))
            .firstMatch.waitForExistence(timeout: 8), "Record has it too")
        shot(app, "renamed-session-list", theme)
    }
}
