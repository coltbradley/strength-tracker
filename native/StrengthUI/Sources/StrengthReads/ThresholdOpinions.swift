// The threshold heart rate two ways (`threshold_opinions`): worked out here from
// the athlete's own races and trials, and what their watch says. Two answers,
// never one mixed from both.

public struct ThresholdOpinions: Codable, Hashable, Sendable {
    public struct Ours: Codable, Hashable, Sendable {
        public var value: Double
        public var method: String
        public var measuredOn: String
        public var inUse: Bool
        enum CodingKeys: String, CodingKey { case value, method, measuredOn = "measured_on", inUse = "in_use" }
    }
    public struct Watch: Codable, Hashable, Sendable {
        public var value: Double
        public var measuredOn: String
        public var id: String
        public var inUse: Bool
        /// Not answered yet, so it can be taken.
        public var waiting: Bool
        enum CodingKeys: String, CodingKey { case value, waiting, measuredOn = "measured_on", id = "zone_set_id", inUse = "in_use" }
    }
    public var ours: Ours?
    public var watch: Watch?
    /// Within the beats a threshold is known to; nil unless there are both.
    public var agree: Bool?
}
