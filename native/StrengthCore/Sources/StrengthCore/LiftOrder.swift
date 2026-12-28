// Changing the order of what is left of a workout (the rack is taken). What
// may stand beside what is SessionOrder's, the port of sessionOrder.ts; this
// adds the two things the phone does with it: a lift that is done keeps its
// place while the others change around it, and one tap puts a lift off.
// Everything here is about the order shown today. The plan is never touched.

public struct LiftOrder<Row: EntryRow> {
    /// What moves as one: an exercise with its whole ramp, or a whole superset.
    public let units: [[ExerciseEntry<Row>]]
    /// Everything in the unit is done or skipped, so it stays where it is.
    public let isDone: [Bool]
    private let blocks: [SessionOrder.Block<Row>]
    private let isFixed: Bool

    /// `planned` is the workout as the plan has it, `shown` the keys in today's order.
    public init(_ planned: [ExerciseEntry<Row>], shown: [String], finished: Set<String>) {
        blocks = SessionOrder.blocksFor(SessionOrder.reconcileEntryOrder(planned, shown), SessionOrder.runsFor(planned))
        units = blocks.map(\.entries)
        isDone = units.map { $0.allSatisfy { finished.contains($0.key) } }
        isFixed = SessionOrder.hasMixedSectionRamp(planned)
    }

    /// The units that are not done, as places in `units`.
    private var open: [Int] { units.indices.filter { !isDone[$0] } }

    public var canReorder: Bool { !isFixed && open.count > 1 }

    /// The unit the workout is at: the first with work left.
    public var current: [String]? { open.first.map(keys) }

    private func keys(_ unit: Int) -> [String] { units[unit].map(\.key) }
    private func unit(of key: String) -> Int? { units.firstIndex { $0.contains { $0.key == key } } }

    /// All the keys with the open units in the order `next`, or nil where that
    /// changes nothing or would join two runs the plan kept apart.
    private func arranged(_ next: [Int]) -> [String]? {
        guard !isFixed, next != open else { return nil }
        var order = Array(units.indices)
        for (place, unit) in zip(open, next) { order[place] = unit }
        guard SessionOrder.safeOrder(order.map { blocks[$0] }) else { return nil }
        return order.flatMap(keys)
    }

    /// The open units with the one at `from` taken to `to` (both among the open ones).
    private func moving(_ from: Int, to: Int) -> [Int] {
        var next = open
        next.insert(next.remove(at: from), at: to)
        return next
    }

    /// Dragged: the unit at `from` dropped where the one at `to` stands. On a
    /// done lift it lands beside it. nil: the order stays as it is.
    public func moved(from: Int, to: Int) -> [String]? {
        guard let mine = open.firstIndex(of: from) else { return nil }
        let place = to > from ? open.lastIndex { $0 <= to } : open.firstIndex { $0 >= to }
        return place.flatMap { arranged(moving(mine, to: $0)) }
    }

    /// One place up or down among what is left: the nearest one it may stand
    /// in, so what a drag can do the arrows can do too.
    public func moved(_ key: String, _ direction: SessionOrder.Direction) -> [String]? {
        guard let mine = unit(of: key).flatMap(open.firstIndex) else { return nil }
        let places = direction == .up ? Array((0..<mine).reversed()) : Array(open.indices.dropFirst(mine + 1))
        return places.lazy.compactMap { arranged(moving(mine, to: $0)) }.first
    }

    /// What "Do later" comes to.
    public struct PutOff: Equatable, Sendable {
        /// Today's order from here.
        public var keys: [String]
        /// The first key of the unit to do now.
        public var next: String
        /// Everything put off since the last set, by first key.
        public var later: Set<String>
    }

    /// Put off the unit holding `key`: the next lift is brought ahead of it, so
    /// it comes round again right after. Lifts put off just before (`later`)
    /// are passed over, or two taken racks would only change places.
    public func puttingOff(_ key: String, later: Set<String>) -> PutOff? {
        guard !isFixed, let mine = unit(of: key).flatMap(open.firstIndex), open.count > 1 else { return nil }
        let name = units[open[mine]][0].key
        let after = Array(open.indices.dropFirst(mine + 1)), before = Array(open.indices.prefix(mine))
        func first(_ at: Int) -> String { units[open[at]][0].key }
        func pick(_ allowed: (Int) -> Bool, _ later: Set<String>) -> PutOff? {
            for at in after where allowed(at) {
                if let keys = arranged(moving(at, to: mine)) { return PutOff(keys: keys, next: first(at), later: later) }
            }
            // Already ahead of it: nothing has to move.
            guard let at = before.first(where: allowed) else { return nil }
            return PutOff(keys: units.indices.flatMap(keys), next: first(at), later: later)
        }
        // Once everything has been put off, it starts over.
        return pick({ !later.contains(first($0)) }, later.union([name])) ?? pick({ _ in true }, [name])
    }
}

extension SessionOrder {
    /// A saved order with the stand-ins it does not know yet, each right after
    /// what it follows in the workout: it takes the turn of the lift it
    /// replaced, wherever that is today. Anything else new goes last.
    public static func placing(_ standIns: Set<String>, in saved: [String], planned: [String]) -> [String] {
        var out = saved
        for (i, key) in planned.enumerated() where i > 0 && standIns.contains(key) && !out.contains(key) {
            if let at = out.firstIndex(of: planned[i - 1]) { out.insert(key, at: at + 1) }
        }
        return out
    }
}

extension SessionWords {
    /// "Romanian Deadlift and Face Pull".
    public static func together(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// Said when a lift has moved: "Face Pull, now 2 of 5".
    public static func moved(_ names: [String], to place: Int, of count: Int) -> String {
        "\(together(names)), now \(place) of \(count)"
    }

    /// Said when a lift is put off: "Bench Press now, Back Squat later".
    public static func putOff(_ names: [String], now next: [String]) -> String {
        "\(together(next)) now, \(together(names)) later"
    }
}
