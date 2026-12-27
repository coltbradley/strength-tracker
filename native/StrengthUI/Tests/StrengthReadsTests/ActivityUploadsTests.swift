import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

private let me = "11111111-1111-4111-8111-111111111111"
private let other = "22222222-2222-4222-8222-222222222222"

private func token(_ sub: String) -> String { "e30.\(Data(#"{"sub":"\#(sub)"}"#.utf8).base64EncodedString()).x" }

/// Answers each upload in turn, keeping what arrived.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Result<(Int, String), URLError>]
    private var kept: [(request: URLRequest, body: Data)] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var signedInAs = me

    init(_ answers: [Result<(Int, String), URLError>]) { self.answers = answers }

    func then(_ more: Result<(Int, String), URLError>) { lock.withLock { answers.append(more) } }
    func pass(_ seconds: Double) { lock.withLock { clock += seconds } }
    func signIn(_ who: String) { lock.withLock { signedInAs = who } }
    var now: Date { lock.withLock { clock } }
    var who: String { lock.withLock { signedInAs } }
    var got: [(request: URLRequest, body: Data)] { lock.withLock { kept } }

    var send: FileSend {
        { [self] request, file, progress in
            let body = try Data(contentsOf: file)
            progress(1)
            return try lock.withLock {
                kept.append((request, body))
                let (status, text) = try answers.removeFirst().get()
                return (Data(text.utf8), status)
            }
        }
    }
}

private func inserted(_ id: String = "a1", _ name: String = "activity.fit") -> Result<(Int, String), URLError> {
    .success((200, #"{"mode":"upload","results":[{"name":"\#(name)","status":"inserted","activity_id":"\#(id)","duplicate_of":null}]}"#))
}

@Suite("Activity files on their way")
struct ActivityUploadsTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("uploads-\(UUID().uuidString)")

    private func open(_ server: Server, owner: String = me, garmin: Set<String> = []) throws -> ActivityUploads {
        try ActivityUploads(directory: folder, owner: owner, config: PostgRESTConfig(url: URL(string: "https://x.test")!, anonKey: "anon"),
                            accessToken: { token(server.who) }, send: server.send, joinedGarmin: { garmin.intersection($0) },
                            now: { server.now }, skewDelay: .zero)
    }

    private func file(_ text: String = "made up") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = folder.appendingPathComponent("in-\(UUID().uuidString)")
        try Data(text.utf8).write(to: f)
        return f
    }

    private func left(_ owner: String = me) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(owner).path).map { ($0 as NSString).pathExtension }.sorted()
    }

    @Test("sent as the account, under a plain name, and removed once it is in")
    func sends() async throws {
        let server = Server([inserted()])
        let queue = try open(server)
        try await queue.add(try file(), name: "Home to work.fit", format: "fit")
        #expect(try left() == ["bytes", "json"])
        let done = await queue.sendDue()
        #expect(done.map(\.state) == [.done([.init(name: "Home to work.fit", kind: .added, activityId: "a1")])])
        let (request, body) = try #require(server.got.first)
        #expect(request.url?.absoluteString == "https://x.test/functions/v1/endurance-sync/upload?name=activity.fit")
        #expect(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token(me))")
        #expect(body == Data("made up".utf8))
        #expect(try left() == ["json"])
        await queue.clearFinished()
        #expect(try left() == [])
        #expect(await queue.sendDue().isEmpty)
    }

    @Test("offline keeps it, also over a restart, and it goes later")
    func offline() async throws {
        let server = Server([.failure(URLError(.notConnectedToInternet))])
        let queue = try open(server)
        try await queue.add(try file("one"), name: "one.fit", format: "fit")
        server.pass(1)
        try await queue.add(try file("two"), name: "two.fit", format: "fit")
        #expect(await queue.sendDue().isEmpty)
        // The second was not tried: it would have found the same.
        #expect(server.got.count == 1)
        #expect(await queue.all().map(\.state) == [.waiting(.offline), .waiting(.toSend)])
        server.then(inserted("a1"))
        server.then(inserted("a2"))
        let again = try open(server)
        #expect(await again.sendDue().count == 2)
        #expect(server.got.map { String(decoding: $0.body, as: UTF8.self) } == ["one", "one", "two"])
    }

    @Test("never sent for another account")
    func otherAccount() async throws {
        let server = Server([inserted()])
        let mine = try open(server)
        try await mine.add(try file(), name: "run.fit", format: "fit")
        // Someone else signs in on this phone: their queue is empty, and mine will not go.
        server.signIn(other)
        let theirs = try open(server, owner: other)
        #expect(await theirs.all().isEmpty)
        await theirs.sendDue()
        await mine.sendDue()
        #expect(server.got.isEmpty)
        #expect(await mine.all().map(\.state) == [.waiting(.signIn)])
        server.signIn(me)
        #expect(await mine.sendDue().count == 1)
        #expect(server.got.count == 1)
    }

    @Test("each answer, and whether the file is kept")
    func answers() async throws {
        let server = Server([])
        let queue = try open(server, garmin: ["g1"])
        func answer(_ status: Int, _ body: String) async throws -> ActivityUpload.State? {
            await queue.clearFinished()
            for item in await queue.all() { await queue.remove(item.id) }
            server.then(.success((status, body)))
            try await queue.add(try file(), name: "run.fit", format: "fit")
            await queue.sendDue()
            return await queue.all().first?.state
        }
        #expect(try await answer(200, #"{"results":[{"name":"f","status":"inserted","activity_id":"g1"}]}"#)
            == .done([.init(name: "run.fit", kind: .joinedGarmin, activityId: "g1")]))
        #expect(try await answer(200, #"{"results":[{"name":"f","status":"duplicate","activity_id":"a1","duplicate_of":"c1"}]}"#)
            == .done([.init(name: "run.fit", kind: .joinedOther, activityId: "c1")]))
        #expect(try await answer(200, #"{"results":[{"name":"f","status":"already_held","activity_id":"a1","duplicate_of":null}]}"#)
            == .done([.init(name: "run.fit", kind: .alreadyHere, activityId: "a1")]))
        #expect(try await answer(422, #"{"results":[{"name":"f","status":"rejected","error":"GPX has no track"}]}"#)
            == .done([.init(name: "run.fit", kind: .rejected("GPX has no track"))]))
        #expect(try await answer(422, #"{"error":"Could not read the ZIP: x"}"#) == .refused("Could not read the ZIP: x"))
        #expect(try await answer(413, #"{"error":"Upload is over"}"#) == .tooBig)
        #expect(try left() == ["json"])
        for (status, body, why) in [(500, "", ActivityUpload.Waiting.serverTrouble), (404, "", .serverTrouble), (200, "<html>", .serverTrouble),
                                    (401, #"{"error":"Sign in first"}"#, .signIn), (429, #"{"retry_after_seconds":60}"#, .dailyLimit)] {
            #expect(try await answer(status, body) == .waiting(why))
            #expect(try left() == ["bytes", "json"])
        }
    }

    @Test("the daily limit waits for the time the server gave, unless asked")
    func dailyLimit() async throws {
        let server = Server([.success((429, #"{"retry_after_seconds":600}"#)), .success((429, #"{"retry_after_seconds":600}"#)), inserted()])
        let queue = try open(server)
        try await queue.add(try file(), name: "run.fit", format: "fit")
        await queue.sendDue()
        #expect(await queue.nextTry() == server.now.addingTimeInterval(600))
        await queue.sendDue()
        #expect(server.got.count == 1)
        await queue.sendDue(evenIfEarly: true)
        #expect(server.got.count == 2)
        server.pass(601)
        #expect(await queue.sendDue().count == 1)
    }

    @Test("a server that keeps failing is asked less and less, and the next file still goes")
    func trouble() async throws {
        let server = Server([.success((500, "")), inserted(), .success((500, ""))])
        let queue = try open(server)
        try await queue.add(try file("bad"), name: "bad.fit", format: "fit")
        try await queue.add(try file("good"), name: "good.fit", format: "fit")
        #expect(await queue.sendDue().map(\.name) == ["good.fit"])
        #expect(await queue.nextTry() == server.now.addingTimeInterval(120))
        server.pass(121)
        await queue.sendDue()
        #expect(await queue.nextTry() == server.now.addingTimeInterval(240))
    }

    @Test("a ZIP answers for each file in it, without the Mac's notes")
    func zip() async throws {
        let server = Server([.success((200, #"{"results":[{"name":"a.fit","status":"inserted","activity_id":"a1"},{"name":"b.fit","status":"rejected","error":"no"},{"name":"__MACOSX/._a.gpx","status":"rejected","error":"no"}]}"#))])
        let queue = try open(server)
        try await queue.add(try file(), name: "export.zip", format: "zip")
        #expect(await queue.sendDue().first?.state == .done([.init(name: "a.fit", kind: .added, activityId: "a1"), .init(name: "b.fit", kind: .rejected("no"))]))
    }

    @Test("stopped halfway, it is as if it was never tried")
    func stopped() async throws {
        let server = Server([])
        let queue = try ActivityUploads(directory: folder, owner: me, config: PostgRESTConfig(url: URL(string: "https://x.test")!, anonKey: "anon"),
                                        accessToken: { token(me) }, send: { _, _, _ in try await Task.sleep(for: .seconds(30)); return (Data(), 500) },
                                        now: { server.now })
        let item = try await queue.add(try file(), name: "run.fit", format: "fit")
        let run = Task { await queue.sendDue() }
        try await Task.sleep(for: .milliseconds(100))
        // On its way: it cannot be dropped, and a second run does nothing.
        await queue.remove(item.id)
        #expect(await queue.sendDue().isEmpty)
        run.cancel()
        #expect(await run.value.isEmpty)
        #expect(await queue.all().map(\.state) == [.waiting(.toSend)])
        #expect(await queue.all().map(\.tries) == [0])
        await queue.remove(item.id)
        #expect(try left() == [])
    }

    @Test("what a crash left half done is put right")
    func crash() async throws {
        let server = Server([])
        let queue = try open(server)
        let gone = try await queue.add(try file(), name: "gone.fit", format: "fit")
        let kept = try await queue.add(try file(), name: "kept.fit", format: "fit")
        let mine = folder.appendingPathComponent(me)
        try FileManager.default.removeItem(at: mine.appendingPathComponent("\(gone.id).bytes"))
        try Data([1]).write(to: mine.appendingPathComponent("unrecorded.bytes"))
        #expect(await (try open(server)).all().map(\.id) == [kept.id])
        #expect(try left() == ["bytes", "json"])
    }
}
