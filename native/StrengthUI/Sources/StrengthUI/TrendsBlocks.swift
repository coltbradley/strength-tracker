// The six blocks of Trends (decision 2026-12-28): a question, a sentence, a
// picture and one way in. Each reads for itself, so lifting never waits on
// running, and a read that fails says so in its own block. Every word and
// number is decided in StrengthPresentation.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// One read inside a block: a small spinner, then its content, with a line
/// under it when the answer is an old one.
struct BlockRead<T: Sendable, Content: View>: View {
    let reload: Int
    let timeZone: TimeZone
    /// About as tall as what will stand there, so little moves when it comes.
    var holds: CGFloat = 80
    /// Called once there is something to show, or nothing will come.
    var settled: () -> Void = {}
    let load: @Sendable () async -> Cached<T>?
    @ViewBuilder let content: (T) -> Content

    @State private var phase: Phase = .loading

    enum Phase {
        case loading
        case failed
        case loaded(Cached<T>)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: holds)
            case .failed:
                NoteText(TrendsText.failed)
            case .loaded(let cached):
                content(cached.value)
                if let age = TrendsText.age(cached.stale, cached.fetchedAt, timeZone) { NoteText(age) }
            }
        }
        .task(id: reload) {
            // What was read earlier today is on screen at once; the answer replaces it.
            if case .loading = phase, let saved = await SavedCopy.ofToday(timeZone, load), !Task.isCancelled {
                phase = .loaded(saved)
                settled()
            }
            let answer = await load()
            // A newer refresh may have finished first.
            guard !Task.isCancelled else { return }
            phase = answer.map(Phase.loaded) ?? .failed
            settled()
        }
    }
}

/// Two short texts at the ends of a line, or one above the other where they
/// do not fit: a long name, or large type.
struct PairLine<Left: View, Right: View>: View {
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                left.lineLimit(1)
                Spacer(minLength: 12)
                right.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                left
                right
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A name and its value, a small picture, and what qualifies them. Lifts and
/// body signals are drawn alike.
struct ValueRow<Picture: View>: View {
    let title: String
    let value: String
    let left: String?
    let right: String?
    @ViewBuilder let picture: Picture

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PairLine {
                Text(title).font(Words.strong)
            } right: {
                Text(value).font(Words.strong).monospacedDigit()
            }
            picture
            if left != nil || right != nil {
                PairLine {
                    Text(left ?? "")
                } right: {
                    Text(right ?? "")
                }
                .font(Words.note)
                .foregroundStyle(Theme.textDim)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: Worth noticing

struct NoticingCard: View {
    let model: NoticingModel
    let age: String?
    let openLift: ((String, String) -> Void)?
    @State private var all = false

    var body: some View {
        CardFrame(title: TrendsBlock.noticing.title) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(all ? model.lines + model.more : model.lines) { line in
                    if line.id != model.lines.first?.id { Divider() }
                    NoticeRow(line: line, openLift: openLift)
                }
            }
            if !model.more.isEmpty { MoreButton(closed: "\(model.more.count) more", open: "Show fewer", isOpen: $all) }
            if let age { NoteText(age) }
        }
    }
}

struct NoticeRow: View {
    let line: Notice
    let openLift: ((String, String) -> Void)?

    var body: some View {
        if let openLift {
            Button { openLift(line.exerciseId, line.name) } label: {
                HStack {
                    words
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notice")
        } else {
            words.accessibilityElement(children: .combine)
        }
    }

    var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.name).font(Words.strong)
            Text(line.text).font(Words.plain).foregroundStyle(Theme.textDim)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 44, alignment: .leading)
        .padding(.vertical, 6)
    }
}

/// Opens the rest of a block where it stands.
struct MoreButton: View {
    let closed: String
    let open: String
    @Binding var isOpen: Bool

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack {
                Text(isOpen ? open : closed).font(Words.plainStrong).foregroundStyle(Theme.accent)
                Spacer()
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .fingerHeight()
            .contentShape(Rectangle())
        }
    }
}

// MARK: Lifts

struct LiftsBlock: View {
    let model: StrengthPanelModel
    let weeks: Int
    let openLift: ((String, String) -> Void)?

    var body: some View {
        if model.lifts.isEmpty {
            NoteText(StrengthPanelModel.empty)
        } else {
            Text(StrengthPanelModel.about(weeks: weeks)).font(Words.plain).fixedSize(horizontal: false, vertical: true)
            LiftRows(rows: model.lifts, openLift: openLift)
        }
    }
}

struct LiftRows: View {
    let rows: [LiftRow]
    let openLift: ((String, String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { Divider() }
                LiftRowView(row: row, openLift: openLift)
            }
        }
    }
}

struct LiftRowView: View {
    let row: LiftRow
    let openLift: ((String, String) -> Void)?

    var body: some View {
        if let openLift {
            Button { openLift(row.exerciseId, row.name) } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(row.spoken)
                .accessibilityIdentifier("lift-row")
        } else {
            content.accessibilityElement(children: .ignore).accessibilityLabel(row.spoken)
        }
    }

    var content: some View {
        ValueRow(title: row.name, value: row.value, left: row.status, right: row.was) {
            if row.line.count > 1 { Sparkline(points: row.line) }
        }
    }
}

/// A lift's line. Broken where a week is missing; the newest point is a dot.
struct Sparkline: View {
    let points: [DrawnPoint]
    @ScaledMetric private var height: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let at = places(geo.size)
            line(at).stroke(TrendInk.lift, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = at.last {
                Circle().fill(TrendInk.lift).frame(width: 7, height: 7).position(last)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    func places(_ size: CGSize) -> [CGPoint] {
        points.map { CGPoint(x: 4 + $0.x * (size.width - 8), y: 4 + (1 - $0.y) * (size.height - 8)) }
    }

    func line(_ at: [CGPoint]) -> Path {
        var path = Path()
        for (i, p) in at.enumerated() {
            let starts = i == 0 || points[i].stretch != points[i - 1].stretch
            let ends = i == at.count - 1 || points[i].stretch != points[i + 1].stretch
            if starts { path.move(to: p) } else { path.addLine(to: p) }
            // A week alone between two gaps still shows.
            if starts && ends { path.addLine(to: CGPoint(x: p.x + 0.1, y: p.y)) }
        }
        return path
    }
}

// MARK: Muscles

struct MusclesBlock: View {
    let model: MuscleSetsModel
    @State private var all = false

    var body: some View {
        Text(model.sentence).font(Words.plain).fixedSize(horizontal: false, vertical: true)
        MuscleGrid(from: model.from, rows: all ? model.main + model.others : model.main)
        MuscleKey()
        if all {
            if let none = model.untouched { NoteText(none) }
            NoteText(MuscleSetsModel.explainer)
        }
        Divider()
        MoreButton(closed: "All muscles", open: "Main muscles only", isOpen: $all).accessibilityIdentifier("all-muscles")
    }
}

/// A row a muscle: its name, eight weeks of squares, and this week's sets. Three
/// columns side by side, not a `Grid`: that gave its squares more room than the
/// card has, and pushed the card and this week's numbers off the screen.
struct MuscleGrid: View {
    let from: String
    let rows: [MuscleSetsModel.Row]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var line: CGFloat = 26
    @ScaledMetric(relativeTo: .caption) private var top: CGFloat = 16

    var body: some View {
        if typeSize.isAccessibilitySize {
            // Beside large names the squares would have no room.
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        PairLine { Text(row.name) } right: { Text(row.now).monospacedDigit() }
                        cells(row)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.spoken)
                }
            }
            .font(Words.plain)
        } else {
            columns
        }
    }

    func cells(_ row: MuscleSetsModel.Row) -> some View {
        HStack(spacing: 3) { ForEach(row.cells) { MuscleCell(cell: $0) } }
    }

    var columns: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Color.clear.frame(width: 1, height: top)
                ForEach(rows) { row in
                    Text(row.name).font(Words.plain).lineLimit(1).frame(height: line).accessibilityLabel(row.spoken)
                }
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                heading(from).frame(maxWidth: .infinity, minHeight: top, maxHeight: top, alignment: .leading)
                ForEach(rows) { row in cells(row).frame(height: line) }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 3) {
                // Wider than the numbers under it, so it reaches back over the squares.
                Color.clear.frame(width: 28, height: top)
                    .overlay(alignment: .trailing) { heading("This week") }
                ForEach(rows) { row in
                    Text(row.now).font(Words.plainStrong).monospacedDigit().lineLimit(1).frame(height: line)
                }
            }
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    func heading(_ text: String) -> some View {
        Text(text).font(Words.small).foregroundStyle(Theme.textDim).lineLimit(1).fixedSize()
    }
}

/// Darker for more sets; outlined where a full week was under the minimum.
struct MuscleCell: View {
    let cell: MuscleSetsModel.Cell

    var body: some View {
        MuscleSwatch(level: cell.level, under: cell.under).frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
    }
}

struct MuscleSwatch: View {
    let level: Int?
    var under = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        ZStack {
            if let level {
                shape.fill(Theme.key)
                shape.fill(TrendInk.lift.opacity(Self.depth[min(max(level, 0), 4)]))
            }
            if under { shape.strokeBorder(Theme.text, lineWidth: 1.5) }
        }
    }

    static let depth: [Double] = [0, 0.22, 0.45, 0.7, 1]
}

struct MuscleKey: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                depth
                outline
            }
            VStack(alignment: .leading, spacing: 4) {
                depth
                outline
            }
        }
        .font(Words.small)
        .foregroundStyle(Theme.textDim)
        .accessibilityHidden(true)
    }

    var depth: some View {
        HStack(spacing: 3) {
            Text("No sets").padding(.trailing, 3)
            ForEach(0..<5, id: \.self) { MuscleSwatch(level: $0).frame(width: 12, height: 12) }
            Text("12 or more").padding(.leading, 3)
        }
        .lineLimit(1)
    }

    var outline: some View {
        HStack(spacing: 6) {
            MuscleSwatch(level: nil, under: true).frame(width: 12, height: 12)
            Text(MuscleSetsModel.underKey)
        }
        .lineLimit(1)
    }
}

// MARK: Week

struct WeekSizeBlock: View {
    let model: WeekSizeModel
    @State private var day: Double?

    var picked: WeekText? { day.flatMap { model.axis.picked($0, from: model.weeks) } }

    var body: some View {
        Readout(picked: picked, headline: model.sentence, weeks: model.weeks)
        Chart {
            bandMarks
            barMarks
            if let picked {
                RuleMark(x: .value("Week", Double(picked.monday) + 3.5)).foregroundStyle(Theme.textDim)
            }
        }
        .weekAxis(model.axis)
        .chartYAxis(.hidden)
        .chartXSelection(value: $day)
        .frame(height: 130)
        .chartSpoken(model.spoken)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(model.parts) { part in KeyItem(label: part.label) { Rectangle().fill(ink(part)) } }
            if !model.bands.isEmpty { KeyItem(label: "Your usual") { Rectangle().fill(Theme.textDim.opacity(0.25)) } }
            if !model.unknown.isEmpty { KeyItem(label: "Unrated") { Text("?") } }
        }
    }

    @ChartContentBuilder var bandMarks: some ChartContent {
        ForEach(model.bands) { band in
            RectangleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
                .foregroundStyle(Theme.textDim.opacity(0.25))
        }
    }

    @ChartContentBuilder var barMarks: some ChartContent {
        ForEach(model.segments) { s in
            RectangleMark(xStart: .value("From", barStart(s.monday)), xEnd: .value("To", barEnd(s.monday)),
                          yStart: .value("Load", s.low), yEnd: .value("Load", s.high))
                .foregroundStyle(ink(s.part).opacity(s.soFar ? 0.4 : 1))
        }
        ForEach(model.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
    }

    func ink(_ part: WeekSizeModel.Part) -> Color {
        switch part {
        case .lift: TrendInk.lift
        case .run: TrendInk.run
        case .other: TrendInk.other
        }
    }
}

// MARK: Running

struct RunWeeksBlock: View {
    let model: RunWeeksModel
    @State private var day: Double?

    var picked: WeekText? { day.flatMap { model.axis.picked($0, from: model.weeks) } }

    var body: some View {
        Readout(picked: picked, headline: model.sentence, weeks: model.weeks)
        Chart {
            ForEach(model.bars) { bar in
                RectangleMark(xStart: .value("From", barStart(bar.monday)), xEnd: .value("To", barEnd(bar.monday)),
                              yStart: .value("Minutes", 0.0), yEnd: .value("Minutes", bar.minutes))
                    .foregroundStyle(TrendInk.run.opacity(bar.soFar ? 0.25 : 0.45))
            }
            ForEach(model.bars.filter { $0.longest != nil }) { bar in
                // The longest run is timed with its stops, so it can pass a week's moving time.
                RectangleMark(xStart: .value("From", barStart(bar.monday)), xEnd: .value("To", barEnd(bar.monday)),
                              yStart: .value("Longest", 0.0), yEnd: .value("Longest", min(bar.longest ?? 0, bar.minutes)))
                    .foregroundStyle(TrendInk.run.opacity(bar.soFar ? 0.5 : 1))
            }
            ForEach(model.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
            if let picked {
                RuleMark(x: .value("Week", Double(picked.monday) + 3.5)).foregroundStyle(Theme.textDim)
            }
        }
        .weekAxis(model.axis)
        .chartXSelection(value: $day)
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .frame(height: 120)
        .chartSpoken(model.spoken)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 4) {
            KeyItem(label: "Minutes run") { Rectangle().fill(TrendInk.run.opacity(0.45)) }
            KeyItem(label: "Longest run") { Rectangle().fill(TrendInk.run) }
        }
    }
}

// MARK: Body

struct BodyBlock: View {
    let model: BodyModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.rows) { row in
                if row.id != model.rows.first?.id { Divider() }
                ValueRow(title: row.title, value: row.value, left: row.note, right: row.judged) {
                    if !row.dots.isEmpty { DotStrip(dots: row.dots, band: row.band) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
            }
        }
        NoteText(["Dots are the last 28 days, shading is your usual range.", model.source].compactMap { $0 }.joined(separator: " "))
    }
}

struct DotStrip: View {
    let dots: [DrawnPoint]
    let band: ClosedRange<Double>?
    @ScaledMetric private var height: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let room = geo.size.height - 6
            if let band {
                RoundedRectangle(cornerRadius: 2).fill(Theme.textDim.opacity(0.2))
                    .frame(width: geo.size.width, height: max(2, (band.upperBound - band.lowerBound) * room))
                    .offset(y: 3 + (1 - band.upperBound) * room)
            }
            ForEach(dots) { dot in
                Circle().fill(Theme.text).frame(width: 5, height: 5)
                    .position(x: 4 + dot.x * (geo.size.width - 8), y: 3 + (1 - dot.y) * room)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
#endif
