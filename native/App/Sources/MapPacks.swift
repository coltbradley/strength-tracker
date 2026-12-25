// The offline map regions this phone holds (docs/decisions.md, 2026-12-25). A
// region is a published release of whole files, named with their SHA-256 in
// Map/regions.json. It is asked for only by a tap, over Wi-Fi, and always
// whole, so its host learns that a region was fetched and nothing about a run.
//
// The transfer belongs to iOS: it carries on with the app closed, and what
// arrived is picked up the next time a run is opened.

import CryptoKit
import Foundation
import Observation

struct MapRegion: Decodable, Identifiable, Sendable {
    struct File: Decodable, Sendable {
        var file: String
        var bytes: Int64
        var sha256: String
    }

    var id: String
    var name: String
    /// West, south, east, north.
    var bbox: [Double]
    /// The folder of the release the files come from. It names the version, so
    /// a new map is a new address.
    var release: URL
    var files: [File]

    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    var version: String { release.lastPathComponent }

    func holds(south: Double, west: Double, north: Double, east: Double) -> Bool {
        west >= bbox[0] && south >= bbox[1] && east <= bbox[2] && north <= bbox[3]
    }
}

@MainActor @Observable
final class MapPacks {
    enum State: Equatable {
        case absent
        case downloading(Double)
        case ready(URL)
        case failed(String)
    }

    static let shared = MapPacks()

    let regions: [MapRegion]
    private(set) var states: [String: State] = [:]

    @ObservationIgnored private let store: MapStore
    @ObservationIgnored private var session: URLSession?

    private init() {
        var found: [MapRegion] = []
        if let url = MapStore.resources?.appendingPathComponent("regions.json"), let data = try? Data(contentsOf: url) {
            found = (try? JSONDecoder().decode([MapRegion].self, from: data)) ?? []
        }
        #if DEBUG
        // The UI test's small region, read from the Mac's own disk.
        if AppModel.isFixture, let path = ProcessInfo.processInfo.environment["DEMO_MAP"] {
            let demo = MapRegion(id: "demo", name: "Mount Tamalpais", bbox: [-122.63, 37.89, -122.57, 37.942],
                                 release: URL(fileURLWithPath: path), files: [])
            regions = [demo]
            store = MapStore(regions: [demo])
            states["demo"] = .ready(demo.release)
            return
        }
        #endif
        regions = found
        store = MapStore(regions: found)
        for r in found { states[r.id] = store.installed(r).map(State.ready) ?? .absent }
        store.report = { [weak self] id, event in
            Task { @MainActor in self?.heard(id, event) }
        }
        #if DEBUG
        if AppModel.isFixture { return }
        #endif
        let config = URLSessionConfiguration.background(withIdentifier: "productions.graphite.strength.maps")
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: store, delegateQueue: nil)
        self.session = session
        // Transfers a closed app left running.
        session.getAllTasks { [weak self] tasks in
            let ids = Set(tasks.compactMap { MapStore.Item($0.taskDescription)?.region })
            Task { @MainActor in
                for id in ids where self?.states[id] == .absent { self?.states[id] = .downloading(0) }
            }
        }
    }

    /// The region holding the whole box.
    func region(south: Double, west: Double, north: Double, east: Double) -> MapRegion? {
        regions.first { $0.holds(south: south, west: west, north: north, east: east) }
    }

    func download(_ region: MapRegion) {
        guard let session else { return }
        states[region.id] = .downloading(0)
        store.begin(region)
        for f in store.missing(region) {
            let task = session.downloadTask(with: region.release.appendingPathComponent(f.file))
            task.taskDescription = MapStore.Item(region: region.id, version: region.version, file: f.file).text
            task.countOfBytesClientExpectsToReceive = f.bytes
            task.resume()
        }
        // Everything had arrived before a file failed its check, say.
        if let folder = store.installed(region) { states[region.id] = .ready(folder) }
    }

    func cancel(_ region: MapRegion) {
        states[region.id] = .absent
        session?.getAllTasks { tasks in
            for t in tasks where MapStore.Item(t.taskDescription)?.region == region.id { t.cancel() }
        }
    }

    func remove(_ region: MapRegion) {
        do {
            try store.remove(region)
            states[region.id] = .absent
        } catch {
            states[region.id] = .failed("The map could not be removed.")
        }
    }

    private func heard(_ id: String, _ event: MapStore.Event) {
        switch event {
        case .progress(let done):
            if case .downloading = states[id] { states[id] = .downloading(done) }
        case .ready(let folder):
            states[id] = .ready(folder)
        case .failed(let why):
            // One file failing ends the others: half a map is not shown.
            if let region = regions.first(where: { $0.id == id }) { cancel(region) }
            states[id] = .failed(why)
        }
    }
}

/// The files, and what the transfer reports about them. Called off the main actor.
final class MapStore: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case progress(Double)
        case ready(URL)
        case failed(String)
    }

    /// A transfer's own name, which outlives the app.
    struct Item {
        var region: String
        var version: String
        var file: String
        var text: String { [region, version, file].joined(separator: "|") }

        init(region: String, version: String, file: String) {
            self.region = region
            self.version = version
            self.file = file
        }

        init?(_ text: String?) {
            let parts = (text ?? "").split(separator: "|").map(String.init)
            guard parts.count == 3 else { return nil }
            self.init(region: parts[0], version: parts[1], file: parts[2])
        }
    }

    /// Style, fonts and the list of regions, shipped with the app.
    static let resources = Bundle.main.url(forResource: "Map", withExtension: nil)

    private let regions: [MapRegion]
    var report: (@Sendable (String, Event) -> Void)?
    private let lock = NSLock()
    private var counts: [String: Int64] = [:]

    init(regions: [MapRegion]) {
        self.regions = regions
    }

    private static var root: URL {
        AppModel.dataDirectory.deletingLastPathComponent().appendingPathComponent("Maps", isDirectory: true)
    }

    private func folder(_ r: MapRegion) -> URL {
        Self.root.appendingPathComponent(r.id, isDirectory: true).appendingPathComponent(r.version, isDirectory: true)
    }

    /// The files not here yet. One that is here passed its check on arrival.
    func missing(_ r: MapRegion) -> [MapRegion.File] {
        r.files.filter { f in
            let size = try? FileManager.default.attributesOfItem(atPath: folder(r).appendingPathComponent(f.file).path)[.size] as? Int64
            return size != f.bytes
        }
    }

    func installed(_ r: MapRegion) -> URL? {
        !r.files.isEmpty && missing(r).isEmpty ? folder(r) : nil
    }

    func begin(_ r: MapRegion) {
        lock.withLock { counts = counts.filter { Item($0.key)?.region != r.id } }
    }

    func remove(_ r: MapRegion) throws {
        let all = Self.root.appendingPathComponent(r.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: all.path) { try FileManager.default.removeItem(at: all) }
    }

    // MARK: the transfer

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let text = downloadTask.taskDescription, let (region, _, _) = wanted(downloadTask) else { return }
        let running = lock.withLock { () -> [String: Int64] in
            counts[text] = totalBytesWritten
            return counts
        }
        let absent = Set(missing(region).map(\.file))
        // A file already here counts whole; one on its way by what has arrived.
        let done = region.files.reduce(Int64(0)) { sum, f in
            guard absent.contains(f.file) else { return sum + f.bytes }
            return sum + (running[Item(region: region.id, version: region.version, file: f.file).text] ?? 0)
        }
        report?(region.id, .progress(min(1, Double(done) / Double(max(1, region.bytes)))))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (region, _, file) = wanted(downloadTask) else { return }
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            report?(region.id, .failed("The map is not available right now."))
            return
        }
        do {
            guard try Self.sha256(location) == file.sha256 else {
                report?(region.id, .failed("The map arrived damaged. Try again."))
                return
            }
            let folder = folder(region), target = folder.appendingPathComponent(file.file)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // It can be fetched again, so it stays out of the phone's backup.
            var root = Self.root, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.moveItem(at: location, to: target)
            if let done = installed(region) {
                try dropOlder(region)
                report?(region.id, .ready(done))
            }
        } catch {
            report?(region.id, .failed("The map could not be saved. Check the free space on this phone."))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, (error as? URLError)?.code != .cancelled, let (region, _, _) = wanted(task) else { return }
        report?(region.id, .failed("The download stopped: \(error.localizedDescription)"))
    }

    /// What a transfer is for, unless it is for a map this app no longer lists.
    private func wanted(_ task: URLSessionTask) -> (MapRegion, Item, MapRegion.File)? {
        guard let item = Item(task.taskDescription),
              let region = regions.first(where: { $0.id == item.region && $0.version == item.version }),
              let file = region.files.first(where: { $0.file == item.file }) else { return nil }
        return (region, item, file)
    }

    private func dropOlder(_ r: MapRegion) throws {
        let all = Self.root.appendingPathComponent(r.id, isDirectory: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: all.path) where name != r.version {
            try FileManager.default.removeItem(at: all.appendingPathComponent(name))
        }
    }

    /// Read in pieces: a file here can be larger than the memory the app may use.
    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !part.isEmpty {
            hash.update(data: part)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
