// The pull engine: brings one account's LocalStore up to date with the server,
// a group of streams at a time, a page at a time (contract sections 2 to 7).
//
// What it promises, and where:
//  - A page's rows and its cursor are saved together (LocalStore.apply), so it
//    can be stopped or killed anywhere and goes on from the last saved page.
//  - The groups are pulled in order, the mutation ledger first. In a pass that
//    `isWhole`, every group's last round BEGAN after the ledger round ended, so
//    the ledger rows held then have their data here (section 3). That is what
//    the overlay will wait for.
//  - One group refused does not stop the others: strength never waits on
//    endurance. No answer, or no usable token, stops the pass, because the next
//    group would get the same.

import ErrorReports
import Foundation
import StrengthReads
import SyncedStore

public struct PullResult: Equatable, Sendable {
    /// Groups that reached `done`, in order.
    public var finished: [String] = []
    /// Why each group that did not reach it stopped. A pass that stopped early
    /// leaves the later groups out of both.
    public var failures: [String: PullFailure] = [:]
    /// Every group finished a round that began in this pass.
    public var isWhole = false
}

public actor PullEngine {
    private let store: LocalStore
    private let request: PullRequest
    private let groups: [StreamGroup]
    private let pageLimit: Int
    private let retryDelays: [Duration]
    private let mayContinue: @Sendable () -> Bool
    private let reporter: ErrorReporter

    private var running: Task<PullResult, Never>?
    private var queued: Task<PullResult, Never>?
    private var stopped = false

    /// `accessToken` answers a live token of the store's account, or throws
    /// `TokenUnavailable`. `retryDelays`: the waits before asking again after no
    /// answer or a server fault; after the last one the pass gives up and the
    /// next `pull()` goes on from the same cursor. `mayContinue` is asked before
    /// every request; a no ends the pass there (`PullFailure.paused`).
    public init(store: LocalStore, config: PostgRESTConfig,
                accessToken: @escaping @Sendable () async throws -> String,
                send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend,
                groups: [StreamGroup] = StreamGroup.all, pageLimit: Int = 1000,
                retryDelays: [Duration] = [.seconds(1), .seconds(4)],
                skewDelay: Duration = .milliseconds(1500),
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                mayContinue: @escaping @Sendable () -> Bool = { true },
                reporter: ErrorReporter = NoErrorReporter()) {
        self.store = store
        self.groups = groups
        self.pageLimit = pageLimit
        self.retryDelays = retryDelays
        self.mayContinue = mayContinue
        self.reporter = reporter
        request = PullRequest(config: config, owner: store.owner, accessToken: accessToken, send: send,
                              sleep: sleep, skewDelay: skewDelay)
    }

    /// Pulls every group to `done`. A call during a pass gets one more pass,
    /// begun after the call, shared by everyone who asked meanwhile.
    public func pull() async -> PullResult {
        if let queued { return await queued.value }
        guard let running else { return await begin().value }
        let next = Task {
            _ = await running.value
            return await self.begin().value
        }
        queued = next
        return await next.value
    }

    /// Ends this engine: sign-out, or another account. A page already on its
    /// way is not saved after this returns.
    public func stop() async {
        stopped = true
        running?.cancel()
        _ = await running?.value
    }

    private func begin() -> Task<PullResult, Never> {
        queued = nil
        let task = Task { await self.pass() }
        running = task
        return task
    }

    private func pass() async -> PullResult {
        // Still here when a queued pass is waiting: that one replaces it.
        defer { if queued == nil { running = nil } }
        var result = PullResult()
        for group in groups {
            do {
                try await finish(group)
                result.finished.append(group.name)
            } catch {
                let failure = error as? PullFailure ?? .notSaved("\(error)")
                result.failures[group.name] = failure
                guard case .refused(let no) = failure else { return result }
                if no.status != nil {
                    reporter.report(ErrorEvents.failedRead(read: "sync_pull", status: no.status, code: no.code,
                                                           undecodable: no.undecodable))
                }
            }
        }
        result.isWhole = result.failures.isEmpty
        if result.isWhole { try? await store.forgetGroups(except: groups) }
        return result
    }

    /// Pulls one group until a round that began in this pass is done.
    private func finish(_ group: StreamGroup) async throws {
        guard !stopped, !Task.isCancelled else { throw PullFailure.stopped }
        var position = try store.position(of: group)
        // A round resumed from before this pass can end without rows that were
        // committed after it began, so it is followed by one that began here.
        var beganHere = !position.midRound
        var restarts = 0
        while true {
            let page: PullPage
            do {
                page = try await ask(group, position)
            } catch PullFailure.refused(let no) where no.code == "22023" && !position.isStart && restarts < 3 {
                // The server cannot read the cursor (section 7).
                restarts += 1
                position = try await save { try await self.store.startOver(group, from: position) }
                beganHere = true
                continue
            }
            if page.reset {
                // From {} there is nothing to reset; a server that says so, or
                // keeps saying so, would be asked for ever.
                guard !position.isStart, restarts < 3 else {
                    throw PullFailure.refused(.init(message: "the server keeps resetting", status: 200))
                }
                restarts += 1
                beganHere = true
            }
            let asked = position
            position = try await save { try await self.store.apply(page, to: group, from: asked) }
            if page.reset { continue }
            if page.done {
                if beganHere { return }
                beganHere = true
            } else if position.cursor == asked.cursor {
                throw PullFailure.refused(.init(message: "the server repeats a page", status: 200))
            }
        }
    }

    /// One page, asked again from the same cursor after no answer or a fault.
    private func ask(_ group: StreamGroup, _ position: PullPosition) async throws -> PullPage {
        var delays = retryDelays[...]
        while true {
            guard !stopped, !Task.isCancelled else { throw PullFailure.stopped }
            guard mayContinue() else { throw PullFailure.paused }
            do {
                return try await request.page(cursor: position.cursor, limit: pageLimit, streams: group.streams)
            } catch let failure as PullFailure {
                switch failure {
                case .noAnswer: break
                case .refused(let no) where no.isTransient: break
                default: throw failure
                }
                guard let delay = delays.popFirst() else { throw failure }
                do { try await request.sleep(delay) } catch { throw PullFailure.stopped }
            }
        }
    }

    private func save(_ write: () async throws -> PullPosition) async throws -> PullPosition {
        guard !stopped, !Task.isCancelled else { throw PullFailure.stopped }
        do {
            return try await write()
        } catch LocalStoreError.foreignRow {
            throw PullFailure.otherAccount
        } catch {
            if stopped || Task.isCancelled { throw PullFailure.stopped }
            throw PullFailure.notSaved("\(error)")
        }
    }
}
