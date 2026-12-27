// Activity files on their way to endurance-sync's /upload: kept on this device
// until the server has answered for them, then removed. `activities` is still
// written only by the server; this hands it the athlete's own file.
//
// This is not the strength outbox and shares nothing with it: its own folder,
// its own connection, and no set ever waits for it.
//
// A file belongs to the account that added it. Each account has a folder of its
// own, and a file goes out only with a token whose subject is that account.
// Sending one twice is safe: the server knows a file by its contents.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends `file` as the request's body, read from disk as it goes, and says how
/// much of it has left (0 to 1). Throws when nothing came back.
public typealias FileSend = @Sendable (_ request: URLRequest, _ file: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, Int)

public struct ActivityUpload: Codable, Equatable, Sendable, Identifiable {
    public enum Waiting: String, Codable, Sendable {
        /// Not tried yet, or stopped halfway.
        case toSend
        case offline
        /// Today's budget is used up; `notBefore` is when it starts again.
        case dailyLimit
        /// The server answered, but not about the file.
        case serverTrouble
        case signIn
    }

    /// What became of one activity in the file.
    public struct Outcome: Codable, Equatable, Sendable {
        public enum Kind: Codable, Equatable, Sendable {
            case added
            /// Added, and Garmin's own copy now stands behind it.
            case joinedGarmin
            /// Kept behind a better copy that was here first.
            case joinedOther
            case alreadyHere
            /// The server's reason, in its words.
            case rejected(String)
        }

        public var name: String
        public var kind: Kind
        /// The activity that counts, to open.
        public var activityId: String?

        public init(name: String, kind: Kind, activityId: String? = nil) {
            self.name = name
            self.kind = kind
            self.activityId = activityId
        }
    }

    public enum State: Codable, Equatable, Sendable {
        case waiting(Waiting)
        case done([Outcome])
        case tooBig
        /// Refused as a whole; the server's reason, in its words.
        case refused(String)
    }

    public var id: String
    public var owner: String
    /// The file's name. It stays on this device: the server gets a plain one.
    public var name: String
    public var format: String
    public var addedAt: Date
    public var state: State
    public var tries = 0
    /// Not tried by itself before this.
    public var notBefore: Date?

    public init(id: String, owner: String, name: String, format: String, addedAt: Date, state: State = .waiting(.toSend)) {
        self.id = id
        self.owner = owner
        self.name = name
        self.format = format
        self.addedAt = addedAt
        self.state = state
    }

    public var isWaiting: Bool { if case .waiting = state { true } else { false } }
}

public actor ActivityUploads {
    public nonisolated let owner: String
    private let folder: URL
    private let config: PostgRESTConfig
    private let accessToken: @Sendable () async throws -> String
    private let send: FileSend
    private let joinedGarmin: @Sendable ([String]) async -> Set<String>
    private let now: @Sendable () -> Date
    private let reporter: ErrorReporter
    private let skewDelay: Duration
    private var items: [ActivityUpload] = []
    /// The one on its way.
    public private(set) var sending: String?

    /// `directory` holds one folder per account. `joinedGarmin` says which of
    /// the activities have a copy from Garmin behind them.
    public init(
        directory: URL, owner: String, config: PostgRESTConfig,
        accessToken: @escaping @Sendable () async throws -> String,
        send: @escaping FileSend = ActivityUploads.urlSessionSend,
        joinedGarmin: @escaping @Sendable ([String]) async -> Set<String> = { _ in [] },
        now: @escaping @Sendable () -> Date = { Date() },
        reporter: ErrorReporter = NoErrorReporter(),
        skewDelay: Duration = .milliseconds(1500)
    ) throws {
        self.owner = owner
        self.config = config
        self.accessToken = accessToken
        self.send = send
        self.joinedGarmin = joinedGarmin
        self.now = now
        self.reporter = reporter
        self.skewDelay = skewDelay
        folder = directory.appendingPathComponent(owner, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: Self.privately(0o700))
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var open = folder
        try open.setResourceValues(values)
        #endif
        items = Self.load(folder, owner: owner)
    }

    // MARK: The files

    public func all() -> [ActivityUpload] { items }

    /// Takes the file in: it is moved, and is on this device for good before this returns.
    @discardableResult
    public func add(_ file: URL, name: String, format: String) throws -> ActivityUpload {
        let item = ActivityUpload(id: UUID().uuidString.lowercased(), owner: owner, name: name, format: format, addedAt: now())
        let kept = bytes(item)
        try FileManager.default.moveItem(at: file, to: kept)
        do {
            try FileManager.default.setAttributes(Self.privately(0o600), ofItemAtPath: kept.path)
            try save(item)
        } catch {
            try? FileManager.default.removeItem(at: kept)
            throw error
        }
        items.append(item)
        return item
    }

    /// Drops one that has not been sent. One that is on its way stays.
    public func remove(_ id: String) {
        guard sending != id, let i = items.firstIndex(where: { $0.id == id }) else { return }
        forget(items.remove(at: i))
    }

    /// The answers were read.
    public func clearFinished() {
        for item in items where !item.isWaiting { forget(item) }
        items.removeAll { !$0.isWaiting }
    }

    /// When the next one may be tried by itself, if any waits for a time.
    public func nextTry() -> Date? { items.filter(\.isWaiting).compactMap(\.notBefore).min() }

    // MARK: Sending

    /// Sends what is due, one at a time, and answers those the server has now
    /// answered for. `evenIfEarly`: the athlete asked. Stops at the first that
    /// finds no connection or no sign-in: the others would find the same.
    @discardableResult
    public func sendDue(evenIfEarly: Bool = false, changed: @Sendable () -> Void = {},
                        progress: @escaping @Sendable (_ id: String, _ share: Double) -> Void = { _, _ in }) async -> [ActivityUpload] {
        guard sending == nil else { return [] }
        var tried = Set<String>(), finished: [ActivityUpload] = []
        while !Task.isCancelled, let item = items.first(where: {
            $0.isWaiting && !tried.contains($0.id) && (evenIfEarly || ($0.notBefore ?? .distantPast) <= now())
        }) {
            tried.insert(item.id)
            sending = item.id
            changed()
            let after = await attempt(item) { progress(item.id, $0) }
            sending = nil
            if let i = items.firstIndex(where: { $0.id == item.id }) {
                items[i] = after
                // The answer is written before the file goes. If it cannot be,
                // the file stays and is sent again, which adds nothing twice.
                if (try? save(after)) != nil, !after.isWaiting { try? FileManager.default.removeItem(at: bytes(after)) }
            }
            changed()
            if !after.isWaiting { finished.append(after) }
            if after.state == .waiting(.offline) || after.state == .waiting(.signIn) || after.state == .waiting(.dailyLimit) { break }
        }
        return finished
    }

    private func attempt(_ item: ActivityUpload, _ progress: @escaping @Sendable (Double) -> Void) async -> ActivityUpload {
        var item = item
        do {
            var (data, status) = try await post(item, progress)
            if status == 401, PostgRESTAnalysisReads.isClockSkew(data) {
                try await Task.sleep(for: skewDelay)
                (data, status) = try await post(item, progress)
            }
            return await answered(item, data, status)
        } catch TokenUnavailable.signedOut {
            wait(&item, .signIn)
        } catch TokenUnavailable.refused {
            wait(&item, .serverTrouble)
        } catch {
            // Stopped here (a workout began, the app was put away): not a failure.
            if Task.isCancelled || error is CancellationError { item.state = .waiting(.toSend) } else { wait(&item, .offline) }
        }
        return item
    }

    private func post(_ item: ActivityUpload, _ progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, Int) {
        let token = try await accessToken()
        // Whoever is signed in now, this file goes only to the account that added it.
        guard PostgRESTAnalysisReads.subject(ofToken: token)?.lowercased() == item.owner else { throw TokenUnavailable.signedOut }
        var comps = URLComponents(url: config.url.appendingPathComponent("functions/v1/endurance-sync/upload"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "name", value: "activity.\(item.format)")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req, bytes(item), progress)
    }

    private func answered(_ before: ActivityUpload, _ data: Data, _ status: Int) async -> ActivityUpload {
        var item = before
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        switch status {
        case 200, 422:
            // 422 with results: every file in it was looked at and none is an activity.
            if let results = answer?.results, !results.isEmpty {
                item.state = .done(await outcomes(results, item))
            } else if status == 422 {
                item.state = .refused(answer?.error ?? "")
            } else {
                report(status, undecodable: true)
                wait(&item, .serverTrouble)
            }
        case 400: item.state = .refused(answer?.error ?? "")
        case 413: item.state = .tooBig
        case 401: wait(&item, .signIn)
        case 429:
            item.state = .waiting(.dailyLimit)
            item.notBefore = now().addingTimeInterval(Double(answer?.retryAfter ?? 3_600))
        default:
            report(status, undecodable: false)
            wait(&item, .serverTrouble)
        }
        return item
    }

    private func outcomes(_ results: [Answer.File], _ item: ActivityUpload) async -> [ActivityUpload.Outcome] {
        // The Mac's own notes in a ZIP (`._run.gpx`) are nobody's activity.
        let real = results.filter { !($0.name.split(separator: "/").last ?? "").hasPrefix("._") }
        let garmin = await joinedGarmin(real.filter { $0.status == "inserted" || $0.status == "upgraded" }.compactMap(\.activityId))
        return (real.isEmpty ? results : real).map { r in
            let kind: ActivityUpload.Outcome.Kind = switch r.status {
            case "inserted", "upgraded", "repaired": r.activityId.map(garmin.contains) == true ? .joinedGarmin : .added
            case "duplicate": .joinedOther
            case "already_held": .alreadyHere
            default: .rejected(r.error ?? "")
            }
            return .init(name: item.format == "zip" ? r.name : item.name, kind: kind, activityId: r.duplicateOf ?? r.activityId)
        }
    }

    /// Longer each time, so a file the server keeps failing on does not use up the day.
    private func wait(_ item: inout ActivityUpload, _ why: ActivityUpload.Waiting) {
        item.state = .waiting(why)
        item.tries += 1
        let minutes = why == .serverTrouble ? min(360, 1 << min(item.tries, 9)) : item.tries < 4 ? 0 : 5
        item.notBefore = minutes == 0 ? nil : now().addingTimeInterval(Double(minutes) * 60)
    }

    /// The status alone: never the file, its name or what the server said of it.
    private func report(_ status: Int, undecodable: Bool) {
        reporter.report(ErrorEvents.failedRead(read: "activity_upload", status: status, code: nil, undecodable: undecodable))
    }

    // MARK: Disk

    private func bytes(_ item: ActivityUpload) -> URL { folder.appendingPathComponent("\(item.id).bytes") }

    private func save(_ item: ActivityUpload) throws {
        let file = folder.appendingPathComponent("\(item.id).json")
        try JSONEncoder().encode(item).write(to: file, options: .atomic)
        try FileManager.default.setAttributes(Self.privately(0o600), ofItemAtPath: file.path)
    }

    private func forget(_ item: ActivityUpload) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(item.id).json"))
        try? FileManager.default.removeItem(at: bytes(item))
    }

    /// Readable once the phone was unlocked after a restart, as the workout log is.
    private static func privately(_ mode: Int) -> [FileAttributeKey: Any] {
        #if os(iOS)
        [.posixPermissions: mode, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        [.posixPermissions: mode]
        #endif
    }

    /// What was kept, less what a crash left half done: a file nobody recorded,
    /// a record whose file is gone, a file the server has already answered for.
    private static func load(_ folder: URL, owner: String) -> [ActivityUpload] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var kept: [ActivityUpload] = []
        for file in files where file.pathExtension == "json" {
            // One that cannot be read now (a locked phone) is left alone.
            guard let data = try? Data(contentsOf: file) else { return [] }
            guard let item = try? JSONDecoder().decode(ActivityUpload.self, from: data), item.owner == owner else { continue }
            let bytes = folder.appendingPathComponent("\(item.id).bytes")
            if item.isWaiting, !FileManager.default.fileExists(atPath: bytes.path) {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            kept.append(item)
        }
        let waiting = Set(kept.filter(\.isWaiting).map(\.id))
        for file in files where file.pathExtension == "bytes" && !waiting.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        return kept.sorted { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }
    }

    /// POST /upload's answer (supabase/functions/endurance-sync/handler.ts).
    private struct Answer: Decodable {
        struct File: Decodable {
            var name: String
            var status: String
            var activityId: String?
            var duplicateOf: String?
            var error: String?

            enum CodingKeys: String, CodingKey { case name, status, error, activityId = "activity_id", duplicateOf = "duplicate_of" }
        }

        var results: [File]?
        var error: String?
        var retryAfter: Int?

        enum CodingKeys: String, CodingKey { case results, error, retryAfter = "retry_after_seconds" }
    }
}

// MARK: The connection

extension ActivityUploads {
    /// Its own, so that a big file never holds a place in line that a set or a
    /// read is waiting for. Nothing of it is kept on disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForResource = 900
        return URLSession(configuration: c)
    }()

    public static let urlSessionSend: FileSend = { request, file, progress in
        let (data, response) = try await session.upload(for: request, fromFile: file, delegate: Watch(progress))
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private final class Watch: NSObject, URLSessionTaskDelegate, Sendable {
        private let progress: @Sendable (Double) -> Void
        init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            guard totalBytesExpectedToSend > 0 else { return }
            progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        }
    }
}

extension PostgRESTAnalysisReads {
    /// Which of these activities have a copy from Garmin behind them. An answer
    /// that does not come is none: the activity itself is in either way.
    public func joinedGarmin(_ ids: [String]) async -> Set<String> {
        guard !ids.isEmpty, let copies = try? await copies(of: ids) else { return [] }
        return Set(copies.filter { $0.source == "garmin" }.map(\.duplicateOf))
    }
}
