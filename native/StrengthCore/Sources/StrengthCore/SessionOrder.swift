// Today's exercise order on the session screen, ported from
// pwa/src/lib/sessionOrder.ts and held to vectors/sessionOrder.json. A
// session-local choice (never synced, never the plan): the movable unit is one
// exercise, except that a superset or circuit moves as one block; a named
// section is only a heading. No move may join two runs the PLAN kept apart
// (two separate runs of one superset letter, or of one section name), and
// "apart" is always read off the canonical entries, so any move can be undone.

import Foundation

public enum SessionOrder {
    public enum Direction: String, Sendable {
        case up, down
    }

    struct SupersetRunId: Equatable {
        var group: Int
        var id: String
    }

    struct Block<Row: EntryRow> {
        var entries: [ExerciseEntry<Row>]
        var start: Int
        var firstSectionRun: String?
        var lastSectionRun: String?
        var firstSupersetRun: SupersetRunId?
        var lastSupersetRun: SupersetRunId?
    }

    struct Runs {
        var section: [String: String?] = [:]
        var superset: [String: SupersetRunId?] = [:]
    }

    /// `typeof value === "number" && value > 0 ? value : null`
    static func groupNumber<Row>(_ entry: ExerciseEntry<Row>) -> Int? {
        guard let g = entry.brackets.first?.supersetGroup, g > 0 else { return nil }
        return g
    }

    /// `brackets[0]?.section || null`: "" is no section.
    static func sectionName<Row>(_ entry: ExerciseEntry<Row>) -> String? {
        guard let s = entry.brackets.first?.section, !s.isEmpty else { return nil }
        return s
    }

    /// A ramp whose brackets disagree about their section: no reordering at
    /// all (`?? null` keeps "" distinct from null, as the TypeScript does).
    static func hasMixedSectionRamp<Row>(_ entries: [ExerciseEntry<Row>]) -> Bool {
        // Code units, as a JavaScript Set compares strings (Swift's String ==
        // would merge canonically equivalent spellings).
        entries.contains { Set($0.brackets.map { $0.section.map { Array($0.utf16) } }).count > 1 }
    }

    static func runsFor<Row>(_ canonical: [ExerciseEntry<Row>]) -> Runs {
        var runs = Runs()
        var sectionRun = -1
        var previousSection: String?
        var supersetRun = -1
        var previousGroup: Int?
        for entry in canonical {
            let name = sectionName(entry)
            if !jsOptionalEquals(name, previousSection) { sectionRun += 1 }
            runs.section[entry.key] = .some(name.map { "\(sectionRun):\($0)" })
            previousSection = name

            let group = groupNumber(entry)
            if group != previousGroup { supersetRun += 1 }
            runs.superset[entry.key] = .some(group.map { SupersetRunId(group: $0, id: "\(supersetRun):\($0)") })
            previousGroup = group
        }
        return runs
    }

    static func blocksFor<Row>(_ order: [ExerciseEntry<Row>], _ runs: Runs) -> [Block<Row>] {
        var blocks: [Block<Row>] = []
        for (index, entry) in order.enumerated() {
            let section = runs.section[entry.key] ?? nil
            let superset = runs.superset[entry.key] ?? nil
            if let last = blocks.last, let superset, let lastSuperset = last.lastSupersetRun, lastSuperset.id == superset.id {
                blocks[blocks.count - 1].entries.append(entry)
                blocks[blocks.count - 1].lastSectionRun = section
                blocks[blocks.count - 1].lastSupersetRun = superset
                continue
            }
            blocks.append(Block(entries: [entry], start: index, firstSectionRun: section, lastSectionRun: section,
                                firstSupersetRun: superset, lastSupersetRun: superset))
        }
        return blocks
    }

    /// The text after the first ":" (`slice(indexOf(":") + 1)`).
    static func runName(_ run: String) -> Substring {
        run.firstIndex(of: ":").map { run[run.index(after: $0)...] } ?? run[...]
    }

    static func createsNewAdjacency<Row>(_ left: Block<Row>, _ right: Block<Row>) -> Bool {
        if let l = left.lastSupersetRun, let r = right.firstSupersetRun, l.group == r.group, l.id != r.id { return true }
        if let l = left.lastSectionRun, let r = right.firstSectionRun, !jsStringEquals(l, r),
           jsStringEquals(String(runName(l)), String(runName(r))) { return true }
        return false
    }

    /// `a === b` for string-or-null.
    static func jsOptionalEquals(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): jsStringEquals(a, b)
        default: false
        }
    }

    static func safeOrder<Row>(_ blocks: [Block<Row>]) -> Bool {
        guard blocks.count > 1 else { return true }
        return !(1..<blocks.count).contains { createsNewAdjacency(blocks[$0 - 1], blocks[$0]) }
    }

    /// Restore a saved key sequence at whole-block boundaries. Unknown and
    /// duplicate keys are ignored; entries the saved sequence omits keep their
    /// canonical order after the saved ones. An order that would join two
    /// separate runs falls back to canonical.
    public static func reconcileEntryOrder<Row>(_ entries: [ExerciseEntry<Row>], _ savedKeys: [String]) -> [ExerciseEntry<Row>] {
        if hasMixedSectionRamp(entries) { return entries }
        let blocks = blocksFor(entries, runsFor(entries))
        var ranks: [String: Double] = [:]
        for key in savedKeys where ranks[key] == nil { ranks[key] = Double(ranks.count) }
        func rank(_ block: Block<Row>) -> Double {
            block.entries.map { ranks[$0.key] ?? .infinity }.min() ?? .infinity
        }
        let ordered = blocks.sorted { l, r in
            let a = rank(l), b = rank(r)
            return a != b ? a < b : l.start < r.start
        }
        return (safeOrder(ordered) ? ordered : blocks).flatMap(\.entries)
    }

    /// The legal insertion index for an arrow move, or nil at a boundary or
    /// when the move would join two originally separate runs.
    public static func sessionEntryMoveIndex<Row>(
        _ entries: [ExerciseEntry<Row>], _ key: String, _ direction: Direction, _ currentKeys: [String]? = nil
    ) -> Int? {
        if hasMixedSectionRamp(entries) { return nil }
        let current = reconcileEntryOrder(entries, currentKeys ?? entries.map(\.key))
        let blocks = blocksFor(current, runsFor(entries))
        guard let sourceIndex = blocks.firstIndex(where: { $0.entries.contains { $0.key == key } }) else { return nil }
        let destination = sourceIndex + (direction == .up ? -1 : 1)
        guard destination >= 0 && destination < blocks.count else { return nil }
        let source = blocks[sourceIndex]
        let target = blocks[destination]
        var next = blocks
        next.remove(at: sourceIndex)
        next.insert(source, at: destination)
        guard safeOrder(next) else { return nil }
        return direction == .up ? target.start : target.start - source.entries.count + target.entries.count
    }

    /// Move the block containing `key` to an insertion index in the resulting
    /// list, snapped to a block boundary (nearer side; a tie stays before).
    /// A layout that would join two separate runs leaves the order as it is.
    public static func moveSessionEntry<Row>(
        _ entries: [ExerciseEntry<Row>], _ key: String, _ toIndex: Double, _ currentKeys: [String]? = nil
    ) -> [ExerciseEntry<Row>] {
        if hasMixedSectionRamp(entries) { return entries }
        let current = reconcileEntryOrder(entries, currentKeys ?? entries.map(\.key))
        let blocks = blocksFor(current, runsFor(entries))
        guard let sourceIndex = blocks.firstIndex(where: { $0.entries.contains { $0.key == key } }) else { return current }
        let source = blocks[sourceIndex]
        var remaining = blocks
        remaining.remove(at: sourceIndex)
        let remainingCount = Double(remaining.reduce(0) { $0 + $1.entries.count })
        let requested = JSNumber.min(remainingCount, JSNumber.max(0, toIndex.rounded(.towardZero)))
        var insertionBlock = 0
        var insertionIndex = 0.0
        while insertionBlock < remaining.count {
            let nextBoundary = insertionIndex + Double(remaining[insertionBlock].entries.count)
            if requested < nextBoundary {
                if requested - insertionIndex > nextBoundary - requested { insertionBlock += 1 }
                break
            }
            insertionIndex = nextBoundary
            insertionBlock += 1
        }
        var candidate = remaining
        candidate.insert(source, at: insertionBlock)
        guard safeOrder(candidate) else { return current }
        return candidate.flatMap(\.entries)
    }

    /// The movable units in the order shown: one exercise, or a whole
    /// superset, never a piece of one.
    public static func orderedEntryBlocks<Row>(
        _ entries: [ExerciseEntry<Row>], _ currentKeys: [String]? = nil
    ) -> [[ExerciseEntry<Row>]] {
        let current = reconcileEntryOrder(entries, currentKeys ?? entries.map(\.key))
        return blocksFor(current, runsFor(entries)).map(\.entries)
    }

    /// The insertion index (into the list WITHOUT the moved block) that puts
    /// block `fromBlock` where block `toBlock` sits now. `moveSessionEntry`
    /// still has the last word.
    public static func blockMoveIndex<T>(_ blocks: [[T]], _ fromBlock: Int, _ toBlock: Int) -> Int {
        let rest = blocks.enumerated().filter { $0.offset != fromBlock }.map(\.element)
        let clamped = Swift.max(0, Swift.min(rest.count, toBlock))
        return rest.prefix(clamped).reduce(0) { $0 + $1.count }
    }
}
