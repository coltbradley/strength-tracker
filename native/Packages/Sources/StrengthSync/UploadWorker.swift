// The upload worker (spec §4 "Upload worker"), performing TODAY the same
// server writes the PWA performs, one per request, in log order.
//
//  - accepted or duplicate -> acked ("Saved": the server has that exact UUID)
//  - retry (network, 5xx, a refresh that THREW) -> pending, flush stops,
//    backoff. Never becomes dead by itself.
//  - rejected -> dead, kept in the log, visible, exportable. The worker keeps
//    going past it: independent writes behind a dead one still flow.
//  - unsupported (the server will not run this name or version now) -> HELD,
//    never dead, never sent another way (docs/rules/offline.md). Kept in the
//    log, visible and exported, and asked again under the SAME wire id: on
//    launch (how an app update arrives), on foreground (`releaseHeld`) and on
//    a capped backoff. Writes that do not depend on it keep flowing; writes
//    that do wait behind it, as they wait behind anything not yet acked.
//  - a write whose parent is dead becomes dead (parent_dead); a void is never
//    sent before its replacement landed.
//  - identity: the log belongs to ONE account. If the live identity is not
//    that account, or not known yet, nothing is sent: HELD, never dropped,
//    never stamped as someone else.

import ErrorReports
import Foundation
import StrengthStore

/// Each write behind a protocol, so each flips to the server mutation
/// functions (feat/mutation-contract) one at a time as they land.
public protocol MutationTransport: Sendable {
    /// nil on success (including "already there").
    func send(_ m: Mutation) async -> TransportError?
    /// true: a valid session exists after refreshing. false: the server said
    /// there is none. THROWS when we never found out (network), which keeps
    /// the write retryable.
    func refreshAuth() async throws -> Bool
}

public struct UploadStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable { case idle, sending, waitingToRetry, held }
    public var state: State
    /// false until a flush has actually asked the server something this run:
    /// the header shows a neutral mark, never a tick, until then.
    public var known: Bool
    public var lastError: String?
    public var lastSyncedAt: Date?
    public init(state: State, known: Bool, lastError: String?, lastSyncedAt: Date?) {
        self.state = state
        self.known = known
        self.lastError = lastError
        self.lastSyncedAt = lastSyncedAt
    }
}

public actor UploadWorker {
    public let log: MutationLog
    let transport: MutationTransport
    let currentUserId: @Sendable () -> String?
    let retryDelays: [Duration]
    /// How long held writes wait before they are asked again, capped at the last.
    let heldRetryDelays: [Duration]
    /// Where a write the server refused for good is reported (ST-159): its
    /// name, code and status, never its payload or message.
    let reporter: ErrorReporter
    private var flushing = false
    private var stopped = false
    private var again = false
    private var consecutiveFailures = 0
    private var retryTask: Task<Void, Never>?
    private var heldTask: Task<Void, Never>?
    private var heldAttempts = 0
    private var listeners: [UUID: @Sendable (UploadStatus) -> Void] = [:]
    public private(set) var status = UploadStatus(state: .idle, known: false, lastError: nil, lastSyncedAt: nil) {
        didSet { if status != oldValue { listeners.values.forEach { $0(status) } } }
    }

    public init(log: MutationLog, transport: MutationTransport, currentUserId: @escaping @Sendable () -> String?,
                retryDelays: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30), .seconds(60)],
                heldRetryDelays: [Duration] = [.seconds(60), .seconds(300), .seconds(900), .seconds(1800), .seconds(3600)],
                reporter: ErrorReporter = NoErrorReporter()) {
        self.reporter = reporter
        self.log = log
        self.transport = transport
        self.currentUserId = currentUserId
        self.retryDelays = retryDelays
        self.heldRetryDelays = heldRetryDelays
        try? log.resetSending()
        // A launch, which is how an app update arrives, asks held writes again.
        try? log.releaseHeld()
    }

    @discardableResult
    public func onStatus(_ fn: @escaping @Sendable (UploadStatus) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = fn
        fn(status)
        return id
    }

    /// Is the live identity the log's owner? Unknown is NOT permission.
    public nonisolated func identityMatches() -> Bool { currentUserId() == log.ownerId }

    /// Send what can be sent. Re-entrant calls coalesce into one more pass.
    public func flush() async {
        if stopped { return }
        if flushing { again = true; return }
        flushing = true
        defer { flushing = false }
        repeat {
            again = false
            await pass()
        } while again
    }

    private func pass() async {
        guard identityMatches() else {
            if (try? log.unsent().isEmpty) == false { status.state = .held } else { status.state = .idle }
            return
        }
        var refreshedThisFlush = false
        var fkRepaired = Set<String>()
        while true {
            guard let queue = try? log.unsent(), !queue.isEmpty else {
                status.state = .idle
                return
            }
            let stateById = (try? log.states(of: Array(Set(queue.flatMap(\.dependencies))))) ?? [:]
            // The first item whose parents are all acked (or gone) is next; a
            // dead parent makes the child dead.
            var next: Mutation?
            for m in queue {
                let parents = m.dependencies.compactMap { stateById[$0] }
                if parents.contains(.dead) {
                    markDead(m, MutationError(
                        message: "A write this one depends on was rejected, so it was not sent.",
                        code: "parent_dead", status: nil))
                    continue
                }
                if parents.allSatisfy({ $0 == .acked }) { next = m; break }
            }
            guard let m = next else {
                // Everything left waits behind something still pending; nothing to send now.
                status.state = .idle
                return
            }
            // Identity is re-checked before EVERY send: an account switch mid-pass
            // must never send one person's write with another person's token.
            guard !stopped, identityMatches() else {
                status.state = stopped ? .idle : .held
                return
            }
            status.state = .sending
            try? log.markSending(m.mutationId)
            let err = await transport.send(m)
            status.known = true
            guard let err else {
                try? log.markAcked(m.mutationId)
                consecutiveFailures = 0
                status.lastError = nil
                status.lastSyncedAt = Date()
                continue
            }
            switch classify(m, err) {
            case .fkPrescription where !fkRepaired.contains(m.mutationId):
                fkRepaired.insert(m.mutationId)
                if var s = try? m.decodeArgs(SetRow.self) {
                    s.prescriptionId = nil
                    try? log.replaceArgs(m.mutationId, args: jsonEncoder.encode(s))
                }
                try? log.markRetry(m.mutationId, error: err.asMutationError)
                continue
            case .fkPrescription, .dead:
                markDead(m, err.asMutationError)
                status.lastError = err.message
                continue
            case .auth:
                if refreshedThisFlush {
                    markDead(m, err.asMutationError)
                    status.lastError = err.message
                    continue
                }
                refreshedThisFlush = true
                do {
                    if try await transport.refreshAuth() {
                        try? log.markRetry(m.mutationId, error: err.asMutationError)
                        continue
                    }
                    markDead(m, err.asMutationError)
                    status.lastError = err.message
                    continue
                } catch {
                    // We never found out: retryable, not a verdict.
                    try? log.markRetry(m.mutationId, error: err.asMutationError)
                    scheduleRetry(err.message)
                    return
                }
            case .retry:
                try? log.markRetry(m.mutationId, error: err.asMutationError)
                scheduleRetry(err.message)
                return
            case .hold:
                // Not a verdict on the row: held under the same wire id, and
                // the rest of the log keeps going past it.
                try? log.markHeld(m.mutationId, error: err.asMutationError,
                                  minVersion: err.held?.minVersion, maxVersion: err.held?.maxVersion)
                scheduleHeldRetry()
                continue
            }
        }
    }

    /// Dead in the log, kept and visible as always, and reported (ST-159).
    private func markDead(_ m: Mutation, _ error: MutationError) {
        try? log.markDead(m.mutationId, error: error)
        let kind: String = switch deadKind(code: error.code, status: error.status) {
        case .auth: "auth"
        case .blocked: "blocked"
        case .rejected: "rejected"
        case .unknown: "unknown"
        }
        reporter.report(ErrorEvents.deadMutation(name: m.name.rawValue, code: error.code, status: error.status,
                                                 deadKind: kind))
    }

    private func scheduleRetry(_ message: String) {
        status.state = .waitingToRetry
        status.lastError = message
        let delay = retryDelays[min(consecutiveFailures, retryDelays.count - 1)]
        consecutiveFailures += 1
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    /// One timer for every held write: when it fires they are all asked again.
    private func scheduleHeldRetry() {
        guard heldTask == nil, !stopped else { return }
        let delay = heldRetryDelays[min(heldAttempts, heldRetryDelays.count - 1)]
        heldAttempts += 1
        heldTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.heldTimerFired()
        }
    }

    private func heldTimerFired() async {
        heldTask = nil
        guard identityMatches() else { return }
        try? log.releaseHeld()
        await flush()
    }

    /// The app came back to the foreground: ask held writes again now, under
    /// the same ids, and start their backoff over.
    public func releaseHeld() async {
        guard !stopped, identityMatches() else { return }
        heldTask?.cancel()
        heldTask = nil
        heldAttempts = 0
        try? log.releaseHeld()
        await flush()
    }

    /// This worker's account is closing: send nothing more, cancel any backoff.
    public func stop() {
        stopped = true
        retryTask?.cancel()
        retryTask = nil
        heldTask?.cancel()
        heldTask = nil
    }

    /// Re-queue the dead writes a retry could actually help (deadKind), and flush.
    public func retryDead() async -> (requeued: Int, stuck: Int) {
        let dead = ((try? log.all()) ?? []).filter { $0.state == .dead }
        let retryable = dead.filter(isRetryable)
        try? log.requeue(retryable.map(\.mutationId))
        consecutiveFailures = 0
        await flush()
        return (retryable.count, dead.count - retryable.count)
    }
}
