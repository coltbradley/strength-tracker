// What a check-in gives back: the energy of the last 14 days, a dot each, and
// one true line after saving. Counts only: never a score, a mean or advice, and a
// low energy is counted only against the same part of the day
// (docs/rules/endurance-and-wellbeing.md, Subjective capture).

import Foundation
import StrengthReads

/// An open injury as the line may name it.
public struct TrackedPain: Equatable, Sendable {
    /// "left knee"
    public var label: String
    public var openedOn: String
    /// Check-ins about it so far.
    public var reports: Int

    public init(label: String, openedOn: String, reports: Int) {
        self.label = label
        self.openedOn = openedOn
        self.reports = reports
    }
}

public struct CheckinHistory: Equatable, Sendable {
    public static let days = 14
    /// A read older than this is no longer "just read".
    public static let freshFor: TimeInterval = 600

    struct Entry: Equatable, Sendable {
        var row: CheckinRow
        var at: Date
        var day: String
        var minute: Int
        /// The parts of the day `v_checkins_local` names.
        var part: String { minute < 11 * 60 ? "morning" : minute < 16 * 60 ? "midday" : "evening" }
    }

    /// One check-in's energy. `x` runs from 0 (the start of the oldest day) to 1
    /// (the end of today), by the hour inside each day; `y` from 0 (energy 1) to 1 (energy 5).
    public struct Dot: Equatable, Sendable, Identifiable {
        public var id: String
        public var x: Double
        public var y: Double
    }

    public let today: String
    let entries: [Entry]

    /// The server's rows and what this phone holds, each check-in once. Days are the account's (`zone`).
    public init(server: [CheckinRow], phone: [CheckinRow], today: String, zone: TimeZone) {
        self.today = today
        let first = Self.day(today, minus: Self.days - 1)
        var seen: Set<String> = []
        entries = (server + phone).compactMap { row -> Entry? in
            guard let at = Dates.instant(row.recordedAt), seen.insert(row.id).inserted else { return nil }
            let day = Dates.localDate(at, zone)
            guard day >= first, day <= today else { return nil }
            let p = Dates.gregorian(zone).dateComponents([.hour, .minute], from: at)
            return Entry(row: row, at: at, day: day, minute: (p.hour ?? 0) * 60 + (p.minute ?? 0))
        }.sorted { ($0.at, $0.row.id) < ($1.at, $1.row.id) }
    }

    /// The first day the chart shows, and so the first to read.
    public static func since(_ today: String) -> String { day(today, minus: days - 1) }

    static func day(_ day: String, minus n: Int) -> String { Dates.dayNumber(day).map { Dates.day(fromNumber: $0 - n) } ?? day }

    public var isEmpty: Bool { entries.isEmpty }
    public var firstDay: String { Dates.shortDay(Self.since(today)) }

    // MARK: The chart

    /// The check-ins that gave an energy, oldest first. The others are not
    /// drawn: an energy that was not given is not a low one.
    public var dots: [Dot] {
        guard let last = Dates.dayNumber(today) else { return [] }
        return entries.compactMap { e in
            guard let energy = e.row.energy, let n = Dates.dayNumber(e.day) else { return nil }
            // 05:00 to 23:00, the hours people are awake, kept clear of the days beside it.
            let hour = min(1, max(0, Double(e.minute - 300) / 1080))
            return Dot(id: e.row.id, x: (Double(Self.days - 1 - (last - n)) + 0.2 + 0.6 * hour) / Double(Self.days),
                       y: Double(min(5, max(1, energy)) - 1) / 4)
        }
    }

    /// One dot alone shows nothing the line under it does not say.
    public var hasChart: Bool { dots.count > 1 }

    /// "Today: 07:40 energy 2, slept badly · 12:10 energy 3", or nil.
    public var todayLine: String? {
        let list = entries.filter { $0.day == today }
        return list.isEmpty ? nil : "Today: " + list.map(Self.words).joined(separator: " · ")
    }

    /// The chart in words, for VoiceOver.
    public var spoken: String {
        let n = entries.count, d = Set(entries.map(\.day)).count
        let count = "Last 14 days: \(n) \(n == 1 ? "check-in" : "check-ins") on \(d) \(d == 1 ? "day" : "days")."
        let energies = entries.compactMap { $0.row.energy.map(String.init) }
        return [count, energies.isEmpty ? nil : "Energy out of 5, oldest first: \(energies.joined(separator: ", ")).", todayLine.map { "\($0)." }]
            .compactMap { $0 }.joined(separator: " ")
    }

    static func words(_ e: Entry) -> String {
        let time = String(format: "%02d:%02d", e.minute / 60, e.minute % 60)
        let said = (e.row.energy.map { ["energy \($0)"] } ?? []) + e.row.tags.map(Self.tag)
        return said.isEmpty ? time : "\(time) \(said.joined(separator: ", "))"
    }

    /// "slept_badly" is said "slept badly", as its key on the sheet is.
    static func tag(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ") }

    // MARK: The line after saving

    /// One line about the check-in `id`, already among the entries, or nil when
    /// there is nothing worth saying. For a history that was just read, only.
    /// `pain`: the open injury this check-in is about, as it was before it.
    /// `open`: the injuries still open.
    public func line(for id: String, pain: TrackedPain?, open: [TrackedPain]) -> String? {
        guard let saved = entries.first(where: { $0.row.id == id }) else { return nil }
        if let pain {
            if pain.reports == 0, pain.openedOn == today { return "Your \(pain.label) is tracked from today." }
            let since = Dates.day(pain.openedOn, today: today)
            return pain.reports > 0
                ? "\(Self.nth(pain.reports + 1)) check-in about your \(pain.label) since \(since)."
                : "Your \(pain.label) has been tracked since \(since)."
        }
        let week = entries.filter { $0.day >= Self.day(today, minus: 6) }
        if let line = Self.again(saved, week) { return line }
        let now = entries.filter { $0.day == saved.day }.count
        if now > 1 { return "\(Self.nth(now)) check-in today." }
        guard let newest = open.max(by: { $0.openedOn < $1.openedOn }) else { return nil }
        let more = open.count > 1 ? ", and \(open.count - 1) more" : ""
        return "Your \(newest.label) is still tracked, since \(Dates.day(newest.openedOn, today: today))\(more)."
    }

    /// What was said again in 7 days, the most repeated first.
    private static func again(_ saved: Entry, _ week: [Entry]) -> String? {
        var said: [(n: Int, line: String)] = []
        if let e = saved.row.energy, e <= 2 {
            let days = Set(week.filter { $0.part == saved.part && ($0.row.energy ?? 5) <= 2 }.map(\.day)).count
            said.append((days, "\(nth(days)) \(saved.part) at energy 1 or 2 in 7 days."))
        }
        for tag in ["slept_badly", "unusually_sore", "stressed", "sick", "pain", "great"] where saved.row.tags.contains(tag) {
            let n = week.filter { $0.row.tags.contains(tag) }.count
            said.append((n, "\(nth(n)) time you said “\(Self.tag(tag))” in 7 days."))
        }
        guard let most = said.map(\.n).max(), most > 1 else { return nil }
        return said.first { $0.n == most }?.line
    }

    static func nth(_ n: Int) -> String {
        let words = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth"]
        if (1...10).contains(n) { return words[n - 1] }
        let end = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(end)"
    }
}
