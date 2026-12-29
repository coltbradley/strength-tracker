// What the phone may say while the app is closed: one small file the app writes
// when it reads Today, and the widgets and Siri's answers read. Names, plans and
// done marks only. No notes, health, body or place, no token, nothing to write back.
//
// It holds the days ahead, so each day's words come from the plan in it and
// yesterday's are never shown as today's. Past `through` it knows nothing.

import Foundation
import StrengthReads

public struct GlanceSnapshot: Codable, Equatable, Sendable {
    /// A file of any other version is not read. Raise it when a field changes its meaning.
    public static let current = 1

    public private(set) var version = Self.current
    /// Whose it is, so another account's is never shown.
    public var owner: String
    public var savedAt: Date
    /// The first and last day it knows, YYYY-MM-DD, both included.
    public var from: String
    public var through: String
    /// 0 = Sunday ... 6 = Saturday.
    public var weekStartsOn: Int
    public var hasProgram: Bool
    /// Only the days with something on them.
    public var days: [GlanceDay]
    /// The workout open on this phone, and the day it was begun.
    public var open: GlanceOpen?
    /// A long run whose fuel nobody has said yet, by Today's own rule.
    public var fuel: GlanceFuel?

    public init(owner: String, savedAt: Date, from: String, through: String, weekStartsOn: Int, hasProgram: Bool,
                days: [GlanceDay], open: GlanceOpen? = nil, fuel: GlanceFuel? = nil) {
        self.owner = owner
        self.savedAt = savedAt
        self.from = from
        self.through = through
        self.weekStartsOn = weekStartsOn
        self.hasProgram = hasProgram
        self.days = days.filter { $0.day >= from && $0.day <= through && !$0.isEmpty }.sorted { $0.day < $1.day }
        self.open = open
        self.fuel = fuel
    }

    public func day(_ day: String) -> GlanceDay { days.first { $0.day == day } ?? GlanceDay(day: day) }

    /// The same words, whenever they were saved: nothing to draw again.
    public func says(sameAs other: GlanceSnapshot) -> Bool {
        var other = other
        other.savedAt = savedAt
        return self == other
    }

    /// A workout began or ended on this phone. `finished` are the planned days
    /// this phone's own log has the end of.
    public mutating func session(_ open: GlanceOpen?, finished: Set<String>) {
        self.open = open
        for d in days.indices {
            for w in days[d].lifting.indices where finished.contains(days[d].lifting[w].id) && days[d].lifting[w].state != .done {
                days[d].lifting[w].state = .doneOnPhone
            }
        }
    }

    /// One line, and no longer than a name may be.
    static func line(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(80))
    }
}

public struct GlanceOpen: Codable, Equatable, Sendable {
    public var title: String
    public var day: String

    public init(title: String, day: String) {
        self.title = GlanceSnapshot.line(title)
        self.day = day
    }
}

/// Today's question about a long run (`TodayLine.fuel`), and the last day it is asked.
public struct GlanceFuel: Codable, Equatable, Sendable {
    public var ask: String
    public var through: String

    public init?(_ run: FuelRun?) {
        guard let run, let day = Dates.dayNumber(run.localDate) else { return nil }
        ask = run.question
        through = Dates.day(fromNumber: day + 1)
    }
}

public struct GlanceDay: Codable, Equatable, Sendable {
    public var day: String
    public var lifting: [GlanceWorkout]
    public var runs: [GlanceRun]
    /// What a watch or file recorded, by name: "run", "ski". Marks only.
    public var recorded: [String]
    /// The running plan has something on this day that could not be read.
    public var isRunUnread: Bool

    public init(day: String, lifting: [GlanceWorkout] = [], runs: [GlanceRun] = [], recorded: [String] = [], isRunUnread: Bool = false) {
        self.day = day
        self.lifting = lifting
        self.runs = runs
        self.recorded = recorded
        self.isRunUnread = isRunUnread
    }

    var isEmpty: Bool { lifting.isEmpty && runs.isEmpty && recorded.isEmpty && !isRunUnread }
}

public struct GlanceWorkout: Codable, Equatable, Sendable {
    /// Done only when the server has the session's end, or this phone's log does.
    public enum State: String, Codable, Sendable { case planned, done, doneOnPhone, skipped, draft }

    public static let mostLifts = 6

    public var id: String
    public var title: String
    public var state: State
    /// The first of its lifts, and how many there are.
    public var lifts: [GlanceLift]
    public var liftCount: Int

    public init(id: String, title: String, state: State, lifts: [GlanceLift] = []) {
        self.id = id
        self.title = GlanceSnapshot.line(title)
        self.state = state
        self.lifts = Array(lifts.prefix(Self.mostLifts))
        liftCount = lifts.count
    }

    var isDone: Bool { state == .done || state == .doneOnPhone }
}

public struct GlanceLift: Codable, Equatable, Sendable {
    public var name: String
    /// "3×3-5 @ 112.5 kg", in Today's words.
    public var plan: String

    /// `rows`: the lift's rows as Today words them. Its warm-ups are left out
    /// where it has working sets: there is room for one line.
    public init(name: String, rows: [(words: String, isWarmup: Bool)]) {
        let working = rows.filter { !$0.isWarmup }
        self.name = GlanceSnapshot.line(name)
        plan = (working.isEmpty ? rows : working).map(\.words).joined(separator: " · ")
    }
}

public struct GlanceRun: Codable, Equatable, Sendable {
    /// The coach's own.
    public var title: String
    /// "About 50 min".
    public var facts: String?
    /// The app has something to say first, or could not check. Never why.
    public var asksFirst: Bool

    public init(title: String, facts: String?, asksFirst: Bool = false) {
        self.title = GlanceSnapshot.line(title)
        self.facts = facts.map(GlanceSnapshot.line)
        self.asksFirst = asksFirst
    }

    /// Today's runs of a coach's plan. Whether running is held is only known for the day it was asked about.
    public static func today(_ plan: PlanToday) -> [GlanceRun] {
        plan.runs.map { GlanceRun(title: $0.title, facts: $0.facts, asksFirst: plan.hold != nil || plan.holdUnknown != nil) }
    }
}

/// The file. The app writes and deletes it; the widgets only read.
public struct GlanceFile: Sendable {
    public static let group = "group.productions.graphite.strength"
    static let name = "glance.json"

    public let url: URL

    public init(directory: URL) { url = directory.appendingPathComponent(Self.name) }

    #if canImport(Darwin)
    /// The folder the app and its widgets share; nil in a process that does not hold the app group.
    public static var shared: GlanceFile? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map(GlanceFile.init(directory:))
    }
    #endif

    /// nil when there is none, or it is not one this build can read.
    public func read() -> GlanceSnapshot? {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(GlanceSnapshot.self, from: data),
              s.version == GlanceSnapshot.current else { return nil }
        return s
    }

    public func write(_ s: GlanceSnapshot) throws {
        try Self.write(JSONEncoder().encode(s), to: url)
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        // Closed until the phone's first unlock; a Lock Screen widget reads it after that.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try data.write(to: url, options: options)
        #if canImport(Darwin)
        var kept = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try kept.setResourceValues(values)
        #endif
    }

    /// Sign-out and a change of account. Emptied where it cannot be removed.
    public func delete() throws { try Self.delete(url) }

    static func delete(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url) } catch { try Data().write(to: url) }
    }
}
