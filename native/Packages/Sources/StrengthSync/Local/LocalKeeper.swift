// Opens and closes the local store as accounts and the switch come and go.
// Signing out, or in as someone else, can happen while a store is opening; it
// still ends with that store closed and its file gone.

import ErrorReports
import Foundation
import StrengthReads
import StrengthStore
import SyncPull

@MainActor
public final class LocalKeeper {
    private let directory: URL
    private let config: SupabaseConfig
    private let token: @Sendable (String) async throws -> String
    private let send: HTTPSend
    private let reporter: ErrorReporter
    private let onChange: @Sendable () -> Void
    private var link: LocalLink?
    private var work: Task<Void, Never>?

    /// A workout is open: no pull runs until it is not.
    public var live = false { didSet { link?.sync?.setLive(live) } }

    /// `token` is asked for the owner's, and throws `TokenUnavailable` rather
    /// than give another account's.
    public init(directory: URL, config: SupabaseConfig, token: @escaping @Sendable (String) async throws -> String,
                send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend, reporter: ErrorReporter = NoErrorReporter(),
                onChange: @escaping @Sendable () -> Void) {
        self.directory = directory
        self.config = config
        self.token = token
        self.send = send
        self.reporter = reporter
        self.onChange = onChange
    }

    /// The account whose rows this phone keeps from now on; nil for none, which
    /// leaves no file. The last account's rows are not read once this returns.
    /// The rest is done after whatever was asked before has been.
    public func keep(_ account: (link: LocalLink, log: MutationLog)?) {
        let old = link, next = account?.link
        let open = old === next ? nil : old?.detach()
        link = next
        let before = work
        work = Task {
            await before?.value
            await open?.close()
            if old !== next { await old?.detach()?.close() } // It was still opening when this was asked.
            guard link === next, next == nil || next?.sync == nil else { return } // The call after this one sees to it.
            let directory = self.directory, owner = account?.log.ownerId
            await attempt("clear_local_store") { try LocalSync.forget(directory: directory, except: owner) }
            if let account { await start(account.link, account.log) }
        }
    }

    /// When everything asked for so far has been done.
    public func settled() async { await work?.value }

    private func start(_ link: LocalLink, _ log: MutationLog) async {
        let directory = self.directory, config = self.config, token = self.token, send = self.send
        let reporter = self.reporter, onChange = self.onChange, owner = log.ownerId
        // Held back until `live` has been looked at below.
        let sync = await attempt("open_local_store") {
            try LocalSync(directory: directory, log: log, config: config, live: true, accessToken: { try await token(owner) },
                          send: send, reporter: reporter, onChange: onChange)
        }
        // Without one the screens read the server, as with the switch off.
        guard let sync else { return }
        guard self.link === link else { return await sync.close() }
        await link.attach(sync)
        sync.setLive(live)
        Task { await sync.pull() }
    }

    /// Off the main actor: it opens or deletes files.
    @discardableResult
    private func attempt<T: Sendable>(_ name: String, _ op: @escaping @Sendable () throws -> T) async -> T? {
        do { return try await Task.detached { try op() }.value } catch {
            reporter.report(ErrorEvents.failedRead(read: name, status: nil, code: nil))
            return nil
        }
    }
}
