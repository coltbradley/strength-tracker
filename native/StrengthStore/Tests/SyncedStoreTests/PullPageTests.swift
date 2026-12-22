import Foundation
import Testing
@testable import SyncedStore

@Suite struct PullPageTests {
    static let good = #"{"changes": [{"t": "sets", "k": "1", "r": null}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#

    @Test func aPageOfTheContractIsRead() throws {
        let page = try PullPage(Data(Self.good.utf8))
        #expect(page.changes == 1 && page.done && !page.reset && page.at == "x")
    }

    @Test func fieldsANewerServerAddsAreIgnored() throws {
        let more = Self.good.dropLast() + #", "hint": {"a": [1]}}"#
        #expect(try PullPage(Data(more.utf8)).done)
    }

    /// Each of these, taken for a page, would delete rows or move the cursor
    /// past changes that never came.
    @Test(arguments: [
        "",
        "<html>Sign in to the hotel wifi</html>",
        "[]",
        "{}",
        #"{"changes": [], "cursor": {"w": "5"}, "done": true, "reset": false}"#,
        #"{"changes": [], "cursor": {"w": "5"}, "reset": false, "at": "x"}"#,
        #"{"changes": [], "cursor": {"w": "5"}, "done": true, "at": "x"}"#,
        #"{"cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [], "cursor": {}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [], "cursor": "5", "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [], "cursor": null, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [{"t": "sets", "k": "1"}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [{"t": "sets", "k": 1, "r": null}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [{"t": "sets", "r": null}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [{"t": "sets", "k": "1", "r": "gone"}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        #"{"changes": [{"t": "sets", "k": "1", "r": [1]}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#,
        String(good.dropLast(20)),
    ])
    func anythingElseIsNotAPage(_ text: String) {
        #expect(throws: UnreadablePage.self) { try PullPage(Data(text.utf8)) }
    }

    @Test func theReasonNamesTheFieldAndNeverTheValue() {
        let text = #"{"changes": [{"t": "sets", "k": "1", "r": "felt awful"}], "cursor": {"w": "5"}, "done": true, "reset": false, "at": "x"}"#
        let error = #expect(throws: UnreadablePage.self) { try PullPage(Data(text.utf8)) }
        #expect(error?.message.contains("felt awful") == false)
        #expect(error?.message.contains("r") == true)
    }
}
