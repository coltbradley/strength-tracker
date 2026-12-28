// What the watch read of how a run was run: cadence, step, ground contact and
// the rest. Read apart from the activity's page, which does not wait for it.
//
// "The usual" needs many runs, and one hour of samples is about 200 KB. Each run
// is read once, worked down to a few kilobytes on this device (`RunFormDigest`)
// and kept in the account's own cache, so the next run costs one more read.

import Foundation

public protocol RunFormReads: Sendable {
    /// One run's samples. nil in `run` when it no longer counts or is no run.
    func runForm(id: String) async -> Cached<RunFormData>?
    /// The newest runs with a recorded cadence that started before `before`
    /// (an instant as the server wrote it; nil: all of them), at most `limit`, newest first.
    /// `digest` makes one run's from its samples; it is kept.
    func earlierRunForms(sports: [String], before: String?, limit: Int, digest: @escaping RunFormDigester) async -> RunFormHistory?
}

public typealias RunFormDigester = @Sendable (FormRun, [ActivityStream]) -> RunFormDigest

public struct FormRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sport: String
    public var startedAt: String
    public var distanceM: Double?

    public init(id: String, sport: String, startedAt: String, distanceM: Double?) {
        self.id = id
        self.sport = sport
        self.startedAt = startedAt
        self.distanceM = distanceM
    }

    enum CodingKeys: String, CodingKey { case id, sport, startedAt = "started_at", distanceM = "distance_m" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sport = try c.decode(String.self, forKey: .sport)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        distanceM = try c.lossyDouble(.distanceM)
    }
}

public struct RunFormData: Codable, Sendable, Equatable {
    public var run: FormRun?
    public var streams: [ActivityStream]
    /// Beat intervals were recorded: a chest strap was worn.
    public var hasBeats: Bool
    /// What the athlete said the heart rate came from (`activity_annotations.hr_source`).
    public var hrSource: String?

    public init(run: FormRun?, streams: [ActivityStream] = [], hasBeats: Bool = false, hrSource: String? = nil) {
        self.run = run
        self.streams = streams
        self.hasBeats = hasBeats
        self.hrSource = hrSource
    }
}

/// One run's form by speed and slope, small enough to keep for every run.
public struct RunFormDigest: Codable, Sendable, Equatable, Identifiable {
    /// Seconds and the mean over them.
    public struct Mean: Codable, Sendable, Equatable {
        public var s: Double
        public var m: Double
        public init(s: Double, m: Double) {
            self.s = s
            self.m = m
        }
    }

    /// The running at about one speed on about one slope.
    public struct Cell: Codable, Sendable, Equatable {
        public var grade: Int
        public var speed: Int
        /// The mean speed (m/s) and slope (rise over distance) in it.
        public var v: Double
        public var g: Double
        /// By channel name.
        public var means: [String: Mean]
        public init(grade: Int, speed: Int, v: Double, g: Double, means: [String: Mean]) {
            self.grade = grade
            self.speed = speed
            self.v = v
            self.g = g
            self.means = means
        }
    }

    public var id: String
    public var sport: String
    public var startedAt: String
    /// Balance was recorded, which only a strap or a pod does: its contact
    /// time and bounce are not the wrist's.
    public var hasPod: Bool
    public var cells: [Cell]
    /// By channel: how much it changes for a metre a second and for a slope of 1.
    public var slopes: [String: [Double]]

    public init(id: String, sport: String, startedAt: String, hasPod: Bool, cells: [Cell], slopes: [String: [Double]]) {
        self.id = id
        self.sport = sport
        self.startedAt = startedAt
        self.hasPod = hasPod
        self.cells = cells
        self.slopes = slopes
    }
}

public struct RunFormHistory: Sendable, Equatable {
    public var digests: [RunFormDigest]
    /// Some of the runs could not be read just now.
    public var isPartial: Bool
    public init(digests: [RunFormDigest], isPartial: Bool = false) {
        self.digests = digests
        self.isPartial = isPartial
    }
}
