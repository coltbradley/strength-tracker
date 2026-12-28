import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthAuth
import Testing
@testable import GarminPull

private let owner = "00000000-0000-4000-8000-00000000000a"
/// Not a key: a stand-in as long as one.
private let fakeKey = String(repeating: "k", count: 133)

final class FakeSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: Data?
    var refuses = false
    func read() throws -> Data? { try lock.withLock { if refuses { throw SecretStoreError(message: "locked") }; return kept } }
    func write(_ data: Data) throws { try lock.withLock { if refuses { throw SecretStoreError(message: "locked") }; kept = data } }
    func delete() throws { lock.withLock { kept = nil } }
}

/// Garmin and the server, with nothing new unless told otherwise.
final class World: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var bodies: [String] = []
    private var kept: Data?
    var time = Vectors.now
    var ticks: TimeInterval = 0
    var perRequest: TimeInterval = 0
    var mint: (Int, [String: String]) = (200, [:])
    var register = 200
    var op = 200
    var file: (Int, String) = (200, #"{"result":{"status":"inserted"}}"#)
    var list = "[]"
    var offline = false
    /// What the server says to each page of the route catch-up, then an end.
    var routes: [(Int, String)] = []
    var block: (@Sendable (String) async -> Void)?

    var requests: [String] { lock.withLock { log } }
    var everythingSent: String { lock.withLock { bodies.joined(separator: "\n") } }
    func forget() { lock.withLock { log = [] } }

    var memory: GarminMemory {
        GarminMemory(load: { self.lock.withLock { self.kept } }, save: { d in self.lock.withLock { self.kept = d } })
    }

    func answer(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!, server = url.host == functionURL.host
        let body = request.httpBody ?? Data()
        let op = server ? JSON.parse(body)?["op"]?.string : nil
        let what = (server ? "server " : "garmin ") + (op ?? url.lastPathComponent)
        lock.withLock {
            log.append(what)
            if server { bodies.append("\(url) \(request.allHTTPHeaderFields ?? [:]) \(String(decoding: body, as: UTF8.self))") }
            ticks += perRequest
        }
        if offline { throw URLError(.notConnectedToInternet) }
        await block?(what)
        try Task.checkCancellation()
        func say(_ status: Int, _ text: String, _ h: [String: String] = [:]) -> (Data, HTTPURLResponse) { reply(request, status, Data(text.utf8), h) }
        if !server {
            if what == "garmin token" {
                let claims = Data("{\"exp\":\(Int(time.timeIntervalSince1970) + 86_400)}".utf8).base64EncodedString()
                return say(mint.0, mint.0 == 200 ? "h.\(claims).s" : "no", mint.1)
            }
            if url.path.contains("activitylist") { return say(200, list) }
            return say(200, "{}")
        }
        if url.path.hasSuffix("/phone") { return say(register, #"{"ok":true}"#) }
        if url.path.hasSuffix("/mac/file") { return say(file.0, file.1) }
        if op == "revoke" { return say(200, "{}") }
        guard self.op == 200 else { return say(self.op, #"{"error":"no"}"#) }
        switch op {
        case "connection": return say(200, #"{"connection":{"enabled":true,"key_expires_at":null,"pull_mode":"phone","hold":{"rejected":null,"retry_after":null}}}"#)
        case "progress": return say(200, #"{"progress":{"wellness_through":"2026-01-16","weight_through":"2026-01-16","activity_gaps":{}}}"#)
        case "routes":
            let next = lock.withLock { routes.isEmpty ? (200, #"{"failed":[],"next":null}"#) : routes.removeFirst() }
            return say(next.0, next.1)
        case "summary": return say(200, #"{"held":true}"#)
        case "find": return say(200, #"{"held":null}"#)
        default: return say(200, "{}")
        }
    }

    func account(_ secrets: FakeSecrets = FakeSecrets()) -> GarminAccount {
        GarminAccount(secrets: secrets, memory: memory, functionURL: functionURL, send: { try await self.answer($0) },
                      now: { self.time }, clock: { self.lock.withLock { self.ticks } }, accessToken: { "session-of-\($0)" })
    }

    func connected(_ secrets: FakeSecrets = FakeSecrets()) async throws -> GarminAccount {
        let a = account(secrets)
        try await a.connect(pasted: fakeKey, owner: owner)
        forget()
        return a
    }
}

@Suite("Setting up")
struct GarminSetupTests {
    @Test("Garmin first, then the server, which sees a hash and never the key")
    func connects() async throws {
        let w = World(), a = w.account()
        try await a.connect(pasted: "  \(fakeKey)\n", owner: owner)
        #expect(w.requests == ["garmin token", "server phone"])
        #expect(w.everythingSent.contains("Bearer session-of-\(owner)"))
        #expect(!w.everythingSent.contains(fakeKey))
        #expect(!w.everythingSent.contains("stgd_"))
        #expect(await a.status().connected)
        await a.sync(.asked, owner: owner)
        #expect(!w.everythingSent.contains(fakeKey))
    }

    @Test("a key Garmin refuses changes nothing on the server, and a cut-off one is named")
    func refused() async {
        let w = World(), a = w.account()
        w.mint = (401, [:])
        await #expect(throws: GarminSetupProblem(errorDescription: "Garmin did not accept the key (HTTP 401). It is 128 characters and Garmin's are 133, so some of it is missing. Copy all of it from Garmin and paste it again.")) {
            try await a.connect(pasted: String(fakeKey.prefix(128)), owner: owner)
        }
        #expect(w.requests == ["garmin token"])
        #expect(await !a.status().connected)
    }

    @Test("a network Garmin refuses is not called a bad key")
    func network() async {
        let w = World(), a = w.account()
        w.mint = (500, [:])
        await #expect(throws: GarminSetupProblem(errorDescription: "Garmin turned this connection away (HTTP 500). It may not accept this network: try again on home Wi-Fi.")) {
            try await a.connect(pasted: fakeKey, owner: owner)
        }
        #expect(w.requests == ["garmin token"])
    }

    @Test("what is not a key is never sent", arguments: ["", "hello", "two words " + String(repeating: "k", count: 60), String(repeating: "é", count: 60)])
    func nonsense(_ text: String) async {
        let w = World(), a = w.account()
        await #expect(throws: GarminSetupProblem.self) { try await a.connect(pasted: text, owner: owner) }
        #expect(w.requests == [])
    }

    @Test("an account Garmin is not on for is told so; a key that cannot be kept is not used")
    func notForThem() async {
        let w = World(), secrets = FakeSecrets(), a = w.account(secrets)
        w.register = 409
        await #expect(throws: GarminSetupProblem(errorDescription: "Garmin is not turned on for this account yet. Whoever runs the app has to do that first.")) {
            try await a.connect(pasted: fakeKey, owner: owner)
        }
        w.register = 200
        secrets.refuses = true
        await #expect(throws: GarminSetupProblem.self) { try await a.connect(pasted: fakeKey, owner: owner) }
        #expect(w.requests.last == "server revoke")
    }
}

@Suite("Stopping")
struct GarminStopTests {
    @Test("sign-out removes everything, online or not")
    func signOut() async throws {
        for offline in [false, true] {
            let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
            await a.sync(.asked, owner: owner)
            w.forget()
            w.offline = offline
            let telling = try await a.end()
            #expect(try secrets.read() == nil, "gone before the server answers")
            await telling?.value
            #expect(try secrets.read() == nil)
            #expect(await a.status() == GarminStatus())
            #expect(w.requests == ["server revoke"])
        }
    }

    @Test("another account never uses this one's key")
    func otherAccount() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        await a.sync(.asked, owner: "someone-else")
        #expect(w.requests == [])
        try await a.keepOnly(owner: owner)
        #expect(await a.status().connected)
        try await a.keepOnly(owner: "someone-else")
        #expect(try secrets.read() == nil)
    }

    @Test("Disconnect ends the connection; offline it changes nothing; after a takeover only this phone's copy goes")
    func disconnect() async throws {
        let w = World(), a = try await w.connected()
        w.offline = true
        await #expect(throws: GarminSetupProblem.self) { try await a.disconnect() }
        #expect(await a.status().connected)
        w.offline = false
        w.forget()
        try await a.disconnect()
        #expect(w.requests == ["server connection", "server disconnect"])
        #expect(await !a.status().connected)

        let v = World(), b = try await v.connected()
        v.op = 401
        try await b.disconnect()
        #expect(v.requests == ["server connection"])
        #expect(await !b.status().connected)
    }

    @Test("signed out during a run: the run does not bring the key back")
    func duringRun() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        w.block = { what in if what == "server progress" { _ = try? await a.end() } }
        await a.sync(.asked, owner: owner)
        #expect(try secrets.read() == nil)
        #expect(await a.status() == GarminStatus())
    }

    @Test("the server knows another device now: the key goes, and Settings says so")
    func takenOver() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        w.op = 401
        let s = await a.sync(.opened, owner: owner)
        #expect(w.requests == ["server connection"], "Garmin is not called")
        #expect(!s.connected && s.problem?.contains("another device took over") == true)
        #expect(try secrets.read() == nil)
    }
}

@Suite("When it runs")
struct GarminScheduleTests {
    @Test("at most every 15 minutes unless asked")
    func interval() async throws {
        let w = World(), a = try await w.connected()
        let s = await a.sync(.opened, owner: owner)
        #expect(s.lastSync == w.time && s.cameIn == "Nothing new" && s.problem == nil && !s.syncing)
        w.forget()
        w.time += 14 * 60
        await a.sync(.opened, owner: owner)
        #expect(w.requests == [])
        await a.sync(.asked, owner: owner)
        #expect(!w.requests.isEmpty)
        w.forget()
        w.time += 15 * 60
        await a.sync(.refresh, owner: owner)
        #expect(!w.requests.isEmpty)
    }

    @Test("Garmin turning it away is waited out, longer each time, and at least as long as it asked")
    func backsOff() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        // The bearer lapses, so every run asks Garmin for one.
        func fail() async -> Bool {
            w.forget()
            w.time += 86_400
            await a.sync(.asked, owner: owner)
            return w.requests.contains("garmin token")
        }
        func runs(after minutes: Double) async -> Bool {
            w.forget()
            let was = w.time
            w.time += minutes * 60
            let m = GarminAccount.due(try! JSONDecoder().decode(GarminAccount.Memory.self, from: w.memory.load()!), .opened, at: w.time)
            w.time = was
            return m
        }
        func waits(_ minutes: Double) async -> Bool {
            let early = await runs(after: minutes - 1), late = await runs(after: minutes + 1)
            return !early && late
        }
        w.mint = (503, [:])
        #expect(await fail())
        #expect(await waits(15))
        #expect(await fail())
        #expect(await waits(30))
        w.mint = (429, ["Retry-After": "7200"])
        #expect(await fail())
        #expect(await waits(120))
        #expect(await a.status().problem == "Garmin asked this phone to wait (HTTP 429). It tries again later.")
        for _ in 0..<12 { _ = await fail() }
        #expect(await runs(after: 6 * 60 + 1))
        w.mint = (200, [:])
        _ = await fail()
        #expect(await runs(after: 16))
        #expect(await a.status().problem == nil)
    }

    @Test("a refused key is not tried again until asked")
    func refusedKey() async throws {
        let w = World(), a = try await w.connected()
        w.time += 86_400
        w.mint = (403, [:])
        #expect(await a.sync(.opened, owner: owner).problem == "Garmin did not accept the key (HTTP 403). Copy all of it from Garmin and paste it again.")
        w.time += 30 * 86_400
        w.forget()
        await a.sync(.catchUp, owner: owner)
        #expect(w.requests == [])
        w.mint = (200, [:])
        #expect(await a.sync(.asked, owner: owner).problem == nil)
    }

    @Test("no connection costs nothing: the next open tries again")
    func offline() async throws {
        let w = World(), a = try await w.connected()
        w.offline = true
        #expect(await a.sync(.opened, owner: owner).problem == "No connection. The next sync tries again.")
        w.offline = false
        #expect(await a.sync(.opened, owner: owner).problem == nil)
    }

    @Test("never two at once")
    func single() async throws {
        let w = World(), a = try await w.connected()
        w.block = { what in if what == "server connection" { await a.sync(.asked, owner: owner) } }
        await a.sync(.asked, owner: owner)
        #expect(w.requests.filter { $0 == "server connection" }.count == 1)
    }

    @Test("a cancelled run is not a failure, and the next open goes on")
    func cancelled() async throws {
        let w = World(), a = try await w.connected()
        w.block = { what in if what == "server progress" { withUnsafeCurrentTask { $0?.cancel() } } }
        let s = await Task { await a.sync(.opened, owner: owner) }.value
        #expect(s.problem == nil && s.lastSync == nil && s.workLeft)
        w.block = nil
        w.forget()
        #expect(await a.sync(.opened, owner: owner).lastSync == w.time)
    }

    @Test("a locked Keychain is not 'not connected': nothing runs and nothing is forgotten")
    func locked() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        secrets.refuses = true
        await a.sync(.refresh, owner: owner)
        #expect(w.requests == [])
        secrets.refuses = false
        #expect(await a.status().connected)
    }
}

@Suite("Where a phone's run differs from the Mac's")
struct PhoneRunTests {
    static let listed = #"[{"activityId":7,"activityName":"Trail & hill","startTimeGMT":"2026-01-15 07:00:00"}]"#

    @Test("an original that is not a FIT holds its summary, without an error")
    func notAFit() async throws {
        let w = World(), a = try await w.connected()
        w.list = Self.listed
        w.file = (422, #"{"error":"holds no FIT","parse_error":true,"non_fit":["gpx"]}"#)
        let s = await a.sync(.asked, owner: owner)
        #expect(s.problem == nil && s.cameIn == "1 new activity")
        #expect(w.requests.contains("server summary"))
        #expect(w.everythingSent.contains("name=Trail%20%26%20hill"))
        #expect(w.everythingSent.contains(#""non_fit_file":1"#))
        w.file = (422, #"{"error":"bad header","parse_error":true}"#)
        #expect(await a.sync(.asked, owner: owner).problem != nil)
    }

    @Test("runs from before the server drew routes get theirs once, page by page, and go on after a stop")
    func routes() async throws {
        let w = World(), secrets = FakeSecrets(), a = try await w.connected(secrets)
        w.routes = [(200, #"{"failed":[],"next":"id-1"}"#), (503, "{}")]
        let first = await a.sync(.asked, owner: owner)
        #expect(first.problem == nil && first.lastSync != nil && first.workLeft)
        #expect(w.requests.filter { $0 == "server routes" }.count == 2)
        // One file could not be read: it is asked for once more, from the start.
        w.routes = [(200, #"{"failed":[{"activity_id":"x"}],"next":null}"#)]
        w.forget()
        #expect(await a.sync(.asked, owner: owner).workLeft)
        #expect(w.everythingSent.contains(#""after":"id-1""#))
        #expect(await !a.sync(.asked, owner: owner).workLeft)
        #expect(w.requests.filter { $0 == "server routes" }.count == 2)
        await a.sync(.asked, owner: owner)
        #expect(w.requests.filter { $0 == "server routes" }.count == 2, "done is done")

        // What an older build finished was drawn the older way: once more, from the start.
        var saved = try JSONDecoder().decode(GarminAccount.Memory.self, from: #require(w.memory.load()))
        #expect(saved.routes?.done == true)
        saved.routes?.drawing = nil
        w.memory.save(try JSONEncoder().encode(saved))
        w.forget()
        let updated = w.account(secrets)
        #expect(await !updated.sync(.asked, owner: owner).workLeft)
        #expect(w.requests.filter { $0 == "server routes" }.count == 1)
        await updated.sync(.asked, owner: owner)
        #expect(w.requests.filter { $0 == "server routes" }.count == 1)
    }

    @Test("a short background refresh leaves routes for later")
    func routesWait() async throws {
        let w = World(), a = try await w.connected()
        #expect(await a.sync(.refresh, owner: owner).workLeft)
        #expect(!w.requests.contains("server routes"))
    }

    @Test("out of time between requests: no error, no success, and more to do")
    func shortOnTime() async throws {
        let w = World(), a = try await w.connected()
        w.list = Self.listed
        w.perRequest = 5
        let s = await a.sync(.refresh, owner: owner)
        #expect(s.problem == nil && s.lastSync == nil && s.workLeft)
        #expect(!w.everythingSent.contains(#""last_success_at""#))
        #expect(w.requests.last == "server status")
        #expect(!w.requests.contains("garmin 7"), "no download is started after its time")
    }
}
