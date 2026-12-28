// What the watch reads of a run's form, in plain words. Nothing here is good or
// bad and there is no number to aim for: each is only set beside the runner's
// own other running (docs/decisions.md, 2026-12-28).

import Foundation
import StrengthCore

public enum FormMeasure: String, CaseIterable, Sendable, Identifiable {
    case cadence, step, contact, ratio, bounce, balance, heart

    public var id: String { rawValue }
    /// Place in every list of values.
    var index: Int { Self.allCases.firstIndex(of: self)! }

    /// Heart rate is not form: it is only set beside it, early against late.
    public static let form: [FormMeasure] = [.cadence, .step, .contact, .ratio, .bounce, .balance]

    var channel: String {
        switch self {
        case .cadence: "cadence"
        case .step: "step_length"
        case .contact: "gct"
        case .ratio: "vertical_ratio"
        case .bounce: "vertical_oscillation"
        case .balance: "gct_balance"
        case .heart: "heart_rate"
        }
    }

    public var title: String {
        switch self {
        case .cadence: "Cadence"
        case .step: "Step length"
        case .contact: "Ground contact"
        case .ratio: "Vertical ratio"
        case .bounce: "Bounce"
        case .balance: "Left and right"
        case .heart: "Heart rate"
        }
    }

    /// One line for someone who has never met the word.
    public var plain: String {
        switch self {
        case .cadence: "Steps a minute, left and right together."
        case .step: "How far one step carries you."
        case .contact: "How long a foot stays on the ground each step, in thousandths of a second."
        case .ratio: "How much you bounce for how far each step goes."
        case .bounce: "How far your body moves up and down each step."
        case .balance: "How the time on the ground is shared between your feet."
        case .heart: "Beats a minute at the same speed and slope."
        }
    }

    /// What a watch can mean by it while running; anything else is a fault.
    var range: ClosedRange<Double> {
        switch self {
        case .cadence: 120...260
        case .step: 300...2_600
        case .contact: 100...500
        case .ratio: 2...25
        case .bounce: 10...250
        case .balance: 30...70
        case .heart: 40...230
        }
    }

    /// Less than this is no difference, however sure: about what the watch itself rounds or drifts by.
    var smallest: Double {
        switch self {
        case .cadence: 2
        case .step: 20
        case .contact: 5
        case .ratio: 0.3
        case .bounce: 3
        case .balance: 0.5
        case .heart: 4
        }
    }

    /// The wrist and a strap or pod measure these differently.
    var isBySensor: Bool { self == .contact || self == .ratio || self == .bounce }

    // MARK: numbers and words

    /// What a chart draws, in the unit this device shows.
    public func shown(_ value: Double) -> Double {
        switch self {
        case .step: DistanceUnit.current.step(shown: value)
        case .bounce: DistanceUnit.current.bounce(shown: value)
        default: value
        }
    }

    /// For a value as `shown` gives it.
    public func word(shown: Double) -> String {
        switch self {
        case .cadence: "\(EnduranceText.whole(shown)) spm"
        case .step: DistanceUnit.current.stepWord(shown: shown)
        case .contact: "\(EnduranceText.whole(shown)) ms"
        case .ratio: String(format: "%.1f%%", shown)
        case .bounce: DistanceUnit.current.bounceWord(shown: shown)
        case .balance: String(format: "%.1f%% left", shown)
        case .heart: "\(EnduranceText.whole(shown)) bpm"
        }
    }

    public func word(_ value: Double) -> String { word(shown: shown(value)) }

    /// Rounded as `word` writes it in metric, in the watch's own unit (millimetres for lengths).
    func asWritten(_ value: Double) -> Double {
        let steps: Double = switch self {
        case .cadence, .contact, .heart, .bounce: 1
        case .ratio, .balance: 10
        case .step: 0.1
        }
        return (value * steps).rounded() / steps
    }

    /// "9 ms longer", "3 steps a minute fewer".
    public func change(_ by: Double) -> String {
        let up = by > 0, size = abs(by)
        switch self {
        case .cadence: return "\(EnduranceText.whole(size)) steps a minute \(up ? "more" : "fewer")"
        case .step: return "\(DistanceUnit.current.stepChange(size)) \(up ? "longer" : "shorter")"
        case .contact: return "\(EnduranceText.whole(size)) ms \(up ? "longer" : "shorter")"
        case .ratio: return String(format: "%.1f points ", size) + (up ? "higher" : "lower")
        case .bounce: return "\(DistanceUnit.current.bounceWord(shown: shown(size))) \(up ? "more" : "less")"
        case .balance: return String(format: "%.1f points more on the ", size) + (up ? "left" : "right")
        case .heart: return "\(EnduranceText.whole(size)) bpm \(up ? "higher" : "lower")"
        }
    }

    /// The same in a sentence about several: "9 ms longer on the ground".
    func clause(_ by: Double) -> String {
        switch self {
        case .contact: "\(change(by)) on the ground"
        case .step: "steps \(change(by))"
        case .ratio: "vertical ratio \(change(by))"
        case .bounce: "\(change(by)) bounce"
        case .heart: "heart rate \(change(by))"
        case .cadence, .balance: change(by)
        }
    }
}

/// Uphill, flat and downhill as the route's bands have them: flat is under 5%.
public enum FormSlope: String, CaseIterable, Sendable, Identifiable {
    case flat = "Flat", up = "Uphill", down = "Downhill"
    public var id: String { rawValue }

    /// Finer inside, so that like is set beside like.
    static let edges = [-0.15, -0.10, -0.05, -0.02, 0.02, 0.05, 0.10, 0.15]
    static func bin(_ grade: Double) -> Int { edges.firstIndex { grade < $0 } ?? edges.count }
    static func of(bin: Int) -> FormSlope { bin < 3 ? .down : bin > 5 ? .up : .flat }
}
