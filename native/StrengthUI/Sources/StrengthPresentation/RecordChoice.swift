// Which part of the record is in the list: a side, then one or two things of
// it, and a stretch of time. Every choice but the side is a chip that a tap takes away.

import Foundation
import StrengthReads

public struct RecordChoice: Equatable, Hashable, Sendable {
    public enum Side: String, CaseIterable, Identifiable, Sendable {
        case all = "All", strength = "Strength", endurance = "Endurance"
        public var id: String { rawValue }
    }

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case runs = "Runs", ski = "Ski", foot = "Hikes and walks", other = "Other"
        public var id: String { rawValue }

        static func of(_ sport: String) -> Kind {
            sport == "ski" ? .ski : Sport.isRun(sport) ? .runs : Sport.isOnFoot(sport) ? .foot : .other
        }
    }

    /// What a run was on, where the watch says so.
    public enum Ground: String, CaseIterable, Identifiable, Sendable {
        case trail = "trail_run", track, treadmill = "treadmill_run"
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .trail: "Trail"
            case .track: "Track"
            case .treadmill: "Treadmill"
            }
        }
    }

    public struct Lift: Equatable, Hashable, Sendable {
        public var id: String
        public var name: String
        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public enum Span: Equatable, Hashable, Sendable {
        case thisMonth, lastThreeMonths, year(Int)

        public func title(today: String) -> String {
            switch self {
            case .thisMonth: "This month"
            case .lastThreeMonths: "Last 3 months"
            case .year(let y): today.hasPrefix(String(format: "%04d", y)) ? "This year" : String(y)
            }
        }

        /// Its days, since 1970.
        func days(today: Int) -> ClosedRange<Int> {
            let now = Dates.civil(today)
            func number(_ y: Int, _ m: Int, _ d: Int) -> Int? { Dates.dayNumber(String(format: "%04d-%02d-%02d", y, m, d)) }
            switch self {
            case .thisMonth: return (today - now.day + 1)...today
            case .lastThreeMonths:
                let (y, m) = now.month > 3 ? (now.year, now.month - 3) : (now.year - 1, now.month + 9)
                // The same date three months ago, or that month's last.
                let first = stride(from: now.day, to: now.day - 4, by: -1).lazy.compactMap { number(y, m, $0) }.first
                return (first ?? today - 91)...today
            case .year(let y):
                let first = number(y, 1, 1) ?? today
                return first...max(first, (number(y + 1, 1, 1) ?? today + 1) - 1)
            }
        }
    }

    /// One of the choices, to take it away.
    public enum Part: String, Sendable { case kind, ground, lift, workout, span }

    public struct Chip: Equatable, Sendable, Identifiable {
        public var part: Part
        public var title: String
        public var id: Part { part }
    }

    public private(set) var side = Side.all
    public private(set) var kind: Kind?
    public private(set) var ground: Ground?
    public private(set) var lift: Lift?
    /// A planned day's name: "Upper A".
    public private(set) var workout: String?
    public var span: Span?

    public init() {}

    /// Another side keeps the time, which both have, and nothing else.
    public mutating func show(_ side: Side) {
        guard side != self.side else { return }
        let span = span
        self = RecordChoice()
        self.side = side
        self.span = span
    }

    public mutating func choose(_ kind: Kind) {
        show(.endurance)
        self.kind = kind
        if kind != .runs { ground = nil }
    }

    public mutating func choose(_ ground: Ground) {
        choose(.runs)
        self.ground = ground
    }

    public mutating func choose(_ lift: Lift) {
        show(.strength)
        self.lift = lift
    }

    public mutating func choose(workout: String) {
        show(.strength)
        self.workout = workout
    }

    public mutating func remove(_ part: Part) {
        switch part {
        case .kind: (kind, ground) = (nil, nil)
        case .ground: ground = nil
        case .lift: lift = nil
        case .workout: workout = nil
        case .span: span = nil
        }
    }

    /// Everything but the side.
    public mutating func clear() {
        let side = side
        self = RecordChoice()
        self.side = side
    }

    public func chips(today: String) -> [Chip] {
        let all: [(Part, String?)] = [(.kind, kind?.rawValue), (.ground, ground?.title), (.lift, lift?.name), (.workout, workout), (.span, span?.title(today: today))]
        return all.compactMap { part, title in title.map { Chip(part: part, title: $0) } }
    }

    /// Totals of every run stand over all of them, and not over a part.
    public var hasEveryRun: Bool { side == .endurance && (kind == nil || kind == .runs) && ground == nil && span == nil }

    public var isNarrowed: Bool { kind != nil || ground != nil || lift != nil || workout != nil || span != nil }
}
