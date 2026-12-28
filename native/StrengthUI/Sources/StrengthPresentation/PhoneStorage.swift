// "Saved on this phone" in Settings: what the app keeps, how much room it takes
// and which of it can go because it can be fetched or made again.

import Foundation

public struct PhoneStorage: Equatable, Sendable {
    /// Why something stays for now.
    public enum Busy: Equatable, Sendable {
        case downloading, making, open, filming
    }

    public struct Map: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var bytes: Int64
        /// The calendar day a run there was last opened.
        public var lastOpened: String?
        public var busy: Busy?

        public init(id: String, name: String, bytes: Int64, lastOpened: String? = nil, busy: Busy? = nil) {
            (self.id, self.name, self.bytes, self.lastOpened, self.busy) = (id, name, bytes, lastOpened, busy)
        }

        /// Under its name.
        public func detail(today: String) -> String? {
            PhoneStorage.words(busy) ?? lastOpened.map { "Last opened \(Dates.day($0, today: today))" }
        }
    }

    public enum Kind: CaseIterable, Sendable {
        case skiPictures, film, reads

        public var name: String {
            switch self {
            case .skiPictures: "Ski pictures"
            case .film: "Film"
            case .reads: "Runs, routes and trends"
            }
        }

        /// What removing it does.
        public var after: String {
            switch self {
            case .skiPictures: "Made again when you open a ski day."
            case .film: "Made again when you ask for it."
            case .reads: "Downloads again when you open it."
            }
        }
    }

    public struct Part: Identifiable, Equatable, Sendable {
        public var kind: Kind
        public var bytes: Int64
        public var busy: Busy?
        public var id: Kind { kind }

        public init(kind: Kind, bytes: Int64, busy: Busy? = nil) {
            (self.kind, self.bytes, self.busy) = (kind, bytes, busy)
        }

        public var detail: String { PhoneStorage.words(busy) ?? kind.after }
    }

    /// The largest first.
    public let maps: [Map]
    public let parts: [Part]
    /// The log, the plan and the settings, which are never offered here.
    public let kept: Int64

    public init(maps: [Map], parts: [Part], kept: Int64) {
        self.maps = maps.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
        self.parts = parts.filter { $0.bytes > 0 }
        self.kept = kept
    }

    public var total: Int64 { mapBytes + parts.reduce(0) { $0 + $1.bytes } + kept }
    public var mapBytes: Int64 { maps.reduce(0) { $0 + $1.bytes } }
    public var freeMaps: [Map] { maps.filter { $0.busy == nil } }
    public var freeParts: [Part] { parts.filter { $0.busy == nil } }
    /// What "Free up space" would give back now.
    public var canFree: Int64 { freeMaps.reduce(0) { $0 + $1.bytes } + freeParts.reduce(0) { $0 + $1.bytes } }

    public func without(maps ids: [String], _ kinds: [Kind]) -> PhoneStorage {
        PhoneStorage(maps: maps.filter { $0.busy != nil || !ids.contains($0.id) }, parts: parts.filter { $0.busy != nil || !kinds.contains($0.kind) }, kept: kept)
    }

    // MARK: words

    public static let title = "Saved on this phone"
    public static let mapsAfter = "A map downloads again when you open a run there. Your runs stay."
    public static let freeAfter = "It comes back when you open it, which needs a connection. Your workouts, plan and settings stay."
    public static let failed = "Not everything could be removed. Try again."

    public static func size(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: bytes)
    }

    public static func limit(_ bytes: Int64) -> String { "Maps keep to \(size(bytes)): the ones unused longest go first." }

    /// Under what is never removed: what has not been sent is counted.
    public static func never(changes: Int, files: Int) -> String {
        var waiting: [String] = []
        if changes > 0 { waiting.append(changes == 1 ? "1 change" : "\(changes) changes") }
        if files > 0 { waiting.append(files == 1 ? "1 activity file" : "\(files) activity files") }
        let first = "Your workouts are never removed here."
        return waiting.isEmpty ? first : "\(first) Still to send: \(waiting.joined(separator: " and "))."
    }

    /// A map by its place, else by where it is.
    public static func mapName(_ name: String?, bbox: [Double]) -> String {
        // "This area" is what older builds saved for a map with no name.
        if let name, !name.isEmpty, name != "This area" { return name }
        guard bbox.count == 4 else { return "Unnamed place" }
        func degrees(_ v: Double, _ plus: String, _ minus: String) -> String {
            String(format: "%.2f°", abs(v)) + " " + (v < 0 ? minus : plus)
        }
        return "Near \(degrees((bbox[1] + bbox[3]) / 2, "N", "S")), \(degrees((bbox[0] + bbox[2]) / 2, "E", "W"))"
    }

    static func words(_ busy: Busy?) -> String? {
        switch busy {
        case .downloading: "Downloading. It can go when it is here."
        case .making: "Being made. It can go when it is done."
        case .open: "Open behind this page. Close it to remove it."
        case .filming: "In use for a film. It can go when that is done."
        case nil: nil
        }
    }
}

/// The room files take, a folder with all that is in it. Off the main thread.
public enum FileRoom {
    public static func bytes(_ place: URL, except: [URL] = []) -> Int64 {
        let files = FileManager.default, out = Set(except.map(\.path))
        guard !out.contains(place.path), let about = try? files.attributesOfItem(atPath: place.path) else { return 0 }
        guard about[.type] as? FileAttributeType == .typeDirectory else { return (about[.size] as? NSNumber)?.int64Value ?? 0 }
        let names = (try? files.contentsOfDirectory(atPath: place.path)) ?? []
        return names.reduce(0) { $0 + bytes(place.appendingPathComponent($1), except: except) }
    }
}
