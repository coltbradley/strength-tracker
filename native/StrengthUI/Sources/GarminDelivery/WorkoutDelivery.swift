// The seam for sending a structured run workout to the athlete's Garmin over
// USB from the Mac. Today that is `scripts/garmin-workouts/deliver.mjs`
// (encode a FIT workout, copy it into /GARMIN/Workouts over MTP, read it back,
// byte-compare). This file defines what the Mac app will call; it does not
// encode FIT or talk MTP. The one implementation here, `NotBuiltDelivery`,
// says so and never claims a copy.
//
// `RunWorkout` decodes the same JSON `deliver.mjs` takes (README "Workout
// shape"), checked against its examples. Structure only: the range and
// consistency checks (repeat 2-99, one target type, power refused by default)
// stay with the encoder, so a Swift port of `fit-workout.mjs` brings its own
// checks and its own tests instead of splitting them across two places.

import Foundation

public struct RunWorkout: Codable, Equatable, Sendable {
    public var name: String
    /// The workout's ONE target type.
    public var target: TargetKind
    public var steps: [WorkoutItem]

    public init(name: String, target: TargetKind, steps: [WorkoutItem]) {
        self.name = name
        self.target = target
        self.steps = steps
    }
}

public enum TargetKind: String, Codable, Sendable {
    case pace, hr, power
}

public enum StepKind: String, Codable, Sendable {
    case warmup, interval, active, recovery, rest, cooldown
}

/// A step, or a repeat block of steps (repeats do not nest).
public enum WorkoutItem: Codable, Equatable, Sendable {
    case step(WorkoutStep)
    case repeated(times: Int, steps: [WorkoutStep])

    enum CodingKeys: String, CodingKey { case `repeat`, steps }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let times = try c.decodeIfPresent(Int.self, forKey: .repeat) {
            self = .repeated(times: times, steps: try c.decode([WorkoutStep].self, forKey: .steps))
        } else {
            self = .step(try WorkoutStep(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .step(let s):
            try s.encode(to: encoder)
        case .repeated(let times, let steps):
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(times, forKey: .repeat)
            try c.encode(steps, forKey: .steps)
        }
    }
}

public struct WorkoutStep: Codable, Equatable, Sendable {
    public var kind: StepKind
    public var duration: StepDuration
    /// nil is an open step.
    public var target: StepTarget?

    public init(kind: StepKind, duration: StepDuration, target: StepTarget?) {
        self.kind = kind
        self.duration = duration
        self.target = target
    }
}

/// Exactly one of `time_s` or `distance_m`.
public enum StepDuration: Codable, Equatable, Sendable {
    case seconds(Double)
    case meters(Double)

    enum CodingKeys: String, CodingKey { case time_s, distance_m }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = try c.decodeIfPresent(Double.self, forKey: .time_s)
        let d = try c.decodeIfPresent(Double.self, forKey: .distance_m)
        switch (t, d) {
        case (let t?, nil): self = .seconds(t)
        case (nil, let d?): self = .meters(d)
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "duration needs exactly one of time_s or distance_m"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .seconds(let s): try c.encode(s, forKey: .time_s)
        case .meters(let m): try c.encode(m, forKey: .distance_m)
        }
    }
}

/// Absolute targets as written; a pace pair is [slower, faster] s/km as the
/// script writes it, kept in the order given.
public enum StepTarget: Codable, Equatable, Sendable {
    case paceSecondsPerKm([Double])
    case bpm([Double])
    case watts([Double])

    enum CodingKeys: String, CodingKey { case pace_s_per_km, bpm, watts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let found: [StepTarget] = [
            try c.decodeIfPresent([Double].self, forKey: .pace_s_per_km).map(StepTarget.paceSecondsPerKm),
            try c.decodeIfPresent([Double].self, forKey: .bpm).map(StepTarget.bpm),
            try c.decodeIfPresent([Double].self, forKey: .watts).map(StepTarget.watts),
        ].compactMap { $0 }
        guard found.count == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "target needs exactly one of pace_s_per_km, bpm, watts"))
        }
        self = found[0]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .paceSecondsPerKm(let v): try c.encode(v, forKey: .pace_s_per_km)
        case .bpm(let v): try c.encode(v, forKey: .bpm)
        case .watts(let v): try c.encode(v, forKey: .watts)
        }
    }
}

// MARK: The seam

public enum DeviceStatus: Equatable, Sendable {
    case notConnected
    case connected(name: String)
    /// Delivery cannot run on this Mac, and why.
    case unavailable(reason: String)
}

/// What a delivery may claim, word for word the receipts of `deliver.mjs`.
/// `copiedToWatch` is earned only by a listing in /GARMIN/Workouts plus a
/// byte-identical read-back. It does NOT prove the watch imported the
/// workout; that is the athlete checking Training > Workouts, and later the
/// completed run's FIT `workout_step` messages ("On your watch", not built).
public enum DeliveryReceipt: Equatable, Sendable {
    case copiedToWatch(fileName: String, bytes: Int)
    case alreadyOnWatch(fileName: String)
    case notCopied(reason: String)

    public var message: String {
        switch self {
        case .copiedToWatch(let f, let n): "Copied to your watch: \(f) (\(n) bytes, read back byte-identical)."
        case .alreadyOnWatch(let f): "Already on your watch: \(f) has identical bytes; nothing copied."
        case .notCopied(let reason): "NOT copied to your watch: \(reason)"
        }
    }
}

public protocol WorkoutDelivery: Sendable {
    func deviceStatus() async -> DeviceStatus
    /// Never deletes, overwrites or renames a file on the watch.
    func deliver(_ workout: RunWorkout) async -> DeliveryReceipt
}

/// The placeholder: delivery from the Mac app is not built.
public struct NotBuiltDelivery: WorkoutDelivery {
    public static let reason =
        "delivery from the Mac app is not built yet. Use `node scripts/garmin-workouts/deliver.mjs WORKOUT.json` on this Mac."

    public init() {}

    public func deviceStatus() async -> DeviceStatus { .unavailable(reason: Self.reason) }
    public func deliver(_ workout: RunWorkout) async -> DeliveryReceipt { .notCopied(reason: Self.reason) }
}

// MARK: Reading a workout

extension RunWorkout {
    /// One line per step for a preview: "Interval 1000 m, pace 260-250 s/km".
    public var stepLines: [String] {
        steps.map { item in
            switch item {
            case .step(let s): Self.line(s)
            case .repeated(let n, let steps): "\(n) × [" + steps.map(Self.line).joined(separator: "; ") + "]"
            }
        }
    }

    static func number(_ x: Double) -> String {
        x.isFinite && x == x.rounded() && Swift.abs(x) < 1e15 ? String(Int(x)) : String(x)
    }

    static func line(_ s: WorkoutStep) -> String {
        let duration: String
        switch s.duration {
        case .seconds(let t):
            // Decoding accepts any number; the encoder owns the range checks.
            // Never trap on one that does not fit an Int.
            if t.isFinite, t >= 0, t < 1e9, t == t.rounded() {
                let total = Int(t)
                duration = total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s"
            } else {
                duration = "\(number(t)) s"
            }
        case .meters(let m):
            duration = "\(number(m)) m"
        }
        let target: String
        switch s.target {
        case nil: target = "open"
        case .paceSecondsPerKm(let v)?: target = "pace " + v.map(number).joined(separator: "-") + " s/km"
        case .bpm(let v)?: target = "HR " + v.map(number).joined(separator: "-") + " bpm"
        case .watts(let v)?: target = "power " + v.map(number).joined(separator: "-") + " W"
        }
        return "\(s.kind.rawValue.capitalized) \(duration), \(target)"
    }
}
