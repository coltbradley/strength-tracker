// What the iPhone saves to Apple Health (ST-162), apart from HealthKit itself:
// a finished session as one workout, the ones still waiting to be saved, and
// what Settings says about it. Write only: nothing is ever read from Health.

import Foundation

/// A finished session as Health stores it: when it started and ended. No
/// energy, distance or heart rate, because the app measured none.
public struct HealthWorkout: Codable, Equatable, Sendable {
    /// The session's own id, lower case. Health keeps one workout per id, so
    /// saving the same session again changes nothing.
    public let sessionId: String
    public let start: Date
    public let end: Date

    /// Nil when there is no workout to save: no readable id or start, or an
    /// end that is not after it (the phone's clock moved).
    public init?(sessionId: String, start: Date?, end: Date) {
        guard let id = UUID(uuidString: sessionId), let start, end > start else { return nil }
        self.sessionId = id.uuidString.lowercased()
        self.start = start
        self.end = end
    }
}

/// Finished sessions Health has not taken yet: it refuses while the phone is
/// locked. Kept on this phone and tried again when the app is opened.
public struct HealthQueue: Codable, Equatable, Sendable {
    /// More than this and the oldest go; months of sessions behind a refusal
    /// are not worth keeping.
    public static let limit = 50

    public private(set) var waiting: [HealthWorkout] = []

    public init() {}

    public mutating func add(_ workout: HealthWorkout) {
        guard !waiting.contains(where: { $0.sessionId == workout.sessionId }) else { return }
        waiting.append(workout)
        waiting.removeFirst(max(0, waiting.count - Self.limit))
    }

    public mutating func saved(_ sessionId: String) {
        waiting.removeAll { $0.sessionId == sessionId }
    }
}

/// Whether Health lets this app save workouts.
public enum HealthAccess: Equatable, Sendable {
    case notAsked, allowed, refused
    /// The question could not be asked (a build without the Health entitlement).
    case failed
    /// No Health on this device.
    case unavailable

    /// The switch's footer in Settings.
    public func footer(isOn: Bool, waiting: Int) -> String {
        switch self {
        case .unavailable: return "Apple Health is not available on this device."
        case .failed: return "Couldn’t ask Apple Health. Nothing is saved there."
        case .refused:
            return "Apple Health is not letting this app save workouts. Allow it in the Health app under your picture, Privacy, Apps."
        case .notAsked, .allowed:
            let what = "Each workout you finish on this phone is saved to Apple Health with its start and end. Nothing is read from Health."
            guard isOn, waiting > 0 else { return what }
            return what + " \(waiting) waiting to be saved."
        }
    }
}
