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
            // Set at launch, or on the phone, which this test's own app sees too.
            let isLargest = launchArguments.contains { $0.contains("Accessibility") } || UIScreen.main.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            guard isLargest else {
                XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(item) in the menu: \(debugDescription)", file: file, line: line)
                button.tap()
                continue
            }
            // At the largest text the menu scrolls, and is shorter than the window. An item is in it when
            // its first line stands in the window's upper half, or when the menu's end is reached and nothing moves.
            let window = windows.firstMatch.frame
            var last = CGRect.null
            for _ in 0..<8 {
                let frame = button.waitForExistence(timeout: 1) ? button.frame : .null
                let y = frame.minY + frame.height * 0.3
                if !frame.isNull, frame == last || (window.minY + window.height * 0.14...window.minY + window.height * 0.6).contains(y) { break }
                last = frame
                collectionViews.firstMatch.swipeUp(velocity: .slow)
                Thread.sleep(forTimeInterval: 0.8)
            }
            XCTAssertTrue(button.exists, "no \(item) in the menu: \(debugDescription)", file: file, line: line)
            // Its middle may be cut off, which a plain tap throws on.
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)).tap()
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
