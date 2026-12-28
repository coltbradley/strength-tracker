// What a run says, worded for this phone. The server decides what is worth
// saying (run_status; docs/decisions.md, 2026-12-28); here only the unit and
// the day are this phone's.

import Foundation
import StrengthCore
import StrengthReads

public struct RunStatusLine: Equatable, Sendable {
    /// On Today: "Your run today", "Your run yesterday". nil on a run's own page.
    public let when: String?
    public let headline: String
    public let support: String?

    /// `today` (YYYY-MM-DD) is Today's page, where a run older than yesterday is
    /// not said any more.
    public init?(_ status: RunStatus, today: String? = nil) {
        if let today {
            guard let ran = Dates.dayNumber(status.on), let now = Dates.dayNumber(today) else { return nil }
            switch now - ran {
            case 0: when = "Your run today"
            case 1: when = "Your run yesterday"
            default: return nil
            }
        } else {
            when = nil
        }
        headline = Self.words(status.headline)
        support = status.support.map(Self.words)
    }

    /// `{m:1240}` is a height and `{km:28.1}` a distance, in this phone's unit.
    static func words(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let part = rest[rest.index(after: open)..<close].split(separator: ":")
            if part.count == 2, let value = Double(part[1]), part[0] == "m" || part[0] == "km" {
                out += part[0] == "m" ? EnduranceText.height(value) : EnduranceText.distance(value * 1000)
            } else {
                out += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }
}
