import Foundation
import Testing
@testable import GarminDelivery

/// scripts/garmin-workouts/examples, found from this file's path so the
/// contract is checked against the JSON the script actually delivers.
let examplesDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("scripts/garmin-workouts/examples")

@Suite("Garmin delivery seam")
struct WorkoutDeliveryTests {
    @Test("every example deliver.mjs ships decodes and round-trips")
    func examples() throws {
        let files = try FileManager.default.contentsOfDirectory(at: examplesDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(files.count >= 2)
        for file in files {
            let w = try JSONDecoder().decode(RunWorkout.self, from: Data(contentsOf: file))
            let again = try JSONDecoder().decode(RunWorkout.self, from: JSONEncoder().encode(w))
            #expect(again == w, "\(file.lastPathComponent)")
        }
    }

    @Test("the pace example reads as the script's README describes it")
    func pace() throws {
        let w = try JSONDecoder().decode(RunWorkout.self, from: Data(contentsOf: examplesDir.appendingPathComponent("pace-intervals.json")))
        #expect(w.target == .pace)
        #expect(w.stepLines == [
            "Warmup 15 min, open",
            "5 × [Interval 1000 m, pace 260-250 s/km; Recovery 2 min, open]",
            "Cooldown 10 min, open",
        ])
    }

    @Test("a step needs exactly one duration and at most one target")
    func structure() {
        let both = #"{"kind":"interval","duration":{"time_s":60,"distance_m":200}}"#
        let twoTargets = #"{"kind":"interval","duration":{"time_s":60},"target":{"bpm":[1,2],"watts":[3,4]}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WorkoutStep.self, from: Data(both.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WorkoutStep.self, from: Data(twoTargets.utf8)) }
    }

    @Test("the placeholder never claims a copy")
    func placeholder() async {
        let d = NotBuiltDelivery()
        let w = RunWorkout(name: "x", target: .hr, steps: [])
        let receipt = await d.deliver(w)
        guard case .notCopied = receipt else {
            Issue.record("placeholder claimed \(receipt)")
            return
        }
        #expect(receipt.message.hasPrefix("NOT copied to your watch: "))
        #expect(await d.deviceStatus() == .unavailable(reason: NotBuiltDelivery.reason))
    }
}

@Suite("Garmin preview robustness")
struct WorkoutPreviewRobustnessTests {
    @Test("an out-of-range duration previews instead of trapping")
    func hugeDuration() throws {
        let json = #"{"name":"x","target":"hr","steps":[{"kind":"active","duration":{"time_s":1e20}},{"kind":"rest","duration":{"time_s":90.5}}]}"#
        let w = try JSONDecoder().decode(RunWorkout.self, from: Data(json.utf8))
        #expect(w.stepLines.count == 2)
        #expect(w.stepLines[1] == "Rest 90.5 s, open")
    }
}
