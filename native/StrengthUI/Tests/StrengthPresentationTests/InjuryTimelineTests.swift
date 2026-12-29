import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("Injuries, week by week")
struct InjuryTimelineTests {
    private let window = TrendWindow.ending("2026-12-08", weeks: 26)
    private func data() async throws -> InjuryTimelineData { try #require(await FixtureReads().injuryTimeline(window)?.value) }

    @Test("each week shows the most serious answer, and what was stored")
    func weeks() async throws {
        let t = InjuryTimeline.build(try await data(), timeZone: utc), calf = try #require(t.episodes.first)
        #expect(calf.title == "Left calf")
        #expect(calf.weeks.map(\.impact) == [.changed, .stopped, .changed, .changed, .normal, .unsaid, .normal, .unsaid])
        #expect(calf.rows.contains { $0.text == "Stopped training at 1 of 2 check-ins, worst pain 6 of 10, weekly questions 67 of 100" })
        #expect(calf.rows.count == 6)
    }

    @Test("what belongs to an episode nobody confirmed is nowhere")
    func proposed() async throws {
        var d = try await data()
        d.checkins.append(InjuryCheckin(episodeId: "proposed", localDate: "2026-12-01", impact: "stopped"))
        d.scores.append(InjuryScore(episodeId: "proposed", instrument: "ostrc_o2", recallEnd: "2026-12-01", severity: 99))
        d.pains.append(InjuryPain(episodeId: "proposed", phase: "post", pain: 10, capturedAt: "2026-12-01T07:00:00Z"))
        d.flags.append(InjuryFlag(id: "f", episodeId: "proposed", reportedAt: "2026-12-01T07:00:00Z", nightOrRestPain: true))
        let clean = try await data()
        #expect(InjuryTimeline.build(d, timeZone: utc) == InjuryTimeline.build(clean, timeZone: utc))
    }

    @Test("two versions of the questions are named and not compared")
    func versions() async throws {
        var d = try await data()
        d.scores[0].instrument = "ostrc_o1"
        let e = try #require(InjuryTimeline.build(d, timeZone: utc).episodes.first)
        #expect(e.note?.contains("not compared") == true)
        #expect(e.rows.last?.text.contains("(OSTRC-O, first version)") == true)
        #expect(e.rows.first?.text.contains("(OSTRC-O2)") == true)
    }

    @Test("red flags stand on their own, never counted")
    func flags() async throws {
        let t = InjuryTimeline.build(try await data(), timeZone: utc)
        #expect(t.flags.map(\.answers) == [["It started earlier in each run than before"]])
        #expect(!t.episodes.flatMap(\.rows).contains { $0.text.lowercased().contains("flag") })
    }

    @Test("a week without a load has no bar, and one before the window is only named")
    func load() async throws {
        let d = try await data(), t = InjuryTimeline.build(d, timeZone: utc)
        #expect(t.bars.count == d.load.filter { $0.loadAu != nil }.count)
        var old = d
        old.episodes.append(InjuryEpisode(id: "old", bodyRegion: "Hip", side: nil, openedOn: "2025-03-01", closedOn: "2025-04-02"))
        #expect(InjuryTimeline.build(old, timeZone: utc).earlier.map(\.title) == ["Hip"])
    }

    @Test("the weekly questions are told of only where a score is shown, and which way pain goes only where a pain is")
    func scales() async throws {
        var d = try await data()
        let full = InjuryTimeline.build(d, timeZone: utc)
        #expect(full.meaning.contains { $0.contains("weekly questions") } && full.painScale == "Pain is as you gave it: 0 is no pain, 10 is the worst pain.")
        // One of an injury that is not shown is no reason to explain them.
        d.scores = [InjuryScore(episodeId: "proposed", instrument: "ostrc_o2", recallEnd: "2026-12-01", severity: 99)]
        d.pains = []
        let bare = InjuryTimeline.build(d, timeZone: utc)
        let words = bare.meaning + bare.episodes.flatMap { $0.rows.map(\.text) + [$0.note ?? ""] }
        #expect(!words.contains { $0.contains("questions") || $0.contains("of 100") } && bare.painScale == nil && bare.meaning.count == full.meaning.count - 1)
    }

    @Test("Body says which are open, the newest first, and nothing when none is")
    func open() async throws {
        var d = try await data()
        #expect(d.episodes.allSatisfy { $0.closedOn != nil } && InjuryTimeline.open(d) == nil)
        d.episodes[0].closedOn = nil
        #expect(InjuryTimeline.open(d) == "Open injury: Left calf, since Tue 6 Oct")
        d.episodes.append(InjuryEpisode(id: "hip", bodyRegion: "Hip", side: nil, openedOn: "2026-12-01", closedOn: nil))
        #expect(InjuryTimeline.open(d) == "Open injuries: Hip, since Tue 1 Dec; Left calf, since Tue 6 Oct")
    }

    @Test("no advice and no cause in its words")
    func words() async throws {
        let t = InjuryTimeline.build(try await data(), timeZone: utc)
        let all = (t.episodes.map(\.spoken) + t.episodes.flatMap { $0.rows.map(\.text) } + t.meaning).joined(separator: " ").lowercased()
        for w in ["because", "you should", "risk", "rest ", "led to", "healed", "ratio"] { #expect(!all.contains(w), "\(w)") }
    }
}
