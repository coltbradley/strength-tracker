// "The rack is taken": what else trains the same thing. A short list from the
// library the phone already holds: the same main muscle and the same kind of
// movement, what the person has done before first. It suggests and never
// decides; the search under it finds everything else.

/// A library lift as the suggestions read it. Anything the library does not
/// say is nil, and nil never rules a lift out by itself.
public struct LibraryLift: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var equipment: String?
    public var muscles: [String]
    /// compound / isolation
    public var mechanic: String?
    /// push / pull / static
    public var force: String?
    public var category: String?
    public var level: String?

    public init(id: String, name: String, equipment: String? = nil, muscles: [String] = [], mechanic: String? = nil,
                force: String? = nil, category: String? = nil, level: String? = nil) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.muscles = muscles
        self.mechanic = mechanic
        self.force = force
        self.category = category
        self.level = level
    }
}

/// Whether a lift can take another's place in today's workout.
public enum SwapChoice: Equatable, Sendable {
    case open
    /// Already its own exercise today: it cannot also be the stand-in.
    case inWorkout
    /// The lift being replaced.
    case current

    /// - goingBackTo: the planned lift, while its stand-in has no sets: picking it takes the swap back.
    public static func of(_ id: String, replacing current: String, goingBackTo planned: String?, workout: Set<String>) -> SwapChoice {
        if id == current { return .current }
        return id != planned && workout.contains(id) ? .inWorkout : .open
    }

    /// Beside a lift that cannot be picked.
    public static let hereAlready = "Already in this workout"

    /// Why `name` was not swapped in; nil when it can be.
    public func refusal(_ name: String) -> String? {
        switch self {
        case .open: nil
        case .inWorkout: "\(name) is already in this workout."
        case .current: "\(name) is the exercise you are replacing."
        }
    }
}

public enum Alternatives {
    /// - done: the lifts this person has logged, newest first.
    /// - excluding: what the session already holds.
    /// Empty when the library does not say what `planned` trains.
    public static func suggest(for planned: LibraryLift, from library: [LibraryLift], done: [String] = [],
                               excluding: Set<String> = [], limit: Int = 6) -> [LibraryLift] {
        guard !planned.muscles.isEmpty else { return [] }
        let muscles = Set(planned.muscles)
        let near = library.filter { x in
            x.id != planned.id && !excluding.contains(x.id) && !muscles.isDisjoint(with: x.muscles)
                && isLifting(x) && isTimedAlike(planned, x)
        }
        let alike = near.filter { same(planned.mechanic, $0.mechanic) && same(planned.force, $0.force) }
        let place = Dictionary(done.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        // Same muscle, but another movement, only when there is little else.
        let pool = alike.count >= 3 ? alike : alike + near.filter { x in !alike.contains { $0.id == x.id } }
        let order = pool.enumerated().map { (offset: $0, lift: $1, done: place[$1.id], score: closeness(planned, $1)) }
        return order.sorted { a, b in
            switch (a.done, b.done) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.score != b.score ? a.score > b.score : a.offset < b.offset
            }
        }.prefix(limit).map(\.lift)
    }

    private static func same(_ a: String?, _ b: String?) -> Bool { a == nil || b == nil || a == b }

    private static func isLifting(_ x: LibraryLift) -> Bool {
        !["stretching", "cardio", "plyometrics"].contains(x.category ?? "")
    }

    /// A hold stands in for a hold, never for a lift.
    private static func isTimedAlike(_ a: LibraryLift, _ b: LibraryLift) -> Bool {
        (a.force == "static") == (b.force == "static")
    }

    /// How ready a stand-in it is: the plainest version of the same movement,
    /// on other kit, because the usual reason is that this kit is taken.
    static func closeness(_ planned: LibraryLift, _ x: LibraryLift) -> Int {
        var n = 0
        let words = movement(planned.name), theirs = movement(x.name)
        if !words.isDisjoint(with: theirs) { n += 3 }
        switch x.equipment {
        case "machine", "dumbbell", "cable", "barbell": n += 2
        case "body only", "kettlebells": n += 1
        default: break
        }
        if x.equipment != planned.equipment { n += 2 }
        if x.category == "strength" { n += 1 }
        if x.level == "beginner" { n += 1 }
        if x.level == "expert" { n -= 3 }
        // "Leg Press" before "Smith Machine Single Leg Split Squat".
        n -= max(0, x.name.split(separator: " ").count - 3)
        return n
    }

    /// The words that name a movement, so a squat brings squats first.
    private static let movements: Set<String> = [
        "squat", "deadlift", "press", "row", "curl", "lunge", "raise", "fly", "flye", "pulldown", "pullup", "chin", "thrust",
        "extension", "pushdown", "bridge", "shrug", "dip", "plank", "pull", "crunch", "kickback", "pullover", "rollout",
    ]

    static func movement(_ name: String) -> Set<String> {
        Set(name.lowercased().split { !$0.isLetter }.map { w -> String in
            let s = String(w)
            if movements.contains(s) { return s }
            return s.hasSuffix("s") ? String(s.dropLast()) : s
        }).intersection(movements)
    }
}
