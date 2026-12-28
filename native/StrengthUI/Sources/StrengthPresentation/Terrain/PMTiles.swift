// Reads single tiles out of a map pack's file on this device. PMTiles version 3
// (github.com/protomaps/PMTiles, spec/v3): a header, a directory of what is
// where, and the tiles. Only the parts asked for are read, never the whole
// file, and there is no other place a tile could come from.

import Foundation

public final class PMTiles {
    public enum Failure: Error, Equatable {
        case notPMTiles
        case damaged
        /// A compression this reader does not know.
        case unsupported
    }

    /// Bytes of the file: where, and how many.
    public typealias Read = (_ offset: UInt64, _ length: Int) throws -> Data

    public let maxZoom: Int

    /// The first bytes of a file: what is where in it.
    struct Header {
        static let size = 127
        var root, about: (offset: UInt64, length: UInt64)
        var leaves, tiles: UInt64
        var zippedDirectories, zippedTiles: Bool
        var maxZoom: Int

        init(_ data: Data) throws {
            let head = [UInt8](data)
            guard head.count == Self.size, head.starts(with: Array("PMTiles".utf8)), head[7] == 3 else { throw Failure.notPMTiles }
            func number(_ at: Int) -> UInt64 { (0..<8).reduce(0) { $0 | UInt64(head[at + $1]) << (8 * UInt64($1)) } }
            // 1 is none, 2 is gzip.
            guard [1, 2].contains(head[97]), [1, 2].contains(head[98]) else { throw Failure.unsupported }
            (zippedDirectories, zippedTiles, maxZoom) = (head[97] == 2, head[98] == 2, Int(head[101]))
            (root, about) = ((number(8), number(16)), (number(24), number(32)))
            (leaves, tiles) = (number(40), number(56))
        }
    }

    struct Entry: Equatable {
        var id: UInt64
        var offset: UInt64
        var length: Int
        /// 0 points at another directory instead of a tile.
        var run: UInt64
    }

    private let read: Read
    private let root: [Entry]
    private let leaves: UInt64
    private let tiles: UInt64
    private let zippedDirectories: Bool
    let zippedTiles: Bool
    private let about: (offset: UInt64, length: UInt64)
    private var seen: [UInt64: [Entry]] = [:]

    public convenience init(file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        try self.init { offset, length in
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: length) ?? Data()
        }
    }

    public init(read: @escaping Read) throws {
        let head = try Header(try read(0, Header.size))
        zippedDirectories = head.zippedDirectories
        zippedTiles = head.zippedTiles
        maxZoom = head.maxZoom
        about = head.about
        leaves = head.leaves
        tiles = head.tiles
        self.read = read
        root = try Self.directory(Self.bytes(read, head.root.offset, head.root.length), zipped: zippedDirectories)
    }

    /// What the file says about itself, as JSON.
    public func metadata() throws -> Data {
        let data = try Self.bytes(read, about.offset, about.length)
        return zippedDirectories ? Data(try Inflate.gunzip(data)) : data
    }

    /// The tile's own bytes, or nil when the pack does not hold it.
    public func tile(z: Int, x: Int, y: Int) throws -> Data? {
        guard let data = try stored(z: z, x: x, y: y) else { return nil }
        return zippedTiles ? Data(try Inflate.gunzip(data)) : data
    }

    /// As it lies in the file, packed or not.
    func stored(z: Int, x: Int, y: Int) throws -> Data? {
        guard let id = Self.id(z: z, x: x, y: y) else { return nil }
        var directory = root
        // The format allows three levels below the root.
        for _ in 0..<4 {
            guard let entry = Self.find(id, in: directory) else { return nil }
            if entry.run > 0 {
                return try Self.bytes(read, tiles &+ entry.offset, UInt64(entry.length))
            }
            if let known = seen[entry.offset] {
                directory = known
            } else {
                directory = try Self.directory(Self.bytes(read, leaves &+ entry.offset, UInt64(entry.length)), zipped: zippedDirectories)
                seen[entry.offset] = directory
            }
        }
        throw Failure.damaged
    }

    /// Tiles are numbered zoom by zoom, along a Hilbert curve in each.
    static func id(z: Int, x: Int, y: Int) -> UInt64? {
        guard (0...26).contains(z) else { return nil }
        let n = 1 << z
        guard (0..<n).contains(x), (0..<n).contains(y) else { return nil }
        var id = (0..<z).reduce(UInt64(0)) { $0 + (1 << (2 * UInt64($1))) }
        var x = x, y = y, s = n / 2
        while s > 0 {
            let right = x & s != 0, low = y & s != 0
            id += UInt64(s) * UInt64(s) * (right ? (low ? 2 : 3) : (low ? 1 : 0))
            if !low {
                if right {
                    x = n - 1 - x
                    y = n - 1 - y
                }
                swap(&x, &y)
            }
            s /= 2
        }
        return id
    }

    private static func bytes(_ read: Read, _ offset: UInt64, _ length: UInt64) throws -> Data {
        guard length > 0, length < 64 << 20 else { throw Failure.damaged }
        let data = try read(offset, Int(length))
        guard data.count == Int(length) else { throw Failure.damaged }
        return data
    }

    static func find(_ id: UInt64, in directory: [Entry]) -> Entry? {
        var low = 0, high = directory.count
        while low < high {
            let middle = (low + high) / 2
            if directory[middle].id <= id { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let entry = directory[low - 1]
        return entry.run == 0 || id - entry.id < entry.run ? entry : nil
    }

    static func directory(_ data: Data, zipped: Bool) throws -> [Entry] {
        var bytes = ByteReader(zipped ? try Inflate.gunzip(data) : [UInt8](data))
        let count = try bytes.varint()
        guard count < 1 << 22 else { throw Failure.damaged }
        var out: [Entry] = []
        var id: UInt64 = 0
        for _ in 0..<count {
            id &+= try bytes.varint()
            out.append(Entry(id: id, offset: 0, length: 0, run: 0))
        }
        for i in out.indices { out[i].run = try bytes.varint() }
        for i in out.indices {
            guard let length = Int(exactly: try bytes.varint()) else { throw Failure.damaged }
            out[i].length = length
        }
        for i in out.indices {
            // 0 means straight after the one before.
            let offset = try bytes.varint()
            if offset > 0 {
                out[i].offset = offset - 1
            } else {
                guard i > 0 else { throw Failure.damaged }
                out[i].offset = out[i - 1].offset &+ UInt64(out[i - 1].length)
            }
        }
        return out
    }
}

/// Protocol-buffer numbers, one after another.
struct ByteReader {
    private let bytes: [UInt8]
    private var at = 0
    private let end: Int

    init(_ bytes: [UInt8]) { self.init(bytes, 0..<bytes.count) }

    private init(_ bytes: [UInt8], _ part: Range<Int>) {
        self.bytes = bytes
        at = part.lowerBound
        end = part.upperBound
    }

    var isAtEnd: Bool { at >= end }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0, shift: UInt64 = 0
        while at < end, shift < 64 {
            let b = bytes[at]
            at += 1
            result |= UInt64(b & 0x7f) << shift
            if b < 0x80 { return result }
            shift += 7
        }
        throw PMTiles.Failure.damaged
    }

    /// The next `count` bytes, as a reader of their own.
    mutating func part(_ count: UInt64) throws -> ByteReader {
        guard count <= UInt64(end - at) else { throw PMTiles.Failure.damaged }
        defer { at += Int(count) }
        return ByteReader(bytes, at..<(at + Int(count)))
    }

    mutating func fixed(_ count: Int) throws -> UInt64 {
        var part = try self.part(UInt64(count)), result: UInt64 = 0
        for i in 0..<count { result |= UInt64(part.next()) << (8 * UInt64(i)) }
        return result
    }

    private mutating func next() -> UInt8 {
        defer { at += 1 }
        return bytes[at]
    }

    var text: String { String(decoding: bytes[at..<end], as: UTF8.self) }
}

/// Unpacks gzip (RFC 1951 and 1952). Written here so the same tested code runs
/// on the phone and on Linux, where Foundation has nothing for it. The file was
/// checked against its SHA-256 on arrival, so the trailing checksum is not read
/// again; a stream that makes no sense is an error, never a partial answer.
enum Inflate {
    static func gunzip(_ data: Data) throws -> [UInt8] {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { throw PMTiles.Failure.damaged }
        let flags = bytes[3]
        var at = 10
        if flags & 4 != 0 { at += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at < bytes.count else { throw PMTiles.Failure.damaged }
        return try bytes.withUnsafeBufferPointer { buffer in
            var stream = Stream(bytes: buffer, at: at)
            return try stream.run()
        }
    }

    /// A ZIP entry's bytes, which have no header of their own. Stops once
    /// `limit` bytes are out (a few more may come), so its start can be read alone.
    static func raw(_ data: Data, limit: Int) throws -> [UInt8] {
        try [UInt8](data).withUnsafeBufferPointer { buffer in
            var stream = Stream(bytes: buffer, at: 0, limit: limit)
            return try stream.run()
        }
    }

    /// A Huffman code by the number of codes of each length and the symbols in order.
    private struct Code {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(_ lengths: ArraySlice<Int>) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            for length in 1...15 where counts[length] > 0 {
                for (symbol, l) in lengths.enumerated() where l == length { symbols.append(symbol) }
            }
        }
    }

    private struct Stream {
        let bytes: UnsafeBufferPointer<UInt8>
        var at: Int
        var held = 0
        var bits = 0
        var out: [UInt8] = []

        let limit: Int

        init(bytes: UnsafeBufferPointer<UInt8>, at: Int, limit: Int = .max) {
            self.bytes = bytes
            self.at = at
            self.limit = limit
        }

        static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                   4097, 6145, 8193, 12289, 16385, 24577]
        static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
        static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

        mutating func take(_ count: Int) throws -> Int {
            while bits < count {
                guard at < bytes.count else { throw PMTiles.Failure.damaged }
                held |= Int(bytes[at]) << bits
                at += 1
                bits += 8
            }
            defer {
                held >>= count
                bits -= count
            }
            return held & (1 << count - 1)
        }

        mutating func symbol(_ code: Code) throws -> Int {
            var value = 0, first = 0, index = 0
            for length in 1...15 {
                value |= try take(1)
                let count = code.counts[length]
                if value - count < first { return code.symbols[index + value - first] }
                index += count
                first = (first + count) << 1
                value <<= 1
            }
            throw PMTiles.Failure.damaged
        }

        mutating func run() throws -> [UInt8] {
            var last = false
            while !last && out.count < limit {
                last = try take(1) == 1
                switch try take(2) {
                case 0: try stored()
                case 1:
                    let lengths = [Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112)
                        + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8)
                    try copy(Code(lengths[...]), Code([Int](repeating: 5, count: 30)[...]))
                case 2: try written()
                default: throw PMTiles.Failure.damaged
                }
            }
            return out
        }

        private mutating func stored() throws {
            held = 0
            bits = 0
            guard at + 4 <= bytes.count else { throw PMTiles.Failure.damaged }
            let count = Int(bytes[at]) | Int(bytes[at + 1]) << 8
            at += 4
            guard at + count <= bytes.count else { throw PMTiles.Failure.damaged }
            out.append(contentsOf: bytes[at..<(at + count)])
            at += count
        }

        /// A block that brings its own codes.
        private mutating func written() throws {
            let literals = try take(5) + 257, distances = try take(5) + 1, count = try take(4) + 4
            var lengths = [Int](repeating: 0, count: 19)
            for i in 0..<count { lengths[Self.order[i]] = try take(3) }
            let code = Code(lengths[...])
            lengths = []
            while lengths.count < literals + distances {
                let symbol = try self.symbol(code)
                switch symbol {
                case 0..<16: lengths.append(symbol)
                case 16:
                    guard let before = lengths.last else { throw PMTiles.Failure.damaged }
                    lengths += [Int](repeating: before, count: try take(2) + 3)
                case 17: lengths += [Int](repeating: 0, count: try take(3) + 3)
                default: lengths += [Int](repeating: 0, count: try take(7) + 11)
                }
            }
            guard lengths.count == literals + distances else { throw PMTiles.Failure.damaged }
            try copy(Code(lengths[..<literals]), Code(lengths[literals...]))
        }

        private mutating func copy(_ literals: Code, _ distances: Code) throws {
            while out.count < limit {
                let s = try symbol(literals)
                if s == 256 { return }
                if s < 256 {
                    out.append(UInt8(s))
                    continue
                }
                guard s - 257 < Self.lengthBase.count else { throw PMTiles.Failure.damaged }
                let length = Self.lengthBase[s - 257] + (try take(Self.lengthExtra[s - 257]))
                let d = try symbol(distances)
                guard d < Self.distanceBase.count else { throw PMTiles.Failure.damaged }
                let back = Self.distanceBase[d] + (try take(Self.distanceExtra[d]))
                guard back <= out.count, out.count < 64 << 20 else { throw PMTiles.Failure.damaged }
                for _ in 0..<length { out.append(out[out.count - back]) }
            }
        }
    }
}
