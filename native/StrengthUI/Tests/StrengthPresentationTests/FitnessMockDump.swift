import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Test(.enabled(if: ProcessInfo.processInfo.environment["FITNESS_DUMP"] != nil)) func fitnessDump() async throws {
    let reads = FixtureReads(), today = "2026-12-08"
    let f = try #require(await FitnessLoad.fitness(reads, range: .year, today: today, timeZone: utc)).value.model
    let c = try #require(await FitnessLoad.climbs(reads, range: .year, today: today, timeZone: utc)).value.model
    let i = InjuryTimeline.build(try #require(await reads.injuryTimeline(.ending(today, weeks: 26))).value, timeZone: utc)
    func trend(_ t: Fitness.Trend?) -> [String: Any] {
        guard let t else { return [:] }
        return ["sentence": t.sentence, "key": t.key, "dots": t.dots.map { [Double($0.day), $0.value] }, "levels": t.levels.map { ["from": $0.from, "to": $0.to, "value": $0.value] },
                "domain": [t.axis.domain.lowerBound, t.axis.domain.upperBound], "ticks": t.axis.ticks.map { ["day": $0.day, "label": $0.label] }, "rows": t.rows.map { [$0.title, $0.text] }]
    }
    func pass(_ p: Climbs.Pass) -> [String: Any] { ["day": p.day, "s": p.seconds, "when": p.when, "time": p.time, "rate": p.rate, "against": p.against ?? ""] }
    func axis(_ a: MonthAxis) -> [String: Any] { ["domain": [a.domain.lowerBound, a.domain.upperBound], "ticks": a.ticks.map { ["day": $0.day, "label": $0.label] }] }
    func held(_ h: Fitness.Held) -> [String: Any] {
        ["title": h.title, "sentence": h.sentence, "note": h.note ?? "", "key": h.key, "dots": h.dots.map { [Double($0.day), $0.value] }, "axis": axis(h.axis), "runs": h.rows.count,
         "steps": h.steps.map { [$0.when, $0.pace, $0.change, $0.isClear ? "1" : ""] }, "lines": h.lines.map { $0.levels.map { [Double($0.day), $0.value, $0.quick, $0.slow] } }]
    }
    let own = FixtureReads.zones, lately = await FitnessLoad.inZones(reads, today: today, timeZone: utc), model = RunningZonesModel.build(own, timeZone: utc, lately: lately?.paces ?? []), history = try #require(ZoneHistory.build(FixtureReads.zoneTimeline, today: today))
    var draft = ZoneDraft(own, today: today)
    draft.move(2, to: 149)
    let zones: [String: Any] = [
        "zones": model.zones.map { ["\($0.id)"] + $0.ranges }, "hard": model.hard.map { t in ["title": t.title, "rows": t.rows.map { [$0.label, $0.range] }, "lines": t.lines] as [String: Any] }, "held": lately?.held.map(held) ?? [:], "basis": [model.latelyNote, model.stale].compactMap { $0 }, "sentence": history.sentence, "axis": axis(history.axis), "note": ZoneHistory.note,
        "charts": history.charts.map { c in ["title": c.title, "steps": c.steps.map { [Double($0.edge), Double($0.from), Double($0.to), $0.value] }, "names": c.steps.compactMap { s in c.names[s.id].map { [$0, "\(s.value)"] } }] as [String: Any] },
        "entries": history.entries.map { [$0.day] + $0.lines }, "edges": (1...4).map(draft.end), "rows": draft.rows.map { [$0.label, $0.range] }, "counts": draft.counts,
    ]
    let out: [String: Any] = [
        "zones": zones, "compare": ThresholdCompare.build(own.opinions).map { c in ["sentence": c.sentence, "note": ThresholdCompare.note, "rows": c.rows.map { [$0.title, $0.value, $0.detail, $0.inUse ? "In use" : $0.canTake ? "Use this one" : ""] }] as [String: Any] } ?? [:],
        "held": f.held.map(held), "heldMissing": f.heldMissing, "suggestion": f.suggestion ?? "", "drift": trend(f.drift), "hearts": f.hearts, "effortsNote": Fitness.effortsNote,
        "distances": f.distances.map { [$0.id, $0.value, $0.pace, $0.when] }, "times": f.times.map { [$0.id, $0.value, $0.pace, $0.when] },
        "critical": f.criticalSpeed.map { [$0.label, $0.value, $0.detail ?? ""] } ?? [],
        "climbs": c.climbs.map { x in ["title": x.title, "about": x.about, "count": x.count, "best": pass(x.best), "latest": pass(x.latest), "passes": x.passes.map(pass),
                                      "domain": [x.axis.domain.lowerBound, x.axis.domain.upperBound], "ticks": x.axis.ticks.map { ["day": $0.day, "label": $0.label] }] as [String: Any] },
        "climbNote": c.note,
        "injury": ["domain": [i.axis.domain.lowerBound, i.axis.domain.upperBound], "ticks": i.axis.ticks.map { ["day": $0.day, "label": $0.label] }, "bars": i.bars.map { [Double($0.monday), $0.rated, $0.estimated] },
                   "episodes": i.episodes.map { e in ["title": e.title, "dates": e.dates, "weeks": e.weeks.map { [$0.monday, $0.impact.rawValue] }, "rows": e.rows.map { [$0.title, $0.text] }] as [String: Any] },
                   "flags": i.flags.map { ["when": $0.when, "answers": $0.answers] }, "beside": InjuryTimeline.beside] as [String: Any],
    ]
    print("DUMP" + String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self))
}
