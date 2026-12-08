// Background grace for uploads (ST-160, audit A-12). A set logged just before
// the phone locks is durable in the log, but its flush is suspended with the
// app, so the server (and the coach, and the PWA) sees a stale log until the
// next foreground. Running the flush inside an OS background task buys the
// usual half a minute to finish it.
//
// The OS calls are injected (UIApplication's beginBackgroundTask and
// endBackgroundTask in the app, both on the main actor), so the one rule that
// matters is testable: the task is ended exactly once, whether the work
// finishes first or the OS says time is up first. An unended task gets the app
// killed; ending one twice is a programmer error iOS logs.

import Foundation

public final class BackgroundGrace: Sendable {
    /// Begins a background task named `name`; `expired` is the OS's "time is
    /// up" handler. Returns the task's token, or nil when none was granted.
    public typealias Begin = @MainActor @Sendable (_ name: String, _ expired: @escaping @MainActor @Sendable () -> Void) -> Int?
    public typealias End = @MainActor @Sendable (_ token: Int) -> Void

    let begin: Begin
    let end: End

    public init(begin: @escaping Begin, end: @escaping End) {
        self.begin = begin
        self.end = end
    }

    /// No background time at all (the Mac, fixture mode, tests that do not care).
    public static let none = BackgroundGrace(begin: { _, _ in nil }, end: { _ in })

    /// Runs `work` inside a background task and ends the task exactly once:
    /// when the work returns, or when the OS says time is up, whichever is first.
    public func run(_ name: String, _ work: @Sendable () async -> Void) async {
        let begin = self.begin, end = self.end
        let ticket = await MainActor.run { () -> Ticket in
            let ticket = Ticket(end: end)
            ticket.started(begin(name) { ticket.finish() })
            return ticket
        }
        await work()
        await MainActor.run { ticket.finish() }
    }

    /// One background task's bookkeeping, on the main actor like the OS calls.
    @MainActor final class Ticket {
        private let end: End
        private var token: Int?
        private var finished = false

        init(end: @escaping End) { self.end = end }

        /// `begin` returned its token. If time already ran out, end it now.
        func started(_ token: Int?) {
            self.token = token
            if finished, let token { end(token) }
        }

        /// The work finished, or the OS said time is up: the first one ends it.
        func finish() {
            guard !finished else { return }
            finished = true
            if let token { end(token) }
        }
    }
}
