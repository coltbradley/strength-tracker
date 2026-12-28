// "How did that go against last time?", one lift at a time: its best set beside
// the best set of the last session it can be read against, in plain words.
// Facts read off the sets, never an estimate and never a score. A rating, or
// the lack of one, is not read here: absence is never "easy" (docs/rules/record.md).

import Foundation
import StrengthCore

/// What is known of one lift's earlier sessions.
public struct LiftPast: Equatable, Sendable {
    /// Its live sets, every session's, any order.
    public var sets: [RecordSet]
    /// Not all of it: there are older sets than these, or this is a saved copy.
    public var isPartial: Bool
    /// The oldest session here may be cut off in the middle.
    public var isCutOff: Bool

    public init(sets: [RecordSet], isPartial: Bool = false, isCutOff: Bool = false) {
        self.sets = sets
        self.isPartial = isPartial
        self.isCutOff = isCutOff
    }
}

public struct LastTime: Equatable, Sendable {
    /// "+2.5 kg at the same reps", "One more rep", "Same as last time", "First time".
    /// nil when the two were not done or written the same way, so only `detail` speaks.
    public var headline: String?
    /// "Last time, Tue 15 Dec · 110 kg × 5, 5, 4".
    public var detail: String?
    /// Where today stands on a short line whose middle is last time, -1 to 1:
    /// the load, or where that is the same the reps or seconds. nil: not drawn.
    public var offset: Double?
    /// What the workout's one line counts it as (`summary`). nil: not compared.
    public var way: Way?

    public init(headline: String?, detail: String? = nil, offset: Double? = nil, way: Way? = nil) {
        self.headline = headline
        self.detail = detail
        self.offset = offset
        self.way = way
    }

    /// Where a lift stands beside its last time, in the order the line says it.
    /// More of one thing for less of another is neither up nor lower.
    public enum Way: Int, CaseIterable, Sendable {
        case up, same, heavierForFewer, heavierForShorter, lighterForMore, lighterForLonger, lower, first
    }

    public enum Answer: Equatable, Sendable {
        case against(LastTime)
        /// No earlier work could be read, which is not the same as there being none.
        case unknown
        /// Only warm-ups or ticks: there is nothing to compare.
        case nothing

        public var lastTime: LastTime? { if case .against(let last) = self { last } else { nil } }
    }

    /// `done` is this session's sets of the lift. `sameWorkout`: the sessions
    /// of the same day of the plan; the newest of them is the one to read
    /// against, else the newest that has the lift at all.
    public static func read(_ done: [RecordSet], past: LiftPast?, sameWorkout: Set<String>, isHandHeld: Bool,
                            unit: LoadUnit, today: String, timeZone: TimeZone) -> Answer {
        let now = work(done)
        guard let began = done.map(\.at).min(), let best = best(now) else { return .nothing }
        guard let past else { return .unknown }
        let ids = Set(done.map(\.sessionId))
        var earlier = Dictionary(grouping: past.sets.filter { !ids.contains($0.sessionId) }, by: \.sessionId).values
            .map { $0.sorted { $0.at < $1.at } }
            .filter { $0[$0.count - 1].at < began }
            .sorted { $0[0].at > $1[0].at }
        let isComplete = !past.isPartial && !past.isCutOff
        if past.isCutOff, !earlier.isEmpty { earlier.removeLast() }
        let worked = earlier.filter { Self.best(work($0)) != nil }
        guard let newest = worked.first else {
            guard isComplete else { return .unknown }
            return .against(LastTime(headline: earlier.isEmpty ? "First time" : "First working sets", way: .first))
        }
        let chosen = worked.first { sameWorkout.contains($0[0].sessionId) } ?? newest
        let before = work(chosen)
        guard let old = Self.best(before) else { return .unknown }

        let day = Dates.day(Dates.localDate(chosen[0].at, timeZone), today: today)
        // "Last time" is only said of the newest; the same workout may be further back.
        let isNewest = chosen[0].sessionId == newest[0].sessionId
        let which = isNewest ? "Last time" : "Same workout"
        let detail = "\(which), \(day) · \(SetWords.many(before.map(\.set), unit))"
        guard isAlike(best.set, old.set, isHandHeld) else { return .against(LastTime(headline: nil, detail: detail)) }
        return .against(LastTime(headline: words(now, before, best.set, old.set, unit) ?? (isNewest ? "Same as last time" : "Same as that day"),
                                 detail: detail, offset: offset(best.set, old.set), way: way(now, before, best.set, old.set)))
    }

    /// What the page says once, where some lifts' last time could not be read.
    public static func unknown(_ count: Int, of lifts: Int) -> String? {
        guard count > 0 else { return nil }
        return count == lifts ? "Last time could not be read, so nothing is compared." : "Last time could not be read for some lifts."
    }

    // MARK: The whole workout

    /// "3 lifts up on last time, 1 the same · 1 new best": counts of the lifts
    /// below it, each lift once, never a score and never what to make of it. A
    /// lift that was not compared is left out. nil where there is nothing to say:
    /// a workout of only first times has no last time.
    /// `answers` and `bests` by lift, the bests as `Bests.standing` gives them.
    public static func summary(_ answers: [String: Answer], bests: [String: [Int]]) -> String? {
        let ways = Dictionary(grouping: answers.values.compactMap(\.lastTime?.way), by: { $0 }).mapValues(\.count)
        var parts: [String] = []
        if ways.contains(where: { $0.key != .first }) {
            for way in Way.allCases {
                guard let n = ways[way] else { continue }
                // Only the first of them names what is counted, and against what.
                parts.append(parts.isEmpty ? "\(n) lift\(n == 1 ? "" : "s") \(lead(way))" : "\(n) \(rest(way))")
            }
        }
        // Said apart: a lift with a new best is mostly one of those already counted.
        let best = bests.values.filter { !$0.isEmpty }.count
        let said = [parts.isEmpty ? nil : parts.joined(separator: ", "), best == 0 ? nil : "\(best) new best\(best == 1 ? "" : "s")"]
        let all = said.compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }

    private static func lead(_ way: Way) -> String {
        switch way {
        case .up: "up on last time"
        case .same: "the same as last time"
        case .lower: "lower than last time"
        case .heavierForFewer, .heavierForShorter, .lighterForMore, .lighterForLonger: "\(rest(way)) than last time"
        case .first: rest(way)
        }
    }

    private static func rest(_ way: Way) -> String {
        switch way {
        case .up: "up"
        case .same: "the same"
        case .heavierForFewer: "heavier for fewer reps"
        case .heavierForShorter: "heavier for less time"
        case .lighterForMore: "lighter for more reps"
        case .lighterForLonger: "lighter for more time"
        case .lower: "lower"
        case .first: "for the first time"
        }
    }

    // MARK: The parts

    /// By the best set, as the lift's own headline leads. As many sets at one
    /// load are told apart by all their reps, as it does too; fewer sets are
    /// often the plan's, so on their own they are never lower.
    static func way(_ now: [RecordSet], _ before: [RecordSet], _ best: WrittenSet, _ old: WrittenSet) -> Way {
        let load = isSameLoad(best, old) ? 0 : best.kg > old.kg ? 1 : -1
        var more = count(best) - count(old)
        if load == 0, more == 0, now.count == before.count, (now + before).allSatisfy({ isSameLoad($0.set, best) }) {
            more = now.reduce(0) { $0 + count($1.set) } - before.reduce(0) { $0 + count($1.set) }
        }
        switch (load, more.signum()) {
        case (0, 0): return .same
        case (1, -1): return best.seconds == nil ? .heavierForFewer : .heavierForShorter
        case (-1, 1): return best.seconds == nil ? .lighterForMore : .lighterForLonger
        default: return load + more.signum() > 0 ? .up : .lower
        }
    }

    /// What was lifted, held or counted: not a warm-up, not a tick.
    static func work(_ sets: [RecordSet]) -> [RecordSet] {
        sets.filter { $0.type != .warmup && ($0.set.reps > 0 || $0.set.seconds != nil) }
    }

    static func count(_ s: WrittenSet) -> Int { s.seconds ?? s.reps }

    static func isSameLoad(_ a: WrittenSet, _ b: WrittenSet) -> Bool { abs(a.kg - b.kg) <= Bests.sameKg }

    /// The heaviest set, and of those the one with the most reps. A back-off
    /// speaks only where there is no working set.
    static func best(_ sets: [RecordSet]) -> RecordSet? {
        let working = sets.filter { $0.type == .working }
        let from = working.isEmpty ? sets : working
        guard let heaviest = from.map(\.set.kg).max() else { return nil }
        return from.filter { heaviest - $0.set.kg <= Bests.sameKg }.max { count($0.set) < count($1.set) }
    }

    /// Both held or both counted, and both known to be the whole load: where a
    /// load is held in the hands and nobody wrote down which number it was, a
    /// difference may be only that (docs/rules/loads.md, "load_kg").
    static func isAlike(_ a: WrittenSet, _ b: WrittenSet, _ isHandHeld: Bool) -> Bool {
        guard (a.seconds == nil) == (b.seconds == nil) else { return false }
        let isUnclear = (a.entry == nil && a.kg > 0) || (b.entry == nil && b.kg > 0)
        return !(isUnclear && isHandHeld)
    }

    /// nil when nothing changed.
    static func words(_ now: [RecordSet], _ before: [RecordSet], _ best: WrittenSet, _ old: WrittenSet, _ unit: LoadUnit) -> String? {
        let more = count(best) - count(old), sets = now.count - before.count
        let isTimed = best.seconds != nil
        var parts: [String] = []
        if !isSameLoad(best, old) {
            let load = change(best, old, unit)
            parts.append(more == 0 ? "\(load) \(isTimed ? "for the same time" : "at the same reps")" : load)
        }
        if more != 0 { parts.append(isTimed ? "\(abs(more)) s \(more > 0 ? "longer" : "shorter")" : counted(more, "rep")) }
        if sets != 0 { parts.append(counted(sets, "set")) }
        if parts.isEmpty {
            // The best sets are equal, and as many sets: the others may not be.
            let inAll = now.reduce(0) { $0 + count($1.set) } - before.reduce(0) { $0 + count($1.set) }
            let isOneLoad = (now + before).allSatisfy { isSameLoad($0.set, best) }
            if !isOneLoad, !isSameWork(now, before) { return "Same best set" }
            guard inAll != 0 else { return nil }
            parts = [(isTimed ? "\(abs(inAll)) s \(inAll > 0 ? "longer" : "shorter")" : counted(inAll, "rep")) + " in all"]
        }
        let all = parts.joined(separator: ", ")
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    static func isSameWork(_ a: [RecordSet], _ b: [RecordSet]) -> Bool {
        func inOrder(_ s: [RecordSet]) -> [WrittenSet] { s.map(\.set).sorted { ($0.kg, count($0)) < ($1.kg, count($1)) } }
        return zip(inOrder(a), inOrder(b)).allSatisfy { isSameLoad($0, $1) && count($0) == count($1) }
    }

    /// "+2.5 kg", "−5 lb each": one hand's where both were written so.
    static func change(_ a: WrittenSet, _ b: WrittenSet, _ unit: LoadUnit) -> String {
        let isEach = a.entry == LoadEntryMode.perSide.rawValue && b.entry == LoadEntryMode.perSide.rawValue
        let kg = (a.kg - b.kg) / (isEach ? 2 : 1)
        return "\(kg > 0 ? "+" : "−")\(DisplayLoad.formatLoadWithUnit(abs(kg), unit))\(isEach ? " each" : "")"
    }

    /// "one more rep", "2 sets fewer".
    static func counted(_ n: Int, _ what: String) -> String {
        let size = abs(n) == 1 ? "one" : "\(abs(n))", plural = abs(n) == 1 ? "" : "s"
        return n > 0 ? "\(size) more \(what)\(plural)" : "\(size) \(what)\(plural) fewer"
    }

    /// A tenth more load is the whole way, and so are five reps or half the time again.
    static func offset(_ a: WrittenSet, _ b: WrittenSet) -> Double {
        let way: Double
        if !isSameLoad(a, b) {
            way = b.kg > 0 ? (a.kg - b.kg) / b.kg * 10 : 1
        } else if a.seconds != nil {
            way = Double(count(a) - count(b)) / Double(max(count(b), 1)) * 2
        } else {
            way = Double(count(a) - count(b)) / 5
        }
        guard way != 0 else { return 0 }
        // A small step is still seen to be one.
        return way > 0 ? min(1, max(0.2, way)) : max(-1, min(-0.2, way))
    }
}
