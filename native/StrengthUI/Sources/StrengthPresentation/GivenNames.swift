// The names a person has given their runs, ski days and workouts, laid over
// what was read. A saved copy made before a rename still holds the old name,
// so it is corrected where a title is put into words and nowhere else:
// `ActivityListModel.title` and `SessionPage.title`.

import Foundation
import Observation

public struct GivenNames: Equatable, Sendable {
    /// One rename from this phone's log. One the server refused is not here: it never happened.
    public struct Rename: Equatable, Sendable {
        public enum Of: Sendable { case activity, session }
        public var of: Of
        public var id: String
        /// nil: back to the original, whose name is not known here.
        public var shows: String?
        public var was: String
        /// When the server took it; nil while it waits.
        public var sent: Date?

        public init(_ of: Of, _ id: String, shows: String?, was: String, sent: Date?) {
            (self.of, self.id, self.shows, self.was, self.sent) = (of, id, shows, was, sent)
        }
    }

    struct Given: Equatable, Sendable {
        var shows: String?
        /// Every title it had before, as shown.
        var was: Set<String> = []
        var isWaiting = false
    }

    /// Workouts with their own name, by session.
    public private(set) var sessions: [String: String]
    private(set) var activities: [String: Given] = [:]

    /// As long as a saved copy is ever read again (`AccountCache.keepFor`).
    static let laidOver: TimeInterval = 90 * 86_400

    /// `sessions`: the names as read at `readAt`. `renames`: oldest first.
    public init(sessions: [String: String] = [:], readAt: Date? = nil, renames: [Rename] = [], now: Date = Date()) {
        self.sessions = sessions
        for r in renames {
            switch r.of {
            case .session:
                // A minute of doubt: the answer was made before it arrived.
                if let sent = r.sent, let readAt, sent < readAt.addingTimeInterval(-60) { continue }
                self.sessions[r.id] = r.shows
            case .activity:
                if let sent = r.sent, now.timeIntervalSince(sent) > Self.laidOver { continue }
                var g = activities[r.id] ?? Given()
                g.was.insert(r.was)
                if let old = g.shows { g.was.insert(old) }
                g.shows = r.shows
                g.isWaiting = r.sent == nil
                activities[r.id] = g
            }
        }
    }

    /// `title` as read. One that is none of the old ones was given elsewhere since, and stands.
    public func title(ofActivity id: String, _ title: String) -> String {
        guard let g = activities[id], let shows = g.shows, g.isWaiting || g.was.contains(title) else { return title }
        return shows
    }

    /// Whether this phone's log has a name for the activity.
    public func hasRenamed(activity id: String) -> Bool { activities[id] != nil }

    // MARK: what may be typed

    /// The server's limit, in code points (sessions.name, mutations.arg_name).
    public static let longest = 80

    /// One short line of what can be seen; empty when nothing is left.
    public static func clean(_ typed: String) -> String {
        var out = String.UnicodeScalarView()
        var gap = false
        for s in typed.unicodeScalars where !isHidden(s) {
            if s.properties.isWhitespace || s.properties.generalCategory == .control {
                gap = !out.isEmpty
            } else {
                if gap { out.append(" ") }
                gap = false
                out.append(s)
            }
        }
        // Whole characters: half an accent is another letter.
        var kept = "", length = 0
        for c in String(out) {
            length += c.unicodeScalars.count
            if length > longest { break }
            kept.append(c)
        }
        return kept.trimmingCharacters(in: .whitespaces)
    }

    /// The characters `exercises.name` refuses for being invisible.
    private static func isHidden(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0xAD, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x206F, 0xFEFF, 0xFFF9...0xFFFB: true
        default: false
        }
    }

    // MARK: which ones

    /// For one test.
    @TaskLocal public static var override: GivenNames?

    /// The open account's. Static for the reason `DistanceUnit.current` is. A
    /// view that asks for a title is drawn again when these change.
    public static var current: GivenNames {
        get { override ?? shared.held.names }
        set { shared.set(newValue) }
    }

    /// Counts the changes, for what is worked out once and kept.
    public static var revision: Int { shared.held.revision }

    /// Read from any thread: pages and pictures are made off the main one.
    private final class Shared: Observable, @unchecked Sendable {
        private let registrar = ObservationRegistrar()
        private let lock = NSLock()
        private var value = (names: GivenNames(), revision: 0)

        var held: (names: GivenNames, revision: Int) {
            registrar.access(self, keyPath: \.held)
            return lock.withLock { value }
        }

        func set(_ names: GivenNames) {
            guard lock.withLock({ value.names != names }) else { return }
            registrar.withMutation(of: self, keyPath: \.held) {
                lock.withLock { value = (names, value.revision + 1) }
            }
        }
    }
    private static let shared = Shared()
}
