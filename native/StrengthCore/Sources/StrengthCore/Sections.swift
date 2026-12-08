// The SHAPE of a planned day, ported from pwa/src/lib/sections.ts and held to
// vectors/sections.json: which rows are one exercise (a ramp, a whole
// superset), which exercises are one part of the day (a section), and what
// order the parts run in.
//
// The plan editor never edits rows. It edits ENTRIES inside BLOCKS, built
// here, so a move or a section change can never split a ramp or tear a
// superset in half. Every rule decides what gets written to `position` and
// `section`, so none of it lives in a view.

import Foundation

/// The fields of a prescription row the structure rules read.
public protocol PlanRowShape: Equatable, Sendable {
    var id: String { get }
    var exerciseId: String { get }
    var section: String? { get }
    var supersetGroup: Int? { get }
}

/// One exercise as the editor lists it: a ramp, or a whole superset.
public struct PlanEntry<Row: PlanRowShape>: Equatable, Sendable {
    /// The first row's id.
    public var key: String
    public var rows: [Row]
    /// Trimmed section name; nil = the main body.
    public var section: String?
    /// 1=A … 4=D, or nil for a plain ramp.
    public var supersetGroup: Int?
    /// Distinct exercises in it: more than one only inside a superset.
    public var exercises: Int
}

/// One part of the day: a named section, or a single unsectioned exercise.
public struct PlanBlock<Row: PlanRowShape>: Equatable, Sendable {
    /// `sec:<name>` or `entry:<key>`.
    public var key: String
    public var section: String?
    public var entries: [PlanEntry<Row>]
}

public enum Sections {
    /// "" and "   " are the main body, same as nil.
    public static func normalizeSection(_ s: String?) -> String? {
        let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// A superset must be one uninterrupted run of at least two distinct
    /// movements. Reports, never rearranges.
    public static func supersetRunIssues<Row: PlanRowShape>(_ rows: [Row]) -> [String] {
        var groups: [Int: (exerciseIds: [String], positions: [Int])] = [:]
        for (position, row) in rows.enumerated() {
            guard let g = row.supersetGroup else { continue }
            groups[g, default: ([], [])].exerciseIds.append(row.exerciseId)
            groups[g, default: ([], [])].positions.append(position)
        }
        return groups.keys.sorted().flatMap { group -> [String] in
            let held = groups[group]!
            let label = "Superset \(letter(group))"
            if Set(held.exerciseIds).count < 2 { return ["\(label) needs two distinct exercises."] }
            let first = held.positions.first!, last = held.positions.last!
            return last - first + 1 == held.positions.count ? [] : ["\(label) must be contiguous in workout order."]
        }
    }

    /// String.fromCharCode(64 + group): 1 is A.
    public static func letter(_ group: Int) -> String {
        UnicodeScalar(64 + group).map { String(Character($0)) } ?? "?"
    }

    private static let sectionOrder: [(rank: Int, match: NSRegularExpression)] = [
        (-1, try! NSRegularExpression(pattern: #"\b(activation|warm[- ]?up|prep|primer|mobility)"#, options: [.caseInsensitive])),
        (1, try! NSRegularExpression(pattern: #"\b(cool[- ]?down|stretch|finisher)"#, options: [.caseInsensitive])),
    ]

    /// −1 before the main body, 0 with it, 1 after it.
    public static func sectionRank(_ section: String?) -> Int {
        guard let section else { return 0 }
        let range = NSRange(section.startIndex..., in: section)
        return sectionOrder.first { $0.match.firstMatch(in: section, range: range) != nil }?.rank ?? 0
    }

    /// Rows to entries: a superset gathered by group, a ramp by adjacency.
    public static func planEntries<Row: PlanRowShape>(_ rows: [Row]) -> [PlanEntry<Row>] {
        var order: [String] = []
        var byUnit: [String: [Row]] = [:]
        var ramp = 0
        var prev: Row?
        for r in rows {
            if r.supersetGroup == nil,
               prev == nil || prev!.supersetGroup != nil || prev!.exerciseId != r.exerciseId {
                ramp += 1
            }
            let unit = r.supersetGroup.map { "ss:\($0)" } ?? "ramp:\(ramp)"
            if byUnit[unit] == nil {
                byUnit[unit] = [r]
                order.append(unit)
            } else {
                byUnit[unit]!.append(r)
            }
            prev = r
        }
        return order.map { unit in
            let held = byUnit[unit]!
            return PlanEntry(
                key: held[0].id,
                rows: held,
                section: normalizeSection(held[0].section),
                supersetGroup: held[0].supersetGroup,
                exercises: Set(held.map(\.exerciseId)).count
            )
        }
    }

    /// The day as ranked parts: a named section is one block, an unsectioned
    /// exercise is a block of its own.
    public static func planBlocks<Row: PlanRowShape>(_ rows: [Row]) -> [PlanBlock<Row>] {
        var blocks: [PlanBlock<Row>] = []
        var byName: [String: Int] = [:]
        for entry in planEntries(rows) {
            guard let name = entry.section else {
                blocks.append(PlanBlock(key: "entry:\(entry.key)", section: nil, entries: [entry]))
                continue
            }
            if let i = byName[name] {
                blocks[i].entries.append(entry)
                continue
            }
            byName[name] = blocks.count
            blocks.append(PlanBlock(key: "sec:\(name)", section: name, entries: [entry]))
        }
        return blocks.enumerated()
            .sorted { x, y in
                let d = sectionRank(x.element.section) - sectionRank(y.element.section)
                return d != 0 ? d < 0 : x.offset < y.offset
            }
            .map(\.element)
    }

    /// Every row in the blocks, in the order they render.
    public static func blockRowIds<Row: PlanRowShape>(_ blocks: [PlanBlock<Row>]) -> [String] {
        blocks.flatMap { $0.entries.flatMap { $0.rows.map(\.id) } }
    }

    /// The row order the day should be stored in.
    public static func canonicalRowIds<Row: PlanRowShape>(_ rows: [Row]) -> [String] {
        blockRowIds(planBlocks(rows))
    }

    public static func entryOf<Row: PlanRowShape>(_ rows: [Row], _ rowId: String) -> PlanEntry<Row>? {
        planEntries(rows).first { $0.rows.contains { $0.id == rowId } }
    }

    /// Every row a section assignment on `rowId` has to carry with it.
    public static func sectionUnit<Row: PlanRowShape>(_ rows: [Row], _ rowId: String) -> [Row] {
        entryOf(rows, rowId)?.rows ?? []
    }

    /// The index range an entry may be dragged within: its own block.
    public static func entryBand<Row: PlanRowShape>(_ blocks: [PlanBlock<Row>], _ key: String) -> (Int, Int)? {
        var start = 0
        for b in blocks {
            if b.entries.contains(where: { $0.key == key }) { return (start, start + b.entries.count - 1) }
            start += b.entries.count
        }
        return nil
    }

    /// The index range a block may move within: the run sharing its rank.
    public static func blockBand<Row: PlanRowShape>(_ blocks: [PlanBlock<Row>], _ key: String) -> (Int, Int)? {
        guard let i = blocks.firstIndex(where: { $0.key == key }) else { return nil }
        let rank = sectionRank(blocks[i].section)
        var lo = i
        while lo > 0, sectionRank(blocks[lo - 1].section) == rank { lo -= 1 }
        var hi = i
        while hi + 1 < blocks.count, sectionRank(blocks[hi + 1].section) == rank { hi += 1 }
        return (lo, hi)
    }

    /// Move a whole part one step within its rank band; nil when it can't.
    public static func moveBlock<Row: PlanRowShape>(_ blocks: [PlanBlock<Row>], _ key: String, _ dir: Int) -> [PlanBlock<Row>]? {
        guard let i = blocks.firstIndex(where: { $0.key == key }), let band = blockBand(blocks, key) else { return nil }
        let j = i + dir
        guard j >= band.0, j <= band.1 else { return nil }
        var next = blocks
        next.swapAt(i, j)
        return next
    }

    /// Move one exercise a step without splitting it or leaving its section;
    /// nil when there is nowhere to go.
    public static func moveEntry<Row: PlanRowShape>(_ blocks: [PlanBlock<Row>], _ entryKey: String, _ dir: Int) -> [PlanBlock<Row>]? {
        guard let bi = blocks.firstIndex(where: { $0.entries.contains { $0.key == entryKey } }) else { return nil }
        let block = blocks[bi]
        if block.entries.count > 1 {
            let ei = block.entries.firstIndex { $0.key == entryKey }!
            let to = ei + dir
            guard to >= 0, to < block.entries.count else { return nil }
            var next = blocks
            let moved = next[bi].entries.remove(at: ei)
            next[bi].entries.insert(moved, at: to)
            return next
        }
        guard let band = blockBand(blocks, block.key) else { return nil }
        let to = bi + dir
        guard to >= band.0, to <= band.1 else { return nil }
        var next = blocks
        let moved = next.remove(at: bi)
        next.insert(moved, at: to)
        return next
    }
}
