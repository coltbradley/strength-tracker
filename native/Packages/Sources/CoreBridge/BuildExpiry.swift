// When this TestFlight build stops opening (ST-190). Apple ends a build 90
// days after its upload, and any set not yet sent goes with the app. The build
// carries the day it was archived (Info.plist BuildDate, set by archive.sh);
// an upload cannot be earlier, so the real end is never before this one.
// A build with no date (a development build) never warns.

import Foundation

public struct BuildExpiry: Equatable, Sendable {
    public static let lifetimeDays = 90
    public static let warnDays = 14

    /// Whole days left; zero or less means it may stop opening at any time.
    public let daysLeft: Int

    /// - Parameter buildDate: YYYY-MM-DD, UTC.
    public init?(buildDate: String?, now: Date = Date()) {
        guard let buildDate, buildDate.count == 10 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = utc
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc.timeZone
        f.isLenient = false
        f.dateFormat = "yyyy-MM-dd"
        guard let built = f.date(from: buildDate),
              let age = utc.dateComponents([.day], from: built, to: utc.startOfDay(for: now)).day else { return nil }
        daysLeft = Self.lifetimeDays - age
    }

    /// Settings' line.
    public var summary: String { daysLeft > 0 ? "\(days) left" : "Due to stop opening" }

    /// Today's warning in the last two weeks, or nil. `unsent`: changes only this phone has.
    public func warning(unsent: Int) -> String? {
        guard daysLeft <= Self.warnDays else { return nil }
        let when = daysLeft > 0 ? "This version stops opening in \(days)." : "This version can stop opening at any time."
        let risk = unsent > 0 ? " \(unsent) \(unsent == 1 ? "change hasn’t" : "changes haven’t") synced yet." : ""
        return "\(when)\(risk) Update Strength in TestFlight."
    }

    private var days: String { "\(daysLeft) \(daysLeft == 1 ? "day" : "days")" }
}
