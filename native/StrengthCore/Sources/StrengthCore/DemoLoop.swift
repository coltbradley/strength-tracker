// A demo's pictures played as a loop: which one shows, and what a tap, a drag
// and the pause key do to it. The view only draws it and calls `step`.

public struct DemoLoop: Equatable, Sendable {
    public static let secondsEach = 1.1
    public static let fadeSeconds = 0.45

    public let count: Int
    public private(set) var position = 0
    public private(set) var isPlaying: Bool

    public init(count: Int) {
        self.count = count
        isPlaying = count > 1
    }

    /// The next picture, while it plays.
    public mutating func step() {
        if isPlaying { position = (position + 1) % count }
    }

    /// Stops at one picture; anywhere past the ends is the end.
    public mutating func hold(_ at: Int) {
        guard count > 0 else { return }
        position = min(max(at, 0), count - 1)
        isPlaying = false
    }

    public mutating func playOrPause() { if count > 1 { isPlaying.toggle() } }

    /// A tap stops the loop where it is; when stopped, it shows the other position.
    public mutating func tap() {
        guard count > 1 else { return }
        hold(isPlaying ? position : (position + 1) % count)
    }

    /// Leftwards goes on, rightwards goes back. A drag that is mostly up or down is the page's.
    public mutating func drag(across: Double, down: Double) {
        guard count > 1, abs(across) > abs(down) else { return }
        hold(position + (across < 0 ? 1 : -1))
    }

    /// Whether this picture is the one being held, for its key.
    public func isHeld(_ at: Int) -> Bool { !isPlaying && position == at }

    /// "Start", "End"; numbers when there are more than two, nothing for one.
    public static func title(_ at: Int, of count: Int) -> String {
        switch count {
        case ...1: ""
        case 2: at == 0 ? "Start" : "End"
        default: "\(at + 1)"
        }
    }

    /// "Barbell Squat, start position".
    public static func spoken(_ name: String, _ at: Int, of count: Int) -> String {
        switch count {
        case ...1: name
        case 2: "\(name), \(at == 0 ? "start" : "end") position"
        default: "\(name), picture \(at + 1) of \(count)"
        }
    }
}
