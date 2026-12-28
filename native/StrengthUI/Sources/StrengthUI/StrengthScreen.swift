// The Strength page, behind Trends' lifts: every main lift, balance, rest, the
// blocks and what was measured after a change. Read-only. Each card reads for
// itself, and every word, figure and place is worked out in StrengthPresentation
// (StrengthPage.swift, StrengthPacing.swift, BlockReport.swift).

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct StrengthScreen: View {
    let reads: any TrainingTrendsReads & StrengthPageReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: (String, String) -> Void
    let openLifts: () -> Void
    let openBlock: (BlockRow) -> Void
    @AppStorage(LookBack.strength.key) private var range = LookBack.strength.start
    @State private var showsRules = false

    /// `today` is the athlete's local date. `openLift` gets an exercise's id and name.
    public init(reads: any TrainingTrendsReads & StrengthPageReads, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int,
                openLift: @escaping (String, String) -> Void, openLifts: @escaping () -> Void, openBlock: @escaping (BlockRow) -> Void) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLift = openLift
        self.openLifts = openLifts
        self.openBlock = openBlock
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LookBackPicker(LookBack.strength, range: $range)
                lifts
                balance
                pacing
                blocks
                changes
                rules
            }
            .padding(16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .screenTitle("Strength")
    }

    /// The name of the page it opens.
    #if os(macOS)
    private static let liftsTitle = "All lifts"
    #else
    private static let liftsTitle = "Lifts and records"
    #endif

    private var lifts: some View {
        let reads = reads, window = MainLifts.window(today)
        return CardFrame(title: MainLifts.title) {
            NoteText(MainLifts.about)
            BlockRead(reload: reload, timeZone: timeZone, holds: 320, load: { await reads.strengthPanel(window) }) { data in
                MainLiftList(model: MainLifts.build(data, range: range, unit: unit), hasBest: true, openLift: openLift)
            }
            Divider()
            CardLink(Self.liftsTitle, action: openLifts).accessibilityIdentifier("open-lift-trends")
        }
    }

    private var balance: some View {
        let reads = reads, window = SetBalance.window(today)
        return CardFrame(title: SetBalance.title) {
            NoteText(SetBalance.about)
            BlockRead(reload: reload, timeZone: timeZone, holds: 240, load: { await reads.patternSets(window) }) { data in
                if let model = SetBalance.build(data, weeks: range.weeks) {
                    ForEach(model.pairs) { pair in
                        if pair.id != model.pairs.first?.id { Divider() }
                        BalanceView(pair: pair)
                    }
                    NoteText("Each bar is a week. Stronger colour: the \(range.title) you chose.")
                } else {
                    NoteText(SetBalance.empty)
                }
            }
        }
    }

    private var pacing: some View {
        let reads = reads, window = Pacing.window(today)
        return CardFrame(title: Pacing.title) {
            BlockRead(reload: reload, timeZone: timeZone, holds: 240, load: { await reads.pacing(window) }) { data in
                if let model = Pacing.build(data, weeks: range.weeks, timeZone: timeZone) {
                    PacingRows(model: model)
                } else {
                    NoteText(Pacing.empty)
                }
            }
        }
    }

    private var blocks: some View {
        let reads = reads
        return CardFrame(title: BlockRow.title) {
            BlockRead(reload: reload, timeZone: timeZone, holds: 150, load: { await reads.strengthBlocks() }) { data in
                if data.isEmpty { NoteText(BlockRow.noSeason) }
                BlockList(rows: BlockRow.build(data, today: today), reads: reads, timeZone: timeZone, unit: unit, today: today, reload: reload, open: openBlock)
            }
        }
    }

    private var changes: some View {
        let reads = reads
        return CardFrame(title: ChangeRow.title) {
            BlockRead(reload: reload, timeZone: timeZone, holds: 150, load: { await reads.strengthChanges() }) { data in
                let rows = ChangeRow.build(data, unit: unit, today: today)
                if rows.isEmpty { NoteText(ChangeRow.empty) } else { ChangeRows(rows: rows) }
            }
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            MoreButton(closed: MeaningFold.title, open: MeaningFold.title, isOpen: $showsRules)
                .accessibilityIdentifier("strength-rules")
            if showsRules {
                RuleList(title: MainLifts.title, lines: MainLifts.counted)
                RuleList(title: SetBalance.title, lines: SetBalance.counted)
                RuleList(title: Pacing.title, lines: Pacing.counted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }
}

/// One block: how much was done, what moved, bodyweight, and the changes made in it.
public struct BlockReportScreen: View {
    let reads: any StrengthPageReads
    let name: String
    let choice: BlockChoice
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: (String, String) -> Void

    public init(reads: any StrengthPageReads, name: String, choice: BlockChoice, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int,
                openLift: @escaping (String, String) -> Void) {
        self.reads = reads
        self.name = name
        self.choice = choice
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLift = openLift
    }

    public var body: some View {
        let reads = reads, choice = choice
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.blockReport(choice) }) { data in
            BlockReportPage(model: BlockReport.build(data, unit: unit, today: today, timeZone: timeZone), reads: reads, timeZone: timeZone, unit: unit,
                            today: today, reload: reload, openLift: openLift)
        }
        .screenTitle(name)
    }
}

private struct BlockReportPage: View {
    let model: BlockReport
    let reads: any StrengthPageReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: (String, String) -> Void
    @State private var all = false
    @State private var showsRules = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    NoteText(model.dates)
                    if let lead = model.lead { Text(lead).font(Words.strong).fixedSize(horizontal: false, vertical: true) }
                    Text(model.done).font(Words.plain).fixedSize(horizontal: false, vertical: true)
                    ForEach(model.breaks, id: \.self) { NoteText($0) }
                }
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .screenCard()
                .accessibilityIdentifier("block-summary")
                lifts
                if let weight = model.bodyweight {
                    CardFrame(title: weight.name) { ReportFigures(row: weight).accessibilityElement(children: .combine) }
                }
                changes
                VStack(alignment: .leading, spacing: 8) {
                    MoreButton(closed: MeaningFold.title, open: MeaningFold.title, isOpen: $showsRules)
                    if showsRules { ForEach(BlockReport.counted, id: \.self) { NoteText($0) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .screenCard()
            }
            .padding(16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var lifts: some View {
        CardFrame(title: "Lift by lift") {
            if model.rows.isEmpty {
                NoteText("No lifting in this block.")
            } else {
                NoteText("Estimated max at the start and at the end.")
                ForEach(all ? model.rows : Array(model.rows.prefix(BlockReport.shown))) { row in
                    Divider()
                    Button { openLift(row.id, row.name) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            PairLine { Text(row.name).font(Words.strong) } right: { Text(row.sets).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit() }
                            if row.line.count > 1 { Sparkline(points: row.line) }
                            ReportFigures(row: row)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.spoken)
                    .accessibilityIdentifier("block-lift")
                }
                if model.rows.count > BlockReport.shown {
                    Divider()
                    MoreButton(closed: "\(model.rows.count - BlockReport.shown) more", open: "Show fewer", isOpen: $all)
                }
                if let more = model.more { NoteText(more) }
            }
        }
    }

    private var changes: some View {
        let reads = reads
        // A block without a change has no card about changes.
        return BlockRead(reload: reload, timeZone: timeZone, holds: 44, load: { await reads.strengthChanges() }) { data in
            let rows = ChangeRow.build(data, during: (model.from, model.to), unit: unit, today: today)
            if !rows.isEmpty { CardFrame(title: ChangeRow.title) { ChangeRows(rows: rows) } }
        }
    }
}

// MARK: Pieces

private struct RuleList: View {
    let title: String
    let lines: [String]
    var body: some View {
        Text(title).font(Words.plainStrong).foregroundStyle(Theme.text).padding(.top, 4)
        ForEach(lines, id: \.self) { NoteText($0) }
    }
}

/// Each main lift: where it is now, what moved and since when. On Trends and on
/// the Strength page, which draws each one's best ever too.
struct MainLiftList: View {
    let model: MainLifts
    var hasBest = false
    let openLift: ((String, String) -> Void)?

    var body: some View {
        if model.rows.isEmpty { NoteText(MainLifts.empty) }
        if let lead = model.lead { Text(lead).font(Words.plainStrong).fixedSize(horizontal: false, vertical: true) }
        if hasBest, model.hasLines { LiftKey() }
        ForEach(model.rows) { row in
            if row.id != model.rows.first?.id || model.lead != nil || hasBest { Divider() }
            if let openLift {
                Button { openLift(row.id, row.name) } label: { MainLiftView(row: row, hasBest: hasBest).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.spoken)
                    .accessibilityIdentifier("main-lift")
            } else {
                MainLiftView(row: row, hasBest: hasBest).accessibilityElement(children: .ignore).accessibilityLabel(row.spoken)
            }
        }
    }
}

private struct LiftKey: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var items: some View {
        KeyItem(label: "Best set each week") { Capsule().fill(TrendInk.lift).frame(height: 2) }
        KeyItem(label: "Your best ever") { BestLine(at: 0.5) }
    }
}

/// Where the best ever stands, dashed.
private struct BestLine: View {
    let at: Double
    var body: some View {
        GeometryReader { geo in
            Path { path in
                // The same room at the edges as `Sparkline`.
                let y = 4 + (1 - at) * max(0, geo.size.height - 8)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: geo.size.width, y: y))
            }
            .stroke(Theme.textDim, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .accessibilityHidden(true)
    }
}

private struct MainLiftView: View {
    let row: MainLifts.Row
    let hasBest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PairLine { Text(row.name).font(Words.strong) } right: { Text(row.value).font(Words.strong).monospacedDigit() }
            if row.line.count > 1 {
                Sparkline(points: row.line).background { if hasBest, let best = row.bestAt { BestLine(at: best) } }
            }
            PairLine {
                Text(row.change).font(row.isSaid ? Words.plainStrong : Words.note).foregroundStyle(row.isSaid ? Theme.text : Theme.textDim)
            } right: {
                Text(row.best ?? "").font(Words.note).foregroundStyle(Theme.textDim)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 4)
    }
}

/// Two kinds of sets, one above the line and one below it, a pair of bars a week.
private struct BalanceView: View {
    let pair: SetBalance.Pair
    @ScaledMetric private var height: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pair.sentence).font(pair.isSaid ? Words.plainStrong : Words.plain).fixedSize(horizontal: false, vertical: true)
            half(pair.first)
            HStack(alignment: .center, spacing: 2) {
                ForEach(pair.weeks) { week in
                    VStack(spacing: 2) {
                        bar(week.over, week, .bottom, TrendInk.lift)
                        bar(week.under, week, .top, Theme.text)
                    }
                }
            }
            half(pair.second)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pair.spoken)
        .accessibilityIdentifier("balance-\(pair.id)")
    }

    private func half(_ half: SetBalance.Half) -> some View {
        PairLine {
            Text("\(half.name) · \(half.now)").font(Words.plainStrong).monospacedDigit()
        } right: {
            Text(half.usual ?? "").font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
        }
    }

    private func bar(_ share: Double, _ week: SetBalance.Week, _ edge: Alignment, _ ink: Color) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(week.isRecent ? 0.9 : 0.35))
            .frame(height: max(1, share * height))
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: edge)
    }
}

private struct PacingRows: View {
    let model: Pacing
    @State private var all = false

    var body: some View {
        if let lead = model.lead { Text(lead).font(Words.plainStrong).fixedSize(horizontal: false, vertical: true) }
        if let length = model.length { Text(length).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
        if model.rows.contains(where: { $0.half != nil }) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { key }
                VStack(alignment: .leading, spacing: 4) { key }
            }
            .accessibilityHidden(true)
        }
        ForEach(all ? model.rows : Array(model.rows.prefix(Pacing.shown))) { row in
            Divider()
            PacingRowView(row: row)
        }
        if model.rows.count > Pacing.shown {
            Divider()
            MoreButton(closed: "\(model.rows.count - Pacing.shown) more", open: "Show fewer", isOpen: $all).accessibilityIdentifier("more-pacing")
        }
    }

    @ViewBuilder private var key: some View {
        KeyItem(label: "Half of your rests") { Capsule().fill(TrendInk.lift).frame(height: 6) }
        KeyItem(label: "Planned") { RoundedRectangle(cornerRadius: 1).fill(Theme.text).frame(width: 2.5) }
    }
}

private struct PacingRowView: View {
    let row: Pacing.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PairLine { Text(row.name).font(Words.strong) } right: { Text(row.rest ?? "").font(Words.plainStrong).monospacedDigit() }
            if let half = row.half { RestBar(half: half, plan: row.plan) }
            PairLine {
                Text([row.reps, row.effort].compactMap { $0 }.joined(separator: " · "))
            } right: {
                Text(row.planned ?? "")
            }
            .font(Words.note)
            .foregroundStyle(Theme.textDim)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityIdentifier("pacing-row")
    }
}

/// From no rest at the left: the middle half of the rests, and the plan as a mark.
private struct RestBar: View {
    let half: ClosedRange<Double>
    let plan: Double?
    @ScaledMetric private var height: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width, tall = geo.size.height
            Capsule().fill(Theme.key).frame(width: wide, height: 4).position(x: wide / 2, y: tall / 2)
            Capsule().fill(TrendInk.lift).frame(width: max(6, (half.upperBound - half.lowerBound) * wide), height: 8)
                .position(x: (half.lowerBound + half.upperBound) / 2 * wide, y: tall / 2)
            if let plan { RoundedRectangle(cornerRadius: 1).fill(Theme.text).frame(width: 2.5, height: tall).position(x: plan * wide, y: tall / 2) }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct BlockList: View {
    let rows: [BlockRow]
    let reads: any StrengthPageReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let open: (BlockRow) -> Void
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(all ? rows : Array(rows.prefix(BlockRow.shown))) { row in
                if row.id != rows.first?.id { Divider() }
                Button { open(row) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).font(Words.plainStrong)
                            Text(row.when).font(Words.note).foregroundStyle(Theme.textDim)
                            BlockResult(choice: row.choice, reads: reads, timeZone: timeZone, unit: unit, today: today, reload: reload)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("open-block")
            }
        }
        if rows.count > BlockRow.shown { MoreButton(closed: "Earlier blocks", open: "Show fewer", isOpen: $all) }
    }
}

/// What a block did, in the first line of its report. Its place is kept until it is read.
private struct BlockResult: View {
    let choice: BlockChoice
    let reads: any StrengthPageReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var said: String?

    var body: some View {
        Text(said ?? " ").font(Words.note).fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(said == nil)
            .task(id: reload) {
                let answer = await reads.blockReport(choice)
                guard !Task.isCancelled else { return }
                said = answer.map { BlockReport.build($0.value, unit: unit, today: today, timeZone: timeZone).result } ?? TrendsText.failed
            }
    }
}

private struct ReportFigures: View {
    let row: BlockReport.Row
    var body: some View {
        PairLine {
            Text(row.change).font(row.isSaid ? Words.plainStrong : Words.note).foregroundStyle(row.isSaid ? Theme.text : Theme.textDim)
        } right: {
            Text(row.levels ?? "").font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
        }
        .multilineTextAlignment(.leading)
    }
}

private struct ChangeRows: View {
    let rows: [ChangeRow]
    @State private var all = false

    var body: some View {
        NoteText(ChangeRow.about)
        ForEach(all ? rows : Array(rows.prefix(ChangeRow.shown))) { row in
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(Words.plainStrong)
                NoteText(row.when)
                ForEach(row.facts, id: \.self) { Text($0).font(Words.plain) }
                NoteText(row.state)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("change-row")
        }
        if rows.count > ChangeRow.shown {
            Divider()
            MoreButton(closed: "\(rows.count - ChangeRow.shown) earlier", open: "Show fewer", isOpen: $all).accessibilityIdentifier("more-changes")
        }
    }
}
#endif
