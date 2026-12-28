// This phone's Garmin connection: the key and the token it uses, when a sync
// runs, and what Settings says about the last one. One actor, one run at a time.
//
// The key, the server token and Garmin's day-long bearer are one Keychain item,
// kept on this phone only and never written anywhere else. What is not secret
// (when it last ran, what came in) is a small record beside it.

import Foundation
import StrengthAuth
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What Settings shows.
public struct GarminStatus: Equatable, Sendable {
    /// This phone holds a key and is the device that syncs.
    public var connected: Bool
    public var syncing: Bool
    public var lastSync: Date?
    public var cameIn: String?
    /// One plain sentence when the last sync, or the last set-up, did not work.
    public var problem: String?
    /// Garmin has more waiting than one short run fetches.
    public var workLeft: Bool

    public init(connected: Bool = false, syncing: Bool = false, lastSync: Date? = nil, cameIn: String? = nil,
                problem: String? = nil, workLeft: Bool = false) {
        self.connected = connected
        self.syncing = syncing
        self.lastSync = lastSync
        self.cameIn = cameIn
        self.problem = problem
        self.workLeft = workLeft
    }
}

/// Why setting up did not work, as one plain sentence.
public struct GarminSetupProblem: LocalizedError, Equatable, Sendable {
    public var errorDescription: String?
}

/// Where the record that is not secret is kept.
public struct GarminMemory: Sendable {
    var load: @Sendable () -> Data?
    var save: @Sendable (Data?) -> Void

    public init(load: @escaping @Sendable () -> Data?, save: @escaping @Sendable (Data?) -> Void) {
        self.load = load
        self.save = save
    }

    static let onThisPhone = GarminMemory(
        load: { UserDefaults.standard.data(forKey: "garmin-pull") },
        save: { UserDefaults.standard.set($0, forKey: "garmin-pull") })
}

public actor GarminAccount {
    public enum Reason: Sendable {
        /// The app opened or came back.
        case opened
        /// "Sync now", or setting up: goes even while Garmin asked to be left alone.
        case asked
        /// BGAppRefreshTask.
        case refresh
        /// BGProcessingTask.
        case catchUp

        var limits: RunLimits {
            switch self {
            case .opened, .asked: .foreground
            case .refresh: .refresh
            case .catchUp: .catchUp
            }
        }
    }

    struct Secret: Codable, Equatable {
        var owner: String
        var key: String
        var ingestToken: String
        var bearer: Bearer?
    }

    struct Memory: Codable, Equatable {
        var lastAttempt: Date?
        var lastSync: Date?
        var cameIn: String?
        var problem: String?
        var workLeft = false
        /// Runs nobody asked for wait until then.
        var notBefore: Date?
        /// Failed runs in a row, for the wait after each.
        var failures = 0
        /// Garmin refused this key: nothing but a new key, or being asked, tries again.
        var keyRefused = false
        var routes: Routes?
    }

    /// Runs that came in before the server drew routes as it does now get theirs
    /// from the files it holds, once. Nothing is asked of Garmin.
    struct Routes: Codable, Equatable {
        /// Raised when the server draws every route anew (route.ts, ROUTE_VERSION):
        /// 2 is a line with its whole shape. What an older build remembers has none.
        static let current = 2
        var drawing: Int? = current
        /// The last page's end; nil is the start.
        var after: String?
        var missed = false
        var passes = 0
        var done = false

        static func left(_ remembered: Routes?) -> Routes { remembered.flatMap { $0.drawing == current ? $0 : nil } ?? Routes() }
    }

    /// Runs nobody asked for are at least this far apart.
    static let interval: TimeInterval = 15 * 60
    static let longestWait: TimeInterval = 6 * 3600
    /// Each is a stored file the server reads, within one request's minute.
    static let routePage = 5
    /// A file that cannot be read today may be tomorrow, but not for ever.
    static let routePasses = 3

    private let secrets: SecretStore
    private let memory: GarminMemory
    private let server: IngestServer
    private let garmin: GarminClient
    private let now: @Sendable () -> Date
    private let clock: @Sendable () -> TimeInterval
    private let accessToken: @Sendable (_ owner: String) async throws -> String
    private var running = false

    init(secrets: SecretStore, memory: GarminMemory, functionURL: URL, send: @escaping GarminHTTP,
         now: @escaping @Sendable () -> Date, clock: @escaping @Sendable () -> TimeInterval,
         accessToken: @escaping @Sendable (_ owner: String) async throws -> String) {
        self.secrets = secrets
        self.memory = memory
        self.server = IngestServer(url: functionURL, send: send)
        self.garmin = GarminClient(send: send, now: now)
        self.now = now
        self.clock = clock
        self.accessToken = accessToken
    }

    #if canImport(Security)
    /// `anonKey` is the project's public key, which its gateway asks for on
    /// every call; `accessToken` answers for the signed-in person only.
    public static func onThisPhone(project: URL, anonKey: String,
                                   accessToken: @escaping @Sendable (_ owner: String) async throws -> String) -> GarminAccount {
        let host = project.host, started = ContinuousClock.now
        return GarminAccount(
            secrets: KeychainStore(service: "productions.graphite.strength.garmin", label: "Strength Garmin sync", thisDeviceOnly: true),
            memory: .onThisPhone, functionURL: project.appendingPathComponent("functions/v1/endurance-sync"),
            send: { request in
                var request = request
                if request.url?.host == host { request.setValue(anonKey, forHTTPHeaderField: "apikey") }
                return try await GarminNetwork.send(request)
            },
            now: { Date() }, clock: { started.duration(to: .now) / .seconds(1) }, accessToken: accessToken)
    }
    #endif

    // MARK: What is kept

    /// Throws when the Keychain cannot be read, as before the first unlock:
    /// "cannot tell" is never "not connected".
    private func secret() throws -> Secret? {
        try secrets.read().flatMap { try? JSONDecoder().decode(Secret.self, from: $0) }
    }

    private var remembered: Memory {
        get { memory.load().flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory() }
        set { memory.save(try? JSONEncoder().encode(newValue)) }
    }

    /// A run that outlives a disconnect or a sign-out must not put the item back.
    private func keep(_ bearer: Bearer?, for ingestToken: String) throws {
        guard var s = try secret(), s.ingestToken == ingestToken else { return }
        s.bearer = bearer
        try secrets.write(JSONEncoder().encode(s))
    }

    public func status() -> GarminStatus {
        let m = remembered
        let connected = (try? secret()) != nil
        return GarminStatus(connected: connected, syncing: running, lastSync: m.lastSync, cameIn: m.cameIn, problem: m.problem,
                            workLeft: connected && m.workLeft && !m.keyRefused)
    }

    // MARK: Setting up and stopping

    /// Garmin is asked about the key first, so a key or a network it refuses
    /// leaves whatever syncs now (the Mac) as it was. Only then does the server
    /// make this phone the device that syncs, which ends the Mac's turn.
    public func connect(pasted: String, owner: String) async throws {
        guard !running else { throw GarminSetupProblem(errorDescription: "A sync is running. Try again when it is done.") }
        guard let key = GarminKey.clean(pasted) else {
            throw GarminSetupProblem(errorDescription: "That is not a Garmin key. Copy the whole key from Garmin, then paste again.")
        }
        running = true
        defer { running = false }
        do {
            let bearer = try await garmin.mint(key)
            let token = IngestToken.make()
            let access = try await accessToken(owner)
            try await server.register(label: "iPhone", token: token, accessToken: access)
            do {
                try secrets.write(JSONEncoder().encode(Secret(owner: owner, key: key, ingestToken: token, bearer: bearer)))
            } catch {
                _ = try? await server.op("revoke", token: token)
                throw GarminSetupProblem(errorDescription: "This phone could not store the key safely, so nothing was set up. Try again.")
            }
            remembered = Memory()
        } catch let e as GarminFailure {
            throw GarminSetupProblem(errorDescription: Self.setupSentence(e, keyLength: key.count))
        } catch let e as GarminSetupProblem {
            throw e
        } catch {
            // Garmin took the key; the app's own sign-in could not be shown.
            throw GarminSetupProblem(errorDescription: "Your sign-in could not be checked, so nothing was set up. Try again when you are online.")
        }
    }

    /// "Disconnect". When another device has taken over, only this phone's copy
    /// goes; otherwise the connection itself ends too. Activities stay.
    public func disconnect() async throws {
        guard let s = try secret() else { return try forget() }
        do {
            _ = try await server.op("connection", token: s.ingestToken)
            try await server.disconnect(accessToken: try await accessToken(s.owner))
        } catch let e as GarminFailure where e.source == .server && (e.status == 401 || e.status == 409) {
            // Not this phone's connection any more.
        } catch {
            throw GarminSetupProblem(errorDescription: "The server could not be told, so nothing changed. Try again when you are online.")
        }
        try forget()
    }

    /// Sign-out, or another account. The key is gone from this phone when this
    /// returns, online or not. Telling the server to forget the token goes on
    /// behind it, so a slow network never holds up signing out: a token nobody
    /// holds can do nothing, and it ends by itself within a year.
    @discardableResult
    public func end() throws -> Task<Void, Never>? {
        let s = try? secret()
        try forget()
        guard let s else { return nil }
        return Task { [server] in _ = try? await server.op("revoke", token: s.ingestToken) }
    }

    /// The connection of anyone but `owner` goes (a different account signed in).
    public func keepOnly(owner: String) throws {
        if let s = try secret(), s.owner != owner { try end() }
    }

    private func forget() throws {
        try secrets.delete()
        memory.save(nil)
    }

    // MARK: Syncing

    static func due(_ m: Memory, _ reason: Reason, at now: Date) -> Bool {
        if case .asked = reason { return true }
        if m.keyRefused { return false }
        if let until = m.notBefore, until > now { return false }
        // A clock that was set back must not stop syncing.
        if let last = m.lastAttempt, last <= now, now.timeIntervalSince(last) < interval { return false }
        return true
    }

    /// Does nothing when nothing is set up, a run is going, or it is not time.
    @discardableResult
    public func sync(_ reason: Reason, owner: String) async -> GarminStatus {
        guard !running, let s = try? secret(), s.owner == owner, Self.due(remembered, reason, at: now()) else { return status() }
        running = true
        defer { running = false }
        let before = remembered
        remembered.lastAttempt = now()
        var m = before
        m.lastAttempt = remembered.lastAttempt
        do {
            var scheduled = true
            if case .asked = reason { scheduled = false }
            let run = GarminRun(key: s.key, ingestToken: s.ingestToken, bearer: s.bearer, garmin: garmin, server: server, limits: reason.limits,
                                clock: clock, saveBearer: { [weak self] in try await self?.keep($0, for: s.ingestToken) })
            let began = clock(), result = try await run.run(scheduled: scheduled)
            try Task.checkCancellation()
            if result.status != .notConnected, result.status != .disabled { try await drawRoutes(s.ingestToken, reason, since: began) }
            Self.note(result, in: &m, keyLength: s.key.count, at: now())
            m.workLeft = m.workLeft || !Routes.left(remembered.routes).done
        } catch let e as GarminFailure {
            if e.source == .server, e.status == 401 || e.status == 409 {
                // The server knows another device now, or none.
                guard (try? secret())?.ingestToken == s.ingestToken else { return finished() }
                do {
                    try forget()
                    m = Memory()
                    m.problem = "This phone no longer syncs Garmin: another device took over, Garmin was disconnected, or a year went by. Paste the key to set it up again."
                } catch { m.problem = "This phone no longer syncs Garmin, but its key could not be removed. Tap Disconnect." }
                remembered = m
                return finished()
            }
            var r = RunResult(status: .failed)
            r.failures = [e]
            Self.note(r, in: &m, keyLength: s.key.count, at: now())
        } catch {
            // Cut short: not a failure, and the next chance goes on from here.
            m = before
            m.workLeft = true
        }
        // Signed out or set up again meanwhile: that record stands.
        if (try? secret())?.ingestToken == s.ingestToken {
            m.routes = remembered.routes
            remembered = m
        }
        return finished()
    }

    /// A server that does not answer is tried again by the next sync; what came
    /// in from Garmin stands either way.
    private func drawRoutes(_ token: String, _ reason: Reason, since began: TimeInterval) async throws {
        if case .refresh = reason { return }
        var at = Routes.left(remembered.routes)
        while !at.done, clock() - began < reason.limits.seconds {
            let page: JSON
            do {
                page = try await server.op("routes", ["after": .text(at.after), "limit": .int(Self.routePage)], token: token)
            } catch {
                try Task.checkCancellation()
                return
            }
            guard (try? secret())?.ingestToken == token else { return }
            if page["failed"]?.array.isEmpty == false { at.missed = true }
            let next = page["next"]?.string
            if let next, next != at.after {
                at.after = next
            } else {
                at.passes += 1
                at.done = !at.missed || at.passes >= Self.routePasses
                (at.after, at.missed) = (nil, false)
                remembered.routes = at
                return
            }
            remembered.routes = at
        }
    }

    private func finished() -> GarminStatus {
        var s = status()
        s.syncing = false
        return s
    }

    static func note(_ r: RunResult, in m: inout Memory, keyLength: Int, at now: Date) {
        m.workLeft = r.workLeft
        m.keyRefused = r.failures.contains(where: \.keyRefused)
        let a = r.activities
        if a.inserted + a.summaryOnly + r.weights > 0 || r.status == .ok { m.cameIn = cameIn(r) }
        if r.status == .ok || r.status == .partial { m.lastSync = now }
        m.problem = problem(r, keyLength: keyLength)

        // Wait longer after each run Garmin or the server turned away. No
        // connection is not that: it costs nobody anything, so the next open tries.
        let away = r.failures.filter { $0.source != .offline && ($0.retryable || $0.authRefused) }
        if away.isEmpty {
            m.failures = 0
            m.notBefore = nil
            if r.failures.contains(where: { $0.source == .offline }) { m.lastAttempt = nil }
        } else {
            m.failures += 1
            let wait = min(interval * pow(2, Double(min(m.failures, 10) - 1)), longestWait)
            m.notBefore = now.addingTimeInterval(max(wait, Double(r.retryAfter ?? 0)))
        }
    }

    // MARK: The words

    static func cameIn(_ r: RunResult) -> String {
        func n(_ v: Int, _ one: String, _ many: String) -> String? { v == 0 ? nil : "\(v) \(v == 1 ? one : many)" }
        let new = [n(r.activities.inserted + r.activities.summaryOnly, "new activity", "new activities"),
                   n(r.weights, "weigh-in", "weigh-ins")].compactMap { $0 }
        return new.isEmpty ? "Nothing new" : new.joined(separator: ", ")
    }

    static func problem(_ r: RunResult, keyLength: Int) -> String? {
        switch r.status {
        case .ok, .partial, .unfinished: return nil
        case .notConnected, .disabled: return "Garmin sync is turned off for your account."
        case .failed: break
        }
        // The one that matters most first: Garmin saying no, then anything else.
        guard let worst = r.failures.first(where: \.authRefused) ?? r.failures.first(where: \.retryable) ?? r.failures.first else { return nil }
        return sentence(worst, keyLength: keyLength)
    }

    static func setupSentence(_ e: GarminFailure, keyLength: Int) -> String {
        switch (e.source, e.status) {
        case (.server, 409): "Garmin is not turned on for this account yet. Whoever runs the app has to do that first."
        case (.server, 429): "Too many tries today. Try again tomorrow."
        case (.server, _): "Garmin accepted the key, but the app's server could not set this phone up. Try again in a minute."
        case (.offline, _), (.timeout, _): "No answer. Check the connection and paste the key again."
        default: sentence(e, keyLength: keyLength)
        }
    }

    static func sentence(_ e: GarminFailure, keyLength: Int) -> String {
        let code = e.status.map { " (HTTP \($0))" } ?? ""
        switch e.source {
        case .key where e.authRefused:
            let short = keyLength < GarminKey.usualLength
                ? "It is \(keyLength) characters and Garmin's are \(GarminKey.usualLength), so some of it is missing. " : ""
            return "Garmin did not accept the key\(code). \(short)Copy all of it from Garmin and paste it again."
        case .key, .garmin:
            if e.status == 429 { return "Garmin asked this phone to wait\(code). It tries again later." }
            // Garmin knows the key and refuses the network: 500 for a good key, as from our server.
            if e.source == .key { return "Garmin turned this connection away\(code). It may not accept this network: try again on home Wi-Fi." }
            if e.authRefused { return "Garmin refused this phone's requests\(code). Try again on home Wi-Fi." }
            return e.retryable ? "Garmin did not answer properly\(code). The next sync tries again." : "Garmin would not send everything\(code). The rest came in."
        case .server:
            return e.retryable ? "The app's server could not take everything\(code). The next sync tries again." : "One activity could not be stored\(code). The rest came in."
        case .offline: return "No connection. The next sync tries again."
        case .timeout: return "No answer in time. The next sync tries again."
        }
    }
}
