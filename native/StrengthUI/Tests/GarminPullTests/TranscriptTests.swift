import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import GarminPull

/// native/fixtures/garmin-pull.json: what the TypeScript the Mac runs reads and
/// asks for (endurance-sync/phone_vectors.ts writes it).
enum Vectors {
    static let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "fixtures/garmin-pull.json")
    static let all: JSON = JSON.parse((try? Data(contentsOf: file)) ?? Data()) ?? .null
    static let now = Days.instant(all["now"]?.string) ?? .distantPast
    static let key = all["key"]?.string ?? ""
    static let runs = (all["runs"]?.array ?? []).compactMap { $0["name"]?.string }
    static func run(_ name: String) -> JSON { all["runs"]!.array.first { $0["name"]?.string == name }! }
}

let functionURL = URL(string: "https://example.test/functions/v1/endurance-sync")!
let ingestToken = "stgd_" + String(repeating: "a", count: 64)

func reply(_ request: URLRequest, _ status: Int, _ body: Data = Data(), _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
    (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
}

@Suite("The run, against the Mac's transcript")
struct TranscriptTests {
    /// Answers each request with the next recorded answer, if it is the request that was recorded.
    actor Replay {
        var calls: ArraySlice<JSON>
        var problems: [String] = []

        init(_ calls: [JSON]) { self.calls = calls[...] }

        func answer(_ request: URLRequest) -> (Data, HTTPURLResponse) {
            guard let call = calls.popFirst() else {
                problems.append("one request too many: \(request.url!)")
                return reply(request, 500)
            }
            let text = request.url!.absoluteString
            let server = text.hasPrefix(functionURL.absoluteString)
            let path = String(text.dropFirst(server ? functionURL.absoluteString.count : GarminClient.base.count))
            func same(_ s: String) -> String { s.replacingOccurrences(of: "+", with: "%20") }
            let expected = "\(call["to"]!.string!) \(call["method"]!.string!) \(same(call["path"]!.string!))"
            let sent = "\(server ? "server" : "garmin") \(request.httpMethod ?? "GET") \(same(path))"
            if sent != expected { problems.append("sent \(sent), expected \(expected)") }
            if let body = call["body"] {
                let mine = request.httpBody.flatMap(JSON.parse)
                if mine.map(Self.comparable) != Self.comparable(body) { problems.append("\(sent): \(String(describing: mine)) is not \(body)") }
            }
            let answer = call["answer"].map { a in a.string.map { Data($0.utf8) } ?? (try! JSONEncoder().encode(a)) } ?? Data("PK".utf8)
            return reply(request, call["status"]!.whole!, answer, call["retry_after"]?.string.map { ["Retry-After": $0] } ?? [:])
        }

        /// Wording aside: a phone's error text is its own.
        static func comparable(_ v: JSON) -> JSON {
            guard case .object(var o) = v else { return v }
            for (k, x) in o {
                switch k {
                case "last_error" where x != .null, "note": o[k] = .string("(words)")
                case "bookkeeping_errors": o[k] = .int(x.array.count)
                case "patch", "last_result", "credential_rejected": o[k] = comparable(x)
                default: break
                }
            }
            return .object(o)
        }
    }

    @Test("there is a transcript to follow")
    func present() { #expect(Vectors.runs.count >= 19) }

    @Test("same requests, same order, same outcome", arguments: Vectors.runs)
    func follows(_ name: String) async throws {
        let run = Vectors.run(name)
        let replay = Replay(run["calls"]!.array)
        let send: GarminHTTP = { await replay.answer($0) }
        var limits = RunLimits()
        let l = run["limits"]!
        if let v = l["maxDownloads"]?.whole { limits.downloads = v }
        if let v = l["maxListPages"]?.whole { limits.listPages = v }
        if let v = l["wellnessDaysPerRun"]?.whole { limits.wellnessDays = v }
        if let v = l["floorDays"]?.whole { limits.floorDays = v }
        if let v = l["weightChunkDays"]?.whole { limits.weightChunkDays = v }
        let cached = run["cached_bearer"]?.string.map {
            Bearer(token: $0, expiresAt: jwtExpiry($0)!, keyFingerprint: GarminKey.fingerprint(Vectors.key))
        }
        let result = try await GarminRun(
            key: Vectors.key, ingestToken: ingestToken, bearer: cached,
            garmin: GarminClient(send: send, now: { Vectors.now }), server: IngestServer(url: functionURL, send: send),
            limits: limits, clock: { 0 }, saveBearer: { _ in }).run(scheduled: false)
        #expect(await replay.problems == [])
        #expect(await replay.calls.isEmpty, "the run stopped early")
        let expect = run["expect"]!
        #expect(result.status.rawValue == expect["status"]?.string)
        if let retryable = expect["retryable"]?.bool { #expect(result.retryable == retryable) }
        if let a = expect["activities"], a != .null { #expect(result.activities.json == a) }
        if let n = expect["wellness_days"]?.whole { #expect(result.wellnessDays == n) }
        if let n = expect["weights_inserted"]?.whole { #expect(result.weights == n) }
        #expect(result.fitness == expect["fitness"]?.object ?? [:])
    }
}

@Suite("Garmin's answers, read as the Mac reads them")
struct ReadingTests {
    func cases(_ name: String) -> [JSON] { Vectors.all["parse"]?[name]?.array ?? [] }

    @Test func hrv() {
        #expect(!cases("hrv").isEmpty)
        for c in cases("hrv") { #expect(JSON.object(GarminReadings.hrv(c["input"]).mapValues(JSON.number)) == c["output"], "\(c)") }
    }

    @Test func restingAndSleep() {
        for c in cases("resting_hr") { #expect(JSON.int(GarminReadings.restingHR(c["input"])) == c["output"], "\(c)") }
        for c in cases("sleep_s") { #expect(JSON.int(GarminReadings.sleepSeconds(c["input"])) == c["output"], "\(c)") }
    }

    @Test func weights() {
        #expect(!cases("weights").isEmpty)
        for c in cases("weights") {
            let read = GarminReadings.weights(c["input"])
            #expect(JSON.array(read.samples) == c["output"]?["samples"], "\(c)")
            #expect(read.skipped == c["output"]?["skippedNoUtcTime"]?.whole, "\(c)")
        }
    }

    @Test func fitness() {
        #expect(!cases("vo2max").isEmpty && !cases("threshold").isEmpty)
        for c in cases("vo2max") {
            let read = GarminReadings.vo2Max(c["input"]).map { JSON.array($0.map { .object(["day": .string($0.day), "vo2max_running": .number($0.value)]) }) } ?? .null
            #expect(read == c["output"], "\(c)")
        }
        for c in cases("threshold") {
            let read: JSON = switch GarminReadings.threshold(c["input"]) {
            case .none: .null
            case .some(let bpm): .object(["bpm": .int(bpm)])
            }
            #expect(read == c["output"], "\(c)")
        }
    }

    @Test func waiting() {
        #expect(!cases("retry_after").isEmpty)
        for c in cases("retry_after") { #expect(JSON.int(retryAfterSeconds(c["input"]?.string, now: Vectors.now)) == c["output"], "\(c)") }
        for c in cases("jwt_exp") { #expect(JSON.int(jwtExpiry(c["input"]!.string!)) == c["output"], "\(c)") }
    }

    @Test("the key's fingerprint and refused tag match the server's; SHA-256 matches NIST")
    func tags() {
        let c = cases("key")[0]
        #expect(GarminKey.fingerprint(Vectors.key) == c["fingerprint"]?.string)
        #expect(GarminKey.rejectedTag(Vectors.key) == c["tag"]?.string)
        #expect(Digest.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(Digest.sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func instants() {
        #expect(Days.garminStart("2026-01-15 07:00:00").map(Days.stamp) == "2026-01-15T07:00:00.000Z")
        #expect(Days.garminStart("2026-01-15T07:00:00.0").map(Days.stamp) == "2026-01-15T07:00:00.000Z")
        #expect(Days.garminStart("yesterday") == nil)
        #expect(Days.instant("2026-01-15T07:00:00.123456+00:00").map { Days.stamp($0).prefix(19) } == "2026-01-15T07:00:00")
        #expect(Days.instant("2026-01-15T09:00:00+02:00") == Days.instant("2026-01-15T07:00:00Z"))
    }
}
