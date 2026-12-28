import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("What a run says")
struct RunStatusLineTests {
    private let run = RunStatus(activityId: "r", on: "2026-12-26", headline: "Most climbing and descending in 12 weeks: {m:1240} up, {m:1300} down.",
                                support: "It was {km:28.1}; the race is {km:50}.")

    @Test("heights and distances are in this phone's unit, and the words stay the server's")
    func units() {
        DistanceUnit.$override.withValue(.km) {
            let line = RunStatusLine(run)
            #expect(line.headline == "Most climbing and descending in 12 weeks: 1,240 m up, 1,300 m down.")
            #expect(line.support == "It was \(EnduranceText.distance(28_100)); the race is \(EnduranceText.distance(50_000)).")
        }
        DistanceUnit.$override.withValue(.mi) {
            #expect(RunStatusLine(run).support?.contains("km") == false)
            #expect(RunStatusLine(run).headline.contains("ft up") == true)
        }
    }

    @Test("text with no mark, or one it does not know, is shown as it came", arguments: ["Easy run, as expected. 38 min.", "{x:1} and {m} and {m:} and {", "{m:abc}"])
    func plain(text: String) {
        #expect(RunStatusLine.words(text) == text)
    }

    @Test("Today has findings only, on the run's own row, for that day and the next")
    func today() {
        func status(_ code: String, _ id: String = "r") -> RunStatus { RunStatus(activityId: id, on: "2026-12-26", code: code, headline: "{km:28.1}") }
        #expect(RunStatusLine.finding(nil) == nil && RunStatusLine.finding(status("quiet")) == nil && RunStatusLine.finding(status("race")) == nil)
        #expect(RunStatusLine.finding(status("longest")) == EnduranceText.distance(28_100))
        let run = DoneActivity(id: "r", title: "Trail run", facts: nil, symbol: "s", word: "Run", spoken: "run done"), days = ["2026-12-26": [run]]
        #expect(DoneActivities.yesterday(days, status("longest"), today: "2026-12-27") == run)
        for (code, id, today) in [("quiet", "r", "2026-12-27"), ("longest", "other", "2026-12-27"), ("longest", "r", "2026-12-26"), ("longest", "r", "2026-12-28")] {
            #expect(DoneActivities.yesterday(days, status(code, id), today: today) == nil)
        }
    }

    @Test("the server's answer decodes, and null is no run")
    func decodes() throws {
        let json = #"{"activity_id":"r","on":"2026-12-26","kind":"quiet","code":"quiet","headline":"Run, as usual. 34 min.","support":null,"also":[],"checked":{"held":"too_short_to_test","held_n":4}}"#
        let status = try JSONDecoder().decode(RunStatus?.self, from: Data(json.utf8))
        #expect(status == RunStatus(activityId: "r", on: "2026-12-26", headline: "Run, as usual. 34 min.", held: "too_short_to_test"))
        let kept = try JSONDecoder().decode(RunStatus?.self, from: JSONEncoder().encode(status))
        #expect(kept == status, "as the phone keeps it")
        // As an earlier version kept it.
        let old = try JSONDecoder().decode(RunStatus.self, from: Data(#"{"activity_id":"r","on":"2026-12-26","headline":"H"}"#.utf8))
        #expect(old.held == nil && old.also.isEmpty)
        #expect(try JSONDecoder().decode(RunStatus?.self, from: Data("null".utf8)) == nil)
    }
}
