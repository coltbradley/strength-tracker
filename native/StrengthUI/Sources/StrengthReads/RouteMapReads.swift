// Every route the athlete has, for the one map of them all. Routes are read
// under the owner's own RLS, kept in the account's folder on this device
// (`AccountCache`, emptied at sign-out) and sent nowhere (ST-177, ST-178).
//
// Lines are big and rarely change, so a refresh asks first which routes there
// are and when each was made, and fetches only those this device lacks.

import Foundation

public protocol RouteMapReads: Sendable {
    /// Every counted activity that has a route. All of them, or the last whole answer.
    func recordedRoutes() async -> Cached<[RecordedRoute]>?
}

/// A counted activity and its line. The line's start and end were cut off by
/// the server before it was stored.
public struct RecordedRoute: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sport: String
    public var name: String?
    public var startedAt: String
    public var distanceM: Double?
    /// When the server made this line. Another privacy radius makes it again.
    public var derivedAt: String
    /// Encoded polylines, one for each unbroken stretch.
    public var segments: [String]

    public init(id: String, sport: String, name: String? = nil, startedAt: String, distanceM: Double? = nil,
                derivedAt: String = "", segments: [String]) {
        self.id = id
        self.sport = sport
        self.name = name
        self.startedAt = startedAt
        self.distanceM = distanceM
        self.derivedAt = derivedAt
        self.segments = segments
    }
}
