// "How it went", for any run long enough and any race: a sentence, one picture,
// and the rest behind "More". It asks for what it needs itself, so it goes on
// any page that knows a run's id, and takes no room where there is no story.
// What is said and why is decided in StrengthPresentation (RunStory.swift).

#if canImport(SwiftUI)
import Charts
import Foundation
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct RunStoryView: View {
    let id: String
    let reads: (any RunStoryReads)?
    /// What the page's status leaves to say. nil while the page still waits for that answer.
    var left: RunStatusLeft? = .everything
    let timeZone: TimeZone
    /// The space its page leaves above it, taken back while there is no story.
    var above: CGFloat = 0
    @State private var run: LongRun?
    @State private var past: [RunStorySummary]?
    @State private var story: RunStory?
    /// The story shown knows both: the runs before it, which decide what is worth a word, and what the status left.
    @State private var isSettled = false

    private struct Made: Equatable {
        var run: String?
        var past: Int?
        var left: RunStatusLeft?
    }

    var body: some View {
        // A VStack, so the task has something to hang on before there is a story.
        VStack(alignment: .leading, spacing: 0) {
            if let story { RunStoryCard(story: story, isSettled: isSettled) }
        }
        .padding(.top, story == nil ? -above : 0)
        .task(id: id) {
            guard let reads, let found = await RunStoryLoad.run(id, reads), !Task.isCancelled else { return }
            run = found
            let before = await RunStoryLoad.past(before: found, reads)
            if !Task.isCancelled { past = before }
        }
        .task(id: Made(run: run?.id, past: past?.count, left: left)) {
            guard let run else { return }
            let made = await RunStoryLoad.story(run, past: past ?? [], left: left ?? .everything, timeZone: timeZone)
            guard !Task.isCancelled else { return }
            story = made
            isSettled = past != nil && left != nil
        }
    }
}

struct RunStoryCard: View {
    let story: RunStory
    let isSettled: Bool
    @State private var at: Double?

    private var picked: RunStory.Section? { at.flatMap(story.part) }

    var body: some View {
        CardFrame(title: "How it went") {
            if isSettled {
                ForEach(Array(story.lines.enumerated()), id: \.element.id) { i, line in
                    Text(line.text).font(i == 0 ? Words.strong : Words.plain).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                NoteText("Reading your other long runs to compare.")
            }
            RunStoryPicture(story: story, picked: picked, at: $at)
            reading
            if isSettled, let maybe = story.maybe { NoteText(maybe) }
            DisclosureGroup {
                RunStoryMore(story: story).padding(.top, 8)
            } label: {
                Text("More").foregroundStyle(Theme.accent).fingerHeight()
            }
            .font(Words.note)
            .accessibilityIdentifier("run-story-more")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("run-story")
    }

    /// The part under the finger stands in the place of the key and the time, so
    /// the page neither moves nor keeps a gap for it.
    private var reading: some View {
        let part = story.parts.first { $0.monday == picked?.id }
        return ZStack(alignment: .topLeading) {
            ForEach(story.parts.map(\.line), id: \.self) { Text(kept: $0).hidden() }
            VStack(alignment: .leading, spacing: 10) {
                key
                Text(kept: story.timeLine)
            }
            .opacity(part == nil ? 1 : 0)
            .accessibilityHidden(part != nil)
            if let part { Text(kept: part.line) }
        }
        .font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("run-story-part")
    }

    private var key: some View {
        VStack(alignment: .leading, spacing: 4) {
            KeyItem(label: "Pace for the slope: below the line is slower than your first third") { RoundedRectangle(cornerRadius: 2).fill(Theme.info) }
            if story.sections.contains(where: { $0.heart != nil }) {
                KeyItem(label: story.heart.isStrap ? "Heart rate, against your first third" : "Heart rate, a rough guide") {
                    Capsule().fill(Theme.danger.opacity(story.heart.isStrap ? 1 : 0.4)).frame(height: 2)
                }
            }
            if !story.stopMarks.isEmpty { KeyItem(label: "Stopped a minute or more") { Circle().fill(Theme.text).frame(width: 6, height: 6) } }
        }
        .accessibilityHidden(true)
    }
}

/// The ground, and under each part of it how much slower that part was.
private struct RunStoryPicture: View {
    let story: RunStory
    let picked: RunStory.Section?
    @Binding var at: Double?

    /// Quicker than early goes up to here; the ground stands above it.
    private static let top = 14.0, deepest = 60.0
    /// Percent slower at the bottom edge.
    private var depth: Double { min(Self.deepest, max(24, (story.sections.compactMap(\.slower).max() ?? 0) + 4)) }
    private var hill: Double { (depth + Self.top) * 0.6 }
    private var foot: Double { Self.top + 3 }

    private struct Height: Identifiable {
        var id: Double { x }
        var x: Double
        var y: Double
    }

    private var ground: [Height] {
        let all = story.ground.map(\.y)
        guard let low = all.min(), let high = all.max() else { return [] }
        // A flat run stays flat: under some 60 m of climb the drawing is not stretched further.
        let span = max(high - low, DistanceUnit.current.high(60))
        return story.ground.map { Height(x: $0.x, y: foot + 1 + ($0.y - low) / span * hill) }
    }

    var body: some View {
        Chart {
            if let picked {
                RectangleMark(xStart: .value("From", picked.from), xEnd: .value("To", picked.to),
                              yStart: .value("Bottom", -depth), yEnd: .value("Top", foot + hill + 2))
                    .foregroundStyle(Theme.ruleHair)
            }
            ForEach(ground) { g in
                AreaMark(x: .value("Distance", g.x), yStart: .value("Foot", foot), yEnd: .value("Height", g.y))
                    .foregroundStyle(Theme.plateSteel.opacity(0.35))
            }
            ForEach(story.sections) { s in
                if let slower = s.slower {
                    // A part as quick as early is still there to see.
                    let end = min(depth, max(-Self.top, slower))
                    RectangleMark(xStart: .value("From", s.from + gap), xEnd: .value("To", s.to - gap),
                                  yStart: .value("Early", 0.4), yEnd: .value("Slower", -end - 0.4))
                        .foregroundStyle(Theme.info.opacity(slower > 0 ? 1 : 0.55))
                }
            }
            ForEach(story.sections) { s in
                if let heart = s.heart {
                    RuleMark(xStart: .value("From", s.from), xEnd: .value("To", s.to), y: .value("Heart rate", min(Self.top, max(-depth, heart))))
                        .foregroundStyle(Theme.danger.opacity(story.heart.isStrap ? 1 : 0.4))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            ForEach(story.stopMarks) { stop in
                PointMark(x: .value("Distance", stop.at), y: .value("Stop", foot)).symbolSize(24).foregroundStyle(Theme.text)
            }
        }
        .chartYScale(domain: -depth...(foot + hill + 2))
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, -20.0]) { value in
                AxisGridLine()
                AxisValueLabel {
                    Text(value.as(Double.self) == 0 ? "As early" : "20% slower").font(Typeface.fixed(11)).foregroundStyle(Theme.textDim)
                }
            }
        }
        .chartAxis(steps: [1, 2, 5, 10, 20, 50], in: 0...max(story.end, 0.1), mark: .none) { $0 == 0 ? "0 \(DistanceUnit.current.symbol)" : "\(Int($0))" }
        .chartXSelection(value: $at)
        .frame(height: 230)
        .chartSpoken(story.spoken)
        .accessibilityIdentifier("run-story-picture")
    }

    private var gap: Double { story.end * 0.0025 }
}

private struct RunStoryMore: View {
    let story: RunStory
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            block(story.lines.isEmpty ? "Early against late" : "Behind the sentence") { ForEach(story.evidence) { FactView(fact: $0, prominent: false) } }
            if !story.rows.isEmpty {
                block("Early, middle, late") {
                    table
                }
            }
            block("Time") {
                ForEach(story.time) { FactView(fact: $0, prominent: false) }
                if !story.stops.isEmpty {
                    Text("Where you stopped").font(Words.noteStrong)
                    ForEach(story.stops) { stop in
                        HStack(alignment: .firstTextBaseline) {
                            Text(stop.label)
                            Spacer(minLength: 8)
                            Text(stop.value).monospacedDigit()
                        }
                        .font(Words.note)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !story.beside.isEmpty {
                block("Beside your other long runs") {
                    ForEach(story.beside) { RunStoryDots(row: $0, count: story.runs.count) }
                    NoteText("Oldest on the left, this run last.")
                    TextList(label: "Run by run", one: "run", chart: "story-runs", rows: story.runs)
                }
            }
            TextList(label: "Part by part", one: "part", chart: "story-parts", rows: story.parts)
            ForEach(story.notes, id: \.self) { NoteText($0) }
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func block<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Words.strong).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    @ViewBuilder private var table: some View {
        if textSize.isAccessibilitySize {
            // Five columns do not fit large type.
            ForEach(story.rows) { FactView(fact: Fact(label: $0.label, value: $0.change, detail: "\($0.early) early, \($0.middle) in the middle, \($0.late) late"), prominent: false) }
        } else {
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("Early")
                    Text("Middle")
                    Text("Late")
                }
                .foregroundStyle(Theme.textDim)
                .accessibilityHidden(true)
                ForEach(story.rows) { row in
                    GridRow {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.label)
                            Text(row.change).foregroundStyle(Theme.textDim)
                        }
                        Text(row.early)
                        Text(row.middle)
                        Text(row.late).fontWeight(.bold)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.label): \(row.early) early, \(row.middle) in the middle, \(row.late) late, \(row.change)")
                }
            }
            .font(Words.note.monospacedDigit())
        }
    }
}

/// One figure of each long run, this one filled with the app's own colour.
private struct RunStoryDots: View {
    let row: RunStory.Beside
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.title).font(Words.noteStrong)
            Text(row.line).font(Words.note).fixedSize(horizontal: false, vertical: true)
            Chart(row.dots) { dot in
                PointMark(x: .value("Run", Double(dot.index)), y: .value(row.title, dot.value))
                    .symbolSize(dot.isThis ? 90 : 45)
                    .foregroundStyle(dot.isThis ? Theme.accent : Theme.controlOutline)
            }
            .chartXScale(domain: -0.5...(Double(count) - 0.5))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))%").font(Typeface.fixed(11)).foregroundStyle(Theme.textDim) } }
                }
            }
            .frame(height: 80)
            .chartSpoken("\(row.title). \(row.line)")
        }
    }
}
#endif
