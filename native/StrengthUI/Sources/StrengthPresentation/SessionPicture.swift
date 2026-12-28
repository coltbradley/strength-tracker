// The words on a finished session's share picture. Only what the session's
// page says was done: no note, no rating, nothing skipped, nothing about the
// body, because a picture goes where its maker cannot follow it.

import Foundation
import StrengthCore

public struct SessionPicture: Equatable, Sendable {
    public struct Lift: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        /// "112.5 kg × 5, 5, 4".
        public var sets: String
        /// "Most yet for 5": the page's "Most you have done for 5", for someone else's eyes.
        public var best: String?
    }

    public var title: String
    /// "Mon 28 Dec 2026": a picture outlives its year.
    public var day: String
    /// "52 min"; nil for a session with no end.
    public var time: String?
    public var lifts: [Lift]
    /// "and 3 more lifts".
    public var more: String?

    /// Room for these on one picture; a longer day says how many are left out.
    public static let most = 9

    /// nil when no work was done: there is nothing to show.
    public static func build(page: SessionPage, title: String, names: [String: String], bests: [String: [Int]], day: String,
                             started: Date?, ended: Date?) -> SessionPicture? {
        let all = page.lifts.compactMap { lift -> Lift? in
            // The warm-up is getting ready, and the name is what the row is for.
            let work = lift.lines.filter { $0.label != SessionPage.warmUp }.map(\.words)
            guard !work.isEmpty, let name = names[lift.id] else { return nil }
            return Lift(id: lift.id, name: name, sets: work.joined(separator: " · "), best: Bests.words(bests[lift.id] ?? [], on: "Most yet for "))
        }
        guard !all.isEmpty else { return nil }
        // The bests stay on whatever is left off, in the order they were done.
        let kept = Set((all.filter { $0.best != nil } + all.filter { $0.best == nil }).prefix(most).map(\.id))
        let left = all.count - kept.count
        return SessionPicture(title: title, day: Dates.longDay(day),
                              time: started.flatMap { from in ended.map { SessionWords.duration($0.timeIntervalSince(from)) } },
                              lifts: all.filter { kept.contains($0.id) }, more: left > 0 ? "and \(TrendsText.count(left, "more lift"))" : nil)
    }

    /// The picture, read aloud.
    public var spoken: String {
        ([title, [day, time].compactMap { $0 }.joined(separator: ", ")]
            + lifts.map { [$0.name, $0.sets, $0.best].compactMap { $0 }.joined(separator: ", ") } + [more].compactMap { $0 }).joined(separator: ". ")
    }

    /// "Full Body 28 Dec 2026.png": the title without what a file name cannot hold.
    public var fileName: String {
        let plain = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? Character($0) : " " }
        let words = String(plain).split(separator: " ").prefix(6).joined(separator: " ")
        return (words.isEmpty ? "Session" : words) + " " + day.split(separator: " ").dropFirst().joined(separator: " ") + ".png"
    }
}
