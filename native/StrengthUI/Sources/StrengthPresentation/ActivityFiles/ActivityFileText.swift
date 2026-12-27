// What the "Add a run or ski day" screen says about each file: what became of
// it, and what can be done. Plain words; the server's own reasons are matched
// here and never shown as they come.

import Foundation
import StrengthReads

public struct ActivityFileRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// One line for each different thing that happened.
    public var lines: [String]
    /// It will not go in as it is.
    public var isProblem: Bool
    /// The activity to open, when there is one and only one.
    public var opens: String?
    public var canTryAgain: Bool

    public init(_ item: ActivityUpload) {
        id = item.id
        name = item.name
        isProblem = false
        canTryAgain = false
        switch item.state {
        case .waiting(let why):
            canTryAgain = why != .toSend
            lines = [ActivityFileText.waiting(why)]
        case .tooBig:
            isProblem = true
            lines = [ActivityFileText.refusal(.tooBig)]
        case .refused(let why):
            isProblem = true
            lines = [ActivityFileText.rejection(why)]
        case .done(let outcomes):
            let good = outcomes.filter { if case .rejected = $0.kind { false } else { true } }
            isProblem = good.isEmpty
            let ids = Set(good.compactMap(\.activityId))
            opens = ids.count == 1 ? ids.first : nil
            lines = ActivityFileText.lines(outcomes)
        }
    }
}

public enum ActivityFileText {
    public static let title = "Add a run or ski day"
    public static let help = "Pick a FIT, GPX, TCX or ZIP file. For one that is in Garmin Connect: open it there, choose Export Original, then pick the file here or share it to this app."
    public static let waitsForWorkout = "This waits until your workout is finished."

    static func waiting(_ why: ActivityUpload.Waiting) -> String {
        switch why {
        case .toSend: "Waiting to be sent. It is kept on this phone."
        case .offline: "No connection. It is kept on this phone and sent when you are back online."
        case .dailyLimit: "You have sent the most for one day. It is kept on this phone and sent after midnight, when the app is open."
        case .serverTrouble: "The server could not take it just now. It is kept on this phone and tried again."
        case .signIn: "Your sign-in could not be checked. It is kept on this phone and tried again. If this stays, sign out and in again."
        }
    }

    /// The same thing said once, with how many files it is true of.
    static func lines(_ outcomes: [ActivityUpload.Outcome]) -> [String] {
        guard outcomes.count > 1 else { return outcomes.map { line($0.kind) } }
        var order: [String] = [], count: [String: Int] = [:]
        for o in outcomes {
            let said = line(o.kind)
            if count[said] == nil { order.append(said) }
            count[said, default: 0] += 1
        }
        return order.map { "\(count[$0] ?? 0) of \(outcomes.count): \($0)" }
    }

    static func line(_ kind: ActivityUpload.Outcome.Kind) -> String {
        switch kind {
        case .added: "Added."
        case .joinedGarmin: "Added, and joined to the copy from Garmin. It counts once."
        case .joinedOther: "Joined to the copy that was already here. It counts once."
        case .alreadyHere: "Already here. Nothing was added twice."
        case .rejected(let why): rejection(why)
        }
    }

    /// endurance-sync's reasons (parse.ts, zip.ts, ingest.ts), by what they mean.
    static func rejection(_ why: String) -> String {
        let has = { (words: [String]) in words.contains { why.localizedCaseInsensitiveContains($0) } }
        if has(["multi-sport", "tracks; upload", "activities; upload"]) {
            return "It holds more than one activity in one file. Export each one by itself."
        }
        if has(["larger than", "inflates past", "is over"]) { return refusal(.tooBig) }
        if has(["More than", "more than"]) { return refusal(.tooManyFiles) }
        if has(["encrypted"]) { return refusal(.locked) }
        if has(["not an activity file", "no timed points", "no track", "no activity", "no start time", "No FIT, GPX or TCX", "not a FIT"]) {
            return refusal(.notAnActivity)
        }
        return refusal(.damaged)
    }

    public static func refusal(_ why: IncomingFile.Refusal) -> String {
        switch why {
        case .mixed: "This ZIP holds finished activities together with planned workouts or routes, so nothing was added. Open it in Files and share what you want by itself."
        case .route: "This is a route to follow, not a finished run or ski day."
        case .notAnActivity: "There is no finished run or ski day in this file."
        case .empty: "This file is empty."
        case .damaged: "This file is damaged or incomplete. Export it again."
        case .locked: "This ZIP has a password. Open it in Files and share what is inside."
        case .tooBig: "This file is too big. The most is 25 MB."
        case .tooManyFiles: "This ZIP holds too many files. Split it into smaller ones."
        case .notOpened: "This file could not be opened. Try again, or save it to Files first."
        }
    }

    public static let plannedWorkout = "This is a planned workout, not a finished one. Share it to this app from Files to add it to your running plan."
    public static let notKept = "This file could not be saved on this phone. Check that there is room and try again."

    /// Under the button on Endurance; nil when there is nothing to say.
    public static func summary(_ items: [ActivityUpload], sending: Bool) -> String? {
        let waiting = items.filter(\.isWaiting).count
        if waiting > 0 { return (sending ? "Sending " : "Waiting to send ") + files(waiting) }
        let done = items.filter { !ActivityFileRow($0).isProblem }.count
        if items.count > done { return "\(files(items.count - done)) could not be added" }
        return done > 0 ? "\(files(done)) sent" : nil
    }

    private static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }

    /// Added to the sign-out question while files wait; empty when none do.
    public static func signOut(_ items: [ActivityUpload]) -> String {
        let waiting = items.filter(\.isWaiting).count
        guard waiting > 0 else { return "" }
        return " \(files(waiting)) with a run or ski day also \(waiting == 1 ? "stays" : "stay") here and \(waiting == 1 ? "goes" : "go") when you sign back in to the same account."
    }
}
