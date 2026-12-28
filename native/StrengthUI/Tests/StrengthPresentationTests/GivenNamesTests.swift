import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("The names a person gives runs and workouts")
struct GivenNamesTests {
    typealias R = GivenNames.Rename
    static let now = Date(timeIntervalSince1970: 1_798_000_000)
    static func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }

    func shown(_ title: String, _ renames: [R]) -> String { GivenNames(renames: renames, now: Self.now).title(ofActivity: "a", title) }

    @Test("a rename shows while it waits, and after it landed over a page read before it")
    func laidOver() {
        #expect(shown("Morning Run", [R(.activity, "a", shows: "Canyon loop", was: "Morning Run", sent: nil)]) == "Canyon loop")
        let sent = [R(.activity, "a", shows: "Canyon loop", was: "Morning Run", sent: Self.ago(60))]
        #expect(shown("Morning Run", sent) == "Canyon loop" && shown("Canyon loop", sent) == "Canyon loop")
        #expect(shown("Named elsewhere", sent) == "Named elsewhere", "the server's newer word stands")
        #expect(GivenNames(renames: sent, now: Self.now).title(ofActivity: "b", "Morning Run") == "Morning Run")
        #expect(shown("Morning Run", [R(.activity, "a", shows: "Canyon loop", was: "Morning Run", sent: Self.ago(91 * 86_400))]) == "Morning Run",
                "no saved copy is that old")
    }

    @Test("two renames, and back to the watch's own: no older copy brings one back")
    func again() {
        let twice = [R(.activity, "a", shows: "B", was: "A", sent: Self.ago(90)), R(.activity, "a", shows: "C", was: "B", sent: Self.ago(60))]
        #expect(["A", "B", "C"].map { shown($0, twice) } == ["C", "C", "C"])
        let back = twice + [R(.activity, "a", shows: "A", was: "C", sent: nil)]
        #expect(["A", "B", "C"].map { shown($0, back) } == ["A", "A", "A"])
        #expect(shown("C", twice + [R(.activity, "a", shows: nil, was: "C", sent: nil)]) == "C", "an original not known here is not guessed at")
    }

    @Test("a workout's name is the server's, with what this phone did since on top")
    func sessions() {
        func names(_ r: [R]) -> [String: String] { GivenNames(sessions: ["s": "Read", "t": "Other"], readAt: Self.ago(600), renames: r, now: Self.now).sessions }
        #expect(names([R(.session, "s", shows: "New", was: "Read", sent: nil)]) == ["s": "New", "t": "Other"])
        #expect(names([R(.session, "s", shows: "New", was: "Read", sent: Self.ago(60))])["s"] == "New", "landed after the read")
        #expect(names([R(.session, "s", shows: "Old", was: "x", sent: Self.ago(6_000))])["s"] == "Read", "the read already knows")
        #expect(names([R(.session, "s", shows: nil, was: "Read", sent: nil)]) == ["t": "Other"], "the plan's name again")
    }

    @Test("every title goes through the one place")
    func titles() {
        let names = GivenNames(sessions: ["s": "Heavy day"], renames: [R(.activity, "a", shows: "Canyon loop", was: "Run", sent: nil)])
        GivenNames.$override.withValue(names) {
            #expect(SessionPage.title(session: "s", label: "Upper A", lifts: ["Row"]) == "Heavy day")
            #expect(SessionPage.title(session: "t", label: "Upper A", lifts: ["Row"]) == "Upper A")
            #expect(SessionPage.original(label: "Upper A", lifts: []) == "Upper A")
            #expect(ActivityListModel.title(id: "a", name: nil, sport: "run") == "Canyon loop")
            #expect(ActivityListModel.title(id: "b", name: " Hills ", sport: "run") == "Hills")
        }
    }

    @Test("a name is one short line of what can be seen")
    func clean() {
        #expect(GivenNames.clean("  Canyon \n\t loop\u{200B} ") == "Canyon loop")
        #expect(GivenNames.clean("a\u{202E}b\u{0007}c\u{2028}d") == "ab c d")
        #expect(GivenNames.clean(" \n\u{FEFF}") == "")
        #expect(GivenNames.clean(String(repeating: "é", count: 200)).unicodeScalars.count == 80)
        // Two scalars a letter: whole letters only.
        let accents = GivenNames.clean("x" + String(repeating: "e\u{301}", count: 60))
        #expect(accents.unicodeScalars.count == 79 && accents.last == "e\u{301}")
    }

    @Test("a change is counted once, and the same names again are not a change")
    func revision() {
        let names = GivenNames(sessions: ["revision-test": "x"]), before = GivenNames.revision
        GivenNames.current = names
        GivenNames.current = names
        #expect(GivenNames.revision == before + 1)
        GivenNames.current = GivenNames()
    }
}
