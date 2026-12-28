// The stream groups a device pulls, in order, and the cursor each one holds.

import Foundation

/// Streams pulled together under one cursor. A cursor covers exactly the
/// streams it was issued for, so a group whose list changes (an app update)
/// starts again from the beginning.
public struct StreamGroup: Equatable, Sendable {
    public var name: String
    public var streams: [String]

    public init(_ name: String, _ streams: [String]) {
        self.name = name
        self.streams = streams
    }

    /// Contract section 4: the mutation ledger first, then what the first
    /// screen needs, then the rest. Endurance is a group of its own, last, so
    /// nothing about it can hold up or restart a strength stream.
    public static let all: [StreamGroup] = [
        StreamGroup("ledger", ["my_mutations"]),
        StreamGroup("plan", ["my_config", "my_plan"]),
        StreamGroup("training", ["my_training"]),
        StreamGroup("library", ["library", "my_prefs"]),
        StreamGroup("body", ["my_body"]),
        StreamGroup("endurance", ["my_endurance"]),
    ]
}

/// Where a group's next request starts, as read from the store. A page is
/// applied only to the position it was asked from.
public struct PullPosition: Equatable, Sendable {
    /// The server's cursor as it was sent, `{}` for the beginning. Opaque.
    public let cursor: String
    /// The round this continues began earlier: its last page was not `done`.
    public let midRound: Bool
    let revision: Int64

    public var isStart: Bool { cursor == "{}" }
}

/// What a group's local rows can claim.
public struct GroupState: Equatable, Sendable {
    /// Server time of the last finished round ("synced as of"); nil until the
    /// first one, when the rows here may be only part of what the server has.
    public var syncedAt: String?
    /// A re-read from the beginning is under way. The rows from before it stay
    /// readable, as of `syncedAt`, until it finishes.
    public var rereading: Bool
    /// The last page saved was not its round's last, so what one change wrote
    /// may be here in part.
    public var midRound = false
}
