// This iPhone's registration for push alerts (ST-162): the push-alerts
// function's register-device and revoke-device routes. The app's own end of
// rest is a local notification and needs none of this.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What Apple calls this app on this phone, and whether alerts would show.
public struct PushDevice: Encodable, Equatable, Sendable {
    /// Which of Apple's push servers knows the token.
    public enum Environment: String, Encodable, Sendable {
        case production, sandbox

        /// A build signed for development says so in the provisioning profile
        /// inside it. An App Store or TestFlight build has no such profile.
        public init(profile: Data?) {
            // Signed binary around a property list, so the bytes are searched.
            guard let profile, let key = profile.range(of: Data("<key>aps-environment</key>".utf8)) else {
                self = .production
                return
            }
            let value = String(decoding: profile[key.upperBound...].prefix(80), as: UTF8.self)
            self = value.drop(while: \.isWhitespace).hasPrefix("<string>development</string>") ? .sandbox : .production
        }
    }

    public let token: String
    public let environment: Environment
    public let alertsAllowed: Bool

    enum CodingKeys: String, CodingKey { case token, environment, alertsAllowed = "alerts_allowed" }

    public init(token: Data, environment: Environment, alertsAllowed: Bool) {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
        self.alertsAllowed = alertsAllowed
    }
}

/// One signed-in account's registration of this phone. The requests go one at
/// a time, so an older answer never overwrites a newer one, and none is sent
/// after `end()`.
public actor PushRegistration {
    private let config: PostgRESTConfig
    private let accessToken: @Sendable () async throws -> String
    private let send: HTTPSend
    private var latest: PushDevice?
    private var saved: PushDevice?
    private var sending: Task<Bool, Never>?
    private var ended = false

    public init(config: PostgRESTConfig, accessToken: @escaping @Sendable () async throws -> String,
                send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend) {
        self.config = config
        self.accessToken = accessToken
        self.send = send
    }

    /// Tell the server about this phone unless it already knows. A failure is
    /// left for the next time the app is opened.
    public func update(_ device: PushDevice) async {
        latest = device
        // Whoever is already sending picks up `latest` when it is done.
        guard sending == nil else { return }
        while !ended, let device = latest, device != saved {
            let task = Task { await post("register-device", device, timeout: 15) }
            sending = task
            let accepted = await task.value
            sending = nil
            guard accepted else { return }
            saved = device
        }
    }

    /// Before sign-out, while the account can still say so: no more alerts for
    /// it on this phone. Never holds sign-out for more than a few seconds.
    public func end() async {
        ended = true
        sending?.cancel()
        // A registration that did reach the server must be undone after it.
        _ = await sending?.value
        guard let device = latest else { return }
        let revoke = Task { await post("revoke-device", device, timeout: 4) }
        // Renewing an expired token first can take longer than the request.
        let limit = Task {
            try? await Task.sleep(for: .seconds(4))
            revoke.cancel()
        }
        _ = await revoke.value
        limit.cancel()
    }

    private func post(_ route: String, _ device: PushDevice, timeout: TimeInterval) async -> Bool {
        var req = URLRequest(url: config.url.appendingPathComponent("functions/v1/push-alerts/\(route)"))
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        do {
            req.httpBody = try JSONEncoder().encode(device)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
            let (_, status) = try await send(req)
            return status == 200
        } catch {
            return false
        }
    }
}

public enum PushAlert {
    /// Whether an alert that arrives while the app is open shows. A rest's does
    /// not: the open app has its own timer, and one rest is one alert.
    public static func showsWhileOpen(kind: String?) -> Bool { kind != "rest" }

    /// Whether tapping it opens the check-in: it asks how a pain feels, or
    /// whether anything bothers you, and that is where the answer goes.
    public static func opensCheckIn(kind: String?) -> Bool { asksOfTheMorning(kind: kind) || kind == "ostrc_weekly" }

    /// "How does it feel this morning?": a pain rated then is the morning's, so it is not asked again.
    public static func asksOfTheMorning(kind: String?) -> Bool { kind == "next_morning_pain" }
}
