// Made-up zones for the Mac shell, previews and tests. They hold the awkward
// cases on purpose: a stale threshold, one never set, a proposal waiting. No
// real person's data.

import Foundation

extension FixtureReads: RunningZonesReads {
    public func runningZones() async -> Cached<RunningZones>? { wrap(FixtureZones.shared.now) }

    public static let zones = RunningZones(
        zones: AthleteZones(
            powerSource: nil,
            hr: ZoneSetVerdict(outcome: "ok", zones: [
                ZoneBand(zone: 1, low: 0, high: 143), ZoneBand(zone: 2, low: 143, high: 151), ZoneBand(zone: 3, low: 151, high: 160),
                ZoneBand(zone: 4, low: 160, high: 168), ZoneBand(zone: 5, low: 168, high: nil),
            ], estimated: true),
            speed: ZoneSetVerdict(outcome: "ok", zones: [
                ZoneBand(zone: 1, low: 0, high: 3.12), ZoneBand(zone: 2, low: 3.12, high: 3.432), ZoneBand(zone: 3, low: 3.432, high: 3.705),
                ZoneBand(zone: 4, low: 3.705, high: 3.978), ZoneBand(zone: 5, low: 3.978, high: nil),
            ]),
            power: nil, noise: ZoneNoise(hrBpm: 3, csPct: 2.5)
        ),
        anchors: [
            ZoneAnchor(id: "z-1", anchor: "critical_speed", method: "time_trials", confidence: "high", value: 3.9, dPrimeM: 210,
                       wPrimeJ: nil, powerSource: nil, inUse: true, measuredOn: "2026-11-01", ageDays: 37, longestGapDays: 4,
                       stale: false, staleReason: nil, note: nil, proposedBy: "athlete", confirmedAt: "2026-11-01T18:00:00+00:00"),
            ZoneAnchor(id: "z-2", anchor: "lthr", method: "tt_30min", confidence: "high", value: 168, dPrimeM: nil,
                       wPrimeJ: nil, powerSource: nil, inUse: true, measuredOn: "2026-08-30", ageDays: 100, longestGapDays: 9,
                       stale: true, staleReason: "older_than_12_weeks", note: nil, proposedBy: "coach", confirmedAt: "2026-08-31T08:00:00+00:00"),
        ],
        proposals: [
            ZoneProposal(id: "z-3", anchor: "aet_hr", method: "hr_drift", confidence: "medium", value: 149, dPrimeM: nil, wPrimeJ: nil,
                         powerSource: nil, measuredOn: "2026-12-05", note: nil, proposedBy: "engine", proposedAt: "2026-12-06T04:10:00+00:00",
                         currentValue: nil, currentMeasuredOn: nil),
        ],
        timeline: zoneTimeline,
        opinions: ThresholdOpinions(ours: .init(value: 168, method: "tt_30min", measuredOn: "2026-08-30", inUse: true),
                                    watch: .init(value: 174, measuredOn: "2026-12-07", id: "z-w", inUse: false, waiting: true), agree: false)
    )
}
