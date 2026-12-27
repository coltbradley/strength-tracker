// How many different runs used each piece of ground (ST-179). Pure.
//
// Two recordings of one trail lie a few metres apart, so drawing them all makes
// a fuzzy bundle whose thickness says nothing. Here the first run over some
// ground lays a chain of points along it, and a later run close to that chain,
// going the same way or the opposite way, is counted on it and not drawn again.
// A run counts once however often it passed.

import Foundation

struct TrailUse: Sendable {
    /// Metres between points along a run.
    static let step = 15.0
    /// How far apart two recordings of one trail may be. Two trails closer
    /// than this, side by side, read as one.
    static let wander = 25.0
    /// The same for a run beside its own line. Tighter, so the legs of a
    /// switchback stay apart.
    static let ownWander = 12.0

    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
        func distance(_ p: Point) -> Double { hypot(x - p.x, y - p.y) }
    }

    private struct Node: Sendable {
        var at: Point
        /// The way the ground goes here, as a unit vector.
        var along: Point
        /// Runs over it, ascending: an index into what `init` was given.
        var runs: [Int32]
        var chain: Int32
        var place: Int32
        /// How far into its own run it was laid.
        var sample: Int32
    }

    private var nodes: [Node] = []
    /// Chains of nodes. Where one leaves another, its first or last node is the other's.
    private var chains: [[Int]] = []
    private var grid: [Cell: [Int32]] = [:]

    private struct Cell: Hashable { var x: Int32; var y: Int32 }

    /// One entry for each run: its unbroken stretches, in metres on a flat plane.
    init(_ runs: [[[Point]]]) {
        for (i, lines) in runs.enumerated() {
            var laid: Int32 = 0
            for line in lines { add(Self.samples(line), Int32(i), &laid) }
        }
    }

    // MARK: Laying a run down

    /// Points every `step` metres, each with the way the line goes there.
    static func samples(_ line: [Point]) -> [(at: Point, along: Point)] {
        var out: [Point] = []
        var next = 0.0, done = 0.0
        for (a, b) in zip(line, line.dropFirst()) {
            let length = a.distance(b)
            guard length > 0 else { continue }
            while next <= done + length {
                let f = (next - done) / length
                out.append(Point(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
                next += step
            }
            done += length
        }
        guard out.count > 1 else { return [] }
        return out.indices.map { i in
            let a = out[max(0, i - 1)], b = out[min(out.count - 1, i + 1)], d = a.distance(b)
            // Turned back on the spot: any way will do.
            return (out[i], d > 0 ? Point(x: (b.x - a.x) / d, y: (b.y - a.y) / d) : Point(x: 0, y: 0))
        }
    }

    private mutating func add(_ line: [(at: Point, along: Point)], _ run: Int32, _ laid: inout Int32) {
        // What other runs laid (a node's first run laid it), all along the line
        // first: only then is it known
        // whether a few points off a chain are a new way or the watch wandering.
        var on = line.map { nearest($0.at, $0.along, Self.wander) { $0.runs.first != run } }
        var i = 0
        while i < on.count {
            guard on[i] == nil else { i += 1; continue }
            var end = i
            while end < on.count, on[end] == nil { end += 1 }
            if i > 0, end < on.count, end - i <= 3, let a = on[i - 1], let b = on[end],
               nodes[a].chain == nodes[b].chain, abs(Int(nodes[a].place) - Int(nodes[b].place)) <= end - i + 3 {
                for j in i..<end { on[j] = a }
            }
            i = end
        }

        var last: Int?
        var open: Int? // the chain being laid
        for (n, sample) in line.enumerated() {
            laid += 1
            let here = laid
            let found = on[n] ?? nearest(sample.at, sample.along, Self.ownWander) { $0.runs.first == run && $0.sample < here - 8 }
            if let found {
                if let chain = open {
                    chains[chain].append(found)
                    open = nil
                } else if let last {
                    join(last, found, run)
                }
                mark(found, run)
                last = found
            } else {
                let chain = open ?? chains.count
                if open == nil {
                    chains.append(last.map { [$0] } ?? [])
                    open = chain
                }
                let node = nodes.count
                nodes.append(Node(at: sample.at, along: sample.along, runs: [run], chain: Int32(chain), place: Int32(chains[chain].count), sample: here))
                chains[chain].append(node)
                grid[cell(sample.at), default: []].append(Int32(node))
                last = node
            }
        }
        laid += 8 // the next stretch is another pass
    }

    private mutating func mark(_ node: Int, _ run: Int32) {
        // Runs are laid one after the other, so a run is always the last here.
        if nodes[node].runs.last != run { nodes[node].runs.append(run) }
    }

    /// Two points one after the other on one run: the chain between them was
    /// run too, though its own points fell between this run's.
    private mutating func join(_ a: Int, _ b: Int, _ run: Int32) {
        let reach = 10
        if nodes[a].chain == nodes[b].chain {
            between(a, b, reach, run)
            return
        }
        // From one chain onto another, over the end where they meet.
        for (from, to) in [(a, b), (b, a)] {
            let chain = chains[Int(nodes[to].chain)]
            for end in [chain.startIndex, chain.endIndex - 1] {
                let meets = chain[end], place = Int(nodes[to].place)
                guard nodes[meets].chain == nodes[from].chain, abs(place - end) <= 4,
                      abs(Int(nodes[meets].place) - Int(nodes[from].place)) <= reach else { continue }
                for i in min(place, end)...max(place, end) { mark(chain[i], run) }
                between(from, meets, reach, run)
                return
            }
        }
    }

    private mutating func between(_ a: Int, _ b: Int, _ reach: Int, _ run: Int32) {
        let i = Int(nodes[a].place), j = Int(nodes[b].place), chain = Int(nodes[a].chain)
        guard abs(i - j) <= reach else { return }
        for p in min(i, j)...max(i, j) { mark(chains[chain][p], run) }
    }

    private func cell(_ p: Point) -> Cell { Cell(x: Int32((p.x / Self.wander).rounded(.down)), y: Int32((p.y / Self.wander).rounded(.down))) }

    private func nearest(_ p: Point, _ along: Point, _ within: Double, _ may: (Node) -> Bool) -> Int? {
        let c = cell(p)
        var best: Int?, distance = within
        for x in (c.x - 1)...(c.x + 1) {
            for y in (c.y - 1)...(c.y + 1) {
                for i in grid[Cell(x: x, y: y)] ?? [] {
                    let node = nodes[Int(i)], d = node.at.distance(p)
                    guard d <= distance, may(node) else { continue }
                    // Within 40 degrees of the same line, either way: ground
                    // that is only crossed is not ground that was run.
                    let turn = abs(along.x * node.along.x + along.y * node.along.y)
                    guard turn >= 0.77 || along == Point(x: 0, y: 0) || node.along == Point(x: 0, y: 0) else { continue }
                    best = Int(i)
                    distance = d
                }
            }
        }
        return best
    }

    // MARK: Reading it

    /// A stretch and how many of the wanted runs used all of it.
    struct Stretch: Equatable, Sendable {
        var runs: Int
        var line: [Point]
    }

    /// Every stretch some wanted run used, cut where `band` of the count changes.
    func stretches(_ wanted: [Bool], band: (Int) -> Int) -> [Stretch] {
        var out: [Stretch] = []
        for chain in chains {
            var at = -1
            for (a, b) in zip(chain, chain.dropFirst()) {
                let n = shared(nodes[a].runs, nodes[b].runs, wanted), now = n == 0 ? -1 : band(n)
                if now < 0 {
                    at = -1
                } else if now == at {
                    out[out.count - 1].line.append(nodes[b].at)
                    out[out.count - 1].runs = max(out[out.count - 1].runs, n)
                } else {
                    out.append(Stretch(runs: n, line: [nodes[a].at, nodes[b].at]))
                    at = now
                }
            }
        }
        return out.map { Stretch(runs: $0.runs, line: Self.simplified($0.line, 3)) }
    }

    /// The wanted runs over the ground nearest to `p`, and where that is.
    func runs(near p: Point, within: Double, _ wanted: [Bool]) -> (at: Point, runs: [Int])? {
        var best: (node: Node, distance: Double)?
        for node in nodes {
            let d = node.at.distance(p)
            if d <= best?.distance ?? within, node.runs.contains(where: { wanted[Int($0)] }) { best = (node, d) }
        }
        return best.map { ($0.node.at, $0.node.runs.filter { wanted[Int($0)] }.map(Int.init)) }
    }

    private func shared(_ a: [Int32], _ b: [Int32], _ wanted: [Bool]) -> Int {
        var i = 0, j = 0, n = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                if wanted[Int(a[i])] { n += 1 }
                i += 1
                j += 1
            } else if a[i] < b[j] { i += 1 } else { j += 1 }
        }
        return n
    }

    /// Drops the points a line can do without: none kept is further than
    /// `tolerance` metres from what is drawn (Douglas-Peucker).
    static func simplified(_ line: [Point], _ tolerance: Double) -> [Point] {
        guard line.count > 2 else { return line }
        var keep = [Bool](repeating: false, count: line.count)
        keep[0] = true
        keep[line.count - 1] = true
        var left = [(0, line.count - 1)]
        while let (a, b) = left.popLast() {
            guard b - a > 1 else { continue }
            let dx = line[b].x - line[a].x, dy = line[b].y - line[a].y, square = dx * dx + dy * dy
            var worst = tolerance, at: Int?
            for i in (a + 1)..<b {
                let px = line[i].x - line[a].x, py = line[i].y - line[a].y
                let f = square > 0 ? min(1, max(0, (px * dx + py * dy) / square)) : 0
                let off = hypot(px - dx * f, py - dy * f)
                if off > worst { (worst, at) = (off, i) }
            }
            if let at {
                keep[at] = true
                left += [(a, at), (at, b)]
            }
        }
        return zip(line, keep).filter(\.1).map(\.0)
    }
}
