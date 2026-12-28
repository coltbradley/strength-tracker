import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("Names under a chart, and numbers with their units")
struct AxisLabelsTests {
    private static let months: [String] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private let year: [AxisName] = months.enumerated().map { (i: Int, name: String) -> AxisName in AxisName(at: Double(i * 30), label: name) }

    private func shown(_ width: Double, _ letter: Double) -> [String] { AxisLabels.fit(year, in: 0...364, width: width, letter: letter).map(\.label) }

    @Test("fewer names on a narrow chart and at large text, always evenly apart")
    func thins() {
        #expect(shown(700, 8.4).count == 12)
        #expect(shown(320, 8.4) == ["Jan", "Mar", "May", "Jul", "Sep", "Nov"])
        #expect(shown(320, 20) == ["Jan", "May", "Sep"])
        #expect(shown(20, 20).count <= 1)
    }

    @Test("no two touch, and none is cut at the edge")
    func room() {
        for width in stride(from: 120.0, through: 800, by: 40) {
            for letter in [7.2, 8.4, 14, 22] {
                let kept = AxisLabels.fit(year, in: 0...364, width: width, letter: letter), at = kept.map { $0.at / 364 * width }
                for (a, b) in zip(at, at.dropFirst()) { #expect(b - a >= 4 * letter) }
                if kept.count > 1, let last = at.last { #expect(last + 3 * letter <= width) }
            }
        }
    }

    @Test("a year's name stays")
    func years() {
        // In steps: one line of it is too much for the compiler on a Mac.
        let two: [AxisName] = (0..<24).map { (month: Int) -> AxisName in
            let isYear = month == 6 || month == 18
            let label: String = isYear ? String(2025 + month / 12) : "Mmm"
            return AxisName(at: Double(month * 30), label: label)
        }
        let kept = AxisLabels.fit(two, in: 0...720, width: 280, letter: 14).map(\.label)
        #expect(kept.contains("2025") && kept.contains("2026"), "\(kept)")
    }

    @Test("times are even steps with room for their digits")
    func times() {
        func times(_ letter: Double) -> [Double] { AxisLabels.even([600, 1_800, 3_600, 7_200, 10_800], in: 0...18_000, width: 320, letter: letter) { EnduranceText.duration($0) }.map(\.at) }
        #expect(times(7.2) == [0, 3_600, 7_200, 10_800, 14_400, 18_000])
        #expect(times(16) == [0, 10_800])
    }

    @Test("a number keeps its unit, and other words their spaces")
    func units() {
        #expect("13.1 km, 690 m up".unbroken == "13.1\u{00A0}km, 690\u{00A0}m up")
        #expect("at 5:00 /km for 3 weeks".unbroken == "at 5:00\u{00A0}/km for 3 weeks")
        #expect("Up 6 kg.".unbroken == "Up 6\u{00A0}kg." && "".unbroken == "" && " a  b ".unbroken == " a  b ")
    }

    @Test("a race named by On track has its own page in the sample")
    func races() {
        let data = FixtureReads.buildUp(today: "2026-12-08", race: true, plan: false), entries = FixtureReads.raceEntries(of: data)
        #expect(entries.map(\.id) == data.races.map(\.id) && entries.map(\.event.name) == ["Old Mill 50", "Pine Ridge 50"])
        #expect(RaceList.build(entries, today: "2026-12-08")?.ahead.map(\.title) == ["Pine Ridge 50"])
    }
}
