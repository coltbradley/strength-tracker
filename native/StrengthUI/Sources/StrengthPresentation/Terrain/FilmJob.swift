// Making a film without its screen: what is made next, when to wait, and what
// is left over after the app was closed. A film is made in short pieces, each
// a closed file, so leaving the app loses one piece at most. Nothing here
// touches the disk or the graphics chip.

import Foundation
import StrengthCore

/// What was asked for. It names the activity and never where it was.
public struct FilmSpec: Codable, Equatable, Sendable {
    public var activity: String
    public var owner: String
    public var hidesEnds: Bool
    public var look: String
    public var isDark: Bool
    /// The place someone picked for it; none is what the ground chooses.
    public var place: String?
    public var frames: Int
    /// Changes with anything else the pictures show: the run's title and
    /// numbers, its line, the map it lies on.
    public var content: String
    /// What its numbers are in; none is kilometres, as every film was before there was a choice.
    public private(set) var distance: String?

    public init(activity: String, owner: String, hidesEnds: Bool, look: MapLook, isDark: Bool, place: Place? = nil, frames: Int, content: [String], unit: DistanceUnit = .current) {
        self.activity = activity
        self.owner = owner
        self.hidesEnds = hidesEnds
        self.look = look.rawValue
        self.isDark = isDark
        self.place = place?.rawValue
        self.frames = frames
        self.content = Self.mark(content)
        distance = unit == .km ? nil : unit.rawValue
    }

    /// Raised when the pictures change, so an update never joins old pieces to new.
    static let version = 6

    public var hash: String {
        Self.mark(["\(Self.version)", activity, owner, "\(hidesEnds)", look, "\(isDark)", place ?? "", "\(frames)", content] + (distance.map { [$0] } ?? []))
    }

    /// The film is made in it to the end, also when the setting changes on the way.
    public var unit: DistanceUnit { distance.flatMap(DistanceUnit.init) ?? .km }

    /// Whatever is read or worded for it, in its own unit.
    public func inItsUnit<T>(_ work: () throws -> T) rethrows -> T { try DistanceUnit.$override.withValue(unit, operation: work) }

    public var chosen: Place? { place.flatMap(Place.init) }

    /// The same for the same words after a restart, which `Hasher` is not.
    static func mark(_ words: [String]) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in words.joined(separator: "\u{1f}").utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }
}

/// Kept beside the pieces.
public struct FilmManifest: Codable, Equatable, Sendable {
    public var hash: String
    public var spec: FilmSpec
    public var started: Date
    /// Pieces that are closed and whole.
    public var done: Set<Int>
    /// Whether the phone already said once that it waits.
    public var hasTold = false
    /// Whether the pieces are one film now.
    public var isJoined = false

    /// Whether its "Film ready" has had its time on the screen. nil in an older note.
    public var isPutAway: Bool?

    /// A film nobody came back for is thrown away.
    static let keptFor: TimeInterval = 24 * 60 * 60

    /// Whether what is on the disk may still become this person's film.
    public func isGood(owner: String?, now: Date) -> Bool {
        hash == spec.hash && spec.owner == owner && spec.frames > 0 && abs(now.timeIntervalSince(started)) < Self.keptFor
    }
}

public struct FilmJob: Equatable, Sendable {
    /// Two seconds.
    public static let piece = 60

    /// Why nothing is being made right now.
    public enum Wait: Equatable, Sendable { case away, lifting, hot }

    /// How things stand around the film.
    public struct Surroundings: Equatable, Sendable {
        public var isAway = false
        public var isLifting = false
        public var isHot = false
        public init(isAway: Bool = false, isLifting: Bool = false, isHot: Bool = false) {
            self.isAway = isAway
            self.isLifting = isLifting
            self.isHot = isHot
        }

        /// The phone draws nothing for an app that is not in front, so that
        /// comes first.
        public var wait: Wait? { isAway ? .away : isLifting ? .lifting : isHot ? .hot : nil }
    }

    public enum Step: Equatable, Sendable {
        case make(Int)
        case join
        case wait(Wait)
        case nothing
    }

    public enum End: Equatable, Sendable { case ready, failed }

    public private(set) var manifest: FilmManifest
    public private(set) var end: End?
    private var failures = 0
    /// Kept apart: pieces that are made well say nothing about the joining.
    private var joinFailures = 0
    /// Joining went wrong while the app was away, so it waits for the app.
    private var joinWaits = false
    /// As far as it was ever said to be.
    private var reached = 0.0

    public init(_ spec: FilmSpec, now: Date) {
        manifest = FilmManifest(hash: spec.hash, spec: spec, started: now, done: [])
    }

    /// Goes on where an earlier run of the app stopped. `files` are the pieces
    /// that are really there; one that was being written does not count.
    public init?(_ left: FilmManifest, files: Set<Int>, hasFilm: Bool = false, owner: String?, now: Date) {
        guard left.isGood(owner: owner, now: now) else { return nil }
        manifest = left
        if left.isJoined, hasFilm {
            end = .ready
            return
        }
        manifest.isJoined = false
        manifest.done.formIntersection(files.filter { (0..<Self.pieces(left.spec.frames)).contains($0) })
    }

    static func pieces(_ frames: Int) -> Int { (frames + piece - 1) / piece }
    public var pieces: Int { Self.pieces(manifest.spec.frames) }

    /// The pictures in a piece.
    public func frames(_ piece: Int) -> Range<Int> { piece * Self.piece..<min(manifest.spec.frames, (piece + 1) * Self.piece) }

    public func next(_ around: Surroundings) -> Step {
        guard end == nil else { return .nothing }
        guard let missing = (0..<pieces).first(where: { !manifest.done.contains($0) }) else {
            // Joining copies what is there and draws nothing, so it may finish
            // while the app is away. Once: tried over and over it would never end.
            return joinWaits && around.isAway ? .wait(.away) : .join
        }
        return around.wait.map(Step.wait) ?? .make(missing)
    }

    /// 0 to 1, with the pictures of the piece being made.
    public func progress(_ drawn: Int = 0) -> Double {
        let whole = manifest.done.reduce(0) { $0 + frames($1).count } + drawn
        return end == .ready ? 1 : min(0.99, Double(whole) / Double(manifest.spec.frames))
    }

    /// What is shown: from nothing to all of it, once. Work done over does not count back.
    public mutating func shown(_ drawn: Int = 0) -> Double {
        reached = max(reached, progress(drawn))
        return reached
    }

    public mutating func made(_ piece: Int) {
        guard end == nil, (0..<pieces).contains(piece) else { return }
        manifest.done.insert(piece)
        failures = 0
    }

    /// A piece was stopped because the app left. It is made again from its start.
    public mutating func dropped(_ piece: Int) { manifest.done.remove(piece) }

    /// A piece or the joining went wrong. Once may be chance.
    public mutating func failed() {
        failures += 1
        if failures > 2 { end = .failed }
    }

    /// The pieces would not join. Only those that cannot be read are made
    /// again; the others are what the film is made of.
    public mutating func unjoined(unreadable: Set<Int> = []) {
        joinFailures += 1
        if joinFailures > 2 { end = .failed }
        manifest.done.subtract(unreadable)
    }

    /// The joining was cut off by leaving, which is no fault of the pieces.
    public mutating func joinCutOff() { joinWaits = true }

    public mutating func joined() {
        manifest.isJoined = true
        end = .ready
    }

    /// "Film ready" was seen: from now on it is on its run's page only.
    public mutating func putAway() { manifest.isPutAway = true }

    /// Whether to say, once per film, that it waits for the app.
    public mutating func shouldTell(_ around: Surroundings, mayNotify: Bool) -> Bool {
        guard case .wait(.away) = next(around), mayNotify, !manifest.hasTold else { return false }
        manifest.hasTold = true
        return true
    }
}

/// How long "Film ready" stays over the pages: only time it could be seen counts.
public struct FilmChipStay: Equatable, Sendable {
    public static let seconds = 8.0
    private var seen = 0.0
    public init() {}

    /// Some time went by. True once it may leave: never under a finger, which
    /// gives it the whole time again, and never while the screen is read aloud.
    public mutating func passed(_ time: Double, isInSight: Bool, isTouched: Bool, isReadAloud: Bool) -> Bool {
        if isTouched { seen = 0 }
        guard isInSight, !isTouched, !isReadAloud else { return false }
        seen += time
        return seen >= Self.seconds
    }
}

/// What the film's chip and sheet say.
public enum FilmText {
    public static let share = "Share film"
    public static func about(_ seconds: Double, skis: Bool) -> String { "A film of this \(skis ? "ski day" : "run"), \(Int(seconds)) seconds long, made on this phone. Nothing is sent until you share it." }
    public static let hide = "Hide start and finish"
    public static let hideMore = "Leaves the first and last part of the way off the film, so it does not show where you set out. The numbers stay those of all of it."
    public static let make = "Make film"
    /// On the activity's own page.
    public static let ask = "Make a film"
    public static let goOn = "You can close this and go on. If you leave the app, the film waits and goes on when you are back."
    public static let ready = "Film ready"
    public static let film = "Film"
    public static let delete = "Delete film"
    public static let failed = "The film could not be made. Try again."
    public static let other = "Another film is being made. One at a time."
    public static let otherReady = "The film of another activity is still here. Share or delete it first."
    public static let joining = "Finishing film"
    public static let paused = "Your film is paused. Open the app to finish it."

    public static func making(_ progress: Double) -> String { "Making film \(Int(progress * 100))%" }

    public static func waiting(_ why: FilmJob.Wait) -> String {
        switch why {
        case .away: "Film paused"
        case .lifting: "Film waits until you finish lifting"
        case .hot: "Film waits until the phone is cooler"
        }
    }
}
