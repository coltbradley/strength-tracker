// One pull: what is new at Garmin since the server's checkpoints, handed to the
// server. The Swift port of `runGarmin` (supabase/functions/endurance-sync/
// ingest.ts), which the Mac runs; native/fixtures/garmin-pull.json holds the
// two to the same requests in the same order. Why each step is the way it is
// (oldest first, starts saved before the work, gaps, overlap) is written there.
//
// What a phone does differently:
//   - A budget is looked at between requests, never inside one. Work it leaves
//     is the next run's: no error, and no success recorded either, since iOS
//     gives background work seconds.
//   - Cancelled (the app lost its background time, or a lifting session
//     started) throws CancellationError and records nothing. Every step before
//     it is saved, so the next run goes on from there.
//   - The server opens Garmin's ZIP, so there is no archive or FIT code here.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RunLimits: Equatable, Sendable {
    var downloads = 25
    var listPages = 20
    var wellnessDays = 30
    /// Days per weight request; nil is one request for the whole range.
    var weightChunkDays: Int?
    var floorDays = 400
    /// The whole run.
    var seconds: TimeInterval = 600
    /// Listing and downloads get this much of it, so a long catch-up still
    /// leaves time for the days since.
    var activitySeconds: TimeInterval = 420

    /// The app is open.
    static let foreground = RunLimits()
    /// BGAppRefreshTask: about 30 seconds from iOS, less the work around it.
    static let refresh = RunLimits(downloads: 5, listPages: 3, wellnessDays: 7, seconds: 20, activitySeconds: 12)
    /// BGProcessingTask: minutes, usually while charging.
    static let catchUp = RunLimits(downloads: 300, listPages: 200, wellnessDays: 400, weightChunkDays: 365,
                                   seconds: 1500, activitySeconds: 1200)
}

struct RunResult: Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case ok, partial, failed, unfinished, disabled
        case notConnected = "not_connected"
    }

    struct Activities: Equatable, Sendable {
        var listed = 0, listPages = 0, listCapped = false
        var inserted = 0, duplicates = 0, alreadyHeld = 0, repaired = 0, upgraded = 0
        var summaryOnly = 0, noFile = 0, nonFitFile = 0, deferred = 0

        var json: JSON {
            func n(_ v: Int) -> JSON { .number(Double(v)) }
            return .object([
                "listed": n(listed), "list_pages": n(listPages), "list_capped": .bool(listCapped), "inserted": n(inserted),
                "duplicates": n(duplicates), "already_held": n(alreadyHeld), "repaired": n(repaired), "upgraded": n(upgraded),
                "summary_only": n(summaryOnly), "no_file": n(noFile), "non_fit_file": n(nonFitFile), "deferred": n(deferred),
            ])
        }
    }

    var status: Status
    var activities = Activities()
    var wellnessDays = 0
    var weights = 0
    /// What came of asking for VO2 max and the threshold; empty when neither was due. Never a failure of the run.
    var fitness: [String: JSON] = [:]
    var failures: [GarminFailure] = []
    /// Something is queued that another run would get to now.
    var workLeft = false
    var keyExpiresAt: String?

    var retryable: Bool { status == .partial || failures.allSatisfy(\.retryable) }
    var retryAfter: Int? { failures.compactMap(\.retryAfter).max() }
}

/// Used once, by one caller: `GarminAccount` never has two.
final class GarminRun {
    private static let overlap: TimeInterval = 48 * 3600
    private static let firstDays = 30
    private static let stageOverlapDays = 2
    private static let windowDays = 90
    private static let wellnessChunk = 7
    private static let maxGaps = 100
    private static let weightBatch = 2000
    /// Garmin refuses a VO2 max range over 367 days.
    private static let vo2MaxRange = 366
    /// The first time, a year back: one request.
    private static let fitnessFirstDays = 365

    private let garmin: GarminClient
    private let server: IngestServer
    private let token: String
    private let key: String
    private var bearer: Bearer?
    private let saveBearer: @Sendable (Bearer?) async throws -> Void
    private let limits: RunLimits
    private let clock: @Sendable () -> TimeInterval
    private let started: TimeInterval
    private let now: Date

    private var result = RunResult(status: .ok)
    /// Status writes that failed. Never thrown: imports are idempotent, so the
    /// run goes on and sends what they would have said with its outcome.
    private var bookkeepingErrors: [String] = []
    private var repair: [String: JSON] = [:]

    init(key: String, ingestToken: String, bearer: Bearer?, garmin: GarminClient, server: IngestServer, limits: RunLimits,
         clock: @escaping @Sendable () -> TimeInterval, saveBearer: @escaping @Sendable (Bearer?) async throws -> Void) {
        self.key = key
        self.token = ingestToken
        self.bearer = bearer
        self.garmin = garmin
        self.server = server
        self.limits = limits
        self.clock = clock
        self.saveBearer = saveBearer
        started = clock()
        now = garmin.now()
    }

    private func left(_ seconds: TimeInterval) -> Bool { clock() - started < seconds }

    // MARK: The run

    /// `scheduled` runs honour what the server remembers from earlier ones: the
    /// key Garmin last refused, and how long it asked to be left alone.
    func run(scheduled: Bool) async throws -> RunResult {
        let connection = try await op("connection")["connection"]
        guard let connection, connection != .null else { return RunResult(status: .notConnected) }
        guard connection["enabled"]?.bool == true else { return RunResult(status: .disabled) }
        result.keyExpiresAt = connection["key_expires_at"]?.string
        if scheduled, let hold = connection["hold"], let held = held(by: hold) { return stopped(held) }

        await bookkeep(["last_attempt_at": .string(Days.stamp(now)), "key_expires_at": .text(result.keyExpiresAt)])
        do {
            if bearer?.usable(for: key, at: now) != true { try await mint() }
        } catch let e as GarminFailure {
            var patch = failurePatch([e])
            if e.keyRefused {
                patch["last_result"] = .object(["credential_rejected": .object([
                    "at": .string(Days.stamp(now)), "http_status": .int(e.status), "key_tag": .string(GarminKey.rejectedTag(key)),
                    "note": .string("Garmin rejected this key. Scheduled pulls wait until the key changes; one you ask for still tries it."),
                ])])
            }
            await bookkeep(repair.merging(patch) { $1 })
            return stopped(e)
        }

        let progress = try await op("progress")["progress"] ?? .null
        try await activities(progress)
        try await wellness(progress)
        try await weight(progress)
        try await fitness(progress)
        try Task.checkCancellation()

        let failed = !result.failures.isEmpty
        var patch = ["retry_after": retryAt(result.retryAfter), "last_result": summary]
        if failed {
            result.status = .failed
            patch.merge(failurePatch(result.failures)) { $1 }
        } else if !bookkeepingErrors.isEmpty {
            result.status = .partial
            patch.merge([
                "last_error": .string(String("Status bookkeeping failed (\(bookkeepingErrors.joined(separator: " | "))); the data this run fetched is saved, and the next run repeats the bookkeeping.".prefix(500))),
                "last_error_at": .string(Days.stamp(now)), "last_error_retryable": .bool(true),
            ]) { $1 }
        } else if result.status == .ok {
            patch.merge(["last_success_at": .string(Days.stamp(now)), "last_error": .null, "last_error_at": .null, "last_error_retryable": .null]) { $1 }
        }
        let saved = await bookkeep(repair.merging(patch) { $1 })
        if !saved, result.status == .ok { result.status = .partial }
        return result
    }

    private var summary: JSON {
        var out: [String: JSON] = [
            "activities": result.activities.json, "wellness_days": .int(result.wellnessDays), "weights_inserted": .int(result.weights),
        ]
        if skippedWeights > 0 {
            out["weights_skipped"] = .object(["count": .int(skippedWeights), "reason": .string(
                "Garmin sent no UTC time (timestampGMT) for these readings, only local wall-clock time, so they were not placed.")])
        }
        if !result.fitness.isEmpty { out["fitness"] = .object(result.fitness) }
        if !bookkeepingErrors.isEmpty { out["bookkeeping_errors"] = .array(bookkeepingErrors.prefix(5).map(JSON.string)) }
        return .object(out)
    }

    private func stopped(_ e: GarminFailure) -> RunResult {
        result.status = .failed
        result.failures = [e]
        return result
    }

    private func held(by hold: JSON) -> GarminFailure? {
        if let rejected = hold["rejected"], rejected["key_tag"]?.string == GarminKey.rejectedTag(key) {
            return GarminFailure(source: .key, message: "Garmin refused this key earlier.", status: rejected["http_status"]?.whole ?? 401, retryable: false)
        }
        if let until = Days.instant(hold["retry_after"]?.string), until > now {
            return GarminFailure(source: .garmin, message: "Garmin asked to be left alone for now.", status: 429, retryable: true,
                                 retryAfter: Int(until.timeIntervalSince(now).rounded(.up)))
        }
        return nil
    }

    // MARK: Garmin and the server

    private func op(_ name: String, _ fields: [String: JSON] = [:]) async throws -> JSON {
        try await server.op(name, fields, token: token)
    }

    private func mint() async throws {
        let made = try await garmin.mint(key)
        bearer = made
        await cache(made, "token cache save failed")
    }

    private func cache(_ value: Bearer?, _ what: String) async {
        // Never the error's text, which could quote what it failed to keep.
        do { try await saveBearer(value) } catch { bookkeepingErrors.append(what) }
    }

    /// One request, with the bearer renewed once when it is refused.
    private func get(_ path: String, _ what: String, accept: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        do {
            return try await garmin.get(path, what, bearer: bearer?.token ?? "", accept: accept)
        } catch let e as GarminFailure where e.source == .garmin && e.status == 401 {
            await cache(nil, "token cache drop failed")
            try await mint()
            return try await garmin.get(path, what, bearer: bearer?.token ?? "", accept: accept)
        }
    }

    private func json(_ path: String, _ what: String) async throws -> JSON? {
        let (data, response) = try await get(path, what)
        if data.allSatisfy({ [0x20, 0x09, 0x0a, 0x0d].contains($0) }) { return nil }
        guard let body = JSON.parse(data) else {
            throw GarminFailure(source: .garmin, message: "Garmin's answer for \(what) was not JSON.", status: response.statusCode, retryable: true)
        }
        return body
    }

    // MARK: What the owner's status row says

    @discardableResult
    private func bookkeep(_ patch: [String: JSON]) async -> Bool {
        do {
            _ = try await op("status", ["patch": .object(patch)])
            for k in patch.keys { repair[k] = nil }
            return true
        } catch {
            repair.merge(patch) { $1 }
            let said = (error as? GarminFailure)?.message ?? "interrupted"
            bookkeepingErrors.append(String("status: \(said)".prefix(300)))
            return false
        }
    }

    private func retryAt(_ seconds: Int?) -> JSON { .text(seconds.map { Days.stamp(now.addingTimeInterval(Double($0))) }) }

    private func failurePatch(_ failures: [GarminFailure]) -> [String: JSON] {
        [
            "last_error": .string(String(failures.map(\.message).joined(separator: " | ").prefix(500))),
            "last_error_at": .string(Days.stamp(now)), "last_error_retryable": .bool(failures.allSatisfy(\.retryable)),
            "retry_after": retryAt(failures.compactMap(\.retryAfter).max()),
        ]
    }

    /// One stage's failure never costs the others. Only a cancelled run stops here.
    private func record(_ error: Error, _ prefix: String = "") throws {
        try Task.checkCancellation()
        if error is CancellationError { throw error }
        var f = error as? GarminFailure
            ?? GarminFailure(source: .server, message: (error as? UnreadableFile)?.message ?? "Something went wrong here.", status: nil, retryable: true)
        f.message = prefix + f.message
        result.failures.append(f)
    }

    // MARK: Activities

    private struct Listing {
        var rows: [JSON] = []
        /// Where the next run lists from, when this one did not get to today.
        var resume: Date?
        var ranOutOfTime = false
        var window = ""
    }

    /// The activity list a window at a time, oldest first. Only windows listed
    /// to their end are used: Garmin lists newest first, so half a window would
    /// be its newest half, again, on every run.
    private func list(from since: Date) async throws -> Listing {
        var out = Listing()
        var from = Days.of(since), resume = since
        let end = Days.of(now.addingTimeInterval(Days.length))
        while from <= end {
            let to = min(Days.add(from, Self.windowDays - 1), end)
            var rows: [JSON] = [], complete = false, start = 0
            while result.activities.listPages < limits.listPages {
                guard left(limits.activitySeconds) else {
                    out.ranOutOfTime = true
                    break
                }
                let (data, response) = try await get(
                    "/activitylist-service/activities/search/activities?start=\(start)&limit=\(GarminClient.page)&startDate=\(from)&endDate=\(to)",
                    "the activity list")
                let page = try GarminClient.activityPage(data, response)
                result.activities.listPages += 1
                rows += page
                start += GarminClient.page
                if page.count < GarminClient.page {
                    complete = true
                    break
                }
            }
            guard complete else {
                out.resume = resume
                out.window = "\(from) to \(to)"
                break
            }
            out.rows += rows
            from = Days.add(to, 1)
            resume = Days.start(from)
        }
        return out
    }

    private func activities(_ progress: JSON) async throws {
        do {
            let r = try await op("repair", ["limit": .int(limits.downloads)])
            result.activities.repaired += r["repaired"]?.whole ?? 0
            for e in r["errors"]?.array ?? [] {
                result.failures.append(GarminFailure(source: .server, message: e["message"]?.string ?? "A stored activity could not be finished.",
                                                     status: e["status"]?.whole, retryable: e["retryable"]?.bool ?? true))
            }
        } catch { try record(error) }

        let newest = Days.instant(try await op("newest")["started_at"]?.string)
        let normal = newest.map { min($0, now).addingTimeInterval(-Self.overlap) } ?? now.addingTimeInterval(-Double(Self.firstDays) * Days.length)
        let pending = Days.instant(progress["activities_pending_from"]?.string)
        let floor = now.addingTimeInterval(-Double(limits.floorDays) * Days.length)
        let since = max(min(normal, pending ?? normal), floor)
        if since < normal, pending != since {
            await bookkeep(["activities_pending_from": .string(Days.stamp(since))])
        }

        var stoppedAt: Date?
        let gapsBefore = (progress["activity_gaps"]?.object ?? [:]).compactMapValues(\.string)
        var gaps = gapsBefore
        do {
            let listing = try await list(from: since)
            result.activities.listed = listing.rows.count
            if let resume = listing.resume {
                result.workLeft = true
                if listing.ranOutOfTime {
                    result.status = .unfinished
                } else {
                    result.activities.listCapped = true
                    if resume == since || pending.map({ resume <= $0 }) == true {
                        result.failures.append(GarminFailure(source: .garmin, message: "Garmin lists more activities from \(listing.window) than one sync may read, so it cannot get past them.",
                                                             status: nil, retryable: false))
                    }
                }
            } else {
                // Listed to today and not there: deleted at Garmin.
                let ids = Set(listing.rows.compactMap { $0["activityId"]?.id })
                gaps = gaps.filter { id, start in
                    ids.contains(id) || (Days.instant(start) ?? .distantPast) < since.addingTimeInterval(Days.length)
                }
            }
            let oldestFirst = listing.rows.enumerated().sorted {
                let a = $0.element["startTimeGMT"]?.string ?? "", b = $1.element["startTimeGMT"]?.string ?? ""
                return a == b ? $0.offset < $1.offset : a < b
            }
            var downloads = 0
            for (_, activity) in oldestFirst {
                try await one(activity, downloads: &downloads, stoppedAt: &stoppedAt, gaps: &gaps)
            }
            if let resume = listing.resume, stoppedAt == nil { stoppedAt = resume }
        } catch {
            try record(error)
            if stoppedAt == nil { stoppedAt = since }
        }

        gaps = Dictionary(uniqueKeysWithValues: gaps.sorted { $0.value < $1.value }.prefix(Self.maxGaps).map { ($0.key, $0.value) })
        if gaps != gapsBefore { await bookkeep(["activity_gaps": .object(gaps.mapValues(JSON.string))]) }
        if let stoppedAt {
            await bookkeep(["activities_pending_from": .string(Days.stamp(stoppedAt))])
        } else if pending != nil || since < normal {
            await bookkeep(["activities_pending_from": .null])
        }
    }

    /// Throws only when every later activity would fail the same way.
    private func one(_ activity: JSON, downloads: inout Int, stoppedAt: inout Date?, gaps: inout [String: String]) async throws {
        guard let id = activity["activityId"]?.id else { return }
        let start = Days.garminStart(activity["startTimeGMT"]?.string)
        var held: JSON?
        do {
            held = try await op("find", ["id": .string(id)])["held"].flatMap { $0 == .null ? nil : $0 }
            if let held, held["details_pending"]?.bool != true {
                result.activities.alreadyHeld += 1
                gaps[id] = nil
                return
            }
            guard downloads < limits.downloads, left(limits.activitySeconds) else {
                result.activities.deferred += 1
                result.workLeft = true
                if stoppedAt == nil { stoppedAt = start }
                return
            }
            downloads += 1
            let (file, _) = try await get("/download-service/files/activity/\(queryValue(id))", "activity \(id)", accept: "*/*")
            let stored = try await server.file(file, id: id, name: activity["activityName"]?.string, token: token)["result"]
            gaps[id] = nil
            if let day = start.map(Days.of), ["inserted", "duplicate"].contains(stored?["status"]?.string) { newRunDay = min(newRunDay ?? day, day) }
            switch stored?["status"]?.string {
            case "inserted": result.activities.inserted += 1
            case "duplicate": result.activities.duplicates += 1
            case "repaired": result.activities.repaired += 1
            case "upgraded": result.activities.upgraded += 1
            default: result.activities.alreadyHeld += 1
            }
        } catch {
            let failure = error as? GarminFailure, unreadable = error as? UnreadableFile
            if (failure == nil && unreadable == nil) || failure?.retryable == true || failure?.authRefused == true {
                if stoppedAt == nil { stoppedAt = start }
                throw error
            }
            // Garmin has no file for it, or not one the server reads: its
            // summary stands in, and a later file replaces it in place.
            let noFile = failure?.source == .garmin && failure?.status == 404
            var summaryHeld = held?["needs_file"]?.bool == true
            if noFile || unreadable != nil, held == nil {
                do {
                    if try await op("summary", ["summary": activity])["held"]?.bool == true {
                        result.activities.summaryOnly += 1
                        summaryHeld = true
                    }
                } catch { try record(error, "activity \(id) summary: ") }
            }
            if held != nil || summaryHeld { gaps[id] = nil } else if let start { gaps[id] = Days.stamp(start) }
            if noFile, summaryHeld {
                result.activities.noFile += 1
            } else if unreadable?.nonFit == true, summaryHeld {
                result.activities.nonFitFile += 1
            } else {
                try record(error, "activity \(id): ")
            }
        }
    }

    // MARK: Resting heart rate, overnight HRV and sleep

    private func wellness(_ progress: JSON) async throws {
        var daysLeft = limits.wellnessDays
        func more() -> Bool { daysLeft > 0 && left(limits.seconds) }

        /// The last day done; the day before `from` when none was.
        func chunk(_ from: String, through end: String) async throws -> String {
            let n = min(Self.wellnessChunk, daysLeft, Days.between(from, end) + 1)
            let hrv = GarminReadings.hrv(try await json("/hrv-service/hrv/daily/\(from)/\(Days.add(from, n - 1))", "HRV"))
            var rows: [JSON] = [], done = 0
            for i in 0..<n where left(limits.seconds) {
                let day = Days.add(from, i)
                let resting = GarminReadings.restingHR(try await json("/wellness-service/wellness/dailyHeartRate?date=\(day)", "resting heart rate"))
                guard left(limits.seconds) else { break }
                let sleep = GarminReadings.sleepSeconds(try await json("/sleep-service/sleep/dailySleep?date=\(day)", "sleep"))
                done = i + 1
                if resting == nil, sleep == nil, hrv[day] == nil { continue }
                rows.append(.object([
                    "day": .string(day), "source": .string("garmin"), "origin": .string("garmin_api"), "resting_hr": .int(resting),
                    "hrv_overnight_ms": hrv[day].map(JSON.number) ?? .null, "sleep_s": .int(sleep),
                ]))
            }
            if !rows.isEmpty { _ = try await op("wellness", ["rows": .array(rows)]) }
            result.wellnessDays += rows.count
            daysLeft -= max(done, 1)
            return Days.add(from, done - 1)
        }

        let today = Days.of(now), floor = Days.of(now.addingTimeInterval(-Double(limits.floorDays) * Days.length))
        var next = progress["wellness_backfill_next"]?.string
        do {
            var through = progress["wellness_through"]?.string
            let forward: String
            if let through {
                forward = max(Days.add(through, -Self.stageOverlapDays), floor)
            } else {
                // Never fetched: today, and the month before it as an older
                // range whose start is saved before any request.
                forward = today
                let first = max(Days.add(today, 1 - Self.firstDays), floor)
                if next == nil, first < today {
                    next = first
                    await bookkeep(["wellness_backfill_next": .string(first), "wellness_backfill_from": .string(first)])
                }
            }
            var from = forward
            while from <= today, more() {
                let last = try await chunk(from, through: today)
                if last < from { break }
                if through.map({ last > $0 }) ?? true {
                    await bookkeep(["wellness_through": .string(last)])
                    through = last
                }
                from = Days.add(last, 1)
            }
            if from <= today { result.workLeft = true }

            let end = Days.add(forward, -1)
            while let start = next, start <= end, more() {
                let last = try await chunk(start, through: end)
                if last < start { break }
                let following = Days.add(last, 1)
                next = following > end ? nil : following
                await bookkeep(next == nil
                    ? ["wellness_backfill_next": .null, "wellness_backfill_from": .null]
                    : ["wellness_backfill_next": .text(next)])
            }
            if let start = next, start > end {
                next = nil
                await bookkeep(["wellness_backfill_next": .null, "wellness_backfill_from": .null])
            }
            if next != nil { result.workLeft = true }
        } catch { try record(error) }
    }

    // MARK: VO2 max and the threshold heart rate

    /// GMT day of the oldest activity this run brought in: a VO2 max can only be new from there.
    private var newRunDay: String?

    /// Extras: last, and only after a run Garmin otherwise answered. Garmin
    /// saying no, nothing or something else is remembered (a week, or a day when
    /// it may pass) and is never a failure of the run.
    private func fitness(_ progress: JSON) async throws {
        // A server from before this does not name it, and could not store it.
        guard let known = progress["vo2max_through"], result.status == .ok, left(limits.seconds),
              !result.failures.contains(where: { $0.retryable || $0.authRefused }) else { return }
        func due(_ name: String) -> Bool { Days.instant(progress[name]?.string).map { $0 <= now } ?? true }
        func wait(_ name: String) -> JSON {
            let soon = ["later", "not_saved"].contains(result.fitness[name]?.string ?? "")
            return .string(Days.stamp(now.addingTimeInterval((soon ? 1 : 7) * Days.length)))
        }
        /// One question: what was said, or nil and why nothing was.
        func ask<T>(_ name: String, _ path: String, _ what: String, _ parse: (JSON?) -> T?) async throws -> T? {
            do {
                let said = parse(try await json(path, what))
                result.fitness[name] = .string(said == nil ? "unreadable" : "read")
                return said
            } catch let e as GarminFailure {
                result.fitness[name] = .string(e.retryable ? "later" : "refused")
                return nil
            }
        }
        /// Storing it is the server's, which reports its own failures.
        func keep(_ name: String, _ op: String, _ fields: [String: JSON]) async throws -> JSON? {
            do { return try await self.op(op, fields) } catch let e as GarminFailure where e.source != .garmin && e.source != .key {
                result.fitness[name] = .string("not_saved")
                return nil
            }
        }

        var patch: [String: JSON] = [:]
        let today = Days.of(now), through = known.string
        if due("vo2max_ask_after"), through.map({ $0 < today }) ?? true || newRunDay != nil {
            let first = Days.add(today, -Self.fitnessFirstDays)
            var from = through.map { Days.add($0, -Self.stageOverlapDays) } ?? first
            // A GMT day can be one ahead of the athlete's.
            if let newRunDay { from = min(from, Days.add(newRunDay, -1)) }
            from = max(from, Days.of(now.addingTimeInterval(-Double(limits.floorDays) * Days.length)))
            if from < first { await bookkeep(["vo2max_through": .string(from)]) }
            var days = 0
            while from <= today, left(limits.seconds) {
                let to = min(Days.add(from, Self.vo2MaxRange - 1), today)
                guard let said = try await ask("vo2max", "/metrics-service/metrics/maxmet/daily/\(from)/\(to)?sport=RUNNING", "VO2 max", GarminReadings.vo2Max) else { break }
                let rows = said.filter { $0.day >= from && $0.day <= to }.map { JSON.object(["day": .string($0.day), "vo2max_running": .number($0.value)]) }
                if !rows.isEmpty, try await keep("vo2max", "vo2max", ["rows": .array(rows)]) == nil { break }
                days += rows.count
                result.fitness["vo2max_days"] = .int(days)
                patch["vo2max_through"] = .string(to)
                from = Days.add(to, 1)
                if from <= today { await bookkeep(["vo2max_through": .string(to)]) }
            }
            if let said = result.fitness["vo2max"]?.string {
                if said != "read" {
                    patch["vo2max_ask_after"] = wait("vo2max")
                } else if progress["vo2max_ask_after"]?.string != nil {
                    patch["vo2max_ask_after"] = .null
                }
            }
        }
        // Turned away just now: one question less.
        if due("threshold_ask_after"), result.fitness["vo2max"]?.string != "later", left(limits.seconds) {
            let said = try await ask("threshold", "/biometric-service/heartRateZones/v2", "heart rate zones", GarminReadings.threshold)
            if case .some(.some(let bpm)) = said, try await keep("threshold", "threshold", ["bpm": .int(bpm)])?["proposed"]?.bool == true {
                result.fitness["threshold"] = .string("proposed")
            }
            patch["threshold_ask_after"] = wait("threshold")
        }
        if !patch.isEmpty { await bookkeep(patch) }
    }

    // MARK: Scale weight

    private var skippedWeights = 0

    private func weight(_ progress: JSON) async throws {
        do {
            let today = Days.of(now), floor = Days.of(now.addingTimeInterval(-Double(limits.floorDays) * Days.length))
            let through = progress["weight_through"]?.string, pending = progress["weight_pending_from"]?.string
            var first = max(through.map { Days.add($0, -Self.stageOverlapDays) } ?? Days.add(today, 1 - Self.firstDays), floor)
            if let pending, pending < first { first = max(pending, floor) }
            if first != pending { await bookkeep(["weight_pending_from": .string(first)]) }
            var from = first
            while from <= today {
                guard left(limits.seconds) else {
                    if result.status == .ok { result.status = .unfinished }
                    result.workLeft = true
                    return
                }
                let to = limits.weightChunkDays.map { min(Days.add(from, $0 - 1), today) } ?? today
                let read = GarminReadings.weights(try await json("/weight-service/weight/range/\(from)/\(to)?includeAll=true", "weight"))
                for at in stride(from: 0, to: read.samples.count, by: Self.weightBatch) {
                    let batch = Array(read.samples[at..<min(at + Self.weightBatch, read.samples.count)])
                    result.weights += try await op("weight", ["samples": .array(batch)])["inserted"]?.whole ?? 0
                }
                skippedWeights += read.skipped
                from = Days.add(to, 1)
                if from <= today { await bookkeep(["weight_pending_from": .string(from)]) }
            }
            await bookkeep((through.map { today > $0 } ?? true)
                ? ["weight_pending_from": .null, "weight_through": .string(today)] : ["weight_pending_from": .null])
        } catch { try record(error) }
    }
}
