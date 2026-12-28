// How the two pages are read: the list, then what is known of each run, kept
// from before where it is. Inside a `SavedCopy` read nothing is asked of the
// server. Off the main thread, for it goes over every run.

import Foundation
import StrengthReads

public struct FitnessPage<T: Sendable & Equatable>: Sendable, Equatable {
    public var model: T
    /// Runs that could not be read, or not yet.
    public var missing: Int
    /// Runs there are.
    public var runs: Int

    /// "12 runs could not be read just now."
    public func note(isReading: Bool) -> String? {
        guard missing > 0 else { return nil }
        return isReading ? nil : "\(TrendsText.count(missing, "run")) could not be read just now, and \(missing == 1 ? "is" : "are") not in this."
    }
}

public enum FitnessLoad {
    /// "Reading your runs, 12 of 140".
    public static func progress(_ done: Int, _ all: Int) -> String { "Reading your runs, \(done) of \(all). Each is only read once." }

    public static func fitness(_ reads: any FitnessReads, range: LookBack, today: String, timeZone: TimeZone, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async -> Cached<FitnessPage<Fitness>>? {
        async let anchors = reads.fitnessAnchors()
        async let zones = reads.fitnessZones()
        // What changed since a year ago is said whatever the range, so those runs are always read.
        let year = Dates.dayNumber(today).map { Dates.day(fromNumber: $0 - Fitness.heldDays) }, since = range.since(today).flatMap { s in year.map { min(s, $0) } }
        guard let runs = await reads.fitnessRuns(since: since) else { return nil }
        let wanted = within(runs.value, since)
        let found = await reads.fitnessDigests(of: wanted, digest: RunFitness.digest, progress: progress)
        let own = await zones?.value
        var model = Fitness.build(found.digests, runs: wanted, anchors: await anchors?.value ?? [], zones: own?.zones, range: range, today: today, timeZone: timeZone)
        model.suggestion = own.flatMap(RunningZonesModel.suggestion)
        return Cached(value: FitnessPage(model: model, missing: found.missing, runs: within(runs.value, range.since(today)).count), fetchedAt: runs.fetchedAt, stale: runs.stale)
    }

    public static func climbs(_ reads: any FitnessReads, range: LookBack, today: String, timeZone: TimeZone, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async -> Cached<FitnessPage<Climbs>>? {
        async let lines = reads.fitnessRoutes()
        guard let runs = await reads.fitnessRuns(since: range.since(today)), let routes = await lines else { return nil }
        let has = Set(routes.value.map(\.id)), wanted = within(runs.value, range.since(today)).filter { has.contains($0.id) }
        let found = await reads.fitnessDigests(of: wanted, digest: RunFitness.digest, progress: progress)
        let model = Climbs.build(found.digests, runs: wanted, routes: routes.value, range: range, today: today, timeZone: timeZone)
        return Cached(value: FitnessPage(model: model, missing: found.missing, runs: wanted.count), fetchedAt: min(runs.fetchedAt, routes.fetchedAt), stale: runs.stale ?? routes.stale)
    }

    /// A saved list can hold more than was asked for; a day early in UTC is every zone's.
    private static func within(_ runs: [LongRun], _ since: String?) -> [LongRun] {
        guard let first = since.flatMap(Dates.dayNumber) else { return runs }
        let since = Dates.day(fromNumber: first - 1)
        return runs.filter { $0.startedAt.prefix(10) >= since }
    }
}
