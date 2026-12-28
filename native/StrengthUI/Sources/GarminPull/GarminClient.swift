// Garmin's Personal API from the owner's phone: the Swift port of
// supabase/functions/endurance-sync/garmin.ts, held to it by
// native/fixtures/garmin-pull.json.
//
// The key goes into one header of one request, the token exchange, and nowhere
// else. Requests go straight to Garmin as this app, never through a proxy: when
// Garmin refuses, that is the answer.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public typealias GarminHTTP = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Why something did not work, and who said no.
struct GarminFailure: Error, Equatable {
    enum Source: Equatable {
        /// The token exchange: Garmin's answer to the key itself, or to this network.
        case key
        case garmin
        case server
        /// Nothing came back.
        case offline
        case timeout
    }

    var source: Source
    var message: String
    var status: Int?
    var retryable: Bool
    var retryAfter: Int?

    /// Every later call this run would be refused the same way.
    var authRefused: Bool { status == 401 || status == 403 }
    var keyRefused: Bool { source == .key && authRefused }
}

public enum GarminNetwork {
    /// Nothing kept on disk, no cookies, and no redirect to another host: the
    /// requests carry the key, the bearer or this phone's token.
    public static let send: GarminHTTP = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        c.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: c, delegate: SameHost(), delegateQueue: nil)
    }()

    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let same = request.url?.scheme == "https" && request.url?.host == task.originalRequest?.url?.host
            completionHandler(same ? request : nil)
        }
    }
}

/// A query value with everything but unreserved characters escaped: a "+" in an
/// activity's name would reach the server as a space.
func queryValue(_ text: String) -> String {
    let kept = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return text.addingPercentEncoding(withAllowedCharacters: kept) ?? ""
}

/// Sends once. A cancelled run throws CancellationError and nothing else, so it
/// is never mistaken for Garmin or the server failing.
func answer(_ send: GarminHTTP, _ request: URLRequest, _ what: String) async throws -> (Data, HTTPURLResponse) {
    try Task.checkCancellation()
    do {
        return try await send(request)
    } catch {
        try Task.checkCancellation()
        let timedOut = (error as? URLError)?.code == .timedOut
        throw GarminFailure(source: timedOut ? .timeout : .offline, message: "No answer for \(what).", status: nil, retryable: true)
    }
}

/// A 24-hour bearer and the key it was made with.
struct Bearer: Codable, Equatable, Sendable {
    var token: String
    var expiresAt: Int
    var keyFingerprint: String

    /// Reused only for the same key and with an hour to spare.
    func usable(for key: String, at now: Date) -> Bool {
        keyFingerprint == GarminKey.fingerprint(key) && Double(expiresAt) - now.timeIntervalSince1970 > 3600
    }
}

struct GarminClient: Sendable {
    static let base = "https://personal.connectapi.garmin.com"
    static let page = 100

    let send: GarminHTTP
    let now: @Sendable () -> Date

    func mint(_ key: String) async throws -> Bearer {
        var req = URLRequest(url: URL(string: Self.base + "/personalapitoken-service/personal-api/personal-api-key/token")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("ApiKey \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await answer(send, req, "the key exchange")
        guard response.statusCode == 200 else { throw failure("the key exchange", response, .key) }
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let exp = jwtExpiry(token) else {
            throw GarminFailure(source: .key, message: "Garmin answered the key exchange with something that is not a token.",
                                status: 200, retryable: false)
        }
        return Bearer(token: token, expiresAt: exp, keyFingerprint: GarminKey.fingerprint(key))
    }

    func get(_ path: String, _ what: String, bearer: String, accept: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: Self.base + path) else {
            throw GarminFailure(source: .garmin, message: "Garmin sent an id that cannot be asked for (\(what)).", status: nil, retryable: false)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await answer(send, req, what)
        guard (200..<300).contains(response.statusCode) else { throw failure(what, response, .garmin) }
        return (data, response)
    }

    func failure(_ what: String, _ response: HTTPURLResponse, _ source: GarminFailure.Source) -> GarminFailure {
        let status = response.statusCode, retryable = status == 429 || status >= 500
        return GarminFailure(source: source, message: "Garmin refused \(what) (HTTP \(status)).", status: status, retryable: retryable,
                             retryAfter: retryable ? retryAfterSeconds(response.value(forHTTPHeaderField: "Retry-After"), now: now()) : nil)
    }

    /// One page of the activity list. Only an array of at most a page, each
    /// with an id, counts: Garmin's error page read as "nothing new" would let a
    /// run record success over activities it never saw (A-76). The message
    /// never quotes the answer, which can hold the owner's data.
    static func activityPage(_ data: Data, _ response: HTTPURLResponse) throws -> [JSON] {
        if response.statusCode == 204 { return [] }
        guard case .array(let rows)? = JSON.parse(data), rows.count <= page,
              rows.allSatisfy({ $0["activityId"]?.id.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false }) else {
            throw GarminFailure(source: .garmin, message: "Garmin answered the activity list with something that is not a list of activities.",
                                status: response.statusCode, retryable: true)
        }
        return rows
    }
}

/// Retry-After (seconds, or an HTTP date) in seconds from now, at most a day.
func retryAfterSeconds(_ header: String?, now: Date) -> Int? {
    let v = header?.trimmingCharacters(in: .whitespaces) ?? ""
    let seconds: Double
    if !v.isEmpty, v.allSatisfy({ ("0"..."9").contains($0) }) {
        seconds = Double(v) ?? 0
    } else {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let at = f.date(from: v) else { return nil }
        seconds = at.timeIntervalSince(now).rounded(.up)
    }
    return seconds > 0 ? Int(min(seconds, 86_400)) : nil
}

// MARK: What Garmin's answers say. Anything not understood is unknown, never zero.

enum GarminReadings {
    /// `{hrvSummaries: [{calendarDate, lastNightAvg}]}`: day to milliseconds.
    static func hrv(_ body: JSON?) -> [String: Double] {
        var out: [String: Double] = [:]
        for s in body?["hrvSummaries"]?.array ?? [] {
            guard let day = s["calendarDate"]?.string, let raw = s["lastNightAvg"]?.number else { continue }
            let v = halfUp(raw * 10) / 10
            if v > 0, v < 1000 { out[day] = v }
        }
        return out
    }

    static func restingHR(_ body: JSON?) -> Int? {
        var v = body?["restingHeartRate"]
        if v == nil || v == .null { v = body?["heartRateDTO"]?["restingHeartRate"] }
        guard let n = v?.number, (20...250).contains(n) else { return nil }
        return Int(halfUp(n))
    }

    static func sleepSeconds(_ body: JSON?) -> Int? {
        let dto = body?["dailySleepDTO"]?.object.map(JSON.object) ?? body
        guard let n = dto?["sleepTimeSeconds"]?.number, (0...86_400).contains(n) else { return nil }
        return Int(halfUp(n))
    }

    /// One entry for each day a run changed the VO2 max estimate. Nil when the
    /// answer is something else: never "no readings" when none could be read.
    static func vo2Max(_ body: JSON?) -> [(day: String, value: Double)]? {
        guard let body, body != .null else { return [] }
        guard case .array(let entries) = body else { return nil }
        var out: [String: Double] = [:], readings = 0
        for entry in entries {
            guard entry.object != nil else { return nil }
            guard let g = entry["generic"], g.object != nil else { continue }
            readings += 1
            guard let day = g["calendarDate"]?.string, day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
                  let v = g["vo2MaxPreciseValue"]?.number ?? g["vo2MaxValue"]?.number else { continue }
            let rounded = halfUp(v * 10) / 10
            if rounded >= 10, rounded < 100 { out[day] = rounded }
        }
        if readings > 0, out.isEmpty { return nil }
        return out.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// The running profile's threshold heart rate, else the default one's. The
    /// outer nil is an answer that is not a list of profiles.
    static func threshold(_ body: JSON?) -> Int?? {
        guard case .array(let profiles)? = body, profiles.allSatisfy({ $0["sport"]?.string != nil }) else { return nil }
        func read(_ sport: String) -> Int? {
            guard let v = profiles.first(where: { $0["sport"]?.string == sport })?["lactateThresholdHeartRateUsed"]?.number, (80...230).contains(v) else { return nil }
            return Int(halfUp(v))
        }
        return .some(read("RUNNING") ?? read("DEFAULT"))
    }

    /// Scale readings as the server takes them. Only `timestampGMT` places one:
    /// `date` is the scale's local time dressed as UTC, so a reading with
    /// nothing else is counted and left out.
    static func weights(_ body: JSON?) -> (samples: [JSON], skipped: Int) {
        let days = body?["dailyWeightSummaries"]?.array ?? []
        let metrics = days.flatMap { $0["allWeightMetrics"]?.array ?? [] } + (body?["dateWeightList"]?.array ?? [])
        var seen = Set<String>(), skipped = Set<String>(), out: [JSON] = []
        for m in metrics {
            let pk = m["samplePk"].flatMap { $0 == .null ? nil : $0 } ?? m["samplePK"]
            guard let id = pk?.id, let grams = m["weight"]?.number else { continue }
            guard let ms = m["timestampGMT"]?.number else {
                if !seen.contains(id) { skipped.insert(id) }
                continue
            }
            let kg = halfUp(grams / 10) / 100
            guard kg > 0, kg < 1000, seen.insert(id).inserted else { continue }
            skipped.remove(id)
            out.append(.object([
                "external_id": .string(String(id.prefix(80))), "measured_at": .string(Days.stamp(Date(timeIntervalSince1970: ms / 1000))),
                "weight_kg": .number(kg), "source_device": .text(m["sourceType"]?.string.map { String($0.prefix(120)) }),
            ]))
        }
        return (out, skipped.count)
    }

    /// JavaScript's Math.round.
    private static func halfUp(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
}
