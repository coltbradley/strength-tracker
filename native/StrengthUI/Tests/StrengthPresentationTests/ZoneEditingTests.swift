import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"
private let denver = TimeZone(identifier: "America/Denver")!

@Suite("Changing the zones")
struct ZoneDraftTests {
    /// A tested threshold at 165 and a drift test at 140.
    private func zones(_ low: [Double] = [0, 126, 140, 157, 165], anchors: [String] = ["aet_hr", "lthr", "critical_speed"]) -> RunningZones {
        RunningZones(zones: AthleteZones(powerSource: nil, hr: anchors.contains("lthr") ? FixtureZones.bands(low) : nil, speed: nil, power: nil, noise: nil),
                     anchors: anchors.map { a in
                         ZoneAnchor(id: a, anchor: a, method: "lab", confidence: "high", value: a == "critical_speed" ? 4 : a == "lthr" ? 165 : 140, dPrimeM: nil, wPrimeJ: nil,
                                    powerSource: nil, inUse: true, measuredOn: "2026-10-01", ageDays: 60, longestGapDays: 3, stale: false, staleReason: nil, note: nil,
                                    proposedBy: "athlete", confirmedAt: "2026-10-01T12:00:00Z")
                     }, proposals: [])
    }

    @Test("moving the top of zone 2 takes its start along, and leaves the tested threshold alone")
    func easy() {
        var d = ZoneDraft(zones(), today: today) { "id" }
        #expect(d.problem == "Nothing is changed yet." && d.edges == [126, 140, 157, 165])
        d.move(2, to: 146)
        #expect(d.edges == [131, 146, 157, 165] && d.problem == nil)
        #expect(d.edits == [ZoneEdit(id: "id", anchor: "aet_hr", method: "by_hand", input: ["bpm": 146, "zone_floor": 131])])
        // Every number shown is a beat of the row it is about.
        #expect((1...4).map(d.end) == [130, 145, 156, 165])
        #expect(d.rows.map(\.range) == ["under 131 bpm", "131 to 145 bpm", "146 to 156 bpm", "157 to 164 bpm", "165 bpm and up"])
    }

    @Test("an edge moved by hand stays when its neighbour moves")
    func held() {
        var d = ZoneDraft(zones(), today: today)
        d.move(1, to: 120)
        d.move(2, to: 146)
        #expect(d.edges == [120, 146, 157, 165])
    }

    @Test("edges out of order are refused in words")
    func order() {
        var d = ZoneDraft(zones(), today: today)
        d.move(2, to: 160)
        #expect(d.problem == "There is no zone 3 left: zone 2 ends at 159 bpm, and zone 3 at 156 bpm.")
    }

    @Test("filled in from the highest heart rate it says so to the server; moved after, it is by hand")
    func highest() {
        var d = ZoneDraft(zones(), today: today)
        d.fill(highest: 190)
        #expect(d.edges == [137, 156, 165, 175] && d.warns != nil)
        #expect(d.edits.map(\.anchor) == ["aet_hr", "lthr"] && d.edits.allSatisfy { $0.method == "max_hr" && $0.input == ["max_bpm": 190] })
        d.move(4, to: 178)
        #expect(d.edits.allSatisfy { $0.method == "by_hand" } && d.warns == nil)
    }

    @Test("a threshold pace alone sends a speed, and no heart rate")
    func pace() {
        var d = ZoneDraft(zones(), today: today)
        #expect(d.pace == 250)
        d.pace = 240
        #expect(d.edits.count == 1 && d.edits[0].anchor == "critical_speed" && d.edits[0].input == ["speed_mps": 4.167])
        DistanceUnit.$override.withValue(.mi) {
            var m = ZoneDraft(zones(), today: today)
            #expect(m.pace == 402)
            m.pace = 390
            #expect(m.edits[0].input == ["speed_mps": 4.127])
        }
    }

    /// The top of zone 2 at 140 and a threshold pace, and no threshold heart rate: three bands, the third open.
    private func noThreshold() -> RunningZones {
        var z = zones(anchors: ["aet_hr", "critical_speed"])
        z.zones.hr = FixtureZones.bands([0, 126, 140])
        return z
    }

    @Test("only what the athlete touched is written: a pace alone never makes up a threshold")
    func onlyTouched() {
        var d = ZoneDraft(noThreshold(), today: today)
        #expect(d.edits.isEmpty && d.problem == "Nothing is changed yet.", "an untouched sheet: \(d.edits)")
        d.pace = 240
        #expect(d.edits.map(\.anchor) == ["critical_speed"] && d.problem == nil, "\(d.edits)")
        var top = ZoneDraft(noThreshold(), today: today)
        top.move(2, to: 146)
        #expect(top.edits.map(\.anchor) == ["aet_hr"], "\(top.edits)")
        // A threshold alone: the end of zone 2 is the server's estimate, and stays one.
        var low = ZoneDraft(zones([0, 140, 149, 157, 165], anchors: ["lthr"]), today: today)
        #expect(low.edits.isEmpty && low.problem == "Nothing is changed yet.", "\(low.edits)")
        low.move(4, to: 170)
        #expect(low.edits.map(\.anchor) == ["lthr"], "\(low.edits)")
        // No zones at all: nothing is saved by opening the sheet.
        let none = ZoneDraft(zones(anchors: []), today: today)
        #expect(none.edits.isEmpty && none.problem == "Nothing is changed yet.", "\(none.edits)")
    }

    @Test("an estimate is shown as one, follows what is known, and is saved once it is moved")
    func estimates() {
        var d = ZoneDraft(noThreshold(), today: today)
        #expect(d.label(2) == "139 bpm" && d.label(4) == "about 159 bpm, not set" && d.estimates?.contains("no threshold heart rate") == true)
        #expect(d.rows.map(\.range) == ["under 126 bpm", "126 to 139 bpm", "140 bpm and up"], "the zones there are")
        #expect(d.canMove(1) && !d.canMove(3))
        d.move(3, to: 150)
        #expect(d.edits.isEmpty, "the start of zone 4 belongs to a threshold")
        d.move(4, to: 166)
        #expect(d.edits.map(\.anchor) == ["lthr"] && d.estimates == nil && d.rows.count == 5 && d.label(4) == "166 bpm")
        // Moved and moved back it was still said; a threshold that is there and ends where it did is no change.
        var back = ZoneDraft(noThreshold(), today: today)
        back.move(4, to: 160)
        back.move(4, to: 159)
        #expect(back.edits.map(\.input["bpm"]) == [159])
        back = ZoneDraft(zones(), today: today)
        back.move(4, to: 170)
        back.move(4, to: 165)
        #expect(back.edits.isEmpty && back.problem == "Nothing is changed yet.")
        // The server's estimate below a threshold: 85 and 90% of it.
        var low = ZoneDraft(zones([0, 140, 149, 157, 165], anchors: ["lthr"]), today: today)
        low.move(4, to: 170)
        #expect(low.edges == [145, 153, 162, 170] && low.label(2) == "about 152 bpm, not set")
        // Zones that contradict each other hold up no pace, and one edge mends them.
        var bad = zones()
        bad.zones.hr = ZoneSetVerdict(outcome: "block", zones: nil)
        bad.anchors[0].value = 160
        var mend = ZoneDraft(bad, today: today)
        mend.pace = 240
        #expect(mend.problem == nil && mend.edits.map(\.anchor) == ["critical_speed"])
        mend.move(2, to: 150)
        #expect(mend.problem == nil && mend.edits.map(\.anchor) == ["aet_hr", "critical_speed"])
    }

    @Test("what counts from when is said before saving")
    func counts() {
        var d = ZoneDraft(zones(), today: today)
        #expect(d.counts.hasPrefix("Runs from today count in these zones. Earlier runs keep the zones they had"))
        d.from = "2026-11-02"
        #expect(d.counts.hasPrefix("Runs from Mon 2 Nov 2026 count"))
        let first = ZoneDraft(zones(anchors: []), today: today)
        #expect(first.counts == "You had no zones, so all your runs count in these." && first.edges.count == 4)
    }

    @Test("the demo takes an edit and a proposal, and keeps the change")
    func demo() async throws {
        let store = FixtureZones()
        store.set([ZoneEdit(id: "n", anchor: "aet_hr", method: "by_hand", input: ["bpm": 149, "zone_floor": 134])], from: today)
        #expect(store.now.zones.hr?.zones?[1] == ZoneBand(zone: 2, low: 134, high: 149) && store.now.timeline?.last?.changed == ["n"])
        store.answer("z-3", takes: false)
        #expect(store.now.proposals.isEmpty && store.now.zones.hr?.zones?[1].high == 149)
    }
}

@Suite("Threshold two ways")
struct ThresholdCompareTests {
    @Test("both side by side, one line on whether they agree, and only what is not in use can be taken")
    func both() throws {
        var o = try #require(FixtureReads.zones.opinions)
        let c = try #require(ThresholdCompare.build(o))
        #expect(c.sentence.hasPrefix("They differ by 6 bpm.") && c.rows.map(\.value) == ["168 bpm", "174 bpm"])
        #expect(c.rows.map(\.inUse) == [true, false] && c.rows.map(\.canTake) == [false, true] && c.waiting == "z-w")
        o.agree = true
        #expect(ThresholdCompare.build(o)?.sentence == "They agree.")
        o.ours = nil
        #expect(ThresholdCompare.build(o)?.rows.first?.value == "Not known yet")
        o.watch = nil
        #expect(ThresholdCompare.build(o) == nil && ThresholdCompare.build(nil) == nil)
    }

    @Test("the watch's figure can be left, and taking ours leaves it too")
    func leave() throws {
        let c = try #require(ThresholdCompare.build(FixtureReads.zones.opinions))
        #expect(c.rows.map(\.canLeave) == [false, true])
        var store = FixtureZones()
        store.answer("z-w", takes: false)
        #expect(ThresholdCompare.build(store.now.opinions)?.rows.allSatisfy { !$0.canLeave && !($0.source == .watch && $0.canTake) } == true)
        #expect(ThresholdCompare.build(store.now.opinions)?.waiting == nil && store.now.opinions?.ours?.inUse == true)
        store = FixtureZones()
        store.set([ZoneEdit(id: "o", anchor: "lthr", method: "from_runs", input: [:])], from: today)
        #expect(store.now.opinions?.watch?.waiting == false)
    }

    @Test("the demo takes the watch's and goes back to ours")
    func demo() {
        let store = FixtureZones()
        store.answer("z-w", takes: true)
        #expect(store.now.opinions?.watch?.inUse == true && store.now.zones.hr?.zones?[3].high == 174)
        store.set([ZoneEdit(id: "o", anchor: "lthr", method: "from_runs", input: [:])], from: today)
        #expect(store.now.opinions?.ours?.inUse == true && store.now.anchors.first { $0.anchor == "lthr" }?.method == "tt_30min")
    }
}

@Suite("How the zones have changed")
struct ZoneHistoryTests {
    @Test("each edge is a step over time, and each change says what and why")
    func demo() throws {
        let h = try #require(ZoneHistory.build(FixtureReads.zoneTimeline, today: today))
        #expect(h.sentence == "The top of your zone 2 went from 146 to 150 bpm since Sun 12 Apr 2026.")
        let heart = try #require(h.charts.first), end = try #require(Dates.dayNumber(today))
        // Two stretches of each of four edges: the third change moved only the pace.
        #expect(heart.steps.count == 8 && heart.moved.count == 1 && heart.steps.filter { $0.to > end }.count == 4)
        // The critical speed's shares are never drawn as zone 2's pace.
        #expect(h.charts.map(\.kind) == [.heart])
        // The list on the same page says "134 to 150 bpm".
        #expect(heart.steps.first { heart.names[$0.id] == "Zone 2 ends" }?.value == 150 && heart.steps.first { heart.names[$0.id] == "Threshold" }?.value == 168)
        #expect(Set(heart.names.values) == ["Zone 2 ends", "Threshold"])
        #expect(h.entries.map(\.day) == ["Sun 1 Nov 2026", "Mon 31 Aug 2026", "Sun 12 Apr 2026"])
        #expect(h.entries[1].lines == ["Threshold heart rate 163 to 168 bpm, from a 30-minute time trial."])
        #expect(h.entries[2].lines == ["Threshold heart rate 163 bpm, from your highest heart rate.", "Threshold pace 4:34 /km, from a race."])
    }

    @Test("one set is no history, and one taken back is said")
    func edges() {
        #expect(ZoneHistory.build(Array(FixtureReads.zoneTimeline.prefix(1)), today: today) == nil)
        var back = FixtureReads.zoneTimeline
        back.append(ZoneChange(from: "2026-12-01", isFirst: false, hr: nil, speed: back[2].speed, changed: [], anchors: [back[2].anchors[1]]))
        let h = ZoneHistory.build(back, today: today)
        // Without heart-rate zones the pace zones are the zones.
        let only = ZoneHistory.build(FixtureReads.zoneTimeline.map { c in ZoneChange(from: c.from, isFirst: c.isFirst, hr: nil, speed: c.speed, changed: c.changed, anchors: c.anchors) }, today: today)
        #expect(only?.charts.map(\.kind) == [.pace] && only?.charts[0].moved == [Dates.dayNumber("2026-11-01")!])
        #expect(only?.sentence == "The top of your zone 2 went from 5:11 /km to 4:51 /km since Sun 12 Apr 2026.")
        #expect(h?.entries.first?.lines == ["A threshold was taken back."])
        #expect(h?.charts.first?.names.isEmpty == true)
    }
}

@Suite("Zones in training")
struct PlannedRunZoneTests {
    private let zones = AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 126, 140, 157, 165]), speed: FixtureZones.bands([0, 3.2, 3.52, 3.8, 4.08]), power: nil, noise: nil)
    private func run(_ title: String, _ labels: [String] = [], target: String? = nil) -> RunContent { RunContent(plannedOn: today, title: title, target: target, sourceLabels: labels) }

    @Test("an easy run and a threshold run get their range, nothing else does")
    func meant() {
        // Never the critical speed's share as zone 2's pace, nor a pace at another heart rate.
        #expect(PlannedRunZone.build(run("Easy", ["easy"]), zones: zones)?.text == "Up to 139 bpm.")
        let two = Fitness.ZonePace(zone: 2, bpm: 139, speed: 1_000 / 361, isTrail: false), old = Fitness.ZonePace(zone: 2, bpm: 138, speed: 2.7, isTrail: false)
        #expect(PlannedRunZone.build(run("Easy", ["easy"]), zones: zones, lately: [two])?.text == "Up to 139 bpm. Lately that is slower than about 6:01 /km on the flat.")
        #expect(PlannedRunZone.build(run("Easy", ["easy"]), zones: zones, lately: [old])?.text == "Up to 139 bpm.")
        #expect(PlannedRunZone.build(run("Easy", ["easy"]), zones: AthleteZones(powerSource: nil, hr: nil, speed: zones.speed, power: nil, noise: nil))?.text == "On the flat, slower than 4:44 /km.")
        #expect(PlannedRunZone.build(run("3 x 10 min threshold", ["key"]), zones: zones)?.text == "157 to 164 bpm once you are into it. On the flat, 4:23 to 4:05 /km.")
        #expect(PlannedRunZone.build(run("Long run", ["long"]), zones: zones) == nil)
        #expect(PlannedRunZone.build(run("Easy", ["easy", "race"]), zones: zones) == nil)
        #expect(PlannedRunZone.build(run("Easy", ["easy"]), zones: nil) == nil)
    }

    @Test("the coach's own figure stands alone")
    func coach() {
        #expect(PlannedRunZone.build(run("Easy", ["easy"], target: "5:40 to 6:00"), zones: zones) == nil)
        #expect(PlannedRunZone.build(run("Easy", ["easy"], target: "under 135 bpm"), zones: zones) == nil)
        #expect(PlannedRunZone.build(run("Easy", ["easy"], target: "RPE 3"), zones: zones) != nil)
    }

    @Test("afterwards, how long it was held, only with a chest strap")
    func held() {
        let time = FixtureReads.zoneTime(3_000, 0, [1_800, 660, 540, 0, 0])
        #expect(PlannedRunZone.held(.easy, time, isStrap: true) == "Up to 139 bpm for 41 of 50 min.")
        #expect(PlannedRunZone.held(.easy, FixtureReads.zoneTime(3_000, 0, [2_000, 1_000, 0, 0, 0]), isStrap: true) == "Up to 139 bpm all the way.")
        #expect(PlannedRunZone.held(.threshold, FixtureReads.zoneTime(3_000, 0, [1_000, 200, 500, 1_080, 220]), isStrap: true) == "18 min in zone 4, and 4 min above it.")
        #expect(PlannedRunZone.held(.easy, time, isStrap: false) == nil)
        #expect(PlannedRunZone.held(.easy, FixtureReads.zoneTime(3_000, 1_500, [1_000, 500, 0, 0, 0]), isStrap: true) == nil)
    }

    @Test("the same runs by today's zones only where that differs")
    func compare() async throws {
        let window = LookBack.quarter.window(today), data = try #require(await FixtureReads().runIntensity(window)).value
        let own = RunIntensityModel.build(data, timeZone: denver), now = RunIntensityModel.build(data, timeZone: denver, inTodays: true)
        #expect(own.canCompare && now.canCompare && own.segments != now.segments && own.runs.count == now.runs.count)
        #expect(own.notes.first?.contains("the zones you had that day") == true && now.notes.first?.contains("the zones you have today") == true)
        var same = data
        same.inTodays = data.runs
        #expect(!RunIntensityModel.build(same, timeZone: denver).canCompare)
    }

    @Test("only a threshold out of date is said beside the zones")
    func stale() {
        let m = RunningZonesModel.build(FixtureReads.zones, timeZone: denver)
        #expect(m.stale == "Your threshold heart rate is out of date, so these may be too. Worth a retest." && m.zones.count == 5)
    }

    @Test("one pace for the top of zone 2, on every page and in every range")
    func onePace() async throws {
        let reads = FixtureReads(), own = FixtureReads.zones
        let found = try #require(await FitnessLoad.inZones(reads, today: today, timeZone: denver)), two = try #require(found.paces.first { $0.zone == 2 })
        for range in LookBack.allCases {
            let page = try #require(await FitnessLoad.fitness(reads, range: range, today: today, timeZone: denver)).value.model
            #expect(page.held.first?.sentence.contains(two.pace) == true && page.held.first?.sentence == found.held?.sentence, "\(range)")
        }
        let m = RunningZonesModel.build(own, timeZone: denver, lately: found.paces)
        #expect(m.zones[1].ranges.last == "about \(two.pace) lately" && m.latelyNote != nil)
        // The critical speed's paces stand apart, threshold and faster only.
        #expect(m.hard.map(\.title) == ["Paces for hard running"] && m.hard[0].rows.map(\.label) == ["Threshold", "Faster than threshold"] && !m.basis.joined().contains("threshold pace"))
        #expect(!m.hard[0].rows.contains { r in m.zones.contains { $0.ranges.contains(r.range) } })
        // So do the critical power's.
        var both = own
        both.zones.power = FixtureZones.bands([0, 208, 229, 247, 265])
        let w = RunningZonesModel.build(both, timeZone: denver)
        #expect(w.hard.map(\.title) == ["Paces for hard running", "Power for hard running"] && w.zones.map(\.ranges.count) == [1, 1, 1, 1, 1])
        // A pace at an edge since moved is not that zone's.
        #expect(RunningZonesModel.build(own, timeZone: denver, lately: [.init(zone: 2, bpm: 140, speed: 2.8, isTrail: false)]).zones[1].ranges.count == 1)
        // Only pace zones: they are the zones.
        var bare = own
        bare.zones.hr = nil
        let p = RunningZonesModel.build(bare, timeZone: denver)
        #expect(p.hard.isEmpty && p.zones.count == 5 && p.zones[1].ranges[0].contains("/km") && p.basis.joined().contains("threshold pace"))
    }

    @Test("a waiting proposal is one quiet line")
    func suggestion() {
        #expect(RunningZonesModel.suggestion(FixtureReads.zones) == "Your recent runs suggest that your zone 2 ends at 148 bpm.")
    }
}
