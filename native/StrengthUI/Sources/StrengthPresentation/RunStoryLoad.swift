// Gets a run's story and what the runs before it came to. A past run's samples
// are read once; after that only its handful of numbers.

import Foundation
import StrengthReads

public enum RunStoryLoad {
    /// How many long runs one is held against.
    static let past = 8

    /// The run itself; nil when it is too short, or has nothing to tell a story from.
    public static func run(_ id: String, _ reads: any RunStoryReads) async -> LongRun? {
        guard let run = await reads.longRun(id: id)?.value, run.isLong else { return nil }
        return run
    }

    /// Off the main thread, as it goes through every sample there is.
    public static func story(_ run: LongRun, past: [RunStorySummary] = [], left: RunStatusLeft = .everything, timeZone: TimeZone) async -> RunStory? {
        RunStory.build(run, past: past, left: left, timeZone: timeZone)
    }

    /// The long runs before it, oldest last. One that cannot be read is left out.
    public static func past(before run: LongRun, _ reads: any RunStoryReads) async -> [RunStorySummary] {
        guard let runs = await reads.longRuns(before: run.startedAt, limit: past)?.value else { return [] }
        var out: [RunStorySummary] = []
        for r in runs where r.id != run.id {
            guard !Task.isCancelled else { return [] }
            guard var one = await summary(r.id, reads) else { continue }
            // Said later than the numbers were worked out, perhaps.
            if let said = r.hrSource { one.hasStrap = HeartSource.of(said: said, beats: false, balance: false).isStrap }
            out.append(one)
        }
        return out
    }

    private static func summary(_ id: String, _ reads: any RunStoryReads) async -> RunStorySummary? {
        let key = RunStorySummary.key(id)
        if let kept = await reads.keptStory(key), let one = try? JSONDecoder().decode(RunStorySummary.self, from: kept) { return one }
        guard let run = await reads.longRun(id: id)?.value, let one = RunStorySummary.build(run) else { return nil }
        if let data = try? JSONEncoder().encode(one) { await reads.keepStory(key, data) }
        return one
    }
}
