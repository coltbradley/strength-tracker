// Single tiles out of a map file that lies on a server: the same format as
// `PMTiles`, read by asking for parts of it.

import Foundation

/// Bytes of an address: a part of it, or all.
public typealias MapFetch = @Sendable (_ url: URL, _ part: Range<UInt64>?) async throws -> Data

actor RemoteTiles {
    private let url: URL
    private let fetch: MapFetch
    private let header: PMTiles.Header
    private let root: [PMTiles.Entry]
    private var seen: [UInt64: [PMTiles.Entry]] = [:]

    nonisolated let maxZoom: Int
    /// Whether the tiles are gzipped, as they are handed on.
    nonisolated let isZipped: Bool

    init(_ url: URL, fetch: @escaping MapFetch) async throws {
        // The format keeps the root directory within the first 16 KB.
        let start = try await fetch(url, 0..<16_384)
        let header = try PMTiles.Header(start.prefix(PMTiles.Header.size))
        let from = Int(header.root.offset), to = from + Int(header.root.length)
        guard to <= start.count else { throw PMTiles.Failure.damaged }
        root = try PMTiles.directory(Data(start[(start.startIndex + from)..<(start.startIndex + to)]), zipped: header.zippedDirectories)
        (self.url, self.fetch, self.header) = (url, fetch, header)
        (maxZoom, isZipped) = (header.maxZoom, header.zippedTiles)
    }

    private func entry(_ spot: TileSpot) async throws -> PMTiles.Entry? {
        var directory = root
        for _ in 0..<4 {
            guard let entry = PMTiles.find(spot.id, in: directory) else { return nil }
            if entry.run > 0 { return entry }
            if let known = seen[entry.offset] {
                directory = known
            } else {
                let from = header.leaves &+ entry.offset
                directory = try PMTiles.directory(try await fetch(url, from..<(from &+ UInt64(entry.length))), zipped: header.zippedDirectories)
                seen[entry.offset] = directory
            }
        }
        throw PMTiles.Failure.damaged
    }

    /// The tiles the file has; one it lacks is not in the answer. Neighbours lie
    /// together in the file, so they come in a few large parts.
    func tiles(_ spots: [TileSpot], progress: @Sendable (Double) -> Void = { _ in }) async throws -> [TileSpot: Data] {
        var found: [(spot: TileSpot, from: UInt64, to: UInt64)] = []
        for spot in spots {
            guard spot.z <= maxZoom, let e = try await entry(spot) else { continue }
            found.append((spot, header.tiles &+ e.offset, header.tiles &+ e.offset &+ UInt64(e.length)))
        }
        found.sort { $0.from < $1.from }
        var parts: [(range: Range<UInt64>, tiles: Range<Int>)] = []
        for (i, f) in found.enumerated() {
            if let last = parts.last, f.from <= last.range.upperBound + 32_768, f.to - last.range.lowerBound < 3 << 20 {
                parts[parts.count - 1] = (last.range.lowerBound..<max(last.range.upperBound, f.to), last.tiles.lowerBound..<(i + 1))
            } else {
                parts.append((f.from..<f.to, i..<(i + 1)))
            }
        }
        let all = parts, total = max(1, all.reduce(0) { $0 + $1.range.count })
        var out: [TileSpot: Data] = [:], next = 0, done = 0
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            func start() {
                guard next < all.count else { return }
                let i = next, range = all[i].range
                next += 1
                group.addTask { [url, fetch] in (i, try await fetch(url, range)) }
            }
            for _ in 0..<6 { start() }
            while let (i, data) = try await group.next() {
                guard data.count == all[i].range.count else { throw PMTiles.Failure.damaged }
                for f in found[all[i].tiles] {
                    let from = data.startIndex + Int(f.from - all[i].range.lowerBound)
                    out[f.spot] = Data(data[from..<(from + Int(f.to - f.from))])
                }
                done += data.count
                progress(Double(done) / Double(total))
                start()
            }
        }
        return out
    }
}
