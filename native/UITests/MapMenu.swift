// The open map's More menu, for the tests that go through it.
import XCTest

extension XCUIApplication {
    /// Opens the menu and taps an item, or an item's own choice.
    func chooseOnMap(_ items: String..., file: StaticString = #filePath, line: UInt = #line) {
        let menu = buttons["map-more"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "no More on the map", file: file, line: line)
        menu.tap()
        for item in items {
            let button = buttons[item].firstMatch
            // At the largest text the menu scrolls.
            for _ in 0..<6 where !(button.waitForExistence(timeout: 1) && button.isHittable) { collectionViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(button.exists, "no \(item) in the menu: \(debugDescription)", file: file, line: line)
            button.tap()
        }
    }

    /// Opens the menu, says whether it has the item, and closes it again.
    func mapMenuHas(_ item: String) -> Bool {
        let menu = buttons["map-more"]
        guard menu.waitForExistence(timeout: 10) else { return false }
        menu.tap()
        let has = buttons[item].firstMatch.waitForExistence(timeout: 3)
        // Beside the menu, which only closes it.
        coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)).tap()
        _ = buttons["Report a problem"].firstMatch.waitForNonExistence(timeout: 3)
        return has
    }
}
