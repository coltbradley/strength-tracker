// The open map on the iPhone: what lies over it and when that is put away,
// which way round the screen may be, and where everything stands. The views
// are the app's (OpenMap.swift, MapRotation.swift).

import Foundation

/// Whether anything lies over the map. A map always opens with its controls:
/// this is never kept.
public struct MapCover: Equatable, Sendable {
    public private(set) var isBare = false
    /// VoiceOver or Switch Control is on. Without controls there would be nothing left to
    /// go to, so they stay, and come back if one of the two is switched on over a bare map.
    public var isAssisted = false { didSet { if isAssisted { isBare = false } } }

    public init() {}

    /// The full-screen button. The same touch can reach the map under it too,
    /// before or after, and would bring everything back.
    public mutating func hide(at now: Date = Date()) {
        isBare = !isAssisted
        hidden = now
    }

    /// A tap on the map puts everything away or brings it back. One that met something
    /// on the map (a run's line) does what that does, and never hides as well.
    public mutating func tap(metSomething: Bool = false, at now: Date = Date()) {
        if let hidden, abs(now.timeIntervalSince(hidden)) < 0.5 { return }
        isBare = !isBare && !isAssisted && !metSomething
    }

    private var hidden: Date?
}

/// Which way round the screen may be. The app is upright; only an open map that
/// nothing lies over turns.
public struct MapTurn: Equatable, Sendable {
    public enum Way: Equatable, Sendable {
        case upright, sideways
        public var other: Way { self == .upright ? .sideways : .upright }
    }
    public enum Allowed: Equatable, Sendable { case upright, sideways, any }

    private struct Seat: Equatable, Sendable {
        let id: UUID
        var turns: Bool
    }

    /// The open maps, the one on top last: a run can be opened from the map of every run.
    private var seats: [Seat] = []
    /// What the button asked for. It holds until the phone was that way round
    /// and is turned away again: with the rotation lock on, turning says nothing.
    private var asked: Way?
    private var agreed = false
    /// A workout or a check-in is on screen, whatever is open under it.
    public var isBlocked = false

    public init() {}

    public var isOpen: Bool { !seats.isEmpty }
    /// A map is what is seen, not a page over one.
    public var isOnTop: Bool { seats.last?.turns == true }

    public var allowed: Allowed {
        guard !isBlocked, isOnTop else { return .upright }
        switch asked {
        case .upright: return .upright
        case .sideways: return .sideways
        case nil: return .any
        }
    }

    /// A map is on screen. `turns` is false while a page of the app lies over it.
    public mutating func sit(_ id: UUID, turns: Bool) {
        if let i = seats.firstIndex(where: { $0.id == id }) {
            guard seats[i].turns != turns else { return }
            seats[i].turns = turns
        } else {
            seats.append(Seat(id: id, turns: turns))
        }
        forgetTheButton()
    }

    public mutating func leave(_ id: UUID) {
        guard let i = seats.firstIndex(where: { $0.id == id }) else { return }
        seats.remove(at: i)
        forgetTheButton()
    }

    /// The rotate button. `phone` is how the phone is held, where that is known.
    public mutating func press(showing: Way, phone: Way?) {
        asked = showing.other
        agreed = phone == asked
    }

    /// The phone was turned; not told of lying flat.
    public mutating func phoneTurned(to way: Way) {
        guard let asked else { return }
        if way == asked { agreed = true } else if agreed { forgetTheButton() }
    }

    private mutating func forgetTheButton() {
        asked = nil
        agreed = false
    }
}

/// The room the phone needs at its edges: the notch, the home indicator.
public struct MapEdges: Equatable, Sendable {
    public var top, leading, bottom, trailing: CGFloat

    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        (self.top, self.leading, self.bottom, self.trailing) = (top, leading, bottom, trailing)
    }
}

/// Where the map and what goes with it stand, in the window.
///
/// Upright: the bar, the map, the playhead. Sideways: the map from edge to edge
/// with the bar's buttons over its corner, and the playhead under it. Bare: the
/// map has the whole screen, and the rest keeps its place out of sight, so
/// nothing moves when it comes back.
public struct MapPlaces: Equatable, Sendable {
    public var ground, bar, marks, chip, foot: CGRect

    /// `bar`, `chip` (a film being made) and `foot` (the playhead) are how large those want to be.
    public init(window: CGSize, edges: MapEdges, isSideways: Bool, isBare: Bool, footIsAway: Bool = false,
                bar barSize: CGSize, chip chipHeight: CGFloat, foot footHeight: CGFloat) {
        let across = max(0, window.width - edges.leading - edges.trailing), end = window.height - edges.bottom
        bar = isSideways ? CGRect(x: window.width - edges.trailing - barSize.width, y: edges.top, width: barSize.width, height: barSize.height)
            : CGRect(x: edges.leading, y: edges.top, width: across, height: barSize.height)
        let top = isSideways ? edges.top : bar.maxY
        foot = CGRect(x: edges.leading, y: end - footHeight, width: across, height: footHeight)
        let chipEnd = footIsAway ? end : foot.minY
        chip = CGRect(x: edges.leading, y: chipEnd - chipHeight, width: across, height: chipHeight)
        marks = CGRect(x: edges.leading, y: top, width: across, height: max(0, chip.minY - top))
        if isBare {
            ground = CGRect(origin: .zero, size: window)
        } else {
            // With nothing under it the map goes to the edge of the screen.
            let low = chip.minY < end ? chip.minY : window.height, high = isSideways ? 0 : top
            ground = CGRect(x: 0, y: high, width: window.width, height: max(0, low - high))
        }
    }

    /// The phone was turned, rather than the controls put away or brought back:
    /// those never change how wide the map is.
    public static func isTurn(from old: CGSize, to new: CGSize) -> Bool { abs(old.width - new.width) > 1 }
}

/// How the painted map lies in its window, kept from one size of window to the next.
public struct PictureHold: Equatable, Sendable {
    /// 1 is the whole window filled.
    public var closeness: CGFloat
    /// The middle of the window, as a share of the picture.
    public var middle: CGPoint

    public static func filling(_ picture: CGSize, _ window: CGSize) -> CGFloat {
        max(window.width / max(1, picture.width), window.height / max(1, picture.height))
    }

    public init(picture: CGSize, window: CGSize, zoom: CGFloat, offset: CGPoint) {
        closeness = zoom / Self.filling(picture, window)
        middle = CGPoint(x: (offset.x + window.width / 2) / (picture.width * zoom), y: (offset.y + window.height / 2) / (picture.height * zoom))
    }

    /// The same middle as close as before. Where the picture's edge would show, the window decides.
    public func placed(_ picture: CGSize, in window: CGSize) -> (zoom: CGFloat, offset: CGPoint) {
        let zoom = closeness * Self.filling(picture, window)
        return (zoom, CGPoint(x: middle.x * picture.width * zoom - window.width / 2, y: middle.y * picture.height * zoom - window.height / 2))
    }
}
