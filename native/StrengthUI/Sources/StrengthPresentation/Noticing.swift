// "Worth noticing": the server's fatigue flags and this week's rep records,
// each a separate fact about one lift. Never combined, never scored, and never
// a line that says all is well: with nothing to say the block is not there.

import Foundation
import StrengthReads

public struct Notice: Identifiable, Equatable, Sendable {
    public var id: String
    public var exerciseId: String
    public var name: String
    public var text: String
}

public struct NoticingModel: Equatable, Sendable {
    public var lines: [Notice]
    /// What did not fit in three lines, behind "2 more".
    public var more: [Notice]

    /// nil when there is nothing worth a line.
    public static func build(_ d: NoticingData, timeZone: TimeZone) -> NoticingModel? {
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let order = ["e1rm_down", "rpe_up_at_load", "missed_reps"]
        // At several loads the same fact is still one line.
        var seen: Set<String> = []
        let flags = d.flags.filter { order.contains($0.flag) }
            .sorted { a, b in
                if a.latestPerformedAt != b.latestPerformedAt { return a.latestPerformedAt > b.latestPerformedAt }
                if a.exerciseId != b.exerciseId { return a.exerciseId < b.exerciseId }
                return order.firstIndex(of: a.flag)! < order.firstIndex(of: b.flag)!
            }
            .filter { seen.insert($0.exerciseId + $0.flag).inserted }
            .map { f -> Notice in
                let what = switch f.flag {
                case "e1rm_down": "Best set lower two sessions running"
                case "rpe_up_at_load": "The same weight feels harder"
                default: "Fell short of the planned reps twice running"
                }
                return Notice(id: "\(f.exerciseId)-\(f.flag)", exerciseId: f.exerciseId, name: names[f.exerciseId] ?? "Unknown exercise",
                              text: what + when(f.latestPerformedAt, d.window.today, timeZone))
            }
        let week = Dates.weekStart(d.window.today)
        let records = d.records.filter { $0.weekStart == week && $0.repPrs > 0 }.map { r in
            Notice(id: "\(r.exerciseId)-record", exerciseId: r.exerciseId, name: names[r.exerciseId] ?? "Unknown exercise",
                   text: "\(recordWords(r.repPrs)) this week")
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        // A record keeps a line even when the flags alone would fill all three.
        let first = flags.prefix(records.isEmpty ? 3 : 2)
        let lines = Array((first + records).prefix(3))
        let all = lines + (flags + records).filter { n in !lines.contains { $0.id == n.id } }
        return all.isEmpty ? nil : NoticingModel(lines: Array(all.prefix(3)), more: Array(all.dropFirst(3)))
    }

    static func recordWords(_ n: Int) -> String { n == 1 ? "New rep record" : "\(n) new rep records" }

    /// Said only when it is not of the last seven days.
    static func when(_ instant: String, _ today: String, _ zone: TimeZone) -> String {
        guard let day = Dates.instant(instant).map({ Dates.localDate($0, zone) }), let n = Dates.dayNumber(day), let now = Dates.dayNumber(today),
              now - n >= 7 else { return "" }
        return ", last on \(Dates.day(day, today: today))"
    }
}

/// Where the notices stand. First, unless they come when the page is already
/// being read: then last, so they push nothing, until it is opened again.
public struct NoticePlace: Equatable, Sendable {
    public private(set) var isThere = false
    public private(set) var isFirst = true
    public init() {}

    /// The page is opened, or read again.
    public mutating func opened() { isFirst = true }

    public mutating func heard(_ hasNotices: Bool, isPageShown: Bool) {
        if hasNotices, !isThere, isPageShown { isFirst = false }
        isThere = hasNotices
    }
}
