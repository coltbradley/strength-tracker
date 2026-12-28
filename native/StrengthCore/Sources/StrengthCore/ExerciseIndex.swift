// The exercise library, ready to browse: A to Z, searched with the one matcher
// (Fuzzy), narrowed by muscle and by what it uses, with the lifts like a given
// one from the one ranking (Alternatives). Built once, off the main thread.

public struct ExerciseIndex: Sendable {
    /// What someone asked to see. The filters hold the library's own words.
    public struct Ask: Hashable, Sendable {
        public var query: String
        public var muscle: String?
        public var equipment: String?
        public init(query: String = "", muscle: String? = nil, equipment: String? = nil) {
            self.query = query
            self.muscle = muscle
            self.equipment = equipment
        }
        public var isBlank: Bool { Fuzzy.trimmed(query).isEmpty && muscle == nil && equipment == nil }
    }

    /// A letter's exercises, or everything a search found under no title.
    public struct Group: Equatable, Sendable, Identifiable {
        public var title: String
        public var lifts: [LibraryLift]
        public var id: String { title }
    }

    /// One line of a filter's menu, with how many it leaves beside the other filter.
    public struct Choice: Equatable, Sendable, Identifiable {
        /// The library's own word.
        public var id: String
        public var title: String
        public var count: Int
        /// "Quadriceps (174)".
        public var label: String { "\(title) (\(count))" }
    }

    public struct Found: Equatable, Sendable {
        public var groups: [Group]
        public var count: Int
        public var muscles: [Choice]
        public var equipment: [Choice]
    }

    /// A to Z.
    public let lifts: [LibraryLift]
    /// Everything, for the moment the page opens.
    public let everything: Found
    private let rows: [Row]
    private let place: [String: Int]

    private struct Row: Sendable {
        let lift: LibraryLift
        let name: Fuzzy.Prepared
        let kit: String
        let letter: String
    }

    public init(_ library: [LibraryLift]) {
        let sorted = library.map { (key: $0.name.lowercased(), lift: $0) }
            .sorted { ($0.key, $0.lift.id) < ($1.key, $1.lift.id) }
        rows = sorted.map { key, lift in
            Row(lift: lift, name: Fuzzy.Prepared(name: lift.name), kit: ExerciseWords.kit(lift.equipment), letter: Self.letter(key))
        }
        lifts = rows.map(\.lift)
        place = Dictionary(lifts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        everything = Self.find(Ask(), in: rows)
    }

    public subscript(id: String) -> LibraryLift? { place[id].map { lifts[$0] } }

    public func find(_ ask: Ask) -> Found { ask.isBlank ? everything : Self.find(ask, in: rows) }

    /// The best matches by name alone.
    public func search(_ query: String, limit: Int) -> [LibraryLift] {
        Fuzzy.rank(rows, query, prepared: \.name).prefix(limit).map(\.lift)
    }

    private static func find(_ ask: Ask, in rows: [Row]) -> Found {
        let named = Fuzzy.rank(rows, ask.query, prepared: \.name)
        let ofMuscle = named.filter { row in ask.muscle.map(row.lift.muscles.contains) ?? true }
        let ofKit = named.filter { row in ask.equipment.map { $0 == row.kit } ?? true }
        let shown = ofMuscle.filter { row in ask.equipment.map { $0 == row.kit } ?? true }
        return Found(groups: Fuzzy.trimmed(ask.query).isEmpty ? byLetter(shown) : shown.isEmpty ? [] : [Group(title: "", lifts: shown.map(\.lift))],
                     count: shown.count,
                     muscles: choices(ofKit.flatMap(\.lift.muscles), keeping: ask.muscle, title: ExerciseWords.muscle),
                     equipment: choices(ofMuscle.map(\.kit), keeping: ask.equipment, title: ExerciseWords.equipment, last: ExerciseWords.otherKit))
    }

    private static func byLetter(_ rows: [Row]) -> [Group] {
        var groups: [Group] = []
        for row in rows {
            if groups.last?.title != row.letter { groups.append(Group(title: row.letter, lifts: [])) }
            groups[groups.count - 1].lifts.append(row.lift)
        }
        return groups
    }

    /// The one chosen stays, even at zero: it is what must be undone.
    private static func choices(_ values: [String], keeping chosen: String?, title: (String) -> String, last: String? = nil) -> [Choice] {
        var counts: [String: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        if let chosen, counts[chosen] == nil { counts[chosen] = 0 }
        return counts.map { Choice(id: $0, title: title($0), count: $1) }
            .sorted { a, b in (a.id == last) != (b.id == last) ? b.id == last : a.title < b.title }
    }

    /// A name that starts with no letter goes first, under "#".
    private static func letter(_ key: String) -> String {
        guard let first = key.first, first.isLetter else { return "#" }
        return first.uppercased()
    }

    /// Lifts that train the same thing, the ones done before first (`done`, newest first).
    /// A stretch is like other stretches, a jump like other jumps: the ranking is
    /// about lifting, so it is given only that kind, without its name for it.
    public func similar(to id: String, done: [String] = [], limit: Int = 6) -> [LibraryLift] {
        guard var lift = self[id] else { return [] }
        guard ExerciseWords.kind(lift.category) != nil else {
            return Alternatives.suggest(for: lift, from: lifts, done: done, limit: limit)
        }
        let kind = lift.category
        lift.category = nil
        let alike = lifts.filter { $0.category == kind }.map { x -> LibraryLift in
            var x = x
            x.category = nil
            return x
        }
        return Alternatives.suggest(for: lift, from: alike, done: done, limit: limit).compactMap { self[$0.id] }
    }
}

/// The library's own words, as a person says them.
public enum ExerciseWords {
    /// What "other" and a blank both come to: the library does not say what it uses.
    public static let otherKit = "other"

    static func kit(_ equipment: String?) -> String { equipment ?? otherKit }

    public static func muscle(_ raw: String) -> String { sentence(raw) }

    public static func equipment(_ raw: String) -> String {
        switch raw {
        case "body only": "Body weight"
        case "kettlebells": "Kettlebell"
        case "e-z curl bar": "EZ bar"
        case "foam roll": "Foam roller"
        case otherKit: "Other"
        default: sentence(raw)
        }
    }

    /// What is not lifting says so; nil for a lift.
    static func kind(_ category: String?) -> String? {
        switch category {
        case "stretching": "Stretch"
        case "plyometrics": "Jumps and throws"
        case "cardio": "Cardio"
        default: nil
        }
    }

    /// "Hamstrings · Body weight · Stretch".
    public static func line(_ x: LibraryLift) -> String {
        let kit = x.equipment.flatMap { $0 == otherKit ? nil : equipment($0) }
        return ([x.muscles.first.map(muscle), kit, kind(x.category)] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    /// "Also works glutes, hamstrings", or nil where there is nothing to say.
    public static func alsoWorks(_ x: LibraryLift?, _ secondary: [String]?) -> String? {
        let main = x?.muscles.first
        var seen: Set<String> = []
        let others = ((x?.muscles.dropFirst()).map(Array.init) ?? []) + (secondary ?? [])
        let also = others.filter { $0 != main && seen.insert($0).inserted }
        return also.isEmpty ? nil : "Also works \(also.joined(separator: ", "))"
    }

    /// "174 exercises".
    public static func count(_ n: Int) -> String { n == 1 ? "1 exercise" : "\(n) exercises" }

    /// Why the list is empty.
    public static func nothing(_ ask: ExerciseIndex.Ask) -> String {
        let typed = Fuzzy.trimmed(ask.query)
        let filters = [ask.muscle.map(muscle), ask.equipment.map(equipment)].compactMap { $0 }.joined(separator: " and ")
        if typed.isEmpty { return "Nothing under \(filters)." }
        return filters.isEmpty ? "No exercise matches “\(typed)”." : "No exercise matches “\(typed)” under \(filters)."
    }

    private static func sentence(_ raw: String) -> String { raw.prefix(1).uppercased() + raw.dropFirst() }
}

/// How a movement is done, short first. The library's steps run long, so the
/// short form is each step's first sentence; the whole text is a tap away.
public struct ExerciseSteps: Equatable, Sendable {
    public var whole: [String]
    public var short: [String]
    public var isShortened: Bool { short != whole }

    public init(_ raw: [String]) {
        whole = raw.map(Fuzzy.trimmed).filter { !$0.isEmpty }
        let first = whole.map(Self.firstSentence).filter { !Self.isFiller($0) }
        short = first.isEmpty ? whole : first
    }

    /// Up to a full stop with a capital after it, so "approx. 10" and "2.5" go on.
    static func firstSentence(_ s: String) -> String {
        let c = Array(s)
        for i in c.indices where ".!?".contains(c[i]) {
            var next = i + 1
            while next < c.count, c[next].isWhitespace { next += 1 }
            if next > i + 1, next < c.count, c[next].isUppercase { return String(c[...i]) }
        }
        return s
    }

    /// Says how often, which is the plan's business, and nothing of how.
    static func isFiller(_ s: String) -> Bool {
        let low = s.lowercased()
        return low.hasPrefix("repeat for ") && low.contains("repetitions") || low.hasPrefix("this will be your starting position")
    }
}
