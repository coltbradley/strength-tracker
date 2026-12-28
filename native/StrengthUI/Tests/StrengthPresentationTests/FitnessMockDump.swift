import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Test(.enabled(if: ProcessInfo.processInfo.environment["FITNESS_DUMP"] != nil)) func fitnessDump() async throws {
    let reads = FixtureReads(), today = "2026-12-08"
    let f = try #require(await FitnessLoad.fitness(reads, range: .half, today: today, timeZone: utc)).value.model
    let c = try #require(await FitnessLoad.climbs(reads, range: .year, today: today, timeZone: utc)).value.model
    let i = InjuryTimeline.build(try #require(await reads.injuryTimeline(.ending(today, weeks: 26))).value, timeZone: utc)
    func trend(_ t: Fitness.Trend?) -> [String: Any] {
        guard let t else { return [:] }
        return ["sentence": t.sentence, "key": t.key, "dots": t.dots.map { [Double($0.day), $0.value] }, "levels": t.levels.map { ["from": $0.from, "to": $0.to, "value": $0.value] },
                "domain": [t.axis.domain.lowerBound, t.axis.domain.upperBound], "ticks": t.axis.ticks.map { ["day": $0.day, "label": $0.label] }, "rows": t.rows.map { [$0.title, $0.text] }]
    }
    func pass(_ p: Climbs.Pass) -> [String: Any] { ["day": p.day, "s": p.seconds, "when": p.when, "time": p.time, "rate": p.rate, "against": p.against ?? ""] }
    let out: [String: Any] = [
        "speed": trend(f.speed), "drift": trend(f.drift), "hearts": f.hearts, "effortsNote": Fitness.effortsNote,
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
