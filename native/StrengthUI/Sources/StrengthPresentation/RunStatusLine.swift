// What a run says, worded for this phone. The server decides what is worth
// saying (run_status; docs/decisions.md, 2026-12-28); here only the unit and
// the day are this phone's.

import Foundation
import StrengthCore
import StrengthReads

/// What the status at the top of a run's page leaves for "How it went" to say, so
/// that the two never say one thing twice, or two things of one run. The status
/// knows the run's place among all like it; the story knows the run itself.
public struct RunStatusLeft: Equatable, Sendable {
    public enum Late: Equatable, Sendable {
        /// Nothing was said or found: offline, a race, too few like runs.
        case open
        /// The status says how the pace held late.
        case said
        /// It held about as it does on this person's like runs. No change may be told of.
        case usual
    }

    public var late: Late
    /// The status speaks of ground per heartbeat over weeks: the story's own sentence on beats would read as its opposite.
    public var saysBeats: Bool

    public static let everything = RunStatusLeft(late: .open, saysBeats: false)

    public init(late: Late, saysBeats: Bool) {
        self.late = late
        self.saysBeats = saysBeats
    }

    /// nil: no answer.
    public init(_ status: RunStatus?) {
        guard let status else {
            self = .everything
            return
        }
        // The second finding is the line under the headline, except under the spike rule's own words.
        let shown = [status.code] + (status.code == "spike" ? [] : status.also.prefix(1))
        late = shown.contains { ["held", "faded"].contains($0) } ? .said : status.held == "within_usual" ? .usual : .open
        saysBeats = shown.contains { $0.hasPrefix("beat") }
    }
}

public struct RunStatusLine: Equatable, Sendable {
    public let headline: String
    public let support: String?

    public init(_ status: RunStatus) {
        headline = Self.words(status.headline)
        support = status.support.map(Self.words)
    }

    /// For the run's row on Today: only what was found. The row itself says that it was run, how far and how long.
    public static func finding(_ status: RunStatus?) -> String? {
        guard let status, !["quiet", "race"].contains(status.code) else { return nil }
        return words(status.headline)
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
