// Tells one incoming file apart by what is in it, never by its name alone: a
// finished run or ski day goes to the endurance upload, a running coach's
// planned workout to the plan import (ST-53), and anything else is explained.
// Only the few bytes that say so are read; the server reads the rest.

import Foundation

public enum IncomingFile: Equatable, Sendable {
    public enum Format: String, Codable, Sendable { case fit, gpx, tcx, zip }

    public enum Refusal: Equatable, Sendable {
        /// Finished activities together with planned workouts or routes.
        case mixed
        /// A route to follow, not a run.
        case route
        /// A FIT file of another kind (settings, monitoring), or no such file at all.
        case notAnActivity
        case empty
        case damaged
        /// A ZIP with a password.
        case locked
        case tooBig
        case tooManyFiles
        /// It could not be read from where it is.
        case notOpened
    }

    case activity(Format)
    case plannedWorkout
    case refused(Refusal)

    /// endurance-sync's UPLOAD_MAX_BYTES.
    public static let maxBytes = 25 * 1024 * 1024

    public init(file: URL) {
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int,
              let handle = try? FileHandle(forReadingFrom: file)
        else { self = .refused(.notOpened); return }
        defer { try? handle.close() }
        self.init(name: file.lastPathComponent, size: size) { offset, length in
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: length) ?? Data()
        }
    }

    /// `read` answers fewer bytes than asked only at the end of the file.
    init(name: String, size: Int, read: @escaping PMTiles.Read) {
        guard size > 0 else { self = .refused(.empty); return }
        guard size <= Self.maxBytes else { self = .refused(.tooBig); return }
        do {
            let head = [UInt8](try read(0, Part.headBytes))
            guard Zip.isZip(head) else { self = Part(name: name, head: head).alone; return }
            var parts = Set<Part>()
            var nestedLeft = Zip.maxNestedBytes
            for entry in try Zip.entries(size: size, read: read) {
                let start = [UInt8](try entry.start(read, Part.headBytes))
                guard Zip.isZip(start) else { parts.insert(Part(name: entry.name, head: start)); continue }
                // One ZIP inside another, as Garmin's account export packs them.
                let inner = try entry.whole(read, limit: min(nestedLeft, Zip.maxEntryBytes))
                nestedLeft -= inner.count
                for file in try Zip.entries(size: inner.count, read: Zip.reading(inner)) {
                    parts.insert(Part(name: file.name, head: [UInt8](try file.start(Zip.reading(inner), Part.headBytes))))
                }
            }
            self = Self.together(parts)
        } catch let no as Zip.No {
            self = .refused(no.refusal)
        } catch is PMTiles.Failure {
            self = .refused(.damaged)
        } catch {
            self = .refused(.notOpened)
        }
    }

    private static func together(_ parts: Set<Part>) -> IncomingFile {
        let activity = parts.contains { if case .activity = $0 { true } else { false } }
        switch (activity, parts.contains(.workout), parts.contains(.route)) {
        case (true, false, false): return .activity(.zip)
        case (false, true, false): return .plannedWorkout
        case (false, false, true): return .refused(.route)
        case (false, false, false): return .refused(.notAnActivity)
        default: return .refused(.mixed)
        }
    }
}

/// What one file is, from its first bytes.
enum Part: Hashable {
    case activity(IncomingFile.Format)
    case workout, route, other

    /// file_id comes first in a FIT file, and a GPX or TCX names itself in the
    /// first 2 KB (endurance-sync's own rule, parse.ts `detectFormat`).
    static let headBytes = 4096

    init(name: String, head: [UInt8]) {
        let base = name.split(separator: "/").last.map { $0.lowercased() } ?? ""
        // The Mac's own notes beside each file in a ZIP.
        if base.hasPrefix("._") { self = .other; return }
        if Self.isFit(head) {
            // The FIT profile's `file` values. A file that does not say is left
            // to the server, which looks for a session in it.
            switch Self.fitType(head) {
            case 4, nil: self = .activity(.fit)
            case 5: self = .workout
            case 6: self = .route
            default: self = .other
            }
            return
        }
        let text = String(decoding: head.prefix(2048), as: UTF8.self).lowercased()
        if text.contains("<gpx") {
            self = .activity(.gpx)
        } else if text.contains("<trainingcenterdatabase") {
            self = .activity(.tcx)
        } else {
            self = base.hasSuffix(".gpx") ? .activity(.gpx) : base.hasSuffix(".tcx") ? .activity(.tcx) : .other
        }
    }

    var alone: IncomingFile {
        switch self {
        case .activity(let format): .activity(format)
        case .workout: .plannedWorkout
        case .route: .refused(.route)
        case .other: .refused(.notAnActivity)
        }
    }

    static func isFit(_ head: [UInt8]) -> Bool { head.count >= 12 && head[8..<12].elementsEqual(".FIT".utf8) }

    /// `file_id.type`: field 0 of message 0, or nil when the start does not say.
    static func fitType(_ b: [UInt8]) -> UInt8? {
        struct Shape { var message: Int, fields: [(number: UInt8, size: Int)], length: Int }
        var shapes: [UInt8: Shape] = [:]
        var at = Int(b[0])
        while at < b.count {
            let head = b[at]
            at += 1
            if head & 0xc0 == 0x40 {
                guard at + 5 <= b.count else { return nil }
                let big = b[at + 1] == 1, count = Int(b[at + 4])
                let message = big ? Int(b[at + 2]) << 8 | Int(b[at + 3]) : Int(b[at + 3]) << 8 | Int(b[at + 2])
                at += 5
                var shape = Shape(message: message, fields: [], length: 0)
                guard at + 3 * count <= b.count else { return nil }
                for i in 0..<count {
                    shape.fields.append((b[at + 3 * i], Int(b[at + 3 * i + 1])))
                    shape.length += Int(b[at + 3 * i + 1])
                }
                at += 3 * count
                if head & 0x20 != 0 {
                    guard at < b.count else { return nil }
                    let own = Int(b[at])
                    at += 1
                    guard at + 3 * own <= b.count else { return nil }
                    for i in 0..<own { shape.length += Int(b[at + 3 * i + 1]) }
                    at += 3 * own
                }
                shapes[head & 0x0f] = shape
            } else {
                // A message, with a full header or one that carries its time.
                guard let shape = shapes[head & 0x80 != 0 ? (head >> 5) & 3 : head & 0x0f] else { return nil }
                if shape.message == 0 {
                    var field = at
                    for f in shape.fields {
                        if f.number == 0, f.size == 1 { return field < b.count && b[field] != 0xff ? b[field] : nil }
                        field += f.size
                    }
                    return nil
                }
                at += shape.length
            }
        }
        return nil
    }
}

/// The table of contents of a ZIP and the start of what it lists. The limits are
/// the server's (endurance-sync, zip.ts and ingest.ts), so that what would be
/// refused there is said here, before anything is sent.
enum Zip {
    static let maxEntries = 500
    static let maxEntryBytes = 16 * 1024 * 1024
    /// All the ZIPs inside one ZIP, unpacked here to look into.
    static let maxNestedBytes = 48 * 1024 * 1024

    struct No: Error { let refusal: IncomingFile.Refusal }

    static func isZip(_ head: [UInt8]) -> Bool { head.starts(with: [0x50, 0x4b, 3, 4]) }

    static func reading(_ data: Data) -> PMTiles.Read {
        { offset, length in
            let from = min(Int(offset), data.count)
            return data.subdata(in: from..<min(from + length, data.count))
        }
    }

    struct Entry {
        var name: String
        var method: Int
        var packed: Int
        var size: Int
        var header: Int

        /// Its first `count` bytes or a few more, or all of a smaller one.
        func start(_ read: PMTiles.Read, _ count: Int) throws -> Data {
            // A stored block is at most 64 KB, so this always holds enough to unpack.
            try unpack(read, take: min(packed, 66_000 + count), limit: count)
        }

        func whole(_ read: PMTiles.Read, limit: Int) throws -> Data {
            guard size <= limit else { throw No(refusal: .tooBig) }
            let out = try unpack(read, take: packed, limit: limit + 1)
            guard out.count <= limit else { throw No(refusal: .tooBig) }
            return out
        }

        private func unpack(_ read: PMTiles.Read, take: Int, limit: Int) throws -> Data {
            let local = [UInt8](try read(UInt64(header), 30))
            guard local.count == 30, Zip.isZip(local) else { throw No(refusal: .damaged) }
            let from = header + 30 + Zip.short(local, 26) + Zip.short(local, 28)
            let data = take == 0 ? Data() : try read(UInt64(from), take)
            guard data.count == take else { throw No(refusal: .damaged) }
            switch method {
            case 0: return data.prefix(limit)
            case 8: return Data(try Inflate.raw(data, limit: limit))
            default: throw No(refusal: .damaged)
            }
        }
    }

    static func entries(size: Int, read: PMTiles.Read) throws -> [Entry] {
        let tailAt = max(0, size - 22 - 65_535)
        let tail = [UInt8](try read(UInt64(tailAt), size - tailAt))
        guard tail.count == size - tailAt, tail.count >= 22,
              let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { long(tail, $0) == 0x0605_4b50 })
        else { throw No(refusal: .damaged) }
        let count = short(tail, end + 10), length = long(tail, end + 12), from = long(tail, end + 16)
        guard count != 0xffff, from != 0xffff_ffff, from + length <= size else { throw No(refusal: .damaged) }
        guard count <= maxEntries else { throw No(refusal: .tooManyFiles) }
        let list = length == 0 ? [] : [UInt8](try read(UInt64(from), length))
        guard list.count == length else { throw No(refusal: .damaged) }
        var out: [Entry] = [], at = 0
        for _ in 0..<count {
            guard at + 46 <= list.count, long(list, at) == 0x0201_4b50 else { throw No(refusal: .damaged) }
            let name = short(list, at + 28)
            let next = at + 46 + name + short(list, at + 30) + short(list, at + 32)
            guard next <= list.count else { throw No(refusal: .damaged) }
            let entry = Entry(name: String(decoding: list[(at + 46)..<(at + 46 + name)], as: UTF8.self), method: short(list, at + 10),
                              packed: long(list, at + 20), size: long(list, at + 24), header: long(list, at + 42))
            let locked = short(list, at + 8) & 1 != 0
            at = next
            if entry.name.hasSuffix("/") { continue }
            if locked { throw No(refusal: .locked) }
            guard entry.size <= maxEntryBytes else { throw No(refusal: .tooBig) }
            out.append(entry)
        }
        return out
    }

    static func short(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
    static func long(_ b: [UInt8], _ at: Int) -> Int { short(b, at) | short(b, at + 2) << 16 }
}
