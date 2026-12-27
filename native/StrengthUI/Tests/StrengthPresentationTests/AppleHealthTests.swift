import Foundation
import Testing
@testable import StrengthPresentation

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let id = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"

private func workout(_ n: Int) -> HealthWorkout {
    HealthWorkout(sessionId: UUID().uuidString, start: start, end: start.addingTimeInterval(Double(n + 1)))!
}

@Suite("Apple Health")
struct AppleHealthTests {
    @Test func aFinishedSessionIsOneWorkoutUnderItsOwnId() throws {
        let w = try #require(HealthWorkout(sessionId: id, start: start, end: start.addingTimeInterval(3600)))
        #expect(w.sessionId == id.lowercased())
        #expect(w.end.timeIntervalSince(w.start) == 3600)
    }

    @Test func nothingIsMadeUpForASessionThatDoesNotAddUp() {
        #expect(HealthWorkout(sessionId: id, start: nil, end: start) == nil)
        #expect(HealthWorkout(sessionId: id, start: start, end: start) == nil)
        #expect(HealthWorkout(sessionId: id, start: start, end: start.addingTimeInterval(-1)) == nil)
        #expect(HealthWorkout(sessionId: "x", start: start, end: start.addingTimeInterval(1)) == nil)
    }

    @Test func aSessionWaitsOnceAndSurvivesARestart() throws {
        let w = workout(0), other = workout(1)
        var queue = HealthQueue()
        queue.add(w)
        queue.add(w)
        queue.add(other)
        #expect(queue.waiting == [w, other])
        var back = try JSONDecoder().decode(HealthQueue.self, from: JSONEncoder().encode(queue))
        #expect(back == queue)
        back.saved(w.sessionId)
        #expect(back.waiting == [other])
    }

    @Test func theOldestGoFirstWhenHealthNeverTakesThem() {
        var queue = HealthQueue()
        let all = (0..<HealthQueue.limit + 2).map(workout)
        for w in all { queue.add(w) }
        #expect(queue.waiting == Array(all.dropFirst(2)))
    }

    @Test func theFooterSaysWhatHappens() {
        #expect(HealthAccess.allowed.footer(isOn: true, waiting: 2).hasSuffix("2 waiting to be saved."))
        #expect(!HealthAccess.allowed.footer(isOn: false, waiting: 2).contains("waiting"))
        #expect(HealthAccess.notAsked.footer(isOn: false, waiting: 0).contains("Nothing is read"))
        #expect(HealthAccess.refused.footer(isOn: false, waiting: 0).contains("Health app"))
        #expect(HealthAccess.failed.footer(isOn: false, waiting: 0).contains("Nothing is saved"))
    }
}
