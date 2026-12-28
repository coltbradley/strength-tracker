import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let denver = TimeZone(identifier: "America/Denver")!

private func anchor(_ kind: String, _ value: Double?, method: String = "lab", stale: String? = nil, gap: Int? = 3, age: Int = 20,
                    source: String? = nil, inUse: Bool = true, by: String = "athlete") -> ZoneAnchor {
    ZoneAnchor(id: "\(kind)-\(source ?? "")", anchor: kind, method: method, confidence: "high", value: value, dPrimeM: nil, wPrimeJ: nil, powerSource: source,
               inUse: inUse, measuredOn: "2026-11-01", ageDays: age, longestGapDays: gap, stale: stale != nil, staleReason: stale, note: nil,
               proposedBy: by, confirmedAt: "2026-11-02T03:00:00+00:00")
}

private func waiting(_ kind: String, _ value: Double, current: Double? = nil, by: String = "engine") -> ZoneProposal {
    ZoneProposal(id: "p-\(kind)", anchor: kind, method: "training_bests", confidence: "medium", value: value, dPrimeM: nil, wPrimeJ: nil, powerSource: nil,
                 measuredOn: "2026-12-05", note: nil, proposedBy: by, proposedAt: "2026-12-06T04:10:00+00:00",
                 currentValue: current, currentMeasuredOn: current == nil ? nil : "2026-09-12")
}

private func model(hr: ZoneSetVerdict? = nil, speed: ZoneSetVerdict? = nil, power: ZoneSetVerdict? = nil, source: String? = nil,
                   _ anchors: [ZoneAnchor] = [], _ proposals: [ZoneProposal] = []) -> RunningZonesModel {
    RunningZonesModel.build(RunningZones(
        zones: AthleteZones(powerSource: source, hr: hr, speed: speed, power: power, noise: ZoneNoise(hrBpm: 3, csPct: 2.5)),
        anchors: anchors, proposals: proposals), timeZone: denver)
}

private func bands(_ edges: [Double], estimated: Bool? = nil) -> ZoneSetVerdict {
    ZoneSetVerdict(outcome: "ok", zones: edges.indices.map { ZoneBand(zone: $0 + 1, low: edges[$0], high: $0 + 1 < edges.count ? edges[$0 + 1] : nil) }, estimated: estimated)
}

@Suite("Running zones")
struct RunningZonesTests {
    @Test("no thresholds: each is not set, no table has rows, and each says why")
    func none() {
        let m = model()
        #expect(m.thresholds.map(\.name) == ["Critical speed", "Aerobic threshold", "Lactate threshold", "Critical power"])
        #expect(m.thresholds.allSatisfy { $0.value == "Not set" && !$0.isSet && $0.staleness == nil })
        #expect(m.tables.allSatisfy { $0.rows.isEmpty && $0.lines.count == 1 })
        #expect(m.tables[2].lines == ["None: you have not chosen a power source."])
        #expect(m.proposals.isEmpty)
    }

    @Test("a threshold shows how it was measured, who confirmed it in the account's zone, and when it goes stale")
    func fresh() {
        let m = model([anchor("lthr", 168, method: "tt_30min", by: "engine")])
        let t = m.thresholds[2]
        #expect(t.value == "168 bpm" && !t.isStale)
        #expect(t.lines == ["Measured from a 30-minute time trial, Sun 1 Nov 2026. High confidence.",
                            "Worked out from your runs, confirmed by you Sun 1 Nov 2026."])
        #expect(t.staleness == "20 days old. It goes stale after 12 weeks, or after 14 days without a run. Longest break since: 3 days.")
    }

    @Test("a stale threshold says why, and the zones from it carry the warning")
    func stale() {
        let m = model(speed: bands([0, 3.2, 3.5, 3.8, 4.1]), [
            anchor("critical_speed", 4, stale: "running_gap_since", gap: 21), anchor("lthr", 168, stale: "older_than_12_weeks", age: 100),
        ])
        #expect(m.thresholds[0].isStale && m.thresholds[0].staleness == "Stale: 21 days without a run since it was measured. Worth a retest.")
        #expect(m.thresholds[2].staleness?.contains("100 days old") == true)
        #expect(m.tables[1].lines.contains("Your critical speed is stale, so these zones may be out of date."))
    }

    @Test("heart rate zones are the server's edges, name both thresholds, and never overlap by a beat")
    func heartRate() {
        let m = model(hr: bands([0, 126, 140, 160, 168]), [anchor("aet_hr", 140), anchor("lthr", 168)])
        #expect(m.tables[0].rows.map(\.range) == ["under 126 bpm", "126 to 139 bpm", "140 to 159 bpm", "160 to 167 bpm", "168 bpm and up"])
        #expect(m.tables[0].lines.first == "From your aerobic threshold, 140 bpm, and your lactate threshold, 168 bpm.")
        #expect(m.tables[0].lines.last == "The edges are soft: 3 bpm either way is ordinary variation.")
    }

    @Test("an estimated boundary, a missing upper half and an age-based threshold are said")
    func estimates() {
        #expect(model(hr: bands([0, 143, 151, 160, 168], estimated: true), [anchor("lthr", 168)]).tables[0].lines.contains(ZoneTimeModel.estimatedLine))
        let maf = model(hr: bands([0, 130, 145], estimated: false), [anchor("aet_hr", 145, method: "maf")])
        #expect(maf.tables[0].lines.contains(ZoneTimeModel.noUpperZones))
        #expect(maf.tables[0].lines.contains("Your aerobic threshold is estimated from your age, not measured."))
        #expect(maf.thresholds[1].lines[0].hasPrefix("Estimated from your age (180 minus age), "))
    }

    @Test("thresholds too close together give no heart rate zones and name both")
    func blocked() {
        let m = model(hr: ZoneSetVerdict(outcome: "block", zones: nil), [anchor("aet_hr", 162), anchor("lthr", 168)])
        #expect(m.tables[0].rows.isEmpty)
        #expect(m.tables[0].lines == ["Your aerobic threshold (162 bpm) is too close to your lactate threshold (168 bpm) to set zones between them. Check both."])
        #expect(m.thresholds[1].isSet && m.thresholds[2].isSet)
    }

    @Test("the watch's own threshold is said to be the watch's, waiting and confirmed, and never measured")
    func watch() {
        var p = waiting("lthr", 168)
        p.method = "watch_estimate"
        p.confidence = "low"
        let w = model([], [p]).proposals[0].lines, t = model([anchor("lthr", 168, method: "watch_estimate", by: "engine")]).thresholds[2].lines
        #expect(w[0].hasPrefix("Estimated by your Garmin watch, read ") && w[0].hasSuffix("Low confidence."), "\(w)")
        #expect(w.contains("Taken from your watch Sat 5 Dec 2026."), "\(w)")
        #expect(t[0].hasPrefix("Estimated by your Garmin watch, read Sun 1 Nov 2026.") && t[1] == "Taken from your watch, confirmed by you Sun 1 Nov 2026.", "\(t)")
    }

    @Test("a waiting proposal stays out of the thresholds and the zones, beside what it would replace")
    func proposal() {
        let m = model([anchor("lthr", 168)], [waiting("critical_speed", 4.0), waiting("lthr", 172, current: 168, by: "coach")])
        #expect(m.proposals.map(\.proposed) == ["Proposed: 4:10 /km", "Proposed: 172 bpm"])
        #expect(m.proposals.map(\.current) == ["Now: not set", "Now: 168 bpm, from Sat 12 Sep 2026"])
        // 04:10 UTC on 6 Dec is still 5 Dec in Denver.
        #expect(m.proposals[0].lines.contains("Worked out from your runs Sat 5 Dec 2026."))
        #expect(m.proposals[1].lines.contains("Proposed by the coach Sat 5 Dec 2026."))
        #expect(m.thresholds[0].value == "Not set" && m.thresholds[0].lines.contains("A proposed value is waiting. It is not used."))
        #expect(m.thresholds[2].value == "168 bpm")
        #expect(m.tables[1].rows.isEmpty && m.tables[1].lines == ["None until a critical speed is confirmed. A proposed value is waiting, and sets no zones."])
    }

    @Test("pace zones run slow to fast")
    func pace() {
        let m = model(speed: bands([0, 3.2, 3.52, 3.8, 4.08]), [anchor("critical_speed", 4)])
        #expect(m.tables[1].rows.map(\.range) == ["slower than 5:13 /km", "5:13 to 4:44 /km", "4:44 to 4:23 /km", "4:23 to 4:05 /km", "4:05 /km and faster"])
    }

    @Test("critical power from the other source is kept, marked unused, and sets no zones")
    func otherPower() {
        let m = model(source: "developer", [anchor("critical_power", 280, method: "cp_efforts", source: "native", inUse: false)])
        #expect(m.thresholds[3].value == "280 W" && m.thresholds[3].lines[0].hasPrefix("Kept but not used"))
        #expect(m.tables[2].rows.isEmpty && m.tables[2].lines[0].contains("Stryd or another footpod"))
    }

    @Test("an unreadable value is unknown, never zero")
    func unknown() {
        #expect(model([anchor("lthr", nil)]).thresholds[2].value == "unknown")
    }

    @Test("the fixture shows a stale threshold, one not set and a proposal")
    func fixture() async throws {
        let m = RunningZonesModel.build(try #require(await FixtureReads().runningZones()).value, timeZone: denver)
        #expect(m.proposals.count == 1 && m.thresholds.filter(\.isStale).count == 1 && m.tables[0].rows.count == 5)
    }
}
