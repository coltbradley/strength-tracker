import XCTest

extension XCUIElement {
    /// Pressed once it no longer moves. A press on a page that still slides only
    /// stops the slide, as a finger's does.
    func tapAtRest() {
        var before = frame
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = frame
            if now == before { break }
            before = now
        }
        tap()
    }
}
