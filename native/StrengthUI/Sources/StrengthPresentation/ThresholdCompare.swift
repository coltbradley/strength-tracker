// The threshold heart rate worked out here, beside the watch's: two lines, one on
// whether they agree, and the athlete picks. Neither is corrected by the other.

import Foundation
import StrengthCore
import StrengthReads

public struct ThresholdCompare: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public enum Source: String, Sendable { case ours, watch }
        public var id: String { source.rawValue }
        public var source: Source
        public var title: String
        /// "168 bpm", "Not known yet".
        public var value: String
        public var detail: String
        public var inUse: Bool
        public var canTake: Bool
        /// Waits for an answer, so it can be left too.
        public var canLeave = false
    }
    public var rows: [Row]
    public var sentence: String
    /// The watch's own proposal, while it waits.
    public var waiting: String?

    public static let title = "Threshold heart rate, worked out twice"
    public static let note = "Yours is worked out from your own hard runs, without the watch's threshold, zones or training effect."

    /// nil until the watch has given a figure: ours alone is with the other thresholds.
    public static func build(_ o: ThresholdOpinions?) -> ThresholdCompare? {
        guard let o, let watch = o.watch else { return nil }
        func bpm(_ v: Double) -> Int { Int(v.rounded()) }
        let theirs = Row(source: .watch, title: "Your watch", value: "\(bpm(watch.value)) bpm", detail: "Its own estimate, read \(Dates.longDay(watch.measuredOn)). It does not say how it was measured.",
                         inUse: watch.inUse, canTake: watch.waiting && !watch.inUse, canLeave: watch.waiting)
        guard let ours = o.ours else {
            return ThresholdCompare(rows: [Row(source: .ours, title: "Your own runs", value: "Not known yet", detail: "It takes a race of 30 to 60 minutes, or a 30-minute time trial.", inUse: false, canTake: false), theirs],
                                    sentence: "Your own runs cannot check the watch yet.", waiting: watch.waiting ? watch.id : nil)
        }
        let how = ours.method == "tt_30min" ? "From your 30-minute time trial" : "From your races of 30 to 60 minutes", by = abs(bpm(ours.value) - bpm(watch.value))
        return ThresholdCompare(
            rows: [Row(source: .ours, title: "Your own runs", value: "\(bpm(ours.value)) bpm", detail: "\(how), \(Dates.longDay(ours.measuredOn)).", inUse: ours.inUse, canTake: !ours.inUse), theirs],
            sentence: o.agree == true ? "They agree." : "They differ by \(by) bpm. A hard run of your own is the better evidence.", waiting: watch.waiting ? watch.id : nil)
    }
}
