// The demo's upload server: it takes any file for the made-up trail run in
// endurance-sync's fixture, which then appears in the demo's activities.
// Nothing is sent anywhere.

import Foundation

public final class FixtureActivityUpload: @unchecked Sendable {
    public static let owner = "00000000-0000-0000-0000-00000000000a"
    /// Unsigned, and good for nothing: it only names the demo's account.
    public static let token = "e30.\(Data(#"{"sub":"\#(owner)"}"#.utf8).base64EncodedString()).x"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var landed = false

    private var offline: Bool

    /// `offlineFirst`: the first try finds no connection.
    public init(offlineFirst: Bool) { offline = offlineFirst }

    public var send: FileSend {
        { [self] _, _, progress in
            for step in 1...5 {
                try await Task.sleep(for: .milliseconds(200))
                if step == 2, foundNoConnection() { throw URLError(.notConnectedToInternet) }
                progress(Double(step) / 5)
            }
            Self.lock.withLock { Self.landed = true }
            return (Data(#"{"results":[{"name":"activity.fit","status":"inserted","activity_id":"a-added"}]}"#.utf8), 200)
        }
    }

    private func foundNoConnection() -> Bool {
        Self.lock.withLock {
            defer { offline = false }
            return offline
        }
    }

    static var added: [Activity] {
        guard lock.withLock({ landed }) else { return [] }
        return [Activity(id: "a-added", sport: "trail_run", startedAt: "2026-01-15T07:00:00+00:00", elapsedS: 1_200, movingS: 1_190,
                         distanceM: 3_570, ascentM: 60, descentM: 65, avgHr: 150, maxHr: 160, avgPowerW: 280, powerSource: "native",
                         source: "fit_upload", origin: "athlete_file")]
    }
}

extension FixtureReads {
    static var efforts: [Activity] { madeUp + FixtureActivityUpload.added + [longEffort] }
}
