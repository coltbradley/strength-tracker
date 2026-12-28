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
import StrengthPresentation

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
    /// Whose trail signs the ski runs here have (`SkiSigns`); without it their
    /// level is in words.
    var skiSigns: String?

    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    /// Made on this phone around a run (`MapAreas`), so never downloaded whole.
    var isHere: Bool { made == true }
    var made: Bool?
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
    /// An earlier version of a region, shown until the one listed now is here.
    private(set) var older: [String: URL] = [:]

    /// The folders on show, and on how many pages: these are not removed.
    @ObservationIgnored private(set) var open: [URL: Int] = [:]

    @ObservationIgnored private let store: MapStore
    @ObservationIgnored private var session: URLSession?

    private init() {
        var found: [MapRegion] = []
        if let url = MapStore.resources?.appendingPathComponent("regions.json"), let data = try? Data(contentsOf: url) {
            found = (try? JSONDecoder().decode([MapRegion].self, from: data)) ?? []
        }
        #if DEBUG
        // The UI test's small region, read from the Mac's own disk.
        if MapHome.isFixture, let path = ProcessInfo.processInfo.environment["DEMO_MAP"] {
            let demo = MapRegion(id: "demo", name: "Mount Tamalpais", bbox: [-122.63, 37.89, -122.57, 37.942],
                                 release: URL(fileURLWithPath: path), files: [], skiSigns: "north-america")
            regions = [demo]
            store = MapStore(regions: [demo])
            states["demo"] = .ready(demo.release)
            return
        }
        #endif
        regions = found
        store = MapStore(regions: found)
        for r in found {
            states[r.id] = store.installed(r).map(State.ready) ?? .absent
            older[r.id] = store.olderVersion(r)
        }
        store.report = { [weak self] item, event in
            Task { @MainActor in self?.heard(item, event) }
        }
        #if DEBUG
        if MapHome.isFixture { return }
        #endif
        store.dropUnlisted()
        #if os(macOS)
        // Its maps are the ones it makes around a run (`MapAreas`).
        if found.isEmpty { return }
        #endif
        let config = URLSessionConfiguration.background(withIdentifier: "productions.graphite.strength.maps")
        // Wi-Fi only. "Expensive" alone would let 5G through.
        config.allowsCellularAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: store, delegateQueue: nil)
        self.session = session
        // Transfers a closed app left running.
        session.getAllTasks { [weak self, store] tasks in
            var ids: Set<String> = []
            for t in tasks {
                if let item = store.current(t) { ids.insert(item.region) } else { t.cancel() }
            }
            Task { @MainActor in
                for id in ids where self?.states[id] == .absent { self?.states[id] = .downloading(0) }
            }
        }
    }

    /// The map to show for a run: a region that is here, else the map made
    /// around it, else a region that can be downloaded.
    func region(for route: RouteDrawing) -> MapRegion? {
        let (southWest, northEast) = route.corners
        let listed = region(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon)
        if let listed, folder(listed) != nil { return listed }
        return MapAreas.shared.region(for: route) ?? listed
    }

    /// The region holding the whole box.
    func region(south: Double, west: Double, north: Double, east: Double) -> MapRegion? {
        regions.first { $0.holds(south: south, west: west, north: north, east: east) }
    }

    func download(_ region: MapRegion) {
        guard let session else { return }
        states[region.id] = .downloading(0)
        let attempt = store.begin(region)
        for f in store.missing(region) {
            let task = session.downloadTask(with: region.release.appendingPathComponent(f.file))
            task.taskDescription = MapStore.Item(region: region.id, version: region.version, file: f.file, attempt: attempt).text
            task.countOfBytesClientExpectsToReceive = f.bytes
            task.resume()
        }
        // Everything had arrived before a file failed its check, say.
        if let folder = store.installed(region) { states[region.id] = .ready(folder) }
    }

    func cancel(_ region: MapRegion) {
        stop(region)
        store.dropPartial(region)
        states[region.id] = .absent
    }

    /// Ends the attempt that is running, and only that one: a download started
    /// before iOS answers is left alone.
    private func stop(_ region: MapRegion) {
        store.end(region)
        session?.getAllTasks { [store] tasks in
            for t in tasks where store.current(t) == nil { t.cancel() }
        }
    }

    /// The map to show for a region: the listed version, else an earlier one.
    func folder(_ region: MapRegion) -> URL? {
        // A map this phone made is where it says.
        if region.isHere { return region.release }
        if case .ready(let folder) = states[region.id] { return folder }
        return older[region.id]
    }

    /// All a listed region takes: every version, and what has arrived of one.
    func place(_ region: MapRegion) -> URL {
        #if DEBUG
        if MapHome.isFixture { return region.release }
        #endif
        return store.place(region)
    }

    /// For as long as a page shows it.
    func keep(_ folder: URL) async {
        open[folder, default: 0] += 1
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        open[folder, default: 1] -= 1
        if open[folder] == 0 { open[folder] = nil }
    }

    func remove(_ region: MapRegion) {
        if region.isHere { return MapAreas.shared.remove(region) }
        do {
            stop(region)
            try store.remove(region)
            older[region.id] = nil
            states[region.id] = .absent
        } catch {
            states[region.id] = .failed("The map could not be removed.")
        }
    }

    private func heard(_ item: MapStore.Item, _ event: MapStore.Event) {
        // Said by an attempt that has since been cancelled or started again.
        guard store.isCurrent(item) else { return }
        let id = item.region
        switch event {
        case .progress(let done):
            if case .downloading = states[id] { states[id] = .downloading(done) }
        case .ready(let folder):
            older[id] = nil
            states[id] = .ready(folder)
        case .failed(let why):
            // One file failing ends the others: half a map is not shown.
            if let region = regions.first(where: { $0.id == id }) { stop(region) }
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
    struct Item: Sendable {
        var region: String
        var version: String
        var file: String
        /// Which tap on Download it belongs to.
        var attempt: String
        var text: String { [region, version, file, attempt].joined(separator: "|") }

        init(region: String, version: String, file: String, attempt: String) {
            self.region = region
            self.version = version
            self.file = file
            self.attempt = attempt
        }

        init?(_ text: String?) {
            let parts = (text ?? "").split(separator: "|").map(String.init)
            guard parts.count == 4 else { return nil }
            self.init(region: parts[0], version: parts[1], file: parts[2], attempt: parts[3])
        }
    }

    /// Style, fonts and the list of regions, shipped with the app.
    static let resources = Bundle.main.url(forResource: "Map", withExtension: nil)

    private let regions: [MapRegion]
    var report: (@Sendable (Item, Event) -> Void)?
    private let lock = NSLock()
    private var counts: [String: Int64] = [:]
    /// The attempt each region is on; "" once it was ended. A region not here
    /// takes the first it hears of, which a closed app had left running.
    private var attempts: [String: String] = [:]

    init(regions: [MapRegion]) {
        self.regions = regions
    }

    private static var root: URL {
        MapHome.dataDirectory.deletingLastPathComponent().appendingPathComponent("Maps", isDirectory: true)
    }

    func place(_ r: MapRegion) -> URL { Self.root.appendingPathComponent(r.id, isDirectory: true) }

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

    func begin(_ r: MapRegion) -> String {
        let attempt = UUID().uuidString
        lock.withLock {
            counts = counts.filter { Item($0.key)?.region != r.id }
            attempts[r.id] = attempt
        }
        return attempt
    }

    func end(_ r: MapRegion) {
        lock.withLock { attempts[r.id] = "" }
    }

    func isCurrent(_ item: Item) -> Bool {
        lock.withLock {
            if let now = attempts[item.region] { return now == item.attempt }
            attempts[item.region] = item.attempt
            return true
        }
    }

    /// What a transfer is for, unless nobody is waiting for it any more.
    func current(_ task: URLSessionTask) -> Item? { wanted(task)?.item }

    /// A whole map of another version, left by the app before an update.
    func olderVersion(_ r: MapRegion) -> URL? {
        let all = Self.root.appendingPathComponent(r.id, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: all.path)) ?? []
        return names.filter { $0 != r.version }.sorted().last { name in
            FileManager.default.fileExists(atPath: all.appendingPathComponent(name).appendingPathComponent(Self.whole).path)
        }.map { all.appendingPathComponent($0, isDirectory: true) }
    }

    /// Written once every file of a version has arrived.
    private static let whole = "whole"

    /// Maps this app no longer lists have no screen to remove them from.
    func dropUnlisted() {
        guard !regions.isEmpty else { return } // a list that could not be read
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.root.path)) ?? []
        where !regions.contains(where: { $0.id == name }) {
            try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(name))
        }
    }

    func dropPartial(_ r: MapRegion) {
        if installed(r) == nil { try? FileManager.default.removeItem(at: folder(r)) }
    }

    func remove(_ r: MapRegion) throws {
        let all = Self.root.appendingPathComponent(r.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: all.path) { try FileManager.default.removeItem(at: all) }
    }

    // MARK: the transfer

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let text = downloadTask.taskDescription, let (region, item, _) = wanted(downloadTask) else { return }
        let running = lock.withLock { () -> [String: Int64] in
            counts[text] = totalBytesWritten
            return counts
        }
        let absent = Set(missing(region).map(\.file))
        // A file already here counts whole; one on its way by what has arrived.
        let done = region.files.reduce(Int64(0)) { sum, f in
            guard absent.contains(f.file) else { return sum + f.bytes }
            return sum + (running[Item(region: region.id, version: region.version, file: f.file, attempt: item.attempt).text] ?? 0)
        }
        report?(item, .progress(min(1, Double(done) / Double(max(1, region.bytes)))))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (region, item, file) = wanted(downloadTask) else { return }
        // 206: the end of a file that iOS resumed after a break. The hash decides.
        guard [200, 206].contains((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0) else {
            report?(item, .failed("The map is not available right now."))
            return
        }
        do {
            guard try Self.sha256(location) == file.sha256 else {
                report?(item, .failed("The map arrived damaged. Try again."))
                return
            }
            guard isCurrent(item) else { return } // cancelled while it was read
            let folder = folder(region), target = folder.appendingPathComponent(file.file)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // It can be fetched again, so it stays out of the phone's backup.
            var root = Self.root, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.moveItem(at: location, to: target)
            if let done = installed(region) {
                try Data().write(to: done.appendingPathComponent(Self.whole))
                try dropOlder(region)
                report?(item, .ready(done))
            }
        } catch {
            report?(item, .failed("The map could not be saved. Check the free space on this \(MapHome.device)."))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        // A cancelled transfer that is still wanted was ended by iOS, as when
        // the app is swiped away. One the athlete ended is wanted no more.
        guard let error, let (_, item, _) = wanted(task) else { return }
        let cancelled = (error as? URLError)?.code == .cancelled
        report?(item, .failed(cancelled ? "The download was stopped." : "The download stopped: \(error.localizedDescription)"))
    }

    /// What a transfer is for, unless it is for a map this app no longer lists
    /// or an attempt that was ended.
    private func wanted(_ task: URLSessionTask) -> (region: MapRegion, item: Item, file: MapRegion.File)? {
        guard let item = Item(task.taskDescription),
              let region = regions.first(where: { $0.id == item.region && $0.version == item.version }),
              let file = region.files.first(where: { $0.file == item.file }), isCurrent(item) else { return nil }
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
