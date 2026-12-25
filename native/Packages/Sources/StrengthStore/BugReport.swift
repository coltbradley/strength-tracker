// "Report a problem" (ST-156): errors.ts buildBugDiagnostics and
// sendBugReport. The sheet shows the same rows it sends. The report is queued
// like a check-in (`feedback` has no server mutation), so one typed in a dead
// spot is not lost.

import Foundation

/// A `feedback` insert. No user_id: the server stamps the caller.
public struct FeedbackInsert: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String
    public var title: String
    public var detail: String
    public var context: String
    public var source: String
}

public struct BugFacts: Sendable {
    public struct Workout: Sendable {
        public var id: String, label: String?, startedAt: Date
        public init(id: String, label: String?, startedAt: Date) {
            self.id = id
            self.label = label
            self.startedAt = startedAt
        }
    }
    public var version = "", screen = "", unit = "", userId = "", device = "", syncState = ""
    public var syncError: String?
    public var recentErrors = "none"
    public var workout: Workout?
    public var online = true
    public var queued = 0, failed = 0, held = 0
    public var now = Date(), openedAt = Date()
    public var timeZone = TimeZone.current
    public init() {}
}

public enum BugReport {
    public struct Row: Equatable, Sendable, Identifiable {
        public var label: String, value: String
        public var id: String { label }
    }

    public static let maxDetail = 4_000
    static let maxValue = 512

    static func bounded(_ v: String) -> String {
        guard v.unicodeScalars.count > maxValue else { return v }
        let mark = "… [truncated]"
        return String(String.UnicodeScalarView(v.unicodeScalars.prefix(maxValue - mark.unicodeScalars.count))) + mark
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int((seconds / 60).rounded()))
        return mins < 60 ? "\(mins) min" : "\(mins / 60)h \(String(format: "%02d", mins % 60))m"
    }

    /// What the sender recognises first, then what a debugger wants.
    public static func rows(_ f: BugFacts) -> [Row] {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_GB")
        clock.timeZone = f.timeZone
        clock.dateFormat = "dd/MM/yyyy, HH:mm:ss"
        let waiting = f.queued + f.failed + f.held == 0 ? "nothing waiting"
            : "\(f.queued) queued · \(f.failed) failed · \(f.held) held"
        let workout = f.workout.map {
            "\($0.label ?? "unnamed workout") · started \(duration(f.now.timeIntervalSince($0.startedAt))) ago · \($0.id)"
        }
        return [
            Row(label: "App version", value: f.version),
            Row(label: "Screen you were on", value: f.screen),
            Row(label: "Workout in progress", value: workout ?? "none"),
            Row(label: "Connection", value: f.online ? "online" : "offline"),
            Row(label: "Waiting to sync", value: [waiting, f.syncState].joined(separator: " · ")
                + (f.syncError.map { " · last error: \($0)" } ?? "")),
            Row(label: "Weights shown in", value: f.unit),
            Row(label: "Device clock", value: "\(clock.string(from: f.now)) · \(f.timeZone.identifier)"),
            Row(label: "App open for", value: duration(f.now.timeIntervalSince(f.openedAt))),
            Row(label: "Signed in as", value: f.userId),
            Row(label: "Recent errors", value: f.recentErrors),
            Row(label: "Device", value: f.device),
        ].map { Row(label: $0.label, value: bounded($0.value)) }
    }

    /// Queue the report with exactly the rows that were on screen.
    public static func send(_ log: MutationLog, message: String, rows: [Row],
                            id: String = UUID().uuidString.lowercased()) throws {
        let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.isEmpty else { throw SetWriteRefused("Describe the problem before sending it.") }
        guard detail.unicodeScalars.count <= maxDetail else {
            throw SetWriteRefused("Keep the report to \(maxDetail) characters or fewer.")
        }
        let line = detail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let title = String(String.UnicodeScalarView(line.unicodeScalars.prefix(200)))
        let row = FeedbackInsert(id: id, kind: "bug", title: title, detail: detail,
                                 context: rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n"), source: "user")
        try log.append([NewMutation(name: .sendFeedback, payload: row, sessionId: nil, entityId: id)])
    }
}
