// The map around a run or ski day, fetched by the phone itself when the page is
// opened, wherever in the world that was (docs/decisions.md, 2026-12-27 "The map
// comes with the run"). Made once, kept, and used by every run inside it.
// Shared with the Mac app, which makes its own.

import Foundation
import Observation
import StrengthPresentation

@MainActor @Observable
final class MapAreas {
    enum State: Equatable {
        case making(Double)
        case failed(String)
        /// Taken off this phone by its owner: it comes back only when asked for.
        case removed
    }

    static let shared = MapAreas()

    private struct Kept {
        var area: MapArea
        var region: MapRegion
        var askedSki: Bool
        /// The place it is named after, when one was found.
        var name: String?

        var isRecent: Bool {
            let made = try? region.release.appendingPathComponent("streets.pmtiles").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return made.map { $0.timeIntervalSinceNow > -180 * 86_400 } ?? false
        }
    }

    /// A piece of the world on this phone, for Settings.
    struct Saved {
        var id: String
        var name: String?
        var bbox: [Double]
        /// More than one after it was made again with its lifts and pistes.
        var folders: [URL]
        var isGrowing: Bool
        /// Touched each time a run there is opened.
        var used: [URL] { folders.map { $0.appendingPathComponent(MapAreas.about) } }
    }

    /// What `area.json` in each folder says.
    private struct About: Codable, Sendable {
        var area: String
        var name: String?
    }

    private var kept: [Kept] = []
    private(set) var states: [String: State] = [:]
    /// Those getting their lifts and pistes now, copied from the map that is here.
    private var growing: Set<String> = []
    @ObservationIgnored private var triedSki: Set<String> = []
    /// One up at each sign-out: a map begun before it is not kept.
    @ObservationIgnored private var owner = 0

    private nonisolated static let about = "area.json"
    #if DEBUG
    /// A check by hand, with the made-up runs and the real map servers.
    private static let isLive = ProcessInfo.processInfo.environment["LIVE_MAPS"] != nil || ProcessInfo.processInfo.arguments.contains("-demo-city")
    #endif
    /// Bytes; the maps longest unused go first.
    static let most: Int64 = 1_500_000_000

    private static var root: URL {
        MapHome.dataDirectory.deletingLastPathComponent().appendingPathComponent("MapAreas", isDirectory: true)
    }

    private init() {
        #if DEBUG
        if MapHome.isFixture, !Self.isLive { return }
        #endif
        let files = FileManager.default
        let folders = (try? files.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        var found: [(Kept, used: Date, bytes: Int64)] = []
        for folder in folders {
            // Without its last file it was never finished.
            let file = folder.appendingPathComponent(Self.about)
            guard let data = try? Data(contentsOf: file), let about = try? JSONDecoder().decode(About.self, from: data), let area = MapArea(id: about.area) else {
                try? files.removeItem(at: folder)
                continue
            }
            let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let bytes = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            found.append((Self.kept(area, about.name, folder), used, bytes))
        }
        var room = Self.most, fits: [Kept] = []
        for (one, _, bytes) in found.sorted(by: { $0.used > $1.used }) {
            room -= bytes
            // The same ground twice: the older was opened when the newer came.
            let isDouble = fits.contains { $0.area == one.area && ($0.askedSki || !one.askedSki) }
            if room < 0 || isDouble { try? files.removeItem(at: one.region.release) } else { fits.append(one) }
        }
        // A map wholly inside a larger one that stays, of the same detail, goes too.
        for one in fits {
            let isInside = fits.contains { $0.area != one.area && $0.area.holds(one.area) && ($0.askedSki || !one.askedSki) }
            if isInside { try? files.removeItem(at: one.region.release) } else { kept.append(one) }
        }
    }

    private static func kept(_ area: MapArea, _ name: String?, _ folder: URL) -> Kept {
        let b = area.bbox, signs = SkiSigns(lat: (b[1] + b[3]) / 2, lon: (b[0] + b[2]) / 2)
        let ski = [SkiMap.file, AreaMaker.noSki].contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let region = MapRegion(id: folder.lastPathComponent, name: name ?? String(localized: "This area"), bbox: b, release: folder, files: [], skiSigns: signs.rawValue, made: true)
        return Kept(area: area, region: region, askedSki: ski, name: name)
    }

    /// Those on this phone, the last used first.
    var regions: [MapRegion] { kept.map(\.region) }

    var saved: [Saved] {
        var out: [Saved] = []
        for one in kept {
            if let i = out.firstIndex(where: { $0.id == one.area.id }) {
                out[i].folders.append(one.region.release)
            } else {
                out.append(Saved(id: one.area.id, name: one.name, bbox: one.area.bbox, folders: [one.region.release], isGrowing: growing.contains(one.area.id)))
            }
        }
        return out
    }

    func region(for route: RouteDrawing) -> MapRegion? {
        guard let area = MapArea(around: route) else { return nil }
        return best(area)?.region
    }

    private func best(_ area: MapArea) -> Kept? {
        let all = kept.filter { $0.area.holds(area) }
        return all.first(where: \.askedSki) ?? all.first
    }

    func state(for route: RouteDrawing) -> State? { MapArea(around: route).flatMap { states[$0.id] } }

    /// Called when a run's page is shown. Does nothing when its map is here.
    /// `again` is the person asking.
    func want(_ route: RouteDrawing, again: Bool = false) {
        #if DEBUG
        if MapHome.isFixture, !Self.isLive { return }
        #endif
        guard let area = MapArea(around: route) else { return }
        let skis = !route.legs.isEmpty, here = best(area)
        if let here {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: here.region.release.appendingPathComponent(Self.about).path)
            // A map made for a run gets its lifts and pistes on the first ski day.
            guard skis, !here.askedSki, triedSki.insert(here.region.id).inserted else { return }
            fetch(here.area, skis: true, onto: here)
            return
        }
        switch states[area.id] {
        case .making: return
        case .failed, .removed: guard again else { return }
        case nil: break
        }
        states[area.id] = .making(0)
        fetch(area, skis: skis, onto: nil)
    }

    private func fetch(_ area: MapArea, skis: Bool, onto old: Kept?) {
        let folder = Self.root.appendingPathComponent("\(area.id)_\(UUID().uuidString.prefix(8))", isDirectory: true), id = area.id, name = old?.name, asker = owner
        // Enough to end what was begun when the phone is put away.
        let release = MapHome.hold("map")
        if old != nil { growing.insert(id) }
        // The world changes slowly: half a year is as old as a piece used again may be.
        let beside = kept.filter { $0.area.touches(area) && $0.isRecent }.map(\.region.release)
        Task {
            defer {
                release()
                if old != nil { growing.remove(id) }
            }
            do {
                let made = try await Self.make(area, skis: skis, from: old?.region.release, beside: beside, name: name, in: folder) { done in
                    Task { @MainActor [weak self] in
                        if let self, asker == owner, case .making(let before) = states[id], done > before { states[id] = .making(done) }
                    }
                }
                guard asker == owner else {
                    try? FileManager.default.removeItem(at: folder)
                    return
                }
                kept.insert(Self.kept(area, made, folder), at: 0)
                states[id] = nil
            } catch {
                try? FileManager.default.removeItem(at: folder)
                // With a map on screen there is nothing to say.
                if old == nil, asker == owner { states[id] = .failed(Self.words(error)) }
            }
        }
    }

    private nonisolated static func make(_ area: MapArea, skis: Bool, from old: URL?, beside: [URL], name: String?, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> String? {
        let maker = AreaMaker(fetch: MapWeb().fetch, here: beside, decode: { try TerrainImage.pixels($0) }), files = FileManager.default
        var root = folder.deletingLastPathComponent(), values = URLResourceValues()
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        // It can be fetched again, so it stays out of the phone's backup.
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        var name = name
        if let old {
            try files.copyItem(at: old, to: folder)
            try files.removeItem(at: folder.appendingPathComponent(about))
            try await maker.pistes(area, in: folder)
        } else {
            name = try await maker.make(area, in: folder, skis: skis, progress: progress)
        }
        // Written last: a folder without it is not a map.
        try JSONEncoder().encode(About(area: area.id, name: name)).write(to: folder.appendingPathComponent(about), options: .atomic)
        return name
    }

    func remove(_ region: MapRegion) {
        guard let one = kept.first(where: { $0.region.id == region.id }) else { return }
        do {
            try FileManager.default.removeItem(at: region.release)
            kept.removeAll { $0.region.id == region.id }
            states[one.area.id] = .removed
        } catch {
            states[one.area.id] = .failed(String(localized: "The map could not be removed."))
        }
    }

    /// From Settings: unlike `remove`, it comes back when a run there is opened.
    func free(_ id: String) throws {
        for one in kept where one.area.id == id {
            try FileManager.default.removeItem(at: one.region.release)
            kept.removeAll { $0.region.id == one.region.id }
        }
        states[id] = nil
    }

    /// Sign-out: these maps, and their names, say where the last person ran.
    func forget() throws {
        owner += 1
        kept = []
        states = [:]
        triedSki = []
        if FileManager.default.fileExists(atPath: Self.root.path) { try FileManager.default.removeItem(at: Self.root) }
    }

    private static func words(_ error: any Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost: String(localized: "There is no connection. The map comes when there is one.")
        case .timedOut: String(localized: "The map servers took too long.")
        default:
            (error as NSError).domain == NSCocoaErrorDomain ? String(localized: "The map could not be saved. Check the free space on this \(MapHome.device).")
                : String(localized: "The map servers did not answer.")
        }
    }
}

/// Asks the map's servers for parts of their files. They are told which piece of
/// the world is wanted, some kilometres across, and nothing else.
private struct MapWeb: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        // Over 5G too, but not where the phone is told to save data.
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 180
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": "topo-map/1"]
        session = URLSession(configuration: config)
    }

    @Sendable func fetch(_ url: URL, _ part: Range<UInt64>?) async throws -> Data {
        do {
            return try await once(url, part)
        } catch let error as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
            return try await once(url, part)
        }
    }

    private func once(_ url: URL, _ part: Range<UInt64>?) async throws -> Data {
        var request = URLRequest(url: url)
        if let part { request.setValue("bytes=\(part.lowerBound)-\(part.upperBound - 1)", forHTTPHeaderField: "Range") }
        let (bytes, response) = try await session.bytes(for: request)
        // Read only once it is known to be the part: the whole file is 100 GB.
        guard (response as? HTTPURLResponse)?.statusCode == (part == nil ? 200 : 206) else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        var out: [UInt8] = []
        out.reserveCapacity(part?.count ?? 1 << 18)
        for try await b in bytes { out.append(b) }
        return Data(out)
    }
}
