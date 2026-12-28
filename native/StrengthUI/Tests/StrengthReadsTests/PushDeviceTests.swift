import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

private let token = Data([0x0a, 0xff] + [UInt8](repeating: 1, count: 30))

private func device(_ allowed: Bool = true) -> PushDevice {
    PushDevice(token: token, environment: .production, alertsAllowed: allowed)
}

private func registration(_ server: StubServer) -> PushRegistration {
    PushRegistration(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
                     accessToken: { "user-token" }, send: server.send)
}

/// The first request waits until it is let go, or until it is cancelled.
private actor Gate {
    private var open = false
    private(set) var arrived = false
    func wait() async throws {
        arrived = true
        while !open {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(2))
        }
    }
    func release() { open = true }
    func untilArrived() async throws { while !arrived { try await Task.sleep(for: .milliseconds(2)) } }
}

@Suite("Push device")
struct PushDeviceTests {
    @Test func onlyADevelopmentProfileMeansTheSandbox() {
        func environment(_ value: String) -> PushDevice.Environment {
            // A profile is signed binary around a property list.
            .init(profile: Data([0x30, 0x82, 0xff, 0x00])
                + Data("<key>aps-environment</key>\n\t\t<string>\(value)</string>".utf8) + Data([0xfe]))
        }
        #expect(environment("development") == .sandbox)
        #expect(environment("production") == .production)
        #expect(PushDevice.Environment(profile: nil) == .production)
    }

    @Test func registeringSendsWhatTheFunctionReads() async throws {
        let server = StubServer()
        await registration(server).update(device(false))
        let req = try #require(server.requests.first)
        #expect(req.url?.path == "/functions/v1/push-alerts/register-device")
        #expect(req.httpMethod == "POST")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer user-token")
        let sent = try #require(req.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(Set(body.keys) == ["token", "environment", "alerts_allowed"])
        #expect(body["token"] as? String == "0aff" + String(repeating: "01", count: 30))
        #expect(body["environment"] as? String == "production")
        #expect(body["alerts_allowed"] as? Bool == false)
    }

    @Test func theServerIsToldOnceUntilSomethingChanges() async {
        let server = StubServer()
        let push = registration(server)
        await push.update(device())
        await push.update(device())
        #expect(server.requests.count == 1)
        await push.update(device(false))
        #expect(server.requests.count == 2)
    }

    @Test func aFailureIsTriedAgainTheNextTime() async {
        let server = StubServer()
        let push = registration(server)
        server.offline = true
        await push.update(device())
        server.offline = false
        server.route("register-device", 500, "{}")
        await push.update(device())
        server.route("register-device", 200, "{}")
        await push.update(device())
        await push.update(device())
        #expect(server.requests.count == 3)
    }

    @Test func aChangeWhileSendingGoesAfterIt() async throws {
        let server = StubServer(), gate = Gate(), answer = server.send
        let push = PushRegistration(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "a"),
                                    accessToken: { "t" }, send: { req in
            try await gate.wait()
            return try await answer(req)
        })
        async let first: Void = push.update(device())
        try await gate.untilArrived()
        await push.update(device(false))
        await gate.release()
        await first
        #expect(server.tables == ["register-device", "register-device"])
        let last = try #require(server.requests.last?.httpBody)
        #expect(String(decoding: last, as: UTF8.self).contains(#""alerts_allowed":false"#))
    }

    @Test func signingOutStopsARegistrationAndThenRevokes() async throws {
        let server = StubServer(), gate = Gate(), answer = server.send
        let push = PushRegistration(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "a"),
                                    accessToken: { "t" }, send: { req in
            if req.url?.lastPathComponent == "register-device" { try await gate.wait() }
            return try await answer(req)
        })
        async let first: Void = push.update(device())
        try await gate.untilArrived()
        await push.end()
        await first
        await push.update(device(false))
        #expect(server.tables == ["revoke-device"])
    }

    @Test func aPhoneNeverRegisteredHasNothingToRevoke() async {
        let server = StubServer()
        await registration(server).end()
        #expect(server.requests.isEmpty)
    }

    @Test func onlyARestStaysQuietWhileTheAppIsOpen() {
        #expect(!PushAlert.showsWhileOpen(kind: "rest"))
        #expect(PushAlert.showsWhileOpen(kind: "ostrc_weekly"))
        #expect(PushAlert.showsWhileOpen(kind: nil))
    }

    @Test func anAlertThatAsksHowItFeelsOpensTheCheckIn() {
        #expect(PushAlert.opensCheckIn(kind: "next_morning_pain") && PushAlert.opensCheckIn(kind: "ostrc_weekly"))
        #expect(!PushAlert.opensCheckIn(kind: "rest") && !PushAlert.opensCheckIn(kind: "workout") && !PushAlert.opensCheckIn(kind: nil))
        #expect(PushAlert.asksOfTheMorning(kind: "next_morning_pain") && !PushAlert.asksOfTheMorning(kind: "ostrc_weekly"))
    }
}
