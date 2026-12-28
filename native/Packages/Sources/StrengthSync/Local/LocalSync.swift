// The app's side of the local store (ST-167): when a pull runs, and what it
// proves about this phone's own writes. One of these per signed-in account; the
// switch in Settings decides whether there is one at all.
//
//  - Uploads never wait on it, and logging a set never touches it: the set is
//    in the mutation log, which is another file.
//  - While a workout is open no page is asked for. A pull that was wanted
//    meanwhile runs when the workout is over, from the last saved page.
//  - A mutation's overlay goes only when it was acknowledged before a pass
//    began and that pass was whole (contract section 3). The ids are read
//    before the engine is asked, so a pass already running proves nothing.
//  - Everything in the file is a copy. Any doubt about it is answered by not
//    answering (LocalAnswers.swift), and closing deletes it.

import ErrorReports
import Foundation
import StrengthReads
import StrengthStore
import SyncedStore
import SyncPull

/// What a write that skips the log changes on the server: a group of the pull.
public enum SyncedPart: String, Sendable, CaseIterable {
    /// Programs, days, prescriptions, training maxes.
    case plan
    /// Sessions and sets.
    case training
    /// Exercises. Never marked: a day whose exercise is not here yet does not
    /// add up, and a name that is missing is asked for.
    case library
}

/// Whether a page may be asked for now. Read before every request, so it is
/// set at once, not through the actor.
final class PullGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open: Bool
    init(open: Bool) { self.open = open }
    var isOpen: Bool { lock.withLock { open } }
    func set(open now: Bool) { lock.withLock { open = now } }
}

public actor LocalSync {
    let store: LocalStore
    let log: MutationLog
    private let engine: PullEngine
    nonisolated private let gate: PullGate
    private let reporter: ErrorReporter
    private let now: @Sendable () -> Date
    private let onChange: @Sendable () -> Void

    /// Why each group did not finish when it was last asked for; none if it did.
    private(set) var failures: [String: PullFailure] = [:]
    private(set) var closed = false
    /// A mark could not be saved, so nothing here can be trusted to be current.
    private(set) var blind = false
    private var wanted = false
    private var writing: [SyncedPart: Int] = [:]
    private var askedAt: Date?
    /// As the phone last said when a screen asked.
    private(set) var online = true
    private var drainedAt: Date?
    /// When the last pass that got all of the training began, by this phone's clock.
    private var caughtUpAt: Date?

    /// Whether the sets here are what the server had a minute ago or less, which
    /// is when a screen asks for a pull again. Fixing a set from older rows could
    /// write a second fix of one already fixed on another device.
    public var isCaughtUp: Bool { caughtUpAt.map { abs(now().timeIntervalSince($0)) < 60 } ?? false }

    /// Opens the account's file, or starts it again if it does not open: it
    /// holds nothing the server does not. `live`: a workout is open now.
    /// `onChange` is called when a screen may have something new to read.
    public init(directory: URL, log: MutationLog, config: SupabaseConfig, live: Bool,
                accessToken: @escaping @Sendable () async throws -> String,
                send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend,
                pageLimit: Int = 1000, retryDelays: [Duration] = [.seconds(1), .seconds(4)],
                now: @escaping @Sendable () -> Date = { Date() }, reporter: ErrorReporter = NoErrorReporter(),
                onChange: @escaping @Sendable () -> Void) throws {
        let store: LocalStore
        do {
            store = try LocalStore(directory: directory, owner: log.ownerId)
        } catch {
            try LocalStore.erase(directory: directory, owner: log.ownerId)
            store = try LocalStore(directory: directory, owner: log.ownerId)
        }
        let gate = PullGate(open: !live)
        self.store = store
        self.log = log
        self.gate = gate
        self.now = now
        self.reporter = reporter
        self.onChange = onChange
        engine = PullEngine(store: store, config: PostgRESTConfig(url: config.url, anonKey: config.anonKey),
                            accessToken: accessToken, send: send, pageLimit: pageLimit, retryDelays: retryDelays,
                            mayContinue: { gate.isOpen }, reporter: reporter)
    }

    /// Deletes every account's file but `owner`'s.
    public static func forget(directory: URL, except owner: String?) throws {
        try LocalStore.eraseAll(directory: directory, except: owner)
    }

    // MARK: Pulling

    /// Brings the rows up to date. Returns when a pass that began after this
    /// call is over, or at once while a workout is open (it is owed then).
    public func pull() async {
        guard !closed else { return }
        guard gate.isOpen else { wanted = true; return }
        wanted = false
        let began = now()
        askedAt = began
        var acked: [String] = [], marks: [String: Int64] = [:]
        do {
            acked = try log.ackedIds()
            marks = try store.behind()
        } catch { report(error) } // This pass then proves nothing: overlays and marks stay.
        // A write still on its way can land after a page that should hold it.
        for part in writing.keys { marks[part.rawValue] = nil }

        let result = await engine.pull()
        guard !closed else { return }
        note(result)
        if result.finished.contains(SyncedPart.training.rawValue) { caughtUpAt = began }
        do {
            try store.finishPass(settled: result.isWhole ? acked : [], caughtUp: marks.filter { result.finished.contains($0.key) })
        } catch { report(error) }
        onChange()
        if result.failures.values.contains(.paused) {
            wanted = true
            // The workout ended while the pass was stopping for it.
            if gate.isOpen { await pull() }
        }
    }

    /// `pull()`, unless one was asked for in the last `seconds`.
    public func pull(ifOlderThan seconds: TimeInterval) async {
        if let askedAt, abs(now().timeIntervalSince(askedAt)) < seconds { return }
        await pull()
    }

    /// Asked by a screen before it reads: may the rows speak for the server now?
    /// `refreshing` (pulled down) waits for a pull, unless this is still the
    /// first one, which can be years of training. A pull a workout is holding
    /// back leaves the question to the server, where there is one to ask.
    public func canAnswer(refreshing: Bool, online: Bool) async -> Bool {
        self.online = online
        guard !closed else { return false }
        if !gate.isOpen {
            if refreshing { await pull() } else { await pull(ifOlderThan: 60) } // Only noted.
            return !(wanted && online)
        }
        guard refreshing, record() != nil else {
            Task { await pull(ifOlderThan: refreshing ? 0 : 60) }
            return true
        }
        await pull()
        return !(wanted && online)
    }

    /// A workout opened or ended. Takes effect before the next page.
    public nonisolated func setLive(_ live: Bool) {
        gate.set(open: !live)
        if !live { Task { await resume() } }
    }

    private func resume() async { if wanted { await pull() } }

    /// The upload worker's status: pull once each time it has emptied its queue
    /// of something, so the rows soon hold what was sent.
    public func uploads(_ status: UploadStatus) async {
        guard status.state == .idle, let at = status.lastSyncedAt, at != drainedAt else { return }
        drainedAt = at
        await pull()
    }

    private func note(_ result: PullResult) {
        // A pass that stopped says why once; the groups after it were not asked.
        let end = result.failures.values.first { if case .refused = $0 { false } else { true } }
        for group in StreamGroup.all.map(\.name) {
            if result.finished.contains(group) {
                failures[group] = nil
            } else if let why = result.failures[group] ?? end, why != .paused, why != .stopped {
                failures[group] = why
            }
        }
    }

    // MARK: Writes that are in no log

    func began(_ parts: [SyncedPart]) {
        for part in parts { writing[part, default: 0] += 1 }
        mark(parts)
    }

    /// Marked again: a pass may have finished since `began`, before the write
    /// landed.
    func ended(_ parts: [SyncedPart]) {
        for part in parts { writing[part] = (writing[part] ?? 1) == 1 ? nil : writing[part]! - 1 }
        mark(parts)
        Task { await pull() }
    }

    func mark(_ parts: [SyncedPart]) {
        guard !closed, !parts.isEmpty else { return }
        do { try store.markBehind(parts.map(\.rawValue)) } catch {
            blind = true
            report(error)
        }
    }

    // MARK: Closing

    /// Signed out, another account, or switched off: no page is saved after
    /// this returns, and the file is gone.
    public func close() async {
        guard !closed else { return }
        closed = true
        await engine.stop()
        do { try store.erase() } catch { report(error) } // `forget` at the next launch.
    }

    func report(_ error: Error) {
        reporter.report(ErrorEvents.failedRead(read: "local_store", status: nil, code: nil, undecodable: error is DecodingError))
    }
}
