// What the reads need to know about the account itself: the calendar it lives
// in (audit B-4). "Today" on the Mac is the account's day, as the database's
// `app_tz` decides it, not the Mac's.

import Foundation

public protocol AccountReads: Sendable {
    /// The account's IANA time zone, as `app_tz()` answers it.
    func accountTimeZone() async -> Cached<String>?
}

extension PostgRESTAnalysisReads: AccountReads {
    public func accountTimeZone() async -> Cached<String>? {
        // A stable SQL function, so PostgREST serves it to GET; it reads the
        // caller from the token.
        await cached("account_time_zone", "mac:account_time_zone") {
            try await get(String.self, "rpc/app_tz", [])
        }
    }
}
